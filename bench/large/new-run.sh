#!/bin/bash
# 사용: new-run.sh <과제> <새 폴더>  — 과제의 시작 코드와 전용 파이썬 환경을 새 폴더에 만든다.
# 실행마다 환경을 따로 두는 까닭: 편집 설치(editable)가 가리키는 폴더가 실행마다 달라야 서로 섞이지 않는다.
set -euo pipefail
root="${BENCH_LARGE:-/Users/Shared/bench-study/large}"; t="$root/tasks/$1"; d="$2"
mkdir "$d"; cp -cR "$t/base-src" "$d/app"
"$t/venv/bin/python" -c 'import sys;print(sys._base_executable)' > "$d/.py"
uv venv -q --python "$(cat "$d/.py")" "$d/env"
rm -rf "$d/env/lib/python3.10/site-packages"; cp -cR "$t/venv/lib/python3.10/site-packages" "$d/env/lib/python3.10/site-packages"
for b in "$t"/venv/bin/*; do n=${b##*/}; [ -e "$d/env/bin/$n" ] || sed "s#$t/venv/#$d/env/#g" "$b" > "$d/env/bin/$n"; done; chmod +x "$d"/env/bin/* 2>/dev/null || true
cp "$t/SPEC.md" "$t/run-tests.sh" "$d/app/"
cd "$d/app"; git init -q -b main; git config user.name bench; git config user.email bench@localhost   # 하네스가 기능마다 커밋한다
printf 'data.h5\ntest_cluster_dump/\n' >> .git/info/exclude   # 이 저장소의 시험이 작업 폴더에 남기는 것
git add -A -f; git commit -qm "$(cat "$t/basetag") 시작 코드"
git tag "$(cat "$t/basetag")"
VIRTUAL_ENV="$d/env" uv pip install -q --offline --no-deps --no-build-isolation -e .
git status --short | head
