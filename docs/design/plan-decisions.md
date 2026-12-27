# 기능 상세 설계: plan-decisions

설명: 기능 목록을 원장에 넣기 전에, 명세 전체를 보는 계획 단계가 기능마다 "열린 겉 동작" 을 찾아 닫는다. 열린 겉 동작은 밖에서 보이는데 설명이 정하지 않은 것이다. 먼저 저장소와 다른 기능의 설명에서 찾고, 없으면 기본값을 정한다. 정한 것은 그 기능의 결정(`decisions[]`, `by: "plan"`)과 인수 시험에 적는다. 구현자는 정하지 않고 따른다.
근거: [research/autonomous-decisions.md](../research/autonomous-decisions.md) 1절 · [research 15](../research/harness-comparison/15-followup-findings.md) · [research 16](../research/harness-comparison/16-probe-search-first.md)

## 목표

- 구현자 한 명이 자기 기능 설명 한 덩이만 보고 겉 동작을 정하지 않게 한다.
  - 후속 실험에서 공통 밖으로 잃은 22개 중 17개가 구현자의 겉 동작 선택이었다(15).
  - "먼저 찾기" 규칙(0.3.28) 뒤에도 남은 실패는 저장소에 답이 없는 겉 동작이었다. 빈 이동 기록 숨기기, 리플레이 시작 수가 그 예다(16).
- 결정은 명세 전체를 보는 쪽에서 닫는다. Codex 계획 모드는 "decision complete, where the implementer does not need to make any decisions" 다(1절).
- 사람 손을 늘리지 않는다. `loop.decisions: assume`(기본)에서는 계획이 정하고 남긴다. `ask` 에서만 되돌리기 어려운 것을 3개까지 묻는다(spec-kit 의 최대 3개).

## 요구와 인수 기준

| # | 요구 | 인수 기준 |
|---|---|---|
| R1 | 하네스가 계획 규칙(결정 닫기)을 한곳에서 낸다 | `harness prompt plan` 출력에 열린 겉 동작 갈래 · 먼저 찾기 · 기본값 · 기록 명령이 있다 |
| R2 | 계획이 정한 것은 기능의 결정으로 남는다 | `feature add --decisions-json` 의 `by: "plan"` 이 원장에 남는다. `by` 가 plan · human 밖이거나 질문 · 답이 비면 거부한다 |
| R3 | 계획의 결정을 고칠 수 있다 | `feature edit ID --decisions-json` 이 목록을 바꾼다. 통과한 기능은 거부하고 reopen 을 안내한다 |
| R4 | 구현자 · 시험 주인이 계획의 결정과 사람의 결정을 가려 본다 | 구현 지시에 "[계획에서 정한 것 …]" 블록, 시험 주인 지시에 "계획에서 정한 것" 줄 |
| R5 | 사람은 계획이 정한 것을 참고로 본다(할 일 아님) | 보고서 "## 계획에서 정한 것 — 참고" |
| R6 | ask 모드는 되돌리기 어려운 것만 3개까지 묻는다 | `prompt plan` 의 ask 문구 |
| R7 | 스킬이 계획 때 이 규칙을 따른다 | SKILL.md 1A · 1B 가 `prompt plan` 을 가리킨다 |

## 현재 코드

- `decisions[]`(`{question, answer, reason?}`)는 사람 결정이다. `feature decide` 가 판단 대기에 답할 때, `design import` 가 설계 문서의 "사람 결정" 을 실을 때 생긴다. 구현 지시에는 "[사람이 내린 결정 — 그대로 따른다]" 로 들어간다(`lib/prompts.sh:feature_brief_block`).
- `feature add --decisions-json` 은 배열인지만 본다(`commands/feature/prepare.sh`). `feature edit` 에는 없다.
- 계획 규칙은 SKILL.md 1B 에만 있다. 벤치 계획 프롬프트(`bench/prompts/harness-planner.md`)는 사전 등록으로 고정이다.

## 구성 요소

| 무엇 | 어디 |
|---|---|
| 계획 규칙 글 | `lib/prompts.sh:plan_rules` · `emit_plan_prompt`, `commands/prompt.sh` 의 `plan` |
| 결정 검사 | `lib/features.sh:decisions_json_or_die` (add · edit 이 같이 쓴다) |
| edit 의 `--decisions-json` | `commands/feature/manage.sh:cmd_edit` |
| 구현 · 시험 주인 지시의 블록 | `lib/prompts.sh:feature_brief_block` · `test_owner_prompt` |
| 보고서 참고 절 | `lib/report.sh` |
| 스킬 | `skills/harness/SKILL.md` 1A · 1B |
| 탐침(계획만) | `bench/run-one.sh` 의 `PLANNER_PROMPT` · `PLAN_ONLY`, `bench/prompts/harness-planner-decisions.md` |

