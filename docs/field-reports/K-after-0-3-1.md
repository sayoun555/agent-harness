# 보고 K — 0.3.1 을 쓴 뒤 (7건)

목차: [README](README.md)

[보고 J](J-monorepo-first-loop.md) 의 현장이 0.3.1 로 교착을 풀고(park · 끊긴 진행 중 표시 해제 · 판정 파일 제출 · 대기 한도 자동) 다시 돌렸다. 그 뒤 사람이 결정(서버 언어)을 바꾸며 나온 것이다.

고친 것은 두 커밋에 있다. 4fc3053 이 K1 · K5 · K6 · K7 을 바로 넣었다(플러그인 0.3.2). K2 · K3 · K4 는 처음에 "결정 대기" 로 선택지만 적어 두었고, ca93a0c 가 하나씩 골라 넣었다.

## K1 — 돌고 있는 루프를 멈출 명령이 없었다

**보고.**
- 루프를 멈출 명령이 없어 headless claude 의 pid 를 찾아 죽였다.
- 구현 중이던 기능이 verified · 진행 중인 채 남았다.

**확인.** 맞음. `loop` 은 run · schedule 뿐이었다.

**원인.** `commands/loop.sh` 에 멈춤 명령이 없었다. 프로세스를 죽이는 것 말고는 길이 없었고, 그렇게 끝내면 진행 중 표시가 남았다(보고).

**반영.**(`commands/loop.sh` · `workflows/feature-loop.js`)
- `loop stop`: 지금 기능을 마치고 멈춘다. 요청은 `.harness/runs/stop` 파일이다. 바퀴마다 부르는 `loop tick` 이 읽고 지운다. 세션에서 돌린 루프에도 걸린다.
- `loop stop --now`: headless claude 와 그 자손을 끝낸다. 진행 중인 기능은 park 한다(반려 사유 · 시도 수는 남는다). 보고서와 원장 커밋을 남긴다.
- 잠금 파일(`.harness/loop.lock`)에 loop run 의 pid · 기록 · headless claude 의 pid 를 한 줄씩 적는다. `--now` 가 끝낼 대상이 이 pid 다.
- `loop status`: pid · 기록 · 최근 사건 · 진행 중 기능.
- [보고 J14](J-monorepo-first-loop.md) 의 `loop run --detach` 도 넣었다(출력은 `.harness/runs/detached-*.out`).
- 루프는 사용량 읽기(`usage --json`)를 `loop tick --json` 으로 바꿨다. 멈춤 요청이 있으면 `stopped` 로 끝난다.
- 그 뒤(a93eaf6, 보고 V1): 멈춤 요청을 받으면 trace · `loop status` 에 보이고 끝 점검을 건너뛴다.

**왜 이렇게 고쳤나.**
- 멈춤 요청을 사용량과 같은 명령으로 묻는다. 바퀴마다 한 번이라 에이전트 호출이 늘지 않는다(`workflows/feature-loop.js` 주석).
- 버린 방법: 확인하지 못함.

**시험.** `test_loop_stop_request_is_read_once_by_tick` · `test_loop_stop_now_ends_running_loop_and_parks_in_flight`(`--detach` 로 띄워 멈춘다), `tests/workflow-sim-recovery.mjs` 실행 8(`runStopRequested`). 커밋 4fc3053.

## K2 — 통과한 기능의 요구를 바꿀 길이 없었다

**보고.**
- 통과한 기능의 스택(언어)을 바꿀 길이 없다.
- `feature edit` 는 통과한 기능의 설명을 막는다.
- 파일을 옮기면 drift 가 옛 설명으로 다시 연다.

**확인.** 맞음.

**원인.**
- `feature edit` 는 통과한 기능의 설명 · 완료 기준을 막는다(보고 H2 — 기록과 어긋나지 않게).
- drift 로 다시 열면 상태만 바뀌고, 원장의 설명은 옛 것 그대로다.

