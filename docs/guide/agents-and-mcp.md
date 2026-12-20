# 전용 에이전트와 MCP

[안내 목차](README.md) · [기능 목록](../../README.md)

## 부품

### `mcp`

프리셋이 권하는 MCP 의 연결 여부 확인 (설치하지 않음)

### `agents/`

하네스 전용 서브에이전트 정의(명령 실행 · 구현 · 검증 · Figma 구현 · Figma 검증). 도구를 필요한 것만 가져 시작 토큰이 기본 에이전트의 약 1/5~1/4

## MCP

프리셋이 "있으면 검증이 강해지는 MCP" 를 적어 둔다. 지금은 Next.js 프리셋의 Playwright 하나다.
하네스는 `init` 과 루프 사전 점검에서 연결 여부만 확인하고, **설치하지 않는다.** MCP 는 외부 코드를 실행하고 자격 증명이 필요할 때가 많아서다.

| 상태 | 루프에서 |
|---|---|
| 연결됨 | 검증자에게 "그 MCP 로 실제 화면을 확인하라" 는 지시가 붙는다 |
| 없음·인증 필요 | 지시 없이 그대로 돈다. 요약에 설치 명령이 제안으로 나온다 |

`claude mcp list` 가 서버마다 상태를 점검해 몇 초 걸리므로, 편집할 때마다 부르지 않는다. 권하는 MCP 가 없는 프리셋에서는 아예 부르지 않는다.

```bash
.harness/bin/harness mcp
```

## 에이전트별 MCP — 쓰는 에이전트에게만 붙인다

`loop run` 은 MCP 서버를 그것을 쓰는 에이전트에게만 붙인다(설계: [agent-mcp.md](../design/agent-mcp.md), 기본 켜짐 `loop.headless.agentMcp.enabled`).

| 에이전트 | 붙는 서버 | 붙는 조건 |
|---|---|---|
| 화면 확인 검증자 | `harness-playwright` | 프로젝트가 화면 확인을 권하고, 이 사용자가 playwright MCP 를 어느 범위에든 설정해 뒀고, `npx` 가 있다 |
| Figma 구현자 · 검증자 | `harness-figma` | 이 컴퓨터 환경에 `FIGMA_API_KEY` 가 있고, `npx` 가 있다 |
| 그 밖(구현자 · 검증자 · 실행기 · 본 세션) | 없음 | — |

- **어떻게:** `loop run` 이 플러그인의 정의(`agents/*.md`)를 읽어, 서버를 적은 정의를 `.harness/runs/agents.json` 에 쓰고 `claude --agents` 로 넘긴다. 플러그인 에이전트는 정의 안의 서버를 무시해서(공식 문서) 이렇게 다시 넘긴다.
- **왜:** 서버가 본 세션 · 다른 에이전트에 실리지 않는다. 루프 격리를 켜도 빠지지 않는다(T19 가 루프에서는 생기지 않는다). 컴퓨터마다의 사용자 MCP 설정에 기대지 않는다 — 다른 컴퓨터에서도 node(`npx`)와 키만 있으면 된다.
- **이름이 `harness-…` 인 까닭:** 세션에 같은 이름의 서버가 있으면 에이전트가 둘을 다 받았다(실측, T21).
- **대화 세션(스킬)으로 돌리는 루프**는 `--agents` 를 넘길 수 없어 예전처럼 세션의 MCP 를 쓴다.
- **끄기:** `loop.headless.agentMcp.enabled` 를 `false` 로. 이 컴퓨터에서 `npx` 로 띄우지 못하면(사전 점검이 알린다) `loop.headless.agentMcp.<browser|figma>.definition` 을 그 컴퓨터에서 도는 명령으로 바꾼다.

### Figma 키 두는 곳 — 컴퓨터마다

하네스는 키를 저장하지도 출력하지도 않는다. 서버가 `loop run` 을 띄운 셸의 환경 변수 `FIGMA_API_KEY` 를 물려받는다(실측, T21). 정의 파일에 `${FIGMA_API_KEY}` 를 적어도 펼쳐지지 않는다.

| 컴퓨터 | 예 |
|---|---|
| macOS | 키체인에 넣고(`security add-generic-password -a "$USER" -s figma-api-key -w`), `~/.zprofile` 에 `export FIGMA_API_KEY="$(security find-generic-password -s figma-api-key -w)"` |
| Linux | `secret-tool store --label=figma service figma` 로 넣고, `~/.profile` 에 `export FIGMA_API_KEY="$(secret-tool lookup service figma)"`. 없으면 `~/.profile` 에 직접(파일 권한 600) |
| Windows | 사용자 환경 변수: PowerShell `[Environment]::SetEnvironmentVariable('FIGMA_API_KEY', '<키>', 'User')` 뒤 새 터미널 |
| CI | 저장소 비밀값을 작업의 `env: FIGMA_API_KEY: ${{ secrets.FIGMA_API_KEY }}` 로 |

- cron 으로 돌리면 셸 설정을 읽지 않을 수 있다 — cron 줄에서 직접 내보내거나 `loop schedule` 이 내는 줄 앞에 붙인다.
- **확인하지 못한 것:** 네이티브 Windows 에서 `npx` 를 그대로 띄울 수 있는지. 이 저장소에서 돌려 보지 못했다. 안 되면 사전 점검이 "npx 가 필요한데 이 컴퓨터에 없다" 를 내거나 서버가 뜨지 않는다 — 그때는 `definition.command` 를 그 컴퓨터에 맞게 바꾼다.

