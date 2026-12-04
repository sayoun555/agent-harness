# 보고 J — 모노레포 첫 루프 (18건 중 J10~J18)

목차: [README](README.md) · 앞 절반(J1~J9)과 현장 설명: [J-monorepo-first-loop.md](J-monorepo-first-loop.md)

J10~J16 은 현장이 두 번째로 보낸 것이다. J17 · J18 은 하네스 세션이 현장 원장을 읽어 찾았다.
항목마다 보고 · 확인 · 원인 · 반영 · 왜 · 시험 순서로 적는다. 근거를 찾지 못한 것은 "확인하지 못함" 으로 적었다.

## J10 — 루프의 판정 제출이 안전 분류기에 막혀 기능이 verified 에 남았다

**보고.**
- 루프의 판정 제출(`feature review … --verdict-json '<수 KB>'`)이 실행기에서 안전 분류기에 막혔다.
- 기능은 verified 에 남았는데, 루프는 다음 기능으로 넘어갔다.
- 사람이 띄운 검증자(파일로 저장 → `--verdict-file`)로는 같은 기능이 기록됐다.

**확인.**
- 맞음 — 사람과 루프의 제출 경로가 갈려 있었다.
- 루프는 pending 만 고르므로, verified 에 남은 기능은 다시 고르지 않는다.
- 찾다 보니 하나 더: `.harness/verdicts/` 는 gitignore 가 아니다. 깨끗한 트리 검사도 원장만 빼고 본다.
- 그래서 사람이 제출한 뒤 남은 대조표 파일이 커밋 운용의 다음 루프를 막을 수 있었다.

**원인.**
- 고치기 전 `workflows/feature-loop.js` 는 검증자가 결과로 돌려준 대조표 JSON 전체를 `--verdict-json` 인자에 실어 실행기 명령 한 줄로 냈다(579edb9 의 diff).
- 수 KB 의 대조표를 명령 한 줄에 실으면 안전 분류기에 막힐 수 있었다(`lib/verdict.sh` 주석).
- 제출이 적히지 않아도 루프는 멈추지 않았다. 다음 바퀴는 pending 만 고르므로 그 기능으로 돌아오지 않았다(확인 칸).
- 파일로 제출해도 `feature review` 는 대조표 파일을 지우지 않았다(579edb9 에서 지우기를 더했다).

**반영.** 579edb9
- 루프의 검증자도 대조표를 `.harness/verdicts/<id>.json` 에 저장한다(`review_submit_rule`, lib/prompts.sh).
- 검증자의 결과는 저장 여부(`verdictWritten`)와 한 줄 요약뿐이다.
- 루프는 `feature review <id> --verdict-file .harness/verdicts/<id>.json` 으로 짧게 제출한다.
- 저장하지 못했으면 빈 대조표를 낸다. 하네스가 "빠진 항목" 으로 반려한다(`NO_VERDICT`).
- 제출 응답을 잃었는데 원장이 아직 verified 면 한 번 더 낸다(`submitVerdict`).
- 그래도 적히지 않으면 `not-recorded` 로 그 자리에서 루프를 멈춘다. 사람이 낼 명령을 이유에 적는다.
- 표준 자리의 파일로 제출이 적히면 그 파일을 지운다(`forget_submitted_verdict`, commands/feature/gate.sh).
- 게이트를 통과할 때 앞 시도의 대조표 파일을 지운다(`cmd_verify`).
- `--verdict-file` 의 파일이 없으면 사용 오류(2)로 멈춘다.

**왜 이렇게 고쳤나.**
- 경로를 하나로: 사람이 띄운 검증과 같은 경로다. 현장에서 그 경로로는 기록됐다(보고).
- 결과로 대조표를 다시 받지 않는 이유: 대조표를 두 번 출력하지 않는다.
- 적히지 않으면 멈추는 이유: 그 기능은 verified 로 남아 다시 고르지 않는다. 다른 기능으로 넘어가면 그 위에 쌓인다(`workflows/feature-loop.js` 주석).
- 제출 뒤 파일을 지우는 이유: 판정과 대조표는 원장(`lastReview`)에 남는다. 파일이 남으면 커밋 운용에서 트리가 깨끗하지 않다(`lib/verdict.sh` 주석).
- 게이트 통과 때 앞 파일을 지우는 이유: 이번 검증자가 쓰지 않으면 낡은 판정이 제출된다(gate.sh 주석).
- 버린 제안 "루프가 verified 도 고른다": 넣지 않았다. 멈추고 파일로 제출하면 된다.

