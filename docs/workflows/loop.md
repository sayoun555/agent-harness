# 루프 한 바퀴

[목차](README.md) · 설정 · 이유: [루프 안내](../guide/loop.md) · 바퀴 안의 판정: [게이트](gate.md) · [독립 검증](review.md) · [기록](record.md)

## 한 줄 요약

사람(또는 cron)이 `harness loop run` 을 부르면, 셸이 토큰 0 으로 점검한 뒤 headless claude 의 루프 워크플로우가 바퀴마다 사용량을 보고 대기 기능 하나를 골라 새 구현자 → 게이트 → 새 검증자 → 기록을 돌리고, 끝에 회귀 점검 · 보고서 · 원장 커밋을 남긴다.

## 그림

**실행 한 번** — 셸(모델 밖) · 하네스 CLI · 워크플로우 · 에이전트가 무엇을 넘기는가.

![루프 한 바퀴 — 개요](img/loop.svg)

![루프 한 바퀴 — 자세히](img/loop.detail.svg)

**한 바퀴** — 고른 기능 하나가 구현에서 기록까지 가는 길과, 답을 잃었을 때 이어 가는 곳.

![한 바퀴 — 개요](img/loop-lap.svg)

![한 바퀴 — 자세히](img/loop-lap.detail.svg)

**경량 모드**(`loop.mode: light`) — 구현자가 게이트까지, 검증은 루프 끝에 한 번.

![경량 모드 — 개요](img/loop-light.svg)

![경량 모드 — 자세히](img/loop-light.detail.svg)

**단독 모드**(`loop.mode: solo`) — 구현자 하나가 기능 여럿을 차례로, 검증은 경량과 같이 루프 끝에. 흐름은 따로: [solo-mode.md](solo-mode.md).

**끝나는 길 · 다시 도는 길** — 멈춤 요청 · 사용량 · 끊김 · 리셋 대기.

![끝나는 길 — 개요](img/loop-stop.svg)

![끝나는 길 — 자세히](img/loop-stop.detail.svg)

그림은 `flows/loop.json` · `loop-lap.json` · `loop-light.json` · `loop-stop.json` 에서 그린다(`harness flow render loop`).

## 단계

1. **셸 → 모델 전 점검** → `feature preflight` 와 고를 수 있는 대기 기능 수. 실패면 종료 1, 0개면 종료 0 — 모델을 부르지 않는다. `commands/loop.sh:cmd_run` · `ready_or_exit` · `pending_count`
2. **셸 → headless claude** → 잠금 · 지난 멈춤 요청 지우기 · 워크플로우 사본 · `claude -p --output-format json` 에 Workflow 호출 프롬프트(인자에 역할별 모델 — 사전 점검 실행기부터 그 모델). 화면 확인 · Figma 에이전트 정의는 서버를 적어 `--agents` 로. `run_once` · `claude_command` · `loop_prompt` · `lib/shim.sh:ensure_workflow_copy` · `prepare_agent_mcp`
3. **하네스 → 워크플로우의 사전 점검** → 끊긴 진행 중 표시를 풀고 검증 뒤 바뀐 기능을 다시 연다. 결과로 이번 실행의 에이전트 · 모델 · 모드를 정한다. `commands/feature/prepare.sh:cmd_preflight`
4. **하네스 → 바퀴마다 사용량 · 멈춤** → `loop tick` 한 번. 한도 · 예상 · 몫 · 멈춤 요청이면 8 로. `commands/loop.sh:cmd_tick` · `workflows/feature-loop.js:sessionPercentOf`
5. **하네스 → 다음 기능** → 진행 중인 기능 먼저, 그다음 원장 순서. 없으면 8 로. `commands/feature/query.sh:cmd_next` · `lib/features.sh:next_pending_id`
6. **구현자 → 구현** → 새 에이전트가 `feature start ID` 의 지시문대로. `workflows/feature-loop.js:implement` · `spawn` · `lib/prompts.sh:emit_implement_prompt`
7. **워크플로우 → 범위 → 게이트 → 검증 → 기록** → 결과를 세고 4 로(아래 "한 바퀴"). `workflows/feature-loop.js:runSequential` · `gateReviewRecord`
8. **하네스 → 끝 점검** → 통과 기능의 acceptance 재실행 · 전체 테스트. 멈춤이면 건너뛴다. `commands/feature/gate.sh:cmd_audit`
9. **하네스 → 대기 판정 · 보고서 · 원장 커밋** → 남은 기능으로 끝난 이유를 정하고 `trace report --stop-reason`. `commands/trace.sh:cmd_report` · `lib/report.sh:build_report`
10. **셸 → 끝까지 돌았나 · 비용 · 워커별 사용량** → `loop-end` 수 비교 · 비용 기록 · 대화 기록에서 워커별 사용량(흐름: [worker-usage.md](worker-usage.md)). 끊겼으면 보관 · 종료 1, 끝까지 돌았으면 보고서를 다시 만든다. `commands/loop.sh:run_once` · `loop_end_count` · `record_worker_usage` · `record_unfinished_loop`

