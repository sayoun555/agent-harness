#!/usr/bin/env bash
#
# feature 판정 — verify(결정론 게이트) · review(독립 검증 기록) · reject · audit. commands/feature.sh 가 source 한다.
#

# 실패한 단계 이름과 요약을 FAILED_STEP / FAILED_DETAIL 에 남긴다.
FAILED_STEP=""
FAILED_DETAIL=""
FAILED_LOG=""     # 실패한 단계의 전체 출력(.harness/runs/gate/<기능>.log). 크기 초과처럼 명령이 아닌 단계면 빈 값
GATE_FEATURE=""   # run_gates 가 정한다 — 전체 출력을 그 기능 이름으로 남긴다

# 요약(끝 몇십 줄) 뒤에 전체 출력 경로를 붙인다 — 구현자 지시문 · 사람이 보는 출력 · JSON 결과가 모두 이 요약을 쓴다.
#   경로를 끝 줄에 두는 것은 사람이 출력을 tail 로 줄여 보아도 남게 하려는 것이다(현장 보고 X2 는 tail -3 으로 보았다).
#   명령이 아무것도 내지 않고 실패하면(grep -q 로 쓴 acceptance 가 흔하다) 빈 로그를 남기지 않고 종료 코드를 사유로 쓴다 —
#   빈 요약 + 빈 로그 경로만 넘기면 다음 구현자가 무엇이 틀렸는지 모른다(워크플로우 문서의 실제 예시를 돌리다 보았다).
fail_gate() {  # fail_gate <단계> → 1
  FAILED_STEP="$1"
  FAILED_DETAIL="$STEP_OUTPUT"
  if [[ -n "$STEP_LOG" && -z "$(tr -d '[:space:]' < "$STEP_LOG")" ]]; then
    FAILED_DETAIL="(명령이 아무것도 출력하지 않고 종료 코드 ${STEP_CODE:-?} 로 끝났다)"
    drop_step_log; FAILED_LOG=""
    return 1
  fi
  FAILED_LOG="$(keep_step_log "${GATE_FEATURE:-gate}")"
  [[ -n "$FAILED_LOG" ]] && FAILED_DETAIL+=$'\n'"(전체 출력: $FAILED_LOG)"
  return 1
}

# 실패 trace 에 전체 출력 경로를 싣는다 (없으면 그대로)
with_failed_log() { jq -c --arg log "$FAILED_LOG" 'if $log != "" then . + {log: $log} else . end'; }

# rules.sizePolicy 가 block-growth 면, 이번 변경으로 한도를 넘은 파일이 게이트를 막는다 (기본 warn: 검증 컨텍스트에만).
#   워크스페이스 프로젝트면 한도와 정책을 파일마다 그 파일의 설정에서 읽는다.
size_blocks_gate() {
  local grown
  has_workspaces || [[ "$(cfg '.rules.sizePolicy')" == "block-growth" ]] || return 1
  grown="$(grown_oversized_files ${SCOPE[@]+"${SCOPE[@]}"} | awk -F'\t' '$5 == "block-growth"')"
  [[ -z "$grown" ]] && return 1
  STEP_OUTPUT="$(describe_grown_oversized <<<"$grown")"
}

# 빌드·테스트는 빌드 잠금 안에서 돈다. 같은 트리의 다른 에이전트와 빌드 도구가 충돌하지 않게.
run_locked_step() { run_step "bash \"$HARNESS_HOME/commands/lock.sh\" run -- bash -c $(printf '%q' "$1")"; }

# 단계 이름: 루트는 그대로, 워크스페이스는 "컴파일(web)" — 같은 실패의 반복 판정이 워크스페이스마다 갈린다
step_label() { if [[ "$2" == "$ROOT_WORKSPACE" ]]; then echo "$1"; else echo "$1($2)"; fi; }   # step_label <단계> <이름|->

# 워크스페이스의 빌드 명령을 그 폴더에서 돌린다. 설정이 비면 건너뛴다.
run_build_step() {  # run_build_step <이름|-> <build 키> <단계> → 실패면 1 (FAILED_STEP)
  local command
  command="$(workspace_build_command "$1" "$2")"
  [[ -z "$command" ]] && return 0
  run_locked_step "$command" && return 0
  fail_gate "$(step_label "$3" "$1")"
}

