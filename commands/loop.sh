#!/usr/bin/env bash
#
# harness loop — 사람 없이 루프를 돌리는 트리거.
#
#   run [--max N] [--parallel N] [--plugin-dir 경로] [--dry-run] [--detach] [--wait-for-reset [--weekly-cap N]]
#       headless Claude 로 feature-loop 를 실행한다.
#       모델을 부르기 전에 사전 점검과 할 일을 먼저 본다. 실패하거나 할 일이 없으면 토큰을 쓰지 않고 끝난다.
#       이미 실행 중이면(잠금) 두 번째는 시작하지 않는다. 출력은 .harness/runs/ 에 남는다.
#       워크플로우가 끝날 때까지 기다린다(loop.headless.maxWaitMinutes, 0 = 끝까지). 끝나지 못하고 끊기면
#       (루프 종료 기록이 생기지 않으면) 보고서 · 원장 커밋을 대신 하고 1 로 끝난다.
#       --detach 면 터미널 · 세션과 떼어 띄우고 바로 돌아온다(출력은 .harness/runs/detached-*.out).
#       loop.headless.sandbox.enabled 면 Claude Code 샌드박스 안에서 띄운다 — 셸 명령이 작업 폴더 밖에 쓰지 못하고
#       허용 목록 밖과 통신하지 못한다(lib/sandbox.sh). --dry-run 이 넘길 설정을 보여 준다.
#       --wait-for-reset 이면 요금제 사용량 한도로 멈췄을 때 기준 아래로 내려올 때까지 기다렸다가 다시 돈다
#       (loop.usageWaitSeconds 마다 다시 읽는다, 기본 600). --weekly-cap N 이면 주간 사용량이 N% 에 닿을 때 끝낸다.
#   status [--json]
#       돌고 있는 루프(pid · 기록 · 멈춤 요청), 최근 기록, 진행 중인 기능.
#   stop [--now]
#       기본: 지금 기능을 마치고 멈춘다(다음 바퀴를 시작하지 않는다). 세션에서 돌린 루프에도 걸린다.
#       --now: headless claude 를 바로 끝낸다. 진행 중인 기능은 park 하고(반려 사유 · 시도 수는 남는다) 보고서를 남긴다.
#   tick --json
#       루프가 바퀴마다 부른다: 요금제 사용량 + 멈춤 요청(읽으면 지운다) + 시험 주인이 판정할 이의(disputes, 있을 때만).
#   schedule [cron식]
#       로컬 cron 에 넣을 줄을 출력한다. 시스템 cron 은 건드리지 않는다.
#
#   종료 코드: 0 실행 또는 할 일 없음 · 1 루프 실패 · 2 사용법 · 3 설정 · 4 이미 실행 중
#
set -euo pipefail
source "$HARNESS_HOME/lib/common.sh"
source "$HARNESS_HOME/lib/features.sh"
source "$HARNESS_HOME/lib/shim.sh"
source "$HARNESS_HOME/lib/mcp.sh"
source "$HARNESS_HOME/lib/agents.sh"
source "$HARNESS_HOME/lib/usage.sh"
source "$HARNESS_HOME/lib/sandbox.sh"
source "$HARNESS_HOME/lib/session_usage.sh"
require_commands git jq
project_is_plugged_in || die "$EXIT_CONFIG" "이 프로젝트에 하네스가 없다 (harness init)"
cd "$PROJECT_ROOT"

readonly EXIT_ALREADY_RUNNING=4
# headless claude 가 마지막 턴 뒤 백그라운드 작업(워크플로우)을 기다리는 한도. Claude Code 가 읽는 환경 변수다.
readonly CLAUDE_BACKGROUND_WAIT_ENV="CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS"
readonly LOCK_FILE="$PROJECT_HARNESS_DIR/loop.lock"   # 1줄: loop run 의 pid · 2줄: 기록 · 3줄: headless claude 의 pid · 4줄: 대기 중이면 그 사정
readonly RUNS_DIR="$PROJECT_HARNESS_DIR/runs"
readonly STOP_FILE="$RUNS_DIR/stop"                  # 멈춤 요청: after-current | now (runs/ 는 gitignore)

