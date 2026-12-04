# 보고 O — Python 새 저장소, 설계부터 (12건 중 O7~O12)

목차: [README](README.md) · 앞: [현장 설명과 O1~O6](O-python-new-repo.md)

## O7 — 설계 결정의 이유와 버린 선택지가 남지 않았다

**보고.**
- 설계 결정 표에는 고른 것만 남고 이유와 버린 선택지가 남지 않는다.
- import 는 "사람 결정: <답>" 만 기능 decisions 로 옮긴다.
- 사용자가 "선택지마다 이유를 문서화" 를 요구해 ADR 파일을 따로 만들었고, 결정 표에 ADR 번호를 적었다.
- 작업 공간 규칙이 구현 프롬프트에 실려, 구현자들이 기능마다 ADR 을 스스로 더했다(5개 기능에 ADR 5개).

**확인.** 맞음.

**원인.**
- 설계 결정 표가 ID · 결정 · 선택 · 근거 기준 · 상태 다섯 칸뿐이었다(`design/templates/design.md`).
- import 는 "사람 결정: <답>" 만 `[{question, answer}]` 로 읽었다(`lib/design.sh`). 이유를 실을 칸이 없었다.

**반영.**
- 설계 결정에 선택 열 "이유"(왜 · 버린 선택지, 길면 ADR 경로)를 두었다(`design/templates/design.md`).
- 구현자 · 검증자가 읽는 표에 이유가 남는다.
- 사람 결정은 이유와 함께 구현 지시문의 "[사람이 내린 결정 — 그대로 따른다]" 에 들어간다(`lib/prompts.sh`).

**왜 이렇게 고쳤나.**
- 구현자가 "왜" 를 모르면 버린 선택지로 되돌아간다. 검증자는 결정 위반을 근거로 잡지 못한다(`lib/design.sh` 주석).
- ADR 파일을 하네스 형식으로 만들지 않고 이유 칸에 경로를 적게 한 까닭은 확인하지 못함 — 당시 기록에 없다.

**시험.** `test_design_import_carries_decision_reasons` (`b336b19`)

## O8 — 사람이 줘야 하는 산출물에 기대는 기능을 적을 곳이 없었다

**보고.**
- 설계 양식에 "사람 작업" 절이 없다.
- 사람이 줘야 하는 산출물에 기대는 기능을 표현할 길이 없다. 예: 수집기 시험용 HTML 고정본, 사실 데이터 검수, 템플릿, 격리 실측 1회, 정답셋 라벨.
- 그래서 수집기 기능을 범위 밖으로 뺐다.
- "현재 상태" 절에 적었지만 원장과 보고서로 이어지지 않았다. 보고서의 "사람이 할 일" 은 "없음" 으로 나왔다(실제로는 4개).

**확인.** 맞음.

**원인.**
- 설계 양식(`design/templates/design.md`)에 그런 절이 없었다.
- 원장에도 사람 작업을 담을 자리가 없었다. 루프가 고르는 조건은 pending 과 앞 기능(dependsOn)뿐이었다(`lib/features.sh`).
- 보고서의 "사람이 할 일" 은 원장만 읽는다. 설계 문서의 "현재 상태" 절은 읽지 않는다.

**반영.**
- 양식에 선택 절 "사람 작업"(id · 내용 · 막는 기능).
- import 가 원장의 `humanTasks` 로 넣는다.
- 막는 기능의 `waitsFor` 에 그 id 가 있는 동안 루프는 그 기능을 고르지 않는다(`lib/features.sh`).
- 새 명령 `harness human list · add · done`(`commands/human.sh`).
- 보고서 · 세션 요약의 "사람이 할 일" 과 루프 끝 대기(`waiting`)에 나온다(`lib/report.sh`).

**왜 이렇게 고쳤나.**
- 막는 기능을 원장에 걸어 둔 이유: 사람이 끝낼(`human done`) 때까지 루프가 그 기능을 고르지 않고, 끝내면 이어서 고른다(`commands/human.sh` 주석).
- 사람 작업 id 가 기능 id 와 겹치지 못하게 한 이유: 대기 표시가 섞이지 않게 한다(`lib/design.sh` 주석).
- 절이 없는 예전 문서는 그대로 통과한다(같은 주석).

**시험.** `test_human_tasks_hold_features_until_done`, `test_design_import_carries_human_tasks`, `tests/workflow-sim-recovery.mjs` 실행 5 (`b336b19`)

## O9 — 검증자의 후속 과제가 다음 구현자에게 가지 않았다

