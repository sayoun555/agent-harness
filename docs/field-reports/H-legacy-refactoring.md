# 보고 H — 레거시 리팩터링 현장 (8건)

목차: [README](README.md)

현장 세션이 정리해 보낸 하네스 결함 6건 · 한계 2건이다. 하나씩 코드와 대조했다. 고친 것은 a3b88a2(H7 · H2 · H6 · H8 · H3)와 그 앞의 포맷 게이트 2f6fda5(H1)에 있다.

## H7 — 앞 기능이 승인 대기인데 뒤 기능이 그 변경 없이 구현됐다

**보고.**
- 같은 파일을 고치는 기능들이 같은 커밋에서 갈라져 구현됐다.
- 앞 기능이 승인 대기인데, 다음 기능이 그 변경 없이 구현됐다.
- 승인할 때 충돌했다. 뒤 기능 하나는 앞 기능의 테스트가 없어 멈췄다.

**확인.**
- 맞음. 의존을 적을 칸이 없었다.
- 승인 대기 · 막힘 기능의 변경은 보관돼 트리에 없다.

**원인.** `feature next` 는 pending 인 첫 기능을 골랐다(a3b88a2 전 `commands/feature/query.sh` 의 `cmd_next` — status 만 봤다). 앞 기능이 승인 대기 · 막힘이면 그 변경은 보관돼 트리에 없다. 그래서 뒤 기능은 앞 기능의 변경이 없는 트리에서 구현됐다.

**반영.**
- 원장 `dependsOn`(`feature add|edit --depends-on a,b`).
- `feature next` 는 앞 기능이 모두 passing 일 때만 고른다(`lib/features.sh`).
- 기다리는 기능은 요약 · 보고서의 "사람이 할 일"(`- 대기: receipt ← pay(awaiting-approval)`) · 루프 결과 `waiting` 에 나온다.
- 기다리는 기능만 남으면 루프는 `all-done` 이 아니라 `waiting` 으로 끝난다.
- 없는 기능 · 자기 자신 · 순환은 등록 때 막는다.
- 스킬(`skills/harness/SKILL.md`)은 앞 기능이 고친 파일을 다시 고치거나 앞 결과를 쓸 때만 붙이라고 한다.
- 그 뒤: 설계 문서의 "앞 기능" 열을 `design import` 가 옮긴다(b336b19, 보고 O2). 사람 작업(`waitsFor`)을 기다리는 기능도 같은 길로 기다린다.

**왜 이렇게 고쳤나.**
- 버린 방법: 앞 기능의 브랜치 위에서 구현하기 — 보관 · 가져오기 · 소유권을 모두 건드려 택하지 않았다.
- 등록 때 막는 이유: 영영 고르지 못하는 기능이 조용히 남지 않게.
- 스킬이 붙일 때를 좁힌 이유: 습관처럼 붙이면 모든 기능이 한 줄로 선다.

**시험.** `test_next_waits_until_dependency_is_recorded` · `test_dependencies_are_validated`, `tests/workflow-sim-recovery.mjs` 실행 5(`runWaiting`). 커밋 a3b88a2.

## H2 — 등록한 기능을 고칠 명령이 없었다

**보고.** 등록한 기능을 수정 · 삭제 · 재정렬하는 명령이 없다. 원장 직접 편집은 훅이 막는다.

**확인.** 맞음. 원장을 바꾸는 명령은 `add` · `reset` 뿐이었다.

**원인.** 원장(`.harness/features.json`)의 직접 편집은 가드 훅이 거부한다. 그런데 등록 뒤 고치는 명령이 없었다.

**반영.**
- `commands/feature/manage.sh`: `feature edit ID`(설명 · 완료 기준 · 설계 문서 · Figma · 앞 기능) · `feature remove ID` · `feature move ID`(`--before` · `--after` · `--first` · `--last`).
- 판정을 받은(verified · reviewed) 기능의 설명 · 완료 기준 · 설계 문서가 바뀌면 pending 으로 돌려 게이트부터 다시 한다. Figma · 앞 기능만 바꾸면 다시 열지 않는다(a3b88a2 코드).
- 통과한 기능의 설명 · 완료 기준은 바꾸지 않는다.
- 의존받는 기능 · 진행 중인 기능은 지우지 않는다.
- 그 뒤: 승인 대기 기능도 정의가 바뀌면 다시 구현한다(02db8bb, 보고 Q). 통과한 기능은 `feature reopen` 으로 연 뒤 고친다(ca93a0c, [보고 K2](K-after-0-3-1.md)). 지금은 워크스페이스 · Claude Design · 보안 표시를 바꿔도 다시 연다.

