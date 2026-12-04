# 보고 A — 커밋 없는 운용과 품질 기준 (10건)

목차: [README](README.md)

적용 환경은 [README](README.md) 표의 A~D 줄이다(Android 신규 저장소, 커밋 0개, 하네스 파일을 git 에 넣지 않음, 루프를 쓰지 않음).
근거는 커밋 메시지 · 지금 코드 · `tests/run.sh` · `docs/` 다. 찾지 못한 것은 "확인하지 못함" 으로 적었다.
반영 커밋: 566eb4b(A1 · A3 · A4 · A8), 03c9973(A2), 0d4d862(A5 · A6 · A7), 870c9f5(A10). 모두 2026-10-07.

## A1 — 루프를 끄면 기능마다 구현 · 검증을 나누는 구조도 함께 빠졌다

**보고.**
- 기능당 구현 · 검증 서브에이전트 구조가 루프 안에만 있었다.
- 루프는 커밋을 3곳에서 만들었다.
- 커밋을 빼려고 루프를 끄자, 메인이 구현과 자기 검증을 혼자 했다.

**원인.**
- 하네스가 "커밋하고 루프를 돈다" 한 가지 운용만 가정했다. 그래서 루프를 끄면 구현 · 검증 분리, 검증 기록, 기준선, 병렬이 함께 빠졌다(566eb4b 메시지).
- 566eb4b 직전 코드에서 커밋 · 브랜치를 만드는 곳은 셋이다.
  - `feature commit` 의 `git commit` (commands/feature.sh)
  - 보관용 `harness/<id>` 브랜치 커밋 (lib/park.sh)
  - 워크트리 구현자의 `harness/wip-<id>` 커밋 (workflows/feature-loop.js)
- 보고의 "3곳" 이 이 셋을 가리키는지는 확인하지 못함.
- 루프 없이 진행하는 절차는 스킬에 없었다. 566eb4b 가 "2. 루프 실행" 을 2A 로 바꾸고 2B 를 더했다.

**반영.**
- `loop.autoCommit: false` — 하네스가 커밋 · 브랜치 · ref 를 만들지 않는다.
- 기록 정책을 `lib/record.sh` 한곳에 모았다. 통과는 원장 passing + 기준선 갱신, 보관은 `.harness/parked/<id>.patch`, 승인은 `git apply`.
- `commands/feature.sh`(416줄)를 조회 · 준비 · 판정 · 기록 · 사람 개입 파일로 나눴다(commands/feature/).
- 스킬 2B "루프 없이 진행": 루프 없이도 기능마다 구현 · 검증을 서로 다른 서브에이전트가 한다.

**왜 이렇게 고쳤나.**
- 명령 코드가 운용 방식을 모르게 하려고 기록 정책을 한곳에 모았다. 명령은 `record_passing` · `set_aside_changes` · `bring_back_changes` 셋만 부른다(lib/record.sh 머리 주석).
- 구현과 검증을 다른 에이전트가 하는 이유: 같은 에이전트는 자기 구현의 빈틈을 보지 못한다(docs/workflows/review.md · loop.md 의 "버린 흐름").
- 다른 해결책을 견줘 본 기록은 확인하지 못함.

**시험.**
- `test_ledger_mode_records_without_any_commit` — 커밋 · 브랜치를 하나도 만들지 않고 passing
- `test_ledger_mode_blocked_feature_is_set_aside_as_patch` · `test_ledger_mode_risky_feature_waits_and_approve_brings_it_back`
- `test_loop_end_does_not_commit_without_auto_commit` (뒤에 더해진 것)
- 스킬 2B 의 문구를 보는 시험은 없음. 커밋: 566eb4b.

## A2 — init 이 추적 대상 파일을 건드렸다

**보고.** init 이 추적 대상 파일(.gitignore · .claude/settings.json · docs/design)을 건드렸다.

