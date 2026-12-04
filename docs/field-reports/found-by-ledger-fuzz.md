# 원장 퍼즈가 찾은 것

목차: [README](README.md)

보고를 기다리지 않고 규칙끼리 부딪히는 곳을 찾으려고 `tests/fuzz-ledger.mjs` 를 만들었다. 실제 하네스 명령을 무작위 순서로 돌리고(구현 · 손 수정은 파일 쓰기로 흉내, 모델 호출 없음), 매 단계 비정상 종료 · 보관 밖 파일 변경 · 남의 변경을 치우는 보관 · 기록 직후 drift 를, 끝에 루프와 문서의 복구만으로 모든 기능이 끝 상태에 닿는지를 본다. 처음 몇 차례(한 번에 시드 30~60개 × 두 운용) 돌리는 동안 아래 다섯이 나왔다. 고친 뒤 처음 시드 60개(120개 순서 × 25단계)와 다른 시드 200개(400개 순서 × 30단계)에서 위반이 없다. 각 항목은 run.sh 에 재현 테스트로 고정했다(고치기 전 코드에서 실패하는 것을 확인).

- 퍼즈와 다섯 고침은 한 커밋(c98e6d9, 2026-10-15)에 들어갔다.
- 같은 시드는 같은 순서를 만든다. 실패하면 시드와 단계 기록으로 그대로 재현한다(fuzz-ledger.mjs 머리 주석).
- 검사 목록(P1~P5)은 fuzz-ledger.mjs 머리 주석에 있다. 항목마다 어느 검사가 잡았는지는 기록에 없다.
- 퍼즈는 한 작업 트리의 원장 명령 조합만 본다. 워크트리 병렬(adopt) · 루프 분기 · 실행 렌즈는 대상이 아니다(docs/guide/limits.md).
- run.sh 의 재현 시험은 "원장 퍼즈가 찾은 것" 묶음 아래에 있다.

## 1 — 범위 없는 판단 요청이 남의 변경까지 보관했다

**보고.** 범위 없는 기능의 판단 요청(`ask`)이 같은 트리의 다른 기능 변경까지 자기 보관본으로 치웠다. 60개 순서 중 15개에서 나왔다.

**원인.**
- 변경을 보관하는 명령 중 `ask` 만 소유권 확인(`require_sole_owner`)이 없었다. verify · review · record · approve 에는 있었다(432f8d2, 보고 D1 과 같은 종류).
- `ask` 는 판단 대기로 떠나며 변경을 보관한다(`set_aside_changes`). 범위가 없으면 트리 전체가 그 기능 것이다.
- 루프는 판단 요청을 claim 보다 먼저 처리했다(46c368f 의 `runSequential`: `askIfNeeded` 다음에 `claimChangedFiles`).

**반영.** (c98e6d9)
- `cmd_ask`(commands/feature/human.sh)가 보관 전에 `require_sole_owner` 를 부른다.
- 루프는 범위를 판단 요청보다 먼저 적는다(`claimThenAsk`, workflows/feature-loop.js). 순차 · 병렬이 같은 함수를 쓴다.

**왜 이렇게 고쳤나.**
- 다른 보관 경로처럼 소유권을 먼저 본다. 범위 없이 보관하면 같은 트리의 다른 기능 변경까지 치운다(human.sh 주석).
- claim 을 먼저 하는 이유: 판단 대기로 떠나며 보관할 때 그 기능의 파일만 치우게 한다(feature-loop.js 주석).
- 버린 방법: 확인하지 못함.

**시험.** run.sh `test_ask_does_not_park_changes_of_another_feature`(범위 없으면 거부 · 범위가 있으면 자기 파일만 보관). 커밋 c98e6d9.

## 2 — 커밋 운용에서 범위가 있어도 보관 · 기록이 트리 전체를 담았다

**보고.** 커밋 운용에서 범위를 잡은 기능의 보관 · 기록이 다른 기능의 변경까지 담았다.

**원인.** claim 은 받았지만 커밋(`git add -A`)과 보관(브랜치)은 트리 전체를 담았다.

**반영.** (c98e6d9)
- 커밋 운용에서는 `feature claim` 을 거부한다(commands/feature/prepare.sh).
- 소유권 거부 안내(`sole_owner_remedy`, lib/record.sh)가 운용 방식에 맞는 길을 준다.
  - 커밋 운용: 한 기능씩 기록한다. 막는 기능이 끊긴 것이면 `feature reset`.
  - 커밋 없이: `feature claim` 으로 범위를 나누거나 `feature reset`.

**왜 이렇게 고쳤나.**
- 커밋과 보관이 트리 전체를 담아 범위를 지킬 수 없다. 그 운용은 깨끗한 트리에서 한 기능씩, 병렬은 워크트리(adopt)로 한다(prepare.sh 주석).
- adopt 가 커밋 없는 운용에서 거부되는 것과 짝이다(같은 주석).
- 커밋 · 보관을 범위 안 파일만 담게 바꾸는 방법을 검토했는지는 확인하지 못함.

