# 워커별 사용량

[목차](README.md) · 설계: [design/worker-usage.md](../design/worker-usage.md) · 근거 측정: [research/worker-session-cost.md](../research/worker-session-cost.md)

## 한 줄 요약

`loop run` 이 headless 세션을 끝내면, 하네스가 Claude Code 의 대화 기록에서 워커(구현자 · 검증자 · 실행기 · 본 세션)마다 쓴 토큰을 세어 trace 에 남기고, 보고서에 "워커별 사용량" 절이 생긴다.

## 그림

![워커별 사용량 — 개요: 누가 무엇을 하고 어디로 넘기는가](img/worker-usage.svg)

![워커별 사용량 — 자세히: 단계마다 하는 일 · 왜 · 코드](img/worker-usage.detail.svg)

<!-- 그림은 flows/worker-usage.json 에서 하네스가 그린다(harness flow render worker-usage). 그림을 고치려면 JSON 을 고친다. -->

## 단계

1. **Claude Code → 대화 기록 남기기** → 본 세션 `<세션 id>.jsonl`, 워커마다 `agent-<id>.jsonl` · `.meta.json`. (하네스 밖)
2. **loop run → 결과 JSON 저장** → `.harness/runs/<시각>.json`(session_id · modelUsage), 그다음 사용량 읽기. `commands/loop.sh:run_once`
3. **기록 읽기 → 기록 찾기** → 세션 id 로 본 세션 기록과 워커 기록 · 메타를 모은다. 없으면 "읽지 못함". `lib/session_usage.sh:session_transcript`
4. **기록 읽기 → 응답 하나씩 세기** → 잘린 줄은 건너뛰고, 같은 message.id 는 하나만. `lib/session_usage.sh:worker_usage_json`
5. **기록 읽기 → 워커 표 만들기** → 라벨 · 역할 · 모델 · 기능 · 요청 · 입력 · 출력, 입력이 큰 순. `lib/session_usage.sh:worker_usage_json`
6. **기록 읽기 → 결과 JSON 과 맞춰 보기** → 모델별 네 칸이 같은가. 다르면 다른 칸을 남긴다. `lib/session_usage.sh:worker_usage_json`
7. **loop run → trace 에 남기기** → `loop-usage` 한 줄. 실패해도 루프는 그대로. `commands/loop.sh:record_worker_usage`
8. **loop run → 보고서 다시 만들기** → 끝까지 돈 실행이면 `trace report` 한 번 더. `commands/loop.sh:run_once`
9. **보고서 → 절 그리기** → 역할별 · 기능별 · 입력이 큰 워커 표. `lib/report.sh:build_report`

## 코드 단위 — 무엇을 왜

### `commands/loop.sh:run_once`

- **받는 것:** 최대 바퀴 · 병렬 · 기다림 한도. **하는 일:** headless claude 를 띄우고 결과 JSON 을 저장한 뒤 `loop-run` → `record_worker_usage` → 멈춤 · 끊김 판정 → (끝까지 돈 실행이면) `trace report`. **남기는 것:** trace 두 줄, 보고서.
- **왜 `record_worker_usage` 를 멈춤 · 끊김 판정보다 먼저 부르나:** 멈춤(`finish_stopped_loop`) · 끊김(`record_unfinished_loop`) 마무리도 `trace report` 로 보고서를 다시 만든다. 그 전에 trace 에 있어야 함께 실린다.
- **왜 끝까지 돈 실행에서 보고서를 다시 만드나:** 워크플로우는 세션 안에서 `trace report --stop-reason` 으로 보고서를 만든다. 그때는 세션이 끝나지 않아 `loop-usage` 가 없다. 다시 만들 때는 `--stop-reason` 을 주지 않는다 — 끝 기록 · 원장 커밋을 두 번 하지 않는다. 가드 변이 M37.
- **버린 방법:** report.md 끝에 덧붙이기 — 다음 `trace report` 가 덮어쓴다.

### `lib/session_usage.sh:session_transcript`

- **받는 것:** 세션 id. **하는 일:** `$(claude_config_dir)/projects/*/<id>.jsonl` 의 첫 파일. **돌려주는 것:** 경로 또는 빈 출력.
- **왜 glob 인가:** 프로젝트 폴더 이름은 Claude Code 가 경로를 바꿔 만든다(`/private/tmp/x` → `-private-tmp-x`). 그 규칙을 따라 하면 규칙이 바뀔 때 깨진다. 세션 id 는 겹치지 않는다.
- **왜 id 모양을 보나:** 결과 JSON 은 바깥 프로그램의 출력이고, id 를 경로 조각으로 쓴다. `..` · `/` 가 섞이면 찾지 않는다.
- **`claude_config_dir` 이 `CLAUDE_CONFIG_DIR` 을 따르는 이유:** 그 변수를 주고 돌린 세션의 기록이 `<폴더>/projects/` 에 적혔다(연구 실측 5).

