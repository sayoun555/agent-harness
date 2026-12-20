#!/usr/bin/env bash
# bench/webbench/select.sh <Web-Bench projects 폴더> <시드> <필요한 수> → 고른 프로젝트를 한 줄씩(검증 결과 JSON 과 함께)
#   사전 등록한 규칙: project-template · demo 를 뺀 프로젝트를 시드로 섞고, 차례로 검증해 통과한 것만 쓴다.
#   검증(ABC T.9 · R.13): 참조 구현이 20/20, 시작 뼈대(src-init)가 2/20 이하. 첫째는 파일럿, 나머지는 본 실험.
set -uo pipefail
root="$(cd "$1" && pwd -P)"; seed="$2"; need="$3"; here="$(cd "$(dirname "$0")" && pwd)"
order="$(ls -d "$root"/*/ | xargs -n1 basename | grep -v -E '^(project-template|demo)$' | python3 -c "import sys,random; xs=sys.stdin.read().split(); random.Random($seed).shuffle(xs); print('\n'.join(xs))")"
got=0
for p in $order; do
  ref="$("$here/grade.sh" "$root/$p" "$root/$p/src" 3301 2>/dev/null | jq -c '{passed, firstFail}' 2>/dev/null || echo '{"passed":-1}')"
  init="$("$here/grade.sh" "$root/$p" "$root/$p/src-init" 3302 2>/dev/null | jq -c '{passed}' 2>/dev/null || echo '{"passed":-1}')"
  ok=$(jq -n --argjson r "$ref" --argjson i "$init" '$r.passed == 20 and $i.passed >= 0 and $i.passed <= 2')
  jq -cn --arg p "$p" --argjson r "$ref" --argjson i "$init" --argjson ok "$ok" '{project: $p, ref: $r.passed, init: $i.passed, valid: $ok}'
  [[ "$ok" == true ]] && got=$((got + 1))
  [[ "$got" -ge "$need" ]] && break
done