**원인.**
- 03c9973 직전 init 은 세 곳에 썼다(commands/init.sh).
  - `ensure_gitignored` 가 `.gitignore` 에 무시 패턴을 덧붙였다.
  - 플러그인을 `.claude/settings.json` 에서 켰다.
  - 설계 문서 위치 기본값이 `docs/design` 이었다(presets/_defaults.json).
- init 의 안내 문구가 이 셋을 커밋하라고 했다("팀원도 같은 설정을 받는다"). 기본 설치가 팀 공유를 전제로 했다.

**반영.** `init --local` (03c9973)
- 무시 목록은 `.git/info/exclude` 에 쓴다(하네스 전체와 settings.local.json).
- 플러그인은 `.claude/settings.local.json` 에서 켠다. install.sh 는 `claude plugin` 을 `--scope local` 로 설치한다.
- 설계 문서는 `.harness/design/` 에 둔다.
- `--no-commit` 은 project.json 에 `loop.autoCommit: false` 를 쓴다.
- `--local` 은 `--ci` · `--ci-loop` 와 함께 쓸 수 없다. 거부 문구: "--local 은 추적 대상 파일을 만들지 않는다 — --ci · --ci-loop 와 함께 쓸 수 없다".

**왜 이렇게 고쳤나.**
- 현장 조건 "하네스 파일도 git 에 들어가면 안 됨" 을 손으로 맞춰야 했다(03c9973 메시지).
- 기본 설치는 그대로 두고 옵션으로 더했다. 설치 흔적이 남는 곳을 `ignore_list_file` · `plugin_settings_file` 로 모아 두 방식이 같은 설치 단계를 쓴다(03c9973 메시지).
- 버린 방법은 확인하지 못함.

**시험.** `test_init_local_touches_no_tracked_file`(init 뒤 `git status` 가 비어 있다) · `test_init_no_commit_sets_ledger_mode` · `test_init_local_refuses_ci_templates`. 커밋: 03c9973.

## A3 — 독립 검증의 반려를 원장에 남길 상태가 없었다

**보고.** 독립 검증의 반려가 원장에 들어가지 않아 매번 손으로 reject 했다.

**원인.**
- 566eb4b 직전 상태 흐름은 pending → verified(게이트) → passing 이었다. `feature commit` 이 verified 에서 바로 passing 으로 기록했다.
- 독립 검증의 결과를 남기는 상태가 없었다. 반려는 `feature reject ID --reason` 을 따로 불러야 했다(당시 commands/feature.sh 머리 주석).

**반영.** (566eb4b)
- 상태를 verified(게이트) → reviewed(독립 검증) → passing(기록) 으로 나눴다.
- `feature review ID --approve|--reject`. `feature record` 는 reviewed 에서만 기록한다. `commit` 은 `record` 의 별칭이다.
- 그 뒤 B11 에서 검증자는 대조표(`--verdict-json` · `--verdict-file`)를 내고 하네스가 판정하게 됐다. `--approve` · `--reject` 는 사람이 직접 판정할 때 쓴다(commands/feature/gate.sh 주석).

**왜 이렇게 고쳤나.** 566eb4b 메시지는 "독립 검증 결과가 원장에 남는다" 만 적는다. 상태를 하나 더 둔 이유 · 버린 방법은 확인하지 못함.

**시험.** `test_feature_verify_review_record_marks_passing` · `test_review_reject_requires_reason_and_records_failure` · `test_feature_commit_is_an_alias_of_record`. 커밋: 566eb4b.

## A4 — 커밋 0개 저장소에서 diff 와 test-guard 가 비었다

**보고.** 커밋 0개 저장소에서 diff · test-guard 가 비었다.

**원인.** 566eb4b 직전 비교는 모두 HEAD 를 기준으로 했다.
- test-guard: 기준 ref 기본값이 `HEAD` 였다. HEAD 가 없으면 "기준 ref 없음 — 첫 커밋 전" 으로 결과를 내고 exit 0 이었다(commands/test-guard.sh).
- 검증 컨텍스트: `git diff HEAD` 로 diff 를 냈다(commands/review.sh). 커밋이 없으면 비교할 HEAD 가 없다.

