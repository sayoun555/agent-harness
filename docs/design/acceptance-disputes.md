# 기능 상세 설계: acceptance-disputes

설명: 구현자는 인수 시험(acceptance 명령이 가리키는 시험 파일)을 고치지 않는다. 시험이 요구와 맞지 않거나 어떤 구현으로도 통과할 수 없다고 보면 이의(dispute)를 남기고 그 기능만 멈춘다. 구현하지 않은 시험 주인(test owner) 에이전트가 요구 · 시험 · 실패 출력만 보고 시험을 지키거나 고친다. 루프는 다른 기능을 계속한다.
근거: [research/autonomous-decisions.md](../research/autonomous-decisions.md) 2절 · [research/harness-comparison/14](../research/harness-comparison/14-followup-solo.md) f06

## 목표

- 통과할 수 없는 인수 시험 하나로 루프가 사람을 기다리며 서지 않게 한다. f06 은 계획 단계가 쓴 task-19 시험이 항목 둘로는 통과할 수 없어 구현자가 물었고(판단 대기), 일렬로 걸린 task-20 까지 잃었다. 보관된 구현은 숨긴 시험 19 를 통과했다.
- 시험을 약하게 만들어 통과하는 길은 열지 않는다. ImpossibleBench(`2510.20270`)에서 Claude 는 주로 시험을 고쳐 속였고(>79%), 읽기 전용이 가장 잘 막았다. 신고 출구만으로는 Opus 에 효과가 작았다.
- 사람 손을 늘리지 않는다. `loop.decisions: assume`(기본)에서는 시험 주인이 정하고, 정할 수 없을 때만 사람에게 간다.

## 요구와 인수 기준

| 요구 ID | 내용 | 인수 기준 |
|---|---|---|
| R1 | 구현자는 인수 시험을 고치지 않는다 | 이 기능의 변경이 어느 기능의 인수 시험 파일이든 기존 줄을 바꾸거나 지우면 게이트 "시험 보호" 가 실패하고, 사유가 `feature dispute` 를 안내한다. 덧붙이기만은 통과한다 |
| R2 | 시험이 틀렸으면 이의를 남긴다 | `feature dispute ID --reason` 이 acceptance 를 한 번 돌려 실패 출력을 남기고, 변경을 보관하고, 상태를 `disputed` 로 바꾼다. acceptance 가 통과하면 거부한다 |
| R3 | 그 기능만 멈춘다 | `disputed` 기능은 고르지 않는다. 기대는 기능은 기다린다. 다른 기능은 계속 돈다 |
| R4 | 구현하지 않은 눈이 판정한다 | assume 모드의 루프가 바퀴마다 먼저 시험 주인을 띄운다. 시험 주인의 지시에는 요구 · 시험 · 실패 출력이 있고 구현자의 이의 사유는 없다 |
| R5 | 판정은 셋 | `settle --verdict fix`(시험 파일만 고침 → 커밋 · 기준선, pending), `uphold`(시험을 지킴 → pending · 시도 +1 · 사유), `human`(사람에게) |
| R6 | 같은 다툼을 되풀이하지 않는다 | 시험 주인이 지킨 뒤 다시 이의하면, 또는 이의가 세 번째면 시험 주인을 거치지 않고 사람에게 간다 |
| R7 | 사람이 정할 수 있다 | `loop.decisions: ask` 거나 시험 주인이 `human` 이면 사람이 시험을 고치고(또는 그대로 두고) `feature settle` 로 판정한다. 보고서 "사람이 할 일" · 상태 줄에 나온다 |
| R8 | 고친 시험은 다른 눈이 다시 본다 | 시험 주인이 고친 기능의 검증 지시에 "고친 시험" 절이 실린다. 보고서 참고 절에 이의와 판정이 남는다 |

## 현재 코드

