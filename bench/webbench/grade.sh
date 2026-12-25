#!/usr/bin/env bash
# bench/webbench/grade.sh <Web-Bench 프로젝트 폴더> <채점할 src 폴더> [포트] → 작업마다 통과 여부 JSON  (GRADE_REPORT=경로 면 보고서 원본도)
#   에이전트가 만든 src 를 깨끗한 프로젝트 사본(설정 · 숨긴 시험)에 넣고, 작업 시험(task-N.spec.js)을 하나씩 돌린다.
#   왜 하나씩: 작업마다 통과/실패를 따로 알아야 "몇 개 통과" 와 "처음 실패한 작업"(Web-Bench 공식 Pass) 둘 다 낸다.
#   의존성은 프로젝트마다 한 번 설치해 캐시한다(~/.cache/bench/web-bench/<프로젝트>/node_modules).
#   Web-Bench 의 @web-bench/test-util 은 모노레포 안 패키지다 — npm 으로 받지 않고 저장소의 libraries/test-util 을 node_modules 에 넣는다
#   (시험 일부가 그 도우미 getOffset 등을 require 한다 — 빼고 돌렸더니 참조 구현이 11/20 이었다). 시험은 npx playwright test 로 돌린다(test.sh 와 같다).
set -euo pipefail
proj="$(cd "$1" && pwd -P)"; src="$(cd "$2" && pwd -P)"; port="${3:-3211}"
name="$(basename "$proj")"
cache="$HOME/.cache/bench/web-bench/$name"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
# 설정 · 숨긴 시험만 복사한다 — 참조 구현(src)은 가져오지 않는다
( cd "$proj" && for f in * .[!.]*; do
    case "$f" in src|src-init|test|tasks.jsonl|tasks.yml|readme.md|README.md|node_modules|'.[!.]*') ;; *) cp -R "$f" "$work/" ;; esac
  done )
cp -R "$proj/test" "$work/test"
cp -R "$src" "$work/src"
jq 'del(.devDependencies["@web-bench/test-util"])' "$work/package.json" > "$work/p.json" && mv "$work/p.json" "$work/package.json"
if [[ ! -d "$cache/node_modules" ]]; then
  mkdir -p "$cache"; cp "$work/package.json" "$cache/"
  ( cd "$cache" && npm install --no-audit --no-fund --silent >/dev/null 2>&1 && npx playwright install chromium >/dev/null 2>&1 ) || { echo '{"error":"의존성 설치 실패"}'; exit 1; }
fi
if [[ ! -d "$cache/node_modules/@web-bench/test-util" ]]; then
  mkdir -p "$cache/node_modules/@web-bench"
  cp -R "$proj/../../libraries/test-util" "$cache/node_modules/@web-bench/test-util"
fi
ln -s "$cache/node_modules" "$work/node_modules"
n="$(ls "$work/test" | grep -cE '^task-[0-9]+\.spec\.js$')"
# Web-Bench 의 test.sh 처럼 시험 파일 전부를 playwright 한 번에 넘긴다(서버를 한 번만 띄운다 — 파일마다 띄우면 프로젝트 하나에 약 7분이었다).
#   작업마다 통과는 JSON 보고서에서 파일별로 센다: 그 파일의 시험이 하나 이상 있고 모두 기대대로(expected)면 통과.
files="$(seq -f "test/task-%g.spec.js" 1 "$n" | tr '\n' ' ')"
#   보고서는 파일로 받는다(표준 출력에는 개발 서버 글이 섞일 수 있다). EVAL_PROJECT_ROOT 는 절대 경로다 — 시험 일부가
#   import(path.join(EVAL_PROJECT_ROOT, …)) 를 해서, 'src' 로 주면 패키지 이름으로 읽혀 파일 하나가 못 실리고 한 번에 돌린 시험 전부가 0 이 됐다(esmodule 참조 구현 0/20).
( cd "$work" && IS_EVAL_PRODUCTION=1 EVAL=1 EVAL_PROJECT_PORT="$port" EVAL_PROJECT_ROOT="$work/src" PLAYWRIGHT_JSON_OUTPUT_NAME="$work/report.json" \
    npx playwright test $files --reporter=json >/dev/null 2>&1 || true )
report="$(cat "$work/report.json" 2>/dev/null || echo '{}')"
# GRADE_REPORT=<경로> 면 Playwright 보고서 원본을 남긴다 — 실패 메시지를 읽으려고(docs/research/harness-comparison/11). 실험 때는 비워 두어 동작이 같다.
[[ -n "${GRADE_REPORT:-}" && -f "$work/report.json" ]] && cp "$work/report.json" "$GRADE_REPORT"
results="$(jq -c --argjson n "$n" '
  [.. | objects | select(has("specs") and has("file")) | . as $s | .specs[] | {file: ($s.file | split("/") | last), tests: [.tests[] | .status]}] as $specs
  | [range(1; $n + 1) as $i | ("task-\($i).spec.js") as $f
     | ([$specs[] | select(.file == $f) | .tests[]]) as $t
     | {task: $i, expected: ([$t[] | select(. == "expected")] | length), unexpected: ([$t[] | select(. == "unexpected" or . == "flaky")] | length),
        skipped: ([$t[] | select(. == "skipped")] | length)}
     | . + {pass: (.unexpected == 0 and .skipped == 0 and .expected > 0)}]' <<<"$report" 2>/dev/null || echo '[]')"
jq -c --arg p "$name" '{project: $p, tasks: length, passed: (map(select(.pass)) | length),
  firstFail: ((map(.pass) | index(false)) // length), detail: .}' <<<"$results"
