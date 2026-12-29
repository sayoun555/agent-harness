# 기능 상세 설계: sandbox-browser

상태: 구현됨(0.3.32). 실제 Claude Code(2.1.356) 샌드박스 안의 시험이 서버에 붙고(4/4) 감싼 MCP 가 localhost 만 여는 것을 확인했다(2026-12-29). 전체 loop run 으로는 아직이다.

설명: macOS 샌드박스 루프에서 Playwright 브라우저만 샌드박스 밖, 하네스가 쓴 좁은 Seatbelt 프로필 안에 띄운다. e2e 시험은 원격 연결로 붙고, 검증자의 화면 확인 MCP 도 같은 프로필로 감싼다.
근거: [연구 sandbox-mitigations S01 · S02](../research/sandbox-mitigations/README.md) · [T13](../troubleshooting/T13-macos-sandbox-chromium-and-file-watch.md) · 흐름: [workflows/sandbox-browser.md](../workflows/sandbox-browser.md)

## 목표

- e2e 가 인수 기준인 기능을 macOS 샌드박스 루프에서 끝낼 수 있게 한다. 지금은 Chromium · WebKit 이 Mach 서비스 등록 거부로 뜨지 않아 모두 실패한다(T13, S01 실험 1).
- 밖에 두는 것은 브라우저 하나다. 시험 코드 · 개발 서버는 샌드박스 안 그대로다.
- 검증자의 화면 확인 MCP 가 아무 주소에나 가는 길을 닫는다(S02).
- 모델을 더 부르지 않는다. 토큰 증가 0(지시문 · 프롬프트를 바꾸지 않는다).

## 요구와 인수 기준

| # | 요구 | 인수 기준 |
|---|---|---|
| R1 | macOS 샌드박스 루프의 e2e 가 브라우저를 쓴다 | 설정 env 에 `PW_TEST_CONNECT_WS_ENDPOINT=ws://127.0.0.1:<포트>/<32 hex>`, 그 주소로 서버가 뜬다 |
| R2 | 브라우저는 좁힌 격리 안이다 | 프로필에 바깥 통신 · 쓰기 · denyRead · 앱 열기 막음, 유닉스 소켓 허용 없음 |
| R3 | 서버 코드는 샌드박스 안에서 고칠 수 없는 곳 | 하네스 캐시의 같은 판. 캐시가 `allowWrite` 안이면 쓰지 않는다 |
| R4 | 못 띄우면 모델을 부르지 않는다 | 종료 1, claude 호출 없음, 까닭 한 줄 |
| R5 | 실행이 끝나면 서버를 내린다 | 실행 뒤 서버 pid 없음 |
| R6 | 화면 확인 MCP 를 같은 프로필로 | `npx @playwright/mcp` 정의 → `sandbox-exec` + 캐시 cli.js + `--isolated --no-sandbox --output-dir` |
| R7 | 다른 모양 · 끔 · 설치 전은 알린다 | 사전 점검 notes 에 까닭, 막지 않는다 |
| R8 | 끌 수 있다 | `loop.headless.sandbox.browserServer: false` 면 서버 · MCP 감싸기 모두 없음 |

## 현재 코드

- `lib/sandbox.sh:sandbox_platform_notes` 가 macOS 에서 Playwright 설정을 보면 "샌드박스를 끄고 돌린다" 고 알리기만 했다.
- `commands/loop.sh:prepare_agent_mcp` 가 검증자 정의에 `npx -y @playwright/mcp@latest` 를 붙인다(agent-mcp). 샌드박스와 상관없이 제한 없이 돈다.

## 구성 요소

| 무엇 | 어디 |
|---|---|
| 조건 · 판 · 문제 | `lib/sandbox_browser.sh:browser_server_wanted` · `browser_server_version` · `browser_server_problem` |
| 프로필 | `browser_server_profile` · `browser_profile_write` |
| 주소 | `browser_server_plan` → `commands/loop.sh:loop_settings_json` |
| 서버 | `browser_server_install` · `browser_server_start` · `browser_server_stop` ← `run_once` |
| MCP 감싸기 | `browser_mcp_wrap_definition` · `browser_mcp_wrap_defs` · `browser_mcp_install` ← `prepare_agent_mcp` · `run_once` |
| 알림 | `lib/sandbox.sh:sandbox_platform_notes` · `commands/feature/prepare.sh:check_sandbox_ready` |

