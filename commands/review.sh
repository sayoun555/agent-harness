#!/usr/bin/env bash
#
# harness review — 의미 적대자.
#   harness review --context 기능ID   적대자에게 줄 컨텍스트만 출력 (루프 워크플로우가 쓴다, LLM 호출 없음)
#   harness review --criteria         검증자가 판정에 쓰는 기준(공통 + 스택)만 출력 (구현자가 볼 수 있게)
#   harness review --batch-context    경량 모드: 검토 전으로 기록된 기능 전부의 컨텍스트 (프로토콜 한 번, 기준은 범위가 같으면 한 번)
#   harness review [파일...]          LLM CLI(codex·claude 자동 감지)로 검토 (git 훅·Codex 용)
#                                     파일을 안 주면 staged 파일
#   HARNESS_REVIEW_BLOCK=1           위반 보고 시 exit 1 (기본은 보고만)
#   HARNESS_LLM=codex|claude         CLI 강제 지정
#
set -euo pipefail
source "$HARNESS_HOME/lib/common.sh"
source "$HARNESS_HOME/lib/cli.sh"
source "$HARNESS_HOME/lib/features.sh"
source "$HARNESS_HOME/lib/changes.sh"
source "$HARNESS_HOME/lib/source.sh"
source "$HARNESS_HOME/lib/size.sh"
source "$HARNESS_HOME/lib/drift.sh"
source "$HARNESS_HOME/lib/record.sh"
source "$HARNESS_HOME/lib/criteria.sh"
source "$HARNESS_HOME/lib/verdict.sh"
source "$HARNESS_HOME/lib/runtime.sh"
source "$HARNESS_HOME/lib/design.sh"
require_commands git jq
project_is_plugged_in || { info "review: 이 프로젝트에 하네스가 없다 — 건너뜀"; exit 0; }
cd "$PROJECT_ROOT"
load_config

# 재귀 가드: 적대자 LLM 안의 훅이 또 review 를 부르지 않게 한다.
[[ "${HARNESS_REVIEWING:-0}" == "1" ]] && { info "review: 재귀 가드 — 건너뜀"; exit 0; }

print_stack_criteria() {
  print_review_criteria
  if has_workspaces; then
    print_workspace_stack_notes
  else
    if [[ -n "$(cfg_lines '.review.guidance')" ]]; then
      echo "## 스택 판단 기준"
      cfg_lines '.review.guidance' | sed 's/^/- /'
      echo
    fi
    echo "## 스택 footgun (각각 점검)"
    load_config
    jq -r '(.review.footguns // [])[] | "- [\(.sev)] \(.id): \(.check)"' <<<"$RESOLVED_CONFIG"
    echo
  fi
  local docs
  docs="$(cfg '.designDocsDir')"
  [[ -n "$docs" ]] && { echo "## 설계 문서"; echo "- $docs/ 아래. 관련 절만 grep 으로 찾아 대조한다."; echo; }
  return 0
}

# 워크스페이스 프로젝트: 판단 기준과 footgun 을 범위의 설정(루트 · 워크스페이스)마다 묶는다. 빈 묶음은 싣지 않는다.
print_workspace_stack_notes() {
  local name
  while IFS= read -r name; do
    ( use_workspace "$name"
      local label guidance footguns
      label="$(workspace_stack_label "$name")"
      guidance="$(cfg_lines '.review.guidance')"
      footguns="$(jq -r '(.review.footguns // [])[] | "- [\(.sev)] \(.id): \(.check)"' <<<"$RESOLVED_CONFIG")"
      [[ -n "$guidance" ]] && { echo "## 스택 판단 기준 — $label"; sed 's/^/- /' <<<"$guidance"; echo; }
      [[ -n "$footguns" ]] && { echo "## 스택 footgun — $label (각각 점검)"; printf '%s\n' "$footguns"; echo; }
      true )
  done < <(scope_config_names)
  return 0
}

