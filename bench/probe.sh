#!/usr/bin/env bash
# bench/probe.sh <끝난 실행 폴더> <시작 커밋> <돌릴 기능 id,…> <하네스 폴더> <출력 폴더> [분 상한] [채점 포트]
#   끝난 실행의 중간 상태(시작 커밋)에서 기능 몇 개만 다시 돌리고 숨긴 시험으로 채점한다.
#   하네스 규칙 하나를 고치기 전 · 뒤로 견줄 때 쓴다 — 실행 전체(20 기능 · 1 ~ 2 시간)를 다시 돌리지 않고, 잃은 기능만 같은 출발점에서 여러 번.
#   설계와 결과: docs/research/autonomous-decisions.md "순서와 확인" · 결과 기록은 docs/research/harness-comparison/16-*.md
#
#   1. 실행의 work 를 APFS 복제(cp -c)로 출력 폴더에 옮기고 시작 커밋으로 되돌린다. 무시 파일(node_modules)은 남기고 trace · runs · parked 는 비운다.
#   2. .harness/bin/harness 를 <하네스 폴더> 로 가리키게 바꾼다(고치기 전 · 뒤 하네스를 이것으로 고른다).
#   3. 뒤 기능은 원장에 그대로 둔다 — 구현자가 "뒤에 올 기능의 설명" 을 찾아볼 수 있어야 실제 실행과 같다(먼저 찾기 규칙).
#      대신 루프를 한 바퀴만 돌린다: 단독 모드면 묶음 크기(loop.soloBatch)를 <돌릴 기능> 수로, 아니면 --max 를 그 수로.
#      다음에 고를 기능이 <돌릴 기능> 과 다르면 멈춘다. 독립 검증이 반려해도 다시 구현하지 않는다 — 구현자의 선택만 견준다.
#   4. run-one.sh 와 같은 환경(하위 에이전트 모델 강제 · 실행의 settings.json 으로 숨긴 자료 읽기 금지)으로 loop run 한 번, 상한까지.
#   5. 숨긴 시험으로 채점(grade.sh, 보고서 원본도) · 토큰(usage.sh).
#
#   출력 폴더는 실행마다 새 경로여야 한다 — Claude Code 는 기록을 경로마다 쌓는다(run-one.sh 와 같은 까닭).
set -uo pipefail
src_run="$(cd "$1" && pwd -P)"; start="$2"; keep="$3"; harness_home="$(cd "$4" && pwd -P)"; out="$5"; cap_min="${6:-60}"; port="${7:-3401}"
# 채점 · 토큰 도구(webbench/grade.sh · usage.sh)가 있는 bench 폴더. 이 파일을 실행 중 고치지 않으려고 다른 곳에 사본을 두고
# 돌릴 때는 PROBE_BENCH_DIR 로 저장소의 bench 를 가리킨다 — 사본 옆에는 도구가 없어 채점이 빠졌다(첫 탐침에서 겪음).
here="${PROBE_BENCH_DIR:-$(cd "$(dirname "$0")" && pwd)}"
name="$(jq -r '.project' "$src_run/meta.json")"; model="$(jq -r '.model' "$src_run/meta.json")"
proj="${WEBBENCH_PROJECTS:-/tmp/ext/web-bench/projects}/$name"
[[ -d "$proj" ]] || { echo "Web-Bench 프로젝트가 없다: $proj" >&2; exit 2; }
[[ ! -e "$out" ]] || { echo "출력 폴더가 이미 있다: $out" >&2; exit 2; }
mkdir -p "$out/logs"; out="$(cd "$out" && pwd -P)"; work="$out/work"
started="$(date +%s)"; deadline=$(( started + cap_min * 60 ))

# ── 1 ~ 3. 출발점 ──────────────────────────────────────────────────
cp -Rc "$src_run/work" "$work" 2>/dev/null || cp -R "$src_run/work" "$work"
cd "$work"
git checkout -qf "$start" || { echo "시작 커밋이 없다: $start" >&2; exit 2; }
git checkout -q -B probe
git clean -qfd
rm -rf .harness/runs .harness/parked .harness/loop.lock .harness/build.lock test-results playwright-report
: > .harness/trace.jsonl
printf '#!/usr/bin/env bash\nexec "%s/bin/harness" "$@"\n' "$harness_home" > .harness/bin/harness
# 앞 실행이 "검토 전" 으로 기록한 기능(경량 · 단독)은 검토된 것으로 둔다. 남겨 두면 루프가 새 기능 전에 그 묶음 검증부터 하고,
#   반려한 앞 기능을 다시 구현하느라 견줄 기능에 닿지 못한다(첫 시도: task-16 대신 task-9 를 다시 구현, 0/4 — 버림).
#   실제 실행에서도 그 기능들은 이 시점에 검토 전이었지만, 묶음 검증은 루프 끝에 한 번이라 견줄 기능의 구현에는 끼지 않았다.
jq '(.features[] | select(.unreviewed == true)) |= del(.unreviewed)' .harness/features.json > f.json && mv f.json .harness/features.json
n="$(awk -F, '{print NF}' <<<"$keep")"; max="$n"
if [[ "$(jq -r '.loop.mode // ""' .harness/project.json)" == solo ]]; then
  jq --argjson n "$n" '.loop.soloBatch = $n' .harness/project.json > p.json && mv p.json .harness/project.json; max=1