**시험.**
- `test_verify_clears_stale_verdict_and_missing_file_is_an_error`
- `test_review_checklist_from_file` — 제출 뒤 파일이 지워진다(579edb9 에서 더한 확인).
- tests/workflow-sim-recovery.mjs `runReviewNotRecorded`(실행 6) — 한 번 더 내고, 그래도면 멈추며 대조표 파일은 남는다.
- 커밋 579edb9.

## J11 — 사람이 고친 주석 한 줄에 통과 기능 셋이 구현부터 다시 돌았다

**보고.**
- 사람이 주석 한 줄을 고쳤다.
- passing 기능 셋이 drift(검증 뒤 파일이 바뀐 통과 기능)로 다시 열렸다.
- 다시 열린 기능이 구현부터 다시 돈다.

**확인.**
- 맞음 — 다시 열면 pending · 구현 기록 없음으로 돌린다.

**원인.**
- `reopen_drifted_features`(lib/drift.sh)는 다시 연 기능을 `status: pending`, `implementedUnder: null` 로만 돌렸다(b7d4c73 이전).
- 루프는 pending 기능에 구현자부터 띄운다. 코드가 이미 기록돼 있고 바뀐 것이 사람 변경뿐이어도 그랬다.

**반영.** b7d4c73
- 다시 연 기능에 `recheck: "drift"` 를 남긴다.
- 루프는 `recheck` 가 있는 기능에 구현자를 띄우지 않고 게이트 · 검증 · 기록만 한다(`recheckOnly`, workflows/feature-loop.js).
- 게이트(`feature verify`)를 돌면 통과든 실패든 `recheck` 를 지운다.
- 실패하면 다음 시도는 그 사유를 들고 구현한다.
- 검증 컨텍스트에 "기록한 뒤 바뀐 곳" 절을 붙인다. 기록할 때 내용(`verifiedFiles` 의 blob) 대비 지금의 diff 다(`print_changes_since_recorded`, commands/review.sh).
- 당시 표는 처음에 결정 대기("구현을 건너뛰고 게이트 + 검증부터" 를 권함)였다. 같은 날 그대로 반영했다(b7d4c73 의 diff).

**왜 이렇게 고쳤나.**
- 망가진 곳만 다시 확인한다. 게이트나 검증이 실패하면 그때 반려 사유를 들고 구현한다(lib/drift.sh 주석).
- 기록할 때 대비 diff 를 붙이는 이유: 커밋 운용에서는 사람 변경이 이미 커밋돼 HEAD 대비 diff 가 빈다(docs/ARCHITECTURE.md).
- 버린 방법 — 사람 변경을 받아들이는 별도 명령, 줄 단위 소유: 넣지 않았다. 다시 확인이 싸졌다.
- 그 뒤 보고 O10(b336b19)에서, 통과 기능 여럿이 함께 가진 문서가 바뀌면 다시 열지 않고 묻게 했다.

**시험.**
- `test_drift_reopened_feature_is_rechecked_from_the_gate` — `recheck` 가 남고, 검증 컨텍스트에 사람 변경이 보이고, 게이트 뒤 지워진다. 사람 변경이 기능을 깨면 게이트가 잡는다.
- tests/workflow-sim-recovery.mjs `runRecheckAfterDrift`(실행 7) — 구현자 없이 게이트 · 검증 · 기록만.
- 커밋 b7d4c73.

## J12 — 프로젝트 전체 금지 문구 규칙이 없어 import 규칙으로 우회했다

**보고.**
- 프로젝트 전체 금지 문구 규칙이 없다.
- 그래서 `rules.forbiddenImports` 로 우회했다.
- 루트와 워크스페이스 넷에 같은 규칙을 복사해야 했다.

**확인.**
- 맞음.
- 실제로는 "파일 글롭 + 줄 패턴" 규칙인데 이름이 import 다.
- 배열은 층마다 교체라, 루트에 하나 넣으면 프리셋의 import 규칙도 덮는다.

**원인.**
- 설정 층(defaults → 프리셋 → 언어 층 → 애드온 → project.json)은 객체는 깊게 병합하고 배열은 교체한다. 애드온 층에서만 배열을 이어 붙인다(docs/guide/configuration.md, docs/ARCHITECTURE.md).
- 금지 문구 규칙은 `rules.forbiddenImports` 하나뿐이고, `commands/check.sh` 의 `check_forbidden_imports` 가 본다.
- 워크스페이스 넷에 복사해야 했던 까닭은 확인하지 못함 — 당시 기록에 없다.

