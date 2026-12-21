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

## 26 — 구현을 시작한 뒤 acceptance · 설정을 바꾸면 코드 없이 게이트를 통과했다

**원인.** google/anneal 의 방식(규칙을 바꾸는 변경은 바꾸기 전 규칙으로)을 따라 시험해 찾았다(docs/research/anneal.md). `feature start` 뒤 `feature edit --acceptance 'true'` 면 verify 가 통과하고 검증 지시문에 바뀐 표시가 없었다. `.harness/project.json` 의 금지 규칙을 지워도 같았다 — `.harness` 는 diff 에서 빠진다. 현장에서 일어난 기록은 없다.

**반영(0.3.23).**
- 루프 안(`HARNESS_LOOP=1`)의 에이전트는 사람 전용 명령(승인 · 결정 · acceptance 수정 · 기준 · 선택 기능)과 판정 기준 파일 Edit · Write 를 못 한다(훅이 거부). 대화 세션은 그대로다 — 막으면 사람 대신 Claude 가 승인하는 흐름이 병목이 된다(사용자 판단).
- 셸로 고치는 길은 막지 못해 드러낸다: 루프 시작(사전 점검) 때 판정 기준 사본을 두고, 루프 안의 게이트가 바뀐 것을 찾으면 그 기능에 적어 검증자 문맥 · 보고서에 싣는다.

**시험.** `test_loop_agents_cannot_run_human_only_commands` · `test_rules_changed_during_loop_reach_the_reviewer`.

## 27 — test-guard 의 "케이스 수 감소" 를 지키는 시험이 없었다

**원인.** 가드 변이(M08)에서 그 검사를 꺼도 시험 355개가 모두 통과했다. 기존 시험은 케이스를 지우면 단언도 같이 줄어 단언 검사에 먼저 걸렸다.

**반영.** `test_guard_fails_when_case_removed_keeping_assertions`, 그리고 가드 28개의 변이 목록 · 러너(`tests/mutation.mjs`, 모두 잡힘).

## 28 — 없는 단언 함수를 부르는 시험이 통과했다 (15 가 남아 있었다)

**원인.** 시험 러너는 단언 함수의 실패만 센다. 오타 난 함수(`assert_containz`)는 "command not found"(127)로 끝나고 실패 표시가 없었다.

**반영.** 러너에 `set -E` 와 ERR 트랩(127 이면 실패)을 넣었다. 전체 355개에서 오탐 0(조사 에이전트 실측). 시험 `test_runner_catches_calls_to_missing_functions`.

## 29 — 검증자 에이전트가 죽으면 빈 대조표로 반려했다

**원인.** `gateReviewRecord` 는 검증자 에이전트가 API 오류로 죽어 `agent()` 가 null 이면 빈 대조표를 내 "빠진 항목" 반려로 시도를 셌다. 두 번이면 막혔다. 코드로 확인했고 현장 기록은 없다. mosonlab/anneal 이 공급자 용량 거절을 에이전트 실패로 세던 것을 고친 것과 같은 종류다.

**반영.** null 이면 한 번 다시 띄우고, 또 null 이면 반려로 세지 않고 멈춘다(verified 로 남아 다음 실행이 검증부터). 시뮬레이션 실행 14.

## 30 — 사전 점검을 돌리는 실행기만 세션 모델(opus)로 돌았다

30 ~ 32 는 워커별 사용량([../design/worker-usage.md](../design/worker-usage.md))을 만들며 그 표로 찾았다(2026-12-18, 0.3.24).

**원인.** 워크플로우는 역할별 모델(`MODELS`)을 사전 점검 결과에서 받는다. 사전 점검 명령을 돌리는 실행기는 그 결과를 받기 전이라 모델이 비어 세션 모델로 떴다. 현장 실행 하나의 실행기 13개 가운데 그것 하나만 opus 였다(메타의 `modelNotNamed: true`). 기본값 설명에도 "세션 모델로 돈다" 고 알려진 한계로 적혀 있었다.

**반영.** `loop run` 은 설정을 이미 읽는다 — 워크플로우 인자에 `models` 를 넣고, 워크플로우는 그것으로 `MODELS` 를 시작한다. 스킬도 같은 값을 넘긴다. 시험 `test_loop_run_passes_models_to_workflow` · 시뮬레이션 실행 15, 실제 루프에서 preflight 실행기가 haiku 로 떴다.

## 31 — 루프 격리가 local 범위 MCP 를 못 보고, 사용자 범위 화면 확인 MCP 를 조용히 뺐다

