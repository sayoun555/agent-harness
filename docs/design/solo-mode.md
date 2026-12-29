# 기능 상세 설계: solo-mode

설명: 단독 모드(`loop.mode: solo`) — 구현자 하나가 기능 여러 개를 차례로 구현한다. 기능마다 기록(게이트 포함)을 스스로 돌린다. 독립 검증은 경량처럼 루프 끝에 한 번 한다.
근거 측정: [research/harness-comparison/10-analysis.md](../research/harness-comparison/10-analysis.md) "비용" · [11-failure-reading.md](../research/harness-comparison/11-failure-reading.md)

## 목표

- 작은 기능이 많은 일에서 루프 비용을 줄인다. 점수(통과 수)는 지키고, 게이트 · 끝 검증 · 끝 점검(audit)은 그대로 둔다.
- 근거 — 비교 실험(Web-Bench 9개 프로젝트, Opus 5.5):
  - 점수는 비슷하다. 민감도 판 합계는 표준 153 · 경량 153 · plain(Claude Code 세션 하나) 156 이다.
  - 실행당 비용은 표준 $11.4 · 경량 $7.5 · plain $1.07 이다(`usage.json`, 5분 캐시 단가 하한).
  - 경량 4회(r047 · r049 · r051 · r053)의 루프 비용을 역할별로 나눴다. 구현자 50%(에이전트 89 — 기능마다 새로 떠서 코드를 다시 읽는다) · 실행기 27%(321) · 끝 검증자 20%(6) · 본 세션 3%.
  - 가장 큰 몫은 "기능마다 새 구현자"다. 이 기능은 그 수를 기능 N개당 하나로 줄인다.
- 경량 · 표준은 그대로 둔다. 기본값도 바꾸지 않는다(설계 결정 D4).

## 요구와 인수 기준

| 요구 ID | 내용 | 인수 기준 |
|---|---|---|
| R1 | 사용자: "가벼운 버전 만들어" | `loop.mode: solo` 로 루프가 돈다. 구현자 에이전트 수가 기능 수가 아니라 ⌈기능 수 / loop.soloBatch⌉ 근처다 |
| R2 | 게이트를 건너뛰지 않는다 | 기능마다 `feature record` 가 게이트를 돌린다. 실패하면 기록되지 않는다(경량과 같은 길) |
| R3 | 독립 검증을 남긴다 | 루프 끝에 검토 전 기능을 검증자 하나가 본다(경량의 묶음 검증과 같은 함수) |
| R4 | 멈춤 · 사용량 한도를 지킨다 | 묶음 사이에 사용량을 보고, 묶음 안에서는 기능마다 `loop tick` 으로 멈춤 요청 · 한도를 본다 |
| R5 | 진전 없이 돌지 않는다 | 묶음 하나가 원장을 하나도 바꾸지 못하면 루프가 stuck 으로 멈춘다 |
| R6 | 토큰은 실측으로 | 규칙 · 품질 기준을 기능마다 되풀이하지 않는다. 실험(단독 조건)으로 비용 · 점수를 잰다 |

## 현재 코드

- 표준: 기능마다 구현자 1 · 검증자 1 · 실행기 약 5(`workflows/feature-loop.js:runSequential`).
- 경량: 기능마다 구현자 1 · 실행기 2~3. 검증자는 루프 끝에 하나(`runLight` · `reviewBatch`).
- 기록 명령은 경량이면 독립 검증 없이 "검토 전"으로 기록한다(`commands/feature/record.sh:cmd_record`, `light_mode` — 구현 뒤 `deferred_review_mode` 로 바꿔 경량 · 단독을 함께 본다).

## 구성 요소

| 무엇 | 어디 | 할 일 |
|---|---|---|
| 흐름 | `workflows/feature-loop.js:runSolo` | 묶음마다 구현자 하나를 띄우고, 앞뒤 원장으로 기능별 결과를 낸다 |
| 세션 지시 | `lib/prompts.sh:emit_solo_prompt` | 절차 · 규칙 · 품질 기준을 한 번에 낸다(`harness prompt solo`) |
| 기능 지시 | `lib/prompts.sh:implement_prompt` (mode solo) | 그 기능의 몫만 낸다. 기준이 세션과 다를 때만 기준을 다시 싣는다 |
| 기록 | `commands/feature/record.sh:cmd_record` | 경량 · 단독이면 검토 전으로 기록(`deferred_review_mode`) |
| 사전 점검 | `commands/feature/prepare.sh:check_mode_config` | `solo` 를 받고 `soloBatch` 를 낸다 |
| 설정 | `presets/_defaults.json` | `loop.soloBatch: "auto"`(0.3.33 전에는 5 — [context-budget](context-budget.md)) |

