# 보고 R — Claude Code Code Mode (관찰 1건)

목차: [README](README.md)

## R1

**보고.** Code Mode(모델이 도구 호출을 JavaScript 로 묶어 `REPL` 도구로 돌린다)를 루프에 쓰려 했다. Claude Code 2.1.332 네이티브 판에서 대화형 첫 사용 확인까지 한 뒤에도, `claude -p` 에서는 환경 변수 · `--settings`(인라인 · 파일) 어느 쪽으로도 REPL 이 생기지 않았다(haiku · sonnet · opus 같음). 대화형에서는 켜진다. 구현자 비용의 약 80% 가 코드 읽기다

**확인.** 맞음 — 공식 문서의 지원 범위가 "터미널의 대화형 `claude` 세션" 이고 `-p` · Agent SDK 는 언급이 없다. 켜기는 사용자 설정의 `CLAUDE_CODE_EXPERIMENTAL_CODE_MODE=1` 뿐이다(프로젝트 설정 파일의 값은 무시한다). 실험 기능이다

**반영.** 넣지 않았다(Claude Code 쪽 제약). `-p` 에서 켜지면 `loop.headless` 로 그 설정을 넘기는 옵션과 구현자 · 검증자 정의의 `tools` 에 `REPL` 을 더한다(문서: 도구 목록이 있는 하위 에이전트는 `REPL` 이 있어야 Code Mode 를 쓴다). 코드 읽기 비용을 줄이는 다른 길(기능에 관련 파일 · 줄을 미리 붙여 주기)은 실측으로 효과를 본 뒤 정한다