# 워크스페이스 프로젝트: 이 기능의 게이트 · 기준이 쓴 워크스페이스. 선언하지 않았는데 바꾼 곳은 따로 알린다.
print_workspace_note() {  # print_workspace_note <id>
  has_workspaces || return 0
  local declared name labels=() undeclared=()
  declared=" $(declared_workspaces "$1" | tr '\n' ' ') "
  for name in "${FEATURE_WORKSPACES[@]}"; do
    labels+=("$(workspace_label "$name")")
    [[ "$name" == "$ROOT_WORKSPACE" || "$declared" == *" $name "* ]] || undeclared+=("$name")
  done
  echo "## 워크스페이스"
  echo "- 게이트 · 기준: $(printf '%s, ' "${labels[@]}" | sed 's/, $//')"
  [[ "$declared" =~ [^[:space:]] ]] && echo "- 기능이 선언한 워크스페이스: $(echo $declared | sed 's/ /, /g')"
  if [[ ${#undeclared[@]} -gt 0 ]]; then
    echo "- 선언하지 않은 워크스페이스를 바꿨다: $(printf '%s, ' "${undeclared[@]}" | sed 's/, $//') — 이 기능에 필요한 변경인지 본다. 필요 없는 변경이면 REQ 위반이다. 그 워크스페이스의 기준도 대조표에 들어 있다."
  fi
  echo
}

print_feature_context() {  # print_feature_context <id>
  local id="$1"
  require_features_file; require_feature "$id"
  echo "## 검토 대상 기능"
  jq -r '"- id: \(.id)\n- 설명: \(.description)\n- acceptance: \(.acceptance)"' <<<"$(feature_json "$id")"
  echo
  print_workspace_note "$id"
  print_design_reference "$id"
  print_figma_reference "$id"
  print_claude_design_reference "$id"
  print_design_reference_check
  print_baseline_reference "$id"
  print_assumptions "$id"
  print_fixed_tests "$id"
  print_reproduction "$id"
  print_change_section "$id"
  print_rules_changed "$id"
  print_changes_since_recorded "$id"
  print_gate_warnings "$id"
  print_runtime_evidence "$id"
}

# 구현자가 사람 대신 정한 것(feature assume — docs/design/assumed-decisions.md). 구현자 혼자 고른 것을 다른 눈이 본다.
#   요구 문장과 어긋나거나, 되돌릴 수 없는 일(데이터 삭제 · 비용 · 비밀값 · 계정 · 외부 공개)을 정했으면 REQ 위반이다.
#   찾으면 알 수 있는 것과 이유 없이 다르게 정한 것도 REQ — 구현 지시의 "먼저 찾는다" 절과 짝(lib/prompts.sh:decision_rules).
print_assumptions() {  # print_assumptions <id>
  local listed
  listed="$(jq -r --arg id "$1" '.features[] | select(.id == $id) | (.assumptions // [])[] | "- \(.question) → \(.choice)" + (if (.why // "") != "" then " (이유: \(.why))" else "" end)' "$(features_file)")"
  [[ -n "$listed" ]] || return 0
  echo "## 구현자가 사람 대신 정한 것 — 사람이 아직 보지 않았다"
  echo "요구 문장을 모두 만족하는 선택인지, 되돌리기 쉬운 쪽인지 본다. 요구와 어긋나거나 되돌릴 수 없는 일(데이터 삭제 · 비용 · 비밀값 · 계정 · 외부 공개)을 정했으면 REQ 위반이다."
  echo "찾으면 알 수 있는 것(저장소에 있는 같은 것의 표현 · 다른 기능의 설명)과 다르게 정했는데 이유가 없으면 그것도 REQ 위반이다."
  printf '%s\n\n' "$listed"
}

# 시험 주인이 고친 인수 시험(feature settle --verdict fix — docs/design/acceptance-disputes.md R8). 시험을 고친 것은 구현자가 아니지만,
#   판정 기준이 바뀐 것이라 다른 눈이 한 번 더 본다 — 고친 시험이 요구 문장의 단언을 지우거나 약하게 했으면 REQ 위반이다.
print_fixed_tests() {  # print_fixed_tests <id>
  local listed
  listed="$(jq -r --arg id "$1" '.features[] | select(.id == $id) | (.disputes // [])[] | select(.verdict == "fix") | "- \((.files // []) | join(", ")): \(.ownerReason)"' "$(features_file)")"
  [[ -n "$listed" ]] || return 0
  echo "## 시험 주인이 고친 인수 시험"
  echo "구현자가 이의를 남겨 구현하지 않은 시험 주인이 시험을 고쳤다(커밋 · 기준선에 있다). 고친 시험이 여전히 요구 문장을 모두 시험하는지 본다 — 요구의 단언을 지우거나 약하게 했으면 REQ 위반이다."
  printf '%s\n\n' "$listed"
}

# 버그 수정의 재현 근거 — 게이트가 고친 코드를 빼고 돌린 결과(lib/reproduction.sh). 하네스는 "실패했다" 까지만 안다.
#   실패한 까닭이 증상인지(새로 만든 이름을 못 찾음 · 환경 문제가 아닌지)는 검증자가 본다.
print_reproduction() {  # print_reproduction <id>
  local listed
  listed="$(jq -r --arg id "$1" '.features[] | select(.id == $id and .bug != null) | "증상: \(.bug)\n"
    + (if .reproduction == null then "재현 근거가 없다 — 이미 기록된 코드를 다시 보는 것이거나 사람이 게이트 밖에서 올렸다. 시험이 증상을 정말 확인하는지 직접 본다."
       else .reproduction | "고친 코드만 빼고(\(.reverted | .[0:8] | join(", "))\(if (.reverted | length) > 8 then " 외 \((.reverted | length) - 8)개" else "" end)) 같은 완료 기준을 돌린 결과 — 종료 코드 \(.code):\n```\n\(.output)\n```" end)' "$(features_file)")"
  [[ -n "$listed" ]] || return 0
  echo "## 버그 재현 — 고치기 전 코드에서 시험이 왜 실패했나"
  echo "실패한 까닭이 증상과 같은지 본다. 고치면서 새로 만든 이름을 찾지 못했거나 환경(포트 · 의존성 · 설정)이라 실패했으면 재현이 아니다 — REQ 위반이다. 증상이 난 자리만 막고 원인을 두었어도 REQ 위반이다."
  printf '%s\n\n' "$listed"
}

# 루프 안의 게이트가 찾은 판정 기준 변경(commands/feature/gate.sh note_rules_changed_in_loop). 기준이 약해졌으면 REQ 위반이다.
print_rules_changed() {  # print_rules_changed <id>
  local changes
  changes="$(feature_field "$1" rulesChanged)"
  [[ -z "$changes" ]] && return 0
  echo "## 판정 기준 변경 — 이 루프가 시작된 뒤 바뀌었다"
  echo "구현 중 기준이 바뀌면 게이트 · 대조표가 바뀐 기준으로 판정했다. 이 변경이 기준을 약하게 했는지(acceptance · 규칙을 좁히거나 지움) 보고, 그렇다면 REQ 위반이다."
  printf '%s\n\n' "$changes"
}

# 바뀐 파일에 대한 check 게이트 경고(크기·메서드 수·하드코딩·금지 import·약한 마커).
# 차단은 아니지만 구조 판단의 재료다 (공통 기준 Q5 등).
print_gate_warnings() {  # print_gate_warnings <id>
  local files=() file warnings grown
  scope_of "$1"
  while IFS= read -r file; do [[ -n "$file" ]] && files+=("$file"); done < <(changed_files ${SCOPE[@]+"${SCOPE[@]}"})
  [[ ${#files[@]} -eq 0 ]] && return 0
  warnings="$(bash "$HARNESS_HOME/commands/check.sh" "${files[@]}" 2>/dev/null | grep -v '^✅' | grep -v '^❌' || true)"
  grown="$(grown_oversized_files ${SCOPE[@]+"${SCOPE[@]}"} | describe_grown_oversized)"
  [[ -z "$warnings$grown" ]] && return 0
  echo
  echo "## 게이트 경고 (판단 재료 — 구조 문제인지 본다)"
  [[ -n "$grown" ]] && { echo "이번 변경으로 크기 한도를 넘은 파일:"; sed 's/^/- /' <<<"$grown"; }
  [[ -n "$warnings" ]] && { echo '```'; echo "$warnings"; echo '```'; }
  return 0
}

# 기준 트리 대비 변경. 새 파일·삭제·스테이징·untracked 를 모두 담는다 (lib/changes.sh).
# 같은 트리 병렬이면 기능이 맡은 범위(scope)만 보여 준다.
print_change_section() {  # print_change_section <id>
  local label
  if [[ -n "$(jq -r --arg id "$1" '.features[] | select(.id == $id) | .recordedChange.to // empty' "$(features_file)")" ]]; then
    print_recorded_change "$1"; return
  fi
  label="$(base_label)"
  scope_of "$1"
  [[ ${#SCOPE[@]} -gt 0 ]] && label="$label, 범위 ${#SCOPE[@]}개 파일"
  # 한 번 기록된 기능이 다시 열렸으면 빈 변경이 정상이다 — 볼 곳은 아래 "기록한 뒤 바뀐 곳" 이다(print_changes_since_recorded)
  if ! was_recorded "$1" && [[ -z "$(changed_files ${SCOPE[@]+"${SCOPE[@]}"})$(deleted_files ${SCOPE[@]+"${SCOPE[@]}"})" ]]; then
    print_no_change_note "$label 대비"; return
  fi
  echo "## 바뀐 파일 ($label 대비)"
  changed_files ${SCOPE[@]+"${SCOPE[@]}"} | sed 's/^/- /'
  deleted_files ${SCOPE[@]+"${SCOPE[@]}"} | sed 's/^/- (삭제) /'
  echo
  echo "## diff ($label 대비)"
  print_limited_diff "$(cfg '.review.maxDiffLines')" ${SCOPE[@]+"${SCOPE[@]}"}
}

# 변경 없이 게이트를 통과한 기능 — 기존 코드가 이미 요구를 채운다고 본 것이다(docs/troubleshooting/T23).
#   diff 가 비면 검증자가 볼 것이 없어 "흠잡을 변경이 없다" 로 승인하기 쉽다. 요구가 지금 코드에 실제로 있는지 직접 읽게 한다.
print_no_change_note() {  # print_no_change_note <대비 이름>
  echo "## 바뀐 파일 없음 ($1)"
  echo "이 기능은 변경 없이 게이트를 통과했다 — 기존 코드가 이미 요구를 채운다고 본 것이다."
  echo "diff 가 없다고 승인하지 않는다. 요구 하나하나가 지금 코드에 실제로 있는지 관련 파일을 직접 Read 해 확인한다. 없으면 REQ 를 어김으로 낸다."
  echo
}

# 경량 모드에서 검토 전으로 기록된 기능: 기록 전후의 기준 트리 diff (코드는 이미 기준에 있어 위의 "기준 대비" 가 비어 있다)
print_recorded_change() {  # print_recorded_change <id>
  local from to diff_file total limit
  from="$(jq -r --arg id "$1" '.features[] | select(.id == $id) | .recordedChange.from' "$(features_file)")"
  to="$(jq -r --arg id "$1" '.features[] | select(.id == $id) | .recordedChange.to' "$(features_file)")"
  limit="$(cfg '.review.maxDiffLines')"
  if [[ -z "$(diff_trees "$from" "$to" "--name-only")" ]]; then print_no_change_note "기록한 변경"; return; fi
  echo "## 바뀐 파일 (기록한 변경 — 게이트만 통과하고 검토 전으로 기록됐다)"
  diff_trees "$from" "$to" "-M --name-status" | sed 's/^/- /'
  echo
  echo "## diff (기록한 변경)"
  diff_file="$(temp_file)"
  diff_trees "$from" "$to" "-M --no-color" > "$diff_file"   # 옮긴 파일은 rename 으로 짧게 — 검증자의 diff 한도(review.maxDiffLines)를 아낀다
  total="$(wc -l < "$diff_file" | tr -d ' ')"
  echo '```diff'; head -n "$limit" "$diff_file"; echo '```'
  rm -f "$diff_file"
  (( total > limit )) && echo "(diff ${total}줄 중 ${limit}줄만 보였다. 나머지는 바뀐 파일을 직접 Read 한다)"
  return 0
}

# diff 를 파일에 먼저 쓰고 자른다. 파이프로 head 에 물리면 head 가 먼저 끝날 때 git 이 SIGPIPE 로 죽고,
# pipefail 때문에 프롬프트 전체가 빈 채로 끝난다.
# 한 번 기록된 기능이 다시 열렸으면(drift 등) 기록할 때 내용 대비 지금 바뀐 곳. 커밋 운용에서는 그 변경이 이미 커밋돼
# 위의 diff 에 나오지 않는다. 기록할 때 내용(verifiedFiles 의 blob)이 저장소에 없으면 파일 이름만 적는다.
print_changes_since_recorded() {  # print_changes_since_recorded <id>
  was_recorded "$1" || return 0
  local path hash old new out shown=()
  out="$(temp_file)"
  while IFS=$'\t' read -r path hash; do
    [[ -z "$path" || "$(file_hash "$path")" == "$hash" ]] && continue
    shown+=("$path")
    old="$(temp_file)"
    if [[ "$hash" != "$DELETED_MARK" ]] && ! git cat-file -p "$hash" > "$old" 2>/dev/null; then
      echo "(기록할 때 내용이 저장소에 없다 — 지금 파일을 직접 Read 한다: $path)" >> "$out"; rm -f "$old"; continue
    fi
    new="$path"; [[ -f "$new" ]] || new=/dev/null
    diff -u -L "a/$path (기록할 때)" -L "b/$path (지금)" "$old" "$new" >> "$out" || true
    rm -f "$old"
  done < <(jq -r --arg id "$1" '.features[] | select(.id == $id) | .verifiedFiles | to_entries[] | "\(.key)\t\(.value)"' "$(features_file)")
  if [[ ${#shown[@]} -gt 0 ]]; then
    echo "## 기록한 뒤 바뀐 곳 (이 기능을 기록할 때 내용 대비)"
    echo "이 기능은 이미 검증 · 기록됐다. 아래 변경이 이 기능의 요구 · 기준을 깨지 않는지 특히 본다."
    echo '```diff'
    head -n "$(cfg '.review.maxDiffLines')" "$out"
    echo '```'
    echo
  fi
  rm -f "$out"
}

print_limited_diff() {  # print_limited_diff <최대 줄> [paths...]
  local limit="$1" diff_file total; shift
  diff_file="$(temp_file)"
  print_change_diff "$@" > "$diff_file"
  total="$(wc -l < "$diff_file" | tr -d ' ')"
  echo '```diff'
  head -n "$limit" "$diff_file"
  echo '```'
  rm -f "$diff_file"
  (( total > limit )) && echo "(diff ${total}줄 중 ${limit}줄만 보였다. 나머지는 바뀐 파일을 직접 Read 한다)"
  return 0
}

# 설계에서 이 기능이 맡기로 한 기본 동작. 빠졌으면 요구 위반이다
print_baseline_reference() {
  local items
  items="$(jq -r --arg id "$1" '.features[] | select(.id == $id) | (.baseline // [])[] | "- \(.id) \(.title): \(.how)"' "$(features_file)")"
  [[ -z "$items" ]] && return 0
  echo "## 이 기능이 맡은 기본 동작 (설계에서 반영하기로 함)"
  printf '%s\n' "$items"
  echo "- 하나라도 빠졌거나 다른 방법으로 했으면 REQ 위반이다."
  echo
}

# 기능에 Claude Design 화면이 붙어 있으면, 저장소 안 사본과 구현을 비교한다 (사본이 계약 — docs/design/claude-design.md)
print_claude_design_reference() {
  local screens files
  screens="$(jq -r --arg id "$1" '.features[] | select(.id == $id) | .claudeDesign.screens // empty' "$(features_file)")"
  [[ -z "$screens" ]] && return 0
  files="$(screens_list_text "$1")"
  echo "## 화면 기준 (Claude Design 사본): $screens"
  jq -r --arg id "$1" '.features[] | select(.id == $id) | "원본(사람이 보는 것): \(.claudeDesign.link)"' "$(features_file)"
  if [[ -z "$files" ]]; then
    echo "- 사본 파일이 없다 — REQ 를 kept 로 적지 않는다. violated 로 \"사본이 없어 화면을 확인하지 못함\" 이라고 적는다."
    echo
    return 0
  fi
  printf '%s\n' "$files"
  echo "- 사본 파일을 읽어 구현과 비교한다: 레이아웃 · 크기 · 간격 · 색 · 글꼴 · 문구 · 상태(빈 · 로딩 · 오류). .dc.html 의 {{이름}} 은 같은 파일 data-props 의 default 값이다."
  echo "- \"실행 확인\" 절의 스크린샷이나 화면 확인(MCP)이 있으면 실제 화면과도 비교한다. 다르면 REQ 위반이다(where 에 파일:줄, note 에 무엇이 다른지)."
  echo "- 구현이 사본 파일을 고쳤으면 위반이다 — 사본은 설계 단계에서만 바뀐다."
  echo
}

# 기능에 Figma 화면이 붙어 있으면, 같은 노드와 구현을 비교한다
print_figma_reference() {
  local figma
  figma="$(feature_field "$1" figma)"
  [[ -z "$figma" ]] && return 0
  echo "## 화면 기준 (Figma): $figma"
  echo "- 이 노드를 Figma MCP 로 열어 구현과 비교한다: 레이아웃·간격·색·글꼴·상태(빈·로딩·오류)."
  echo "- \"실행 확인\" 절의 스크린샷이 있으면 그것과도 비교한다. 다르면 REQ 위반이다(where 에 파일:줄, note 에 무엇이 다른지)."
  echo "- Figma 를 열 수 없으면 REQ 를 kept 로 적지 않는다. violated 로 \"Figma 를 열 수 없어 화면을 확인하지 못함\" 이라고 적는다."
  echo
}

# 기능이 설계 문서에서 왔으면, 합의된 설계 결정과 어긋났는지도 본다
print_design_reference() {
  local doc
  doc="$(feature_field "$1" designDoc)"
  [[ -z "$doc" ]] && return 0
  echo "## 합의된 설계: $doc"
  if is_feature_design_file "$doc"; then
    echo "- 이 기능만의 상세 설계 파일이다. 이 파일만 읽는다. 인터페이스(필드 · 타입 · 오류 코드) · 데이터(컬럼 · 제약) · 연산 명세의 규칙과 케이스 · 설계 결정과 어긋난 구현은 반려한다."
    echo "- 요구와 인수 기준의 인수 기준마다 검증 계획대로 확인됐는지 본다. 확인되지 않은 인수 기준은 REQ 위반이다."
  else
    echo "- 이 기능은 위 설계 문서에서 나왔다. 문서의 '설계 결정' 표와 어긋난 구현은 반려한다."
  fi
  echo "- 사람이 정한 결정(상태가 '사람 결정: …')은 특히 그대로 따라야 한다."
  echo
}

# 디자인 참고 자료(design.references)가 있으면 화면의 색이 설계가 고른 것과 맞는지 본다
print_design_reference_check() {
  local paths
  paths="$(design_reference_paths)"
  [[ -n "$paths" ]] || return 0
  echo "## 디자인 참고"
  echo "- 화면을 바꿨으면 Figma · Claude Design 사본(있으면) 또는 설계 문서 UX·레퍼런스 절이 고른 것(아래 파일)과 다른 색 · 새로 지은 색이 없는지 본다. 다르면 REQ 위반이다."
  sed 's/^/- /' <<<"$paths"
  echo
}

# 검증자가 채울 대조표 항목 (lib/verdict.sh 가 이 목록으로 빠진 항목을 잡는다)
print_checklist() {
  echo "## 대조표 항목 (전부 채운다: kept · violated · na)"
  review_checklist | awk -F'\t' '{ printf "- %s: %s\n", $1, $2 }'
  echo
}

print_context() {
  cat "$HARNESS_HOME/review/protocol.md"
  echo
  print_stack_criteria
  print_checklist
  print_feature_context "$1"
}

detect_llm_cli() {
  [[ -n "${HARNESS_LLM:-}" ]] && { echo "$HARNESS_LLM"; return; }
  command -v codex >/dev/null 2>&1 && { echo codex; return; }
  command -v claude >/dev/null 2>&1 && { echo claude; return; }
  return 0
}

target_files() {
  if [[ $# -gt 0 ]]; then printf '%s\n' "$@"; else changed_files; fi   # 인자가 없으면 기준 대비 바뀐 파일 (check 와 같다)
}

build_file_prompt() {  # build_file_prompt <files...>
  cat "$HARNESS_HOME/review/protocol.md"
  echo
  print_stack_criteria
  echo "## 검토 대상 파일"
  local file
  for file in "$@"; do
    [[ -f "$file" ]] || continue
    printf '\n----- %s -----\n' "$file"
    cat "$file"
  done
  echo
  echo "위반이 있으면 줄마다 '[high|med|low] 파일 — 무엇·기준·고칠 방법'. 없으면 정확히 '위반 없음' 한 줄."
}

run_llm_review() {
  local llm files=()
  llm="$(detect_llm_cli)"
  [[ -z "$llm" ]] && { info "review: LLM CLI(codex·claude)가 없다 — 의미 검토 건너뜀"; exit 0; }
  while IFS= read -r f; do [[ -n "$f" ]] && files+=("$f"); done < <(target_files "$@")
  [[ ${#files[@]} -eq 0 ]] && { echo "✅ review: 검토할 파일 없음"; exit 0; }
  if has_workspaces; then set_criteria_scope $(for f in "${files[@]}"; do workspace_for_path "$f"; done | awk '!seen[$0]++'); fi

  local prompt output
  prompt="$(temp_file)"
  build_file_prompt "${files[@]}" > "$prompt"
  info "🔎 review: $llm 로 ${#files[@]}개 파일 검토"
  case "$llm" in
    codex)  output="$(HARNESS_REVIEWING=1 codex exec - < "$prompt" 2>&1 || true)" ;;
    claude) output="$(HARNESS_REVIEWING=1 claude -p < "$prompt" 2>&1 || true)" ;;
    *)      rm -f "$prompt"; die "$EXIT_USAGE" "지원하지 않는 LLM CLI: $llm" ;;
  esac
  rm -f "$prompt"
  echo "$output"

  grep -q '위반 없음' <<<"$output" && exit 0
  if grep -qiE '^\[(high|med)\]' <<<"$output"; then
    info "⚠️ review: 의미 위반 보고됨"
    [[ "${HARNESS_REVIEW_BLOCK:-0}" == "1" ]] && exit "$EXIT_GATE_FAILED"
  fi
  exit 0
}

# 경량 모드의 묶음 검증 컨텍스트. 기능마다 대조표 항목과 기능 컨텍스트, 기준은 앞 기능과 범위가 같으면 다시 싣지 않는다.
print_batch_context() {  # print_batch_context [쉼표로 이은 기능 id — 그 기능만(묶음 검증을 나눌 때, context-budget R4)]
  local id ids=() criteria seen=() index i found only=",${1:-},"
  require_features_file
  while IFS= read -r id; do [[ -n "$id" ]] && { [[ -z "${1:-}" || "$only" == *",$id,"* ]] && ids+=("$id"); }; done < <(unreviewed_ids)
  [[ ${#ids[@]} -gt 0 ]] || { echo "검토 전으로 기록된 기능이 없다."; return 0; }
  cat "$HARNESS_HOME/review/protocol.md"
  echo
  for id in "${ids[@]}"; do
    echo "# 기능 $id"
    echo
    criteria="$( { set_feature_criteria_scope "$id"; print_stack_criteria; } )"   # 워크스페이스가 없어도 — 보안 기준 여부가 기능마다 다르다
    found=""
    for i in ${seen[@]+"${!seen[@]}"}; do [[ "${seen[$i]}" == "$criteria" ]] && found="$((i + 1))"; done
    if [[ -n "$found" ]]; then echo "(기준: 위 '기준 묶음 $found' 과 같다)"; echo
    else seen+=("$criteria"); index="${#seen[@]}"; echo "## 기준 묶음 $index"; echo; printf '%s\n' "$criteria"; fi
    ( set_feature_criteria_scope "$id"; print_checklist; print_feature_context "$id" )
    echo
  done
}

if [[ "${1:-}" == "--criteria" ]]; then
  print_review_criteria
elif [[ "${1:-}" == "--batch-context" ]]; then
  print_batch_context "${2:-}"
elif [[ "${1:-}" == "--context" ]]; then
  [[ -n "${2:-}" ]] || die "$EXIT_USAGE" "사용: harness review --context 기능ID"
  # 워크스페이스 프로젝트면 기준 · footgun · 대조표가 이 기능의 워크스페이스(선언 ∪ 건드린 곳) 것이다
  require_features_file; require_feature "$2"; set_feature_criteria_scope "$2"   # 대조표 판정과 같은 범위 · 보안 기준 여부
  print_context "$2"
else
  run_llm_review "$@"
fi
