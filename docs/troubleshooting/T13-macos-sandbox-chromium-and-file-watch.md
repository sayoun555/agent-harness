# T13. macOS 샌드박스 안에서 Playwright 의 Chromium 이 뜨지 않고, 개발 서버의 파일 감시가 EMFILE 로 실패했다

묶음: 현장 보고 Z8 (2026-12-03, 0.3.19) · 목차: [README](README.md)

**배경.**
0.3.19 에서 샌드박스 루프가 Java · Gradle · 로컬 포트를 쓸 수 있게 했다([T8](T08-sandbox-build-toolchains.md)).
현장이 0.3.19 의 nextjs · spring 설정에 Docker 소켓을 더해 `loop run --dry-run` 의 `--settings` 그대로 시험했다.
- 서버 테스트(JDK · Gradle · Testcontainers)는 통과했다.
- 웹 e2e(`playwright test`)는 시험 3개가 앱 코드에 닿기 전에 모두 실패했다.

**현상.** 현장 출력(경로는 줄였다):
```
Error: browserType.launch: Target page, context or browser has been closed
[err] …:FATAL:base/apple/mach_port_rendezvous_mac.cc:159] Check failed: kr == KERN_SUCCESS.
      bootstrap_check_in org.chromium.Chromium.MachPortRendezvousServer.<pid>: Permission denied (1100)
Watchpack Error … EMFILE: too many open files
```

**조사 과정.** 이 기계(macOS, Claude Code 2.1.332)에서 하네스 nextjs 샌드박스 설정 그대로 `claude -p` 를 띄우고, 명령을 한 번씩 시켰다.

1. 브라우저 단독 실행(Playwright 가 받아 둔 바이너리, `--dump-dom 'data:text/html,<p>ok</p>'`):

| 실행 | 결과 |
|---|---|
| chrome-headless-shell 기본 | 실패 — `bootstrap_check_in org.chromium.Chromium.MachPortRendezvousServer…: Permission denied (1100)` |
| 같은 것 + `--single-process --no-zygote` | **성공** — `<p>ok</p>` 출력 |
| Chrome for Testing(`--headless=new`) | 실패 — crashpad 의 `bootstrap_check_in … (1100)`, 프로필 소켓 폴더를 못 만듦 |
| Firefox(`--headless --screenshot`) | 실패 — `parent bootstrap_check_in failed`, 스크린샷 없음 |

2. Playwright 로 띄우기(`playwright-core` 1.58.2 · `chromium.launch` → 새 컨텍스트 → 로컬 서버 `page.goto` → 스크린샷):
   - 기본 인자: 현장과 같은 `browserType.launch: Target page, context or browser has been closed`.
   - `args: ['--single-process', '--no-zygote']`: 컨텍스트 하나 · 페이지 둘 · 스크린샷까지 성공.
   - 같은 인자로 컨텍스트를 닫고 새로 만들면 둘째에서 `browserContext.newPage: Target page, context or browser has been closed`.
     Playwright Test 는 시험마다 새 컨텍스트를 만든다 — 이 길로는 e2e 묶음을 돌릴 수 없다.
3. 가설: Mach 서비스 조회가 막혔다. Claude Code 에는 `sandbox.network.allowMachLookup`(macOS, 서비스 이름 목록 · `*`)이 있다.
   - `["*"]` 로 열어도 기본 실행은 같은 오류였다.
   - 바이너리의 샌드박스 프로필 생성부에는 `mach-lookup` 규칙만 있고 `mach-register` 를 허용하는 규칙은 없었다(문자열 0건).
   - Chromium · Firefox 가 실패한 `bootstrap_check_in` 은 서비스 **등록**이다.
4. 파일 감시: `fs.watch('w', {recursive: true})` 하나만 걸어도 샌드박스 안에서 `EMFILE: too many open files, watch`.
   - `allowMachLookup: ["com.apple.FSEvents"]` 를 주면 `RECURSIVE_WATCH=OK`.
   - 재귀 감시는 macOS 파일 이벤트 서비스(FSEvents)를 조회하는데, 막히면 노드가 EMFILE 로 실패한다.
5. 샌드박스 안에서는 `SANDBOX_RUNTIME=1` 이 있다(밖에는 없다).

**원인.**
- **Chromium:** Claude Code 의 macOS 샌드박스(Seatbelt)는 `(deny default)` 위에 Mach 조회만 골라 허용한다. 서비스 등록(`mach-register`)을 여는 설정이 없다. Chromium 은 시작할 때 자기 서비스를 등록해야 해서(`MachPortRendezvousServer`) 뜨지 못한다. 하네스 설정으로 풀 수 없다.
- **EMFILE:** 프로필의 Mach 조회 목록에 `com.apple.FSEvents` 가 없다. 하네스가 `allowMachLookup` 을 넘길 길도 없었다.
- **그동안 드러나지 않은 이유:** T8 에서 끝까지 돌린 것은 서버 빌드와 로컬 포트였다. 브라우저 e2e 는 샌드박스 안에서 돌려 보지 않았다.

