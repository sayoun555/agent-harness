#!/usr/bin/env bash
#
# harness check — 결정론 게이트. git 훅·CI·에디터 훅이 같이 쓴다.
#   강한 stub 마커·하드코딩 시크릿 = 차단(exit 1).
#   약한 마커(임시·추후·일단)·파일 크기·public 메서드 수·하드코딩 값 = 경고.
#   금지된 import(rules.forbiddenImports) = 기본 경고, severity 가 block 이면 차단.
#   의미 위반(설계·footgun)은 review 가 본다.
#   차단은 새로 더한 줄에만 한다 — 기준에 이미 있던 줄 · 자리만 옮긴 줄은 막지 않고 수만 알린다(아래 "새로 더한 줄").
#
#   harness check            기준(HEAD 또는 기준선) 대비 바뀐 파일 — 다른 명령과 같은 비교
#   harness check --staged   staged 파일 (pre-commit)
#   harness check --all      전체 소스: 추적 중 + untracked(ignore 제외) (pre-push·CI) — 기준은 하네스를 끼운 커밋
#   harness check 파일...     지정 파일 (에디터 훅)
#   HARNESS_STRICT=1         경고도 차단
#   워크스페이스 프로젝트면 파일마다 그 파일의 워크스페이스 설정(규칙 · 패턴)으로 본다(lib/workspaces.sh).
#
set -euo pipefail
source "$HARNESS_HOME/lib/common.sh"
source "$HARNESS_HOME/lib/source.sh"
source "$HARNESS_HOME/lib/changes.sh"
require_commands git jq
project_is_plugged_in || { info "harness check: 이 프로젝트에 하네스가 없다 — 건너뜀"; exit 0; }
cd "$PROJECT_ROOT"
load_config

# 지금 설정의 규칙을 읽는다. 파일의 워크스페이스 설정으로 바뀔 때마다 다시 읽는다.
#   하드코딩 값 — 프리셋이 스택별 패턴을 준다. 경고만 한다(휴리스틱이라 오탐이 있다).
#   금지된 import (B2 의존성 방향) — 파일 글롭마다 금지 패턴. 기본 경고, severity=block 이면 차단.
load_check_rules() {
  STUB_RE="$(cfg '.rules.stubMarkerPattern')"
  SOFT_MARKER_RE="$(cfg '.rules.softMarkerPattern')"
  SECRET_RE="$(cfg '.rules.secretPattern')"
  SECRET_EXCLUDE_RE="$(cfg '.rules.secretExcludePattern')"
  MAX_FILE_LINES="$(cfg '.rules.maxFileLines')"
  MAX_PUBLIC_METHODS="$(cfg '.rules.maxPublicMethods')"
  PUBLIC_METHOD_PATTERN="$(cfg '.rules.publicMethodPattern')"
  HARDCODE_PATTERNS="$(load_config; jq -c '(.rules.hardcodePatterns // [])[]' <<<"$RESOLVED_CONFIG")"
  FORBIDDEN_IMPORTS="$(load_config; jq -c '(.rules.forbiddenImports // [])[]' <<<"$RESOLVED_CONFIG")"
}
load_check_rules

candidate_files() {
  case "${1:-}" in
    --all)    git ls-files -co --exclude-standard -- . "$HARNESS_PATHSPEC" ;;
    --staged) git diff --cached --name-only --no-renames --diff-filter=ACM ;;   # 옮긴 파일도 새 경로로 검사한다(R 은 ACM 에 들지 않는다)
    "")       changed_files ;;
    *)     printf '%s\n' "$@" ;;
  esac
}

# ── 개별 검사: 위반이면 메시지를 출력하고 0 을 반환 ──────────────────
find_stub_markers() {
  [[ -n "$STUB_RE" ]] && grep -nIE "$STUB_RE" "$1" 2>/dev/null
}

find_soft_markers() {
  [[ -n "$SOFT_MARKER_RE" ]] && grep -m 3 -nIE "$SOFT_MARKER_RE" "$1" 2>/dev/null
}

find_hardcoded_secrets() {
  [[ -z "$SECRET_RE" ]] && return 0
  local hits
  hits="$(grep -nIiE "$SECRET_RE" "$1" 2>/dev/null || true)"
  [[ -n "$hits" && -n "$SECRET_EXCLUDE_RE" ]] && hits="$(grep -viE "$SECRET_EXCLUDE_RE" <<<"$hits" || true)"
  [[ -z "$hits" ]] || printf '%s\n' "$hits"
}