**왜 이렇게 고쳤나.**
- 통과한 기능의 설명 · 완료 기준을 막는 이유: 기록과 어긋난다. 바뀐 요구는 새 기능으로 넣는다.
- 의존받는 기능 · 진행 중인 기능을 지우지 않는 이유: 확인하지 못함 — 당시 기록에 없다.
- 버린 방법: 확인하지 못함.

**시험.** `test_dependencies_are_validated` · `test_edit_reopens_judged_feature_and_keeps_passing_definition` · `test_remove_refuses_dependents_and_work_in_progress` · `test_move_reorders_queue`. 커밋 a3b88a2.

## H6 — 지시문을 보기만 해도 기능이 진행 중으로 잡혔다

**보고.** `prompt implement` 가 지시문만 보여 주는 것 같지만 기능을 진행 중으로 잡는다. 그 뒤 preflight 가 그 표시를 풀면서 원장이 바뀐다.

**확인.** 맞음. 프롬프트를 낼 때 `implementedUnder` 를 썼다.

**원인.** `lib/prompts.sh` 의 지시문 출력(`emit_implement_prompt`)이 낼 때마다 `remember_implementation_start` 를 불러 원장 `implementedUnder.mode` 를 썼다(a3b88a2 의 diff).

**반영.**
- `prompt implement` · `feature brief` 는 읽기만 한다.
- 구현 시작은 `feature start ID` 로 옮겼다. 같은 지시문을 내고 진행 중 표시를 남긴다(`--start` 일 때만 `remember_implementation_start`).
- 루프 · 스킬 2B · 구현자 정의(`agents/harness-implementer.md`) · 퍼즈 · 시뮬레이션이 `feature start` 를 부른다.

**왜 이렇게 고쳤나.**
- 사람이 지시문을 보려고 실행해도 기능이 잡히지 않게 읽기와 시작을 나눴다(`commands/feature/manage.sh` 주석).
- 에이전트 호출 수는 같다.
- preflight 가 진행 중 표시를 풀 때는 이미 알림(notes)을 낸다. 그래서 그쪽은 바꾸지 않았다.
- 버린 방법: 확인하지 못함.

**시험.** `test_prompt_implement_only_reads_and_start_marks`. 커밋 a3b88a2.

## H1 — spring 프리셋에 포맷 검사가 없고, ratchet 이 diff 를 키웠다

**보고.**
- spring 프리셋에 포맷 검사가 없다.
- Spotless ratchet 은 바뀐 파일 전체를 검사한다. 한 줄 수정의 diff 가 67줄이 됐다.

**확인.** 맞음. [그 뒤 추가 4](later-requests.md) 의 포맷 게이트와 같은 문제다.

**원인.**
- 어느 프리셋에도 포매터 검사가 없었다.
- ratchet 은 바뀐 줄이 아니라 바뀐 파일 전체를 검사한다(보고 · `docs/guide/gates.md`).

**반영.**
- 포맷 게이트(2f6fda5): `formatCheckCommand` 게이트 · `formatCommand` 지시 · `init` 의 포매터 감지. 자세한 것은 [그 뒤 추가 4](later-requests.md).
- 레거시 코드에는 ratchet 보다 한 번 전체 포매팅해 커밋하기를 권한다(a3b88a2 의 README, 지금 `docs/guide/gates.md`).
- 루프 사전 점검이 포맷 검사를 먼저 돌려 그 상태를 확인한다.

**왜 이렇게 고쳤나.**
- ratchet 을 쓰면 한 줄 고친 기능의 diff 가 파일 전체로 커진다.
- 한 번 포매팅해 두면 그 뒤로는 기능이 바꾼 파일만 걸린다.
- 버린 방법: 확인하지 못함.

**시험.** `test_preflight_stops_when_format_fails_before_the_loop` · `test_verify_fails_on_format_check_before_acceptance`(2f6fda5). 전체 포매팅 권고는 문서라 시험이 없다.

## H8 — 루프 끝의 원장 변경이 커밋되지 않았다

**보고.** 루프가 끝난 뒤 원장 변경(상태 · 리뷰 결과)이 커밋되지 않는다(`autoCommit: true`).

**확인.**
- 의도한 동작이었다. 막힘 · 승인 대기 · 판단 대기는 원장만 바꾸고, 사전 점검은 원장을 무시한다.
- 다만 문서에 없었고, stash · checkout 한 번에 상태를 잃는다.

**원인.** 통과한 기능은 기록 커밋에 원장이 같이 담긴다. 막힘 · 승인 대기 · 판단 대기로 떠난 기능은 원장만 바뀌고, 그 변경을 담는 커밋이 없었다(`commands/trace.sh` 주석).

