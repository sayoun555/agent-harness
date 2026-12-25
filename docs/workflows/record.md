# 기록 — 커밋 · 기준선 · 승인

[목차](README.md) · 운용 방식: [원장 안내](../guide/ledger.md) · 앞 단계: [게이트](gate.md) · [독립 검증](review.md)

## 한 줄 요약

독립 검증을 통과한(reviewed) 기능에 `harness feature record ID` 를 부르면, 하네스가 검토 때 본 변경과 지금 트리가 같은지 다시 재고, 위험 파일이 없으면 원장에 `passing` 과 검증 파일 해시를 쓴 뒤 커밋(커밋 운용) 또는 기준선 갱신(커밋 없는 운용)으로 남기며, 위험 파일이면 변경을 보관한 채 사람 승인(`feature approve`)을 기다린다.

## 그림

**기록** — 누가 무엇을 하고, 어느 단계에서 멈춤 · 승인 · 실패로 갈라지는가.

![기록 — 개요](img/record.svg)

![기록 — 자세히: 단계마다 하는 일 · 왜 · 코드](img/record.detail.svg)

**위험 파일 승인** — 보관에서 `feature approve` 까지.

![위험 파일 승인 — 개요](img/record-approve.svg)

![위험 파일 승인 — 자세히](img/record-approve.detail.svg)

**기록 뒤** — 검증한 파일이 나중에 바뀌면 다시 열고 다시 기록한다.

![기록 뒤 — 개요](img/record-drift.svg)

![기록 뒤 — 자세히](img/record-drift.detail.svg)

그림은 `flows/record.json` · `flows/record-approve.json` · `flows/record-drift.json` 에서 그린다(`harness flow render record`).

## 단계

1. **루프 · 사람 → `feature record ID --json`** → 표준은 검증 승인 뒤, 경량 · 단독 모드는 구현 뒤(커밋 없는 운용이면 `--files`). `workflows/feature-loop.js:gateReviewRecord` · `runLight` · 단독은 구현자가 직접([solo-mode.md](solo-mode.md))
2. **하네스 → 상태 확인 · 경량 분기** → 표준은 reviewed 만. 경량 · 단독(`lib/features.sh:deferred_review_mode`)은 pending · verified 를 받아 필요하면 claim · verify 를 먼저 한다. `commands/feature/record.sh:cmd_record` · `lib/features.sh:require_status`
3. **하네스 → 소유권 확인** → 범위 없이 다른 기록 전 기능과 섞였으면 종료 2. `lib/record.sh:require_sole_owner`
4. **하네스 → 변경 지문 대조** → 검토 때 지문과 다르거나, 앞 단계는 변경을 봤는데 지금 비었으면 pending 으로. 앞 단계도 비었으면 기존 코드로 충족된 것으로 기록. `lib/record.sh:unrecordable_reason` · `already_satisfied` · `reopen_feature`
5. **하네스 → 위험 파일 판정** → `approval.riskGlobs` 에 걸리면 승인 흐름으로. `lib/risk.sh:risky_changed_files`
6. **원장 → passing · 검증 파일 해시** → 커밋 전에 쓴다. `lib/record.sh:record_passing` · `lib/drift.sh:remember_verified_files`
7. **git · 기준선 → 커밋 또는 기준선 갱신** → 실패하면 원장을 되돌리고 blocked · 보관. `lib/record.sh:commit_passing` · `lib/changes.sh:baseline_save`
8. **원장 → (경량) 검토 전 표시** → `unreviewed` · `recordedChange`. `commands/feature/record.sh:cmd_record`
9. **하네스 → trace · 출력** → `✅ record ID → passing (ref)`, 기존 코드로 충족이면 ref 끝에 `변경 없음(기존 코드로 충족)`. `lib/trace.sh:trace_add` · `lib/cli.sh:emit`

### 기록 — 위험 파일 승인

