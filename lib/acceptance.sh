#!/usr/bin/env bash
#
# acceptance.sh — 인수 시험 파일(acceptance 명령이 가리키는 시험)을 찾고, 구현자가 그 기존 줄을 바꾸지 못하게 본다. source 전용.
#   설계: docs/design/acceptance-disputes.md (R1 · D1 · D3 · D7)
#
#   왜: 구현자가 시험을 고쳐 통과하는 길을 닫는다. ImpossibleBench(2510.20270)에서 Claude 의 속임은 대부분(>79%) 시험 수정이었고,
#   시험을 읽기 전용으로 두는 것이 Opus 에 특히 잘 들었다. 테스트 약화 게이트(test-guard)는 시험 · 단언 수가 줄 때만 막아
#   기대값을 바꾸는 것은 지나가고, generic 프리셋에는 패턴이 없어 돌지도 않는다. 시험이 정말 틀렸으면 구현자는 이의(feature dispute)를
#   남기고, 구현하지 않은 시험 주인이 고친다(docs/research/autonomous-decisions.md 2절).
#

# 시험 모양 경로 — 이름 관례는 언어를 넘어 같다(*.spec.* · *.test.* · tests/ · test_*.py · *Test.java). testGuard 패턴은
#   generic 프리셋에 없어 기대지 않는다(D7). grep 으로 구현 파일을 보는 acceptance(grep -q mul src/math.js)는 보호하지 않는다.
readonly ACCEPTANCE_TEST_PATH_RE='(^|/)(tests?|__tests__|specs?|acceptance|e2e)/|[._](spec|test)s?\.[A-Za-z0-9]+$|(^|/)test_[^/]*\.py$|Tests?\.(java|kt|kts|cs|swift)$'

# 명령에서 경로 후보: 공백 · ; · & · | · = 로 나누고 따옴표 · pytest 의 ::이름 꼬리 · 앞의 ./ 를 뗀다.
acceptance_tokens() {  # acceptance_tokens <명령> → 한 줄씩
  tr ' \t;&|=' '\n\n\n\n\n\n' <<<"$1" | sed -e "s/^[\"']*//" -e "s/[\"']*\$//" -e 's/::.*$//' -e 's|^\./||' | awk 'NF'
}

# 명령 하나의 인수 시험 파일. 파일 목록(기준 트리)에 있는 것만 — 아직 없는 파일은 이 기능이 만들 시험이다.
#   디렉터리는 "/" 가 든 토큰만 본다(acceptance/ · tests/e2e). 맨 낱말(npx playwright "test")이 같은 이름의 폴더 전체를
#   잠그지 않게 한다.
acceptance_files_of() {  # acceptance_files_of <명령> <파일 목록 파일> → 한 줄씩
  local token
  while IFS= read -r token; do
    [[ "$token" == /* || "$token" == *..* ]] && continue   # 저장소 밖
    if [[ "$token" == */* ]]; then
      token="${token%/}"
      awk -v t="$token" '$0 == t || index($0, t "/") == 1' "$2"
    else
      awk -v t="$token" '$0 == t' "$2"
    fi
  done < <(acceptance_tokens "$1") | grep -E "$ACCEPTANCE_TEST_PATH_RE" | sort -u || true
}

# 기능(들)의 인수 시험 파일. id 를 주면 그 기능, 없으면 모든 기능 — 게이트는 모든 기능의 시험을 지킨다(다른 기능의 시험도 고치지 않는다).
acceptance_files() {  # acceptance_files [id] → 한 줄씩
  local listing command
  listing="$(temp_file)"
  git ls-tree -r --name-only "$(base_tree)" > "$listing" 2>/dev/null || true
  while IFS= read -r command; do
    [[ -n "$command" ]] && acceptance_files_of "$command" "$listing"
  done < <(jq -r --arg id "${1:-}" '.features[] | select($id == "" or .id == $id) | .acceptance // empty' "$(features_file)")
  rm -f "$listing"
}

# 기준 대비 기존 줄을 지우거나 바꾼 인수 시험 파일 → "경로<TAB>지운 줄 수" 한 줄씩. 덧붙이기만 한 파일은 내지 않는다(D3):
#   기존 시험 파일에 새 경우를 덧붙이게 하는 acceptance 가 있다. 기대값을 바꾸거나 단언 · 파일을 지우면 지운 줄이 생긴다.
#   범위(SCOPE)가 있으면 그 안에서만 — 같은 트리의 다른 기능이 바꾼 것을 이 기능의 탓으로 돌리지 않는다(check 와 같다).
acceptance_edits() {
  local files=() file
  while IFS= read -r file; do
    [[ -z "$file" ]] && continue
    if [[ ${#SCOPE[@]} -gt 0 ]]; then
      printf '%s\n' "${SCOPE[@]}" | grep -qxF -- "$file" || continue
    fi
    files+=("$file")
  done < <(acceptance_files | sort -u)
  [[ ${#files[@]} -eq 0 ]] && return 0
  diff_with_base "--numstat" "${files[@]}" | awk -F'\t' '$2 != "-" && $2 > 0 { print $3 "\t" $2 }'
}

# 게이트 "시험 보호": 막으면 0 과 STEP_OUTPUT(사유). 명령이 아닌 단계라 남길 전체 출력이 없다(STEP_LOG 를 비운다).
acceptance_guard_blocks() {  # acceptance_guard_blocks <id>
  local edits
  edits="$(acceptance_edits)"
  [[ -z "$edits" ]] && return 1
  STEP_LOG=""
  STEP_OUTPUT="인수 시험 파일의 기존 줄을 바꾸거나 지웠다: $(awk -F'\t' '{ printf "%s%s(−%s줄)", (NR > 1 ? ", " : ""), $1, $2 }' <<<"$edits")
시험은 구현자가 고치지 않는다 — 바꾼 줄을 되돌린다. 시험이 요구와 맞지 않거나 요구를 만족하는 어떤 구현으로도 통과할 수 없다고 보면 구현 지시의 인수 시험 규칙대로 이의를 남긴다(\`harness feature dispute $1 --reason …\`). 구현하지 않은 시험 주인이 판정한다."
  return 0
}
