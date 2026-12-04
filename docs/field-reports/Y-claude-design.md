# 보고 Y — Claude Design 연동 제안 (2026-12-03)

목차: [README](README.md)

반영 커밋: `64f4d5b`(시험 기록), `084490d`(구현). 둘 다 2026-12-03.
- 시험 원문(바이너리 판정 · 토큰 실측 · 샌드박스): [research/claude-design.md](../research/claude-design.md)
- 기능 설계(요구 · 인터페이스 · 설계 결정 D1~D6 · 버린 선택지): [design/claude-design.md](../design/claude-design.md)

## Y1 — 기능에 Claude Design 화면을 붙여 구현자가 읽고 검증자가 대조하게 하자

**보고.**
- 앱 화면의 기본기가 빠진 것은 루프가 "앱 화면" 이라는 틀 없이 기능마다 화면을 만들어서다.
- 제안:
  - 지금 화면을 Claude Design 에 올려 다듬는다.
  - 하네스가 "Claude Design 지원" 을 한다: 기능에 디자인 파일을 붙이고, 구현자가 읽고, 검증자가 대조한다.
- 그 전까지는 결과를 디자인 참고 자료로 넘긴다.

**확인.**
- 하네스 세션은 처음에 "올리기 · 다듬기는 사람이 할 일" 이라고 답했다. 틀렸다.
  - 근거는 도구 설명 한 줄(`DesignSync` 의 "사용자가 시작한 /design-sync 와만 쓴다")뿐이었다.
- 시험하니 Claude 가 `/design`(Artifact 도구)으로 화면을 만들고, 읽고, 고친다.
- 사람 없는 실행 · 하네스 샌드박스 · 도구를 제한한 하위 에이전트에서도 된다.
  - 조건: 환경 변수 `CLAUDE_CODE_ARTIFACT=1` 과 `Artifact` 허용 규칙.
- 다만 루프가 원본을 읽게 하면 Artifact 도구 하나가 에이전트마다 시작 비용 약 23,500 토큰이다(실측 39,470 → 63,013).

**원인.**
- 제안이 가리킨 문제(앱 화면의 기본기가 빠짐)의 원인은 현장의 판단이다. 하네스 쪽에서 확인한 기록은 없다 — 확인하지 못함.
- 하네스 쪽 사실: 원장의 화면 기준은 Figma 하나뿐이었다(`--figma`, design/claude-design.md "현재 코드"). Claude Design 화면을 붙일 자리가 없었다.

**반영.**
- 설계 단계의 Claude 가 화면을 만들고, 사람은 고르기만 한다(`skills/harness/SKILL.md` 의 설계 단계 안내).
- 고른 화면의 파일 사본을 설계 문서 옆 `screens/<id>/` 에 바이트 그대로 저장한다.
- 원장에 `claudeDesign {link, screens}` 로 붙인다(`feature add|edit --claude-design [--screens]`, `lib/screens.sh`).
  - 링크 모양 · 프로젝트 안 사본 · Figma 와 함께 두지 않기를 검사한다.
  - 바꾸면 판정을 무효로 한다.
- 구현 지시문은 사본 파일 목록과 만드는 법을 준다(`lib/prompts.sh`). 만드는 법: `Read` 로 읽기 · 고치지 않음 · 디자인 시스템 우선 · 없으면 판단 요청.
- 검증 문맥은 대조 기준을 준다(`commands/review.sh`).
- `design check` 는 Claude Design 링크인데 사본이 없으면 막는다. `design import` 는 링크로 Figma · Claude Design 을 가른다.
- 루프는 Artifact 도구 · claude.ai 연결 없이 사본을 `Read` 로 읽는다. 에이전트 정의 · 도구 · 넘기는 인자는 바뀌지 않는다.

**왜 이렇게 고쳤나.** (design/claude-design.md "D1 의 근거")
- 루프가 원본을 Artifact 도구로 읽는 길을 버린 이유는 셋이다.
  - 에이전트를 띄울 때마다 약 23,500 토큰이 든다. 구현자 시도 · 검증자마다 붙는다.
  - 쓸 수 있는 조건이 많다: 로그인 · 요금제 · 조직 정책, SDK 진입점은 기본 꺼짐. 하나라도 빠지면 루프가 디자인을 못 본다.
  - 사람이 고치는 원본은 기준이 움직인다. 사본은 저장소에 고정되고 diff 로 보인다.
- 사본으로 충분하다: 화면 파일이 크기 · 색 · 글꼴 · 문구 · 배치를 인라인 스타일로 담는다(시험 결과물 2,294바이트 HTML + 294바이트 캔버스).
- 바꾸면 판정을 무효로 하는 이유: 사본이 계약이다. 바뀌면 받은 판정의 근거가 사라진다(D4).
- Figma 와 함께 두지 않는 이유: 두 기준이 다르면 구현자 · 검증자가 무엇을 따를지 모른다(D5).
- 디자인을 Claude 가 만드는 이유: 사용자가 "디자인을 왜 사람이 하나" 라고 했고, 사람 없는 실행에서도 `/design` 이 결과물을 만들었다. 고르기는 취향 · 제품 결정이라 사람이 한다(D6).
- 그 밖에 버린 것(디자인 전용 에이전트 · 고정 파일 사본 · 렌더 이미지 · CLI 가 받아 오기)은 설계 문서의 표에 있다.

**확인한 범위.** 샌드박스 `loop run` 으로 끝에서 끝까지 돌렸다: 사본 값 그대로 구현 → 게이트 → 검증 승인 → 기록. 0.84달러, 사본 무변경(`084490d` 본문).

**시험.** `test_claude_design_attaches_screens_to_feature`, `test_claude_design_change_reopens_judged_feature`, `test_claude_design_reaches_brief_and_review`, `test_design_import_routes_claude_design_screens` (`084490d`)
