# 사람 대신 정하기 — 정하고 남긴 뒤 알린다

[목차](README.md) · 설계: [사람 대신 정하기](../design/assumed-decisions.md) · 함께 도는 흐름: [루프 한 바퀴](loop.md) · [단독 모드](solo-mode.md) · [독립 검증](review.md)

## 한 줄 요약

구현자는 먼저 찾는다 — 저장소에 있는 같은 것의 표현 · 다른 기능의 설명으로 알 수 있으면 따르고 남기지 않는다. 그래도 정할 수 없는 설계 결정을 만나면(`loop.decisions: assume`, 기본) 되돌리기 쉬운 쪽을 고르고 `feature assume` 로 남긴 채 구현을 이어 가고, 검증자가 그 선택을 본 뒤, 루프 결과 · 보고서 · 상태 줄이 사람에게 "대신 정한 것" 을 참고로 알린다(할 일이 아니다).

## 그림

![사람 대신 정하기 — 정하고 남긴 뒤 알린다 — 개요: 누가 무엇을 하고 어디로 넘기는가](img/assumed-decisions.svg)

![사람 대신 정하기 — 정하고 남긴 뒤 알린다 — 자세히: 단계마다 하는 일 · 왜 · 코드](img/assumed-decisions.detail.svg)

그림은 `flows/assumed-decisions.json` 에서 그린다(`harness flow render assumed-decisions`).

## 단계

1. **하네스 → 판단 절 싣기** → 구현 지시에 "먼저 찾는다" 절과 `loop.decisions` 에 맞는 판단 절. assume 이면 "고르고 남긴다", ask 면 "묻는다". `lib/prompts.sh:decision_rules`
2. **구현자 → 찾고, 못 찾으면 고르고 남기기** → 저장소 · 다른 기능 설명 · 설계 문서에서 찾으면 따르고 남기지 않는다. 못 찾으면 요구를 모두 만족하는 것 가운데 되돌리기 쉽고 가장 작은 쪽을 고르고 `feature assume ID --question … --choice … --why …`. 구현은 이어 간다. `commands/feature/human.sh:cmd_assume`
3. **하네스 → 원장 · trace 에 남김** → 기능의 `assumptions[]` 에 한 줄, trace 에 `assume`. 같은 질문은 마지막 것으로 바꾼다. `commands/feature/human.sh:cmd_assume`
4. **검증자 → 본다** → 검증 지시의 "구현자가 사람 대신 정한 것" 절로 판정. 다음 시도의 구현 지시에도 실린다. `commands/review.sh:print_assumptions` · `lib/prompts.sh:feature_brief_block`
5. **하네스 → 참고로 알리기** → 루프 결과 `assumed` · 끝 로그, 보고서 "대신 정한 것 — 참고" 절, 상태 줄 "대신 정함 N"(주의 신호는 켜지 않는다). `workflows/feature-loop.js` · `lib/report.sh:build_report` · `commands/feature/query.sh:status_line_json`
6. **사람 → 바꾸고 싶은 것만** → `feature decide ID --answer 답`. 그대로 두면 아무것도 하지 않아도 된다. 목록에서 지우려면 `--accept`.
7. **하네스 → 결정으로 옮기기 · 다시 열기** → accept 는 결정으로 옮기고 상태 그대로. answer 는 결정으로 남기고, 통과한 기능이면 다시 연다. `commands/feature/human.sh:cmd_decide` · `decide_assumptions`

## 코드 단위 — 무엇을 왜

### `lib/prompts.sh:decision_rules`

