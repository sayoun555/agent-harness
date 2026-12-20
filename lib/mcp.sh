#!/usr/bin/env bash
#
# mcp.sh — 프리셋이 권하는 MCP 가 연결돼 있는지 확인한다. source 전용.
#
# 확인만 하고 설치하지 않는다. MCP 는 외부 코드를 실행하고 자격 증명이 필요할 때가 많아서,
# 설치는 사람이 결정한다. 연결돼 있으면 루프의 검증자에게 그 MCP 로 확인하라는 지시가 붙는다.
#
# `claude mcp list` 는 서버마다 상태를 점검해서 수 초 걸린다. 그래서 훅이 아니라
# init 과 루프 사전 점검에서만 부른다. 권하는 MCP 가 없으면 부르지 않는다.
#
# 출력 형식 (Claude Code 2.1.x):
#   playwright: npx -y @playwright/mcp@latest - ✔ Connected
#   plugin:vercel:vercel: https://mcp.vercel.com (HTTP) - ! Needs authentication
#

readonly MCP_CONNECTED="connected"
readonly MCP_NEEDS_AUTH="needs-auth"
readonly MCP_FAILED="failed"
readonly MCP_ABSENT="absent"
readonly MCP_UNKNOWN="unknown"   # claude CLI 가 없어 확인할 수 없음

has_mcp_recommendations() {
  load_config
  if has_workspaces; then [[ "$(workspace_mcp_recommendations | jq length)" -gt 0 ]]; return; fi
  [[ "$(jq '(.mcp.recommended // []) | length' <<<"$RESOLVED_CONFIG")" -gt 0 ]]
}

# 워크스페이스 프로젝트: 설정(루트 · 워크스페이스)마다 권하는 MCP 를 이름으로 모은다. 처음 나온 순서로.
#   [{item, workspaces: [권한 설정 이름…], starts: [그 폴더에서 앱을 띄우는 명령…]}]
workspace_mcp_recommendations() {
  local name start
  while IFS= read -r name; do
    ( use_workspace "$name"
      start="$(workspace_dir_command "$name" "$(cfg '.app.startCommand')")"
      jq -c --arg ws "$name" --arg start "$start" '(.mcp.recommended // [])[] | {item: ., ws: $ws, start: $start}' <<<"$RESOLVED_CONFIG" )
  done < <(all_config_names) | jq -sc '
    reduce .[] as $r ([];
      (map(.item.name) | index($r.item.name)) as $at
      | ([$r.start] | map(select(. != ""))) as $start
      | if $at == null then . + [{item: $r.item, workspaces: [$r.ws], starts: $start}]
        else .[$at].workspaces += [$r.ws] | .[$at].starts += ($start - .[$at].starts) end)'
}

# "이름<TAB>상태" 한 줄씩. claude CLI 가 없으면 아무것도 출력하지 않는다.
#   루프 격리(loop.headless.isolate)면 루프에 실리는 서버만 — 프로젝트 .mcp.json 의 서버와 프로젝트 설정으로 켠 플러그인의 서버.
#   사용자 범위 서버를 "연결됨" 으로 두면 루프가 화면 확인 검증자를 띄우는데 그 검증자는 도구를 못 찾는다.
mcp_server_states() {
  command -v claude >/dev/null 2>&1 || return 0
  loop_reachable_states "$(all_mcp_server_states)"
}

# "이름<TAB>상태" 줄 가운데 루프에 실리는 것만. 격리하지 않으면 그대로다.
#   claude mcp list 는 서버마다 점검해 수 초 걸린다 — 한 번 읽은 목록을 이것으로 거른다(mcp_status_json 이 둘 다 쓴다).
loop_reachable_states() {  # loop_reachable_states <서버 상태 줄들>
  loop_isolated || { [[ -n "$1" ]] && printf '%s\n' "$1"; return 0; }
  local name state
  while IFS=$'\t' read -r name state; do
    [[ -n "$name" ]] && mcp_reaches_isolated_loop "$name" && printf '%s\t%s\n' "$name" "$state"
  done <<<"$1"
  return 0
}

