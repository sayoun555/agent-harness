# 하네스 스스로 찾은 것 (2)

목차: [README](README.md) · 앞: [found-by-harness.md](found-by-harness.md)

16~25 는 하네스 워크플로우 문서를 다시 쓰며(2026-12-08, `docs/workflows/`) 코드를 읽고 실제로 돌려 보다 찾았다. 문서 에이전트가 찾아 보고한 것을 하네스 세션이 재현한 뒤 고쳤다(0.3.21 · 0.3.22).
고치지 않은 것도 끝에 적는다.

## 16 — 워크플로우의 사전 점검 실패가 "끊긴 실행" 으로 기록됐다

**원인.** 워크플로우가 사전 점검에서 멈추면 `trace report --stop-reason` 없이 돌아가 loop-end 가 남지 않았다. `loop run` 은 loop-end 가 늘었는지로 끝까지 돌았는지 보므로(`run_once`), 끊긴 실행으로 보고 진행 중 기능을 보관하고 종료 1 로 끝냈다. `commands/trace.sh` 는 `preflight-failed` 를 받을 준비가 돼 있었는데 아무도 보내지 않았다.

**반영.** 워크플로우가 loop-end(`preflight-failed`)를 남기고 돌아간다. 실행기(haiku) 한 번이 더 든다 — 없으면 진행 중 기능이 보관되고 종료 1 이라 그쪽이 비싸다.

**시험.** `workflow-sim-recovery.mjs` 실행 4(실행기는 사전 점검 · 보고서 둘, 끝 기록에 `preflight-failed`).

## 17 — 계정 한도로 끊긴 실행 뒤 `--wait-for-reset` 이 기다리지 않았다

**원인.** 끊긴 실행(loop-end 없음)은 `stop_unfinished_loop` 가 그 자리에서 `die` 해, 사용량 한도 대기 판정까지 가지 못했다.

**반영.** 끊긴 실행을 기록만 하고 부른 쪽이 정한다. `--wait-for-reset` 이고 끊긴 뒤 사용량이 기준에 닿아 있으면(한도로 끊긴 것) 리셋을 기다려 다시 돈다. 기준 아래면 예전처럼 종료 1.

**시험.** `test_loop_waits_for_reset_after_a_usage_cut`.

## 18 — `loop stop --now` 가 하던 시도를 되살리지 않는 보관으로 치웠다

**원인.** `finish_stopped_loop` 가 `park`(참고용 보관)를 불렀다. 끊긴 실행은 `park --resume`(다음 구현이 되살림)인데, 사람이 멈춘 시도만 다음 구현자가 처음부터 다시 했다. 그렇게 고른 이유는 기록에 없었다.

**반영.** 끊긴 실행과 같은 `park_in_flight_for_resume` 을 쓴다. 버리려면 사람이 `feature reset`.

**시험.** `test_loop_stop_now_ends_running_loop_and_parks_in_flight`(되살린 시도가 트리에 돌아온다).

## 19 — 커밋 운용에서 승인 뒤 원장이 수정됨으로 남았다

**원인.** `cmd_approve` 가 커밋(`record_passing`) 뒤에 `drop_parked` 로 `parked: null` 을 썼다. 승인 커밋의 원장은 지운 브랜치를 가리켰고 트리에는 원장 수정이 남았다.

**반영.** 기록 전에 `parked` 를 비워 승인 커밋에 담는다. 기록이 실패하면 되살려 보관본으로 되돌린다. 보관본(브랜치 · 패치)은 기록이 성공한 뒤 지운다(`delete_parked_store`).

**시험.** `test_approve_commits_ledger_without_parked_mark`(커밋 훅이 막으면 보관 표시가 돌아오는 것까지).

## 20 — 경량 모드 · 커밋 운용에서 기록 뒤 원장이 수정됨으로 남았다

**원인.** 검토 전 표시와 기록 전후 트리(`recordedChange`)를 커밋 뒤에 썼다.

**반영.** 커밋 운용이면 커밋 전에 쓴다. 기록 뒤 트리는 커밋이 담는 작업 트리 전체(`git add -A`)의 스냅숏과 내용이 같아, 묶음 검증이 보는 diff 가 그대로다. 기록이 실패하면 표시를 지운다.

