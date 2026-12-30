# 게이트 — `feature verify`

[목차](README.md) · 설정 · 이유: [게이트 안내](../guide/gates.md)

## 한 줄 요약

구현이 끝난 기능에 `harness feature verify ID` 를 부르면, 하네스가 그 기능의 변경에 결정론 검사(모델 없이 늘 같은 답을 내는 검사)를 싼 것부터 돌려 처음 실패한 곳에서 멈추고, 모두 통과하면 그때의 변경 지문과 함께 `verified` 로 적는다.

## 그림

**통과 경로** — 누가 무엇을 하고, 어느 단계에서 실패로 갈라지는가.

![게이트 — 개요](img/gate.svg)

**단계마다 하는 일 · 왜 · 코드**

![게이트 — 자세히](img/gate.detail.svg)

**실패 처리** — 검사 하나가 실패했을 때 무엇이 남고 다음 시도에 무엇이 넘어가는가.

![게이트 실패 처리 — 개요](img/gate-failure.svg)

![게이트 실패 처리 — 자세히](img/gate-failure.detail.svg)

그림은 `flows/gate.json` · `flows/gate-failure.json` 에서 그린다(`harness flow render gate`).

## 단계

1. **루프 · 구현자 → `feature verify ID --json`** → 표준 루프는 구현자가 끝난 뒤 루프가, 경량 모드는 구현자가 스스로 부른다. `workflows/feature-loop.js:gateReviewRecord` · `lib/prompts.sh:implement_mode_rules`
2. **하네스 → 상태 · 소유권 확인** → pending · verified 가 아니거나, 범위 없이 기록 전인 다른 기능이 트리에 있으면 고치는 길을 출력하고 멈춘다. `lib/features.sh:require_status` · `lib/record.sh:require_sole_owner`
3. **하네스 → 기준선 맞추기** → 되검사 표시를 지우고, 하네스 밖에서 커밋된 파일 · 통과 기능이 검증한 그대로인 파일을 기준선에 담는다. `lib/drift.sh:absorb_accepted_into_baseline`
4. **하네스 → 범위 · 워크스페이스 정하기** → 범위(claim)가 있으면 그 파일만, 워크스페이스는 선언 ∪ 건드린 곳. `lib/record.sh:scope_of` · `lib/workspaces.sh:feature_workspaces`
5. **하네스 → 크기 · check** → block-growth 정책이면 한도를 넘긴 파일, 그리고 바뀐 파일에 새로 더한 stub · 비밀값 · 금지 패턴을 막는다. 워크플로우 문서를 쓰는 기능이면 이어서 `flow check ID`([흐름](flow-docs.md)). `commands/feature/gate.sh:size_blocks_gate` · `commands/check.sh`
6. **빌드 도구 → 컴파일 · 포맷** → 워크스페이스마다 그 폴더에서, 빌드 잠금 안에서. `commands/feature/gate.sh:run_build_step` · `run_locked_step`
7. **하네스 → 시험 약화 감시** → 케이스 · assertion 합계가 줄거나 skip 이 늘면 막는다. `commands/test-guard.sh`
8. **빌드 도구 → acceptance** → 그 기능의 완료 기준 명령을 저장소 루트에서 한 번. 버그 수정이면 고친 코드를 빼고 한 번 더([bug-fix.md](bug-fix.md)). `commands/feature/gate.sh:run_gates`
9. **빌드 도구 → 전체 테스트 · 실행 확인** → `testCommandWhen` 이 `verify` 인 워크스페이스만 전체 테스트, `runtime.enabled` 인 곳은 앱을 띄워 화면 · 로그를 모은다. `run_gates` · `commands/run.sh`
10. **원장 → verified** → 변경 지문을 남기고, 앞 시도의 대조표를 지우고, 보안 파일을 바꿨으면 보안 대상으로 표시한다. `commands/feature/gate.sh:cmd_verify` · `mark_security_by_risk`

### 실패 처리

