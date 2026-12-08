# 기능 상세 설계: security-criteria

설명: 보안이 필요한 기능에만 보안 기준(OWASP 기반)과 보안 시험을 붙인다. 다른 기능의 지시문 · 대조표에는 실리지 않는다.
실제로 어떻게 도는지: [workflows/security-criteria.md](../workflows/security-criteria.md)

## 목표

- 인증 · 인가 · 결제 · 개인정보 · 파일 업로드 · 외부 호출처럼 보안이 걸린 기능이 있다. 그 기능의 구현자는 보안 기준과 "확인 방법" 에 적힌 보안 시험을 받고, 검증자는 그 항목을 대조표로 판정한다.
- 보안과 무관한 기능의 지시문 · 대조표에는 보안 기준이 실리지 않는다. 그 기능의 토큰 비용은 그대로다.
- 표시는 설계 단계에서 Claude 가 기능 분해의 "보안" 칸에 걸리는 항목과 이유를 적는다(`S2, S4 — 이유`). 빠뜨려도 게이트가 보안 파일(`review.securityGlobs`) 변경을 보고 표시한다.
- 고른 항목만 붙고, 보안 시험은 그 기능이 새로 만든 것에만 쓴다 — 다른 기능이 만들고 시험한 공용 장치의 시험을 반복하지 않는다.
- 기대는 것:
  - 기준 조립(`lib/criteria.sh` `review_criteria_files`)
  - 기능마다 기준 범위를 정하는 함수(`lib/workspaces.sh` `set_feature_criteria_scope`)
  - 위험 파일 판정(`lib/risk.sh`)
  - 설계 묶음의 기능 분해 표

## 요구와 인수 기준

| 요구 ID | 내용 | 인수 기준 |
|---|---|---|
| R1 | 사용자: "온갖 보안 검사도 하지?" — 지금은 비밀값 정규식 하나뿐이다 | 보안 대상 기능의 검증 대조표에 인젝션 · 인가 · 인증 · 입력 · 민감 정보 · 외부 호출(웹이면 XSS · 토큰 저장 · CSRF · 클라이언트 판단) 항목이 있다 |
| R2 | 사용자: "보안이 필요한 기능만 보안 테스트가 들어가야지" | 표시되지 않은 기능의 구현 · 검증 지시문과 대조표에는 보안 항목이 없다. 보안 대상 기능의 구현 지시문은 보안 시험을 쓰라고 한다 |
| R3 | 사용자: "기본 토큰량 늘어?" — 늘지 않게 | 보안과 무관한 기능의 지시문 크기가 바뀌지 않는다(바이트로 잰다) |
| R4 | 표시를 빠뜨려도 위험한 변경은 보안 검증을 받는다 | 표시 없는 기능이 보안 파일을 바꾸면 게이트 통과 때 보안 대상이 되고, 검증 지시문 · 대조표에 보안 항목이 들어간다. 마이그레이션만 바꾼 기능은 표시되지 않는다 |
| R5 | 사용자: "같은 테스트를 반복할 필요는 없잖아" | 고른 항목만 붙는다. 지시문 · 기준이 "다른 기능이 시험한 공용 장치는 다시 시험하지 않는다" 를 말한다 |

## 현재 코드

- 검증 기준은 프로젝트에 한 벌이다.
  - `review.commonCriteria` → `review.criteria` → `.harness/criteria/*.md` 로 조립된다(`lib/criteria.sh`).
  - 구현 지시문 · 검증 지시문 · 대조표(`lib/verdict.sh` `review_checklist`) · 기준 버전이 모두 같은 목록을 쓴다.
- 워크스페이스 프로젝트는 기능마다 범위를 정한다(`set_feature_criteria_scope` → `CRITERIA_SCOPE`). 대조표가 어긋나지 않게, 지시문을 만드는 곳과 판정하는 곳이 모두 이 함수를 부른다.
- 보안 관련 기준은 백엔드 B8(비밀) 하나다. 스택 주의(`presets/*.json` 의 footgun)에 XSS · 키 노출 · RLS 가 조금 있다.

## 구성 요소

