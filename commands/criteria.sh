#!/usr/bin/env bash
#
# harness criteria — 검증 기준(공통 · 스택 · 프로젝트).
#
#   list                      검증에 쓰는 기준 ID 와 제목, 어느 파일인지
#   show [ID...]              검증에 쓰는 기준 전체 (review --criteria 와 같다). ID 를 주면 그 항목만
#   add --title 제목 --rule 규칙 [--why 이유] [--when 적용 조건] [--check 확인 방법] [--file 이름.md] [--from 기준ID]
#       [--overrides ID,ID | --distinct]
#                             프로젝트 기준(.harness/criteria/)에 새 항목을 P<번호> 로 붙인다.
#                             반려가 반복된 항목을 여기 쌓으면 다음 구현·검증에 자동으로 들어간다.
#                             --from 은 반복된 반려 기준(trace report 의 제안)에서 왔다는 표시다. 보고서는 그 뒤에
#                             같은 기준 반려가 다시 반복될 때만 다시 제안한다.
#                             제목이 비슷한 기존 기준(공통 · 스택 · 프로젝트)이 있으면 붙이지 않고 보여 준다(번호를 쓰지 않는다).
#                             이 프로젝트에서 그 기준 대신 따를 것이면 --overrides ID(제목 · 본문에 우선 관계를 적는다),
#                             다른 규칙이면 --distinct 로 다시 낸다. --from 의 기준은 구체화하는 대상이라 비교에서 뺀다.
#   edit ID [--title …] [--rule …] [--why …] [--when …] [--check …] [--reason 바꾼 이유]
#                             프로젝트 기준(P…) 하나를 번호를 그대로 둔 채 고친다. 준 칸만 바뀐다.
#                             바꾼 이력(날짜 · 칸 · 이유)은 .harness/criteria/history.txt 에 남는다(프롬프트에는 들어가지 않는다).
#   remove ID [--why 이유]    프로젝트 기준(P…) 하나를 뺀다. 공통 · 스택 기준은 빼지 않는다(설정에서 파일을 뺀다).
#                             trace report 가 늘 해당 없음인 기준을 제안한다. 뺀 번호는 다시 쓰지 않는다
#                             (옛 반려 기록과 새 기준이 섞이지 않게) — .harness/criteria/removed.txt 에 번호 · 제목 · 이유를 남긴다.
#                             .md 가 아니라 구현 · 검증 프롬프트에는 들어가지 않는다.
#
set -euo pipefail
source "$HARNESS_HOME/lib/common.sh"
source "$HARNESS_HOME/lib/cli.sh"
source "$HARNESS_HOME/lib/criteria.sh"
source "$HARNESS_HOME/lib/trace.sh"
source "$HARNESS_HOME/lib/features.sh"
require_commands jq
project_is_plugged_in || die "$EXIT_CONFIG" "이 프로젝트에 하네스가 없다 (harness init)"
cd "$PROJECT_ROOT"

readonly PROJECT_CRITERION_PREFIX="P"
readonly DEFAULT_PROJECT_CRITERIA_FILE="project.md"
readonly REMOVED_CRITERIA_FILE_NAME="removed.txt"
readonly CRITERIA_HISTORY_FILE_NAME="history.txt"

removed_criteria_file() { printf '%s/%s\n' "$(project_criteria_dir)" "$REMOVED_CRITERIA_FILE_NAME"; }

cmd_list() {
  local file
  while IFS= read -r file; do
    [[ -z "$file" ]] && continue
    printf '%s\n' "${file#"$HARNESS_HOME"/}" | sed "s#^$PROJECT_ROOT/##"
    criterion_index <<<"$file" | awk -F'\t' '{ printf "  %-5s %s\n", $1, $2 }'
  done < <(review_criteria_files)
}

next_project_criterion_id() {
  local last
  last="$( { project_criteria_files | criterion_index | cut -f1
             [[ ! -f "$(removed_criteria_file)" ]] || cut -f1 "$(removed_criteria_file)"; } \
    | sed -n "s/^$PROJECT_CRITERION_PREFIX\([0-9][0-9]*\)$/\1/p" | sort -n | tail -1)"
  printf '%s%s\n' "$PROJECT_CRITERION_PREFIX" "$(( ${last:-0} + 1 ))"
}

ensure_project_criteria_file() {  # ensure_project_criteria_file <파일>
  [[ -f "$1" ]] && return 0
  mkdir -p "$(dirname "$1")"
  cat > "$1" <<'HEADER'
# 코드 기준 — 이 프로젝트

> 이 프로젝트에서 반려와 지적으로 쌓은 기준이다. 공통(Q)·스택 기준 다음에 읽는다.
> `harness criteria add` 로 붙인다. 검증 대조표에 자동으로 들어간다.
HEADER
}

