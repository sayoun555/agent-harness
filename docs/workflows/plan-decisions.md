# 계획에서 결정 닫기 — 명세 전체를 보는 계획이 열린 겉 동작을 정한다

[목차](README.md) · 설계: [계획에서 결정 닫기](../design/plan-decisions.md) · 함께 도는 흐름: [사람 대신 정하기](assumed-decisions.md) · [인수 시험 이의](acceptance-disputes.md) · [루프 한 바퀴](loop.md)

## 한 줄 요약

계획(스킬 · 무인 계획)이 기능을 원장에 넣기 전에 기능마다 열린 겉 동작을 명세 전체 · 저장소에서 찾거나 기본값으로 정하면, 그 기능의 결정(`by: "plan"`)과 인수 시험에 남아 구현자는 정하지 않고 따르고 사람은 보고서에서 참고로 본다.

## 그림

![계획에서 결정 닫기 — 명세 전체를 보는 계획이 열린 겉 동작을 정한다 — 개요: 누가 무엇을 하고 어디로 넘기는가](img/plan-decisions.svg)

![계획에서 결정 닫기 — 명세 전체를 보는 계획이 열린 겉 동작을 정한다 — 자세히: 단계마다 하는 일 · 왜 · 코드](img/plan-decisions.detail.svg)

그림은 `flows/plan-decisions.json` 에서 그린다(`harness flow render plan-decisions`).

## 단계

1. **계획 → 명세를 끝까지 읽고 기능을 나눈다** → 기능 목록 초안(아직 원장 밖). `skills/harness/SKILL.md` 1B
2. **하네스 → 결정 닫기 규칙을 낸다**(`prompt plan`) → 규칙 글. `lib/prompts.sh:plan_rules`
3. **계획 → 기능마다 열린 겉 동작을 꼽는다**(처음 · 빈 상태 · 표현 · 동작 뒤 · 순서 · 실패 때 · 배치) → 목록. `lib/prompts.sh:plan_rules`
4. **계획 → 먼저 찾는다**(같은 기능 · 다른 기능 · 저장소) → 찾은 것은 근거와 함께 6으로. `lib/prompts.sh:plan_rules`
5. **계획 → 못 찾은 것만 기본값으로 정한다** → 결정(질문 → 답 · 근거). `lib/prompts.sh:plan_rules`
6. **계획 → 인수 시험이 결정을 확인하게 쓴다** → acceptance 파일. `lib/prompts.sh:plan_rules`
7. **사람 → 표를 확인한다**(무인이면 건너뜀, ask 모드면 3개까지 답) → 확인 · 답. `skills/harness/SKILL.md` 1B 3
8. **하네스 → 원장에 넣고 계획 점검**(`feature add --decisions-json` · `--plan-checked`, 그다음 `plan check`) → `decisions[]`(by: plan · kind) · 빠진 갈래 목록. `lib/features.sh:decisions_json_or_die` · `commands/plan.sh:cmd_check`
9. **구현자 → "계획에서 정한 것" 블록대로 구현한다** → 구현. `lib/prompts.sh:feature_brief_block`
10. **하네스 → 보고서에 참고 절을 남긴다** → `report.md` "## 계획에서 정한 것 — 참고". `lib/report.sh:build_report`

## 코드 단위 — 무엇을 왜

### `lib/prompts.sh:plan_rules` · `emit_plan_prompt`

- 받는 것: 없음(`loop.decisions` 만 읽는다). 원장이 없어도 된다 — 계획은 원장을 만들기 전이다.
- 하는 일: 1 ~ 6 의 규칙과, 모드에 따른 7(assume: 묻지 않는다 · ask: 되돌리기 어려운 것만 3개까지)을 낸다. `--json` 이면 `{prompt}`.
- 왜: 스킬 · 무인 계획 · 벤치 탐침이 같은 글을 읽어야 판과 함께 바뀐다(설계 D1). 글에 벤치마크에서 가져온 예를 넣지 않았다 — 탐침이 볼 답을 가르치게 된다.
- 비용: 계획 세션에 한 번 1,453 토큰(T27 방식, 두 번 재서 같은 값).
- 버림: SKILL.md 에만 적기 — 벤치 · 무인 계획이 읽지 못한다.

### `lib/features.sh:decisions_json_or_die` · `prepare.sh:cmd_add` · `manage.sh:cmd_edit`

