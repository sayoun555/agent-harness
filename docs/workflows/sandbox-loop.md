# 샌드박스 루프

[목차](README.md) · 안내: [guide/loop.md](../guide/loop.md) · 경위: [T1~T4](../troubleshooting/sandbox-loop.md) · [T8](../troubleshooting/T08-sandbox-build-toolchains.md) · [T13](../troubleshooting/T13-macos-sandbox-chromium-and-file-watch.md)

## 한 줄 요약

샌드박스를 켜면(`harness options on sandbox`) `loop run` 이 Claude Code 샌드박스 설정을 만들어 사람 없는 claude 에 넘긴다. 그러면 셸 명령이 작업 폴더 밖에 쓰지 못하고, 허용 주소 밖과 통신하지 못하고, 비밀 폴더를 읽지 못한다.

## 그림

```mermaid
flowchart LR
  A["1 loop run"] --> B["2 사전 점검: 이 OS 에서 켜지나"]
  B --> C["3 설정 모으기: 루트 + 워크스페이스"]
  C --> D["4 JAVA_HOME 같은 값 샌드박스 밖에서 계산"]
  D --> E["5 claude -p --settings 샌드박스"]
  E --> F["6 셸 명령은 격리 · 파일 도구 · MCP 는 권한 규칙"]
```

## 단계

1. **사람 → `loop run`.** `commands/loop.sh:cmd_run`
2. **사전 점검.** OS 를 본다(macOS 는 sandbox-exec, Linux · WSL2 는 bubblewrap · socat). 안 되면 멈춘다. 켠 설정과 OS 별 주의를 알린다. `lib/sandbox.sh:sandbox_platform_problem` · `sandbox_platform_notes`, `commands/feature/prepare.sh:check_sandbox_ready`
3. **설정 모으기.** `loop.headless.sandbox` 의 목록(허용 주소 · 쓰기 폴더 · 읽기 금지 · 로컬 포트 · 소켓 · Mach 조회 · 샌드박스 밖 명령)을 루트와 워크스페이스에서 합친다. `lib/sandbox.sh:sandbox_lists_json` · `sandbox_settings_json`
4. **값 계산.** `envFromCommands`(예: `JAVA_HOME` ← `/usr/libexec/java_home`)를 샌드박스 밖에서 돌려 설정의 `env` 로 넘긴다. 이미 값이 있으면 그대로 둔다. `sandbox_env_json`
5. **claude 실행.** `--settings` 에 샌드박스 설정을 넣는다. 샌드박스 밖으로 다시 실행하는 길은 닫는다(`allowUnsandboxedCommands: false`).
6. **실행 중.** 셸 명령과 그 자식은 격리된다. Read · Edit · Write · MCP · 훅은 샌드박스 밖이고 권한 규칙이 맡는다.

## 갈림길

| 상황 | 어떻게 알아채나 | 다음 |
|---|---|---|
| 이 OS 에서 못 켬(Windows · WSL1 · bubblewrap 없음) | 사전 점검 | 멈춘다 — 샌드박스 없이 조용히 돌지 않는다 |
| Java · Gradle 이 막힘 | (고침) | 프리셋이 로컬 포트 · JAVA_HOME 을 연다(T8) |
| Docker 를 쓰는 시험 | 소켓 거부 | 프로젝트가 소켓을 직접 적는다 — 격리가 약해진다 |
| macOS 에서 Playwright 의 Chromium | 사전 점검 안내 | 뜨지 않는다 — e2e 가 acceptance 인 기능이 남았으면 샌드박스를 끈다(T13) |
| 개발 서버 파일 감시 EMFILE | (고침) | nextjs 프리셋이 FSEvents 조회를 연다(T13) |

## 실제 예시

현장 설정(nextjs · spring + Docker 소켓)으로 시험한 결과(현장 보고 Z8):

```
서버 ./gradlew test --tests …ApplicationTests → 통과(JDK · Gradle 소켓 · Testcontainers)
웹 playwright test → browserType.launch: … bootstrap_check_in … Permission denied (1100)
```

## 왜 이렇게 흐르나

- **운영체제로 막는다.** 사람 없는 루프에는 확인 창을 누를 사람이 없다. 규칙(프롬프트 · 문자열 검사)이 아니라 격리로 막는다.
- **필요한 구멍만.** 빌드 명령 전체를 샌드박스 밖으로 빼면 켜는 뜻이 없다. 로컬 포트 · 특정 소켓 · 특정 Mach 서비스처럼 좁게 연다.
- **값은 밖에서 계산.** JDK 경로는 기계마다 다르고, 샌드박스 안에서는 찾지 못했다(T8).
- **못 켜면 멈춘다.** 샌드박스 없이 조용히 돌면 켰다고 믿는 사람이 속는다(T1~T4).
