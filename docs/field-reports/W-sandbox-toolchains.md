# 보고 W — 샌드박스 루프로는 테스트가 돌지 않았다 (2026-12-03)

목차: [README](README.md)

반영 커밋: `84c86c5`(2026-12-03, 0.3.19). 재현 실험 원문 · 조사 과정 · 버린 방법 표는 트러블슈팅 [T8](../troubleshooting/T08-sandbox-build-toolchains.md) 에 있다.

## W1 — 샌드박스 안에서 Java · Gradle · 개발 서버 · Docker 가 돌지 않았다

**보고.**
- 루프가 쓰는 샌드박스 설정 그대로 시험하니 게이트가 모두 실패했다. 그래서 샌드박스를 꺼 두었다.
- 서버 테스트: `Unable to locate a Java Runtime`.
- 웹 e2e: 개발 서버(3100번)가 뜨지 못함(`webServer was not able to start`).
- Docker 소켓: 하네스 기본 읽기 금지(`~/.docker`) 안에 있다.
- 하네스가 허용 주소 · 쓰기 폴더 · 읽기 금지만 넘겨, 프로젝트 쪽에서 풀 수 없다.

**확인.**
- 맞음 — 같은 기계에서 모두 재현했다.
- Gradle 은 하나가 더 있었다. 로컬 소켓을 못 열어 시작조차 못 한다(`java.net.SocketException: Operation not permitted`).
- 즉 macOS 에서 Spring · Android 프리셋의 샌드박스 루프는 처음부터 돌 수 없었다.

**원인.** (T8 "원인")
- macOS 의 `/usr/bin/java` 는 JDK 를 찾아 넘기는 껍데기다. 샌드박스 안에서는 그 찾기가 실패한다. 어느 시스템 호출이 막히는지는 확인하지 못했다.
- Gradle 은 시작할 때 파일 잠금 경합을 알리려고 로컬 소켓을 연다. 로컬 포트를 막으면 빌드가 서지 않는다.
- e2e 의 개발 서버가 포트를 열지 못한다.
- 기본 읽기 금지 `~/.docker` 가 폴더째라 Docker Desktop 소켓(`~/.docker/run/docker.sock`)까지 막았다.
- 하네스가 넘기는 샌드박스 설정이 허용 주소 · 쓰기 폴더 · 읽기 금지 셋뿐이었다(`lib/sandbox.sh`). 프로젝트가 풀 길이 없었다.
- 그동안 드러나지 않은 이유: 샌드박스를 만들 때 끝까지 돌린 것이 Gradle 없는 작은 프로젝트였다. "프리셋의 빌드 도구 목록은 아직 보지 않음" 으로 남겨 둔 곳이었다.

**반영.**
- Claude Code 샌드박스 설정 넷을 더 넘긴다(`loop.headless.sandbox` → `lib/sandbox.sh`).
  - 로컬 포트: `allowLocalBinding`.
  - 유닉스 소켓: `allowUnixSockets`(macOS, 경로), Linux 는 `allowAllUnixSockets`.
  - 샌드박스 밖 명령: `excludedCommands`.
  - 시작 때 샌드박스 밖에서 계산하는 환경 변수: `envFromCommands`(이미 값이 있으면 그대로, 빈 출력은 넘기지 않음).
- 프리셋 기본:
  - spring · android: 로컬 포트와 `JAVA_HOME`(`/usr/libexec/java_home`).
  - nextjs: 로컬 포트.
- 읽기 금지는 `~/.docker` 폴더 대신 자격 증명 파일 `~/.docker/config.json` 만.
- Docker 소켓은 프리셋이 열지 않는다. 쓸 프로젝트가 스스로 적는다([guide/loop.md](../guide/loop.md) "Docker 를 쓰는 테스트").
- 워크스페이스가 있으면 스택마다의 설정을 합친다.
- 사전 점검이 더 연 것 · 샌드박스 밖 명령 · Linux 에서 효과 없는 설정을 알린다.

**왜 이렇게 고쳤나.** (T8 "버린 방법", 커밋 `84c86c5` 본문)
- Docker 소켓을 프리셋이 열지 않는 이유: 데몬이 샌드박스 밖이라, 컨테이너로 막은 폴더에 닿아 격리가 풀린다. 그 대가는 쓰는 프로젝트가 알고 고른다.
- `JAVA_HOME` 을 경로로 적지 않고 시작 때 계산하는 이유: JDK 경로는 기계마다 다르다. 명령이 없는 곳(Linux 등)은 건너뛴다.
- 빌드 명령(`./gradlew *`)을 통째로 샌드박스 밖으로 빼지 않은 이유: 그러면 샌드박스를 켜는 뜻이 없다. 필요한 구멍만 연다.
- 샌드박스 밖으로 다시 실행하는 길(`allowUnsandboxedCommands`)을 열지 않은 이유: 사람이 없는 루프에서 모델이 고른 적 없는 탈출을 한다(T1~T4 때 고정한 것).
- 대가: `allowLocalBinding` 을 켜면 샌드박스 안의 명령이 localhost 의 다른 서비스(로컬 DB 등)에도 붙는다. Gradle 이 이것 없이는 서지 않아 Java 프리셋은 켠다.

**확인한 범위.**
- 하네스가 만든 설정 그대로 샌드박스 안에서 Gradle 빌드(`./gradlew build`)가 `BUILD SUCCESSFUL` 로 끝났다.
- 아직 보지 않은 것(당시): Linux · WSL2, Testcontainers 를 쓰는 실제 서버 테스트 끝까지, Playwright 의 브라우저 실행.
- 뒤 현장 보고 Z8(0.3.19)에서 서버 테스트(JDK · Gradle · Testcontainers)는 통과했다. 웹 e2e 는 macOS 샌드박스 안에서 Chromium 이 뜨지 않아 실패했다([T13](../troubleshooting/T13-macos-sandbox-chromium-and-file-watch.md), [Z](Z-light-mode-second-run.md)).

**시험.**
- `test_sandbox_passes_toolchain_allowances`(새 시험), `test_loop_run_passes_sandbox_settings`(읽기 금지 `~/.docker/config.json` · generic 은 로컬 포트를 열지 않음 단언을 더함) (`84c86c5`)
- spring · nextjs 의 샌드박스 설정은 골든 `test_no_workspaces_outputs_are_unchanged` 에도 들어 있다(같은 커밋에서 골든을 고쳤다).