- 받는 것: 기능 id, 구현 모드(standard · light · solo …).
- 하는 일: 먼저 "먼저 찾는다 — 찾으면 알 수 있는 것은 판단이 아니다" 절을 낸다(두 모드 같다). 저장소에 있는 같은 것의 표현(좌표 순서 · 0/1 기준 · 단위 · 이름 · 문구 · 요소 순서), 다른 기능의 설명(뒤 기능 포함 — `feature list --json --fields id,description`), 설계 문서를 찾고, 찾은 대로 따르면 남기지 않는다. 찾은 것과 다르게 가야 하면 판단이다. "사소한 세부는 묻지도 남기지도 않는다" 줄도 이 절에 있다. 그다음 `loop.decisions` 가 `ask` 면 예전 "판단 요청" 절을, 아니면(기본 assume) "판단 — 사람 대신 정하고 남긴다" 절을 낸다. 끝에 "두 곳이 다르면 둘 다 만족" 줄. 묻는 법은 모드마다 다르다 — 단독은 `feature ask ID --question …` 을 직접 부르고 다음 기능으로, 나머지는 `needsDecision: true` 를 돌려준다.
- 왜: 비교 실험 r048 에서 구현자가 레이아웃을 물었고, 무인 루프라 아무도 답하지 않아 그 기능이 끝까지 남았다([T25](../troubleshooting/T25-all-done-with-decision-left.md)). 사용자 결정: "사람 대신 정하고 이후 알려줘"(설계 D1). 되돌릴 수 없는 일(데이터 삭제 · 비용 · 비밀값 · 계정 · 외부 공개)과 둘 다 만족할 수 없는 요구는 그래도 묻는다 — 잘못 고르면 코드로 되돌릴 수 없다(D2).
- 왜 먼저 찾나: 후속 벤치마크에서 잃은 겉 동작 대부분이 찾으면 알 수 있던 것이었다. 위치 클래스가 `chess-pos-<행>-<열>` 인데 이력 표시는 (열,행)으로 정했다(f05 · f08, 이 규칙 전 판 r038 도). Codex 계획 모드는 "Discoverable facts … explore first" 와 취향을 나누고, HiL-Bench 는 환경을 탐색할 때 막힘을 61%, 명세만 볼 때 11% 찾았다([research/autonomous-decisions.md](../research/autonomous-decisions.md) 1절). 뒤 기능 설명을 가리키는 까닭 — 표준 모드의 구현자는 자기 기능 설명 한 덩이만 받는다. 다시 보기 처음 표시의 힌트는 뒤 기능(18)에 있었다.
- 측정: 판단 절을 모드 규칙 뒤로 옮기며 assume 절로 바꾸자 표준 구현 지시가 시도마다 +282 토큰(4,946 → 5,228, `claude -p` input 토큰에서 빈 입력 기준을 뺀 값). "먼저 찾는다" 절은 +300 토큰(5,259 → 5,559, 단독 세션 지시도 5,929 → 6,229). 이번에는 MCP 서버를 끄고 쟀다 — 켜 두면 기준이 4,000 토큰씩 흔들렸다([T27](../troubleshooting/T27-token-measure-mcp-drift.md)).
- 버린 방법(먼저 찾기): 저장소 표현만 따르라는 한 줄 — 다시 보기처럼 뒤 기능 설명에 힌트가 있는 경우를 못 덮는다. 기본값을 "흔한 관례" 로 — 견준 연구가 없고 form 14 는 요구 밖 동작을 더해 떨어졌다.
- 시험: `test_decisions_assume_is_default_and_ask_restores_old_rule`.
- 버린 방법: 무인 루프에서만 assume — 루프는 대화 세션에서도 워크플로우라 답을 기다리지 않는다. 늘 사람 없이 도는 셈이다.

### `commands/feature/human.sh:cmd_assume`

