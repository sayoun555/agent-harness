# 샌드박스 루프의 브라우저

[목차](README.md) · 바탕 흐름: [sandbox-loop.md](sandbox-loop.md) · 설계: [design/sandbox-browser.md](../design/sandbox-browser.md) · 근거: [연구 sandbox-mitigations S01 · S02](../research/sandbox-mitigations/README.md) · 경위: [T13](../troubleshooting/T13-macos-sandbox-chromium-and-file-watch.md)

## 한 줄 요약

macOS 에서 샌드박스 루프(`loop run`)를 돌리면, 하네스가 브라우저만 샌드박스 밖에 좁힌 격리로 띄운다. 좁힌 격리는 통신 localhost 만 · 쓰기 임시 폴더만 · `denyRead` 그대로다. Playwright e2e 는 그 브라우저 서버에 붙고, 검증자의 화면 확인 MCP 도 같은 격리에서 돈다. 시험 코드와 개발 서버는 샌드박스 안 그대로다.

## 그림

![샌드박스 루프의 브라우저 — 개요](img/sandbox-browser.svg)

![샌드박스 루프의 브라우저 — 자세히](img/sandbox-browser.detail.svg)

그림은 `flows/sandbox-browser.json` 에서 그린다(`harness flow render sandbox-browser`).

## 단계

1. **사람 → 켜기** → macOS · 샌드박스 켬 · `playwright.config.*` · 설치된 playwright-core. 끄려면 `loop.headless.sandbox.browserServer: false`. (사람)
2. **하네스 → 사전 점검** → 쓸 수 있으면 판을, 없으면 까닭을 알린다. 막지 않는다. `lib/sandbox.sh:sandbox_platform_notes` · `lib/sandbox_browser.sh:browser_server_problem`
3. **하네스 → 화면 확인 MCP 감싸기** → `npx @playwright/mcp` 정의를 `sandbox-exec` + 캐시의 cli.js 로 바꾼다. `commands/loop.sh:prepare_agent_mcp` · `lib/sandbox_browser.sh:browser_mcp_wrap_defs`
4. **하네스 → 주소 정하기** → 빈 포트 + 128비트 경로를 `--settings` env 의 `PW_TEST_CONNECT_WS_ENDPOINT` 로. `commands/loop.sh:claude_command` · `lib/sandbox_browser.sh:browser_server_plan`
5. **하네스 → 코드 받기 · 서버 띄우기** → 프로필 · playwright-core · @playwright/mcp 를 캐시에, 서버를 프로필 안에서. 못 띄우면 모델 전에 멈춘다. `commands/loop.sh:run_once` · `lib/sandbox_browser.sh:browser_server_start` · `browser_mcp_install`
6. **샌드박스 안 → 시험 코드 · 개발 서버** → `npx playwright test` 가 브라우저를 띄우지 않고 서버에 붙는다. (Claude Code)
7. **좁힌 격리 → 브라우저 서버** → localhost 만 열린다. `lib/sandbox_browser.sh:browser_server_profile`
8. **좁힌 격리 → 화면 확인 MCP** → 검증자가 3 의 정의로 화면을 연다. `lib/sandbox_browser.sh:browser_mcp_wrap_definition`
9. **하네스 → 서버 내리기** → claude 가 끝나면 내린다. loop run 이 죽으면 지킴이가 내린다. `lib/sandbox_browser.sh:browser_server_stop`

## 코드 단위 — 무엇을 왜

### `lib/sandbox_browser.sh:browser_server_wanted` · `browser_server_allowed`

- **하는 일:** 샌드박스 켬 · `uname -s` 가 Darwin · `browserServer` 가 false 아님 · 저장소 깊이 3 에 `playwright.config.*`.
- **왜 macOS 만:** Linux 의 bubblewrap 안에서는 Chromium · WebKit 이 그대로 떴다(S07). 거기서는 서버가 필요 없다.
- **왜 `== false` 로 보나:** jq 의 `//` 는 false 도 빈 값으로 보아 기본값으로 바꾼다. 처음에 `// true` 로 썼다가 끄는 설정이 먹지 않았다(시험이 찾았다).

### `lib/sandbox_browser.sh:browser_server_version` · `browser_server_problem`