**보고.**
- 검증자 후속 과제가 보고서에만 쌓인다. 5개 기능에서 15건이 나왔다.
- 그중에는 다음 기능의 설계를 바꾸는 것이 있다. 예: 어댑터 약속을 어느 레이어에 둘지 → 첫 application 기능.
- 정책 위험도 있다. 하위 프로세스가 환경 변수를 그대로 물려받아, API 키가 있으면 구독 대신 키를 쓸 수 있다.
- 다음 구현자는 이것을 모른다.

**확인.** 맞음 — followUps 는 판정에 들어가지 않고 보고서 "후속 과제" 절에만 모인다(보고 [M4](M-after-0-3-2.md)).

**원인.** 보고 M4 의 반영이 followUps 를 검증 기록과 보고서에만 남기게 했다. 원장의 다른 기능으로 넘기는 길은 없었다.

**반영.**
- `area` 에 아직 통과하지 않은 기능 id 가 있으면 그 기능에 붙는다(`commands/feature/gate.sh` 의 `hand_over_follow_ups`).
- 붙은 것은 그 기능의 구현 지시문에 들어간다(`lib/prompts.sh`). 보고서에 "붙였다" 가 남는다(`handedTo`).
- 검증 프로토콜(`review/protocol.md`)에 "다른 기능이 다룰 것이면 area 에 그 기능 id" 한 문장을 더했다.
- `followups promote` 는 넣지 않았다.

**왜 이렇게 고쳤나.**
- 다음 구현자가 모르고 지나가지 않게 한다(`commands/feature/gate.sh` 주석).
- 통과한 기능에는 붙이지 않는다. 다시 구현하지 않으므로 보고서의 후속 과제에만 남는다(같은 주석).
- `followups promote` 를 버린 이유: 붙이는 것만으로 다음 구현자에게 간다. 기능 · 기준으로 올리는 것은 `feature add` · `criteria add` 가 이미 있다.

**시험.** `test_review_follow_ups_reach_the_named_feature` (`b336b19`)

## O10 — 공용 기록 한 줄에 통과한 기능 5개가 다시 열렸다

**보고.**
- 작업 공간 규칙("선택지마다 이유를 ADR 로 남긴다")에 따라 구현자가 기능마다 결정 기록 문서에 ADR 을 더했다.
- 그래서 5개 기능 모두 이 파일을 가진 것으로 기록됐다.
- 사람이 ADR 두 개를 덧붙이자 루프 사전 점검이 통과한 5개를 전부 다시 열었다.
- 원장을 커밋본으로 되돌리고 driftIgnore 를 넣은 뒤 `feature audit` 로 확인했다.

**확인.**
- 맞음 — README 는 공용 기록을 `rules.driftIgnore` 에 넣으라고 권한다. 하지만 init 기본값은 비어 있다.
- 사전 점검은 묻지 않고 바로 다시 연다.

**원인.** 사전 점검의 drift 처리(`reopen_drifted_for_loop`, `commands/feature/prepare.sh`)가 검증 뒤 바뀐 파일을 가진 통과 기능을 모두 다시 열었다. 파일 종류를 가리지 않았다.

**반영.**
- 통과한 기능 둘 이상이 함께 가진, 소스가 아닌 파일이 바뀌었으면 아무것도 다시 열지 않고 멈춰 묻는다(`shared_drifted_records`, `lib/drift.sh`).
- 안내: driftIgnore 에 넣거나, 다시 검증하려면 `feature drift --reopen`.
- 코드 파일은 그대로 다시 연다.
- init 기본 driftIgnore 에 파일 이름을 넣는 것은 하지 않았다.

**왜 이렇게 고쳤나.**
- 그대로 다시 열면 사람이 한 줄 덧붙일 때마다 그 파일을 가진 통과 기능이 전부 다시 열린다(`lib/drift.sh` 주석).
- 소스는 넣지 않는다. 여러 기능이 함께 고친 코드가 바뀌면 다시 검증하는 것이 drift 의 목적이다(같은 주석).
- 기본 driftIgnore 를 버린 이유: 기록 파일의 이름과 자리는 프로젝트마다 다르다.

**시험.** `test_preflight_asks_before_reopening_for_shared_record` (`b336b19`)

## O11 — 반려 직후 사용량으로 멈춘 루프가 다음 실행을 막았다

**보고.**
- 루프가 한 기능을 반려한 직후 usage-limit(예상 멈춤)으로 끝났다.
- 반려된 시도의 변경이 트리에 남았다. 다음 실행의 사전 점검은 "작업 트리가 깨끗하지 않다" 로 막혔다.
- 문서대로 `feature park` 로 보관했다. 하지만 사람이 한 park 는 되살리지 않아, 다음 시도가 처음부터 다시 구현한다.
- 반려 사유가 구체적이었다(재현 3개와 고칠 방법). 이어서 고치면 싼 일이었다.

