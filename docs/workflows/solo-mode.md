# 단독 모드 — 구현자 하나가 기능 여럿을

[목차](README.md) · 설계: [단독 모드](../design/solo-mode.md) · 바탕 흐름: [루프 한 바퀴](loop.md)(경량 모드 그림 포함) · 판단: [사람 대신 정하기](assumed-decisions.md)

## 한 줄 요약

`loop.mode` 가 `solo` 면 루프가 묶음마다 구현자 하나를 띄우고, 그 구현자가 첫 기능과 같은 종류의 기능을 `loop.soloBatch` 개(기본 auto — 잰 기능당 문맥으로 1 ~ 10)까지 차례로 구현 · 기록(게이트)한 뒤, 루프 끝에 검증자가 검토 전 기능을 한꺼번에(잰 검증 문맥이 예산을 넘으면 나눠) 보고 보고서를 남긴다.

## 그림

![단독 모드 — 구현자 하나가 기능 여럿을 — 개요: 누가 무엇을 하고 어디로 넘기는가](img/solo-mode.svg)

![단독 모드 — 구현자 하나가 기능 여럿을 — 자세히: 단계마다 하는 일 · 왜 · 코드](img/solo-mode.detail.svg)

그림은 `flows/solo-mode.json` 에서 그린다(`harness flow render solo-mode`).

## 단계

1. **워크플로우 → 단독으로 정하기** → 사전 점검의 `mode: solo` · `soloBatch` 를 받고 `loop.parallel` 을 무시한다. 앞 실행이 남긴 검토 전 기능이 있으면 묶음 검증부터. `workflows/feature-loop.js` · `commands/feature/prepare.sh:check_mode_config` · `lib/features.sh:solo_batch`
2. **하네스 → 묶음 앞: 사용량 · 첫 기능** → `loop tick` 한 번, `feature next --fields id,figma`. 고를 기능이 없으면 9 로. `commands/loop.sh:cmd_tick` · `commands/feature/query.sh:cmd_next`
3. **워크플로우 → 단독 구현자 띄우기** → 묶음 앞 원장을 들고 구현자 하나(첫 기능이 Figma 면 Figma 구현자). 지시는 한 줄(`prompt solo --like <첫 기능>`). `workflows/feature-loop.js:runSolo` · `soloPrompt`
4. **하네스 → 세션 지시 한 번** → 순서 · 규칙 · 판단 절 · 품질 기준과 기준 버전. `lib/prompts.sh:emit_solo_prompt` · `solo_session_prompt`
5. **구현자 → 기능마다 시작 · 구현** → `loop tick` → `feature next --like <첫 기능>`(같은 종류만) → `feature start ID --mode solo --criteria-seen 버전` → 구현. 멈춤 요청이면 stopped 로 끝낸다. `lib/prompts.sh:solo_feature_prompt` · `commands/feature/manage.sh:cmd_start`
6. **하네스 → 기능마다 기록(게이트)** → `feature record ID --json` 이 게이트를 돌려 통과면 검토 전 passing. 실패면 구현자가 고쳐 다시 기록, 막힘이면 다음 기능. 묶음 안에서는 5 로. `commands/feature/record.sh:cmd_record` · `lib/features.sh:deferred_review_mode`
7. **워크플로우 → 묶음 뒤 원장으로 결과** → 상태나 시도 수가 바뀐 기능마다 결과 한 줄. 하나도 안 바뀌면 stuck. 다음 묶음은 2 로. `workflows/feature-loop.js:runSolo` · `soloLedgerRows`
8. **검증자 → 묶음 검증자 하나** → 검토 전 기능마다 대조표 파일. 잰 검증 문맥이 예산을 넘으면 `reviewChunk` 씩 나눠 차례로(`--ids`). 사람 대신 정한 것 절도 본다. `workflows/feature-loop.js:reviewBatch` · `lib/prompts.sh:emit_batch_review_prompt`
9. **하네스 → 묶음 제출 · 끝 점검 · 보고서** → 승인 · 반려, 통과 기능 acceptance 재실행, 보고서(`--mode solo`). 결과에 `assumed`. `commands/feature/gate.sh:cmd_review_batch` · `cmd_audit` · `commands/trace.sh:cmd_report`

## 코드 단위 — 무엇을 왜

