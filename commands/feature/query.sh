#!/usr/bin/env bash
#
# feature 조회 — list · next · status · brief. commands/feature.sh 가 source 한다.
#

# --fields a,b → 기능마다 그 필드만 남기는 jq 필터 (없으면 전체).
#   원장 전체에는 실패 출력 · 대조표 · 결정이 실려 커진다. 루프처럼 몇 필드만 필요한 쪽은 그것만 읽는다
#   — 출력이 크면 에이전트가 옮기는 동안 오래 걸리고, 잘리거나 걸러진다(현장 보고 E9).
fields_filter() {  # fields_filter <args...>
  local fields name
  fields="$(flag_value --fields "$@")"
  [[ -z "$fields" ]] && { echo '.'; return; }
  while IFS= read -r name; do
    [[ "$name" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || die "$EXIT_USAGE" "--fields 의 이름이 틀렸다: $name"
  done < <(split_commas "$fields")
  printf '{%s}\n' "$(split_commas "$fields" | paste -sd, -)"
}

cmd_list() {
  local filter
  filter="$(fields_filter "$@")"   # 따로 대입해야 이름이 틀렸을 때 여기서 멈춘다
  if has_flag --json "$@"; then jq -c "[.features[] | $filter]" "$(features_file)"; return; fi
  jq -r '.features[] | "\(.status)\t\(.id)\t\(.description)\(if (.figma // "") != "" then "  [Figma]" else "" end)\(if .claudeDesign then "  [Claude Design]" else "" end)\(if .security then "  [보안]" else "" end)\(if .bug then "  [버그]" else "" end)\(if (.workspaces // []) | length > 0 then "  [\(.workspaces | join(","))]" else "" end)"' "$(features_file)" | column -t -s $'\t'
}

# 기능 하나만. 상태 하나를 확인하려고 모든 기능을 읽지 않는다.
cmd_show() {
  local id="${1:-}" filter; shift || true
  [[ -n "$id" ]] || die "$EXIT_USAGE" "사용: feature show ID [--fields a,b]"
  require_feature "$id"
  filter="$(fields_filter "$@")"
  feature_json "$id" | jq -c "$filter"
}

# --like <id>: 단독 묶음은 같은 종류끼리만(docs/design/context-budget.md R7) — 고를 순서대로 보다가, 그 기능과 구현자 종류(Figma 화면
#   있음 · 없음) · 워크스페이스가 다른 기능을 만나면 거기서 끊는다(앞 기능을 건너뛰지 않는다). 섞이면 워크스페이스 · 스택이 다른 규칙 ·
#   기준이 한 문맥에 들어가고, 남은 기능 하나라도 Figma 면 묶음 전체가 Figma 구현자였다(사용자 지적, 2026-12-29)
cmd_next() {
  local id limit filter like
  limit="$(flag_value --limit "$@")"
  filter="$(fields_filter "$@")"
  like="$(flag_value --like "$@")"
  if [[ -n "$like" ]]; then
    jq -e --arg like "$like" 'any(.features[]; .id == $like)' "$(features_file)" >/dev/null || die "$EXIT_USAGE" "--like 의 기능이 없다: $like"
    [[ -z "$limit" || "$limit" =~ ^[1-9][0-9]*$ ]] || die "$EXIT_USAGE" "--limit 은 1 이상의 정수"
    jq -c --arg like "$like" --argjson n "${limit:-1}" "$JQ_READY$JQ_PICK_ORDER"'
      def kind: {figma: ((.figma // "") != ""), ws: ((.workspaces // []) | sort)};
      .features as $all | ([.features[] | select(.id == $like)][0] | kind) as $k
      | [.features[] | select(ready($all))] | pick_order
      | reduce .[] as $f ({stop: false, out: []}; if .stop then . elif ($f | kind) == $k then .out += [$f] else .stop = true end)
      | .out[:$n] | map('"$filter"')' "$(features_file)" \
      | if [[ -n "$limit" ]]; then cat; else jq -c '.[0] // {}'; fi
    return
  fi
  if [[ -n "$limit" ]]; then
    [[ "$limit" =~ ^[1-9][0-9]*$ ]] || die "$EXIT_USAGE" "--limit 은 1 이상의 정수"
    jq -c --argjson n "$limit" "$JQ_READY$JQ_PICK_ORDER .features as \$all | [.features[] | select(ready(\$all))] | pick_order | .[:\$n] | map($filter)" "$(features_file)"
    return
  fi
  id="$(next_pending_id)"
  if has_flag --json "$@"; then
    [[ -n "$id" ]] && feature_json "$id" | jq -c "$filter" || echo '{}'
    return
  fi
  [[ -n "$id" ]] && echo "$id" || true
}

# 상태별 개수와 진행 중인 기능(기록 전 — 변경이 트리에 있을 수 있다). 범위 없는 진행 중 기능은
# 커밋 없는 운용에서 기록할 때 트리의 기록 전 변경을 모두 가져간다 — 미리 보이게 한다(현장 보고 K).
# 한 줄 — 입력창 위 band(hooks/harness-band.tsx)가 턴마다 그린다. 사람이 손댈 것(판단 · 막힘 · 승인 · 사람 작업)이 있으면 attention.
#   사람 대신 정한 것은 "대신 정함 N" 으로 세기만 하고 attention 을 켜지 않는다 — 할 일이 아니라 참고다(0.3.28, lib/report.sh 의 같은 까닭).
#   인수 시험 이의("시험 이의 N")는 사람이 판정할 것이 있을 때만 attention — 시험 주인을 기다리는 것은 루프가 처리한다(acceptance-disputes R7).
#   선택 기능은 켜진 것만 적는다(꺼진 목록까지 매 턴 그리면 길다 — 전체는 harness options).
status_line_json() {
  local enabled
  enabled="$(options_state_json | jq -c '[.[] | select(.enabled) | .title]')"
  jq -c --argjson on "$enabled" '
    def n(s): [.features[] | select(.status == s)] | length;
    ([(.humanTasks // [])[] | select(.status == "open")] | length) as $human
    | {total: (.features | length), passing: n("passing"), decision: n("needs-decision"), blocked: n("blocked"),
       approval: n("awaiting-approval"), human: $human, assumed: ([.features[] | (.assumptions // [])[]] | length),
       disputed: n("disputed"), disputedHuman: ([.features[] | select(.status == "disputed" and (.dispute.waitingFor // "") == "human")] | length)}
    | .attention = (.decision + .blocked + .approval + .human + .disputedHuman > 0)
    | .line = ("🧭 하네스 통과 \(.passing)/\(.total)"
        + ([(if .decision > 0 then "판단 필요 \(.decision)" else empty end),
            (if .blocked > 0 then "막힘 \(.blocked)" else empty end),
            (if .approval > 0 then "승인 대기 \(.approval)" else empty end),
            (if .disputed > 0 then "시험 이의 \(.disputed)" else empty end),
            (if .assumed > 0 then "대신 정함 \(.assumed)" else empty end),
            (if .human > 0 then "사람 작업 \(.human)" else empty end)] | map(" · " + .) | join(""))
        + (if ($on | length) > 0 then " · 켜짐: " + ($on | join(" · ")) else " · 선택 기능 꺼짐" end))' "$(features_file)"
}

cmd_status() {
  local counts in_flight unscoped
  if has_flag --line "$@"; then
    if has_flag --json "$@"; then status_line_json; else status_line_json | jq -r .line; fi
    return
  fi
  counts="$(jq -c '.features | group_by(.status) | map({(.[0].status): length}) | add // {}' "$(features_file)")"
  in_flight="$(jq -c --arg root "$PROJECT_ROOT/" "$JQ_IN_FLIGHT$JQ_SCOPE"'
    [.features[] | select(in_flight) | {id, status, scope: (scope_paths($root) | if length == 0 then null else . end)}]' "$(features_file)")"
  if has_flag --json "$@"; then jq -cn --argjson c "$counts" --argjson f "$in_flight" '$c + {inFlight: $f}'; return; fi
  jq -r 'to_entries[] | "\(.key)\t\(.value)"' <<<"$counts"
  [[ "$in_flight" == "[]" ]] && return 0
  if auto_commit_enabled; then unscoped="범위 없음 (커밋 운용 — 트리 전체)"
  else unscoped="⚠️ 범위 없음 — 기록할 때 트리의 기록 전 변경을 모두 가져간다"; fi
  echo "진행 중 (기록 전 — 변경이 트리에 있을 수 있다):"
  jq -r --arg none "$unscoped" '.[] | "  \(.id)\t\(.status)\t"
    + (if .scope == null then $none else "범위 \(.scope | length)개: \(.scope | join(", "))" end)' <<<"$in_flight"
}

# brief 는 harness prompt implement 와 같다 (예전 이름). 지시문은 lib/prompts.sh 한 곳에 있다.
cmd_brief() {
  local id="${1:-}"; shift || true
  [[ -n "$id" ]] || die "$EXIT_USAGE" "사용: feature brief ID [--mode sequential|isolated|shared] [--json]"
  require_features_file; require_feature "$id"
  emit_implement_prompt "$id" "$@"
}
