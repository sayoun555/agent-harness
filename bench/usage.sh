#!/usr/bin/env bash
# bench/usage.sh <작업 폴더> → 그 폴더에서 돈 모든 세션 · 하위 에이전트의 토큰 합(모델별 · 종류별) JSON
#   왜: 네 조건(plain · ralph · anthropic-ref · harness)이 세션 · 에이전트를 쓰는 방식이 다 달라도, Claude Code 는 모두
#   <설정 폴더>/projects/<작업 폴더를 바꾼 이름>/ 아래에 기록을 남긴다. 같은 자를 쓰려고 그 폴더 전체를 같은 규칙으로 센다.
#   - 한 응답이 내용 블록마다 겹쳐 적혀 message.id 로 하나만 센다(docs/research/worker-session-cost.md 실측 4)
#   - 폴더 이름: 실제 경로의 영숫자가 아닌 글자를 '-' 로(실측: /private/tmp/wu-e2e2 → -private-tmp-wu-e2e2)
set -euo pipefail
dir="$(cd "$1" && pwd -P)"
cfg="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
proj="$cfg/projects/$(printf '%s' "$dir" | sed 's/[^A-Za-z0-9]/-/g')"
[[ -d "$proj" ]] || { jq -cn --arg p "$proj" '{available: false, reason: "기록 폴더가 없다", path: $p}'; exit 0; }
find "$proj" -name '*.jsonl' -print0 | xargs -0 cat 2>/dev/null | jq -cnR '
  [inputs | fromjson? | select(type == "object" and .type == "assistant" and (.message.usage | type) == "object")
   | {id: (.message.id // ""), model: (.message.model // "?"), u: .message.usage, sid: (.sessionId // "")}]
  | group_by(.id) | map(last) | map(select(.model != "<synthetic>")) as $m
  | {available: true, requests: ($m | length), sessions: ($m | map(.sid) | unique | length),
     byModel: ($m | group_by(.model) | map({key: .[0].model, value: {
        requests: length,
        input: (map(.u.input_tokens // 0) | add), cacheWrite: (map(.u.cache_creation_input_tokens // 0) | add),
        cacheWrite1h: (map(.u.cache_creation.ephemeral_1h_input_tokens // 0) | add),   # cacheWrite 안의 1시간 캐시 몫 — 단가가 입력의 2배다(5분은 1.25배)
        cacheRead: (map(.u.cache_read_input_tokens // 0) | add), output: (map(.u.output_tokens // 0) | add)}}) | from_entries)}'