**시험.** `test_claim_is_refused_in_commit_mode`. c98e6d9.

## 3 — 보관된 기능이 범위를 쥔 채 남아 다른 기능의 claim 을 막았다

**보고.** 보관된 기능이 범위를 쥔 채로 남았다. 그 파일을 고쳐야 하는 다른 기능들의 claim 이 계속 거부되고 서로 막혔다.

**원인.** 보관할 때(`set_aside_changes`, lib/record.sh) 진행 중 표시(`implementedUnder`)만 지우고 범위(`scope`)는 두었다.

**반영.** (c98e6d9)
- 보관하면 범위도 푼다. 범위는 풀기 전에 읽어 보관할 경로로 쓴다.
- 승인(`feature approve`)으로 보관본을 되가져오면 보관본의 경로로 범위를 다시 잡는다(`adopt_patch_scope`, 566eb4b 부터 있던 함수).

**왜 이렇게 고쳤나.**
- 변경이 트리를 떠나므로 진행 중 표시와 범위를 함께 푼다(lib/record.sh 주석).
- 범위를 쥔 채로 두면 그 파일을 고쳐야 하는 다른 기능의 claim 이 계속 거부된다(같은 주석).
- 버린 방법: 확인하지 못함.

**시험.** `test_parked_feature_releases_its_scope`(승인 대기로 보관 → 범위 null → 다른 기능이 그 파일을 claim → 승인하면 passing). c98e6d9.

## 4 — 커밋 운용에서 기능 하나가 막히면 다음 루프가 시작하지 못했다

**보고.** 커밋 운용에서 기능 하나가 막히면 다음 사전 점검이 "트리가 깨끗하지 않다" 로 실패했다. 다음 루프가 시작하지 못한다.

**원인.**
- 기록되지 않고 떠난 기능(막힘 · 승인 대기 · 판단 대기)은 원장만 바꿔 두고 커밋하지 않는다.
- 사전 점검(`check_working_tree_ready`)은 `git status --porcelain` 으로 원장까지 봤다(c98e6d9 전 `worktree_is_clean`).

**반영.** (c98e6d9) 원장을 빼고 본다(`has_changes_outside_ledger`, lib/park.sh). approve 가 쓰던 확인과 같은 함수다.

**왜 이렇게 고쳤나.**
- 원장까지 보면 그런 기능이 하나라도 생긴 뒤로 다음 루프가 시작하지 못한다(prepare.sh 주석).
- 원장 밖 변경은 그대로 막는다. 루프가 남의 변경까지 커밋하지 않게 하려는 확인이다(같은 함수의 안내문).
- 버린 방법: 확인하지 못함.

**시험.** `test_commit_mode_preflight_ignores_ledger_only_changes`(원장만 바뀌면 통과, 원장 밖 파일이 있으면 실패). c98e6d9.

## 5 — 커밋 운용에서 끊긴 실행의 진행 중 표시가 남아 서로를 막았다

**보고.**
- 커밋 운용에서 끊긴 실행이 남긴 진행 중 표시가 서로를 막았다.
- verified · reviewed 는 루프가 고르지 않아 남았다.

**원인.** 트리가 깨끗해도 진행 중 표시(`JQ_IN_FLIGHT`)를 그대로 믿었다.

**반영.** (c98e6d9, `release_stale_in_flight` in commands/feature/prepare.sh)
- 커밋 운용의 사전 점검이 통과하면(원장 밖 트리가 깨끗하면) 남은 진행 중 표시를 푼다.
- pending 은 표시만 지운다. verified · reviewed 는 pending 으로 돌려 다시 구현한다.
- 푼 기능은 trace(`preflight` · `released-stale`)와 사전 점검 안내에 남는다.
- 뒤에 커밋 없는 운용에도 넓혔다(214e558, 보고 J18). 기능마다 맡은 범위(없으면 트리 전체)에 기준선 대비 변경이 없을 때만 푼다. 이때 범위도 지우고, 반려 사유 · 시도 수는 남긴다.

**왜 이렇게 고쳤나.**
- 커밋 운용에서 원장 밖 트리가 깨끗하면 이 트리에 진행 중인 변경은 없다. 남은 표시는 끊긴 실행의 흔적이다(prepare.sh 주석).
- 그대로 두면 그런 기능끼리 소유권 확인에서 서로를 막고, verified · reviewed 는 영영 남는다(같은 주석).
- verified · reviewed 를 pending 으로 돌리는 이유: 볼 변경이 없다(같은 주석).
- 버린 방법: 확인하지 못함.

**시험.** `test_commit_mode_preflight_releases_stale_in_flight_marks`. c98e6d9.