1. **하네스 → 승인 대기 표시** → `awaiting-approval` · `riskyFiles`, 종료 0. `cmd_record`
2. **보관소 → 변경 보관 · 트리 되돌리기** → `harness/ID` 브랜치 또는 `.harness/parked/ID.patch`. `lib/record.sh:set_aside_changes`
3. **사람 → 보관본 보고 정하기** → 승인이면 `feature approve ID`, 아니면 `feature reset ID`. (사람)
4. **하네스 → 승인 준비 확인** → 상태 · 범위(패치 경로) · 소유권 · 깨끗한 트리. `commands/feature/record.sh:cmd_approve`
5. **보관소 → 보관본 되가져오기** → cherry-pick --no-commit 또는 git apply. `lib/record.sh:bring_back_changes`
6. **게이트 → 다시 돌리기** → 실패하면 되가져온 것만 빼고 승인 대기 유지. `commands/feature/gate.sh:run_gates` · `undo_bring_back`
7. **원장 · git → 기록(사람 승인)** → `record_passing`, 커밋 본문에 `(사람 승인)`. `lib/record.sh:record_passing`
8. **보관소 → 보관본 지우기** → 기록 전에 `parked: null`(승인 커밋에 함께 담김), 기록 뒤 브랜치 · 패치 삭제, 풀린 기능 알림. `commands/feature/record.sh:cmd_approve` · `lib/record.sh:delete_parked_store`
9. **하네스 → trace · 출력** → `✅ approve ID → passing (ref)`. `cmd_approve`

### 기록 뒤 — 검증 후 변경과 다시 기록

1. **사람 · 다른 세션 → 통과 기능의 파일을 고침** → 편집 뒤 훅이 알리기만 한다. (사람)
2. **하네스 → 검증 후 변경 찾기** → `verifiedFiles` 해시 ≠ 지금 내용. `lib/drift.sh:drifted_features`
3. **하네스 → 공용 문서면 묻기** → 통과 기능 둘 이상이 가진 문서면 다시 열지 않고 멈춘다. `commands/feature/prepare.sh:reopen_drifted_for_loop`
4. **원장 → 다시 열기** → pending · `recheck: drift`. `lib/drift.sh:reopen_drifted_features`
5. **하네스 → audit** → 남은 통과 기능의 acceptance · 전체 테스트를 다시. `commands/feature/gate.sh:cmd_audit`
6. **루프 → 구현 없이 게이트 · 검증** → recheck 면 구현자를 띄우지 않는다. `workflows/feature-loop.js:recheckOnly`
7. **하네스 → 빈 변경도 기록** → 한 번 기록된 기능은 변경이 비어도 받는다. `lib/record.sh:was_recorded`
8. **원장 · git → 해시 맞추기 · 커밋** → 원장만 바뀐 커밋. `lib/drift.sh:remember_verified_files`

## 코드 단위 — 무엇을 왜

### `commands/feature/record.sh:cmd_record`

- **받는 것:** 기능 ID, `--json`, (경량 · 커밋 없는 운용) `--files 경로,경로`.
- **하는 일:** 단계 2~9 를 차례로 부른다. 위험 파일이면 `set_aside_changes "$id" awaiting-approval`, 기록 실패면 `set_aside_changes "$id" commit-failed`.
- **돌려주는 것:** 종료 0(passing · awaiting-approval) · 1(다시 열림 · 기록 실패 · 경량에서 게이트 실패) · 2(상태 · 소유권). `--json` 이면 `{id, result, status, attempts, reason, detail}`.
- **왜 reviewed 에서만:** 예전에는 verified 에서 바로 기록해 독립 검증 결과가 원장에 남지 않았다(현장 보고 A3). 시험: `test_standard_mode_still_records_only_after_review` · `test_feature_verify_review_record_marks_passing`.
- **왜 경량 분기가 여기 있나:** 경량 모드는 검증 전에 기록하므로 기록 명령이 게이트까지 책임진다 — 구현자가 verify 를 돌리지 않았으면 여기서 돌린다(파일 머리 주석). 시험: `test_light_mode_records_gated_feature_and_batch_review_settles_it` · `test_light_mode_ledger_records_with_files_and_prompt_rules`.

