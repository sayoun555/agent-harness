#!/usr/bin/env bash
#
# harness design — 설계 단계.
#
#   설계는 묶음 폴더다: design.docsDir/이름/README.md(묶음이 함께 쓰는 것) + 기능마다 <기능 id>.md(그 기능의 상세 설계).
#   구현자 · 검증자는 자기 기능 파일만 읽는다. 아래의 "문서" 자리에는 묶음 폴더 · README · 기능 파일 무엇이든 준다(묶음 전체를 본다).
#   예전 한 파일 문서(design.docsDir/이름.md)도 그대로 받는다.
#
#   criteria                 이 프로젝트에 적용되는 설계 기준 (공통 + 스택 + 프로젝트)과 기본 동작 점검 항목
#   new 이름 [--workspaces a,b]  설계 묶음을 만든다 (design.docsDir/이름/README.md). 점검 표에 프리셋 항목을 미리 넣는다
#                            워크스페이스 프로젝트면 기능 분해에 워크스페이스 열을 더하고, 점검 항목은 루트와
#                            --workspaces 의 것(없으면 모든 워크스페이스의 것)을 넣는다
#   new 이름 --features       README 의 기능 분해에서 아직 없는 기능 파일(<기능 id>.md)을 양식으로 만든다.
#                            요구 추적에서 그 기능에 이은 요구 ID 를 "요구와 인수 기준" 표에 미리 넣는다
#   check 문서 [--json]       절·결정·검증 가능성·기능 분해 검사. 묶음이면 기능 파일마다 상세 설계(연산 케이스 · 요구와
#                            인수 확인의 짝 · README 와 같은 공통 결정)도 본다. 통과해야 기능 목록으로 넘어간다
#   check --all [--json]     설계 폴더(design.docsDir)의 문서 전부를 검사하고, 문서를 넘는 것도 본다:
#                            기능 id 가 문서 둘 이상에 있으면 문제(import 가 나중 문서의 것을 건너뛴다),
#                            같은 요구를 문서 둘 이상이 추적하면 경고(나눠 맡는 것일 수 있다)
#   review-context 문서       독립 검토자에게 줄 컨텍스트 (프로토콜 + 기준 + 문서)
#   features 문서 [--json]    기능 분해 표를 기능 원장 형식으로 (추가는 하지 않음)
#   trace 문서 [--json]       요구 추적표 요약 — 요구가 기능·범위 밖으로 얼마나 이어졌는지
#   trace --all [--json]     설계 폴더의 문서마다 요약, 그리고 문서 둘 이상이 추적하는 요구
#   import 문서               check 를 통과한 설계의 기능 분해를 원장에 추가한다. 이미 있는 id 는 건너뛴다
#                            묶음이면 기능마다 설계 문서(designDoc)가 그 기능 파일이다
#                            설계 결정 표의 "사람 결정: <답>" 은 (이유 열이 있으면 이유와 함께) 각 기능의 decisions 로
#                            (묶음이면 README 의 것 + 그 기능 파일의 것),
#                            기본 동작 점검에서 반영한 항목은 맡은 기능의 baseline 으로, 앞 기능 열은 dependsOn 으로,
#                            사람 작업 표는 원장의 사람 작업으로 옮긴다(막는 기능은 그 작업이 끝날 때까지 고르지 않는다 — harness human)
#
set -euo pipefail
source "$HARNESS_HOME/lib/common.sh"
source "$HARNESS_HOME/lib/cli.sh"
source "$HARNESS_HOME/lib/criteria.sh"
source "$HARNESS_HOME/lib/design.sh"
source "$HARNESS_HOME/lib/screens.sh"
require_commands jq
project_is_plugged_in || die "$EXIT_CONFIG" "이 프로젝트에 하네스가 없다 (harness init)"
cd "$PROJECT_ROOT"
load_config

