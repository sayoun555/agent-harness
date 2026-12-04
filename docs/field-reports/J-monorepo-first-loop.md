# 보고 J — 모노레포 첫 루프 (18건 중 J1~J9)

목차: [README](README.md) · 뒤 절반(J10~J18): [J-monorepo-first-loop-2.md](J-monorepo-first-loop-2.md)

보고 I 의 현장이 워크스페이스로 처음 루프를 돌렸다.
첫 실행은 검증으로 넘어가기 전에 끊겼다(J1).
우회한 뒤 네 번 더 돌려 127개 중 4개가 passing 이 됐다.
그동안 나온 것을 두 번에 나눠 받았다(J1~J9, J10~J16). J17 · J18 은 하네스 세션이 현장 원장을 읽어 찾았다.

항목마다 보고 · 확인 · 원인 · 반영 · 왜 · 시험 순서로 적는다.
근거는 커밋 메시지 · diff · 지금 코드의 주석 · 시험이다. 근거를 찾지 못한 것은 "확인하지 못함" 으로 적었다.

## J1 — headless 루프가 10분 뒤 끊기고도 성공으로 끝났다

**보고.**
- headless 실행이 10분 뒤 워크플로우를 끊는다.
- 종료 코드는 0 이고 결과 JSON 도 나오지 않는다.

**확인.**
- 맞음.
- `claude -p` 는 워크플로우를 백그라운드로 돌리고, 마지막 턴 뒤 10분이 지나면 끊는다.
- `loop run` 은 종료 코드만 봤다.

**원인.**
- headless claude 는 마지막 턴 뒤 남은 백그라운드 작업을 기다리는 한도가 있다. Claude Code 기본은 10분이다(`presets/_defaults.json` 의 `_maxWaitMinutesAbout`).
- 루프는 기능 하나에도 10분을 넘긴다(같은 설명).
- 고치기 전 `commands/loop.sh` 의 `cmd_run` 은 claude 의 종료 코드가 0 이 아닐 때만 실패로 봤다(f8c31fe 의 diff).
- 끊겨도 종료 코드는 0 이라 `loop run` 은 성공으로 끝났다.

**반영.** f8c31fe (플러그인 0.3.1)
- 설정 `loop.headless.maxWaitMinutes` 를 더했다. 기본 0 = 워크플로우가 끝날 때까지 기다린다.
- `loop run` 은 이 값을 밀리초로 바꿔 Claude Code 가 읽는 환경 변수 `CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS` 로 넘긴다(`background_wait_ms`).
- 정수가 아닌 값이면 설정 오류(종료 코드 3)로 멈춘다.
- 끝까지 돌았는지는 trace 의 `loop-end` 기록 수를 실행 전후로 세어 본다(`loop_end_count`).
- 늘지 않았으면 `stop_unfinished_loop` 가 보고서 · 원장 커밋을 대신 하고 1 로 끝난다.
- 보고서의 이상 신호에 `interrupted` 로 남는다(docs/guide/loop.md).
- 그 뒤 보고 N2(9edeb2a)에서, 끊길 때 진행 중이던 시도를 `park --resume` 으로 보관하는 일이 더해졌다.

**왜 이렇게 고쳤나.**
- 끝났는지를 로그 문구로 보지 않는다. 문구는 Claude Code 버전마다 다르다(`loop_end_count` 주석).
- 종료 코드로도 보지 않는다. 워크플로우가 끊겨도 0 이다(같은 주석).
- 그래서 워크플로우가 끝날 때 남기는 trace 기록(`loop-end`)을 센다.
- 끊겼을 때 보고서 · 원장 커밋을 대신 하는 이유: 하지 않으면 끊기기 전까지의 실패 사유 · 대조표 · 질문이 커밋되지 않은 원장에만 남는다(`stop_unfinished_loop` 주석).
- 기본값을 0(끝까지)으로 둔 이유: 루프는 기능 하나에도 10분을 넘긴다(`_maxWaitMinutesAbout`).

**시험.**
- `test_loop_run_waits_for_workflow_and_fails_when_cut` (tests/run.sh)
  - 기본은 대기 한도 0 으로 넘긴다.
  - 30분이면 `CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS=1800000` 으로 넘긴다.
  - 끊기면 종료 코드 1, trace 에 `finished: false`, 보고서에 "루프가 멈춤(interrupted)".
  - 틀린 값이면 종료 코드 3.
- 커밋 f8c31fe.

## J2 — 플러그인이 다른 폴더에만 설치돼 전용 에이전트 없이 돌았다

**보고.**
- 플러그인이 설정에서 켜져 있었다.
- 그러나 다른 폴더에만 설치돼 있었다.
- 그래서 전용 구현자 · 검증자가 조용히 기본 에이전트로 바뀌었다.