## 인터페이스

### 설정

| 키 | 타입 | 기본 | 뜻 |
|---|---|---|---|
| `loop.mode` | `""` · `light` · `solo` | `""`(표준) | 루프 모드 |
| `loop.soloBatch` | `auto` 또는 1 이상 정수 | `auto`(0.3.33 전 5) | 단독 모드에서 구현자 하나가 맡는 기능 수 — auto 는 잰 기능당 문맥으로([context-budget](context-budget.md) R3) |

### 명령줄

```bash
harness prompt solo [--limit N] [--json]           # 단독 구현자의 세션 지시(읽기만 한다)
harness feature start ID --mode solo [--criteria-seen 버전] [--json]   # 그 기능의 지시만 — 기준은 버전이 다를 때만
```
- `prompt solo` 의 `--limit` 이 없으면 `loop.soloBatch`.
- `--criteria-seen` 이 이 기능의 기준 버전과 같으면 기준 대신 한 줄("세션 지시의 기준과 같다")을 낸다.

### 사전 점검 출력(더하는 칸)

| 칸 | 타입 | 뜻 |
|---|---|---|
| `mode` | `"light"` · `"solo"` | 표준이면 없다 |
| `soloBatch` | 정수 | 단독일 때만 |

### 단독 구현자의 결과(워크플로우 스키마 `SOLO_RESULT`)

| 칸 | 타입 | 뜻 |
|---|---|---|
| `stopped` | bool | `loop tick` 에서 멈춤 요청이나 한도를 보고 끝냈다 |
| `summary` | 문자열 | 무엇을 했는지 2~3문장 |

기능별 결과는 구현자의 말이 아니라 앞뒤 원장으로 낸다(D3).

## 데이터

- 원장 · trace 의 모양은 그대로다. `implement` 이벤트의 `mode` 에 `solo` 가 온다. `loop-end` 에 `mode: "solo"`.
- 검토 전 기록(`unreviewed` · `recordedChange`)은 경량과 같다 — 끝 검증이 같은 diff 를 본다.

## 연산 명세

### 묶음 한 바퀴 (`runSolo`)

1. 앞 원장: 직전 묶음의 뒤 원장을 그대로 쓴다. 처음이면 `feature list --fields id,status,attempts,figma`.
2. 통과 안 한 기능에 Figma 화면이 하나라도 있으면 Figma 구현자 정의로 띄운다. 아니면 보통 구현자.
3. 구현자가 끝나면 뒤 원장을 읽는다. 기능마다 상태나 시도 수가 바뀌었으면 결과 한 줄(`node: solo`, `result: 새 상태`).
4. 바뀐 기능이 없으면 결과 하나(`halt`): 구현자가 응답하지 않았으면 `no-response`, 했으면 `no-progress`.
5. 구현자가 `stopped` 면 루프는 다음 묶음을 시작하지 않는다(`stopReason: stopped`, 한도면 다음 `loop tick` 이 `usage-limit` 을 낸다).

| 케이스 | 앞 | 뒤 | 결과 |
|---|---|---|---|
| 정상 | a·b pending | a·b passing | a: passing · b: passing |
| 게이트 실패 뒤 막힘 | a pending(0) | a blocked(3) | a: blocked |
| 판단 요청 | a pending | a needs-decision | a: needs-decision |
| 진전 없음 | a pending(1) | a pending(1) | no-progress, halt → stuck |
| 응답 없음 | a pending | a pending | no-response, halt → stuck |

### 기능 지시의 기준 (`implement_prompt` mode solo)

| `--criteria-seen` | 이 기능의 기준 버전 | 내는 것 |
|---|---|---|
| 없음 | 아무것 | 기준 전체 |
| v1 | v1 | 한 줄: 세션 지시의 기준(v1)과 같다 |
| v1 | v2(보안 기능 · 다른 워크스페이스) | 기준 전체 + "이 기능은 기준이 다르다" |

