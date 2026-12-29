#!/usr/bin/env bash
#
# common.sh — 모든 harness 명령이 공유하는 경로·설정·출력 헬퍼.
#   이 파일은 source 전용이다. 직접 실행하지 않는다.
#   bash 3.2(macOS 기본) 호환: 연관 배열·mapfile·${var,,} 를 쓰지 않는다.
#

readonly EXIT_OK=0
readonly EXIT_GATE_FAILED=1
readonly EXIT_USAGE=2
readonly EXIT_CONFIG=3
readonly EXIT_LOCK_TIMEOUT=75   # 빌드 잠금을 못 잡아 명령이 돌지 않았다 — 시험 실패와 다르다(sysexits EX_TEMPFAIL)

HARNESS_HOME="${HARNESS_HOME:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
readonly HARNESS_HOME
export HARNESS_HOME

source "$HARNESS_HOME/lib/platform.sh"

# ── 출력 ───────────────────────────────────────────────────────────
# 사람이 읽는 메시지는 stderr, 기계가 읽는 결과(JSON)는 stdout.
info() { printf '%s\n' "$*" >&2; }

# --json 으로 부른 명령은 멈출 때도 stdout 에 결과 한 줄을 낸다. 루프는 stdout 의 JSON 만 읽기 때문에,
# 없으면 "응답 없음" 과 "명령이 거부함" 을 가르지 못한다.
#   source 한 명령 스크립트의 인자를 여기서 본다(인자 없이 source 하면 호출한 스크립트의 인자가 보인다).
#   export 하지 않는다 — 그 명령이 안에서 부르는 다른 명령에는 번지지 않는다.
JSON_ERRORS=0
for arg in "$@"; do [[ "$arg" == "--json" ]] && JSON_ERRORS=1; done
unset arg

die() {  # die <exit-code> <message>
  local code="$1"; shift
  printf 'harness: %s\n' "$*" >&2
  if [[ "$JSON_ERRORS" -eq 1 ]]; then
    jq -cn --arg reason "$*" --argjson code "$code" '{result: "error", exitCode: $code, reason: $reason}' 2>/dev/null \
      || printf '{"result":"error","exitCode":%s,"reason":"jq 없음"}\n' "$code"
  fi
  exit "$code"
}

require_commands() {
  local cmd
  for cmd in "$@"; do
    command -v "$cmd" >/dev/null 2>&1 || die "$EXIT_CONFIG" "필요한 명령이 없다: $cmd"
  done
}

# ── 프로젝트 위치 ───────────────────────────────────────────────────
# 프로젝트 = git 최상위. Claude 훅에서는 CLAUDE_PROJECT_DIR 를 우선한다.
resolve_project_root() {
  local start="${CLAUDE_PROJECT_DIR:-$PWD}"
  git -C "$start" rev-parse --show-toplevel 2>/dev/null || printf '%s\n' "$start"
}

PROJECT_ROOT="$(resolve_project_root)"
PROJECT_HARNESS_DIR="$PROJECT_ROOT/.harness"
PROJECT_CONFIG="$PROJECT_HARNESS_DIR/project.json"

# 이 프로젝트에 하네스가 끼워져 있나. 없으면 훅은 조용히 통과한다.
project_is_plugged_in() {
  [[ -f "$PROJECT_CONFIG" ]] && return 0
  # 추적 중(HARNESS_TRACE)이면 왜 못 찾았는지 남긴다 — Windows CI 의 nextjs 골든에서 check 만 하네스를 못 찾았다(T32)
  if [[ -n "${HARNESS_TRACE:-}" ]]; then
    { printf 'trace: 하네스를 못 찾음 — PWD=%s ROOT=%s\n' "$PWD" "$PROJECT_ROOT"
      command -v cygpath >/dev/null 2>&1 && printf 'trace: windows ROOT=%s PWD=%s\n' "$(cygpath -w "$PROJECT_ROOT")" "$(cygpath -w "$PWD")"
      ls -la "$PROJECT_ROOT" "$PROJECT_HARNESS_DIR" 2>&1 | sed 's/^/trace: /'; } >&2
  fi
  return 1
}