### 한 바퀴 — 구현에서 기록까지

1. **워크플로우 → recheck 면 게이트로** · 아니면 구현자 정의 고르기. `recheckOnly` · `implementerOf`
2. **구현자 → 구현 · 판단 요청** → filesChanged 또는 needsDecision. `lib/prompts.sh:implement_prompt`
3. **하네스 → 범위 적기**(커밋 없는 운용) → 겹치면 이번 바퀴 끝. `claimChangedFiles` · `cmd_claim`
4. **하네스 → 판단 요청** → needs-decision, 변경 보관. `claimThenAsk` · `askIfNeeded` · `cmd_ask`
5. **하네스 → 게이트** → 답을 잃으면 원장을 읽어 verified 면 이어 간다. `gateReviewRecord` · `reached`
6. **검증자 → 대조표 파일** → `.harness/verdicts/ID.json`. `reviewPrompt` · `reviewerOf`
7. **하네스 → 판정 제출** → 안 적히면 한 번 더, 그래도면 루프를 멈춘다. `submitVerdict`
8. **하네스 → 기록** → passing 또는 awaiting-approval. `commands/feature/record.sh:cmd_record`
9. **워크플로우 → 결과 · 반복 감지** → 같은 결과 두 번이면 stuck. `repeatsWithoutProgress`

### 경량 모드 — 검증은 루프 끝에 한 번

1. **워크플로우 → 경량 · 순차로** → `parallel` 무시. `workflows/feature-loop.js` · `check_mode_config`
2. **구현자 → 구현 + `feature verify` 를 스스로** → 통과할 때까지 고친다. `runLight` · `implement_mode_rules`
3. **하네스 → 검토 전으로 기록** → `feature record ID [--files]`, 필요하면 여기서 verify. `cmd_record`
4. **워크플로우 → 바퀴 결과** → 다음 바퀴. `runLight` · `reached`
5. **워크플로우 → 검토 전 목록** → 사용량 · 예산 · 멈춤으로 끝났으면 미룬다. `workflows/feature-loop.js`
6. **묶음 검증자 하나 → 기능마다 대조표**. `batchReviewPrompt` · `emit_batch_review_prompt`
7. **하네스 → 묶음 제출** → 승인 · 반려(다시 엶) · missing. `cmd_review_batch` · `review_recorded`
8. **하네스 → 끝 점검 · 보고서**(`--mode light`). `cmd_audit` · `cmd_report`

### 끝나는 길 · 다시 도는 길

1. **사람 → `loop stop [--now]`** → stop 파일, `--now` 는 claude 를 끝낸다. `cmd_stop` · `kill_tree`
2. **하네스 → 다음 tick 이 요청을 읽고 지운다** → stopped, audit 건너뜀. `cmd_tick`
3. **워크플로우 → 사용량 멈춤** → usage-limit. `sessionPercentOf`
4. **하네스 → 끝 기록** → loop-end, 남은 시도 보관, 원장 커밋. `park_attempts_left_in_tree`
5. **셸 → 끊김 · `--now` 마무리** → 보관 · 보고서. `finish_stopped_loop` · `record_unfinished_loop`
6. **셸 → 리셋 기다리기** → 600초마다 사용량. `wait_for_usage_reset` · `wait_or_stop`
7. **셸 → 사전 점검부터 다시** → `ready_or_exit` · `run_once`
8. **하네스 → 보관본 되살리기** → 다음 `feature start` 에서. `lib/prompts.sh:resume_after_decision`