### `lib/session_usage.sh:worker_usage_json`

- **받는 것:** 결과 JSON 경로. **하는 일:** 기록을 찾아 jq 두 번(기록 전부 · 메타 전부)으로 읽고, 세 번째 jq 로 워커 표 · 본 세션 · 맞춰 보기를 만든다. **돌려주는 것:** `loop-usage` 칸 JSON 한 줄(못 읽으면 `available:false` 와 까닭).
- **왜 `jq -R 'fromjson?'` 인가:** `loop stop --now` 가 claude 를 끊으면 마지막 줄이 쓰다 만 채 남을 수 있다. 줄 하나 때문에 전체를 잃지 않는다. 가드 변이 M30.
- **왜 `group_by(.id) | map(last)` 인가:** 한 응답이 내용 블록마다 같은 id · 같은 usage 로 겹쳐 적힌다(현장 워커 하나가 줄 72 · 고유 35). 가드 변이 M29.
- **왜 메타만 있는 워커도 넣나:** API 오류로 응답 없이 죽은 검증자도 표에 보여야 한다(found-by-harness-2 의 29 — 그때는 그런 검증자를 반려로 셌다). 가드 변이 M31.
- **왜 결과 JSON 과 맞춰 보나:** 기록은 Claude Code 내부 형식이다. 바뀌면 표가 조용히 틀린다. 결과 JSON 의 `modelUsage` 는 Claude Code 가 같은 세션을 세어 준 값이라 기준이 된다. 현장 실행 하나에서 네 칸이 모두 같았다. 가드 변이 M32.
- **`<synthetic>` 을 빼는 이유:** 오류 자리에 들어가는 가짜 응답의 모델 이름이다. usage 가 0 이라 합에는 영향이 없지만 모델 이름 칸이 지저분해진다.
- **버린 방법:** 워커마다 jq 를 따로 부르기 — 워커가 60개면 jq 120번. 한 번에 읽어도 현장 실행 하나(약 2.5MB)가 0.3초였다.

### `commands/loop.sh:record_worker_usage`

- **받는 것:** 결과 JSON 경로. **하는 일:** `worker_usage_json` 의 출력이 `available` 을 가진 JSON 객체인지 보고 trace 에 `loop-usage` 로 남긴다. 아니면 `{"available":false,"reason":"대화 기록을 읽다가 실패했다…"}` 로 바꾼다.
- **왜:** 사용량은 보조 기록이다. 읽기가 어떻게 실패해도 `run_once` 의 종료 코드 · 다음 단계가 바뀌면 안 된다(`set -e` 셸이라 실패를 여기서 삼킨다).

### `lib/report.sh:build_report` (워커별 사용량 절)

- **받는 것:** trace 전부. **하는 일:** 마지막 `loop-usage` 와 마지막 `loop-end` 를 견주고 네 상태 가운데 하나를 그린다. **남기는 것:** report.md 의 절, 어긋났으면 "하네스 이상 신호" 한 줄.
- **왜 마지막 `loop-end` 와 견주나:** 대화 세션(스킬)에서 돈 실행은 `loop-end` 만 남기고 `loop-usage` 는 없다. 견주지 않으면 앞 실행 값이 이번 실행 것처럼 보인다. 가드 변이 M33.
- **왜 표가 셋인가:** 역할별은 "어느 정의를 줄일까", 기능별은 "어느 기능이 비쌌나", 워커별은 "어느 한 번이 컸나" 에 답한다. 현장 실행에서 묶음 검증 하나(워커별)가 opus 캐시 읽기의 83% 였고, preflight 실행기(역할별 안의 모델)만 opus 였다.
- **왜 10개로 자르나 · 남은 수를 적나:** 실행기만 수십 개라 표가 길어진다. 자른 것을 숨기면 "다 봤다" 로 읽혀 남은 수와 자리(trace)를 적는다.

## 갈림길