**시험.** `test_light_record_in_commit_mode_leaves_clean_tree`.

## 21 — 설계 검사가 보안 칸의 항목을 보지 않아 `design import` 가 도중에 멈췄다

**원인.** 없는 보안 항목(S99)은 `feature add --security` 만 막았다. `design check` 는 통과하고, import 가 기능을 하나씩 넣다 그 줄에서 종료 2 — 앞 기능은 원장에 남았다.

**반영.** 검사를 `lib/criteria.sh:security_mark_unknown_items` 로 옮겨 `feature add` 와 `design check` 가 같은 함수를 쓴다.

**시험.** `test_design_check_rejects_unknown_security_items`(check 에서 막혀 아무 기능도 넣지 않는다).

## 22 — 검증 제출이 인자를 확인하기 전에 부작용 되돌리기를 써 버렸다

**원인.** `cmd_review` 가 `undo_review_side_effects`(검증자가 일을 시작한 때의 기록을 한 번 쓰고 지움) 뒤에 대조표 파일이 있는지 봤다. 파일이 없어 사용 오류로 끝나면, 다시 낼 때 그 사이 부작용을 되돌리지 못했다.

**반영.** 인자(대조표 · `--approve` · `--reject --reason`)를 먼저 확인한다.

**시험.** `test_review_undoes_side_effects_of_tools_the_reviewer_ran`(파일 없는 제출 뒤에도 기록이 남는다).

## 23 — WSL1 을 알아보지 못했다

**원인.** `sandbox_platform_problem` 은 `uname -s` 만 봐 WSL1(Linux 로 나옴)을 지나쳤다. bubblewrap 이 깔려 있으면 사전 점검을 통과하고 claude 의 `failIfUnavailable` 에서야 멈췄다.

**반영.** `uname -r` 이 "Microsoft" 면 WSL1 로 보고 멈춘다(WSL2 는 "microsoft-standard-WSL2"). 실제 WSL1 에서는 돌려 보지 못했다 — 커널 이름 형식으로 판정한다.

**시험.** `test_preflight_stops_sandbox_loop_where_it_cannot_run`(가짜 uname 으로 WSL1 · WSL2).

## 24 — perl 이 없으면 명령 시간 제한이 없었다

**원인.** `with_timeout` 은 perl 의 alarm 만 썼다. 사용량 읽기(30초) · 샌드박스 env 계산(10초)이 perl 없는 기계에서 제한 없이 돌 수 있었다.

**반영.** perl 이 없으면 coreutils 의 `timeout`, 둘 다 없으면 예전처럼 제한 없이.

**시험.** 없음 — perl 을 뺀 PATH 를 만들면 다른 명령까지 빠져 시험이 흔들린다. 코드 확인만 했다.

## 25 — 없는 보안 항목 오류의 "있는 것" 이 macOS 에서 비었다

**원인.** `paste -sd ' ' <<<"$known"` 에 `-` 가 없었다. BSD paste 는 파일 인자가 없으면 표준 입력을 읽지 않고 사용법을 낸다. 종료 코드는 그대로 2 라 시험이 지나갔다.

**반영.** `-` 를 붙였다(0.3.21). 지금은 `security_known_items_text` 한 곳이다.

**시험.** `test_security_items_limit_criteria`("있는 것: S1 S2" 를 본다).

## 고치지 않은 것

| 찾은 것 | 왜 그대로 두나 |
|---|---|
| 샌드박스 `envFromCommands` 가 `loop run` 한 번에 두 번 돈다(사전 점검 · 명령 만들기) | `java_home` 한 번 정도의 비용이다. 결과를 넘기려면 두 프로세스 사이에 파일을 둬야 해 얻는 것보다 복잡하다 |
| 루트의 `loop.headless.sandbox.allowedDomains` 가 워크스페이스 프리셋 목록을 모두 대신한다 | 배열은 통째로 바꾸는 설정 규칙대로다. 목록을 일부러 좁힌 프로젝트가 있을 수 있어 의미를 바꾸지 않고 안내를 고쳤다(`docs/guide/loop.md`) |
| `design features --json` 의 `claudeDesign` 이 링크 문자열이다(원장은 `{link, screens}`) | `feature add --claude-design 링크` 에 넘기는 입력 모양이다. 원장 모양은 add 가 만든다 |