line_count() { wc -l < "$1" | tr -d ' '; }

warn_hardcodes() {  # warn_hardcodes <file>
  local file="$1" rule id pattern message hits
  [[ -z "$HARDCODE_PATTERNS" ]] && return 0
  while IFS= read -r rule; do
    id="$(jq -r .id <<<"$rule")"
    pattern="$(jq -r .pattern <<<"$rule")"
    message="$(jq -r .message <<<"$rule")"
    hits="$(grep -m 3 -nIE -- "$pattern" "$file" 2>/dev/null || true)"
    [[ -z "$hits" ]] && continue
    printf '⚠️ [hardcode:%s] %s — %s\n' "$id" "$file" "$message"
    sed 's/^/      /' <<<"$hits"
    warned=1
  done <<<"$HARDCODE_PATTERNS"
  return 0
}

# public 메서드 수 (Q5) — 반환 타입이 있는 public 선언. 생성자와 타입 선언은 세지 않는다.
#   언어마다 선언 꼴이 다르면 rules.publicMethodPattern(ERE, 한 줄에 선언 하나)으로 준다 — 예: Kotlin 은 수식어 없는 fun 이 public 이다.
count_public_methods() {
  if [[ -n "$PUBLIC_METHOD_PATTERN" ]]; then
    { grep -E "$PUBLIC_METHOD_PATTERN" "$1" 2>/dev/null || true; } | wc -l | tr -d ' '
    return
  fi
  # BSD grep 과 GNU grep 에서 같게 동작하도록 단순한 ERE 만 쓴다(복잡한 대괄호 식은 구현마다 다르다).
  # "public <반환 타입> <소문자로 시작하는 이름>(" — 생성자(대문자 이름)와 필드(괄호 없음)는 맞지 않는다.
  { grep -E '^[[:space:]]*public[[:space:]]+[^=;(]*[[:space:]][a-z][A-Za-z0-9_]*[[:space:]]*[(]' "$1" 2>/dev/null \
    | grep -vE '(^|[[:space:]])(class|record|interface|enum)[[:space:]]' || true; } | wc -l | tr -d ' '
}

# 금지 규칙은 소스(source.extensions)에만 건다. 규칙에 everyFile: true 를 적으면 소스가 아닌 텍스트 파일(문서 · 설정)도
#   그 규칙으로 본다 — 흔적 문구 금지처럼 문서에도 걸어야 하는 규칙이 있다. 예전에는 files 가 "*" 여도 .md 가 규칙에 닿지
#   않았다(현장 보고 AA6). 모든 규칙을 문서에 걸지 않는 것은, 코드 의존성 규칙이 그 패턴을 예로 든 문서까지 막기 때문이다.
#   바이너리는 보지 않는다(grep -I).
check_forbidden_imports() {  # check_forbidden_imports <file> [every-file-only]
  local file="$1" rule glob pattern hits
  [[ -z "$FORBIDDEN_IMPORTS" ]] && return 0
  while IFS= read -r rule; do
    [[ -n "${2:-}" && "$(jq -r '.everyFile // false' <<<"$rule")" != true ]] && continue
    glob="$(jq -r .files <<<"$rule")"
    ws_path_matches_any "$file" "$glob" || continue
    pattern="$(jq -r .pattern <<<"$rule")"
    hits="$(grep -m 3 -nIE -- "$pattern" "$file" 2>/dev/null || true)"
    [[ -z "$hits" ]] && continue
    if [[ "$(jq -r '.severity // "warn"' <<<"$rule")" == "block" ]]; then
      keep_new_lines "$file" "$(grep -nIE -- "$pattern" "$file" 2>/dev/null || true)"
      [[ -z "$NEW_HITS" ]] || report_block "import:$(jq -r .id <<<"$rule")" "$file" "$(jq -r .message <<<"$rule")"$'\n'"$NEW_HITS"
    else
      printf '⚠️ [import:%s] %s — %s\n' "$(jq -r .id <<<"$rule")" "$file" "$(jq -r .message <<<"$rule")"
      sed 's/^/      /' <<<"$hits"
      warned=1
    fi
  done <<<"$FORBIDDEN_IMPORTS"
  return 0
}