1. **게이트 → 실패한 단계 남기기** → 단계 이름이 사유, 출력 끝 40줄이 요약이다. 출력이 없으면 종료 코드를 쓴다. `commands/feature/gate.sh:fail_gate`
2. **원장 · 파일 → 전체 출력 보관** → `.harness/runs/gate/ID.log`, 요약 끝 줄에 경로. `lib/cli.sh:keep_step_log`
3. **게이트 → 시도 · 반복 세기** → 시도 +1, 같은 실패면 반복 +1. 시도 3 · 반복 2 면 막힘. `lib/features.sh:record_failure`
4. **원장 → 실패 적기** → 상태 · 시도 · 반복 · 사유 · 요약 · 지문을 한 번에. `record_failure`
5. **원장 → 막혔으면 변경 보관** → `harness/ID` 브랜치 또는 `.harness/parked/ID.patch`, 트리는 되돌린다. `lib/record.sh:set_aside_if_blocked`
6. **게이트 → trace · 출력** → trace 한 줄, `⛔ verify ID: 단계 실패 → 상태`, 종료 코드 1. `cmd_verify`
7. **루프 → 다음 시도의 지시문** → 대기로 돌아간 기능은 다음 구현자 지시문에 사유와 요약이 실린다. `lib/prompts.sh:feature_brief_block`

## 코드 단위 — 무엇을 왜

### `commands/feature/gate.sh:cmd_verify`

- **받는 것:** 기능 ID, `--json`(루프는 늘 붙인다).
- **하는 일:** 단계 2~4 의 준비 → `run_gates` → 통과면 원장을 verified 로, 실패면 `record_failure` · `set_aside_if_blocked` · trace · 출력.
- **돌려주는 것:** 종료 코드 0(통과) · 1(게이트 실패) · 2(사용법 · 상태 · 소유권) · 3(설정 · 기준선). `--json` 이면 `{"result": "pass"|"fail", "status", "reason", "detail"}` 한 줄.
- **왜 판정을 이 명령 하나에 두나:** 루프 · 스킬 · 사람이 같은 검사를 거친다. 루프 스크립트(`feature-loop.js`)는 결과 JSON 의 `result` 만 읽고, 판정과 상태 전이는 CLI 가 한다(저장소 `CLAUDE.md` "루프").
- **왜 2 · 3 은 실패로 세지 않나:** 상태 · 소유권 · 기준선 문제는 구현이 틀린 것이 아니다. 시도 수를 올리면 구현자가 고칠 수 없는 이유로 기능이 막힌다.

### `lib/record.sh:require_sole_owner`

- **하는 일:** 이 기능에 범위가 없는데 기록 전(in-flight)인 다른 기능이 있으면 멈춘다. 운용 방식에 맞는 푸는 길(`feature claim --files` · `feature park` · `feature reset`)을 함께 출력한다(`sole_owner_remedy`).
- **왜:** 범위가 없는 기능은 작업 트리 전체를 자기 변경으로 본다. 다른 기능의 변경이 같은 트리에 있으면 그것까지 이 기능의 패치에 담긴다 — 위험 파일 승인 대기로 보관할 때 실제로 남의 변경이 함께 담겼다(현장 보고 D).

### `lib/drift.sh:absorb_accepted_into_baseline`

- **하는 일:** 기준선(커밋 없는 운용의 비교 기준) 밖에서 받아들인 변경 — 하네스 밖에서 커밋된 파일, 통과 기능이 검증한 내용 그대로인 파일 — 을 기준선에 담는다. 담지 못하면 설정 오류(3)로 멈춘다.
- **왜:** 기준선은 기능을 기록할 때 그 기능의 경로만 갱신한다. 사람이 따로 커밋한 파일은 기준선에 옛 내용으로 남아, 다음 기능의 게이트가 그 차이를 그 기능의 변경으로 셌다(현장 보고 N · Q). 그러면 크기 · check · 시험 약화가 엉뚱한 파일을 본다.

### `lib/workspaces.sh:feature_workspaces`

- **하는 일:** 워크스페이스 프로젝트(서버 · 웹 · 앱이 한 저장소)에서 이 기능의 설정 목록 = 설계가 선언한 곳 ∪ 이 기능이 건드린 곳. 둘 다 비면 폴더가 있는 워크스페이스 전부.
- **왜 선언 ∪ 건드린 곳:** 선언만 보면 서버 API 를 바꾸고 웹을 건드리지 않은 기능이 웹 컴파일 없이 통과한다. 건드린 곳만 보면 선언했지만 아직 손대지 않은 쪽이 빠진다. 루트 하나만 보면 모노레포는 루트 `build` 가 비어 있어 컴파일 없이 통과한다(함수 머리 주석).

### `commands/feature/gate.sh:run_gates`

