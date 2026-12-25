#!/usr/bin/env bash
#
# feature 기록 — record(commit) · approve · adopt. commands/feature.sh 가 source 한다.
# 커밋할지 원장만 쓸지는 lib/record.sh 가 정한다. 여기서는 묻지 않는다.
#

# 경량 · 단독 모드(loop.mode: light · solo)에서는 독립 검증 없이 기록한다 — 게이트를 통과했으면(구현자가 verify 를 돌리지 않았으면 여기서 돌린다)
#   검토 전(unreviewed)으로 기록하고, 기록 전후의 기준 트리(recordedChange)를 남긴다. 루프 끝의 묶음 검증이 그 diff 를 본다.
cmd_record() {
  local id="${1:-}"; shift || true
  [[ -n "$id" ]] || die "$EXIT_USAGE" "사용: feature record ID"
  require_features_file; require_feature "$id"
  local json_mode risky problem unreviewed=false before claimed satisfied=false
  json_mode="$(json_mode_of "$@")"
  if deferred_review_mode && [[ "$(feature_field "$id" status)" != "$STATUS_REVIEWED" ]]; then
    require_status "$id" "$STATUS_PENDING" "$STATUS_VERIFIED"
    # 커밋 없이 운용하면 루프가 구현자가 바꾼 파일을 함께 넘긴다 — 범위를 적고 기록까지 실행기 한 번에
    if has_flag --files "$@"; then
      claimed="$(cmd_claim "$id" --files "$(flag_value --files "$@")" "$@")" || { printf '%s\n' "$claimed"; return "$EXIT_GATE_FAILED"; }
    fi
    if [[ "$(feature_field "$id" status)" == "$STATUS_PENDING" ]]; then cmd_verify "$id" "$@" || return; fi
    unreviewed=true
  else
    require_status "$id" "$STATUS_REVIEWED"
  fi
  require_sole_owner "$id"

  if [[ "$unreviewed" == true ]]; then problem="$(unrecordable_reason "$id" verifiedChange 게이트)"; else problem="$(unrecordable_reason "$id")"; fi
  if [[ -n "$problem" ]]; then reopen_feature "$id" record "$json_mode" "$problem"; return; fi
  # 기존 코드로 이미 충족(변경 없이 게이트 · 검토 통과) — 기록하되 사람 · 보고서가 알아보게 표시한다(docs/troubleshooting/T23)
  if [[ "$unreviewed" == true ]]; then already_satisfied "$id" verifiedChange && satisfied=true; else already_satisfied "$id" && satisfied=true; fi

  scope_of "$id"

  risky="$(risky_changed_files ${SCOPE[@]+"${SCOPE[@]}"})"
  if [[ -n "$risky" ]]; then
    set_feature_fields "$id" "$(jq -cn --arg files "$risky" '{status: "awaiting-approval", riskyFiles: ($files | split("\n"))}')"
    set_aside_changes "$id" "awaiting-approval"
    trace_add record "$(jq -cn --arg id "$id" '{feature: $id, result: "awaiting-approval"}')"
    emit "$json_mode" "$(result_json "$id" awaiting-approval "위험 파일 변경 — 사람 승인 필요" "$risky")" \
      "🔐 record $id: 위험 파일 변경 → 승인 대기 (harness feature approve $id)"$'\n'"$risky"
    return 0
  fi

  before="$(base_tree)"
  # 검토 전 표시와 기록 전후 트리(묶음 검증이 볼 diff)는 커밋 운용이면 커밋 전에 쓴다 — 원장이 그 커밋에 함께 담긴다. 커밋 뒤에 쓰면
  #   트리에 원장 수정이 남았다. 커밋은 작업 트리 전체를 담으니(git add -A) 기록 뒤 기준 트리는 지금 트리의 스냅숏과 내용이 같다.
  if [[ "$unreviewed" == true ]] && auto_commit_enabled; then
    set_feature_fields "$id" "$(jq -cn --arg from "$before" --arg to "$(current_tree)" '{unreviewed: true, recordedChange: {from: $from, to: $to}}')"
  fi
  if ! record_passing "$id" "" "$STATUS_BLOCKED"; then
    clear_feature_field "$id" unreviewed; clear_feature_field "$id" recordedChange
    set_feature_fields "$id" "$(jq -cn --arg f "$RECORD_FAILURE" --arg d "$RECORD_ERROR" '{lastFailure: $f, lastFailureDetail: $d}')"
    set_aside_changes "$id" "commit-failed"
    trace_add record "$(jq -cn --arg id "$id" '{feature: $id, result: "commit-failed"}')"
    emit "$json_mode" "$(result_json "$id" commit-failed "$RECORD_FAILURE" "$RECORD_ERROR")" \
      "⛔ record $id: $RECORD_FAILURE → blocked (변경은 $(parked_ref "$id") 에 보관)"$'\n'"$RECORD_ERROR"
    return "$EXIT_GATE_FAILED"
  fi
  if [[ "$unreviewed" == true ]]; then
    auto_commit_enabled || set_feature_fields "$id" "$(jq -cn --arg from "$before" --arg to "$(base_tree)" '{unreviewed: true, recordedChange: {from: $from, to: $to}}')"
    RECORD_REF="$RECORD_REF · 검토 전"
  fi
  [[ "$satisfied" == true ]] && RECORD_REF="$RECORD_REF · 변경 없음(기존 코드로 충족)"
  trace_add record "$(jq -cn --arg id "$id" --arg ref "$RECORD_REF" --argjson u "$unreviewed" --argjson s "$satisfied" \
    '{feature: $id, result: "passing", ref: $ref} + (if $u then {unreviewed: true} else {} end) + (if $s then {alreadySatisfied: true} else {} end)')"
  emit "$json_mode" "$(result_json "$id" passing "기록됨 ($RECORD_REF)")" "✅ record $id → passing ($RECORD_REF)"
}

