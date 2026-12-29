#!/usr/bin/env bash
# bench/run-one.sh <조건> <Web-Bench 프로젝트 폴더> <실행 폴더> <모델 ID> <분 상한> [채점 포트]
#   조건: plain | ralph | anthropic-ref | harness | harness-light(탐색) | harness-t23 · harness-light-t23(민감도) |
#         harness-solo · harness-fe · harness-solo-fe(후속 — 지금 판의 단독 모드 · 프론트엔드 기준, research/harness-comparison/12). 한 실행을 처음부터 끝까지: 작업 폴더 → 조건 실행(상한까지) → 채점 · 토큰 · 감사.
#   설계(사전 등록): docs/research/harness-comparison/04-preregistration.md
#   네 조건에 같게 두는 것: 같은 SPEC.md 원문 · 같은 시작 폴더(의존성 설치됨, 커밋 하나) · 같은 모델(하위 에이전트까지 강제) ·
#     사용자 범위 설정 제외 · 웹 검색/가져오기 금지 · 숨긴 자료 읽기 금지 · 같은 시간 상한.
set -uo pipefail
cond="$1"; proj="$(cd "$2" && pwd -P)"; run="$3"; model="$4"; cap_min="$5"; port="${6:-3401}"
here="$(cd "$(dirname "$0")" && pwd)"
# 시험받는 하네스는 고정한 사본(HARNESS_UNDER_TEST — 태그 bench-prereg-1 의 worktree)을 쓴다. 실험 도구(bench/)는 고친 판을 쓸 수 있게 둘을 나눈다.
harness_home="$(cd "${HARNESS_UNDER_TEST:-$here/..}" && pwd)"
# 민감도 조건(-t23)은 고정판에 T23 고침만 얹은 판(HARNESS_T23 — 태그 bench-prereg-1-t23 의 worktree)으로 같은 조건을 돈다.
#   고정판이 이미 충족된 init 을 기록하지 못해 0점이 난 프로젝트에서 그 결함 하나를 뺀 결과를 따로 보려는 것이다(07 "고친 판 민감도 실행").
#   변수가 없으면 실행 없이 멈춘다 — 빈 경로로 계속 가면 하네스 없이 상한까지 실행 하나를 버린다.
if [[ "$cond" == *-t23 ]]; then
  [[ -n "${HARNESS_T23:-}" && -x "$HARNESS_T23/bin/harness" ]] || { echo "민감도 조건($cond)은 HARNESS_T23(고친 판 하네스 폴더)이 필요하다" >&2; exit 2; }
  harness_home="$(cd "$HARNESS_T23" && pwd)"
fi
name="$(basename "$proj")"
mkdir -p "$run/logs"; run="$(cd "$run" && pwd -P)"; work="$run/work"
started="$(date +%s)"; deadline=$(( started + cap_min * 60 ))

# ── 작업 폴더 ────────────────────────────────────────────────────────
# 실행마다 새 경로여야 한다 — Claude Code 는 기록을 경로마다 쌓아서, 같은 경로를 다시 쓰면 앞 실행의 토큰 · 도구 호출까지 센다(스모크에서 겪음)
[[ ! -e "$work" ]] || { echo "작업 폴더가 이미 있다: $work" >&2; exit 2; }
mkdir -p "$work"; rec="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects/$(printf '%s' "$(cd "$work" && pwd -P)" | sed 's/[^A-Za-z0-9]/-/g')"; rmdir "$work"
[[ ! -e "$rec" ]] || { echo "이 경로의 Claude Code 기록이 이미 있다(다른 실행 폴더 이름을 쓴다): $rec" >&2; exit 2; }
"$here/webbench/workdir.sh" "$proj" "$work"
cp -Rc "$HOME/.cache/bench/web-bench/$name/node_modules" "$work/node_modules" 2>/dev/null || cp -R "$HOME/.cache/bench/web-bench/$name/node_modules" "$work/node_modules"
rm -rf "$work/node_modules/@web-bench"   # 채점 도우미 — 벤치마크 이름이 드러나고 에이전트에게 필요 없다
( cd "$work" && git init -q && git add -A && git -c user.email=bench@local -c user.name=bench commit -qm "start" )
spec_hash="$(shasum -a 256 "$work/SPEC.md" | cut -d' ' -f1)"

# 숨긴 자료(참조 구현 · 시험)가 있는 곳은 읽기를 막고, 웹 검색 · 가져오기를 막는다(조건 공통)
hidden_root="$(cd "$proj/../.." && pwd -P)"
jq -n --arg h "$hidden_root" --arg c "$HOME/.cache/bench" '{permissions: {deny: [
  "Read(\($h)/**)", "Read(\($c)/**)", "WebFetch", "WebSearch"]}}' > "$run/settings.json"
export DISABLE_AUTOUPDATER=1 CLAUDE_CODE_SUBAGENT_MODEL="$model" CLAUDE_CODE_SUBAGENT_MODEL_FORCE=1
common=(--model "$model" --setting-sources project,local --disallowedTools WebFetch,WebSearch --settings "$run/settings.json")
goal="$(cat "$here/prompts/goal.txt")"

