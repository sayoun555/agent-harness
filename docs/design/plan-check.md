# 기능 상세 설계: plan-check

상태: 구현됨(0.3.31) · "배치" 문구 고침(0.3.35). 효과: [research 22](../research/harness-comparison/22-plan-check-ab.md) — jotai 빈 상태 3/3(옛 2/3), grid 배치는 0.3.31 에서 0/3(화면 위치로 읽힘) → 0.3.35 에서 3/3, 계획 비용 +15%. grid 전체 실행 12 → 16(한 번). 규칙 글의 7 은 남긴다

설명: 계획이 결정 닫기(`prompt plan`, 0.3.30)를 하고 나면, 하네스가 기능마다 열린 겉 동작의 갈래를 따져 봤는지 센다. 결정에 갈래(`kind`)를 달게 하고, `harness plan check` 가 기능마다 빠진 갈래를 보인다. 계획은 빠진 갈래를 한 번 더 보고 결정을 더하거나 "해당 없음" 으로 넘긴다. 막지는 않는다.
근거: [research 19](../research/harness-comparison/19-full-runs-0330.md) · [research 20](../research/harness-comparison/20-grid-content-order.md) · [plan-decisions](plan-decisions.md)

## 목표

- 같은 규칙으로도 계획이 갈래를 빠뜨리는 것을 줄인다.
  - 전체 실행 2회차의 jotai 계획은 task-16 에 형식 · 되돌리기만 정하고 "처음 · 빈 상태" 를 따지지 않았다. 빈 이동 기록이 안 보여 숨은 시험 16 을 잃었다. 1회차 계획은 "visible even when empty" 로 닫아 통과했다(19).
  - 문구를 고친 계획 네 번 가운데 한 번이 이 갈래를 빠뜨렸다(18 · 19).
- grid 에서 찾은 갈래를 더한다. task-18 손잡이를 기존 카드 앞에 끼워 앞 기능 셋(13 · 15 · 16)이 깨졌다. 손잡이만 뒤로 옮기면 12 → 15 였다(20). "기존 화면 · 목록에 새 요소를 어디에 넣나" 는 지금 갈래 목록에 없다.
- 모델을 더 부르지 않는다. 세는 일은 하네스 CLI 가 한다(토큰 0). 계획이 점검 결과를 한 번 읽는 비용만 든다.

## 요구와 인수 기준

| # | 요구 | 인수 기준 |
|---|---|---|
| R1 | 결정에 갈래를 달 수 있다 | `decisions[].kind` 가 갈래 여섯 가운데 하나다. 밖이면 `decisions_json_or_die` 가 거부한다 |
| R2 | "따져 봤지만 정할 것 없음" 을 남길 수 있다 | `planChecked: [kind…]` 를 기능에 둔다. 구현 지시에는 싣지 않는다(토큰 0). edit 은 더한다(빈 값은 지운다) |
| R3 | 하네스가 빠진 갈래를 센다 | `harness plan check` 가 기능마다 결정 · `planChecked` 어디에도 없는 갈래를 보인다. `--json` 도 |
| R4 | 막지 않는다 | 종료 0. 빠진 갈래가 있어도 `feature add` · 루프는 그대로 돈다 |
| R5 | 계획 규칙이 점검을 부른다 | `prompt plan` 끝에 "넣은 뒤 `plan check` 를 한 번 돌려 빠진 갈래를 본다" |
| R6 | 갈래에 "배치" 를 더한다 | `prompt plan` 1 의 갈래 목록에 "배치: 기존 화면 · 목록에 새 요소를 어디에 넣나(기존 자식의 앞 · 뒤)" |

## 현재 코드

- `decisions[]` 는 `{question, answer, reason?, by?}` 다(plan-decisions). 갈래가 없다.
- `prompt plan` 은 갈래 다섯(처음 · 빈 상태 / 표현 / 동작 뒤 / 순서 · 범위 / 실패 때)을 글로만 준다. 따졌는지 확인하는 곳이 없다.
- `design check` 가 설계 문서의 빈 칸을 막는 선례가 있다. 계획 점검은 막지 않는다(R4).

## 구성 요소

| 무엇 | 어디 |
|---|---|
| 갈래 목록(한곳) | `lib/features.sh:PLAN_KINDS` |
| 결정 검사에 kind | `lib/features.sh:decisions_json_or_die` |
| `planChecked` 받기 | `commands/feature/prepare.sh:cmd_add` · `manage.sh:cmd_edit` 의 `--plan-checked a,b` |
| 점검 명령 | `commands/plan.sh:cmd_check`(새 파일) |
| 규칙 글 | `lib/prompts.sh:plan_rules` |

