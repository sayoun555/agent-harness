# 독립 검증 — 대조표와 판정

[목차](README.md) · 기준 · 보안 기준: [검증 안내](../guide/review.md)

## 한 줄 요약

게이트를 통과한 기능은 **구현하지 않은 다른 에이전트**(검증자)가 대조표를 채운다. 하네스가 그 대조표에 빠진 항목이나 위반이 있는지 보고 승인 · 반려를 정한다. 검증자가 직접 원장을 바꾸지 않는다.

## 그림

```mermaid
sequenceDiagram
  participant L as 1 루프
  participant H as 하네스 CLI
  participant V as 검증자(서브에이전트)
  L->>H: 2 prompt review ID
  H-->>V: 검증 지시문(기준 · 대조표 항목 · 변경 diff · 게이트 경고)
  V->>V: 3 코드 · 화면 확인
  V->>H: 4 .harness/verdicts/ID.json 저장
  L->>H: 5 feature review ID --verdict-file
  H->>H: 6 빠진 항목 · 위반 판정
  H-->>L: 7 승인(reviewed) 또는 반려(pending)
```

## 단계

1. **루프** → 검증자를 새로 띄운다. 화면 확인 MCP 가 연결돼 있으면 그 MCP 만 가진 검증자로 띄운다. `workflows/feature-loop.js:gateReviewRecord` · `reviewerOf`
2. **하네스 → 검증 지시문.** 담기는 것은 검증 프로토콜, 품질 기준(그 기능 범위의 것 — 보안 대상이면 보안 기준까지), 대조표 항목, 기능 설명 · 상세 설계 · 화면 기준, 변경 diff, 게이트 경고다. `lib/prompts.sh:emit_review_prompt`, `commands/review.sh:print_feature_context`
3. **검증자 → 확인.** 코드를 읽고, 필요하면 화면을 띄워 본다. 코드는 고치지 않는다(편집 도구가 없다).
4. **검증자 → 대조표 저장.** 항목마다 kept · violated · na 와 근거(파일:줄)를 적는다. `lib/verdict.sh:verdict_file_for`
5. **루프 → 제출**(`feature review --verdict-file`). 긴 대조표를 명령 인자로 넘기지 않는다.
6. **하네스 → 판정.** 항목은 고정 둘(REQ 요구 · REG 회귀)과 그 기능의 기준 ID 다. 빠진 항목이 있거나 violated 가 하나라도 있으면 반려다. `commands/feature/gate.sh:judge_checklist` · `review_by_checklist`
7. **결과.** 승인이면 `reviewed`, 반려면 사유를 남기고 `pending` 으로 돌린다(시도 수 +1). 검증 중 생긴 부작용 파일은 되돌린다. `undo_review_side_effects`

경량 모드에서는 3~6 을 루프 끝에 한 번에 한다: 검증자 하나가 검토 전 기능들의 대조표를 저장하고, `feature review-batch` 가 기능마다 판정한다.

## 갈림길

| 상황 | 어떻게 알아채나 | 다음 |
|---|---|---|
| 대조표에 빠진 항목 | 하네스가 항목 목록과 대조 | 반려 — "검증 대조표에 빠진 항목: …" |
| 위반(violated) 하나 이상 | 대조표 | 반려 — 그 항목의 근거가 다음 시도의 지시문에 들어간다 |
| 검증자가 대조표를 못 남김 | 파일 없음 | 빈 대조표로 제출 → 반려 |
| 제출이 원장에 안 적힘 | 원장이 아직 verified | 한 번 더 내고, 그래도면 루프를 멈추고 사람이 제출 |
| 구현 뒤 기준이 바뀜 | 기준 버전 비교 | 판정 결과에 "구현 뒤에 추가된 항목" 을 알린다 |

## 실제 예시

```
$ harness feature review sub --verdict-json '{"checks":[{"id":"REQ","result":"kept",…}],"summary":"x"}'
↩️ review sub: 반려 → pending
# 원장 lastFailure: 리뷰 반려: 검증 대조표에 빠진 항목: REG, Q1, Q2, Q3, Q4, Q5, Q6, Q7, Q8, Q9

$ harness feature review sub --verdict-file .harness/verdicts/sub.json     # 모든 항목을 채운 대조표
✅ review sub: 승인 → reviewed (다음: record)
```

## 왜 이렇게 흐르나

- **구현자와 다른 검증자.** 같은 에이전트는 자기 구현의 빈틈을 보지 못한다.
- **판정은 하네스가.** 검증자의 "괜찮다" 가 아니라 항목별 근거가 모두 있는지를 본다. 빠진 항목은 확인하지 않은 것이다.
- **대조표는 파일로.** 수 KB 대조표를 명령 한 줄에 실으면 안전 분류기에 막힌 적이 있다(현장 보고 J).
- **같은 목록.** 구현 지시문 · 검증 지시문 · 판정이 같은 함수(`set_feature_criteria_scope`)로 기준을 정해 항목이 어긋나지 않는다.