현장에서 격리를 켜려다 찾았다. 자세히: [T19](../troubleshooting/T19-isolation-drops-user-mcp-silently.md).

## 32 — 격리한 루프가 하네스를 실어 놓고도 전용 에이전트를 쓰지 않았다

실제 루프의 워커별 사용량 표에서 역할이 모두 `workflow-subagent` 였다. 실행기 한 번 약 28,000 토큰(전용이면 약 8,400). 자세히: [T20](../troubleshooting/T20-loaded-plugin-agents-unused.md).

## 33 — 실행기가 옮겨 적은 JSON 에 줄바꿈이 끼면 "응답 없음" 으로 사전 점검이 실패했다

하네스 비교 실험의 시험 실행에서 찾았다(2026-12-21, [harness-comparison](../research/harness-comparison/README.md)).

**원인.** 워크플로우는 실행기(모델)가 `StructuredOutput` 으로 돌려준 stdout 을 `lastJsonLine` 으로 한 줄씩 읽는다. haiku 실행기가 1,488자 한 줄짜리 사전 점검 결과를 옮기며 토큰 사이(`"runner":"…"` 와 `,"implementer"` 사이)에 줄을 바꿨다 — 두 줄 모두 JSON 이 아니어서 null → "응답 없음" → 루프가 시작하지 못했다.

**반영.** 한 줄씩 안 되면 첫 `{` 부터 전체를 한 번 더 읽는다(토큰 사이 줄바꿈은 JSON 이 허용한다). 시뮬레이션 실행 16(고치기 전에는 실패). 실험의 고정 버전(`bench-prereg-1`)에는 이 결함이 있다 — 본 실험에서 생기면 하네스의 실패로 센다.

## 34 — 루프 격리가 홈 아래 프로젝트의 전역 CLAUDE.md 를 빼지 못했다 · `--settings` 는 마지막 것만 쓰였다

같은 실험의 파일럿에서 찾았다. 자세히: [T22](../troubleshooting/T22-ancestor-claude-md-under-isolation.md).

## 고치지 않은 것

| 찾은 것 | 왜 그대로 두나 |
|---|---|
| 샌드박스 `envFromCommands` 가 `loop run` 한 번에 두 번 돈다(사전 점검 · 명령 만들기) | `java_home` 한 번 정도의 비용이다. 결과를 넘기려면 두 프로세스 사이에 파일을 둬야 해 얻는 것보다 복잡하다 |
| 루트의 `loop.headless.sandbox.allowedDomains` 가 워크스페이스 프리셋 목록을 모두 대신한다 | 배열은 통째로 바꾸는 설정 규칙대로다. 목록을 일부러 좁힌 프로젝트가 있을 수 있어 의미를 바꾸지 않고 안내를 고쳤다(`docs/guide/loop.md`) |
| `design features --json` 의 `claudeDesign` 이 링크 문자열이다(원장은 `{link, screens}`) | `feature add --claude-design 링크` 에 넘기는 입력 모양이다. 원장 모양은 add 가 만든다 |
| 격리한 루프의 본 세션이 기본 모델(opus)로 돈다 | 아래 ① |
| 실행기가 부를 때마다 캐시를 약 6,960 토큰 새로 쓴다 | 아래 ② — 까닭 확인, 격리로 준다 |

① 실제 루프(격리, 기능 하나)에서 본 세션이 opus 로 5 요청 · 입력 127,330 을 썼다. 워커 13개 합(190,921)의 3분의 2 다. 다만 기능 수와 상관없이 실행마다 한 번 드는 값이다. 본 세션 모델을 낮추면, 모델을 정하지 않은 역할(격리하지 않은 루프의 구현자 · 검증자)도 따라 내려간다. 본 세션 모델만 따로 정하는 설정을 만들지는, 현장 실행 여러 번의 표를 보고 정한다.

② 현장 실행(격리 안 함)에서 실행기 하나가 약 21,000 토큰을 썼고, 그중 약 6,960 이 첫 요청마다 캐시 쓰기였다. 2026-12-19 에 까닭을 확인했다 — Claude Code 가 공통 알림(CLAUDE.md · 사용자 맥락)을 명령 앞에 두고, 그 사이에 캐시 표시를 두지 않는다. 명령이 다르면 공통 알림을 다시 쓴다. 표시 자리는 하네스가 옮길 수 없다. 대부분이 전역 CLAUDE.md · 사용자 맥락이라 루프 격리로 약 1,080 까지 준다([worker-session-cost.md](../research/worker-session-cost.md) 실측 7).
