#!/usr/bin/env bash
#
# design.sh — 설계 문서. source 전용. lib/criteria.sh · lib/cli.sh 가 필요하다.
#
# 설계는 묶음 폴더로 쓴다(design new): README.md 에 묶음의 기능 모두가 함께 쓰는 것(요구 원천 · 완성 정의 · 공통 결정 ·
#   기능 분해 · 요구 추적 …), 기능마다 <기능 id>.md 에 그 기능의 상세 설계(요구와 인수 기준 · 인터페이스 · 데이터 ·
#   연산 명세와 케이스 · 처리 흐름 · 오류 처리 · 검증 계획 · 구현 순서). 구현자 · 검증자는 자기 기능 파일 하나만 읽는다.
# 예전 한 파일 문서(design/templates/design.md 양식)도 그대로 검사 · import 한다.
# 이 파일은 양식의 절 제목과 표를 읽는다. HTML 주석(<!-- -->)은 안내문이라 내용으로 치지 않는다.
#

readonly DESIGN_TEMPLATE="$HARNESS_HOME/design/templates/design.md"        # 예전 한 파일 문서
readonly GROUP_TEMPLATE="$HARNESS_HOME/design/templates/design-group.md"   # 묶음 README
readonly FEATURE_TEMPLATE="$HARNESS_HOME/design/templates/feature.md"      # 기능 파일
readonly GROUP_INDEX="README.md"
readonly REQUIRED_SECTIONS="요구 원천|완성 정의|UX·레퍼런스|범위 밖|현재 상태|설계 결정|구성 요소|검증 계획|기능 분해|요구 추적"
readonly OUT_OF_SCOPE="범위 밖"
readonly TEXT_SECTIONS="완성 정의|UX·레퍼런스|범위 밖|현재 상태"
readonly GROUP_SECTIONS="요구 원천|완성 정의|UX·레퍼런스|범위 밖|현재 상태|설계 결정|기능 분해|요구 추적"
readonly FEATURE_SECTIONS="목표|요구와 인수 기준|현재 코드|구성 요소|인터페이스|데이터|연산 명세|처리 흐름|오류 처리|화면·상태|설계 결정|검증 계획|구현 순서|하지 않는 것"
readonly FEATURE_TEXT_SECTIONS="목표|현재 코드|구현 순서|하지 않는 것"
readonly FEATURE_MAYBE_NONE_SECTIONS="인터페이스|데이터|처리 흐름|오류 처리|화면·상태"   # 해당 없으면 "없음 — 이유"
readonly REQUIREMENTS_SECTION="요구와 인수 기준"
readonly OPERATIONS_SECTION="연산 명세"
readonly MIN_CASES=3                         # 연산마다 케이스 수 — 정상 · 경계 · 오류
readonly DECISION_PENDING="사람 결정 필요"
readonly BASELINE_SECTION="기본 동작 점검"
readonly BASELINE_APPLIED="반영"
readonly BASELINE_NOT_APPLICABLE="해당 없음"
readonly WORKSPACE_COLUMN="워크스페이스"   # 기능 분해의 선택 열 (워크스페이스 프로젝트에서 design new 가 넣는다)
readonly DEPENDS_COLUMN="앞 기능"          # 기능 분해의 선택 열 — import 가 dependsOn 으로 옮긴다
readonly SECURITY_COLUMN="보안"            # 기능 분해의 선택 열 — 보안 대상이면 이유, 아니면 - (import 가 원장 security 로)
readonly REASON_COLUMN="이유"              # 설계 결정의 선택 열 — 왜 이 선택인가 · 버린 선택지 (또는 ADR 문서)
readonly HUMAN_SECTION="사람 작업"         # 선택 절 — 루프가 하지 않는 일. import 가 원장의 사람 작업으로 넣는다

# ── 기준 ── lib/criteria.sh 에 있다 (design_criteria_files · print_design_criteria)

design_docs_dir() { project_path "$(cfg '.design.docsDir')"; }

# ── 문서 읽기 ───────────────────────────────────────────────────────
# section_body <doc> <제목> → 주석을 뺀 절 본문
#   제목 비교에 awk 의 == 를 쓰지 않는다. == 는 로케일 정렬 규칙을 따라서, 한글 정렬이
#   없는 로케일(CI 의 macOS 등)에서는 서로 다른 한글 제목이 모두 "같다" 로 나온다.
#   index·length 는 바이트로 비교한다.
section_body() {
  awk -v want="## $2" '
    /^## / { inside = (index($0, want) == 1 && length($0) == length(want)); next }
    !inside { next }
    /<!--/ { in_comment = 1 }
    in_comment { if (/-->/) in_comment = 0; next }
    { print }
  ' "$1"
}

has_section() { grep -qx "## $2" "$1"; }

# section_text <doc> <제목> → 빈 줄과 표를 뺀 글
section_text() { section_body "$1" "$2" | grep -v '^[[:space:]]*$' | grep -v '^[[:space:]]*|' || true; }

# section_content <doc> <제목> → 글과 표의 행 (빈 줄 · 비어 있는 표의 머리줄은 내용이 아니다). 비었으면 빈 출력
section_content() { { section_text "$1" "$2"; table_rows "$1" "$2"; } | awk 'NF' || true; }

# table_rows <doc> <제목> → 머리줄과 구분줄을 뺀 표의 행, 칸은 탭으로
#   칸 안의 파이프는 GitHub 마크다운처럼 \| 로 쓴다 (acceptance 명령에 흔하다).
#   칸 전체를 감싼 백틱은 벗긴다.
table_rows() {
  section_body "$1" "$2" | awk '
    /^[[:space:]]*\|/ {
      rows++
      if (rows <= 2) next          # 머리줄, |---|
      line = $0
      gsub(/\\\|/, "\001", line)   # \| 를 잠시 다른 글자로
      sub(/^[[:space:]]*\|/, "", line); sub(/\|[[:space:]]*$/, "", line)
      n = split(line, cells, "|")
      out = ""
      for (i = 1; i <= n; i++) {
        c = cells[i]; gsub(/^[[:space:]]+|[[:space:]]+$/, "", c)
        gsub(/\001/, "|", c)
        if (c ~ /^`.*`$/) c = substr(c, 2, length(c) - 2)
        out = out (i > 1 ? "\t" : "") c
      }
      print out
    }'
}