**반영.** (566eb4b)
- 기준선: `harness baseline save|show`. 기준선은 git 트리 객체이고 커밋이 아니다.
- 모든 변경 비교를 `lib/changes.sh` 에 모았다. "기준 트리 대 현재 트리" 의 diff 다. 기준 트리는 커밋 운용이면 HEAD, 아니면(또는 커밋이 없으면) 기준선이다.
- 현재 트리는 임시 인덱스에 `git add -A` 로 찍는다. 새 파일 · 삭제 · 스테이징 · untracked 가 한 번에 잡힌다.
- 기준선이 없으면 test-guard 가 "감시하지 못했다" 고 알린다.

**왜 이렇게 고쳤나.**
- 트리와 blob 은 git 객체일 뿐이다. 히스토리에 흔적을 남기지 않고 커밋 0개 저장소에서도 된다(lib/changes.sh 머리 주석).
- 임시 인덱스를 쓰므로 진짜 인덱스와 히스토리를 건드리지 않는다(docs/ARCHITECTURE.md "운용 방식").
- 기준선이 없을 때 조용히 통과하지 않게 했다(시험의 단언 문구).
- 버린 방법은 확인하지 못함.

**시험.** `test_ledger_mode_records_without_any_commit`(커밋을 모두 지운 저장소 — 시험 주석 "보고된 상황") · `test_ledger_mode_review_context_sees_staged_files_without_head` · `test_ledger_mode_test_guard_compares_with_baseline`. 커밋: 566eb4b.

## A5 — 스택 기준이 없는 프리셋에서는 구조 문제가 모두 통과했다

**보고.** generic 프리셋에 코드 기준이 없어 구조 문제가 전부 통과했다. 예: 플래그로 만든 상태 기계, 섞인 동시성, 600줄 파일.

**원인.**
- 0d4d862 직전 `review.criteria` 기본값은 빈 목록이었다. generic 프리셋에는 review 설정이 없었다. 코드 기준은 spring 프리셋(backend.md · backend-code.md)에만 있었다.
- 스택 감지는 빌드 파일 이름만 봤다. 루트에 build.gradle.kts 만 있으면 Android 도 spring 으로 잡혔다(0d4d862 메시지).

**반영.** (0d4d862)
- 공통 코드 기준 `design/criteria/code-common.md` 를 `review.commonCriteria` 로 모든 검증에 넣는다. 0d4d862 에서는 Q1~Q6 이었다.
- Android 기준 `design/criteria/android-code.md`(A1~A6)와 `presets/android.json`.
- 스택 감지가 빌드 파일 내용을 본다. AndroidManifest · Android 플러그인이면 android, Spring Boot 플러그인이 있을 때만 spring.
- Q7(과설계 금지)은 79ad20e(B11)에서, Q8 · Q9 는 5a090f2 에서 더해졌다. 지금은 Q1~Q9 다.

**왜 이렇게 고쳤나.**
- 구조 문제는 스펙 준수만 봐서는 안 보인다. 현장에서 이런 것들이 스펙 검증을 모두 통과했다: 플래그 6~7개로 흉내 낸 상태 기계, Mutex · synchronized · @Volatile · 단일 디스패처가 섞인 동시성, 한 기능의 잠금 3개, 600줄 파일 3개, 화면마다 다른 버튼 차단(code-common.md 머리말).
- 기준마다 규칙 · 이유 · 적용 조건 · 확인 방법을 둔다. 기준 하나하나의 이유는 그 파일에 있다.
- 버린 방법은 확인하지 못함.

**시험.** `test_review_criteria_always_include_common_code_criteria` · `test_android_review_criteria_include_common_and_android` · `test_detect_android_by_manifest` · `test_detect_android_by_gradle_plugin` · `test_detect_spring_only_with_spring_boot_plugin`. 커밋: 0d4d862.

## A6 — 파일 크기 초과가 경고로만 끝났다

**보고.** 크기 초과가 경고로만 끝났다.

