#!/usr/bin/env bash
#
# agents.sh — 플러그인이 주는 하네스 전용 서브에이전트 정의. source 전용. lib/mcp.sh · lib/features.sh 가 필요하다.
#
# 플러그인의 agents/ 에 명령 실행·구현·검증용 정의가 있다. 도구를 필요한 것만 줘서
# 켜진 플러그인·MCP 의 스킬과 도구 목록이 실리지 않는다 (시작 컨텍스트가 기본 에이전트의 약 1/5).
# 정의는 플러그인이 켜져 있고 이 프로젝트에 닿는 설치가 있을 때만 있다. 그러면 이름을 알려 주고,
# 아니면 빈 객체를 준다. 루프는 이름이 없으면 기본 에이전트를 쓴다.
# 켜져 있는데 설치가 없으면(다른 폴더에만 설치) 사전 점검이 멈춘다 — 조용히 기본 에이전트로 돌지 않게(현장 보고 J).
#

readonly HARNESS_PLUGIN_ID="agent-harness@agent-harness"
readonly HARNESS_AGENT_NAMESPACE="${HARNESS_PLUGIN_ID%%@*}"

# Figma 전용 정의(agents/harness-figma-*.md)가 도구로 가진 Figma MCP 서버 이름.
# 정의의 tools 에 적힌 mcp__figma · mcp__plugin_figma_figma 와 짝이다. 한쪽을 바꾸면 다른 쪽도 바꾼다.
readonly FIGMA_MCP_SERVERS="figma|plugin:figma:figma"
# 화면 확인 전용 검증자(agents/harness-browser-reviewer.md)가 도구로 가진 MCP — 정의의 mcp__playwright · mcp__plugin_playwright_playwright 와 짝이다.
#   프리셋이 권하는 이름(mcp.recommended[].name)으로 맞춘다. 한쪽을 바꾸면 다른 쪽도 바꾼다.
readonly BROWSER_MCP_NAMES="playwright"

plugin_enabled_for_project() {
  local settings
  for settings in "$PROJECT_ROOT/.claude/settings.json" "$PROJECT_ROOT/.claude/settings.local.json"; do
    jq -e --arg p "$HARNESS_PLUGIN_ID" '.enabledPlugins[$p] == true' "$settings" >/dev/null 2>&1 && return 0
  done
  return 1
}

# loop run 이 이 하네스를 --plugin-dir 로 직접 실었는가 — HARNESS_PLUGIN_DIR 은 commands/loop.sh:claude_command 가 내보내고
#   headless claude 와 그 안의 명령(사전 점검)이 물려받는다(HARNESS_LOOP 와 같은 길). 실었으면 정의가 그 세션에 있다.
#   프로젝트 설정에서 켜지 않았어도 이름을 준다. 실측: 루프 격리를 켜고 플러그인을 켜지 않은 프로젝트의 실제 루프가
#   이 하네스를 실어 놓고도 실행기 13개를 모두 기본 에이전트(workflow-subagent)로 띄웠다 — 실행기 하나 약 28,000 토큰,
#   정의를 쓴 현장 실행기는 약 21,000(docs/research/worker-session-cost.md).
plugin_loaded_by_loop() { [[ -n "${HARNESS_PLUGIN_DIR:-}" && -f "$HARNESS_PLUGIN_DIR/.claude-plugin/plugin.json" ]]; }

# 같은 폴더면 같은 글자로 (Windows 는 claude 가 C:\x 로, Git Bash 가 /c/x 로 쓴다 — canonical_path 가 맞추고 대소문자는 여기서)
comparable_path() {
  local path
  path="$(canonical_path "$1")"
  [[ "$WINDOWS_SHELL" -eq 1 ]] && path="$(tr '[:upper:]' '[:lower:]' <<<"$path")"
  printf '%s\n' "$path"
}

# plugin_install_state → installed | missing | unknown
#   설치는 범위가 있다. user · managed 는 어디서나, project · local 은 설치할 때의 프로젝트 경로에서만 정의가 실린다.
#   claude 가 없거나 목록을 읽지 못하면 unknown — 판단하지 않는다(켜짐 설정만 믿는 예전 동작).
#   claude plugin list 는 0.5초쯤 걸린다. 부모 셸에서 load_plugin_install_state 로 한 번 읽어 두면 $( ) 안에서도 그 값을 쓴다.
PLUGIN_INSTALL_STATE=""
load_plugin_install_state() { [[ -n "$PLUGIN_INSTALL_STATE" ]] || PLUGIN_INSTALL_STATE="$(read_plugin_install_state)"; }
plugin_install_state() { load_plugin_install_state; echo "$PLUGIN_INSTALL_STATE"; }