| 구성 요소 | 파일 | 역할 | 왜 필요한가 | 근거 기준 |
|---|---|---|---|---|
| 보안 기준 | design/criteria/security-backend.md, design/criteria/security-frontend.md | S1~S6(서버) · S7~S10(웹) | R1 | C1 |
| 프리셋 목록 | presets/_defaults.json, presets/spring.json, presets/python.json, presets/nextjs.json | `review.securityCriteria` — 스택마다 붙일 보안 기준 파일 | R1 · R2 | C1 |
| 조건부 조립 | lib/criteria.sh, lib/workspaces.sh, lib/features.sh | 기능 범위가 보안 대상일 때만 보안 기준을 더한다 | R2 · R3 | C1 |
| 표시 | commands/feature/prepare.sh, commands/feature/manage.sh, commands/feature/query.sh | `feature add|edit --security 이유` · 목록의 `[보안]` | R2 | C1 |
| 안전망 | commands/feature/gate.sh | 게이트 통과 때 위험 파일을 바꿨으면 표시한다 | R4 | C1 |
| 설계 묶음 | lib/design.sh, commands/design.sh, design/templates/design-group.md, design/templates/feature.md | 기능 분해의 선택 열 "보안" — 검사 · 새 기능 파일 머리 · import | R2 | C1 |
| 지시문 | lib/prompts.sh, commands/review.sh | 구현 지시문의 `[보안 대상]` 절, 검증 문맥의 범위 맞춤 | R2 · R4 | C1 |
| 설계 단계 안내 | skills/harness/SKILL.md | 언제 보안 칸에 적는가 | R2 | C2 |

## 인터페이스

### 명령줄 인자

```
harness feature add … [--security 이유]
harness feature edit ID --security 이유      # '' 이면 지운다
```

### 설정

```json
"review": { "securityCriteria": ["security-backend.md"] }
```

이름이면 하네스의 `design/criteria/`, 경로면 프로젝트 파일이다(`review.criteria` 와 같은 규칙). 워크스페이스는 범위의 것을 합친다.

### 설계 묶음 — 기능 분해의 선택 열

| id | 설명 | acceptance | 화면 | 앞 기능 | 보안 |
|---|---|---|---|---|---|
| login | 로그인 | … | - | - | 인증 — 비밀번호 · 세션 |
| list | 목록 화면 | … | … | login | - |

`-` 나 빈 칸이면 표시하지 않는다. 그 밖의 글은 표시와 이유다.

### 시그니처

```bash
feature_security_state <id>   # → yes | no (원장의 security 가 있으면 yes)
CRITERIA_SECURITY             # all(기능 없음 — 목록 · 보고서) | yes | no. set_feature_criteria_scope 가 정한다
```

불변식: 같은 기능에 대해 구현 지시문 · 검증 지시문 · 대조표 판정이 같은 기준 목록을 본다. 셋 다 `set_feature_criteria_scope` 를 부른다.

## 데이터

### 원장 `.harness/features.json` 의 기능

| 필드 | 타입 | 제약 | 설명 |
|---|---|---|---|
| `security.by` | string | `설계` · `사람` · `보안 파일` | 누가 표시했나 |
| `security.reason` | string | 비어 있지 않다 | 왜 보안 대상인가(보안 파일이면 그 파일들) |
| `security.items` | string[] | 선택, 보안 기준에 있는 ID | 고른 항목. 없으면 그 스택의 보안 항목 모두 |

마이그레이션: 없음 — 새 선택 필드다.

## 연산 명세

### 보안 기준을 더하는가 (`review_criteria_files`)

- 입력: `CRITERIA_SECURITY`, 범위의 `review.securityCriteria`.
- 규칙:

| CRITERIA_SECURITY | 결과 |
|---|---|
| `yes` | 기본 기준 + 보안 기준 |
| `no` | 기본 기준만 |
| `all`(기능 없이 부름: `criteria list` · 보고서 · diff 검토) | 기본 기준 + 보안 기준 — 있는 기준을 모두 보인다 |

| 케이스 | 입력 | 기대 |
|---|---|---|
| 보안 대상 기능의 구현 지시문 | security={by:설계}, spring | S1~S6 이 있고 대조표에도 있다 |
| 무관한 기능 | security 없음, spring | S 항목이 없다, 지시문 크기가 이 기능을 넣기 전과 같다 |
| 기능 없이 목록 | `criteria list` | S 항목이 보인다 |
| 보안 기준이 없는 스택 | security 있음, generic | 기본 기준만(붙일 파일이 없다) |

### 위험 파일 안전망 (게이트 통과 때)

- 규칙: 표시 없는 기능이 게이트를 통과할 때, 그 기능의 변경(범위가 있으면 범위, 없으면 바뀐 파일)에 `review.securityGlobs` 에 걸리는 파일이 있으면 `security = {by: "보안 파일", reason: <파일들>}` 로 표시한다. 이미 표시가 있으면 바꾸지 않는다.
- 왜 `approval.riskGlobs` 가 아닌가: 처음에는 그것을 썼다. 그런데 사람 승인용 목록에는 마이그레이션(flyway · liquibase · alembic)처럼 되돌리기 어려울 뿐 보안과 무관한 것이 있어, 스키마만 바꾸는 기능까지 보안 대상이 됐다(사용자 지적 "보안 조건이 뭐야"). 목록을 나눴다.