# 제목이 비슷한 기존 기준: "ID<TAB>제목<TAB>겹치는 말" (겹침이 많은 순 셋까지). 한글은 두 글자 조각, 영문은 세 글자 이상 낱말로 맞춘다.
#   "~한다" 같은 어미 조각은 뺀다. 판정이 아니라 사람이 볼 후보다(현장 보고 K4: 겹치고 어긋나는 프로젝트 기준이 생겼다).
similar_criteria() {  # similar_criteria <제목> <뺄 ID>
  review_criterion_index | jq -Rnr --arg t "$1" --arg skip "${2:-}" '
    def grams: ascii_downcase | [scan("[0-9a-z]+|[가-힣]+")]
      | map(if test("^[0-9a-z]+$") then (if length >= 3 then [.] else [] end)
            else . as $w | [range(0; ($w | length) - 1) | $w[.:(. + 2)]] end) | add // [] | unique
      | map(select(IN("한다", "는다", "않는", "하지", "지않", "으로", "에서", "이다", "된다", "는지") | not));
    ($t | grams) as $new
    | [inputs | split("\t") | {id: .[0], title: .[1]} | select(.id != $skip)
       | . + {shared: ((.title | grams) as $g | [$new[] | select(. as $x | $g | index($x))])}
       | select((.shared | length) >= 2)]
    | sort_by(-(.shared | length)) | .[:3][] | "\(.id)\t\(.title)\t\(.shared | join(", "))"'
}

cmd_add() {
  local title rule why when check name from file id overrides similar
  title="$(flag_value --title "$@")"
  rule="$(flag_value --rule "$@")"
  why="$(flag_value --why "$@")"
  when="$(flag_value --when "$@")"
  check="$(flag_value --check "$@")"
  name="$(flag_value --file "$@")"
  from="$(flag_value --from "$@")"
  overrides="$(flag_value --overrides "$@")"
  [[ -n "$title" && -n "$rule" ]] || die "$EXIT_USAGE" "사용: criteria add --title 제목 --rule 규칙 [--why 이유] [--when 적용 조건] [--check 확인 방법] [--file 이름.md] [--from 기준ID] [--overrides ID,ID | --distinct]"
  [[ -z "$from" ]] || grep -qxF "$from" <<<"$(review_criterion_index | cut -f1)" \
    || die "$EXIT_USAGE" "--from 은 이 프로젝트의 검증 기준 ID 여야 한다: $from (harness criteria list)"
  [[ "${name:-$DEFAULT_PROJECT_CRITERIA_FILE}" =~ ^[a-z0-9-]+\.md$ ]] || die "$EXIT_USAGE" "--file 은 영문 소문자 kebab-case.md"
  local o
  while IFS= read -r o; do
    [[ -z "$o" ]] && continue
    grep -qxF "$o" <<<"$(review_criterion_index | cut -f1)" || die "$EXIT_USAGE" "--overrides 는 이 프로젝트의 검증 기준 ID 여야 한다: $o (harness criteria list)"
  done < <(split_commas "$overrides")
  if [[ -z "$overrides" ]] && ! has_flag --distinct "$@"; then
    similar="$(similar_criteria "$title" "$from")"
    if [[ -n "$similar" ]]; then
      echo "⚠️ 제목이 비슷한 기준이 있어 붙이지 않았다 (번호를 쓰지 않았다):" >&2
      awk -F'\t' '{ printf "   %s %s (겹치는 말: %s)\n", $1, $2, $3 }' <<<"$similar" >&2
      echo "   같은 규칙이면 쌓지 않는다. 이 프로젝트에서 그 기준 대신 따를 것이면 --overrides ID, 다른 규칙이면 --distinct 로 다시 낸다." >&2
      exit "$EXIT_USAGE"
    fi
  fi
  file="$(project_criteria_dir)/${name:-$DEFAULT_PROJECT_CRITERIA_FILE}"
  ensure_project_criteria_file "$file"
  id="$(next_project_criterion_id)"
  local heading="$title" precedence=""
  if [[ -n "$overrides" ]]; then
    heading="$title ($(split_commas "$overrides" | paste -sd'·' - | sed 's/·/ · /g') 보다 우선)"
    precedence="
- **우선:** 이 프로젝트에서는 $(split_commas "$overrides" | paste -sd'·' - | sed 's/·/ · /g') 대신 이 기준을 따른다. 둘이 어긋나면 이 기준으로 판정한다."
  fi
  cat >> "$file" <<ITEM

## $id. $heading

- **규칙:** $rule$precedence
- **이유:** ${why:-이 프로젝트에서 ${from:+$from }반려가 반복됐다.}
- **적용 조건:** ${when:-이 규칙이 다루는 코드를 새로 쓰거나 바꿀 때.}
- **확인 방법:** ${check:-검증자가 바뀐 코드에서 위반을 찾으면 파일:줄과 함께 지적한다.}
ITEM
  # 언제 붙였는지 남긴다 — 보고서가 그 뒤의 검증만 세서 반복 반려 · 늘 해당 없음을 판단한다
  trace_add criteria-add "$(jq -cn --arg id "$id" --arg from "$from" '{id: $id} + (if $from == "" then {} else {from: $from} end)')"
  echo "➕ 기준 추가: $id $title → ${file#"$PROJECT_ROOT"/}"
}

