# T33. 좁힌 Seatbelt 프로필 안에서 Playwright MCP 의 Chrome 이 죽었다

## 배경

샌드박스 루프의 브라우저 격리(0.3.32, [workflows/sandbox-browser.md](../workflows/sandbox-browser.md))를 만들던 중이었다.

- 검증자의 화면 확인 MCP(`npx -y @playwright/mcp@latest`)는 Claude Code 샌드박스 밖에서 제한 없이 돈다. 그래서 e2e 브라우저 서버와 같은 좁은 프로필(통신 localhost 만 · 쓰기 사용자 임시 폴더만)로 감싸려 했다.
- 프로필은 `sandbox-exec -f <프로필>` 로 건다. 같은 프로필 안에서 Playwright 의 Chromium(`chromium.launch()`)은 떴다([연구 S01](../research/sandbox-mitigations/S01-macos-browser.md) 실험 3).

## 현상

모델 없이 MCP 프로토콜(stdio JSON-RPC)로 `browser_navigate` 를 불렀다. 기본 인자(창 있는 Chrome) · `--headless` 모두 같았다.

```
== 프로필 h + --isolated + --output-dir 임시 (창 있는 기본)
local : ### Error Error: browserBackend.callTool: Target crashed
extern: ### Error Error: browserBackend.callTool: Target crashed
shot  : ### Error Error: browserBackend.callTool: Target crashed
```

## 조사 과정

1. **가설: 쓰기가 막혀 죽는다.** 커널 로그(`/usr/bin/log stream --predicate 'eventMessage CONTAINS "deny(1)"'`)를 켜고 다시 돌렸다.
   - `~/Library/Application Support/Google/Chrome/Crashpad/…` 쓰기 거부가 가장 많았다. 하지만 `new/<uuid>.dmp` — 이미 죽은 뒤의 크래시 기록이다. 원인이 아니라 결과다.
2. **다른 거부를 봤다(크래시 기록 제외).**
   ```
   7 Google Chrome Helper (Aperitif R deny(1) forbidden-sandbox-reinit
   6 Google Chrome Helper (Aperitif) deny(1) forbidden-sandbox-reinit
   ```
   Chrome 의 보조 프로세스가 자기 Seatbelt 샌드박스를 다시 걸려 했다. 이미 샌드박스 안이라 거부됐다.
3. **가설: 상표판 Chrome 만의 일이다.** `--browser chromium`(Chrome for Testing) 으로 바꿨다. 그 판의 브라우저(1259)를 받은 뒤에도 `Target crashed` 였다. 틀린 가설.
4. **가설: MCP 가 브라우저 자체 샌드박스를 켠다.** Playwright 의 `chromium.launch()` 는 기본으로 자체 샌드박스를 끈다(`chromiumSandbox` 기본 false). MCP 에 `--no-sandbox` 를 줬다.
   ```
   == h + --isolated --no-sandbox
   local : ### Ran Playwright code … Page URL: http://127.0.0.1:4317/
   extern: ### Error Error: browserBackend.callTool: net::ERR_NAME_NOT_RESOLVED at https://example.com/
   shot  : ### Result - [Screenshot of viewport](…/T/harness-mcp-test/page-…png)
   ```
   맞았다.
5. 같은 실험에서 쓰기 두 곳도 막혔다.
   - 기본 프로필 폴더 `~/Library/Caches/ms-playwright/mcp-*`.
   - 기본 결과 폴더(작업 폴더의 `.playwright-mcp`, 감싸지 않은 실행에서 확인).
   - `--isolated`(메모리 프로필) · `--output-dir <사용자 임시 폴더>` 로 풀었다.

## 원인

- Playwright MCP 는 브라우저 자체 샌드박스를 켠 채로 띄운다(`--no-sandbox` 를 주면 꺼진다).
- Chrome 의 보조 프로세스는 시작할 때 Seatbelt 샌드박스를 건다. 이미 다른 Seatbelt 프로필 안이면 macOS 가 다시 걸기를 거부한다(`forbidden-sandbox-reinit`). 그 프로세스가 죽어 화면이 죽는다.
- Playwright Test · `chromium.launch()` 는 기본으로 자체 샌드박스를 꺼서 같은 프로필에서 떴다. 그래서 브라우저 서버 실험에서는 드러나지 않았다.

## 해결

`lib/sandbox_browser.sh:browser_mcp_wrap_definition` 이 감싼 정의 끝에 셋을 더한다.

```
before: npx -y @playwright/mcp@latest
after:  sandbox-exec -f <캐시>/browser.sb node <캐시>/mcp/current/node_modules/@playwright/mcp/cli.js \
          --isolated --no-sandbox --output-dir <사용자 임시 폴더>/harness-playwright-mcp
```

- **`--no-sandbox` 가 괜찮은 이유:** 바깥 프로필이 통신 · 쓰기 · 비밀 읽기 · 다른 앱 열기를 막는다. Playwright 가 시험용 브라우저에 기본으로 하는 것과 같은 선택이다.
- **`--isolated` 의 이유:** 기본 프로필 폴더는 홈 아래라 쓰기가 막힌다. 루프의 검증자는 이전 세션의 로그인 상태가 필요 없다.
- **`--output-dir` 의 위치:** 쓰기를 연 곳은 사용자 임시 폴더뿐이다. 작업 폴더에 쓰면 저장소에 찌꺼기가 남는 문제도 함께 피한다.
- **npx 대신 캐시의 cli.js:** 프로필 안에서는 npm 저장소에 닿지 못한다. `loop run` 이 모델 전에 최신 판을 하네스 캐시에 받는다(`browser_mcp_install`).

## 버린 방법

| 방법 | 버린 이유 |
|---|---|
| 프로필에 Crashpad 폴더 쓰기를 연다 | 크래시 기록은 결과다. 열어도 원인(다시 걸기 거부)은 그대로다 |
| `--browser chromium` 으로 바꾼다 | 실험 3 — 같은 실패. 판마다 브라우저를 따로 받아야 한다 |
| 프로필에서 다시 걸기를 허용한다 | Seatbelt 규칙으로 허용하는 길을 찾지 못했다 — 확인하지 못함. 바깥 프로필이 이미 가두므로 안쪽 샌드박스는 없어도 된다 |
| MCP 를 감싸지 않고 `--allowed-origins` 를 준다 | Playwright MCP 문서가 보안 경계가 아니라고 한다 |

## 확인

- `test_sandbox_wraps_browser_mcp_in_narrow_profile` — 감싼 인자에 셋이 있다.
- `loop run --dry-run` 이 만든 정의를 그대로 띄워 MCP 프로토콜로: localhost 열림 · example.com `ERR_NAME_NOT_RESOLVED` · 캡처 저장(받은 판 0.0.88).

## 배운 점

- 겹친 샌드박스에서 죽으면 커널 로그에서 크래시 기록을 빼고 본다. 처음 보이는 거부(크래시 덤프 쓰기)는 결과일 수 있다.
- 같은 브라우저라도 띄우는 도구마다 자체 샌드박스 기본값이 다르다. 한 도구에서 됐다고 다른 도구도 되는 것이 아니다.
