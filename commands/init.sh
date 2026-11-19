#!/usr/bin/env bash
#
# harness init — 이 프로젝트에 하네스를 끼운다. 여러 번 실행해도 안전하다(있는 파일은 건드리지 않음).
#
#   harness init [--preset 이름] [--addons a,b] [--local] [--no-commit] [--no-plugin] [--no-permissions] [--no-git-hooks] [--ci] [--ci-loop] [--codex]
#
#   --preset     스택 하나 (android · spring · nextjs · unreal · generic). 없으면 빌드 파일로 감지한다
#   --addons     함께 쓰는 서비스 · 인프라 (supabase · terraform). 없으면 저장소 파일로 감지한다. 빈 값이면 쓰지 않는다
#   --local      추적 대상 파일을 하나도 건드리지 않는다. 하네스는 이 머신의 이 클론에만 있다.
#                무시 목록은 .git/info/exclude, 플러그인은 .claude/settings.local.json, 설계 문서는 .harness/design/
#   --no-commit  하네스가 커밋·브랜치를 만들지 않는다 (loop.autoCommit: false)
#
#   만드는 것
#     .harness/project.json    프로젝트 설정 (프리셋 + 덮어쓸 값)          ← 커밋
#     .harness/features.json   기능 원장                                  ← 커밋
#     .harness/bin/harness     이 머신의 하네스를 가리키는 shim           ← gitignore
#     .claude/settings.json    이 프로젝트에서만 플러그인을 켠다 (--no-plugin 으로 끔)  ← 커밋
#     .claude/settings.local.json  하네스 · 빌드 명령 허용 규칙 (--no-permissions 로 끔)  ← 커밋 안 함
#     git core.hooksPath       pre-commit·pre-push 게이트 (--no-git-hooks 로 끔)
#     .github/workflows/harness-gate.yml   CI 백스톱 (--ci)
#     .github/workflows/harness-loop.yml   일정·원장 변경 때 루프를 돌려 PR 로 (--ci-loop)
#     .codex/hooks.json        Codex 어댑터 (--codex)
#
set -euo pipefail
source "$HARNESS_HOME/lib/common.sh"
source "$HARNESS_HOME/lib/shim.sh"
source "$HARNESS_HOME/lib/mcp.sh"
source "$HARNESS_HOME/lib/agents.sh"
source "$HARNESS_HOME/lib/permissions.sh"
require_commands git jq

readonly MARKETPLACE_NAME="agent-harness"
readonly MARKETPLACE_REPO="sayoun555/agent-harness"

PRESET=""
ADDONS=""
ADDONS_GIVEN=0
LOCAL_ONLY=0
NO_COMMIT=0
WANT_PLUGIN=1
WANT_PERMISSIONS=1
FORMAT="{}"
STACK_BUILD="{}"   # 프로젝트마다 다른 빌드 · 테스트 명령(Unreal: 프로젝트 이름 · 엔진 버전 · OS)
WANT_GIT_HOOKS=1
WANT_CI=0
WANT_CI_LOOP=0
WANT_CODEX=0

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --preset)       PRESET="${2:-}"; shift ;;
      --addons)       ADDONS="${2:-}"; ADDONS_GIVEN=1; shift ;;
      --local)        LOCAL_ONLY=1 ;;
      --no-commit)    NO_COMMIT=1 ;;
      --no-plugin)    WANT_PLUGIN=0 ;;
      --no-permissions) WANT_PERMISSIONS=0 ;;
      --no-git-hooks) WANT_GIT_HOOKS=0 ;;
      --ci)           WANT_CI=1 ;;
      --ci-loop)      WANT_CI_LOOP=1 ;;
      --codex)        WANT_CODEX=1 ;;
      *)              die "$EXIT_USAGE" "알 수 없는 옵션: $1" ;;
    esac
    shift
  done
  if [[ "$LOCAL_ONLY" -eq 1 && $((WANT_CI + WANT_CI_LOOP)) -gt 0 ]]; then
    die "$EXIT_USAGE" "--local 은 추적 대상 파일을 만들지 않는다 — --ci · --ci-loop 와 함께 쓸 수 없다"
  fi
  return 0
}