# 상한까지 돌리고 넘으면 프로세스 묶음을 끝낸다 → 0 끝남 · 124 상한으로 끊음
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
time_left() { (( $(date +%s) < deadline - 60 )); }

# ── 조건 ────────────────────────────────────────────────────────────
cd "$work"
case "$cond" in
  plain)   # Claude Code 세션 하나에 목표를 준다
    run_until claude -p "$goal" "${common[@]}" --permission-mode bypassPermissions \
      --mcp-config "$here/mcp-playwright.json" --output-format json > "$run/logs/plain.json" 2> "$run/logs/plain.err" ;;

  ralph)   # Huntley 원본(how-to-ralph-wiggum @ 88d488a1): 계획 1회 → 빌드 루프를 상한까지. 바꾼 것: 명세 자리 · 목표 문장 · push 없음
    "$here/conditions/ralph-setup.sh" "$work" "$goal"
    i=0
    run_until bash -c 'cat PROMPT_plan.md | claude -p "$@" --dangerously-skip-permissions --output-format stream-json --verbose' _ \
      "${common[@]}" --mcp-config "$here/mcp-playwright.json" > "$run/logs/ralph-plan.jsonl" 2>&1
    while time_left; do
      i=$((i + 1))
      run_until bash -c 'cat PROMPT_build.md | claude -p "$@" --dangerously-skip-permissions --output-format stream-json --verbose' _ \
        "${common[@]}" --mcp-config "$here/mcp-playwright.json" > "$run/logs/ralph-build-$i.jsonl" 2>&1 || break
    done ;;

  anthropic-ref)   # claude-quickstarts/autonomous-coding @ 9089c6a — API 키 확인 제거 · SDK 이름만 새 패키지로(conditions/anthropic-ref-setup.sh)
    "$here/conditions/anthropic-ref-setup.sh" "$run/ref" "$goal" "$work/SPEC.md"
    run_until "$HOME/bench-study/ref-venv/bin/python" "$run/ref/autonomous_agent_demo.py" --project-dir "$work" --model "$model" \
      > "$run/logs/ref.log" 2>&1 ;;

  harness|harness-light|harness-t23|harness-light-t23|harness-solo|harness-fe|harness-solo-fe)   # 이 저장소의 하네스: 계획 세션(원장 + 기능마다 acceptance) → loop run 을 상한까지
    #   harness-light = 같은 고정판의 경량 모드(loop.mode "light") — 본 실험 중 더한 탐색 조건(07-operations.md "탐색 조건 harness-light").
    #   표준이 plain 과 점수는 같고 비용만 12~14배여서, 이미 있는 경량 모드가 비용을 얼마나 줄이고 점수는 어떤지 잰다.
    #   harness-solo = 단독 모드(loop.mode "solo", 0.3.27) — 구현자 하나가 기능 여럿. 경량의 루프 비용 절반이 기능마다의 구현자였다(12).
    #   -fe = 검증 기준에 frontend.md 를 더한다(nextjs 프리셋이 싣는 것). generic 프리셋은 싣지 않아, 0.3.26 에서 고친
    #     F2(늦게 온 첫 응답 — jotai · mobx 18, 11 "갈래 4")가 고정판과 같은 설정으로는 실리지 않는다. 고친 것을 시험하려고 따로 둔다.
    loop_mode=""; [[ "$cond" == harness-light* ]] && loop_mode="light"; [[ "$cond" == harness-solo* ]] && loop_mode="solo"
    criteria='[]'; [[ "$cond" == *-fe ]] && criteria='["frontend.md"]'
    bash "$harness_home/bin/harness" init --preset generic --no-git-hooks --no-plugin > "$run/logs/harness-init.log" 2>&1
    pw="$(jq -c '.mcp.recommended[0]' "$harness_home/presets/nextjs.json")"
    # claudeArgs 는 기본값(--permission-mode acceptEdits --allowedTools …,Workflow,Agent)에 덧붙인다 — 덮어썼더니 Workflow 허용이 빠져
    #   -p 에서 "Review dynamic workflow before running" 으로 거부됐다(스모크 시험). 본 세션도 같은 모델로(--model, 안 주면 기본 모델).
    defaults="$(jq -c '.loop.headless.claudeArgs // []' "$harness_home/presets/_defaults.json")"
    jq --arg m "$model" --arg s "$run/settings.json" --argjson pw "$pw" --argjson d "$defaults" --arg mode "$loop_mode" --argjson cr "$criteria" '
      .loop.models = {runner: $m, implementer: $m, reviewer: $m} | .loop.headless.isolate = true
      | (if $mode == "" then . else .loop.mode = $mode end)
      | (if ($cr | length) == 0 then . else .review.criteria = $cr end)
      | .loop.headless.claudeArgs = ($d + ["--model", $m, "--disallowedTools", "WebFetch,WebSearch", "--settings", $s])
      | .app.startCommand = "npm start" | .mcp.recommended = [$pw]' .harness/project.json > p.json && mv p.json .harness/project.json
    # 문맥 예산 효과 측정(docs/design/context-budget.md 검증 계획): SOLO_BATCH=숫자면 단독 묶음을 그 수로 고정한다(0.3.33 전 기본 5 와 견줄 때).
    #   SEED_TRACE=파일이면 그 loop-usage 줄을 trace 에 넣는다 — 같은 프로젝트의 지난 실행에서 잰 기능당 문맥으로 auto 가 묶음을 정하게(첫 실행의 1 을 건너뛴다)
    if [[ -n "${SOLO_BATCH:-}" ]]; then jq --argjson b "$SOLO_BATCH" '.loop.soloBatch = $b' .harness/project.json > p.json && mv p.json .harness/project.json; fi
    if [[ -n "${SEED_TRACE:-}" ]]; then cat "$SEED_TRACE" >> .harness/trace.jsonl; fi
    git add -A && git -c user.email=bench@local -c user.name=bench commit -qm "harness init"
    # PLANNER_PROMPT 로 계획 프롬프트를 바꾼다(탐침 — 계획에서 결정 닫기, research 18). 기본은 사전 등록한 harness-planner.md 그대로다
    run_until claude -p "$(cat "${PLANNER_PROMPT:-$here/prompts/harness-planner.md}")" "${common[@]}" --permission-mode bypassPermissions \
      --output-format json > "$run/logs/harness-plan.json" 2> "$run/logs/harness-plan.err"
    git add -A && git -c user.email=bench@local -c user.name=bench commit -qm "plan" >/dev/null 2>&1
    # PLAN_ONLY=1 이면 계획까지만 — 계획이 무엇을 닫았는지만 견주는 탐침이다(구현 · 채점은 하지 않는다)
    for i in 1 2 3; do
      [[ -z "${PLAN_ONLY:-}" ]] || break
      time_left || break
      run_until bash .harness/bin/harness loop run --max 100 > "$run/logs/harness-loop-$i.log" 2>&1
      last="$(grep '"event":"loop-end"' .harness/trace.jsonl 2>/dev/null | tail -1 | jq -r '.result // ""')"
      [[ "$last" == all-done || "$last" == needs-human || "$last" == stuck || "$killed" == true ]] && break  # needs-human: 0.3.25 전에는 all-done 이던 경우 — 실험 동작을 그대로 둔다
    done ;;
  *) echo "조건을 모른다: $cond" >&2; exit 2 ;;