## 인터페이스

| 이름 | 종류 | 값 · 기본 |
|---|---|---|
| `loop.headless.sandbox.browserServer` | 설정 · bool | `true`. false 면 R8 |
| `PW_TEST_CONNECT_WS_ENDPOINT` | `--settings` env | `ws://127.0.0.1:<포트>/<32 hex>` — Playwright Test 가 읽는다 |
| `HARNESS_BROWSER_SERVER_DIR` | 환경 · 시험 틈 | 캐시 폴더. 기본 `${XDG_CACHE_HOME:-~/.cache}/agent-harness/browser-server` |
| `HARNESS_SANDBOX_EXEC` | 환경 · 시험 틈 | 기본 `/usr/bin/sandbox-exec`(T31 에서 만든 틈) |
| `.harness/runs/browser-server.log` | 파일 | 서버 출력(주소의 비밀 경로가 든다 — 샌드박스 안의 모델은 이미 env 로 안다) |

종료 코드: 서버 · MCP 를 못 받거나 못 띄우면 `EXIT_CONFIG`(1).

## 데이터

| 위치 | 내용 |
|---|---|
| `<캐시>/browser.sb` | 프로필, 실행마다 다시 쓴다 |
| `<캐시>/<판>/node_modules/playwright-core` | 서버 코드, 판마다 |
| `<캐시>/mcp/<판>/node_modules/@playwright/mcp` · `<캐시>/mcp/current` | MCP 코드 · 쓰는 판 링크 |

저장소 · 원장 · trace 에는 새 칸이 없다.

## 연산 명세

**규칙.**
- 판: Playwright 설정 폴더 → 저장소 뿌리로 올라가며 처음 만난 `node_modules/playwright-core/package.json` 의 `version`. 모양 `^[0-9][0-9A-Za-z.+-]*$` 밖이면 문제.
- 캐시 검사: `allowWrite` 의 각 항목을 절대 경로로(`~` → 홈, 상대 → 저장소 뿌리) 바꿔, 캐시 경로가 그 아래면 문제.
- 서버 대기: 0.5초마다 40번(20초). 프로세스가 죽으면 바로 실패.
- 지킴이: 2초마다 loop run · 서버가 살아 있는지 보고, loop run 이 없으면 서버를 내린다.
- MCP 감싸기: `command == "npx"` 이고 인자 가운데 `^@playwright/mcp(@[^ ]+)?$` 가 정확히 하나일 때만. `-y` · `--yes` · 패키지 인자는 빼고 나머지는 순서대로 둔다.
- MCP 판: `npm view @playwright/mcp version`. 실패하면 `current` 가 가리키는 판.

| 경우 | 입력 | 결과 |
|---|---|---|
| 정상 | macOS · 샌드박스 · 설정 · 설치 1.2.3 | 서버 1.2.3, env 주소, 끝나면 내림 |
| 경계 | `browserServer: false` | 서버 없음, env 없음, 예전 안내 + 까닭 |
| 경계 | 캐시가 `allowWrite` 안 | 서버 없음, "서버 코드를 고칠 수 있다" |
| 오류 | 설치 전 | 서버 없음, "playwright-core 가 없다" |
| 오류 | 서버가 안 뜸(EADDRINUSE) | 종료 1, 모델 호출 없음 |
| 정상 | MCP `npx -y @playwright/mcp@latest` | 감쌈 |
| 경계 | MCP `bunx @playwright/mcp` | 그대로, notes 에 "감싸지 않았다" |
| 오류 | MCP 코드를 못 받음 | 종료 1, 모델 호출 없음 |

## 처리 흐름

`cmd_run` → `prepare_agent_mcp`(감싸기) → `ready_or_exit`(사전 점검 notes) → `claude_command`(주소) → `run_once`: MCP 받기 → 서버 띄우기 → claude → 서버 내리기. 동시성: 한 loop run 에 서버 하나, 병렬 구현자는 같은 서버에 각자 연결한다(서버가 연결마다 브라우저를 띄운다). 트랜잭션 · 원장은 건드리지 않는다.

## 오류 처리

