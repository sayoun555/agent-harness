# 보고 I — 서버 · 웹 · 앱이 한 저장소에 있는 현장 (7건)

목차: [README](README.md)

Kotlin Spring 서버 · Next.js 웹 · Android · iOS 가 한 저장소에 있는 현장이다. 하네스는 저장소당 프리셋 하나라 루트에 웹 설정만 걸 수 있었다. 서버 · 앱을 고치면 컴파일 · 포맷 · 규칙 · 리뷰 기준이 하나도 걸리지 않았다. 현장 세션이 워크스페이스를 구현해 보냈고, 하네스 세션이 리뷰해 결함을 고친 뒤 넣었다.

관련 커밋: 골든 faaa5c0 → 워크스페이스 0dfe5a9 → 리뷰 결함 · 나머지 항목 2f38b19.

## I1 — 폴더마다 다른 스택을 쓸 수 없었다

**보고.** 폴더마다 다른 스택을 쓸 수 없다.

**확인.** 맞음.

**원인.** 설정이 저장소당 프리셋 하나였다. 그래서 루트에 웹 설정만 걸 수 있었고, 서버 · 앱 폴더의 변경에는 그 스택의 게이트 · 기준이 걸리지 않았다.

**반영 — 워크스페이스(0dfe5a9).**
- `project.json` 의 `workspaces`: 폴더마다 defaults → 프리셋 → 애드온 → project.json(build · app · runtime 빼고) → overrides 로 설정을 따로 해석한다(`lib/workspaces.sh`). 프로젝트 전체 값은 overrides 에 적지 못한다.
- 파일은 가장 긴 dir 접두사 워크스페이스의 설정을 따른다(check · 크기 · 위험 파일 · 테스트 약화).
- 기능은 선언 ∪ 건드린 워크스페이스마다 게이트 · 기준 · 대조표를 돈다. 컴파일 · 포맷 · 실행 렌즈는 그 폴더에서, 단계 이름은 `컴파일(web)` 처럼.
- 원장 `workspaces`(`feature add|edit --workspaces`, 설계 문서의 워크스페이스 열), `config --workspace`, 허용 규칙 · ci · 사전 점검도 워크스페이스마다.
- 플러그인 0.3.0. 쓰는 법은 [`docs/guide/configuration.md`](../guide/configuration.md).

**반영 — 독립 리뷰가 찾아 고친 것(2f38b19).**
1. 설정이 틀리면 훅이 설정 오류(종료 코드 3)로 끝나 Claude Code 가 막지 않고 지나갔다. 원장 편집 거부 · 원격 명령 확인이 꺼졌다. 원래도 프리셋 오타면 같았는데, 워크스페이스로 오류 조건이 늘었다. → 가드 훅은 설정 오류면 기본값 + project.json 나머지로 다시 판정하고, 고치라는 한 줄을 붙인다.
2. 선언도 변경도 없는 기능(drift 로 다시 연 기능 등)은 루트 게이트만 돌았다. 루트 build 가 빈 모노레포에서는 컴파일 없이 통과했다. → 루트와 모든 워크스페이스의 게이트를 돌린다.
3. `dir` 의 제어 문자 · `-` 시작을 막는다.
4. 루프의 MCP 검증 지시가 선언한 폴더만 봤다. → verify 결과의 워크스페이스(건드린 곳 포함)로 고른다.
5. testGuard 패턴이 없는 워크스페이스를 사전 점검이 알린다.

**왜 이렇게 고쳤나.**
- 워크스페이스가 없는 프로젝트의 출력은 그대로여야 했다. 그래서 바꾸기 전 코드로 골든 출력을 먼저 만들고(faaa5c0), 바꾼 뒤 비교했다. 2f38b19 는 위 의도한 변경만 골든에 반영했다.
- ①의 이유: Claude Code 훅은 종료 코드 2 만 막는다. 설정 오류(3)로 끝나면 가드가 열린다(`CLAUDE.md`).
- ②의 이유: 루트만 돌리면 루트 build 가 빈 모노레포에서 컴파일 없이 통과한다. 시험의 단언 문구는 "선언도 변경도 없으면 컴파일을 건너뛰지 않는다" 다.
- 버린 방법: 확인하지 못함.