**반영.**
- 커밋 운용이면 루프 끝(`trace report --stop-reason`)에 바뀐 원장만 커밋한다(`commit_ledger_at_loop_end`).
- `git commit --only -- <원장>`, 메시지는 `chore(harness): 원장 — 루프 종료(<이유>)`.
- 바뀐 게 없거나 `autoCommit` 이 false 면 커밋하지 않는다. 결과 JSON 의 `ledgerCommit` 에 해시가 남는다.

**왜 이렇게 고쳤나.**
- 커밋하지 않으면 stash · checkout 한 번에 그 상태(실패 사유 · 대조표 · 질문)를 잃는다.
- `--only` 인 이유: 다른 파일은 담지 않는다. 사람이 고치던 파일이 원장 커밋에 섞이지 않는다(시험이 확인한다).
- 루프 끝 보고서 명령에 붙인 이유: 명령 실행 에이전트를 더 부르지 않는다.
- 버린 방법: 확인하지 못함.

**시험.** `test_loop_end_commits_only_the_ledger` · `test_loop_end_does_not_commit_without_auto_commit`, `tests/workflow-sim.mjs`(마지막 커밋이 원장만 담는지 단언). 커밋 a3b88a2.

## H3 — `criteria show` 가 ID 를 무시했다

**보고.** `criteria show B4` 가 기준 전체를 출력한다.

**확인.** 맞음. 인자를 무시했다.

**원인.** `commands/criteria.sh` 가 `show) print_review_criteria ;;` 로 인자를 넘기지 않았다(a3b88a2 의 diff).

**반영.**
- `cmd_show`: ID 를 주면 그 항목만 낸다("## <ID>. 제목" 부터 다음 제목 전까지). 여러 ID 도 된다.
- 형식이 아니거나 이 프로젝트의 기준에 없는 ID 는 거부한다.
- ID 가 없으면 지금처럼 전체를 낸다.

**왜 이렇게 고쳤나.** 확인하지 못함 — 당시 기록에 이유가 없다.

**시험.** `test_criteria_show_prints_only_selected_items`. 커밋 a3b88a2.

## H4 — 검토자가 레거시 코드를 보지 않는다

**보고.**
- 검토자는 이번 기능이 건드리지 않은 레거시 코드를 보지 않는다.
- 리뷰 문서의 지적을 기능으로 바꾸는 명령이 있으면 좋겠다.

**확인.** 설계대로다. 검증자는 이번 변경만 본다.

**원인.** 결함이 아니다. 검증자는 이번 변경만 보도록 만들었다.

**반영.**
- 새 명령은 만들지 않았다.
- 있는 경로를 문서에 적었다: 지적을 설계 문서의 기능 분해로 옮긴다 → `design check` → `design import`(스킬 1A).
- 처음에는 README(a3b88a2)에, 지금은 [`docs/guide/ledger.md`](../guide/ledger.md) 의 "사람이 하는 일" 에 있다.

**왜 이렇게 고쳤나.** 있는 경로로 된다. 새 명령을 만들지 않은 다른 이유는 확인하지 못함.

**시험.** 없음 — 문서만 바꿨다. 커밋 a3b88a2.

## H5 — 돈 · 동시성 기능에 동시성 테스트 경고가 없다

**보고.** 돈 · 동시성 기능을 등록할 때 통과 조건에 동시성 테스트가 없으면 경고해 달라.

**확인.** 반영하지 않는다.
- acceptance 는 명령 문자열이라, 그 안에 어떤 테스트가 있는지 하네스가 알 수 없다.
- 키워드 경고는 땜빵이다.

**원인.** acceptance 는 명령 문자열이다. 하네스는 그 명령이 어떤 테스트를 도는지 모른다.

**반영.**
- 코드는 바꾸지 않았다.
- 설계 단계의 기본 동작 점검(spring S1 동시 수정 경합 등)과 설계 검토가 이미 본다.
- 설계 없이 `feature add` 로 바로 등록하면 그 점검을 건너뛰고, 구현 뒤 검증자의 기준(Q3 · B4)에만 기댄다. 이것을 한계로 적었다(처음 README, 지금 [`docs/guide/limits.md`](../guide/limits.md)).

**왜 이렇게 고쳤나.**
- 버린 방법: 키워드로 경고하기 — 땜빵이다. 명령 속 테스트를 알 수 없으니 경고가 맞는지 하네스가 확인할 길이 없다.
- 그 점검은 설계 단계에 이미 있다.

**시험.** 없음 — 문서만 바꿨다. 커밋 a3b88a2.
