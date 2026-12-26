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
  agent_def_has harness-figma-implementer && return 0   # 에이전트별 MCP — Figma 구현자 · 검증자에게만 붙어 있다
  [[ "$(state_for "^($FIGMA_MCP_SERVERS)\$" "$(mcp_server_states)")" == "$MCP_CONNECTED" ]]
}

# Figma 전용 정의를 쓸 조건: 플러그인이 켜져 있고, Figma 링크가 있는 pending 기능이 있고, 아는 이름의 Figma MCP 가 연결됨.
# 하나라도 빠지면 이름을 주지 않는다. 루프는 Figma 기능을 기본 에이전트로 띄운다(다른 이름으로 연결된 MCP 도 쓸 수 있게).
#
# 화면 확인 전용 검증자(browserReviewer): 검증 지시에 붙는 연결된 MCP(reviewHint 가 있는 것)가 모두 그 정의가 가진 MCP 일 때만 준다.
#   없으면 루프는 화면 확인 검증을 기본 에이전트로 띄운다 — 기본 에이전트는 켜진 MCP 를 모두 물려받아 시작 문맥이 크다
#   (잰 값: 도구 지정 없음 24,204 토큰 · Bash + Figma + Playwright 13,020 · Bash 만 4,513, docs/guide/agents-and-mcp.md "운용 가이드").
plugin_agents_json() {  # plugin_agents_json [mcp 상태 JSON] → {runner, implementer, reviewer, testOwner[, figma…][, browserReviewer]} 또는 {}
  local plugin=true figma=false browser=false fig_impl="" fig_rev="" browser_name="" ns="$HARNESS_AGENT_NAMESPACE:"
  if ! plugin_loaded_by_loop; then
    plugin_enabled_for_project || plugin=false
    [[ "$plugin" == true && "$(plugin_install_state)" == missing ]] && plugin=false
  fi
  # 에이전트별 MCP(loop run 이 --agents 로 넘긴 정의)가 있으면 그 이름 — 서버가 그 정의에 붙어 있어 플러그인 · 세션 MCP 와 상관없다
  if agent_def_has harness-figma-implementer && agent_def_has harness-figma-reviewer; then
    fig_impl=harness-figma-implementer; fig_rev=harness-figma-reviewer
  elif [[ "$plugin" == true ]]; then fig_impl="${ns}harness-figma-implementer"; fig_rev="${ns}harness-figma-reviewer"; fi
  if agent_def_has harness-browser-reviewer; then browser_name=harness-browser-reviewer
  elif [[ "$plugin" == true ]]; then browser_name="${ns}harness-browser-reviewer"; fi
  [[ -n "$fig_impl" && -n "$(pending_figma_features)" ]] && figma_mcp_connected && figma=true
  [[ -n "$browser_name" ]] && jq -e --arg names "^($BROWSER_MCP_NAMES)\$" '[.[] | select(.state == "connected" and (.reviewHint // "") != "")]
       | length > 0 and all(.name | test($names))' <<<"${1:-[]}" >/dev/null 2>&1 && browser=true
  jq -cn --arg ns "$ns" --argjson plugin "$plugin" --argjson figma "$figma" --argjson browser "$browser" \
    --arg fi "$fig_impl" --arg fr "$fig_rev" --arg br "$browser_name" \
    '(if $plugin then {runner: ($ns + "harness-runner"), implementer: ($ns + "harness-implementer"), reviewer: ($ns + "harness-reviewer"), testOwner: ($ns + "harness-test-owner")} else {} end)
     + (if $figma then {figmaImplementer: $fi, figmaReviewer: $fr} else {} end)
     + (if $browser then {browserReviewer: $br} else {} end)'
}

# Figma 기능이 있는데 아는 이름의 Figma MCP 가 연결돼 있지 않으면 한 줄 (아니면 빈 출력)
figma_mcp_notice() {
  local features
  features="$(pending_figma_features)"
  [[ -z "$features" ]] && return 0
  figma_mcp_connected && return 0
  echo "Figma 링크가 있는 기능($features): Figma MCP(${FIGMA_MCP_SERVERS//|/ · })가 연결돼 있지 않다 — 기본 에이전트로 띄운다. 그 에이전트도 Figma 를 열 수 없으면 구현자는 추측하지 않고 판단을 요청한다. loop run 은 이 컴퓨터 환경에 $(agent_mcp_required_env figma | paste -sd' ' -) 가 있으면 Figma 에이전트에만 서버를 붙인다(docs/guide/agents-and-mcp.md)"
}

