# T19. 루프 격리가 local 범위 MCP 를 못 보고, 사용자 범위 화면 확인 MCP 를 조용히 뺐다

목차: [README](README.md)

**배경.** 현장 프로젝트에서 루프 격리(`loop.headless.isolate`)를 켜려고 했다. 그 프로젝트의 웹 작업 공간(nextjs 프리셋)은 Playwright MCP 를 권한다. 연결돼 있으면 검증자에게 "그 화면을 열어 실제로 확인하라" 는 지시(reviewHint)가 붙고, 화면 확인 검증자(`harness-browser-reviewer`)가 뜬다.
그 MCP 는 사용자 범위(`~/.claude.json` 의 mcpServers)에 있다. 격리하면 사용자 범위 설정이 루프에 실리지 않는다.
MCP 판정(`lib/mcp.sh:mcp_server_states`)은 격리면 루프에 실리는 서버만 "연결됨" 으로 센다. 실리는지는 `mcp_reaches_isolated_loop` 가 본다.

**현상.** 이 기계(사용자 범위 playwright 연결됨)에서 빈 프로젝트에 격리 · 모델 · 권하는 playwright 를 두고 사전 점검을 돌렸다. 0.3.23 은 이렇게 냈다.
```
✅ preflight 통과
ℹ️ 루프 격리: 사용자 범위 설정(전역 CLAUDE.md · MCP · 훅 · 권한 · effort)을 싣지 않는다. 화면 확인 · Figma 에 쓰는 MCP 는 프로젝트 범위(.mcp.json)여야 루프에서 보인다
➕ MCP playwright: 없음 — 있으면 브라우저로 바뀐 화면을 열어 실제 동작을 확인한다 (런타임 검증)
```
- 사전 점검은 통과했다. 루프는 화면 확인 지시 없이, 화면 확인 검증자 없이 돈다. 그동안 되던 검증이 빠진다.
- "없음" 은 틀린 말이다. 서버는 설치돼 연결돼 있다. 격리한 루프에 실리지 않을 뿐이다.

**조사 과정.**
- 가설 1: 저장소에 파일을 만들지 않고 이 프로젝트에만 서버를 주는 길이 있다. `claude mcp add --scope local` 은 서버를 프로젝트 폴더가 아니라 전역 설정 파일의 그 프로젝트 몫에 적는다. 격리한 세션에 실리는지 실제로 돌렸다(임시 폴더).
  ```
  $ claude mcp add --scope local playwright -- npx -y @playwright/mcp@latest
  Added stdio MCP server playwright with command: npx -y @playwright/mcp@latest to local config
  File modified: ~/.claude.json [project: /private/tmp/tokmeasure]
  --- isolated session   (--setting-sources project,local)
  25개, 첫 이름: mcp__playwright__browser_click
  --- isolated, strict   (--setting-sources project)
  없음
  ```
  local 범위는 "local" 설정 원천에 묶여 있고, 격리(`project,local`)에 실린다. 맞다.
- 가설 2: 하네스 판정이 local 범위를 센다. `mcp_reaches_isolated_loop` 를 읽었다. 프로젝트 `.mcp.json` 과 프로젝트 설정으로 켠 플러그인만 본다. local 범위로 옮겨도 "없음" 으로 판정한다. 틀렸다 — 이것이 결함 하나다.
- 가설 3: `.mcp.json` 서버는 `-p` 세션에서 승인을 기다리느라 안 실린다. 같은 임시 폴더에 `.mcp.json` 을 두고 격리 세션을 띄우니 도구 25개가 실렸다. 아니다.
- 전역 설정 파일의 자리: `CLAUDE_CONFIG_DIR=<폴더> claude mcp add --scope local …` 이 `File modified: <폴더>/.claude.json` 을 냈다. 프로젝트 키는 링크를 푼 실제 경로다(`/tmp/x` 가 아니라 `/private/tmp/x`).

**원인.**
1. `mcp_reaches_isolated_loop` 가 local 범위(전역 설정 파일의 `projects[<실제 경로>].mcpServers`)를 세지 않았다. 0.3.23 에서 격리를 넣을 때 프로젝트 범위를 `.mcp.json` 으로만 생각했다.
2. 격리 때문에 쓰던 MCP 가 빠지는 경우를 사전 점검이 안내 한 줄(ℹ️)로만 알렸다. 상태는 "없음" 으로 나와, 사람이 읽어도 "설치가 안 됐구나" 로 오해한다.
그동안 드러나지 않은 까닭: 격리는 0.3.23 에서 처음 들어온 선택 기능이고 기본은 꺼져 있다. 켠 현장이 아직 없었다.

**해결.**
1. local 범위도 센다(`lib/mcp.sh:mcp_reaches_isolated_loop`).
   ```bash
   global="$(claude_global_config)"   # CLAUDE_CONFIG_DIR 이 있으면 그 아래 .claude.json, 없으면 ~/.claude.json
   [[ -f "$global" ]] && jq -e --arg p "$(canonical_path "$PROJECT_ROOT")" --arg n "$name" \
     '(.projects[$p].mcpServers // {}) | has($n)' "$global" >/dev/null 2>&1 && return 0
   ```
   - **`canonical_path` 인 이유:** Claude Code 가 키로 쓰는 경로가 링크를 푼 경로였다(조사 과정의 `/private/tmp/…`).
   - **`CLAUDE_CONFIG_DIR` 을 따르는 이유:** 실측에서 local 범위가 그 아래 파일에 적혔다.