# ── 새로 더한 줄 ─────────────────────────────────────────────────────
# 왜: 바뀐 파일을 통째로 보고 막으면, 하네스 없이 자란 저장소에서는 원래 있던 줄 때문에 무엇을 고쳐도 게이트를 지나가지 못한다.
#   큰 공개 저장소에서 라이브러리 파일의 43%(정상적인 NotImplementedError)가 손댈 수 없는 파일이 됐고, 루프가 만든 구현 13개가
#   모두 여기서 막혔다(docs/troubleshooting/T39). 게이트가 물을 것은 "이 변경이 미완성 · 비밀값을 더했나" 다.
# 기준: 게이트 · 훅 · --staged 는 다른 명령과 같은 기준 트리(HEAD 또는 기준선). --all 은 하네스를 끼운 커밋(.harness/project.json 이
#   처음 들어온 커밋)의 트리 — CI 에는 "이번 변경" 이 없다. 그 커밋을 알 수 없으면(커밋하지 않는 운용 · 얕은 복제) 예전처럼 모두 막는다.
#   얕은 복제에서는 맨 끝 커밋이 모든 파일을 처음 더한 것처럼 보여, 그대로 믿으면 아무것도 막지 않게 된다.
# 비교는 걸린 줄이 있을 때 한 번만 한다(대부분의 실행은 걸린 줄이 없다).
CHECK_MODE="${1:-}"
NEW_LINES=""; NEW_LINES_READY=0; NEW_HITS=""
OLD_HITS=0; OLD_FILES=""

attached_tree() {  # 하네스를 끼운 커밋의 트리. 알 수 없으면 빈 출력
  local commit
  has_head_commit && [[ "$(git rev-parse --is-shallow-repository 2>/dev/null)" == false ]] || return 0
  commit="$(git log --diff-filter=A --format=%H -- .harness/project.json 2>/dev/null | tail -n 1)"
  [[ -n "$commit" ]] && git rev-parse "$commit^{tree}"
  return 0
}

# 기준 → 지금의 차이에서 새로 더한 줄을 "경로<TAB>줄 번호" 로. 지운 줄과 글이 같은(앞뒤 공백 빼고) 더한 줄은 옮긴 것이라 뺀다 —
#   지운 수만큼만 뺀다. 파일을 나누거나 함수를 옮기는 변경이 원래 있던 줄로 막히지 않게.
load_new_lines() {
  local base
  NEW_LINES_READY=1
  if [[ "$CHECK_MODE" == "--all" ]]; then base="$(attached_tree)"; else base="$(base_tree)"; fi
  [[ -n "$base" ]] || base="$(empty_tree)"
  NEW_LINES="$(temp_file)"
  # 줄 수를 세어 읽는다 — 더한 줄의 글이 "++ b/…" 로 시작해도 파일 머리로 읽지 않는다
  git -c core.quotePath=false diff --no-renames --no-color --no-ext-diff --no-textconv --src-prefix=a/ --dst-prefix=b/ -U0 \
    "$base" "$(current_tree)" -- . "$HARNESS_PATHSPEC" | LC_ALL=C awk '
    function trim(s) { gsub(/^[ \t\r]+|[ \t\r]+$/, "", s); return s }
    minus > 0 && /^-/ { minus--; gone[trim(substr($0, 2))]++; next }
    plus > 0 && /^\+/ { plus--; n++; where[n] = path "\t" line; text[n] = trim(substr($0, 2)); line++; next }
    /^\+\+\+ / { path = substr($0, 7); sub(/\t$/, "", path); next }
    /^@@ / { split($2, a, ","); split($3, b, ","); minus = (a[2] == "" ? 1 : a[2]); plus = (b[2] == "" ? 1 : b[2]); line = substr(b[1], 2) + 0 }
    END { for (i = 1; i <= n; i++) if (gone[text[i]] > 0) gone[text[i]]--; else print where[i] }' > "$NEW_LINES"
}

# 걸린 줄("번호:글")에서 새로 더한 것만 NEW_HITS 로(세 줄까지). 원래 있던 것은 센다.
keep_new_lines() {  # keep_new_lines <파일> <걸린 줄들>
  local all
  NEW_HITS=""
  [[ -n "$2" ]] || return 0
  [[ "$NEW_LINES_READY" -eq 1 ]] || load_new_lines
  all="$(LC_ALL=C awk -v path="$1" 'NR == FNR { if (index($0, path "\t") == 1) new[substr($0, length(path) + 2)] = 1; next }
    { n = $0; sub(/:.*/, "", n); if (n in new) print }' "$NEW_LINES" - <<<"$2")"
  NEW_HITS="$(head -n 3 <<<"$all")"
  local old=$(( $(wc -l <<<"$2") - $([[ -n "$all" ]] && wc -l <<<"$all" || echo 0) ))
  [[ "$old" -eq 0 ]] || { OLD_HITS=$((OLD_HITS + old)); OLD_FILES="$OLD_FILES$1"$'\n'; }
}