**시험.**
- 0dfe5a9 의 18개: `test_workspace_config_layers_root_preset_and_overrides` · `test_check_follows_longest_prefix_workspace` · `test_verify_runs_each_workspace_build_in_its_dir` · `test_undeclared_touched_workspace_joins_gate_and_review` · `test_review_checklist_unions_workspace_criteria` · `test_permissions_cover_every_workspace_build_command` · `test_no_workspaces_outputs_are_unchanged`(골든) 등.
- ① `test_guards_stay_closed_when_config_is_broken`, ② `test_untouched_undeclared_feature_runs_every_workspace_gate`, ③ `test_workspace_config_rejects_bad_entries`, ④ `tests/workflow-sim.mjs` "워크스페이스: MCP 지시는 그 워크스페이스의 기능에만", ⑤ `test_preflight_notes_missing_dir_and_stops_on_unknown_ledger_workspace`.

## I2 — spring 프리셋이 Kotlin 을 반쯤만 봤다

**보고.**
- spring 프리셋이 Java 중심이다.
- `compileJava` 는 테스트를 컴파일하지 않는다.
- Kotlin 의 `throw UnsupportedOperationException(…)` 은 stub 패턴에 안 걸린다.

**확인.** 맞음.

**원인.**
- `build.compileCommand` 가 `./gradlew compileJava` 였다. Java main 만 컴파일한다.
- `stubMarkerPattern` 이 `throw new UnsupportedOperationException` 이었다. Kotlin 은 `new` 를 쓰지 않는다.

**반영.**(`presets/spring.json`)
- 컴파일: `./gradlew testClasses --console=plain -q`. Java · Kotlin 의 main · test 를 모두 컴파일한다.
- stub 패턴: `throw (new )?UnsupportedOperationException`.
- 프리셋 설명을 "Java 21 · Kotlin" 으로.

**왜 이렇게 고쳤나.**
- 둘 다 Java · Kotlin 공통이라 프리셋을 나누지 않았다.
- 그 뒤 언어마다 다른 값(확장자 · import 규칙 · 메서드 패턴)은 언어 층으로 풀었다(ca93a0c, [보고 K3](K-after-0-3-1.md)).

**시험.** 직접 시험은 없다. 골든 `test_no_workspaces_outputs_are_unchanged` 의 `spring-config.txt` 가 stub 패턴을 고정한다. 골든은 컴파일 명령을 시험용으로 바꿔 쓰므로 `testClasses` 는 고정하지 않는다. 커밋 2f38b19.

## I3 — iOS(Swift) 프리셋이 없다

**보고.** iOS(Swift) 프리셋이 없다.

**확인.** 맞음.

**원인.** `presets/` 에 Swift 프리셋이 없다. 지금도 없다.

**반영.**
- 보류했다.
- 그동안 generic + overrides 로 쓴다.

**왜 이렇게 고쳤나.** 현장 하나의 설정이라서다. 두 번째 Swift 현장이 오면 프리셋으로 올린다.

**시험.** 없음 — 바꾼 코드가 없다.

## I4 — `feature verify` 가 전체 테스트를 돌리지 않았다

**보고.** `feature verify` 가 `build.testCommand` 를 돌리지 않는다.

**확인.**
- 맞음. 문서에도 없었다.
- acceptance 는 기능마다 자기 것만 확인한다. 어느 acceptance 도 덮지 않는 기존 테스트가 깨지면 아무도 몰랐다.

**원인.** 게이트는 컴파일 → 포맷 → 테스트 약화 → acceptance → (켜져 있으면) 실행 렌즈였다(2f38b19 전 `docs/ARCHITECTURE.md`). `testCommand` 단계가 없었다.