# 문서 인자 → DOC (묶음의 README, 또는 예전 한 파일 문서). 묶음 폴더 · README · 묶음의 기능 파일을 모두 받는다.
require_doc() {
  local arg="${1:-}"
  [[ -n "$arg" ]] || die "$EXIT_USAGE" "설계 문서 경로가 필요하다 (설계 묶음 폴더 또는 문서)"
  arg="${arg%/}"
  if [[ -d "$arg" ]]; then
    is_design_group_index "$arg/$GROUP_INDEX" || die "$EXIT_USAGE" "설계 묶음이 아니다 — $arg/$GROUP_INDEX 가 \"$DESIGN_GROUP_MARK\" 로 시작하지 않는다"
    DOC="$arg/$GROUP_INDEX"
  elif [[ -f "$arg" ]]; then
    DOC="$arg"
    [[ "$(basename "$arg")" != "$GROUP_INDEX" ]] && is_design_group_index "$(dirname "$arg")/$GROUP_INDEX" && DOC="$(dirname "$arg")/$GROUP_INDEX"
  else
    die "$EXIT_USAGE" "설계 문서가 없다: $arg"
  fi
  return 0
}

relative_path() { local p="${1#"$PROJECT_ROOT"/}"; printf '%s\n' "${p#./}"; }

cmd_new() {
  local name="${1:-}" dir workspaces
  [[ "$name" =~ ^[a-z0-9]+(-[a-z0-9]+)*$ ]] || die "$EXIT_USAGE" "사용: design new 이름 [--workspaces a,b] | design new 이름 --features (이름은 영문 소문자 kebab-case)"
  shift
  dir="$(design_docs_dir)/$name"
  if has_flag --features "$@"; then new_feature_files "$dir"; return; fi
  workspaces="$(flag_value --workspaces "$@")"
  if [[ -n "$workspaces" ]]; then
    require_known_workspaces "$workspaces"
    set_criteria_scope "$ROOT_WORKSPACE" $(split_commas "$workspaces")
  fi
  [[ -e "$dir" ]] && die "$EXIT_USAGE" "이미 있다: $(relative_path "$dir")"
  [[ -e "$dir.md" ]] && die "$EXIT_USAGE" "같은 이름의 설계 문서가 이미 있다: $(relative_path "$dir.md")"
  mkdir -p "$dir"
  if has_workspaces; then
    sed "s/{이름}/$name/" "$GROUP_TEMPLATE" | fill_baseline_table | add_workspace_column > "$dir/$GROUP_INDEX"
  else
    sed "s/{이름}/$name/" "$GROUP_TEMPLATE" | fill_baseline_table > "$dir/$GROUP_INDEX"
  fi
  relative_path "$dir/$GROUP_INDEX"
}

# README 의 기능 분해에서 아직 파일이 없는 기능마다 기능 파일을 만든다(있는 파일은 건드리지 않는다).
#   설명 · Figma 링크와, 요구 추적에서 그 기능에 이은 요구 ID 를 미리 넣는다 — 내용 · 인수 기준은 설계하는 사람이 채운다.
new_feature_files() {  # new_feature_files <묶음 폴더>
  local dir="$1" index id desc screen security path rows made=0
  index="$dir/$GROUP_INDEX"
  is_design_group_index "$index" || die "$EXIT_USAGE" "설계 묶음이 없다: $(relative_path "$index") (먼저 design new $(basename "$dir"))"
  [[ -n "$(table_rows "$index" "기능 분해" | cut -f1 | awk 'NF')" ]] || die "$EXIT_USAGE" "README 의 기능 분해가 비어 있다 — 기능을 먼저 적는다"
  while IFS="$CELL" read -r id desc screen security; do
    [[ -z "$id" ]] && continue
    path="$(feature_design_path "$index" "$id")"
    [[ -e "$path" ]] && continue
    rows="$(temp_file)" || die "$EXIT_CONFIG" "임시 파일을 만들지 못했다 (TMPDIR=${TMPDIR:-})"
    trace_rows_json "$index" | jq -r --arg id "$id" '.[] | select(.features | index([$id])) | "| \(.req) |  |  |"' > "$rows"
    [[ "$screen" == "-" ]] && screen=""
    if is_claude_design_link "$screen"; then screen="화면(Claude Design): $screen — 사본: $(relative_path "$dir")/screens/$id/"
    elif [[ -n "$screen" ]]; then screen="화면(Figma): $screen"; fi
    jq -Rr --arg id "$id" --arg desc "$desc" --arg screen "$screen" --arg security "${security:+보안: $security — 구현 · 검증 지시문에 보안 기준(S…)과 보안 시험이 붙는다}" \
      'if . == "{화면}" then (if $screen == "" then empty else $screen end)
       elif . == "{보안}" then (if $security == "" then empty else $security end)
       else gsub("\\{id\\}"; $id) | gsub("\\{설명\\}"; $desc) end' "$FEATURE_TEMPLATE" \
      | fill_table_rows "$REQUIREMENTS_SECTION" "$rows" > "$path"
    rm -f "$rows"
    relative_path "$path"
    made=$((made + 1))
  done < <(feature_rows_json "$index" | jq -r --arg c "$CELL" '.[] | [.id, .description, .screen, .security] | join($c)')
  [[ "$made" -gt 0 ]] || echo "기능 분해의 기능마다 파일이 이미 있다"
}

