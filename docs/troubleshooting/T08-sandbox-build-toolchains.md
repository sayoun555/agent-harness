# T8. 샌드박스 안에서 Java · Gradle · Docker · 로컬 서버가 돌지 않았다

묶음: 샌드박스 안의 빌드 · 테스트 도구 (현장 보고 W1, 2026-12-03) · 목차: [README](README.md)

**배경.**
샌드박스 루프(T1~T4)는 끝까지 돌려 본 것이 Gradle 없는 작은 프로젝트(generic, `src/math.js`)뿐이었다. 그때 "프리셋의 빌드 도구 목록은 아직 보지 않음" 으로 남겼다.
현장(서버 Spring · 웹 Next.js · 안드로이드)에서 루프가 쓰는 설정 그대로 시험하니 게이트가 모두 실패해 샌드박스를 꺼 두었다.
- 서버 테스트: `Unable to locate a Java Runtime`
- 웹 e2e: 개발 서버(3100번)가 뜨지 못함(`webServer was not able to start`)
- Docker 소켓: 하네스 기본 읽기 금지(`~/.docker`) 안에 있음

**현상(재현).** 같은 기계에서 `claude -p --settings '<하네스와 같은 샌드박스 설정>'` 으로 명령 넷을 한 번씩 시켰다.

```
1. java -version
   The operation couldn't be completed. Unable to locate a Java Runtime.
2. curl --unix-socket /var/run/docker.sock http://localhost/_ping
   (빈 응답)
3. python3 -m http.server 3199 & curl http://localhost:3199/
   000          ← 연결 실패
4. cat ~/.docker/config.json → EXIT=1 (막힘 — 이건 의도대로)
```

**조사 과정.**
1. 가설: JDK 가 없다. 아니다 — 샌드박스 밖에서는 `java -version` 이 Temurin 21 을 내고, `/usr/libexec/java_home` 이 `/Library/Java/JavaVirtualMachines/temurin-21.jdk/Contents/Home` 을 준다. `JAVA_HOME` 은 비어 있었다. macOS 의 `/usr/bin/java` 는 JDK 를 찾아 넘기는 껍데기인데, 샌드박스 안에서는 그 찾기가 실패한다(왜 실패하는지 — 어느 시스템 호출이 막히는지 — 는 확인하지 못했다).
2. 실험: 설정의 `env` 로 `JAVA_HOME` 을 주고, `network.allowUnixSockets`(Docker 소켓 두 경로) · `network.allowLocalBinding: true` 를 더하고, 읽기 금지를 `~/.docker/config.json` 으로 좁혀 같은 명령 넷을 다시 시켰다.
   ```
   1. java -version → openjdk version "21.0.8"
   2. _ping → OK
   3. → 200
   4. config.json → 여전히 막힘
   ```
3. 현장 보고에 없던 것을 더 찾았다. Gradle wrapper 만 복사한 빈 프로젝트에서 `./gradlew help` 를 `JAVA_HOME` 은 주고 로컬 포트는 열지 않은 채 시켰다.
   ```
   FAILURE: Build failed with an exception.
   Gradle could not start your build.
   > Could not create service of type FileLockContentionHandler using BasicGlobalScopeServices.createFileLockContentionHandler().
      > java.net.SocketException: Operation not permitted
   ```
   `allowLocalBinding: true` 를 더하자 `BUILD SUCCESSFUL in 719ms`. Gradle 은 시작할 때 파일 잠금 경합을 알리려고 로컬 소켓을 연다 — 그래서 JDK 를 찾아도 로컬 포트를 막으면 빌드가 서지 않는다.

**원인.**
- 하네스가 넘기는 샌드박스 설정이 허용 주소 · 쓰기 폴더 · 읽기 금지 셋뿐이었다. 빌드 · 테스트 도구가 쓰는 것(로컬 소켓 · 로컬 포트 · 유닉스 소켓 · `JAVA_HOME`)을 프로젝트가 넘길 길이 없었다.
- 기본 읽기 금지 `~/.docker` 가 폴더째라 Docker Desktop 소켓(`~/.docker/run/docker.sock`, `/var/run/docker.sock` 이 가리키는 곳)까지 막았다.
- 샌드박스를 만들 때 끝까지 돌린 프로젝트에 빌드 도구가 없어 드러나지 않았다.

