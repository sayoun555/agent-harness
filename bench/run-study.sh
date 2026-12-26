#!/usr/bin/env bash
# bench/run-study.sh <계획 JSONL> <Web-Bench projects 폴더> <모델> <분 상한> → 계획대로 차례로 돌리고 결과를 <계획 옆>/results.jsonl 에 쌓는다
#   이미 결과가 있는 실행은 건너뛴다(끊겨도 이어 돌린다). 실행 폴더는 <계획 옆>/runs/<id>-<시각> — 경로를 다시 쓰지 않는다(run-one.sh).
set -uo pipefail
# 사용량 보호(등록 뒤 변경 — 파일럿에서 실행 하나가 5시간 한도를 다 채워 다음 실행들이 시작하자마자 막혔다):
#   전체 주간 한도가 85% 에 닿으면 초기화까지 기다린다(평소 작업 몫을 남긴다).
#   5시간 한도는 "지금 사용량 + 이 실행이 다음 초기화 전에 쓸 몫 + 여유 10%p ≤ 100" 일 때만 시작한다.
#   처음에는 "시작 전 70% 미만" 만 봤는데, 본 실험 r003(anthropic-ref)이 46% 에서 시작해 95분 만에 100% 에 닿아
#   36분 막혔다(docs/research/harness-comparison/06-results.md "r003 이 5시간 한도에 막힘"). 상한까지 도는 조건은 실행 하나가 한도의 대부분을 쓴다.
#   실행 중 한도에 막힌 실행은 infra 로 적고, 계획을 한 번 더 돌 때 다시 한다(사전 등록의 인프라 실패 규칙).

# 조건이 상한(150분) 동안 5시간 한도를 몇 %p 쓰는가 — 본 실험 실측(docs/research/harness-comparison/07-operations.md "사용량 보호" · "ralph 한도 몫")
#   plain 3%p/7분 → 5 · harness 19%p/86분 → 150분이면 33 → 35 · anthropic-ref 54%p/95분 → 150분이면 85
#   ralph 는 처음 잰 값이 없어 85(보수적) → 55(파일럿 토큰 비교 추정, 사용자 결정 "그냥 지금 시작해") → 70(r004 실측:
#   01:34~03:35 에 26 → 82%, 56%p/121분 → 150분이면 69). 추정 55 는 너무 낮았다(07-operations.md "ralph 한도 몫").
#   harness-light(탐색 조건)은 잰 적이 없어 표준 harness 와 같게 둔다 — 구현자 하나가 게이트까지 돌리고 검증자는 끝에 한 번이라 더 가벼울 것으로 본다(재면 고친다).
#   민감도 조건(harness-t23 · harness-light-t23)은 같은 하네스에 기록 고침 하나만 다르다 — 같은 몫으로 둔다.
#   후속 조건(harness-solo · harness-fe · harness-solo-fe)도 잰 적이 없어 같은 몫으로 둔다.
need_pct() { case "$1" in plain) echo 5 ;; harness|harness-light|harness-t23|harness-light-t23|harness-solo|harness-fe|harness-solo-fe) echo 35 ;; ralph) echo 70 ;; *) echo 85 ;; esac; }

# 주간 보호선: 평소 85%(사용자 작업 몫을 남긴다). GUARD_WEEK_FULL_UNTIL(epoch 초) 전에는 100 — 곧 초기화될 남은 몫을 쓴다.
#   2026-12-22 사용자 결정("오늘 주간 13% 다 써"): 주간 초기화(21:00) 전 남은 몫은 버려지므로 그때까지만 푼다(07-operations.md "주간 보호선").
#   시각을 못 박아 두는 까닭: 실험기는 며칠 돌고, 초기화 뒤 새 주에는 다시 85% 를 지켜야 한다.
week_max() { if (( ${GUARD_WEEK_FULL_UNTIL:-0} > ${GUARD_NOW:-$(date +%s)} )); then echo 100; else echo 85; fi; }

