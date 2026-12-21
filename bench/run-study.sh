#!/usr/bin/env bash
# bench/run-study.sh <계획 JSONL> <Web-Bench projects 폴더> <모델> <분 상한> → 계획대로 차례로 돌리고 결과를 <계획 옆>/results.jsonl 에 쌓는다
#   이미 결과가 있는 실행은 건너뛴다(끊겨도 이어 돌린다). 실행 폴더는 <계획 옆>/runs/<id>-<시각> — 경로를 다시 쓰지 않는다(run-one.sh).
set -uo pipefail
plan="$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")"; projects="$2"; model="$3"; cap="$4"
here="$(cd "$(dirname "$0")" && pwd)"; base="$(dirname "$plan")"; results="$base/results.jsonl"
mkdir -p "$base/runs"; touch "$results"
# 사용량 보호(등록 뒤 변경 1 — 파일럿에서 실행 하나가 5시간 한도를 다 채워 다음 실행들이 시작하자마자 막혔다):
#   시작 전 5시간 한도가 70% 이상이면 내려올 때까지 기다리고, 전체 주간 한도가 85% 에 닿으면 멈춘다(평소 작업 몫을 남긴다).
#   실행 중 한도에 막힌 실행은 infra 로 적고, 계획을 한 번 더 돌 때 다시 한다(사전 등록의 인프라 실패 규칙).
wait_for_room() {
  local u s w
  while true; do
    u="$(cd "${USAGE_PROBE_DIR:-$base}" && claude -p /usage --output-format json --no-session-persistence 2>/dev/null | jq -r '.result // ""')"
    s="$(grep -o 'Current session: [0-9]*%' <<<"$u" | grep -o '[0-9]*' | head -1)"; w="$(grep -o 'Current week (all models): [0-9]*%' <<<"$u" | grep -o '[0-9]*' | head -1)"
    [[ -z "$s" ]] && { echo "  사용량을 읽지 못했다 — 그대로 진행"; return 0; }
    if (( ${w:-0} >= 85 )); then echo "  전체 주간 사용량 ${w}% — 주간 초기화까지 30분마다 다시 본다(평소 작업 몫)"; sleep 1800; continue; fi
    (( s < 70 )) && { echo "  사용량: 세션 ${s}% · 주간 ${w:-?}%"; return 0; }
    echo "  세션 사용량 ${s}% — 10분 뒤 다시 본다"; sleep 600
  done
}
infra_failed() { grep -q -l "hit your" "$1"/logs/* 2>/dev/null; }
for pass in 1 2; do
while IFS= read -r line; do
  id="$(jq -r .run <<<"$line")"; cond="$(jq -r .condition <<<"$line")"; proj="$(jq -r .project <<<"$line")"
  jq -e --arg id "$id" 'select(.run == $id and (.infra | not))' "$results" >/dev/null 2>&1 && { [[ $pass == 1 ]] && echo "건너뜀 $id"; continue; }
  if [[ $pass == 2 ]] && ! jq -e --arg id "$id" 'select(.run == $id and .infra)' "$results" >/dev/null 2>&1; then continue; fi
  wait_for_room || exit 3
  dir="$base/runs/$id-$(date +%Y%m%dT%H%M%S)"
  echo "▶ $id $proj $cond → $dir"
  out="$(bash "$here/run-one.sh" "$cond" "$projects/$proj" "$dir" "$model" "$cap" 3401 2>>"$base/errors.log" | tail -1)"
  infra=false; infra_failed "$dir" && infra=true
  jq -c --argjson plan "$line" --argjson infra "$infra" --arg dir "$dir" '$plan + . + {infra: $infra, dir: $dir}' <<<"$out" >> "$results" 2>/dev/null \
    || echo "{\"run\":\"$id\",\"error\":\"결과 없음\",\"infra\":true,\"dir\":\"$dir\"}" >> "$results"
  tail -1 "$results" | jq -c '{run, project, condition, minutes, killedAtCap, passed: .grade.passed, clean: .audit.clean, infra}' 2>/dev/null
done < "$plan"
done