**반영.**
- 반영하지 않음 — 결정 대기.
- 권고: 층을 따라 이어 붙는 일반 이름의 규칙(`rules.forbiddenPatterns`).
- 지금 코드(lib · commands · presets)에도 `forbiddenPatterns` 는 없다.
- 커밋 메시지 트레일러 금지는 commit-msg 훅이 필요해 따로 정한다.

**왜 이렇게 고쳤나.**
- 권고의 이유: 이름(import)이 쓰임과 맞지 않고, 배열 교체로 프리셋 규칙이 덮인다(확인 칸).
- 결정 대기로 남긴 이유는 확인하지 못함.

**시험.** 없음.

## J13 — 포맷 도구를 들이는 기능이 원장에 있으면 포맷 검사를 미리 채울 수 없다

**보고.**
- 포맷 도구를 들이는 기능이 원장에 있다.
- 도구가 들어오기 전에는 `formatCheckCommand` 를 채울 수 없다(사전 점검이 실패한다).

**확인.**
- 맞음.

**원인.**
- 루프 사전 점검은 `build.formatCheckCommand` 를 먼저 돌려 보고, 실패하면 시작하지 않는다(`check_format_ready`, commands/feature/prepare.sh — 2f6fda5 의 포맷 게이트, later-requests.md 4).
- 그 이유: 포매터는 프로젝트 전체를 보므로, 기존 코드가 포맷돼 있지 않으면 모든 기능이 남의 코드로 막힌다(later-requests.md 4).
- 도구가 아직 없으면 이 검사가 실패한다(보고 · 확인).

**반영.**
- 반영하지 않음 — 결정 대기. J13 을 가리킨 커밋은 찾지 못했다.
- 지금 코드에 가까운 장치가 있다. J13 과 이어 놓은 기록은 없다.
  - `build.requiresFiles`(보고 O4, b336b19): 적은 파일이 아직 없으면 그 폴더의 컴파일 · 포맷 · 테스트를 모두 건너뛴다.
  - 워크스페이스가 없는 프로젝트에서, 포맷 명령이 비었는데 빌드 파일에 포매터가 설정돼 있으면 사전 점검이 채울 값을 알린다(`note_build_gaps`, 보고 O4 · P5).

**왜 이렇게 고쳤나.**
- 확인하지 못함 — 결정 대기로 남긴 이유가 기록에 없다.

**시험.** 없음.

## J14 — 대화 세션에서 띄운 loop run 이 도구 시간 제한에 함께 끊겼다

**보고.**
- 대화 세션의 Bash 로 `loop run` 을 띄우면 도구 시간 제한에 함께 끊긴다.

**확인.**
- 맞음 — 분리 실행 · 상태 명령이 없다.

**원인.**
- `loop run` 은 headless claude 가 끝날 때까지 그 셸에서 기다린다(commands/loop.sh).
- 떼어 띄우는 옵션과 돌고 있는 루프를 보는 명령이 없었다(확인 칸).
- Bash 도구의 시간 제한 값은 확인하지 못함 — 당시 기록에 없다.

**반영.**
- 이 보고를 받은 때(579edb9)는 결정 대기였다. 권고: `loop run --detach` · `loop status`.
- 보고 K1 과 함께 반영했다 — 4fc3053 (플러그인 0.3.2). K1 에 "보고 J14 의 `loop run --detach` 도 넣었다" 로 적혀 있다.
  - `loop run --detach`: 사전 점검을 마친 뒤 `nohup` 으로 떼어 띄우고 바로 돌아온다. 출력은 `.harness/runs/detached-*.out`.
  - `loop status`: pid · 기록 · 최근 사건 · 진행 중 기능.
  - 같은 커밋에 `loop stop [--now]` 도 들어왔다(K1).
- 그 뒤 `--wait-for-reset` 도 떼어 낸 쪽에 넘긴다(efda400, 보고 M2).

**왜 이렇게 고쳤나.**
- 터미널 · 대화 세션의 도구 시간 제한과 떼어 띄운다(`detach_run` 주석, "현장 보고 J14").
- 다른 방법을 따져 본 기록은 없다(확인하지 못함).

**시험.**
- `test_loop_stop_now_ends_running_loop_and_parks_in_flight` — `loop run --detach` 로 띄우고 "떼어 띄웠다" 를 보인다. `loop status` 가 "돌고 있다" 와 진행 중 기능을 보인다.
- 커밋 4fc3053.

