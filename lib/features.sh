#!/usr/bin/env bash
#
# features.sh — 기능 원장(.harness/features.json)의 읽기와 상태 전이. source 전용.
#
# 상태 전이는 이 파일의 함수로만 일어난다. 에이전트는 원장을 직접 편집하지 못한다
# (pre-edit 훅이 막는다). 그래서 "통과"는 하네스가 acceptance 를 실행해 본 결과로만 기록된다.
#
#   pending ─verify─▶ verified ─review --approve─▶ reviewed ─record─▶ passing
#      ▲                │  review --reject             │  └─ 위험 파일 ─▶ awaiting-approval ─approve─▶ passing
#      └── 실패(한도 전) ┴──────────────────────────────┘
#   실패가 한도에 닿거나 같은 실패가 반복되면 ──▶ blocked (reset 으로만 복귀)
#   구현자가 스스로 정할 수 없는 설계 결정을 만나면 ──▶ needs-decision (decide 로 답하면 pending)
#   구현자가 인수 시험이 틀렸다고 보면 ──▶ disputed (시험 주인 · 사람이 settle 로 판정하면 pending)
#   통과하지 못하고 떠나는 기능의 변경은 치워서 보관된다 (lib/record.sh — 커밋 운용이면 브랜치, 아니면 패치)
#

readonly STATUS_PENDING="pending"
readonly STATUS_VERIFIED="verified"
readonly STATUS_REVIEWED="reviewed"
readonly STATUS_PASSING="passing"
readonly STATUS_AWAITING="awaiting-approval"
readonly STATUS_BLOCKED="blocked"
readonly STATUS_NEEDS_DECISION="needs-decision"
readonly STATUS_DISPUTED="disputed"   # 인수 시험 이의 — 시험 주인 · 사람의 판정(settle)을 기다린다(docs/design/acceptance-disputes.md)

features_file() { project_path "$(cfg '.state.featuresFile')"; }

# 진행 중 = 이 작업 트리에 기록 전 변경이 있을 수 있는 기능. jq 정의이고, 소유권(lib/record.sh)과 drift(lib/drift.sh)가 같이 쓴다.
#   verified · reviewed, 또는 pending 인데 이 트리에서 구현을 시작한 것(구현 프롬프트를 받았고 isolated 가 아님).
#   기록·보관·reset 되거나 drift 로 다시 열리면 implementedUnder 를 지운다 — 그 뒤로는 진행 중이 아니다.
readonly JQ_IN_FLIGHT='def in_flight:
  .status == "verified" or .status == "reviewed"
  or (.status == "pending" and .implementedUnder != null and .implementedUnder.mode != "isolated");'

require_features_file() {
  local file
  file="$(features_file)"
  [[ -f "$file" ]] || die "$EXIT_CONFIG" "기능 원장이 없다: $file (harness init 또는 harness feature add)"
}

feature_json() {  # feature_json <id> → 기능 객체(JSON) 또는 빈 출력
  jq -c --arg id "$1" '.features[] | select(.id == $id)' "$(features_file)"
}

require_feature() {
  [[ -n "$(feature_json "$1")" ]] || die "$EXIT_USAGE" "그런 기능이 없다: $1"
}

feature_field() {  # feature_field <id> <field>
  jq -r --arg id "$1" --arg f "$2" '.features[] | select(.id == $id) | .[$f] // empty' "$(features_file)"
}

require_status() {  # require_status <id> <허용 상태...>
  local id="$1" current allowed; shift
  current="$(feature_field "$id" status)"
  for allowed in "$@"; do [[ "$current" == "$allowed" ]] && return 0; done
  die "$EXIT_USAGE" "기능 $id 의 상태가 '$current' 이다. 이 명령은 [$*] 상태에서만 가능하다."
}

