# 인수 시험 이의 — 구현자는 고치지 않고, 시험 주인이 판정한다

[목차](README.md) · 설계: [인수 시험 이의](../design/acceptance-disputes.md) · 함께 도는 흐름: [루프 한 바퀴](loop.md) · [게이트](gate.md) · [사람 대신 정하기](assumed-decisions.md) · [단독 모드](solo-mode.md)

## 한 줄 요약

구현자는 인수 시험(acceptance 가 돌리는 시험 파일)을 고치지 않는다. 시험이 요구와 맞지 않거나 통과할 수 없다고 보면 이의를 남기고 그 기능만 멈춘다. 루프가 다음 바퀴 처음에 구현하지 않은 시험 주인을 띄워 시험을 지키거나 고친다. 판정이 나면 보관한 구현을 되살려 이어 간다. 정할 수 없을 때만 사람에게 간다.

## 그림

![인수 시험 이의 — 개요: 누가 무엇을 하고 어디로 넘기는가](img/acceptance-disputes.svg)

![인수 시험 이의 — 자세히: 단계마다 하는 일 · 왜 · 코드](img/acceptance-disputes.detail.svg)

그림은 `flows/acceptance-disputes.json` 에서 그린다(`harness flow render acceptance-disputes`).

## 단계

1. **하네스 → 인수 시험 규칙 싣기** → 구현 지시의 판단 절 끝에 "인수 시험은 고치지 않는다 · 틀렸으면 이의" 두 줄. `lib/prompts.sh:decision_rules`
2. **하네스 → 시험 보호 게이트** → 인수 시험 파일의 기존 줄을 바꾸거나 지웠으면 실패, 사유가 이의를 안내한다. 덧붙이기는 지나간다. `lib/acceptance.sh:acceptance_guard_blocks` · `commands/feature/gate.sh:run_gates`
3. **구현자 → 이의 남기기** → 결과의 `dispute` 칸(표준 · 경량 · 병렬) 또는 `feature dispute` 명령(단독). `workflows/feature-loop.js:disputeIfNeeded`
4. **하네스 → 이의 기록 · 보관** → acceptance 를 한 번 돌려 실패 출력을 남기고, 변경을 보관하고, 상태 `disputed`. `commands/feature/dispute.sh:cmd_dispute`
5. **하네스 → 시험 주인 띄우기** → 다음 바퀴의 `loop tick` 결과에 `disputes` 가 실리면 선택 전에 시험 주인을 띄운다. `commands/loop.sh:cmd_tick` · `workflows/feature-loop.js:settleDisputes`
6. **시험 주인 → 판정** → 요구 · 시험 · 실패 출력만 보고(이의 사유는 받지 않는다) uphold · fix · human 을 `feature settle` 로 남긴다. `lib/prompts.sh:test_owner_prompt` · `agents/harness-test-owner.md`
7. **하네스 → 판정 반영** → fix 는 고친 시험 파일만 커밋 · 기준선, uphold 는 시도 +1, human 은 사람에게. 판정이 안 남았으면 루프가 human 으로. `commands/feature/dispute.sh:cmd_settle` · `workflows/feature-loop.js:settleDisputes`
8. **구현자 → 되살려 이어 구현** → 같은 바퀴에 다시 골라 보관본을 되살리고 판정을 지시에 싣는다. 게이트 · 검증 · 기록. `lib/prompts.sh:resume_after_decision` · `feature_brief_block` · `commands/review.sh:print_fixed_tests`
9. **사람 → 사람이 판정** → 상태 줄 · 보고서 "사람이 할 일" 을 보고 시험을 고치거나 두고 `feature settle ID --verdict fix|uphold --reason …`. 그 뒤는 7단계.

## 코드 단위 — 무엇을 왜

### `lib/prompts.sh:decision_rules`