## J15 — 기준 K9 가 설정 객체를 Java `record` 로만 적었다

**보고.**
- 기준 K9 가 설정 객체를 `record` 로만 적는다.

**확인.**
- 맞음.

**원인.**
- `design/criteria/spring-code.md` 의 K9 규칙이 "`@ConfigurationProperties` 로 묶어 `record` 로 받는다" 였다. Kotlin 표현이 없었다(579edb9 의 diff).

**반영.** 579edb9
- Kotlin 표현(`val` 만 가진 `data class`)을 같이 적었다.
- 적용 조건도 "`record` · `data class` 로 묶지 않아도 된다" 로 고쳤다.
- 그 뒤 보고 K3(ca93a0c)에서 기준 문장의 언어별 표현을 `(Java)` · `(Kotlin)` 줄로 나눴다.
  - 지금 K9 는 "불변 객체로 받는다" 아래에 `(Java) record` 줄과 `(Kotlin) val 만 가진 data class` 줄을 둔다.
  - 프로젝트가 `language` 를 고르면 그 언어 줄만 프롬프트에 들어간다.

**왜 이렇게 고쳤나.**
- 확인하지 못함 — 579edb9 메시지는 "기준 K9 에 Kotlin 표현을 같이 적는다" 뿐이다.

**시험.**
- `test_no_workspaces_outputs_are_unchanged` — 골든 `tests/golden/no-workspaces/spring-prompt-implement.txt` 에 K9 의 Kotlin 줄이 있다.
- 커밋 579edb9.

## J16 — J1 · J2 를 우회한 뒤 네 번의 실행은 끝까지 돌았다

**보고.**
- J1 · J2 를 다시 확인했다.
- 우회(환경 변수 · project 범위 설치) 뒤 네 번의 실행은 끝까지 돌았다.

**원인.**
- J1 · J2 와 같다.
- 현장이 쓴 환경 변수가 무엇이었는지는 확인하지 못함 — 당시 기록에 없다.

**반영.**
- J1 · J2 에서 반영(f8c31fe). 이 항목만으로 바꾼 것은 없다.

**왜 이렇게 고쳤나.**
- J1 · J2 를 본다.

**시험.**
- J1 · J2 의 시험.

## J17 — 반려된 기능의 변경 위에 다른 기능을 쌓아 교착이 났다

**보고.**
- 반려된 기능의 변경이 트리에 남아 있었다.
- 루프가 원장 순서상 앞인 다른 기능을 골라 그 위에 구현했다.
- 둘 다 소유권 확인에 걸려 교착으로 멈췄다.
- 하네스 세션이 현장 원장을 읽어 찾았다.

**확인.**
- 맞음 — `feature next` 는 원장 순서만 봤다.

**원인.**
- `next_pending_id`(lib/features.sh)는 고를 수 있는 기능 중 원장의 첫 번째를 줬다(b7d4c73 이전).
- 진행 중인 pending 기능(반려돼 변경이 트리에 남은 기능)을 먼저 주지 않았다.

**반영.** b7d4c73
- `feature next` 와 `feature next --limit N` 은 진행 중인 기능을 먼저, 그다음 원장 순서로 준다(`JQ_PICK_ORDER`).
- 현장의 교착에는 이렇게 안내했다: 원장 밖 변경을 모두 보관해 트리를 비우면, 사전 점검이 진행 중 표시를 풀어 준다(반려 사유 · 시도 수는 남는다).
- 이 풀어 주기는 당시 커밋 운용에만 있었다. 커밋 없는 운용은 J18 에서 더했다.

**왜 이렇게 고쳤나.**
- 진행 중인 기능을 두고 다른 기능을 고르면 그 위에 구현이 쌓여 소유권 확인에서 둘 다 막힌다(lib/features.sh 주석, docs/ARCHITECTURE.md).
- 버린 방법 `feature reset`: 쓰지 않는다. 반려 사유를 지운다(`cmd_reset` 이 `attempts` · `lastFailure` 를 비운다).

**시험.**
- `test_next_picks_in_flight_feature_first`
- 커밋 b7d4c73.

## J18 — 절대 경로로 남은 범위 때문에 drift 가 앞 기능을 다시 열어 교착이 남았다

**보고.**
- J17 을 고친 뒤에도 교착이 남았다.
- 반려된 기능의 남은 변경이 앞 기능의 테스트 파일을 건드렸다. drift 가 그 앞 기능을 다시 열었다.
- 뒤 기능은 앞 기능을 기다려 고를 수 없었다.
- 다시 열린 앞 기능은 섞인 변경 때문에 소유권 확인에서 막혔다.
- 현장 제안: "바뀐 파일이 진행 중인 기능의 범위 안이면 다시 열지 않는다".

