#!/usr/bin/env bash
#
# feature 준비 — add · claim · preflight. commands/feature.sh 가 source 한다.
#

# 보안 표시 → {by, reason[, items]}. 이유가 없으면 멈춘다 — 왜 보안 대상인지가 검증자의 판단 근거다.
#   "S2, S4 — 이유" 처럼 항목을 앞에 적으면 그 항목만 붙는다(쓰지 않는 항목의 기준 · 시험을 반복하지 않는다). 없는 항목이면 멈춘다
security_json() {  # security_json <[항목들 — ]이유> [설계|사람]
  local text="$1" items="" unknown
  [[ -n "$text" ]] || die "$EXIT_USAGE" "보안 대상의 이유를 적는다 (예: --security 'S2, S4 — 남의 기록을 고친다', 항목을 빼면 그 스택의 보안 항목 모두)"
  [[ -z "${2:-}" || "$2" == 설계 || "$2" == 사람 ]] || die "$EXIT_USAGE" "--security-by 는 설계 · 사람: $2"
  unknown="$(security_mark_unknown_items "$text")"
  [[ -z "$unknown" ]] || die "$EXIT_USAGE" "보안 항목 $unknown 가 이 프로젝트의 보안 기준에 없다 (있는 것: $(security_known_items_text))"
  if [[ "$text" =~ $SECURITY_MARK_PATTERN ]]; then
    items="${BASH_REMATCH[1]}"; text="${BASH_REMATCH[4]}"
  fi
  jq -cn --arg r "$text" --arg by "${2:-사람}" --arg items "$items" \
    '{by: $by, reason: $r} + (if $items == "" then {} else {items: ($items | split(",") | map(gsub("^\\s+|\\s+$"; "")))} end)'
}

cmd_add() {
  local id desc acceptance bug design decisions figma baseline deps problem file workspaces claude_design='null' security='null' plan_checked='[]'
  id="$(flag_value --id "$@")"
  desc="$(flag_value --desc "$@")"
  acceptance="$(flag_value --acceptance "$@")"
  bug="$(flag_value --bug "$@")"
  design="$(flag_value --design "$@")"
  decisions="$(flag_value --decisions-json "$@")"
  figma="$(flag_value --figma "$@")"
  baseline="$(flag_value --baseline-json "$@")"
  deps="$(depends_on_json "$(flag_value --depends-on "$@")")"
  [[ -n "$id" && -n "$desc" && -n "$acceptance" ]] || die "$EXIT_USAGE" "사용: feature add --id ID --desc 설명 --acceptance 명령 [--bug 증상] [--design 문서] [--decisions-json JSON] [--plan-checked 갈래,…] [--figma 링크 | --claude-design 링크 [--screens 사본 폴더]] [--baseline-json JSON] [--depends-on a,b] [--workspaces a,b]"
  # 버그 수정 — 증상을 적으면 게이트가 재현을 본다(lib/reproduction.sh). 증상은 검증자가 실패한 까닭과 견주는 근거라 비울 수 없다
  has_flag --bug "$@" && [[ -z "${bug//[[:space:]]/}" ]] && die "$EXIT_USAGE" "--bug 에 증상을 적는다 (예: --bug '빈 이름으로 저장하면 500 — 400 과 안내가 나와야 한다')"
  # Claude Design 화면 — 링크와 저장소 안 사본 폴더(lib/screens.sh). 화면 기준은 하나다(Figma 와 함께 두면 무엇을 따를지 모른다)
  if has_flag --claude-design "$@"; then
    [[ -z "$figma" ]] || die "$EXIT_USAGE" "화면 기준은 하나다 (Figma 또는 Claude Design)"
    claude_design="$(claude_design_json "$id" "$(flag_value --claude-design "$@")" "$(flag_value --screens "$@")" "$design")"
  elif has_flag --screens "$@"; then
    die "$EXIT_USAGE" "--screens 는 --claude-design 과 함께 준다"
  fi
  # 보안 대상 — 그 기능에만 보안 기준 · 보안 시험이 붙는다. 왜 보안 대상인지 함께 남긴다(설계 import 는 --security-by 설계)
  if has_flag --security "$@"; then
    security="$(security_json "$(flag_value --security "$@")" "$(flag_value --security-by "$@")")"
  fi
  require_known_workspaces "$(flag_value --workspaces "$@")"
  workspaces="$(workspaces_json "$(flag_value --workspaces "$@")")"
  decisions="$(decisions_json_or_die "${decisions:-[]}")" || exit "$EXIT_USAGE"   # 계획이 정한 것은 by: plan(docs/design/plan-decisions.md)
  # 따졌지만 정할 것이 없는 갈래 — plan check 가 빠진 갈래로 세지 않는다(docs/design/plan-check.md)
  if has_flag --plan-checked "$@"; then plan_checked="$(plan_checked_json_or_die "$(flag_value --plan-checked "$@")")" || exit "$EXIT_USAGE"; fi
  jq -e 'type == "array"' <<<"${baseline:-[]}" >/dev/null 2>&1 || die "$EXIT_USAGE" "--baseline-json 은 [{id, title, how}] 배열"
  file="$(features_file)"
  [[ -f "$file" ]] || { mkdir -p "$(dirname "$file")"; echo '{"features":[]}' > "$file"; }
  [[ -z "$(feature_json "$id")" ]] || die "$EXIT_USAGE" "이미 있는 기능이다: $id"
  problem="$(dependency_problem "$id" "$deps")"
  [[ -z "$problem" ]] || die "$EXIT_USAGE" "$problem"
  json_update "$file" '.features += [{id: $id, description: $desc, acceptance: $acc,
                                       status: "pending", attempts: 0, repeats: 0}
                                      + (if $bug == "" then {} else {bug: $bug} end)
                                      + (if $design == "" then {} else {designDoc: $design} end)
                                      + (if ($decisions | length) == 0 then {} else {decisions: $decisions} end)
                                      + (if ($checked | length) == 0 then {} else {planChecked: $checked} end)
                                      + (if $figma == "" then {} else {figma: $figma} end)
                                      + (if $claude == null then {} else {claudeDesign: $claude} end)
                                      + (if $security == null then {} else {security: $security} end)
                                      + (if ($baseline | length) == 0 then {} else {baseline: $baseline} end)
                                      + (if ($deps | length) == 0 then {} else {dependsOn: $deps} end)
                                      + (if ($workspaces | length) == 0 then {} else {workspaces: $workspaces} end)]' \
    --arg id "$id" --arg desc "$desc" --arg acc "$acceptance" --arg bug "$bug" --arg design "$design" --arg figma "$figma" \
    --argjson decisions "${decisions:-[]}" --argjson checked "$plan_checked" --argjson baseline "${baseline:-[]}" --argjson deps "$deps" --argjson workspaces "$workspaces" \
    --argjson claude "$claude_design" --argjson security "$security"
  echo "➕ 기능 추가: $id"
}

