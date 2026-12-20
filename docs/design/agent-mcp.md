# 기능 상세 설계: agent-mcp

설명: `loop run` 이 MCP 서버를 그것을 쓰는 에이전트에게만 붙인다 — 화면 확인 검증자에게 Playwright, Figma 구현자 · 검증자에게 Figma. 본 세션과 다른 에이전트에는 붙지 않는다.
쓰는 법: [guide/agents-and-mcp.md](../guide/agents-and-mcp.md) "에이전트별 MCP" · 실측: [T21](../troubleshooting/T21-agent-scoped-mcp.md)

## 목표

- 서버는 쓰는 에이전트에게만. 본 세션 · 구현자 · 검증자 · 실행기에는 없다.
- 루프 격리(`--setting-sources project,local`)를 켜도 빠지지 않는다.
- 컴퓨터마다의 사용자 MCP 설정에 기대지 않는다. 다른 컴퓨터에서는 node(`npx`)와 (Figma 면) 키만 있으면 된다.
- 비밀값을 하네스가 저장 · 출력하지 않는다.
- 예전에 사람이 고른 것을 바꾸지 않는다: 화면 확인은 그 MCP 를 설정해 둔 사용자에게만.
- 기대는 것: 플러그인 정의 `agents/harness-browser-reviewer.md` · `harness-figma-implementer.md` · `harness-figma-reviewer.md`, 루프가 정의 이름을 고르는 `lib/agents.sh:plugin_agents_json`, MCP 상태 `lib/mcp.sh:mcp_status_json`.

## 요구와 인수 기준

| 요구 ID | 내용 | 인수 기준 |
|---|---|---|
| R1 | 사용자: "피그마를 사용하는 에이전트에게는 저게 붙도록 해야지, 버셀도 마찬가지고, 그 외에는 안 붙고" | 실제 세션에서 화면 확인 검증자만 `harness-playwright` 도구를 갖고, 본 세션은 갖지 않는다(아래 확인 결과) |
| R2 | 사용자: "다른 컴퓨터 환경도 생각해야 하는데" | 정의에 비밀값 · 컴퓨터 경로가 없다. 키는 환경 변수 하나로, 명령은 설정으로 바꿀 수 있다 |
| R3 | 격리해도 화면 확인이 빠지지 않는다(T19) | 격리 + 사용자 범위 playwright 만 있는 프로젝트에서 사전 점검이 막지 않고 `connected via harness-playwright` |
| R4 | 붙일 수 없는 컴퓨터는 알린다 | 명령이 없으면 사전 점검 안내, Figma 키가 없으면 Figma 안내에 키 이름 |

Vercel 은 범위 밖이다 — 하네스 루프에 Vercel 을 쓰는 에이전트가 없고, Vercel 플러그인은 세션 단위 훅 · 스킬이라 에이전트 단위로 붙일 수 없다(사용자 설정에서 그것을 쓰는 프로젝트 하나에만 켬).

## 현재 코드

- 전용 정의의 `tools` 가 MCP 도구를 거른다(다른 에이전트는 못 쓴다). 서버를 연결하는 것은 세션이다 — 사용자가 전역으로 켜 둔 서버에 기댔다.
- 격리하면 사용자 범위 서버가 빠져 화면 확인이 빠졌다(T19 — 사전 점검이 막도록 고쳤지만 붙이지는 못했다).

## 구성 요소

| 무엇 | 어디 |
|---|---|
| 서버 정의 · 필요한 환경 변수 | `presets/_defaults.json` 의 `loop.headless.agentMcp` |
| 역할마다 붙일 수 있나 | `lib/agents.sh:agent_mcp_role_state` · `browser_mcp_wanted` · `mcp_configured_anywhere` |
| 정의 만들기 | `lib/agents.sh:agent_mcp_defs_json` · `frontmatter_value` |
| 넘기기 | `commands/loop.sh:prepare_agent_mcp` · `claude_command` |
| 이름 고르기 · 연결로 세기 | `lib/agents.sh:plugin_agents_json` · `figma_mcp_connected`, `lib/mcp.sh:mcp_via_agent` |
| 안내 | `commands/feature/prepare.sh:note_agent_mcp_gaps`, `lib/agents.sh:figma_mcp_notice` |