### `lib/record.sh:require_sole_owner`

- **하는 일:** 범위가 없는데 기록 전인 다른 기능이 있으면 종료 2. 푸는 길은 운용 방식과 상태로 고른다(`sole_owner_remedy`) — 승인 대기면 "막고 있는 기능을 기록하거나 park", 커밋 운용이면 reset, 커밋 없는 운용이면 claim · reset.
- **왜:** 범위 없는 기능 A 의 위험 판정이 B 의 변경까지 A 의 패치로 보관했다(현장 보고 D1). 자세한 것은 [게이트](gate.md)의 같은 절.

### `lib/record.sh:unrecordable_reason` · `change_fingerprint` · `changed_since` · `was_recorded` · `already_satisfied`

- **받는 것:** 기능 ID, 견줄 지문 필드(기본 `reviewedChange`, 경량은 `verifiedChange`).
- **하는 일:** `change_fingerprint` 는 범위 안 기준 대비 패치(`patch_against_base`)를 `git hash-object --stdin` 으로 잰다. 변경이 없으면 빈 blob 해시(`e69de29…`)다. 지문이 빈 해시인데 한 번도 기록되지 않은 기능(`verifiedFiles` 없음)이고 앞 단계 지문은 비어 있지 않으면 "기록할 변경이 없다", 남긴 지문과 다르면 "검토 후 변경됨" 을 낸다. 앞 단계 지문도 빈 해시면(`already_satisfied`) 이유 없이 통과시키고, `cmd_record` 가 기록에 "변경 없음" 표시를 단다.
- **돌려주는 것:** 기록하면 안 되는 이유 한 줄(없으면 빈 출력).
- **왜:** 남의 보관에 휩쓸려 빈 트리가 된 기능이 passing 이 됐다(현장 보고 D2). 다시 열린 기능의 빈 변경은 정상이라 `was_recorded` 로 가른다(현장 보고 E7). 시험: `test_record_refuses_when_changed_after_review` · `test_record_refuses_when_reviewed_change_is_gone` · `test_light_mode_refuses_change_gone_after_gate` · `test_reopened_feature_records_reverification_without_new_change`.
- **왜 `already_satisfied`:** 시작 코드가 이미 채운 기능(Web-Bench grid 의 init)을 "기록할 변경이 없다" 로 거부하자, 같은 기능이 두 번 다시 열리고 루프가 stuck 으로 멈췄다. 뒤 기능 20개가 그것을 기다리다 시작도 못 해 0/20 이었다(T23). 게이트 · 검토가 모두 빈 변경을 보고 통과시켰다는 것이 "휩쓸림" 과 가르는 증거다 — 휩쓸렸으면 앞 단계 지문이 비어 있지 않다. 시험: `test_already_satisfied_feature_records_without_change` · `test_already_satisfied_feature_records_in_commit_mode` · `test_light_mode_records_already_satisfied_feature`.
- **한계:** 변경 없이 기록한 기능은 `verifiedFiles` 가 없다 — 어느 파일이 요구를 채우는지 하네스가 모른다. 그래서 drift 가 그 기능을 다시 열지 않는다. 회귀는 audit 의 acceptance 재실행이 잡는다.

### `lib/record.sh:reopen_feature`

- **하는 일:** status pending, `lastFailure` 에 이유, trace `reopened`, `↩️ record ID: 이유 → pending`. 종료 1.
- **왜 시도로 세지 않나:** `record_failure` 를 부르지 않는다 — 구현이 틀린 것이 아니라 트리가 바뀐 것이다. 예시에서 `attempts` 가 0 그대로다. 이렇게 고른 이유를 적은 기록은 확인하지 못함.