**원인.** 0d4d862 직전 파일 크기는 `check` 의 경고 항목이었다(commands/check.sh 머리 주석 "파일 크기 · public 메서드 수 · 하드코딩 값 = 경고"). 게이트를 막는 경로가 없었다.

**반영.** (0d4d862)
- `rules.sizePolicy`. 기본은 `warn`. `block-growth` 면 새로 만들었거나 이번에 커져서 `maxFileLines` 를 넘은 파일이 게이트를 막는다(`lib/size.sh`).
- 검증 컨텍스트에 "게이트 경고" 절: 바뀐 파일의 크기 · 메서드 수 · 하드코딩 · 금지 import, 이번에 한도를 넘은 파일.

**왜 이렇게 고쳤나.**
- 손대지 않은 기존 큰 파일은 막지 않는다. 이번 기능에서 쪼개라고 하지 않기 위해서다(lib/size.sh 머리 주석).
- 기본을 경고로 둔 근거: 이전 파일럿 측정에서 규칙 주입의 효과는 거의 0이었고, 단순 과제에 규칙을 강하게 걸면 과설계가 나왔다(docs/ARCHITECTURE.md "막는 것과 막지 않는 것", docs/research/pilot-evidence.md).
- 경고만 두지 않고 검증 컨텍스트에 넣은 것은 검증자가 Q5(하나의 책임, 크기는 신호)를 판단할 재료라서다(code-common.md Q5 "확인 방법").

**시험.** `test_size_policy_block_growth_blocks_only_grown_files` · `test_size_policy_warn_does_not_block` · `test_review_context_reports_grown_oversized_files`. 커밋: 0d4d862.

## A7 — stub 검사가 언어별 stub 을 놓쳤다

**보고.** stub 패턴이 Kotlin `TODO()` 같은 언어별 stub 을 놓쳤다.

**원인.** 0d4d862 직전 기본 `stubMarkerPattern` 은 주석 마커(`// TODO` 등)와 `Not implemented` 문구뿐이었다. Kotlin 의 `TODO()` 는 주석이 아니라 함수 호출이라 걸리지 않았다.

**반영.** (0d4d862, presets/_defaults.json)
- Kotlin `TODO()` — 식별자 안의 TODO 는 빼도록 앞 글자를 본다.
- Kotlin · Python `NotImplementedError`, Rust `todo!(` · `unimplemented!(`, `not implemented` 문구.
- spring 프리셋에도 `TODO(` · `NotImplementedError` · `not implemented` 를 더했다.
- Java `throw new UnsupportedOperationException` 은 처음 버전(5e7654a)부터 spring 프리셋에만 있었다. 0d4d862 가 더한 것이 아니다.

**왜 이렇게 고쳤나.** stub 은 강한 신호라 차단한다. 약한 마커(임시 · 추후 · 일단)는 설명일 수도 있어 경고만 한다(presets/_defaults.json 의 `_about`). 언어별로 고른 기준 · 버린 방법은 확인하지 못함.

**시험.** `test_check_blocks_language_stubs` — Kotlin `TODO()` · Kotlin · Python `NotImplementedError`, 식별자 안의 TODO 는 통과. Rust · Java 를 보는 단언은 없다. 커밋: 0d4d862.

## A8 — 같은 트리에서 병렬로 구현하자 빌드가 충돌했다

**보고.** 같은 트리 병렬에서 빌드가 충돌해 손으로 조율했다.

**원인.**
- 566eb4b 직전 병렬은 워크트리마다 `harness/wip-<id>` 브랜치에 커밋하는 방식뿐이었다. 커밋 없이 운용하면 쓸 수 없다.
- 빌드 잠금이 없었다. `lib/lock.sh` 는 566eb4b 에서 처음 생겼다.