**반영.**(ca93a0c, `commands/feature/manage.sh` 의 `cmd_reopen`)
- `feature reopen ID --reason 이유`: 통과 기록(passedAt · 판정 메모)을 history 에 남기고 pending 으로 돌린다. 시도 수 · 범위 · 진행 중 표시는 지운다.
- 그 뒤 `feature edit` 로 요구를 고친다. 통과한 기능을 edit 하려 하면 거부 메시지가 reopen 을 안내한다.
- 코드와 기록 파일 해시는 그대로 둔다.
- 이 기능에 기대는(dependsOn) 통과 기능을 알려 준다.

**왜 이렇게 고쳤나.**
- 해시를 그대로 두는 이유: 다음 시도는 지금 코드 위에서 바꾸고, 검증자는 기록 때 대비 바뀐 곳을 본다.
- 버린 방법: `feature supersede 옛ID --by 새ID`. 4fc3053 에서 reopen 과 함께 후보로 적었다. 상태 하나와 파일 소유 이전 규칙이 더 들어 넣지 않았다(ca93a0c).

**시험.** `test_reopen_passing_feature_for_changed_decision`. 커밋 ca93a0c.

## K3 — 프리셋이 언어 하나로 고정돼 있었다

**보고.**
- 프리셋이 언어 하나로 고정돼 있다.
- 기준 문장에 Java · Kotlin 표현이 섞여 있다.

**확인.**
- 맞음.
- 게다가 spring 의 계층 import 규칙은 `*.java` 만 봐서 Kotlin 에서는 걸리지 않았다.
- public 메서드 수는 Java 선언만 셌다.

**원인.** 프리셋에 언어 층이 없었다. 확장자 · import 규칙 글롭 · public 메서드 패턴이 Java 값 하나였다. 기준 문장은 두 언어 표현을 한 문장에 함께 적었다.

**반영.**(ca93a0c)
- `project.json` 의 `language`(java · kotlin): 프리셋의 `languages.<언어>` 층을 프리셋 바로 위에 얹는다(`lib/common.sh` · `presets/spring.json`).
- 층에 든 값: 확장자 · import 규칙 글롭 · `rules.publicMethodPattern`.
- 기준 문장의 언어별 표현은 `(Java)` · `(Kotlin)` 줄로 나눴다. 고른 언어 줄만 프롬프트에 들어간다(Q9 · K5 · K9 · B9).
- 비우면 지금처럼 둘 다 들어간다.
- 그 뒤(b336b19, 보고 O3): `(Python)` 줄이 생겼고, 다른 프리셋의 언어 줄은 언어를 비워도 거른다.

**왜 이렇게 고쳤나.**
- 층으로 얹는 이유: 언어를 바꿀 때 overrides 를 손으로 걷어 내지 않게(시험 주석).
- 버린 방법: 확인하지 못함.

**시험.** `test_language_layer_selects_values_and_criteria_lines`, 그 뒤 `test_spring_criteria_drop_python_lines_even_without_language`(b336b19). 커밋 ca93a0c.

## K4 — 겹치는 프로젝트 기준이 그대로 붙었다

**보고.** `criteria add` 가 공통 · 스택 기준과 겹치는지 보지 않았다. 그래서 겹치고 어긋나는 프로젝트 기준이 생겼다.

**확인.** 맞음.

**원인.** `criteria add` 는 받은 제목 · 규칙을 P<번호> 로 바로 붙였다. 있는 기준과 비교하는 단계가 없었다.

**반영.**(ca93a0c, `commands/criteria.sh` · `lib/criteria.sh`)
- 제목이 비슷한 기준이 있으면 붙이지 않고 보여 준다. 번호도 쓰지 않는다.
- 비슷함: 한글 두 글자 조각 · 영문 낱말이 둘 이상 겹친다.
- `--overrides K5`: 제목 · 본문에 "K5 보다 우선" 을 적는다. 대조표에도 보인다.
- `--distinct`: 다른 규칙이면 이것으로 다시 낸다.
- `--from` 의 기준은 구체화하는 대상이라 비교에서 뺀다.