### `commands/feature/prepare.sh:check_mode_config` · `lib/features.sh:solo_batch`

- 받는 것: 해석한 설정의 `loop.mode` · `loop.soloBatch` · `loop.decisions`.
- 하는 일: `mode` 는 비움(표준) · `light` · `solo` 만 받는다. `soloBatch` 는 `auto` 또는 1 이상의 정수만 받는다. 정한 묶음 크기와 까닭을 notes 에 한 줄로 싣고, 숫자로 고정했는데 잰 기능당 문맥으로 예산을 넘으면 알린다. 경량 · 단독이면 "순차로 돈다 — `loop.parallel` 은 쓰지 않는다" 를 알린다. 사전 점검 출력에 `{mode: "solo", soloBatch}` 를 싣는다.
- 왜: 틀린 값은 모델을 부르기 전에 막는다(셸 점검은 토큰 0).
- `soloBatch` 의 기본은 0.3.33 부터 `auto` 다(예전 5 는 측정으로 고른 값이 아니었다). 기능 하나가 쓰는 구현자 문맥이 Web-Bench 는 8 ~ 21K, 현장은 중간값 115 ~ 212K 라 정해진 5개는 현장에서 0.6 ~ 1M — 압축 · 창 넘침이다. auto 는 예산(min(400K, 압축 창 × 0.5)) ÷ 기능당 문맥(지난 실행 loop-usage 의 75번째 백분위)으로, 1 ~ 10. 잰 기록이 없으면 1 — 큰 프로젝트에서 첫 묶음이 넘치지 않게([design/context-budget](../design/context-budget.md) D3). 숫자를 적으면 그 수로 고정한다. 시험: `test_solo_batch_follows_measured_context`.
- 시험: `test_solo_mode_preflight_and_record`, `test_preflight_checks_loop_mode`.

### `lib/features.sh:deferred_review_mode`

- 받는 것: 없음(설정을 읽는다).
- 하는 일: `loop.mode` 가 `light` 나 `solo` 면 참. 기록(`feature record`)이 이 값으로 "검토 전에도 게이트만 통과하면 기록한다" 를 정한다.
- 왜: 경량과 단독은 "기록 뒤 루프 끝 묶음 검증" 을 똑같이 쓴다(설계 D6). 옛 `light_mode` 를 두 모드에서 따로 부르면 한쪽만 고치는 일이 생긴다.
- 버린 방법: 단독 전용 기록 명령 — 같은 게이트 · 같은 검토 전 표시를 두 길로 만들면 어긋난다.

### `lib/prompts.sh:solo_session_prompt` · `solo_feature_prompt` · `emit_solo_prompt`

- 받는 것: 세션 지시는 묶음 크기 N 과 기준 버전. 기능 지시는 기능 id 와 구현자가 이미 본 기준 버전(`--criteria-seen`).
- 하는 일: 세션 지시는 순서(tick → next → start → 구현 → record) · 규칙 · 판단 절 · 품질 기준을 한 번 싣는다. 기능 지시는 그 기능의 설명 · 완료 기준 · 앞 시도 · 결정 · 워크플로우 문서 규칙만 싣는다. 기준 버전이 같으면 "세션 지시의 기준과 같다" 한 줄, 다르면(보안 기능 · 다른 워크스페이스) 그 기능의 기준을 모두 싣는다.
- 왜: 실측(`claude -p` 의 input 토큰에서 빈 입력 기준을 뺀 값) — 경량 구현 지시 5,557 토큰을 기능마다, 단독은 세션 지시 5,929 토큰을 묶음마다 + 기능 지시 144 토큰. 기능 21개면 지시 글이 약 117K → 약 33K 다(설계 "확인 결과"). 세션 지시는 보안 기준을 빼고 싣는다 — 보안 기준은 표시된 기능에만 싣는 규칙(security-criteria 설계)을 지키려고, 그 기능은 기준 버전이 달라 기능 지시에 기준이 따로 온다.
- 시험: `test_solo_feature_prompt_repeats_criteria_only_when_version_differs`.
- 버린 방법: 기능마다 경량 지시를 그대로 다시 주기 — 같은 5.5K 가 맥락에 기능 수만큼 쌓인다.

### `workflows/feature-loop.js:runSolo` · `soloPrompt` · `soloLedgerRows`