# ── 설치 흔적이 남는 곳 ─────────────────────────────────────────────
# 공유 설치는 팀이 같은 설정을 받도록 커밋 대상 파일에, 로컬 설치는 이 클론에만 남는 파일에 쓴다.
ignore_list_file() {
  if [[ "$LOCAL_ONLY" -eq 1 ]]; then git -C "$PROJECT_ROOT" rev-parse --path-format=absolute --git-path info/exclude
  else printf '%s\n' "$PROJECT_ROOT/.gitignore"; fi
}

plugin_settings_file() {
  if [[ "$LOCAL_ONLY" -eq 1 ]]; then printf '%s\n' "$PROJECT_ROOT/.claude/settings.local.json"
  else printf '%s\n' "$PROJECT_ROOT/.claude/settings.json"; fi
}

relative_to_root() { printf '%s\n' "${1#"$PROJECT_ROOT"/}"; }

# 무시할 경로: 로컬 설치는 하네스 전체, 공유 설치는 머신·실행마다 다른 것만. 프리셋의 ignorePaths(빌드 산출물 등)도 더한다 —
#   하네스는 untracked 파일도 변경으로 보므로, 무시되지 않은 빌드 산출물은 기능의 변경으로 잡힌다(예: Unreal 의 Intermediate/).
ignored_paths() {
  cfg_lines '.ignorePaths'
  if [[ "$LOCAL_ONLY" -eq 1 ]]; then
    printf '%s\n' ".harness/" ".claude/settings.local.json"
    return
  fi
  printf '%s\n' ".harness/bin/" ".harness/trace.jsonl" ".harness/figma/" ".harness/runs/" ".harness/loop.lock" \
    ".harness/build.lock/" ".harness/baseline.json" ".harness/parked/" "$(jq -r '.state.progressFile' "$DEFAULTS_FILE")"
}

# ── 스택 감지 ───────────────────────────────────────────────────────
# 빌드 파일 이름만 보면 Android 와 Spring 이 둘 다 Gradle 이라 구분되지 않는다. 내용을 본다.
project_has_file() {  # project_has_file <이름> — 깊이 4 안에 그 이름의 파일이 있나
  find "$PROJECT_ROOT" -maxdepth 4 -name "$1" -not -path '*/node_modules/*' -not -path '*/.git/*' -not -path '*/build/*' \
    -print 2>/dev/null | grep -q .
}