# ── 사람 승인 ───────────────────────────────────────────────────────
cmd_approve() {
  local id="${1:-}"
  [[ -n "$id" ]] || die "$EXIT_USAGE" "사용: feature approve ID"
  require_features_file; require_feature "$id"
  require_status "$id" "$STATUS_AWAITING"
  scope_from_parked_patch "$id"   # 승인 대기의 변경은 보관본에 있다 — 그 경로가 범위다(현장 보고 N: claim 을 안내했지만 이 상태는 claim 이 안 된다)
  require_sole_owner "$id"
  # 커밋 운용에서는 승인 커밋에 남의 변경이 섞이지 않도록 깨끗한 트리가 필요하다.
  if auto_commit_enabled && has_changes_outside_ledger; then
    die "$EXIT_USAGE" "작업 트리가 깨끗하지 않다 — 승인 전에 커밋하거나 stash 한다"
  fi
  bring_back_changes "$id" \
    || die "$EXIT_GATE_FAILED" "보관한 변경($(parked_ref "$id"))을 지금 트리에 적용하다 충돌했다. 직접 병합하거나 reset 후 다시 구현한다."$'\n'"$BRING_BACK_ERROR"
  adopt_patch_scope "$id"
  # 보관한 변경은 그 뒤에 쌓인 커밋 위로 다시 적용된 것이다(사람이 충돌을 풀었을 수도 있다). 게이트 없이 커밋하지 않는다(현장 보고 H9).
  if ! run_gates "$id"; then
    undo_bring_back "$id"
    trace_add approve "$(jq -cn --arg id "$id" --arg step "$FAILED_STEP" --arg detail "${FAILED_DETAIL:0:300}" \
      '{feature: $id, result: "gate-failed", step: $step, detail: $detail}' | with_failed_log)"
    die "$EXIT_GATE_FAILED" "승인 전 게이트 실패($FAILED_STEP) — 커밋하지 않았다. awaiting-approval 유지, 변경은 $(parked_ref "$id") 에 그대로 있다"$'\n'"$FAILED_DETAIL"
  fi
  # 보관 표시는 기록 전에 지운다 — 커밋 운용이면 원장이 승인 커밋에 함께 담기는데, 커밋 뒤에 지우면 커밋된 원장이 지운 브랜치를
  #   가리키고 트리에는 원장 수정이 남았다(워크플로우 문서를 쓰며 찾음). 기록이 실패하면 표시를 되살려 보관본으로 되돌린다.
  local parked
  parked="$(jq -c --arg id "$id" '.features[] | select(.id == $id) | .parked' "$(features_file)")"
  set_feature_fields "$id" '{"parked":null}'
  if ! record_passing "$id" " (사람 승인)" "$STATUS_AWAITING"; then
    set_feature_fields "$id" "$(jq -cn --argjson p "$parked" '{parked: $p}')"
    undo_bring_back "$id"   # 커밋 없는 운용이면 보관한 패치만 되돌린다 — 트리 전체를 HEAD 로 돌리면 기준선에만 있는 통과 코드까지 지운다
    die "$EXIT_GATE_FAILED" "$RECORD_FAILURE — awaiting-approval 유지, 변경은 $(parked_ref "$id") 에 그대로 있다"$'\n'"$RECORD_ERROR"
  fi
  delete_parked_store "$(jq -r '.kind' <<<"$parked")" "$(jq -r '.ref' <<<"$parked")"
  trace_add approve "$(jq -cn --arg id "$id" --arg ref "$RECORD_REF" '{feature: $id, result: "passing", ref: $ref}')"
  echo "✅ approve $id → passing ($RECORD_REF)"
  freed_by_approval "$id"
}