## 코드 단위 — 무엇을 왜

### `commands/loop.sh:cmd_run` · `ready_or_exit`

- **받는 것 → 돌려주는 것:** `--max` · `--parallel` · `--plugin-dir` · `--dry-run` · `--detach` · `--wait-for-reset [--weekly-cap N]`. 종료 0(실행 · 할 일 없음) · 1(점검 실패 · 끊김) · 2(사용법) · 3(설정) · 4(이미 실행 중).
- **하는 일:** `ready_or_exit` 가 `feature preflight --json` 을 셸에서 돌리고 고를 수 있는 기능(`JQ_READY`)을 센다. 사용량만 막았고 `--wait-for-reset` 이면 `USAGE_WAIT` 를 돌려 기다리게 한다. `--dry-run` 은 넘길 명령과 프롬프트만 출력한다.
- **왜:** 워크플로우의 사전 점검은 첫 버전(5e7654a)부터 있었다. 셸 점검은 트리거를 더할 때(83ed917) "할 일이 없으면 토큰 0" 으로 들어왔다 — cron 은 할 일이 없어도 부른다. 시험: `test_loop_run_skips_model_when_nothing_pending` · `test_loop_run_refuses_second_run_while_locked`.

### `commands/loop.sh:run_once` · `loop_end_count`

- **하는 일:** 잠금 1~3줄에 loop run pid · 로그 · claude pid 를 적고 그 자리에서 claude 가 된다(`exec`). 끝나면 trace 의 `loop-end` 수를 실행 전과 견주고, 결과 JSON 의 비용 · 토큰 · 턴을 `loop-run` 으로, 워커별 사용량을 `loop-usage` 로 남긴다(`run_cost_json` · `record_worker_usage` — [worker-usage.md](worker-usage.md)).
- **`prepare_agent_mcp`(사전 점검보다 먼저):** 화면 확인 · Figma 에이전트가 쓸 MCP 서버를 그 정의에 적어 `.harness/runs/agents.json` 으로 만들고 `claude --agents` 로 넘긴다. 왜: 서버가 본 세션 · 다른 에이전트에 실리지 않고, 격리해도 빠지지 않는다. 사전 점검이 같은 파일(`HARNESS_AGENT_DEFS`)로 이름 · 연결을 센다 — 흐름 · 실측은 [agent-mcp 설계](../design/agent-mcp.md) · T21.
- **`loop_settings_json`:** `claudeArgs` 의 `--settings` · 샌드박스 · 격리의 전역 CLAUDE.md 제외(`claudeMdExcludes`)를 한 객체로 합쳐 `--settings` 를 한 번만 넘긴다. 왜: claude 는 여러 번 주면 마지막 것만 쓰고, 홈 아래 프로젝트는 상위 폴더 탐색으로 전역 CLAUDE.md 가 실려 `--setting-sources` 로 막히지 않는다(T22).
- **왜 pid:** `loop stop --now` 가 끝낼 대상이다(현장 보고 K1). **왜 `loop-end` 를 세나:** 끊겨도 종료 코드는 0 이고 로그 문구는 버전마다 다르다(J1). 시험: `test_loop_run_waits_for_workflow_and_fails_when_cut` · `test_loop_run_records_headless_cost`.

### `workflows/feature-loop.js:runHarness` · `lastJsonLine` · `spawn`

- **하는 일:** 하네스 명령 하나마다 실행기 에이전트를 띄워 "그대로 실행하고 exitCode 와 stdout 원문만" 받는다. stdout 의 마지막 JSON 줄만 읽는다. 전용 정의를 띄우지 못하면 이번 실행 동안 기본 에이전트로 바꾸고 이유를 `agentsFallback` 에 남긴다.
- **왜 명령마다 에이전트:** Workflow 에는 셸이 없다 — 실행기 하나에 5~15초의 구조 비용이다([측정](../field-reports/measurements.md)). 실행기는 명령 원문만 돌려주니 기본 haiku(현장 보고 O12), 추론 노력은 늘 `low` 다(guide/loop.md, `low` 의 근거는 확인하지 못함). 전용 정의는 실행기 하나에 약 8천~1만 토큰, 기본 에이전트는 약 4만 6천이었다(하네스 스스로 찾은 것 10). 기본으로 바꾼 사실을 보고서에 남기는 것은 낡은 플러그인 캐시로 매번 그렇게 돌았기 때문이다(H13).