# /usage 의 "Current session: 17% used · resets Dec 22 at 3:10am (Asia/Seoul)" → 초기화까지 남은 분. 못 읽으면 빈 값.
#   날짜 없는 꼴("resets 10:10pm (Asia/Seoul)")도 받는다 — 한도에 막힌 기록에 그렇게 나왔다. 시각만 있으면 오늘, 지났으면 내일.
#   macOS date(-j -f)를 쓴다 — 실험은 이 기계(macOS)에서만 돈다(run-one.sh 의 cp -c 도 같다).
minutes_until_reset() {
  local when tz t mon day yr fmt now ts dated=false
  when="$(sed -nE 's/.*resets (.*) \(([^)]*)\).*/\1|\2/p' <<<"$1" | head -1)"; [[ -n "$when" ]] || return 0
  tz="${when#*|}"; when="${when%|*}"; t="${when##* }"
  [[ "$t" =~ ^[0-9]{1,2}(:[0-9]{2})?(am|pm)$ ]] || return 0
  [[ "$t" == *:* ]] || t="${t%??}:00${t: -2}"
  # 날짜는 모두 같은 "지금"(GUARD_NOW — 시험이 고정한다)에서 뽑는다. 처음엔 오늘 날짜를 실제 시계에서 따로 읽어
  #   자정을 넘기자 시험의 고정 시각과 어긋났다. 달 이름(Dec)은 영어로 읽고 써야 해서 LC_ALL=C(한국어 로케일이면 "12월").
  now="${GUARD_NOW:-$(date +%s)}"; fmt='%b %d %Y %I:%M%p'
  yr="$(LC_ALL=C TZ="$tz" date -r "$now" +%Y)"
  if [[ "$when" =~ ^([A-Z][a-z][a-z])\ ([0-9]{1,2})\ at\  ]]; then mon="${BASH_REMATCH[1]}"; day="${BASH_REMATCH[2]}"; dated=true
  else mon="$(LC_ALL=C TZ="$tz" date -r "$now" +%b)"; day="$(LC_ALL=C TZ="$tz" date -r "$now" +%d)"; fi
  ts="$(LC_ALL=C TZ="$tz" date -j -f "$fmt" "$mon $day $yr $t" +%s 2>/dev/null)" || return 0
  if [[ "$dated" == true ]]; then
    (( ts < now - 86400 )) && ts="$(LC_ALL=C TZ="$tz" date -j -f "$fmt" "$mon $day $((yr + 1)) $t" +%s)"   # 12월에 본 "Jan 1"
  else
    (( ts < now )) && ts=$(( ts + 86400 ))
  fi
  echo $(( (ts - now) / 60 ))
}

