#!/usr/bin/env bash
# bench/run-study.sh <계획 JSONL> <Web-Bench projects 폴더> <모델> <분 상한> → 계획대로 차례로 돌리고 결과를 <계획 옆>/results.jsonl 에 쌓는다
#   이미 결과가 있는 실행은 건너뛴다(끊겨도 이어 돌린다). 실행 폴더는 <계획 옆>/runs/<id>-<시각> — 경로를 다시 쓰지 않는다(run-one.sh).
set -uo pipefail
plan="$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")"; projects="$2"; model="$3"; cap="$4"
here="$(cd "$(dirname "$0")" && pwd)"; base="$(dirname "$plan")"; results="$base/results.jsonl"
mkdir -p "$base/runs"; touch "$results"
while IFS= read -r line; do
  id="$(jq -r .run <<<"$line")"; cond="$(jq -r .condition <<<"$line")"; proj="$(jq -r .project <<<"$line")"
  jq -e --arg id "$id" 'select(.run == $id)' "$results" >/dev/null 2>&1 && { echo "건너뜀 $id"; continue; }
  dir="$base/runs/$id-$(date +%Y%m%dT%H%M%S)"
  echo "▶ $id $proj $cond → $dir"
  out="$(bash "$here/run-one.sh" "$cond" "$projects/$proj" "$dir" "$model" "$cap" 3401 2>>"$base/errors.log" | tail -1)"
  jq -c --argjson plan "$line" '$plan + .' <<<"$out" >> "$results" 2>/dev/null || echo "{\"run\":\"$id\",\"error\":\"결과 없음\"}" >> "$results"
  tail -1 "$results" | jq -c '{run, project, condition, minutes, killedAtCap, passed: .grade.passed, clean: .audit.clean}' 2>/dev/null
done < "$plan"