## 인터페이스

### 명령줄

- `harness prompt plan` — 계획 규칙을 낸다. 원장이 없어도 된다(계획은 원장을 만들기 전이다). `loop.decisions` 에 따라 마지막 절이 다르다.
- `harness feature add … --decisions-json '[{"question":"…","answer":"…","reason":"…","by":"plan"}]'`
- `harness feature edit ID --decisions-json '[…]'` — 목록 전체를 바꾼다. `'[]'` 는 지운다.

## 데이터

`decisions[]` 항목:

| 칸 | 타입 | 필수 | 뜻 |
|---|---|---|---|
| question | 문자열 | 예 | 열린 겉 동작 |
| answer | 문자열 | 예 | 정한 것 |
| reason | 문자열 | 아니오 | 까닭(찾은 근거 · 기본값 원칙) |
| by | `"plan"` · `"human"` | 아니오 | 없으면 사람(전과 같다) |

마이그레이션 없음 — 없는 `by` 는 사람으로 읽는다.

## 연산 명세

### 계획 규칙(`prompt plan`)

1. 명세 전체를 다 읽은 뒤, 원장에 넣기 전에 기능마다 한다. 구현자는 자기 기능 설명만 받는다.
2. 열린 겉 동작을 찾는다. 갈래: 처음 · 빈 상태 / 표현 · 형식 / 동작 뒤 / 순서 · 범위 / 실패 때. 내부 구현은 정하지 않는다.
3. 먼저 찾는다: 저장소의 같은 것의 표현, 다른 기능의 설명(뒤 기능 포함), 같은 기능의 다른 문장. 찾으면 설명에 적는다.
4. 찾지 못하면 정한다. 기본값:
   - 요구에 없는 조건 · 동작을 더하지 않는다. 명세가 이름(클래스 · 문구)을 준 요소는 비어도 보이게 둔다(크기 0 은 보이지 않는다). 시험도 "보인다" 로 확인한다.
   - 같은 대상을 두 곳에서 나타내면 같은 순서 · 형식으로.
   - 저장소 · 명세의 관례를 따른다. 벗어나면 까닭을 남긴다.
5. 정한 것은 `--decisions-json`(`by: "plan"`)으로 남기고, 인수 시험이 그것을 확인하게 쓴다.
6. 기능마다 몇 개만 — 시험이나 사람이 볼 겉 동작만.
7. assume: 묻지 않는다. ask: 되돌리기 어렵거나 크게 보이는 것만 모두 합쳐 3개까지, 선택지 2 ~ 4개와 추천으로 묻는다.

케이스:

| 경우 | 입력 | 기대 |
|---|---|---|
| 정상 · assume | 기본 설정 | 7 의 assume 문구, "묻지 않는다" |
| 정상 · ask | `loop.decisions: ask` | "3개까지" 문구 |
| 경계 · 원장 없음 | `.harness/features.json` 없음 | 그대로 낸다 |

### 결정 검사(`decisions_json_or_die`)

| 경우 | 입력 | 기대 |
|---|---|---|
| 정상 | `[{"question":"q","answer":"a","by":"plan"}]` | 통과 |
| 정상 · by 없음 | `[{"question":"q","answer":"a"}]` | 통과(사람) |
| 오류 · by | `[{"question":"q","answer":"a","by":"ai"}]` | 종료 2 |
| 오류 · 빈 답 | `[{"question":"q","answer":""}]` | 종료 2 |
| 오류 · 배열 아님 | `{}` | 종료 2 |

### edit

- 통과한 기능이면 거부한다(설명 · 완료 기준과 같다). 결정이 바뀌면 기록과 어긋난다.
- 바꾸면 `reopen_for_new_definition` — 받은 판정은 무효다.

## 처리 흐름

1. 사람(또는 계획 세션)이 명세를 다 읽는다.
2. `prompt plan` 을 읽고 기능마다 열린 겉 동작을 찾아 닫는다.
3. 1B: 표로 보여 줄 때 "정한 것" 열을 함께 보인다. 무인이면 바로 넣는다.
4. `feature add … --decisions-json` · 인수 시험 파일 커밋.
5. 루프: 구현 지시에 "[계획에서 정한 것]" 이 들어간다. 검증 · 인수 시험이 확인한다.
6. 보고서에 참고로 남는다. 사람이 바꾸려면 `feature edit --decisions-json` 과 시험을 고친다.