**왜 이렇게 고쳤나.**
- 처음 적은 결정거리: 겹침을 찾는 방법(제목 · 핵심어)과 우선 관계 표기(4fc3053).
- 제목 비교는 현장 사례(원시값 포장 · 일급 컬렉션)에서 K5 · K6 을 찾는다.
- 핵심어 비교를 버린 이유는 확인하지 못함.

**시험.** `test_criteria_add_stops_on_similar_existing_criterion`. 커밋 ca93a0c.

## K5 — `criteria edit` 가 없어 손으로 고쳤다

**보고.** `criteria edit` 가 없어 손으로 고쳤다. 빼고 다시 넣으면 번호가 버려진다.

**확인.** 맞음.

**원인.** 프로젝트 기준을 바꾸는 명령이 add · remove 뿐이었다.

**반영.**(4fc3053, `commands/criteria.sh`)
- `criteria edit P<번호>`: 준 칸(제목 · 규칙 · 이유 · 적용 조건 · 확인 방법)만 바꾼다. 번호는 그대로다.
- 이력(날짜 · 칸 · 이유)은 `.harness/criteria/history.txt` 에 남는다. 프롬프트에는 들어가지 않는다.
- remove 와 같이, 진행 중인 기능이 있으면 거부한다.

**왜 이렇게 고쳤나.**
- 번호를 그대로 두는 이유: 빼고 다시 넣으면 번호가 버려진다.
- 진행 중이면 거부하는 이유: edit · remove 는 기준을 느슨하게 할 수 있다. 루프 안의 에이전트가 자기가 어긴 기준을 고치거나 빼서 통과하지 못하게, 루프 사이에 사람이 한다(`commands/criteria.sh` 주석).
- 이력을 프롬프트 밖에 둔 이유: 확인하지 못함.

**시험.** `test_criteria_edit_keeps_number_and_logs_history`. 커밋 4fc3053.

## K6 — park 하기 전에 무엇이 되돌려지는지 볼 수 없었다

**보고.** park 미리 보기가 없어 파일별로 직접 diff 를 떴다.

**확인.** 맞음.

**원인.** `feature park` 에 미리 보기 선택지가 없었다.

**반영.**(4fc3053, `commands/feature/human.sh`)
- `feature park ID --dry-run`: 파일별 추가 · 수정 · 삭제와 줄 수를 보인다. 원장 · 트리는 바꾸지 않는다.
- 그 파일을 통과한 다른 기능도 검증했으면 알린다.

**왜 이렇게 고쳤나.** 확인하지 못함 — 당시 기록에 이유가 없다.

**시험.** `test_park_dry_run_previews_without_changing`. 커밋 4fc3053.

## K7 — `feature status` 에 진행 중인 기능이 안 보였다

**보고.** `feature status` 에 진행 중인 기능이 안 보여 jq 를 따로 돌렸다.

**확인.** 맞음.

**원인.** `feature status` 는 상태별 개수만 냈다(4fc3053 전 `commands/feature/query.sh`).

**반영.**(4fc3053)
- 진행 중인 기능(기록 전 — 변경이 트리에 있을 수 있는 기능)과 그 범위를 보인다.
- 커밋 없는 운용에서 범위 없는 기능은 "⚠️ 범위 없음 — 기록할 때 트리의 기록 전 변경을 모두 가져간다" 고 알린다.
- `--json` 에 `inFlight`.

**왜 이렇게 고쳤나.**
- 범위 경고의 이유: 범위가 없는 진행 중 기능은 트리 전체를 맡는다(`lib/drift.sh` 주석). 기록할 때 무엇이 함께 들어가는지 미리 보이게 한다(`commands/feature/query.sh` 주석).
- 버린 방법: 확인하지 못함.

**시험.** `test_status_lists_in_flight_features`. 커밋 4fc3053.