**확인.**
- 맞음 — 커밋 운용의 사전 점검은 트리가 깨끗해야 시작한다.
- 루프가 끝까지 돌고 멈추면(사용량 · 최대 바퀴) 반려된 시도가 트리에 남는다. 끊긴 실행이 아니라 보관하지 않는다.
- 그래서 `--wait-for-reset` 으로 다시 돌 때도 같은 자리에서 막힌다.

**원인.**
- 시도를 `park --resume` 으로 보관하는 길은 루프가 끊겼을 때(`stop_unfinished_loop`, `commands/loop.sh`)뿐이었다.
- 루프가 정상으로 끝나면(usage-limit 등) 트리에 남은 시도를 아무도 치우지 않았다.
- 사람의 `park` 는 막힘 보관과 같아 되살리지 않는다(참고로만 알린다).

**반영.**
- 커밋 운용에서 루프가 끝날 때(사용량 · 최대 바퀴 · 예산 · 대기) 트리에 남은 시도를 `park --resume` 으로 보관한다(`park_attempts_left_in_tree`, `commands/trace.sh`).
- 보관 부분은 끊긴 실행과 함께 쓰게 `park_in_flight_for_resume`(`lib/features.sh`)으로 묶었다.
- 다음 `feature start` 가 되살린다. 반려 · 게이트 실패 사유는 지우지 않아 그 사유만 고친다(`commands/feature/human.sh` 의 `cmd_park`).
- stuck · 원장을 못 읽음은 건드리지 않는다.
- 커밋 없는 운용은 그대로 둔다.
- 보고서의 이상 신호에 "루프가 끝날 때 트리에 남은 시도를 보관했다" 가 남는다(`loop-park`, `lib/report.sh`).

**왜 이렇게 고쳤나.**
- stuck 을 건드리지 않는 이유: 사람이 대조표를 제출할 수 있다(`commands/trace.sh` 주석).
- 커밋 없는 운용을 두는 이유: 다음 루프가 진행 중인 기능을 먼저 고른다(같은 주석).
- 이 보고는 2026-11-24 에 "미반영 — 제안" 으로 적혔다(`7692faa`). 그 제안대로 2026-12-01 에 반영했다(`894fc3e`).

**시험.** `test_loop_end_parks_rejected_attempt_for_resume_in_commit_mode`, `test_loop_end_keeps_attempt_when_stuck` (`894fc3e`)

## O12 — 명령만 실행하는 실행기가 세션 모델(Opus)로 떴다

**보고.**
- 루프의 결정론 노드마다 `harness-runner` 가 뜬다. 기능당 약 6개다.
- 첫 루프: 기능 5개에 에이전트 40개 = 구현 5 + 검증 5 + 실행기 약 30.
- 실행기 정의에 model 이 없어 세션 모델(Opus)을 물려받는다.
- 명령 하나를 그대로 실행하고 원문을 돌려주는 일이라 모델 판단이 필요 없다.

**확인.** 맞음 — 보고 [Q7](Q-monorepo-0-3-7.md) 과 같다.

**원인.** `agents/harness-runner.md` 에 `model` 이 없다. 워크플로도 하위 에이전트에 모델을 넘기지 않았다.

**반영.**
- 0.3.10 의 `loop.models`(`presets/_defaults.json`, `workflows/feature-loop.js` 의 `modelFor`).
- 실행기는 기본 haiku, 구현자 · 검증자는 세션 모델.
- 연속된 명령(사용량 읽기 · 다음 기능 고르기)을 한 실행기 호출로 묶는 것은 하지 않았다.

**왜 이렇게 고쳤나.**
- 실행기는 명령 원문만 돌려주니 가벼운 모델로 충분하다. 루프에서 가장 자주 뜬다(`presets/_defaults.json` 의 `_about`).
- 구현자 · 검증자는 품질에 바로 닿아 세션 모델로 둔다([guide/loop.md](../guide/loop.md)).
- 명령을 묶지 않은 이유는 확인하지 못함 — 당시 기록에 없다.
- 실제 루프에서 haiku 실행기가 명령 원문을 그대로 돌려주는지는 아직 확인하지 못했다([guide/limits.md](../guide/limits.md)).

**시험.** `test_preflight_carries_loop_models`, `tests/workflow-sim-recovery.mjs` 실행 10(실행기 모델이 haiku 인지 본다) (`02db8bb`)