**확인.**
- 맞음 — 켜짐 설정만 봤다.

**원인.**
- `lib/agents.sh` 의 `plugin_enabled_for_project` 는 `.claude/settings.json` · `settings.local.json` 의 `enabledPlugins` 만 본다.
- 설치에는 범위가 있다. user · managed 범위는 어디서나 정의가 실린다. project · local 범위는 설치할 때의 프로젝트 경로에서만 실린다(`lib/agents.sh` 주석, docs/guide/install.md).
- 켜짐만 보고 전용 에이전트 이름을 넘기면, 정의가 없는 세션에서 루프는 기본 에이전트로 바꿔 계속한다(tests/workflow-sim-recovery.mjs 실행 1 의 설명).

**반영.** f8c31fe (플러그인 0.3.1)
- 사전 점검에 `check_plugin_installed` 를 더했다(commands/feature/prepare.sh).
- 프로젝트 폴더에서 `claude plugin list --json` 을 읽는다(`read_plugin_install_state`).
- 이 플러그인의 설치 중 user · managed 범위가 있거나, `projectPath` 가 이 프로젝트와 같은 것이 있으면 "설치됨" 이다.
- 켜져 있는데 그런 설치가 없으면 사전 점검이 모델을 부르기 전에 멈춘다.
- 이때 `claude plugin install agent-harness@agent-harness --scope project` 를 알려 준다(`plugin_install_problem`).
- 전용 에이전트 이름도 넘기지 않는다(`plugin_agents_json` 이 `{}`).
- `claude` 가 없거나 목록을 읽지 못하면 판단하지 않는다. 예전처럼 켜짐 설정만 믿는다.
- Windows 는 경로 표기(`C:\x` · `/c/x`)와 대소문자를 맞춰 비교한다(`comparable_path`).

**왜 이렇게 고쳤나.**
- 조용히 기본 에이전트로 돌지 않게 멈춘다(`lib/agents.sh` 머리 주석).
- 목록을 읽지 못할 때 막지 않는 이유는 기록에 없다(확인하지 못함).
- 버린 제안 "검증자는 기본 에이전트로 바꾸지 않는다":
  - 넣지 않았다.
  - 검증자가 코드를 고치면, 제출 때 게이트가 본 변경과 해시가 달라 게이트부터 다시 돈다.
  - 이 확인은 `commands/feature/gate.sh` 의 판정 제출이 `verifiedChange` 와 지금 변경을 비교하는 것이다(`changed_since`).
  - 독립성은 도구 제한이 아니라 해시가 지킨다.
- 버린 제안 "대체를 trace 에 즉시 남긴다":
  - 넣지 않았다.
  - J1 뒤로는 끊겨도 보고서가 남는다.

**시험.**
- `test_preflight_stops_when_plugin_is_installed_only_elsewhere`
  - 다른 폴더의 local 설치만 있으면 `ok: false`, 설치 명령 안내, 에이전트 이름 `{}`.
  - 이 폴더의 project 설치면 전용 검증자 이름을 넘긴다.
  - 목록이 JSON 이 아니면 켜짐 설정만 믿는다.
- 커밋 f8c31fe.

## J3 — design import 가 설명 글의 `(앞: a, b)` 를 의존으로 걸지 않았다

**보고.**
- `design import` 가 설명의 `(앞: a, b)` 를 의존으로 걸지 않는다.

**확인.**
- 맞음.
- 다만 `(앞: …)` 는 하네스 형식이 아니라 현장 관례다.

**원인.**
- 하네스는 설명 글 안의 의존 표기를 정한 적이 없다(확인 칸).
- 기능 분해 표에도 의존을 적는 열이 없었다. 그래서 import 가 `dependsOn` 을 옮기지 못했다(보고 O2 와 그 확인 "보고 J3 과 같다").

**반영.**
- 당시(2026-11-18)는 결정 대기였다.
- 권고: 설명 글을 파싱하기보다, 기능 분해 표에 "앞 기능" 열을 둔다(워크스페이스 열처럼 선택).
- 보고 O2 와 함께 권고대로 반영했다 — b336b19 (플러그인 0.3.9).
  - 기능 분해의 선택 열 "앞 기능" 을 import 가 `dependsOn` 으로 옮긴다(`lib/design.sh` 의 `DEPENDS_COLUMN`).
  - `design check` 가 앞 기능을 본다(`check_feature_depends`): 자기 자신이면 문제, 표에서 아래에 있으면 문제, 기능 분해에도 원장에도 없으면 문제.
  - 선택 열(앞 기능 · 워크스페이스)은 자리 대신 머리줄 이름으로 찾는다(b336b19 메시지).