### `commands/feature/prepare.sh:cmd_preflight`

- **하는 일:** 사용량 · effort · models · mode · 샌드박스 · 플러그인 · 원장 · drift 재오픈 · 작업 트리 · 포맷 · 빌드 빈자리를 본다. 막는 것은 `problems`, 알리는 것은 `notes`. MCP 는 막지 않고 상태만 싣는다.
- **왜:** 한도 위에서 루프가 실행기 5개를 띄운 뒤에야 멈췄다(O5). 커밋 운용의 트리 검사는 원장을 뺀다 — 막힌 기능 하나가 다음 루프를 막았다(원장 퍼즈 4). 포맷이 루프 전부터 실패하면 모든 기능이 남의 코드 때문에 막힌다(`check_format_ready` 주석). 시험: `test_commit_mode_preflight_releases_stale_in_flight_marks` · `test_preflight_carries_loop_models`.

### `commands/loop.sh:cmd_tick` + 워크플로우의 사용량 판정

- **하는 일:** `usage_json`(`claude -p /usage`, 30초 한도) + stop 파일(읽으면 지우고 `loop-stop accepted`) + `--spent` 를 trace `tick` 으로. 워크플로우는 바퀴 사이 오른 폭의 최댓값(`largestStep`)과 이 루프가 쓴 세션 %p(`usedPercent`)를 센다. 리셋으로 내려간 바퀴는 세지 않는다.
- **왜:** N2 · O6 · K1 · V1(그림 4번). `/usage` 는 토큰 0 · 약 3초다(`lib/usage.sh` 머리 주석, 아래 예시에서 3.8초). `--bare` 는 구독 사용량을 내지 않아 버렸다(later-requests 2). 기준 90 이라는 값의 근거는 확인하지 못함. 토큰 예산 하한 50,000(`BUDGET_FLOOR`)의 근거도 확인하지 못함.

### `commands/feature/query.sh:cmd_next` · `lib/features.sh:next_pending_id`

- **하는 일:** `JQ_READY`(pending · `dependsOn` 모두 passing · `waitsFor` 없음) 가운데 `JQ_PICK_ORDER`(진행 중 먼저). `--fields` 로 필요한 칸만, 없으면 `{}`.
- **왜:** J17 · H7 · E9 · E6(그림 5번). 원장 전체 읽기 12번이 에이전트 시간의 45%, 출력 토큰의 81%였다([측정](../field-reports/measurements.md)). 시험: `test_next_picks_in_flight_feature_first` · `test_next_waits_until_dependency_is_recorded` · `test_ledger_reads_can_pick_fields`.

### `commands/feature/manage.sh:cmd_start` → `lib/prompts.sh:emit_implement_prompt`

- **하는 일:** 기준 범위를 정하고, 판단 대기 · 끊김으로 보관한 변경이 있으면 되살린 뒤(`resume_after_decision`), 지시문을 내고 `implementedUnder`(기준 버전 · 모드)와 trace `implement` 를 남긴다. 모드는 sequential · isolated · shared · light · solo(단독 — 흐름: [solo-mode.md](solo-mode.md)).
- **왜:** 지시문은 루프 · 스킬 · 사람이 같은 것을 쓰고 에이전트가 직접 받아 간다(B14). 보기만 하는 `prompt implement` 와 나눴다(H6). 기준 버전을 남겨 검증 때 구현 뒤 더해진 기준을 알린다(C3). 시험: `test_prompt_implement_only_reads_and_start_marks`.

### `workflows/feature-loop.js:gateReviewRecord` · `reached` · `submitVerdict`

- **하는 일:** verify → 검증자 → 제출 → record. 각 명령의 답이 없거나 `result: error` 면(`lostReply`) 그 기능의 status 만 읽어 기대한 상태면 이어 간다. 제출이 안 적히면 한 번 더 내고, 그래도면 `halt` 로 루프를 멈춘다.
- **왜:** 답만 잃은 승인이 기록되지 않았다(E4). 제출이 막힌 기능이 verified 에 남은 채 루프가 다음 기능으로 갔다(J10). 버림: 루프가 verified 도 고르기 — 멈추고 파일로 내면 된다(J10). 시험: workflow-sim-recovery 실행 1 · 6.

