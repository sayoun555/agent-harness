#!/usr/bin/env bash
#
# feature 시험 이의 — dispute · settle. commands/feature.sh 가 source 한다.
#   설계: docs/design/acceptance-disputes.md
#
#   왜: 구현자는 인수 시험을 고치지 않는다(게이트 "시험 보호", lib/acceptance.sh). 그러면 시험이 정말 틀렸을 때 갈 곳이 있어야 한다.
#   판단 대기(feature ask)는 사람이 답해도 다음 구현자가 시험을 고칠 수 없어 막다른 길이었다 — f06 은 통과할 수 없는 task-19 시험에
#   판단 대기로 남아 뒤 기능까지 잃었다(docs/research/harness-comparison/14). 이의는 그 기능만 멈추고, 구현하지 않은 시험 주인이 판정한다.
#

# 이의를 누가 판정하나: 시험 주인이 이미 한 번 지켰거나(같은 다툼) 판정이 둘 이상 쌓였으면 사람(D6 — 핑퐁을 막는다).
#   loop.decisions: ask 면 처음부터 사람(사람이 정하는 운용).
dispute_waiting_for() {  # dispute_waiting_for <id> → owner | human
  local upheld count
  upheld="$(jq -r --arg id "$1" '[.features[] | select(.id == $id) | (.disputes // [])[] | select(.verdict == "uphold")] | length' "$(features_file)")"
  count="$(jq -r --arg id "$1" '[.features[] | select(.id == $id) | (.disputes // [])[]] | length' "$(features_file)")"
  if [[ "$upheld" -gt 0 || "$count" -ge 2 || "$(cfg '.loop.decisions // "assume"')" == ask ]]; then echo human; else echo owner; fi
}

# 구현자가 인수 시험이 요구와 맞지 않거나 어떤 구현으로도 통과할 수 없다고 본다.
#   acceptance 를 지금 한 번 돌려 실패 출력을 남긴다 — 시험 주인에게 주는 객관적 근거이고(D2: 구현자의 사유는 주지 않는다),
#   통과하는 시험에 이의할 까닭은 없다. 돌리기 전에 인수 시험 파일의 바꾼 줄을 되돌린다 — 원래 시험으로 실패해야 이의다.
cmd_dispute() {
  local id="${1:-}"; shift || true
  local reason waiting files edited failure
  reason="$(flag_value --reason "$@")"
  [[ -n "$id" && -n "$reason" ]] || die "$EXIT_USAGE" "사용: feature dispute ID --reason \"어느 단언이 · 왜 요구와 맞지 않거나 통과할 수 없는지\""
  require_features_file; require_feature "$id"
  require_status "$id" "$STATUS_PENDING"
  require_sole_owner "$id"
  scope_of "$id"
  edited="$(acceptance_edits | cut -f1)"
  if [[ -n "$edited" ]]; then
    local restore=()
    while IFS= read -r file; do [[ -n "$file" ]] && restore+=("$file"); done <<<"$edited"
    restore_from_base "${restore[@]}"
    echo "↩️ 인수 시험 파일의 바꾼 줄을 되돌렸다: $(paste -sd, - <<<"$edited" | sed 's/,/, /g')" >&2
  fi
  if run_locked_step "$(feature_field "$id" acceptance)"; then
    drop_step_log
    die "$EXIT_USAGE" "$id 의 acceptance 가 지금 통과한다 — 이의할 것이 없다. feature verify 로 이어 간다"
  fi
  local not_run
  not_run="$(step_did_not_run_reason)"
  [[ -z "$not_run" ]] || { drop_step_log; die "$EXIT_USAGE" "$id 의 acceptance 가 돌지 않아 이의의 근거가 없다 — $not_run"; }
  drop_step_log
  failure="$(tail -n 60 <<<"$STEP_OUTPUT")"
  # 출력 없이 실패하는 acceptance(grep -q)는 빈 근거가 된다 — 게이트(fail_gate)처럼 종료 코드를 남긴다(워크플로우 문서 예시를 돌리다 찾음)
  [[ -z "${failure//[[:space:]]/}" ]] && failure="(명령이 아무것도 출력하지 않고 종료 코드 ${STEP_CODE:-?} 로 끝났다)"
  files="$(acceptance_files "$id" | lines_to_json)"
  waiting="$(dispute_waiting_for "$id")"
  set_feature_fields "$id" "$(jq -cn --arg r "$reason" --arg at "$(utc_now)" --arg head "$(current_head)" --arg f "$failure" \
    --argjson files "$files" --arg w "$waiting" \
    '{dispute: {reason: $r, at: $at, head: $head, failure: $f, files: $files, waitingFor: $w}}')"
  set_aside_changes "$id" "$STATUS_DISPUTED"
  set_feature_fields "$id" '{"status":"disputed"}'
  trace_add dispute "$(jq -cn --arg id "$id" --arg w "$waiting" --arg r "$reason" '{feature: $id, waitingFor: $w, reason: $r}')"
  local who="시험 주인이 판정한다"
  [[ "$waiting" == human ]] && who="사람이 판정한다 — 이미 한 번 판정받은 다툼이거나 사람이 정하는 운용(loop.decisions: ask)"
  emit "$(json_mode_of "$@")" "$(result_json "$id" disputed "$reason")" \
    "⚖️ dispute $id → disputed ($who). 이 시도의 변경은 보관됐다 — 판정 뒤 다음 구현이 되살린다. 다음 기능으로 간다"
}