**왜 이렇게 고쳤나.**
- 설명 글을 파싱하지 않은 이유: `(앞: …)` 는 하네스 형식이 아니라 현장 관례다(확인 칸).
- 의존이 왜 필요한가: 순차 루프에서는 원장 순서로 맞지만, parallel ≥ 2 면 앞 기능 전에 시작할 수 있다(보고 O2).
- 앞 기능을 "표에서 위에 있거나 원장에 이미 있는 기능" 으로 묶은 이유: import 가 위에서부터 넣으므로 표 안에서 순환이 생기지 않는다(`lib/design.sh` 주석).

**시험.**
- `test_design_import_carries_depends_on_column` (주석에 "현장 보고 O2 · J3").
- 커밋 b336b19.

## J4 — 설계 문서 여러 개를 아우르는 점검이 없었다

**보고.**
- 설계 문서 여러 개를 아우르는 점검이 없다.
- 보고 싶은 것: 요구 빠짐 · 중복, 기능 id 겹침, 의존 id 존재 · 순환.

**확인.**
- 맞음 — check · trace 는 문서 하나만 받는다.

**원인.**
- `design check` · `design trace` 가 문서 경로 하나만 받았다(확인 칸).
- 문서 하나씩 보는 검사는 문서 사이의 겹침을 못 본다(시험 주석).

**반영.** b7d4c73
- `design check --all`: 설계 폴더(`design.docsDir`)의 문서 전부에 문서마다의 검사를 돌린다(`cmd_check_all`).
- 같은 기능 id 가 문서 둘 이상에 있으면 문제다.
- 같은 요구를 문서 둘 이상이 추적하면 경고다.
- `design trace --all`: 문서마다 요약, 합계, 문서 여럿이 추적하는 요구.
- 요구 빠짐은 문서마다의 검사가 본다.
- 의존 id 존재 · 순환은 원장에 넣을 때 막는다(`dependency_problem`, lib/features.sh).
- 지금 코드는 사람 작업 id 가 문서 여럿에 있는 것도 문제로 본다(`cmd_check_all`).
- 당시 표는 처음에 "결정 대기 — `design check --all`" 이었다가 같은 날 이 내용으로 바뀌었다(b7d4c73 의 diff).

**왜 이렇게 고쳤나.**
- 기능 id 겹침을 문제로 둔 이유: import 는 먼저 넣은 문서의 것만 원장에 넣고 나머지는 건너뛴다.
- 요구 겹침을 경고로 둔 이유: 한 요구를 문서 여럿이 나눠 맡을 수 있다.
- 요구 빠짐을 문서를 넘어 보지 않는 이유: 문서를 넘는 요구 목록이 하네스에 없다.
- 의존을 등록할 때 막는 이유: 없는 기능 · 자기 자신 · 순환이면 그 기능은 영영 고를 수 없다. 조용히 멈춰 있지 않게 한다(lib/features.sh 주석).

**시험.**
- `test_design_check_all_looks_across_docs`
  - 기능 id 겹침은 문제, 요구 겹침은 경고.
  - `trace --all` 의 합계와 "문서 여럿이 추적하는 요구".
  - 결정이 남은 문서가 있으면 `check --all` 이 1.
- 커밋 b7d4c73.

## J5 — 사전 점검이 Docker 데몬 같은 실행 환경을 보지 않는다

**보고.**
- 사전 점검이 실행 환경(Docker 데몬)을 보지 않는다.

**확인.**
- 맞음 — 그런 선언이 없다.

**원인.**
- 프로젝트가 실행 환경을 선언하는 설정이 하네스에 없었다(확인 칸).

**반영.**
- 반영하지 않음 — 결정 대기.
- 이유: 실패는 아직 없었다(사람이 미리 켰다).
- 지금 코드의 사전 점검(commands/feature/prepare.sh)에도 Docker 데몬 확인은 없다.
- Docker 는 뒤에 샌드박스 루프에서 따로 다뤘다(보고 W, T08: 프리셋은 Docker 소켓을 열지 않는다). J5 와 이어 놓은 기록은 없다.

**왜 이렇게 고쳤나.**
- 고치지 않은 이유는 위의 하나다: 실패가 아직 없었다.
- 그 밖의 판단 근거는 확인하지 못함.

**시험.** 없음.

## J6 — import 뒤 설계 문서가 바뀌면 원장에 맞출 길이 없다

**보고.**
- import 뒤 설계 문서가 바뀌면 원장에 맞출 길이 없다.

**확인.**
- 맞음 — 이미 있는 id 는 건너뛴다.

**원인.**
- `design import` 는 원장에 이미 있는 id 를 건너뛴다(commands/design.sh 머리 주석).
- 그래서 문서에서 고친 설명 · acceptance 가 원장의 기능에 들어가지 않는다.

