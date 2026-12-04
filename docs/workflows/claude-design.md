# Claude Design 화면

[목차](README.md) · 설계: [design/claude-design.md](../design/claude-design.md) · 시험 기록: [research/claude-design.md](../research/claude-design.md)

## 한 줄 요약

Figma 가 없는 화면은 설계 단계의 Claude 가 Claude Design 으로 만들고 사람은 고르기만 한다. 고른 화면의 파일 사본을 저장소에 두고, 루프의 구현자는 그 사본을 읽어 만들고 검증자는 대조한다.

## 그림

```mermaid
sequenceDiagram
  participant P as 사람
  participant C as 설계 세션의 Claude
  participant A as Claude Design(Artifact)
  participant R as 저장소
  participant L as 루프
  C->>A: 1 화면 만들기(/design)
  A-->>P: 2 링크
  P->>C: 3 고르기 · 고칠 점
  C->>R: 4 화면 · 캔버스 파일 사본(screens/<id>/) · 링크
  R->>R: 5 design check · import → 원장 claudeDesign
  L->>R: 6 구현자 · 검증자가 사본을 Read
```

## 단계

1. **Claude → 화면 만들기.** 설계 세션에서 Artifact 도구로 Design 유형 결과물을 만든다(`/design <브리프>` 와 같은 일). 브리프에는 기능 설명 · 화면 상태 · 고른 팔레트를 넣는다. 스킬: `skills/harness/SKILL.md`
2. **사람 → 링크를 연다.** 본인만 열 수 있는 `https://claude.ai/artifact/…`.
3. **사람 → 고르기.** 고칠 점은 말로 전하고 Claude 가 고친다.
4. **Claude → 사본 저장.** 그 디자인만의 파일(`*.dc.html` · `canvas.json`)을 설계 문서 옆 `screens/<기능 id>/` 에 바이트 그대로 둔다. Design 유형의 고정 파일은 빼고, 화면 칸에는 링크를 적는다.
5. **하네스 → 검사 · 가져오기.** `design check` 는 사본이 없으면 막는다. `design import` 는 원장에 `claudeDesign {link, screens}` 를 넣는다. `lib/screens.sh:claude_design_json`, `commands/design.sh:cmd_import`
6. **루프 → 사본 읽기.** 구현 지시문에 사본 파일 목록과 만드는 법이, 검증 문맥에 대조 기준이 들어간다. 구현자 · 검증자는 `Read` 로 읽는다. `lib/prompts.sh:feature_brief_block`, `commands/review.sh:print_claude_design_reference`

## 갈림길

| 상황 | 어떻게 알아채나 | 다음 |
|---|---|---|
| 설계 세션에 Artifact 도구가 없음 | 도구 목록 | 사람에게 알리고 팔레트(디자인 참고 자료) 길로 |
| 사본 폴더가 없음 · 비었음 | `design check` · `feature add` | 막는다 — 사본을 저장한다 |
| 루프 중 사본이 지워짐 | 지시문의 파일 목록이 빔 | 구현자는 추측하지 않고 판단 요청 |
| 디자인을 고침 | 사람 | 사본도 다시 저장 → 원장이 바뀌면 받은 판정은 무효(게이트부터 다시) |

## 실제 예시

샌드박스 루프로 사본이 붙은 기능 하나를 돌렸다.

```
loop run --max 1 → passing ["todo-empty"]
review approve: "빈 목록 화면이 설계 사본과 일치하고 기준 위반 없음"
만든 index.html 은 사본 값 그대로(제목 32px · 본문 15px · 버튼 높이 56px · 문구 셋), 사본 폴더 변경 0줄
```

## 왜 이렇게 흐르나

- **루프는 원본을 읽지 않는다.** Artifact 도구 하나가 에이전트마다 시작 비용 약 23,500 토큰이다(실측 39,470 → 63,013). 쓸 수 있는 조건(로그인 · 요금제 · 조직 정책 · 사람 없는 실행은 기본 꺼짐)도 많다.
- **사본이 계약이다.** 사람이 원본을 계속 고치면 구현과 검증 사이에 기준이 바뀐다. 사본은 저장소에 고정되고 diff 로 보인다.
- **사람은 고르기만.** 사용자: "클로드 디자인을 왜 사람이 해?" — 만드는 것은 Claude 다.