# ── 에이전트별 MCP (loop.headless.agentMcp — docs/design/agent-mcp.md) ───────────────────────
# loop run 이 MCP 서버를 그것을 쓰는 에이전트에게만 붙인다: claude --agents 로 넘기는 정의 안의 mcpServers.
#   본 세션 · 다른 에이전트에는 없고, 루프 격리(--setting-sources project,local)를 켜도 빠지지 않으며, 컴퓨터마다의 사용자 MCP 설정에
#   기대지 않는다. 플러그인 에이전트는 mcpServers 를 무시해서(공식 문서) 플러그인의 agents/ 정의를 읽어 --agents 로 다시 넘긴다.
#   실측(Claude Code 2.1.332, T21): 정의 안의 ${변수} 는 펼쳐지지 않는다 · 서버는 claude 를 띄운 환경의 변수를 물려받는다(격리 포함) ·
#   세션 서버와 이름이 같으면 에이전트가 둘을 다 받는다(도구 25 + 1) — 그래서 이름을 harness-<서버> 로 따로 둔다.
readonly AGENT_MCP_ROLES="browser figma"
agent_names_for_role() { case "$1" in browser) echo harness-browser-reviewer ;; figma) echo "harness-figma-implementer harness-figma-reviewer" ;; esac; }

# loop run 이 넘긴 정의 파일(HARNESS_AGENT_DEFS — commands/loop.sh:prepare_agent_mcp 가 내보내고 세션 안의 사전 점검이 물려받는다)
agent_defs_file() { [[ -n "${HARNESS_AGENT_DEFS:-}" && -f "$HARNESS_AGENT_DEFS" ]] && printf '%s\n' "$HARNESS_AGENT_DEFS"; }
agent_def_has() {  # agent_def_has <정의 이름> → 그 정의가 있으면 0
  local file
  file="$(agent_defs_file)" || return 1
  jq -e --arg n "$1" 'has($n)' "$file" >/dev/null 2>&1
}