# 같은 작업 트리에서 여러 기능을 동시에 구현할 때, 기능이 맡은 파일을 적는다.
# 게이트·검증·기록·보관이 이 범위만 본다.
# 한 파일은 한 기능의 범위에만 있다. 이미 다른 기능의 범위인 파일이면 맡지 않는다 —
# 같은 파일에 섞인 두 기능의 변경은 가를 수 없다. 그 기능은 앞 기능이 기록된 뒤 다시 구현한다.
# 다시 claim 하면 범위에 더한다. 앞 시도의 변경도 트리에 남아 있기 때문이다.
# verified · reviewed 에서도 claim 할 수 있다(범위 없이 판정을 받았는데 다른 기능 때문에 기록이 막혔을 때).
# 범위가 바뀌면 게이트가 본 변경이 아니므로 pending 으로 돌려 게이트부터 다시 한다.
# 커밋으로 운용할 때는 쓰지 않는다. 커밋과 보관(브랜치)이 트리 전체를 담아서 범위를 지킬 수 없다 —
# 그 운용은 깨끗한 트리에서 한 기능씩, 병렬은 워크트리(adopt)로 한다. (adopt 가 커밋 없는 운용에서 거부되는 것과 짝)
claimed_by_others() {  # claimed_by_others <id> <파일 JSON 배열> → "경로(기능)" 쉼표로
  jq -r --arg id "$1" --argjson files "$2" --arg root "$PROJECT_ROOT/" "$JQ_SCOPE"'
    [.features[] | select(.id != $id) as $f
     | ($f | scope_paths($root))[] | select(. as $p | $files | index($p)) | "\(.)(\($f.id))"] | join(", ")' "$(features_file)"
}

# claim 할 파일을 프로젝트 기준 상대 경로로 (JSON 배열). 프로젝트 밖 경로면 멈춘다.
claim_files_json() {  # claim_files_json <쉼표로 나눈 경로>
  local path relative paths=()
  while IFS= read -r path; do
    [[ -z "$path" ]] && continue
    relative="$(project_relative_path "$path")" || die "$EXIT_USAGE" "프로젝트 밖 경로는 범위에 넣지 않는다: $path"
    paths+=("$relative")
  done < <(split_commas "$1")
  printf '%s\n' ${paths[@]+"${paths[@]}"} | lines_to_json
}

cmd_claim() {
  local id="${1:-}"; shift || true
  local files files_json taken json_mode scope_json status
  files="$(flag_value --files "$@")"
  [[ -n "$id" && -n "$files" ]] || die "$EXIT_USAGE" "사용: feature claim ID --files 경로,경로"
  auto_commit_enabled && die "$EXIT_USAGE" "커밋으로 운용할 때는 claim 을 쓰지 않는다 — 커밋과 보관이 트리 전체를 담는다. 한 기능씩 기록하고, 막고 있는 기능이 끊긴 것이면 feature reset 한다"
  require_features_file; require_feature "$id"
  require_status "$id" "$STATUS_PENDING" "$STATUS_VERIFIED" "$STATUS_REVIEWED"
  json_mode="$(json_mode_of "$@")"
  files_json="$(claim_files_json "$files")"
  taken="$(claimed_by_others "$id" "$files_json")"
  if [[ -n "$taken" ]]; then
    trace_add claim "$(jq -cn --arg id "$id" --arg t "$taken" '{feature: $id, result: "overlap", files: $t}')"
    emit "$json_mode" "$(result_json "$id" overlap "다른 기능의 범위와 겹친다: $taken" "앞 기능이 기록된 뒤 다시 구현한다")" \
      "⛔ claim $id: 다른 기능의 범위와 겹친다 — $taken (같은 파일을 고치는 기능은 순차로)"
    return "$EXIT_GATE_FAILED"
  fi
  scope_json="$(jq -c --arg id "$id" --argjson files "$files_json" \
    --arg root "$PROJECT_ROOT/" "$JQ_SCOPE"'.features[] | select(.id == $id) | scope_paths($root) + $files | unique' "$(features_file)")"
  status="$(feature_field "$id" status)"
  if [[ "$status" != "$STATUS_PENDING" && "$scope_json" != "$(feature_scope "$id" | lines_to_json | jq -c 'unique')" ]]; then
    set_feature_fields "$id" "$(jq -cn --argjson s "$scope_json" --arg was "$status" \
      '{scope: $s, status: "pending", lastFailure: ("범위 지정 — " + $was + " 때 본 변경과 범위가 달라 게이트부터 다시"), lastFailureDetail: ""}')"
  else
    set_feature_fields "$id" "$(jq -cn --argjson s "$scope_json" '{scope: $s}')"
  fi
  emit "$json_mode" "$(result_json "$id" claimed "범위 $(jq length <<<"$scope_json")개 파일")" "📌 claim $id: $(jq -r 'join(",")' <<<"$scope_json") → $(feature_field "$id" status)"
}