wait_for_room() {
  local cond="$1" u s w mu use need
  need="$(need_pct "$cond")"
  while true; do
    u="$(cd "${USAGE_PROBE_DIR:-$base}" && claude -p /usage --output-format json --no-session-persistence 2>/dev/null | jq -r '.result // ""')"
    s="$(grep -o 'Current session: [0-9]*%' <<<"$u" | grep -o '[0-9]*' | head -1)"; w="$(grep -o 'Current week (all models): [0-9]*%' <<<"$u" | grep -o '[0-9]*' | head -1)"
    [[ -z "$s" ]] && { echo "  사용량을 읽지 못했다 — 그대로 진행"; return 0; }
    if (( ${w:-0} >= $(week_max) )); then echo "  전체 주간 사용량 ${w}% ≥ $(week_max)% — 주간 초기화까지 30분마다 다시 본다(평소 작업 몫)"; sleep "${GUARD_WEEK_SLEEP:-1800}"; continue; fi
    # 초기화 시각을 못 읽으면 상한 내내 이 창에서 쓴다고 본다(보수적)
    mu="$(minutes_until_reset "$(grep 'Current session:' <<<"$u" | head -1)")"; [[ -n "$mu" ]] || mu="$cap"
    (( mu > cap )) && mu="$cap"; (( mu < 0 )) && mu=0
    use=$(( need * mu / cap ))
    if (( s + use + 10 <= 100 )); then echo "  사용량: 세션 ${s}% · 주간 ${w:-?}% · 이 실행 몫 약 ${use}%p(초기화까지 ${mu}분)"; return 0; fi
    echo "  세션 사용량 ${s}% + 이 실행 몫 약 ${use}%p(초기화까지 ${mu}분) 가 90% 를 넘는다 — 10분 뒤 다시 본다"; sleep "${GUARD_SESSION_SLEEP:-600}"
  done
}
infra_failed() { grep -q -l "hit your" "$1"/logs/* 2>/dev/null; }
# 인프라 실패로 적힌 횟수. 사전 등록: 인프라 실패는 한 번 다시 돌리고, 두 번째도 실패면 0점으로 넣는다.
#   처음엔 이 수를 세지 않아, 앞 호출에서 infra 로 남은 실행(r003)을 이어 돌리면 1회차에서 다시 돌고(2번째)
#   그것도 막히면 2회차에서 또 돌았다(3번째) — 멈췄다 이어 돌릴 때만 드러나는 구멍이었다.
infra_count() { jq -s --arg id "$1" '[.[] | select(.run == $id and .infra)] | length' "$results" 2>/dev/null || echo 0; }
# Claude Code 판 고정(사전 등록 "조건" 표: 2.1.332). 사용자가 claude 를 올려도 실험은 같은 판으로 돌아야 한다 —
#   2026-12-23 07:22 에 2.1.356 으로 올라가 r007 이 새 판으로 돌았다(07-operations.md "Claude Code 판이 바뀜").
#   실행마다 판을 확인하고 다르면 멈춘다. anthropic-ref 는 SDK 에 든 CLI(0.2.200 → 2.1.353)를 써서 이 확인과 상관없다.
claude_version_ok() { [[ "$(claude --version 2>/dev/null | cut -d' ' -f1)" == "${BENCH_CLAUDE_VERSION:-2.1.332}" ]]; }
[[ -n "${RUN_STUDY_LIB:-}" ]] && return 0   # 시험: 함수만 불러온다(source 로)

plan="$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")"; projects="$2"; model="$3"; cap="$4"
here="$(cd "$(dirname "$0")" && pwd)"; base="$(dirname "$plan")"; results="$base/results.jsonl"
mkdir -p "$base/runs"; touch "$results"
# BENCH_CLAUDE_BIN(고정 판 실행 파일)을 주면 PATH 맨 앞에 claude 로 놓는다 — run-one.sh · 하네스 루프 · ralph 가 모두 PATH 의 claude 를 부른다
if [[ -n "${BENCH_CLAUDE_BIN:-}" ]]; then mkdir -p "$base/bin"; ln -sf "$BENCH_CLAUDE_BIN" "$base/bin/claude"; export PATH="$base/bin:$PATH"; fi
for pass in 1 2; do
while IFS= read -r line; do
  id="$(jq -r .run <<<"$line")"; cond="$(jq -r .condition <<<"$line")"; proj="$(jq -r .project <<<"$line")"
  jq -e --arg id "$id" 'select(.run == $id and (.infra | not))' "$results" >/dev/null 2>&1 && { [[ $pass == 1 ]] && echo "건너뜀 $id"; continue; }
  if [[ $pass == 2 ]] && ! jq -e --arg id "$id" 'select(.run == $id and .infra)' "$results" >/dev/null 2>&1; then continue; fi
  if (( $(infra_count "$id") >= 2 )); then [[ $pass == 2 ]] && echo "인프라 실패 두 번 $id — 다시 돌리지 않는다(0점, 사전 등록)"; continue; fi
  claude_version_ok || { echo "Claude Code 판이 $(claude --version 2>/dev/null) — 사전 등록 판 ${BENCH_CLAUDE_VERSION:-2.1.332} 이 아니라 멈춘다(BENCH_CLAUDE_BIN 으로 고정)"; exit 4; }
  wait_for_room "$cond" || exit 3
  dir="$base/runs/$id-$(date +%Y%m%dT%H%M%S)"
  echo "▶ $id $proj $cond → $dir"
  out="$(bash "$here/run-one.sh" "$cond" "$projects/$proj" "$dir" "$model" "$cap" 3401 2>>"$base/errors.log" | tail -1)"
  infra=false; infra_failed "$dir" && infra=true
  jq -c --argjson plan "$line" --argjson infra "$infra" --arg dir "$dir" '$plan + . + {infra: $infra, dir: $dir}' <<<"$out" >> "$results" 2>/dev/null \
    || echo "{\"run\":\"$id\",\"error\":\"결과 없음\",\"infra\":true,\"dir\":\"$dir\"}" >> "$results"
  tail -1 "$results" | jq -c '{run, project, condition, minutes, killedAtCap, passed: .grade.passed, clean: .audit.clean, infra}' 2>/dev/null
done < "$plan"
done