agent_mcp_required_env() {  # agent_mcp_required_env <역할> → 서버가 물려받아야 할 환경 변수 이름(이름 모양이 맞는 것만)
  local var
  while IFS= read -r var; do [[ "$var" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] && printf '%s\n' "$var"; done < <(cfg_lines ".loop.headless.agentMcp.$1.requiresEnv")
  return 0
}

# agent_mcp_role_state <역할> → ready | off | no-command:<명령> | no-env:<변수> | not-wanted
#   browser 는 화면 확인 MCP 를 이 사용자가 어느 범위에든 설정해 둔 때만 — 예전처럼 사람이 고른 것을 따른다(설치 안 한 컴퓨터에서 화면 확인이 갑자기 늘지 않게).
agent_mcp_role_state() {
  local role="$1" cmd var server
  [[ "$(cfg '.loop.headless.agentMcp.enabled')" == true ]] || { echo off; return 0; }
  server="$(cfg ".loop.headless.agentMcp.$role.server")"
  [[ "$server" =~ ^[a-z0-9][a-z0-9-]*$ ]] || { echo off; return 0; }
  if [[ "$role" == browser ]]; then browser_mcp_wanted || { echo not-wanted; return 0; }; fi
  cmd="$(cfg ".loop.headless.agentMcp.$role.definition.command")"
  [[ -n "$cmd" ]] && command -v "$cmd" >/dev/null 2>&1 || { echo "no-command:${cmd:-?}"; return 0; }
  while IFS= read -r var; do
    [[ -n "${!var:-}" ]] || { echo "no-env:$var"; return 0; }
  done < <(agent_mcp_required_env "$role")
  echo ready
}

# 프로젝트가 화면 확인(reviewHint 가 있는 브라우저 MCP)을 권하고, 이 사용자가 그 MCP 를 어느 범위에든 설정해 뒀는가
browser_mcp_wanted() {
  local recommended
  load_config
  if has_workspaces; then recommended="$(workspace_mcp_recommendations | jq -c '[.[].item]')"
  else recommended="$(jq -c '.mcp.recommended // []' <<<"$RESOLVED_CONFIG")"; fi
  jq -e --arg names "^($BROWSER_MCP_NAMES)\$" 'any(.[]; (.name | test($names)) and (.reviewHint // "") != "")' <<<"$recommended" >/dev/null 2>&1 || return 1
  mcp_configured_anywhere "(^|:)($BROWSER_MCP_NAMES)\$"
}

# 이 사용자가 그 이름의 MCP 를 어느 범위에든 설정해 뒀는가 — 사용자 · local · 프로젝트(.mcp.json) · 켠 플러그인.
#   claude mcp list 는 서버마다 띄워 봐서 수 초 걸린다. 설정 파일만 읽는다(연결 상태는 보지 않는다).
mcp_configured_anywhere() {  # mcp_configured_anywhere <이름 정규식>
  local names settings global
  global="$(claude_global_config)"
  names="$(
    if [[ -f "$global" ]]; then
      jq -r --arg p "$(canonical_path "$PROJECT_ROOT")" '((.mcpServers // {}) | keys[]), ((.projects[$p].mcpServers // {}) | keys[])' "$global" 2>/dev/null || true
    fi
    if [[ -f "$PROJECT_ROOT/.mcp.json" ]]; then jq -r '(.mcpServers // {}) | keys[]' "$PROJECT_ROOT/.mcp.json" 2>/dev/null || true; fi
    for settings in "$(claude_config_dir)/settings.json" "$PROJECT_ROOT/.claude/settings.json" "$PROJECT_ROOT/.claude/settings.local.json"; do
      [[ -f "$settings" ]] || continue
      jq -r '(.enabledPlugins // {}) | to_entries[] | select(.value == true) | .key | split("@")[0] | "plugin:\(.):\(.)"' "$settings" 2>/dev/null || true
    done)"
  grep -Eq "$1" <<<"$names"
}

# agent_mcp_defs_json <역할…> → claude --agents 에 넘길 JSON. 플러그인 정의(agents/<이름>.md)의 설명 · 도구 · 본문을 그대로 쓰고,
#   MCP 도구만 하네스가 붙이는 서버 하나(mcp__<server>)로 바꾼다. 비밀값은 넣지 않는다 — 서버가 환경에서 물려받는다.
agent_mcp_defs_json() {
  local out='{}' role name file server definition description tools body
  for role in "$@"; do
    server="$(cfg ".loop.headless.agentMcp.$role.server")"
    definition="$(load_config; jq -c ".loop.headless.agentMcp.$role.definition // empty" <<<"$RESOLVED_CONFIG")"
    [[ -n "$definition" ]] || continue
    for name in $(agent_names_for_role "$role"); do
      file="$HARNESS_HOME/agents/$name.md"
      [[ -f "$file" ]] || continue
      description="$(frontmatter_value "$file" description)"
      tools="$(frontmatter_value "$file" tools)"
      body="$(awk 'NR == 1 && $0 == "---" { fm = 1; next } fm && $0 == "---" { fm = 0; next } !fm' "$file")"
      out="$(jq -c --arg n "$name" --arg d "$description" --arg t "$tools" --arg b "$body" --arg s "$server" --argjson def "$definition" '
        . + {($n): {description: $d, prompt: $b,
                    tools: ([$t | split(",")[] | gsub("^\\s+|\\s+$"; "") | select(. != "" and (startswith("mcp__") | not))] + ["mcp__" + $s]),
                    mcpServers: [{($s): $def}]}}' <<<"$out")"
    done
  done
  printf '%s\n' "$out"
}

frontmatter_value() {  # frontmatter_value <md 파일> <키> → 머리말(--- 사이)의 그 키 값
  awk -v k="$2" 'NR == 1 && $0 == "---" { fm = 1; next } fm && $0 == "---" { exit } fm && index($0, k ": ") == 1 { print substr($0, length(k) + 3); exit }' "$1"
}