- **하는 일:** 크기 → check → 컴파일(워크스페이스마다) → 포맷(워크스페이스마다) → 시험 약화 → acceptance → 재현(버그 수정만) → 전체 테스트(설정한 곳) → 실행 확인(설정한 곳). 처음 실패에서 `fail_gate` 로 멈춘다.
- **왜 이 순서:** 몇 초짜리(크기 · check)를 몇 분짜리(빌드 · 시험) 앞에 둔다. 컴파일이 깨진 코드에 시험을 돌려도 출력만 길어진다. acceptance(이 기능의 완료 기준)가 전체 테스트(남의 기능을 깨뜨렸는가)보다 앞이다 — 자기 일을 못 한 기능에 회귀를 묻는 것은 순서가 거꾸로다.
- **왜 처음 실패에서 멈추나:** 사유가 하나여야 다음 시도가 그것만 고친다. 뒤 단계 출력이 섞이면 무엇이 원인인지 흐려진다.

### `commands/feature/gate.sh:size_blocks_gate`

- **하는 일:** `rules.sizePolicy` 가 `block-growth` 일 때만, 이번 변경으로 `maxFileLines` 를 넘었거나 새로 넘은 파일이 있으면 막는다. 기본 `warn` 은 막지 않고 검증 문맥에 경고로 싣는다.
- **왜 기본이 경고인가:** 원래 큰 파일(레거시)을 고치는 기능까지 막으면 아무것도 못 한다. 그래서 "이번에 커진 것" 만 보고, 막을지는 프로젝트가 고른다(`docs/guide/gates.md`).

### `commands/check.sh` (게이트 안에서)

- **하는 일:** 범위가 있으면 그 파일, 없으면 기준 대비 바뀐 파일에서 stub 표시 · 하드코딩 비밀값 · 금지 패턴을 막고, 약한 표시 · 하드코딩 값은 경고만 한다. 막는 것은 새로 더한 줄뿐이다. 원래 있던 줄은 수만 알린다.
- **왜 새로 더한 줄만:** 파일 전체를 보면 원래 있던 줄 때문에 무엇을 고쳐도 막힌다. 큰 기존 저장소에서 구현 13개가 모두 그렇게 막혔다([T39](../troubleshooting/T39-check-blocks-existing-code.md)). 시험: `test_check_blocks_only_newly_added_lines` · `test_check_lets_moved_lines_pass`.
- **왜 게이트에도 두나:** 편집 훅은 Edit · Write 도구에만 걸린다. 구현자가 `cat > 파일 <<EOF` 처럼 셸로 쓴 파일은 검사를 거치지 않고 기록됐다 — 한 루프에 33번(현장 보고 Z3, [T12](../troubleshooting/T12-check-bypassed-by-shell-writes.md)). 시험: `test_gate_runs_check_on_files_written_any_way` · `test_gate_check_stops_stub_before_commit_hook`.

### `commands/feature/gate.sh:run_build_step` · `run_locked_step`

- **하는 일:** 워크스페이스의 `build.compileCommand` · `formatCheckCommand` 를 그 폴더에서 빌드 잠금(`commands/lock.sh`) 안에서 돌린다. 설정이 비면 건너뛴다. 실패 사유는 `컴파일(web)` 처럼 워크스페이스가 붙는다(`step_label`).
- **왜 잠금:** 병렬 루프에서 같은 트리의 다른 구현자 · 검증자가 같은 빌드 도구(Gradle 데몬 · node_modules)를 동시에 건드리면 서로의 빌드를 깨뜨린다.
- **왜 단계 이름에 워크스페이스:** 반복 판정은 실패 지문으로 한다. 서버 컴파일 실패와 웹 컴파일 실패가 같은 "컴파일" 로 세면, 서로 다른 실패를 같은 실패의 반복으로 보아 너무 일찍 막는다(`docs/guide/configuration.md`). 시험: `test_verify_runs_each_workspace_build_in_its_dir`.

### `commands/test-guard.sh`

- **하는 일:** 기준 트리와 지금 트리의 시험 케이스 · assertion · skip 합계를 워크스페이스 묶음마다 센다. 합계가 줄거나 skip 이 늘면 실패, 파일 하나의 감소는 경고.
- **왜:** 시험을 지우거나 약하게 해서 통과하는 게이트 속이기를 막는다. 파일별 감소를 막지 않는 것은 시험을 다른 파일로 옮기는 정당한 리팩터를 막지 않기 위해서다(명령 머리 주석). 시험: `test_guard_fails_when_assertion_removed` · `test_guard_only_warns_when_assertion_moves_between_files`.

### `commands/feature/gate.sh:fail_gate` · `lib/cli.sh:run_step` · `keep_step_log`