- 받는 것: 바퀴 번호, 묶음의 첫 기능(`{id, figma}`). 묶음 앞 원장(`feature list --json --fields id,status,attempts`).
- 하는 일: 구현자 하나를 띄우고(첫 기능이 Figma 화면이면 Figma 구현자 정의) 한 줄 지시(`prompt solo --limit N --like <첫 기능>`)를 준다. 묶음은 그 기능과 같은 종류끼리만이다 — `feature next --like` 가 고를 순서대로 보다가 다른 종류를 만나면 끊는다(앞 기능을 건너뛰지 않는다, 시뮬레이션 실행 4: a · b · c(Figma) · d → (a, b) · (c) · (d)). 돌아오면 원장을 다시 읽어 상태나 시도 수가 바뀐 기능마다 `{node: 'solo', result: 상태}` 를 낸다. 바뀐 것이 없으면 `no-progress`(응답이 없었으면 `no-response`)로 멈춘다. 구현자가 `stopRequested` 를 돌려주면 stopped 로 끝낸다.
- 왜: 구현자의 요약은 틀릴 수 있다. 원장은 하네스만 쓴다(설계 D3). 멈춤 요청은 `loop tick` 이 읽으면 지워지므로 구현자가 본 것을 돌려줘야 루프가 안다.
- 시험: `tests/workflow-sim-solo.mjs` 실행 1 · 2 · 3. 실행 3 은 변이 확인을 했다 — 진전 없음 처리를 빼면 바퀴 한도(max-iterations)까지 돌아 시험이 떨어진다.
- 버린 방법: 구현자가 기능마다 결과 JSON 을 돌려주게 하기 — 보고와 원장이 어긋나면 어느 쪽을 믿을지 또 정해야 한다.

### `commands/feature/manage.sh:cmd_start` · `refuse_solo_start_over_unrecorded`

- 받는 것: 기능 id, `--mode solo`.
- 하는 일: 단독으로 시작했는데 기록 · 막힘 · 판단 대기로 끝나지 않은 다른 기능이 있으면 종료 2 로 거부한다. 같은 기능은 다시 시작할 수 있다. 다른 모드의 start 는 보지 않는다.
- 왜(0.3.34): jotai 실행(research 21)에서 단독 구현자가 `feature record task-5; loop tick; feature next …; feature start …` 를 `;` 로 이어 쳐, 기록이 실패했는데도 task-6 을 시작했다. 세션 지시("실패하면 원인부터 고쳐 다시 기록")를 글이 아니라 구조로 지키게 한다.
- 막다른 길이 없는 까닭: 고르는 순서가 진행 중인 기능을 맨 앞에 둔다(`JQ_PICK_ORDER`) — 다음 묶음의 첫 기능도 그 기능이다. 고칠 수 없는 실패는 같은 실패가 되풀이되면 막힘이 되어 진행 중이 아니게 된다. 정할 수 없으면 `feature ask` 로 판단 대기.
- 지시문: 세션 지시에 한 줄(약 180바이트)을 더했다 — "기록되지 않은 기능이 있으면 다음 기능의 start 가 거부된다". 거부를 처음 보고 당황하지 않게 미리 알린다.
- 시험: `test_solo_start_refuses_while_previous_unrecorded`(거부 · 같은 기능 다시 · 기록하면 풀림 · 막힘이면 풀림 · 다른 모드는 그대로).
- 버림: 진전 없는 묶음 한 번에 멈추던 것(D3)을 두 번까지 늘리기 — 원인(기록 없이 넘어감)을 그대로 두고 비용만 는다.

### `commands/feature/record.sh:cmd_record`

- 받는 것: 기능 id, `--files`(커밋 없는 운용에서 이 기능이 바꾼 파일).
- 하는 일: 게이트(빌드 · 포맷 · 테스트 약화 · acceptance)를 돌리고 통과면 `passing` + `unreviewed: true` 로 남긴다. 실패면 시도 +1, 같은 실패 두 번 · 시도 한도면 막힘.
- 왜: 구현자가 스스로 "통과" 라고 쓸 수 없게 기록이 게이트를 직접 돈다(설계 D2). 단독에서 새로 만든 것이 아니라 경량의 기록을 그대로 쓴다.

