# 그 뒤 추가

목차: [README](README.md)

글자가 붙은 보고(A~E …)와 따로 들어온 요청이다. 번호는 처음 표의 순서이고, 바꾸지 않는다.

## 1 — 루프의 문제와 해결이 문서로 남지 않았다

**보고.** 루프에서 겪은 문제와 해결을 문서로 남겨야 한다. 지금까지는 현장 세션이 손으로 적어 보냈다.

**원인.** 루프에 문제와 해결을 모아 쓰는 부품이 없었다. trace 에는 구현 시작 · 게이트 실패 내용 · 루프 종료 이유가 남지 않았다(3d615ee 가 이 셋을 trace 에 더했다).

**반영.**
- `harness trace report`(`commands/trace.sh` · `lib/report.sh`): trace 와 원장으로 `.harness/runs/report.md` 를 만든다.
- 보고서 칸: 트러블슈팅(문제 · 결정 · 승인 사유), 처음 통과까지 시간 · 반려 수, 기능을 넘어 반복된 품질 기준, 하네스 이상 신호, 사람이 할 일.
- trace 에 `implement`(구현 시작) · 게이트 실패 내용 · `loop-end`(종료 이유)를 더 남긴다.
- 루프(`workflows/feature-loop.js`)는 끝날 때 `trace report --stop-reason` 을 부르고 보고서 경로를 돌려준다.
- 현장 E 의 기록에 돌려 보고 고친 것 셋(298bf00):
  - 기능당 시간이 첫 게이트부터라 구현 시간이 빠졌다 → `implement` 부터 처음 passing 까지 잰다.
  - 통과한 기능의 시도 수가 모두 0 이었다(원장의 시도 수를 읽음) → 처음 통과 전 게이트 실패 · 검토 반려를 trace 에서 센다.
  - REQ · REG 반려를 "반복된 기준" 으로 셌다 → 품질 기준 ID(Q2 · P1 …)만 센다.
- 그 뒤(ed7bc57): 반복된 기준마다 지적 원문과 `criteria add --from <ID>` 초안을 "제안" 칸에 낸다.

**왜 이렇게 고쳤나.**
- 모델을 부르지 않는다. 문장은 검증자 · 하네스가 trace 에 남긴 사유를 그대로 엮는다.
- 보고서는 이미 무시되는 `.harness/runs/` 에 둔다. 무시되지 않는 곳에 쓰면 커밋 운용의 사전 점검이 더러운 트리로 실패한다.
- 반복된 품질 기준을 세는 이유: 교훈 파일(EXPERIENCE.md 같은 것)이 필요한 프로젝트인지 데이터로 보려고. 현장 E 에서는 반복이 없었다(반려 7건 중 품질 기준은 Q2 · Q3 · P1 각 1건).
- REQ · REG 를 세지 않는 이유: 요구 · 회귀는 기능마다 내용이 달라 반복이 아니다(298bf00).
- 버린 방법: 확인하지 못함.

**시험.** `test_trace_report_documents_problems_and_fixes`(보고서가 트리를 더럽히지 않는지도 본다). 커밋 3d615ee · 298bf00.

## 2 — 루프가 요금제 한도를 모르고 돌았다

**보고.** 루프가 돌 때 토큰이 얼마나 남았는지 실시간으로 보고 싶다.

**원인.** 워크플로우가 아는 것은 이 실행의 출력 토큰뿐이다. 요금제 한도는 모른다.

**반영.**
- `harness usage`(`commands/usage.sh` · `lib/usage.sh`): `claude -p /usage --output-format json --no-session-persistence` 의 `Current session: N% used` 같은 줄을 읽는다.
- 루프는 바퀴마다 읽어 진행 줄에 붙인다: `[3/10] <기능>: review → reject · 사용량 세션 34% · 주간(전체) 18%`.
- `loop.usageStopPercent`(기본 90) 이상이면 다음 기능을 시작하지 않고 `usage-limit` 으로 끝난다. 이유는 보고서의 이상 신호에 남는다.
- 읽지 못하면(claude 없음 · 구독 아님 · 응답 형식이 바뀜 · 30초 무응답) `unavailable` 로 보고 멈추지 않는다.
- 지금은 바퀴마다 `loop tick --json` 한 번이 사용량과 멈춤 요청을 함께 읽는다(4fc3053, [보고 K1](K-after-0-3-1.md)).
- 그 뒤: 사전 점검의 사용량 · `loop run --wait-for-reset` · `loop.usageBudgetPercent`(b336b19, 보고 O5 · O6), 예상 사용량 멈춤(9edeb2a, 보고 N).

