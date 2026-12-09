#!/usr/bin/env bash
#
# harness check — 결정론 게이트. git 훅·CI·에디터 훅이 같이 쓴다.
#   강한 stub 마커·하드코딩 시크릿 = 차단(exit 1).
#   약한 마커(임시·추후·일단)·파일 크기·public 메서드 수·하드코딩 값 = 경고.
#   금지된 import(rules.forbiddenImports) = 기본 경고, severity 가 block 이면 차단.
#   의미 위반(설계·footgun)은 review 가 본다.
#
#   harness check            기준(HEAD 또는 기준선) 대비 바뀐 파일 — 다른 명령과 같은 비교
#   harness check --staged   staged 파일 (pre-commit)
#   harness check --all      전체 소스: 추적 중 + untracked(ignore 제외) (pre-push·CI)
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
  [[ -n "$STUB_RE" ]] && grep -m 3 -nIE "$STUB_RE" "$1" 2>/dev/null
}

find_soft_markers() {
  [[ -n "$SOFT_MARKER_RE" ]] && grep -m 3 -nIE "$SOFT_MARKER_RE" "$1" 2>/dev/null
}

find_hardcoded_secrets() {
  [[ -z "$SECRET_RE" ]] && return 0
  local hits
  hits="$(grep -nIiE "$SECRET_RE" "$1" 2>/dev/null || true)"
  [[ -n "$hits" && -n "$SECRET_EXCLUDE_RE" ]] && hits="$(grep -viE "$SECRET_EXCLUDE_RE" <<<"$hits" || true)"
  [[ -z "$hits" ]] || head -3 <<<"$hits"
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
      report_block "import:$(jq -r .id <<<"$rule")" "$file" "$(jq -r .message <<<"$rule")"$'\n'"$hits"
    else
      printf '⚠️ [import:%s] %s — %s\n' "$(jq -r .id <<<"$rule")" "$file" "$(jq -r .message <<<"$rule")"
      sed 's/^/      /' <<<"$hits"
      warned=1
    fi
  done <<<"$FORBIDDEN_IMPORTS"
  return 0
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
  evidence="$(find_stub_markers "$file" || true)"
  [[ -n "$evidence" ]] && report_block "stub" "$file" "$evidence"
  evidence="$(find_soft_markers "$file" || true)"
  if [[ -n "$evidence" ]]; then
    printf '⚠️ [marker] %s — 미완성인지 설명인지 확인\n' "$file"
    sed 's/^/      /' <<<"$evidence"
    warned=1
  fi
  warn_hardcodes "$file"
  evidence="$(find_hardcoded_secrets "$file")"
  [[ -n "$evidence" ]] && report_block "secret" "$file" "하드코딩 의심 — 환경 변수로 옮긴다."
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

[[ "$checked" -eq 0 && "$others" -eq 0 ]] && { echo "⏭️  check: 검사할 소스 없음 (source.extensions)"; exit 0; }
[[ "$warned" -eq 1 && "${HARNESS_STRICT:-0}" == "1" ]] && blocked=1
[[ "$blocked" -eq 1 ]] && { echo "❌ check 실패 — 차단 항목을 고친다. 우회하지 않는다."; exit "$EXIT_GATE_FAILED"; }
[[ "$warned" -eq 1 ]] && echo "✅ check 통과 (경고 있음)" || echo "✅ check 통과 (${checked}개 파일$([[ "$others" -gt 0 ]] && echo " · 소스 밖 ${others}개는 everyFile 금지 규칙만"))"