# ── 루프 사전 점검 ───────────────────────────────────────────────────
PREFLIGHT_PROBLEMS=()
PREFLIGHT_NOTES=()

check_ledger_ready() {
  if [[ ! -f "$(features_file)" ]]; then PREFLIGHT_PROBLEMS+=("기능 원장이 없다: $(features_file)"); return; fi
  jq -e '.features | type == "array"' "$(features_file)" >/dev/null 2>&1 || PREFLIGHT_PROBLEMS+=("원장 형식이 틀렸다")
  local missing
  missing="$(jq -r '[.features[] | select(.status == "pending" and ((.acceptance // "") == "")) | .id] | join(", ")' "$(features_file)")"
  [[ -n "$missing" ]] && PREFLIGHT_PROBLEMS+=("acceptance 명령이 없는 기능: $missing")
  # 원장의 워크스페이스가 설정에서 사라졌으면 그 기능의 게이트가 어느 폴더에서 돌지 모른다 (통과한 기능은 다시 열릴 때 잡힌다)
  local unknown
  unknown="$(jq -r --argjson known "$(printf '%s\n' ${WS_NAMES[@]+"${WS_NAMES[@]}"} | lines_to_json)" '
    [.features[] | select(.status != "passing") | .id as $id | (.workspaces // [])[] | select(. as $w | $known | index($w) | not) | "\($id)(\(.))"]
    | join(", ")' "$(features_file)")"
  [[ -n "$unknown" ]] && PREFLIGHT_PROBLEMS+=("원장의 기능이 설정에 없는 워크스페이스를 가리킨다: $unknown — 설정에 되살리거나 feature edit ID --workspaces 로 고친다")
  return 0
}

# 커밋으로 운용하면 남의 변경을 커밋하지 않도록 깨끗한 트리와 기준 커밋이 필요하다.
#   원장은 빼고 본다 — 기록되지 않고 떠난 기능(막힘 · 승인 대기 · 판단 대기)은 원장만 바꿔 두고 커밋하지 않는다.
#   원장까지 보면 그런 기능이 하나라도 생긴 뒤로 다음 루프가 시작하지 못한다. (approve 의 확인과 같은 기준)
# 커밋 없이 운용하면 지금 상태를 기준선으로 삼는다(이미 있으면 그대로).
check_working_tree_ready() {
  if auto_commit_enabled; then
    has_head_commit || PREFLIGHT_PROBLEMS+=("커밋이 하나도 없다 — 기준 커밋이 필요하다 (커밋 없이 쓰려면 loop.autoCommit: false)")
    if has_changes_outside_ledger; then
      PREFLIGHT_PROBLEMS+=("작업 트리가 깨끗하지 않다 — 루프가 남의 변경까지 커밋하지 않도록 먼저 커밋하거나 stash 한다")
    else
      release_stale_in_flight "$(in_flight_ids)"
    fi
    return 0
  fi
  if has_baseline; then
    local absorbed
    absorbed="$(absorb_accepted_into_baseline | paste -sd',' - | sed 's/,/, /g')"
    [[ -z "$absorbed" ]] || PREFLIGHT_NOTES+=("이미 받아들인 내용을 기준선에 맞췄다(하네스 밖 커밋 · 통과한 기능이 검증한 내용): $absorbed")
    release_stale_in_flight "$(stale_in_flight_without_commits)"
    return 0
  fi
  baseline_save || die "$EXIT_CONFIG" "기준선을 저장하지 못했다 — $BASELINE_ERROR"
  PREFLIGHT_NOTES+=("기준선을 지금 상태로 저장했다 — 이후 변경은 이 기준선과 비교한다")
}

# 진행 중 표시가 남았는데 그 변경이 트리에 없으면 끊긴 실행의 흔적이다.
#   그대로 두면 그런 기능끼리 소유권 확인에서 서로를 막고, verified · reviewed 는 루프가 고르지 않아 영영 남는다.
#   pending 은 표시 · 범위만 지우고(반려 사유 · 시도 수는 남긴다), verified · reviewed 는 볼 변경이 없으니 pending 으로 되돌린다(다시 구현).
#   커밋 운용: 원장 밖 트리가 깨끗하면 진행 중인 기능 전부.
#   커밋 없이: 기능마다 맡은 범위(없으면 트리 전체)에 기준선 대비 변경이 없을 때만 — 다른 기능의 변경은 남아 있을 수 있다.
#     사람이 반려된 기능의 남은 변경을 걷어 낸 뒤 루프가 다시 돌 수 있게(현장 보고 J18).
in_flight_ids() {
  [[ -f "$(features_file)" ]] || return 0
  jq -r "$JQ_IN_FLIGHT"' .features[] | select(in_flight) | .id' "$(features_file)"
}

stale_in_flight_without_commits() {
  local id
  while IFS= read -r id; do
    [[ -z "$id" ]] && continue
    scope_of "$id"
    [[ -z "$(changed_files ${SCOPE[@]+"${SCOPE[@]}"})$(deleted_files ${SCOPE[@]+"${SCOPE[@]}"})" ]] && printf '%s\n' "$id"
  done < <(in_flight_ids)
  return 0
}

release_stale_in_flight() {  # release_stale_in_flight <기능 id 줄들>
  local ids stale
  ids="$(lines_to_json <<<"$1")"
  [[ "$ids" == "[]" ]] && return 0
  stale="$(jq -r 'join(", ")' <<<"$ids")"
  json_update "$(features_file)" "$JQ_IN_FLIGHT"'
    .features |= map(if in_flight and (.id as $i | $ids | index($i)) then
      .implementedUnder = null | .scope = null
      | if .status == "verified" or .status == "reviewed"
        then .status = "pending" | .lastFailure = "작업 트리에 변경이 없다 — 다시 구현한다 (사전 점검)" | .lastFailureDetail = ""
        else . end
    else . end)' --argjson ids "$ids"
  trace_add preflight "$(jq -cn --arg ids "$stale" '{result: "released-stale", features: $ids}')"
  PREFLIGHT_NOTES+=("변경이 트리에 없는데 진행 중으로 남은 기능을 풀었다(끊긴 실행의 흔적 · 반려 사유와 시도 수는 남는다): $stale")
}

# 검증을 통과한 뒤 손으로 고친 기능은 다시 대기열로 — 이번 루프가 다시 검증한다
reopen_drifted_for_loop() {
  [[ -f "$(features_file)" ]] || return 0
  local id files shared
  # 공용 기록으로 보이는 문서가 바뀌었으면 아무것도 다시 열지 않고 사람에게 묻는다(현장 보고 O10) — 정하면 다음 점검이 이어서 연다
  shared="$(shared_drifted_records | awk -F'\t' '{ printf "%s%s(%s)", (NR > 1 ? " · " : ""), $1, $2 }')"
  if [[ -n "$shared" ]]; then
    PREFLIGHT_PROBLEMS+=("검증 뒤 바뀐 문서를 통과한 기능 여럿이 함께 가졌다: $shared — 공용 기록(결정 기록 · 변경 기록 등)으로 보여 다시 열지 않았다. 공용 기록이면 .harness/project.json 의 rules.driftIgnore 에 넣는다. 그 기능들을 다시 검증하려면 harness feature drift --reopen")
    return 0
  fi
  while IFS=$'\t' read -r id files; do
    [[ -n "$id" ]] && PREFLIGHT_NOTES+=("검증 후 변경된 기능 $id 를 다시 연다: $files")
  done < <(reopen_drifted_features)
  return 0
}

# 포맷 검사가 루프 전부터 실패하면 모든 기능이 남의 코드 때문에 포맷 게이트에서 막힌다. 시작하기 전에 알린다.
#   포매터를 한 번 돌려 커밋(또는 기준선)하면 그 뒤로는 기능이 바꾼 파일만 검사에 걸린다.
#   워크스페이스마다 그 폴더에서 돌린다. 폴더가 아직 없는 워크스페이스는 알리고 건너뛴다.
check_format_ready() {
  local check name
  check="$(workspace_build_command "$ROOT_WORKSPACE" formatCheckCommand)"   # 빌드 파일이 아직 없으면 빈 값(build.requiresFiles)
  if [[ -n "$check" ]] && ! run_locked_step "$check"; then
    PREFLIGHT_PROBLEMS+=("포맷 검사가 루프 전부터 실패한다($check) — 포매터($(cfg '.build.formatCommand'))를 한 번 돌려 반영하거나 build.formatCheckCommand 를 비운다"$'\n'"$STEP_OUTPUT")
    drop_step_log   # 포맷 검사의 끝부분이면 고칠 파일이 보인다 — 전체 출력은 남기지 않는다
  fi
  has_workspaces || return 0
  for name in "${WS_NAMES[@]}"; do
    if ! workspace_dir_exists "$name"; then
      PREFLIGHT_NOTES+=("워크스페이스 $(workspace_label "$name") 의 폴더가 아직 없다 — 포맷 검사를 건너뛴다. 이 워크스페이스를 선언한 기능은 그 폴더의 빌드 명령이 있으면 게이트에서 실패한다")
      continue
    fi
    check="$(workspace_build_command "$name" formatCheckCommand)"
    [[ -z "$check" ]] && continue
    run_locked_step "$check" && continue
    PREFLIGHT_PROBLEMS+=("워크스페이스 $name 의 포맷 검사가 루프 전부터 실패한다($check) — 포매터($(workspace_build_command "$name" formatCommand))를 한 번 돌려 반영하거나 그 워크스페이스의 build.formatCheckCommand 를 비운다"$'\n'"$STEP_OUTPUT")
    drop_step_log
  done
  return 0
}

# 빌드 명령의 빈자리를 알린다 — 막지 않는다(현장 보고 O4 · P5).
#   빌드 파일(build.requiresFiles)이 아직 없으면 그 폴더의 빌드 명령을 건너뛴다. 만드는 기능의 게이트부터 돈다.
#   워크스페이스가 없는 프로젝트에서는 두 가지를 더 본다. 새 저장소는 init 때 빌드 파일이 없어 포매터를 찾지 못했다 —
#   포맷 명령이 비었는데 지금 빌드 파일에 포매터가 있으면 채울 값을 보인다(채우는 것은 사람이다 — 허용 규칙도 다시 만든다).
#   소스가 있는데 테스트 명령이 비었으면 루프 끝 audit 과 ci 가 테스트를 돌리지 않는다.
note_build_gaps() {
  local name waiting format count
  for name in "$ROOT_WORKSPACE" ${WS_NAMES[@]+"${WS_NAMES[@]}"}; do
    workspace_dir_exists "$name" || continue
    waiting="$(build_files_waiting "$name" | paste -sd, -)"
    [[ -n "$waiting" ]] && PREFLIGHT_NOTES+=("빌드 파일이 아직 없다($waiting) — $(workspace_label "$name") 의 빌드 명령(컴파일 · 포맷 · 테스트)을 건너뛴다. 그 파일을 만드는 기능의 게이트부터 돈다 (build.requiresFiles)")
  done
  has_workspaces && return 0
  if [[ -z "$(cfg '.build.formatCheckCommand')" ]]; then
    format="$(detect_format_commands)"
    [[ "$format" != "{}" ]] && PREFLIGHT_NOTES+=("포맷 검사 명령이 비어 있는데 $(jq -r .tool <<<"$format") 가 설정돼 있다 — .harness/project.json 의 build 에 넣고 harness permissions 를 다시 돌린다: $(jq -c 'del(.tool)' <<<"$format")")
  fi
  if [[ -z "$(cfg '.build.testCommand')" ]]; then
    count="$(source_file_count)"
    [[ "$count" -gt 0 ]] && PREFLIGHT_NOTES+=("소스 파일 ${count}개가 있는데 build.testCommand 가 비어 있다 — 기능마다 acceptance 만 돌고 루프 끝 audit · ci 는 테스트를 돌리지 않는다. 스택 프리셋(harness init --preset)을 쓰거나 테스트 명령을 채운다")
  fi
  return 0
}

source_file_count() {  # 검사 대상 확장자(source.extensions)의 파일 수 — 추적 중이거나 무시되지 않은 새 파일
  local extensions
  extensions="$(cfg_lines '.source.extensions' | paste -sd '|' -)"
  [[ -n "$extensions" ]] || { echo 0; return 0; }
  git -C "$PROJECT_ROOT" ls-files --cached --others --exclude-standard 2>/dev/null | grep -cE "\.($extensions)\$" || true
}

# testGuard 패턴이 없는 워크스페이스는 테스트 약화 감시 밖이다. 단일 스택일 때 루트 패턴에 걸리던 테스트가
#   워크스페이스로 옮기며 조용히 빠지지 않게 알린다. 테스트가 없는 폴더(docs 등)면 그대로 둬도 된다.
note_unwatched_test_workspaces() {
  has_workspaces || return 0
  local name unwatched=()
  for name in "${WS_NAMES[@]}"; do
    workspace_dir_exists "$name" || continue
    [[ -n "$( use_workspace "$name"; cfg '.testGuard.testCasePattern'; cfg '.testGuard.assertionPattern'; cfg '.testGuard.skipPattern' )" ]] \
      || unwatched+=("$name")
  done
  [[ ${#unwatched[@]} -eq 0 ]] && return 0
  PREFLIGHT_NOTES+=("테스트 약화를 감시하지 않는 워크스페이스: ${unwatched[*]} — 테스트가 있으면 그 워크스페이스의 overrides.testGuard 를 채운다")
}

# 판단 대기 질문이 나온 뒤 커밋이 쌓였으면 알린다 — 사람이 낡은 전제로 답하지 않게(현장 보고 H11)
note_stale_questions() {
  [[ -f "$(features_file)" ]] || return 0
  local line
  while IFS= read -r line; do
    [[ -n "$line" ]] && PREFLIGHT_NOTES+=("$line")
  done < <(jq -r --argjson stale "$(stale_questions_json)" "$JQ_QUESTION_AGE"'
    .features[] | select(.status == "needs-decision") | question_age($stale) as $age | select($age != "")
    | "판단 대기 \(.id) 의 질문\($age)"' "$(features_file)")
  return 0
}

# loop.effort 는 루프가 하위 에이전트에 그대로 넘긴다. 틀린 값이면 에이전트마다 실패하니 시작 전에 막는다.
readonly EFFORT_LEVELS="low|medium|high|xhigh|max"
check_effort_config() {
  local role value
  for role in implementer reviewer; do
    value="$(cfg ".loop.effort.$role")"
    [[ -z "$value" || "$value" =~ ^($EFFORT_LEVELS)$ ]] \
      || PREFLIGHT_PROBLEMS+=("loop.effort.$role 는 low · medium · high · xhigh · max 중 하나다(비우면 세션 값): $value")
  done
  return 0
}

# loop.models 는 루프가 하위 에이전트에 그대로 넘긴다. 모양만 본다(별칭이나 모델 id) — 없는 모델이면 에이전트가 뜨지 못한다.
check_models_config() {
  local role value
  for role in runner implementer reviewer; do
    value="$(cfg ".loop.models.$role")"
    [[ -z "$value" || "$value" =~ ^[a-z0-9][a-z0-9.-]*$ ]] \
      || PREFLIGHT_PROBLEMS+=("loop.models.$role 는 모델 별칭(haiku · sonnet · opus)이나 모델 id 다(비우면 세션 모델): $value")
  done
  # 격리하면 사용자 설정의 모델 · effort 가 빠져 루프가 기본 모델로 돈다 — 품질이 조용히 바뀌지 않게 구현자 · 검증자 모델을 정하게 한다
  if loop_isolated; then
    local missing=()
    for role in implementer reviewer; do [[ -n "$(cfg ".loop.models.$role")" ]] || missing+=("$role"); done
    local joined="${missing[*]:-}"   # bash 3.2 의 ${배열[*]//…} 는 원소마다 바꿔서, 먼저 이은 뒤 바꾼다
    joined="${joined// / · loop.models.}"
    [[ ${#missing[@]} -eq 0 ]] || PREFLIGHT_PROBLEMS+=("루프 격리(loop.headless.isolate)를 켰는데 loop.models.$joined 가 비었다 — 격리하면 사용자 설정의 모델이 빠져 기본 모델로 돈다. project.json 에 적는다(예: opus)")
    PREFLIGHT_NOTES+=("루프 격리: 사용자 범위 설정(전역 CLAUDE.md · MCP · 훅 · 권한 · effort)을 싣지 않는다. 화면 확인 · Figma 에 쓰는 MCP 는 이 프로젝트의 범위(.mcp.json 또는 claude mcp add --scope local)여야 루프에서 보인다")
  fi
  return 0
}

# loop.mode: 비우면 표준, light 면 경량(구현자가 게이트까지 · 루프 끝에 묶음 검증), solo 면 단독(구현자 하나가 기능 soloBatch 개를
#   차례로 · 기록까지 스스로 · 루프 끝에 묶음 검증 — docs/design/solo-mode.md). 경량 · 단독은 순차로 돈다.
# loop.decisions: assume(기본) · ask — 정할 수 없는 설계 결정을 사람 대신 정할지(docs/design/assumed-decisions.md)
check_mode_config() {
  local mode name decisions batch
  mode="$(cfg '.loop.mode')"
  case "$mode" in
    "") name="" ;;
    light) name="경량" ;;
    solo) name="단독" ;;
    *) PREFLIGHT_PROBLEMS+=("loop.mode 는 비우거나(표준) light(경량) · solo(단독) 다: $mode"); return 0 ;;
  esac
  decisions="$(cfg '.loop.decisions')"
  [[ -z "$decisions" || "$decisions" == assume || "$decisions" == ask ]] || PREFLIGHT_PROBLEMS+=("loop.decisions 는 assume(사람 대신 정하고 남긴다) · ask(늘 묻는다) 다: $decisions")
  if [[ "$mode" == solo ]]; then
    batch="$(cfg '.loop.soloBatch')"
    if [[ -z "$batch" || "$batch" == auto || "$batch" =~ ^[1-9][0-9]*$ ]]; then
      PREFLIGHT_NOTES+=("단독 묶음(구현자 하나가 맡는 기능 수): $(solo_batch) — $(solo_batch_why)")
      # 숫자로 고정했는데 잰 기능당 문맥으로 보면 예산을 넘는다 — 압축 · 창 넘침의 위험을 알린다(막지 않는다: 사람이 정한 값)
      local p75 budget
      p75="$(feature_context_p75)"; budget="$(context_budget)"
      if [[ "$batch" =~ ^[1-9][0-9]*$ && "$p75" =~ ^[1-9][0-9]*$ ]] && (( batch * p75 > budget )); then
        PREFLIGHT_NOTES+=("loop.soloBatch $batch × 기능당 구현자 문맥 $(( p75 / 1000 ))K = $(( batch * p75 / 1000 ))K — 예산 $(( budget / 1000 ))K 를 넘는다. 묶음 중간에 압축되거나 창이 넘칠 수 있다 — \"auto\" 로 두면 잰 값으로 맞춘다")
      fi
    else
      PREFLIGHT_PROBLEMS+=("loop.soloBatch 는 auto 또는 1 이상의 정수다(구현자 하나가 맡는 기능 수): $batch")
    fi
  fi
  [[ -n "$name" && "$(cfg '.loop.parallel')" -gt 1 ]] && PREFLIGHT_NOTES+=("${name} 모드(loop.mode: $mode)는 순차로 돈다 — loop.parallel 은 쓰지 않는다")
  [[ -n "$name" && -f "$(features_file)" ]] && [[ -n "$(unreviewed_ids)" ]] && PREFLIGHT_NOTES+=("검토 전으로 기록된 기능이 있다($(unreviewed_ids | paste -sd, - | sed 's/,/, /g')) — 이번 루프 끝에 함께 검증한다")
  return 0
}

# 에이전트별 MCP(lib/agents.sh): 화면 확인을 쓰는데 서버를 띄울 명령(npx 등)이 이 컴퓨터에 없으면 알린다 — 그러면 loop run 은
#   예전처럼 세션의 MCP 를 쓴다. Figma 쪽 빈 키는 figma_mcp_notice 가 기능 이름과 함께 알린다.
note_agent_mcp_gaps() {
  local state
  state="$(agent_mcp_role_state browser)"
  [[ "$state" == no-command:* ]] && PREFLIGHT_NOTES+=("화면 확인 MCP 를 검증자에게만 붙이려면 ${state#no-command:} 가 필요한데 이 컴퓨터에 없다 — loop run 은 세션의 MCP 를 쓴다(loop.headless.agentMcp.browser.definition 을 이 컴퓨터에서 도는 명령으로 바꿀 수 있다)")
  return 0
}

# 샌드박스 루프(loop.headless.sandbox.enabled): 이 기계에서 켤 수 없으면 시작하지 않는다 — claude 도 failIfUnavailable 로 멈추지만
#   모델을 부르기 전에 알린다. 허용한 통신 · 쓰기 자리를 보여 준다(빌드가 막히면 여기에 더한다).
check_sandbox_ready() {
  sandbox_enabled || return 0
  local problem settings
  problem="$(sandbox_platform_problem)"
  [[ -n "$problem" ]] && { PREFLIGHT_PROBLEMS+=("loop.headless.sandbox: $problem"); return 0; }
  settings="$(sandbox_settings_json)"
  PREFLIGHT_NOTES+=("샌드박스 루프(loop run): 통신 $(jq -r '.sandbox.network.allowedDomains | join(" · ")' <<<"$settings") · 쓰기 작업 폴더$(jq -r '.sandbox.filesystem.allowWrite | if length > 0 then " · " + join(" · ") else "" end' <<<"$settings")만 연다$(jq -r '[(if .sandbox.network.allowLocalBinding then "로컬 포트" else empty end), (.sandbox.network.allowUnixSockets // [] | if length > 0 then "소켓 " + join(" · ") else empty end), (if .sandbox.network.allowAllUnixSockets then "모든 소켓" else empty end), (.sandbox.network.allowMachLookup // [] | if length > 0 then "Mach 조회 " + join(" · ") else empty end)] | if length > 0 then " · 더 연 것: " + join(" · ") else "" end' <<<"$settings")$(jq -r '.env // {} | keys | if length > 0 then " · 넘기는 환경 변수: " + join(" · ") else "" end' <<<"$settings") — 대화 세션의 루프에는 걸리지 않는다(/sandbox)")
  local excluded
  excluded="$(jq -r '.sandbox.excludedCommands // [] | join(" · ")' <<<"$settings")"
  [[ -n "$excluded" ]] && PREFLIGHT_NOTES+=("샌드박스 밖에서 도는 명령(loop.headless.sandbox.excludedCommands — 격리되지 않는다): $excluded")
  local note
  while IFS= read -r note; do [[ -n "$note" ]] && PREFLIGHT_NOTES+=("loop.headless.sandbox: $note"); done < <(sandbox_platform_notes "$settings")
  # 화면 확인 MCP(loop run 이 붙이는 정의 — HARNESS_AGENT_DEFS)가 좁힌 격리로 감싸였나(lib/sandbox_browser.sh)
  local server def
  server="$(cfg '.loop.headless.agentMcp.browser.server')"
  if [[ -n "${HARNESS_AGENT_DEFS:-}" && -f "$HARNESS_AGENT_DEFS" ]] && browser_mcp_wrap_wanted; then
    def="$(jq -c --arg s "$server" '[.[] | (.mcpServers // [])[] | .[$s] // empty] | first // empty' "$HARNESS_AGENT_DEFS" 2>/dev/null)"
    if [[ -n "$def" ]]; then
      if [[ "$(jq -r '.command // ""' <<<"$def")" == "${HARNESS_SANDBOX_EXEC:-/usr/bin/sandbox-exec}" ]]; then
        PREFLIGHT_NOTES+=("loop.headless.sandbox: 화면 확인 MCP($server)의 브라우저도 샌드박스 밖 좁힌 격리로 띄운다 — 통신 localhost 만 · 결과 파일은 사용자 임시 폴더 · Chrome 자체 샌드박스는 끈다(겹친 샌드박스에서 죽었다). 바깥 주소는 열리지 않는다")
      else
        PREFLIGHT_NOTES+=("loop.headless.sandbox: 화면 확인 MCP($server) 정의가 \"npx @playwright/mcp\" 모양이 아니라 감싸지 않았다 — 그 브라우저는 샌드박스 밖에서 통신 제한 없이 돈다")
      fi
    fi
  fi
  return 0
}

# design.references 의 파일이 없으면 알린다(막지 않는다) — 구현자가 없는 파일을 찾다 추측으로 색을 짓지 않게
note_missing_design_references() {
  local path
  while IFS= read -r path; do
    [[ -n "$path" && ! -e "$path" ]] && PREFLIGHT_NOTES+=("design.references 의 파일이 없다: $path — 옮겼으면 설정을 고친다")
  done < <(design_reference_paths)
  return 0
}

check_plugin_installed() {
  local problem
  plugin_enabled_for_project || return 0
  load_plugin_install_state   # 아래 plugin_agents_json 도 같은 값을 쓴다
  problem="$(plugin_install_problem)"
  [[ -z "$problem" ]] || PREFLIGHT_PROBLEMS+=("$problem")
  return 0
}

# 정한 값만 싣는다 (없으면 null — 루프는 세션 값을 쓴다)
effort_json() {
  jq -c '(.loop.effort // {}) | {implementer, reviewer} | with_entries(select((.value // "") != "")) | if . == {} then null else . end' <<<"$RESOLVED_CONFIG"
}

# 요금제 사용량이 멈출 기준(loop.usageStopPercent)에 닿았으면 시작하지 않는다(현장 보고 O5). 루프는 바퀴마다 보지만, 사전 점검이
#   보지 않으면 실행기 여럿을 띄운 뒤 첫 바퀴 전에 멈춰 같은 계정의 다른 세션 몫을 쓴다. 읽지 못하면(구독이 아님 등) 막지 않는다.
#   모델을 부르지 않는다(claude /usage). 결과는 JSON 의 usage 로도 싣는다 — loop run --wait-for-reset 이 이것만 막혔으면 기다린다.
PREFLIGHT_USAGE='{}'
check_usage_ready() {
  PREFLIGHT_USAGE="$(usage_json)"
  jq -e '.result == "ok" and .stop' <<<"$PREFLIGHT_USAGE" >/dev/null 2>&1 || return 0
  PREFLIGHT_PROBLEMS+=("요금제 사용량이 멈출 기준($(jq -r .stopPercent <<<"$PREFLIGHT_USAGE")%)에 닿았다 — $(jq -r .summary <<<"$PREFLIGHT_USAGE") · 리셋 $(usage_reset_text "$PREFLIGHT_USAGE"). 리셋 뒤 돌린다(loop run --wait-for-reset 이면 기다렸다가 돈다)")
}

cmd_preflight() {
  PREFLIGHT_PROBLEMS=()
  PREFLIGHT_NOTES=()
  # 이번 루프가 어떤 선택 기능으로 도는지 첫 줄에 — 켜져 있는 줄 · 꺼져 있는 줄 모르고 돌리지 않게(harness options)
  PREFLIGHT_NOTES+=("$(options_summary_line)")
  remember_rules_at_loop_start   # 루프 안의 게이트가 이 뒤 바뀐 판정 기준을 찾는다(lib/record.sh)
  check_usage_ready
  check_effort_config
  check_models_config
  check_mode_config
  check_sandbox_ready
  note_missing_design_references
  check_plugin_installed
  check_ledger_ready
  reopen_drifted_for_loop
  check_working_tree_ready
  check_format_ready
  note_build_gaps
  note_unwatched_test_workspaces
  note_stale_questions
  local figma_notice
  figma_notice="$(figma_mcp_notice)"
  [[ -n "$figma_notice" ]] && PREFLIGHT_NOTES+=("$figma_notice")
  note_agent_mcp_gaps
  local ok=true problems_json='[]' notes_json='[]' mcp_json workspaces_json=null line
  # MCP 는 막지 않는다. 연결 상태만 싣는다 (루프가 검증자 지시를 고른다).
  #   하나만 막는다: 루프 격리 때문에 지금 쓰던 MCP 가 루프에서 빠질 때 — 화면 확인 같은 검증이 조용히 빠진다(lib/mcp.sh:isolation_mcp_problems).
  mcp_json="$(mcp_status_json)"
  while IFS= read -r line; do [[ -n "$line" ]] && PREFLIGHT_PROBLEMS+=("$line"); done < <(isolation_mcp_problems "$mcp_json")
  [[ ${#PREFLIGHT_PROBLEMS[@]} -gt 0 ]] && { ok=false; problems_json="$(printf '%s\n' "${PREFLIGHT_PROBLEMS[@]}" | lines_to_json)"; }
  [[ ${#PREFLIGHT_NOTES[@]} -gt 0 ]] && notes_json="$(printf '%s\n' "${PREFLIGHT_NOTES[@]}" | lines_to_json)"
  # 워크스페이스가 있을 때만 싣는다. 루프가 기능의 workspaces 를 함께 읽고 MCP 지시를 그 기능에 맞춰 고른다.
  has_workspaces && workspaces_json="$(workspaces_summary_json)"
  emit "$(json_mode_of "$@")" \
    "$(jq -cn --argjson ok "$ok" --argjson problems "$problems_json" --argjson notes "$notes_json" --argjson mcp "$mcp_json" \
       --argjson parallel "$(cfg '.loop.parallel')" --argjson autoCommit "$(auto_commit_enabled && echo true || echo false)" \
       --argjson agents "$(plugin_agents_json "$mcp_json")" --argjson workspaces "$workspaces_json" --argjson effort "$(effort_json)" --argjson models "$(models_json)" --arg mode "$(cfg '.loop.mode')" \
       --argjson usage "$PREFLIGHT_USAGE" --argjson soloBatch "$(solo_batch)" --argjson reviewChunk "$(review_chunk)" \
       '{ok: $ok, problems: $problems, notes: $notes, mcp: $mcp, parallel: $parallel, autoCommit: $autoCommit, agents: $agents}
        + (if $usage.result == "ok" then {usage: ($usage | {summary, stop})} else {} end)
        + (if $workspaces == null then {} else {workspaces: $workspaces} end)
        + (if $effort == null then {} else {effort: $effort} end)
        + (if $models == null then {} else {models: $models} end)
        + (if $mode == "light" then {mode: "light"} elif $mode == "solo" then {mode: "solo", soloBatch: $soloBatch} else {} end)
        + (if ($mode == "light" or $mode == "solo") and $reviewChunk > 0 then {reviewChunk: $reviewChunk} else {} end)')" \
    "$([[ "$ok" == true ]] && echo "✅ preflight 통과" || { echo "⛔ preflight 실패"; printf '   - %s\n' "${PREFLIGHT_PROBLEMS[@]}"; })
$([[ ${#PREFLIGHT_NOTES[@]} -gt 0 ]] && printf 'ℹ️ %s\n' "${PREFLIGHT_NOTES[@]}")
$(mcp_status_text "$mcp_json")"
  [[ "$ok" == true ]]
}