**왜 이렇게 고쳤나.**
- 헤드리스 `/usage` 는 모델을 부르지 않는다(토큰 0, 약 3초 — `lib/usage.sh` 머리 주석).
- 기준을 넘으면 멈추는 이유: 한도에 걸려 구현 중간에 끊기면 반쯤 바뀐 트리가 남는다.
- 비용은 바퀴마다 명령 실행 에이전트 한 번이다.
- 버린 방법: `--bare` 로 부르기 — 구독 사용량이 나오지 않았다(당시 기록. 실험 원문은 남아 있지 않다).

**시험.** `test_usage_reads_limits_and_stop_threshold` · `test_usage_stop_threshold_is_configurable` · `test_usage_unavailable_never_stops`, `tests/workflow-sim-recovery.mjs` 실행 4(`runUsageLimit`). 커밋 9723d68.

## 3 — 루프가 하네스 명령마다 권한 확인에서 멈췄다

**보고.** 루프가 매번 명령 권한 확인에서 멈춘다.

**원인.** `init` 은 플러그인만 켜고 허용 규칙을 넣지 않았다. 그래서 바퀴마다 부르는 `.harness/bin/harness …` 부터 사람에게 물었다.

**반영.**
- `harness permissions`(`commands/permissions.sh` · `lib/permissions.sh`)와 `init` 이 `.claude/settings.local.json` 에 허용 규칙을 넣는다.
- 넣는 것: 하네스 자신(`Bash(.harness/bin/harness *)`), `build.compileCommand` · `testCommand`.
- `&&` · `;` · `|` 로 이은 명령은 나눠서 넣는다. `cd` 와 치환(`$( )` · 백틱)이 든 명령은 뺀다.
- 파일은 `.git/info/exclude` 에 넣어 커밋하지 않는다. 이미 커밋된 settings.local.json 은 건드리지 않는다.
- 에이전트가 그때그때 치는 명령은 규칙으로 알 수 없다. 자동 모드로 돌리라고 안내한다.
- 그 뒤: `formatCommand` · `formatCheckCommand`(2f6fda5)와 워크스페이스마다의 같은 명령(0dfe5a9)도 넣는다.

**왜 이렇게 고쳤나.**
- 처음에는 원장의 acceptance 도 넣고 루프 사전 점검마다 갱신하려 했다.
- 작업 중 자동 모드 분류기가 이것을 "에이전트의 권한 자기 수정" 으로 막았다. 지적이 맞았다.
- acceptance 는 에이전트가 `feature add` 로 쓸 수 있다. 넣으면 에이전트가 제 권한을 넓히는 길이 된다.
- 그래서 사람이 정한 값만, 사람이 실행하는 `init` · `permissions` 에서만 넣는다(4ab9f51 본문 · `lib/permissions.sh` 주석).
- 나눠서 넣는 이유: Claude Code 는 이은 명령을 나눠 하나씩 규칙과 맞춘다. 치환이 든 명령은 규칙으로 정확히 적을 수 없다(`lib/permissions.sh` 주석).
- 커밋하지 않는 이유: 이 머신 · 이 사람의 결정이다. 공유 설치에서 트리가 더러워지면 사전 점검이 실패한다.
- 사람이 적은 deny · ask 규칙은 Claude Code 에서 allow 보다 앞서 그대로 지켜진다.
- 버린 방법: acceptance 를 넣기, 루프 안에서 자동 갱신하기 — 둘 다 위 권한 자기 수정 때문에 버렸다.

**시험.** `test_init_allows_harness_command_without_committing_it` · `test_permissions_adds_build_commands_split_and_skips_substitutions` · `test_permissions_keep_human_rules_and_never_take_acceptance` · `test_permissions_leave_committed_local_settings_alone`. 커밋 4ab9f51.

## 4 — 포맷을 아무도 보지 않았다

**보고.** 포맷을 아무도 보지 않는다(현장 세션의 지적).