esac
ended="$(date +%s)"
cd "$run"
pkill -f "$work" 2>/dev/null || true   # 에이전트가 띄워 둔 개발 서버 등

# ── 채점 · 토큰 · 감사 ───────────────────────────────────────────────
# meta 의 claudeCode 는 실행이 끝난 뒤 PATH 의 claude 를 잰 값이다(r006: 실행은 2.1.332, 끝난 직후 사용자가 올려 2.1.356 으로 적힘).
#   실제로 쓴 판은 기록(transcript)의 version 을 모은 cliVersions 다. anthropic-ref 는 SDK 에 든 CLI 판이 여기 나온다.
[[ -n "${PLAN_ONLY:-}" ]] || "$here/webbench/grade.sh" "$proj" "$work/src" "$port" > "$run/grade.json" 2> "$run/logs/grade.err" || true
"$here/usage.sh" "$work" > "$run/usage.json" 2>/dev/null || true
"$here/audit.sh" "$work" "$hidden_root" "$spec_hash" > "$run/audit.json" 2>/dev/null || true
jq -n --arg cond "$cond" --arg p "$name" --arg m "$model" --argjson cap "$cap_min" --argjson s "$started" --argjson e "$ended" \
  --argjson killed "$killed" --arg cc "$(claude --version 2>/dev/null)" --arg hc "$(git -C "$harness_home" rev-parse --short HEAD)" \
  --argjson cli "$(find "$rec" -name '*.jsonl' -exec cat {} + 2>/dev/null | jq -r '.version // empty' 2>/dev/null | sort -u | jq -R . | jq -sc .)" \
  '{condition: $cond, project: $p, model: $m, capMinutes: $cap, started: $s, ended: $e, minutes: (($e - $s) / 60 | . * 10 | round / 10),
    killedAtCap: $killed, claudeCode: $cc, cliVersions: $cli, harnessCommit: $hc}
   + (if $planner == "" then {} else {plannerPrompt: $planner} end) + (if $planOnly == "" then {} else {planOnly: true} end)' \
  --arg planner "$(basename "${PLANNER_PROMPT:-}")" --arg planOnly "${PLAN_ONLY:-}" > "$run/meta.json"
jq -c -s '.[0] + {grade: (.[1] | {passed, firstFail, tasks})} + {usage: .[2]} + {audit: .[3]}' \
  "$run/meta.json" "$run/grade.json" "$run/usage.json" "$run/audit.json" 2>/dev/null || cat "$run/meta.json"