### `lib/risk.sh:risky_changed_files` · `changed_files_matching`

- **하는 일:** 범위 안 바뀐 파일(`changed_files`)을 `approval.riskGlobs` 와 맞춘다. 워크스페이스 프로젝트면 파일마다 그 워크스페이스 설정으로 바꿔 글롭을 읽고, 워크스페이스 기준 경로 → 저장소 기준 경로 순서로 맞춘다. `!` 글롭은 어디 있든 이기는 빼는 글롭이다(`path_matches_any`).
- **왜:** 되돌리기 어려운 결정은 사람에게(설계 기준 C2). `!` 는 `.env.local.example` 같은 견본까지 승인 대상이 되던 것 때문이다(현장 보고 M, `test_exclusion_globs_keep_example_env_files_out_of_risk`). 보안 기준용 `review.securityGlobs` 와 따로 둔 까닭: 이쪽에는 마이그레이션처럼 보안과 무관한 것이 섞인다(`lib/risk.sh` 주석).

### `lib/record.sh:record_passing`

- **받는 것:** 기능 ID, 커밋 본문 꼬리(승인이면 ` (사람 승인)`), 실패 때 돌릴 상태(record 는 blocked, approve 는 awaiting-approval).
- **하는 일:** 범위를 먼저 읽고(기준선을 이 기능의 경로만 갱신하려고), 바꾼 파일 + 앞서 검증한 파일을 모은다. 원장 사본을 떠 두고 passing · `passedAt` · `scope: null` · `implementedUnder: null` 을 쓰고 `remember_verified_files` 를 부른다. 그다음 커밋 또는 기준선. 실패하면 원장을 사본으로 통째로 되돌리고 실패 상태를 쓴다.
- **돌려주는 것:** 0 이면 `RECORD_REF`(커밋 해시 또는 "기준선 갱신"), 1 이면 `RECORD_FAILURE` · `RECORD_ERROR`.
- **왜 커밋 전에 원장:** 해시를 커밋 뒤에 쓰자 기록 뒤 원장이 더러웠다(found-by-harness 5). 통째로 되돌리는 것은 다른 통과 기능의 해시 갱신(absorb)까지 되돌려야 해서다(같은 항목). 시험: `test_drift_reopens_in_commit_mode_audit`.
- **왜 범위를 지우나:** 기록하면 그 파일은 기준에 들어가 다른 기능이 맡을 수 있다(`test_ledger_mode_claimed_scopes_keep_features_apart` "기록하면 범위를 지운다").

### `lib/record.sh:commit_passing`

- **하는 일:** `git add -A` 뒤 `feat(ID): 설명` + 본문 `harness: acceptance 통과 — 명령`. 실패하면 출력 끝 20줄을 `RECORD_ERROR` 로, 스테이징을 푼다(`git reset -q`).
- **왜 트리 전체:** 커밋 운용은 깨끗한 트리에서 한 기능씩 한다. claim 을 받아도 커밋이 트리 전체를 담아 범위를 지킬 수 없어 claim 을 거부한다(원장 퍼즈 2, `test_claim_is_refused_in_commit_mode`).
- **왜 훅 실패를 blocked 로:** 프로젝트 pre-commit 이 막으면 사람이 봐야 한다(`test_feature_commit_rolls_back_when_git_hook_blocks` "커밋 실패는 사람이 볼 수 있게 막힘으로").

### `lib/changes.sh:baseline_save` · `stageable_paths` · `tree_mismatches`