# 기능 분해 표에 워크스페이스 열을 더한다 (양식 파일은 그대로 — 워크스페이스가 없는 프로젝트는 지금 양식 그대로 쓴다)
add_workspace_column() {
  awk -v want="## 기능 분해" -v col="$WORKSPACE_COLUMN" -v names="$(workspace_names_text | sed 's/,/ · /g')" '
    /^## / { inside = (index($0, want) == 1 && length($0) == length(want)); rows = 0 }
    inside && /^\|/ {
      rows++
      if (rows == 1) {
        print "<!-- " col ": 이 기능이 바꿀 폴더의 워크스페이스 이름(" names "). 여럿이면 쉼표로. 게이트가 그 폴더에서 빌드 · 포맷을 돌리고,"
        print "     그 워크스페이스의 기준이 대조표에 들어간다. 폴더 밖 파일(문서 등)만 바꾸면 - -->"
        print ""
        print $0 " " col " |"; next
      }
      if (rows == 2) { print $0 "---|"; next }
    }
    { print }'
}

# 양식의 점검 표 구분줄 뒤에 프리셋 항목 행을 넣는다 (항목이 없으면 그대로)
fill_baseline_table() {
  local rows_file
  rows_file="$(temp_file)" || die "$EXIT_CONFIG" "임시 파일을 만들지 못했다 (TMPDIR=${TMPDIR:-})"
  baseline_template_rows > "$rows_file"
  fill_table_rows "$BASELINE_SECTION" "$rows_file"
  rm -f "$rows_file"
}

# fill_table_rows <절> <행 파일> — 표준 입력의 그 절 첫 표 구분줄 뒤에 행 파일을 넣는다
fill_table_rows() {
  awk -v want="## $1" -v rows="$2" '
    /^## / { inside = (index($0, want) == 1 && length($0) == length(want)) }
    { print }
    inside && /^\|---/ { while ((getline line < rows) > 0) print line; inside = 0 }
  '
}

