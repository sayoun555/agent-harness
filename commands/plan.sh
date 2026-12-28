#!/usr/bin/env bash
#
# harness plan — 계획 도움(docs/design/plan-check.md).
#
#   check [--json]   기능마다 따지지 않은 열린 겉 동작의 갈래를 센다(토큰 0 · 막지 않음).
#                    따진 갈래 = 그 기능의 계획 결정(decisions, by: plan)의 kind + planChecked(따졌지만 정할 것 없음).
#                    빠진 갈래는 한 번 더 본다: 정할 것이 있으면 feature edit ID --decisions-json, 없으면 --plan-checked 갈래.
#
#   갈래: empty(처음 · 빈 상태) · format(표현) · after(동작 뒤) · order(순서 · 범위) · failure(실패 때) · placement(배치)
#   같은 규칙으로도 계획이 갈래를 빠뜨렸다 — jotai task-16 의 "빈 기록도 보이게" 를 네 번 중 한 번(research 18 · 19).
#   세기만 한다. 어느 기능에 어느 갈래가 해당하는지는 계획이 판단한다(막으면 "해당 없음" 을 기계적으로 채우게 된다, D2).
#
set -euo pipefail
source "$HARNESS_HOME/lib/common.sh"
source "$HARNESS_HOME/lib/cli.sh"
source "$HARNESS_HOME/lib/features.sh"
require_commands jq
project_is_plugged_in || die "$EXIT_CONFIG" "이 프로젝트에 하네스가 없다 (harness init)"
cd "$PROJECT_ROOT"

# 기능마다 빠진 갈래 → [{id, missing: [kind…]}] (원장 순서)
plan_gaps_json() {
  jq -c --argjson kinds "$(plan_kinds_json)" '
    [.features[] | . as $f
     | ([($f.decisions // [])[] | select(.by == "plan") | .kind // empty] + ($f.planChecked // [])) as $seen
     | {id: $f.id, missing: [$kinds[] | select(. as $k | $seen | index($k) | not)]}]' "$(features_file)"
}

cmd_check() {
  require_features_file
  local gaps total with
  gaps="$(plan_gaps_json)"
  total="$(jq 'length' <<<"$gaps")"
  with="$(jq '[.[] | select(.missing | length > 0)] | length' <<<"$gaps")"
  if has_flag --json "$@"; then
    jq -c --argjson total "$total" --argjson with "$with" '{total: $total, withGaps: $with, features: [.[] | select(.missing | length > 0)]}' <<<"$gaps"
    return 0
  fi
  if [[ "$total" -eq 0 ]]; then echo "계획 점검 — 원장에 기능이 없다(feature add 뒤에 돌린다)"; return 0; fi
  if [[ "$with" -eq 0 ]]; then echo "계획 점검 — 기능 ${total}개 모두 갈래를 다 따졌다"; return 0; fi
  echo "계획 점검 — 기능 ${total}개 중 ${with}개에 따지지 않은 갈래가 있다(막지 않는다)"
  local id kinds kind labels
  while IFS=$'\t' read -r id kinds; do
    labels=()
    for kind in $kinds; do labels+=("$(plan_kind_label "$kind")"); done
    printf -- '- %s: %s\n' "$id" "$(printf '%s\n' "${labels[@]}" | paste -sd '|' - | sed 's/|/ · /g')"
  done < <(jq -r '.[] | select(.missing | length > 0) | [.id, (.missing | join(" "))] | @tsv' <<<"$gaps")
  echo "빠진 갈래를 한 번 더 본다: 정할 것이 있으면 feature edit ID --decisions-json(kind 를 붙여), 없으면 feature edit ID --plan-checked 갈래"
}

case "${1:-}" in
  check) shift; cmd_check "$@" ;;
  *) die "$EXIT_USAGE" "사용: harness plan check [--json]" ;;
esac