fi
# PROBE_MAX 로 바퀴 수를 바꾼다 — 인수 시험 이의처럼 다음 바퀴가 있어야 끝나는 흐름을 볼 때(시험 주인은 다음 바퀴 처음에 돈다).
max="${PROBE_MAX:-$max}"
# 원장 순서의 통과 전 기능 앞 n 개 — feature next 는 의존하는 앞 기능이 아직 통과 전이면 고르지 않아 단독 묶음(앞 것을 기록하고 이어 감)과 다르다
next="$(jq -r --argjson n "$n" '[.features[] | select(.status != "passing") | .id][:$n] | join(",")' .harness/features.json)"
[[ "$next" == "$keep" ]] || { echo "다음에 고를 기능($next)이 돌릴 기능($keep)과 다르다" >&2; exit 2; }
git add -A && git -c user.email=bench@local -c user.name=bench commit -qm "probe: 시작($start) · 돌릴 기능 $keep" > /dev/null
# PROBE_SETUP_ONLY=1 이면 출발점만 만들고 끝낸다(모델을 부르지 않는다) — 원장 · 하네스 연결을 먼저 눈으로 본다
[[ -n "${PROBE_SETUP_ONLY:-}" ]] && { echo "다음 기능: $next · loop run --max $max · soloBatch $(jq -r '.loop.soloBatch // "-"' .harness/project.json)"; exit 0; }
# PROBE_BEFORE_LOOP 는 출발점을 커밋한 뒤 · 루프 전에 작업 폴더에서 돈다 — 예: 통과할 수 있는 시험에 이의를 미리 걸어
# 시험 주인이 시험을 지키는지 본다(인수 시험 이의의 반대 경우). 실패하면 루프를 돌리지 않는다.
if [[ -n "${PROBE_BEFORE_LOOP:-}" ]]; then
  bash -c "$PROBE_BEFORE_LOOP" > "$out/logs/before-loop.log" 2>&1 || { echo "루프 전 명령이 실패했다: $out/logs/before-loop.log" >&2; exit 2; }
fi

# ── 4. 루프 ────────────────────────────────────────────────────────
export DISABLE_AUTOUPDATER=1 CLAUDE_CODE_SUBAGENT_MODEL="$model" CLAUDE_CODE_SUBAGENT_MODEL_FORCE=1
killed=false
run_until() {
  perl -e 'setpgrp(0,0); exec @ARGV or die "exec: $!"' "$@" & local pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if (( $(date +%s) >= deadline )); then
      kill -TERM -"$pid" 2>/dev/null; sleep 15; kill -KILL -"$pid" 2>/dev/null; wait "$pid" 2>/dev/null; killed=true; return 124
    fi
    sleep 5
  done
  wait "$pid"
}
run_until bash .harness/bin/harness loop run --max "$max" > "$out/logs/harness-loop.log" 2>&1
last="$(grep '"event":"loop-end"' .harness/trace.jsonl 2>/dev/null | tail -1 | jq -r '.result // ""')"
ended="$(date +%s)"
cd "$out"
pkill -f "$work" 2>/dev/null || true

# ── 5. 채점 · 토큰 ─────────────────────────────────────────────────
GRADE_REPORT="$out/grade-report.json" "$here/webbench/grade.sh" "$proj" "$work/src" "$port" > "$out/grade.json" 2> "$out/logs/grade.err" || true
"$here/usage.sh" "$work" > "$out/usage.json" 2>/dev/null || true
jq -n --arg src "$src_run" --arg start "$start" --arg keep "$keep" --arg hh "$harness_home" --arg hc "$(git -C "$harness_home" rev-parse --short HEAD)" \
  --arg last "${last:-}" --argjson killed "$killed" --argjson s "$started" --argjson e "$ended" \
  '{source: $src, start: $start, keep: ($keep | split(",")),
    harnessHome: $hh, harnessCommit: $hc, loopEnd: $last, killedAtCap: $killed, minutes: (($e - $s) / 60 | . * 10 | round / 10)}' > "$out/meta.json"
# 돌린 기능의 작업만 한 줄로 — 숨긴 시험은 작업마다 시험 여럿이라 통과 · 실패 수를 함께 적는다
jq -c -s '.[0] as $m | .[1] as $g | $m + {grade: {passed: $g.passed, tasks: $g.tasks,
  kept: [$g.detail[] | select("task-\(.task)" as $t | $m.keep | index($t))]}}' "$out/meta.json" "$out/grade.json" 2>/dev/null || cat "$out/meta.json"