- **하는 일:** `run_step` 은 명령 출력 전체를 임시 파일에 받고 끝 40줄(`loop.failureTailLines`)과 종료 코드를 남긴다. `fail_gate` 는 그 끝 줄을 요약으로 쓰고, 전체 출력을 `.harness/runs/gate/ID.log` 로 옮겨 요약 끝 줄에 경로를 붙인다. 출력이 하나도 없으면 로그를 남기지 않고 "(명령이 아무것도 출력하지 않고 종료 코드 N 로 끝났다)" 를 요약으로 쓴다.
- **왜 전체 출력:** Spring 시험이 실패하면 끝 40줄이 모두 종료 로그라 실패한 시험 이름이 없었다([T9](../troubleshooting/T09-gate-failure-detail-lost.md), 현장 보고 X2). 경로를 맨 끝 줄에 두는 것은 사람이 `tail -3` 으로 줄여 보아도 남게 하려는 것이다.
- **왜 출력이 없을 때 종료 코드:** `grep -q` 로 쓴 acceptance 는 실패해도 아무것도 내지 않는다. 이 문서의 예시를 돌리다 빈 요약 + 빈 로그 경로만 넘어가는 것을 보고 고쳤다 — 다음 구현자에게 적어도 "출력 없이 실패" 라는 사실은 넘긴다.

### `lib/features.sh:record_failure`

- **하는 일:** 시도 +1. 사유 + 요약의 지문이 직전 실패와 같으면 반복 +1, 다르면 1. `attempts >= loop.maxAttempts(3)` 또는 `repeats >= loop.repeatLimit(2)` 면 blocked, 아니면 pending. 원장의 실패 칸 여섯을 한 번에 적는다.
- **왜:** 같은 자리를 18바퀴 26분 돈 실행이 있었다(현장 보고 E4, `docs/research/autonomous-coding.md`). 같은 실패를 같은 방법으로 되풀이하면 끊고, 다른 실패면 나아가는 중이니 반복으로 세지 않는다. 3 · 2 라는 값 자체를 실측으로 정한 기록은 확인하지 못함. 시험: `test_feature_same_failure_twice_blocks` · `test_feature_different_failures_block_at_max_attempts`.

### `lib/record.sh:set_aside_if_blocked`

- **하는 일:** 막힘이면 변경을 `harness/ID` 브랜치(커밋 운용) 또는 `.harness/parked/ID.patch`(커밋 없는 운용)로 보관하고 트리를 되돌린다.
- **왜:** 반쯤 된 변경이 트리에 남으면 다음 기능의 게이트가 그 변경까지 보고 같이 실패한다. 보관본은 `feature reset` · `approve` 로 되살린다. 시험: `test_blocked_feature_changes_are_parked` · `test_ledger_mode_blocked_feature_is_set_aside_as_patch`.

### `lib/record.sh:change_fingerprint` (통과할 때)

- **하는 일:** 범위 안 변경의 패치를 `git hash-object` 로 해시해 `verifiedChange` 에 남긴다.
- **왜:** 검증 · 기록 때 다시 재서 "게이트가 본 변경 = 검토한 변경 = 기록할 변경" 인지 본다. 검증자가 코드를 고치거나 남의 변경이 섞이면 여기서 걸린다([기록 흐름](record.md)).

### `commands/feature/gate.sh:cmd_verify` 의 통과 뒷정리

- **앞 시도의 대조표를 지운다:** 이번 검증자가 대조표를 쓰지 못해도 지난 시도의 판정이 제출되는 일을 막는다(현장 보고 J). 시험: `test_verify_clears_stale_verdict_and_missing_file_is_an_error`.
- **보안 안전망(`mark_security_by_risk`):** 설계가 보안 칸을 빠뜨려도, 바뀐 파일이 `review.securityGlobs` 에 맞으면 보안 대상으로 표시해 검증 대조표에 보안 기준이 들어가게 한다([보안 기준 흐름](security-criteria.md)).

## 갈림길

| 상황 | 어떻게 알아채나 | 다음 |
|---|---|---|
| 상태가 pending · verified 가 아님 | `require_status` | 종료 2, 원장 그대로 |
| 범위 없는 다른 기능이 섞임 | `require_sole_owner` | 종료 2, 푸는 길 출력 |
| 기준선을 맞추지 못함 | `baseline_save` 실패 | 종료 3, 원장 그대로 |
| 검사 하나 실패 | 명령의 종료 코드 | 실패 처리 → pending, 종료 1 |
| 같은 실패 2번 · 시도 3번 | 실패 지문 · 시도 수 | blocked, 변경 보관 |
| 출력 없이 실패 | 로그가 비었음 | 요약에 종료 코드 |