| 케이스 | 입력 | 기대 |
|---|---|---|
| 보안 파일 변경 | 표시 없음, `src/auth/login.js` 변경, securityGlobs `*auth*` | 표시됨(by 보안 파일), verify 출력에 알림 |
| 무관한 변경 | 표시 없음, `src/math.js` | 표시 없음 |
| 이미 표시 | by 설계 | 그대로 |

### 항목 고르기 (`security_json` · `security_items_files`)

- 입력: `--security` 값 또는 보안 칸 — `S2, S4 — 이유` 또는 `이유`.
- 규칙: 앞에 `S숫자` 목록과 ` — `(또는 ` - `)가 있으면 항목이다. 보안 기준에 없는 ID 면 멈춘다. 항목이 있으면 보안 기준 파일에서 머리(원칙)와 그 항목의 절만 남긴 사본(`.harness/runs/criteria/<파일>.<항목들>.md`)을 쓴다. 같은 항목이면 같은 내용이라 기준 버전이 흔들리지 않는다.

| 케이스 | 입력 | 기대 |
|---|---|---|
| 항목 둘 | `S2, S4 — 남의 기록` | items [S2, S4], 지시문에 S2 · S4 만, 대조표에 S3 없음 |
| 항목 없음 | `인증` | items 없음, 그 스택의 보안 항목 모두 |
| 없는 항목 | `S99 — x` | 멈춤 — "보안 기준에 없다 (있는 것: …)" |

### 표시 바꾸기 (`feature edit --security`)

- 규칙: 받은 판정(verified · reviewed)은 무효로 하고 게이트부터 다시 한다(대조표 항목이 바뀐다). 설계 문서를 바꿀 때와 같다.

| 케이스 | 입력 | 기대 |
|---|---|---|
| 판정 받은 기능에 표시 | verified, `--security 인가` | pending |
| 지우기 | `--security ''` | security 없음 |
| 대기 중 기능 | pending | pending 그대로, 표시됨 |

## 처리 흐름

```
설계 단계: Claude 가 기능 분해의 보안 칸에 이유를 적는다 → design import → 원장 security {by: 설계}
구현: emit_implement_prompt → set_feature_criteria_scope(보안 yes) → 지시문에 [보안 대상] 절 + 보안 기준
게이트 통과: 표시 없고 보안 파일(review.securityGlobs) 변경 → security {by: 보안 파일}
검증: emit_review_prompt · judge_checklist → set_feature_criteria_scope → 대조표에 S 항목
```

동시 수정: 없음 — 원장 변경은 기존 `set_feature_fields`(원장 잠금)로 한다.

## 오류 처리

| 상황 | 감지 | 응답 · 코드 | 보이는 것 | 기록 |
|---|---|---|---|---|
| `--security` 값이 비었는데 add | 인자 검사 | EXIT_USAGE | "보안 대상의 이유를 적는다" | 없음 |
| 보안 기준 파일 이름이 틀림 | `resolve_criteria_files` | 경고하고 뺀다(지금 규칙) | 경고 줄 | 없음 |
| 구현 뒤 표시됨(안전망) | 기준 버전 비교 | 지금처럼 알림 | "구현 뒤에 추가된 항목: S1…" | 없음 |

## 화면·상태

없음 — CLI 와 지시문만 바뀐다.

## 설계 결정

| ID | 결정 | 선택 | 근거 기준 | 상태 | 이유 |
|---|---|---|---|---|---|
| D1 | 어디에 붙이나 | 표시된 기능의 지시문 · 대조표에만 | C1 | 결정됨 | R2 · R3 |
| D2 | 기준 모양 | 항목마다 따로(S1~S10), 짧게 | C1 | 결정됨 | 검증자가 항목마다 판정해야 반려 이유가 분명하다. 표시된 기능에만 실리니 묶어서 줄일 까닭이 줄었다 |
| D3 | 누가 표시하나 | 설계 단계의 Claude + 게이트의 보안 파일 안전망(`review.securityGlobs`) | C2 | 결정됨 | 설계가 가장 먼저 안다. 빠뜨린 것은 보안 파일 목록으로 잡는다. 승인용 riskGlobs 는 마이그레이션이 섞여 있어 쓰지 않는다 |
| D6 | 항목 고르기 | 보안 칸에 항목을 적으면 그 항목만 | C1 | 결정됨 | R5 — 쓰지 않는 항목의 기준 · 시험을 싣지 않는다. 실측: 항목 둘 +932 토큰(모두는 +1,813) |
| D7 | 시험 범위 | 그 기능이 새로 만든 경로 · 입력 · 저장에만. 공용 장치는 거치는지만 | C1 | 결정됨 | R5 — 인증 필터 같은 장치는 만든 기능이 한 번 시험한다. 쓰는 기능마다 다시 쓰면 같은 시험이 쌓인다 |
| D4 | 표시 바꾸면 | 판정 무효 | C1 | 결정됨 | 대조표 항목이 바뀐다 |
| D5 | 기능 없이 부를 때 | 보안 기준도 보인다 | C1 | 결정됨 | `criteria list` 가 있는 기준을 숨기면 사람이 모른다 |