## 갈림길

| 상황 | 어떻게 알아채나 | 다음 |
|---|---|---|
| 고를 기능 없음 | `feature next` 에 id 가 없다 | 9 (all-done) |
| 멈춤 요청 | 구현자가 tick 에서 보고 `stopRequested` | stopped, 묶음 검증은 다음 실행 |
| 게이트 실패 | `record` 결과가 passing 아님 | 구현자가 고쳐 다시 기록 — 그 전에는 다른 기능의 `start` 가 거부된다 |
| 같은 실패 · 시도 한도 | 하네스가 blocked 로 바꾼다 | 구현자는 다음 기능으로 |
| 묶음에서 진전 없음 | 원장 상태 · 시도 수가 그대로 | stuck(no-progress) |
| 구현자 응답 없음 | 에이전트 결과가 null · 진전 없음 | stuck(no-response) |
| 원장을 못 읽음 | 묶음 앞 · 뒤 원장이 null | ledger-unreadable |
| 사람에게 물을 것 | 구현자가 `feature ask` | 판단 대기, 구현자는 다음 기능 |
| 묶음 검증 반려 | 대조표의 반려 | 다시 열림, 다음 실행이 지금 코드 위에서 고친다 |
| 끝 점검 회귀 | `feature audit` 의 acceptance 실패 | 그 기능을 다시 연다 |

판단 대기는 표준 모드와 다르다. 표준은 구현자가 `needsDecision` 을 돌려주고 루프가 `feature ask` 를 부른다. 단독은 구현자가 직접 `feature ask` 를 부르고 다음 기능으로 간다 — 구현자 하나가 묶음을 끝까지 맡기 때문이다.

## 실제 예시

묶음 크기(auto)와 같은 종류 고르기(0.3.33). 예제 저장소에 기능 `sub` · `card`(Figma) · `mul`, `loop.mode: solo`, `soloBatch` 는 기본(auto).

```
$ harness feature next --json --limit 5 --fields id,figma --like sub
[{"id":"sub","figma":null}]
$ harness feature preflight --json | jq -r '.soloBatch, (.notes[] | select(test("단독 묶음")))'
1
단독 묶음(구현자 하나가 맡는 기능 수): 1 — 기능당 문맥을 잰 기록이 없어 1 — 이번 실행에서 재고 다음 실행부터 맞춘다
(trace 에 구현자 기능 둘: 38K · 52K)
7
단독 묶음(구현자 하나가 맡는 기능 수): 7 — 예산 400K ÷ 기능당 구현자 문맥 52K(최근 2개의 75번째 백분위) → 7(상한 10)
$ harness prompt solo --limit 7 --like sub | grep "feature next"
2. `.harness/bin/harness feature next --json --fields id --like sub` — id 가 없으면 끝낸다. 묶음은 같은 종류(구현자 종류 · 워크스페이스)끼리만 — 다른 종류가 먼저면 비어서 끝난다.
```

- `card` 가 Figma 라 `sub` 의 묶음은 `sub` 하나에서 끊긴다 — `mul` 로 건너뛰지 않는다.
- trace 의 38K · 52K 는 손으로 넣은 표본이다(실제 loop run 은 끝난 뒤 대화 기록에서 남긴다).

아래는 0.3.33 이전에 손으로 돌린 순서다(고르기에 `--like` 가 없던 때). 지금 루프는 `prompt solo` 에 `--like <첫 기능>` 을 붙인다.

예제 저장소(기능 `sub` · `mul`, `loop.mode: solo` · `soloBatch: 2`)에서 구현자가 도는 순서를 손으로 그대로 돌렸다.