- 받는 것: 기능 id, `--question`(필수) · `--choice`(필수) · `--why`.
- 하는 일: 상태가 pending · verified · reviewed 일 때만 받는다. `assumptions[]` 에 `{question, choice, why, at, head}` 를 더한다. 같은 질문이 있으면 바꾼다. trace 에 `assume` 을 남긴다. 상태는 바꾸지 않는다.
- 왜: 새 상태(assumed)를 두면 상태 기계와 루프 끝 판정이 모두 바뀐다(D3). 기능은 게이트 · 검증 · 기록을 그대로 가고, 사람 확인은 기록과 따로 한다. 같은 질문을 바꾸는 까닭 — 다시 구현하며 생각을 바꾸면 사람이 이미 버린 선택을 확인하게 된다.
- 시험: `test_assume_records_and_decide_accepts_or_replaces`(같은 질문은 마지막 것 · 고른 것이 없으면 종료 2).

### `commands/review.sh:print_assumptions` · `lib/prompts.sh:feature_brief_block`

- 받는 것: 기능 id.
- 하는 일: 검증 컨텍스트(기능마다 · 묶음 모두)에 "## 구현자가 사람 대신 정한 것 — 사람이 아직 보지 않았다" 절을 싣는다. 요구와 어긋나거나 되돌릴 수 없는 일을 정했으면, 또 찾으면 알 수 있는 것(저장소의 같은 표현 · 다른 기능 설명)과 이유 없이 다르게 정했으면 REQ 위반이라고 적는다. 구현 지시에는 "[앞 시도에서 사람 대신 정한 것 …]" 블록을 싣는다.
- 왜: 구현자 혼자 고른 것을 다른 눈이 본다(D5). 다음 시도가 앞 가정을 모르면 다른 쪽을 골라 앞뒤가 어긋난다. 그래서 "바꿀 까닭이 없으면 그대로 따른다 — 바꾸면 다시 남긴다" 로 적는다.

### `lib/report.sh:build_report` · `commands/feature/query.sh:status_line_json` · `workflows/feature-loop.js`

- 하는 일: 보고서 "사람이 할 일" 다음에 "대신 정한 것 — 참고" 절. 안내 한 줄 뒤 `- ID: 질문 → 고른 것 (이유: …) · 기록됨` 을 새것(`at`)부터 열 줄, 넘치면 "외 N건" 과 전체를 보는 명령. 가정이 없으면 절을 싣지 않는다. 상태 줄은 가정 수를 `assumed` 로 세어 "대신 정함 N" 을 붙이되 주의(attention) 신호는 켜지 않는다. 루프 결과 JSON 에 `assumed: [id…]`, 끝 로그 한 줄(참고).
- 왜: 사람이 루프를 띄워 두고 나중에 보는 곳이 셋이다 — 실행 결과 · 보고서 · 입력창 위 상태 줄. 하네스는 메일 · 푸시처럼 바깥으로 보내지 않는다(설계 "하지 않는 것").
- 왜 할 일이 아니라 참고인가(0.3.28, 설계 D7): 0.3.27 은 가정마다 "확인:" 줄을 할 일에 넣었다. 후속 실험 f04 는 한 실행에 40 건이 쌓여 판단 · 승인 · 막힘이 묻혔다. 되돌릴 수 없는 일은 애초에 묻게 했으니 남는 가정은 모두 되돌릴 수 있다. SRE 의 "무시해도 되는 경보" 이고, 승인 요청의 93% 는 그냥 받아들여진다(Anthropic auto mode). 숨기지는 않는다 — 새것부터 열 줄과 개수, 전체를 보는 명령([research/autonomous-decisions.md](../research/autonomous-decisions.md) 3절).
- 버린 방법: 겉 동작 표시(`--visible`)로 위에 올리기 — 구현자 판단이 하나 더 늘고 사람 검토를 부른다(사용자 지적 "점점 사람 손을 타게 만든다"). 다 숨기기 — 무엇을 대신 정했는지 모른다.
- 시험: `tests/workflow-sim-solo.mjs` 실행 1(결과 `assumed` · 참고 절 `- b: …` · 할 일에는 없음 · 상태 줄 "대신 정함 1"), `test_assume_records_and_decide_accepts_or_replaces`(attention false).

