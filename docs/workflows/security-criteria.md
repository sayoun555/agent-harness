# 보안 기준 — 보안이 필요한 기능에만

[목차](README.md) · 설계: [design/security-criteria.md](../design/security-criteria.md) · 안내: [guide/review.md](../guide/review.md)

## 한 줄 요약

보안 대상으로 표시된 기능에만, 고른 보안 항목(S1~S10)과 그 보안 시험이 구현 지시문 · 검증 지시문 · 대조표에 붙는다. 다른 기능의 지시문은 한 바이트도 바뀌지 않는다.

## 그림

```mermaid
flowchart TD
  D["1 설계의 보안 칸: S2, S4 — 이유"] --> M["원장 security"]
  H["2 feature add·edit --security"] --> M
  G["3 게이트 안전망: 보안 파일을 바꿈"] --> M
  M --> S["4 기능 범위 정하기: 보안 yes · 항목"]
  S --> I["5 구현 지시문: [보안 대상] · 고른 기준"]
  S --> V["6 검증 지시문 · 대조표: 고른 S 항목"]
```

## 단계

1. **설계 → 보안 칸.** 인증 · 인가 · 결제 · 개인정보 · 업로드 · 외부 주소 호출 · 관리자 기능이면 Claude 가 `S2, S4 — 남의 기록을 고친다` 처럼 적는다. 항목을 빼면 그 스택의 보안 항목 모두. `design import` 가 원장으로 옮긴다.
2. **사람 → `--security`.** 같은 모양으로 붙이고 지운다. 바꾸면 받은 판정은 무효다. `commands/feature/prepare.sh:security_json`
3. **게이트 → 안전망.** 표시 없는 기능이 보안 파일(`review.securityGlobs`)을 바꾸면 게이트 통과 때 표시한다(항목 모두). `commands/feature/gate.sh:mark_security_by_risk`
4. **기능 범위 정하기.** 구현 · 검증 · 판정이 모두 같은 함수로 "이 기능이 보안 대상인가 · 어떤 항목인가" 를 정한다. `lib/workspaces.sh:set_feature_criteria_scope` · `set_feature_security_scope`
5. **구현 지시문.** `[보안 대상]` 절과 고른 항목의 기준이 들어간다. 고른 항목만 담은 사본은 `.harness/runs/criteria/` 에 있다. `lib/criteria.sh:review_criteria_files` · `security_items_files`
6. **검증 · 판정.** 대조표에 고른 S 항목이 들어가고, 채우지 않으면 반려다.

## 갈림길

| 상황 | 어떻게 알아채나 | 다음 |
|---|---|---|
| 보안 기준에 없는 항목 | `security_json` | 멈춘다 — 있는 항목을 알려 준다 |
| 스택에 보안 기준이 없음(android 등) | `review.securityCriteria` 가 빔 | 표시돼도 붙을 기준이 없다 |
| 마이그레이션만 바꿈 | 보안 글롭에 안 걸림 | 표시하지 않는다(승인용 riskGlobs 는 따로) |
| 구현 뒤 안전망이 표시 | 기준 버전 비교 | 검증 때 "구현 뒤에 추가된 항목" 으로 알린다 |

## 실제 예시

```
$ harness feature verify login          # src/auth.js 를 바꾼 기능, 표시 없음
✅ verify login: 통과 → verified (다음: 독립 검증)
🔒 login: 보안 파일(src/auth.js)을 바꿔 보안 대상으로 표시했다 — 검증 대조표에 보안 기준이 들어간다
```

토큰(실측, 지시문 하나마다): 보안 대상이 아닌 기능 0, 항목 둘(S2 · S4) +932, 서버 모두 +1,813, 웹 모두 +1,163.

## 왜 이렇게 흐르나

- **표시된 기능에만.** 사용자: "보안이 필요한 기능만 보안 테스트가 들어가야지". 모두에 붙이면 지시문마다 1,800 토큰이 늘었다.
- **항목을 고른다 · 공용 장치는 다시 시험하지 않는다.** 사용자: "같은 테스트를 반복할 필요는 없잖아". 인증 필터 같은 장치는 만든 기능이 한 번 시험하고, 쓰는 기능은 거치는지만 본다.
- **안전망은 보안 글롭.** 처음에는 승인용 riskGlobs 를 썼는데, 마이그레이션까지 보안 대상이 됐다.
