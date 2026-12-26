#!/usr/bin/env bash
# bench/tests/run-study-guard.sh — run-study.sh 의 사용량 보호(초기화 시각 읽기 · 시작/대기 판단)를 가짜 claude 로 시험한다. 모델 호출 없음.
#   왜: 본 실험 r003 이 "시작 전 70% 미만" 규칙을 통과하고도 5시간 한도에 36분 막혔다(docs/research/harness-comparison/06-results.md · 07-operations.md). 고친 규칙이 그 상황에서 기다리는지 확인한다.
#   macOS date(-j -f) 를 쓴다 — 실험 도구와 같은 기계에서 돌린다.
set -u
here="$(cd "$(dirname "$0")/.." && pwd)"
RUN_STUDY_LIB=1 source "$here/run-study.sh"
fail=0
ok() { echo "통과  $1"; }
bad() { echo "실패  $1"; fail=1; }

# 기준 시각 고정: 2026-12-21 22:40 (Asia/Seoul)
GUARD_NOW="$(LC_ALL=C TZ=Asia/Seoul date -j -f '%b %d %Y %I:%M%p' 'Dec 21 2026 10:40pm' +%s)"; export GUARD_NOW

reset_is() {  # reset_is <문장> <기대 분(빈 값이면 못 읽음)>
  local got; got="$(minutes_until_reset "$1")"
  [[ "$got" == "$2" ]] && ok "초기화까지 '${2:-못 읽음}' ← $1" || bad "초기화 기대 '$2' · 받음 '$got' ← $1"
}
reset_is 'Current session: 17% used · resets Dec 22 at 3:10am (Asia/Seoul)' 270
reset_is "You've hit your 5-hour limit · resets 10:10pm (Asia/Seoul)" 1410      # 날짜 없음 · 지남 → 내일
reset_is 'Current session: 5% used · resets 11pm (Asia/Seoul)' 20               # 분 없음
reset_is 'Current session: 5% used · resets Jan 1 at 1am (Asia/Seoul)' 14540    # 해 넘김
reset_is 'Current session: 5% used' ''
reset_is 'Current session: 5% used · resets soon (Asia/Seoul)' ''

# 가짜 claude: 부를 때마다 시나리오의 다음 줄을 /usage 결과로 낸다(\n 은 줄바꿈)
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT; mkdir -p "$tmp/bin"
cat > "$tmp/bin/claude" <<'EOF'
#!/bin/bash
[[ "$1" == --version ]] && { echo "${FAKE_CC:-2.1.332} (Claude Code)"; exit 0; }
n=$(cat "$SCEN.n" 2>/dev/null || echo 0); n=$((n+1)); echo $n > "$SCEN.n"
jq -n --arg r "$(sed -n "${n}p" "$SCEN")" '{result: ($r | gsub("\\\\n"; "\n"))}'
EOF
chmod +x "$tmp/bin/claude"; export SCEN="$tmp/scen" PATH="$tmp/bin:$PATH"
base="$tmp"; cap=150
waits_then_starts() {  # waits_then_starts <조건> <기대 대기 횟수> <시나리오 줄…>
  local cond="$1" want="$2" out n; shift 2
  printf '%s\n' "$@" > "$SCEN"; rm -f "$SCEN.n"
  out="$(GUARD_SESSION_SLEEP=0 GUARD_WEEK_SLEEP=0 wait_for_room "$cond")"
  n="$(grep -c '다시 본다' <<<"$out")"
  [[ "$n" == "$want" ]] && ok "[$cond] 대기 ${n}번 · $(tail -1 <<<"$out" | sed 's/^ *//')" || bad "[$cond] 대기 기대 $want · 받음 $n · $out"
}
week='\nCurrent week (all models): 50% used'
# r003 상황(46%, 초기화 132분 뒤): anthropic-ref 는 85×132/150=74 → 46+74+10 > 100 → 기다린다. 새 창(0%)이면 시작
waits_then_starts anthropic-ref 1 "Current session: 46% used · resets Dec 22 at 12:52am (Asia/Seoul)$week" \
                                  "Current session: 0% used · resets Dec 22 at 3:40am (Asia/Seoul)$week"
waits_then_starts harness 0 "Current session: 46% used · resets Dec 22 at 12:52am (Asia/Seoul)$week"   # 35×132/150=30 → 86
waits_then_starts plain 0 "Current session: 80% used · resets Dec 22 at 12:52am (Asia/Seoul)$week"     # 5×132/150=4 → 94
waits_then_starts ralph 0 "Current session: 60% used · resets 11pm (Asia/Seoul)$week"                    # 초기화 20분 뒤: 70×20/150=9 → 79
# 주간 85% 이상이면 기다린다
waits_then_starts ralph 1 'Current session: 5% used\nCurrent week (all models): 87% used' "Current session: 5% used$week"
# 주간 보호선을 푼 시각 전이면 87% 에서도 시작하고, 그 시각이 지났으면 기다린다
GUARD_WEEK_FULL_UNTIL=$((GUARD_NOW + 3600)) waits_then_starts plain 0 'Current session: 5% used\nCurrent week (all models): 87% used'
GUARD_WEEK_FULL_UNTIL=$((GUARD_NOW - 60)) waits_then_starts plain 1 'Current session: 5% used\nCurrent week (all models): 87% used' "Current session: 5% used$week"
# 초기화 시각을 못 읽으면 상한 전체를 이 창 몫으로 본다. anthropic-ref(85): 6+85+10 > 100 → 기다림, 4+85+10 ≤ 100 → 시작
waits_then_starts anthropic-ref 1 "Current session: 6% used$week" "Current session: 4% used$week"
# ralph 는 70(r004 실측): 초기화 시각을 못 읽으면 21+70+10 > 100 → 기다림, 20+70+10 ≤ 100 → 시작
waits_then_starts ralph 1 "Current session: 21% used$week" "Current session: 20% used$week"
# 사용량을 못 읽으면 막지 않고 진행한다(원래 동작)
waits_then_starts ralph 0 'something else'

