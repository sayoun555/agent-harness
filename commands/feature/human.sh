#!/usr/bin/env bash
#
# feature 사람 개입 — ask · decide · reset · park. commands/feature.sh 가 source 한다.
#

# 구현자가 스스로 정할 수 없는 설계 결정을 만나면 질문을 남기고 판단 대기로 빠진다.
# 판단 대기로 떠나며 변경을 보관하므로, 다른 보관 경로(verify · review · record)처럼 소유권을 먼저 본다 —
# 범위 없이 보관하면 같은 트리에 있는 다른 기능의 변경까지 이 기능의 보관본으로 치운다.
cmd_ask() {
  local id="${1:-}"; shift || true
  local question
  question="$(flag_value --question "$@")"
  [[ -n "$id" && -n "$question" ]] || die "$EXIT_USAGE" "사용: feature ask ID --question 질문"
  require_features_file; require_feature "$id"
  require_status "$id" "$STATUS_PENDING"
  require_sole_owner "$id"
  # 질문은 물을 때의 상황을 전제로 한다. 그 시점을 남겨, 그 뒤 커밋이 쌓였으면 낡았을 수 있다고 알린다(현장 보고 H11)
  set_feature_fields "$id" "$(jq -cn --arg q "$question" --arg at "$(utc_now)" --arg head "$(current_head)" \
    '{status: "needs-decision", question: $q, askedAt: {at: $at, head: $head}}')"
  set_aside_changes "$id" "needs-decision"
  # 구현자는 하네스가 변경을 치운 것을 모르고 "지운 뒤 reset 하라" 같은 처리를 권하기도 한다(현장 보고 M). 질문에 지금 상태를 붙인다.
  if [[ -n "$(parked_ref "$id")" ]]; then
    question="$question"$'\n'"(하네스: 이 시도의 변경은 $(parked_ref "$id") 에 보관됐고 트리 · 범위는 비었다. 결정하면 다음 구현이 그 보관본을 되살려 이어서 한다 — 보관본에서 뺄 것이 있으면 결정에 적는다)"
    set_feature_fields "$id" "$(jq -cn --arg q "$question" '{question: $q}')"
  fi
  trace_add ask "$(jq -cn --arg id "$id" --arg q "$question" '{feature: $id, result: "needs-decision", question: $q}')"
  emit "$(json_mode_of "$@")" "$(result_json "$id" needs-decision "$question")" "❓ ask $id → needs-decision: $question"
}

cmd_decide() {
  local id="${1:-}"; shift || true
  local answer question prior
  answer="$(flag_value --answer "$@")"
  [[ -n "$id" && -n "$answer" ]] || die "$EXIT_USAGE" "사용: feature decide ID --answer 답"
  require_features_file; require_feature "$id"
  require_status "$id" "$STATUS_NEEDS_DECISION"
  question="$(feature_field "$id" question)"
  prior="$(jq -c --arg id "$id" '.features[] | select(.id == $id) | .decisions // []' "$(features_file)")"
  set_feature_fields "$id" "$(jq -cn --argjson prior "$prior" --arg q "$question" --arg a "$answer" \
    '{status: "pending", question: null, askedAt: null, decisions: ($prior + [{question: $q, answer: $a}])}')"
  trace_add decide "$(jq -cn --arg id "$id" --arg a "$answer" '{feature: $id, answer: $a}')"
  echo "✅ decide $id → pending (결정이 다음 구현에 전달된다)"
}

# 통과하지 않은 기능을 대기열 처음으로: 시도 횟수 · 범위 · 진행 중 표시를 지운다. 작업 트리는 건드리지 않는다.
#   막힘 · 승인 대기 · 판단 대기의 변경은 이미 보관돼 있다(참고용으로 남긴다).
#   pending · verified · reviewed 의 변경은 트리에 그대로 남고, 다음 구현이 이어서 쓴다.
#   진행 중이 아니게 되므로 소유권 판정(lib/record.sh)에서 빠진다 — 다른 기능을 막고 있던 기능을 풀 때 쓴다.
cmd_reset() {
  local id="${1:-}"
  [[ -n "$id" ]] || die "$EXIT_USAGE" "사용: feature reset ID"
  require_features_file; require_feature "$id"
  require_status "$id" "$STATUS_BLOCKED" "$STATUS_AWAITING" "$STATUS_NEEDS_DECISION" \
    "$STATUS_PENDING" "$STATUS_VERIFIED" "$STATUS_REVIEWED"
  local ref
  ref="$(parked_ref "$id")"
  set_feature_fields "$id" '{"status":"pending","attempts":0,"repeats":0,"lastFailure":"","lastFailureDetail":"","lastFailureFingerprint":"","scope":null,"implementedUnder":null}'
  clear_feature_field "$id" recheck
  trace_add reset "$(jq -cn --arg id "$id" '{feature: $id}')"
  echo "🔄 reset $id → pending ($(base_label) 에서 다시 구현한다)"
  [[ -n "$ref" ]] && echo "   이전 시도는 $ref 에 남아 있다."
  return 0
}