```
$ harness feature preflight --json | jq -c '{mode, soloBatch}'
{"mode":"solo","soloBatch":2}

$ harness prompt solo --limit 2 --json | jq -c '{limit, criteriaVersion}'
{"limit":2,"criteriaVersion":"9064c2f6026b"}

$ harness prompt solo --limit 2 | head -12
[단독 구현자] 이 저장소의 남은 기능을 최대 2개까지 차례로 구현하고 기록한다. …
기능마다 새 에이전트를 띄우지 않는다 — 앞 기능에서 읽은 코드는 다시 읽지 않아도 된다. …

순서 (기능 하나마다)
1. `.harness/bin/harness loop tick --json` — 출력의 stopRequested 나 stop 이 true 면 새 기능을 고르지 않고 끝낸다(결과 stopped: true).
2. `.harness/bin/harness feature next --json --fields id` — id 가 없으면 끝낸다.
3. `.harness/bin/harness feature start <id> --mode solo --criteria-seen 9064c2f6026b` — 그 기능의 지시다. …
4. 구현하고, acceptance 명령을 직접 실행해 통과를 확인한다.
5. `.harness/bin/harness feature record <id> --json` 로 기록한다. …
…

$ harness feature start sub --mode solo --criteria-seen 9064c2f6026b
[기능 sub · 시도 1 · 단독 구현] 세션 지시의 순서(시작 → 구현 → 기록)대로 이 기능을 끝낸 뒤 다음 기능으로 간다.

기능 id: sub
설명: 빼기 함수 sub(a, b)를 더한다
완료 기준(acceptance): `grep -q "const sub" src/math.js`

품질 기준: 세션 지시의 기준(버전 9064c2f6026b)과 같다.

$ harness feature record sub --json
{"id":"sub","result":"pass","status":"verified","attempts":0,"reason":"모든 게이트 통과","detail":""}
{"id":"sub","result":"passing","status":"passing","attempts":0,"reason":"기록됨 (3a58e1c · 검토 전)","detail":""}
```

루프 전체는 시뮬레이션(가짜 구현자가 위 순서를 실제 하네스 명령으로 돈다, 기능 3개 · `soloBatch` 2)의 루프 로그다.

```
단독 모드: 구현자 하나가 기능 2개씩 차례로 구현 · 기록한다(검토 전) — 독립 검증은 루프 끝에 한꺼번에
[1/20] a: solo → passing · 사용량 세션 10% · 주간(전체) 5%
[1/20] b: solo → passing · 사용량 세션 10% · 주간(전체) 5%
[2/20] c: solo → passing · 사용량 세션 10% · 주간(전체) 5%
묶음 검증: 승인 3 · 반려 0
사람 대신 정한 것 1개(b) — 보고서 "사람이 할 일" 에서 확인한다: harness feature decide ID --accept(그대로) | --answer …(바꿈)
```

구현자는 두 번(바퀴 1: a · b, 바퀴 2: c), 검증자는 한 번 떴다. 기능마다 구현자 · 검증자를 띄우는 표준이면 같은 기능 셋에 에이전트가 여섯이다.

## 왜 이렇게 흐르나

- **구현자를 묶음마다 하나로.** 경량 4회(r047 · r049 · r051 · r053, $25.5)의 루프 비용에서 구현자가 49.7%(에이전트 89)였다. 기능마다 새 구현자가 같은 코드를 다시 읽는다. 묶음으로 띄우면 읽은 코드를 다음 기능이 이어 쓴다.
- **기록은 기능마다.** 묶음 끝에 한 번 기록하면 앞 기능의 게이트 실패가 뒤 기능 변경과 섞여 원인을 가르기 어렵다. 기능마다 기록하면 커밋(또는 기준선)이 기능 경계가 된다.
- **결과는 원장에서.** 구현자의 보고가 아니라 묶음 앞 · 뒤 원장 비교로 낸다. 구현자가 틀리게 요약해도 루프 결과는 틀리지 않는다.
- **검증은 루프 끝에 한 번.** 경량과 같은 묶음 검증 · 끝 점검을 쓴다. 기능마다 검증자가 없으니 뒤 기능이 앞 기능을 깬 것은 끝 점검이 잡는다(경량 첫 운행에서 회귀 셋이 루프 끝까지 숨었다 — 현장 보고 X1).
- **순차로만.** 같은 트리에서 구현자 둘이 묶음을 나누면 범위 · 기록이 겹친다.

버림: 구현자 하나가 루프 전체를 맡기 — 맥락이 기능 수만큼 끝없이 길어지고, 사용량 판정(tick)이 루프 밖에서만 돈다.
버림: 구현자가 묶음 끝에 한 번만 기록 — 기능 경계가 사라지고 실패 원인이 섞인다.
버림: 묶음마다 검증자 — 검증자 수가 묶음 수만큼 늘고, 경량과 다른 검증 길이 생긴다.