- **하는 일:** 기준선 트리를 임시 인덱스에 읽고, 범위 가운데 git 이 담을 수 있는 경로(기준에 있거나, 지금 있고 무시 목록이 아님)만 `git add` 한 뒤 `write-tree`. 새 트리에 파일마다 지금 내용이 들어갔는지 해시로 확인한다.
- **돌려주는 것:** 실패하면 1 과 `BASELINE_ERROR`("기준선에 지금 내용이 들어가지 않았다: 경로").
- **왜:** 담을 수 없는 경로가 하나 섞이면 git 이 아무것도 담지 않는데 `write-tree` 는 옛 트리를 내서 갱신 시각만 바뀌었다(현장 보고 Q1). 시험: `test_record_puts_scope_into_baseline_even_with_vanished_paths`. "기준선 갱신 실패" 로 끝나는 길 자체를 보는 시험은 없다(Q1).

### `lib/drift.sh:remember_verified_files`

- **하는 일:** `rules.driftIgnore` 를 뺀 경로의 내용 해시(지운 파일은 `(삭제)`)를 이 기능의 `verifiedFiles` 로 쓰고, 같은 경로를 가진 다른 passing 기능의 해시를 새 값으로 맞춘다.
- **왜:** drift 의 기준이다. 맞추지 않으면 정당한 후속 변경으로 앞 기능이 다시 열린다(`test_drift_ignores_changes_verified_by_a_later_feature`). 공용 기록 문서는 남기지 않는다 — 한 줄에 통과 기능이 줄줄이 다시 열렸다(현장 보고 H12, `test_drift_skips_shared_record_files`).

### `lib/record.sh:set_aside_changes` (`park_changes` · `park_as_patch`)

- **하는 일:** 커밋 운용: 원장을 뺀 변경으로 `git write-tree` → `commit-tree -p HEAD` → `harness/ID` 브랜치(브랜치 전환 없음) → 트리를 HEAD 로. 커밋 없는 운용: 받아들인 내용을 기준선에 먼저 담고(`absorb_accepted_into_baseline`) 범위 안 패치를 `.harness/parked/ID.patch` 로, 그 경로를 기준선으로 되돌린다. 보관이 끝난 **뒤에** 진행 중 표시 · 범위를 풀고 `parked {kind, ref, reason}` 을 적는다.
- **왜:** 승인 대기 결제 코드가 다음 기능 커밋에 섞인다(`test_risky_change_is_parked_and_not_leaked_into_next_commit`). 표시를 먼저 풀면 보관 실패 때 트리에 남은 변경의 주인을 잃는다(T4). 범위를 쥔 채 두면 그 파일을 고칠 다른 기능의 claim 이 막혔다(원장 퍼즈 3, `test_parked_feature_releases_its_scope`). 커밋된 파일을 옛 기준선으로 되돌릴 뻔해 먼저 기준선을 맞춘다(현장 보고 N1).

### `lib/park.sh:restore_clean_tree_keeping_ledger`

- **하는 일:** 원장을 임시 파일로 백업하고 `git reset --hard HEAD` · `git clean -fdq` 뒤 원장을 되쓴다. 백업이 안 되면 되돌리지 않고 종료 3.
- **왜:** 임시 파일을 못 만들자 막힘 기록이 HEAD 의 옛 원장으로 덮였다(T4, `test_park_does_not_reset_without_ledger_backup`).

### `commands/feature/record.sh:cmd_approve`

- **하는 일:** 승인 흐름 4~9. 패치 보관이면 패치 경로를 범위로(`scope_from_parked_patch`) 잡은 뒤 소유권을 보고, 커밋 운용이면 원장 밖 변경이 없어야 한다. 되가져오기 → `run_gates` → `record_passing … " (사람 승인)" awaiting-approval` → `drop_parked`.
- **왜 게이트를 다시:** 충돌을 푼 코드가 게이트 없이 커밋됐다(현장 보고 H9). 시험: `test_approve_runs_gates_before_committing` · `test_approve_gate_failure_restores_tree_without_commits`.
- **왜 지문을 다시 재지 않나:** 승인은 그 뒤 쌓인 커밋 위에 다시 적용한 것이라 지문이 늘 달라진다 — 검증자 재검증은 버렸다(H9).
- **왜 깨끗한 트리:** 승인 커밋에 남의 변경이 섞이지 않게(코드 주석, `test_approve_refuses_dirty_tree`). 커밋 없는 운용은 범위로 가르므로 보지 않는다.

