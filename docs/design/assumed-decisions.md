# 기능 상세 설계: assumed-decisions

설명: 구현자가 스스로 정할 수 없는 설계 결정을 만나면 사람 대신 정하고(가정) 계속한다. 그 가정은 원장에 남고, 보고서 · 상태 줄 · 루프 결과로 사람에게 알린다. 사람은 나중에 받아들이거나 바꾼다.
근거: [troubleshooting/T25](../troubleshooting/T25-all-done-with-decision-left.md) · [research/harness-comparison/06-results.md](../research/harness-comparison/06-results.md) r048

## 목표

- 무인 실행이 판단 요청 하나로 기능을 끝까지 남기지 않게 한다.
- 근거: 비교 실험 r048(form, 표준)에서 구현자가 "레이아웃을 어떻게 할까"를 물었다. 아무도 답하지 않아 그 기능이 실행 끝까지 판단 대기로 남았다(T25). 0.3.25 는 끝난 이유를 `needs-human` 으로 바로 보일 뿐이다.
- 사람이 결정권을 잃지 않게 한다. 가정은 사람이 볼 때까지 "확인할 것"으로 남고, 바꾸면 그 기능이 다시 열린다.

## 요구와 인수 기준

| 요구 ID | 내용 | 인수 기준 |
|---|---|---|
| R1 | 사용자: "사람 대신 정하고 이후 알려줘" | 구현 지시가 "정하고 남긴다"를 기본으로 한다. 구현자는 `feature assume` 로 남기고 계속한다 |
| R2 | 알려 준다 | 가정이 보고서 "대신 정한 것 — 참고" 절 · 상태 줄(`대신 정함 N`) · 루프 결과(`assumed`)에 나온다. "사람이 할 일" 에는 넣지 않고 주의(attention) 신호도 켜지 않는다(0.3.28) |
| R3 | 사람이 바꿀 수 있다 | `feature decide ID --accept` 는 가정을 결정으로 옮긴다. `--answer` 는 결정으로 남기고, 통과한 기능이면 다시 연다 |
| R4 | 되돌릴 수 없는 일은 정하지 않는다 | 데이터 삭제 · 비용 · 비밀값 · 계정 · 외부 공개 · 둘 다 만족할 수 없는 요구는 여전히 판단 요청이다 |
| R5 | 예전 동작을 고를 수 있다 | `loop.decisions: ask` 면 지금까지의 판단 요청 규칙이 실린다 |
| R6 | 검증자가 가정을 본다 | 검증 지시에 "구현자가 사람 대신 정한 것" 절이 실린다. 요구와 어긋나면 REQ |
| R7 | 찾으면 알 수 있는 것은 정하지 않는다(0.3.28) | 구현 지시에 "먼저 찾는다" 절이 판단 절보다 앞에 실린다(두 모드). 검증 지시의 가정 절이 "찾을 수 있던 것과 이유 없이 다르면 REQ" 를 적는다 |

## 현재 코드

- 구현 지시의 "판단 요청" 절(`lib/prompts.sh:implement_rules`): 정할 수 없으면 아무 파일도 바꾸지 않고 `needsDecision` 과 질문을 돌려준다.
- 루프가 `feature ask` 로 판단 대기를 남기고 변경을 보관한다(`commands/feature/human.sh:cmd_ask`).
- 사람은 `feature decide ID --answer` 로 답한다. 판단 대기 기능에만 된다.

## 구성 요소

| 무엇 | 어디 | 할 일 |
|---|---|---|
| 가정 남기기 | `commands/feature/human.sh:cmd_assume` | 원장 `assumptions[]` 에 더하고 trace `assume` |
| 받아들이기 · 바꾸기 | `commands/feature/human.sh:cmd_decide` | `--accept` · 가정이 있는 기능의 `--answer` |
| 구현 지시 | `lib/prompts.sh:implement_rules` · `feature_brief_block` | 판단 절(assume · ask) · 앞 시도의 가정 |
| 검증 지시 | `commands/review.sh:print_assumptions` | 가정 절 |
| 알림 | `lib/report.sh:build_report` · `commands/feature/query.sh:status_line_json` · `workflows/feature-loop.js` | 사람이 할 일 · 상태 줄 · `assumed` |
| 설정 | `presets/_defaults.json` · `commands/feature/prepare.sh` | `loop.decisions` 와 그 점검 |

