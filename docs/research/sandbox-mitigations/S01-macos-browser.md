# S01. macOS 샌드박스 안에서 브라우저가 뜨지 않는다 — 브라우저 서버만 밖에 둔다

목차: [README](README.md) · 출처: [T13](../../troubleshooting/T13-macos-sandbox-chromium-and-file-watch.md) · 방법: [S00](S00-plan.md)

## 단점

- Claude Code 의 macOS 샌드박스는 `(deny default)` 위에 Mach 서비스 조회(`mach-lookup`)만 골라 연다.
- Chromium 은 시작할 때 자기 Mach 서비스를 등록(`bootstrap_check_in`)해야 한다. 그래서 뜨지 못한다(T13).
- 결과: e2e 시험(Playwright Test)이 인수 기준인 기능은 샌드박스 루프에서 끝나지 않는다. 지금은 사전 점검이 "샌드박스를 끄고 돌린다" 고 알리기만 한다.

## 실험

브라우저 하나를 띄우고 컨텍스트를 두 번 새로 연다. Playwright Test 가 시험마다 새 컨텍스트를 여는 쓰임새다(T13 의 배운 점).

**실험 1. srt 기본 프로필(Claude Code 와 같은 계열).**

```
chromium RESULT=FAIL ... FATAL:base/apple/mach_port_rendezvous_mac.cc:159] Check failed: kr == KERN_SUCCESS.
  bootstrap_check_in org.chromium.Chromium.MachPortRendezvousServer.81001: Permission denied (1100)
webkit RESULT=FAIL ... Connection Invalid error for service com.apple.hiservices-xpcservice.
```

- T13 의 Claude Code 오류와 같은 줄이다. srt 가 Claude Code 격리를 재현한다는 근거로 쓴다.
- WebKit 도 실패했다. T13 에서 "시험하지 않았다" 던 것이 이제 확인됐다.

**실험 2. srt 의 `default: "allow"`(통신만 막는 모드).** Chromium · WebKit 둘 다 실험 1 과 같은 오류로 실패했다.
- srt 소스(`macos-sandbox-utils.js`)를 보면 이 모드도 `mach-lookup` 을 막는다.

**실험 3. 손으로 쓴 프로필(`sandbox-exec -f`).**

| 프로필 | Chromium | WebKit |
|---|---|---|
| a. `(allow default)` 만 | 됨 | — |
| b. a + Mach 조회 막고 FSEvents 만 엶 | 180초 넘게 멈춤 | — |
| c. a + 통신은 localhost 만 | 됨 | — |
| d. c + 홈 쓰기 막음 · `~/.ssh` 읽기 막음 | 됨 | 됨 |
| e. d + Apple 이벤트 · 앱 열기 · launchd 작업 · 마운트 막음 | 됨 (731ms) | 됨 (1017ms) |
| f. e 에서 유닉스 소켓 연결 허용을 뺌 | 됨 | 됨 |

- 브라우저를 막는 것은 Mach 조회 제한이다(b 가 멈춤).
- 그래서 브라우저용 프로필은 Mach 조회를 열 수밖에 없다. 그 대신 통신 · 쓰기 · 비밀 읽기 · 다른 앱 띄우기를 막는다.

**실험 4. 프로필 e 에서 빠져나가 보기.**

```
open -a TextEdit        → _LSOpenURLsWithCompletionHandler() failed ... error -54
curl https://example.com → curl: (7) Failed to connect to example.com port 443
cat ~/.ssh/known_hosts  → Operation not permitted
touch ~/srt-escape-test → Operation not permitted
curl --unix-socket ~/.docker/run/docker.sock .../version → e: 200   f: 000
```