### `lib/record.sh:bring_back_changes` · `undo_bring_back` · `drop_parked`

- **하는 일:** 브랜치는 `git cherry-pick --no-commit`(충돌하면 abort · 트리 되돌림), 패치는 `git apply --binary` 후 `--numstat` 경로를 범위로. 패치가 그대로 들지 않는데 걸린 것이 공용 기록(`rules.driftIgnore`)뿐이면 `apply_merging_shared_records` 가 양쪽 줄을 모두 남겨 합친다(`git merge-file --union`, 현장 보고 AA4). 되돌릴 때 브랜치는 트리 전체, 패치는 `git apply -R` 로 그 패치만. 기록 뒤 보관본을 지운다.
- **왜 패치만 되돌리나:** 커밋 없는 운용에서 HEAD 로 돌리면 기준선에만 있는 통과 코드까지 지울 뻔했다(현장 보고 Q1).

### `lib/drift.sh:drifted_features` · `reopen_drifted_features`

- **하는 일:** passing 기능마다 `verifiedFiles` 를 지금 해시와 견준다(진행 중 기능이 맡은 파일 · `driftIgnore` 는 빼고, 범위 없는 진행 중 기능이 있으면 전체를 미룬다). 다시 열 때 pending · `recheck: drift` · `implementedUnder: null`, 커밋 없는 운용이면 바뀐 파일을 범위로.
- **왜:** 기록 전 변경이 통과 기능을 다시 열고 서로 막았다(현장 보고 E1, `test_drift_waits_for_in_flight_feature`). 주석 한 줄에 구현부터 다시 돌았다(현장 보고 J11, `test_drift_reopened_feature_is_rechecked_from_the_gate`).

### `commands/feature/gate.sh:cmd_audit`

- **하는 일:** drift 로 다시 열고 → 남은 passing 의 acceptance 를 잠금 안에서 → 실패면 pending · "audit 회귀" · 로그 → `audit_full_tests`. 셋 중 하나라도 있으면 종료 1.
- **왜:** acceptance 는 자기 기능만 본다(`audit_full_tests` 주석). 다시 열고도 "회귀 없음" 으로 성공하던 것을 고쳤다(found-by-harness 6). 시험: `test_feature_audit_detects_regression` · `test_full_tests_run_at_audit_by_default`.

## 갈림길

| 상황 | 어떻게 알아채나 | 다음 |
|---|---|---|
| reviewed 가 아님(표준) | `require_status` | 종료 2, 그대로 |
| 범위 없이 다른 기능과 섞임 | `require_sole_owner` | 종료 2, 푸는 길 출력 |
| 검토 뒤 트리가 바뀜 | 지문 비교 | pending(시도 그대로), 종료 1 |
| 처음 기록인데 변경이 빔 · 앞 단계는 변경을 봄 | 빈 blob 해시 · 앞 단계 지문 | pending, 종료 1 |
| 처음 기록 · 앞 단계도 빈 변경 | 두 지문 모두 빈 해시 | 기존 코드로 충족 — 기록(passing) |
| 위험 파일 | `riskGlobs` | 보관 · 승인 대기, 종료 0 |
| git 훅이 커밋을 막음 | 커밋 실패 | 원장 되돌림 → blocked · 보관, 종료 1 |
| 기준선에 담지 못함 | `tree_mismatches` | blocked · 보관, 종료 1 |
| 승인 때 원장 밖 변경(커밋 운용) | `has_changes_outside_ledger` | 종료 2 |
| 승인 때 보관본이 안 맞음 | cherry-pick · apply 실패 | 종료 1, 보관본 그대로 |
| 승인 게이트 · 기록 실패 | `run_gates` · `record_passing` | 승인 대기 유지, 종료 1 |
| 기록 뒤 손으로 고침 | `verifiedFiles` 해시 | 다시 열림(recheck) |
| 공용 문서가 바뀜 | 통과 기능 둘 이상 | 사전 점검이 멈춰 묻는다 |