# 격리한 루프(--setting-sources project,local)에 실리는 서버: 프로젝트 .mcp.json · local 범위 · 프로젝트 설정으로 켠 플러그인.
#   local 범위(claude mcp add --scope local)는 프로젝트 폴더가 아니라 전역 설정 파일의 projects[<프로젝트 실제 경로>].mcpServers 에 적힌다.
#   실측(Claude Code 2.1.332): local 범위 playwright 가 --setting-sources project,local 세션에는 실리고(도구 25개) project 만 주면 빠졌다.
#   0.3.23 은 이것을 세지 않아, local 범위로 옮긴 화면 확인 MCP 를 "없음" 으로 보고 화면 확인 검증을 빼고 돌았다.
mcp_reaches_isolated_loop() {  # mcp_reaches_isolated_loop <서버 이름> → 격리한 루프에도 실리면 0
  local name="$1" plugin settings global
  [[ -f "$PROJECT_ROOT/.mcp.json" ]] && jq -e --arg n "$name" '(.mcpServers // {}) | has($n)' "$PROJECT_ROOT/.mcp.json" >/dev/null 2>&1 && return 0
  global="$(claude_global_config)"
  [[ -f "$global" ]] && jq -e --arg p "$(canonical_path "$PROJECT_ROOT")" --arg n "$name" \
    '(.projects[$p].mcpServers // {}) | has($n)' "$global" >/dev/null 2>&1 && return 0
  [[ "$name" == plugin:*:* ]] || return 1
  plugin="${name#plugin:}"; plugin="${plugin%%:*}"
  for settings in "$PROJECT_ROOT/.claude/settings.json" "$PROJECT_ROOT/.claude/settings.local.json"; do
    jq -e --arg p "$plugin" '(.enabledPlugins // {}) | to_entries | any(.value == true and (.key | startswith($p + "@")))' "$settings" >/dev/null 2>&1 && return 0
  done
  return 1
}

all_mcp_server_states() {
  claude mcp list 2>/dev/null | awk '
    / - / && /: / {
      name = substr($0, 1, index($0, ": ") - 1)
      state = "failed"
      if ($0 ~ /Connected/) state = "connected"
      else if ($0 ~ /Needs authentication/) state = "needs-auth"
      printf "%s\t%s\n", name, state
    }'
}

# state_for <detect-regex> <states> → 가장 좋은 상태 하나
state_for() {
  local detect="$1" states="$2" best="$MCP_ABSENT" name state
  while IFS=$'\t' read -r name state; do
    [[ -z "$name" ]] && continue
    [[ "$name" =~ $detect ]] || continue
    case "$state" in
      "$MCP_CONNECTED") printf '%s\n' "$MCP_CONNECTED"; return ;;
      "$MCP_NEEDS_AUTH") best="$MCP_NEEDS_AUTH" ;;
      *) [[ "$best" == "$MCP_ABSENT" ]] && best="$MCP_FAILED" ;;
    esac
  done <<<"$states"
  printf '%s\n' "$best"
}

# 이름이 detect 에 맞고 연결된 서버 이름 하나 (없으면 빈 출력) — 격리로 빠지는 서버를 고칠 명령에 쓴다
connected_server_for() {  # connected_server_for <detect-regex> <states>
  local detect="$1" name state
  while IFS=$'\t' read -r name state; do
    [[ -n "$name" && "$name" =~ $detect && "$state" == "$MCP_CONNECTED" ]] && { printf '%s\n' "$name"; return 0; }
  done <<<"$2"
  return 0
}