read_plugin_install_state() {
  local list paths path root
  command -v claude >/dev/null 2>&1 || { echo unknown; return 0; }
  list="$(cd "$PROJECT_ROOT" && claude plugin list --json 2>/dev/null)" || { echo unknown; return 0; }
  paths="$(jq -r --arg id "$HARNESS_PLUGIN_ID" '
    if type != "array" then error("not a list") else .[] | select(.id == $id)
      | if .scope == "user" or .scope == "managed" then "*" else (.projectPath // empty) end end' <<<"$list" 2>/dev/null)" \
    || { echo unknown; return 0; }
  root="$(comparable_path "$PROJECT_ROOT")"
  while IFS= read -r path; do
    [[ -z "$path" ]] && continue
    [[ "$path" == "*" || "$(comparable_path "$path")" == "$root" ]] && { echo installed; return 0; }
  done <<<"$paths"
  echo missing
}

# 켜져 있는데 이 프로젝트에 닿는 설치가 없으면 한 줄 (아니면 빈 출력). 사전 점검이 문제로 올린다.
plugin_install_problem() {
  plugin_enabled_for_project || return 0
  [[ "$(plugin_install_state)" == missing ]] || return 0
  echo "플러그인 $HARNESS_PLUGIN_ID 이 이 프로젝트 설정에서 켜져 있지만 이 프로젝트에 닿는 설치가 없다(다른 폴더에만 설치됨) — 이대로면 전용 구현자 · 검증자 없이 돈다. 설치: claude plugin install $HARNESS_PLUGIN_ID --scope project"
}

# ── Figma 화면이 붙은 기능 ───────────────────────────────────────────
pending_figma_features() {  # → Figma 링크가 있는 pending 기능 (쉼표로)
  [[ -f "$(features_file)" ]] || return 0
  jq -r '[.features[] | select(.status == "pending" and ((.figma // "") != "")) | .id] | join(", ")' "$(features_file)"
}

# 정의가 아는 이름의 Figma MCP 가 연결돼 있는가. claude mcp list 는 느려서 Figma 기능이 있을 때만 부른다.
figma_mcp_connected() {
  [[ "$(state_for "^($FIGMA_MCP_SERVERS)\$" "$(mcp_server_states)")" == "$MCP_CONNECTED" ]]
}

# Figma 전용 정의를 쓸 조건: 플러그인이 켜져 있고, Figma 링크가 있는 pending 기능이 있고, 아는 이름의 Figma MCP 가 연결됨.
# 하나라도 빠지면 이름을 주지 않는다. 루프는 Figma 기능을 기본 에이전트로 띄운다(다른 이름으로 연결된 MCP 도 쓸 수 있게).
#
# 화면 확인 전용 검증자(browserReviewer): 검증 지시에 붙는 연결된 MCP(reviewHint 가 있는 것)가 모두 그 정의가 가진 MCP 일 때만 준다.
#   없으면 루프는 화면 확인 검증을 기본 에이전트로 띄운다 — 기본 에이전트는 켜진 MCP 를 모두 물려받아 시작 문맥이 크다
#   (잰 값: 도구 지정 없음 24,204 토큰 · Bash + Figma + Playwright 13,020 · Bash 만 4,513, docs/guide/agents-and-mcp.md "운용 가이드").
plugin_agents_json() {  # plugin_agents_json [mcp 상태 JSON] → {runner, implementer, reviewer[, figma…][, browserReviewer]} 또는 {}
  if ! plugin_loaded_by_loop; then
    plugin_enabled_for_project || { echo '{}'; return 0; }
    [[ "$(plugin_install_state)" == missing ]] && { echo '{}'; return 0; }
  fi
  local figma=false browser=false
  [[ -n "$(pending_figma_features)" ]] && figma_mcp_connected && figma=true
  jq -e --arg names "^($BROWSER_MCP_NAMES)\$" '[.[] | select(.state == "connected" and (.reviewHint // "") != "")]
       | length > 0 and all(.name | test($names))' <<<"${1:-[]}" >/dev/null 2>&1 && browser=true
  jq -cn --arg ns "$HARNESS_AGENT_NAMESPACE" --argjson figma "$figma" --argjson browser "$browser" \
    '{runner: ($ns + ":harness-runner"), implementer: ($ns + ":harness-implementer"), reviewer: ($ns + ":harness-reviewer")}
     + (if $figma then {figmaImplementer: ($ns + ":harness-figma-implementer"), figmaReviewer: ($ns + ":harness-figma-reviewer")} else {} end)
     + (if $browser then {browserReviewer: ($ns + ":harness-browser-reviewer")} else {} end)'
}

# Figma 기능이 있는데 아는 이름의 Figma MCP 가 연결돼 있지 않으면 한 줄 (아니면 빈 출력)
figma_mcp_notice() {
  local features
  features="$(pending_figma_features)"
  [[ -z "$features" ]] && return 0
  figma_mcp_connected && return 0
  echo "Figma 링크가 있는 기능($features): Figma MCP(${FIGMA_MCP_SERVERS//|/ · })가 연결돼 있지 않다 — 기본 에이전트로 띄운다. 그 에이전트도 Figma 를 열 수 없으면 구현자는 추측하지 않고 판단을 요청한다"
}