### `commands/feature/human.sh:cmd_decide` · `decide_assumptions`

- 받는 것: 기능 id, `--accept` 또는 `--answer 답`.
- 하는 일: `--accept` 거나 상태가 판단 대기가 아니면 `decide_assumptions` 로 간다. accept 는 가정을 `decisions[]` 로 옮긴다(이유 "구현자가 정한 것을 사람이 확인 — 원래 이유"). answer 는 "질문 (구현자가 고른 것: …)" → 답 을 결정으로 남기고 가정을 지운다. 통과한 기능이면 다시 연다: history 에 통과 기록, pending · 시도 0, 사유 "사람이 구현자가 정한 것을 바꿨다 — 지금 코드 위에서 결정대로 고친다".
- 왜: 통과한 기능은 코드가 가정대로 기록돼 있다. 결정대로 고치는 시도가 필요하다 — `feature reopen` 과 같은 길(D4). 다음 시도의 지시에는 "[사람이 내린 결정 — 그대로 따른다]" 줄로 실린다. 시도가 0 이라 사유(lastFailure) 줄은 실리지 않는다 — `reopen` 과 같은 동작이다.
- 시험: `test_assume_records_and_decide_accepts_or_replaces`(accept 뒤 다시 accept 는 종료 2, 통과 기능을 answer 로 바꾸면 pending · 시도 0).
- 버린 방법: 사람이 코드를 직접 고치게 — 원장과 코드가 어긋난다.

## 갈림길

| 상황 | 어떻게 알아채나 | 다음 |
|---|---|---|
| 저장소 · 다른 기능 설명에 답이 있다 | 구현자가 찾는다 | 따르고 남기지 않는다 |
| 찾은 것과 다르게 가야 한다 | 구현자 판단 | 판단 절로 — assume 이면 이유를 남긴다 |
| 되돌릴 수 없는 결정 | 판단 절의 목록에 든다 | 정하지 않고 묻는다(판단 대기) |
| 둘 다 만족할 수 없는 요구 | 구현자가 판단 | 묻는다 |
| `loop.decisions: ask` | 설정 | 예전처럼 늘 묻는다 |
| 고른 것 없이 assume | `--choice` 가 없다 | 종료 2, 남기지 않는다 |
| 통과 · 막힘 기능에 assume | 상태 확인 | 종료 2 |
| 요구와 어긋난 선택 · 찾을 수 있던 것과 이유 없이 다름 | 검증자의 REQ 반려 | 다시 열림, 다음 시도가 고친다 |
| 가정 없는 기능에 decide | `assumptions` 가 비었다 | 종료 2 |
| 통과 기능의 가정을 바꿈 | 상태가 passing | 다시 연다(pending · 시도 0) |

## 실제 예시

예제 저장소(기능 `mul` 설명에 "결과 표시 자릿수는 정하지 않았다")에서 구현자가 돌릴 명령을 손으로 그대로 돌렸다.

```
$ harness feature assume mul --question "결과 표시 자릿수" --choice "반올림하지 않고 그대로 돌려준다" --why "설명에 자릿수가 없다 — 가장 작은 변경이고 나중에 반올림을 더하기 쉽다"
📝 assume mul: 결과 표시 자릿수 → 반올림하지 않고 그대로 돌려준다 (참고로 남는다 — 사람이 바꾸려면 harness feature decide mul --answer …)

$ harness feature record mul --json
{"id":"mul","result":"pass","status":"verified", …}
{"id":"mul","result":"passing","status":"passing", …}

$ harness feature status --line
🧭 하네스 통과 2/2 · 대신 정함 1 · 켜짐: 단독 모드

$ harness prompt review mul
…
## 구현자가 사람 대신 정한 것 — 사람이 아직 보지 않았다
요구 문장을 모두 만족하는 선택인지, 되돌리기 쉬운 쪽인지 본다. 요구와 어긋나거나 되돌릴 수 없는 일(데이터 삭제 · 비용 · 비밀값 · 계정 · 외부 공개)을 정했으면 REQ 위반이다.
찾으면 알 수 있는 것(저장소에 있는 같은 것의 표현 · 다른 기능의 설명)과 다르게 정했는데 이유가 없으면 그것도 REQ 위반이다.
- 결과 표시 자릿수 → 반올림하지 않고 그대로 돌려준다 (이유: 설명에 자릿수가 없다 — 가장 작은 변경이고 나중에 반올림을 더하기 쉽다)
```