막힌 기능은 원인을 본 뒤 `harness feature reset ID`. 보관본은 그때도 참고로 남는다.

## 실제 예시

빈 저장소(generic 프리셋, 커밋 운용)에 `approval.riskGlobs: ["src/pay*"]` 를 두고 돌렸다.

```
$ harness feature verify sub
✅ verify sub: 통과 → verified (다음: 독립 검증)
$ harness feature record sub   # 검토 전
harness: 기능 sub 의 상태가 'verified' 이다. 이 명령은 [reviewed] 상태에서만 가능하다.
$ harness feature review sub --approve --reason "빼기만 더했다"
✅ review sub: 승인 → reviewed (다음: record)
$ harness feature record sub
✅ record sub → passing (c33a133)
$ git log -1 --format=%B
feat(sub): 빼기 함수

harness: acceptance 통과 — grep -q "const sub" src/math.js
```

위험 파일 → 승인 대기 → 승인. 보관 뒤 트리에는 `src/payment.js` 가 없다.

```
$ harness feature record pay
🔐 record pay: 위험 파일 변경 → 승인 대기 (harness feature approve pay)
src/payment.js
$ harness feature show pay --fields status,riskyFiles,parked,scope
{"status":"awaiting-approval","riskyFiles":["src/payment.js"],"parked":{"kind":"branch","ref":"harness/pay","reason":"awaiting-approval"},"scope":null}
$ git log -1 --format=%s harness/pay
wip(pay): awaiting-approval — 결제
$ harness feature approve pay   # src/other.js 를 만들어 둔 채
harness: 작업 트리가 깨끗하지 않다 — 승인 전에 커밋하거나 stash 한다
$ harness feature approve pay
✅ approve pay → passing (ae883e4)
$ git status --porcelain
 M .harness/features.json
```

마지막 줄(0.3.21 에서 돌린 출력): 승인 커밋 안의 원장은 `parked` 가 아직 `harness/pay` 를 가리키고, `drop_parked` 가 커밋 뒤에 `parked: null` 을 써서 원장만 바뀐 채 남았다. 0.3.22 에서 고쳤다 — 기록 전에 `parked` 를 비워 승인 커밋에 담는다(`test_approve_commits_ledger_without_parked_mark`).

검토 뒤 파일을 고치면 다시 열린다(`attempts` 0 그대로).

```
$ harness feature record mul   # 검토 뒤 손으로 고친 다음
↩️ record mul: 검토 후 변경됨 — 검토 때 본 변경과 지금 트리가 다르다 → pending
$ harness feature show mul --fields status,lastFailure,attempts
{"status":"pending","lastFailure":"검토 후 변경됨 — 검토 때 본 변경과 지금 트리가 다르다","attempts":0}
```

시작 코드가 이미 채운 기능(비교 실험 r013 의 작업 폴더 사본, grid 의 init). 고정판(bench-prereg-1)과 고친 판으로 같은 세 명령을 돌렸다(T23).

```
$ harness feature record init   # 고정판
↩️ record init: 기록할 변경이 없다 — 변경이 다른 기능에 보관됐거나 되돌려졌다 → pending
$ harness feature record init   # 고친 판
✅ record init → passing (cd8c5d6 · 변경 없음(기존 코드로 충족))
```

승인 때 컴파일(`build.compileCommand`)이 실패하면:

```
$ harness feature approve refund
harness: 승인 전 게이트 실패(컴파일) — 커밋하지 않았다. awaiting-approval 유지, 변경은 harness/refund 에 그대로 있다
컴파일 오류: pay-refund.js 의 타입이 맞지 않는다
(전체 출력: .harness/runs/gate/refund.log)
```

커밋 없는 운용(`loop.autoCommit: false`, 커밋 0개):

```
$ harness baseline save
📸 기준선 저장: 기준선(2026-12-08T10:48:17Z) — 트리 9ebc0bf4015b
$ harness feature record sub
✅ record sub → passing (기준선 갱신)
$ harness feature record pay
🔐 record pay: 위험 파일 변경 → 승인 대기 (harness feature approve pay)
src/payment.js
$ harness feature show pay --fields status,parked
{"status":"awaiting-approval","parked":{"kind":"patch","ref":".harness/parked/pay.patch","reason":"awaiting-approval"}}
$ harness feature approve pay
✅ approve pay → passing (기준선 갱신)
```

기록 뒤 사람이 `src/math.js` 에 주석을 달아 커밋하면(커밋 운용):

```
$ harness feature drift
⚠️ drift: 검증을 통과한 뒤 바뀐 기능 (어떤 검증도 거치지 않은 변경)
   - sub: src/math.js
   - mul: src/math.js
$ harness feature audit
⛔ audit: 검증 후 변경 → pending 으로 되돌림: sub mul
$ harness feature show sub --fields status,recheck,lastFailure,implementedUnder
{"status":"pending","recheck":"drift","lastFailure":"검증 후 변경됨: src/math.js","implementedUnder":null}
$ harness feature record sub   # verify · review 뒤 — 새 변경 없음
✅ record sub → passing (c147e2e)
$ git show --stat --format= HEAD
 .harness/features.json | 17 +++++++++--------
```

## 왜 이렇게 흐르나

- **판정 단계와 기록 단계를 나눔.** 게이트(결정론) → 독립 검증(모델) → 기록(결정론)이다. 기록은 판정을 다시 하지 않고, 앞 단계가 본 것을 그대로 남기는지만 지문으로 확인한다(현장 보고 D2).
- **위험 판정은 지문 확인 뒤, 기록 앞.** 같은 변경임을 확인한 뒤에야 위험 판정 · 보관이 이 기능의 것만 다룬다(현장 보고 D1).
- **원장을 먼저, 커밋 · 기준선은 다음.** 통과 표시와 해시가 커밋에 같이 담기고, 실패하면 원장 사본으로 통째로 되돌린다(found-by-harness 5).
- **명령은 운용 방식을 모름.** `cmd_record` · `cmd_approve` 는 `record_passing` · `set_aside_changes` · `bring_back_changes` 만 부르고, 커밋 · 기준선 · 브랜치 · 패치는 `lib/record.sh` 가 고른다(현장 보고 A1).
- **승인은 기록 흐름을 다시 탄다.** 되가져온 뒤 게이트 → `record_passing`. 보관 뒤 쌓인 변경 위의 새 조합이기 때문이다(현장 보고 H9).
- 버림: 승인 때 검증자를 다시 부르기 — 지문이 늘 달라져 모든 승인이 재검증에 걸린다(H9).
- 버림: 승인 대기 변경을 트리에 둔 채 다음 기능으로 — 다음 커밋에 승인 없이 섞인다(`docs/research/README.md` "통과 못 한 변경은 브랜치에 보관").
- 버림: 승인 충돌에 `git apply --3way` — 생성 파일에 충돌 표시를 남긴다(현장 보고 Q3).
- 버림: 범위 없는 기능이 통과 기능의 파일을 치우려 하면 묻기 — 기준선 확인 · 안전망 뒤에는 드문 경우다(현장 보고 Q1).
- 버림: 공용 문서만 바뀌면 자동으로 다시 기록 — 그런 파일은 `driftIgnore` 로 처음부터 다시 열지 않는다(현장 보고 H14).