**해결.**
1. `loop.headless.sandbox.allowMachLookup`(목록)을 Claude Code 의 `sandbox.network.allowMachLookup` 으로 넘긴다(`lib/sandbox.sh`). 워크스페이스마다의 목록은 합친다.
   - nextjs 프리셋은 `["com.apple.FSEvents"]` 하나만 연다. 왜: 위 4의 실측 — 이것 하나로 감시가 돈다. FSEvents 는 파일 변경 알림만 받는 서비스라 여는 범위가 작다.
   - `*` 는 열지 않는다. 열어도 Chromium 은 그대로 실패했고(위 3) 격리만 약해진다.
2. Chromium 은 고칠 수 없어 **알린다.** macOS 에서 샌드박스를 켰고 저장소(깊이 3)에 `playwright.config.*` 가 있으면 사전 점검이 적는다.
   - "Playwright 의 Chromium 이 뜨지 않는다 — e2e 가 acceptance 인 기능이 남았으면 샌드박스를 끄고 돌린다".
   - 검증자의 화면 확인(Playwright MCP)은 MCP 라 샌드박스 밖에서 돈다 — 그대로 된다.
   - 멈추지 않고 알리기만 하는 이유: e2e 가 acceptance 가 아닌 기능은 샌드박스 안에서 정상으로 돈다.

**버린 방법.**

| 방법 | 버린 이유 |
|---|---|
| nextjs 가 Playwright 에 `--single-process --no-zygote` 를 쓰게 안내 | 컨텍스트를 하나만 만들 수 있다(위 2). Playwright Test 의 시험마다 새 컨텍스트와 맞지 않는다. Chromium 이 지원하지 않는 모드이기도 하다 |
| `allowMachLookup: ["*"]` | 등록이 아니라 조회만 연다 — Chromium 은 그대로 실패했다(위 3). 격리만 약해진다 |
| e2e 명령을 `excludedCommands` 로 뺀다 | acceptance 는 에이전트가 직접 치는 명령이 아니라 `harness feature verify` 안에서 돈다. 빼려면 하네스 명령 전체를 빼야 하고, 그러면 게이트 전체가 샌드박스 밖이다 |
| Firefox · WebKit 으로 바꾼다 | Firefox 도 `bootstrap_check_in` 에서 실패했다(위 1). WebKit 은 macOS XPC 서비스에 기대 같은 제약일 것으로 보지만 시험하지 않았다(2026-12-29 시험 — 실패, 연구 S01 실험 1) |

**확인.**
- `test_sandbox_passes_toolchain_allowances`:
  - `allowMachLookup` 이 넘어간다.
  - 사전 점검의 "더 연 것: … · Mach 조회 com.apple.FSEvents".
  - macOS 에 `playwright.config.ts` 가 있으면 Chromium 안내가 나오고, 없으면 나오지 않는다.
  - Linux 에서는 "allowMachLookup 은 macOS 에서만 쓰인다".
- 위 실측 표(이 기계, 하네스 nextjs 샌드박스 설정).
- 확인하지 못한 것:
  - Next 개발 서버 자체가 FSEvents 조회로 감시 오류 없이 도는지 — `fs.watch` 재귀 감시로만 봤다.
  - Linux · WSL2(bubblewrap)에서 Chromium — Mach 가 없어 이 제약은 없을 것으로 보지만 돌려 보지 않았다.
- 2026-12-29 추가(모델 없이 sandbox-runtime 으로 — [연구 S01](../research/sandbox-mitigations/S01-macos-browser.md) · [S07](../research/sandbox-mitigations/S07-platforms.md)):
  - macOS: 같은 Chromium 오류가 srt 기본 프로필에서 다시 났다. WebKit 도 실패했다(`com.apple.hiservices-xpcservice`).
  - Linux(Docker 안의 Ubuntu 24.04, bubblewrap 0.9.0): Chromium · WebKit 은 떴다. Firefox 는 user namespace 를 못 만들어 실패했다. 맨 Ubuntu 호스트는 아직이다.
  - 보완안: 브라우저 서버만 좁힌 프로필로 밖에 두면 샌드박스 안의 Playwright Test 4개가 통과했다(S01 실험 5).
- 2026-12-29, 0.3.32: 위 보완안을 넣었다 — 브라우저 · 화면 확인 MCP 만 샌드박스 밖 좁힌 격리로 띄운다([workflows/sandbox-browser.md](../workflows/sandbox-browser.md)). 해결 2 의 "알리기만" 은 브라우저 서버를 쓸 수 없을 때(설치 전 · `browserServer: false`)만 남았다. 실제 Claude Code(2.1.356) 샌드박스 세션에서 시험 4/4 · 바깥 주소 막힘을 확인했다([workflows/sandbox-browser.md](../workflows/sandbox-browser.md) 실제 예시). 전체 loop run 은 아직이다.

**배운 점.** 격리 안에서 "브라우저가 뜨는가" 와 "Playwright 시험 묶음이 도는가" 는 다르다. 우회가 단독 실행에서 되면, 실제 시험 러너의 쓰임새(시험마다 새 컨텍스트)로 한 번 더 돌린다.