2. 격리로 빠지는 서버를 따로 표시한다. `claude mcp list` 로 읽은 모든 서버(`all_mcp_server_states`)와 루프에 실리는 서버(`loop_reachable_states`)를 함께 보고, 권하는 MCP 가 앞에서는 연결인데 뒤에서는 아니면 `droppedByIsolation` 에 실제 서버 이름을 단다(`mcp_status_json`).
   - **목록을 한 번만 읽는 이유:** `claude mcp list` 는 서버마다 점검해 수 초 걸린다. 같은 줄들을 두 번 거른다.
3. 그런 서버가 있으면 사전 점검이 **멈춘다**(`lib/mcp.sh:isolation_mcp_problems` → `prepare.sh:cmd_preflight`). 문제 줄에 고칠 명령을 넣는다.
   ```
   ⛔ preflight 실패
      - 루프 격리(loop.headless.isolate)를 켰는데 MCP playwright 는 사용자 범위에만 있다 — 격리한 루프에는 실리지 않아 루프 검증자가 이것을 못 한다: 브라우저로 바뀐 화면을 열어 실제 동작을 확인한다 (런타임 검증). 이 프로젝트에도 더한다: claude mcp add-json --scope local playwright "$(jq -c '.mcpServers["playwright"]' ~/.claude.json)" (팀과 나누려면 .mcp.json). 이것 없이 돌리려면 harness options off loop-isolation
   ⛔ MCP playwright: 연결돼 있지만 사용자 범위(playwright)라 격리한 루프에는 실리지 않는다 — 위 사전 점검 문제의 명령으로 이 프로젝트에 더한다
   ```
   - **멈추는 이유:** 격리하면 모델이 빠지는 것을 사전 점검이 막는 것과 같다(`check_models_config` — "품질이 조용히 바뀌지 않게"). 화면 확인이 빠지면 검증의 질이 바뀐다.
   - **안내가 아니라 명령인 이유:** 고치는 길이 정해져 있다. 사람이 그대로 붙여 넣게 한다.
   - **설정을 화면에 찍지 않고 `$(jq …)` 로 넘기는 이유:** 서버 설정의 env · 헤더에 비밀이 있을 수 있다. 사전 점검 출력은 로그 · 보고서에 남는다.
   - **local 범위를 먼저 권하는 이유:** 저장소에 파일이 생기지 않는다. 커밋 없는 운용에서 새 파일은 기능의 변경으로 섞일 수 있다. 팀과 나눌 때만 `.mcp.json` 을 쓴다.
   - **플러그인이 준 서버(`plugin:<플러그인>:<서버>`)는** 명령 대신 "그 플러그인을 이 프로젝트 설정에서 켠다" 고 적는다. 플러그인 서버는 add-json 으로 옮기는 것이 아니다.
4. 사람용 MCP 줄(`mcp_status_text`)이 이 경우 "없음 — 설치(선택)" 대신 "⛔ 연결돼 있지만 사용자 범위라 격리한 루프에는 실리지 않는다" 를 낸다.

> 뒤에 더함(T21): `loop run` 은 이제 화면 확인 · Figma 서버를 그 에이전트 정의에 직접 붙인다([agent-mcp.md](../design/agent-mcp.md)). 격리해도 빠지지 않아, 위 막음은 붙일 수 없을 때(명령 · 키가 없거나 `loop.headless.agentMcp.enabled` 가 false)와 대화 세션 루프에만 남는다.

**버린 방법.**

| 방법 | 버린 이유 |
|---|---|
| 루프가 사용자 범위 서버 설정을 읽어 `--mcp-config` 로 넘긴다 | 비밀이 있을 수 있는 설정을 하네스가 옮겨 명령줄(프로세스 목록)에 싣게 된다. 무엇을 루프에 줄지는 사람이 정한다 |
| 사전 점검이 local 범위에 대신 더한다 | MCP 는 외부 코드를 돌리는 설치다. 하네스는 MCP 를 스스로 설치하지 않는다(`lib/mcp.sh` 머리말 · 스킬 규칙) |
| 안내(ℹ️)만 더 자세히 한다 | 0.3.23 이 바로 그랬고, 통과한 사전 점검 아래 안내는 읽히지 않았다 |
| 격리하면 화면 확인을 늘 끈다 | 화면 확인을 쓰려고 격리를 못 켜게 된다. local 범위로 둘 다 된다 |

**확인.**
- 시험 `test_loop_isolation_mcp_local_scope_and_dropped_server`: 사용자 범위에만 있으면 멈추고 명령을 보인다 → local 범위에 두면 연결됨 · 문제 없음 → 격리를 끄면 막지 않는다.
- 가드 변이 M34(local 범위 판정) · M35(사전 점검이 멈춤) — 둘 다 잡힘.
- 실제 기계: 위 문제 줄의 명령을 그대로 붙여 넣은 뒤 다시 돌렸다.
  ```
  $ claude mcp add-json --scope local playwright "$(jq -c '.mcpServers["playwright"]' ~/.claude.json)"
  Added stdio MCP server playwright to local config
  ✅ preflight 통과
  ✅ MCP playwright: 연결됨 — 루프 검증자가 브라우저로 바뀐 화면을 열어 실제 동작을 확인한다 (런타임 검증)
  ```

**배운 점.**
- 설정을 떼어 내는 기능을 넣을 때는 "무엇이 실리는가" 를 범위마다(사용자 · 프로젝트 · local · 플러그인) 실제 세션으로 확인한다. 문서의 범위 이름(local)과 설정 원천 이름(local)이 같아도 같은 것인지는 돌려 봐야 안다.
- 선택 기능이 그동안 되던 검증을 빼는 경우는 안내가 아니라 사전 점검 문제로 올린다.