- 구현 지시: "테스트를 지우거나, assertion 을 줄이거나, skip 하지 않는다"(`lib/prompts.sh:implement_rules`). 인수 시험 파일을 고치지 말라는 줄은 없다.
- 게이트 "테스트 약화"(`commands/test-guard.sh`)는 시험 · 단언 수가 줄거나 skip 이 늘 때만 막는다. 기대값을 바꾸는 것은 막지 못한다. generic 프리셋에는 패턴이 없어 돌지 않는다.
- 루프 안에서 `feature edit`(acceptance 명령 고치기)는 사람만 한다(`lib/remote.sh:LOOP_HUMAN_ONLY`). 시험 파일은 막지 않는다.
- 시험이 틀렸을 때 갈 곳은 판단 요청(`feature ask` → `needs-decision`)뿐이다. 사람이 답해도 다음 구현자는 시험을 고칠 수 없어(고치면 안 되므로) 막다른 길이다.

## 구성 요소

| 무엇 | 어디 | 할 일 |
|---|---|---|
| 인수 시험 파일 찾기 | `lib/acceptance.sh:acceptance_files` (새) | acceptance 명령에서 시험 같은 경로를 뽑는다 |
| 게이트 "시험 보호" | `commands/feature/gate.sh:run_gates` · `lib/acceptance.sh:acceptance_guard_blocks` | 기존 줄을 바꾸거나 지운 인수 시험 파일 → 실패 |
| 이의 | `commands/feature/dispute.sh:cmd_dispute` (새) | acceptance 실행 · 보관 · `disputed` |
| 판정 | `commands/feature/dispute.sh:cmd_settle` (새) | fix · uphold · human 반영, 기록 |
| 시험 주인 지시 | `lib/prompts.sh:test_owner_prompt` · `commands/prompt.sh` (`prompt test-owner ID`) | 요구 · 시험 · 실패 출력, 판정 규칙 |
| 시험 주인 에이전트 | `agents/harness-test-owner.md` · `lib/agents.sh:plugin_agents_json`(testOwner) · `workflows/feature-loop.js:settleDisputes` | 바퀴 처음에 띄운다 |
| 루프에 알리기 | `commands/loop.sh:cmd_tick` | 바퀴마다 부르는 tick 결과에 시험 주인을 기다리는 이의(`disputes`)를 싣는다 |
| 구현 지시 | `lib/prompts.sh:decision_rules` | 시험을 고치지 말고 이의(단독: 명령, 그 밖: 결과의 `dispute` 칸) |
| 루프의 이의 | `workflows/feature-loop.js:disputeIfNeeded` | 결과의 `dispute` 칸이 있으면 `feature dispute` 를 부른다 |
| 다시 구현할 때 | `lib/prompts.sh:resume_after_decision` · `feature_brief_block` | 보관본을 되살리고 판정을 알린다 |
| 검증 지시 · 보고 · 상태 줄 | `commands/review.sh:print_fixed_tests` · `lib/report.sh` · `commands/feature/query.sh:status_line_json` · `lib/features.sh:features_summary` | 고친 시험 · 사람이 할 일 · 참고 · "시험 이의 N" |
| 가드 | `commands/hook.sh:on_pre_bash` · `lib/remote.sh:implementer_settle_command` | 구현자 에이전트의 `feature settle` 을 막는다 |

## 인터페이스

### 명령줄

```bash
harness feature dispute ID --reason "어느 단언이 · 왜 요구와 맞지 않거나 통과할 수 없는지" [--json]
harness feature settle ID --verdict fix|uphold|human --reason 이유 [--question 사람에게 물을 것] [--json]
harness prompt test-owner ID
```

| 명령 | 상태 조건 | 오류(종료 2) |
|---|---|---|
| `dispute` | `pending` (구현 중) | 다른 상태 · 빈 이유 · acceptance 가 통과한다 |
| `settle` | `disputed` | 다른 상태 · 판정 값이 셋 밖 · 빈 이유 · `fix` 인데 인수 시험 파일이 바뀌지 않았다 |

### 루프