# 인프라 실패 횟수: 두 번이면 더 돌리지 않는다(본 루프가 infra_count ≥ 2 로 건너뜀)
results="$tmp/results.jsonl"
printf '%s\n' '{"run":"r001","infra":false}' '{"run":"r003","infra":true}' '{"run":"r005","infra":true}' '{"run":"r005","error":"결과 없음","infra":true}' > "$results"
for c in r001:0 r003:1 r005:2 r009:0; do
  got="$(infra_count "${c%:*}")"; [[ "$got" == "${c#*:}" ]] && ok "인프라 실패 ${c%:*} = $got" || bad "인프라 실패 ${c%:*} 기대 ${c#*:} · 받음 $got"
done

# 이어 돌리기 끝까지(가짜 run-one.sh): r001 은 끝났고 r003 은 앞에서 한 번 막혔다. r003 은 이번에도 한도에 막힌다.
#   기대: r001 건너뜀 · r003 한 번만 더(두 번째도 막혀 0점) · r004 한 번
mkdir -p "$tmp/b" "$tmp/study"; cp "$here/run-study.sh" "$tmp/b/"
cat > "$tmp/b/run-one.sh" <<'EOF'
#!/bin/bash
mkdir -p "$3/logs"; echo "$(basename "$3" | cut -d- -f1)" >> "$CALLS"
[[ "$3" == */r003-* ]] && echo "You've hit your 5-hour limit · resets 10:10pm (Asia/Seoul)" > "$3/logs/x.log"
echo "{\"condition\":\"$1\",\"grade\":{\"passed\":1}}"
EOF
printf '%s\n' '{"run":"r001","project":"p","condition":"plain"}' '{"run":"r003","project":"p","condition":"anthropic-ref"}' \
  '{"run":"r004","project":"p","condition":"ralph"}' > "$tmp/study/plan.jsonl"
printf '%s\n' '{"run":"r001","infra":false}' '{"run":"r003","infra":true}' > "$tmp/study/results.jsonl"
yes 'Current session: 0% used · resets 11:30pm (Asia/Seoul)\nCurrent week (all models): 10% used' | head -20 > "$SCEN"; rm -f "$SCEN.n"
export CALLS="$tmp/calls"; : > "$CALLS"
log="$(bash "$tmp/b/run-study.sh" "$tmp/study/plan.jsonl" "$tmp/projects" m 150 2>&1)"
calls="$(tr '\n' ' ' < "$CALLS")"
[[ "$calls" == "r003 r004 " ]] && ok "이어 돌리기: 돈 실행 = $calls(r003 은 한 번만 더)" || bad "이어 돌리기: 돈 실행 '$calls' · 기록: $log"
grep -q '인프라 실패 두 번 r003' <<<"$log" && ok "이어 돌리기: r003 두 번째 실패 뒤 0점으로 남김" || bad "이어 돌리기: 0점 안내 없음 · $log"

# Claude Code 판: 고정 판이면 통과, 다르면 실험기가 실행 전에 멈춘다(exit 4)
FAKE_CC=2.1.332 claude_version_ok && ok "판 2.1.332 → 통과" || bad "판 2.1.332 인데 막힘"
FAKE_CC=2.1.356 claude_version_ok && bad "판 2.1.356 인데 통과" || ok "판 2.1.356 → 막힘"
printf '%s\n' '{"run":"r009","project":"p","condition":"plain"}' > "$tmp/study/plan2.jsonl"; : > "$CALLS"
out="$(FAKE_CC=2.1.356 bash "$tmp/b/run-study.sh" "$tmp/study/plan2.jsonl" "$tmp/projects" m 150 2>&1)"; code=$?
[[ $code == 4 && ! -s "$CALLS" ]] && ok "판이 다르면 실행 없이 멈춤(exit 4)" || bad "판이 달라도 돌았다(exit $code, 돈 실행 $(cat "$CALLS")) · $out"

# 탐색 조건 harness-light 의 몫은 표준 harness 와 같다(잰 적 없음)
[[ "$(need_pct harness-light)" == "$(need_pct harness)" ]] && ok "harness-light 몫 = harness 몫($(need_pct harness))" || bad "harness-light 몫 $(need_pct harness-light)"
# 민감도 조건(-t23)도 같은 몫이다
for c in harness-t23 harness-light-t23 harness-solo harness-fe harness-solo-fe; do
  [[ "$(need_pct "$c")" == "$(need_pct harness)" ]] && ok "$c 몫 = harness 몫" || bad "$c 몫 $(need_pct "$c")"
done

exit "$fail"