# table_header <doc> <제목> → 표 머리줄의 칸, 탭으로
table_header() {
  section_body "$1" "$2" | awk '
    /^[[:space:]]*\|/ {
      line = $0
      sub(/^[[:space:]]*\|/, "", line); sub(/\|[[:space:]]*$/, "", line)
      n = split(line, cells, "|")
      out = ""
      for (i = 1; i <= n; i++) { c = cells[i]; gsub(/^[[:space:]]+|[[:space:]]+$/, "", c); out = out (i > 1 ? "\t" : "") c }
      print out
      exit
    }'
}

# 표에 그 이름의 열이 있는가. 앞 네 칸(id · 설명 · acceptance · 화면)은 자리로, 선택 열은 머리줄의 이름으로 찾는다 —
#   열이 없는 예전 문서도, 선택 열을 어느 자리에 둔 문서도 그대로 읽는다.
has_column() { grep -qxF -- "$3" <<<"$(table_header "$1" "$2" | tr '\t' '\n')"; }   # has_column <doc> <절> <열 이름> (파이프 끝에서 grep -q 로 끊지 않는다 — T11)
has_workspace_column() { has_column "$1" "기능 분해" "$WORKSPACE_COLUMN"; }

# column_values <doc> <절> <열 이름> → 그 열의 값, 행마다 한 줄 (열이 없으면 빈 출력)
column_values() {
  table_rows "$1" "$2" | jq -Rr --arg header "$(table_header "$1" "$2")" --arg col "$3" '
    (($header | split("\t")) | index($col)) as $i | if $i == null then empty else (split("\t") | .[$i] // "") end'
}

# 기능 분해 표 → [{id, description, acceptance, screen, dependsOn, workspaces}]. 목록 칸은 쉼표로 나누고 - 와 빈 칸은 뺀다.
feature_rows_json() {  # feature_rows_json <doc>
  table_rows "$1" "기능 분해" | jq -Rsc --arg header "$(table_header "$1" "기능 분해")" --arg deps "$DEPENDS_COLUMN" --arg ws "$WORKSPACE_COLUMN" \
      --arg sec "$SECURITY_COLUMN" '
    def list($i): if $i == null then [] else ((.[$i] // "") | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(. != "" and . != "-"))) end;
    def text($i): if $i == null then "" else ((.[$i] // "") | gsub("^\\s+|\\s+$"; "") | if . == "-" then "" else . end) end;
    ($header | split("\t")) as $h
    | ($h | index($deps)) as $di | ($h | index($ws)) as $wi | ($h | index($sec)) as $si
    | ($h | index("화면")) as $sc
    | split("\n") | map(select(length > 0) | split("\t")
        | {id: (.[0] // ""), description: (.[1] // ""), acceptance: (.[2] // ""),
           # 화면 칸: 머리줄에 "화면" 이 있으면 그 칸, 없으면 예전처럼 네 번째 칸 — 단 그 자리가 이름 있는 선택 열(앞 기능 · 워크스페이스 · 보안)이면 화면이 아니다
           screen: (if $sc != null then (.[$sc] // "") elif ([$di, $wi, $si] | index(3)) == null then (.[3] // "") else "" end),
           dependsOn: list($di), workspaces: list($wi), security: text($si)})'
}

# 문서의 기능들이 적은 워크스페이스 (- 와 빈 칸은 빼고, 처음 나온 순서로)
doc_workspaces() {  # doc_workspaces <doc>
  feature_rows_json "$1" | jq -r '.[].workspaces[]' | awk -v root="$ROOT_WORKSPACE" 'NF && $0 != root && !seen[$0]++'
}

# 기본 동작 점검 · 설계 기준의 범위 = 루트 ∪ 문서의 워크스페이스 (워크스페이스 프로젝트만)
set_doc_criteria_scope() {  # set_doc_criteria_scope <doc>
  has_workspaces || return 0
  local names=() name
  while IFS= read -r name; do [[ -n "$name" ]] && find_workspace "$name" && names+=("$name"); done < <(doc_workspaces "$1")
  set_criteria_scope "$ROOT_WORKSPACE" ${names[@]+"${names[@]}"}
}

# table_cells <doc> <제목> → table_rows 와 같지만 칸 구분이 CELL(0x1F). while read 로 읽을 때 쓴다.
#   탭은 IFS 공백 문자라 read 가 연속된 탭을 하나로 합친다 — 가운데 칸이 비면 뒤 칸이 앞으로 밀린다.
#   cut · jq 는 빈 칸을 지키므로 table_rows 를 그대로 쓴다.
readonly CELL=$'\037'
table_cells() { table_rows "$1" "$2" | tr '\t' "$CELL"; }

# 설계 결정 표에서 사람이 내린 결정("사람 결정: <답>")만 [{question, answer, reason?}] 로
#   이유 열이 있으면 함께 싣는다 — 구현자가 "왜" 를 모르면 버린 선택지로 되돌아가고, 검증자는 결정 위반을 근거로 잡지 못한다(현장 보고 O7).
human_decisions_json() {  # human_decisions_json <doc>
  table_rows "$1" "설계 결정" | jq -Rsc --arg header "$(table_header "$1" "설계 결정")" --arg reason "$REASON_COLUMN" '
    (($header | split("\t")) | index($reason)) as $ri
    | split("\n") | map(select(length > 0) | split("\t"))
    | map(select((.[4] // "") | startswith("사람 결정: "))
          | {question: "\(.[0]) \(.[1])", answer: (.[4] | ltrimstr("사람 결정: "))}
            + (if $ri != null and ((.[$ri] // "") | . != "" and . != "-") then {reason: .[$ri]} else {} end))'
}

# ── 검사 ────────────────────────────────────────────────────────────
DESIGN_PROBLEMS=()
DESIGN_UNRESOLVED=()
DESIGN_WARNINGS=()

DESIGN_WHERE=""   # 묶음의 기능 파일을 검사하는 동안 그 파일 이름 — 문제 · 결정 앞에 붙는다

problem() { DESIGN_PROBLEMS+=("${DESIGN_WHERE:+$DESIGN_WHERE: }$1"); }
warning() { DESIGN_WARNINGS+=("${DESIGN_WHERE:+$DESIGN_WHERE: }$1"); }
unresolved() { DESIGN_UNRESOLVED+=("$(printf '%s%s\t%s\t%s' "$1" "${DESIGN_WHERE:+ ($DESIGN_WHERE)}" "$2" "$3")"); }   # <ID> <결정> <선택지>

check_sections() {  # check_sections <doc> <절|절…> <글이 있어야 하는 절|…>
  local doc="$1" section
  local IFS='|'
  for section in $2; do
    has_section "$doc" "$section" || problem "절이 없다: ## $section"
  done
  for section in $3; do
    has_section "$doc" "$section" && [[ -z "$(section_text "$doc" "$section")" ]] && problem "절이 비어 있다: ## $section"
  done
  return 0
}

check_required_sections() { check_sections "$1" "$REQUIRED_SECTIONS" "$TEXT_SECTIONS"; }

undecided_answer() {  # undecided_answer <답> → 아직 답이 아니면 0
  local answer="${1#"${1%%[![:space:]]*}"}"
  case "$answer" in ""|미정*|미결*|보류*|TBD*|tbd*|"?"*) return 0 ;; esac
  return 1
}

check_decisions() {  # check_decisions <doc> [건너뛸 ID 들 — 묶음 README 에도 있는 공통 결정은 README 쪽에서 본다]
  local doc="$1" skip="${2:-}" id decision choice basis status _rest
  while IFS="$CELL" read -r id decision choice basis status _rest; do
    [[ -z "$id" ]] && continue
    [[ -n "$skip" ]] && grep -qxF -- "$id" <<<"$skip" && continue
    case "$status" in
      "결정됨") ;;
      "$DECISION_PENDING") unresolved "$id" "$decision" "$choice" ;;
      "사람 결정: "*)   # 답이 비었거나 "미정 · 보류 · TBD" 로 시작하면 아직 답이 아니다(현장 보고 Q P3-1 — 미정 11건이 통과했다)
        undecided_answer "${status#사람 결정: }" && unresolved "$id" "$decision" "$choice" ;;
      *) problem "결정 $id 의 상태가 올바르지 않다: '$status' (결정됨 · $DECISION_PENDING · 사람 결정: <답>)" ;;
    esac
    [[ -z "$basis" ]] && problem "결정 $id 에 근거 기준이 없다"
  done < <(table_cells "$doc" "설계 결정")
  return 0
}

check_components_are_verifiable() {
  local doc="$1" component verified_names
  verified_names="$(table_rows "$doc" "검증 계획" | cut -f1)"
  [[ -z "$(table_rows "$doc" "구성 요소")" ]] && problem "구성 요소가 하나도 없다"
  [[ -z "$verified_names" ]] && problem "검증 계획이 하나도 없다 (C4)"
  while IFS="$CELL" read -r component _; do
    [[ -z "$component" ]] && continue
    grep -qxF -- "$component" <<<"$verified_names" || problem "구성 요소 '$component' 의 검증 방법이 없다 (C4)"
  done < <(table_cells "$doc" "구성 요소")
  return 0
}

check_feature_breakdown() {
  local doc="$1" id desc acceptance screen deps workspaces count=0 above="" ledger_ids
  ledger_ids="$(design_ledger_ids)"
  while IFS="$CELL" read -r id desc acceptance screen deps workspaces; do
    [[ -z "$id$desc$acceptance" ]] && continue
    count=$((count + 1))
    [[ "$id" =~ ^[a-z0-9]+(-[a-z0-9]+)*$ ]] || problem "기능 id 는 영문 소문자 kebab-case: '$id'"
    [[ -z "$acceptance" ]] && problem "기능 $id 에 acceptance 가 없다"
    [[ -z "$screen" || "$screen" == "-" || "$screen" =~ ^https?:// ]] || problem "기능 $id 의 화면은 Figma · Claude Design 링크(https://…) 또는 - : '$screen'"
    # Claude Design 화면은 저장소 안 사본이 루프의 계약이다 — 사본 없이 원장에 넣으면 구현자가 볼 것이 없다(docs/design/claude-design.md)
    if is_claude_design_link "$screen" && [[ -z "$(screen_files "$(relative_path "$(dirname "$doc")")/screens/$id")" ]]; then
      problem "기능 $id 의 Claude Design 사본이 없다: $(relative_path "$(dirname "$doc")")/screens/$id — 설계 단계에서 Claude 가 Artifact 로 화면 · 캔버스 파일을 그 폴더에 저장한다"
    fi
    check_feature_depends "$doc" "$id" "$deps" "$above" "$ledger_ids"
    check_feature_workspaces "$id" "$workspaces"
    above="$above"$'\n'"$id"
  done < <(feature_rows_json "$doc" | jq -r --arg c "$CELL" '.[] | [.id, .description, .acceptance, .screen, (.dependsOn | join(",")), (.workspaces | join(","))] | join($c)')
  [[ "$count" -eq 0 ]] && problem "기능 분해가 비어 있다"
  return 0
}

design_ledger_ids() {  # 원장에 이미 있는 기능 id (원장이 없으면 빈 출력)
  local ledger
  ledger="$(project_path "$(cfg '.state.featuresFile')")"
  [[ -f "$ledger" ]] && jq -r '.features[].id' "$ledger" 2>/dev/null || true
}

# 앞 기능은 이 표에서 위에 있는 기능이거나 원장에 이미 있는 기능이다 — import 가 위에서부터 넣고, 넣을 때 앞 기능이 있어야 한다.
#   그래서 표 안에서는 순환이 생기지 않는다(현장 보고 O2).
check_feature_depends() {  # check_feature_depends <doc> <id> <앞 기능 쉼표> <위의 id 들> <원장 id 들>
  local dep
  while IFS= read -r dep; do
    if [[ "$dep" == "$2" ]]; then problem "기능 $2 이 자기 자신을 앞 기능으로 적었다"
    elif grep -qxF -- "$dep" <<<"$4" || grep -qxF -- "$dep" <<<"$5"; then :
    elif grep -qxF -- "$dep" <<<"$(table_rows "$1" "기능 분해" | cut -f1)"; then problem "기능 $2 의 앞 기능 '$dep' 가 표에서 아래에 있다 — 앞 기능을 위에 둔다(import 가 위에서부터 넣는다)"
    else problem "기능 $2 의 앞 기능 '$dep' 가 기능 분해에도 원장에도 없다 (다른 문서의 기능이면 그 문서를 먼저 import 한다)"; fi
  done < <(split_commas "$3")
  return 0
}

check_feature_workspaces() {  # check_feature_workspaces <기능 id> <워크스페이스 칸>
  local name
  while IFS= read -r name; do
    [[ -z "$name" || "$name" == "$ROOT_WORKSPACE" ]] && continue
    has_workspaces && find_workspace "$name" && continue
    problem "기능 $1 의 워크스페이스 '$name' 가 설정에 없다 (harness config .workspaces, 폴더 밖만 바꾸면 -)"
  done < <(split_commas "$2")
  return 0
}

# 사람 작업 표: | id | 내용 | 막는 기능 |. 절이 없는 예전 문서는 그대로 통과한다.
#   막는 기능은 기능 분해나 원장에 있어야 한다. id 는 기능 id 와 겹치지 않는다(대기 표시가 섞이지 않게).
check_human_tasks() {
  local doc="$1" id task blocks features ledger_ids owner seen=""
  has_section "$doc" "$HUMAN_SECTION" || return 0
  features="$(table_rows "$doc" "기능 분해" | cut -f1)"
  ledger_ids="$(design_ledger_ids)"
  while IFS="$CELL" read -r id task blocks _; do
    [[ -z "$id$task" ]] && continue
    [[ "$id" =~ ^[a-z0-9]+(-[a-z0-9]+)*$ ]] || problem "사람 작업 id 는 영문 소문자 kebab-case: '$id'"
    grep -qxF -- "$id" <<<"$seen" && problem "사람 작업 id 가 두 번 있다: $id"
    seen="$seen"$'\n'"$id"
    grep -qxF -- "$id" <<<"$features" && problem "사람 작업 id '$id' 가 기능 id 와 같다 — 다른 id 를 쓴다"
    [[ -z "$task" ]] && problem "사람 작업 $id 에 내용이 없다"
    while IFS= read -r owner; do
      [[ "$owner" == "-" ]] && continue
      grep -qxF -- "$owner" <<<"$features" || grep -qxF -- "$owner" <<<"$ledger_ids" \
        || problem "사람 작업 $id 이 막는 기능 '$owner' 가 기능 분해에도 원장에도 없다"
    done < <(split_commas "$blocks")
  done < <(table_cells "$doc" "$HUMAN_SECTION")
  return 0
}

# 1차 요구 문서가 있어야 한다. 파생 문서만으로 설계하면 원본 요구를 빠뜨린다.
check_requirement_sources() {
  local doc="$1" source edition kind scope primary=0 count=0
  while IFS="$CELL" read -r source edition kind scope; do
    [[ -z "$source$edition$kind" ]] && continue
    count=$((count + 1))
    case "$kind" in
      1차) primary=$((primary + 1)) ;;
      파생) ;;
      *) problem "요구 원천 '$source' 의 종류가 올바르지 않다: '$kind' (1차 · 파생)" ;;
    esac
    [[ -z "$edition" ]] && problem "요구 원천 '$source' 에 판·날짜가 없다"
  done < <(table_cells "$doc" "요구 원천")
  [[ "$count" -eq 0 ]] && { problem "요구 원천이 비어 있다 — 1차 요구 문서를 적는다"; return 0; }
  [[ "$primary" -eq 0 ]] && problem "1차 요구 문서가 없다 — 파생 문서만으로 설계하지 않는다"
  return 0
}

# 요구 추적표 → [{req, source, feature(칸 그대로), features[], components, verify}]. 열은 머리줄의 이름으로 찾는다 —
#   묶음 README 는 요구 ID · 출처 · 기능 셋이고(구성 요소 · 검증은 기능 파일에 있다), 예전 문서는 구성 요소 · 검증 열도 있다.
#   없는 열은 null. 기능 칸은 쉼표로 여럿(한 요구를 기능 여럿이 나눠 맡는다, 현장 보고 O1) 또는 "범위 밖".
trace_rows_json() {  # trace_rows_json <doc>
  table_rows "$1" "요구 추적" | jq -Rsc --arg header "$(table_header "$1" "요구 추적")" '
    ($header | split("\t")) as $h
    | (($h | index("기능")) // 3) as $fi | ($h | index("구성 요소")) as $ci | ($h | index("검증")) as $vi
    | split("\n") | map(select(length > 0) | split("\t")
        | {req: (.[0] // ""), source: (.[1] // ""), feature: (.[$fi] // ""),
           components: (if $ci == null then null else (.[$ci] // "") end),
           verify: (if $vi == null then null else (.[$vi] // "") end)}
        | .features = (.feature | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(. != ""))))'
}

# 요구 추적의 기능 칸에 적은 기능 id 를 한 줄에 하나씩
traced_features() { trace_rows_json "$1" | jq -r '.[].features[]'; }

# 요구 ID 마다 기능(또는 범위 밖)이 이어져야 한다. 구성 요소 · 검증 열이 있는 문서(예전 한 파일 문서)는 그 둘도 본다.
#   기능 칸은 기능 분해의 id 하나, 쉼표로 여럿, 또는 "범위 밖"(혼자). 구성 요소 칸도 쉼표로 여럿을 받는다.
check_requirement_trace() {
  local doc="$1" features components req feature component verify has_components has_verify owner part count=0 seen=""
  features="$(table_rows "$doc" "기능 분해" | cut -f1)"
  components="$(table_rows "$doc" "구성 요소" | cut -f1)"
  while IFS="$CELL" read -r req feature component verify has_components has_verify; do
    [[ -z "$req" ]] && continue
    count=$((count + 1))
    grep -qxF -- "$req" <<<"$seen" && problem "요구 추적에 같은 요구 ID 가 두 번 있다: $req (기능 여럿이 나눠 맡으면 기능 칸에 쉼표로 적는다)"
    seen="$seen"$'\n'"$req"
    if [[ "$feature" == "$OUT_OF_SCOPE" ]]; then continue; fi
    [[ -z "$feature" ]] && { problem "요구 $req 가 어느 기능에도 이어지지 않는다 (기능 id 또는 \"$OUT_OF_SCOPE\")"; continue; }
    while IFS= read -r owner; do
      [[ "$owner" == "$OUT_OF_SCOPE" ]] && { problem "요구 $req: \"$OUT_OF_SCOPE\" 은 기능 id 와 함께 적지 않는다 — 일부만 범위 밖이면 요구를 나눈다"; continue; }
      grep -qxF -- "$owner" <<<"$features" || problem "요구 $req 의 기능 '$owner' 가 기능 분해에 없다"
    done < <(split_commas "$feature")
    if [[ "$has_components" == true ]]; then
      while IFS= read -r part; do
        grep -qxF -- "$part" <<<"$components" || problem "요구 $req 의 구성 요소 '$part' 가 구성 요소 표에 없다"
      done < <(split_commas "$component"; [[ -n "$component" ]] || echo "")
    fi
    [[ "$has_verify" == true && -z "$verify" ]] && problem "요구 $req 의 검증 방법이 없다"
  done < <(trace_rows_json "$doc" | jq -r --arg c "$CELL" '.[] | [.req, .feature, (.components // ""), (.verify // ""),
                                                                    (.components != null | tostring), (.verify != null | tostring)] | join($c)')
  [[ "$count" -eq 0 ]] && problem "요구 추적이 비어 있다 — 1차 문서의 요구 ID 마다 한 줄"
  return 0
}

# 기능 하나가 너무 많은 요구를 맡거나, 요구 없이 생긴 기능은 경고만 한다 (막지는 않는다).
#   요구 하나를 기능 여럿이 나눠 맡으면 기능마다 하나로 센다.
check_feature_load() {
  local doc="$1" limit feature count traced
  limit="$(cfg '.design.maxRequirementsPerFeature')"
  traced="$(traced_features "$doc" | grep -vxF "$OUT_OF_SCOPE" || true)"
  while IFS=$'\t' read -r count feature; do
    [[ -n "$limit" && "$count" -gt "$limit" ]] && warning "기능 $feature 가 요구 ${count}개를 맡는다 (> $limit) — 나눠서 한 에이전트에 몰리지 않게 한다"
  done < <(awk 'NF' <<<"$traced" | sort | uniq -c | awk '{ printf "%s\t%s\n", $1, $2 }')
  while IFS= read -r feature; do
    [[ -z "$feature" ]] && continue
    grep -qxF -- "$feature" <<<"$traced" \
      || warning "기능 $feature 는 어느 요구에도 이어지지 않는다 — 기반 작업(테스트 환경 등)이 아니면 요구 추적에 적는다"
  done < <(table_rows "$doc" "기능 분해" | cut -f1)
  return 0
}

# ── 기본 동작 점검 ──────────────────────────────────────────────────
# 프리셋(design.baselineChecks)이 정한 항목마다 설계가 판단을 남긴다. 빠뜨림을 막는 질문이지 의무가 아니다.
#   표: | ID | 항목 | 판단 | 기능 | 방법·이유 |
#   반영            기능 = 맡을 기능 id(쉼표로), 방법·이유 = 어떻게 (원장에 들어가 구현자·검증자에게 간다)
#   해당 없음        방법·이유 = 왜 이 설계에 필요 없는가
#   사람 결정 필요   방법·이유 = 선택지. 다른 사람 결정과 함께 묻는다. 답을 받으면 반영 · 해당 없음으로 바꾼다
#   워크스페이스 프로젝트면 범위(루트 ∪ 문서의 워크스페이스, 문서가 없으면 전부)의 항목을 합친다. 같은 ID 는 처음 것만.
baseline_checks_json() {
  if ! has_workspaces; then load_config; jq -c '.design.baselineChecks // []' <<<"$RESOLVED_CONFIG"; return; fi
  local name
  while IFS= read -r name; do
    ( use_workspace "$name"; jq -c '.design.baselineChecks // []' <<<"$RESOLVED_CONFIG" )
  done < <(scope_config_names) | jq -sc 'add // [] | reduce .[] as $c ([]; if any(.[]; .id == $c.id) then . else . + [$c] end)'
}

has_baseline_checks() { [[ "$(baseline_checks_json | jq length)" -gt 0 ]]; }

baseline_row() {  # baseline_row <doc> <ID> → 그 항목의 표 행, 칸 구분 CELL (없으면 빈 출력)
  grep -m 1 "^$2$CELL" <<<"$(table_cells "$1" "$BASELINE_SECTION")" || true
}

check_baseline_item() {  # check_baseline_item <doc> <ID> <항목> <기능 분해 id 목록>
  local doc="$1" id="$2" title="$3" features="$4" row judgment owners how owner
  row="$(baseline_row "$doc" "$id")"
  [[ -z "$row" ]] && { problem "기본 동작 점검이 빠졌다: $id $title"; return 0; }
  IFS="$CELL" read -r _ _ judgment owners how <<<"$row"
  case "$judgment" in
    "$BASELINE_APPLIED")
      [[ -z "$owners" || "$owners" == "-" ]] && problem "기본 동작 $id 를 반영한다면 맡을 기능 id 를 적는다"
      [[ -z "$how" ]] && problem "기본 동작 $id 를 어떻게 반영하는지 적는다"
      for owner in $(tr ',' ' ' <<<"$owners"); do
        [[ "$owner" == "-" ]] && continue
        grep -qxF -- "$owner" <<<"$features" || problem "기본 동작 $id 의 기능 '$owner' 가 기능 분해에 없다"
      done ;;
    "$BASELINE_NOT_APPLICABLE")
      [[ -z "$how" ]] && problem "기본 동작 $id 를 해당 없음으로 둔 이유를 적는다" ;;
    "$DECISION_PENDING")
      unresolved "$id" "$title" "$how" ;;
    *)
      problem "기본 동작 $id 의 판단이 올바르지 않다: '$judgment' ($BASELINE_APPLIED · $BASELINE_NOT_APPLICABLE · $DECISION_PENDING)" ;;
  esac
  return 0
}

check_baseline() {
  local doc="$1" features id title
  has_baseline_checks || return 0
  has_section "$doc" "$BASELINE_SECTION" || { problem "절이 없다: ## $BASELINE_SECTION (이 프리셋에는 점검 항목이 있다 — harness design criteria)"; return 0; }
  features="$(table_rows "$doc" "기능 분해" | cut -f1)"
  while IFS=$'\t' read -r id title; do
    [[ -n "$id" ]] && check_baseline_item "$doc" "$id" "$title" "$features"
  done < <(baseline_checks_json | jq -r '.[] | "\(.id)\t\(.title)"')
  return 0
}

# 반영한 기본 동작을 기능별로: {"기능 id": [{id, title, how}]}  (import 가 원장에 붙인다)
baseline_by_feature_json() {  # baseline_by_feature_json <doc>
  table_rows "$1" "$BASELINE_SECTION" | jq -Rsc --arg applied "$BASELINE_APPLIED" '
    split("\n") | map(select(length > 0) | split("\t") | select(.[2] == $applied))
    | map(. as $r | ($r[3] | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(. != "" and . != "-")))[]
          | {feature: ., item: {id: $r[0], title: $r[1], how: ($r[4] // "")}})
    | group_by(.feature) | map({(.[0].feature): map(.item)}) | add // {}'
}

# 새 설계 문서의 점검 표에 넣을 빈 행 (판단은 쓰는 사람이 채운다)
baseline_template_rows() {
  baseline_checks_json | jq -r '.[] | "| \(.id) | \(.title) |  |  |  |"'
}

# 설계하는 사람이 읽을 항목과 질문
print_baseline_checks() {
  has_baseline_checks || return 0
  echo "# 기본 동작 점검 항목 (설계 문서의 '$BASELINE_SECTION' 표에 항목마다 판단을 남긴다)"
  echo
  baseline_checks_json | jq -r '.[] | "- \(.id) \(.title): \(.ask)"'
  echo
}

check_design_doc() {  # check_design_doc <doc> → DESIGN_PROBLEMS · DESIGN_UNRESOLVED · DESIGN_WARNINGS (예전 한 파일 문서)
  local doc="$1"
  DESIGN_PROBLEMS=()
  DESIGN_UNRESOLVED=()
  DESIGN_WARNINGS=()
  DESIGN_WHERE=""
  check_required_sections "$doc"
  check_requirement_sources "$doc"
  check_decisions "$doc"
  check_components_are_verifiable "$doc"
  check_feature_breakdown "$doc"
  check_human_tasks "$doc"
  check_requirement_trace "$doc"
  check_feature_load "$doc"
  check_baseline "$doc"
}

# ── 설계 묶음 ───────────────────────────────────────────────────────
# README.md 는 묶음이 함께 쓰는 것만, 기능마다 <기능 id>.md 가 그 기능의 상세 설계다. 구현자 · 검증자는 기능 파일만 읽으므로
#   기능 파일 하나로 만들 수 있어야 한다: 요구 원문과 인수 기준, 계약(인터페이스 · 데이터), 연산마다 규칙과 케이스,
#   흐름 · 오류, 검증 계획, 구현 순서. 공통 결정도 기능 파일에 다시 적고, 검사가 README 와 같은지 대조한다.

check_design_unit() {  # check_design_unit <문서> — 묶음 README 면 묶음 검사, 아니면 예전 한 파일 문서 검사
  if is_design_group_index "$1"; then check_design_group "$1"; else check_design_doc "$1"; fi
}

feature_design_path() { printf '%s/%s.md\n' "$(dirname "$1")" "$2"; }   # feature_design_path <README> <기능 id>

check_design_group() {  # check_design_group <README> → DESIGN_PROBLEMS · DESIGN_UNRESOLVED · DESIGN_WARNINGS
  local index="$1"
  DESIGN_PROBLEMS=()
  DESIGN_UNRESOLVED=()
  DESIGN_WARNINGS=()
  DESIGN_WHERE=""
  check_sections "$index" "$GROUP_SECTIONS" "$TEXT_SECTIONS"
  check_requirement_sources "$index"
  check_decisions "$index"
  check_feature_breakdown "$index"
  check_human_tasks "$index"
  check_requirement_trace "$index"
  check_feature_load "$index"
  check_baseline "$index"
  check_feature_files "$index"
}

# 기능 분해의 기능마다 파일이 있어야 하고, 기능 분해에 없는 기능 파일은 없어야 한다(지운 기능의 설계가 남지 않게)
check_feature_files() {  # check_feature_files <README>
  local index="$1" dir id file features
  dir="$(dirname "$index")"
  features="$(table_rows "$index" "기능 분해" | cut -f1 | awk 'NF')"
  while IFS= read -r id; do
    [[ -z "$id" ]] && continue
    file="$(feature_design_path "$index" "$id")"
    [[ -f "$file" ]] || { problem "기능 $id 의 설계 파일이 없다: $id.md (harness design new $(basename "$dir") --features 가 기능 분해로 만든다)"; continue; }
    DESIGN_WHERE="$id.md"
    check_feature_file "$index" "$id" "$file"
    DESIGN_WHERE=""
  done <<<"$features"
  for file in "$dir"/*.md; do
    [[ -f "$file" ]] || continue
    id="$(basename "$file" .md)"
    [[ "$id.md" == "$GROUP_INDEX" ]] && continue
    grep -qxF -- "$id" <<<"$features" || problem "기능 분해에 없는 기능 파일이다: $id.md — 기능 분해에 넣거나 파일을 지운다"
  done
  return 0
}

check_feature_file() {  # check_feature_file <README> <기능 id> <기능 파일>
  local index="$1" id="$2" doc="$3"
  check_sections "$doc" "$FEATURE_SECTIONS" "$FEATURE_TEXT_SECTIONS"
  check_maybe_none "$doc" "$FEATURE_MAYBE_NONE_SECTIONS"
  check_operations "$doc"
  check_feature_requirements "$index" "$id" "$doc"
  check_components_are_verifiable "$doc"
  check_feature_verification "$doc"
  check_shared_decisions "$index" "$doc"
  check_decisions "$doc" "$(table_rows "$index" "설계 결정" | cut -f1)"
  grep -q '<!--' "$doc" && warning "안내 주석(<!-- -->)이 남아 있다 — 구현자가 이 파일을 통째로 읽으니 채운 절의 주석은 지운다"
  return 0
}

# 해당 없을 수 있는 절(인터페이스 · 데이터 · 흐름 · 오류 · 화면)은 비워 두지 않고 "없음 — 이유" 를 적는다.
#   이유 없는 "없음" 은 검토자가 판단할 근거가 없다.
check_maybe_none() {  # check_maybe_none <doc> <절|절…>
  local doc="$1" section content
  local IFS='|'
  for section in $2; do
    has_section "$doc" "$section" || continue
    content="$(section_content "$doc" "$section")"
    if [[ -z "$content" ]]; then problem "절이 비어 있다: ## $section (해당 없으면 \"없음 — 이유\")"
    elif bare_none "$content"; then problem "## $section: \"없음\" 이면 왜 없는지 함께 적는다 (예: 없음 — 화면이 없는 서버 기능)"
    fi
  done
  return 0
}

bare_none() {  # bare_none <글> → 이유 없이 "없음" 뿐이면 0
  case "$(sed 's/^[[:space:]]*//; s/[[:space:]]*$//' <<<"$1")" in 없음|없음.|"없음 -"|"없음 —") return 0 ;; esac
  return 1
}

# 연산 명세: 연산마다 "### 이름" 소제목과 | 케이스 | 입력 | 기대 | 표 → "이름<TAB>케이스 수<TAB>기대가 빈 케이스 수<TAB>케이스 표가 있나"
#   케이스 표는 첫 칸 이름이 "케이스" 인 표다(규칙 표 등 다른 표는 세지 않는다). 기대 열은 이름으로 찾는다.
operation_cases() {  # operation_cases <doc>
  section_body "$1" "$OPERATIONS_SECTION" | awk '
    function same(a, b) { return index(a, b) == 1 && length(a) == length(b) }
    function cells(line, out,   n, i) {
      gsub(/\\\|/, "\001", line); sub(/^[[:space:]]*\|/, "", line); sub(/\|[[:space:]]*$/, "", line)
      n = split(line, out, "|")
      for (i = 1; i <= n; i++) gsub(/^[[:space:]]+|[[:space:]]+$/, "", out[i])
      return n
    }
    function flush() { if (name != "") printf "%s\t%d\t%d\t%d\n", name, cases, empty, has_table }
    /^### / { flush(); name = substr($0, 5); cases = 0; empty = 0; has_table = 0; row = 0; is_case = 0; next }
    /^[[:space:]]*\|/ {
      if (name == "") next
      row++
      if (row == 1) {
        n = cells($0, c); is_case = same(c[1], "케이스"); expect = 0
        for (i = 1; i <= n; i++) if (same(c[i], "기대")) expect = i
        if (is_case) has_table = 1
        next
      }
      if (row == 2 || !is_case) next
      cells($0, c); cases++
      if (expect == 0 || c[expect] == "") empty++
      next
    }
    { row = 0 }
    END { flush() }'
}

check_operations() {  # check_operations <기능 파일>
  local doc="$1" name cases empty has_table any=0 content
  has_section "$doc" "$OPERATIONS_SECTION" || return 0
  while IFS=$'\t' read -r name cases empty has_table; do
    [[ -z "$name" ]] && continue
    any=1
    [[ "$has_table" -eq 1 ]] || { problem "연산 '$name' 에 케이스 표(| 케이스 | 입력 | 기대 |)가 없다"; continue; }
    [[ "$cases" -lt "$MIN_CASES" ]] && problem "연산 '$name' 의 케이스가 ${cases}개다 — 정상 · 경계 · 오류를 넣어 ${MIN_CASES}개 이상"
    [[ "$empty" -gt 0 ]] && problem "연산 '$name' 에 기대가 빈 케이스가 ${empty}개 있다"
  done < <(operation_cases "$doc")
  [[ "$any" -eq 1 ]] && return 0
  # 소제목이 없으면 판단이 없는 기능이다 — "없음 — 이유" 만 받는다
  content="$(section_content "$doc" "$OPERATIONS_SECTION")"
  if [[ -z "$content" ]]; then problem "절이 비어 있다: ## $OPERATIONS_SECTION (판단 · 계산이 없는 기능이면 \"없음 — 이유\")"
  elif bare_none "$content"; then problem "## $OPERATIONS_SECTION: \"없음\" 이면 왜 없는지 함께 적는다"
  elif [[ "$content" != 없음* ]]; then problem "## $OPERATIONS_SECTION: 연산마다 \"### 연산 이름\" 소제목과 케이스 표를 둔다 (판단이 없는 기능이면 \"없음 — 이유\")"
  fi
  return 0
}

# 요구와 인수 기준 = README 요구 추적에서 이 기능에 이은 요구. 빠지거나 더 있으면 README 와 기능 파일이 어긋난 것이다.
check_feature_requirements() {  # check_feature_requirements <README> <기능 id> <기능 파일>
  local index="$1" id="$2" doc="$3" traced listed req content criterion _rest
  traced="$(trace_rows_json "$index" | jq -r --arg id "$id" '.[] | select(.features | index([$id])) | .req')"
  listed="$(table_rows "$doc" "$REQUIREMENTS_SECTION" | cut -f1 | awk 'NF')"
  while IFS= read -r req; do
    [[ -z "$req" ]] && continue
    grep -qxF -- "$req" <<<"$listed" || problem "요구 $req 가 README 요구 추적에서 이 기능에 이어졌는데 '$REQUIREMENTS_SECTION' 표에 없다"
  done <<<"$traced"
  while IFS="$CELL" read -r req content criterion _rest; do
    [[ -z "$req$content$criterion" ]] && continue
    grep -qxF -- "$req" <<<"$traced" || problem "요구 $req 는 README 요구 추적에서 이 기능에 이어지지 않았다 — README 를 고치거나 줄을 뺀다"
    [[ -z "$content" ]] && problem "요구 $req 의 내용이 비어 있다 — 요구 원문이나 요지를 적는다(구현자는 1차 문서를 다시 찾지 않는다)"
    [[ -z "$criterion" ]] && problem "요구 $req 의 인수 기준이 비어 있다 — 끝났음을 사용자 쪽에서 확인하는 문장"
  done < <(table_cells "$doc" "$REQUIREMENTS_SECTION")
  return 0
}

# 요구마다 인수 확인이 검증 계획에 있어야 한다(V-모델의 짝): 검증 계획의 요구 ID 칸에 그 요구가 나와야 한다
check_feature_verification() {  # check_feature_verification <기능 파일>
  local doc="$1" verified req
  verified="$(column_values "$doc" "검증 계획" "요구 ID" | tr ',' '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | awk 'NF')"
  while IFS= read -r req; do
    [[ -z "$req" ]] && continue
    grep -qxF -- "$req" <<<"$verified" || problem "요구 $req 의 인수 확인이 검증 계획에 없다 — 그 요구를 확인하는 줄의 요구 ID 칸에 적는다"
  done < <(table_rows "$doc" "$REQUIREMENTS_SECTION" | cut -f1 | awk 'NF')
  return 0
}

# 공통 결정을 기능 파일에 다시 적으면, 같은 ID 는 README 와 선택 · 상태가 같아야 한다 — 다르면 구현자가 옛 결정을 따른다
check_shared_decisions() {  # check_shared_decisions <README> <기능 파일>
  local index="$1" doc="$2" id _decision choice _basis status _rest row shared_choice shared_status
  while IFS="$CELL" read -r id _decision choice _basis status _rest; do
    [[ -z "$id" ]] && continue
    # 첫 행에서 exit 하지 않고 끝까지 읽는다 — 먼저 끝내면 앞 단계가 SIGPIPE 를 받아 pipefail 로 검사 전체가 죽는다
    #   (결정 표 47KB 에서 exit 141, 현장 보고 Z4 · 트러블슈팅 T11)
    row="$(table_cells "$index" "설계 결정" | awk -F"$CELL" -v id="$id" '!found && index($1, id) == 1 && length($1) == length(id) { print; found = 1 }')"
    [[ -z "$row" ]] && continue
    IFS="$CELL" read -r _ _ shared_choice _ shared_status _ <<<"$row"
    [[ "$choice" == "$shared_choice" && "$status" == "$shared_status" ]] \
      || problem "결정 $id 가 README 와 다르다 — 공통 결정은 같은 선택 · 상태로 적는다 (README: $shared_choice / $shared_status)"
  done < <(table_cells "$doc" "설계 결정")
  return 0
}

# import 가 기능에 붙일 사람 결정: README 의 것 + 기능 파일의 것 (같은 ID 는 README 쪽 하나)
feature_decisions_json() {  # feature_decisions_json <README> <기능 파일>
  jq -cn --argjson a "$(human_decisions_json "$1")" --argjson b "$(human_decisions_json "$2")" '
    def key: .question | split(" ")[0];
    reduce ($a + $b)[] as $d ([]; if any(.[]; key == ($d | key)) then . else . + [$d] end)'
}