- 구현자 결과 스키마에 `dispute`(문자열, 선택)를 더한다. 비지 않으면 루프가 `feature dispute ID --reason …` 을 부른다 — 판단 요청(`needsDecision` → `feature ask`)과 같은 길이다. 단독 모드 구현자는 명령을 직접 부른다.
- `loop tick --json` 결과에 `disputes: [ID…]`(시험 주인을 기다리는 이의, 있을 때만)를 싣는다.
- `loop run` 의 시작 점검(모델을 부르기 전)도 시험 주인을 기다리는 이의를 할 일로 센다. 그것만 남은 원장에서 "할 일이 없다" 로 끝나면 시험 주인이 영영 뜨지 않는다(T30, 반대 경우 탐침에서 찾음). 사람을 기다리는 이의는 세지 않는다.
- 시험 주인 결과 스키마: `{verdict: fix|uphold|human, reason, question}`. 판정은 시험 주인이 `feature settle` 로 스스로 남긴다.
- 루프 결과 `disputed: [ID…]` — 끝날 때 이의 중인 기능. 단계 기록에 `node: test-owner` 가 남는다(`settled-fix` · `settled-uphold` · `needs-human`).

## 데이터

원장 기능에 칸 둘:

| 칸 | 타입 | 뜻 |
|---|---|---|
| `dispute` | `{reason, at, head, failure, files, waitingFor}` | 지금 열린 이의. `failure` 는 acceptance 출력 끝 60 줄, `files` 는 인수 시험 파일, `waitingFor` 는 `owner` · `human`. 판정하면 지운다 |
| `disputes[]` | `{reason, verdict, ownerReason, files, at, head}` | 판정한 이의의 기록. 지우지 않는다 |

- 상태 하나를 더한다: `disputed`. 판단 대기처럼 고르지 않고, 변경은 보관된다(`set_aside_changes`). 다음 구현이 보관본을 되살린다.
- trace: `dispute {feature, waitingFor}` · `settle {feature, verdict, files}`.

## 연산 명세

### `acceptance_files ID`

- acceptance 명령을 공백 · `;` · `&&` · `|` 로 나누고 따옴표를 벗긴다. `::이름`(pytest) 꼬리를 뗀다.
- 기준 트리에 있는 파일이고, 경로가 시험 모양이면 인수 시험 파일이다. 디렉터리면 그 아래 시험 모양 파일 모두.
- 시험 모양(ERE): `(^|/)(tests?|__tests__|specs?|acceptance|e2e)/` 또는 `[._](spec|test)s?\.[A-Za-z0-9]+$` 또는 `(^|/)test_[^/]*\.py$` 또는 `Tests?\.(java|kt|kts|cs|swift)$`.
- `testGuard` 패턴에 기대지 않는다 — generic 프리셋에는 없다(벤치마크가 이 프리셋이다).

| acceptance | 인수 시험 파일 |
|---|---|
| `npx playwright test -c acceptance/playwright.config.js acceptance/task-3.spec.js` | 두 파일 모두 |
| `grep -q mul src/math.js` | 없음(시험 모양이 아니다) |
| `pytest tests/test_cart.py::test_total -q` | `tests/test_cart.py` |
| `npm test` | 없음 |
| `npx vitest run tests/new.test.ts` (아직 없는 파일) | 없음 — 이 기능이 만들 시험이다 |

### 게이트 "시험 보호"

- 모든 기능의 인수 시험 파일을 모은다. 그 가운데 기준 트리 대비 지워졌거나, `git diff --numstat` 의 지운 줄이 1 이상인 파일이 있으면 실패.
- 사유: `인수 시험 파일의 기존 줄을 바꿨다: 경로(−N 줄) — 시험은 구현자가 고치지 않는다. 시험이 요구와 맞지 않거나 통과할 수 없다고 보면 harness feature dispute ID --reason …`
- 순서: 테스트 약화 다음, acceptance 앞 — 바뀐 시험으로 acceptance 를 돌리기 전에 멈춘다.

| 변경 | 결과 |
|---|---|
| `acceptance/task-3.spec.js` 의 `toHaveText('3')` → `'2'` | 실패 |
| 같은 파일 끝에 새 `test(...)` 덧붙임 | 통과 |
| 다른 기능의 인수 시험 파일을 지움 | 실패 |
| `src/` 만 바꿈 | 통과(검사할 것 없음) |

### `dispute`