# 프로젝트 기준 항목이 든 파일 (없으면 멈춘다)
project_criterion_file() {  # project_criterion_file <ID>
  local f
  while IFS= read -r f; do grep -qE "^## $1\. " "$f" && { printf '%s\n' "$f"; return 0; }; done < <(project_criteria_files)
  die "$EXIT_USAGE" "프로젝트 기준에 없다: $1 (harness criteria list)"
}

# 기준을 느슨하게 할 수 있는 명령(edit · remove)은 진행 중인 기능이 있으면 거부한다 —
#   루프 안의 에이전트가 자기가 어긴 기준을 고치거나 빼서 통과하지 못하게, 루프 사이에 사람이 한다.
require_no_feature_in_flight() {
  local in_flight
  in_flight="$( [[ -f "$(features_file)" ]] && jq -r "$JQ_IN_FLIGHT"' [.features[] | select(in_flight) | .id] | join(", ")' "$(features_file)")"
  [[ -z "$in_flight" ]] || die "$EXIT_USAGE" "진행 중인 기능이 있다($in_flight) — 그 검증이 끝난 뒤(루프 사이) 한다"
}

cmd_edit() {
  local id="${1:-}" file reason changed=() pair name
  [[ "$id" =~ ^$PROJECT_CRITERION_PREFIX[0-9]+$ ]] \
    || die "$EXIT_USAGE" "사용: criteria edit P<번호> [--title …] [--rule …] [--why …] [--when …] [--check …] [--reason 이유] — 프로젝트 기준만 고친다"
  shift
  file="$(project_criterion_file "$id")"
  require_no_feature_in_flight
  export EDIT_ID="$id" EDIT_TITLE EDIT_RULE EDIT_WHY EDIT_WHEN EDIT_CHECK
  EDIT_TITLE="$(flag_value --title "$@")"; EDIT_RULE="$(flag_value --rule "$@")"; EDIT_WHY="$(flag_value --why "$@")"
  EDIT_WHEN="$(flag_value --when "$@")"; EDIT_CHECK="$(flag_value --check "$@")"
  reason="$(flag_value --reason "$@")"
  for pair in title:EDIT_TITLE rule:EDIT_RULE why:EDIT_WHY when:EDIT_WHEN check:EDIT_CHECK; do
    name="${pair#*:}"
    [[ -n "${!name}" ]] && changed+=("${pair%%:*}")
  done
  [[ ${#changed[@]} -gt 0 ]] || die "$EXIT_USAGE" "고칠 칸이 없다 (--title · --rule · --why · --when · --check)"
  # 그 항목 안에서 칸 줄을 바꾼다. 손으로 쓴 항목에 칸 줄이 없으면 항목 끝에 더한다. 값은 환경 변수로 넘긴다(awk -v 는 \ 를 해석한다).
  awk '
    function field(label, value) { return "- **" label ":** " value }
    function flush_missing() {
      if (ENVIRON["EDIT_RULE"] != "" && !seen_rule) print field("규칙", ENVIRON["EDIT_RULE"])
      if (ENVIRON["EDIT_WHY"] != "" && !seen_why) print field("이유", ENVIRON["EDIT_WHY"])
      if (ENVIRON["EDIT_WHEN"] != "" && !seen_when) print field("적용 조건", ENVIRON["EDIT_WHEN"])
      if (ENVIRON["EDIT_CHECK"] != "" && !seen_check) print field("확인 방법", ENVIRON["EDIT_CHECK"])
      inside = 0
    }
    /^#{1,2} / && inside { flush_missing() }
    $0 ~ ("^## " ENVIRON["EDIT_ID"] "\\. ") {
      inside = 1; seen_rule = seen_why = seen_when = seen_check = 0
      if (ENVIRON["EDIT_TITLE"] != "") { print "## " ENVIRON["EDIT_ID"] ". " ENVIRON["EDIT_TITLE"]; next }
    }
    inside && /^- \*\*규칙:\*\* /      { seen_rule = 1;  if (ENVIRON["EDIT_RULE"] != "")  { print field("규칙", ENVIRON["EDIT_RULE"]); next } }
    inside && /^- \*\*이유:\*\* /      { seen_why = 1;   if (ENVIRON["EDIT_WHY"] != "")   { print field("이유", ENVIRON["EDIT_WHY"]); next } }
    inside && /^- \*\*적용 조건:\*\* / { seen_when = 1;  if (ENVIRON["EDIT_WHEN"] != "")  { print field("적용 조건", ENVIRON["EDIT_WHEN"]); next } }
    inside && /^- \*\*확인 방법:\*\* / { seen_check = 1; if (ENVIRON["EDIT_CHECK"] != "") { print field("확인 방법", ENVIRON["EDIT_CHECK"]); next } }
    { print }
    END { if (inside) flush_missing() }' "$file" > "$file.tmp" && mv "$file.tmp" "$file"
  printf '%s\t%s\t%s\t%s\n' "$(utc_now)" "$id" "$(IFS=,; echo "${changed[*]}")" "${reason//$'\n'/ }" >> "$(project_criteria_dir)/$CRITERIA_HISTORY_FILE_NAME"
  trace_add criteria-edit "$(jq -cn --arg id "$id" --arg c "$(IFS=,; echo "${changed[*]}")" --arg r "$reason" '{id: $id, changed: $c} + (if $r == "" then {} else {reason: $r} end)')"
  echo "✏️ 기준 고침: $id ($(IFS=,; echo "${changed[*]}")) → ${file#"$PROJECT_ROOT"/}"
}

cmd_remove() {
  local id="${1:-}" why file title
  [[ "$id" =~ ^$PROJECT_CRITERION_PREFIX[0-9]+$ ]] || die "$EXIT_USAGE" "사용: criteria remove P<번호> [--why 이유] — 프로젝트 기준만 뺀다"
  shift
  why="$(flag_value --why "$@")"
  file="$(project_criterion_file "$id")"
  require_no_feature_in_flight
  title="$(sed -nE "s/^## $id\. (.*)$/\1/p" "$file")"
  # 항목 하나 = "## ID." 부터 다음 제목 전까지. 앞의 빈 줄도 같이 뺀다(붙일 때 넣은 것)
  awk -v id="$id" '
    /^#{1,2} / { if (skip) blanks = 1; skip = 0 }   # 뺀 항목 뒤의 제목 앞 빈 줄은 살린다
    $0 ~ ("^## " id "\\. ") { skip = 1; blanks = 0; next }
    skip { next }
    /^$/ { blanks++; next }
    { while (blanks > 0) { print ""; blanks-- } print }
    ' "$file" > "$file.tmp" && mv "$file.tmp" "$file"
  why="${why//$'\n'/ }"
  printf '%s\t%s\t%s\n' "$id" "$title" "${why//$'\t'/ }" >> "$(removed_criteria_file)"
  trace_add criteria-remove "$(jq -cn --arg id "$id" --arg why "$why" '{id: $id} + (if $why == "" then {} else {why: $why} end)')"
  echo "➖ 기준 뺌: $id $title → ${file#"$PROJECT_ROOT"/}"
}

# 기준 항목 하나 = "## <ID>. 제목" 부터 다음 제목 전까지
cmd_show() {
  [[ $# -eq 0 ]] && { print_review_criteria; return; }
  local id missing=()
  for id in "$@"; do
    [[ "$id" =~ ^[A-Z][0-9]+$ ]] || die "$EXIT_USAGE" "기준 ID 형식이 아니다: $id (예: B4)"
    grep -qxF "$id" <<<"$(review_criterion_index | cut -f1)" || missing+=("$id")
  done
  [[ ${#missing[@]} -eq 0 ]] || die "$EXIT_USAGE" "이 프로젝트의 검증 기준에 없다: ${missing[*]} (harness criteria list)"
  review_criteria_files | while IFS= read -r file; do [[ -n "$file" ]] && cat "$file"; done \
    | awk -v ids=" $* " '
        /^#{1,2} / { on = 0 }
        /^## [A-Z][0-9]+\. / { id = $2; sub(/\.$/, "", id); on = index(ids, " " id " ") > 0 }
        on'
}

case "${1:-}" in
  list) cmd_list ;;
  show) shift; cmd_show "$@" ;;
  add)  shift; cmd_add "$@" ;;
  edit) shift; cmd_edit "$@" ;;
  remove) shift; cmd_remove "$@" ;;
  *)    die "$EXIT_USAGE" "사용: harness criteria <list | show [ID...] | add --title 제목 --rule 규칙 … | edit P<번호> [--rule …] | remove P<번호> [--why 이유]>" ;;
esac