버린 선택지:

| 선택지 | 버린 이유 |
|---|---|
| 모든 기능에 보안 기준 | 사용자 요구(R2). 서버 기준 6개면 지시문마다 약 1,500 토큰(실측: 기준 하나 251 토큰) |
| 보안 항목 하나로 묶기 | 표시된 기능에만 실리면 비용 차이가 작다. 묶으면 어느 점을 어겼는지가 note 에만 남는다 |
| 파일 이름 · 키워드로 자동 판단 | 이름이 보안을 말해 주지 않는다(예: `account.ts`). 사람이 정한 위험 파일 목록만 쓴다 |
| 의존성 · 비밀 검사 도구(npm audit · gitleaks) | 기능이 아니라 프로젝트 단위 검사다 — 따로 선택 기능으로 다룬다(이 설계 밖) |
| android · unreal 보안 기준 | 서버 · 웹과 항목이 다르다(내보낸 컴포넌트 · 저장소 · 네트워크 설정). 필요해지면 만든다 |

## 검증 계획

| 구성 요소 | 수준 | 케이스 · 시나리오 | 명령 | 요구 ID |
|---|---|---|---|---|
| 조건부 조립 | 통합 | 보안 대상 · 무관 · 목록 · 보안 기준 없는 스택 | bash tests/run.sh (test_security_criteria_only_for_marked_features) | R1, R2, R3 |
| 안전망 | 통합 | 위험 파일 · 무관 · 이미 표시 | bash tests/run.sh (test_gate_marks_security_when_risky_files_change) | R4 |
| 표시 바꾸기 | 통합 | 판정 무효 · 지우기 · 대기 | bash tests/run.sh (test_security_mark_edit_reopens) | R2 |
| 설계 묶음 | 통합 | 보안 열 import · 새 기능 파일 머리 | bash tests/run.sh (test_design_import_carries_security_column) | R2 |
| 토큰 | 인수 | 무관한 기능의 지시문 바이트가 그대로, 보안 대상 기능의 증가를 토큰으로 잰다 | claude -p 로 잰다 | R3 |

## 구현 순서

1. 시험부터 쓴다 — 실패를 본다.
2. 보안 기준 파일 · 프리셋 목록.
3. 조건부 조립(`CRITERIA_SECURITY`) · 표시 · 목록.
4. 안전망 · 지시문 절 · 검증 문맥 범위 맞춤.
5. 설계 묶음 열 · 양식 · 스킬.
6. 토큰 실측 · 전체 검사 · 문서.

## 하지 않는 것

- 의존성 취약점 · 비밀 탐지 도구 실행(프로젝트 단위 선택 기능 — 따로).
- android · unreal · generic 의 보안 기준.
- 키워드로 보안 대상 추측.

## 확인 결과 (구현 뒤)

- 시험 4개가 모두 통과했다.
  - `test_security_criteria_only_for_marked_features`: 무관한 기능의 구현 지시문이 바이트까지 같다. 보안 대상은 S 항목까지 채워야 승인된다.
  - `test_gate_marks_security_when_risky_files_change`
  - `test_security_mark_edit_reopens`
  - `test_design_import_carries_security_column`
- 토큰 실측(haiku, `--tools ""`, 입력 토큰 합의 차이):
  - 서버 기준 파일 +1,813, 웹 기준 파일 +1,163(기본 38,516 → 40,329 · 39,679).
  - 지시문 하나마다 이만큼이고, 표시된 기능에만 붙는다.
- 골든 시험의 기능은 `PaymentClient.java`(spring) · `auth.ts`(nextjs)를 바꾼다. 보안 글롭에 걸려 안전망이 보안 대상으로 표시했고, 그 검증 지시문에 보안 항목이 들어간다 — R4 가 실제 출력으로 보인다.
- 고친 뒤(R5): `test_security_items_limit_criteria`, 마이그레이션만 바꾼 기능은 표시되지 않는다(`test_gate_marks_security_when_risky_files_change`). 항목 둘(S2 · S4)의 기준 사본 +932 토큰.