# ── 잠금 ────────────────────────────────────────────────────────────
lock_holder_alive() {
  [[ -f "$LOCK_FILE" ]] || return 1
  local pid
  pid="$(lock_line 1)"
  [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null
}

lock_line() { sed -n "${1}p" "$LOCK_FILE" 2>/dev/null || true; }

acquire_lock() {
  if lock_holder_alive; then
    info "⏳ loop: 이미 실행 중이다 (pid $(lock_line 1)) — 이번 트리거는 건너뛴다"
    exit "$EXIT_ALREADY_RUNNING"
  fi
  echo "$$" > "$LOCK_FILE"
  trap 'rm -f "$LOCK_FILE"' EXIT
}

# ── 모델을 부르기 전 점검 (토큰 0) ──────────────────────────────────
# 고를 수 있는 기능만 센다 — 앞 기능을 기다리는 기능만 남았으면 모델을 불러도 할 일이 없다.
#   시험 주인을 기다리는 이의도 센다 — 그것만 남은 원장에서 "할 일이 없다" 로 끝나면 시험 주인이 영영 뜨지 않는다(T30).
pending_count() { jq "$JQ_READY$JQ_OWNER_DISPUTE"' .features as $all | [.features[] | select(ready($all) or owner_dispute)] | length' "$(features_file)"; }

readonly USAGE_WAIT=10   # ready_or_exit: 요금제 사용량만 막았고 --wait-for-reset 이다 — 기다렸다가 다시 본다
readonly USAGE_READ_TRIES=5       # 기다리는 동안 사용량을 이만큼 잇달아 못 읽으면 끝낸다
readonly USAGE_RETRY_SECONDS=60   # 못 읽었을 때 다시 읽는 간격 (usageWaitSeconds 가 더 짧으면 그것)

ready_or_exit() {  # ready_or_exit [wait-reset 0|1] → 0 준비됨 · USAGE_WAIT · 그 밖에는 끝낸다
  local preflight
  preflight="$(bash "$HARNESS_HOME/commands/feature.sh" preflight --json 2>/dev/null)" || true
  if ! jq -e '.ok == true' <<<"$preflight" >/dev/null 2>&1; then
    if [[ "${1:-0}" -eq 1 ]] && jq -e '.usage.stop == true and (.problems | length) == 1' <<<"$preflight" >/dev/null 2>&1; then
      info "⏸ loop: $(jq -r '.problems[0]' <<<"$preflight")"
      return "$USAGE_WAIT"
    fi
    if jq -e '.problems' <<<"$preflight" >/dev/null 2>&1; then
      info "⛔ preflight 실패"; jq -r '.problems[] | "   - \(.)"' <<<"$preflight" >&2
    else
      info "$(bash "$HARNESS_HOME/commands/feature.sh" preflight 2>&1)"
    fi
    die "$EXIT_GATE_FAILED" "사전 점검 실패 — 모델을 부르지 않았다"
  fi
  if [[ "$(pending_count)" -eq 0 ]]; then
    info "✅ loop: 할 일이 없다 (고를 수 있는 pending · 시험 주인을 기다리는 이의 0 — 앞 기능 · 사람을 기다리는 기능은 세지 않는다) — 모델을 부르지 않았다"
    exit 0
  fi
}

# ── 실행 ────────────────────────────────────────────────────────────
loop_prompt() {  # loop_prompt <max> <parallel>
  local args
  # models: 사전 점검을 돌리는 첫 실행기부터 역할별 모델로 돌게 넘긴다(lib/common.sh:models_json). 정한 값이 없으면 넣지 않는다.
  args="$(jq -cn --argjson m "$1" --argjson p "$2" --argjson a "$(plugin_agents_json)" --arg root "$PROJECT_ROOT" \
    --argjson models "$(models_json)" \
    '{maxIterations: $m, parallel: $p, agents: $a, projectRoot: $root} + (if $models == null then {} else {models: $models} end)')"
  cat <<EOF
하네스 루프를 실행한다. 다른 일은 하지 않는다.
Workflow 도구를 다음 인자로 한 번 호출한다: { "scriptPath": "$(workflow_copy_path)", "args": $args }
끝나면 워크플로우가 돌려준 결과 JSON 을 그대로 출력한다. 요약하거나 고치지 않는다.
EOF
}

background_wait_ms() {  # loop.headless.maxWaitMinutes → 밀리초 (0 = 끝날 때까지)
  local minutes
  minutes="$(cfg '.loop.headless.maxWaitMinutes')"
  [[ "${minutes:-0}" =~ ^[0-9]+$ ]] || die "$EXIT_CONFIG" "loop.headless.maxWaitMinutes 는 0 이상의 정수(분): $minutes"
  echo $(( ${minutes:-0} * 60000 ))
}

# 워크플로우는 끝날 때 trace report 로 loop-end 를 남긴다. 실행 전후로 세어 끝까지 돌았는지 본다.
#   claude 의 종료 코드는 워크플로우가 끊겨도 0 이고, 로그 문구는 Claude Code 버전마다 다르다.
loop_end_count() {
  local file
  file="$(trace_file)"
  [[ -f "$file" ]] || { echo 0; return 0; }
  grep -c '"event":"loop-end"' "$file" || true
}

claude_command() {  # claude_command <plugin-dir> → 배열을 CLAUDE_ARGS 에
  CLAUDE_ARGS=(-p --output-format json)   # 끝에 결과 글과 함께 비용 · 토큰 · 턴이 온다 — trace 에 남긴다
  local extra next_is_settings=0 user_settings=()
  # claudeArgs 의 --settings 는 따로 모아 하나로 합친다(loop_settings_json) — claude 는 --settings 를 여러 번 주면 마지막 것만 쓴다(실측 T22)
  while IFS= read -r extra; do
    [[ -n "$extra" ]] || continue
    if [[ "$next_is_settings" -eq 1 ]]; then user_settings+=("$extra"); next_is_settings=0; continue; fi
    [[ "$extra" == --settings ]] && { next_is_settings=1; continue; }
    CLAUDE_ARGS+=("$extra")
  done < <(cfg_lines '.loop.headless.claudeArgs')
  [[ -n "$1" ]] && CLAUDE_ARGS+=(--plugin-dir "$1")
  # 자동 압축 창(loop.headless.autoCompactWindow) — 서브 에이전트는 세션의 창을 물려받는다(docs: sub-agents). 기본 1M:
  #   2.1.334+ 의 기본 400K 에서는 현장 구현자의 큰 기능 하나(최대 445K)도 압축될 수 있다. 사용자가 claudeArgs 에 직접 주면 그것을 쓴다
  local window
  window="$(cfg '.loop.headless.autoCompactWindow // ""')"
  if [[ -n "$window" && "$window" != null ]] && ! printf '%s\n' "${CLAUDE_ARGS[@]}" | grep -qx -- '--autocompact'; then
    CLAUDE_ARGS+=(--autocompact "$window")
  fi
  # 격리(loop.headless.isolate): 사용자 범위 설정(~/.claude — 전역 CLAUDE.md · MCP · 훅 · 플러그인 · 권한 · 모델)을 싣지 않는다.
  #   이 기계 실측(홈 밖 폴더): 루프 세션 첫 요청 47,856 → 20,000 토큰, 검증자 정의 하위 에이전트 첫 요청 7,674 → 3,848.
  #   요청마다 다시 실리는 값이다(docs/research/worker-session-cost.md — 앞 조사의 3,997 은 도구 없는 세션 값, T18).
  #   홈 아래 프로젝트는 상위 폴더 탐색으로 전역 CLAUDE.md 가 "project instructions" 로 실린다 — claudeMdExcludes 로 뺀다(T22, loop_settings_json).
  #   사용자 설정으로만 켠 하네스 플러그인은 빠지므로 그때는 이 하네스를 직접 싣는다.
  local loaded="$1"
  if loop_isolated; then
    CLAUDE_ARGS+=(--setting-sources project,local)
    if [[ -z "$1" ]] && ! plugin_enabled_for_project && [[ -f "$HARNESS_HOME/.claude-plugin/plugin.json" ]]; then
      CLAUDE_ARGS+=(--plugin-dir "$HARNESS_HOME"); loaded="$HARNESS_HOME"
    fi
  fi
  # 에이전트별 MCP 정의(prepare_agent_mcp) — 서버가 그 에이전트에게만 붙는다
  [[ -n "${HARNESS_AGENT_DEFS:-}" ]] && CLAUDE_ARGS+=(--agents "$HARNESS_AGENT_DEFS")
  # 실은 플러그인 폴더를 알린다 — 워크플로우 인자(loop_prompt)와 세션 안의 사전 점검이 그 정의의 이름을 쓴다(lib/agents.sh:plugin_loaded_by_loop)
  [[ -n "$loaded" ]] && export HARNESS_PLUGIN_DIR="$loaded"
  # macOS 샌드박스 루프의 브라우저 서버(lib/sandbox_browser.sh): 주소를 먼저 정해 --settings 의 env 로 넘긴다 — 서버는 run_once 가 띄운다
  BROWSER_SERVER_ENDPOINT=""
  if browser_server_wanted && [[ -z "$(browser_server_problem)" ]]; then browser_server_plan || BROWSER_SERVER_ENDPOINT=""; fi
  local settings
  settings="$(loop_settings_json ${user_settings[@]+"${user_settings[@]}"})" || die "$EXIT_CONFIG" "loop.headless.claudeArgs 의 --settings 값을 읽지 못했다(파일 경로나 JSON)"
  [[ -n "$settings" ]] && CLAUDE_ARGS+=(--settings "$settings")
  return 0
}

# headless claude 에 넘길 설정을 하나로 합친다 → JSON 한 줄(없으면 빈 출력).
#   claude 는 --settings 를 여러 번 주면 마지막 것만 쓴다 — 실측: 제외 설정 뒤에 deny 설정을 주자 deny 만 걸리고 제외는 무시됐다(T22).
#   그래서 사용자가 claudeArgs 에 준 --settings · 샌드박스(lib/sandbox.sh) · 격리의 전역 지시 제외를 한 객체로: 객체는 깊이 합치고 배열은 이어 붙인다.
#   격리: 홈 아래 프로젝트는 상위 폴더 탐색으로 <설정 폴더>/CLAUDE.md 가 "project instructions" 로 실려 --setting-sources 로 막히지 않는다 —
#   claudeMdExcludes 로 뺀다(실측: 홈 아래 23,917 → 19,889 토큰, 전역 규칙 문구 2 → 0).
loop_settings_json() {  # loop_settings_json [사용자 --settings 값…]
  local parts=() v
  for v in "$@"; do
    if [[ -f "$v" ]]; then parts+=("$(jq -c . "$v")") || return 1
    else parts+=("$(jq -c . <<<"$v" 2>/dev/null)") || return 1; [[ -n "${parts[${#parts[@]}-1]}" ]] || return 1; fi
  done
  sandbox_enabled && parts+=("$(sandbox_settings_json)")
  [[ -n "${BROWSER_SERVER_ENDPOINT:-}" ]] && parts+=("$(jq -cn --arg e "$BROWSER_SERVER_ENDPOINT" '{env: {PW_TEST_CONNECT_WS_ENDPOINT: $e}}')")
  if loop_isolated; then
    parts+=("$(jq -cn --arg d "$(claude_config_dir)" '{claudeMdExcludes: [($d + "/CLAUDE.md"), ($d + "/rules/**")]}')")
  fi
  [[ ${#parts[@]} -gt 0 ]] || return 0
  printf '%s\n' "${parts[@]}" | jq -cs '
    def merge($a; $b): if ($a | type) == "object" and ($b | type) == "object"
      then reduce ($b | keys_unsorted[]) as $k ($a; .[$k] = (if has($k) then merge(.[$k]; $b[$k]) else $b[$k] end))
      elif ($a | type) == "array" and ($b | type) == "array" then $a + ($b - $a) else $b end;
    reduce .[] as $x ({}; merge(.; $x))'
}

cmd_run() {
  local max parallel plugin_dir="" dry_run=0 detach=0 wait_reset=0 weekly_cap=""
  max="$(cfg '.loop.maxIterations')"
  parallel="$(cfg '.loop.parallel')"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --max)        max="${2:-}"; shift ;;
      --parallel)   parallel="${2:-}"; shift ;;
      --plugin-dir) plugin_dir="${2:-}"; shift ;;
      --dry-run)    dry_run=1 ;;
      --detach)     detach=1 ;;
      --wait-for-reset) wait_reset=1 ;;
      --weekly-cap) weekly_cap="${2:-}"; shift ;;
      *)            die "$EXIT_USAGE" "알 수 없는 옵션: $1" ;;
    esac
    shift
  done
  [[ "$max" =~ ^[1-9][0-9]*$ && "$parallel" =~ ^[1-9][0-9]*$ ]] || die "$EXIT_USAGE" "--max 와 --parallel 은 1 이상의 정수"
  [[ -z "$weekly_cap" || ( "$weekly_cap" =~ ^[1-9][0-9]*$ && "$weekly_cap" -le 100 ) ]] || die "$EXIT_USAGE" "--weekly-cap 은 1~100 의 정수(%)"

  require_features_file
  prepare_agent_mcp   # 사전 점검보다 먼저 — 사전 점검이 이 정의로 화면 확인 · Figma 에이전트의 연결을 센다
  local ready=0
  ready_or_exit "$wait_reset" || ready=$?
  if [[ "$detach" -eq 1 && "$dry_run" -eq 0 ]]; then   # 사용량 대기도 떼어 낸 쪽이 잠금을 잡고 한다
    local passed=()
    [[ "$wait_reset" -eq 1 ]] && passed+=(--wait-for-reset)
    [[ -n "$weekly_cap" ]] && passed+=(--weekly-cap "$weekly_cap")
    detach_run "$max" "$parallel" "$plugin_dir" ${passed[@]+"${passed[@]}"}
    return 0
  fi
  ensure_workflow_copy
  claude_command "$plugin_dir"
  local wait_ms
  wait_ms="$(background_wait_ms)"
  if [[ "$dry_run" -eq 1 ]]; then
    printf '%s=%s claude' "$CLAUDE_BACKGROUND_WAIT_ENV" "$wait_ms"; printf ' %q' "${CLAUDE_ARGS[@]}"; printf ' <프롬프트>\n\n'
    loop_prompt "$max" "$parallel"
    return 0
  fi
  command -v claude >/dev/null 2>&1 || die "$EXIT_CONFIG" "claude CLI 가 없다"

  acquire_lock
  mkdir -p "$RUNS_DIR"
  rm -f "$STOP_FILE"   # 잠금을 잡은 뒤에 — 앞 실행에 남은 멈춤 요청을 이번 실행에 걸지 않는다(돌고 있는 루프의 요청은 건드리지 않는다)
  # 기다리는 방식: below — 사전 점검이 사용량으로 막았다(기준 아래로 내려오면 돈다) · after-stop — 루프가 사용량으로 멈췄다
  local wait_mode="" reran=0
  [[ "$ready" -eq "$USAGE_WAIT" ]] && wait_mode=below
  while true; do
    if [[ -n "$wait_mode" ]]; then
      wait_for_usage_reset "$weekly_cap" "$wait_mode" || return 0
      ready=0
      ready_or_exit "$wait_reset" || ready=$?   # 기다리는 동안 사람이 원장을 바꿨을 수 있다 — 사전 점검부터 다시
      [[ "$ready" -eq "$USAGE_WAIT" ]] && { wait_mode=below; continue; }
    fi
    local rc=0
    run_once "$max" "$parallel" "$wait_ms" || rc=$?
    if [[ "$rc" -eq "$UNFINISHED" ]]; then
      if [[ "$wait_reset" -eq 1 ]] && usage_at_stop_line; then
        info "⏸ loop: $UNFINISHED_WHY — 계정 사용량이 기준에 닿아 있어 리셋을 기다린다"
        wait_mode=after-stop; continue
      fi
      die "$EXIT_GATE_FAILED" "loop: $UNFINISHED_WHY. 로그 끝을 본다. 계정 한도면 loop.usageStopPercent 를 낮추고(또는 --wait-for-reset), headless 대기 한도면 loop.headless.maxWaitMinutes"
    fi
    # 끝 단계 사이에 고를 기능이 생겼으면(끝 점검이 다시 연 기능 · 그 사이 승인) 한 번 더 돈다 — 현장 보고 AA3.
    #   한 번만: 끝 점검이 같은 기능을 계속 다시 열면 실행마다 되풀이된다. 그 기능은 시도 한도로 막힌다.
    if [[ "$(last_loop_end_result)" == more-work && "$reran" -eq 0 ]]; then
      reran=1; info "▶ loop: 끝 단계 사이에 고를 기능이 생겨 한 번 더 돈다"
      ready=0; ready_or_exit "$wait_reset" || ready=$?
      [[ "$ready" -eq "$USAGE_WAIT" ]] && wait_mode=below
      continue
    fi
    [[ "$wait_reset" -eq 1 && "$(last_loop_end_result)" == usage-limit ]] || return 0
    wait_mode=after-stop
  done
}

last_loop_end_result() { [[ -f "$(trace_file)" ]] && grep '"event":"loop-end"' "$(trace_file)" | tail -n 1 | jq -r '.result // empty' || true; }

# 요금제 사용량 한도로 멈췄다. 기준 아래로 내려올 때까지 다시 읽으며 기다린다(현장 보고 M: 세션이 따로 대기 명령을 돌렸다).
#   리셋 시각은 문장("resets Oct 21 at 7:20pm")이라 해석하지 않고 상태에 보여 주기만 한다. → 다시 돌면 0, 끝내면 1
#   다시 도는 조건은 "기준 아래" 가 아니라 "멈춘 뒤 세션 사용량이 내려갔다(리셋됐다)" 이다 — 루프는 기준 아래에서도 다음 기능이
#   계정 한도를 넘을 것 같으면 멈추므로(예상 멈춤), 기준만 보면 곧바로 다시 돌다 또 멈추기를 되풀이한다.
#   below(사전 점검이 사용량으로 막았을 때)는 기준 아래로 내려오면 돈다 — 아직 아무것도 시작하지 않았다.
wait_for_usage_reset() {  # wait_for_usage_reset <weekly-cap> [after-stop|below]
  local cap="$1" mode="${2:-after-stop}" usage interval week session stopped_at="" waited misses=0 retry
  interval="$(cfg '.loop.usageWaitSeconds')"; [[ "$interval" =~ ^[1-9][0-9]*$ ]] || interval=600
  retry=$(( interval < USAGE_RETRY_SECONDS ? interval : USAGE_RETRY_SECONDS ))
  while true; do
    usage="$(bash "$HARNESS_HOME/commands/usage.sh" --json 2>/dev/null)"
    if ! jq -e '.result == "ok"' <<<"$usage" >/dev/null 2>&1; then
      # 한 번 못 읽었다고 끝내지 않는다 — claude CLI 가 스스로 업데이트하는 동안 잠깐 못 읽었다(현장 보고 Q P2-1)
      misses=$((misses + 1))
      if (( misses >= USAGE_READ_TRIES )); then info "⏹ loop: 사용량을 ${misses}번 읽지 못해 기다리지 않고 끝낸다"; return 1; fi
      write_lock "" "" "사용량을 읽지 못했다 — ${retry}초 뒤 다시 읽는다(${misses}/${USAGE_READ_TRIES})"
      wait_or_stop "$retry" || return 1
      continue
    fi
    misses=0
    week="$(jq -r '[.limits[] | select(.name | startswith("Current week")) | .percent] | max // 0' <<<"$usage")"
    if [[ -n "$cap" && "$week" -ge "$cap" ]]; then
      trace_add loop-wait "$(jq -cn --arg s "$(jq -r .summary <<<"$usage")" --argjson c "$cap" '{result: "weekly-cap", usage: $s, cap: $c}')"
      info "⏹ loop: 주간 사용량 ${week}% 가 기준(${cap}%)에 닿아 끝낸다"; return 1
    fi
    session="$(jq -r '([.limits[] | select(.name == "Current session") | .percent] | max) // .highest' <<<"$usage")"
    [[ -n "$stopped_at" ]] || stopped_at="$session"
    if ! jq -e '.stop' <<<"$usage" >/dev/null && [[ "$mode" == below || "$session" -lt "$stopped_at" ]]; then
      trace_add loop-wait "$(jq -cn --arg s "$(jq -r .summary <<<"$usage")" '{result: "resumed", usage: $s}')"
      info "▶ loop: 사용량이 기준 아래로 내려왔다($(jq -r .summary <<<"$usage")) — 다시 시작한다"; return 0
    fi
    write_lock "" "" "사용량 대기 — $(jq -r .summary <<<"$usage") · 리셋 $(usage_reset_text "$usage")"
    wait_or_stop "$interval" || return 1
  done
}

# 정한 시간만큼 기다린다. 그 사이 멈춤 요청이 오면 1
wait_or_stop() {  # wait_or_stop <초>
  local waited=0
  while (( waited < $1 )); do
    [[ -f "$STOP_FILE" ]] && { rm -f "$STOP_FILE"; info "⏹ loop: 기다리는 중에 멈춤 요청을 받았다"; return 1; }
    sleep 1; waited=$((waited + 1))
  done
  return 0
}

write_lock() {  # write_lock <기록> <claude pid> <사정> — 1줄은 늘 이 loop run 의 pid
  printf '%s\n%s\n%s\n%s\n' "$$" "$1" "$2" "$3" > "$LOCK_FILE"
}

run_once() {  # run_once <max> <parallel> <wait-ms>
  local max="$1" parallel="$2" wait_ms="$3"
  local log code=0 ends_before finished=true
  log="$RUNS_DIR/$(date -u +%Y%m%dT%H%M%SZ).log"
  echo "$$" > "$LOCK_FILE"
  echo "${log#"$PROJECT_ROOT"/}" >> "$LOCK_FILE"
  info "▶ loop: pending $(pending_count)개, 최대 ${max}바퀴, 병렬 ${parallel} — 기록 ${log#"$PROJECT_ROOT"/}"
  ends_before="$(loop_end_count)"
  # claude 의 pid 를 잠금에 적고 그 자리에서 claude 가 된다(exec) — loop stop --now 가 끝낼 대상. 전경 실행이라 Ctrl-C 는 그대로다.
  local result="${log%.log}.json"
  # 화면 확인 MCP 를 감쌌으면 그 서버 코드 · 프로필을 모델 전에 둔다 — 없으면 검증자의 화면 확인이 모두 실패한다
  if [[ "${HARNESS_BROWSER_MCP_WRAPPED:-}" == 1 ]]; then
    { browser_profile_write >/dev/null && browser_mcp_install; } \
      || die "$EXIT_CONFIG" "loop: 화면 확인 MCP(@playwright/mcp)를 하네스 캐시에 받지 못했다($(browser_mcp_dir)). 모델을 부르지 않았다. 통신을 확인하거나, 격리 없이 돌리려면 loop.headless.sandbox.browserServer 를 false 로"
  fi
  # 브라우저 서버(macOS 샌드박스 루프 · Playwright): 모델을 부르기 전에 띄운다 — 못 띄우면 e2e 게이트가 모두 실패하므로 여기서 멈춘다
  if [[ -n "${BROWSER_SERVER_ENDPOINT:-}" ]]; then
    browser_server_start "$RUNS_DIR" \
      || die "$EXIT_CONFIG" "loop: 브라우저 서버를 띄우지 못했다 — $BROWSER_SERVER_WHY. 모델을 부르지 않았다. 브라우저 없이 돌리려면 loop.headless.sandbox.browserServer 를 false 로(e2e 는 샌드박스 안에서 실패한다)"
    info "🌐 loop: 브라우저 서버를 띄웠다(샌드박스 밖 · 통신 localhost 만, playwright-core $(browser_server_version)) — 기록 ${RUNS_DIR#"$PROJECT_ROOT"/}/browser-server.log"
  fi
  # HARNESS_LOOP=1 — 훅이 루프 안의 에이전트에게만 사람 전용 명령 · 판정 기준 편집을 막는다(lib/remote.sh)
  loop_prompt "$max" "$parallel" | env "$CLAUDE_BACKGROUND_WAIT_ENV=$wait_ms" HARNESS_LOOP=1 \
    bash -c 'echo "$$" >> "$1"; shift; exec "$@"' _ "$LOCK_FILE" claude "${CLAUDE_ARGS[@]}" > "$result" 2> "$log" || code=$?
  browser_server_stop
  [[ "$(loop_end_count)" -gt "$ends_before" ]] || finished=false
  trace_add loop-run "$(jq -cn --arg log "${log#"$PROJECT_ROOT"/}" --argjson code "$code" --argjson finished "$finished" \
    --argjson cost "$(run_cost_json "$result")" '{log: $log, exitCode: $code, finished: $finished} + $cost')"
  record_worker_usage "$result"
  sandbox_enabled && record_sandbox_violations "$result"
  append_result_text "$result" "$log"
  tail -n 40 "$log"
  # 멈춤 · 끊김은 아래에서 보고서를 다시 만든다(loop-usage 가 이미 trace 에 있어 함께 실린다)
  if [[ "$(cat "$STOP_FILE" 2>/dev/null)" == now ]]; then finish_stopped_loop "$log"; return 0; fi
  if [[ "$finished" != true ]]; then record_unfinished_loop "$log" "$code"; return "$UNFINISHED"; fi
  # 끝까지 돈 실행: 워크플로우는 세션 안에서 보고서를 만들어 그때는 워커별 사용량이 없다 — 세션이 끝난 지금 다시 만든다
  bash "$HARNESS_HOME/commands/trace.sh" report >/dev/null 2>&1 || true
  [[ "$code" -eq 0 ]] || die "$EXIT_GATE_FAILED" "loop: claude 가 $code 로 끝났다 — $log"
}

# 에이전트별 MCP: 붙일 수 있는 역할(화면 확인 · Figma)의 정의를 .harness/runs/agents.json 에 쓰고 HARNESS_AGENT_DEFS 로 알린다(lib/agents.sh).
#   claude --agents 로 넘겨 그 에이전트에게만 서버가 붙는다. 이 셸의 사전 점검과 세션 안의 사전 점검이 같은 파일로 이름 · 연결을 센다.
#   비밀값은 쓰지 않는다 — 서버가 이 프로세스의 환경 변수를 물려받는다(실측, T21). 붙일 역할이 없으면 아무것도 하지 않는다(예전과 같다).
prepare_agent_mcp() {
  local roles=() role defs="$RUNS_DIR/agents.json"
  rm -f "$defs"
  for role in $AGENT_MCP_ROLES; do [[ "$(agent_mcp_role_state "$role")" == ready ]] && roles+=("$role"); done
  [[ ${#roles[@]} -gt 0 ]] || return 0
  mkdir -p "$RUNS_DIR"
  agent_mcp_defs_json "${roles[@]}" > "$defs"
  jq -e 'type == "object" and length > 0' "$defs" >/dev/null 2>&1 || { rm -f "$defs"; return 0; }
  export HARNESS_AGENT_DEFS="$defs"
  # macOS 샌드박스 루프: 화면 확인 MCP 의 브라우저도 좁힌 격리로(lib/sandbox_browser.sh) — 서버 코드는 run_once 가 모델 전에 받는다
  if browser_mcp_wrap_wanted && browser_mcp_wrap_defs "$defs" "$(cfg '.loop.headless.agentMcp.browser.server')"; then
    export HARNESS_BROWSER_MCP_WRAPPED=1
  fi
}

# 세션이 끝난 뒤 워커(구현자 · 검증자 · 실행기)마다 쓴 토큰을 대화 기록에서 읽어 trace 에 loop-usage 로 남긴다(lib/session_usage.sh).
#   보고서의 "워커별 사용량" 이 이것을 읽는다. 결과 JSON 은 모델별 합계만 준다. 읽지 못해도 까닭을 남기고 루프는 그대로 간다.
record_worker_usage() {  # record_worker_usage <결과 파일>
  local payload
  payload="$(worker_usage_json "$1" 2>/dev/null)" || payload=""
  jq -e 'type == "object" and has("available")' <<<"$payload" >/dev/null 2>&1 \
    || payload='{"available":false,"reason":"대화 기록을 읽다가 실패했다(형식이 바뀌었을 수 있다)"}'
  # 그때의 문맥 예산을 함께 — 보고서가 예산을 넘은 기능을 알린다(context-budget R5)
  payload="$(jq -c --argjson b "$(context_budget)" '. + {contextBudget: $b}' <<<"$payload")"
  trace_add loop-usage "$payload"
}

# 샌드박스를 켠 실행: 막힌 통신 · 쓰기를 대화 기록에서 모아 trace 에 loop-sandbox 로 남기고 한 줄로 알린다(lib/sandbox.sh).
#   보고서의 "샌드박스에 막힌 것" 이 이것을 읽는다. 읽지 못해도 까닭을 남기고 루프는 그대로 간다.
record_sandbox_violations() {  # record_sandbox_violations <결과 파일>
  local payload line
  payload="$(sandbox_violations_json "$1" 2>/dev/null)" || payload=""
  jq -e 'type == "object" and has("available")' <<<"$payload" >/dev/null 2>&1 \
    || payload='{"available":false,"reason":"대화 기록을 읽다가 실패했다(형식이 바뀌었을 수 있다)"}'
  trace_add loop-sandbox "$payload"
  line="$(sandbox_violations_line "$payload")"
  [[ -n "$line" ]] && info "🧱 $line"
  return 0
}

# headless 결과(JSON)의 비용 · 토큰 · 턴 · 시간 → trace 칸 (JSON 이 아니면 {}). 구독이면 비용은 청구액이 아니라 API 단가로 환산한 값이다.
run_cost_json() {  # run_cost_json <결과 파일>
  jq -c 'if type == "object" and .type == "result" then
      {costUsd: .total_cost_usd, inputTokens: .usage.input_tokens, outputTokens: .usage.output_tokens,
       cacheReadTokens: .usage.cache_read_input_tokens, cacheWriteTokens: .usage.cache_creation_input_tokens,
       turns: .num_turns, durationMs: .duration_ms}
      | with_entries(select(.value != null))
    else {} end' "$1" 2>/dev/null || echo '{}'
}

# 사람이 읽는 기록에는 결과 글만 붙인다. JSON 이 아니면(예전 CLI · 끊긴 출력) 받은 그대로 붙인다.
append_result_text() {  # append_result_text <결과 파일> <기록>
  [[ -s "$1" ]] || return 0
  jq -er 'select(type == "object" and .type == "result") | .result // ""' "$1" >> "$2" 2>/dev/null || cat "$1" >> "$2"
}

# 터미널 · 대화 세션의 도구 시간 제한과 떼어 띄운다(현장 보고 J14). 사전 점검은 이미 했다.
detach_run() {  # detach_run <max> <parallel> <plugin-dir> [run 옵션...]
  local out max="$1" parallel="$2" plugin_dir="$3"; shift 3
  mkdir -p "$RUNS_DIR"
  out="$RUNS_DIR/detached-$(date -u +%Y%m%dT%H%M%SZ).out"
  nohup bash "$HARNESS_HOME/commands/loop.sh" run --max "$max" --parallel "$parallel" ${plugin_dir:+--plugin-dir "$plugin_dir"} "$@" > "$out" 2>&1 < /dev/null &
  info "▶ loop: 떼어 띄웠다 (pid $!) — 출력 ${out#"$PROJECT_ROOT"/}. 상태: harness loop status · 멈춤: harness loop stop"
}

# loop stop --now 로 끝났다. 진행 중인 기능의 이번 시도를 park 해 트리를 비우고(반려 사유 · 시도 수는 남는다),
# 워크플로우가 끝에 하던 보고서 · 원장 커밋을 대신 한다.
# 하던 시도는 끊긴 실행과 같이 이어 하기로 보관한다(park --resume) — 다음 구현이 되살려 이어 한다. 예전에는 참고용으로만 보관해
#   다음 구현자가 하던 일을 처음부터 다시 했고, 그렇게 고른 이유는 기록에 없었다(워크플로우 문서를 쓰며 찾음). 버리려면 사람이 reset.
finish_stopped_loop() {  # finish_stopped_loop <log>
  local parked kept
  rm -f "$STOP_FILE"
  IFS=$'\t' read -r parked kept < <(park_in_flight_for_resume)
  local why="사람이 멈췄다(loop stop --now)"
  [[ -n "$parked" ]] && why="$why — 이어서 할 시도를 보관: $parked"
  [[ -n "$kept" ]] && why="$why — 보관하지 못함(범위를 가를 수 없다): $kept"
  bash "$HARNESS_HOME/commands/trace.sh" report --stop-reason stopped --reason "$why" >/dev/null 2>&1 || true
  info "⏹ loop: $why"
}

# ── 멈춤 · 상태 ────────────────────────────────────────────────────
# 한 프로세스와 그 자손(서브에이전트 · 빌드)을 끝낸다. pgrep 이 없으면(Windows) 그 프로세스만.
kill_tree() {  # kill_tree <pid>
  local child
  if command -v pgrep >/dev/null 2>&1; then
    for child in $(pgrep -P "$1" 2>/dev/null); do kill_tree "$child"; done
  fi
  kill -TERM "$1" 2>/dev/null || true
}

cmd_stop() {
  local claude_pid
  mkdir -p "$RUNS_DIR"
  if [[ "${1:-}" != "--now" ]]; then
    echo after-current > "$STOP_FILE"
    if lock_holder_alive; then info "⏸ loop: 지금 기능을 마치면 멈춘다 (pid $(lock_line 1))"
    else info "⏸ loop: loop run 이 돌고 있지 않다 — 세션에서 돌고 있는 루프면 다음 기능을 시작하기 전에 멈춘다"; fi
    return 0
  fi
  lock_holder_alive || { echo after-current > "$STOP_FILE"; info "⏸ loop: loop run 이 돌고 있지 않다(끝낼 headless claude 가 없다) — 세션의 루프는 다음 기능 전에 멈춘다"; return 0; }
  claude_pid="$(lock_line 3)"
  echo now > "$STOP_FILE"
  [[ -n "$claude_pid" ]] && kill_tree "$claude_pid"
  info "⏹ loop: headless claude(pid ${claude_pid:-?})를 끝냈다 — loop run 이 진행 중인 기능을 park 하고 보고서를 남긴다"
}

cmd_tick() {
  local usage stop=false spent
  [[ "${1:-}" == --json ]] && shift
  spent="$(flag_value --spent "$@")"
  usage="$(bash "$HARNESS_HOME/commands/usage.sh" --json 2>/dev/null)"
  jq -e 'type == "object"' <<<"$usage" >/dev/null 2>&1 || usage='{"result":"unavailable"}'
  if [[ -f "$STOP_FILE" ]]; then   # 읽으면 지운다 — 다음 실행에 남지 않게
    stop=true; rm -f "$STOP_FILE"
    # 받은 것을 trace 에 남긴다 — 파일이 지워져도 loop status 가 "받았다, 마무리 중" 을 보여 준다(현장 보고 V1)
    trace_add loop-stop '{"result":"accepted"}'
  fi
  [[ "$spent" =~ ^[0-9]+$ ]] && trace_usage_tick "$usage" "$spent"
  # 시험 주인이 판정할 이의(docs/design/acceptance-disputes.md D5) — 바퀴 처음에 루프가 시험 주인을 띄운다. 이미 부르는 명령에 실어
  #   실행기 호출을 늘리지 않는다(없으면 칸을 싣지 않는다).
  local disputes='[]'
  [[ -f "$(features_file)" ]] && disputes="$(jq -c "$JQ_OWNER_DISPUTE"' [.features[] | select(owner_dispute) | .id]' "$(features_file)")"
  jq -c --argjson s "$stop" --argjson d "$disputes" '. + {stopRequested: $s} + (if ($d | length) > 0 then {disputes: $d} else {} end)' <<<"$usage"
}

# 이번 실행이 멈춤 요청을 받은 시각 — 마지막 loop-run(앞 실행의 끝) 뒤의 loop-stop accepted (없으면 빈 출력)
stop_accepted_at() {
  [[ -f "$(trace_file)" ]] || return 0
  jq -rs '(map(select(.event == "loop-run")) | last | .ts // "") as $prev
          | map(select(.event == "loop-stop" and .result == "accepted" and .ts > $prev)) | last | .ts // empty' "$(trace_file)"
}

cmd_status() {
  local running=false log claude events in_flight
  lock_holder_alive && running=true
  log="$(lock_line 2)"; claude="$(lock_line 3)"
  [[ "$running" == true ]] || { log="$(ls -t "$RUNS_DIR"/*.log 2>/dev/null | awk 'NR == 1')"; log="${log#"$PROJECT_ROOT"/}"; claude=""; }
  events="$( [[ -f "$(trace_file)" ]] && tail -n 5 "$(trace_file)" | jq -sc 'map({ts, event, feature, result})' || echo '[]')"
  in_flight="$(bash "$HARNESS_HOME/commands/feature.sh" status --json 2>/dev/null | jq -c '.inFlight // []' || echo '[]')"
  if [[ "${1:-}" == "--json" ]]; then
    jq -cn --argjson r "$running" --arg pid "$( [[ "$running" == true ]] && lock_line 1)" --arg log "$log" --arg c "$claude" \
      --arg stop "$(cat "$STOP_FILE" 2>/dev/null)" --argjson e "$events" --argjson f "$in_flight" \
      --arg waiting "$( [[ "$running" == true ]] && lock_line 4)" \
      '{running: $r, pid: $pid, log: $log, claudePid: $c, waiting: $waiting, stopRequested: $stop, recent: $e, inFlight: $f}'
    return 0
  fi
  if [[ "$running" == true ]]; then echo "▶ 돌고 있다 — pid $(lock_line 1)${claude:+ · claude $claude} · 기록 $log"
  else echo "⏹ 돌고 있지 않다${log:+ — 마지막 기록 $log}"; fi
  [[ "$running" == true && -n "$(lock_line 4)" ]] && echo "대기: $(lock_line 4)"
  [[ -f "$STOP_FILE" ]] && echo "멈춤 요청: $(cat "$STOP_FILE") — 루프가 다음 바퀴에 읽는다(지금 기능은 마친다)"
  [[ "$running" == true && -n "$(stop_accepted_at)" ]] && echo "멈춤: 요청을 받았다($(stop_accepted_at)) — 다음 기능은 시작하지 않는다. 보고서를 쓰고 끝난다"
  echo "최근:"; jq -r '.[] | "  \(.ts) \(.event) \(.feature // "") \(.result // "")"' <<<"$events"
  [[ "$in_flight" == "[]" ]] || { echo "진행 중:"; jq -r '.[] | "  \(.id) \(.status) " + (if .scope == null then "범위 없음" else "범위 \(.scope | length)개" end)' <<<"$in_flight"; }
  return 0
}

# 워크플로우가 끝나기 전에 끊겼다. 워크플로우가 끝에 하던 일(보고서 · 원장 커밋)을 대신 하고 실패로 끝낸다.
#   하지 않으면 끊기기 전까지의 실패 사유 · 대조표 · 질문이 커밋되지 않은 원장에만 남는다.
#   진행 중이던 기능은 판정을 받지 않은 채 남는다(오류 · 계정 한도 · 대기 한도). 그대로 두면 범위 없는 진행 중 기능이 다음 실행의
#   다른 기능을 막고, 커밋 운용에서는 트리가 깨끗하지 않아 사전 점검이 멈춘다(현장 보고 N). 그 시도를 park --resume 으로 보관한다 —
#   다음에 그 기능의 구현을 시작할 때 되살려 이어서 한다.
# 끝나지 못한 실행: 하던 시도를 이어 하기로 보관하고 보고서를 남긴다. 끝낼지(종료 1) · 기다릴지는 부른 쪽이 정한다 —
#   --wait-for-reset 이고 계정 사용량이 기준에 닿아 있으면 한도로 끊긴 것이라 리셋을 기다린다(워크플로우 문서를 쓰며 찾음: 예전에는
#   여기서 바로 끝나 --wait-for-reset 이 기다리지 않았다).
readonly UNFINISHED=10
UNFINISHED_WHY=""
record_unfinished_loop() {  # record_unfinished_loop <log> <claude 종료 코드>
  local log="${1#"$PROJECT_ROOT"/}" code="${2:-0}" parked kept
  IFS=$'\t' read -r parked kept < <(park_in_flight_for_resume)
  UNFINISHED_WHY="워크플로우가 끝나기 전에 끊겼다(claude 종료 코드 $code, 로그 $log)"
  [[ -n "$parked" ]] && UNFINISHED_WHY="$UNFINISHED_WHY — 이어서 할 시도를 보관: $parked"
  [[ -n "$kept" ]] && UNFINISHED_WHY="$UNFINISHED_WHY — 보관하지 못함(범위를 가를 수 없다): $kept"
  bash "$HARNESS_HOME/commands/trace.sh" report --stop-reason interrupted --reason "$UNFINISHED_WHY" >/dev/null 2>&1 || true
}

usage_at_stop_line() { bash "$HARNESS_HOME/commands/usage.sh" --json 2>/dev/null | jq -e '.result == "ok" and .stop == true' >/dev/null 2>&1; }

cmd_schedule() {
  local cron="${1:-0 3 * * *}"
  cat <<EOF
# crontab -e 에 아래 한 줄을 넣는다 (하네스는 시스템 cron 을 바꾸지 않는다)
$cron cd $(printf '%q' "$PROJECT_ROOT") && $(printf '%q' "$PROJECT_HARNESS_DIR/bin/harness") loop run >> $(printf '%q' "$RUNS_DIR/cron.log") 2>&1
EOF
}

source "$HARNESS_HOME/lib/trace.sh"
source "$HARNESS_HOME/lib/cli.sh"
case "${1:-}" in
  run)      shift; cmd_run "$@" ;;
  status)   shift; cmd_status "$@" ;;
  stop)     shift; cmd_stop "$@" ;;
  tick)     shift; cmd_tick "$@" ;;
  schedule) shift; cmd_schedule "$@" ;;
  *)        die "$EXIT_USAGE" "사용: harness loop <run|status|stop|tick|schedule>" ;;
esac
