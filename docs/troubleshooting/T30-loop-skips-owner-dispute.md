# T30. 시험 주인을 기다리는 이의만 남으면 loop run 이 "할 일이 없다" 로 끝났다

## 배경

인수 시험 이의(0.3.29)를 실제 벤치로 확인하고 있었다. 반대 경우를 보려는 것이었다. 통과할 수 있는 시험에 이의가 걸리면, 시험 주인이 시험을 지키는지(uphold)를 본다.
구현자가 스스로 그런 이의를 내게 만들 수는 없다. 그래서 탐침이 루프 전에 이의를 걸었다(`bench/probe.sh` 의 `PROBE_BEFORE_LOOP`).

`loop run` 은 모델을 부르기 전에 토큰 0 의 점검을 한다(`commands/loop.sh:ready_or_exit`). 고를 기능이 없으면 headless claude 를 띄우지 않고 끝낸다.
시험 주인은 루프의 바퀴 처음에 뜬다. `loop tick` 이 넘긴 `disputes` 를 워크플로우가 판정한다.

## 현상

Web-Bench expression-editor 의 9a0aa50 에서 task-18 하나를 두 번 돌렸다. 두 번 다 0.4분 만에 끝났고, 루프 종료 기록이 없었다.

```text
$ cat logs/before-loop.log
⚖️ dispute task-18 → disputed (시험 주인이 판정한다). 이 시도의 변경은 보관됐다 — 판정 뒤 다음 구현이 되살린다. 다음 기능으로 간다
$ cat logs/harness-loop.log
✅ loop: 할 일이 없다 (고를 수 있는 pending 0 — 앞 기능을 기다리는 기능은 세지 않는다) — 모델을 부르지 않았다
$ jq -c '.features[] | select(.id=="task-18") | {status, dispute: .dispute.waitingFor}' .harness/features.json
{"status":"disputed","dispute":"owner"}
```

## 조사 과정

1. **가설: 탐침 스크립트가 루프를 잘못 불렀다(틀림).** 같은 스크립트로 돌린 f06 재현(task-19 · 20)은 이의 → 시험 주인 → 기록까지 갔다. 루프 로그도 "모델을 부르지 않았다" 로 하네스가 스스로 멈췄다고 말한다.
2. **시작 점검을 읽었다.** `pending_count` 는 `ready($all)` 인 기능만 센다. `ready` 는 `status == "pending"` 이 먼저다. `disputed` 는 세지 않는다.
3. **바퀴의 순서를 읽었다**(`workflows/feature-loop.js`). 바퀴마다 tick → 이의 판정 → 기능 고르기다. 그래서 루프가 한 번 시작되면 이의가 처리된다. f06 재현에서는 이의가 루프 도중에 생겨 다음 바퀴가 처리했다.

## 원인

- `commands/loop.sh:pending_count` 가 시험 주인을 기다리는 이의를 할 일로 세지 않았다.
- 시험 주인을 기다리는 이의만 남은 원장에서 `loop run` 을 하면 "할 일이 없다" 로 끝난다. 시험 주인이 뜨지 않는다. 다시 돌려도 같다.
- 실제 실행에서 생기는 길: 마지막 바퀴(`--max`)에 구현자가 이의를 남기고 루프가 바퀴 한도로 끝난다. 그 뒤의 `loop run` 은 모두 이 상태다.
- 단위 시험과 모의 실행이 놓친 까닭: 모의 실행(`workflow-sim-dispute.mjs`)은 워크플로우만 돈다. `loop run` 의 시작 점검을 지나지 않는다. 단위 시험에는 이의만 남은 원장에서 `loop run` 을 부르는 경우가 없었다.

## 해결

```bash
# 전 — commands/loop.sh
pending_count() { jq "$JQ_READY"' .features as $all | [.features[] | select(ready($all))] | length' "$(features_file)"; }
# 뒤
pending_count() { jq "$JQ_READY$JQ_OWNER_DISPUTE"' .features as $all | [.features[] | select(ready($all) or owner_dispute)] | length' "$(features_file)"; }
```

```bash
# lib/features.sh
readonly JQ_OWNER_DISPUTE='def owner_dispute: .status == "disputed" and ((.dispute.waitingFor // "owner") == "owner");'
```

선택마다 까닭:

- **시작 점검에서 센다.** 바퀴 안은 이미 tick → 판정 순서라 맞다. 모자란 것은 루프를 시작할지 정하는 한곳이다.
- **시험 주인을 기다리는 것만 센다.** 사람을 기다리는 이의(`waitingFor: human`)는 모델을 불러도 할 일이 없다. 판단 대기와 같다. 세면 토큰을 쓰고 아무것도 못 한다.
- **jq 정의를 한곳에 둔다.** 같은 조건이 `loop tick` 의 `disputes` 에도 있었다. 둘이 따로 바뀌면 "tick 은 넘기는데 시작 점검은 안 센다" 가 또 생긴다. 그래서 둘 다 `owner_dispute` 를 쓴다.
- **`waitingFor` 가 없으면 owner 로 본다.** `cmd_dispute` 는 늘 적는다. 손으로 고친 원장 등에서 빠졌을 때는 시험 주인에게 보내는 쪽이 멈추지 않는다.

## 버린 방법

| 방법 | 버린 까닭 |
|---|---|
| 이의를 걸 때 바로 시험 주인을 띄운다(feature dispute 안에서) | 하네스 CLI 는 모델을 부르지 않는다. 역할 · 모델 · effort 는 루프가 정한다(설계 D9) |
| 시험 주인을 기다리는 이의가 있으면 워크플로우 끝을 more-work 로 | 바퀴 한도로 끝난 경우는 more-work 가 아니라 max-iterations 다(사용자의 한도). 그다음 `loop run` 이 시작 점검에서 멈추는 것이 문제의 자리다 |
| 이의를 `pending` 으로 두고 칸으로 구분 | 고르기 · 소유권 · 보고서가 모두 status 로 가른다. 구현자가 이의 중인 기능을 다시 고르게 된다 |

## 확인

- `tests/run.sh` 의 `test_loop_run_counts_dispute_waiting_for_owner_as_work`.
  - 시험 주인을 기다리는 이의만 있으면 가짜 claude 가 불린다.
  - 사람을 기다리는 이의만 있으면 불리지 않는다(종료 0).
  - 고치기 전 코드로 돌리면 이 시험이 실패한다(통과 0 · 실패 1). 고친 뒤 통과한다.
- 관련 시험 20개(loop_run · dispute · settle · tick): 통과 20 · 실패 0.
- 전체 시험(작업 트리 복사본, 2026-12-27): 통과 387 · 실패 0, 워크플로우 모의 실행 6개 통과, fuzz-ledger 40 seeds × 20단계 위반 없음.
- 같은 반대 경우 탐침을 고친 하네스(8443c37)로 다시 돌렸다. 두 번 다 루프가 돌아 시험 주인이 시험을 지켰고(uphold), 구현 뒤 숨긴 시험까지 통과했다([research 17](../research/harness-comparison/17-probe-acceptance-disputes.md)).

## 배운 점

- 새 상태를 더하면 "할 일이 있는가" 를 세는 곳을 모두 찾는다. 바퀴 안의 처리만 보고 끝내지 않는다.
- 모의 실행은 워크플로우만 돈다. 그 앞의 CLI 점검(`loop run` 의 토큰 0 점검)은 단위 시험으로 따로 본다.
- 반대 경우 탐침처럼 상태를 미리 만들어 놓고 루프를 시작하는 시험이, 도중에 생기는 상태만 보는 시험이 놓친 것을 찾는다.
