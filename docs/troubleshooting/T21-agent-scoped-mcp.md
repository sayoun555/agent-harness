# T21. MCP 를 쓰는 에이전트에게만 붙이려다 부딪힌 것 넷

목차: [README](README.md) · 설계: [agent-mcp.md](../design/agent-mcp.md)

**배경.** 사용자 범위의 플러그인 · MCP 를 쓰는 프로젝트로 옮기다가(사용자 설정 정리), 하네스의 Figma 구현자 · 검증자가 쓰던 figma 서버가 사라졌다. 전용 정의의 `tools` 는 세션에 연결된 서버를 거를 뿐 연결하지는 않는다 — 세션이 전역으로 켜 둔 서버에 기대고 있었다. 사용자 요구: "그것을 쓰는 에이전트에게만 붙어야 하고, 다른 컴퓨터 환경도 생각해야 한다."

**현상과 조사.** 시험은 모두 빈 git 폴더, Claude Code 2.1.332, haiku. 에이전트에게 "네 도구 가운데 mcp__ 로 시작하는 것" 을 물었다.

1. **플러그인 에이전트는 정의 안의 서버를 무시한다.** 공식 문서(sub-agents · plugins/components): "plugin subagents don't support the `hooks`, `mcpServers`, or `permissionMode` frontmatter fields". 하네스 에이전트는 플러그인 에이전트라 정의 파일에 서버를 적는 길이 없다. 프로젝트 `.claude/agents/` 의 정의는 폴더를 대화 세션에서 신뢰한 적이 있어야 하고 `-p` 의 자동 신뢰는 치지 않는다(같은 문서). `--agents` 로 넘긴 정의는 신뢰 확인 없이 붙는다.
   ```
   == 기본          본: context7, playwright      에이전트: cdt
   == 격리          본: claude_ai_Claude_Docs     에이전트: cdt
   ```
   `--agents` 정의의 서버(cdt)는 그 에이전트에만 있었다. 격리해도 같다.
2. **정의 안의 `${변수}` 는 펼쳐지지 않는다.** `.mcp.json` 은 `${VAR}` 를 펼친다고 문서에 있어 같을 줄 알았다.
   ```
   npx              → cdt
   ${WU_NPX:-npx}   → 없음
   ${WU_NPX}        → 없음
   env 칸에 ${WU_SECRET}:  mcp__probe__seen_WUSECRET     (값이 아니라 글자 그대로)
   ```
   (probe 는 환경 변수 값을 도구 이름에 넣는 시험용 서버다.) 그래서 정의에 `${FIGMA_API_KEY}` 를 적는 설계는 버렸다.
3. **서버는 claude 를 띄운 프로세스의 환경 변수를 물려받는다.**
   ```
   물려받기(env 칸 없음): mcp__probe__seen_abc123
   물려받기 + 격리:       mcp__probe__seen_abc123
   ```
   키는 정의에 쓰지 않고, 컴퓨터마다 그 OS 방식으로 `FIGMA_API_KEY` 를 두면 된다.
4. **세션 서버와 이름이 같으면 에이전트가 둘을 다 받는다.**
   ```
   이름 playwright         → 시험 서버 도구 보임: 1 · 진짜 playwright 도구 수: 25
   이름 harness-playwright → 시험 서버 도구 보임: 1 · 진짜 playwright 도구 수: 0
   ```
   같은 이름이면 브라우저 서버가 둘 뜬다. 하네스 서버는 `harness-…` 로 이름을 따로 둔다.

만들다 겪은 것 하나 더: 격리 프로젝트에서 사람이 `harness feature preflight` 를 돌리자, `loop run` 이 검증자에게 붙일 서버를 "격리로 빠진다"(T19)며 막았다.
```
⛔ preflight 실패
   - 루프 격리(loop.headless.isolate)를 켰는데 MCP playwright 는 사용자 범위에만 있다 — …
```
격리는 `loop run` 에만 걸린다. 붙일 수 있으면(역할 준비됨) 연결로 세도록 고쳤다(`lib/mcp.sh:mcp_via_agent`).

**원인.** 하네스가 MCP 서버를 "세션이 연결해 둔 것" 으로만 다뤘다. 에이전트 단위로 붙이는 길(`--agents` 정의의 `mcpServers`)은 쓰지 않았다. 플러그인 정의로는 그 길이 막혀 있다.

**해결.** [agent-mcp.md](../design/agent-mcp.md).
- `loop run` 이 플러그인의 정의를 읽어 서버를 적은 정의를 `.harness/runs/agents.json` 에 쓰고 `--agents` 로 넘긴다(`prepare_agent_mcp`).
- 정의에는 비밀값이 없다(3). 서버 이름은 `harness-playwright` · `harness-figma`(4).
- 화면 확인은 사용자가 그 MCP 를 어느 범위에든 설정해 둔 때만 붙인다 — 설치하지 않은 컴퓨터에서 비싼 화면 확인이 갑자기 늘지 않게. Figma 는 키가 환경에 있을 때만.

**버린 방법.**

| 방법 | 버린 이유 |
|---|---|
| 플러그인 정의에 `mcpServers` | 플러그인 에이전트는 무시한다(1) |
| 프로젝트 `.claude/agents/` 에 정의를 복사 | 대화 세션에서 그 폴더를 신뢰한 적이 있어야 한다. 새 프로젝트 · CI 에서 깨진다 |
| 정의에 `${FIGMA_API_KEY}` | 펼쳐지지 않는다(2) |
| 하네스가 키를 읽어 정의에 쓴다 | 파일 · 명령줄에 비밀값이 남는다 |
| macOS 키체인에서 하네스가 읽는다 | 다른 OS 에서 깨진다(사용자 지적) |
| 사용자 범위에 Figma 를 다시 켠다 | 모든 세션에 다시 실린다 — 정리한 까닭을 되돌린다 |

**확인.** `test_loop_run_attaches_mcp_only_to_agents_that_use_it`, 가드 변이 M39 ~ M43. 실제 세션(격리, 하네스가 만든 정의 파일):
```
본: claude_ai_Claude_Docs
검증자: harness-playwright
```
네이티브 Windows 에서 `npx` 를 띄우는 것은 확인하지 못했다.

**배운 점.**
- 같은 이름의 설정(`.mcp.json` 의 `${VAR}`)이 다른 자리(`--agents`)에서도 같게 동작한다고 가정하지 않는다 — 시험용 서버로 바로 볼 수 있다.
- "도구를 거른다" 와 "도구를 붙인다" 는 다른 일이다. 거르는 쪽만 있으면 바깥 설정이 바뀔 때 조용히 깨진다.