- **하는 일:** Playwright 설정 파일의 폴더에서 저장소 뿌리까지 올라가며 `node_modules/playwright-core/package.json` 의 판을 찾는다. 쓸 수 없는 까닭을 한 줄로 낸다 — node 없음 · 설치 전 · 판 모양이 이상함 · 서버 캐시가 샌드박스 `allowWrite` 안.
- **왜 판을 맞추나:** 원격 연결은 클라이언트와 서버의 판이 맞아야 한다. 저장소의 시험이 쓰는 판을 그대로 받는다.
- **왜 캐시 위치를 보나:** 서버는 샌드박스 밖에서 돈다. 그 코드를 샌드박스 안에서 고칠 수 있으면 고친 코드가 밖에서 돈다. 그래서 저장소의 `node_modules` 를 쓰지 않고, 캐시가 쓰기 허용 안이면 쓰지 않는다.
- **시험:** `test_sandbox_browser_server_problems_stop_before_model`.

### `lib/sandbox_browser.sh:browser_server_profile` · `browser_profile_write`

- **하는 일:** Seatbelt 프로필을 하네스 캐시(`~/.cache/agent-harness/browser-server/browser.sb`)에 쓴다. 기본 허용 위에 막는다:
  - 바깥 통신 전부(localhost 만 연다). 유닉스 소켓 연결도 막힌다.
  - 쓰기 전부(사용자 임시 폴더 `getconf DARWIN_USER_TEMP_DIR` · `/dev/null` · tty 만 연다).
  - `denyRead` 목록 읽기.
  - Apple 이벤트 · 앱 열기 · launchd 작업 · 마운트.
- **왜 기본 허용 위에:** 기본 거부에 Mach 조회만 막아도 브라우저가 멈췄다(S01 실험 3 b). Mach 조회는 열고, 빠져나갈 길을 하나씩 막았다.
- **왜 이 범위:** 실측 —
  - 유닉스 소켓을 연 프로필은 Docker 소켓 API 가 200 으로 답했다. 막으니 000.
  - `/opt/homebrew` · `/tmp` 쓰기가 막혔다. 임시 폴더(`…/T`)만 열어도 Chromium · WebKit 이 떴다.
  - `open -a TextEdit` 이 실패했다(-54).
  - 읽기는 샌드박스와 같은 목록이다. 샌드박스 안의 시험 코드도 같은 파일만 못 읽으니 새로 열리는 읽기가 없다(S01 실험 6).
- **왜 하위 셸에서 `load_config`:** 설정은 앞에서 `$(…)` 안에서만 읽혀 그 결과가 남지 않았다. 처음 만든 프로필에 읽기 막음이 빠졌다(시험이 찾았다).
- **확인하지 못함:** Mach 조회로 어떤 시스템 서비스에 닿는지 다 세지 못했다.

### `lib/sandbox_browser.sh:browser_server_plan` · `commands/loop.sh:loop_settings_json`

- **하는 일:** node 로 빈 포트를 하나 얻고 `/dev/urandom` 16바이트로 경로를 만든다. `{env: {PW_TEST_CONNECT_WS_ENDPOINT}}` 를 다른 설정과 한 객체로 합친다.
- **왜 먼저 정하나:** 주소는 claude 를 띄우기 전 `--settings` 에 들어가야 한다. `--port 0` 으로 서버가 정하게 하면 설정을 만든 뒤에야 안다.
- **왜 경로를 비밀로:** Playwright 서버는 인증이 없다("Any client that can reach the port gets full control", Playwright 문서).
- **왜 settings env:** T8 의 `JAVA_HOME` 이 이 길로 샌드박스 안에 닿았다. sandbox-runtime CLI 는 셸 환경 변수를 넘기지 않았다(S01 실험 5).

### `lib/sandbox_browser.sh:browser_server_start` · `browser_server_install` · `browser_server_stop`