# ── 설정 해석 ───────────────────────────────────────────────────────
# 해석 순서(뒤가 앞을 덮는다): defaults → preset → 언어(preset 의 languages.<language>) → addons(배열은 이어 붙임) → project.json
#   객체는 깊게 병합, 배열은 통째로 교체(jq `*` 의미).
#   이것이 루트 설정이다. project.json 에 workspaces 가 있으면 폴더마다 해석한 설정이 더 있다(lib/workspaces.sh).
DEFAULTS_FILE="$HARNESS_HOME/presets/_defaults.json"
RESOLVED_CONFIG=""

preset_file_for() {
  local name="$1"
  [[ -z "$name" ]] && { printf '%s\n' "$HARNESS_HOME/presets/generic.json"; return; }
  printf '%s\n' "$HARNESS_HOME/presets/$name.json"
}

# 애드온: 스택(프리셋 하나)과 함께 쓰는 서비스 · 인프라(Supabase · Terraform …). 여러 개를 겹친다.
#   프리셋 위에 얹을 때 객체는 깊게 병합하고 배열은 이어 붙인다(이미 있는 항목은 빼고).
#   그래서 애드온은 프리셋의 점검 항목 · 위험 글롭 · footgun 을 지우지 않고 더한다.
#   project.json 은 지금처럼 맨 마지막에 덮는다(배열은 교체).
addon_file_for() { printf '%s\n' "$HARNESS_HOME/presets/addons/$1.json"; }

# 층을 쌓는 jq 정의. 루트 설정과 워크스페이스 설정(lib/workspaces.sh)이 같이 쓴다.
readonly JQ_STACK_LAYERS='
    def stack($base; $add):
      if ($base | type) == "object" and ($add | type) == "object" then
        reduce ($add | keys_unsorted[]) as $k ($base;
          .[$k] = (if has($k) then stack(.[$k]; $add[$k]) else $add[$k] end))
      elif ($base | type) == "array" and ($add | type) == "array" then
        $base + [$add[] | select(. as $item | any($base[]; . == $item) | not)]
      else $add end;'