- 받는 것: 기능 id, 구현 모드.
- 하는 일: 판단 절 끝에 두 줄을 낸다. 인수 시험은 고치지 않는다(새 경우를 덧붙이는 것만 된다). 시험이 요구와 맞지 않거나 어떤 구현으로도 통과할 수 없으면(모순 · 불가능한 판정 · 시험 코드 결함) 요구를 어겨 맞추지 않고 이의를 남긴다. 구현이 어려운 것은 이의가 아니다 — 시험 주인이 지키면 시도 하나를 쓴다. 이의하는 법은 모드마다 다르다 — 단독은 `feature dispute ID --reason …` 명령, 그 밖은 결과의 `dispute` 칸.
- 왜: f06 은 계획 단계가 쓴 task-19 시험이 항목 둘로는 통과할 수 없었다. 구현자는 판단 요청으로 멈췄고, 일렬로 걸린 task-20 까지 잃었다(보관된 구현은 숨긴 시험 19 를 통과했다, [research/harness-comparison/14](../research/harness-comparison/14-followup-solo.md)). 판단 요청은 사람이 답해도 구현자가 시험을 고칠 수 없어 막다른 길이다(설계 D4). 게이트 사유는 시험을 고친 뒤에야 나오니, 고치지 않고 막힌 구현자에게는 이 두 줄이 유일한 안내다.
- 측정: 표준 구현 지시 5,559 → 5,854(+295 토큰), 단독 세션 지시 6,229 → 6,542(+313). [T27](../troubleshooting/T27-token-measure-mcp-drift.md) 방식, 두 번 재서 같은 차이.
- 시험: `test_dispute_prompts_report_and_status_line`.

### `lib/acceptance.sh:acceptance_guard_blocks` · `acceptance_files` · `acceptance_edits`

- 받는 것: 기능 id(사유의 명령에 쓴다).
- 하는 일: 모든 기능의 acceptance 명령을 공백 · `;` · `&` · `|` · `=` 로 나눠 경로 후보를 뽑는다. 기준 트리에 있고 경로가 시험 모양(`tests/` · `*.spec.*` · `*.test.*` · `test_*.py` · `*Test.java` …)이면 인수 시험 파일이다. 그 가운데 기준 대비 지운 줄이 하나라도 있으면(범위가 있으면 그 안에서만) 실패하고 사유를 `STEP_OUTPUT` 에 둔다.
- 왜: ImpossibleBench(`2510.20270`)에서 Claude 의 속임은 대부분(>79%) 시험 수정이었고, 시험을 읽기 전용으로 두는 것이 Opus 에 가장 잘 들었다(설계 D1). 테스트 약화 게이트는 시험 · 단언 수만 보고, generic 프리셋에는 패턴이 없어 돌지도 않는다(D7). 지운 줄만 보는 까닭 — 기존 시험 파일에 새 경우를 덧붙이게 하는 acceptance 가 있다. 기대값을 바꾸거나 지우면 지운 줄이 생긴다(D3).
- 버린 방법: 편집 훅으로 막기 — Bash 로 쓰면 지나가고, 덧붙이기와 바꾸기를 Edit 입력으로 가리기 어렵다. 파일 통째 잠그기 — 덧붙이는 정당한 흐름을 막는다.
- 찾은 결함: 같은 초에 같은 크기로 고친 시험을 놓쳤다 — 임시 인덱스 사본이 git 의 racy 보호를 잃은 것이었다([T28](../troubleshooting/T28-temp-index-loses-racy-check.md)).
- 시험: `test_acceptance_guard_blocks_edited_tests_but_allows_appending`.

### `workflows/feature-loop.js:disputeIfNeeded`

- 받는 것: 기능, 구현자 결과.
- 하는 일: 결과의 `dispute` 가 비지 않으면 `feature dispute ID --reason …` 를 실행기로 부르고 `node: implement` 결과를 낸다. 게이트로 가지 않는다. 커밋 없는 운용이면 먼저 바꾼 파일을 범위로 적는다(판단 요청과 같은 순서 — 보관이 그 기능의 파일만 치우게).
- 왜: 판단 요청(`needsDecision` → `feature ask`)과 같은 길이라 구현자가 배울 것이 하나다. 워크트리 구현은 원장이 메인 트리에 있어 구현자가 명령을 직접 부를 수 없다(D8).

### `commands/feature/dispute.sh:cmd_dispute`

