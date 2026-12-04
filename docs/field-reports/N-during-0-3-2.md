# 보고 N — 0.3.2 운행 중 추가 (3건)

목차: [README](README.md)

보고 M 과 같은 현장이 0.3.2 로 루프를 돌리는 중에 보낸 것이다.
셋 모두 9edeb2a(플러그인 0.3.7) 한 커밋에서 반영했다. 항목마다 보고 · 확인 · 원인 · 반영 · 왜 · 시험 순서로 적는다.
근거는 커밋 메시지 · diff · 지금 코드의 주석 · 시험이다. 근거를 찾지 못한 것은 "확인하지 못함" 으로 적었다.

## N1 — 다른 세션이 커밋한 문서를 park 가 옛 내용으로 되돌릴 뻔했다

**보고.**
- 커밋 없이 운용하는데, 다른 세션이 문서를 커밋했다.
- 기준선은 기록한 기능의 경로만 갱신한다. 그래서 그 문서가 기준선에 옛 내용으로 남았다.
- 끊긴 기능을 park 하면 커밋된 문서를 되돌릴 뻔했다.
- `park --dry-run` 으로 발견했다.

**확인.**
- 맞음.

**원인.**
- 커밋 없이 운용하면 변경은 기준선(하네스가 저장한 트리)과 비교한다.
- 기준선은 기능을 기록할 때 그 기능의 경로만 갱신한다(보고). 하네스 밖에서 커밋된 파일은 기준선에 옛 내용으로 남는다.
- 그 파일은 기준선과 다르므로 기능의 변경처럼 보였다.
- 그래서 park 가 커밋된 내용을 옛 기준선으로 되돌리고, 범위 없는 기능의 변경 · 기록에 끼어들 수 있었다(lib/changes.sh 의 `committed_outside_baseline` 주석).

**반영.** 9edeb2a (플러그인 0.3.7)
- 작업 트리가 HEAD 와 같고 기준선과만 다른 파일을 찾는다(`committed_outside_baseline`, lib/changes.sh).
- 이런 파일은 하네스 밖에서 이미 받아들인 변경으로 본다.
- 사전 점검 · park · verify 앞에서 그 경로의 기준선을 지금 내용으로 맞춘다.
- `park --dry-run` 은 그런 파일에 "⚠️ HEAD 와 같다 — 하네스 밖에서 커밋된 내용이다" 를 붙인다.
- 그 뒤 바뀐 것:
  - 기준선에 담는 함수가 `absorb_accepted_into_baseline`(lib/drift.sh)으로 바뀌었다. 통과한 기능이 검증한 내용 그대로인 파일도 같은 자리에서 담는다(보고 Q, 02db8bb).
  - 한 번도 커밋된 적 없는 파일이 트리에 없는 경우는 담지 않는다. 진행 중인 기능이 지운 것이다(보고 V3, lib/changes.sh 주석).

**왜 이렇게 고쳤나.**
- 커밋 없이 운용할 때 하네스는 커밋하지 않는다. 그래서 HEAD 와 같은 내용은 사람 · 다른 세션의 것이다(lib/changes.sh 주석).
- verify 앞에서도 맞추는 이유: 하네스 밖에서 커밋된 파일은 이 기능의 변경이 아니다(commands/feature/gate.sh 주석).
- 다른 방법을 따져 본 기록은 없다(확인하지 못함).

**시험.**
- `test_committed_outside_harness_is_not_parked_back`
  - `park --dry-run` 이 그 파일에 경고를 붙인다.
  - park 뒤에도 커밋된 내용이 그대로고, 보관본에 그 파일이 없다.
  - 다음 사전 점검이 기준선에 맞췄다고 알린다.
- 커밋 9edeb2a.

## N2 — 기준 아래에서 시작한 기능이 도중에 계정 한도에 걸렸다

**보고.**
- 사용량 멈춤을 기능 사이에서만 봤다.
- 기준(90%) 아래에서 시작한 기능이 세션의 10% 넘게 썼다.
- 그래서 도중에 계정 한도에 걸렸다.
- 그 기능은 범위 없이 진행 중으로 남았다.

**확인.**
- 맞음.

**원인.**
- 루프는 바퀴마다(기능 사이) 사용량을 읽고, 기준을 넘었을 때만 다음 기능을 시작하지 않았다(later-requests.md 2, 9edeb2a 이전 workflows/feature-loop.js).
- 기능 하나가 얼마나 쓰는지는 보지 않았다.
- 루프가 끊기면 `stop_unfinished_loop` 는 보고서만 남겼다. 진행 중이던 기능은 그대로 두었다(9edeb2a 의 diff).