보고서(`.harness/runs/report.md`)의 끝(0.3.28):

```
## 사람이 할 일

없음.

## 대신 정한 것 — 참고

구현자가 찾아도 알 수 없어 사람 대신 정한 것이다. 할 일이 아니다 — 그대로 두면 그대로 간다. 바꾸고 싶은 것만 `harness feature decide ID --answer …`(기록된 기능은 다시 열려 다음 구현이 고친다).

- mul: 결과 표시 자릿수 → 반올림하지 않고 그대로 돌려준다 (이유: 설명에 자릿수가 없다 — 가장 작은 변경이고 나중에 반올림을 더하기 쉽다) · 기록됨
```

사람이 바꾸면 통과한 기능이 다시 열리고, 다음 지시에 결정이 실린다.

```
$ harness feature decide mul --answer "소수 둘째 자리에서 반올림한다"
🔁 decide mul → pending (통과 기록은 history 에 — 다음 구현이 지금 코드 위에서 결정대로 고친다)

$ harness feature start mul --mode solo --criteria-seen 9064c2f6026b
[기능 mul · 시도 1 · 단독 구현] …
…
[사람이 내린 결정 — 그대로 따른다]
- 결과 표시 자릿수 (구현자가 고른 것: 반올림하지 않고 그대로 돌려준다) → 소수 둘째 자리에서 반올림한다 (이유: 구현자가 정한 것을 사람이 바꿨다)
```

## 왜 이렇게 흐르나

- **정하기 전에 찾는다.** 찾으면 알 수 있는 것을 가정으로 정하면 사람이 확인할 거리만 늘고, 저장소 안에서 표현이 어긋난다. 후속 실험의 좌표 순서가 그랬다.
- **멈추지 않고 정한다.** 무인 루프에서 질문은 답이 올 때까지 그 기능을 세운다. r048 은 질문 하나로 기능이 끝까지 남았다(T25). 설계 결정은 대부분 코드로 되돌릴 수 있으니, 고르고 계속한 뒤 나중에 사람이 바꾸는 쪽이 싸다.
- **되돌릴 수 없는 것만 묻는다.** 데이터 삭제 · 비용 · 비밀값 · 계정 · 외부 공개는 잘못 고르면 코드로 되돌릴 수 없다.
- **상태를 바꾸지 않는다.** 가정은 기능에 붙은 메모다. 기록 · 루프 끝 판정은 예전 그대로고, 따로 센다("대신 정함").
- **할 일이 아니라 참고로 알린다.** 남는 가정은 모두 되돌릴 수 있다. 할 일에 쌓이면 진짜 할 일이 묻힌다.
- **검증자가 먼저 본다.** 사람이 보기 전에 다른 에이전트가 요구와 어긋났는지 거른다.
- **알림은 하네스 안에서.** 결과 · 보고서 · 상태 줄. 바깥으로 보내는 일은 사용자 환경마다 달라 하네스가 하지 않는다.

버림: 새 상태 `assumed` — 상태 기계 · 루프 끝 판정 · 대기 판정을 모두 고쳐야 하고, 기능이 기록되지 못한다.
버림: 모두 정하기 — 데이터 · 돈 · 비밀값은 사람의 일이다.
버림: 정하고 남기지 않기 — 사람이 무엇을 대신 정했는지 모른다.