**확인.**
- 그 규칙은 이미 있었다.
- 하네스 세션이 현장 원장을 읽어 보니, 커밋 없이 운용하는 루프가 구현자가 보고한 바꾼 파일을 **절대 경로 그대로** 범위로 남겼다.
- drift 는 상대 경로로 비교해 어긋났다(겹침 검사도 같다).
- 커밋 없는 운용에서는 사전 점검이 끊긴 진행 중 표시를 풀지도 않았다. 변경을 걷어 내도 교착이 남았다.

**원인.**
- `feature claim` 이 받은 경로를 바꾸지 않고 원장 `scope` 에 남겼다(214e558 의 diff).
- `in_flight_paths`(lib/drift.sh) · `claimed_by_others` 는 범위를 글자 그대로 상대 경로와 비교했다. 그래서 진행 중인 기능이 맡은 파일을 맡지 않은 것으로 봤다.
- 사전 점검의 `release_stale_in_flight` 는 커밋 운용에서 트리가 깨끗할 때만 불렸다(214e558 의 diff).
- 구현자는 바꾼 파일을 절대 경로로 보고하기도 한다(시험 주석). 그동안 드러나지 않은 까닭은 확인하지 못함.

**반영.** 214e558 · 3722ba0
- `claim` 이 경로를 프로젝트 기준 상대 경로로 바꿔 남긴다. 프로젝트 밖 경로는 거부한다(`claim_files_json`, `project_relative_path`).
- 예전에 절대 경로로 남은 범위도 읽을 때 상대로 바꾼다(`JQ_SCOPE` 의 `scope_paths`). drift · 소유권 · 겹침 · `feature_scope` 가 모두 이것을 쓴다.
- 커밋 없이 운용할 때, 사전 점검이 기능마다 맡은 범위(없으면 트리 전체)에 기준선 대비 변경이 없으면 진행 중 표시와 범위를 푼다(`stale_in_flight_without_commits`). 반려 사유 · 시도 수는 남긴다.
- 커밋 없이 운용할 때 drift 로 다시 연 기능은 바뀐 파일을 범위로 받는다.
- 사람이 부르는 `feature park ID` 를 두었다(3722ba0).
  - 그 기능의 범위만 `.harness/parked/<id>.patch` 로 보관하고 기준으로 되돌린다.
  - 반려 사유 · 시도 수는 남는다. 다음 구현 프롬프트가 보관본을 알려 준다.

**왜 이렇게 고쳤나.**
- 상대 경로로 맞춘 이유: drift · 소유권 · 겹침 비교가 모두 상대 경로로 맞춰 본다(docs/ARCHITECTURE.md).
- 예전 절대 경로도 읽는 이유: 이미 그렇게 남은 원장에서도 맞게 돌아야 한다(시험 주석).
- 커밋 없는 운용에서 기능마다 범위를 보는 이유: 트리에 다른 기능의 변경이 남아 있을 수 있다(prepare.sh 주석).
- drift 로 연 기능에 범위를 주는 이유: 범위 없는 기능은 트리 전체를 자기 변경으로 본다. 진행 중인 다른 기능이 있으면 소유권 확인에서 막힌다(lib/drift.sh 주석).
- 버린 방법:
  - 현장 제안 규칙: 이미 있었다. 고칠 곳은 경로 표기였다.
  - "반려 때 그 시도의 변경을 보관하고 트리를 되돌린다" 를 자동으로: 넣지 않았다. 다음 시도가 앞 시도의 변경 위에서 고치는 흐름을 버리게 된다. 대신 사람이 부르는 `feature park`.
  - `git stash`: 쓰지 않는다. 커밋 없는 운용에서 기준선에만 있는 통과 기능의 코드까지 치운다(3722ba0 메시지). 하네스 세션이 현장에 처음 그렇게 안내했다가 바로잡았다.

**시험.**
- `test_claim_stores_project_relative_paths`
- `test_drift_respects_legacy_absolute_scope_of_in_flight_feature`
- `test_drift_recheck_gets_scope_without_commits`
- `test_preflight_releases_in_flight_without_changes_when_not_committing`
- `test_park_sets_aside_one_attempt_and_keeps_the_reason` — 통과 기능의 코드 · 다른 기능의 변경은 그대로 둔다.
- 커밋 214e558 · 3722ba0.