- 받는 것: 기능 id, `--reason`(필수). 상태는 pending 이어야 한다.
- 하는 일: 구현자가 바꾼 인수 시험 줄을 되돌린다. acceptance 를 한 번 돌린다 — 통과하면 "이의할 것이 없다" 로 종료 2. 실패 출력 끝 60 줄(출력이 없으면 종료 코드 문장) · 인수 시험 파일 · `waitingFor` 를 `dispute` 칸에 쓴다. 변경을 보관하고(`parked.reason: disputed`) 상태를 `disputed` 로 바꾼다. trace 에 `dispute`.
- 왜: 실패 출력은 시험 주인에게 주는 객관적 근거다(구현자의 사유는 주지 않는다 — D2). 원래 시험으로 실패해야 이의다. `waitingFor` 는 한 번 지킨 다툼 · 판정 둘 이상 · `loop.decisions: ask` 면 `human` — 같은 다툼을 되풀이하지 않는다(D6).
- 시험: `test_dispute_parks_attempt_and_settle_fix_commits_only_the_test` · `test_dispute_refuses_when_acceptance_passes` · `test_dispute_in_ask_mode_goes_to_human_and_ledger_mode_settles_into_baseline`.

### `commands/loop.sh:cmd_tick` · `workflows/feature-loop.js:settleDisputes`

- 받는 것: 원장.
- 하는 일: tick 은 시험 주인을 기다리는 이의 id 를 `disputes` 로 싣는다(없으면 칸이 없다). 루프는 바퀴 처음에 이의마다 시험 주인을 띄운다(`agents/harness-test-owner.md`, 검증자와 같은 모델 · 노력). 응답이 없으면 한 번 다시 띄운다. 그 뒤 원장을 읽어 아직 `disputed` 면 `settle --verdict human` 을 남긴다 — human 판정 · 응답 없음 · 판정을 남기지 못함(fix 인데 시험을 안 고침 등) 모두.
- 왜: 바퀴마다 이미 부르는 명령에 실어 실행기 호출을 늘리지 않는다(D9). 실패 출력은 싣지 않는다 — 실행기가 원문을 옮겨 적는 출력 토큰이다. 끝을 짓는 까닭 — 판정이 안 남은 이의를 다음 바퀴에 또 띄우면 같은 일을 되풀이한다.
- 시뮬레이션: `tests/workflow-sim-dispute.mjs`.

### `lib/prompts.sh:test_owner_prompt`

- 받는 것: 이의 중인 기능 id(아니면 종료 2).
- 하는 일: 요구(설명) · acceptance · 설계 문서 · 사람 결정 · 인수 시험 파일 · 실패 출력을 싣고, 판정 셋(uphold · fix · human)의 조건과 규칙(찾고 나서 판정 · 구현이 없어 실패하는 것은 근거가 아니다 · 시험 밖은 고치지 않는다 · 커밋하지 않는다), 끝내는 명령을 싣는다. 구현자의 이의 사유는 싣지 않는다.
- 왜: LLM 판정자는 설명에 끌린다(`2505.16222` · `2508.12358`, 설계 D2). 구현은 보관돼 트리에 없다 — 이것을 적지 않으면 "구현이 없어서 실패한다" 를 시험 결함으로 읽을 수 있다.
- 시험: `test_dispute_prompts_report_and_status_line`(사유가 없다).

### `commands/feature/dispute.sh:cmd_settle`