## 인터페이스

### 설정

| 키 | 값 | 기본 | 뜻 |
|---|---|---|---|
| `loop.decisions` | `assume` · `ask` | `assume` | 정할 수 없는 설계 결정을 만났을 때 |

### 명령줄

```bash
harness feature assume ID --question 질문 --choice 고른것 [--why 이유] [--json]
harness feature decide ID --accept                # 가정을 모두 결정으로 옮긴다
harness feature decide ID --answer 답             # 판단 대기면 지금처럼. 가정이 있으면 결정으로 남기고, 통과한 기능은 다시 연다
```

| 명령 | 상태 조건 | 오류 |
|---|---|---|
| `assume` | `pending` · `verified` · `reviewed` (구현 중) | 다른 상태 · 빈 질문 · 빈 선택 → 종료 2 |
| `decide --accept` | 가정이 하나 이상 | 없으면 종료 2 |
| `decide --answer` | `needs-decision`, 또는 가정이 있는 기능 | 둘 다 아니면 종료 2 |

## 데이터

원장 기능에 칸 하나:

| 칸 | 타입 | 뜻 |
|---|---|---|
| `assumptions[]` | `{question, choice, why, at, head}` | 사람이 아직 보지 않은 가정. 받아들이거나 바꾸면 비운다 |

- `decisions[]` 는 그대로다. 받아들인 가정은 `{question, answer: choice, reason: "구현자가 정한 것을 사람이 확인"}` 으로 옮긴다.
- trace: `assume {feature, question, choice}` · `decide {feature, accepted: N}` · 다시 열면 `reopen`.

## 연산 명세

### 구현 지시의 판단 절

- 먼저 찾기(두 모드 같다, 판단 절보다 앞): 저장소에 있는 같은 것의 표현(좌표 순서 · 0/1 기준 · 단위 · 이름 · 문구 · 요소 순서), 다른 기능의 설명(뒤 기능 포함, `feature list --json --fields id,description`), 설계 문서. 찾은 대로 따르면 남기지 않는다. 찾은 것과 다르게 가야 하면 판단이다 — 판단 절을 따르고 이유를 적는다.
- `assume`(기본): 요구 문장을 모두 만족하는 선택지 가운데 되돌리기 쉽고 범위가 가장 작은 것을 고른다. 고르자마자 `feature assume` 로 남기고 계속한다.
- 다음은 정하지 않는다(판단 요청): 데이터 삭제 · 되돌릴 수 없는 변경 · 비용 · 비밀값 · 계정 · 외부 공개 · 둘 다 만족할 수 없는 요구.
- `ask`: 지금까지의 문장 그대로.

### `decide` 케이스

| 상태 | 가정 | 명령 | 결과 |
|---|---|---|---|
| needs-decision | – | `--answer A` | 지금처럼 pending + 결정 |
| passing | 2개 | `--accept` | 가정 → 결정 2개, 상태 그대로 |
| passing | 1개 | `--answer A` | 결정 1개(질문은 가정의 질문), 가정 비움, pending · 시도 0 · 사유 "사람이 구현자가 정한 것을 바꿨다" |
| pending | 1개 | `--answer A` | 결정 1개, 가정 비움, 상태 그대로 |
| passing | 없음 | `--answer A` | 오류(종료 2) |

## 처리 흐름

```
구현자: 정할 수 없는 결정 → (되돌릴 수 없으면 판단 요청) → 고른다 → feature assume → 계속 구현 → 게이트 · 검증(가정 절을 본다) → 기록
루프 끝: 결과 assumed · 보고서 "사람이 할 일" · 상태 줄
사람: decide --accept(그대로) 또는 decide --answer(바꿈 → 다시 열림 → 다음 루프가 결정대로 고친다)
```

## 오류 처리

| 상황 | 어떻게 알아채나 | 다음 |
|---|---|---|
| 구현자가 assume 을 잊음 | 검증자가 요구와 다른 선택을 본다 | REQ 반려 — 다음 시도가 사유를 들고 고친다 |
| 같은 질문을 두 번 남김 | 같은 질문 문자열 | 마지막 것으로 바꾼다(가정 목록에 같은 질문은 하나) |
| 사람이 바꿨는데 기능이 다른 기능의 기반 | `reopen` 과 같은 안내 | 기대는 통과 기능을 알린다 |