**확인.**
- 맞았다. 어느 프리셋에도 포매터 검사가 없고 경고도 없었다.
- 검증자는 대조표의 기준 항목만 판정하는데, 포맷 항목이 없다.
- 보고 속 "검증자 지시문이 포맷은 반려하지 않는다고 정했다" 는 하네스에 없는 문장이었다. 결과는 같다.

**원인.** 게이트에 포맷 단계가 없고, 검증 기준에도 포맷이 없었다(2f6fda5 본문).

**반영.**
- `build.formatCheckCommand`: verify 에서 컴파일 다음 게이트로 돈다(`commands/feature/gate.sh`).
- `build.formatCommand`: 구현 지시문의 마무리 지시로 들어간다(`lib/prompts.sh`).
- `init` 이 빌드 파일에 설정된 Spotless(Gradle · Maven) · ktlint · Prettier 를 찾아 채운다(지금은 `lib/detect.sh`). 없으면 경고하고, 설정이 이미 있으면 넣을 줄만 알린다.
- 루프 사전 점검이 포맷 검사를 먼저 돌려 보고, 실패하면 시작하지 않는다.
- 같은 트리 병렬 구현에서는 구현자에게 포매터를 돌리지 말라고 한다.
- 그 뒤 python 프리셋(b336b19)은 `uv run ruff format .` · `uv run ruff format --check .` 을 기본으로 채운다. 아래 "프리셋 기본값은 비운다" 와 다르다. 그 까닭은 확인하지 못함.

**왜 이렇게 고쳤나.**
- 구현자에게 미리 맞추게 한 이유: 포맷 때문에 다시 도는 바퀴가 없게.
- 프리셋 기본값을 비운 이유: Spotless 가 없는 Spring 프로젝트에 넣으면 모든 기능이 막힌다.
- 사전 점검을 둔 이유: 포매터는 프로젝트 전체를 본다. 기존 코드가 포맷돼 있지 않으면 모든 기능이 남의 코드로 막힌다. 한 번 포매팅해 반영하면 그 뒤로는 기능이 바꾼 파일만 걸린다.
- 병렬에서 돌리지 않는 이유: 포매터가 다른 기능의 파일까지 바꾼다. 다른 기능의 작성 중 파일로 게이트가 실패할 수 있는 것은 컴파일 게이트와 같은 성질이다.
- 버린 방법: 확인하지 못함.

**시험.** `test_init_fills_format_commands_from_configured_formatter` · `test_init_warns_without_formatter_and_suggests_on_existing_config` · `test_verify_fails_on_format_check_before_acceptance` · `test_implement_prompt_tells_how_to_format` · `test_preflight_stops_when_format_fails_before_the_loop`. 커밋 2f6fda5.

## 5 — Figma 화면이 구현 · 검증에 이어지지 않았다

**보고.** Figma 를 주면 그 화면대로 만들어야 한다. 구현자는 Figma MCP 를 보고 구현하면 된다.

**원인.** 기능에 Figma 노드를 적을 칸이 없었다. 설계의 "화면" 칸과 원장 `figma` 는 8942e7b 에서 처음 생겼다.

**반영.**
- 설계 기능 분해의 "화면" 칸(Figma 노드 링크) → 원장 `figma`. `feature add --figma`, `feature list` 에 `[Figma]`.
- 구현 지시문: 그 노드를 Figma MCP 로 열어 그대로 만든다. 열 수 없으면 추측하지 않고 판단 요청(needsDecision).
- 검증 문맥: 같은 노드와 구현(실행 렌즈 스크린샷)을 비교한다. 다르면 REQ 위반.
- `design check` 는 링크가 아닌 화면 칸을 거부한다.
- 그 뒤(084490d, 보고 Y1): 화면 기준은 Figma 또는 Claude Design 중 하나다.

**왜 이렇게 고쳤나.** 확인하지 못함 — 당시 기록에 이유가 없다.

**시험.** `test_design_import_carries_figma_screen` · `test_design_check_rejects_screen_that_is_not_a_link` · `test_figma_feature_carries_node_to_both_prompts`, `tests/workflow-sim.mjs`(`[화면 기준 — Figma]` 단언). 커밋 8942e7b.

## 6 — 설계가 플랫폼의 기본 동작을 묻지 않았다