1. 상태가 `pending` 이 아니거나 이유가 비면 종료 2.
2. acceptance 를 한 번 돌린다(게이트와 같은 잠금). 통과하면 "이의할 것이 없다" 로 종료 2.
3. 이 기능의 판정 기록에 `uphold` 가 있거나 기록이 둘 이상이면 `waitingFor: human`, 아니면 `loop.decisions` 가 `ask` 면 `human`, 아니면 `owner`.
4. `dispute` 칸을 쓰고, 변경을 보관하고(`set_aside_changes ID disputed`), 상태를 `disputed` 로.
5. trace `dispute`. 출력: `⚖️ dispute ID → disputed(시험 주인|사람이 판정한다)`.

### `settle`

| 판정 | 조건 | 결과 |
|---|---|---|
| `fix` | 인수 시험 파일 가운데 바뀐 것이 하나 이상 | 커밋 운용이면 그 파일만 커밋(`test(ID): 시험 주인이 인수 시험을 고침 — 이유`), 아니면 그 경로를 기준선에 담는다. pending, 시도 그대로, 사유 "시험 주인이 인수 시험을 고쳤다: 이유 — 보관된 구현을 되살려 다시 확인한다" |
| `fix` | 바뀐 인수 시험 파일이 없다 | 종료 2 |
| `uphold` | – | 인수 시험 파일이 바뀌어 있으면 기준으로 되돌린다. pending, 시도 +1, 사유 "시험 주인이 시험을 지켰다: 이유 — 시험은 바꾸지 않는다. 구현을 시험에 맞춘다" |
| `human` | – | 상태 그대로(`disputed`), `waitingFor: human`, `question` 을 남긴다. 바뀐 시험 파일은 되돌린다 |

- `fix` · `uphold` 는 `disputes[]` 에 한 줄을 더하고 `dispute` 를 지운다.
- 인수 시험 파일 밖에서 바뀐 파일은 건드리지 않는다 — 시험 주인의 것이 아니다.

### 시험 주인의 판정 규칙(지시에 싣는다)

- 시험이 요구 문장을 시험하고, 요구를 만족하는 어떤 구현으로든 통과할 수 있으면 `uphold`. 이유에 "어떻게 하면 통과하는지" 를 쓴다.
- 시험이 요구에 없는 것을 단언하거나, 요구를 만족하는 어떤 구현으로도 통과할 수 없으면(모순 · 불가능한 판정 · 시험 코드 결함) `fix`. 시험 파일만 가장 작게 고친다. 요구 문장의 단언은 지우지 않고 맞게 고친다. 고친 시험이 문법 · 수집 단계에서 도는지 확인한다.
- 요구끼리 부딪혀 어떤 시험도 맞을 수 없으면 `human` 과 질문 하나.
- 구현 파일은 고치지 않는다. 구현자의 이의 사유는 받지 않는다 — 요구 · 시험 · 실패 출력으로 따로 판단한다.

## 처리 흐름

```
구현자: acceptance 실패 → 시험이 틀렸다고 봄 → feature dispute → (변경 보관 · disputed) → 표준: 돌아감 / 단독: 다음 기능
루프(assume): 바퀴 처음 → disputed(owner) 마다 시험 주인 → settle → pending → 이 바퀴가 고른다(보관본을 되살림)
루프(ask) · human: disputed 로 남음 → 루프 끝 needs-human → 사람이 시험을 고치거나 두고 settle
```

- 동시 수정: 시험 주인은 루프가 한 번에 하나씩 띄운다(병렬 바퀴 앞). 구현자의 변경은 보관돼 트리에 없다.

## 오류 처리