| 상황 | 어떻게 알아채나 | 다음 |
|---|---|---|
| 결과에 session_id 없음 | jq 로 빈 값 | `available:false`, 절은 "읽지 못했다" |
| 기록 파일 없음 | glob 에 파일 없음 | `available:false`, 찾은 자리를 적는다 |
| 기록 형식이 바뀜 | 모델별 합 ≠ modelUsage | `matches:false`, 절 머리 · 이상 신호 |
| jq 실패 | 출력이 JSON 객체가 아님 | `available:false` "읽다가 실패했다" |
| 대화 세션에서 돈 실행 | 마지막 loop-end 가 더 늦다 | 절은 "loop run 밖에서 돌았다" 한 줄 |

어느 경우든 `loop run` 의 종료 코드 · 원장 커밋은 그대로다.

## 실제 예시

임시 프로젝트(플러그인을 프로젝트 설정에서 켜지 않음, 루프 격리, 모델 haiku, 기능 하나)에서 실제로 돌렸다.
```
$ harness loop run --max 3
▶ loop: pending 1개, 최대 3바퀴, 병렬 1 — 기록 .harness/runs/20261218T102023Z.log
{"stopReason":"all-done", … "passing":["sub"], …}
```
trace 의 마지막 줄(줄임):
```
{"ts":"2026-12-18T10:21:40Z","event":"loop-usage","available":true,"session":"c9e86ccd-…",
 "host":{"model":"claude-opus-5-5","requests":5,"input":127330,"cacheWrite":13570,"cacheRead":113748,"output":897},
 "workers":[{"label":"검증:sub#1","role":"harness-reviewer","model":"claude-haiku-5-5","phase":"Loop","feature":"sub","requests":4,"input":51516, …}, …],
 "matches":true}
```
보고서의 절(줄임):
```
## 워커별 사용량 — 마지막 실행

세션 `c9e86ccd` · 워커 13개. 대화 기록의 합계가 결과 JSON 의 모델별 합계와 같다.

| 역할 | 워커 | 요청 | 입력 | 그중 캐시 읽기 | 출력 |
|---|---|---|---|---|---|
| harness-runner | 11 | 22 | 93,562 | 67,721 | 4,695 |
| harness-reviewer | 1 | 4 | 51,516 | 35,079 | 2,078 |
| harness-implementer | 1 | 4 | 45,843 | 32,324 | 904 |
| 본 세션(워크플로우를 띄움) | 1 | 5 | 127,330 | 113,748 | 897 |

### 기능별
| sub | 5 | 14 | 122,629 | 86,571 | 4,014 |

### 입력이 큰 워커
| 검증:sub#1 | harness-reviewer | claude-haiku-5-5 | 4 | 51,516 | 35,079 | 2,078 |
| 구현:sub#1 | harness-implementer | claude-haiku-5-5 | 4 | 45,843 | 32,324 | 904 |
| preflight | harness-runner | claude-haiku-5-5 | 2 | 8,867 | 3,705 | 752 |
…
나머지 3개는 `.harness/trace.jsonl` 의 loop-usage 에 있다.
```
같은 프로젝트를 고치기 전 코드로 돌렸을 때는 역할이 모두 `workflow-subagent`(기본 에이전트)였고 실행기 한 번이 약 28,000 토큰이었다. 이 절이 그것을 드러냈다(T20).

## 왜 이렇게 흐르나

- **세션이 끝난 뒤에 읽는다.** 세션 안(워크플로우 끝)에서는 본 세션의 마지막 요청이 아직 없다. 기록도 아직 쓰이는 중이다.
- **읽기(lib)와 남기기(loop run)를 나눴다.** 읽기는 결과 파일 하나만 받아 JSON 을 내는 순수한 일이라 현장 실행 기록으로 따로 돌려 봤다(0.3초, 합 일치). 남기기는 루프의 실패 처리 규칙을 따른다.
- **보고서는 trace 에서만 그린다.** 다른 절과 같은 원천이라 멈춤 · 끊김 · 다시 만들기 어느 길로 와도 같은 절이 나온다.
- 버림: 워커를 독립 세션으로 돌려 결과 JSON 을 워커마다 받기 — 루프 뼈대를 Workflow 밖으로 옮겨야 하고 토큰 차이는 요청당 477 이었다(연구 "구조 비교").
- 버림: 워크플로우가 `agent()` 결과에서 사용량을 받아 trace 에 쓰기 — Workflow 의 `agent()` 는 워커의 토큰을 돌려주지 않는다(`budget.spent()` 는 출력 토큰 누적 하나뿐).
