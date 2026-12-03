# 보고 W — 샌드박스 루프로는 테스트가 돌지 않았다 (2026-12-03)

목차: [README](README.md)

## W1

**보고.** 루프가 쓰는 샌드박스 설정 그대로 시험하니 게이트가 모두 실패해 꺼 두었다. 서버 테스트는 `Unable to locate a Java Runtime`, 웹 e2e 는 개발 서버(3100번)가 뜨지 못함(`webServer was not able to start`), Docker 소켓은 하네스 기본 읽기 금지(`~/.docker`) 안에 있다. 하네스가 허용 주소 · 쓰기 폴더 · 읽기 금지만 넘겨 프로젝트 쪽에서 풀 수 없다

**확인.** 맞음 — 같은 기계에서 모두 재현했고, Gradle 은 하나가 더 있었다: 로컬 소켓을 못 열어 시작조차 못 한다(`java.net.SocketException: Operation not permitted`). 즉 macOS 에서 Spring · Android 프리셋의 샌드박스 루프는 처음부터 돌 수 없었다. 샌드박스를 만들 때 끝까지 돌린 것이 Gradle 없는 작은 프로젝트였고, "프리셋의 빌드 도구 목록은 아직 보지 않음" 으로 남겨 둔 곳이었다(트러블슈팅 T8)

**반영.** Claude Code 샌드박스 설정 넷을 더 넘긴다: 로컬 포트(`allowLocalBinding`), 유닉스 소켓(`allowUnixSockets` · Linux 는 `allowAllUnixSockets`), 샌드박스 밖 명령(`excludedCommands`), 시작 때 샌드박스 밖에서 계산하는 환경 변수(`envFromCommands`). spring · android 는 로컬 포트와 `JAVA_HOME`(`/usr/libexec/java_home`), nextjs 는 로컬 포트를 켠다. 읽기 금지는 `~/.docker` 폴더 대신 자격 증명 파일 `~/.docker/config.json` 만. Docker 소켓은 프리셋이 열지 않는다 — 왜: 데몬이 샌드박스 밖이라 컨테이너로 막은 폴더에 닿아 격리가 풀린다. 쓸 프로젝트가 스스로 적는다(README). 하네스가 만든 설정 그대로 샌드박스 안에서 Gradle 빌드가 통과하는 것을 확인했다. Linux · WSL2 · Testcontainers 끝까지는 아직 보지 않았다