# 권하는 MCP 마다 상태를 붙인 JSON 배열. reviewHint 의 {startCommand} 를 채운다.
#   루프 격리면 state 는 격리한 루프에서의 상태다. 지금 연결돼 있는데(사용자 범위) 루프에는 실리지 않으면
#   droppedByIsolation 에 그 서버 이름을 단다 — 사전 점검이 멈추고 고칠 명령을 보인다(isolation_mcp_problems).
#   워크스페이스 프로젝트면 같은 이름은 하나로 모으고 권한 설정을 workspaces 로 단다(루프가 그 워크스페이스의 기능에만 지시를 붙인다).
#   {startCommand} 는 그 폴더에서 앱을 띄우는 명령이다(cd frontend && npm run dev).
mcp_status_json() {
  has_mcp_recommendations || { echo '[]'; return; }
  local states="" all_states="" cli_available=1 start_command
  command -v claude >/dev/null 2>&1 || cli_available=0
  if [[ "$cli_available" -eq 1 ]]; then
    all_states="$(all_mcp_server_states)"
    states="$(loop_reachable_states "$all_states")"
  fi
  if has_workspaces; then workspace_mcp_status_json "$cli_available" "$states" "$all_states"; return; fi
  start_command="$(cfg '.app.startCommand')"

  local result='[]' item detect state dropped via
  while IFS= read -r item; do
    detect="$(jq -r '.detect' <<<"$item")"
    if [[ "$cli_available" -eq 1 ]]; then state="$(state_for "$detect" "$states")"; else state="$MCP_UNKNOWN"; fi
    dropped="$(dropped_by_isolation "$detect" "$state" "$all_states")"
    via="$(mcp_via_agent "$(jq -r '.name' <<<"$item")")"
    [[ -n "$via" ]] && { state="$MCP_CONNECTED"; dropped=""; }
    result="$(jq -c --argjson item "$item" --arg state "$state" --arg start "${start_command:-앱 실행 명령}" --arg dropped "$dropped" --arg via "$via" \
      '. + [($item | del(.detect) | .state = $state
             | .reviewHint = ((.reviewHint // "") | gsub("\\{startCommand\\}"; $start))
             | if $dropped == "" then . else .droppedByIsolation = $dropped end
             | if $via == "" then . else .via = $via end)]' <<<"$result")"
  done < <(load_config; jq -c '(.mcp.recommended // [])[]' <<<"$RESOLVED_CONFIG")
  printf '%s\n' "$result"
}

workspace_mcp_status_json() {  # workspace_mcp_status_json <cli 있음 1|0> <루프에 실리는 서버 상태들> <모든 서버 상태들>
  local result='[]' entry detect state dropped via
  while IFS= read -r entry; do
    detect="$(jq -r '.item.detect' <<<"$entry")"
    if [[ "$1" -eq 1 ]]; then state="$(state_for "$detect" "$2")"; else state="$MCP_UNKNOWN"; fi
    dropped="$(dropped_by_isolation "$detect" "$state" "${3:-}")"
    via="$(mcp_via_agent "$(jq -r '.item.name' <<<"$entry")")"
    [[ -n "$via" ]] && { state="$MCP_CONNECTED"; dropped=""; }
    result="$(jq -c --argjson entry "$entry" --arg state "$state" --arg dropped "$dropped" --arg via "$via" \
      '. + [($entry.item | del(.detect) | .state = $state
             | .reviewHint = ((.reviewHint // "") | gsub("\\{startCommand\\}"; ($entry.starts | if length > 0 then join(" 또는 ") else "앱 실행 명령" end)))
             | .workspaces = $entry.workspaces
             | if $dropped == "" then . else .droppedByIsolation = $dropped end
             | if $via == "" then . else .via = $via end)]' <<<"$result")"
  done < <(workspace_mcp_recommendations | jq -c '.[]')
  printf '%s\n' "$result"
}

# 권하는 MCP 가 에이전트별 MCP 로 붙어 있으면 그 서버 이름(아니면 빈 출력) — loop run 이 --agents 로 넘긴 화면 확인 검증자 정의
#   (lib/agents.sh). 그러면 세션 · 격리와 상관없이 연결로 센다. 대화 세션(HARNESS_AGENT_DEFS 없음)은 예전처럼 세션의 MCP 를 본다.
#   루프 격리는 loop run 에만 걸린다. 격리를 켰고 loop run 이 붙일 수 있으면(역할 준비됨) 사람이 따로 돌린 사전 점검도 그렇게 센다 —
#   아니면 loop run 이 붙일 서버를 "격리로 빠진다" 고 잘못 막는다(T19 의 막음은 붙일 수 없을 때만).
mcp_via_agent() {  # mcp_via_agent <권하는 MCP 이름>
  declare -F agent_def_has >/dev/null || return 0   # lib/agents.sh 를 싣지 않은 명령(harness mcp) — 대화 세션과 같다
  [[ "$1" =~ ^($BROWSER_MCP_NAMES)$ ]] || return 0
  if agent_def_has harness-browser-reviewer || { loop_isolated && [[ "$(agent_mcp_role_state browser)" == ready ]]; }; then
    cfg '.loop.headless.agentMcp.browser.server'
  fi
  return 0
}

