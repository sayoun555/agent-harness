# S04. excludedCommands 는 격리되지 않는다 — 좁게 쓰고, 쓰기 경로로 대신한다

목차: [README](README.md) · 방법: [S00](S00-plan.md)

## 단점

- `loop.headless.sandbox.excludedCommands` 는 Claude Code 의 `sandbox.excludedCommands` 로 넘어간다.
- 그 명령은 샌드박스 밖에서 사용자 권한 그대로 돈다. 사전 점검이 "격리되지 않는다" 고 알린다(`commands/feature/prepare.sh`).

## 조사 — 어디까지 빠지나

Claude Code 문서([settings-reference](https://code.claude.com/docs/en/settings-reference))의 규칙.

| 경우 | 샌드박스 밖으로 빠지나 |
|---|---|
| 명령 전체가 항목에 맞음 (`docker compose up` ↔ `docker compose *`) | 빠진다 |
| 복합 명령의 일부만 맞음 (`npm ci && docker build .`) | 안 빠진다 — "every part must now match"(changelog) |
| `cd`, 리다이렉션(`> build.log`), 명령 치환, 서브셸, `if` · `for` | 안 빠진다 |
| 전체 경로(`/usr/local/bin/docker ps`), 변수에서 온 명령 이름 | 안 빠진다 |
| `sudo` · `eval` · `xargs` · `unshare` 로 시작 | 안 빠진다 |

- 빠진 명령도 권한 규칙을 거친다. 하지만 "The `excludedCommands` list isn't a security boundary"(같은 문서).
- 예전에는 복합 명령의 한 부분만 맞아도 전체가 빠졌다. 지금은 고쳐졌다(changelog: "Fixed a `sandbox.excludedCommands` glob exempting an entire compound Bash command…").
  - 그래서 Claude Code 판이 낮으면 위험이 더 크다. 이 수정이 들어간 판 번호는 **확인하지 못함.**

**남는 위험.** 맞는 명령 하나만으로도 격리를 벗어날 수 있다.
- `docker *` 라면 `docker run -v ~:/h alpine cat /h/.ssh/id_rsa` 가 그대로 돈다. 모델이 인자를 정한다.
- 그래서 항목이 넓을수록(`docker *`) 위험이 크다.

## 보완안

1. **프리셋은 excludedCommands 를 쓰지 않는다(지금 그대로).** 지금 모든 프리셋이 비어 있다. Docker 소켓도 프리셋이 주지 않는다(`presets/_defaults.json` 의 설명).
2. **쓰기만 필요하면 `allowWrite` 로 대신한다.**
   - 문서도 같은 권고다: "When a tool only needs to write somewhere specific, `filesystem.allowWrite` keeps it sandboxed".
   - T8 의 Gradle · npm 은 모두 쓰기 경로 · 로컬 소켓 · 환경 변수로 풀었다. excludedCommands 가 필요 없었다.
3. **사전 점검의 알림을 더 구체적으로 한다.**
   - 지금: "샌드박스 밖에서 도는 명령 — 격리되지 않는다: docker compose *".
   - 더할 것: 항목이 `*` 하나로 넓게 열리면(`docker *` · `npx *` · `bash *` 처럼 명령 이름 하나 + `*`) "인자를 모델이 정한다 — 더 좁게(예: `docker compose up *`)" 를 덧붙인다.
   - **왜 막지 않고 알리기만 하나:** 사용자가 위험을 알고 고른 설정일 수 있다. 하네스가 사용자 설정을 거부하지 않는다(T2 와 같은 원칙).
4. **e2e 처럼 하네스가 아는 일은 하네스가 밖에서 돌린다(S01).** 모델이 인자를 정하는 길을 만들지 않는다.

## 버린 방법

| 방법 | 버린 이유 |
|---|---|
| excludedCommands 를 아예 받지 않는다 | Docker Compose 로 DB 를 띄우는 저장소처럼 다른 길이 없는 경우가 있다. 알리고 맡긴다 |
| 빠진 명령의 인자를 하네스가 검사한다 | Claude Code 가 명령을 실행하는 지점에 하네스가 끼어들 길이 없다. 훅(PreToolUse)으로 할 수는 있다. 하지만 셸 문법을 다 해석해야 하고, 그 해석이 틀리면 잘못된 안심만 준다 |
| `allowUnixSockets: ["/var/run/docker.sock"]` 로 Docker 를 연다 | 호스트 전체에 닿는다([문서](https://code.claude.com/docs/en/agent-sdk/python)). S01 실험 4 에서도 소켓 하나로 빠져나갔다 |