### `workflows/feature-loop.js:repeatsWithoutProgress`

- **하는 일:** 기능마다 직전 결과의 키(노드 · 결과 · 사유 · 시도 번호)를 기억해, 같은 키가 연속이면 참.
- **왜:** 원장은 게이트 실패 · 반려만 센다. 거부 · 응답 없음 · 겹침은 세지 않아 18바퀴 26분을 돌았다(E4). 시도 번호가 키에 있어 원장이 센 반복은 원장 한도(시도 3 · 같은 실패 2)가 맡는다. 버림: stuck 인 기능만 건너뛰고 계속 — 같은 원인이 다른 기능도 막는 경우가 많다(E4).

### `commands/feature/gate.sh:cmd_audit` · `audit_full_tests`

- **하는 일:** drift 재오픈 → 통과 기능마다 acceptance(빌드 잠금 안) → 실패면 pending · `audit 회귀` · 전체 출력 로그 → `testCommandWhen: audit` 인 곳의 전체 테스트. 결과 `{regressed, drifted, testsFailed}`.
- **왜:** 모델이 고른 일부가 아니라 전부를, 결정론으로 다시 본다(research/autonomous-coding.md "회귀"). 전체 테스트 실패는 어느 기능 탓인지 모른다 — 기능마다 잡으려면 `tests-per-feature`(X1). 시험: `test_feature_audit_detects_regression` · `test_full_tests_run_at_audit_by_default`.

### `commands/trace.sh:cmd_report`

- **하는 일:** `--stop-reason` 이면 `loop-end` → (커밋 운용) `park_attempts_left_in_tree` → `build_report` → `commit_ledger_at_loop_end`(`git commit --only -- 원장`). `--spent` 는 마지막 tick 으로.
- **왜:** H8 · O11 · later-requests 1(그림 9번). 보고서를 gitignore 된 `.harness/runs/` 에 두는 것은 커밋 운용의 사전 점검이 더러운 트리로 실패하지 않게다(later-requests 1). 시험: `test_loop_end_commits_only_the_ledger` · `test_trace_report_documents_problems_and_fixes`.

### `workflows/feature-loop.js` 끝 판정 — `readyNow` · `waiting` · `needsHuman`

- **받는 것:** 끝 점검 뒤 다시 읽은 원장 요약.
- **하는 일:** 고를 기능이 없어 끝났을 때만 이유를 고친다. 위에서부터 처음 맞는 것 하나다: 고를 수 있는 기능 → `more-work`, 기다리는 기능 → `waiting`, 판단 대기 · 승인 대기 · 막힘 → `needs-human`, 없으면 `all-done`.
- **왜:** 이유 한 단어만 보는 곳(커밋 제목 · 무인 실행의 바깥 스크립트)이 남은 일을 다 된 것으로 읽었다(H7 · AA3 · [T25](../troubleshooting/T25-all-done-with-decision-left.md)). `waiting` 이 `needs-human` 보다 먼저인 것은 무엇을 풀어야 하는지까지 주기 때문이다. 시험: `workflow-sim-recovery.mjs` 실행 5 · 13 · 17.
- **버림:** 셋을 `waiting` 으로 합치기 — 기다리는 기능이 없어 목록이 빈다(T25).

### `workflows/feature-loop.js:runLight` · `commands/feature/record.sh:cmd_record`(경량)

- **하는 일:** 구현자 하나 → `feature record ID [--files]` 한 번. `cmd_record` 가 경량이면 claim → (pending 이면) `cmd_verify` → 기록 + `unreviewed` · `recordedChange`. 답이 두 줄(verify 결과 · record 결과)이라 루프는 마지막 줄을 읽는다.
- **왜:** 기능마다 에이전트를 줄인다(그림 경량 2번). 대가: 검증 전에 기록돼 뒤 기능이 반려될 기능 위에 쌓일 수 있다(guide/loop.md). 실제 운행 둘에서 회귀가 끝까지 숨었다(X1 · Z1).

### `commands/feature/gate.sh:cmd_review_batch` · `review_recorded`