- **하는 일:** 캐시에 같은 판 playwright-core 가 없으면 `npm install --ignore-scripts` 로 받는다. 이 판의 Chromium 실행 파일이 있는지 본다. `sandbox-exec -f <프로필> node <cli.js> run-server --host 127.0.0.1 --port <포트> --path /<경로>` 를 띄우고 "Listening on" 을 20초 기다린다. 지킴이가 loop run 이 죽으면 서버를 내린다.
- **왜 `--unsafe` 없이:** 없으면 클라이언트가 실행 파일 · 브라우저 인자를 정하지 못한다(`run-server --help`).
- **왜 모델 전에 멈추나:** 서버가 없으면 e2e 게이트가 모두 실패해 토큰만 쓴다.
- **시험:** `test_sandbox_browser_server_runs_browser_outside_with_narrow_profile`(주소 모양 · 인자 · 프로필 · 끝나면 서버 없음).

### `lib/sandbox_browser.sh:browser_mcp_wrap_definition` · `browser_mcp_wrap_defs` · `browser_mcp_install`

- **하는 일:** `npx [-y] @playwright/mcp[@판] [인자…]` 정의를 `sandbox-exec -f <프로필> node <캐시>/mcp/current/…/cli.js [인자…] --isolated --no-sandbox --output-dir <임시>/harness-playwright-mcp` 로 바꾼다. 다른 모양은 그대로 둔다. 모델 전에 `npm view` 로 최신 판을 물어 받고 `current` 를 그 판에 잇는다. 물을 수 없으면 이미 받은 판을 쓴다.
- **왜 감싸나:** MCP 서버는 샌드박스 밖에서 제한 없이 돈다. 감싸지 않은 MCP 로 example.com 이 열렸다. `--allowed-origins` 는 문서가 보안 경계가 아니라고 한다(S02).
- **왜 셋을 더하나(실측, MCP 프로토콜로 모델 없이):**
  - `--no-sandbox` — 없으면 Chrome 보조 프로세스가 자기 샌드박스를 다시 걸다 막혀(`forbidden-sandbox-reinit`) 화면이 죽었다(Target crashed). 바깥 프로필이 가둔다. Playwright 가 시험용 브라우저에 기본으로 하는 선택(`chromiumSandbox: false`)과 같다.
  - `--isolated` — 기본 프로필 폴더(`~/Library/Caches/ms-playwright/mcp-*`)는 쓰기가 막힌다.
  - `--output-dir` — 기본은 작업 폴더의 `.playwright-mcp` 라 쓰기가 막힌다.
- **왜 npx 를 쓰지 않나:** 프로필 안에서는 npm 저장소에 닿지 못한다.
- **시험:** `test_sandbox_wraps_browser_mcp_in_narrow_profile`(감싼 인자 · 모델 전 받기 · 못 받으면 멈춤 · 다른 모양은 그대로 알림).

## 갈림길

| 상황 | 어떻게 알아채나 | 다음 |
|---|---|---|
| playwright-core 설치 전 | 사전 점검 까닭 | 예전 안내(e2e 실패) |
| 캐시가 `allowWrite` 안 | 사전 점검 까닭 | 서버 쓰지 않음 |
| `browserServer: false` | 사전 점검 까닭 | 예전 안내, MCP 도 감싸지 않음 |
| 서버가 20초 안에 안 뜸 | "Listening on" 없음 | 모델 전에 종료 1 |
| 이 판의 Chromium 없음 | 실행 파일 없음 | 모델 전에 종료 1 — `npx playwright install chromium` |
| MCP 코드를 못 받음 | `current` 없음 | 모델 전에 종료 1 |
| MCP 정의가 다른 모양 | 사전 점검 | 감싸지 않음 — 통신 제한 없음 |
| 앱이 바깥 자원(CDN 글꼴)을 씀 | 화면 · 시험에서 실패 | 알려진 한계 — 바깥 주소는 열리지 않는다 |
| Linux · WSL2 | `uname -s` | 쓰지 않음 — 샌드박스 안에서 브라우저가 뜬다 |

## 실제 예시

하네스 함수로 실제 서버를 띄우고, Playwright 시험은 sandbox-runtime 기본 프로필(Claude Code 샌드박스와 같은 계열) 안에서 돌렸다. 모델은 부르지 않았다. 저장소는 `harness init --preset nextjs` + 샌드박스 켬 + playwright 1.66.1.

```
problem=[] ver=1.66.1
server up in 2s: Listening on ws://127.0.0.1:53739/<비밀>
external: blocked
  4 passed (986ms)
server stopped
```