- 받는 것: `--decisions-json` 값.
- 하는 일: 배열 · 질문 · 답이 비지 않음 · `by` 가 plan · human 인지 본다. 통과하면 한 줄 JSON 을 낸다. edit 는 목록 전체를 바꾸고(`'[]'` 는 지움) 판정을 무효로 다시 연다. 통과한 기능은 거부한다.
- 왜: 계획이 남긴 결정은 구현 지시에 그대로 들어간다. 빈 답이 들어가면 구현자가 다시 정하게 된다. `by` 가 없으면 사람으로 읽어 이전 원장 · `design import` 가 그대로다(D6). 통과한 기능의 결정을 바꾸면 기록과 어긋나 설명 · 완료 기준과 같이 막는다.
- 시험: `test_add_validates_plan_decisions` · `test_edit_replaces_decisions_and_refuses_passing`.

### `lib/prompts.sh:feature_brief_block` · `test_owner_prompt`

- 하는 일: 사람 결정은 "[사람이 내린 결정 — 그대로 따른다]", 계획 결정은 "[계획에서 정한 것 — … 인수 시험이 이것을 확인한다]" 로 따로 낸다. 시험 주인 지시에도 따로 보인다.
- 왜: 구현자는 정하지 않고 따른다. 시험 주인은 계획의 결정을 확인하는 단언을 "요구에 없는 단언" 으로 지우면 안 된다.
- 비용: 결정 두 개짜리 블록이 구현 지시 하나에 222 토큰. 결정이 있는 기능에만 붙는다.
- 시험: `test_plan_decisions_render_apart_from_human_ones`.

### `commands/plan.sh:cmd_check` (0.3.31)

- 받는 것: 원장. `--json` 이면 `{total, withGaps, features: [{id, missing}]}`.
- 하는 일: 기능마다 갈래 여섯 − (계획 결정의 kind) − `planChecked` 를 원장 순서로 보인다. 사람의 결정은 세지 않는다. 종료 0 — 막지 않는다.
- 왜: 같은 규칙으로도 계획이 갈래를 빠뜨렸다. jotai task-16 의 "빈 기록도 보이게" 를 네 번 중 한 번 따지지 않아 숨은 시험 16 을 잃었다(research 19). 세는 일은 CLI 라 토큰이 들지 않는다.
- 비용: 출력이 계획 세션에 한 번 — 20개 기능이 모두 다섯 갈래씩 빠진 가장 나쁜 경우 +1,076 토큰.
- 버림: 막기(해당 없음을 기계적으로 채운다), 빈칸이 0 이 될 때까지 되풀이(비용이 열린다). 자세히는 [설계](../design/plan-check.md).

### `lib/report.sh:build_report`

- 하는 일: `by: "plan"` 결정을 "## 계획에서 정한 것 — 참고" 에 원장 순서로 열 줄, 나머지는 개수와 명령으로 낸다. 없으면 절이 없다.
- 왜: 할 일이 아니다. 할 일에 두면 진짜 할 일이 묻힌다 — 대신 정한 것을 참고로 옮긴 0.3.28 과 같은 까닭이다(research autonomous-decisions 3절).

## 갈림길

| 상황 | 어떻게 알아채나 | 다음 |
|---|---|---|
| 결정 JSON 이 틀림 | `decisions_json_or_die` | 종료 2, 형식 안내 |
| 통과한 기능의 결정을 고침 | edit 의 상태 검사 | 종료 2 — `feature reopen` 뒤에 |
| 찾아서 닫음 | 4단계 | 근거와 함께 남기고 6으로 |
| 무인 계획 | 사람 없음 | 7을 건너뛰고 8로 |
| ask 모드 · 되돌리기 어려움 | `prompt plan` 7 | 3개까지 묻고, 답이 없으면 추천으로 |
| 결정이 요구와 어긋남(구현 중) | 구현자 · 시험 주인 | 인수 시험이면 이의, 아니면 판단 요청 |

## 실제 예시

임시 저장소(generic 프리셋)에서 돌렸다. 결정의 내용은 후속 실험 jotai 의 이동 기록(research 16)을 본떴다.

