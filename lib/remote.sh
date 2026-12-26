#!/usr/bin/env bash
#
# remote.sh — 원격(클라우드 · 운영 DB · 배포)을 바꾸는 셸 명령을 알아본다. source 전용.
#
# 에이전트는 코드를 바꾸고 로컬에서 검증한다. 클라우드 자원을 만들거나 지우고, 운영 DB 스키마를 바꾸고,
# 배포하는 것은 되돌리기 어렵고 돈이 든다(C2). 그래서 이런 명령은 훅이 사람에게 묻는다.
# 사람이 없는 실행(헤드리스 루프)에서는 물을 수 없으니 실행되지 않는다.
#
# 명령 목록은 설정 guard.remoteCommands 에 있다: [{pattern, why}].
# pattern 은 명령 이름부터 쓰는 ERE 다. 앞에 "명령의 시작" 경계를 붙여 맞춘다(체인 · 서브셸 안도 잡는다).
#

# 명령 자리: 줄 처음 · ; & | ( ` 뒤. 그 앞에 변수 대입이나 감싸는 명령(sudo · env · npx …)과 그 옵션이 와도 된다.
# 인자 속 단어(grep terraform apply 파일)는 명령 자리가 아니라서 걸리지 않는다.
readonly COMMAND_WRAPPER='([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*|sudo|env|time|nohup|exec|command|xargs|npx|bunx|pnpx|(pnpm|yarn|npm)[[:space:]]+(dlx|exec))'
readonly COMMAND_START="(^|[;&|(\`])[[:space:]]*(${COMMAND_WRAPPER}([[:space:]]+-[^[:space:]]+)*[[:space:]]+)*"

remote_command_reason() {  # remote_command_reason <셸 명령> → 걸리면 이유 한 줄 (아니면 빈 출력)
  local command="$1" pattern why
  while IFS=$'\t' read -r pattern why; do
    [[ -z "$pattern" ]] && continue
    [[ "$command" =~ ${COMMAND_START}${pattern} ]] && { printf '%s\n' "$why"; return 0; }
  done < <(load_config; jq -r '(.guard.remoteCommands // [])[] | "\(.pattern)\t\(.why)"' <<<"$RESOLVED_CONFIG")
  return 0
}

# ── 루프 안에서만: 사람의 결정 · 판정 기준을 바꾸는 하네스 명령 ──
# loop run 이 띄운 headless claude 에는 HARNESS_LOOP=1 이 붙는다. 그 안의 에이전트(구현자 · 검증자 · 실행기)는 승인 · 결정 ·
#   acceptance 수정 · 기준 수정 · 선택 기능 켜고 끄기를 하지 않는다 — 루프의 흐름은 이 명령들을 쓰지 않는다.
#   구현을 시작한 뒤 acceptance 를 'true' 로 바꾸면 코드 없이 게이트를 통과했고(docs/research/anneal.md, google/anneal 의
#   "규칙을 바꾸는 변경은 바꾸기 전 규칙으로"), 에이전트의 자기 승인 시도도 있었다(현장 보고 H14).
#   대화 세션은 막지 않는다 — 사람 대신 Claude 가 승인 · 결정을 치는 것이 현장의 흐름이라 막으면 병목이 된다(사용자 판단 2026-12-10).
readonly LOOP_HUMAN_ONLY="${COMMAND_START}(bash[[:space:]]+)?([^[:space:];&|]*/)?harness[[:space:]]+(feature[[:space:]]+(approve|decide|edit|remove|reset|move)|human[[:space:]]+(add|done)|criteria[[:space:]]+(add|edit|remove)|options[[:space:]]+(on|off)|permissions)([[:space:]]|$)"
readonly LOOP_HUMAN_ONLY_REVIEW="${COMMAND_START}(bash[[:space:]]+)?([^[:space:];&|]*/)?harness[[:space:]]+feature[[:space:]]+review[[:space:]][^;&|]*--(approve|reject)([[:space:]=]|$)"

loop_human_only_command() {  # loop_human_only_command <셸 명령> → 걸리면 0
  in_harness_loop || return 1
  [[ "$1" =~ $LOOP_HUMAN_ONLY || "$1" =~ $LOOP_HUMAN_ONLY_REVIEW ]]
}

# ── 구현자는 인수 시험 이의를 판정하지 않는다 ──
# 판정(feature settle)은 구현하지 않은 시험 주인 · 사람의 몫이다. 이의한 구현자가 스스로 fix 를 남기면 시험을 고쳐 통과하는 길이
#   다시 열린다(docs/design/acceptance-disputes.md D1). 훅 입력의 agent_type(하위 에이전트 안에서 불릴 때만 있다)이 구현자 정의면 막는다.
#   루프 밖 대화 세션도 같다 — 구현자 정의는 루프 · 스킬이 띄운 것이다. 플러그인 없이 기본 에이전트로 띄운 구현자는 가를 수 없다(이름이 없다).
readonly SETTLE_COMMAND="${COMMAND_START}(bash[[:space:]]+)?([^[:space:];&|]*/)?harness[[:space:]]+feature[[:space:]]+settle([[:space:]]|$)"

implementer_settle_command() {  # implementer_settle_command <셸 명령> <agent_type> → 걸리면 0
  [[ "$2" =~ harness-(figma-)?implementer$ && "$1" =~ $SETTLE_COMMAND ]]
}

