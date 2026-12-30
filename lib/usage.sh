#!/usr/bin/env bash
#
# usage.sh — 요금제 사용량(Claude Code 의 /usage)을 읽는다. source 전용.
#
# `claude -p /usage` 는 모델을 부르지 않는다(토큰 0, 약 3초). 세션을 저장하지 않게 부른다.
# 구독이 아니거나(API 키) claude 가 없거나 응답 형식이 바뀌면 "unavailable" — 루프는 멈추지 않고 그대로 돈다.
#
# 응답 형식 (result 필드) — 사람이 읽는 글이라 판마다 바뀐다:
#   2.1.332 까지 확인: Current session: 11% used · resets Oct 21 at 7:20pm (Asia/Seoul)
#   2.1.356 에서 확인: Current session: 8% used · 2h 40m of 5h · resets Dec 30 at 4:20pm (Asia/Seoul)
#                      Current week (all models): 6% used · day 1 of 7 · resets Jan 5, 2027 at 9pm (Asia/Seoul)
#   그래서 이름과 % 만 줄 앞에서 읽고 뒤는 모양을 정하지 않는다. 줄 전체를 맞추던 때는 가운데 낀 글 하나로 세션 · 전체 주간 줄이
#   빠지고 Fable 0% 만 남아, 한도에 닿아도 멈추지 않았다(T38). 읽지 못한 "Current …" 줄은 세어 요약에 알린다 — 조용히 빠지지 않게.
#

readonly USAGE_TIMEOUT_SECONDS=30

# 응답이 없으면 기다리지 않는다. bash 3.2 에는 timeout 이 없어 perl 의 alarm 을 쓰고, perl 이 없으면 coreutils 의 timeout,
#   둘 다 없으면 제한 없이 실행한다(워크플로우 문서를 쓰며 찾음: 예전에는 perl 이 없으면 곧바로 제한이 없었다).
with_timeout() {
  local seconds="$1"; shift
  if command -v perl >/dev/null 2>&1; then
    perl -e 'alarm shift; exec @ARGV' "$seconds" "$@"
  elif command -v timeout >/dev/null 2>&1; then
    timeout "$seconds" "$@"
  else
    "$@"
  fi
}

usage_stop_percent() { cfg '.loop.usageStopPercent'; }
usage_budget_percent() { cfg '.loop.usageBudgetPercent'; }

# usage_from_text <stop-percent> [budget-percent] < /usage 결과 글 → JSON
#   budgetPercent 는 루프가 쓸 수 있는 폭(%p) — 루프(workflows/feature-loop.js)가 바퀴마다 오른 폭을 더해 본다
usage_from_text() {
  jq -Rsc --argjson stop "$1" --argjson budget "${2:-0}" '
    [ split("\n")[] | select(startswith("Current ")) ] as $lines
    | [ $lines[]
      | capture("^(?<name>Current [^:]+): (?<percent>[0-9]+)(?:\\.[0-9]+)?%(?<rest>.*)$")?
      | {name, percent: (.percent | tonumber), resets: ((.rest | capture("resets (?<at>.*)$")? | .at) // null)} ] as $limits
    | (($lines | length) - ($limits | length)) as $unread
    | if ($limits | length) == 0 then {result: "unavailable", reason: "사용량 줄이 없다(구독이 아니거나 형식이 바뀜)"}
      else ($limits | map(.percent) | max) as $highest
        | {result: "ok", limits: $limits, highest: $highest, stopPercent: $stop, budgetPercent: $budget,
           stop: ($stop > 0 and $highest >= $stop),
           summary: (($limits | map((.name | sub("^Current session$"; "세션") | sub("^Current week \\((?<m>.*)\\)$"; "주간(\(.m | sub("^all models$"; "전체")))")) + " \(.percent)%") | join(" · "))
             + (if $unread > 0 then " · 읽지 못한 한도 \($unread)줄(Claude Code 의 /usage 문구가 바뀌었다 — 하네스를 올린다)" else "" end))}
      end'
}

usage_json() {
  local stop budget raw
  stop="$(usage_stop_percent)"
  [[ "$stop" =~ ^[0-9]+$ ]] || stop=0
  budget="$(usage_budget_percent)"
  [[ "$budget" =~ ^[0-9]+$ ]] || budget=0
  if ! command -v claude >/dev/null 2>&1; then
    jq -cn '{result: "unavailable", reason: "claude CLI 가 없다"}'
    return 0
  fi
  if ! raw="$(with_timeout "$USAGE_TIMEOUT_SECONDS" claude -p /usage --output-format json --no-session-persistence 2>/dev/null)" \
     || ! raw="$(jq -r '.result // empty' <<<"$raw" 2>/dev/null)"; then
    jq -cn '{result: "unavailable", reason: "claude /usage 가 응답하지 않았다"}'
    return 0
  fi
  usage_from_text "$stop" "$budget" <<<"$raw"
}

# 멈출 기준에 닿은 한도의 리셋 시각 ("세션 resets …" · 쉼표로). 리셋 문장은 해석하지 않고 그대로 보인다.
usage_reset_text() {  # usage_reset_text <usage JSON>
  jq -r '[.limits[] | select(.percent >= $u.stopPercent) | .resets // "?"] | unique | join(" · ")' --argjson u "$1" <<<"$1"
}