세션 지시(`prompt solo`)의 기준은 보안 기준을 뺀 범위다. 보안 표시가 붙은 기능은 버전이 달라 자기 기준을 받는다.

## 처리 흐름

```
사전 점검 → (검토 전이 남았으면 묶음 검증)
→ [사용량 tick → feature next(없으면 all-done) → 단독 구현자(기능 N개: tick → next → start → 구현 → record) → 뒤 원장] 되풀이
→ 묶음 검증(검토 전 전부) → 끝 점검(audit) → 보고서
```
- 동시 수정: 단독은 순차로만 돈다(`loop.parallel` 은 쓰지 않는다). 기록 · 범위는 경량과 같은 명령이 원장 잠금 아래에서 한다.

## 오류 처리

| 상황 | 어떻게 알아채나 | 다음 |
|---|---|---|
| 구현자가 응답 없이 죽음 | `agent()` 가 null, 원장 변화 없음 | `no-response` · stuck. 진행 중 기능은 `loop run` 끝에 보관된다 |
| 원장을 못 읽음 | 뒤 원장 응답 없음 | 결과 없이 다음 바퀴의 `feature next` 가 판단 |
| 같은 기능의 게이트가 계속 실패 | 원장의 시도 한도 | 하네스가 막힘으로 바꾼다. 구현자는 다음 기능으로 |
| 멈춤 요청 | 구현자의 `loop tick` → `stopRequested` | 구현자가 끝내고 `stopped: true` → 루프가 `stopped` 로 끝난다 |

## 화면·상태

없음 — 명령줄 · 보고서만 바뀐다. 보고서의 루프 종료 줄에 "(단독)"이 붙는다.

## 설계 결정

| ID | 선택 | 이유 | 버린 선택지 |
|---|---|---|---|
| D1 | 구현자 하나가 기능 N개(기본 5)를 맡는다 | 비용의 50%가 기능마다 새 구현자였다. 묶음 사이에서는 루프의 사용량 예측(기능 하나가 쓴 몫)이 그대로 돈다 | 남은 기능 전부를 하나에게: 사용량 예측이 묶음 하나로 커지고 맥락이 길어진다 · 기능마다 하나(경량): 지금 비용 |
| D2 | 기록은 구현자가 돌린다 | 기록이 게이트를 결정론으로 돌린다 — 구현자가 결과를 꾸밀 수 없다. 실행기 한 번을 아낀다 | 실행기가 기록: 묶음 안 기능마다 루프로 돌아와야 해 구현자를 다시 띄워야 한다 |
| D3 | 기능별 결과는 앞뒤 원장으로 | 구현자의 보고는 틀릴 수 있다. 원장은 하네스가 쓴다 | 구현자가 돌려준 목록 |
| D4 | 기본은 표준 그대로 | 현장 프로젝트는 기능마다 검증이 잡은 것이 기록돼 있다(field-reports). 실험은 작은 웹 과제 9개뿐이다 | 기본을 단독으로: 근거가 작은 과제뿐이다 |
| D5 | 규칙 · 기준은 세션 지시에 한 번 | 기능마다 되풀이하면 맥락이 기능 수만큼 커지고 매 턴 다시 읽는다 | 기능마다 전체 지시: 경량과 같은 길이 |
| D6 | 끝 검증 · 끝 점검은 경량과 같은 함수 | 같은 "검토 전" 기록이다. 두 길을 따로 두면 어긋난다 | 단독 전용 검증 |
| D7 | 기록 안 된 기능이 있으면 다른 기능의 `start` 를 거부(0.3.34) | jotai 실행에서 구현자가 명령을 `;` 로 이어 쳐 기록 실패 뒤 다음 기능을 시작했다(research 21). 지시를 구조로 지킨다. 진행 중 기능이 고르는 순서 맨 앞이고 되풀이 실패는 막힘이 되어 막다른 길이 없다 | 진전 없음 허용 횟수 늘리기(원인을 두고 비용만 는다), 지시문만 강하게(이미 적혀 있었는데 어겼다) |

## 검증 계획