**반영.** `build.testCommandWhen`(`presets/_defaults.json` · `commands/feature/gate.sh`):
- `audit`(기본): 루프 끝 audit 에서 한 번 돈다. 깨지면 보고서와 루프 결과 `auditTestsFailed` 에 남는다. 어느 기능인지 몰라 되돌리지 않는다.
- `verify`: 게이트마다 acceptance 다음에 돈다. 깨뜨린 기능에서 잡힌다.
- `off`: 돌리지 않는다(ci 에서만).

**왜 이렇게 고쳤나.**
- 기본을 `audit` 으로 둔 이유: 싸다. 대신 어느 기능이 깨뜨렸는지는 모른다. `verify` 는 느리지만 바로 잡힌다(설정 설명 `_testCommandWhenAbout`).
- audit 에서 깨져도 되돌리지 않는 이유: 어느 기능이 깨뜨렸는지 모른다.
- 버린 방법: 확인하지 못함.

**시험.** `test_full_tests_run_at_audit_by_default` · `test_full_tests_can_run_in_every_verify`. 커밋 2f38b19.

## I5 — `review.scopeGlobs` 를 읽는 코드가 없었다

**보고.** `review.scopeGlobs` 를 읽는 코드가 없다.

**확인.** 맞음. 첫 버전부터 그랬다.

**원인.** 값이 설정(`_defaults` · nextjs · spring 프리셋)에만 있고, 읽는 코드가 없었다.

**반영.** 지웠다(`presets/_defaults.json` · `presets/nextjs.json` · `presets/spring.json`). 골든도 그만큼 다시 만들었다.

**왜 이렇게 고쳤나.** 확인하지 못함 — 읽는 코드가 없었다는 것 말고는 기록이 없다. 읽게 만드는 쪽을 검토한 기록도 없다.

**시험.** 직접 시험은 없다. 골든의 설정 출력(`nextjs-config.txt` · `spring-config.txt`)에서 빠졌다. 커밋 2f38b19.

## I6 — 현장이 고치는 중인 하네스 코드를 돌았다

**보고.** 현장의 shim · git 훅이 하네스 체크아웃의 작업 트리를 그대로 실행한다. 그래서 하네스를 고치는 동안 현장이 고치는 중인 코드를 돈다.

**확인.** 알려진 한계다([남은 한계](limits.md)).

**원인.**
- shim(`.harness/bin/harness`)은 그 shim 을 마지막으로 쓴 하네스의 `bin/harness` 를 실행한다(`lib/shim.sh`). `init` · `install.sh` 로 썼으면 그 체크아웃이다.
- git 훅은 `core.hooksPath` 로 `init` 한 체크아웃의 `git-hooks/` 를 가리킨다(`CLAUDE.md`).

**반영.**
- 코드는 바꾸지 않았다.
- 하네스 개발은 별도 git worktree 에서 한다(`CLAUDE.md` "프로젝트와의 연결").
- 그 뒤 `CLAUDE.md`(a24bf6e): 플러그인이 켜진 세션이면 세션 시작 훅이 shim 을 플러그인 캐시(버전 폴더)의 것으로 다시 쓴다. 그래서 현장에 내보낼 변경은 버전을 올린다.

**왜 이렇게 고쳤나.** 확인하지 못함 — 코드로 막지 않고 운용으로 푼 이유는 기록에 없다.

**시험.** 없음 — 바꾼 코드가 없다.

## I7 — 커밋에 AI 공동 작성자 트레일러가 붙었다

**보고.** 커밋에 AI 공동 작성자 트레일러가 붙어 있다.

**확인.** 맞음.

**원인.** 확인하지 못함 — 당시 기록에 없다.

**반영.**
- 앞으로 넣지 않는다(`CLAUDE.md` "커밋 · 푸시").
- 기존 기록은 저장소 주인이 다시 썼다.

**왜 이렇게 고쳤나.** 확인하지 못함.

**시험.** 없음 — 규칙이다. 하네스의 `git-hooks/` 에는 pre-commit · pre-push 만 있고 트레일러를 막는 commit-msg 훅은 없다.