## 화면·상태

- 상태 줄: `🧭 하네스 통과 5/7 · 대신 정함 2` — 세기만 한다. 사람 손이 필요한 신호(attention)는 켜지 않는다(0.3.28 전에는 "확인할 결정 N" 으로 켰다).
- 보고서 "대신 정한 것 — 참고"("사람이 할 일" 다음, 가정이 없으면 절이 없다): 안내 한 줄, `- 기능: 질문 → 고른 것 (이유) · 기록됨` 을 새것부터 열 줄, 넘치면 `- 외 N건 — 전체: harness feature list --json --fields id,assumptions`.

## 설계 결정

| ID | 선택 | 이유 | 버린 선택지 |
|---|---|---|---|
| D1 | 기본을 assume 로 | 사용자 결정("사람 대신 정하고 이후 알려줘"). 무인 루프에서는 질문에 답할 사람이 없다(r048) | 무인일 때만 assume: 루프는 늘 사람 없이 돈다 — 대화 세션도 루프는 워크플로우라 답을 기다리지 않는다 |
| D2 | 되돌릴 수 없는 일은 여전히 묻는다 | 잘못 고르면 되돌릴 수 없다. 설계 결정은 코드로 되돌릴 수 있다 | 모두 정하기: 데이터 · 돈 · 비밀값은 사람의 일이다 |
| D3 | 가정은 기능에 남기고 상태를 바꾸지 않는다 | 기능은 끝까지 간다(게이트 · 검증 · 기록). 사람 확인은 기록과 따로 한다 | 새 상태(assumed): 상태 기계 · 루프 끝 판정이 모두 바뀐다 |
| D4 | 바꾸면 다시 연다 | 코드가 가정대로 기록돼 있다 — 결정대로 고치는 시도가 필요하다. `reopen` 과 같은 길 | 사람이 직접 고치게: 원장과 코드가 어긋난다 |
| D7 | 가정은 할 일이 아니라 참고로 알린다(0.3.28) | 한 실행에 가정이 40 건까지 쌓여(후속 실험 f04) "사람이 할 일" 의 진짜 할 일(판단 · 승인 · 막힘)이 묻혔다. SRE 는 "무시해도 되는 경보" 를 사람에게 보내지 말라 하고, 승인 요청의 93% 는 그냥 받아들여진다(Anthropic auto mode). 되돌릴 수 없는 일은 애초에 가정하지 않으니(D2) 남는 가정은 모두 되돌릴 수 있다([research/autonomous-decisions.md](../research/autonomous-decisions.md) 3절) | 겉 동작 표시(`--visible`)를 달아 먼저 보이기: 구현자 판단이 하나 더 늘고 사람 검토를 부른다. 다 숨기기: 무엇을 대신 정했는지 모른다(Willison "shifts the burden") — 참고 절과 열 줄 제한으로 둘 사이를 고른다 |
| D6 | 정하기 전에 먼저 찾게 한다(0.3.28) | 후속 실험에서 잃은 겉 동작 대부분이 저장소 · 뒤 기능 설명에 있던 것이었다(좌표 순서 f05 · f08 · r038, 다시 보기 처음 표시). Codex 계획 모드 "Discoverable facts … explore first", HiL-Bench 탐색 61% 대 명세만 11%([research/autonomous-decisions.md](../research/autonomous-decisions.md)) | 저장소 표현만 따르라는 한 줄: 뒤 기능 설명의 힌트를 못 덮는다. 기본값을 "흔한 관례" 로: 견준 연구가 없다 |
| D5 | 검증자에게 가정을 보인다 | 구현자 혼자 고른 것을 다른 눈이 본다 | 숨기기: 요구와 어긋난 선택이 그대로 기록된다 |

## 검증 계획

| 요구 | 확인 |
|---|---|
| R1 | `tests/run.sh`: assume 이 원장 · trace 에 남고 상태는 그대로 · 구현 지시에 assume 절 |
| R2 | `tests/run.sh`: 보고서 · 상태 줄에 나온다. 워크플로우 시뮬레이션: 결과 `assumed` |
| R3 | `tests/run.sh`: decide 케이스 표 다섯 줄 |
| R4 · R5 | `tests/run.sh`: 지시에 "정하지 않는다" 목록 · `ask` 면 예전 문장 |
| R6 | `tests/run.sh`: 검증 지시에 가정 절 |
| R7 | `tests/run.sh`: 두 모드의 지시에 "먼저 찾는다" 절이 판단 절보다 앞 · 검증 지시에 "찾으면 알 수 있는 것" 줄. 효과는 끝난 실행의 중간 상태에서 옛 · 새 규칙으로 다시 돌려 본다(`bench/probe.sh`) |