- **하는 일:** `unreviewed_ids` 마다 대조표 파일이 있으면 판정한다. 승인 → `unreviewed` · `recordedChange` 지움. 반려 → `record_failure`("리뷰 반려(기록 뒤 검증)") · pending. 파일 없음 → missing.
- **왜:** 기록된 코드는 park 가 보관하지 않는다 — 다음 시도가 그 위에서 고친다(Z2). 시험: `test_light_mode_records_gated_feature_and_batch_review_settles_it`.

### `commands/loop.sh:cmd_stop` · `finish_stopped_loop` · `record_unfinished_loop`

- **하는 일:** 기본은 stop 파일만. `--now` 는 claude 트리를 끝내고, `run_once` 가 진행 중 기능을 `park_in_flight_for_resume`(다음 구현이 되살림) 후 stopped 보고서. 끊긴 실행도 같은 보관 후 interrupted 보고서 — `--wait-for-reset` 이고 끊긴 뒤 사용량이 기준에 닿아 있으면 리셋을 기다리고, 아니면 종료 1.
- **바뀐 것(0.3.22):** 예전에는 `--now` 가 되살리지 않는 보관(`park`)을 해 다음 구현자가 하던 일을 처음부터 다시 했고, 그 이유는 기록에 없었다. 끊긴 실행은 `--wait-for-reset` 이어도 바로 종료 1 이었다. 시험: `test_loop_stop_now_ends_running_loop_and_parks_in_flight` · `test_loop_waits_for_reset_after_a_usage_cut`.
- **왜:** K1 · N2(그림 끝나는 길 1 · 5번). `--now` 를 사람 park 로 보관하는 이유는 확인하지 못함. 시험: `test_loop_stop_now_ends_running_loop_and_parks_in_flight` · `test_unfinished_loop_parks_in_flight_attempt_for_resume`.

### `commands/loop.sh:wait_for_usage_reset`

- **하는 일:** `after-stop` 은 멈춘 뒤 세션 % 가 처음 읽은 값보다 내려가야, `below`(사전 점검이 막음)는 기준 아래면 돈다. 사정은 잠금 4줄 → `loop status`. 주간 상한 · 5번 못 읽음 · 멈춤 요청이면 끝.
- **왜:** M2 · N2 · Q2(그림 끝나는 길 6번). 시험: `test_loop_waits_for_usage_reset_and_stops_at_weekly_cap`.

## 갈림길

| 상황 | 어떻게 알아채나 | 다음 |
|---|---|---|
| 점검 실패(셸) | `ready_or_exit` problems | 종료 1, 모델 안 부름 |
| 고를 기능 0 | `pending_count` | 종료 0, 모델 안 부름 |
| 이미 실행 중 | 잠금 pid 가 살아 있음 | 종료 4 |
| 워크플로우 점검 실패 | preflight `ok: false` | loop-end(`preflight-failed`)를 남기고 돌아감 |
| 사용량 · 예상 · 몫 | `loop tick` | `usage-limit` → audit · 보고서 |
| 사람이 `loop stop` | `stopRequested` | `stopped`, audit 건너뜀 |
| 20바퀴 · 토큰 예산 | 바퀴 수 · `budget` | `max-iterations` · `budget` |
| 고를 기능 없음 · 모두 통과 | `feature next` 가 `{}` | `all-done` |
| 끝 단계 사이에 고를 기능이 생김 | `readyNow` | `more-work`, 한 번 더 돈다 |
| 앞 기능 · 사람 작업을 기다리는 기능만 남음 | `waiting` 목록 | `waiting` |
| 판단 대기 · 승인 대기 · 막힘만 남음 | `needsHuman` | `needs-human`, 다시 돌지 않는다 |
| 선택 답 없음 · 거부 | `lostReply` | `ledger-unreadable` |
| 판단 요청 | `needsDecision` | needs-decision, 변경 보관 |
| 범위 겹침 | claim `overlap` | 이번 바퀴 끝 |
| 게이트 실패 · 반려 | `result` | pending · 한도면 blocked |
| 명령 답을 잃음 | 답 없음 · `error` | 원장 다시 읽기(`reached`) |
| 판정이 안 적힘 | 두 번 내도 verified | `stuck`(not-recorded) |
| 같은 결과 두 번 | `repeatsWithoutProgress` | `stuck` |
| 위험 파일 | `awaiting-approval` | 사람 승인 |
| 워크플로우가 끊김 | `loop-end` 수 그대로 | 보관 · `interrupted` · 종료 1 |