```text
$ harness prompt plan | head -4
[계획 — 결정 닫기] 기능을 원장에 넣기 전에 한다. 구현자는 자기 기능의 설명 한 덩이만 받는다. …
1. 명세 전체를 끝까지 읽은 뒤, 기능마다 열린 겉 동작을 찾는다. 밖에서 보이는데(화면 · 출력 · 응답) 설명이 정하지 않은 것이다.
   - 처음 · 빈 상태: 항목이 없을 때 목록 · 영역이 보이는가, 처음 값(0 · 첫 항목 · 마지막)
$ harness prompt plan | tail -1
7. 사람에게 묻지 않는다 — 답할 사람이 없을 수 있다. 정하고 남긴다. 사람은 보고서의 "계획에서 정한 것" 을 보고 바꿀 수 있다.

$ harness feature add --id move-history --desc '이동 기록을 .move-history 에 "White: (x,y)" 로 보인다' --acceptance '…' \
    --decisions-json '[{"question":"수를 두기 전(기록이 비었을 때) .move-history 를 보이나","answer":"보인다 — 빈 목록으로 둔다","reason":"명세가 이름을 준 요소는 비어도 둔다(기본값)","by":"plan"}, …]'
➕ 기능 추가: move-history
$ harness feature add --id bad --desc b --acceptance true --decisions-json '[{"question":"q","answer":"a","by":"ai"}]'
harness: --decisions-json 은 [{question, answer, reason?, by?: plan|human}] 배열이다 — 질문 · 답은 비울 수 없다   (종료 2)

$ harness prompt implement move-history | grep -A3 '계획에서 정한 것'
[계획에서 정한 것 — 명세 전체를 보고 정한 겉 동작이다. 그대로 따른다. 인수 시험이 이것을 확인한다]
- 수를 두기 전(기록이 비었을 때) .move-history 를 보이나 → 보인다 — 빈 목록으로 둔다 (근거: 명세가 이름을 준 요소는 비어도 둔다(기본값))
- (x,y) 의 두 수 순서 → .chess-pos-A-B 의 A,B 와 같은 순서 (근거: 같은 대상을 두 곳에서 나타낸다 — 앞 기능의 클래스 이름)

$ harness trace report && grep -A6 '## 계획에서 정한 것' .harness/runs/report.md
## 계획에서 정한 것 — 참고

명세에 없어 계획이 명세 전체를 보고 정한 겉 동작이다. 할 일이 아니다 — 인수 시험이 이것을 확인한다. …

- move-history: 수를 두기 전(기록이 비었을 때) .move-history 를 보이나 → 보인다 — 빈 목록으로 둔다
- move-history: (x,y) 의 두 수 순서 → .chess-pos-A-B 의 A,B 와 같은 순서
```

## 왜 이렇게 흐르나

- **계획에서 닫는다.** 구현자는 자기 기능 설명 한 덩이만 받는다. 뒤 기능이 앞 기능의 겉 동작을 전제하는 글은 계획만 본다. 후속 실험에서 공통 밖으로 잃은 22개 중 17개가 구현자의 겉 동작 선택이었다(research 15). Codex 계획 모드도 "decision complete" 를 요구한다(research autonomous-decisions 1절).
- **찾기가 정하기보다 먼저다.** 찾으면 알 수 있는 사실을 결정으로 두면 틀린 기본값이 사실을 덮는다. 구현자 규칙(0.3.28 먼저 찾기)과 같은 순서다.
- **결정과 시험을 같은 단계에서 쓴다.** 시험이 확인하지 않는 결정은 구현자가 달리 해도 통과한다(설계 D4).
- **사람은 확인만 한다.** 무인이면 건너뛴다. 사용자는 자율을 원했고("사람 손을 타게 만드는 것 같다"), 모델은 언제 물을지 잘 모른다(Ask-F1 37.4%).
- 버림: 구현자가 다른 기능 설명을 모두 받기 — 기능마다 명세 전체만큼 토큰이 늘고, 구현자마다 다르게 읽을 수 있다.
- 버림: 결정을 설명(desc)에만 적기 — 구현 지시 · 시험 주인 · 보고서가 결정을 따로 알아보지 못한다.
- 버림: 계획 뒤 별도 "결정 검토" 에이전트 — 계획과 같은 명세를 다시 읽는 비용이 든다. 효과를 먼저 재고 정한다([research 18](../research/harness-comparison/18-probe-plan-decisions.md)).