## 운용 가이드 — 서브에이전트 비용

서브에이전트는 시작할 때 세션의 CLAUDE.md, 메모리, 켜진 플러그인·MCP 의 스킬과 도구 목록을 모두 싣는다. 기능마다 구현·검증 에이전트를 띄우므로 이 비용이 기능 수만큼 곱해진다.

- **하네스 전용 에이전트 정의를 쓴다.** 플러그인의 `agents/` 에 명령 실행·구현·검증용 정의가 있다. 도구를 필요한 것만 가져서 켜진 플러그인·MCP 의 스킬과 도구 목록이 실리지 않는다. 플러그인을 이 프로젝트에서 켜면 루프가 알아서 쓴다. 실측(플러그인 5개 · MCP 18개 환경, 빈 지시):

  | 서브에이전트 | 시작 토큰 |
  |---|---|
  | 기본(general-purpose) | 21,701 |
  | `agent-harness:harness-implementer` | 4,065 |
  | `agent-harness:harness-reviewer` | 3,511 |
  | `agent-harness:harness-figma-implementer` | 5,781 |
  | `agent-harness:harness-figma-reviewer` | 5,178 |

  실제 루프(같은 환경, 작은 기능 하나, 한 바퀴에 통과)에서 서브에이전트 토큰 합계는 기본 에이전트 약 44만~47만, 전용 정의 약 21만이었다.
  화면 확인 검증자(`agent-harness:harness-browser-reviewer`, Playwright MCP 만)를 더할 때 같은 방식으로 다시 쟀다(2026-12-02, MCP 9개 환경, 같은 도구 목록을 `--agents` 로): 검증자 도구만 5,141 · 그 위에 Playwright 12,138 · 도구 지정 없음(켜진 MCP 를 모두 물려받음) 24,120. Playwright 도구 목록이 약 7천 토큰이라, 화면 확인이 필요한 검증에만 그 MCP 를 준다.
  Figma 링크가 있는 기능은 Figma MCP 를 가진 정의로 띄운다. 조건은 셋이다: 플러그인이 켜져 있다 · 그 기능에 Figma 링크가 있다 · 정의가 아는 이름(`figma`, `plugin:figma:figma`)의 Figma MCP 가 연결돼 있다. 하나라도 빠지면 그 기능만 기본 에이전트로 띄운다.
  프로젝트 CLAUDE.md 는 그대로 실린다. 검증자가 MCP 로 화면을 봐야 하면(검증 지시에 Playwright 안내가 붙으면) 그 MCP 만 가진 화면 확인 검증자로 띄운다 — 경량 모드의 묶음 검증도 같다. 조건: 지시가 붙는 연결된 MCP 가 모두 그 정의가 가진 것(`playwright`, `plugin:playwright:playwright`)일 때. 다른 MCP 의 지시도 붙거나, Figma 화면이면서 화면 확인도 필요한 기능은 두 MCP 를 다 가진 정의가 없어 기본 에이전트로 띄운다.
- **대상 저장소에서 연 세션으로 작업한다.** 다른 저장소에서 연 세션이면 그 저장소의 CLAUDE.md·메모리가 모든 서브에이전트에 실린다. 플러그인이 대상 프로젝트에만 켜져 있으면 그 세션에는 전용 에이전트가 없고(루프가 기본 에이전트로 바꾼다), Workflow 도구가 프로젝트 안의 워크플로우 사본을 거부한다(그때는 루프 없이 스킬 2B 로).
- **하네스를 고치는 저장소를 현장에서 그대로 쓰지 않는다.** 프로젝트의 `.harness/bin/harness` 는 그것을 마지막으로 쓴 하네스를 실행한다 — 플러그인이 켜진 세션이면 플러그인 캐시(버전 폴더), init · 설치 스크립트로 썼으면 그 폴더다. git 훅은 init 한 폴더의 것이다. 하네스를 고치는 클론을 가리키면 돌고 있는 루프 · 훅이 수정 중인 코드로 돈다. 현장은 설치 스크립트가 받는 `~/.agent-harness` 와 플러그인을 쓰고, 하네스 개발은 별도 클론 · 워크트리에서 한다.
- **이 프로젝트에서 쓰지 않는 플러그인·MCP 는 끈다.** 전역으로 켠 것은 `/plugin` 에서 프로젝트 범위로 옮긴다. `claude mcp list` 로 확인한다.
- **서브에이전트는 한 번 쓰고 버린다.** 시도마다 새 구현자, 검증마다 새 검증자. 끝난 에이전트에 후속 지시를 이어 붙이면 앞 맥락이 쌓여 비용이 늘고 판단이 흐려진다. 표준 프롬프트 머리에 "기능 · 시도 N · 구현|검증 전용" 이 찍힌다.
- **서브에이전트 프롬프트는 한 줄이다.** `harness prompt implement|review ID` 를 실행하라고만 한다. 경위 설명·사용자 발언·스펙 전문을 붙이지 않는다. 표준 프롬프트가 읽을 설계 문서와 절만 가리킨다.
- **기능을 작게 나눈다.** 설계 검사가 요구를 많이 맡은 기능을 경고한다(`design.maxRequirementsPerFeature`).
- **실행기는 가벼운 모델로.** 실행기(runner)는 구현 · 검증보다 훨씬 자주 뜬다(기능 하나에 명령 여러 개). 기본으로 `haiku` 로 띄운다(`loop.models.runner`, 위 "모델").