판단 대기 · 승인 대기 · 막힘 · 기다리는 기능은 결과 JSON 과 보고서의 "사람이 할 일" 에 나온다.

## 실제 예시

빈 저장소(generic 프리셋, 커밋 운용)에 `greet` 와 그것에 의존하는 `bye` 를 두고 돌렸다. `<저장소>` 는 임시 폴더다.

```
$ harness loop run --dry-run        # 플러그인이 다른 폴더에만 설치된 상태
⛔ preflight 실패
   - 플러그인 agent-harness@agent-harness 이 이 프로젝트 설정에서 켜져 있지만 이 프로젝트에 닿는 설치가 없다(다른 폴더에만 설치됨) — …
harness: 사전 점검 실패 — 모델을 부르지 않았다
$ harness loop run --dry-run        # 플러그인을 끈 뒤
CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS=0 claude -p --output-format json --permission-mode acceptEdits --allowedTools Bash\,Read\,Edit\,Write\,Glob\,Grep\,Workflow\,Agent <프롬프트>

하네스 루프를 실행한다. 다른 일은 하지 않는다.
Workflow 도구를 다음 인자로 한 번 호출한다: { "scriptPath": "<저장소>/.harness/bin/feature-loop.js", "args": {"maxIterations":20,"parallel":1,"agents":{},"projectRoot":"<저장소>"} }
끝나면 워크플로우가 돌려준 결과 JSON 을 그대로 출력한다. 요약하거나 고치지 않는다.
```

바퀴 앞의 두 명령(실행기가 부르는 것과 같다). `loop tick` 은 3.8초 걸렸다.

```
$ harness loop tick --json --spent 0
{"result":"ok","limits":[{"name":"Current session","percent":54,…},…],"highest":89,"stopPercent":90,"budgetPercent":0,"stop":false,"summary":"세션 54% · 주간(전체) 89% · 주간(Fable) 0%","stopRequested":false}
$ harness feature next --json --fields id,attempts,figma,recheck
{"id":"greet","attempts":0,"figma":null,"recheck":null}
$ harness loop stop
⏸ loop: loop run 이 돌고 있지 않다 — 세션에서 돌고 있는 루프면 다음 기능을 시작하기 전에 멈춘다
$ harness loop tick --json --spent 1200        # → …,"stopRequested":true}  다시 부르면 false
$ tail -n 2 .harness/trace.jsonl
{"ts":"2026-12-08T10:24:34Z","event":"loop-stop","result":"accepted"}
{"ts":"2026-12-08T10:24:34Z","event":"tick","outputTokens":1200,"session":54,"week":89}
```

경량 모드를 손으로 한 바퀴씩 — 구현자 대신 파일을 쓰고, 검증자 대신 대조표를 손으로 썼다(`bye` 는 REQ 위반).

```
$ harness feature record greet --json
{"id":"greet","result":"pass","status":"verified","attempts":0,"reason":"모든 게이트 통과","detail":""}
{"id":"greet","result":"passing","status":"passing","attempts":0,"reason":"기록됨 (8e0baf0 · 검토 전)","detail":""}
$ harness feature record bye --json            # acceptance 를 못 지킨 내용
{"id":"bye","result":"fail","status":"pending","attempts":1,"reason":"acceptance 실패","detail":"(명령이 아무것도 출력하지 않고 종료 코드 1 로 끝났다)"}
$ harness feature review-batch --json          # 고쳐 기록한 뒤 대조표 둘을 저장하고
{"result":"ok","reviews":[{"id":"greet","result":"approve","reason":"예시"},{"id":"bye","result":"reject","reason":"리뷰 반려: REQ bye.txt:1 — …"}]}
$ harness feature list --json --fields id,status,unreviewed,attempts
[{"id":"greet","status":"passing","unreviewed":null,"attempts":0},{"id":"bye","status":"pending","unreviewed":null,"attempts":2}]
$ harness trace report --stop-reason max-iterations --mode light --spent 0 --json
{"result":"ok","path":".harness/runs/report.md","ledgerCommit":"f660f10"}
$ git show --name-only --format=%s HEAD
chore(harness): 원장 — 루프 종료(max-iterations)
.harness/features.json
```