하네스가 쓴 프로필(홈은 `~` 로 줄였다).

```
(version 1)
(allow default)
(deny network-outbound)
(allow network-outbound (remote ip "localhost:*"))
(deny file-write*)
(allow file-write* (subpath "/private/var/folders/…/T") (literal "/dev/null") (regex #"^/dev/tty") (regex #"^/dev/fd/"))
(deny file-read* (subpath "~/.aws"))
…(denyRead 8곳)
(deny appleevent-send lsopen job-creation file-mount)
```

`loop run --dry-run` 이 만든 화면 확인 MCP 정의를 그대로 띄워 MCP 프로토콜로 불렀다(받은 판 0.0.88).

```
{"type":"stdio","command":"/usr/bin/sandbox-exec","args":["-f","~/.cache/agent-harness/browser-server/browser.sb","node","~/.cache/agent-harness/browser-server/mcp/current/node_modules/@playwright/mcp/cli.js","--isolated","--no-sandbox","--output-dir","/private/var/folders/…/T/harness-playwright-mcp"]}
local : ### Ran Playwright code … await page.goto('http://127.0.0.1:4317/'); … Page URL: http://127.0.0.1:4317/
extern: ### Error Error: browserBackend.callTool: net::ERR_NAME_NOT_RESOLVED at https://example.com/
shot  : ### Result - [Screenshot of viewport](…/T/harness-playwright-mcp/page-…png)
```

감싸기 전에는 같은 호출에서 `Page URL: https://example.com/ - Page Title: Example Domain` 이 나왔다.

**실제 Claude Code 로 확인(2026-12-29, Claude Code 2.1.356 · 하네스 22314a9 · Haiku 세션 둘, 합 약 0.016 USD).** 하네스 함수로 loop run 과 같은 설정(`sandbox_settings_json` + `PW_TEST_CONNECT_WS_ENDPOINT`)과 서버를 만들고 `claude -p --settings …` 에게 셸 명령 · MCP 호출만 시켰다(`/Users/Shared/bench-study/probe7/browser-check.sh`).

```
--- e2e (샌드박스 안)
[4/4] a.spec.js:3:1 › outside
external: blocked
  4 passed (635ms)
--- 화면 확인 MCP(감쌈)
http://127.0.0.1:4317/ OK
https://example.com/ net::ERR_NAME_NOT_RESOLVED at https://example.com/
```

- 모델이 명령을 두 번 돌렸고 둘 다 4개 통과였다(모델의 답에 적힘).
- 남은 것: 기능 · 게이트 · 검증자가 도는 전체 `loop run` 으로는 아직 돌리지 않았다.

## 왜 이렇게 흐르나

- **브라우저 하나만 밖으로.** 모델이 쓴 시험 코드 · 개발 서버는 샌드박스 안에 둔다. 밖으로 나가는 것은 원격 연결로 조종되는 브라우저뿐이다.
- **밖에 둔 것은 하네스가 쓴 프로필로 가둔다.** 통신 · 쓰기 · 비밀 읽기 · 다른 앱 열기를 막는다. 샌드박스 안보다 더 열리는 것은 Mach 조회다.
- **서버 코드는 모델이 못 고치는 곳에서.** 저장소의 `node_modules` 를 밖에서 돌리면 샌드박스를 넘는 길이 된다.
- **못 띄우면 모델 전에 멈춘다.** 브라우저 없이 돌면 e2e · 화면 확인이 모두 실패하고 토큰만 든다.
- **같은 프로필을 MCP 에도.** 경계가 하나면 무엇을 막았는지 한 곳에서 본다.
- 버림: Claude Code 프로필에 Mach 등록 열기 — 설정이 없다.
- 버림: sandbox-runtime 의 통신만 막는 모드 — 그래도 실패했다(S01 실험 2).
- 버림: e2e 명령을 `excludedCommands` 로 — 게이트 전체가 격리 밖이 된다(T13).
- 버림: Docker 의 Playwright 이미지 — 시험이 `localhost` 대신 `hostmachine` 을 써야 한다(Playwright 문서).
- 버림: MCP 에 `--allowed-origins` — 경계가 아니라고 문서가 말한다.
