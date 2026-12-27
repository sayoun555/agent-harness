#!/usr/bin/env bash
# bench/swap-plan-feature.sh <다른 계획의 실행 폴더> <기능 id>
#   탐침 작업 폴더(probe.sh 의 PROBE_BEFORE_LOOP 로 그 안에서 돈다)에서 기능 하나의 정의를 다른 계획의 것으로 바꾼다 — 결정 · 인수 시험 · 그 시험이 쓰는 도우미.
#   계획이 닫은 정의로 구현하면 숨은 시험이 달라지는지 같은 출발점에서 본다(research/harness-comparison/18 의 (B)).
#   도우미는 helpers-plan.js 로 넣는다 — 다른 기능의 시험이 쓰는 helpers.js 를 덮으면 끝 점검이 앞 기능을 다시 연다.
#   설명(desc)은 사전 등록 계획 프롬프트가 명세 원문 그대로 적게 해 두 계획이 같다. acceptance 명령도 같은 모양(acceptance/<id>.spec.js)이어야 한다.
set -euo pipefail
NP="$1"; ID="$2"
src="$NP/work/acceptance/$ID.spec.js"
[[ -f "$src" ]] || { echo "다른 계획에 $ID 의 시험이 없다: $src" >&2; exit 2; }
cp "$src" "acceptance/$ID.spec.js"
if [[ -f "$NP/work/acceptance/helpers.js" ]]; then
  cp "$NP/work/acceptance/helpers.js" acceptance/helpers-plan.js
  sed -i.bak -e "s#require('./helpers')#require('./helpers-plan')#" -e 's#require("./helpers")#require("./helpers-plan")#' \
    -e "s#require('./helpers.js')#require('./helpers-plan.js')#" "acceptance/$ID.spec.js" && rm -f "acceptance/$ID.spec.js.bak"
fi
dec="$(jq -c --arg id "$ID" '.features[] | select(.id == $id) | .decisions // []' "$NP/work/.harness/features.json")"
bash .harness/bin/harness feature edit "$ID" --decisions-json "$dec"
git add -A && git -c user.email=bench@local -c user.name=bench commit -qm "probe: $ID 정의를 다른 계획($(basename "$NP"))의 것으로"
echo "바꿈: $ID — 결정 $(jq -r --arg id "$ID" '.features[] | select(.id == $id) | (.decisions // []) | length' .harness/features.json)개"