# 게이트는 이 기능의 워크스페이스(FEATURE_WORKSPACES = 선언 ∪ 건드린 곳)마다 돈다. 워크스페이스가 없으면 루트 하나다.
#   크기 → check(바뀐 파일) → 워크플로우 문서(쓰는 기능만) → 컴파일(워크스페이스마다, 그 폴더에서) → 포맷(워크스페이스마다) → 테스트 약화(전체, 워크스페이스별 패턴)
#   → 시험 보호(인수 시험 파일의 기존 줄을 바꿨나, lib/acceptance.sh) → acceptance(저장소 루트에서 한 번) → 재현(버그 수정만) → 실행 렌즈(runtime.enabled 인 워크스페이스마다).
#   처음 실패에서 멈춘다. 시험 보호는 acceptance 앞이다 — 바뀐 시험으로 acceptance 를 돌리기 전에 멈춘다(docs/design/acceptance-disputes.md).
run_gates() {  # run_gates <id> → 0 이면 모두 통과
  local id="$1" acceptance guard workspace
  GATE_FEATURE="$id"; FAILED_LOG=""
  acceptance="$(feature_field "$id" acceptance)"
  scope_of "$id"
  load_feature_workspaces "$id"
  guard="bash \"$HARNESS_HOME/commands/test-guard.sh\""
  [[ ${#SCOPE[@]} -gt 0 ]] && guard="$guard -- $(printf '%q ' "${SCOPE[@]}")"

  if size_blocks_gate; then fail_gate "크기 초과"; return; fi
  # 결정론 check(stub · 비밀값 · 금지 패턴) — 훅은 Edit · Write 에만 걸려, 구현자가 셸로 쓴 파일(cat > … <<EOF)은 거치지 않고
  #   기록됐다(현장 보고 Z3, 한 루프에 33번). 범위가 있으면 그 파일만, 없으면 기준 대비 바뀐 파일(이때는 소유자가 이 기능 하나다).
  #   차단 항목에서만 실패하고 경고는 지나간다 — 훅 · git 훅과 같은 기준이다.
  run_step "bash \"$HARNESS_HOME/commands/check.sh\"$([[ ${#SCOPE[@]} -gt 0 ]] && printf ' %q' "${SCOPE[@]}")" \
    || { fail_gate "check"; return; }
  # 워크플로우 문서(flowDocs.enabled 이고 설계에 처리 흐름이 있는 기능) — 정의 · 그림이 최신인지 · 문서의 절 · 단계 번호.
  #   몇 초짜리라 빌드 앞에 둔다. 내용이 코드와 맞는지는 검증자가 대조표 DOC 로 본다(docs/design/flow-docs.md).
  set_feature_flow_doc_scope "$id"
  if [[ "$FLOW_DOC_NEEDED" == yes ]]; then
    run_step "bash \"$HARNESS_HOME/commands/flow.sh\" check $(printf '%q' "$id")" || { fail_gate "워크플로우 문서"; return; }
  fi
  for workspace in "${FEATURE_WORKSPACES[@]}"; do run_build_step "$workspace" compileCommand "컴파일" || return; done
  for workspace in "${FEATURE_WORKSPACES[@]}"; do run_build_step "$workspace" formatCheckCommand "포맷" || return; done
  run_step "$guard" || { fail_gate "테스트 약화"; return; }
  if acceptance_guard_blocks "$id"; then fail_gate "시험 보호"; return; fi
  run_locked_step "$acceptance" || { fail_gate "acceptance"; return; }
  # 버그 수정이면 고친 코드를 빼고 같은 명령을 한 번 더 — 실패해야 버그를 잡는 시험이다(lib/reproduction.sh). acceptance 뒤인 까닭:
  #   고친 뒤에도 떨어지면 재현을 볼 것 없이 다시 고쳐야 한다. 시험을 두 번 도는 것은 통과할 때만이다.
  if reproduction_blocks "$id"; then fail_gate "재현"; return; fi
  for workspace in "${FEATURE_WORKSPACES[@]}"; do
    [[ "$(workspace_cfg "$workspace" '.build.testCommandWhen')" == "verify" ]] || continue
    run_build_step "$workspace" testCommand "테스트" || return
  done
  for workspace in "${FEATURE_WORKSPACES[@]}"; do
    ( use_workspace "$workspace"; runtime_enabled ) || continue
    run_locked_step "bash \"$HARNESS_HOME/commands/run.sh\" $(printf '%q' "$id")$(runtime_workspace_flag "$workspace")" \
      || { fail_gate "$(step_label "실행 확인" "$workspace")"; return; }
  done
  return 0
}

# 보안 표시 안전망 — 표시 없는 기능이 보안 파일(review.securityGlobs)을 바꿨으면 보안 대상으로 표시한다.
#   설계가 보안 칸을 빠뜨려도 인증 · 결제 같은 변경은 보안 기준으로 검증받는다(docs/design/security-criteria.md R4).
#   사람 승인용 riskGlobs 는 쓰지 않는다 — 마이그레이션처럼 보안과 무관한 것이 섞여 있다.
#   범위가 있으면 그 파일만, 없으면 바뀐 파일(이때 소유자는 이 기능 하나다) — 게이트의 check 와 같은 대상이다.
mark_security_by_risk() {  # mark_security_by_risk <id> <json-mode>
  [[ "$(feature_security_state "$1")" == yes ]] && return 0
  local risky
  risky="$(security_changed_files ${SCOPE[@]+"${SCOPE[@]}"} | awk 'NF' | paste -sd ',' - | sed 's/,/, /g')"
  [[ -z "$risky" ]] && return 0
  set_feature_fields "$1" "$(jq -cn --arg r "$risky" '{security: {by: "보안 파일", reason: $r}}')"
  local notice="🔒 $1: 보안 파일($risky)을 바꿔 보안 대상으로 표시했다 — 검증 대조표에 보안 기준이 들어간다"
  if [[ "$2" -eq 1 ]]; then echo "$notice" >&2; else echo "$notice"; fi
}

# 루프 안의 게이트가 통과할 때, 루프를 시작한 뒤 판정 기준이 바뀌었으면 그 기능에 적는다 — 검증자 문맥 · 보고서에 보인다.
#   막지는 않는다(lib/record.sh "루프 중 판정 기준 변경"). 루프 밖(사람이 직접 verify)은 보지 않는다 — 사본은 루프 시작 때의 것이다.
note_rules_changed_in_loop() {  # note_rules_changed_in_loop <id> <json-mode>
  in_harness_loop || { clear_feature_field "$1" rulesChanged; return 0; }
  local changes
  changes="$(rules_changed_since_loop_start "$1")"
  if [[ -z "$changes" ]]; then clear_feature_field "$1" rulesChanged; return 0; fi
  set_feature_fields "$1" "$(jq -cn --arg c "$changes" '{rulesChanged: $c}')"
  trace_add rules-changed "$(jq -cn --arg id "$1" --arg c "${changes:0:300}" '{feature: $id, changes: $c}')"
  local notice="⚠️ $1: 루프를 시작한 뒤 판정 기준이 바뀌었다 — 검증자 문맥 · 보고서에 싣는다"
  if [[ "$2" -eq 1 ]]; then echo "$notice" >&2; else echo "$notice"; fi
}

runtime_workspace_flag() { [[ "$1" == "$ROOT_WORKSPACE" ]] || printf ' --workspace %q' "$1"; }   # runtime_workspace_flag <이름|->

# 통과 결과. 워크스페이스 프로젝트면 게이트가 돈 워크스페이스(선언 ∪ 건드린 곳)도 싣는다 — 루프가 검증 지시(MCP)를 고른다.
verify_pass_json() {  # verify_pass_json <id>
  local json
  json="$(result_json "$1" pass "모든 게이트 통과")"
  has_workspaces || { printf '%s\n' "$json"; return 0; }
  jq -c --argjson ws "$(printf '%s\n' "${FEATURE_WORKSPACES[@]}" | lines_to_json)" '. + {workspaces: $ws}' <<<"$json"
}

cmd_verify() {
  local id="${1:-}"; shift || true
  [[ -n "$id" ]] || die "$EXIT_USAGE" "사용: feature verify ID"
  require_features_file; require_feature "$id"
  require_status "$id" "$STATUS_PENDING" "$STATUS_VERIFIED"
  require_sole_owner "$id"
  local json_mode status reason
  json_mode="$(json_mode_of "$@")"
  clear_feature_field "$id" recheck   # 게이트부터 다시 확인하는 것은 한 번 — 실패하면 반려 사유를 들고 구현한다
  absorb_accepted_into_baseline >/dev/null   # 하네스 밖에서 커밋된 파일 · 통과 기능이 검증한 내용은 이 기능의 변경이 아니다

  if run_gates "$id"; then
    rm -f "$(verdict_file_for "$id")"   # 앞 시도의 대조표 — 이번 검증자가 쓰지 않으면 낡은 판정이 제출된다
    set_feature_fields "$id" "$(jq -cn --arg c "$(change_fingerprint "$id")" \
      '{status: "verified", repeats: 0, lastFailure: "", lastFailureDetail: "", lastFailureFingerprint: "", verifiedChange: $c}')"
    trace_add verify "$(jq -cn --arg id "$id" '{feature: $id, result: "pass"}')"
    emit "$json_mode" "$(verify_pass_json "$id")" "✅ verify $id: 통과 → verified (다음: 독립 검증)"
    mark_security_by_risk "$id" "$json_mode"
    note_rules_changed_in_loop "$id" "$json_mode"
    set_criteria_scope "${FEATURE_WORKSPACES[@]}"
    set_feature_security_scope "$id"
    [[ "$json_mode" -eq 0 ]] && criteria_change_notice "$id" >&2
    return 0
  fi

  reason="$FAILED_STEP 실패"
  status="$(record_failure "$id" "$reason" "$FAILED_DETAIL")"
  set_aside_if_blocked "$id" "$status"
  trace_add verify "$(jq -cn --arg id "$id" --arg step "$FAILED_STEP" --arg status "$status" --arg detail "${FAILED_DETAIL:0:300}" \
    '{feature: $id, result: "fail", step: $step, status: $status, detail: $detail}' | with_failed_log)"
  emit "$json_mode" "$(result_json "$id" fail "$reason" "$FAILED_DETAIL")" \
    "⛔ verify $id: $reason → $status"$'\n'"$FAILED_DETAIL"
  return "$EXIT_GATE_FAILED"
}

# ── 독립 검증 기록 ───────────────────────────────────────────────────
# 검증자(구현하지 않은 에이전트)의 판정을 원장에 남긴다. 기록(record)은 reviewed 에서만 할 수 있다.
#   에이전트는 대조표(--verdict-json · --verdict-file)를 낸다. 승인·반려는 하네스가 대조표로 정한다(lib/verdict.sh).
#   --approve · --reject 는 사람이 직접 판정할 때 쓴다.
# 대조표로 판정했으면 기준별 결과(지킴 · 어김 · 해당 없음)를 trace 에 같이 남긴다.
#   보고서가 이것으로 늘 해당 없는 프로젝트 기준을 찾아 정리를 제안한다. 사람이 직접 판정하면 비어 있다.
REVIEW_CHECKS='{}'

approve_review() {  # approve_review <id> <json-mode> <reason>
  local id="$1" reason="${3:-승인}"
  set_feature_fields "$id" "$(jq -cn --arg r "$reason" --arg c "$(change_fingerprint "$id")" \
    '{status: "reviewed", reviewNote: $r, reviewedChange: $c}')"
  trace_add review "$(jq -cn --arg id "$id" --arg r "$reason" --argjson c "$REVIEW_CHECKS" '{feature: $id, result: "approve", reason: $r} + $c')"
  emit "$2" "$(result_json "$id" approve "$reason")" "✅ review $id: 승인 → reviewed (다음: record)"
}

reject_review() {  # reject_review <id> <json-mode> <reason>
  local id="$1" reason="$3" status
  status="$(record_failure "$id" "리뷰 반려: $reason" "")"
  set_aside_if_blocked "$id" "$status"
  trace_add review "$(jq -cn --arg id "$id" --arg status "$status" --arg reason "$reason" --argjson c "$REVIEW_CHECKS" \
    '{feature: $id, result: "reject", status: $status, reason: $reason} + $c')"
  emit "$2" "$(result_json "$id" reject "리뷰 반려: $reason")" "↩️ review $id: 반려 → $status"
}

verdict_from_args() {  # verdict_from_args <args...> → 대조표 JSON (없으면 빈 출력)
  local file
  file="$(flag_value --verdict-file "$@")"
  if [[ -n "$file" ]]; then
    [[ -f "$file" ]] || die "$EXIT_USAGE" "대조표 파일이 없다: $file — 검증자가 저장하지 않았다"
    cat "$file"; return
  fi
  flag_value --verdict-json "$@"
}

# 표준 자리(.harness/verdicts/<id>.json)의 대조표로 제출했으면 지운다 — 판정과 대조표는 원장에 남았다
forget_submitted_verdict() {  # forget_submitted_verdict <id> <args...>
  local id="$1" file; shift
  file="$(flag_value --verdict-file "$@")"
  [[ -n "$file" && -f "$file" ]] || return 0
  [[ "$(canonical_path "$file")" == "$(canonical_path "$(verdict_file_for "$id")")" ]] && rm -f "$file"
  return 0
}

# 대조표를 판정하고(VERDICT_DECISION · VERDICT_REASON) 기록할 칸(REVIEW_CHECKS)과 lastReview 를 남긴다
judge_checklist() {  # judge_checklist <id> <대조표>
  local id="$1" verdict="$2"
  set_feature_criteria_scope "$id"   # 검증 프롬프트의 대조표 항목과 같은 범위 (lib/workspaces.sh)
  evaluate_verdict "$verdict"
  # 후속 과제(followUps)는 판정에 들어가지 않는다. 기록에 남겨 보고서의 "후속 과제" 에 모은다 — 요약 글에 묻히지 않게(현장 보고 M)
  valid_verdict_shape "$verdict" && REVIEW_CHECKS="$(jq -c '(.checks | {kept: [.[] | select(.result == "kept") | .id],
    violated: [.[] | select(.result == "violated") | .id], na: [.[] | select(.result == "na") | .id]})
    + ([(.followUps // [])[]? | objects | select((.note // "") != "") | {area: (.area // ""), note}]
       | if length == 0 then {} else {followUps: .} end)' <<<"$verdict")"
  hand_over_follow_ups "$id"
  set_feature_fields "$id" "$(jq -cn --arg v "$verdict" '{lastReview: (try ($v | fromjson) catch $v)}')"
}

review_by_checklist() {  # review_by_checklist <id> <json-mode> <대조표>
  judge_checklist "$1" "$3"
  if [[ "$VERDICT_DECISION" == approve ]]; then approve_review "$1" "$2" "$VERDICT_REASON"
  else reject_review "$1" "$2" "$VERDICT_REASON"; fi
}

# 경량 모드의 묶음 검증: 검토 전(unreviewed)으로 기록된 기능. 코드는 이미 기준에 있다.
#   승인 — 검토 전 표시를 지운다. 반려 — 시도로 세고 다시 연다(pending, 반려 사유가 다음 구현 지시문에 들어간다).
#   보관할 변경은 없다(기록됐다). 다시 연 기능을 다음 구현자가 고쳐 다시 기록하면 다음 루프 끝에 다시 본다.
review_recorded() {  # review_recorded <id> <json-mode> <args...>
  local id="$1" json_mode="$2" verdict reason status; shift 2
  verdict="$(verdict_from_args "$@")"
  if [[ -n "$verdict" ]]; then
    judge_checklist "$id" "$verdict"
    forget_submitted_verdict "$id" "$@"
  elif has_flag --approve "$@"; then VERDICT_DECISION=approve; VERDICT_REASON="$(flag_value --reason "$@")"
  elif has_flag --reject "$@"; then
    VERDICT_DECISION=reject; VERDICT_REASON="$(flag_value --reason "$@")"
    [[ -n "$VERDICT_REASON" ]] || die "$EXIT_USAGE" "반려에는 --reason 이 필요하다"
  else die "$EXIT_USAGE" "--verdict-json · --verdict-file · --approve · --reject 중 하나가 필요하다"; fi
  reason="${VERDICT_REASON:-승인}"
  if [[ "$VERDICT_DECISION" == approve ]]; then
    clear_feature_field "$id" unreviewed; clear_feature_field "$id" recordedChange
    trace_add review "$(jq -cn --arg id "$id" --arg r "$reason" --argjson c "$REVIEW_CHECKS" '{feature: $id, result: "approve", reason: $r, recorded: true} + $c')"
    emit "$json_mode" "$(result_json "$id" approve "$reason")" "✅ review $id: 승인 — 검토 전 기록을 확인했다"
    return 0
  fi
  status="$(record_failure "$id" "리뷰 반려(기록 뒤 검증): $reason" "")"
  clear_feature_field "$id" unreviewed; clear_feature_field "$id" recordedChange
  trace_add review "$(jq -cn --arg id "$id" --arg status "$status" --arg reason "$reason" --argjson c "$REVIEW_CHECKS" \
    '{feature: $id, result: "reject", status: $status, reason: $reason, recorded: true} + $c')"
  emit "$json_mode" "$(result_json "$id" reject "리뷰 반려: $reason")" "↩️ review $id: 반려 — 기록한 기능을 다시 연다 → $status"
}

# 검토 전으로 기록된 기능을 대조표 파일(.harness/verdicts/<id>.json)로 한꺼번에 판정한다 — 루프 끝 묶음 검증의 제출
cmd_review_batch() {  # [--ids a,b] — 그 기능만 제출한다(나눈 묶음 검증, context-budget R4). 없으면 검토 전 전부
  local id results='[]' reply only
  require_features_file
  only=",$(flag_value --ids "$@"),"
  while IFS= read -r id; do
    [[ -z "$id" ]] && continue
    [[ "$only" == ",," || "$only" == *",$id,"* ]] || continue
    if [[ ! -f "$(verdict_file_for "$id")" ]]; then
      results="$(jq -c --arg id "$id" '. + [{id: $id, result: "missing"}]' <<<"$results")"; continue
    fi
    reply="$( ( review_recorded "$id" 1 --verdict-file "$(verdict_file_for "$id")" ) 2>/dev/null | tail -n 1)"
    jq -e 'type == "object"' <<<"$reply" >/dev/null 2>&1 || reply='{"result":"error","reason":"대조표를 판정하지 못했다"}'
    results="$(jq -c --arg id "$id" --argjson r "$reply" '. + [{id: $id, result: ($r.result // "error"), reason: ($r.reason // "")}]' <<<"$results")"
  done < <(unreviewed_ids)
  emit "$(json_mode_of "$@")" "$(jq -c '{result: "ok", reviews: .}' <<<"$results")" \
    "$(jq -r 'if length == 0 then "검토 전 기능이 없다" else .[] | "\(.id): \(.result)" + (if .reason != "" then " — \(.reason)" else "" end) end' <<<"$results")"
}

# 후속 과제의 area 에 원장의 다른 기능 id 가 있으면 그 기능에 붙인다 — 구현 지시문에 들어가 다음 구현자가 모르고 지나가지 않게(현장 보고 O9).
#   통과한 기능에는 붙이지 않는다(다시 구현하지 않는다 — 보고서의 후속 과제에만 남는다). 붙인 곳은 기록에 handedTo 로 남긴다.
hand_over_follow_ups() {  # hand_over_follow_ups <id> → REVIEW_CHECKS 의 followUps 에 handedTo
  local id="$1" handed
  jq -e '(.followUps // []) | length > 0' <<<"$REVIEW_CHECKS" >/dev/null 2>&1 || return 0
  handed="$(jq -c --arg id "$id" --argjson c "$REVIEW_CHECKS" '
    [.features[] | select(.id != $id and .status != "passing") | .id] as $open
    | $c.followUps | map(. + {handedTo: ([.area | scan("[a-z0-9]+(?:-[a-z0-9]+)*")] | unique | map(select(. as $t | $open | index($t))))}
                         | if (.handedTo | length) == 0 then del(.handedTo) else . end)' "$(features_file)")"
  REVIEW_CHECKS="$(jq -c --argjson h "$handed" '.followUps = $h' <<<"$REVIEW_CHECKS")"
  jq -e 'any(.[]; has("handedTo"))' <<<"$handed" >/dev/null || return 0
  json_update "$(features_file)" '
    reduce ($handed[] | . as $f | (.handedTo // [])[] | {target: ., note: $f.note}) as $h (.;
      (.features[] | select(.id == $h.target)) |= (.followUps = (((.followUps // []) + [{from: $from, note: $h.note}]) | unique)))' \
    --argjson handed "$handed" --arg from "$id"
}

cmd_review() {
  local id="${1:-}"; shift || true
  local reason json_mode verdict problem
  reason="$(flag_value --reason "$@")"
  json_mode="$(json_mode_of "$@")"
  [[ -n "$id" ]] || die "$EXIT_USAGE" "사용: feature review ID (--verdict-json JSON | --verdict-file 파일 | --approve [--reason 근거] | --reject --reason 이유)"
  require_features_file; require_feature "$id"
  if [[ "$(feature_field "$id" status)" == "$STATUS_PASSING" && "$(feature_field "$id" unreviewed)" == true ]]; then
    review_recorded "$id" "$json_mode" "$@"; return
  fi
  require_status "$id" "$STATUS_VERIFIED"
  require_sole_owner "$id"
  # 인자부터 확인한다 — 부작용 되돌리기는 검증자가 일을 시작한 때의 기록을 한 번 쓰고 지운다. 대조표 파일이 없어 사용 오류로
  #   끝나면, 다시 낼 때는 그 사이 부작용을 되돌리지 못했다(워크플로우 문서를 쓰며 찾음).
  verdict="$(verdict_from_args "$@")"
  if [[ -z "$verdict" ]] && ! has_flag --approve "$@"; then
    has_flag --reject "$@" || die "$EXIT_USAGE" "--verdict-json · --verdict-file · --approve · --reject 중 하나가 필요하다"
    [[ -n "$reason" ]] || die "$EXIT_USAGE" "반려에는 --reason 이 필요하다"
  fi
  undo_review_side_effects "$id"
  problem="$(changed_since "$id" verifiedChange "게이트")"
  if [[ -n "$problem" ]]; then reopen_feature "$id" review "$json_mode" "$problem"; return; fi
  if [[ -n "$verdict" ]]; then
    review_by_checklist "$id" "$json_mode" "$verdict"
    forget_submitted_verdict "$id" "$@"
    return
  fi
  if has_flag --approve "$@"; then approve_review "$id" "$json_mode" "$reason"; return; fi
  reject_review "$id" "$json_mode" "$reason"
}

cmd_reject() { local id="${1:-}"; shift || true; cmd_review "$id" --reject "$@"; }

# 검증 중에 생긴 부작용을 검증자가 일을 시작한 때로 되돌린다. 검증자는 코드를 고치지 않는다(편집 도구가 없다). 그래도 검증하며 띄운 서버 ·
#   도구가 추적 파일을 바꾼다 — next dev 를 다른 distDir 로 띄우면 tsconfig.json 의 include 에 그 폴더 줄을 더한다. 그대로 두면
#   그 파일을 검증한 통과 기능이 drift 로 다시 열리고 포맷 검사가 회귀로 잡혔다(현장 보고 V2).
#   검증자가 지시문을 받아 간 때(prompt review — 검증자가 일을 시작한 때)의 트리와 판정을 제출하는 지금을 비교한다. 그 사이는 검증자가
#   돈 시간이다. 게이트 때와 비교하지 않는다 — 게이트와 판정 사이에 다른 기능이 기록될 수 있고, 그 기록을 부작용으로 보면 안 된다
#   (원장 퍼즈가 잡았다: 게이트 뒤 다른 기능이 기록한 파일을 치웠다).
#   그 사이 이 기능의 범위 밖에서 바뀐 파일을 그때로 되돌리고 새로 생긴 파일은 치운다. 기준(기준선 · HEAD)과 같은 내용은 받아들인
#   변경이라 건드리지 않는다. 범위 안의 변경은 원래대로 "게이트 후 변경됨" 으로 다시 연다(사람이 섞은 작업을 지우지 않는다).
#   범위가 없는 기능은 트리 전체가 범위라 하지 않는다. 다른 기능이 진행 중이면(같은 트리 병렬) 누구 변경인지 가를 수 없어 하지 않는다.
#   잃지 않게: 되돌리기 전 내용은 .harness/runs/removed/review-<id>-<시각>/ 에 옮겨 둔다(harness rm 과 같은 곳). 무시 목록의 파일은 비교하지 않는다.
undo_review_side_effects() {  # undo_review_side_effects <id>
  local id="$1" start tree now scope base path paths=() backup moved=() current_blob base_blob
  start="$(review_start_file "$id")"
  [[ -f "$start" ]] || return 0
  tree="$(cat "$start")"; rm -f "$start"
  [[ -n "$tree" ]] && git cat-file -e "$tree^{tree}" 2>/dev/null || return 0
  [[ -z "$(unrecorded_others "$id")" ]] || return 0
  scope="$(feature_scope "$id")"
  [[ -n "$scope" ]] || return 0
  now="$(current_tree 2>/dev/null)" || return 0
  [[ -n "$now" && "$now" != "$tree" ]] || return 0
  base="$(base_tree)"
  while IFS= read -r path; do
    [[ -n "$path" ]] || continue
    grep -qxF -- "$path" <<<"$scope" && continue
    current_blob="$(git rev-parse -q --verify "$now:$path" 2>/dev/null || true)"
    base_blob="$(git rev-parse -q --verify "$base:$path" 2>/dev/null || true)"
    [[ -n "$base" && "$current_blob" == "$base_blob" ]] && continue   # 기준과 같다 — 받아들인 변경
    paths+=("$path")
  done < <(git -c core.quotePath=false diff --name-only --no-renames "$tree" "$now" -- . "$HARNESS_PATHSPEC")
  [[ ${#paths[@]} -gt 0 ]] || return 0
  backup="$PROJECT_HARNESS_DIR/runs/removed/review-$id-$(date -u +%Y%m%dT%H%M%SZ)"
  for path in "${paths[@]}"; do
    if [[ -e "$path" || -L "$path" ]]; then
      mkdir -p "$backup/$(dirname "$path")" && mv -- "$path" "$backup/$path" || continue
    fi
    if git cat-file -e "$tree:$path" 2>/dev/null; then
      git restore --source="$tree" --worktree -- "$path" 2>/dev/null || { mv -- "$backup/$path" "$path" 2>/dev/null; continue; }
    fi
    moved+=("$path")
  done
  [[ ${#moved[@]} -gt 0 ]] || return 0
  trace_add review-side-effects "$(jq -cn --arg id "$id" --arg f "$(IFS=,; echo "${moved[*]}")" --arg b "${backup#"$PROJECT_ROOT"/}" \
    '{feature: $id, result: "restored", files: $f, backup: $b}')"
  info "↩️ review $id: 검증 중 바뀐 파일 ${#moved[@]}개를 검증자가 일을 시작한 때로 되돌렸다(검증하며 띄운 도구의 부작용): $(IFS=,; echo "${moved[*]}" | cut -c1-300) — 바뀐 내용은 ${backup#"$PROJECT_ROOT"/}"
}

# ── 검증 후 변경 ────────────────────────────────────────────────────
cmd_drift() {
  require_features_file
  local found json
  if has_flag --reopen "$@"; then found="$(reopen_drifted_features)"; else found="$(drifted_features)"; fi
  json="$(jq -Rsc 'split("\n") | map(select(length > 0) | split("\t") | {id: .[0], files: (.[1] | split(","))})' <<<"$found")"
  emit "$(json_mode_of "$@")" "$json" \
    "$([[ -z "$found" ]] && echo "✅ drift: 검증 후 바뀐 기능 없음" \
       || { echo "⚠️ drift: 검증을 통과한 뒤 바뀐 기능 (어떤 검증도 거치지 않은 변경)"; awk -F'\t' '{ printf "   - %s: %s\n", $1, $2 }' <<<"$found"; })"
}

# ── 감사: passing 이 여전히 참인가 ────────────────────────────────────
cmd_audit() {
  require_features_file
  # 검증 뒤에 바뀐 기능은 acceptance 를 돌리기 전에 다시 연다 — 통과해도 검증을 거치지 않은 변경이다
  local id files log regressed=() drifted=() failures=() limit
  while IFS=$'\t' read -r id files; do
    [[ -n "$id" ]] && drifted+=("$id")
  done < <(reopen_drifted_features)
  # 먼저 모두 돌려 실패를 모은다. 다시 여는 것은 그 뒤에 — 한꺼번에 많이 깨졌으면 기능 탓이 아니라 트리 · 환경 탓이다.
  while IFS= read -r id; do
    [[ -z "$id" ]] && continue
    run_locked_step "$(feature_field "$id" acceptance)" && continue
    log="$(keep_step_log "$id")"
    failures+=("$(jq -cn --arg id "$id" --arg d "$STEP_OUTPUT" --arg log "$log" '{id: $id, detail: $d, log: $log}')")
  done < <(jq -r '.features[] | select(.status == "passing") | .id' "$(features_file)")
  limit="$(cfg '.loop.auditReopenLimit')"
  local suspect_json='[]' suspect_text=""
  if [[ "${limit:-0}" -gt 0 && ${#failures[@]} -gt "$limit" ]]; then
    # 다시 열지 않는다 — 열면 기능마다 구현 · 검증을 다시 돈다(현장 보고 AA7: 74개). 사람이 트리를 고친 뒤 audit 을 다시 돌린다.
    suspect_json="$(printf '%s\n' "${failures[@]}" | jq -sc 'map(.id)')"
    suspect_text="$(printf '%s\n' "${failures[0]}" | jq -r --argjson n "${#failures[@]}" --arg limit "$limit" \
      '"⛔ audit: 통과 기능 \($n)개가 한꺼번에 깨졌다(한도 \($limit)) — 기능이 아니라 트리 · 환경(남은 파일 · 컴파일 · 테스트 DB)이 깨진 것으로 보여 다시 열지 않았다. 원인을 고친 뒤 harness feature audit 를 다시 돌린다.\n   첫 실패 \(.id): \(.detail | split("\n") | map(select(length > 0)) | last // "출력 없음")" + (if .log != "" then " (전체 출력: \(.log))" else "" end)')"
    trace_add audit "$(jq -cn --argjson ids "$suspect_json" --arg limit "$limit" '{result: "suspect", features: $ids, count: ($ids | length), limit: ($limit | tonumber)}')"
  else
    local failure
    for failure in ${failures[@]+"${failures[@]}"}; do
      id="$(jq -r .id <<<"$failure")"
      set_feature_fields "$id" "$(jq -c '{status: "pending", lastFailure: "audit 회귀", lastFailureDetail: (.detail + (if .log != "" then "\n(전체 출력: \(.log))" else "" end))}' <<<"$failure")"
      trace_add audit "$(jq -c '{feature: .id, result: "regressed"} + (if .log != "" then {log: .log} else {} end)' <<<"$failure")"
      regressed+=("$id")
    done
  fi
  local tests_failed=()
  while IFS= read -r id; do [[ -n "$id" ]] && tests_failed+=("$id"); done < <(audit_full_tests)

  local regressed_json='[]' drifted_json='[]' tests_json='[]' text=()
  [[ ${#regressed[@]} -gt 0 ]] && { regressed_json="$(printf '%s\n' "${regressed[@]}" | lines_to_json)"; text+=("⛔ audit: 회귀 → pending 으로 되돌림: ${regressed[*]}"); }
  [[ ${#drifted[@]} -gt 0 ]] && { drifted_json="$(printf '%s\n' "${drifted[@]}" | lines_to_json)"; text+=("⛔ audit: 검증 후 변경 → pending 으로 되돌림: ${drifted[*]}"); }
  [[ ${#tests_failed[@]} -gt 0 ]] && { tests_json="$(printf '%s\n' "${tests_failed[@]}" | lines_to_json)"; text+=("⛔ audit: 전체 테스트 실패: ${tests_failed[*]} — 어느 기능이 깨뜨렸는지는 모른다 (build.testCommandWhen 을 verify 로 두면 기능마다 잡힌다)"); }
  [[ -n "$suspect_text" ]] && text+=("$suspect_text")
  [[ ${#text[@]} -eq 0 ]] && text=("✅ audit: 회귀 없음")
  emit "$(json_mode_of "$@")" "$(jq -cn --argjson r "$regressed_json" --argjson d "$drifted_json" --argjson t "$tests_json" --argjson s "$suspect_json" \
      '{regressed: $r, drifted: $d, testsFailed: $t, suspect: $s}')" \
    "$(printf '%s\n' "${text[@]}")"
  [[ ${#regressed[@]} -eq 0 && ${#drifted[@]} -eq 0 && ${#tests_failed[@]} -eq 0 && -z "$suspect_text" ]]
}

# testCommandWhen 이 audit 인 설정(루트 · 폴더가 있는 워크스페이스)마다 전체 테스트를 한 번 돌린다. 실패한 단계 이름을 한 줄씩.
#   acceptance 는 기능마다 자기 것만 확인한다. 어느 acceptance 도 덮지 않는 기존 테스트가 깨져도 여기서 드러난다.
audit_full_tests() {
  local name command log
  load_config
  while IFS= read -r name; do
    [[ "$(workspace_cfg "$name" '.build.testCommandWhen')" == "audit" ]] || continue
    workspace_dir_exists "$name" || continue
    command="$(workspace_build_command "$name" testCommand)"
    [[ -z "$command" ]] && continue
    run_locked_step "$command" && continue
    log="$(keep_step_log "audit-$(if [[ "$name" == "$ROOT_WORKSPACE" ]]; then echo root; else echo "$name"; fi)")"
    trace_add audit "$(jq -cn --arg step "$(step_label "테스트" "$name")" --arg d "$(tail -n 20 <<<"$STEP_OUTPUT")" --arg log "$log" \
      '{result: "tests-failed", step: $step, detail: $d} + (if $log != "" then {log: $log} else {} end)')"
    step_label "테스트" "$name"
  done < <(all_config_names)
}
