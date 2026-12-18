# 기능 상세 설계: worker-usage

설명: `loop run` 이 끝난 뒤 워커(구현자 · 검증자 · 실행기 · 본 세션)마다 쓴 토큰을 Claude Code 의 대화 기록에서 읽어 실행 기록(trace)과 보고서에 싣는다.
실제로 어떻게 도는지: [workflows/worker-usage.md](../workflows/worker-usage.md) · 근거 측정: [research/worker-session-cost.md](../research/worker-session-cost.md)

## 목표

- 어느 워커가 토큰을 얼마나 썼는지 보고서 한 절로 본다: 역할별 합 · 기능별 합 · 입력이 큰 워커.
- 구조는 바꾸지 않는다. 워커는 그대로 Workflow 의 서브에이전트다. 독립 세션으로 바꾸면 얻는 "워커별 사용량" 을 기록에서 얻는다.
- 모델을 부르지 않는다. 루프 토큰이 늘지 않는다.
- 읽은 값이 맞는지 스스로 확인한다: 모델별 합을 결과 JSON 의 `modelUsage` 와 맞춰 본다.
- 기대는 것:
  - `commands/loop.sh:run_once` 가 남기는 결과 JSON(`.harness/runs/<시각>.json`, `claude -p --output-format json`)의 `session_id` · `modelUsage`
  - Claude Code 의 대화 기록 자리와 모양(연구 문서 실측 4)
  - 보고서 생성(`lib/report.sh:build_report`) — trace 와 원장만 읽는다

## 요구와 인수 기준

| 요구 ID | 내용 | 인수 기준 |
|---|---|---|
| R1 | 사용자: "서브 에이전트 기록에서 워커별 사용량을 뽑아 루프 보고서에 싣는다" | `loop run` 한 번 뒤 보고서에 "워커별 사용량 — 마지막 실행" 절이 생기고, 워커마다 라벨 · 역할 · 모델 · 요청 · 입력 · 캐시 읽기 · 출력이 보인다 |
| R2 | 값이 틀리면 안 된다 | 한 응답이 여러 줄로 적혀도 한 번 센다. 기록 합이 결과 JSON 의 모델별 합과 같으면 "같다", 다르면 다른 칸을 절 머리와 이상 신호에 적는다 |
| R3 | 루프를 멈추게 하면 안 된다 | 기록이 없거나 깨져도 `loop run` 의 종료 코드 · 보고서 · 원장 커밋은 그대로다. 까닭만 남는다 |
| R4 | 앞 실행 값을 이번 것처럼 보이지 않는다 | 대화 세션에서 돈 실행 뒤의 보고서는 "loop run 밖에서 돌아 읽지 않았다" 를 낸다 |
| R5 | 토큰은 실측으로 | 모델 호출 0. 실측: 현장 실행 하나(기록 약 2.5MB, 워커 14)를 0.3초에 읽었다 |

## 현재 코드

- `run_once` 는 결과 JSON 에서 비용 · 토큰 · 턴 합계만 `loop-run` 으로 남긴다(`run_cost_json`).
- 보고서의 "실행 합계" 는 세션 전체 합 한 줄이다. 워커는 나뉘지 않는다.
- 워크플로우는 세션 안에서 `trace report` 로 보고서를 만든다. 그때는 세션이 끝나지 않아 마지막 사용량이 빠진다.

## 구성 요소

| 무엇 | 어디 | 할 일 |
|---|---|---|
| 기록 읽기 | `lib/session_usage.sh` | 세션 id → 기록 파일 → 워커별 합 · 맞춰 보기 |
| 남기기 | `commands/loop.sh:record_worker_usage` | 세션이 끝난 뒤 `loop-usage` 를 trace 에 |
| 보고서 다시 만들기 | `commands/loop.sh:run_once` | 끝까지 돈 실행이면 `trace report` 를 한 번 더 |
| 보고서 절 | `lib/report.sh:build_report` | 마지막 `loop-usage` 를 표 셋으로 |
| 설정 폴더 | `lib/common.sh:claude_config_dir` | `CLAUDE_CONFIG_DIR` 또는 `~/.claude` |

## 인터페이스

### 명령줄

새 명령은 없다. `harness loop run` 이 끝날 때 늘 한다. 끄는 설정은 두지 않는다 — 모델 호출이 없고, 실패해도 루프에 닿지 않는다.

### trace 이벤트 `loop-usage`