**반영.** 9edeb2a
- 예상 멈춤: 바퀴 사이 사용량이 오른 폭의 최댓값(`largestStep`)을 잰다(workflows/feature-loop.js).
  - 지금 + 그 폭이 100% 에 닿으면 다음 기능을 시작하지 않는다(`usage-limit`).
  - 세션이 리셋돼 내려간 바퀴는 세지 않는다.
- 끊긴 시도 보관: 루프가 끝나기 전에 끊기면(오류 · 계정 한도) 진행 중이던 기능마다 `feature park ID --resume` 으로 보관하고 보고서를 남긴다.
  - 보관 이유는 `interrupted` 다.
  - 다음에 그 기능의 구현을 시작할 때(`feature start`) 되살린다(보고 L1 과 같은 길).
- `--wait-for-reset` 은 멈춘 뒤 세션 사용량이 내려가야 다시 돈다.
- 지금 코드는 보관을 `park_in_flight_for_resume`(lib/features.sh)으로 옮겼다. 커밋 운용에서 루프가 반려된 시도를 트리에 남긴 채 끝났을 때(trace report)도 쓴다.

**왜 이렇게 고쳤나.**
- 끊긴 시도를 보관하는 이유: 그대로 두면 범위 없는 진행 중 기능이 다음 실행의 다른 기능을 막는다. 커밋 운용에서는 트리가 깨끗하지 않아 사전 점검이 멈춘다(commands/loop.sh 주석).
- 되살리는 이유: 판정을 받지 않은 작업이다.
- 다시 도는 조건을 바꾼 이유: 루프는 기준 아래에서도 예상 멈춤으로 멈춘다. 기준만 보면 곧바로 다시 돌다 또 멈추기를 되풀이한다(commands/loop.sh 주석).
- 버린 방법 — 단계 사이마다 사용량 읽기:
  - 넣지 않았다.
  - 단계마다 실행기 호출이 는다.
  - 단계 사이에서 멈추면 진행 중인 기능이 남는다.

**시험.**
- `test_unfinished_loop_parks_in_flight_attempt_for_resume` — 계정 한도로 끊기면 시도가 보관되고(`interrupted`), 보고서에 남고, `feature start` 가 되살린다.
- tests/workflow-sim-recovery.mjs `runProjectedUsageStop`(실행 9) — 기능 하나가 쓴 만큼을 더해 한도를 넘으면 다음 기능을 시작하지 않는다.
- 커밋 9edeb2a.

## N3 — 승인이 "범위 미지정" 으로 막히며 받지 않는 claim 을 안내했다

**보고.**
- 승인이 "범위 미지정" 으로 막혔다.
- 안내는 claim 이었다.
- 그런데 claim 은 승인 대기 상태를 받지 않았다.

**확인.**
- 맞음.

**원인.**
- 커밋 없이 운용하면 범위 없는 기능을 기록 · 승인하기 전에 소유권을 본다(`require_sole_owner`, lib/record.sh).
- 같은 트리에 기록 전인 다른 기능이 있으면 "범위 미지정" 으로 막는다. 변경을 가를 수 없어서다.
- `feature claim` 은 pending · verified · reviewed 만 받는다(commands/feature/prepare.sh). 승인 대기(awaiting-approval)는 받지 않는다.
- 커밋 없는 운용에서 막힐 때의 안내(`sole_owner_remedy`)는 상태와 상관없이 "feature claim … 로 범위를 나누거나" 였다(9edeb2a 이전 lib/record.sh).

**반영.** 9edeb2a
- 승인(`feature approve`) 때 보관본(패치)의 경로를 범위로 잡은 뒤 소유권을 본다(`scope_from_parked_patch`, lib/record.sh).
- 승인 대기 기능이 막힐 때의 안내를 바꿨다: "막고 있는 기능을 먼저 기록하거나 feature park 그ID 로 보관한 뒤 승인한다"(`sole_owner_remedy`).

**왜 이렇게 고쳤나.**
- 승인 대기의 변경은 보관본(패치)에 있다. 그 경로가 범위다(commands/feature/record.sh 주석).
- 브랜치 보관(커밋 운용)은 범위를 쓰지 않으므로 패치일 때만 한다(lib/record.sh 주석).
- claim 이 승인 대기를 받게 하는 방법을 따져 본 기록은 없다(확인하지 못함).

**시험.**
- `test_approve_takes_scope_from_parked_patch` — 다른 기능이 진행 중이어도 승인되고, 그 기능의 변경은 그대로다.
- 커밋 9edeb2a.