# 이 기능의 인수 시험 파일 가운데 기준과 달라진 것 → 한 줄씩(지운 파일 포함)
dispute_changed_tests() {  # dispute_changed_tests <id>
  local files=() file
  while IFS= read -r file; do [[ -n "$file" ]] && files+=("$file"); done < <(acceptance_files "$1")
  [[ ${#files[@]} -eq 0 ]] && return 0
  diff_with_base "--name-only" "${files[@]}"
}

# 판정을 남긴다. fix: 시험 주인이 고친 인수 시험 파일만 받아들인다(커밋 · 기준선). uphold: 시험은 그대로, 구현을 시험에 맞춘다.
#   human: 사람에게 넘긴다(이의는 열린 채로). 시험 주인은 구현하지 않은 에이전트다 — 구현자는 이 명령을 부르지 못한다(commands/hook.sh).
#   인수 시험 파일 밖의 변경은 건드리지 않는다 — 시험 주인의 것이 아니다.
cmd_settle() {
  local id="${1:-}"; shift || true
  local verdict reason question changed json files_json reason_text
  verdict="$(flag_value --verdict "$@")"; reason="$(flag_value --reason "$@")"; question="$(flag_value --question "$@")"
  [[ -n "$id" && "$verdict" =~ ^(fix|uphold|human)$ && -n "$reason" ]] \
    || die "$EXIT_USAGE" "사용: feature settle ID --verdict fix|uphold|human --reason 이유 [--question 사람에게 물을 것]"
  require_features_file; require_feature "$id"
  require_status "$id" "$STATUS_DISPUTED"
  json="$(json_mode_of "$@")"
  changed="$(dispute_changed_tests "$id")"
  files_json="$(lines_to_json <<<"$changed")"
  local paths=()
  while IFS= read -r file; do [[ -n "$file" ]] && paths+=("$file"); done <<<"$changed"

  case "$verdict" in
    fix)
      [[ ${#paths[@]} -gt 0 ]] || die "$EXIT_USAGE" "$id 의 인수 시험 파일이 기준과 같다 — fix 는 시험 파일을 고친 뒤에 남긴다(지킬 거면 --verdict uphold)"
      if auto_commit_enabled; then
        local log
        log="$(temp_file)"
        git commit -q -m "test($id): 시험 주인이 인수 시험을 고침 — $reason" -- "${paths[@]}" > "$log" 2>&1 \
          || { cat "$log" >&2; rm -f "$log"; die "$EXIT_CONFIG" "$id 의 고친 시험을 커밋하지 못했다 — 원장을 그대로 두었다"; }
        rm -f "$log"
      else
        baseline_save "${paths[@]}" || die "$EXIT_CONFIG" "$id 의 고친 시험을 기준선에 담지 못했다: $BASELINE_ERROR"
      fi
      reason_text="시험 주인이 인수 시험을 고쳤다($(paste -sd, - <<<"$changed" | sed 's/,/, /g')): $reason — 보관된 구현을 되살려 고친 시험으로 다시 확인한다"
      settle_record "$id" fix "$reason" "$files_json"
      set_feature_fields "$id" "$(jq -cn --arg p "$reason_text" '{status: "pending", lastFailure: $p, lastFailureDetail: "", lastFailureFingerprint: ""}')"
      ;;
    uphold)
      [[ ${#paths[@]} -gt 0 ]] && restore_from_base "${paths[@]}"
      settle_record "$id" uphold "$reason" "$files_json"
      # 시도 하나를 쓴 것으로 센다 — 이의가 시도를 공짜로 늘리는 길이 되지 않게. 한도에 닿으면 막힘(record_failure 가 정한다)
      record_failure "$id" "시험 주인이 시험을 지켰다: $reason — 시험은 바꾸지 않는다. 구현을 시험에 맞춘다(같은 이의를 다시 하면 사람에게 간다)" "" >/dev/null
      ;;
    human)
      [[ ${#paths[@]} -gt 0 ]] && restore_from_base "${paths[@]}"
      json_update "$(features_file)" '
        (.features[] | select(.id == $id)) |= (.dispute = ((.dispute // {}) + {waitingFor: "human", ownerReason: $r} + (if $q != "" then {question: $q} else {} end)))' \
        --arg id "$id" --arg r "$reason" --arg q "$question"
      trace_add settle "$(jq -cn --arg id "$id" --arg r "$reason" '{feature: $id, verdict: "human", reason: $r}')"
      emit "$json" "$(result_json "$id" disputed "$reason")" "🙋 settle $id → 사람이 판정한다: ${question:-$reason}"
      return 0
      ;;
  esac
  trace_add settle "$(jq -cn --arg id "$id" --arg v "$verdict" --arg r "$reason" --argjson f "$files_json" '{feature: $id, verdict: $v, reason: $r, files: $f}')"
  emit "$json" "$(result_json "$id" "settled-$verdict" "$reason")" \
    "⚖️ settle $id: $verdict → $(feature_field "$id" status) (다음 구현이 보관된 시도를 되살려 이어 간다)"
}

# 판정한 이의를 기록으로 옮기고 열린 이의를 지운다
settle_record() {  # settle_record <id> <verdict> <이유> <파일 JSON 배열>
  json_update "$(features_file)" '
    (.features[] | select(.id == $id)) |=
      (.disputes = ((.disputes // []) + [{reason: (.dispute.reason // ""), verdict: $v, ownerReason: $r, files: $f, at: $at, head: $head}])
       | del(.dispute))' \
    --arg id "$1" --arg v "$2" --arg r "$3" --argjson f "$4" --arg at "$(utc_now)" --arg head "$(current_head)"
}
