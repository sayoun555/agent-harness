#!/usr/bin/env bash
# bench/webbench/workdir.sh <Web-Bench 프로젝트 폴더> <만들 작업 폴더> → 에이전트가 시작할 폴더
#   참조 구현(src) · 숨긴 시험(test) · 작업 목록(tasks.*) · readme 를 뺀 프로젝트 파일 + src-init 를 src 로 + SPEC.md.
#   의존성은 채점과 같은 캐시에서 복사해 둔다 — 조건마다 설치 시간 · 실패가 갈리지 않게.
set -euo pipefail
proj="$(cd "$1" && pwd -P)"; dest="$2"; here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$dest"
( cd "$proj" && for f in * .[!.]*; do
    case "$f" in src|src-init|test|tasks.jsonl|tasks.yml|readme.md|README.md|node_modules|'.[!.]*') ;; *) cp -R "$f" "$dest/" ;; esac
  done )
cp -R "$proj/src-init" "$dest/src"
uv run -q --with pyyaml python "$here/spec.py" "$proj" > "$dest/SPEC.md"
# 숨긴 시험을 부르는 스크립트(test · src:test → npx @web-bench/test-util)는 뺀다 — 시험이 없는 폴더에서 돌 수 없고, 스모크에서 ralph 가
#   이 스크립트를 따라 공개되지 않은 패키지를 찾아 헤맸다(npm view → E404). 네 조건에 똑같이 뺀다.
jq 'del(.devDependencies["@web-bench/test-util"]) | del(.scripts.test) | del(.scripts["src:test"])' "$dest/package.json" > "$dest/p.json" && mv "$dest/p.json" "$dest/package.json"
printf 'node_modules/\ntest-results/\nplaywright-report/\n' >> "$dest/.gitignore"