| 필드 | 타입 | 필수 | 뜻 |
|---|---|---|---|
| `available` | bool | 예 | 읽었으면 true |
| `reason` | 문자열 | available=false 일 때 | 읽지 못한 까닭 |
| `session` | 문자열 | 찾았을 때 | 세션 id |
| `host` | 객체 | available=true | 본 세션: `model, requests, input, cacheWrite, cacheRead, output` |
| `workers[]` | 배열 | available=true | 입력이 큰 순. `label, role, model, phase, [feature], requests, input, cacheWrite, cacheRead, output` |
| `matches` | bool 또는 null | available=true | 결과 JSON 과 같으면 true, 다르면 false, 결과에 모델별 합이 없으면 null |
| `mismatch[]` | 배열 | matches=false | `{model, field, transcript, result}` |

### 시그니처

```bash
session_transcript <세션 id>      # → 본 세션 기록 경로, 없으면 빈 출력. id 모양([A-Za-z0-9-]+)이 아니면 빈 출력
worker_usage_json <결과 파일>      # → loop-usage 칸 JSON 한 줄. 늘 낸다(못 읽으면 available:false)
record_worker_usage <결과 파일>    # → trace 에 loop-usage. JSON 이 아니면 available:false 로 바꿔 남긴다
claude_config_dir                  # → ${CLAUDE_CONFIG_DIR:-~/.claude}
```
불변식: `worker_usage_json` 은 0 이 아닌 종료 코드로 끝나지 않는다. `run_once` 는 그 결과와 무관하게 같은 길로 끝난다.

## 데이터

- 새 파일은 없다. trace(`.harness/trace.jsonl`, gitignore)에 한 줄이 는다. 현장 실행 하나(워커 14)면 약 4KB.
- 대화 기록은 읽기만 한다. 고치거나 옮기지 않는다.

## 연산 명세

### 기록 찾기 (`session_transcript`)

- `<설정 폴더>/projects/*/<세션 id>.jsonl` 의 첫 파일. 프로젝트 폴더 이름을 만드는 규칙은 따라 하지 않는다.
- 워커 기록: `<세션 id>/subagents/` 아래 `agent-*.jsonl` 전부(하위 폴더 포함). 메타: 같은 이름의 `.meta.json`.

| 경우 | 입력 | 결과 |
|---|---|---|
| 정상 | 결과에 `session_id`, 기록 있음 | available=true |
| 오류 | 결과에 `session_id` 없음(끊긴 출력 · 예전 CLI) | available=false, "session_id 가 없다" |
| 오류 | 기록 없음 | available=false, 찾은 자리를 적는다 |
| 경계 | id 에 `/` · `..` | 빈 출력 — 경로 조각으로 쓰지 않는다 |

### 워커별 합 (`worker_usage_json`)

- assistant 줄 가운데 `message.usage` 가 객체인 것만. JSON 이 아닌 줄(끊겨 잘린 줄)은 건너뛴다.
- 같은 `message.id` 는 마지막 줄 하나만.
- 입력 = `input_tokens + cache_creation_input_tokens + cache_read_input_tokens`.
- 라벨 = 메타의 `description`(없으면 파일 이름). 역할 = `agentType` 에서 `<네임스페이스>:` 를 뗀 것(없으면 `?`). 기능 = 라벨이 `역할:<id>[#n]` 이면 `<id>`.
- 메타만 있고 usage 가 없는 워커(응답을 못 받고 죽음)도 요청 0 으로 넣는다.
- `<synthetic>` 모델(오류 자리 표시)은 모델 이름 · 합에서 뺀다.

| 경우 | 기록 | 기대 |
|---|---|---|
| 정상 | 응답 m1 이 줄 둘, m2 한 줄 | 요청 2, 입력은 m1 · m2 한 번씩 |
| 경계 | 마지막 줄이 잘림 | 그 줄만 건너뛰고 나머지를 센다 |
| 경계 | 메타만 있고 usage 없음 | 요청 0 으로 보인다 |
| 오류 | 결과 JSON 과 opus 출력이 60 대 61 | matches=false, mismatch 한 칸 |

### 보고서 절 (`build_report`)

- 마지막 `loop-usage` 를 쓴다. 마지막 `loop-end` 의 시각이 그보다 늦으면 "loop run 밖에서 돌았다" 한 줄만.
- 표: 역할별(입력 큰 순) + 본 세션 한 줄, 기능별(기능이 있는 워커만), 입력이 큰 워커 10개. 10개를 넘으면 나머지 수와 자리를 적는다.
- 숫자는 세 자리마다 쉼표.

## 처리 흐름

```
claude -p 끝 → 결과 JSON → record_worker_usage → trace(loop-usage)
  ├ 끝까지 돈 실행 → trace report(다시) → 보고서에 절
  ├ loop stop --now → finish_stopped_loop 의 trace report 가 함께 싣는다
  └ 끊김 → record_unfinished_loop 의 trace report 가 함께 싣는다
```
동시성: `loop run` 은 잠금을 잡고 돈다. 세션이 끝난 뒤라 기록 파일은 더 바뀌지 않는다.

## 오류 처리

