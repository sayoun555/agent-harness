# S00. 방법과 권고 순서

목차: [README](README.md) · 단점의 출처: [트러블슈팅 sandbox-loop](../../troubleshooting/sandbox-loop.md) · [T1](../../troubleshooting/T01-sandbox-usage-unreadable.md) · [T2](../../troubleshooting/T02-ask-rules-inside-sandbox.md) · [T8](../../troubleshooting/T08-sandbox-build-toolchains.md) · [T13](../../troubleshooting/T13-macos-sandbox-chromium-and-file-watch.md)

## 시험 방법

모델을 부르지 않았다. 토큰은 0 이다.
- **왜:** 주간 사용량이 한도선 위였다. 격리가 막는지 여는지는 모델 없이도 볼 수 있다. 명령을 격리 안에서 돌려 보면 된다.
- **macOS 격리 재현:** [sandbox-runtime](https://github.com/anthropics/sandbox-runtime) 0.0.84 의 `srt` 를 썼다. Claude Code 의 Bash 샌드박스와 같은 Seatbelt 프로필 생성기를 쓰는 공개 도구다([Claude Code 문서](https://code.claude.com/docs/en/sandbox-environments): "wraps an entire process in the same Seatbelt or bubblewrap isolation that the built-in Bash sandbox uses").
- **손으로 쓴 프로필:** macOS 의 `sandbox-exec -f <파일>` 로 돌렸다.
- **Linux:** Docker Desktop 안의 Ubuntu 24.04.5(`mcr.microsoft.com/playwright:v1.66.1-noble`, `--privileged`)에서 bubblewrap 0.9.0 + srt 0.0.84 로 돌렸다.
- **브라우저:** Playwright 1.66.1(Chromium 161.0.8219.4, WebKit 27.2).

**한계.**
- Claude Code 2.1.356 에 든 sandbox-runtime 의 판은 확인하지 못했다.
  - 다만 T13 에서 Claude Code 샌드박스가 낸 Chromium 오류가 srt 에서 글자 그대로 다시 났다([S01](S01-macos-browser.md) 실험 1).
  - 그래서 "srt 에서 막히면 Claude Code 에서도 막힌다" 쪽은 믿을 만하다. 반대쪽("srt 에서 되면 Claude Code 에서도 된다")은 하나씩 Claude Code 로 확인해야 한다.
- Linux 시험은 Docker Desktop 의 Linux VM 안이다. 맨 Ubuntu 호스트(AppArmor 제한이 켜진 상태)는 아니다.

## 권고 순서

구현 상태(2026-12-29): 1 · 2 는 0.3.32 에 넣었다([design/sandbox-violations](../../design/sandbox-violations.md)). 3 도 0.3.32 에 넣었다([design/sandbox-browser](../../design/sandbox-browser.md)) — 실제 Claude Code 루프 확인은 남았다. 4 도 0.3.32 — 사전 점검이 bubblewrap 을 돌려 보고(`sandbox_bwrap_problem`), 맨 Ubuntu 용 CI 작업 `sandbox-linux` 를 더했다(아직 돌리지 않았다).

| 순서 | 할 일 | 크기 | 항목 |
|---|---|---|---|
| 1 | 루프가 끝나면 막힌 기록을 모아 보여 준다 | 작음 | S03 · S05 |
| 2 | `denyRead` 를 `Read(...)` 막음 규칙으로도 넘긴다 | 아주 작음 | S02 |
| 3 | macOS 브라우저 서버 길 + Playwright MCP 감싸기 | 중간 | S01 · S02 |
| 4 | Linux 를 CI 에서 srt 로 시험, Ubuntu 24.04 안내 | 작음 | S07 |
| 5 | 나머지는 문서만 고친다 | 작음 | S04 · S06 · S08 |

**왜 이 순서인가.**
- **1 이 먼저인 이유:** 이미 남는 기록을 읽기만 한다. Claude Code 는 막힌 통신을 세션 기록에 `<sandbox_violations>` 로 남긴다(S03 에서 확인). 새 위험이 없고 토큰도 들지 않는다. 단점 둘(허용 목록 부담 · 조용한 실패)을 함께 줄인다.
- **2 가 둘째인 이유:** 설정 한 줄이다. 지금은 루프가 `acceptEdits` 모드다. 그래서 작업 폴더 밖 읽기는 확인을 묻고, 답할 사람이 없어 거부된다([문서](https://code.claude.com/docs/en/tools-reference): Read 는 작업 폴더 밖이면 묻는다). 사용자가 루프의 모드를 바꾸면 이 보호가 사라진다. 막음 규칙은 모든 모드에서 걸린다([문서](https://code.claude.com/docs/en/best-practices): "Deny rules hold in every permission mode").
- **3 이 셋째인 이유:** 효과가 가장 크다. e2e 가 인수 기준인 기능을 샌드박스 안에서 끝낼 수 있게 된다. 하지만 하네스가 새 격리 경계(손으로 쓴 프로필)를 책임지게 된다. 기록(1)과 막음 규칙(2)이 먼저 있어야 그 경계가 새는지 볼 수 있다.
- **4:** CI 분만 든다(공개 저장소의 표준 러너는 무료). 미검증을 실측으로 바꾼다.

## 버린 큰 방향

| 방법 | 버린 이유 |
|---|---|
| 루프의 claude 전체를 sandbox-runtime 으로 감싼다 | 파일 도구 · MCP · 훅까지 갇힌다. 그러나 macOS 에서는 Playwright MCP 의 브라우저도 같은 프로필에 갇혀 뜨지 않는다(S01 실험 1). 검증자의 화면 확인이 사라진다. 또 sandbox-runtime 은 "beta research preview" 라 설정 형식이 바뀔 수 있다([문서](https://code.claude.com/docs/en/sandbox-environments)) |
| 루프를 늘 dev container 에서 돌린다 | 격리는 가장 강하다. 하지만 Docker 와 저장소마다의 컨테이너 정의가 필요하다. 또 컨테이너 안에서도 `~/.claude` 의 자격 증명은 빼낼 수 있다([문서](https://code.claude.com/docs/en/devcontainer)). 팀 · 기업용 선택지로 S07 에 둔다 |
| 브라우저가 필요하면 샌드박스를 끈다(지금 안내) | 그 기능만이 아니라 루프 전체가 격리 없이 돈다. S01 의 길이 되면 이 안내를 바꾼다 |
| 모델로 탐침을 돌려 확인한다 | 주간 사용량이 한도선 위였다. 격리 동작은 모델 없이 볼 수 있다 |