**반영.** (566eb4b)
- 커밋 없는 병렬: 같은 트리에서 구현하고 `feature claim ID --files` 로 기능마다 범위를 나눈다. 게이트 · 검증 · 기록이 그 범위만 본다.
- `harness lock run -- <명령>`: 빌드 잠금. 게이트의 빌드 · acceptance 도 잠금 안에서 돈다.
- 다음 날 7c4cd6b 가 다른 기능의 범위에 있는 파일의 claim 을 거부(overlap)하게 했다. 같은 트리 병렬 루프는 게이트 전에 바퀴 안 모든 기능의 범위를 먼저 적는다.

**왜 이렇게 고쳤나.**
- 잠금: 같은 트리에서 여러 에이전트가 빌드 · 테스트를 동시에 돌리면 빌드 도구가 충돌한다. `mkdir` 은 원자적이라 잠금으로 쓰고, 잡은 프로세스가 죽었으면 회수한다(lib/lock.sh 머리 주석).
- 커밋 없는 운용에서 워크트리(adopt)를 쓰지 않는다. `feature adopt` 는 이 운용에서 거부된다(commands/feature/record.sh).
- 겹침 거부: 같은 파일에 섞인 두 기능의 변경은 가를 수 없다. 범위를 하나씩 적으면 앞 기능이 기록되며 범위가 풀려 겹침을 놓쳤다(7c4cd6b 메시지).
- 남은 한계: 같은 파일을 고치는 기능은 순차로 돌린다(docs/guide/limits.md).

**시험.** `test_ledger_mode_claimed_scopes_keep_features_apart` · `test_claimed_features_record_in_the_same_tree` · `test_claim_refuses_file_in_another_scope`(7c4cd6b) · `test_lock_runs_command_and_releases` · `test_lock_reclaims_stale_lock` · `test_lock_waits_for_holder` · `test_adopt_is_refused_in_ledger_mode`. 커밋: 566eb4b · 7c4cd6b.

## A9 — 전역 디스패처와 플러그인 훅이 두 번 돌았다

**보고.** 전역 디스패처와 플러그인 훅이 두 번 돌았다.

**원인.** 확인하지 못함 — 디스패처가 이 저장소 밖에 있어 당시 코드가 기록에 없다.

**반영.**
- 저장소 밖(사용자 전역 설정)의 디스패처를 고쳐 `.harness/project.json` 과 settings.local.json 도 보게 했다.
- 870c9f5 메시지: "9번(전역 디스패처 중복)은 이 저장소가 아니라 사용자 홈의 `~/.harness/dispatch.sh` 에서 고쳤다." 이 저장소의 코드는 바뀌지 않았다.

**왜 이렇게 고쳤나.** 확인하지 못함.

**시험.** 없음 — 고친 파일이 저장소 밖이다.

## A10 — 사람 결정을 프롬프트마다 손으로 복사했다

**보고.** 사람 결정이 설계 문서 표에만 있어 프롬프트마다 손으로 복사했다.

**원인.** 870c9f5 직전 `design import` 는 기능의 id · 설명 · acceptance · 설계 문서만 원장에 넣었다. 설계 결정 표의 사람 결정은 옮기지 않았다(870c9f5 의 commands/design.sh 변경).

**반영.** (870c9f5)
- `human_decisions_json`(lib/design.sh): 설계 결정 표에서 상태가 "사람 결정: <답>" 인 행만 `{question, answer}` 로 뽑는다.
- `design import` 가 그것을 `feature add --decisions-json` 으로 기능마다 붙인다.
- 구현 지시문(`feature brief`, 지금은 `prompt implement` · `feature start`)에 자동으로 들어간다.
- 그 뒤: 결정의 이유도 옮긴다(`test_design_import_carries_decision_reasons`). 답이 비었거나 미정 · 보류 · TBD 로 시작하면 아직 답이 아니라고 본다(lib/design.sh, 보고 Q).

**왜 이렇게 고쳤나.** 결정을 기능에 붙여 구현 지시문에 자동으로 넣으면 프롬프트마다 손으로 복사하지 않는다(870c9f5 메시지). 버린 방법은 확인하지 못함.

**시험.** `test_design_import_carries_human_decisions_into_features` · `test_brief_carries_decisions_and_last_failure`. 커밋: 870c9f5.