| 상황 | 알아채는 법 | 다음 |
|---|---|---|
| 결과에 session_id 없음 | jq 로 빈 값 | available=false · 까닭, 루프 그대로 |
| 기록 없음 | glob 에 파일 없음 | available=false · 찾은 자리 |
| 기록 형식이 바뀜 | 모델별 합이 결과와 다름 | matches=false, 절 머리 · 이상 신호에 칸과 두 값 |
| jq 실패(깨진 메타 등) | 출력이 JSON 객체가 아님 | available=false "읽다가 실패했다" |

## 화면·상태

보고서 절의 네 상태: 정상(표 셋) · 어긋남(머리에 굵게, 표는 기록 기준) · 읽지 못함(까닭 한 줄) · 대화 세션 실행 뒤(한 줄). `loop-usage` 가 한 번도 없으면 절이 없다.

## 설계 결정

| 선택 | 이유 | 버린 선택지 |
|---|---|---|
| 대화 기록을 읽는다 | 구조를 바꾸지 않고 워커별 값을 얻는다. 기록 합이 결과 JSON 과 네 칸 모두 같았다(연구 실측 4) | 워커를 `claude -p` 독립 세션으로 — Workflow 밖으로 순서 로직을 옮겨야 한다(연구 "구조 비교") |
| 결과 JSON 과 맞춰 본다 | 기록은 Claude Code 내부 형식이라 바뀔 수 있다. 바뀌면 조용히 틀린 표가 아니라 "다르다" 가 보여야 한다 | 형식 버전을 하드코딩 — 버전 번호가 기록에 없다 |
| trace 에 남기고 보고서는 trace 에서 | "보고서는 trace 와 원장에서 만든다" 를 지킨다. 멈춤 · 끊김 경로가 보고서를 다시 만들 때 함께 실린다 | `loop run` 이 report.md 에 덧붙인다 — 다음 `trace report` 가 지운다 |
| 끝까지 돈 실행은 보고서를 다시 만든다 | 워크플로우는 세션 안에서 보고서를 만들어 그때는 값이 없다. report.md 는 gitignore 라 커밋 운용의 트리를 더럽히지 않는다 | 워크플로우 끝에서 읽기 — 그때는 세션이 끝나지 않았다 |
| 끄는 설정 없음 | 모델 호출 0, 0.3초, 실패해도 루프에 닿지 않는다 | 선택 기능 — 켤 이유가 없는 사람이 없다 |
| 메타만 있는 워커도 넣는다 | 응답 없이 죽은 검증자(29번 결함)도 표에서 보이게 | usage 가 있는 워커만 |

## 검증 계획

| 요구 | 확인 |
|---|---|
| R1 | `test_loop_run_records_worker_usage_from_transcripts` · 실제 `loop run`(아래 확인 결과) |
| R2 | 같은 시험(겹친 줄 · 잘린 줄) · `test_worker_usage_reports_mismatch_with_result_totals` · 가드 변이 M29 · M30 · M32 |
| R3 | `test_worker_usage_unavailable_and_later_session_runs`(종료 0) · M37 |
| R4 | 같은 시험의 뒤 절반 · M33 |
| R5 | 현장 실행 하나를 읽은 시간(0.3초), 모델 호출 없음(코드에 claude 호출 없음) |

## 구현 순서

1. `claude_config_dir` · `lib/session_usage.sh` — 현장 실행 하나로 결과 JSON 과 맞는지 먼저 확인
2. `run_once` 연결 · 보고서 다시 만들기
3. 보고서 절 · 이상 신호
4. 시험 · 가드 변이
5. 실제 `loop run` 으로 끝까지

## 하지 않는 것

- 대화 세션(스킬)에서 돌린 실행은 재지 않는다. 그 세션은 끝나지 않았고, 사람의 대화와 섞여 있다.
- 비용(USD)을 워커별로 나누지 않는다. 결과 JSON 의 비용은 API 단가 환산이고, 구독에서 캐시 읽기를 어떻게 세는지 확인하지 못했다.
- 앞 실행들을 쌓아 보이지 않는다. trace 에 실행마다 남는다.

## 확인 결과 (구현 뒤)

- 시험 · 변이: 위 시험 넷 통과, 변이 M29 ~ M37 모두 잡힘.
- 실제 `loop run`(임시 프로젝트, 격리, 모델 haiku, 기능 하나 통과): 워커 13개, 결과 JSON 과 같음. 이 절이 첫 실행에서 T20(실은 하네스의 에이전트를 쓰지 않음)을 드러냈고, 고친 뒤 워커 합이 509,522 → 190,921 이 됐다.
- 같은 날 찾아 고친 것: 사전 점검 실행기가 세션 모델로 돌던 것(`loop_prompt` 가 `models` 를 넘김, 시뮬레이션 실행 15).