## 인터페이스

### 설정 `loop.headless.agentMcp`

| 필드 | 타입 | 기본 | 뜻 |
|---|---|---|---|
| `enabled` | bool | true | false 면 예전처럼 세션의 MCP 를 쓴다 |
| `browser.server` · `figma.server` | 문자열 `[a-z0-9-]+` | `harness-playwright` · `harness-figma` | 정의 안 서버 이름. 세션 서버와 다르게 둔다 |
| `<역할>.definition` | 객체 | stdio · `npx -y @playwright/mcp@latest` / `npx -y figma-developer-mcp --stdio` | `.mcp.json` 한 항목과 같은 모양. 비밀값을 넣지 않는다 |
| `<역할>.requiresEnv` | 배열 | `[]` / `["FIGMA_API_KEY"]` | 모두 있어야 붙인다. 서버가 그 값을 물려받는다 |

### 환경 변수

- `HARNESS_AGENT_DEFS` — `prepare_agent_mcp` 가 내보낸다. 이 셸의 사전 점검과 세션 안의 사전 점검(물려받음)이 같은 파일로 이름 · 연결을 센다.

### 시그니처

```bash
agent_mcp_role_state <browser|figma>   # → ready | off | not-wanted | no-command:<명령> | no-env:<변수>
agent_mcp_defs_json <역할…>            # → {"<정의 이름>": {description, prompt, tools, mcpServers}}
agent_def_has <정의 이름>              # → HARNESS_AGENT_DEFS 에 있으면 0
mcp_via_agent <권하는 MCP 이름>         # → 에이전트에 붙으면 서버 이름, 아니면 빈 출력
```

## 데이터

`.harness/runs/agents.json`(gitignore) — 실행마다 다시 쓴다. 비밀값이 없다(시험이 키 값이 없음을 본다).

## 연산 명세

### 붙일 수 있나 (`agent_mcp_role_state`)

규칙: enabled → 서버 이름 모양 → (browser 면) 프로젝트가 화면 확인을 권하고 사용자가 그 MCP 를 어느 범위에든 설정 → 명령이 PATH 에 있음 → requiresEnv 가 모두 비어 있지 않음.

| 경우 | 입력 | 결과 |
|---|---|---|
| 정상 | playwright 권함 · 사용자 범위에 설정 · npx 있음 | ready |
| 경계 | 권하지만 설정한 범위가 없음 | not-wanted — 예전처럼 화면 확인 없음 |
| 오류 | 명령 `no-such-mcp-launcher` | no-command:no-such-mcp-launcher — 안내 |
| 오류 | Figma, 키 없음 | no-env:FIGMA_API_KEY — Figma 안내에 키 이름 |

### 정의 만들기 (`agent_mcp_defs_json`)

- 플러그인 정의의 머리말 `description` · `tools` 와 본문을 쓴다. `tools` 의 `mcp__…` 는 모두 빼고 `mcp__<server>` 하나를 더한다.
- 정의마다 `mcpServers: [{<server>: <definition>}]`.

| 경우 | 기대 |
|---|---|
| browser 만 | `harness-browser-reviewer` 하나, 도구 `Bash · Read · Grep · Glob · mcp__harness-playwright` |
| browser + figma | 정의 셋, Figma 구현자는 `Edit · Write` 포함 |
| 키가 있어도 | 정의 · 출력에 키 값이 없다 |

### 연결로 세기 (`mcp_via_agent`)

- 정의 파일에 화면 확인 검증자가 있으면, 또는 격리했고 `loop run` 이 붙일 수 있으면 → 연결(`via`). 격리는 `loop run` 에만 걸리므로 사람이 돌린 사전 점검도 그렇게 센다 — 아니면 붙일 서버를 "격리로 빠진다" 고 잘못 막았다(만들다 겪음, T21).

## 처리 흐름

```
loop run → prepare_agent_mcp(역할마다 상태 → agents.json, HARNESS_AGENT_DEFS)
        → 사전 점검(같은 파일로 이름 · 연결) → claude --agents agents.json …
        → 워크플로우: 화면 확인 · Figma 기능만 그 정의로 띄운다(이름은 사전 점검이 준다)
```