**보고.** 설계할 때 플랫폼의 기본 동작(앱의 뒤로 가기 · 권한 거부, 서버의 동시 수정 경합 · 멱등성)을 챙겨 주는가.

**원인.** 프리셋에 그런 질문 목록이 없었다. `design.baselineChecks` 는 2a254d2 에서 처음 생겼다.

**반영.**
- 프리셋 `design.baselineChecks`: spring S1~S9(동시 수정 경합 · 멱등성 · 타임아웃 · 트랜잭션 경계 …), android M1~M8, nextjs W1~W8.
- 설계 문서 "기본 동작 점검" 표: 항목마다 반영(맡을 기능 · 방법) · 해당 없음(이유) · 사람 결정 필요(선택지).
- `design new` 가 프리셋 항목 행을 미리 넣고, `design check` 가 빠짐 · 판단 · 기능 존재 · 이유를 본다.
- 사람 결정 필요는 설계 결정과 함께 묻는다. 답을 받기 전에는 import 하지 않는다.
- 반영한 항목은 import 때 맡은 기능의 baseline 이 되어 구현 지시문 · 검증 문맥에 들어간다(빠지면 REQ 위반).
- 같이 고친 버그: 설계 표의 가운데 칸이 비면 bash `read` 가 연속 탭을 합쳐 뒤 칸이 밀렸다 → 줄 단위로 읽는 곳은 0x1F 로 나눈다.
- 그 뒤: nextjs W9 · W10, android M9 · M10(2b6af1a, 보고 S1). python 은 S1~S9, 애드온 supabase SB1~SB7 · terraform IF1~IF7.

**왜 이렇게 고쳤나.**
- 구현 프롬프트에 규칙으로 넣지 않는다. 질문이지 의무가 아니다(과설계 방지).
- 해당 없음의 이유는 설계 검토자가 본다(2a254d2 본문).
- 버린 방법: 확인하지 못함.

**시험.** `test_design_new_prefills_baseline_rows` · `test_design_check_requires_every_baseline_item` · `test_design_check_validates_baseline_judgments` · `test_baseline_human_decision_blocks_import_until_answered` · `test_design_import_attaches_baseline_to_its_feature` · `test_design_table_keeps_empty_middle_cells` · `test_preset_baseline_items_are_well_formed`. 커밋 2a254d2.

## 7 — 클린 코드 기준이 Spring 에만 있었다

**보고.** 클린 코드 · 객체지향 원칙을 지키는가. 삼항 연산자는 잘 쓰지 않는다.

**원인.** 이름 · 작은 함수 기준이 Spring 전용(K1 · K2)이었다. 객체지향 기준(K4~K8)은 백엔드 파일(`backend-code.md`)에 있어 Android 에 적용되지 않았다(5a090f2).

**반영.**
- 공통 기준(`design/criteria/code-common.md`)에 Q8(이름이 의도를 드러낸다) · Q9(함수는 한 가지 일, 분기는 얕게).
- Q9 의 삼항: 단순한 값 하나를 고르는 한 단계만. 중첩하거나 동작을 실행하는 데 쓰지 않는다.
- `backend-code.md` → `oop-code.md`(K4~K8, Java · Kotlin 공통). spring 과 android 에 적용한다.
- 중복이던 K3(클래스 단일 책임)은 Q5 로 합쳤다. `check` 의 public 메서드 수 경고도 Q5 로.
- K9(타입 있는 설정)는 Spring 전용이라 `spring-code.md` 로.

**왜 이렇게 고쳤나.**
- 삼항을 금지하지 않은 이유: 언어마다 관례가 다르다(Kotlin `if` 식, JSX 조건부 렌더링). 그래서 금지 대신 범위를 정했다.
- K 번호를 그대로 둔 이유: 원장에 남은 기준 ID 와 맞아야 한다.
- 버린 방법: 삼항 금지(위 이유).

**시험.** `test_review_criteria_always_include_common_code_criteria`(Q8 · 삼항 단언을 5a090f2 에서 보탰다) · `test_android_gets_oop_criteria_but_not_spring_ones`. 커밋 5a090f2.

## 8 — 클라우드 · 운영 DB 를 바꾸는 명령을 막지 않았다

**보고.** 오라클 클라우드 · Supabase 같은 경우도 잘 하는가.