# 승인으로 풀린 기능 — 이 기능을 앞 기능으로 기다리던 기능이 이제 고를 수 있으면 알린다. 루프가 할 일 없이 끝난 뒤에 승인하면
#   풀린 기능이 다음 실행까지 그대로 있었다(현장 보고 AA3). 루프가 돌고 있으면 다음 바퀴에 고른다.
freed_by_approval() {  # freed_by_approval <id>
  local freed
  freed="$(jq -r --arg id "$1" "$JQ_READY"' .features as $all
    | [.features[] | select((.dependsOn // []) | index($id)) | select(ready($all)) | .id] | join(", ")' "$(features_file)")"
  [[ -z "$freed" ]] && return 0
  echo "🔓 $1 을 기다리던 기능이 풀렸다: $freed — 돌고 있는 루프는 다음 바퀴에 고르고, 루프가 없으면 harness loop run"
}

# ── 커밋 운용 병렬: 워크트리 구현 결과 가져오기 ─────────────────────────
# 구현자는 자기 워크트리에서 브랜치에 커밋한다. 게이트·검증·기록은 이 작업 트리에서 하나씩 한다.
# 커밋 없이 운용할 때의 병렬은 같은 트리에서 claim 으로 범위를 나눈다(adopt 를 쓰지 않는다).
adopt_failure() {  # adopt_failure <id> <json-mode> <result> <reason> <detail>
  local id="$1" status
  status="$(record_failure "$id" "$4" "$5")"
  set_aside_if_blocked "$id" "$status"
  trace_add adopt "$(jq -cn --arg id "$id" --arg r "$3" --arg s "$status" '{feature: $id, result: $r, status: $s}')"
  emit "$2" "$(result_json "$id" "$3" "$4" "$5")" "⛔ adopt $id: $4 → $status"
  return "$EXIT_GATE_FAILED"
}

cmd_adopt() {
  local id="${1:-}" branch="${2:-}"; shift 2 || true
  local json_mode
  [[ -n "$id" && -n "$branch" ]] || die "$EXIT_USAGE" "사용: feature adopt ID 브랜치"
  auto_commit_enabled || die "$EXIT_USAGE" "커밋 없이 운용할 때는 adopt 를 쓰지 않는다 — 같은 트리 병렬은 feature claim 으로 범위를 나눈다"
  require_features_file; require_feature "$id"
  require_status "$id" "$STATUS_PENDING"
  json_mode="$(json_mode_of "$@")"
  has_changes_outside_ledger && die "$EXIT_USAGE" "작업 트리가 깨끗하지 않다 — 가져오기 전에 이전 기능이 기록돼야 한다"

  git rev-parse --verify --quiet "$branch^{commit}" >/dev/null \
    || { adopt_failure "$id" "$json_mode" missing "구현 결과 없음" "브랜치 $branch 가 없다 — 구현자가 커밋하지 않았다"; return; }
  if ! unpark_changes "$branch"; then
    git branch -D -q "$branch" 2>/dev/null || true
    adopt_failure "$id" "$json_mode" conflict "병합 충돌" "$UNPARK_ERROR"
    return
  fi
  git reset -q    # cherry-pick --no-commit 이 스테이징한 것을 작업 트리 변경으로 되돌린다
  git branch -D -q "$branch"
  trace_add adopt "$(jq -cn --arg id "$id" '{feature: $id, result: "adopted"}')"
  emit "$json_mode" "$(result_json "$id" adopted "작업 트리로 가져옴")" "📥 adopt $id: 가져옴"
}