- **e 는 Docker 소켓으로 빠져나간다(200).** Docker API 에 닿으면 호스트 전체에 닿는다([문서](https://code.claude.com/docs/en/agent-sdk/python): docker.sock 은 "effectively grants full host system access").
- f 처럼 유닉스 소켓 연결 허용을 빼면 막힌다(000). 브라우저는 그래도 뜬다. **그래서 프로필은 f 다.**

**실험 5. 브라우저 서버만 밖에 두기.**
- 브라우저 서버: 프로필 f 안에서 `playwright run-server --host 127.0.0.1 --port 4318 --path /<무작위 16바이트>`. Claude Code 샌드박스 밖이다.
- 시험 코드와 개발 서버: srt 기본 프로필 안(실험 1 과 같은 격리). `use.connectOptions.wsEndpoint` 로 서버에 붙는다([Playwright 문서](https://playwright.dev/docs/api/class-testoptions)).

```
[1/4] a.spec.js:2:28 › page 1
[2/4] a.spec.js:2:28 › page 2
[3/4] a.spec.js:2:28 › page 3
[4/4] a.spec.js:6:1 › outside network blocked for browser
external: blocked
  4 passed (1.0s)
```

- 시험마다 새 컨텍스트로 세 번 통과했다. 개발 서버(`webServer`)는 샌드박스 안에서 떴고, 밖의 브라우저가 그 localhost 에 닿았다.
- 브라우저가 바깥(`https://example.com`)으로 나가는 것은 막혔다.
- srt CLI 는 환경 변수를 넘기지 않았다(`PW_TEST_CONNECT_WS_ENDPOINT` 가 안에서 0건). 그래서 주소를 파일로 읽게 했다.
  - Claude Code 샌드박스는 설정의 `env` 를 넘긴다. T8 에서 `JAVA_HOME`(envFromCommands)이 넘어가는 것을 확인했다. 하네스에서는 환경 변수로 넘길 수 있다.

**실험 6. 밖의 브라우저로 파일 읽기(`page.goto('file://…')`).**

```
browser /etc/hosts READ
browser ~/.ssh/known_hosts blocked: net::ERR_FILE_NOT_FOUND
browser ~/.zshrc READ
```

- 프로필이 막지 않은 파일은 브라우저가 읽는다.
- 하지만 샌드박스 안의 시험 코드도 `cat ~/.zshrc` 로 같은 파일을 읽는다. 샌드박스는 `denyRead` 목록만 막는다.
- **그래서 브라우저 프로필의 읽기 막음은 샌드박스의 `denyRead` 와 같은 목록이어야 한다.** 그러면 새로 열리는 읽기가 없다.

## 보완안 — 브라우저 서버 길

1. **언제:** macOS · 샌드박스 켬 · 저장소에 `playwright.config.*` 가 있을 때. 지금의 사전 점검 조건과 같다.
2. **누가:** `loop run`(샌드박스 밖의 하네스 프로세스)이 워커 세션을 띄우기 전에 브라우저 서버를 띄운다.
3. **프로필:** 실험 3 의 f 를 하네스가 만든다.
   - 읽기 막음 = `loop.headless.sandbox.denyRead`.
   - 쓰기 = 브라우저 임시 폴더만.
   - 통신 = localhost 만.
   - Apple 이벤트 · 앱 열기 · launchd 작업 · 마운트 = 막음.
   - 유닉스 소켓 연결 = 막음.
4. **주소:** `--path` 에 128비트 무작위 값을 쓴다. Playwright 서버는 인증이 없다([Playwright 문서](https://playwright.dev/docs/docker): "Any client that can reach the port gets full control").
   - 주소는 샌드박스 설정의 `env` 로 `PW_TEST_CONNECT_WS_ENDPOINT` 에 넘긴다. 시험 코드는 그대로 둔다.
5. **판:** 서버의 Playwright 는 저장소가 쓰는 판과 같게 한다. 하네스 전용 캐시(샌드박스의 `allowWrite` 밖)에 설치한다.
   - **왜:** 저장소의 `node_modules` 는 샌드박스 안의 모델이 고칠 수 있다. 그것을 밖에서 돌리면 고친 코드가 밖에서 돈다.
6. **끝:** 워커 세션이 끝나면 서버를 내린다.

**이 길이 여는 것(남는 위험).**
- 브라우저 프로세스는 Mach 조회가 열려 있다(실험 3 b). 어떤 시스템 서비스에 닿을 수 있는지 다 세지 못했다 — **확인하지 못함.**
  - 줄이는 길: Mach 조회를 기본 거부로 두고 브라우저에 필요한 이름만 연다. 실험 3 b 가 멈춘 원인(빠진 서비스 이름)을 커널 로그(S03)로 찾으면 된다. 아직 하지 않았다.
- localhost 의 다른 서비스에 닿는다. 하지만 Claude Code 샌드박스의 `allowLocalBinding`(nextjs 프리셋이 켬)도 localhost 의 모든 포트에 붙게 한다([srt 문서](https://github.com/anthropics/sandbox-runtime): "connect to localhost on any port"). 새로 열리는 것은 아니다.
- 실험은 srt 로 했다. 0.3.32 구현 뒤 실제 Claude Code(2.1.356) 샌드박스 세션에서 시험 코드가 밖의 서버에 붙는 것을 확인했다 — 4/4, 바깥 주소 막힘([workflows/sandbox-browser.md](../../workflows/sandbox-browser.md)).

## 버린 방법

| 방법 | 버린 이유 |
|---|---|
| Claude Code 프로필에 Mach 등록을 연다 | 설정이 없다. srt 소스에도 `mach-register` 허용 규칙이 없다 |
| srt 의 `default: "allow"` 로 e2e 만 감싼다 | 실험 2 — 그래도 실패했다 |
| e2e 명령을 `excludedCommands` 로 뺀다 | 인수 시험은 `harness feature verify` 안에서 돈다. 빼면 게이트 전체가 격리 밖이다(T13) |
| `--single-process` | 컨텍스트를 하나만 연다(T13) |
| Firefox · WebKit 으로 바꾼다 | 실험 1 — WebKit 도 실패. Firefox 는 T13 에서 실패 |
| 브라우저를 Docker 의 Playwright 이미지에서 띄운다 | 컨테이너는 호스트의 localhost 개발 서버에 `localhost` 로 닿지 못한다. 공식 안내는 시험이 `hostmachine` 을 쓰게 바꾸는 것이다([Playwright 문서](https://playwright.dev/docs/docker)). 모델이 쓴 시험 코드가 실행 환경을 알아야 한다. Linux 이미지라 화면도 macOS 와 다르다. 팀이 Docker 를 이미 쓰면 고를 수 있게 남긴다 |
| 프로필 e(유닉스 소켓 허용) | 실험 4 — Docker 소켓으로 빠져나간다 |