막힌 기능은 사람이 원인을 본 뒤 `harness feature reset ID` 로 되돌린다. 보관본은 그때 다시 쓸 수 있다.

## 실제 예시

빈 저장소(generic 프리셋)에 acceptance 가 `grep -q '안녕하세요' greet.txt` 인 기능을 두고, 틀린 문구로 두 번 돌렸다.

```
$ harness feature verify greet
⛔ verify greet: acceptance 실패 → pending
(명령이 아무것도 출력하지 않고 종료 코드 1 로 끝났다)
$ harness feature show greet --fields status,attempts,repeats,lastFailure,lastFailureDetail
{"status":"pending","attempts":1,"repeats":1,"lastFailure":"acceptance 실패","lastFailureDetail":"(명령이 아무것도 출력하지 않고 종료 코드 1 로 끝났다)"}
$ harness feature verify greet   # 고치지 않고 한 번 더
⛔ verify greet: acceptance 실패 → blocked
(명령이 아무것도 출력하지 않고 종료 코드 1 로 끝났다)
$ harness feature show greet --fields status,attempts,repeats,parked
{"status":"blocked","attempts":2,"repeats":2,"parked":{"kind":"branch","ref":"harness/greet","reason":"blocked"}}
```

trace 에는 실패 → 보관 → 실패(막힘)가 남는다.

```
{"event":"verify","feature":"greet","result":"fail","step":"acceptance","status":"pending","detail":"(명령이 아무것도 출력하지 않고 종료 코드 1 로 끝났다)"}
{"event":"park","feature":"greet","kind":"blocked","ref":"harness/greet"}
{"event":"verify","feature":"greet","result":"fail","step":"acceptance","status":"blocked","detail":"(명령이 아무것도 출력하지 않고 종료 코드 1 로 끝났다)"}
```

출력이 있는 실패(acceptance 가 `bash test.sh`)는 끝 줄과 전체 출력 경로가 남는다.

```
$ harness feature verify sum
⛔ verify sum: acceptance 실패 → pending
case 1: 1+2 → 3 ok
case 2: 2+2 → 5 FAIL (기대 4)
(전체 출력: .harness/runs/gate/sum.log)
$ harness feature verify sum --json
{"id":"sum","result":"fail","status":"blocked","attempts":2,"reason":"acceptance 실패","detail":"case 1: 1+2 → 3 ok\ncase 2: 2+2 → 5 FAIL (기대 4)\n(전체 출력: .harness/runs/gate/sum.log)"}
```

고친 뒤(`greet.txt` 에 "안녕하세요", 막히기 전 첫 실패 다음):

```
$ harness feature verify greet
✅ verify greet: 통과 → verified (다음: 독립 검증)
$ harness feature show greet --fields status,attempts,repeats,verifiedChange
{"status":"verified","attempts":1,"repeats":0,"verifiedChange":"5731d700ab5dc302834fe3651c3c5a98f5cde034"}
```

## 왜 이렇게 흐르나

- **판정은 모델 없이.** 게이트는 명령의 종료 코드만 본다. 모델에게 "통과했나" 를 묻지 않으니 같은 변경이면 늘 같은 답이다. 모델의 판단이 필요한 것(요구를 지켰나 · 회귀가 없나)은 다음 단계 [독립 검증](review.md)이 대조표로 맡는다.
- **준비(2~4)와 검사(5~9)를 나눔.** 준비 단계의 실패는 구현 탓이 아니라 상태 · 소유권 · 기준선 문제다. 시도 수에 세지 않고 멈춰야 구현자가 고칠 수 없는 이유로 기능이 막히지 않는다.
- **싼 검사부터, 처음 실패에서 멈춤.** 몇 초짜리가 몇 분짜리 앞이다. 사유 하나를 분명히 돌려줘야 다음 시도가 그것을 고친다.
- **실패 처리를 원장에.** 다음 구현자는 앞 시도의 대화를 모른다. 사유 · 요약 · 로그 경로를 원장에 남겨 지시문으로 넘긴다.
- 버림: 모든 검사를 끝까지 돌리고 실패를 모아 돌려주기 — 컴파일이 깨진 코드의 시험 출력까지 섞여 사유가 흐려지고 시간이 든다.
- 버림: 실패할 때마다 바로 막기 — 다른 실패로 나아가는 중인 기능까지 멈춘다. 같은 실패의 반복만 막는다.
