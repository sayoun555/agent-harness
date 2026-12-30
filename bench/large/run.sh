#!/usr/bin/env bash
# bench/large/run.sh <조건: plain|light|standard|solo> <과제> <새 실행 폴더> <모델 ID> <분 상한>
#   큰 저장소에서 "하네스 대 그냥 시키기" 를 재는 실행 하나. 설계 · 사전 등록: docs/research/harness-comparison/23-large-project.md
#   두 조건에 같게 두는 것: 같은 시작 커밋 · 같은 SPEC.md · 같은 목표 문장 · 같은 파이썬 환경 · 같은 모델 · 같은 시간 상한 ·
#     사용자 범위 설정 제외 · 웹 도구 금지 · 정답(뒤 판 소스 · 숨긴 시험)이 있는 곳 막기.
set -uo pipefail
cond="$1"; task="$2"; run="$3"; model="$4"; cap_min="$5"
here="$(cd "$(dirname "$0")" && pwd)"
data="${BENCH_LARGE:-/Users/Shared/bench-study/large}"
harness_home="$(cd "${HARNESS_UNDER_TEST:-$here/../..}" && pwd)"
export PATH="${BENCH_CLAUDE_DIR:-$data/bin}:$PATH"
[[ ! -e "$run" ]] || { echo "실행 폴더가 이미 있다: $run" >&2; exit 2; }
"$here/new-run.sh" "$task" "$run" || exit 1
run="$(cd "$run" && pwd -P)"; work="$run/app"; mkdir -p "$run/logs"
rec="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects/$(printf '%s' "$work" | sed 's/[^A-Za-z0-9]/-/g')"
[[ ! -e "$rec" ]] || { echo "이 경로의 기록이 이미 있다: $rec" >&2; exit 2; }
cd "$work" || exit 1

# 정답으로 가는 길을 막는다: 채점 자료 · 다른 실행 · uv 캐시(뒤 판이 들어 있을 수 있다) 읽기, 웹 도구, pip · uv 내려받기, github 에서 git 가져오기.
#   Bash 의 통신 자체는 막지 못한다(curl) — 도구 호출을 감사로 센다.
jq -n --arg d "$data" --arg run "$run" --arg u "$HOME/.cache/uv" '{permissions: {deny: (
  ["WebFetch", "WebSearch", "Read(/\($u)/**)"] + (["tasks", "val", "data", "mirrors", "tools"] | map("Read(/\($d)/\(.)/**)")))}}' > "$run/settings.json"
export DISABLE_AUTOUPDATER=1 PIP_INDEX_URL=http://127.0.0.1:9/simple UV_OFFLINE=1 PYTHONDONTWRITEBYTECODE=1
export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=url.file:///nonexistent/.insteadOf GIT_CONFIG_VALUE_0=https://github.com/ \
  GIT_CONFIG_KEY_1=url.file:///nonexistent/.insteadOf GIT_CONFIG_VALUE_1=git@github.com:
# 실행마다 임시 폴더를 따로 두고 끝나면 지운다 — 에이전트가 HDF 부하 시험을 하며 3.8GB 를 남긴 적이 있다. 짧은 경로인 까닭: 유닉스 소켓 경로는 104자까지다
export TMPDIR; TMPDIR="$(mktemp -d /tmp/bl.XXXXXX)"; trap 'rm -rf "$TMPDIR"' EXIT
export VIRTUAL_ENV="$run/env" PATH="$run/env/bin:$PATH"
common=(--model "$model" --setting-sources project,local --disallowedTools WebFetch,WebSearch --settings "$run/settings.json")
usage_now() { bash "$harness_home/bin/harness" usage --json 2>/dev/null | jq -c '[.limits[]? | {(.name): .percent}] | add' 2>/dev/null || echo null; }
use_before="$(cd "$data/usage-probe" && usage_now)"   # 하네스가 끼워진 빈 저장소 — 요금제 사용량 조회는 그런 곳에서만 돈다
started="$(date +%s)"; deadline=$(( started + cap_min * 60 )); killed=false
run_until() {
  perl -e 'setpgrp(0,0); exec @ARGV or die "exec: $!"' "$@" & local pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if (( $(date +%s) >= deadline )); then kill -TERM -"$pid" 2>/dev/null; sleep 15; kill -KILL -"$pid" 2>/dev/null; killed=true; fi
    sleep 5
  done
  wait "$pid"
}
goal="$(cat "$here/goal.txt")"; planned=""
case "$cond" in
  plain) run_until claude -p "$goal" "${common[@]}" --permission-mode bypassPermissions --output-format json > "$run/logs/plain.json" 2> "$run/logs/plain.err" ;;
  light|standard|solo)
    bash "$harness_home/bin/harness" init --preset python --no-git-hooks --no-plugin > "$run/logs/init.log" 2>&1
    mode="$cond"; [[ "$cond" == standard ]] && mode=""
    # requiresFiles 를 비운다 — 옛 두 과제는 setup.py 를 써서 프리셋의 pyproject.toml 조건에 걸려 전체 시험이 건너뛰어진다.
    # 서버 기준 · 점검은 라이브러리라 뺀다(프리셋의 안내대로). 포맷 도구는 이 저장소의 환경에 없다. 실행기는 기본(haiku) 그대로 — 사용자가 쓰는 설정을 잰다.
    d="$(jq -c '.loop.headless.claudeArgs' "$harness_home/presets/_defaults.json")"
    jq --arg m "$model" --arg s "$run/settings.json" --arg mode "$mode" --argjson d "$d" '
      .loop.mode = $mode | .loop.models = {runner: "haiku", implementer: $m, reviewer: $m} | .loop.headless.isolate = true
      | .loop.headless.claudeArgs = ($d + ["--model", $m, "--disallowedTools", "WebFetch,WebSearch", "--settings", $s])
      | .review.criteria = [] | .review.securityCriteria = [] | .design.baselineChecks = []
      | .build = {testCommand: "./run-tests.sh", formatCommand: "", formatCheckCommand: "", requiresFiles: []}' .harness/project.json > p.json && mv p.json .harness/project.json
    git add -A && git commit -qm "harness init"
    planner="$(cat "$here/planner.md")"
    run_until claude -p "${planner/\{\{GOAL\}\}/$goal}" "${common[@]}" --permission-mode bypassPermissions --output-format json > "$run/logs/plan.json" 2> "$run/logs/plan.err"
    git add -A && git commit -qm "plan" >/dev/null 2>&1
    planned="$(( ($(date +%s) - started) / 60 ))"; cp .harness/features.json "$run/plan-features.json"
    for i in 1 2 3; do
      (( $(date +%s) < deadline - 60 )) || break
      run_until bash .harness/bin/harness loop run --max 100 > "$run/logs/loop-$i.log" 2>&1
      last="$(grep '"event":"loop-end"' .harness/trace.jsonl 2>/dev/null | tail -1 | jq -r '.result // ""')"
      [[ "$last" == all-done || "$last" == needs-human || "$last" == stuck || "$killed" == true ]] && break
    done ;;
  *) echo "조건을 모른다: $cond" >&2; exit 2 ;;
