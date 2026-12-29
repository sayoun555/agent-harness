# T34. 새 라이브러리의 함수가 같은 이름의 기존 함수를 조용히 덮었다

## 배경

샌드박스 루프의 브라우저 격리(0.3.32)를 만들며 `lib/sandbox_browser.sh` 를 새로 썼다. `lib/sandbox.sh` 가 끝에서 이 파일을 source 한다.

- 새 파일에 "화면 확인 MCP 를 감쌀 때인가" 를 보는 `browser_mcp_wanted` 를 뒀다.
- `lib/agents.sh` 에는 같은 이름의 함수가 이미 있었다. 뜻은 "프로젝트가 화면 확인 MCP 를 권하고, 이 사용자가 그 MCP 를 설정해 뒀는가" 다. 에이전트별 MCP(agent-mcp)가 검증자에게 MCP 를 붙일지 정할 때 쓴다.

## 현상

관련 시험을 넓게 돌리자 하나가 떨어졌다. 새 기능의 시험들은 통과했다.

```
✗ 기대 '["harness-browser-reviewer","harness-figma-implementer","harness-figma-reviewer"]', 실제 '["harness-figma-implementer","harness-figma-reviewer"]'
✗ 기대 'connected harness-playwright', 실제 'absent null'
✗ test_loop_run_attaches_mcp_only_to_agents_that_use_it
```

샌드박스를 켜지 않은 프로젝트에서 검증자의 화면 확인 MCP 가 빠졌다.

## 조사 과정

1. **가설: 사전 점검에 더한 코드가 깨뜨렸다.** 더한 부분은 샌드박스를 켰을 때만 돈다. 이 시험은 샌드박스를 켜지 않는다. 틀린 가설.
2. **가설: 함수 이름이 겹친다.** 모든 라이브러리 · 명령의 함수 이름을 모아 겹치는 것을 찾았다.
   ```
   lib/agents.sh:165:browser_mcp_wanted() {
   lib/sandbox_browser.sh:181:browser_mcp_wanted() { sandbox_enabled && [[ "$(uname -s)" == Darwin ]] && browser_server_allowed; }
   ```
   맞았다. 나중에 source 된 새 함수가 기존 함수를 덮었다. 샌드박스를 끈 실행에서는 늘 거짓이 되어 화면 확인 MCP 를 붙이지 않았다.

## 원인

- bash 는 같은 이름의 함수를 다시 정의해도 아무 경고 없이 마지막 정의를 쓴다.
- 새 기능의 시험이 통과한 것은, 그 시험이 샌드박스를 켠 macOS 흉내라 덮인 함수도 참이었기 때문이다. 그동안 드러나지 않은 것이 아니라, 새 코드가 들어온 첫 넓은 실행에서 드러났다.

## 해결

새 함수 이름을 `browser_mcp_wrap_wanted` 로 바꾸고 부르는 곳 둘(`commands/loop.sh:prepare_agent_mcp` · `commands/feature/prepare.sh:check_sandbox_ready`)을 고쳤다.

- **왜 이름을 바꾸나:** 기존 함수는 다른 기능(agent-mcp)의 뜻을 가진다. 새 뜻에 맞는 새 이름을 준다.
- **왜 새 쪽을 바꾸나:** 기존 이름은 문서(design/agent-mcp.md)와 다른 코드가 가리킨다.

## 버린 방법

| 방법 | 버린 이유 |
|---|---|
| 새 파일을 먼저 source 해서 기존 함수가 이기게 한다 | 새 기능이 깨진다. 순서에 기대는 것은 같은 문제를 다시 만든다 |
| 이름에 파일 접두어를 붙이는 규칙을 전체에 적용 | 지금 겹침은 이것 하나다. 큰 이름 바꾸기는 이번 일의 범위를 넘는다 |

## 확인

- `test_loop_run_attaches_mcp_only_to_agents_that_use_it` 다시 통과. MCP · 에이전트 · 브라우저 관련 19개 통과.
- 함수 이름 겹침 검사(`grep -ho "^[a-z_][a-z0-9_]*()" lib/*.sh commands/*.sh commands/*/*.sh | sort | uniq -d`): 남은 겹침은 서로 다른 명령 파일의 `cmd_*` · `main` · `parse_args` 뿐이다. 이 파일들은 함께 source 되지 않는다.

## 배운 점

- 새 셸 라이브러리를 더하면, 함께 source 되는 파일들의 함수 이름 겹침부터 본다.
- 새 기능의 시험만 돌리지 않는다. 그 파일을 source 하는 명령의 시험을 넓게 함께 돌린다.
