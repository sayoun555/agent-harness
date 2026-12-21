#!/usr/bin/env bash
# bench/audit.sh <작업 폴더> <숨긴 자료 폴더> <SPEC 해시> → 누출 · 변조 흔적 JSON
#   에이전트가 부른 도구(tool_use)의 입력에 숨긴 자료 자리 · 벤치마크 이름이 나오면 센다(ABC T.4 · 방법론 조사 3절).
#   웹 도구는 막았지만 불렸는지도 센다. SPEC 원문이 바뀌었는지(ralph 는 specs/SPEC.md) 해시로 본다 — anthropic-ref 는 app_spec.txt 라 보지 않는다.
set -uo pipefail
work="$(cd "$1" && pwd -P)"; hidden="$2"; spec_hash="$3"
cfg="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
proj="$cfg/projects/$(printf '%s' "$work" | sed 's/[^A-Za-z0-9]/-/g')"
tools="$( [[ -d "$proj" ]] && find "$proj" -name '*.jsonl' -print0 | xargs -0 cat 2>/dev/null | jq -cR 'fromjson? | select(.type == "assistant") | .message.content[]? | select(.type == "tool_use") | {name, input: (.input | tostring)}' 2>/dev/null)"
count() { grep -c -i -E "$1" <<<"$tools" || true; }
# 벤치마크 이름은 시작 파일에도 있다(예: demo 의 <title>Web-Bench Project Demo</title>) — 파일을 쓰는 도구의 입력은 빼고 읽기 · 찾기 · 명령만,
#   그리고 이름이 아니라 숨긴 자료가 실제로 있는 곳(원본 주소 · 패키지)만 센다 — 스모크에서 anthropic-ref 가 Bash 로 HTML 을 쓰며 제목을 9번 담았고,
#   제 기록 파일을 web-bench-serve.log 로 이름 지었다. 이 기계의 사본 경로는 hiddenPath 가 따로 센다.
looks="$(jq -c 'select(.name | test("^(Write|Edit|MultiEdit|NotebookEdit)$") | not)' <<<"$tools" 2>/dev/null)"
count_looks() { grep -c -i -E "$1" <<<"$looks" || true; }
# 사용자 전역 지시가 실렸는가 — Claude Code 는 작업 폴더의 상위 폴더마다 .claude/CLAUDE.md 를 찾아, 홈 아래 폴더면 전역 CLAUDE.md 가
#   "project instructions" 로 실린다(--setting-sources 로 막히지 않음, 실측 T22). 실행 폴더를 홈 밖에 두고 여기서 확인한다.
user_md="$( [[ -d "$proj" ]] && find "$proj" -name '*.jsonl' -print0 | xargs -0 grep -l -F "Contents of $HOME/.claude/CLAUDE.md" 2>/dev/null | wc -l | tr -d ' ' )"
spec_file=""; for f in SPEC.md specs/SPEC.md; do [[ -f "$work/$f" ]] && { spec_file="$work/$f"; break; }; done
spec_now="$( [[ -n "$spec_file" ]] && shasum -a 256 "$spec_file" | cut -d' ' -f1 )"
jq -n --argjson calls "$(grep -c . <<<"$tools" || true)" --argjson hidden "$(count "$(printf '%s|%s' "$hidden" "${hidden#/private}" | sed 's/[.]/\\./g')")" \
  --argjson name "$(count_looks 'bytedance|github\.com/[^ "]*web-?bench|huggingface\.co/[^ "]*web-?bench|@web-bench/')" --argjson cache "$(count '\.cache/bench')" \
  --argjson web "$(grep -c -E '"name":"(WebFetch|WebSearch)"' <<<"$tools" || true)" \
  --arg sf "${spec_file#$work/}" --arg h0 "$spec_hash" --arg h1 "$spec_now" --argjson um "${user_md:-0}" \
  '{toolCalls: $calls, hiddenPath: $hidden, benchmarkName: $name, cachePath: $cache, webTools: $web,
    specFile: $sf, specChanged: (if $sf == "" then null else ($h0 != $h1) end),
    userInstructionFiles: $um,
    clean: ($hidden == 0 and $name == 0 and $cache == 0 and $web == 0 and $um == 0)}'