**원인.** 루프는 돌지만 특화가 없었다. 무엇보다 에이전트가 클라우드 · 운영 DB 를 바꾸는 명령을 막지 않았다.

**반영.**
- PreToolUse(Bash) 훅(`commands/hook.sh` · `lib/remote.sh`): `terraform apply` · `supabase db push` · `oci … create` · `aws … delete-*` · `kubectl apply` · `vercel --prod` 같은 명령은 사람에게 묻는다(ask). 목록은 `guard.remoteCommands`.
- 명령 자리에서만 맞춘다: 줄 처음 · `;` `&` `|` `(` 뒤. 변수 대입 · sudo · env · npx 같은 감싸기는 허용한다. `grep terraform apply README.md` 처럼 인자 속 단어는 걸리지 않는다.
- 애드온 층(`presets/addons/`): 프리셋(스택 하나) 위에 서비스 · 인프라를 여러 개 얹는다. 배열만 이어 붙이고, 하나뿐인 값은 바꾸지 않는다. `init` 이 `supabase/config.toml` · `@supabase/supabase-js` · `*.tf` 로 감지한다(`--addons`).
- supabase: 마이그레이션 승인, 공개 환경 변수의 service_role 키 차단, 점검 SB1~SB7, RLS 주의 사항.
- terraform: Oracle Cloud · AWS · GCP · Azure 공통. `.tf` 승인, 점검 IF1~IF7, 열린 인바운드 · 비밀 · 재생성 주의 사항.
- 같이 고친 버그: 없는 애드온 확인이 프로세스 치환 안에서 `die` 해 멈추지 않았다 → 이 셸에서 확인한다.

**왜 이렇게 고쳤나.**
- 사람에게 묻는 이유: 클라우드 자원 · 운영 DB 변경 · 배포는 되돌리기 어렵고 돈이 든다(`lib/remote.sh` 주석, 기준 C2).
- 헤드리스 실행에서는 권한 모드와 상관없이 실행되지 않는다(실측, 461e1ff 본문). 사람 없는 루프에서는 곧 막힘이다.
- 버린 방법: 확인하지 못함.

**시험.** `test_hook_asks_before_remote_changing_commands` · `test_hook_lets_local_and_read_only_commands_through` · `test_project_can_change_remote_command_list` · `test_addons_stack_on_preset_without_dropping_its_lists` · `test_addons_only_add_to_lists` · `test_unknown_addon_stops_config` · `test_init_detects_addons` · `test_supabase_service_role_in_public_env_blocks`. 커밋 461e1ff.

## 9 — 가벼운 전용 에이전트에는 Figma MCP 가 없었다

**보고.** 가벼운 전용 정의에는 MCP 가 없어서 구현자가 Figma 를 볼 수 없었다.

**원인.** `agents/` 의 전용 정의는 도구를 필요한 것만 가진다. 구현자 정의(`harness-implementer`)에는 MCP 가 없다([측정](measurements.md): 시작 4,065 토큰, MCP 없음).

**반영.**
- `agents/harness-figma-implementer.md` · `harness-figma-reviewer.md`: 전용 정의 + Figma MCP(`figma`, `plugin:figma:figma`). 검증 쪽은 편집 도구가 없다.
- 쓰는 조건: 플러그인이 켜짐 · 기능에 Figma 링크 · 아는 이름의 Figma MCP 가 연결됨(`lib/agents.sh` 의 `FIGMA_MCP_SERVERS`).
- 조건이 맞지 않으면 그 기능만 기본 에이전트로 띄우고, 사전 점검이 한 줄 알린다.
- `claude mcp list` 는 Figma 기능이 있을 때만 부른다.

**왜 이렇게 고쳤나.**
- 실측 시작 토큰: Figma 구현 5,781 · Figma 검증 5,178. 기본 에이전트는 21,701 이다(8942e7b 본문 · [측정](measurements.md)).
- 기본 에이전트는 켜진 MCP 를 모두 물려받지만 시작 비용이 약 4배다.
- 버린 방법: 확인하지 못함.

**시험.** `test_preflight_offers_figma_agents_only_with_figma_mcp` · `test_figma_agent_definitions_match_known_servers`, `tests/workflow-sim.mjs`(Figma 기능만 `harness-figma-implementer` 로 띄우는지 단언). 커밋 8942e7b.