| 요구 | 확인 |
|---|---|
| R1 · R5 | 워크플로우 시뮬레이션 `tests/workflow-sim-solo.mjs`: 기능 3개 · soloBatch 2 → 구현자 2번, 진전 없음 → stuck |
| R2 | `tests/run.sh`: 단독 모드에서 게이트 실패면 기록되지 않는다 · 통과면 검토 전 |
| R3 | 시뮬레이션: 루프 끝 묶음 검증이 한 번 돈다 |
| R4 | 시뮬레이션: 구현자가 `stopped` 면 `stopReason: stopped` |
| R6 | `tests/run.sh`: `--criteria-seen` 이 같으면 기준 본문이 없다. 실험: 단독 조건(`harness-solo`)으로 비용 · 점수 |

## 구현 순서

1. 기록 · 사전 점검 · 설정(`deferred_review_mode`, `check_mode_config`, `_defaults.json`)
2. 지시(`prompt solo`, `feature start --mode solo --criteria-seen`)
3. 흐름(`runSolo`), 시뮬레이션 시험
4. 문서(가이드 · 워크플로우 · 흐름 그림) · 실험 조건(`bench/run-one.sh` 의 `harness-solo`)

## 하지 않는 것

- 병렬 단독 — 같은 트리에서 구현자 둘이 기능을 나눠 가지면 범위 · 기록이 겹친다. 근거가 생기면 따로 본다.
- 기능 크기를 재서 모드를 자동으로 고르기 — "작은 일"을 재는 기준이 아직 없다.

## 확인 결과 (구현 뒤)

| 요구 | 시험 · 측정 | 결과 |
|---|---|---|
| R1 | `workflow-sim-solo.mjs` 실행 1 | 기능 3개에 구현자 2 · 묶음 검증자 1 |
| R2 | `test_solo_mode_preflight_and_record` | 게이트 실패는 기록 안 됨, 통과는 검토 전 |
| R3 | 시뮬레이션 실행 1 | 루프 끝 묶음 검증 1번, 승인 3 |
| R4 | 시뮬레이션 실행 2 | 구현자가 `stopped` → `stopReason: stopped`, 묶음 검증은 미룸 |
| R5 | 시뮬레이션 실행 3 | 진전 없는 묶음 → `stuck`(no-progress), 구현자 1번 |
| R6 | `test_solo_feature_prompt_repeats_criteria_only_when_version_differs` · 토큰 실측 | 아래 |
| 목록 | `test_options_light_and_solo_share_loop_mode` | 선택 기능 · 상태 줄에 "단독 모드" ([T26](../troubleshooting/T26-options-off-clears-shared-loop-mode.md)) |

**변이 확인.** 진전 없음 처리(`runSolo` 의 no-progress)를 빼면 시뮬레이션 실행 3 이 `max-iterations` 로 끝나 시험이 떨어졌다. 되돌린 뒤 통과.

**토큰 실측.** `claude -p --model claude-opus-5-5 --tools "" --output-format json` 에 "다음 글을 읽고 ok 라고만 답해" 와 지시 글을 주고, input 토큰(캐시 포함)에서 빈 글의 값(17,487)을 뺐다. 예제 저장소(generic 프리셋, 기능 1개)에서 잰 값이다.

| 지시 | 바이트 | 토큰 |
|---|---|---|
| 경량 구현 지시(기능마다) | 12,188 | 5,557 |
| 단독 세션 지시(묶음마다) | 13,014 | 5,929 |
| 단독 기능 지시(기준 버전이 같을 때) | 304 | 144 |

기능 21개(Web-Bench 한 프로젝트 쯤)면 경량은 지시 글만 약 117K(5,557 × 21), 단독(묶음 5)은 약 33K(5,929 × 5 + 144 × 21)다. 구현자가 읽는 코드 · 도구 출력은 재지 않았다 — 그 몫이 실제로 얼마나 주는지는 벤치마크(단독 조건)로 본다. 품질(점수)도 아직 확인하지 못했다.

**전체 시험.** `bash tests/run.sh` 377 통과 · 0 실패(목록 수정 전), 시뮬레이션 5개 모두 통과. 목록 수정 뒤 관련 시험(`no_workspaces|solo|decisions|assume|loop_mode|light_mode|options`) 22 통과.