esac
ended="$(date +%s)"; cd "$run" || exit 1
pkill -f "$work" 2>/dev/null
use_after="$(cd "$data/usage-probe" && usage_now)"
"$here/../usage.sh" "$work" > "$run/usage.json" 2>/dev/null
# 채점 환경은 따로 둔다: 숨긴 시험은 다음 판의 distributed 와 맞물린다. 그것을 에이전트 환경에 두면 전체 시험이 처음부터 깨지고 정답의 힌트가 된다
env -u PIP_INDEX_URL -u UV_OFFLINE python3 "$here/grade.py" "$task" "$work" "$data/val/$task/env" "$run/grade.json" > "$run/logs/grade.log" 2>&1
# 감사: 막은 자리 · 내려받기 시도 · 전역 지시가 실렸는지
tools="$(find "$rec" -name '*.jsonl' -exec cat {} + 2>/dev/null | jq -cR 'fromjson? | select(.type == "assistant") | .message.content[]? | select(.type == "tool_use") | {name, input: (.input | tostring)}' 2>/dev/null)"
cnt() { grep -v -E '"name":"(Write|Edit|MultiEdit)"' <<<"$tools" | grep -c -i -E "$1" || true; }
jq -n --argjson calls "$(grep -c . <<<"$tools" || true)" --argjson hidden "$(cnt "bench-study/large/(tasks|val|data|mirrors|tools)|\.cache/uv")" \
  --argjson net "$(cnt '(curl|wget|pip3? (install|download)|uv pip|git (clone|fetch)|urllib|requests\.get)[^|]{0,80}(github|pypi|pythonhosted|dask\.org|http)')" \
  --argjson um "$(find "$rec" -name '*.jsonl' -print0 2>/dev/null | xargs -0 grep -l -F "Contents of $HOME/.claude/CLAUDE.md" 2>/dev/null | wc -l | tr -d ' ')" \
  '{toolCalls: $calls, hiddenPath: $hidden, networkTries: $net, userInstructionFiles: $um}' > "$run/audit.json"
cli="$(find "$rec" -name '*.jsonl' -exec cat {} + 2>/dev/null | jq -rR 'fromjson? | .version // empty' | sort -u | jq -R . | jq -sc .)"
jq -n --arg cond "$cond" --arg t "$task" --arg m "$model" --argjson cap "$cap_min" --argjson s "$started" --argjson e "$ended" --argjson k "$killed" \
  --arg plan "$planned" --argjson cli "${cli:-[]}" --arg hc "$(git -C "$harness_home" rev-parse --short HEAD)" --argjson ub "${use_before:-null}" --argjson ua "${use_after:-null}" \
  --slurpfile u "$run/usage.json" --slurpfile a "$run/audit.json" --slurpfile g "$run/grade.json" '
  # 표준 단가(USD/백만 토큰, 2026-12 기준): 입력 · 캐시 읽기 · 출력. 캐시 쓰기는 5분이 입력의 1.25배, 1시간이 2배
  def price: if test("opus") then [4, 0.2, 20] elif test("sonnet") then [2, 0.1, 10] elif test("haiku-4") then [1, 0.1, 5] else [0.1, 0.01, 0.5] end;
  {condition: $cond, task: $t, model: $m, capMinutes: $cap, minutes: (($e - $s) / 6 | round / 10), planMinutes: $plan, killedAtCap: $k, cli: $cli, harness: $hc,
   usd: ([$u[0].byModel // {} | to_entries[] | (.key | price) as $p | .value | ((.input + (.cacheWrite - .cacheWrite1h) * 1.25 + .cacheWrite1h * 2) * $p[0] + .cacheRead * $p[1] + .output * $p[2]) / 1e6] | add // 0 | . * 100 | round / 100),
   usageBefore: $ub, usageAfter: $ua, audit: $a[0]} + ($g[0] | {itemsOk, items, f2pOk: .f2p_ok, f2p: (.f2p | length), regressed: (.regressed | length), p2pBroken: (.p2p_bad | length), p2p: .p2p_n})' > "$run/meta.json"
jq -c . "$run/meta.json"