- 받는 것: 기능 id, `--verdict fix|uphold|human`, `--reason`(필수), `--question`. 상태는 disputed 여야 한다.
- 하는 일: fix — 이 기능의 인수 시험 가운데 바뀐 파일이 없으면 종료 2. 있으면 그 파일만 커밋(`test(ID): 시험 주인이 인수 시험을 고침 — 이유`) 또는 기준선에 담고 pending(시도 그대로). uphold — 바뀐 시험을 되돌리고 시도 +1(`record_failure`, 한도면 막힘). human — 바뀐 시험을 되돌리고 disputed 그대로 `waitingFor: human` · 질문. fix · uphold 는 `disputes[]` 에 한 줄을 더하고 `dispute` 를 지운다.
- 왜: 시험 밖 변경은 시험 주인의 것이 아니다 — 담지 않는다. 지키면 시도를 써야 이의가 시도를 공짜로 늘리는 길이 되지 않는다. human 을 여러 번 불러도 같은 결과라 루프가 끝을 짓는 데 쓴다.
- 가드: 구현자 정의(`harness-implementer` · `harness-figma-implementer`)의 `feature settle` 은 pre-bash 훅이 막는다(`lib/remote.sh:implementer_settle_command`, D10).
- 시험: `test_settle_uphold_counts_attempt_and_repeat_dispute_goes_to_human` · `test_implementer_cannot_settle_dispute`.

### `lib/prompts.sh:resume_after_decision` · `feature_brief_block` · `commands/review.sh:print_fixed_tests`

- 하는 일: `feature start` 가 이의 때 보관한 시도를 되살린다(판단 대기 · 끊김과 같은 길). 구현 지시에 "[인수 시험 이의의 판정 …]" 블록 — 고쳤다 · 지켰다와 이유 · 파일. 검증 지시에는 "시험 주인이 고친 인수 시험" 절 — 고친 시험이 요구의 단언을 지우거나 약하게 했으면 REQ 위반.
- 왜: 판정은 시험 하나에 관한 것이라 구현은 그대로 유효하다 — f06 의 보관된 구현은 숨긴 시험 19 를 통과했다. 고친 시험도 판정 기준이 바뀐 것이라 다른 눈이 본다(R8).

### `lib/report.sh` · `commands/feature/query.sh:status_line_json` · `lib/features.sh:features_summary`

- 하는 일: 상태 줄 "시험 이의 N" — 사람을 기다리는 이의가 있을 때만 주의 신호. 보고서 "사람이 할 일" 에 사람을 기다리는 이의, "시험 이의 — 참고" 절에 판정한 이의(새것부터 열 줄). 세션 시작 요약에 한 줄. 루프 결과 `disputed` · 끝 판정 `needs-human`.
- 왜: 시험 주인을 기다리는 이의는 루프가 처리하니 사람을 부르지 않는다 — 사람 손을 늘리지 않는다(설계 목표). 판정한 이의는 할 일이 아니라 참고다(대신 정한 것과 같은 까닭).

## 갈림길

| 상황 | 어떻게 알아채나 | 다음 |
|---|---|---|
| 구현자가 시험 기대값을 바꿈 | 게이트 "시험 보호" | 실패 · 사유가 이의 안내, 다음 시도 |
| 시험에 새 경우만 덧붙임 | 지운 줄 없음 | 지나간다 — acceptance 로 |
| 통과하는 시험에 이의 | dispute 가 acceptance 를 돌림 | 종료 2, 이의 없음 |
| 시험 주인이 응답 없음(두 번) | `agent()` 가 null · 원장 disputed | 루프가 `settle --verdict human` |
| 시험 주인이 fix 인데 시험이 그대로 | settle 종료 2 · 원장 disputed | 루프가 human 으로 남긴다 |
| 지킨 뒤 또 이의 · ask 모드 | `disputes[]` 의 uphold · `loop.decisions` | 처음부터 사람(`waitingFor: human`) |
| 지켰는데 시도 한도 | `record_failure` | 막힘(blocked) |
| 구현자가 settle 을 부름 | pre-bash 훅(`agent_type`) | 거부 |
| 시험 주인을 기다리는 이의만 남은 채 루프 시작 | `loop run` 시작 점검(`owner_dispute`) | 모델을 부르고 첫 바퀴에 시험 주인(T30) |
| 사람을 기다리는 이의만 남음 | 시작 점검이 0 | "할 일이 없다" — 모델을 부르지 않는다 |

## 실제 예시

임시 저장소(generic 프리셋). 시험 `tests/x.test.sh` 는 `grep -q "x = 3" src/x.js`, 요구는 "x 는 2 다". 구현자가 `x = 2` 로 만든 뒤:

```
$ printf ... > tests/x.test.sh  # 구현자가 기대값을 2 로 바꿈
$ harness feature verify x
⛔ verify x: 시험 보호 실패 → pending
인수 시험 파일의 기존 줄을 바꾸거나 지웠다: tests/x.test.sh(−1줄)
시험은 구현자가 고치지 않는다 — 바꾼 줄을 되돌린다. 시험이 요구와 맞지 않거나 요구를 만족하는 어떤 구현으로도 통과할 수 없다고 보면 구현 지시의 인수 시험 규칙대로 이의를 남긴다(`harness feature dispute x --reason …`). 구현하지 않은 시험 주인이 판정한다.
$ harness feature dispute x --reason "요구는 x 가 2 인데 시험은 3 을 본다"
⚖️ dispute x → disputed (시험 주인이 판정한다). 이 시도의 변경은 보관됐다 — 판정 뒤 다음 구현이 되살린다. 다음 기능으로 간다
$ harness loop tick --json | jq -c .disputes
["x"]
$ harness feature status --line
🧭 하네스 통과 0/1 · 시험 이의 1 · 선택 기능 꺼짐
$ harness prompt test-owner x | sed -n 1,14p
[기능 x · 인수 시험 판정 · 시험 주인] 이 지시 하나만 처리하고 끝낸다.

너는 이 기능을 구현하지 않은 시험 주인이다. 구현자가 이 기능의 인수 시험이 틀렸다고 이의를 남겼다. 이의 사유는 주지 않는다 — 요구 · 시험 · 실패 출력만 보고 따로 판단한다.

기능 id: x
요구(설명): x 는 2 다
완료 기준(acceptance): `bash tests/x.test.sh`

인수 시험 파일: tests/x.test.sh — 직접 읽는다.

실패 출력(이의할 때 acceptance 를 돌린 끝 부분, 구현이 트리에 있을 때)
```
(명령이 아무것도 출력하지 않고 종료 코드 1 로 끝났다)
```
```

시험 주인이 시험을 `x = 2` 로 고치고 판정을 남긴다:

```
$ harness feature settle x --verdict fix --reason "요구 문장이 2 다"
⚖️ settle x: fix → pending (다음 구현이 보관된 시도를 되살려 이어 간다)
$ git log -1 --format=%s --name-only
test(x): 시험 주인이 인수 시험을 고침 — 요구 문장이 2 다

tests/x.test.sh
$ harness feature start x | head -1
[시험 이의 때 보관한 이 기능의 앞 시도(harness/x)를 지금 트리에 되살렸다 — …]
$ harness feature verify x
✅ verify x: 통과 → verified (다음: 독립 검증)
```

이 예시를 처음 돌렸을 때 "실패 출력" 이 비어 있었다 — `grep -q` 는 아무것도 내지 않는다. 게이트처럼 종료 코드 문장을 남기게 고쳤다(`cmd_dispute`).

## 왜 이렇게 흐르나

- **고치지 못하게 막는 것이 먼저, 출구는 그다음.** 출구(이의)만 두면 Opus 에는 효과가 작았다(ImpossibleBench). 게이트가 시험 수정을 결정론으로 막고, 정말 틀린 시험만 이의로 빠진다.
- **판정은 구현하지 않은 쪽이.** 이의한 구현자가 스스로 고치면 막은 길이 다시 열린다. 시험 주인은 사유 없이 요구 · 시험 · 실패 출력만 본다.
- **바퀴 처음에 판정.** 표준 · 경량 · 단독이 같은 자리에서 처리한다. 단독 묶음 안에서는 구현자가 다음 기능으로 가므로 묶음 뒤가 자연스럽다(D5).
- **사람은 마지막.** 시험 주인이 정할 수 없을 때 · 같은 다툼이 되풀이될 때 · 사람이 정하는 운용일 때만 간다.
- 버린 흐름: 판단 요청 재사용(막다른 길, D4) · 구현자 바로 뒤에 시험 주인(모드마다 자리가 달라진다, D5) · 계획 직후 시험 전체 대조(결정을 계획에서 닫는 일과 함께 본다 — 설계 "하지 않는 것").