# 언어 층: 한 스택을 두 언어로 쓰는 프리셋(spring 의 java · kotlin)은 언어마다 다른 값(확장자 · import 규칙 글롭 ·
#   메서드 세는 패턴)을 languages.<언어> 에 둔다. language 는 맨 위 층(project.json · 워크스페이스 overrides)까지 본 값이고,
#   그 층을 프리셋 바로 위에 얹는다 — 프로젝트 설정은 여전히 그 위를 덮는다. 언어를 바꿀 때 overrides 를 걷어 내지 않는다(현장 보고 K3).
readonly JQ_LANGUAGE_LAYER='
    def with_language($stack; $top):
      (($stack * $top).language // "") as $lang
      | (if $lang != "" and ((($stack.languages // {})[$lang]) | type) == "object"
         then $stack * $stack.languages[$lang] else $stack end) * $top;'

# language 가 프리셋이 아는 언어인지 (해석한 설정 하나를 받는다)
language_problem() {  # language_problem <설정 JSON> → 문제면 한 줄
  local problem lang
  problem="$(jq -r '(.language // "") as $l | ((.languages // {}) | keys | map(select(startswith("_") | not))) as $known
    | if $l == "" then empty
      elif ($known | length) == 0 then "language(\($l))를 고르는 프리셋이 아니다 — 지우거나 언어를 고르는 프리셋(spring)을 쓴다"
      elif ($known | index($l)) == null then "language 는 \($known | join(" · ")) 중 하나다: \($l)"
      else empty end' <<<"$1")"
  [[ -z "$problem" ]] && return 0
  lang="$(jq -r '.language' <<<"$1")"
  # 언어 이름의 프리셋이 있으면 그쪽을 가리킨다 (generic 에 language: python 을 둔 현장 보고 O3)
  [[ "$problem" == "language("* && "$lang" =~ ^[a-z][a-z0-9-]*$ && -f "$HARNESS_HOME/presets/$lang.json" ]] \
    && problem="$problem. $lang 는 프리셋이다 — \"preset\": \"$lang\" 로 쓴다"
  printf '%s\n' "$problem"
}

# 루트 설정. 워크스페이스 설정으로 바꿨다가 돌아올 때 쓴다(lib/workspaces.sh 의 use_root_config).
ROOT_RESOLVED_CONFIG=""

load_config() {
  [[ -n "$RESOLVED_CONFIG" ]] && return 0
  local preset_name preset_file addons=()
  preset_name="$(jq -r '.preset // empty' "$PROJECT_CONFIG" 2>/dev/null || true)"
  preset_file="$(preset_file_for "$preset_name")"
  [[ -f "$preset_file" ]] || die "$EXIT_CONFIG" "프리셋이 없다: $preset_name ($preset_file)"
  local name file
  while IFS= read -r name; do   # 없는 애드온이면 여기서(이 셸에서) 멈춘다
    [[ -z "$name" ]] && continue
    file="$(addon_file_for "$name")"
    [[ -f "$file" ]] || die "$EXIT_CONFIG" "애드온이 없다: $name ($file)"
    addons+=("$file")
  done < <(jq -r '(.addons // [])[]' "$PROJECT_CONFIG" 2>/dev/null || true)
  RESOLVED_CONFIG="$(jq -s "$JQ_STACK_LAYERS$JQ_LANGUAGE_LAYER"'
    with_language(reduce .[2:-1][] as $addon (.[0] * .[1]; stack(.; $addon)); .[-1] | del(.preset, .addons))' \
    "$DEFAULTS_FILE" "$preset_file" ${addons[@]+"${addons[@]}"} "$PROJECT_CONFIG")" \
    || die "$EXIT_CONFIG" "설정 병합 실패 — JSON 문법을 확인하라: $PROJECT_CONFIG"
  local problem
  problem="$(language_problem "$RESOLVED_CONFIG")"
  [[ -z "$problem" ]] || die "$EXIT_CONFIG" "$problem ($PROJECT_CONFIG)"
  ROOT_RESOLVED_CONFIG="$RESOLVED_CONFIG"
  # 워크스페이스 목록은 있을 때만 읽고 검사한다. 없는 프로젝트는 문자열 비교 하나로 지나간다.
  if [[ "$RESOLVED_CONFIG" == *'"workspaces"'* ]]; then load_workspaces; fi
  return 0
}

# cfg <jq-path>  → 문자열 값(없으면 빈 문자열)
cfg() { load_config; jq -r "$1 // empty" <<<"$RESOLVED_CONFIG"; }

# cfg_lines <jq-path-to-array> → 배열 원소를 한 줄에 하나씩
cfg_lines() { load_config; jq -r "($1 // [])[]" <<<"$RESOLVED_CONFIG"; }

# canonical_path <path> → 심볼릭 링크를 푼 물리 경로 (macOS 의 /var → /private/var 등)
#   디렉터리가 없으면 입력을 그대로 돌려준다.
canonical_path() {
  local path="$1" dir
  # Windows 프로그램(Claude Code 의 훅 입력 포함)은 C:\Users\… 로 넘긴다. dirname · cd 는 / 만 구분자로 본다.
  [[ "$WINDOWS_SHELL" -eq 1 ]] && path="${path//\\//}"
  dir="$(cd "$(dirname "$path")" 2>/dev/null && pwd -P)" || { printf '%s\n' "$path"; return; }
  printf '%s/%s\n' "$dir" "$(basename "$path")"
}

# project_path <relative> → 프로젝트 루트 기준 절대 경로
project_path() { printf '%s/%s\n' "$PROJECT_ROOT" "$1"; }

# ── 설계 묶음 ───────────────────────────────────────────────────────
# design new 가 만드는 폴더: README.md(묶음이 함께 쓰는 것) + 기능마다 <기능 id>.md(그 기능의 상세 설계).
#   README 의 첫 줄로 알아본다 — 설계 폴더에 다른 README 가 있어도 묶음으로 잘못 읽지 않게.
readonly DESIGN_GROUP_MARK="# 설계 묶음: "
is_design_group_index() { [[ -f "$1" ]] && [[ "$(head -1 "$1")" == "$DESIGN_GROUP_MARK"* ]]; }   # <경로>
is_feature_design_file() {  # <설계 문서 경로 — 프로젝트 기준 또는 절대> → 묶음의 기능 파일이면 0
  local path="$1"
  [[ -n "$path" && "$(basename "$path")" != README.md ]] || return 1
  [[ "$path" == /* ]] || path="$(project_path "$path")"
  is_design_group_index "$(dirname "$path")/README.md"
}

# loop run 이 띄운 headless claude 안인가(HARNESS_LOOP=1 — commands/loop.sh run_once). 훅 · 게이트가 루프 안에서만 하는 일을 가른다.
in_harness_loop() { [[ "${HARNESS_LOOP:-0}" == 1 ]]; }
loop_isolated() { [[ "$(cfg '.loop.headless.isolate')" == true ]]; }   # 루프를 사용자 범위 설정과 떼어 돌린다(commands/loop.sh)

# 루프 하위 에이전트의 역할별 모델(loop.models) 가운데 정한 값만. 없으면 null — 루프는 세션 모델을 쓴다.
#   사전 점검(feature preflight --json)이 돌려주고, loop run 은 워크플로우 인자로도 넘긴다. 사전 점검을 돌리는 첫 실행기는
#   그 결과를 받기 전이라 세션 모델(예: opus)로 돌았다 — 현장 실행 기록에서 실행기 13개 가운데 preflight 하나만 opus 였다
#   (docs/research/worker-session-cost.md).
models_json() {
  load_config
  jq -c '(.loop.models // {}) | {runner, implementer, reviewer} | with_entries(select((.value // "") != "")) | if . == {} then null else . end' <<<"$RESOLVED_CONFIG"
}

# Claude Code 의 사용자 설정 폴더(대화 기록 projects/ 가 여기 있다)와 전역 설정 파일(사용자 · local 범위 MCP 가 여기 있다).
#   CLAUDE_CONFIG_DIR 이 있으면 둘 다 그 아래다 — 실측: CLAUDE_CONFIG_DIR=<폴더> claude mcp add --scope local … 이 <폴더>/.claude.json 을 고쳤다.
claude_config_dir() { printf '%s\n' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}"; }
claude_global_config() {
  if [[ -n "${CLAUDE_CONFIG_DIR:-}" ]]; then printf '%s/.claude.json\n' "$CLAUDE_CONFIG_DIR"; else printf '%s/.claude.json\n' "$HOME"; fi
}

# section_body <doc> <제목> [prefix] → 주석(<!-- -->)을 뺀 "## 제목" 절 본문
#   제목 비교에 awk 의 == 를 쓰지 않는다. == 는 로케일 정렬 규칙을 따라서, 한글 정렬이
#   없는 로케일(CI 의 macOS 등)에서는 서로 다른 한글 제목이 모두 "같다" 로 나온다.
#   index·length 는 바이트로 비교한다. prefix 를 주면 제목이 그 글로 시작하기만 하면 된다
#   ("## 코드 단위 — 무엇을 왜" 처럼 제목 뒤에 덧붙이는 워크플로우 문서).
section_body() {
  awk -v want="## $2" -v prefix="${3:-}" '
    /^## / { inside = (index($0, want) == 1 && (prefix != "" || length($0) == length(want))); next }
    !inside { next }
    /<!--/ { in_comment = 1 }
    in_comment { if (/-->/) in_comment = 0; next }
    { print }
  ' "$1"
}

# ── 경로 매칭 ───────────────────────────────────────────────────────
# path_matches_any <path> <glob...> — [[ == ]] 의 * 는 / 도 매칭한다.
# ! 로 시작하는 글롭은 빼는 글롭이다(gitignore 처럼). 어디에 있든 맞으면 그 경로는 맞지 않은 것으로 본다 —
#   예: "*.env*" 와 "!*.example" 이면 .env.local 은 맞고 .env.local.example 은 맞지 않는다(현장 보고 M).
path_matches_any() {
  local path="$1" glob hit=1; shift
  for glob in "$@"; do
    # shellcheck disable=SC2053  # glob 매칭이 의도다
    if [[ "$glob" == '!'* ]]; then [[ "$path" == ${glob#!} ]] && return 1
    elif [[ "$path" == $glob ]]; then hit=0; fi
  done
  return "$hit"
}

# ── 운용 방식 ───────────────────────────────────────────────────────
# loop.autoCommit 이 false 면 하네스는 커밋·브랜치를 만들지 않는다(원장만 쓴다).
#   주의: jq 의 `false // empty` 는 비어 버리므로 cfg 로 읽지 않고 직접 비교한다.
auto_commit_enabled() {
  load_config
  ! jq -e '.loop.autoCommit == false' <<<"$RESOLVED_CONFIG" >/dev/null
}

# ── JSON 파일 원자적 갱신 ────────────────────────────────────────────
# json_update <file> <jq-filter> [jq args...] — 임시 파일에 쓰고 mv 한다.
# 임시 파일. 템플릿을 늘 $TMPDIR 아래로 준다 — macOS 의 mktemp 는 템플릿이 없으면 TMPDIR 을 보지 않고 시스템의 사용자 임시
#   폴더(/var/folders/…/T)에 만든다. Claude Code 샌드박스는 TMPDIR(/tmp/claude-<uid>)만 쓰게 열어 두어서, 템플릿 없는 mktemp 는
#   샌드박스 안에서 실패했다(docs/troubleshooting/T03-macos-mktemp-ignores-tmpdir.md). 실패하면 1 — 부르는 쪽이 확인한다.
temp_file() { mktemp "${TMPDIR:-/tmp}/harness.XXXXXX"; }

# 터미널 제어 문자(색 · 커서 이동 같은 CSI)를 걷어 낸다. 명령 실패 출력은 원장 · 구현자와 시험 주인의 프롬프트로 간다.
#   파이프로 받아도 COLORTERM 등을 보고 색을 내는 도구가 있다(Playwright — 탐침과 현장 f09 의 trace 에서 봄). 글자만 늘고 읽기 어렵다.
#   LC_ALL=C: 바이트로 다뤄 한글 등 다른 글자는 그대로 지나가게 한다(UTF-8 로케일의 BSD sed 는 깨진 바이트에서 멈출 수 있다).
#   구분자는 # — 괄호 식 안의 / 를 GNU sed 와 BSD sed 가 다르게 읽지 않게 한다.
strip_terminal_codes() { LC_ALL=C sed $'s#\x1b\\[[0-9;?]*[ -/]*[@-~]##g'; }

json_update() {
  local file="$1" filter="$2"; shift 2
  local tmp
  tmp="$(mktemp "${file}.XXXXXX")"
  if jq "$@" "$filter" "$file" > "$tmp"; then
    mv "$tmp" "$file"
  else
    rm -f "$tmp"
    die "$EXIT_CONFIG" "JSON 갱신 실패: $file"
  fi
}

utc_now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# 폴더마다 스택이 다른 저장소(워크스페이스). 설정 해석(load_config)이 쓰므로 여기서 함께 읽는다.
source "$HARNESS_HOME/lib/workspaces.sh"
source "$HARNESS_HOME/lib/flowdocs.sh"
