# 샌드박스 루프의 단점과 보완 방법

샌드박스 루프(`loop.headless.sandbox`)의 단점마다 보완할 길을 찾아 시험한 기록이다(2026-12-29, 모델 호출 없음).

| 번호 | 항목 | 한 줄 요약 | 파일 |
|---|---|---|---|
| S00 | 방법과 권고 순서 | 시험 환경 · 무엇부터 할지 · 버린 큰 방향 | [S00-plan.md](S00-plan.md) |
| S01 | macOS 브라우저 | 브라우저 서버만 밖에, 좁힌 프로필로 — e2e 4/4 통과 | [S01-macos-browser.md](S01-macos-browser.md) |
| S02 | 샌드박스 밖 도구 | 파일 도구 · MCP · 훅 — 읽기 막음 규칙, MCP 감싸기 | [S02-outside-sandbox-tools.md](S02-outside-sandbox-tools.md) |
| S03 | 허용 목록 부담 | 막힌 기록을 모아 보여 준다 — 세션 기록 · 커널 로그 | [S03-allowlist-learning.md](S03-allowlist-learning.md) |
| S04 | excludedCommands | 격리 경계가 아니다 — 좁게, 쓰기 경로로 대신 | [S04-excluded-commands.md](S04-excluded-commands.md) |
| S05 | 조용한 실패 | 실행 뒤 기록, 시작 전 탐침(판 차이 주의) | [S05-silent-failures.md](S05-silent-failures.md) |
| S06 | 확인 규칙 | 바꾸지 않는다 — 사용자 규칙은 사용자가 | [S06-ask-rules.md](S06-ask-rules.md) |
| S07 | 플랫폼 | Linux bubblewrap 에서 Chromium · WebKit 뜸, Windows 는 WSL2 · 컨테이너 | [S07-platforms.md](S07-platforms.md) |
| S08 | 개발 서버 파일 감시 | 알림 서비스 열기(끝남) · 폴링은 마지막 수단 | [S08-dev-server-watch.md](S08-dev-server-watch.md) |
