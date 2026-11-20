#!/usr/bin/env bash
#
# trace.sh — 루프 실행 기록(JSONL). 노드마다 한 줄.
#   반복 감지·비용 추적·부품 빼 보기 실험의 원천 데이터다. source 전용.
#

trace_file() { project_path "$(cfg '.state.traceFile')"; }

# trace_add <event> <json-object> — ts·event 를 붙여 한 줄 추가한다.
trace_add() {
  local event="$1" payload="${2:-}" file
  [[ -z "$payload" ]] && payload='{}'
  file="$(trace_file)"
  mkdir -p "$(dirname "$file")"
  jq -cn --arg ts "$(utc_now)" --arg event "$event" --argjson payload "$payload" \
    '{ts: $ts, event: $event} + $payload' >> "$file"
}

# 루프의 바퀴마다(그리고 끝날 때) 사용량과 누적 출력 토큰을 남긴다. 보고서가 바퀴 사이 증가로 기능당 비용을 잰다(모델 호출 없음).
#   세션 · 주간 %는 /usage 를 읽지 못하면 비운다. 누적 출력 토큰은 루프 한 번(Workflow 한 번) 안에서만 이어진다.
trace_usage_tick() {  # trace_usage_tick <usage JSON> <누적 출력 토큰>
  trace_add tick "$(jq -c --argjson spent "$2" '
    {outputTokens: $spent}
    + (if .result == "ok" then
         {session: ([.limits[] | select(.name == "Current session") | .percent] | max),
          week: ([.limits[] | select(.name | startswith("Current week")) | .percent] | max)}
       else {} end)' <<<"$1")"
}