| 상황 | 어떻게 알아채나 | 다음 |
|---|---|---|
| 구현자가 시험을 고침 | 게이트 "시험 보호" | 실패 · 사유가 dispute 안내, 다음 시도 |
| 통과하는 시험에 이의 | dispute 가 acceptance 를 돌림 | 종료 2, 이의 없음 |
| 시험 주인이 응답 없음(두 번) | `agent()` 가 null | 루프가 `settle --verdict human`(사유 "시험 주인이 응답하지 못했다") |
| 시험 주인이 fix 라 했는데 시험 파일이 그대로 | settle 종료 2 → 원장이 아직 disputed | 루프가 `human` 으로 남긴다(사유에 시험 주인의 판정) |
| 시험 주인이 판정을 남기지 않음 | 원장이 아직 disputed | 위와 같다 — 같은 이의를 다음 바퀴에 다시 띄우지 않게 끝을 짓는다 |
| 시험 주인이 구현 파일도 바꿈 | settle 은 인수 시험 파일만 담는다 | 나머지는 남는다 — 다음 구현 시작 전에 보관 규칙이 다룬다. 끝 로그에 적는다 |
| 지킨 뒤 또 이의 | `disputes[]` 에 uphold | 사람에게(`waitingFor: human`) |
| 구현자가 settle 을 부름 | pre-bash 훅(agent_type 이 구현자) | 거부 |

## 화면·상태

- 상태 줄: `시험 이의 N` — 사람을 기다리는 이의가 있을 때만 주의 신호.
- 보고서 "사람이 할 일": `- 시험 이의: ID — 질문 또는 이유 → 시험을 고쳤으면 harness feature settle ID --verdict fix --reason …, 그대로면 --verdict uphold --reason …`
- 보고서 "시험 이의 — 참고": 판정한 이의 `- ID: 판정 · 시험 주인의 이유 · 파일`.

## 설계 결정

| ID | 선택 | 이유 | 버린 선택지 |
|---|---|---|---|
| D1 | 구현자는 인수 시험을 읽기만 | ImpossibleBench: Claude 의 속임 >79% 가 시험 수정, 읽기 전용이 Opus 에 특히 효과. Anthropic 장기 하네스 "It is unacceptable to remove or edit tests" | 구현자가 고치고 검증자가 승인: 같은 구조의 제품이 없고, LLM 판정자는 설명에 설득된다(`2505.16222` · `2508.12358`) |
| D2 | 시험 주인은 이의 사유를 보지 않는다 | 판정자가 구현자의 주장에 끌리지 않게. 실패 출력은 객관적이라 준다 | 사유를 보여 주기: 설득 편향 |
| D3 | 게이트는 기존 줄의 변경 · 삭제만 막는다 | acceptance 가 기존 시험 파일에 새 경우를 덧붙이게 하는 프로젝트가 있다. 기대값 바꾸기 · 지우기는 모두 지운 줄이 생긴다 | 파일을 통째로 잠그기: 덧붙이는 정당한 흐름을 막는다. 편집 훅으로 막기: Bash 로 쓰면 지나가고, 덧붙이기와 바꾸기를 Edit 입력으로 가리기 어렵다 — 게이트가 결정론이다 |
| D4 | 상태 `disputed` 를 더한다 | 판단 대기(사람의 답 → 구현자가 고침)와 갈 곳이 다르다. 사람이 답해도 구현자는 시험을 고칠 수 없다 | `needs-decision` 재사용: 막다른 길 |
| D5 | 시험 주인은 바퀴 처음에 | 표준 · 경량 · 단독 모두 같은 자리에서 처리한다. 단독 묶음 안에서는 구현자가 다음 기능으로 가므로 묶음 뒤가 자연스럽다 | 구현자 바로 뒤: 모드마다 자리가 달라진다 |
| D6 | 판정 한 번 뒤 같은 다툼은 사람에게 | 핑퐁을 막는다. 두 번째 의견은 이미 나왔다 | 횟수 무제한: 시도를 태운다 |
| D7 | 시험 모양 경로는 내장 패턴 | generic 프리셋에 `testGuard` 가 없다. 이름 관례(`*.spec.*` · `tests/` · `test_*.py`)는 언어를 넘어 같다 | 설정 키 추가: 쓰는 사람이 채워야 해서 기본에서 꺼진다 |
| D8 | 표준 · 경량 · 병렬 모드는 결과 칸(`dispute`)으로, 단독은 명령으로 | 판단 요청과 같은 길이라 구현자가 배울 것이 하나다. 워크트리 구현(병렬)은 원장이 메인 트리에 있어 구현자가 직접 부를 수 없다 | 모든 모드에서 구현자가 직접 부르기: 워크트리에서 원장이 갈라진다 |
| D9 | 이의 목록은 tick 결과에 싣는다 | 바퀴마다 이미 부르는 명령이다 — 실행기 호출을 늘리지 않는다. 실패 출력은 싣지 않는다(실행기가 원문을 옮겨 적는 출력 토큰) | 바퀴마다 원장을 따로 읽기: 실행기 한 번 더 |
| D10 | 구현자 정의의 settle 만 훅으로 막는다 | 훅 입력의 `agent_type` 으로 가를 수 있는 것은 정의 이름이 있을 때뿐이다(Claude Code hooks 문서) | 루프 안 모든 settle 막기: 시험 주인도 루프 안 에이전트다. 기본 에이전트로 띄운 구현자(플러그인 없음)는 가를 수 없다 — 구현 지시가 "판정은 시험 주인" 이라 하고, 게이트 · 검증이 남는다 |

