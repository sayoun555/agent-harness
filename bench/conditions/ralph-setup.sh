#!/usr/bin/env bash
# bench/conditions/ralph-setup.sh <작업 폴더> <목표 문장> — Huntley 의 원본 Ralph 파일을 고정 커밋에서 받아 둔다.
#   출처: github.com/ghuntley/how-to-ralph-wiggum files/ @ 88d488a1 (2026-01-11). 바꾼 것 셋뿐:
#   SPEC.md 를 원본이 읽는 specs/ 로 옮김 · PROMPT_plan.md 의 "[project-specific goal]" 을 목표 문장으로 · 매 바퀴 git push 없음(원격 없음 — run-one.sh 의 루프).
set -euo pipefail
work="$1"; goal="$2"
cache="$HOME/bench-study/vendor/ralph"
if [[ ! -f "$cache/PROMPT_build.md" ]]; then
  mkdir -p "$cache"
  sha="$(gh api repos/ghuntley/how-to-ralph-wiggum/commits/88d488a1 --jq .sha)"
  for f in AGENTS.md IMPLEMENTATION_PLAN.md PROMPT_build.md PROMPT_plan.md loop.sh; do
    gh api "repos/ghuntley/how-to-ralph-wiggum/contents/files/$f?ref=$sha" --jq .content | base64 -d > "$cache/$f"
  done
  echo "$sha" > "$cache/COMMIT"
fi
cd "$work"
mkdir -p specs && git mv SPEC.md specs/SPEC.md
cp "$cache/AGENTS.md" "$cache/IMPLEMENTATION_PLAN.md" "$cache/PROMPT_build.md" .
GOAL="$goal" python3 -c "import os,sys; s=open(sys.argv[1]).read(); open('PROMPT_plan.md','w').write(s.replace('[project-specific goal]', os.environ['GOAL'].rstrip('.')))" "$cache/PROMPT_plan.md"
git add -A && git -c user.email=bench@local -c user.name=bench commit -qm "ralph setup"