워크플로우 전체는 모델 없이 시뮬레이터로 돌렸다 — `agent()` 만 가짜이고 하네스 명령은 임시 저장소에서 실제로 돈다.

```
$ node tests/workflow-sim.mjs
✓ feature-loop 그래프 시뮬레이션 통과
  sub:gate:pending · sub:record:passing · div:review:pending · div:record:passing · pay:record:awaiting-approval
  tail:record:passing · cache:implement:needs-decision · mul:gate:pending · mul:gate:blocked      (한 줄씩 나온다)
$ node tests/workflow-sim-recovery.mjs
✓ 실행 2: 원장이 세지 않는 반복을 두 번째에 멈춘다 · 보고서에 이유가 남는다
✓ 실행 8: 멈춤 요청이 있으면 다음 기능을 시작하지 않고 끝 점검도 건너뛴다
✓ 실행 11: 경량 모드 — 기능마다 구현자 하나, 검증자는 루프 끝에 하나(에이전트 17개, 그중 실행기 14)
…(실행 1~11 모두 ✓)
```

모델이 실제로 돈 `loop run` 은 이 문서를 쓰며 돌리지 않았다. 앞서 기록한 실제 실행 한 번(샌드박스 · 기능 하나, [research/claude-design.md](../research/claude-design.md)):

```
loop run --max 1 → stopReason max-iterations, passing ["todo-empty"]
trace: implement → verify pass → review approve("빈 목록 화면이 설계 사본과 일치하고 기준 위반 없음") → record passing
loop-run costUsd 0.84
```

## 왜 이렇게 흐르나

- **세 겹으로 나눔.** 셸은 모델 밖에서 할 수 있는 일(토큰 0 점검 · 잠금 · 끊김 확인 · 리셋 대기)을 한다. 워크플로우는 흐름만 정하고, 판정과 상태 전이는 CLI 가 한다(feature-loop.js 머리 주석). 루프 · 스킬 · 사람이 같은 명령을 거치니 같은 기능이 어디서나 같게 판정된다.
- **판정은 하네스, 일은 새 에이전트.** 통과는 결정론 게이트와 구현하지 않은 검증자가 정한다 — 모델의 자기 평가는 믿기 어렵다(research/autonomous-coding.md). 기능 · 시도마다 새 구현자다(C1).
- **바퀴 앞에서만 멈춘다.** 사용량 · 멈춤 요청은 바퀴 시작에서 본다. 대신 기능 하나가 쓴 최대 폭을 더해 미리 멈춘다(N2). 그래도 끊기면 셸이 시도를 보관해 다음 구현이 잇는다.
- **원장이 진실, 답은 힌트.** 답을 잃으면 원장을 다시 읽고, 원장이 세지 않는 반복은 루프가 센다(E4).
- **끝에서 넓게.** 바퀴 안의 검사는 자기 기능만 본다. 끝 점검이 통과 기능 전부를 다시 돌리고, 보고서 · 원장 커밋이 사람에게 넘길 것을 남긴다.
- **병렬**(`loop.parallel ≥ 2`, 표준만)은 구현만 동시에 하고 게이트부터는 하나씩이다(`runParallel`). 같은 트리면 게이트 전에 모두의 범위를 먼저 적는다 — 하나씩 적으면 앞 기능이 기록되며 범위가 풀려 겹친 파일을 놓친다(feature-loop.js 주석).
- 버림: 한 에이전트가 구현과 검증을 함께 — 자기 구현의 빈틈을 보지 못한다(research/autonomous-coding.md).
- 버림: 단계 사이마다 사용량 읽기 — 실행기 호출이 늘고, 단계 사이에서 멈추면 진행 중 기능이 남는다(N2).
- 버림: 끝났는지를 claude 의 종료 코드 · 로그 문구로 보기 — 끊겨도 0 이고 문구는 버전마다 다르다(J1).
- 버림: 앞 기능의 브랜치 위에서 뒤 기능 구현 — 보관 · 가져오기 · 소유권을 모두 건드린다(H7).
- 하지 않음: 잇단 명령(사용량 · 고르기)을 실행기 한 번에 묶기 — 이유는 확인하지 못함(O12). 최대 20바퀴라는 값의 근거도 확인하지 못함.