build_files_mention() {  # build_files_mention <정규식> — 루트·모듈의 Gradle·Maven 파일
  local file
  for file in "$PROJECT_ROOT"/build.gradle* "$PROJECT_ROOT"/*/build.gradle* "$PROJECT_ROOT"/pom.xml \
              "$PROJECT_ROOT"/gradle/libs.versions.toml; do
    [[ -f "$file" ]] && grep -qE "$1" "$file" && return 0
  done
  return 1
}

package_json_depends_on() {  # package_json_depends_on <패키지>
  [[ -f "$PROJECT_ROOT/package.json" ]] \
    && jq -e --arg p "$1" '((.dependencies // {}) + (.devDependencies // {})) | has($p)' "$PROJECT_ROOT/package.json" >/dev/null 2>&1
}

uproject_file() { find "$PROJECT_ROOT" -maxdepth 1 -name '*.uproject' -print 2>/dev/null | head -n 1; }

detect_preset() {
  if [[ -n "$(uproject_file)" ]]; then
    echo unreal
  elif project_has_file AndroidManifest.xml || build_files_mention 'com\.android\.(application|library)'; then
    echo android
  elif build_files_mention 'org\.springframework\.boot'; then
    echo spring
  elif package_json_depends_on next; then
    echo nextjs
  else
    echo generic
  fi
}

# Unreal 의 빌드 · 테스트 명령은 프로젝트 이름 · 엔진 버전 · OS 마다 달라 프리셋에 둘 수 없다. .uproject 를 보고 채운다.
#   엔진 폴더는 UE_ROOT 가 먼저, 없으면 EngineAssociation(예: 5.6)의 기본 설치 경로. 소스 빌드 엔진(GUID) · Linux 는
#   기본 경로가 없어 UE_ROOT 가 있어야 한다. 테스트는 프로젝트 이름으로 거른 자동화 테스트이고, 실패해도 엔진이 0 으로
#   끝날 수 있어 보고서(index.json)의 실패 수를 본다. 실제 엔진으로 아직 확인하지 않은 초안이다. → JSON (Unreal 이 아니면 {})
detect_unreal_build() {
  local uproject name version default platform build editor project root
  uproject="$(uproject_file)"
  [[ -n "$uproject" ]] || { echo '{}'; return 0; }
  name="$(basename "$uproject" .uproject)"
  version="$(jq -r '.EngineAssociation // empty' "$uproject" 2>/dev/null || true)"
  project='$PWD'
  case "$(uname -s)" in
    Darwin) platform=Mac; default="/Users/Shared/Epic Games/UE_$version"
            build=Engine/Build/BatchFiles/Mac/Build.sh; editor=Engine/Binaries/Mac/UnrealEditor.app/Contents/MacOS/UnrealEditor ;;
    MINGW*|MSYS*|CYGWIN*) platform=Win64; default="C:/Program Files/Epic Games/UE_$version"; project='$(pwd -W)'
            build=Engine/Build/BatchFiles/Build.bat; editor=Engine/Binaries/Win64/UnrealEditor-Cmd.exe ;;
    *)      platform=Linux; default=""
            build=Engine/Build/BatchFiles/Linux/Build.sh; editor=Engine/Binaries/Linux/UnrealEditor ;;
  esac
  [[ "$version" =~ ^[0-9]+\.[0-9]+$ ]] || default=""
  if [[ -n "$default" ]]; then root="\${UE_ROOT:-$default}"; else root='${UE_ROOT:?UE_ROOT 를 엔진 폴더로 둔다}'; fi
  jq -cn --arg root "$root" --arg name "$name" --arg platform "$platform" --arg build "$build" --arg editor "$editor" --arg project "$project" '{
    compileCommand: "\"\($root)/\($build)\" \($name)Editor \($platform) Development -Project=\"\($project)/\($name).uproject\" -WaitMutex",
    testCommand: ("\"\($root)/\($editor)\" \"\($project)/\($name).uproject\" -ExecCmds=\"Automation RunTests \($name);Quit\""
      + " -unattended -nopause -nullrhi -nosplash -nosound -stdout -testexit=\"Automation Test Queue Empty\""
      + " -ReportExportPath=\"\($project)/Saved/Automation\" && jq -e \".failed == 0\" Saved/Automation/index.json >/dev/null")
  }'
}

# 애드온 감지: 서비스 · 인프라의 흔적이 있으면 붙인다 (쉼표로)
detect_addons() {
  local found=()
  if [[ -f "$PROJECT_ROOT/supabase/config.toml" ]] || package_json_depends_on @supabase/supabase-js; then found+=(supabase); fi
  find "$PROJECT_ROOT" -maxdepth 3 -name '*.tf' -not -path '*/.terraform/*' -not -path '*/node_modules/*' -print 2>/dev/null \
    | grep -q . && found+=(terraform)
  [[ ${#found[@]} -gt 0 ]] && (IFS=,; printf '%s\n' "${found[*]}")
  return 0
}

# 포매터 감지: 빌드 파일에 이미 설정된 도구만 쓴다. 없는 도구를 기본값으로 넣으면 모든 기능이 그 게이트에서 막힌다.
#   → {tool, formatCommand, formatCheckCommand} 또는 {}
detect_format_commands() {
  local maven="mvn"
  [[ -x "$PROJECT_ROOT/mvnw" ]] && maven="./mvnw"
  if build_files_mention 'com\.diffplug\.spotless'; then
    jq -cn '{tool: "Spotless", formatCommand: "./gradlew spotlessApply --console=plain -q", formatCheckCommand: "./gradlew spotlessCheck --console=plain -q"}'
  elif build_files_mention 'org\.jlleitschuh\.gradle\.ktlint'; then
    jq -cn '{tool: "ktlint", formatCommand: "./gradlew ktlintFormat --console=plain -q", formatCheckCommand: "./gradlew ktlintCheck --console=plain -q"}'
  elif build_files_mention 'spotless-maven-plugin'; then
    jq -cn --arg m "$maven" '{tool: "Spotless", formatCommand: "\($m) -q spotless:apply", formatCheckCommand: "\($m) -q spotless:check"}'
  elif package_json_depends_on prettier; then
    jq -cn '{tool: "Prettier", formatCommand: "npx prettier --write .", formatCheckCommand: "npx prettier --check ."}'
  else
    echo '{}'
  fi
}

available_presets() { ls "$HARNESS_HOME/presets" | grep -v '^_' | grep '\.json$' | sed 's/\.json$//' | paste -sd ' ' -; }
available_addons() { ls "$HARNESS_HOME/presets/addons" | sed 's/\.json$//' | paste -sd ' ' -; }

require_known_addons() {
  local name
  for name in $(tr ',' ' ' <<<"$ADDONS"); do
    [[ -f "$(addon_file_for "$name")" ]] || die "$EXIT_USAGE" "애드온이 없다: $name (있는 것: $(available_addons))"
  done
  return 0
}

write_if_absent() {  # write_if_absent <path> <content> <label>
  if [[ -e "$1" ]]; then
    info "ℹ️  $3 이미 있음 — 그대로 둔다"
  else
    mkdir -p "$(dirname "$1")"
    printf '%s\n' "$2" > "$1"
    info "✅ $3 생성"
  fi
}

create_project_config() {
  local config
  config="$(jq -n --arg preset "$PRESET" --arg addons "$ADDONS" --argjson local "$LOCAL_ONLY" --argjson noCommit "$NO_COMMIT" \
    --argjson format "$FORMAT" --argjson stack "$STACK_BUILD" '{
    _about: "프리셋(스택 하나)과 애드온(서비스 · 인프라) 위에 이 프로젝트만의 값을 덮어쓴다. 객체는 깊게 병합, 배열은 교체. 해석 결과: harness config",
    preset: $preset,
    addons: ($addons | split(",") | map(select(. != ""))),
    designDocsDir: "",
    build: (($format | del(.tool)) + $stack),
    approval: {}
  }
  + (if $local == 1 then {design: {docsDir: ".harness/design"}} else {} end)
  + (if $noCommit == 1 then {loop: {autoCommit: false}} else {} end)')"
  write_if_absent "$PROJECT_CONFIG" "$config" ".harness/project.json (preset: $PRESET${ADDONS:+, addons: $ADDONS})"
}

report_stack_build() {
  [[ "$STACK_BUILD" == "{}" ]] && return 0
  if [[ "$(cfg '.build.compileCommand')" == "$(jq -r .compileCommand <<<"$STACK_BUILD")" ]]; then
    info "⚠️  Unreal 빌드 · 테스트 명령을 .uproject 로 채웠다 — 초안이다(실제 엔진으로 아직 확인하지 않았다). 엔진이 기본 설치 경로가 아니면 UE_ROOT 를 둔다"
  else
    info "ℹ️  Unreal 프로젝트다. .harness/project.json 의 build 에 넣으면 verify 가 빌드 · 테스트를 돈다(초안):"
    jq -r '"     \"compileCommand\": \(.compileCommand | tojson),\n     \"testCommand\": \(.testCommand | tojson)"' <<<"$STACK_BUILD" >&2
  fi
}

# 포맷은 검증자가 보지 않는다(기준에 없다). 도구가 없으면 아무도 보지 않으니 알린다.
#   설정이 이미 있던 프로젝트(다시 init)는 감지한 명령을 직접 넣으라고 알린다 — 사람이 쓴 project.json 은 고치지 않는다.
report_format_tool() {
  [[ -n "$(cfg '.build.formatCheckCommand')" ]] && { info "✅ 포맷 검사: $(cfg '.build.formatCheckCommand')"; return 0; }
  if [[ "$FORMAT" != "{}" ]]; then
    info "ℹ️  $(jq -r .tool <<<"$FORMAT") 이 설정돼 있다. .harness/project.json 의 build 에 넣으면 verify 가 포맷을 본다:"
    jq -r '"     \"formatCommand\": \"\(.formatCommand)\", \"formatCheckCommand\": \"\(.formatCheckCommand)\""' <<<"$FORMAT" >&2
  else
    info "⚠️  포맷 검사 도구가 없다 — 포맷은 검증자도 보지 않는다. 포매터를 넣고 build.formatCommand · build.formatCheckCommand 를 채운다"
  fi
}

create_feature_ledger() {
  write_if_absent "$PROJECT_HARNESS_DIR/features.json" '{"features": []}' ".harness/features.json"
}

create_shim() {
  ensure_shim || true
  info "✅ .harness/bin/harness → $HARNESS_HOME"
}

ensure_ignored() {
  local file pattern
  file="$(ignore_list_file)"
  mkdir -p "$(dirname "$file")"
  while IFS= read -r pattern; do
    grep -qxF "$pattern" "$file" 2>/dev/null && continue
    printf '%s\n' "$pattern" >> "$file"
    info "✅ $(relative_to_root "$file") += $pattern"
  done < <(ignored_paths)
}

# 플러그인을 전역이 아니라 이 프로젝트에서만 켠다. 다른 프로젝트에는 스킬도 훅도 로드되지 않는다.
#   형식은 `claude plugin install --scope project|local` 이 쓰는 것과 같다. 기존 설정은 보존한다.
enable_plugin_for_project() {
  [[ "$WANT_PLUGIN" -eq 1 ]] || return 0
  local settings
  settings="$(plugin_settings_file)"
  mkdir -p "$(dirname "$settings")"
  [[ -f "$settings" ]] || echo '{}' > "$settings"
  json_update "$settings" '
    .extraKnownMarketplaces[$market] = {source: {source: "github", repo: $repo}}
    | .enabledPlugins[$plugin] = true' \
    --arg market "$MARKETPLACE_NAME" --arg repo "$MARKETPLACE_REPO" --arg plugin "$HARNESS_PLUGIN_ID"
  info "✅ $(relative_to_root "$settings") — 이 프로젝트에서만 $HARNESS_PLUGIN_ID 활성화"
}

# 루프가 하네스 · 빌드 명령마다 사람에게 묻고 멈추지 않게 한다. 이 머신에만 남는다(커밋하지 않음).
allow_harness_commands() {
  [[ "$WANT_PERMISSIONS" -eq 1 ]] || return 0
  local result
  result="$(permissions_sync)"
  if [[ "$(jq -r .result <<<"$result")" == tracked ]]; then
    info "ℹ️  .claude/settings.local.json 이 커밋돼 있어 허용 규칙을 넣지 않는다 (harness permissions 참고)"
  else
    info "✅ .claude/settings.local.json — 허용 규칙 $(jq '.added | length' <<<"$result")개 추가 (하네스 · 빌드 명령)"
  fi
}

install_git_hooks() {
  [[ "$WANT_GIT_HOOKS" -eq 1 ]] || return 0
  local current
  current="$(git -C "$PROJECT_ROOT" config --local core.hooksPath || true)"
  if [[ -n "$current" && "$current" != "$HARNESS_HOME/git-hooks" ]]; then
    info "⚠️  core.hooksPath 가 이미 '$current' 이다. 덮지 않는다. $HARNESS_HOME/git-hooks 의 훅을 그쪽에서 호출하라."
    return 0
  fi
  git -C "$PROJECT_ROOT" config --local core.hooksPath "$HARNESS_HOME/git-hooks"
  info "✅ git core.hooksPath → $HARNESS_HOME/git-hooks"
}

install_ci() {
  [[ "$WANT_CI" -eq 1 ]] || return 0
  write_if_absent "$PROJECT_ROOT/.github/workflows/harness-gate.yml" \
    "$(cat "$HARNESS_HOME/templates/harness-gate.yml")" ".github/workflows/harness-gate.yml (HARNESS_REPO 변수를 설정할 것)"
}

install_ci_loop() {
  [[ "$WANT_CI_LOOP" -eq 1 ]] || return 0
  write_if_absent "$PROJECT_ROOT/.github/workflows/harness-loop.yml" \
    "$(cat "$HARNESS_HOME/templates/harness-loop.yml")" ".github/workflows/harness-loop.yml (ANTHROPIC_API_KEY 비밀과 HARNESS_REPO 변수를 설정할 것)"
}

install_codex_adapter() {
  [[ "$WANT_CODEX" -eq 1 ]] || return 0
  write_if_absent "$PROJECT_ROOT/.codex/hooks.json" \
    "$(sed "s#__HARNESS_HOME__#$HARNESS_HOME#g" "$HARNESS_HOME/adapters/codex/hooks.json")" ".codex/hooks.json"
}

report_mcp() {  # 권하는 MCP 가 있으면 연결 상태를 알린다. 설치는 하지 않는다.
  has_mcp_recommendations || return 0
  info ""
  info "권하는 MCP (확인만 한다, 설치는 선택):"
  mcp_status_text "$(mcp_status_json)" | sed 's/^/  /' >&2
}

print_commit_step() {
  if [[ "$LOCAL_ONLY" -eq 1 ]]; then
    echo "  3) 커밋할 것이 없다 — 하네스 파일은 모두 git 에서 무시된다 (.git/info/exclude)"
  else
    echo "  3) .harness/project.json · .harness/features.json · .claude/settings.json · .gitignore 를 커밋한다 (팀원도 같은 설정을 받는다)"
  fi
}

print_next_steps() {
  {
    echo
    echo "다음 단계"
    echo "  1) 해석된 설정 확인:      .harness/bin/harness config"
    echo "  2) 기능 추가:            .harness/bin/harness feature add --id ID --desc 설명 --acceptance '테스트 명령'"
    print_commit_step
    echo "  4) Claude Code 를 이 프로젝트에서 열고 말로 시킨다: \"PLAN.md 보고 기능 목록 만들어 줘\", \"루프 돌려 줘\""
    [[ "$NO_COMMIT" -eq 1 ]] && echo "  ※ 커밋 없이 운용한다: 기록은 원장과 기준선에만 남는다"
    echo
    echo "비용 줄이기 (서브에이전트는 시작할 때 세션의 CLAUDE.md·메모리·플러그인·MCP 목록을 모두 싣는다)"
    echo "  - 하네스 작업은 이 저장소에서 연 Claude Code 세션으로 한다"
    echo "  - 이 프로젝트에서 쓰지 않는 플러그인·MCP 는 끈다:  /plugin · claude mcp list"
  } >&2
  return 0
}

main() {
  parse_args "$@"
  [[ -z "$PRESET" ]] && PRESET="$(detect_preset)"
  [[ "$ADDONS_GIVEN" -eq 1 ]] || ADDONS="$(detect_addons)"
  [[ -f "$(preset_file_for "$PRESET")" ]] || die "$EXIT_USAGE" "프리셋이 없다: $PRESET (있는 것: $(available_presets))"
  require_known_addons
  FORMAT="$(detect_format_commands)"
  [[ "$PRESET" == unreal ]] && STACK_BUILD="$(detect_unreal_build)"
  info "🧭 하네스 → $PROJECT_ROOT (preset: $PRESET${ADDONS:+, addons: $ADDONS})"
  create_project_config
  report_stack_build
  report_format_tool
  create_feature_ledger
  create_shim
  ensure_ignored
  enable_plugin_for_project
  allow_harness_commands
  install_git_hooks
  install_ci
  install_ci_loop
  install_codex_adapter
  report_mcp
  print_next_steps
}

main "$@"