**반영.**
- 반영하지 않음 — 결정 대기.
- 권고: `design import --update` — pending 만 맞추고, 그 밖의 상태는 목록만 보인다.
- 지금 코드에도 `--update` 는 없다.
- 가까운 길로, 통과한 기능은 `feature reopen` 뒤 `feature edit` 로 요구를 고칠 수 있다(보고 K2, ca93a0c). J6 과 이어 놓은 기록은 없다.

**왜 이렇게 고쳤나.**
- 확인하지 못함 — 결정 대기로 둔 이유도, "pending 만 맞춘다" 를 권한 이유도 기록에 없다.

**시험.** 없음.

## J7 — `harness help` 가 "알 수 없는 명령" 을 냈다

**보고.**
- `harness help` 가 "알 수 없는 명령" 을 낸다.

**확인.**
- 맞음.

**원인.**
- `bin/harness` 는 `commands/<명령>.sh` 가 없으면 "알 수 없는 명령" 을 낸다.
- `help` 라는 명령 스크립트가 없었고, `bin/harness` 도 `-h` · `--help` 만 받았다(f8c31fe 의 diff).

**반영.** f8c31fe
- `harness help [명령]` 을 더했다(`bin/harness` 의 `main`).
- 명령 없이 부르면 명령 목록을 보인다.
- 명령을 주면 `harness <명령> --help` 와 같다(J8).

**왜 이렇게 고쳤나.**
- 도움말은 J8 과 같은 길(스크립트 머리 주석)로 보인다. 명령마다 도움말을 따로 두지 않는다.
- 그 밖의 이유는 확인하지 못함.

**시험.**
- `test_help_shows_command_usage_without_running_it` — `help design`, 인자 없는 `help`, 없는 명령이면 2.
- 커밋 f8c31fe.

## J8 — `design import --help` 가 `--help` 를 문서 경로로 읽었다

**보고.**
- `design import --help` 가 `--help` 를 문서 경로로 읽는다.

**확인.**
- 맞음.

**원인.**
- `bin/harness` 는 `-h` · `--help` 를 첫 인자일 때만 받았다.
- 나머지 인자는 그대로 명령 스크립트로 넘겼다. 그래서 `design import` 가 `--help` 를 문서 경로로 받았다(f8c31fe 의 diff).

**반영.** f8c31fe
- `harness <명령> --help` · `harness <명령> <하위명령> --help` 를 `bin/harness` 가 먼저 받는다(`is_help_flag`).
- 그 명령 스크립트의 머리 주석(사용법)을 보여 주고 끝낸다(`command_help`). 하위명령은 실행하지 않는다.
- 명령마다 도움말을 따로 두지 않는다.

**왜 이렇게 고쳤나.**
- 바깥(`bin/harness`)에서 받는 이유: 하위명령이 `--help` 를 인자(문서 경로 등)로 읽지 않게 한다(`bin/harness` 주석).
- 머리 주석을 쓰는 이유: 주석이 곧 사용법이다(같은 주석). 도움말을 두 곳에 두지 않는다.
- 버린 방법 — 명령마다 도움말 처리를 따로 두기: 위 이유 말고는 기록에 없다.

**시험.**
- `test_help_shows_command_usage_without_running_it` — `design import --help` 가 머리 주석을 보이고, `design trace --help` 가 0 으로 끝난다.
- 커밋 f8c31fe.

## J9 — `design trace` 를 경로 없이 부르면 그냥 끝났다

**보고.**
- `design trace` 에 경로가 없으면 끝난다.

**확인.**
- 맞음.

**원인.**
- `design trace` 는 문서 하나의 경로를 받는 명령이었다(J4 의 확인).
- 경로 없이 불렀을 때 정확히 무엇을 냈는지는 확인하지 못함 — 당시 기록에 없다.

**반영.**
- 따로 고치지 않고 J4 · J8 로 풀었다.
- 당시 표는 "J4 와 함께 정한다" 였다가 b7d4c73 에서 "`design trace --all` (J4) · `harness design --help` (J8)" 로 바뀌었다.
- 지금 `design trace` 를 경로 없이 부르면 "설계 문서 경로가 필요하다 (설계 묶음 폴더 또는 문서)" 로 멈춘다(commands/design.sh 의 `require_doc`).

**왜 이렇게 고쳤나.**
- 확인하지 못함 — 경로 없는 `trace` 를 "전부" 로 바꾸지 않고 `--all` 을 따로 둔 이유는 기록에 없다.

**시험.**
- `test_design_check_all_looks_across_docs` (`trace --all`).
- `test_help_shows_command_usage_without_running_it` (`design trace --help`).
- 커밋 b7d4c73 · f8c31fe.