| 상황 | 결과 |
|---|---|
| 서버 코드 받기 실패 | 종료 1 "서버 코드(playwright-core@판)를 받지 못했다" |
| 이 판의 Chromium 없음 | 종료 1 "… npx playwright install chromium" |
| 20초 안에 안 뜸 | 종료 1, 로그 끝 세 줄 |
| MCP 받기 실패 | 종료 1 "화면 확인 MCP(@playwright/mcp)를 하네스 캐시에 받지 못했다" |
| loop run 이 죽음 | 지킴이가 서버를 내린다 |

## 화면·상태

없음 — CLI 기능이다. 사람이 보는 것은 사전 점검 notes 한 줄과 `🌐 loop: 브라우저 서버를 띄웠다 …` 한 줄이다.

## 설계 결정

| 결정 | 이유 | 버린 선택지 |
|---|---|---|
| 브라우저만 밖, 원격 연결 | 시험 코드는 샌드박스 안에 남는다. 실측 4/4(S01 실험 5) | e2e 명령을 `excludedCommands` — 게이트 전체가 밖(T13) |
| 기본 허용 + 막을 것 나열 | 기본 거부 + Mach 막음은 브라우저가 멈췄다(S01 실험 3 b) | srt 의 통신만 막는 모드 — 실패(실험 2) |
| 쓰기는 사용자 임시 폴더만 | 그것만으로 Chromium · WebKit 이 떴다(이 기능을 만들며 잰 값). `/opt/homebrew` 쓰기를 막는다 | 홈 밖 전부 — `/opt/homebrew` 가 열린다 |
| 유닉스 소켓 막음 | 연 프로필은 Docker 소켓으로 200(S01 실험 4) | 열기 |
| 서버 코드는 캐시의 같은 판 | 저장소 `node_modules` 는 샌드박스 안에서 고칠 수 있다. 원격 연결은 판이 맞아야 한다 | 저장소의 `npx playwright run-server` |
| 주소를 미리 정함 | `--settings` 는 claude 전에 정해진다 | `--port 0` 후 알림 — 설정을 다시 만들 길이 없다 |
| 못 띄우면 모델 전 멈춤 | 띄우지 않고 돌면 e2e 가 모두 실패해 토큰만 쓴다 | 경고만 하고 진행 |
| MCP 에 `--no-sandbox --isolated --output-dir` | 셋 없이는 화면이 죽거나 쓰기가 막혔다(실측) | 감싸지 않기 — 바깥 주소가 열렸다 |
| MCP 는 정해진 모양만 감쌈 | 다른 실행기의 인자 뜻을 하네스가 모른다 | 무엇이든 감싸기 |
| Linux 는 쓰지 않음 | bubblewrap 안에서 Chromium 이 떴다(S07) | 같은 길 — 필요 없다 |

## 검증 계획

| 요구 | 확인 |
|---|---|
| R1 · R2 · R3 · R5 · R8 | `test_sandbox_browser_server_runs_browser_outside_with_narrow_profile` |
| R3 · R4 · R7 | `test_sandbox_browser_server_problems_stop_before_model` |
| R6 · R7 · R4 | `test_sandbox_wraps_browser_mcp_in_narrow_profile` |
| R1 · R2 실제 | 하네스 함수 + 실제 sandbox-exec + sandbox-runtime 안의 Playwright Test 4/4(워크플로우 문서 실제 예시) |
| R6 실제 | 감싼 정의를 MCP 프로토콜로: localhost 됨 · example.com 막힘 · 캡처 됨 |
| R1 Claude Code | `claude -p --settings <루프와 같은 샌드박스 설정>` 의 Bash 로 `npx playwright test` 4/4 · 바깥 blocked, 감싼 MCP 로 localhost OK · example.com 막힘(Haiku, 약 0.016 USD). 전체 loop run 은 남음 |

## 구현 순서

1. 프로필 · 판 · 문제(`sandbox_browser.sh`) → 2. 주소 · settings env → 3. 서버 시작 · 끝 → 4. 사전 점검 notes → 5. MCP 감싸기 · 받기 → 6. 시험 · 문서.

## 하지 않는 것

- 브라우저 프로필의 Mach 조회 좁히기 — 필요한 이름을 다 모으지 못했다(S01 남는 위험).
- 브라우저에 샌드박스 허용 주소(CDN 등) 열기 — Seatbelt 는 이름으로 가를 수 없다.
- Linux 의 MCP 감싸기 — 시험하지 않았다.
