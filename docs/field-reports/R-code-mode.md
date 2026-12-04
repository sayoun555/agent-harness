# 보고 R — Claude Code Code Mode (관찰 1건)

목차: [README](README.md)

기록 커밋: `3563d81`(2026-11-25, 문서만). 코드는 바꾸지 않았다.

## R1 — Code Mode 가 `claude -p`(루프)에서는 켜지지 않는다

**보고.**
- Code Mode 를 루프에 쓰려 했다. Code Mode 는 모델이 도구 호출을 JavaScript 로 묶어 `REPL` 도구로 돌리는 기능이다.
- Claude Code 2.1.332 네이티브 판에서 대화형 첫 사용 확인까지 했다.
- 그 뒤에도 `claude -p` 에서는 REPL 이 생기지 않았다.
  - 환경 변수로 줘도, `--settings`(인라인 · 파일)로 줘도 같았다.
  - haiku · sonnet · opus 모두 같았다.
- 대화형에서는 켜진다.
- 보고에 적힌 동기: 구현자 비용의 약 80% 가 코드 읽기다.

**확인.**
- 맞음 — 공식 문서의 지원 범위가 "터미널의 대화형 `claude` 세션" 이다. `-p` · Agent SDK 는 언급이 없다.
- 켜기는 사용자 설정의 `CLAUDE_CODE_EXPERIMENTAL_CODE_MODE=1` 뿐이다. 프로젝트 설정 파일의 값은 무시한다.
- 실험 기능이다.

**원인.** 하네스 쪽 결함이 아니다. Claude Code 가 Code Mode 를 대화형 세션에서만 지원한다(위 공식 문서). 루프(`loop run`)는 `claude -p` 로 돈다.

**반영.** 반영하지 않음 — Claude Code 쪽 제약이다. `-p` 에서 켜지면 할 일을 적어 두었다.
- `loop.headless` 로 그 설정을 넘기는 옵션.
- 구현자 · 검증자 정의(`agents/*.md`)의 `tools` 에 `REPL` 을 더한다. 문서: 도구 목록이 있는 하위 에이전트는 `REPL` 이 있어야 Code Mode 를 쓴다.
- 지금 `agents/` 의 정의에는 `REPL` 이 없다(`tools: Bash, Read, Edit, Write, Grep, Glob` 등).

**왜 이렇게 고쳤나.**
- 켤 수 없는 환경에 옵션을 먼저 두지 않았다. `-p` 에서 켜지는 것이 앞선 조건이다.
- 코드 읽기 비용을 줄이는 다른 길(기능에 관련 파일 · 줄을 미리 붙여 주기)은 실측으로 효과를 본 뒤 정한다. 그 실측 결과는 저장소 문서에서 찾지 못했다.

**시험.** 없음.