# ── 실행 ────────────────────────────────────────────────────────────
blocked=0
warned=0
checked=0

report_block() {  # report_block <kind> <file> <evidence>
  printf '⛔ [%s] %s\n' "$1" "$2"
  [[ -n "$3" ]] && sed 's/^/      /' <<<"$3"
  blocked=1
}

check_file() {
  local file="$1" evidence lines
  keep_new_lines "$file" "$(find_stub_markers "$file" || true)"
  evidence="$NEW_HITS"
  [[ -n "$evidence" ]] && report_block "stub" "$file" "$evidence"
  evidence="$(find_soft_markers "$file" || true)"
  if [[ -n "$evidence" ]]; then
    printf '⚠️ [marker] %s — 미완성인지 설명인지 확인\n' "$file"
    sed 's/^/      /' <<<"$evidence"
    warned=1
  fi
  warn_hardcodes "$file"
  keep_new_lines "$file" "$(find_hardcoded_secrets "$file")"
  evidence="$(sed 's/:.*//' <<<"$NEW_HITS" | paste -sd, -)"   # 값은 찍지 않는다 — 출력이 원장 · 기록에 남는다
  [[ -n "$evidence" ]] && report_block "secret" "$file" "하드코딩 의심(${evidence}번째 줄) — 환경 변수로 옮긴다."
  check_forbidden_imports "$file"
  if [[ -n "$MAX_PUBLIC_METHODS" ]]; then
    local methods
    methods="$(count_public_methods "$file")"
    if [[ "$methods" -gt "$MAX_PUBLIC_METHODS" ]]; then
      printf '⚠️ [methods] %s (public 메서드 %s개 > %s) — 책임이 둘 이상인지 본다 (Q5)\n' "$file" "$methods" "$MAX_PUBLIC_METHODS"
      warned=1
    fi
  fi
  lines="$(line_count "$file")"
  if [[ -n "$MAX_FILE_LINES" && "$lines" -gt "$MAX_FILE_LINES" ]]; then
    printf '⚠️ [size] %s (%s줄 > %s) — 분리 고려\n' "$file" "$lines" "$MAX_FILE_LINES"
    warned=1
  fi
}

others=0
while IFS= read -r file; do
  [[ -z "$file" ]] && continue
  use_workspace_for_path "$file" && load_check_rules
  if is_checked_source "$file"; then
    checked=$((checked + 1))
    check_file "$file"
  elif [[ -f "$file" ]] && grep -q '"everyFile":true' <<<"$FORBIDDEN_IMPORTS"; then
    others=$((others + 1))   # 소스가 아닌 파일 — everyFile 금지 규칙만
    check_forbidden_imports "$file" every-file-only
  fi
done < <(candidate_files "$@")
use_root_config
[[ -z "$NEW_LINES" ]] || rm -f "$NEW_LINES"
if [[ "$OLD_HITS" -gt 0 ]]; then
  echo "ℹ️  원래 있던 차단 항목 ${OLD_HITS}줄(파일 $(sort -u <<<"$OLD_FILES" | awk 'NF' | wc -l | tr -d ' ')개)은 막지 않았다 — $([[ "$CHECK_MODE" == "--all" ]] && echo "하네스를 끼우기 전" || echo "이번 변경 전")부터 있던 줄이다"
fi

[[ "$checked" -eq 0 && "$others" -eq 0 ]] && { echo "⏭️  check: 검사할 소스 없음 (source.extensions)"; exit 0; }
[[ "$warned" -eq 1 && "${HARNESS_STRICT:-0}" == "1" ]] && blocked=1
[[ "$blocked" -eq 1 ]] && { echo "❌ check 실패 — 차단 항목을 고친다. 우회하지 않는다."; exit "$EXIT_GATE_FAILED"; }
[[ "$warned" -eq 1 ]] && echo "✅ check 통과 (경고 있음)" || echo "✅ check 통과 (${checked}개 파일$([[ "$others" -gt 0 ]] && echo " · 소스 밖 ${others}개는 everyFile 금지 규칙만"))"