## 인터페이스

### 명령줄

- `harness plan check [--json]` — 원장의 모든 기능을 본다. 출력(사람용):
  ```
  계획 점검 — 기능 20개 중 4개에 따지지 않은 갈래가 있다(막지 않는다)
  - task-16: 처음 · 빈 상태
  - task-18: 배치 · 실패 때
  …
  빠진 갈래를 한 번 더 본다: 정할 것이 있으면 feature edit ID --decisions-json, 없으면 --plan-checked kind
  ```
- `--json`: `{features: [{id, missing: [kind…]}], total, withGaps}`.
- `feature add|edit … --plan-checked empty,failure` — 따져 봤지만 정할 것이 없는 갈래.

### 갈래(kind)

| kind | 이름 | 무엇을 따지나 |
|---|---|---|
| `empty` | 처음 · 빈 상태 | 항목이 없을 때 보이나, 처음 값 |
| `format` | 표현 | 순서쌍 순서, 형식, 문구 |
| `after` | 동작 뒤 | 제출 · 삭제 뒤 어디로, 닫히나 비나 |
| `order` | 순서 · 범위 | 정렬, 경계, 순환 |
| `failure` | 실패 때 | 오류를 어디에 어떤 글로 |
| `placement` | 배치 | 기존 화면 · 목록 · 컨테이너에 새 요소를 넣을 때 기존 자식의 앞 · 뒤(DOM 안 순서). 화면 위치는 배치가 아니라 표현(0.3.35) |

## 데이터

| 칸 | 타입 | 필수 | 뜻 |
|---|---|---|---|
| `decisions[].kind` | 위 여섯 중 하나 | 아니오 | 이 결정이 닫은 갈래 |
| `planChecked` | 위 여섯의 배열 | 아니오 | 따졌으나 정할 것이 없는 갈래 |

마이그레이션 없음 — 없는 칸은 "아직 따지지 않음" 으로 읽는다. 기존 원장은 `plan check` 에서 모든 갈래가 빠진 것으로 나온다(막지 않으니 해가 없다).

## 연산 명세

### `plan check`

- 기능마다 빠진 갈래 = 여섯 − (`by: "plan"` 결정의 kind) − `planChecked`.
- 기능이 다룰 갈래를 줄이지 않는다. 화면이 없는 기능도 여섯을 다 보인다. 해당이 없으면 `--plan-checked` 로 넘긴다 — 판단은 계획이 한다.
- 출력은 빠진 기능만, 원장 순서다. 모두 채웠으면 "빠진 갈래 없음" 한 줄이다.

| 경우 | 입력 | 기대 |
|---|---|---|
| 정상 | task-16 에 kind format · after 결정, planChecked 없음 | `task-16: 처음 · 빈 상태 · 순서 · 범위 · 실패 때 · 배치` |
| 정상 · 다 채움 | 결정 kind 둘 + planChecked 넷 | 그 기능은 나오지 않음 |
| 경계 · 원장 없음 | features.json 없음 | 종료 3(`require_features_file`, 다른 명령과 같다) |
| 경계 · 기능 0개 | 빈 원장 | "원장에 기능이 없다", 종료 0 |
| 오류 · kind | `--decisions-json '[{"kind":"x",…}]'` | 종료 2 |
| 오류 · planChecked | `--plan-checked foo` | 종료 2 |

## 처리 흐름

1. 계획이 `prompt plan` 대로 결정을 닫고 `feature add … --decisions-json`(kind 포함) · `--plan-checked` 로 넣는다.
2. 계획이 `harness plan check` 를 한 번 돌린다.
3. 빠진 갈래가 있으면 기능마다 한 번 더 따진다. 정할 것이 있으면 `feature edit --decisions-json`, 없으면 `--plan-checked`.
4. 두 번째 점검은 하지 않는다 — 고리를 만들지 않는다. 남은 빈칸은 보고서에 개수로만 남긴다(선택, 아래 "하지 않는 것").

동시 수정: 원장 쓰기는 기존 `json_update` 다.

## 오류 처리

| 상황 | 알아채기 | 다음 |
|---|---|---|
| kind · planChecked 가 목록 밖 | 검사 | 종료 2, 목록 안내 |
| 원장 없음 | `require_features_file` | 종료 3 |
| 통과한 기능의 planChecked 를 고침 | — | 그대로 고친다. 구현 · 판정에 쓰이지 않아 다시 열지 않는다(D7) |

