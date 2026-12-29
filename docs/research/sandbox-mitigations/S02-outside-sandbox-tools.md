# S02. 파일 도구 · MCP · 훅은 샌드박스 밖이다 — 읽기 막음 규칙과 MCP 감싸기

목차: [README](README.md) · 방법: [S00](S00-plan.md)

## 단점

Claude Code 의 샌드박스는 Bash 명령과 그 자식 프로세스만 가둔다.
- "Built-in file tools, MCP servers, and hooks still run directly on your host"([문서](https://code.claude.com/docs/en/sandbox-environments)).
- 그래서 세 가지가 격리 밖이다.
  1. Read · Edit · Write 같은 파일 도구.
  2. MCP 서버. 검증자의 Playwright MCP 가 여기에 든다.
  3. 훅(도구 전후에 도는 명령).

## 지금 무엇이 막고 있나

| 대상 | 지금 막는 것 | 근거 |
|---|---|---|
| Edit · Write 로 작업 폴더 밖 쓰기 | `acceptEdits` 는 작업 폴더 밖을 묻는다 → 답할 사람이 없어 거부 | [문서](https://code.claude.com/docs/en/permission-modes): "auto-approval applies only to paths inside your working directory" |
| Read 로 작업 폴더 밖 읽기 | 작업 폴더 밖 읽기를 묻는다 → 거부 | [문서](https://code.claude.com/docs/en/tools-reference): "asks before reading most files outside your working directories" |
| Read 로 작업 폴더 안의 비밀(`.env`) 읽기 | 없다 | — |
| Playwright MCP 의 브라우저 통신 | 없다 — 아무 곳에나 간다 | 아래 |
| 하네스 훅 | 하네스가 쓴 명령만 돈다 | 훅 명령은 모델이 정하지 않는다 |

루프는 `--permission-mode acceptEdits` 로 돈다(`presets/_defaults.json` 의 `loop.headless.args`).

**`denyRead` 는 파일 도구에 걸리지 않는다.**
- Claude Code 는 권한 규칙을 샌드박스 목록에 더한다. "`Read` deny rules to `denyRead`"([문서](https://code.claude.com/docs/en/settings-reference)).
- 반대 방향(샌드박스 `denyRead` → Read 도구)은 문서에 없다.
- 그래서 지금 비밀 읽기를 막는 것은 권한 모드의 "작업 폴더 밖이면 묻는다" 하나뿐이다. 사용자가 루프 인자를 `auto` 나 `bypassPermissions` 로 바꾸면 사라진다.
  - auto 모드는 작업 폴더 밖도 묻지 않고 읽는다([문서](https://code.claude.com/docs/en/permission-modes): "In auto mode, Claude reads files outside your working directories without a prompt by default").

**Playwright MCP 는 통신 제한이 없다.**
- MCP 서버는 "run unconstrained on the host"([문서](https://code.claude.com/docs/en/sandbox-environments)).
- 모델이 `browser_navigate` 로 아무 주소에 가면 샌드박스의 허용 목록을 거치지 않는다. 주소에 데이터를 실어 내보낼 수 있다.
- Playwright MCP 의 `--allowed-origins` 는 "*does not* serve as a security boundary and *does not* affect redirects"([Playwright MCP README](https://github.com/microsoft/playwright-mcp)). 경계로 쓸 수 없다.
- 파일은 기본으로 막는다. 작업 폴더(roots) 밖 파일과 `file://` 이동은 `--allow-unrestricted-file-access` 없이는 막힌다(같은 README).

## 보완안

**1. `denyRead` 를 `Read(...)` 막음 규칙으로도 넘긴다.**
- 루프의 `--settings` 에 `permissions.deny: ["Read(~/.ssh/**)", …]` 를 `denyRead` 목록 그대로 더한다.
- **왜:** 막음 규칙은 모든 권한 모드에서 걸린다([문서](https://code.claude.com/docs/en/best-practices): "Deny rules hold in every permission mode, including auto and bypassPermissions"). 심볼릭 링크로 가리켜도 막힌다([문서](https://code.claude.com/docs/en/permissions): "A symlink that points to a denied file is itself denied").
- Claude Code 가 `Read` 막음을 `denyRead` 에도 더하니, 한 목록으로 두 층을 덮는다.
- 크기: `lib/sandbox.sh` 의 설정 생성에 한 항목. 토큰 증가 없음(설정은 지시문이 아니다).
- 작업 폴더 안의 `.env` 같은 비밀은 이번 범위가 아니다. 앱이 시험에 `.env` 를 읽어야 할 수 있다. 프리셋마다 정할 일이다 — **정하지 않음.**

**2. Playwright MCP 를 브라우저 프로필로 감싼다(macOS).**
- 하네스는 검증자에게 Playwright MCP 를 붙인다(T21, 에이전트별 MCP). 샌드박스를 켰을 때 그 명령을 `sandbox-exec -f <S01 의 프로필 f> npx @playwright/mcp …` 로 바꾼다.
- **왜:** S01 실험 3 · 5 에서 프로필 f 안의 브라우저는 뜨고, 바깥 통신은 막혔다. MCP 도 같은 프로필을 쓰면 경계가 하나다.
- 남는 일:
  - MCP 서버 자체(node)가 프로필 f 안에서 stdio 로 도는지 — **확인하지 못함.**
  - `npx` 가 처음 받을 때 통신이 필요하다. 하네스 캐시에 미리 받아 둬야 한다.
- Linux · WSL2: Chromium 이 bubblewrap 안에서 뜬다(S07). 그래서 srt 로 감쌀 수 있다. 시험하지 않았다.

**3. 작업 폴더 밖 읽기를 아예 막는다(`permissions.blockReadsOutsideWorkingDirectories`).** 고르지 않았다. 아래 표.

## 버린 방법

| 방법 | 버린 이유 |
|---|---|
| `blockReadsOutsideWorkingDirectories: true` | 구현자가 `~/.gradle` · `~/.m2` 의 라이브러리 소스를 Read 로 볼 길이 닫힌다. 막을 것은 비밀 몇 곳이지 바깥 전체가 아니다 |
| claude 전체를 sandbox-runtime 으로 감싼다 | 파일 도구 · MCP · 훅이 모두 갇힌다. 하지만 macOS 에서는 MCP 브라우저도 뜨지 않는다(S01 실험 1). S00 의 버린 큰 방향 |
| Playwright MCP 에 `--allowed-origins localhost` | 문서가 경계가 아니라고 한다. 리다이렉트를 막지 않는다 |
| Playwright MCP 에 `--proxy-server` 로 샌드박스 프록시를 쓴다 | Claude Code 프록시의 포트는 내부 값이라 밖에서 알 수 없다 — **확인하지 못함.** 프로필 f 로 OS 에서 막는 쪽이 단순하다 |
