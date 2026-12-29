#!/usr/bin/env bash
#
# cli.sh — 명령들이 같이 쓰는 인자·출력·실행 헬퍼. source 전용.
#

# has_flag <flag> <args...>
has_flag() {
  local flag="$1" arg; shift
  for arg in "$@"; do [[ "$arg" == "$flag" ]] && return 0; done
  return 1
}

# flag_value <flag> <args...> → 플래그 다음 인자 (없으면 빈 문자열)
flag_value() {
  local flag="$1"; shift
  while [[ $# -gt 0 ]]; do
    [[ "$1" == "$flag" ]] && { printf '%s' "${2:-}"; return 0; }
    shift
  done
  return 0
}

# json_mode_of <args...> → --json 이 있으면 1
json_mode_of() { has_flag --json "$@" && echo 1 || echo 0; }

# emit <json-mode> <json-object> <human-text>
emit() {
  if [[ "$1" -eq 1 ]]; then printf '%s\n' "$2"; else printf '%s\n' "$3"; fi
}

# 지시문 출력 — JSON 이면 <작은 JSON 객체> + {prompt}, 아니면 지시문 그대로. 지시문은 jq 의 표준 입력으로 넘긴다:
#   --arg 로 넘기면 Windows 의 명령줄 한도(약 3만 2천 자)를 넘어 "Argument list too long" 으로 비었다(diff 가 큰 검증 지시, T32).
#   JSON 은 JSON 으로 받을 때만 만든다 — 전에는 글로 낼 때도 만들어 오류만 남겼다.
emit_prompt() {  # emit_prompt <json 모드 0|1> <작은 JSON 객체> <지시문>
  if [[ "$1" -eq 1 ]]; then printf '%s' "$3" | jq -Rsc --argjson extra "$2" '$extra + {prompt: .}'; else printf '%s\n' "$3"; fi
}

# 한 줄에 하나씩 → JSON 문자열 배열 (빈 줄 제외)
lines_to_json() { jq -Rsc 'split("\n") | map(select(length > 0))'; }

# 쉼표로 나눈 목록 → 한 줄에 하나씩
split_commas() { tr ',' '\n' <<<"$1" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | awk 'NF'; }

# run_step <command> → 출력 끝부분을 STEP_OUTPUT 에 담고 명령의 종료 코드를 돌려준다
#   실패하면 전체 출력을 STEP_LOG(임시 파일)에 둔다. 부른 쪽이 keep_step_log 로 .harness/runs/gate/ 에 옮기거나
#   drop_step_log 로 지운다 — 끝 몇십 줄(STEP_OUTPUT)만으로는 원인이 빠지는 도구가 있다(현장 보고 X2: Spring 테스트가
#   실패하면 끝 40줄이 모두 종료 로그였다). 성공하면 바로 지운다.
STEP_OUTPUT=""
STEP_LOG=""
STEP_CODE=0
run_step() {
  local command="$1" code=0
  drop_step_log
  STEP_LOG="$(temp_file)" || { STEP_LOG=""; STEP_OUTPUT="명령 출력을 받을 임시 파일을 만들지 못했다(TMPDIR=${TMPDIR:-}) — 실행하지 않았다"; return 1; }
  bash -c "$command" > "$STEP_LOG" 2>&1 || code=$?
  STEP_CODE="$code"
  STEP_OUTPUT="$(tail -n "$(cfg '.loop.failureTailLines')" "$STEP_LOG" | strip_terminal_codes)"   # 원본 로그는 그대로 둔다
  [[ "$code" -eq 0 ]] && drop_step_log
  return "$code"
}

# 방금 돈 단계(STEP_CODE)가 시험 실패가 아니라 돌지 못한 것이면 그 까닭 — 실패를 근거로 쓰는 곳(시험 이의 · 버그 재현)이 거른다
step_did_not_run_reason() {
  case "$STEP_CODE" in
    "$EXIT_LOCK_TIMEOUT") echo "빌드 잠금을 잡지 못했다(다른 빌드가 도는 중)" ;;
    126|127) echo "명령을 실행하지 못했다(종료 코드 $STEP_CODE — 명령 · 의존성이 없다)" ;;
  esac
}

drop_step_log() { [[ -n "$STEP_LOG" ]] && rm -f "$STEP_LOG"; STEP_LOG=""; return 0; }

# keep_step_log <이름> → 마지막으로 실패한 단계의 전체 출력을 .harness/runs/gate/<이름>.log 로 옮기고 그 경로(프로젝트 기준)를 출력
#   이름마다 마지막 실패 하나만 남는다(같은 기능이 다시 실패하면 덮는다). 남길 출력이 없으면 빈 출력.
keep_step_log() {
  [[ -n "$STEP_LOG" && -f "$STEP_LOG" ]] || return 0
  mkdir -p "$PROJECT_ROOT/.harness/runs/gate"
  mv -f "$STEP_LOG" "$PROJECT_ROOT/.harness/runs/gate/$1.log" || { drop_step_log; return 0; }
  STEP_LOG=""
  printf '%s\n' ".harness/runs/gate/$1.log"
}