**해결.** `loop.headless.sandbox` 에 넷을 더해 그대로 Claude Code 설정으로 넘긴다(`lib/sandbox.sh`). 워크스페이스가 있으면 합친다.

| 설정 | 넘기는 곳 | 기본 |
|---|---|---|
| `allowLocalBinding` | `sandbox.network.allowLocalBinding`(macOS) | spring · android · nextjs 프리셋이 켠다 |
| `allowUnixSockets` · `allowAllUnixSockets` | `sandbox.network.*`(macOS 는 경로, Linux 는 전부만 된다) | 없음 — 프로젝트가 적는다 |
| `excludedCommands` | `sandbox.excludedCommands`(그 명령은 샌드박스 밖) | 없음 — 사전 점검이 목록을 보여 준다 |
| `envFromCommands` | `loop run` 이 시작할 때 샌드박스 밖에서 명령을 돌려 그 출력을 설정의 `env` 로(이미 값이 있으면 그대로, 빈 출력은 넘기지 않음) | spring · android: `JAVA_HOME` ← `/usr/libexec/java_home` |

읽기 금지는 `~/.docker` 대신 `~/.docker/config.json` 이다. 하네스가 만든 설정 그대로 샌드박스 안에서 Gradle 빌드(`./gradlew build`)가 `BUILD SUCCESSFUL` 로 끝나는 것을 확인했다.

**버린 방법.**

| 방법 | 버린 이유 |
|---|---|
| spring 프리셋이 Docker 소켓도 연다 | Docker 데몬은 샌드박스 밖에서 돈다. 소켓에 붙을 수 있으면 컨테이너를 띄워 막은 폴더(홈 전체 등)를 마운트할 수 있다 — 격리가 사실상 풀린다. 그 대가는 쓰는 프로젝트가 알고 고른다 |
| `JAVA_HOME` 을 프리셋에 경로로 적는다 | JDK 경로는 기계마다 다르다. 시작할 때 그 기계의 `java_home` 으로 계산한다(Linux 처럼 명령이 없으면 건너뛴다) |
| 빌드 명령(`./gradlew *`)을 통째로 `excludedCommands` 로 | 빌드 · 테스트가 샌드박스 밖에서 돌면 샌드박스를 켜는 뜻이 없다. 필요한 구멍만 연다 |
| 샌드박스 밖으로 다시 실행하는 길(`allowUnsandboxedCommands`)을 연다 | 막힐 때마다 모델이 스스로 밖으로 나간다 — 사람이 없는 루프에서 고른 적 없는 탈출이다(T1~T4 때 고정한 것 그대로) |

**대가.** `allowLocalBinding` 을 켜면 샌드박스 안의 명령이 localhost 의 다른 서비스(로컬 DB 등)에도 붙는다. Gradle 이 이것 없이는 서지 않아 Java 프리셋은 켠다.

**확인.**
- `test_sandbox_passes_toolchain_allowances`: 네 설정이 claude 에 넘어가는지, 이미 값이 있는 환경 변수는 넘기지 않는지, 사전 점검이 더 연 것 · 샌드박스 밖 명령 · Linux 에서 효과 없는 설정을 알리는지 본다.
- 위 재현 실험의 고친 판, 그리고 하네스가 만든 설정 그대로의 Gradle 빌드 통과.
- 아직 보지 않은 것: Linux · WSL2, Testcontainers 를 쓰는 실제 서버 테스트 끝까지, Playwright 의 브라우저 실행.

**배운 점.** "끝까지 돌렸다" 는 그 프로젝트의 도구에 대해서만 참이다. 격리를 넣었으면 프리셋마다 그 스택의 빌드 · 테스트를 한 번은 그 격리 안에서 돌려 본다.