# 격리 때문에 빠지는 서버 이름 (아니면 빈 출력): 격리했고, 루프에서는 연결이 아닌데, 모든 범위로 보면 연결돼 있다
dropped_by_isolation() {  # dropped_by_isolation <detect> <루프에서의 상태> <모든 서버 상태들>
  [[ -n "$3" && "$2" != "$MCP_CONNECTED" ]] && loop_isolated || return 0
  connected_server_for "$1" "$3"
}

# 격리로 빠지는 권하는 MCP 마다 사전 점검 문제 한 줄. 지금 쓰던 검증(화면 확인 등)이 조용히 빠지지 않게 멈춘다 —
#   모델이 빠지는 것을 막는 것과 같은 까닭이다(commands/feature/prepare.sh:check_models_config).
#   고칠 명령은 서버 설정을 화면에 찍지 않는다(env · 헤더에 비밀이 있을 수 있다) — 전역 설정에서 그 자리에서 꺼내 넘긴다.
isolation_mcp_problems() {  # isolation_mcp_problems <mcp 상태 JSON> → 한 줄씩
  local name server purpose fix plugin global
  global="$(claude_global_config)"
  while IFS=$'\t' read -r name server purpose; do
    [[ -n "$server" ]] || continue
    if [[ "$server" == plugin:*:* ]]; then
      plugin="${server#plugin:}"; plugin="${plugin%%:*}"
      fix="플러그인 $plugin 을 이 프로젝트 설정에서 켠다(.claude/settings.local.json 의 enabledPlugins)"
    else
      fix="claude mcp add-json --scope local $server \"\$(jq -c '.mcpServers[\"$server\"]' $global)\""
    fi
    printf '%s\n' "루프 격리(loop.headless.isolate)를 켰는데 MCP $server 는 사용자 범위에만 있다 — 격리한 루프에는 실리지 않아 루프 검증자가 이것을 못 한다: $purpose. 이 프로젝트에도 더한다: $fix (팀과 나누려면 .mcp.json). 이것 없이 돌리려면 harness options off loop-isolation"
  done < <(jq -r '.[] | select((.droppedByIsolation // "") != "") | [.name, .droppedByIsolation, (.purpose // "")] | @tsv' <<<"$1")
  return 0
}

# 사람이 읽는 한 단락 (권하는 MCP 가 없으면 빈 출력)
mcp_status_text() {
  local status_json="$1"
  jq -r '
    def icon: if . == "connected" then "✅" elif . == "needs-auth" then "🔑" elif . == "unknown" then "❔" else "➕" end;
    .[] |
    if (.via // "") != "" then "✅ MCP \(.name): 화면 확인 검증자에게만 붙인다(\(.via), loop run) — 루프 검증자가 \(.purpose)"
    elif (.droppedByIsolation // "") != "" then "⛔ MCP \(.name): 연결돼 있지만 사용자 범위(\(.droppedByIsolation))라 격리한 루프에는 실리지 않는다 — 위 사전 점검 문제의 명령으로 이 프로젝트에 더한다"
    elif .state == "connected" then "\(.state | icon) MCP \(.name): 연결됨 — 루프 검증자가 \(.purpose)"
    elif .state == "needs-auth" then "\(.state | icon) MCP \(.name): 인증 필요 — Claude Code 에서 /mcp 로 인증하면 \(.purpose)"
    elif .state == "unknown" then "\(.state | icon) MCP \(.name): claude CLI 가 없어 확인 못 함"
    else "\(.state | icon) MCP \(.name): 없음 — 있으면 \(.purpose)\n     설치(선택): \(.install)"
    end' <<<"$status_json"
}
