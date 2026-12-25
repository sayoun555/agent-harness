# T25. 사람 판단을 기다리는 기능을 남기고 루프가 all-done 으로 끝났다

목차: [README](README.md)

## 배경

하네스 비교 실험(docs/research/harness-comparison)의 민감도 실행을 돌리던 중이었다. r048(form · 표준 하네스)이었다.

문제가 난 부품은 루프의 끝 판정이다. 워크플로우(`workflows/feature-loop.js`)는 바퀴가 끝나면 원장을 다시 읽고 끝난 이유(`stopReason`)를 정한다. 이 값은 네 곳으로 간다.

- 결과 JSON — 세션의 에이전트가 읽고 사람에게 요약한다.
- 기록(trace)의 `loop-end` 와 보고서의 "루프 종료" 줄.
- 원장 커밋의 제목 `루프 종료(<이유>)`.
- `loop run` — `more-work` 일 때만 한 번 더 돈다.

## 현상

기능 21개 중 20개가 통과했고 하나는 사람의 판단을 기다렸다. 그런데 끝난 이유는 `all-done` 이었다.

```
$ grep -E '"event":"(loop-end|ask)"' .harness/trace.jsonl      # 질문은 줄였다
{"ts":"2026-12-25T10:54:26Z","event":"loop-end","result":"more-work","reason":""}
{"ts":"2026-12-25T10:59:33Z","event":"ask","feature":"task-6","result":"needs-decision","question":"The task-6 drag test fails, and fixing it needs a layout decision. …"}
{"ts":"2026-12-25T11:01:04Z","event":"loop-end","result":"all-done","reason":""}

$ jq '[.features[].status]|group_by(.)|map({(.[0]):length})|add' .harness/features.json
{ "needs-decision": 1, "passing": 20 }

$ git log --oneline -1
766b541 chore(harness): 원장 — 루프 종료(all-done)
```

## 조사 과정

1. **가설: 판단 대기가 결과에서 빠졌다.** 아니다. 결과 JSON 의 `needsDecision` 과 보고서의 "사람이 할 일" 에는 있었다. 틀린 것은 끝난 이유의 이름뿐이다.
2. **끝 판정 코드를 읽었다.** 고를 기능이 없으면 `all-done` 으로 두고, 두 경우만 바꾼다 — 고를 수 있는 pending 이 있으면 `more-work`, 앞 기능 · 사람 작업을 기다리는 pending 이 있으면 `waiting`. 판단 대기 · 승인 대기 · 막힘은 pending 이 아니라 어느 쪽에도 걸리지 않는다.
3. **모델 없이 재현했다.** 기능 하나를 두고 구현자가 판단을 요청하는 시뮬레이션을 만들었다(실행 17). 고치기 전 코드에서는 `all-done` 이었다.
4. **판단 대기만의 문제인지 보았다.** 아니다. 기존 시뮬레이션 둘(`workflow-sim` · `workflow-sim-ledger`)도 승인 대기 · 막힘을 남기고 `all-done` 을 기대하고 있었다. 시험이 틀린 이름을 굳혀 두었다.

## 원인

`all-done` 의 실제 뜻은 "고를 기능이 없다" 였는데, 이름은 "다 됐다" 로 읽힌다. 기다리는 기능(현장 보고 H7)과 다시 열린 기능(AA3)은 앞서 하나씩 떼어 냈지만, 사람 손이 필요한 상태 셋은 남아 있었다.

그동안 드러나지 않은 이유: 대화 세션에서 돌리면 에이전트가 판단 필요 · 승인 대기 · 막힘 목록을 함께 요약한다. 이유 한 단어만 보는 곳(무인 실행의 바깥 스크립트 · 커밋 제목)에서만 오해가 된다. 비교 실험이 그런 첫 실행이었다.

## 해결

끝 판정에 넷째 갈래 `needs-human` 을 더했다(`workflows/feature-loop.js`).

```js
// 전: more-work · waiting 이 아니면 all-done 그대로
// 후
const needsHuman = features
  .filter((f) => ['needs-decision', 'awaiting-approval', 'blocked'].includes(f.status))
  .map((f) => `${f.id}(${f.status})`)
…
} else if (stopReason === 'all-done' && needsHuman.length > 0) {
  stopReason = 'needs-human'
  log(`고를 기능은 없지만 사람 손이 필요한 기능이 남았다: … — 판단(…decide) · 승인(…approve) · 막힘(…reset)을 풀면 이어서 한다.`)
}
```

- **왜 셋을 한 이름으로.** 부르는 쪽이 할 일이 같다 — 다시 돌려도 소용없고 사람을 부른다. 무엇이 필요한지는 결과의 `needsDecision` · `awaitingApproval` · `blocked` 가 이미 나눠 준다.
- **왜 `waiting` 뒤에.** 막힌 기능에 기대는 기능이 있으면 `waiting[].waitingFor` 가 무엇을 풀어야 하는지까지 말한다. 더 구체적인 쪽을 남긴다.
- **왜 `loop run` 은 그대로.** `more-work` 만 다시 돈다. 사람 손이 필요한 상태는 다시 돌려도 같아 토큰만 쓴다.
- **왜 실험 도구도 고쳤나.** `bench/run-one.sh` 는 `all-done` 이면 멈췄다. 새 이름을 모르면 같은 상황에서 계속 다시 돌린다. 실험 동작을 그대로 두려고 `needs-human` 도 멈춤으로 넣었다.
- **스킬 안내.** 세션의 에이전트가 새 이름을 만나면 무엇을 할지 `skills/harness/SKILL.md` 에 한 줄 적었다.

## 버린 방법

| 방법 | 버린 이유 |
|---|---|
| `all-done` 을 두고 문서에 뜻만 적기 | 커밋 제목 · 바깥 스크립트는 문서를 읽지 않는다 |
| `waiting` 으로 합치기 | `waiting` 은 기다리는 기능과 무엇을 기다리는지를 준다. 여기에는 기다리는 기능이 없어 목록이 빈다 |
| 상태마다 이름 하나씩(`needs-decision` · `needs-approval` · `blocked`) | 셋이 함께 남을 수 있어 하나를 고르면 나머지가 가려진다 |
| 무인 실행이면 하네스가 스스로 답을 고르기 | 다른 문제다. 사람 결정을 모델이 대신하는 일이라 따로 설계해야 한다(아직 하지 않음) |

## 확인

- `tests/workflow-sim-recovery.mjs` 실행 17: 결과 · trace 의 `loop-end` 가 모두 `needs-human`.
- `tests/workflow-sim.mjs` · `tests/workflow-sim-ledger.mjs`: 승인 대기 · 막힘이 남은 경우의 기대값과 원장 커밋 제목을 바꿨다.
- 남은 것이 없으면 여전히 `all-done` 이다(`tests/workflow-sim.mjs` 의 워크스페이스 실행 · `tests/workflow-sim-parallel.mjs`).
- 실제 모델로 다시 돌리지는 않았다. 끝 판정은 원장만 읽는 코드라 시뮬레이션이 같은 길을 지난다.

## 배운 점

- 상태 이름은 "고를 것이 없다" 와 "다 됐다" 를 나눠야 한다. 남은 상태를 하나씩 떼어 내기보다, 완료의 조건(모두 passing)을 먼저 적고 나머지를 이름 붙이는 편이 빈틈이 없다.
- 시험의 기대값이 결함을 굳혀 둘 수 있다. 상태가 섞인 시험에서 `all-done` 을 기대하면 한 번 의심한다.