동시 수정: 원장 쓰기는 기존 `json_update`(잠금 · 원자적 교체)를 쓴다. 새 경쟁 없음.

## 오류 처리

| 상황 | 알아채기 | 다음 |
|---|---|---|
| 결정 JSON 이 틀림 | `decisions_json_or_die` | 종료 2, 형식 안내 |
| 통과한 기능의 결정을 고침 | edit 의 상태 검사 | 종료 2, reopen 안내 |
| 계획의 결정이 요구와 어긋남 | 구현자 · 시험 주인 | 인수 시험이면 이의(0.3.29), 아니면 판단 요청 |

## 화면·상태

없음 — CLI · 지시문 · 보고서 글만 바뀐다. 보고서 절은 결정이 없으면 나오지 않는다(빈 상태).

## 설계 결정

| # | 선택 | 이유 | 버린 것 |
|---|---|---|---|
| D1 | 규칙은 `prompt plan` 한곳 | 스킬 · 벤치 탐침 · 무인 계획이 같은 글을 읽는다. 하네스 판과 함께 바뀐다 | SKILL.md 에만 적기(벤치 · 무인 계획이 못 읽는다) |
| D2 | 기존 `decisions[]` 에 `by` | 구현 지시 · 시험 주인 · 보고서가 이미 읽는다. 새 칸은 읽는 곳을 다 늘린다 | `planDecisions` 새 칸 |
| D3 | 기본값은 "요구에 없는 것을 더하지 않는다" | 구현자 규칙(되돌리기 쉽고 범위가 가장 작은)과 같은 방향이다. 숨기기 · 조건부 표시는 더한 동작이다(16 의 빈 기록) | "흔한 관례" — 견준 연구가 없다(1절) |
| D4 | 결정은 시험이 확인한다 | 시험이 안 보면 구현자가 달리 해도 통과한다 — 결정이 아니다 | 설명에만 적기 |
| D5 | assume 에서 묻지 않는다 | 사용자는 자율을 원한다. 무인 계획에는 답할 사람이 없다 | 늘 묻기(Ask-F1 37.4%, 1절) |
| D6 | 사람 결정은 `by` 없이 그대로 | 이전 원장 · design import 와 같다 | 모두 `by` 를 적게 바꾸기(마이그레이션) |

## 검증 계획

| 요구 | 확인 |
|---|---|
| R1 · R6 | `test_prompt_plan_follows_decision_mode` |
| R2 | `test_add_validates_plan_decisions` |
| R3 | `test_edit_replaces_decisions_and_refuses_passing` |
| R4 | `test_plan_decisions_render_apart_from_human_ones` |
| R5 | 같은 시험의 보고서 단언 |
| R7 | 스킬 글 확인(사람) |
| 효과 | 계획만 돌리는 A/B(jotai, 옛 · 새 계획 프롬프트 두 번씩) — 빈 이동 기록 · 좌표 순서 · 리플레이 시작 수를 계획이 닫았는지. 결과는 [research 18](../research/harness-comparison/18-probe-plan-decisions.md) |

## 구현 순서

1. `decisions_json_or_die` · add · edit.
2. `plan_rules` · `prompt plan`.
3. 구현 · 시험 주인 지시 블록, 보고서 절.
4. 시험 · 골든.
5. 스킬 · 안내서 · 흐름 문서 · 판 0.3.30.
6. 토큰 실측, 탐침.

## 토큰 실측

T27 방식(`claude -p --tools "" --strict-mcp-config`, 빈 글 기준을 뺌, 두 번씩 재서 같은 값).

| 무엇 | 언제 | 토큰 |
|---|---|---|
| `prompt plan` 글(1,501자) | 계획 세션에 한 번 | +1,453 (처음 문구 1,448자는 +1,399) |
| 구현 지시의 "[계획에서 정한 것]" 블록(결정 둘) | 결정이 있는 기능의 구현 지시마다 | +222 |

결정이 없는 기능의 구현 지시는 그대로다(골든 불변).

## 하지 않는 것

- 계획이 사람에게 묻는 화면(ask 모드의 질문은 스킬 대화로 한다).
- 고정된 벤치 계획 프롬프트를 바꾸기(사전 등록). 탐침은 따로 둔 변형 프롬프트로 한다.