## 오류 처리

| 상황 | 알아채는 법 | 다음 |
|---|---|---|
| 명령이 없다 | `command -v` 실패 | 붙이지 않고 사전 점검 안내, 세션 MCP |
| 키가 없다 | 환경 변수가 비었다 | Figma 정의 없음, Figma 안내에 키 이름 |
| 서버가 뜨지 못한다(인증 · 내려받기 실패) | 에이전트에 도구가 없다 | 검증자 · 구현자가 확인하지 못함을 대조표 · 판단 요청으로 — 하네스가 미리 알 수 없다 |
| 대화 세션(스킬)으로 돌림 | `HARNESS_AGENT_DEFS` 없음 | 예전처럼 세션 MCP |

## 화면·상태

사전 점검의 MCP 줄: `✅ MCP playwright: 화면 확인 검증자에게만 붙인다(harness-playwright, loop run)`.

## 설계 결정

| 선택 | 이유 | 버린 선택지 |
|---|---|---|
| `--agents` 로 정의를 넘긴다 | 그 에이전트에만 붙고, 플래그라 격리해도 남고, 신뢰 확인이 없다(공식 문서) | 플러그인 정의에 `mcpServers` — 플러그인 에이전트는 무시한다. 프로젝트 `.claude/agents/` — 폴더를 대화 세션에서 신뢰한 적이 있어야 하고 `-p` 의 자동 신뢰는 치지 않는다 |
| 키는 환경에서 물려받는다 | 실측으로 물려받았다. OS 마다 키를 두는 법이 달라도 변수 하나로 닿는다 | 정의에 `${변수}` — 펼쳐지지 않았다. 하네스가 키를 읽어 정의에 쓰기 — 파일 · 명령줄에 비밀값이 남는다. macOS 키체인을 하네스가 읽기 — 다른 OS 에서 깨진다 |
| 서버 이름 `harness-…` | 세션 서버와 같은 이름이면 에이전트가 둘을 다 받았다(브라우저 둘) | 같은 이름 |
| 화면 확인은 설정해 둔 사용자에게만 | 설치하지 않은 컴퓨터에서 화면 확인(현장에서 opus 캐시 읽기의 83%)이 갑자기 늘지 않게 | 늘 붙이기 |
| 기본 켜짐 | 붙일 수 없으면 예전과 같다. 붙일 수 있으면 격리에서도 되고 세션이 가벼워진다 | 선택 기능(기본 꺼짐) — T19 를 그대로 두게 된다 |

## 검증 계획

| 요구 | 확인 |
|---|---|
| R1 | 실제 세션(아래), `test_loop_run_attaches_mcp_only_to_agents_that_use_it` |
| R2 | 같은 시험 — 키 값이 정의 · 출력에 없다, 명령을 바꾸면 안내 · 넘기지 않음. 네이티브 Windows 는 확인하지 못함 |
| R3 | 같은 시험의 격리 부분 · 가드 변이 M43 |
| R4 | 같은 시험의 명령 없음 부분 · M41 |

## 구현 순서

1. 실측(T21) → 2. 설정 · 상태 · 정의 만들기 → 3. `loop run` 연결 · 이름 고르기 · 연결로 세기 → 4. 시험 · 변이 M39 ~ M43 → 5. 실제 세션 확인.

## 하지 않는 것

- 대화 세션(스킬) 루프의 에이전트에 붙이기 — `--agents` 를 넘길 자리가 없다.
- Figma 와 화면 확인이 함께 필요한 기능에 두 서버를 가진 정의 — 예전처럼 기본 에이전트.
- Vercel — 위 "요구" 의 끝.

## 확인 결과 (구현 뒤)

- 시험 · 변이 M39 ~ M43 모두 잡힘.
- 실제 세션(격리, `loop run --dry-run` 이 만든 정의 파일): 본 세션의 MCP 는 `claude_ai_Claude_Docs` 뿐, 화면 확인 검증자는 `harness-playwright`.