# 진행 중인 기능의 이번 시도 변경을 보관하고(.harness/parked/<id>.patch, 커밋 운용이면 harness/<id> 브랜치)
# 그 범위를 기준으로 되돌린다. 반려 사유와 시도 수는 남기고 다음 시도는 처음부터 구현한다(보관본은 참고로 알려 준다).
#   반려된 기능의 남은 변경이 다른 기능을 막을 때 쓴다(현장 보고 J18). git stash 와 달리 커밋 없는 운용에서도
#   그 기능의 범위만 기준선으로 되돌린다 — 기준선에만 있는 통과 기능의 코드는 건드리지 않는다.
#   범위가 없으면 트리 전체가 그 기능의 변경이라, 진행 중인 다른 기능이 있으면 가를 수 없어 멈춘다.
# park 할 것이 없는 까닭 — 경량 모드에서 반려된 기능은 코드가 이미 기준선(커밋)에 기록돼 있어 "변경이 없다" 가 틀린 말이다(현장 보고 Z2).
#   그 코드는 다음 시도가 그 위에서 반려 사유를 고친다(경량 모드의 설계). 다른 기능을 막으면 그 기능을 먼저 다시 구현하게 한다.
not_in_flight_reason() {  # not_in_flight_reason <id>
  if [[ "$(feature_field "$1" lastFailure)" == "리뷰 반려(기록 뒤 검증)"* ]]; then
    echo "$1 는 경량 모드로 기록된 뒤 반려됐다 — 코드가 이미 기준선에 기록돼 있어 park 가 보관할 기록 전 변경이 없다. 다음 시도가 지금 코드 위에서 반려 사유를 고친다. 이 코드가 다른 기능의 게이트를 막으면 먼저 다시 구현하게 한다: harness feature move $1 --first"
  else
    echo "$1 는 진행 중이 아니다 — 기록 전 변경이 없다(이미 기록된 코드는 park 가 보관하지 않는다)"
  fi
}

cmd_park() {
  local id="${1:-}"; shift || true
  [[ -n "$id" ]] || die "$EXIT_USAGE" "사용: feature park ID [--dry-run | --resume]"
  require_features_file; require_feature "$id"
  jq -e --arg id "$id" "$JQ_IN_FLIGHT"' .features[] | select(.id == $id) | in_flight' "$(features_file)" >/dev/null \
    || die "$EXIT_USAGE" "$(not_in_flight_reason "$id")"
  require_sole_owner "$id"
  if has_flag --dry-run "$@"; then park_preview "$id"; return; fi
  # --resume: 판정을 받지 못하고 끊긴 시도(루프가 오류 · 계정 한도로 끝남)다. 다음 구현을 시작할 때 되살려 이어서 한다.
  local status reason=parked why="사람이 이 시도의 변경을 보관했다 — 다시 구현한다" next="다음 시도는 처음부터 구현한다"
  has_flag --resume "$@" && { reason=interrupted; why="실행이 끊겨 이 시도의 변경을 보관했다 — 다음 구현이 되살려 이어서 한다"; next="다음 구현을 시작할 때 되살린다"; }
  status="$(feature_field "$id" status)"
  set_aside_changes "$id" "$reason"
  # 반려 · 게이트 실패로 남은 시도(pending + 사유)는 사유를 지우지 않는다 — 다음 구현이 되살려 그 사유만 고친다(현장 보고 O11)
  if [[ "$status" != "$STATUS_PENDING" || ( "$reason" == interrupted && -z "$(feature_field "$id" lastFailure)" ) ]]; then
    set_feature_fields "$id" "$(jq -cn --arg w "$why" '{status: "pending", lastFailure: $w, lastFailureDetail: ""}')"
  fi
  echo "📦 park $id → $(parked_ref "$id" | sed 's/^$/(변경 없음)/') — 반려 사유 · 시도 수는 남는다. $next"
}

# 보관하고 되돌릴 파일을 미리 본다(원장 · 트리는 그대로). 그 파일을 통과한 다른 기능도 검증했으면 알린다 —
# 그 기능이 기록한 내용은 기준에 있어 남고, 이 시도가 더한 부분만 빠진다(현장 보고 K).
park_preview() {  # park_preview <id>
  local id="$1" kind label path stat added deleted owners committed rows=0
  scope_of "$id"
  committed="$(committed_outside_baseline)"
  echo "📦 park $id 미리 보기 — 보관하고 $(base_label) 로 되돌릴 파일"
  while IFS=$'\t' read -r kind path; do
    [[ -z "$path" ]] && continue
    rows=$((rows + 1))
    stat="$(diff_with_base "--numstat --no-renames" "$path")"   # IFS 를 바꾼 read 와 한 줄에 두면 옵션이 나뉘지 않는다
    added="$(cut -f1 <<<"$stat")"; deleted="$(cut -f2 <<<"$stat")"
    owners="$(jq -r --arg id "$id" --arg p "$path" \
      '[.features[] | select(.id != $id and .status == "passing" and ((.verifiedFiles // {}) | has($p))) | .id] | join(", ")' "$(features_file)")"
    case "$kind" in A) label=추가 ;; D) label=삭제 ;; *) label=수정 ;; esac   # $( ) 안의 case 는 bash 3.2 가 잘못 읽는다
    printf '  %s\t%s\t+%s -%s' "$label" "$path" "${added:-0}" "${deleted:-0}"
    [[ -n "$owners" ]] && printf '\t⚠️ 통과한 %s 도 이 파일을 검증했다 — 그 기능이 기록한 내용은 남고 이 시도가 바꾼 부분만 빠진다' "$owners"
    grep -qxF -- "$path" <<<"$committed" && printf '\t⚠️ HEAD 와 같다 — 하네스 밖에서 커밋된 내용이다. park 는 기준선을 먼저 HEAD 로 맞춰 이 파일을 되돌리지 않는다'
    printf '\n'
  done < <(diff_with_base "--name-status --no-renames" ${SCOPE[@]+"${SCOPE[@]}"})
  [[ "$rows" -eq 0 ]] && echo "  (되돌릴 변경이 없다)"
  return 0
}
