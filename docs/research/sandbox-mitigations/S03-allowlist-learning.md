# S03. 허용 목록을 사람이 채운다 — 막힌 기록을 모아 보여 준다

목차: [README](README.md) · 출처: [T8](../../troubleshooting/T08-sandbox-build-toolchains.md) · 방법: [S00](S00-plan.md)

## 단점

- 빌드 도구마다 샌드박스에서 더 열어야 하는 것이 다르다.
  - Gradle 은 로컬 소켓, macOS 의 java 는 `JAVA_HOME`, npm 은 캐시 폴더와 레지스트리.
- 프리셋이 아는 스택은 프리셋이 적는다(T8). 모르는 도구가 막히면 사람이 원인을 찾아 `allowWrite` · `allowedDomains` 에 적어야 한다.
- 막혔다는 사실이 한 세션의 도구 출력 안에만 있다. 루프가 끝난 뒤 사람이 볼 곳이 없다.

## 실험 — 막힌 기록이 어디에 남나

**1. Claude Code 세션 기록.** 이 기계의 지난 샌드박스 실험 세션 기록(`~/.claude/projects/…/*.jsonl`)을 찾았다.

```
<sandbox_violations>
deny network-outbound registry.npmjs.org:443 (user denied)
deny network-outbound api.anthropic.com:443 (user denied)
...
```
```
(eval):1: operation not permitted: ~/sbx-probe-18597.txt
```

- 막힌 **통신**은 `<sandbox_violations>` 블록으로 Bash 도구 결과에 남는다. 호스트 이름과 포트가 있다.
- 막힌 **쓰기**는 이 기록에서는 블록 없이 명령의 오류 출력(`operation not permitted: <경로>`)으로만 남았다.
- 이 블록은 시스템 지시문에도 나온다("`<sandbox_violations>` block names a denied host…"). 그래서 찾을 때는 `"<sandbox_violations>\ndeny "` 처럼 내용 줄까지 맞춰야 한다.

**2. srt 라이브러리의 위반 기록.** `SandboxManager.annotateStderrWithSandboxFailures` 로 같은 명령을 돌렸다.

```
touch: ~/srt-v-test4: Operation not permitted
curl: (56) CONNECT tunnel failed, response 403
mkdir: ~/.gradle-fake: Operation not permitted

<sandbox_violations>
deny network-outbound example.com:443 (host is not on the allow list)
</sandbox_violations>
```

- 통신만 잡혔다. 쓰기는 3초를 기다린 뒤 다시 해도 블록에 없었다. 원인은 **확인하지 못함.**

**3. macOS 커널 로그.** `/usr/bin/log stream --style compact --predicate 'eventMessage CONTAINS "deny"'` 를 켜 두고 srt 안에서 쓰기를 시켰다.

```
kernel[0:15ea2a2e] (Sandbox) Sandbox: touch(79444) deny(1) file-write-create ~/srt-v-test8
kernel[0:15ea2a69] (Sandbox) Sandbox: mkdir(79471) deny(1) file-write-create ~/.gradle-fake
```

- 쓰기 막힘이 경로와 함께 잡힌다. 프로세스 이름과 동작(`file-write-create`)도 있다.
- 주의: zsh 에서 `log` 는 내장 명령이다. `/usr/bin/log` 로 불러야 한다.

## 보완안

**1. 루프가 끝나면 막힌 기록을 모아 보여 준다(권고 1순위).**
- `loop run` 이 끝날 때(또는 `harness loop violations`) 이번 실행의 워커 세션 기록을 읽는다.
  - `<sandbox_violations>` 의 `deny network-outbound <호스트>:<포트>` 를 호스트별로 센다.
  - Bash 결과의 `operation not permitted: <경로>` · `Operation not permitted` 앞의 경로를 센다.
- 보고: "막힌 통신 registry.npmjs.org 12회 · 막힌 쓰기 ~/.gradle 3회 — 필요하면 `loop.headless.sandbox.allowedDomains` · `allowWrite` 에 적는다".
- **자동으로 열지 않는다.** 막힌 것이 공격일 수도 있다. 여는 결정은 사람이 한다(T2 의 "하네스는 권한을 스스로 넓히지 않는다" 와 같은 원칙).
- **왜 이 방법인가:**
  - 이미 남는 기록이다. 토큰 0, 새 권한 없음.
  - 하네스는 이미 워커 세션 기록을 찾아 사용량을 읽는다(`lib/session_usage.sh` 의 `session_transcript`). 같은 길로 읽으면 된다.
- 한계: 쓰기 막힘은 명령의 오류 출력 형식에 기댄다. 도구가 오류를 삼키면 놓친다. 그때는 아래 2 가 필요하다.

**2. 새 스택을 처음 켤 때 시험 실행으로 배운다(선택).**
- `harness loop sandbox-learn` 같은 명령이 커널 로그(실험 3)를 켜 둔다. 그리고 프리셋의 빌드 · 시험 명령을 srt 로 한 번 돌린다(모델 없음).
- 막힌 경로 · 호스트를 모아 넣을 목록 초안을 보여 준다.
- macOS 전용(커널 로그). Linux 는 srt 의 seccomp · 프록시 기록이 있다고 README 가 말하지만 시험하지 않았다.
- 한계: srt 와 Claude Code 의 판 차이(S00). 초안일 뿐이다.

## 버린 방법

| 방법 | 버린 이유 |
|---|---|
| 막힌 호스트를 루프가 자동으로 허용 목록에 더한다 | 막힌 것이 데이터 유출 시도일 수 있다. 하네스가 스스로 권한을 넓히지 않는다(T2) |
| 모델에게 "막히면 설정을 고쳐라" 고 시킨다 | 샌드박스 설정은 사용자 결정이다. 실제로 모델은 "샌드박스 설정 변경은 사용자 결정 사항이라 건드리지 않았다" 고 답했다(실험 1 의 기록). 토큰도 든다 |
| `ignoreViolations` 로 시끄러운 위반을 숨긴다 | 보고만 숨기고 막음은 그대로다([문서](https://code.claude.com/docs/en/settings-reference)). 무엇을 열지 정하는 데 도움이 안 된다 |
