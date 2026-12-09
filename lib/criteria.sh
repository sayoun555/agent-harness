#!/usr/bin/env bash
#
# criteria.sh — 기준 파일 찾기·읽기. source 전용.
#
#   설계 기준   design.criteria                                     (설계 단계)
#   검증 기준   review.commonCriteria → review.criteria → (보안 대상 기능이면) review.securityCriteria → .harness/criteria/*.md   (구현·검증)
#
# 이름만 적으면 하네스의 design/criteria/, 경로(/ 포함)면 프로젝트 파일.
# 프로젝트가 직접 쌓은 기준은 .harness/criteria/ 에 두면 설정 없이 자동으로 들어간다.
# 워크스페이스 프로젝트면 기준 범위(lib/workspaces.sh 의 CRITERIA_SCOPE)의 설정마다 모아 합친다(같은 이름은 한 번).
#

readonly PROJECT_CRITERIA_DIR_NAME="criteria"
readonly CRITERION_HEADING_RE='^## ([A-Z][0-9]+)\. (.*)$'

project_criteria_dir() { printf '%s\n' "$PROJECT_HARNESS_DIR/$PROJECT_CRITERIA_DIR_NAME"; }

criteria_file_for() {  # criteria_file_for <이름|경로>
  case "$1" in
    */*) project_path "$1" ;;
    *)   printf '%s/design/criteria/%s\n' "$HARNESS_HOME" "$1" ;;
  esac
}

# 설정에 적힌 이름들을 파일 경로로 (없는 파일은 경고하고 뺀다)
resolve_criteria_files() {  # resolve_criteria_files < 이름 목록
  local entry file
  while IFS= read -r entry; do
    [[ -z "$entry" ]] && continue
    file="$(criteria_file_for "$entry")"
    if [[ -f "$file" ]]; then printf '%s\n' "$file"; else info "⚠️ 기준 파일이 없다: $file"; fi
  done
}

design_criteria_files() { scoped_config_lines '.design.criteria' | resolve_criteria_files; }

project_criteria_files() {
  local dir
  dir="$(project_criteria_dir)"
  [[ -d "$dir" ]] && find "$dir" -maxdepth 1 -name '*.md' -type f | sort
  return 0
}

review_criteria_files() {
  scoped_config_lines '.review.commonCriteria' '.review.criteria' | resolve_criteria_files
  # 보안 기준은 보안 대상 기능에만 — 무관한 기능의 지시문 · 대조표는 그대로다(docs/design/security-criteria.md)
  if [[ "$CRITERIA_SECURITY" == yes && -n "$CRITERIA_SECURITY_ITEMS" ]]; then
    scoped_config_lines '.review.securityCriteria' | resolve_criteria_files | security_items_files
  elif [[ "$CRITERIA_SECURITY" != no ]]; then
    scoped_config_lines '.review.securityCriteria' | resolve_criteria_files
  fi
  project_criteria_files
}

# 고른 보안 항목만 담은 사본 — 머리(원칙)와 그 항목의 절만 남긴다. 쓰지 않는 항목의 기준 · 시험을 싣지 않는다.
#   .harness/runs/criteria/<파일>.<항목들>.md 에 쓴다(같은 항목이면 같은 내용 — 기준 버전 해시가 흔들리지 않는다)
security_items_files() {  # security_items_files < 보안 기준 파일 목록 → 사본 경로 목록
  local file out dir="$PROJECT_HARNESS_DIR/runs/criteria"
  mkdir -p "$dir"
  while IFS= read -r file; do
    [[ -n "$file" ]] || continue
    out="$dir/$(basename "$file" .md).${CRITERIA_SECURITY_ITEMS// /-}.md"
    awk -v keep=" $CRITERIA_SECURITY_ITEMS " '
      /^## [A-Z][0-9]+\. / { id = $2; sub(/\.$/, "", id); show = index(keep, " " id " ") > 0; started = 1 }
      !started || show' "$file" > "$out"
    grep -qE '^## [A-Z][0-9]+\. ' "$out" && printf '%s\n' "$out"
  done
  return 0
}

# 보안 기준 항목 ID (기능 범위와 상관없이 있는 것 모두) — 보안 칸의 항목 검사에 쓴다
security_criterion_ids() { ( CRITERIA_SCOPE=(); scoped_config_lines '.review.securityCriteria' | resolve_criteria_files | criterion_index | cut -f1 ); }

# 보안 표시 "S2, S4 — 이유" 의 모양. 항목을 앞에 적으면 그 항목만 붙는다(BASH_REMATCH[1] 항목들 · [4] 이유)
readonly SECURITY_MARK_PATTERN='^(S[0-9]+([[:space:]]*,[[:space:]]*S[0-9]+)*)[[:space:]]+(—|-)[[:space:]]+(.+)$'

# 보안 표시의 항목 가운데 이 프로젝트 보안 기준에 없는 것 (빈칸으로, 없으면 빈 출력). 항목을 적지 않은 표시는 늘 빈 출력.
#   feature add --security 와 design check 가 같은 함수를 쓴다 — check 가 보지 않아 통과한 설계가 import 도중에 멈췄다
#   (앞서 넣은 기능은 원장에 남았다 — 워크플로우 문서를 쓰며 찾음).
security_mark_unknown_items() {  # security_mark_unknown_items <보안 표시 글>
  [[ "$1" =~ $SECURITY_MARK_PATTERN ]] || return 0
  local known id unknown=()
  known="$(security_criterion_ids)"
  while IFS= read -r id; do grep -qxF "$id" <<<"$known" || unknown+=("$id"); done < <(split_commas "${BASH_REMATCH[1]}")
  [[ ${#unknown[@]} -eq 0 ]] || printf '%s\n' "${unknown[*]}"
}

security_known_items_text() { security_criterion_ids | paste -sd ' ' -; }   # 있는 보안 항목 (빈칸으로) — 오류 문구에

print_files() {  # print_files < 파일 목록 — 이어 붙여 출력
  local file
  while IFS= read -r file; do [[ -n "$file" ]] && { cat "$file"; echo; }; done
  return 0
}

# 기준 문장의 언어별 줄("- (Java) …" · "- (Kotlin) …" · "- (Python) …"). 언어 이름의 줄만 거른다(현장 보고 K3).
#   기준 범위의 설정이 모두 언어를 골랐으면 고른 언어의 줄만 남긴다. 하나라도 고르지 않았으면 범위의 프리셋이 아는
#   언어의 줄을 모두 남긴다(두 표현이 다 나온다). 다른 프리셋의 언어 줄은 뺀다(Spring 프로젝트에 Python 줄이 실리지 않게,
#   현장 보고 O3). 언어를 하나도 모르는 범위(generic 등)면 모두 남긴다.
criteria_language_filter() {
  local chosen scope_languages known allowed
  chosen="$(scoped_config_lines '[.language // "*"]' | sort -u | paste -sd' ' -)"
  scope_languages="$(scoped_config_lines '(.languages // {}) | keys | map(select(startswith("_") | not))' | sort -u | paste -sd' ' -)"
  if [[ -n "$chosen" && " $chosen " != *" * "* ]]; then allowed="$chosen"
  elif [[ -n "$scope_languages" ]]; then allowed="$scope_languages"
  else cat; return 0; fi
  known="$( { printf '%s\n' $scope_languages
              jq -r '(.languages // {}) | keys[] | select(startswith("_") | not)' "$HARNESS_HOME"/presets/*.json 2>/dev/null; } \
            | sort -u | paste -sd' ' -)"
  awk -v allowed=" $allowed " -v known=" $known " '
    match($0, /^[[:space:]]*- \([A-Za-z]+\) /) {
      tag = tolower(substr($0, index($0, "(") + 1, index($0, ")") - index($0, "(") - 1))
      if (index(known, " " tag " ") && !index(allowed, " " tag " ")) next
    }
    { print }'
}

print_design_criteria() { design_criteria_files | print_files | criteria_language_filter; }

# ── 디자인 참고 자료 (design.references) ────────────────────────────
# 화면의 색 · 레퍼런스를 정할 때 보는 파일. Figma · Claude Design 화면이 있으면 그것이 먼저다.
#   설계는 그중에서 고른 것을 UX·레퍼런스 절에 적고, 구현자 · 검증자는 그 값만 쓴다(새 색을 짓지 않는다).
design_reference_paths() {  # → 경로 한 줄씩 (~ 는 홈 폴더로 편다 — 에이전트의 파일 도구는 ~ 를 펴지 않는다)
  local path
  while IFS= read -r path; do
    [[ -z "$path" ]] && continue
    [[ "$path" == "~/"* ]] && path="$HOME/${path#\~/}"
    printf '%s\n' "$path"
  done < <(cfg_lines '.design.references')
  return 0
}

print_design_references() {  # 설계 단계: design criteria · review-context
  local paths
  paths="$(design_reference_paths)"
  [[ -n "$paths" ]] || return 0
  echo "# 디자인 참고 자료 (design.references)"
  echo
  sed 's/^/- /' <<<"$paths"
  echo
  echo "화면이 있는 설계면: Figma · Claude Design 화면이 있으면 그것이 먼저다. 이 자료에서 고른 것(팔레트 등)은 UX·레퍼런스 절에 이름과 고른 이유로 적는다 — Claude Design 으로 화면을 만들 때 브리프에 넣고, 화면이 없으면 구현자 · 검증자가 그 값만 쓴다."
  echo
}

design_reference_brief() {  # 구현 지시문
  local paths
  paths="$(design_reference_paths)"
  [[ -n "$paths" ]] || return 0
  printf '\n[디자인 참고 — 화면을 만들거나 바꿀 때] Figma · Claude Design 화면이 있으면 그것이 먼저다. 없으면 설계 문서 UX·레퍼런스 절이 고른 것(팔레트 등)을 아래 파일에서 찾아 그 값만 쓴다 — 색을 새로 짓지 않고, 값은 디자인 토큰으로 한 번 정의해 쓴다. 고른 것이 없으면 판단 요청으로 어느 것을 쓸지 묻는다.\n'
  sed 's/^/- /' <<<"$paths"
}
print_review_criteria() { review_criteria_files | print_files | criteria_language_filter; }

# 기준 ID 와 제목: "ID<TAB>제목" 한 줄씩 (검증 대조표의 항목)
criterion_index() {  # criterion_index < 파일 목록
  local file
  while IFS= read -r file; do
    [[ -n "$file" ]] && sed -nE "s/$CRITERION_HEADING_RE/\1	\2/p" "$file"
  done
  return 0
}

review_criterion_index() { review_criteria_files | criterion_index; }

# 검증 기준 ID → {title, project} (보고서의 기준 제안용 — project 면 새로 쌓지 않고 고치라고 한다)
criteria_catalog_json() {
  local project
  project="$(project_criteria_files | criterion_index | cut -f1 | lines_to_json)"
  review_criterion_index | jq -Rn --argjson project "$project" \
    '[inputs | split("\t") | {key: .[0], value: {title: .[1], project: (.[0] as $i | $project | any(.[]; . == $i))}}] | from_entries'
}

# ── 기준 버전 ───────────────────────────────────────────────────────
# 검증 기준 파일들의 내용 해시. 구현 시점과 검증 시점의 기준이 같은지 비교한다.
criteria_version() { review_criteria_files | while IFS= read -r f; do cat "$f"; done | "$SHA1_COMMAND" | cut -c1-12; }

criteria_ids_json() { review_criterion_index | cut -f1 | lines_to_json; }