# 고를 수 있는 기능 = pending 이고 앞 기능(dependsOn)이 모두 passing 이고 기다리는 사람 작업(waitsFor)이 없다.
#   jq 정의이고 `.features as $all` 아래에서 쓴다.
#   앞 기능이 승인 대기 · 막힘이면 그 변경은 보관돼 트리에 없다. 그 위에서 구현하면 승인할 때 충돌한다(현장 보고 H7).
#   그래서 앞 기능이 기록될 때까지 고르지 않는다. 기다리는 기능은 요약 · 보고서에 "대기" 로 나온다.
#   사람 작업(humanTasks)이 끝나면 waitsFor 에서 빠진다(harness human done).
readonly JQ_READY='def ready($all):
  .status == "pending"
  and ((.waitsFor // []) | length) == 0
  and ((.dependsOn // []) | all(. as $d | $all | any(.id == $d and .status == "passing")));
def waiting_for($all):
  [(.dependsOn // [])[] as $d | $all[] | select(.id == $d and .status != "passing") | "\(.id)(\(.status))"]
  + [(.waitsFor // [])[] | "\(.)(사람 작업)"];'

# 시험 주인을 기다리는 인수 시험 이의(docs/design/acceptance-disputes.md) — 루프가 바퀴 처음에 시험 주인을 띄운다.
#   고를 기능은 아니지만 루프가 할 일이다. loop tick 이 넘기고(disputes), loop run 의 시작 점검도 할 일로 센다(T30).
readonly JQ_OWNER_DISPUTE='def owner_dispute: .status == "disputed" and ((.dispute.waitingFor // "owner") == "owner");'

# 계획이 따질 열린 겉 동작의 갈래(docs/design/plan-check.md) — 규칙 글 · 결정 검사 · plan check 가 같은 이름을 쓴다(D4).
#   placement(배치)는 grid 에서 찾았다: 손잡이를 기존 카드 앞에 끼워 앞 기능 셋이 깨졌다(research/harness-comparison/20).
#   0.3.35: 문구에 "DOM 안 순서 — 화면 위치는 배치가 아니다" 를 더했다. A/B(research 22)에서 새 판 계획 셋 모두 배치 이름표를 달고 화면 위치만 정했다.
readonly PLAN_KINDS="empty format after order failure placement"
plan_kind_label() {  # plan_kind_label <kind> → 사람이 읽는 이름
  case "$1" in
    empty) echo "처음 · 빈 상태" ;; format) echo "표현" ;; after) echo "동작 뒤" ;;
    order) echo "순서 · 범위" ;; failure) echo "실패 때" ;; placement) echo "배치" ;; *) echo "$1" ;;
  esac
}
plan_kinds_json() { printf '%s\n' $PLAN_KINDS | jq -R . | jq -sc .; }

# --plan-checked a,b → 갈래 배열(중복 없음). 따졌지만 정할 것이 없는 갈래다 — 구현 지시에는 싣지 않는다(plan-check D3)
plan_checked_json_or_die() {  # plan_checked_json_or_die <csv>
  jq -ec --argjson kinds "$(plan_kinds_json)" \
    '[split(",")[] | gsub("^\\s+|\\s+$"; "") | select(length > 0)] | unique
     | if all(.[]; . as $k | $kinds | index($k) != null) then . else error("kind") end' <<<"\"${1:-}\"" 2>/dev/null \
    || die "$EXIT_USAGE" "--plan-checked 는 쉼표로 이은 갈래다: ${PLAN_KINDS// / · }"
}

# 결정 목록(--decisions-json) 검사 — 질문 · 답은 비우지 않고 by 는 plan · human 만(docs/design/plan-decisions.md).
#   by 가 없으면 사람의 결정이다(feature decide · design import 가 남긴 이전 원장과 같다). 통과하면 한 줄 JSON 을 낸다.
decisions_json_or_die() {  # decisions_json_or_die <json>
  jq -ec 'if type == "array" and all(.[]; type == "object"
             and ((.question // "") | type == "string" and length > 0)
             and ((.answer // "") | type == "string" and length > 0)
             and ((.by // "human") as $by | ["plan", "human"] | index($by) != null)
             and ((.kind // "") as $k | $k == "" or ($kinds | index($k) != null)))
          then . else error("decisions") end' --argjson kinds "$(plan_kinds_json)" <<<"${1:-[]}" 2>/dev/null \
    || die "$EXIT_USAGE" "--decisions-json 은 [{question, answer, reason?, by?: plan|human, kind?: ${PLAN_KINDS// /|}}] 배열이다 — 질문 · 답은 비울 수 없다"
}

# 고를 차례: 진행 중인 기능(반려돼 변경이 아직 트리에 있다)을 먼저, 그다음 원장 순서.
#   진행 중인 기능을 두고 다른 기능을 고르면 그 위에 구현을 쌓아 소유권 검사에서 둘 다 막힌다(현장 보고 J17).
readonly JQ_PICK_ORDER="$JQ_IN_FLIGHT"' def pick_order: map(select(in_flight)) + map(select(in_flight | not));'

next_pending_id() {
  jq -r "$JQ_READY$JQ_PICK_ORDER"' .features as $all | [.features[] | select(ready($all))] | pick_order | .[0].id // empty' "$(features_file)"
}

# dependency_problem <id> <dependsOn JSON 배열> → 문제가 있으면 한 줄 (없으면 빈 출력)
#   없는 기능 · 자기 자신 · 순환이면 그 기능은 영영 고를 수 없다. 조용히 멈춰 있지 않게 등록할 때 막는다.
dependency_problem() {
  jq -r --arg id "$1" --argjson deps "$2" '
    (.features | map({key: .id, value: (.dependsOn // [])}) | from_entries) as $graph
    | ($graph + {($id): $deps}) as $g
    | def closure: . as $s | ($s + [$s[] | ($g[.] // [])[]] | unique) as $n | if $n == $s then $s else ($n | closure) end;
    ([$deps[] | select(. as $d | $graph | has($d) | not)]) as $missing
    | if ($deps | index($id)) then "자기 자신에 의존할 수 없다: \($id)"
      elif ($missing | length) > 0 then "그런 기능이 없다: \($missing | join(", "))"
      elif ($deps | unique | closure | index($id)) then "순환 의존이 된다: \($id) → \($deps | join(", ")) → … → \($id)"
      else empty end' "$(features_file)"
}

# 진행 중인 시도를 보관한다(park --resume — 다음에 그 기능의 구현을 시작할 때 되살린다) → "보관한 기능들<TAB>보관하지 못한 기능들"
#   루프가 끊겼을 때(loop run), 커밋 운용에서 루프가 반려된 시도를 트리에 남긴 채 끝났을 때(trace report) 쓴다.
park_in_flight_for_resume() {
  local id parked=() kept=()
  while IFS= read -r id; do
    [[ -z "$id" ]] && continue
    if bash "$HARNESS_HOME/commands/feature.sh" park "$id" --resume >/dev/null 2>&1; then parked+=("$id"); else kept+=("$id"); fi
  done < <(jq -r "$JQ_IN_FLIGHT"' .features[] | select(in_flight) | .id' "$(features_file)")
  printf '%s\t%s\n' "${parked[*]:-}" "${kept[*]:-}"
}

# 검증을 루프 끝으로 미루는 모드 — 경량(loop.mode: light: 기능마다 구현자가 게이트까지)과 단독(solo: 구현자 하나가 기능 여럿을 차례로,
#   기록까지 스스로 — docs/design/solo-mode.md). 둘 다 게이트를 통과하면 검토 전으로 기록하고, 독립 검증은 루프 끝에 한꺼번에 한다.
deferred_review_mode() { [[ "$(cfg '.loop.mode')" =~ ^(light|solo)$ ]]; }
# ── 문맥 예산 · 단독 묶음 크기 (docs/design/context-budget.md) ──────────
# 왜: 단독 모드는 구현자 하나가 기능 여럿을 한 문맥에서 한다. 기능 하나가 쓰는 문맥이 프로젝트마다 열 배 넘게 다르다 —
#   Web-Bench 기능당 약 8 ~ 21K, 현장 구현자 세션 중간값 115K · 212K(최대 445K). 정해진 5개 묶음은 현장에서 0.6 ~ 1M 이 되어
#   압축 · 창 넘침이 난다. 그래서 잰 값으로 묶음 크기를 정한다(R2 · R3). 사람이 숫자를 적으면 그 수로 고정한다(예전 동작).
readonly SOLO_AUTO_MAX=10            # auto 묶음의 상한 — 작은 프로젝트에서 지금(5)보다 크게 묶되, 한 구현자에 너무 많이 몰지 않는다(확인하지 못함: 10 의 근거 실측 없음)
readonly CONTEXT_BUDGET_CAP=400000   # 예산 상한 — 현장 데이터가 그 범위까지다(구현자 최대 445K 까지 반려 · 실패가 늘지 않았다, 설계 D5)

# 루프 세션의 자동 압축 창 — claudeArgs 의 --autocompact 값 → loop.headless.autoCompactWindow(루프가 넘긴다, R8) → 400K(Claude Code 기본).
#   모델 창(1M)보다 크면 1M. 환경 변수(CLAUDE_CODE_AUTO_COMPACT_WINDOW)는 보지 않는다 — 루프가 --autocompact 로 정한다
loop_compact_window() {
  local w
  w="$(cfg_lines '.loop.headless.claudeArgs' | awk 'prev == "--autocompact" { print; exit } { prev = $0 }')"
  [[ "$w" =~ ^[0-9]+$ ]] || w="$(cfg '.loop.headless.autoCompactWindow // ""')"
  [[ "$w" =~ ^[0-9]+$ ]] || w=400000
  (( w > 1000000 )) && w=1000000
  echo "$w"
}

# 서브 에이전트 하나의 문맥 예산 = min(400K, 창 × 0.5). 절반인 까닭: 압축 시점(창의 약 92%)과 사이 여유 — 현장 기능 하나의
#   문맥이 중간값의 약 3.6배까지 흔들렸다(설계 D2). loop.contextBudget 로 덮는다
context_budget() {
  local b w
  b="$(cfg '.loop.contextBudget // ""')"
  [[ "$b" =~ ^[1-9][0-9]*$ ]] && { echo "$b"; return 0; }
  w="$(loop_compact_window)"
  b=$(( w / 2 )); (( b > CONTEXT_BUDGET_CAP )) && b=$CONTEXT_BUDGET_CAP
  echo "$b"
}

# 기능 하나가 쓴 구현자 문맥 — trace 의 loop-usage(lib/session_usage.sh) 구현자 워커에서. 라벨에 기능이 있으면 그 세션의 최대 문맥,
#   기록한 기능이 여럿이면(단독) 최대 ÷ 기능 수(어림 — 뒤 기능일수록 앞 기능의 문맥을 싣고 있어 크게 잡힌다). 최근 20개
feature_context_samples() {
  local file
  file="$(trace_file)"
  [[ -f "$file" ]] || return 0
  # loop-usage 가 아직 없으면 grep 이 1 로 끝난다 — pipefail · set -e 아래에서 부르는 쪽까지 멈추지 않게 삼킨다(T36)
  { grep '"event":"loop-usage"' "$file" 2>/dev/null || true; } | jq -r 'select(.available == true) | .workers[]?
      | select((.role // "") | test("implementer")) | select((.peakContext // 0) > 0)
      | if .feature then .peakContext elif ((.recorded // []) | length) > 0 then (.peakContext / (.recorded | length) | floor) else empty end' 2>/dev/null \
    | tail -n 20
}

# 75번째 백분위(가까운 순위) — 큰 기능 쪽으로 잡아 넘치지 않게(설계 R3). 표본이 없으면 빈 출력
feature_context_p75() {
  feature_context_samples | sort -n | awk '{ v[NR] = $1 } END { if (NR == 0) exit; i = int((NR * 3 + 3) / 4); if (i > NR) i = NR; print v[i] }'
}

# 단독 모드에서 구현자 하나가 맡는 기능 수.
#   숫자(loop.soloBatch) — 그 수로 고정(사람이 정한 값). auto(기본) — 예산 ÷ 기능당 문맥(p75), 1 ~ SOLO_AUTO_MAX.
#   잰 기록이 없으면 1 — 큰 프로젝트에서 첫 묶음이 넘치지 않는 쪽(설계 D3). 그 실행에서 잰 값으로 다음 실행부터 커진다
solo_batch() {
  local batch p75 n
  batch="$(cfg '.loop.soloBatch')"
  [[ "$batch" =~ ^[1-9][0-9]*$ ]] && { echo "$batch"; return 0; }
  p75="$(feature_context_p75)"
  [[ "$p75" =~ ^[1-9][0-9]*$ ]] || { echo 1; return 0; }
  n=$(( $(context_budget) / p75 ))
  (( n < 1 )) && n=1
  (( n > SOLO_AUTO_MAX )) && n=$SOLO_AUTO_MAX
  echo "$n"
}

# 기능 하나를 검증하는 데 쓴 검증자 문맥 — loop-usage 의 검증자 워커에서. 라벨에 기능이 있으면 그 최대, 묶음 검증("묶음 검증(n)")이면
#   최대 ÷ n(어림). 최근 20개 (context-budget R4)
review_context_samples() {
  local file
  file="$(trace_file)"
  [[ -f "$file" ]] || return 0
  { grep '"event":"loop-usage"' "$file" 2>/dev/null || true; } | jq -r 'select(.available == true) | .workers[]?
      | select((.role // "") | test("reviewer")) | select((.peakContext // 0) > 0)
      | if .feature then .peakContext
        else ((.label // "") | capture("묶음 검증\\((?<n>[0-9]+)\\)") | .n | tonumber) as $n | select($n > 0) | (.peakContext / $n | floor) end' 2>/dev/null \
    | tail -n 20
}

# 묶음 검증 한 번에 맡길 기능 수 — 예산 ÷ 기능당 검증 문맥(p75). 잰 기록이 없으면 0(나누지 않는다 — 예전처럼 검증자 하나가 전부).
#   왜 0: 검증자를 기능마다 띄우면 시작 비용이 기능 수만큼 든다. 현장 경량 모드의 묶음 검증은 최대 366K 로 예산(400K) 안이었다
review_chunk() {
  local p75 n
  p75="$(review_context_samples | sort -n | awk '{ v[NR] = $1 } END { if (NR == 0) exit; i = int((NR * 3 + 3) / 4); if (i > NR) i = NR; print v[i] }')"
  [[ "$p75" =~ ^[1-9][0-9]*$ ]] || { echo 0; return 0; }
  n=$(( $(context_budget) / p75 ))
  (( n < 1 )) && n=1
  echo "$n"
}

# 묶음 크기를 왜 그렇게 정했나 — 사전 점검 · 보고서의 한 줄
solo_batch_why() {
  local batch p75 count
  batch="$(cfg '.loop.soloBatch')"
  if [[ "$batch" =~ ^[1-9][0-9]*$ ]]; then echo "loop.soloBatch $batch 로 고정"; return 0; fi
  p75="$(feature_context_p75)"
  count="$(feature_context_samples | grep -c . || true)"
  if [[ "$p75" =~ ^[1-9][0-9]*$ ]]; then
    echo "예산 $(( $(context_budget) / 1000 ))K ÷ 기능당 구현자 문맥 $(( p75 / 1000 ))K(최근 ${count}개의 75번째 백분위) → $(solo_batch)(상한 $SOLO_AUTO_MAX)"
  else
    echo "기능당 문맥을 잰 기록이 없어 1 — 이번 실행에서 재고 다음 실행부터 맞춘다"
  fi
}
unreviewed_ids() { jq -r '.features[] | select(.status == "passing" and .unreviewed == true) | .id' "$(features_file)"; }

# ── 사람 작업 ──────────────────────────────────────────────────────
# 루프가 하지 않는 일(사람이 줘야 하는 산출물 · 검수 · 실측). 원장의 humanTasks 에 있고, 막는 기능의 waitsFor 에
#   그 id 가 있는 동안 루프는 그 기능을 고르지 않는다. 사람이 끝내면(harness human done) 풀린다(현장 보고 O8).
human_task_status() { jq -r --arg id "$1" '[(.humanTasks // [])[] | select(.id == $id) | .status][0] // empty' "$(features_file)"; }

# 사람 작업 id 의 문제 (없으면 빈 출력): 형식 · 이미 있는 사람 작업 · 기능 id 와 겹침 · 없는 막는 기능
human_task_problem() {  # human_task_problem <id> <막는 기능 JSON 배열>
  jq -r --arg id "$1" --argjson blocks "$2" '
    [.features[].id] as $features
    | if ($id | test("^[a-z0-9]+(-[a-z0-9]+)*$") | not) then "사람 작업 id 는 영문 소문자 kebab-case: \($id)"
      elif any((.humanTasks // [])[]; .id == $id) then "이미 있는 사람 작업이다: \($id)"
      elif ($features | index($id)) then "기능 id 와 같다: \($id) — 사람 작업은 다른 id 를 쓴다"
      else ([$blocks[] | select(. as $b | $features | index($b) | not)]) as $missing
        | if ($missing | length) > 0 then "막는 기능이 원장에 없다: \($missing | join(", "))" else empty end
      end' "$(features_file)"
}

# 사람 작업을 넣고, 막는 기능(통과하지 않은 것)의 waitsFor 에 그 id 를 더한다
add_human_task() {  # add_human_task <id> <내용> <막는 기능 JSON 배열> [설계 문서]
  json_update "$(features_file)" '
    .humanTasks = ((.humanTasks // []) + [{id: $id, task: $task, blocks: $blocks, status: "open"}
                                          + (if $doc == "" then {} else {designDoc: $doc} end)])
    | (.features[] | select(.status != "passing" and (.id as $f | $blocks | index($f)))) |= (.waitsFor = (((.waitsFor // []) + [$id]) | unique))' \
    --arg id "$1" --arg task "$2" --argjson blocks "$3" --arg doc "${4:-}"
}

# --depends-on a,b → JSON 배열 (빈 값이면 [])
depends_on_json() { split_commas "$1" | lines_to_json; }

set_feature_fields() {  # set_feature_fields <id> <json-object>
  json_update "$(features_file)" \
    '(.features[] | select(.id == $id)) |= (. + $patch)' \
    --arg id "$1" --argjson patch "$2"
}

# ── 범위(scope) 경로 ───────────────────────────────────────────────
# 범위는 프로젝트 기준 상대 경로다. drift · 소유권 · 겹침 검사가 모두 상대 경로로 맞춰 본다.
# 구현자는 바꾼 파일을 절대 경로로 보고하기도 한다. 그대로 남으면 비교가 어긋나, 진행 중인 기능이 맡은 파일의
# 변경을 drift 로 보고 앞서 통과한 기능을 다시 연다(현장 보고 J18). 남길 때 상대로 바꾸고, 예전에 절대로 남은 것도 상대로 읽는다.
readonly JQ_SCOPE='def scope_paths($root): (.scope // []) | map(if startswith($root) then .[($root | length):] else . end);'

# feature_scope <id> → 기능이 맡은 경로 (같은 트리 병렬일 때만 있다). 없으면 빈 출력 = 전체
#   워크스페이스 프로젝트의 touched_workspaces 가 쓴다 — 여기 없으면 prompt implement 가 범위를 못 읽고 트리 전체를 범위로 봤다
review_start_file() { printf '%s/runs/review-start/%s\n' "$PROJECT_HARNESS_DIR" "$1"; }   # 검증자가 일을 시작한 때의 트리 (lib/prompts.sh)

feature_scope() { jq -r --arg id "$1" --arg root "$PROJECT_ROOT/" "$JQ_SCOPE"' .features[] | select(.id == $id) | scope_paths($root)[]' "$(features_file)"; }

project_relative_path() {  # project_relative_path <경로> → 프로젝트 기준 상대 경로 (프로젝트 밖이면 1)
  local path="${1#./}" root
  [[ "$path" == /* || "$path" =~ ^[A-Za-z]:[\\/] ]] || { printf '%s\n' "$path"; return 0; }
  [[ "$path" == "$PROJECT_ROOT/"* ]] && { printf '%s\n' "${path#"$PROJECT_ROOT"/}"; return 0; }
  root="$(canonical_path "$PROJECT_ROOT")"
  path="$(canonical_path "$path")"
  [[ "$path" == "$root/"* ]] || return 1
  printf '%s\n' "${path#"$root"/}"
}

# 보관본(parked)을 왜 남겼나 — needs-decision · blocked · awaiting-approval · parked. 예전 원장에는 reason 이 없어
#   trace 의 마지막 park 사건으로 본다(lib/trace.sh 가 함께 source 돼 있어야 한다).
parked_reason() {
  local why
  why="$(jq -r --arg id "$1" '.features[] | select(.id == $id) | .parked.reason // empty' "$(features_file)")"
  [[ -n "$why" || ! -f "$(trace_file)" ]] || why="$(jq -r --arg id "$1" 'select(.event == "park" and .feature == $id) | .kind' "$(trace_file)" 2>/dev/null | tail -n 1)"
  printf '%s\n' "$why"
}

clear_feature_field() {  # clear_feature_field <id> <field> — 있을 때만 지운다(원장을 괜히 다시 쓰지 않는다)
  jq -e --arg id "$1" --arg f "$2" '.features[] | select(.id == $id) | has($f)' "$(features_file)" >/dev/null || return 0
  json_update "$(features_file)" '(.features[] | select(.id == $id)) |= del(.[$f])' --arg id "$1" --arg f "$2"
}

# result_json <id> <result> <reason> [detail] — 명령 결과를 루프가 읽는 한 줄 JSON 으로
result_json() {
  jq -cn --arg id "$1" --arg result "$2" --arg reason "$3" --arg detail "${4:-}" \
    --arg status "$(feature_field "$1" status)" --argjson attempts "$(feature_field "$1" attempts)" \
    '{id: $id, result: $result, status: $status, attempts: $attempts, reason: $reason, detail: $detail}'
}

# 실패 메시지에서 숫자(시간·줄 번호 등)를 지워 "같은 실패"를 안정적으로 비교한다.
failure_fingerprint() {
  printf '%s' "$1" | sed 's/[0-9][0-9]*/N/g' | "$SHA1_COMMAND" | cut -c1-12
}

# record_failure <id> <reason> <detail> → 새 상태를 stdout 으로
record_failure() {
  local id="$1" reason="$2" detail="$3"
  local attempts repeats previous fingerprint status
  local max_attempts repeat_limit prior_attempts prior_repeats
  max_attempts="$(cfg '.loop.maxAttempts')"
  repeat_limit="$(cfg '.loop.repeatLimit')"

  prior_attempts="$(feature_field "$id" attempts)"
  attempts=$(( ${prior_attempts:-0} + 1 ))
  previous="$(feature_field "$id" lastFailureFingerprint)"
  fingerprint="$(failure_fingerprint "$reason$detail")"
  repeats=1   # 같은 실패가 연속으로 몇 번째인가 (처음 보는 실패 = 1)
  if [[ "$fingerprint" == "$previous" ]]; then
    prior_repeats="$(feature_field "$id" repeats)"
    repeats=$(( ${prior_repeats:-0} + 1 ))
  fi

  status="$STATUS_PENDING"
  (( attempts >= max_attempts || repeats >= repeat_limit )) && status="$STATUS_BLOCKED"

  set_feature_fields "$id" "$(jq -cn \
    --arg status "$status" --arg reason "$reason" --arg detail "$detail" --arg fp "$fingerprint" \
    --argjson attempts "$attempts" --argjson repeats "$repeats" \
    '{status: $status, attempts: $attempts, repeats: $repeats,
      lastFailure: $reason, lastFailureDetail: $detail, lastFailureFingerprint: $fp}')"
  printf '%s\n' "$status"
}

current_head() { git -C "$PROJECT_ROOT" rev-parse --short HEAD 2>/dev/null || true; }

# 판단 대기 질문이 나온 뒤 쌓인 커밋 수 {ID: N} (N > 0 만). 원장만 바꾼 커밋은 세지 않는다 — 루프 끝 원장 커밋은 상황 변화가 아니다
stale_questions_json() {
  local ledger id head n out='{}'
  [[ -f "$(features_file)" ]] || { echo '{}'; return 0; }
  ledger="$(cfg '.state.featuresFile')"
  while IFS=$'\t' read -r id head; do
    [[ -n "$id" && -n "$head" ]] || continue
    n="$(git -C "$PROJECT_ROOT" rev-list --count "$head..HEAD" -- . ":(exclude)$ledger" 2>/dev/null || echo 0)"
    [[ "$n" =~ ^[1-9][0-9]*$ ]] && out="$(jq -c --arg id "$id" --argjson n "$n" '. + {($id): $n}' <<<"$out")"
  done < <(jq -r '.features[] | select(.status == "needs-decision" and (.askedAt.head // "") != "") | "\(.id)\t\(.askedAt.head)"' "$(features_file)")
  printf '%s\n' "$out"
}

# 낡았을 수 있는 질문에 붙이는 꼬리 (jq 정의, $stale = stale_questions_json)
readonly JQ_QUESTION_AGE='def question_age($stale):
  if ($stale[.id] // 0) > 0
  then " (질문은 \(.askedAt.head) 시점 — 그 뒤 커밋 \($stale[.id])개. 전제가 지금도 맞는지 확인하고 답한다)" else "" end;'

# 세션 시작 주입용 한 단락 요약 (원장이 없으면 빈 출력)
features_summary() {
  local file
  file="$(features_file)"
  [[ -f "$file" ]] || return 0
  jq -r --argjson stale "$(stale_questions_json)" "$JQ_READY$JQ_QUESTION_AGE"'
    .features as $all |
    def ids(s): [.features[] | select(.status == s) | .id] | join(", ");
    "기능 원장: 전체 \(.features | length) · 통과 \([.features[] | select(.status == "passing")] | length)"
    + " · 남음 \([.features[] | select(.status == "pending" or .status == "verified" or .status == "reviewed")] | length)"
    + (if ids("blocked") != "" then "\n  막힘(사람 확인 필요): " + ids("blocked") else "" end)
    + (if ids("awaiting-approval") != "" then "\n  승인 대기: " + ids("awaiting-approval") else "" end)
    + (if ids("disputed") != "" then "\n  시험 이의(시험 주인 · 사람이 판정한다 — harness feature settle): " + ids("disputed") else "" end)
    + ([.features[] | select(.status == "needs-decision") | "\n  판단 필요: \(.id) — \(.question)\(question_age($stale))"] | join(""))
    + ([.features[] | select(.status == "pending" and (ready($all) | not)) | "\n  대기: \(.id) ← \(waiting_for($all) | join(", "))"] | join(""))
    + ([(.humanTasks // [])[] | select(.status == "open") | "\n  사람 작업: \(.id) — \(.task) (끝나면 harness human done \(.id))"] | join(""))
    + ([.features[] | select(.status == "passing" and .unreviewed == true) | .id] | if length == 0 then "" else "\n  검토 전(경량 모드 — 루프 끝 묶음 검증): " + join(", ") end)
    + (([.features[] | select(ready($all))][0]) as $n
       | if $n then "\n  다음: \($n.id) — \($n.description)" else "" end)
  ' "$file"
}

# Claude Design 화면(링크 + 사본) — 원장의 claudeDesign 을 쓰는 add · edit · 지시문 · 검증 문맥이 함께 쓴다
source "$HARNESS_HOME/lib/screens.sh"