cmd_check() {
  local doc
  require_doc "${1:-}"; shift || true
  doc="$DOC"
  set_doc_criteria_scope "$doc"   # 기본 동작 점검은 루트 ∪ 문서의 워크스페이스 항목만 요구한다
  check_design_unit "$doc"
  local problems_json='[]' unresolved_json='[]' warnings_json='[]' ok=true
  [[ ${#DESIGN_PROBLEMS[@]} -gt 0 ]] && problems_json="$(printf '%s\n' "${DESIGN_PROBLEMS[@]}" | lines_to_json)"
  [[ ${#DESIGN_WARNINGS[@]} -gt 0 ]] && warnings_json="$(printf '%s\n' "${DESIGN_WARNINGS[@]}" | lines_to_json)"
  [[ ${#DESIGN_UNRESOLVED[@]} -gt 0 ]] && unresolved_json="$(printf '%s\n' "${DESIGN_UNRESOLVED[@]}" \
    | jq -Rsc 'split("\n") | map(select(length > 0) | split("\t") | {id: .[0], decision: .[1], options: .[2]})')"
  [[ ${#DESIGN_PROBLEMS[@]} -gt 0 || ${#DESIGN_UNRESOLVED[@]} -gt 0 ]] && ok=false

  if [[ "${1:-}" == "--json" ]]; then
    jq -cn --argjson ok "$ok" --argjson p "$problems_json" --argjson u "$unresolved_json" --argjson w "$warnings_json" \
      '{ok: $ok, problems: $p, unresolved: $u, warnings: $w}'
  else
    [[ "$ok" == true ]] && echo "✅ design check 통과 — 기능 목록으로 넘어갈 수 있다"
    [[ ${#DESIGN_PROBLEMS[@]} -gt 0 ]] && { echo "⛔ 문서 문제"; printf '   - %s\n' "${DESIGN_PROBLEMS[@]}"; }
    [[ ${#DESIGN_UNRESOLVED[@]} -gt 0 ]] && { echo "❓ 사람 결정 필요"; jq -r '.[] | "   - \(.id) \(.decision): \(.options)"' <<<"$unresolved_json"; }
    [[ ${#DESIGN_WARNINGS[@]} -gt 0 ]] && { echo "⚠️ 경고 (막지 않음)"; printf '   - %s\n' "${DESIGN_WARNINGS[@]}"; }
  fi
  [[ "$ok" == true ]]
}

# ── 설계 폴더 전체 ─────────────────────────────────────────────────
# 문서 하나씩 보는 검사는 문서 사이의 겹침을 못 본다. 문서가 여럿인 현장(현장 보고 J4)에서 스크립트로 따로 하던 것.
design_docs() {  # 설계 폴더의 문서 — 예전 한 파일 문서와 설계 묶음의 README (이름순, 한 줄에 하나)
  local dir index
  dir="$(design_docs_dir)"
  [[ -d "$dir" ]] || return 0
  {
    find "$dir" -maxdepth 1 -type f -name '*.md'
    find "$dir" -mindepth 2 -maxdepth 2 -type f -name "$GROUP_INDEX" | while IFS= read -r index; do
      is_design_group_index "$index" && printf '%s\n' "$index"
    done
  } | sort
}

load_design_docs() {  # → DOCS
  DOCS=()
  local doc
  while IFS= read -r doc; do [[ -n "$doc" ]] && DOCS+=("$doc"); done < <(design_docs)
  [[ ${#DOCS[@]} -gt 0 ]] || die "$EXIT_USAGE" "설계 폴더에 문서가 없다: $(design_docs_dir) (design.docsDir)"
  return 0
}

doc_name() { printf '%s\n' "${1#"$PROJECT_ROOT"/}"; }

# ids_in_many_docs <표> <문서...> → 그 표의 첫 칸(id)이 문서 둘 이상에 나오면 "id<TAB>문서, 문서"
#   한 문서 안의 중복은 문서마다의 검사가 본다.
ids_in_many_docs() {
  local table="$1" doc; shift
  for doc in "$@"; do
    table_rows "$doc" "$table" | cut -f1 | sort -u | awk -v d="$(doc_name "$doc")" 'length($0) > 0 { print $0 "\t" d }'
  done | jq -Rsr 'split("\n") | map(select(length > 0) | split("\t")) | group_by(.[0]) | map(select(length > 1))
                 | .[] | "\(.[0][0])\t\(map(.[1]) | join(", "))"'
}

cmd_check_all() {
  local doc name line id docs problems=() unresolved=() warnings=() ok=true
  load_design_docs
  for doc in "${DOCS[@]}"; do
    name="$(doc_name "$doc")"
    set_doc_criteria_scope "$doc"
    check_design_unit "$doc"
    for line in ${DESIGN_PROBLEMS[@]+"${DESIGN_PROBLEMS[@]}"}; do problems+=("$name: $line"); done
    for line in ${DESIGN_WARNINGS[@]+"${DESIGN_WARNINGS[@]}"}; do warnings+=("$name: $line"); done
    for line in ${DESIGN_UNRESOLVED[@]+"${DESIGN_UNRESOLVED[@]}"}; do unresolved+=("$name"$'\t'"$line"); done
  done
  while IFS=$'\t' read -r id docs; do
    [[ -n "$id" ]] && problems+=("기능 id '$id' 가 문서 여럿에 있다($docs) — import 는 먼저 넣은 문서의 것만 원장에 넣고 나머지는 건너뛴다")
  done < <(ids_in_many_docs "기능 분해" "${DOCS[@]}")
  while IFS=$'\t' read -r id docs; do
    [[ -n "$id" ]] && problems+=("사람 작업 id '$id' 가 문서 여럿에 있다($docs) — import 는 먼저 넣은 문서의 것만 원장에 넣는다")
  done < <(ids_in_many_docs "$HUMAN_SECTION" "${DOCS[@]}")
  while IFS=$'\t' read -r id docs; do
    [[ -n "$id" ]] && warnings+=("요구 $id 를 문서 여럿이 추적한다($docs) — 한 요구를 나눠 맡는 것이면 그대로 둔다")
  done < <(ids_in_many_docs "요구 추적" "${DOCS[@]}")
  [[ ${#problems[@]} -gt 0 || ${#unresolved[@]} -gt 0 ]] && ok=false

  if [[ "${1:-}" == "--json" ]]; then
    jq -cn --argjson ok "$ok" --argjson n "${#DOCS[@]}" \
      --argjson p "$(printf '%s\n' ${problems[@]+"${problems[@]}"} | lines_to_json)" \
      --argjson w "$(printf '%s\n' ${warnings[@]+"${warnings[@]}"} | lines_to_json)" \
      --argjson u "$(printf '%s\n' ${unresolved[@]+"${unresolved[@]}"} \
        | jq -Rsc 'split("\n") | map(select(length > 0) | split("\t") | {doc: .[0], id: .[1], decision: .[2], options: .[3]})')" \
      '{ok: $ok, docs: $n, problems: $p, unresolved: $u, warnings: $w}'
  else
    [[ "$ok" == true ]] && echo "✅ design check --all 통과 — 문서 ${#DOCS[@]}개"
    [[ ${#problems[@]} -gt 0 ]] && { echo "⛔ 문서 문제"; printf '   - %s\n' "${problems[@]}"; }
    [[ ${#unresolved[@]} -gt 0 ]] && { echo "❓ 사람 결정 필요"; printf '%s\n' "${unresolved[@]}" | awk -F'\t' '{ printf "   - %s %s %s: %s\n", $1, $2, $3, $4 }'; }
    [[ ${#warnings[@]} -gt 0 ]] && { echo "⚠️ 경고 (막지 않음)"; printf '   - %s\n' "${warnings[@]}"; }
  fi
  [[ "$ok" == true ]]
}

cmd_trace_all() {
  local doc id docs shared='[]' rows='[]'
  load_design_docs
  for doc in "${DOCS[@]}"; do
    rows="$(jq -c --arg d "$(doc_name "$doc")" --argjson s "$(cmd_trace "$doc" --json)" '. + [{doc: $d} + $s]' <<<"$rows")"
  done
  while IFS=$'\t' read -r id docs; do
    [[ -n "$id" ]] && shared="$(jq -c --arg r "$id" --arg d "$docs" '. + [{req: $r, docs: ($d | split(", "))}]' <<<"$shared")"
  done < <(ids_in_many_docs "요구 추적" "${DOCS[@]}")
  if [[ "${1:-}" == "--json" ]]; then jq -cn --argjson d "$rows" --argjson s "$shared" '{docs: $d, sharedRequirements: $s}'; return; fi
  jq -r '.[] | "\(.doc): 요구 \(.total)개 — 기능에 이어짐 \(.mapped) · 범위 밖 \(.outOfScope) · 이어지지 않음 \(.unmapped | length)"
    + (if (.unmapped | length) > 0 then "\n  이어지지 않은 요구: " + (.unmapped | join(", ")) else "" end)' <<<"$rows"
  jq -r '"합계: 문서 \(length)개 · 요구 \(map(.total) | add) · 기능에 이어짐 \(map(.mapped) | add) · 범위 밖 \(map(.outOfScope) | add) · 이어지지 않음 \(map(.unmapped | length) | add)"' <<<"$rows"
  jq -r 'if length > 0 then "문서 여럿이 추적하는 요구: " + (map("\(.req)(\(.docs | join(", ")))") | join(" · ")) else empty end' <<<"$shared"
}

# 요구 추적표 요약: 요구가 기능·범위 밖으로 얼마나 이어졌는지, 기능마다 요구 몇 개인지
cmd_trace() {
  local doc summary
  require_doc "${1:-}"; shift || true
  doc="$DOC"
  summary="$(trace_rows_json "$doc" | jq -c --arg out "$OUT_OF_SCOPE" '
    {total: length,
       mapped: (map(select(.feature != "" and .feature != $out)) | length),
       outOfScope: (map(select(.feature == $out)) | length),
       unmapped: (map(select(.feature == "")) | map(.req)),
       perFeature: ([.[] | select(.feature != $out) | .features[]] | group_by(.) | map({(.[0]): length}) | add // {}),
       perSource: (group_by(.source) | map({(.[0].source): length}) | add // {})}')"
  if [[ "${1:-}" == "--json" ]]; then echo "$summary"; return; fi
  jq -r '"요구 \(.total)개 — 기능에 이어짐 \(.mapped) · 범위 밖 \(.outOfScope) · 이어지지 않음 \(.unmapped | length)"
    + (if (.unmapped | length) > 0 then "\n  이어지지 않은 요구: " + (.unmapped | join(", ")) else "" end)
    + "\n기능별 요구 수:" + ([.perFeature | to_entries[] | "\n  \(.key): \(.value)"] | join(""))
    + "\n출처별 요구 수:" + ([.perSource | to_entries[] | "\n  \(.key): \(.value)"] | join(""))' <<<"$summary"
}

cmd_review_context() {
  local doc id
  require_doc "${1:-}"
  doc="$DOC"
  set_doc_criteria_scope "$doc"
  cat "$HARNESS_HOME/design/review-protocol.md"
  echo
  echo "# 적용되는 설계 기준"
  print_design_criteria
  print_baseline_checks
  print_design_references
  if ! is_design_group_index "$doc"; then
    echo "# 검토할 설계 문서: $doc"
    echo
    cat "$doc"
    return
  fi
  echo "# 검토할 설계 묶음: $(dirname "$doc")"
  echo
  cat "$doc"
  while IFS= read -r id; do
    [[ -z "$id" ]] && continue
    echo
    echo "# 기능 설계: $(feature_design_path "$doc" "$id")"
    echo
    cat "$(feature_design_path "$doc" "$id")" 2>/dev/null || echo "(파일 없음)"
  done < <(table_rows "$doc" "기능 분해" | cut -f1)
}

# 기능마다의 설계 문서: 묶음이면 그 기능 파일, 예전 문서면 그 문서
design_doc_for() {  # design_doc_for <문서> <기능 id>
  if is_design_group_index "$1"; then relative_path "$(feature_design_path "$1" "$2")"; else printf '%s\n' "$1"; fi
}

cmd_features() {
  local doc rows
  require_doc "${1:-}"; shift || true
  doc="$DOC"
  rows="$(feature_rows_json "$doc" | jq -c --arg doc "$doc" --arg root "$ROOT_WORKSPACE" \
          --arg group_dir "$(is_design_group_index "$doc" && relative_path "$(dirname "$doc")")" '
    map({id, description, acceptance, designDoc: (if $group_dir == "" then $doc else "\($group_dir)/\(.id).md" end)}
        + (if .screen == "" or .screen == "-" then {}
           elif (.screen | test("^https://claude\\.ai/(code/)?artifact/[^\\s?#/]+/?$")) then {claudeDesign: .screen}
           else {figma: .screen} end)
        + (if (.dependsOn | length) > 0 then {dependsOn} else {} end)
        + (if .security != "" then {security} else {} end)
        + ((.workspaces | map(select(. != $root))) as $w | if ($w | length) > 0 then {workspaces: $w} else {} end))')"
  if [[ "${1:-}" == "--json" ]]; then printf '%s\n' "$rows"; else jq -r '.[] | "\(.id)\t\(.description)\t\(.acceptance)"' <<<"$rows"; fi
}

# 화면 칸의 링크가 어느 화면 기준인가 — Claude Design 이면 사본 폴더는 기능 설계 파일 옆 screens/<id> (feature add 의 기본)
screen_flag() { if is_claude_design_link "$1"; then echo --claude-design; else echo --figma; fi; }   # screen_flag <링크>

cmd_import() {
  local doc
  require_doc "${1:-}"
  doc="$DOC"
  if ! cmd_check "$doc" >/dev/null; then
    cmd_check "$doc" || true
    die "$EXIT_GATE_FAILED" "설계 검사를 통과하지 못해 원장에 넣지 않았다. 위 문제와 사람 결정을 먼저 해결한다."
  fi
  local ledger added=0 skipped=0 id desc acceptance screen deps workspaces security decisions baseline feature_doc group=false
  ledger="$(project_path "$(cfg '.state.featuresFile')")"
  is_design_group_index "$doc" && group=true
  decisions="$(human_decisions_json "$doc")"   # 사람이 내린 결정은 기능마다 붙어 구현 지시문에 들어간다
  baseline="$(baseline_by_feature_json "$doc")" # 반영한 기본 동작은 맡은 기능에만 붙는다
  # 워크스페이스 열이 있으면 기능마다 원장의 workspaces 로, 앞 기능 열이 있으면 dependsOn 으로 (표의 위에서부터 넣는다)
  while IFS="$CELL" read -r id desc acceptance screen deps workspaces security; do
    [[ -z "$id" ]] && continue
    [[ "$screen" == "-" ]] && screen=""
    if [[ -f "$ledger" ]] && jq -e --arg id "$id" '.features[] | select(.id == $id)' "$ledger" >/dev/null; then
      skipped=$((skipped + 1)); continue
    fi
    feature_doc="$(design_doc_for "$doc" "$id")"
    # 묶음이면 README 의 사람 결정 + 그 기능 파일의 사람 결정 (구현자는 기능 파일만 읽는다)
    [[ "$group" == true ]] && decisions="$(feature_decisions_json "$doc" "$(feature_design_path "$doc" "$id")")"
    bash "$HARNESS_HOME/commands/feature.sh" add --id "$id" --desc "$desc" --acceptance "$acceptance" \
      --design "$feature_doc" --decisions-json "$decisions" ${screen:+"$(screen_flag "$screen")" "$screen"} ${workspaces:+--workspaces "$workspaces"} \
      ${deps:+--depends-on "$deps"} ${security:+--security "$security" --security-by 설계} --baseline-json "$(jq -c --arg id "$id" '.[$id] // []' <<<"$baseline")" >/dev/null
    added=$((added + 1))
  done < <(feature_rows_json "$doc" | jq -r --arg c "$CELL" --arg root "$ROOT_WORKSPACE" \
             '.[] | [.id, .description, .acceptance, .screen, (.dependsOn | join(",")), (.workspaces | map(select(. != $root)) | join(",")), .security] | join($c)')
  import_human_tasks "$doc" "$ledger"
  echo "➕ 설계 $(relative_path "$doc") → 기능 ${added}개 추가 (이미 있어 건너뜀 ${skipped}개)${HUMAN_ADDED:+ · 사람 작업 ${HUMAN_ADDED}개}"
}

# 사람 작업 표를 원장의 사람 작업으로 (이미 있는 id 는 건너뛴다). 막는 기능은 그 작업이 끝날 때까지 루프가 고르지 않는다.
HUMAN_ADDED=""
import_human_tasks() {  # import_human_tasks <doc> <원장>
  local doc="$1" ledger="$2" id task blocks count=0
  has_section "$doc" "$HUMAN_SECTION" || return 0
  while IFS="$CELL" read -r id task blocks _; do
    [[ -z "$id" ]] && continue
    jq -e --arg id "$id" 'any((.humanTasks // [])[]; .id == $id)' "$ledger" >/dev/null && continue
    blocks="$(split_commas "$blocks" | grep -vxF -- - | paste -sd, - || true)"
    bash "$HARNESS_HOME/commands/human.sh" add "$id" --task "$task" ${blocks:+--blocks "$blocks"} --design "$doc" >/dev/null
    count=$((count + 1))
  done < <(table_cells "$doc" "$HUMAN_SECTION")
  [[ "$count" -gt 0 ]] && HUMAN_ADDED="$count"
  return 0
}

case "${1:-}" in
  criteria)       print_design_criteria; print_baseline_checks; print_design_references ;;   # 워크스페이스 프로젝트면 루트 ∪ 모든 워크스페이스
  new)            shift; cmd_new "$@" ;;
  check)          shift; if [[ "${1:-}" == "--all" ]]; then shift; cmd_check_all "$@"; else cmd_check "$@"; fi ;;
  review-context) shift; cmd_review_context "$@" ;;
  features)       shift; cmd_features "$@" ;;
  import)         shift; cmd_import "$@" ;;
  trace)          shift; if [[ "${1:-}" == "--all" ]]; then shift; cmd_trace_all "$@"; else cmd_trace "$@"; fi ;;
  *)              die "$EXIT_USAGE" "사용: harness design <criteria|new|check|trace|review-context|features|import>" ;;
esac