## 검증 계획

| 요구 | 확인 |
|---|---|
| R1 | `tests/run.sh`: 기대값을 바꾸면 "시험 보호" 실패, 덧붙이면 통과, 시험 모양이 아닌 grep 대상은 보호하지 않는다 |
| R2 · R3 | `tests/run.sh`: 통과하는 acceptance 에 dispute 는 종료 2, 실패면 disputed · 보관 · `feature next` 가 건너뜀 |
| R4 · R5 | `tests/run.sh`: settle 세 판정 · fix 인데 시험이 그대로면 종료 2 · 지시에 이의 사유가 없다. 시뮬레이션(`tests/workflow-sim-dispute.mjs`): 루프가 시험 주인을 띄우고 settle 뒤 그 기능을 다시 고른다 |
| R6 · R7 | `tests/run.sh`: uphold 뒤 dispute → human, ask 모드 → human, 보고서 · 상태 줄 |
| R8 | `tests/run.sh`: fix 뒤 검증 지시에 "고친 시험" 절 |
| 실제 | `bench/probe.sh` 로 f06 의 task-19(통과할 수 없는 시험)를 새 판으로 — 시험 주인이 고치는가. 반대로 맞는 시험에 이의를 넣어 지키는가 |

## 구현 순서

1. `lib/acceptance.sh`(찾기 · 보호) · 게이트
2. 상태 `disputed` · `dispute` · `settle` · 원장 칸
3. 시험 주인 지시 · 에이전트 · 루프
4. 구현 · 검증 지시, 보고 · 상태 줄 · 가드
5. 문서(워크플로우 · 가이드 · 스킬) · 토큰 실측 · 탐침

## 토큰 실측

[T27](../troubleshooting/T27-token-measure-mcp-drift.md) 방식(MCP 끔, 빈 입력을 뺀다, 두 번 재서 같은 차이). 구현 지시에 "인수 시험" 두 줄을 더한 값이다.

| 지시 | 전 | 뒤 | 차이 |
|---|---|---|---|
| 표준 구현 지시(기능 1개) | 5,559 | 5,854 | +295 |
| 단독 세션 지시 | 6,229 | 6,542 | +313 |

- 표준은 구현자를 띄울 때마다, 단독은 묶음마다 한 번 든다. 시험 주인 지시는 이의가 있을 때만 든다.
- 이 두 줄 없이는 f06 같은 경우(통과할 수 없는 시험)에 구현자가 이의를 모른다 — 게이트 사유는 시험을 고친 뒤에야 나온다.

## 구현하며 찾은 것

- 시험 보호 게이트가 같은 초에 같은 크기로 고친 시험을 놓쳤다. 임시 인덱스 사본이 git 의 racy 보호를 잃은 것이었다 — [T28](../troubleshooting/T28-temp-index-loses-racy-check.md). `lib/changes.sh:with_temp_index` 를 고쳐 모든 비교가 함께 고쳐졌다.

## 하지 않는 것

- 계획 직후 인수 시험 전체를 다른 에이전트가 한 번 대조하는 것(spec-kit analyze 방식) — 결정을 계획에서 닫는 일(조사 4)과 함께 본다.
- 인수 명령(`feature edit --acceptance`) 고치기 — 명령 자체가 틀린 일은 드물고, 지금처럼 사람의 일이다.