## 구현 순서

1. 원장 명령(assume · decide), 설정 점검
2. 구현 · 검증 지시
3. 알림(보고서 · 상태 줄 · 루프 결과)
4. 문서(가이드 · 워크플로우 · 스킬)

## 하지 않는 것

- 가정마다 따로 받아들이기 — 한 기능의 가정은 보통 하나다. 여럿이면 `--answer` 한 줄에 함께 적는다.
- 사람에게 바로 알리기(메일 · 푸시) — 하네스는 외부로 보내지 않는다. 상태 줄과 보고서로 알린다.

## 확인 결과 (구현 뒤)

| 요구 | 시험 | 결과 |
|---|---|---|
| R1 | `test_assume_records_and_decide_accepts_or_replaces` | 원장 · trace 에 남고 상태는 pending 그대로, 같은 질문은 마지막 것 |
| R2 | 같은 시험 · `workflow-sim-solo.mjs` 실행 1 | 상태 줄 "대신 정함 1" · attention false, 보고서 "대신 정한 것 — 참고" 에 `- b: …`("사람이 할 일" 에는 없음), 결과 `assumed: [b]`. 열 줄 제한은 예제 저장소에서 가정 12 개로 손으로 돌려 "외 2건" 을 봤다 |
| R3 | `test_assume_records_and_decide_accepts_or_replaces` | accept → 결정으로, 다시 accept 는 종료 2, 통과 기능 answer → pending · 시도 0 |
| R4 · R5 | `test_decisions_assume_is_default_and_ask_restores_old_rule` | 기본은 assume 절 · "정하지 않고 묻는다" 목록, `ask` 면 예전 판단 요청 절 |
| R6 | `test_assume_records_and_decide_accepts_or_replaces` | 검증 지시에 "구현자가 사람 대신 정한 것" 절, 구현 지시에 앞 가정 블록 |
| R7 | `test_decisions_assume_is_default_and_ask_restores_old_rule` · `test_assume_records_and_decide_accepts_or_replaces` | assume · ask 모두 "먼저 찾는다" 절이 판단 절보다 앞, 검증 지시에 "찾으면 알 수 있는 것 … 이유가 없으면" 줄 |

**토큰 실측.** 같은 방법(`claude -p` input 토큰 − 빈 글 17,487)으로 표준 구현 지시를 쟀다. `ask`(예전 판단 요청 절) 4,946 → `assume` 5,228, 시도마다 +282 토큰(바이트 10,845 → 11,469). 판단 절은 가정이 없어도 늘 실린다 — 무인 루프에서 기능 하나가 질문으로 끝까지 남는 비용(T25)과 견주어 받아들였다. 가정 블록 · 검증 절은 가정이 있는 기능에만 실린다.

**토큰 실측(0.3.28 먼저 찾기).** 같은 방법에 MCP 서버를 끄고(`--strict-mcp-config --mcp-config '{"mcpServers":{}}'`) 두 번 쟀다. 표준 구현 지시 5,259 → 5,559, 단독 세션 지시 5,929 → 6,229 — 시도마다 +300 토큰, 두 번 같은 값. MCP 를 켜 두면 서버가 늦게 붙는 정도에 따라 빈 기준이 4,000 토큰씩 흔들렸다([T27](../troubleshooting/T27-token-measure-mcp-drift.md)). 검증 지시는 가정이 있는 기능에만 한 줄(약 40 토큰) 는다.

**실제 예시.** 예제 저장소에서 assume → 기록 → 상태 줄 → 검증 지시 → 보고서 → decide --answer(다시 열림) → 다음 기능 지시를 돌린 출력은 [워크플로우 문서](../workflows/assumed-decisions.md)의 "실제 예시" 에 있다.

**확인하지 못한 것.** 실제 모델이 되돌리기 쉬운 쪽을 고르는지, 되돌릴 수 없는 결정을 여전히 묻는지는 벤치마크 · 현장 운행에서 본다.
