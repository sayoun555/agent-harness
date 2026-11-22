#!/usr/bin/env bash
#
# harness human — 사람 작업. 루프가 하지 않는 일(사람이 줘야 하는 산출물 · 검수 · 실측 · 라벨)이다(현장 보고 O8).
#
#   list [--json]                         열린 사람 작업과 막고 있는 기능 (--all 이면 끝난 것도)
#   add ID --task 내용 [--blocks a,b] [--design 문서]
#                                         사람 작업을 넣는다. 막는 기능은 그 작업이 끝날 때까지 루프가 고르지 않는다
#   done ID [--note 메모]                  끝냈다 — 막고 있던 기능이 풀려 루프가 이어서 고른다
#
#   설계 문서의 "사람 작업" 표는 design import 가 같은 방식으로 넣는다. 기록은 원장의 humanTasks 와
#   기능의 waitsFor 에 남는다(원장은 직접 편집하지 않는다). 보고서 · 세션 요약의 "사람이 할 일" 에 나온다.
#
set -euo pipefail
source "$HARNESS_HOME/lib/common.sh"
source "$HARNESS_HOME/lib/cli.sh"
source "$HARNESS_HOME/lib/trace.sh"
source "$HARNESS_HOME/lib/features.sh"
require_commands jq
project_is_plugged_in || die "$EXIT_CONFIG" "이 프로젝트에 하네스가 없다 (harness init)"
cd "$PROJECT_ROOT"

cmd_list() {
  local all=false
  has_flag --all "$@" && all=true
  if has_flag --json "$@"; then
    jq -c --argjson all "$all" '[(.humanTasks // [])[] | select($all or .status == "open")]' "$(features_file)"
    return 0
  fi
  jq -r --argjson all "$all" '
    [(.humanTasks // [])[] | select($all or .status == "open")]
    | if length == 0 then "사람 작업: 없음"
      else .[] | "- \(.id) [\(.status)] \(.task)" + (if (.blocks // []) | length > 0 then " — 막는 기능: \(.blocks | join(", "))" else "" end)
                 + (if .status == "done" then " (\(.doneAt // "")\(if (.note // "") != "" then " · \(.note)" else "" end))" else "" end)
      end' "$(features_file)"
}

cmd_add() {
  local id="${1:-}" task blocks problem; shift || true
  task="$(flag_value --task "$@")"
  [[ -n "$id" && "$id" != --* && -n "$task" ]] || die "$EXIT_USAGE" "사용: harness human add ID --task 내용 [--blocks 기능,기능] [--design 문서]"
  blocks="$(split_commas "$(flag_value --blocks "$@")" | lines_to_json)"
  problem="$(human_task_problem "$id" "$blocks")"
  [[ -z "$problem" ]] || die "$EXIT_USAGE" "$problem"
  add_human_task "$id" "$task" "$blocks" "$(flag_value --design "$@")"
  trace_add human-task "$(jq -cn --arg id "$id" --arg t "$task" --argjson b "$blocks" '{task: $id, result: "open", note: $t, blocks: $b}')"
  echo "🙋 사람 작업 추가: $id$( [[ "$blocks" == "[]" ]] || echo " — 끝날 때까지 기다리는 기능: $(jq -r 'join(", ")' <<<"$blocks")")"
}

cmd_done() {
  local id="${1:-}" note status unblocked; shift || true
  note="$(flag_value --note "$@")"
  [[ -n "$id" && "$id" != --* ]] || die "$EXIT_USAGE" "사용: harness human done ID [--note 메모]"
  status="$(human_task_status "$id")"
  [[ -n "$status" ]] || die "$EXIT_USAGE" "그런 사람 작업이 없다: $id (harness human list)"
  [[ "$status" == open ]] || die "$EXIT_USAGE" "이미 끝낸 사람 작업이다: $id"
  # 막고 있던 기능 가운데 이 작업만 기다리던 것 — 루프가 이어서 고를 수 있다
  unblocked="$(jq -r --arg id "$id" '[.features[] | select((.waitsFor // []) == [$id]) | .id] | join(", ")' "$(features_file)")"
  json_update "$(features_file)" '
    (.humanTasks[] | select(.id == $id)) |= (. + {status: "done", doneAt: $now} + (if $note == "" then {} else {note: $note} end))
    | .features |= map(if (.waitsFor // []) | index($id) then (.waitsFor -= [$id]) | (if (.waitsFor | length) == 0 then del(.waitsFor) else . end) else . end)' \
    --arg id "$id" --arg now "$(utc_now)" --arg note "$note"
  trace_add human-task "$(jq -cn --arg id "$id" --arg n "$note" '{task: $id, result: "done"} + (if $n == "" then {} else {note: $n} end)')"
  echo "✅ 사람 작업 끝: $id${unblocked:+ — 풀린 기능: $unblocked}"
}

require_features_file
case "${1:-list}" in
  list) shift || true; cmd_list "$@" ;;
  add)  shift; cmd_add "$@" ;;
  done) shift; cmd_done "$@" ;;
  *)    die "$EXIT_USAGE" "사용: harness human <list|add|done>" ;;
esac