## 화면·상태

없음 — CLI 출력 · 원장 칸만. 빈 상태: "빠진 갈래 없음" 한 줄.

## 설계 결정

| # | 선택 | 이유 | 버린 것 |
|---|---|---|---|
| D1 | 세는 일은 CLI(토큰 0) | 계획이 갈래를 빠뜨리는 것이 문제다. 다시 읽게 할 목록만 있으면 된다 | 별도 결정 검토 에이전트(명세를 다시 읽는 비용, 18 에서 버림) |
| D2 | 막지 않는다 | 갈래가 기능마다 다 해당하지는 않는다. 막으면 "해당 없음" 을 기계적으로 채우게 된다 | `design check` 처럼 막기 |
| D3 | "해당 없음" 은 결정이 아니라 `planChecked` | 구현 지시에 실리지 않는다(결정 블록 +222 토큰은 결정 둘 기준이다) | "해당 없음" 을 결정으로 남기기(지시가 커진다) |
| D4 | 갈래 목록은 한곳(`PLAN_KINDS`) | 규칙 글 · 검사 · 점검이 같은 이름을 쓴다 | 글과 코드에 따로 |
| D5 | "배치" 갈래를 더한다 | grid 의 회귀(20)가 지금 갈래 어디에도 없다 | 구현자 규칙만 더하기(계획이 닫으면 시험도 확인한다) |
| D8 | "배치" 는 DOM 안 순서, 화면 위치는 표현(0.3.35) | 0.3.31 문구로는 계획 셋 모두 배치 이름표를 달고 화면 위치만 정했다. 고친 문구로 셋 모두 "카드 뒤에 붙인다" 를 정했다(research 22) | 이름표만 믿기(뜻을 바꾸지 못했다) |
| D6 | 점검은 한 번 | 고리를 만들면 비용이 열린다 | 빠진 갈래가 0 이 될 때까지 |
| D7 | edit 의 `--plan-checked` 는 더한다 · 통과한 기능도 고친다 | 바꾸기로 두면 계획이 갈래 하나만 적어 앞서 따진 것을 지우기 쉽다. 구현 · 판정에 쓰이지 않는 칸이라 다시 열 까닭이 없다 | 결정처럼 목록 바꾸기 · 통과한 기능 거부 |

## 검증 계획

| 요구 | 확인 |
|---|---|
| R1 · R2 | `test_decisions_accept_kind_and_plan_checked` |
| R3 · R4 | `test_plan_check_lists_missing_kinds_and_never_blocks` |
| R5 · R6 | `test_prompt_plan_mentions_check_and_placement` |
| 효과 | 계획만 A/B(jotai · grid, 점검 있음 / 없음, 세 번씩). 잴 것: jotai 16 "빈 기록 보이게" 와 grid 18 "손잡이를 끝에" 를 계획이 닫은 수, 계획 비용 |
| 실행 | 효과가 보이면 전체 실행으로 한 번 더(19 와 같은 환경) |

## 구현 순서

1. `PLAN_KINDS` · 검사(kind · planChecked).
2. `plan check` 명령.
3. 규칙 글(점검 · 배치 갈래).
4. 시험 · 골든.
5. 토큰 실측(규칙 글 증가분, 점검 출력 크기).
6. 계획만 A/B → 결과에 따라 넣을지 정한다.

## 토큰 실측

T27 방식(`claude -p --tools "" --strict-mcp-config`, 빈 글 기준을 뺌).

| 무엇 | 언제 | 토큰 |
|---|---|---|
| `prompt plan` 글(1,909자) | 계획 세션에 한 번 | +1,774 (0.3.30 의 +1,453 보다 +321) |
| `plan check` 출력 — 20개 기능이 모두 갈래 다섯씩 빠짐(가장 나쁨) | 계획 세션에 한 번 | +1,076 |
| 구현 지시 | 기능마다 | 그대로(planChecked 는 싣지 않는다) |

어림(+100 ~ 150)보다 컸다. 갈래마다 이름표(kind)와 배치 갈래의 까닭을 글에 넣었기 때문이다.

## 하지 않는 것

- 막기(D2).
- 보고서에 빈 갈래 싣기 — 사람 할 일을 늘린다. 필요하면 효과를 본 뒤 정한다.
- 갈래를 명세에서 자동으로 고르기(어느 기능에 어느 갈래가 해당하는지 판단은 계획이 한다).
