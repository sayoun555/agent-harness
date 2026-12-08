# 워크플로우 문서 — 기능을 만들며 그림까지

[목차](README.md) · 설계 · 이유: [flow-docs 설계](../design/flow-docs.md) · 정의 형식: `harness flow spec`

## 한 줄 요약

`flow-docs` 를 켜면, 상세 설계에 처리 흐름이 있는 기능의 구현자가 흐름 정의(JSON)와 문서를 쓰고, 하네스가 그 정의에서 그림 두 장(개요 · 자세히)을 그리며, 게이트가 모양을 · 검증자가 내용을 확인해 기능과 함께 기록한다.

## 그림

![워크플로우 문서 — 개요](img/flow-docs.svg)

![워크플로우 문서 — 자세히](img/flow-docs.detail.svg)

그림은 `flows/flow-docs.json` 에서 그린다(`harness flow render flow-docs`). 이 문서의 그림도 이 흐름으로 만들었다.

## 단계

1. **사람 → `harness options on flow-docs`** → `flowDocs.enabled = true`. `commands/options.sh` · `presets/_options.json`
2. **하네스 → 문서가 필요한 기능인가** → 켜짐 ∧ 설계 묶음의 기능 파일 ∧ 처리 흐름이 "없음…" 이 아님 → `FLOW_DOC_NEEDED=yes`. `lib/flowdocs.sh:feature_flow_doc_state`
3. **하네스 → 구현 지시문에 문서 절** → 경로 · 써야 할 것 · 명령. 형식은 `flow spec` 을 가리킨다. `lib/flowdocs.sh:flow_doc_rules`
4. **구현자 → 정의 · 문서 쓰기** → `flow new` 틀에 단계마다 하는 일 · 왜 · 코드 위치, 문서 일곱 절. `commands/flow.sh:cmd_new`
5. **하네스 → 그림 그리기** → 정의 검사 → `img/ID.svg` · `img/ID.detail.svg`. `lib/flowdocs.sh:flow_render` · `lib/flow_svg.jq`
6. **하네스 → 게이트의 문서 검사** → check 다음에 `flow check ID`. `commands/feature/gate.sh:run_gates` · `lib/flowdocs.sh:flow_problems`
7. **검증자 → 대조표 DOC** → 문서가 지금 코드와 맞는가. `lib/verdict.sh:review_checklist`
8. **저장소 → 기능과 함께 기록** → 문서 · 정의 · 그림이 그 기능의 커밋(또는 기준선)에. `commands/feature/record.sh:cmd_record`
9. **사람 → `harness flow index`** → 목차 표를 문서에서 다시 만든다. `lib/flowdocs.sh:flow_index_write`

## 코드 단위 — 무엇을 왜

### `lib/flow_svg.jq` — 그림 도구

- **받는 것:** 흐름 정의 JSON, `--arg view overview|detail|check`.
- **하는 일:**
  - `overview`: 역할마다 기둥(스윔레인), 위에서 아래로 한 줄에 한 단계. 카드에는 제목과 코드 위치(폴더 뺌). 다음 단계 화살표에 넘기는 것(`out`), 건너뛰기 · 되돌아가기는 왼쪽 여백 길, 실패는 오른쪽 빨간 점선 기둥.
  - `detail`: 폭 960, 왼쪽 시간선과 넓은 카드. 카드 안에 하는 일 · 왜(바탕을 깐다) · 코드(전체 경로) · 넘김 · 갈림.
  - `check`: 정의의 문제를 한 줄씩.
- **돌려주는 것:** SVG 문자열 또는 문제 줄.
- **왜 두 장:** 개요는 역할 수만큼 넓어진다(5역할 1,240px). GitHub 본문에 줄여 보여 글이 작아진다. 자세히는 GitHub 본문 폭에 거의 그대로 들어가 "왜" 를 문단으로 읽게 한다.
- **왜 jq:** 하네스가 요구하는 것은 bash · git · jq 뿐이다(`docs/guide/install.md`). 처음 만든 python 시제품은 Windows Git Bash 에 python3 가 없는 일이 흔해 버렸다. jq 1.6 공식 바이너리와 1.7.1 의 출력이 하네스 흐름 전부에서 바이트까지 같다([T14](../troubleshooting/T14-jq16-reserved-variable.md)).
- **왜 글자 폭을 어림하나:** 브라우저 없이 줄을 나누려면 폭을 미리 알아야 한다. 한글 1em, 라틴 0.32~0.64em, 고정폭 0.6em. 코드는 `:` `/` `_` `-` 뒤에서 끊는다 — 비례 폭으로 재거나 글자 단위로 자르면 넘치거나 이름이 깨졌다([T16](../troubleshooting/T16-flow-figure-layout.md)).
- **색:** Flexoki(디자인 라이브러리의 "문서 · 개발 도구" 팔레트). 역할마다 강조색 하나 — 같은 색이 그림 두 장에서 같은 역할이다.

### `lib/flowdocs.sh:flow_problems` · `flow_image_problems` · `flow_doc_problems`

- **하는 일:** 문서 하나와 그 흐름들(같은 이름 + `이름-…` 딸린 흐름)을 본다.
  - 정의 검사(위 `check`)
  - 그림이 정의와 같은가: 지금 다시 그려 `cmp`
  - 문서 일곱 절이 있고 주석을 뺀 본문이 있는가(제목은 그 글로 시작하면 된다 — `## 코드 단위 — 무엇을 왜`)
  - 그림 둘씩을 싣는가
  - `## 단계` 의 번호 목록 줄 수(첫 `###` 앞까지) = 본 흐름의 단계 수
- **왜 다시 그려 견주나:** 같은 정의 → 같은 바이트가 전제라 가능하다. 정의만 고치고 그림을 다시 그리지 않은 문서를 잡는다. 시험: `test_flow_check_requires_why_code_and_fresh_figures`.
- **왜 단계 수를 맞추나:** 그림의 번호와 문서의 번호가 어긋나면 사람이 그림과 글을 오가며 읽지 못한다. 시험: `test_flow_check_matches_doc_sections_and_step_numbers`.

### `lib/flowdocs.sh:feature_flow_doc_state` · `set_feature_flow_doc_scope`

- **하는 일:** `flowDocs.enabled` ∧ 원장 `designDoc` 이 설계 묶음의 기능 파일 ∧ 그 파일 `## 처리 흐름` 의 첫 줄(주석 뺌)이 "없음" 으로 시작하지 않음 → `yes`. `set_feature_criteria_scope` 가 기준 범위 · 보안 여부와 함께 부른다.
- **왜 원장에 적지 않고 매번 계산하나:** 설계를 고치면 바로 따라간다. 따로 적으면 설계와 원장이 어긋날 수 있다.
- **왜 같은 함수:** 구현 지시문 · 게이트 · 대조표 판정이 같은 값을 봐야 한다. 지시문에 없던 DOC 로 반려되거나, 지시문은 쓰라는데 게이트가 보지 않는 일이 없다(보안 기준과 같은 방식 — `docs/design/security-criteria.md`). 시험: `test_flow_docs_option_covers_prompt_gate_and_checklist`.

### `lib/flowdocs.sh:flow_doc_rules`

- **하는 일:** `FLOW_DOC_NEEDED` 면 구현 지시문에 `[워크플로우 문서]` 절을 붙인다. 커밋 없는 운용이면 문서 파일도 claim 하라고 한 줄 더한다.
- **왜 형식을 싣지 않나:** 지시문은 구현자 시도마다 실린다. 형식은 `flow spec` 한 번이면 된다. 실측(haiku, `--tools ""`, 입력 토큰 합): 켬 45,457 · 끔 44,874 → +583. 처리 흐름이 없는 기능 · 꺼진 프로젝트는 0.

### `commands/feature/gate.sh:run_gates` 의 문서 단계

- **하는 일:** check 다음, 컴파일 앞에서 `FLOW_DOC_NEEDED` 면 `flow check ID` 를 `run_step` 으로 돌린다. 실패 사유는 "워크플로우 문서".
- **왜 이 자리:** 몇 초짜리 검사라 싼 것부터 원칙을 따른다([게이트 흐름](gate.md)). 실패하면 문제 줄과 로그 경로가 다음 시도의 지시문으로 간다.

### `lib/verdict.sh:review_checklist` 의 DOC

- **하는 일:** `FLOW_DOC_NEEDED` 면 고정 항목 REQ · REG 다음에 `DOC` 를 더한다. 제목에 볼 파일과 violated 조건(없는 함수 · 지어낸 근거 · 돌리지 않은 출력)을 적는다(`flow_doc_check_title`).
- **왜:** 게이트는 모양만 볼 수 있다. 코드 위치가 실제 함수인지, "왜" 가 근거 있는지는 코드를 읽는 검증자만 판정한다. 판정은 다른 항목처럼 하네스가 대조표로 정한다 — DOC 를 빼고 내면 빠진 항목으로 반려된다.

### `lib/flowdocs.sh:flow_index_write` · `flow_doc_names`

- **하는 일:** README.md 의 `<!-- flow-index … -->` 와 `<!-- /flow-index -->` 사이를 표로 다시 쓴다. 줄마다 `[문서 제목](이름.md) | 한 줄 요약의 첫 줄`. 지금 표의 순서를 지키고, 새 문서는 이름 순으로 뒤에 붙인다. 표시 밖은 그대로.
- **왜 사람이 돌리나:** 기능마다 목차에 줄을 더하면, 승인 대기로 보관된 기능의 패치가 그 사이 같은 목차를 고친 기능과 부딪혀 approve 가 실패했다(현장 보고 AA4). 그래서 구현자는 목차를 고치지 않는다.
- **왜 순서를 지키나:** 하네스 문서처럼 읽는 순서가 있는 목차(루프 → 게이트 → 검증 → 기록)를 이름 순으로 섞지 않는다. 시험: `test_flow_index_keeps_order_and_adds_new_docs`.

## 갈림길

| 상황 | 어떻게 알아채나 | 다음 |
|---|---|---|
| 정의에 문제 | `check` 줄이 있음 | 그리지 않음, 종료 1 |
| 그림이 낡음 | 다시 그린 것과 `cmp` 다름 | check 실패 |
| 문서 절 · 그림 · 번호 | `flow_doc_problems` | check 실패 |
| 게이트에서 실패 | `flow check` 종료 1 | 대기, 사유가 다음 지시문에 |
| DOC 빠짐 · 위반 | 대조표 판정 | 반려 → 대기 |
| 처리 흐름 "없음" | 설계 기능 파일 | 문서를 요구하지 않음 |
| 목차가 낡음 | `flow check`(이름 없이) | 사람이 `flow index` |

## 실제 예시

빈 저장소(generic)에 설계 묶음 기능 둘을 두었다 — `order`(처리 흐름: 사용자 → 주문 API → 저장)와 `config`(처리 흐름: 없음 — 설정 파일 하나만 만든다). 그다음 `flow-docs` 를 켰다.

```
$ harness prompt implement order        # 지시문의 문서 절
[워크플로우 문서 — 이 기능은 상세 설계에 처리 흐름이 있다. 사람이 "실제로 어떻게 도는가" 를 읽을 문서를 함께 쓴다]
- 파일: docs/workflows/order.md(문서) · docs/workflows/flows/order.json(흐름 정의). 틀은 `.harness/bin/harness flow new order "제목"`, 정의 형식은 `.harness/bin/harness flow spec`.
…
$ harness prompt implement config | grep -c '워크플로우 문서'
0
$ harness feature verify order          # 문서 없이
⛔ verify order: 워크플로우 문서 실패 → pending
⛔ 워크플로우 문서 (docs/workflows):
- flows/order.json 이 없다 — harness flow new order
(전체 출력: .harness/runs/gate/order.log)
$ harness flow new order "주문 접수"
만들었다(docs/workflows): order.md flows/order.json
다음: flows/order.json 을 채우고(harness flow spec) → harness flow render order → order.md 의 절을 채운다 → harness flow check order
$ harness flow render order             # 정의를 채운 뒤
✅ img/order.svg · img/order.detail.svg
$ harness feature verify order          # 문서를 채운 뒤
✅ verify order: 통과 → verified (다음: 독립 검증)
$ harness prompt review order | grep '^- DOC'
- DOC: 워크플로우 문서(docs/workflows/<기능 id>.md · flows/<기능 id>.json)의 단계 · 코드 위치 · 왜 · 실제 예시가 지금 코드와 맞음 — 없는 함수 · 지어낸 근거 · 돌리지 않은 출력이 있으면 violated
$ harness flow index
✅ 목차: docs/workflows/README.md (1개)
```

하네스 자신의 문서를 새 형식으로 옮기며 본 정의 검사의 출력(실제):

```
$ harness flow check gate
⛔ 워크플로우 문서 (docs/workflows):
- gate.md: 절이 없다: ## 코드 단위
- gate.md: 그림 img/gate.svg 를 싣지 않았다
- gate.md: 그림 img/gate.detail.svg 를 싣지 않았다
- gate.md: 그림 img/gate-failure.svg 를 싣지 않았다
- gate.md: 그림 img/gate-failure.detail.svg 를 싣지 않았다
- gate.md: ## 단계 의 번호 목록이 9줄인데 흐름(flows/gate.json)은 10단계다 — 그림의 번호와 맞춘다
```

## 왜 이렇게 흐르나

- **내용과 모양을 나눔.** 모델은 무엇을 · 왜를 쓰고, 그림의 모양은 하네스가 정한다. 그래서 모든 문서의 그림이 같은 디자인이고, 게이트가 바이트로 최신인지 본다.
- **모양은 게이트, 내용은 검증자.** 결정론으로 잡을 수 있는 것(절 · 번호 · 그림)을 검증자에게 미루지 않는다. 검증자는 코드와 맞는지만 본다.
- **설계의 판단을 다시 쓴다.** 문서가 필요한 기능은 설계의 처리 흐름 절이 이미 정했다. 새 표시를 만들지 않는다.
- **공용 파일은 손대지 않게.** 기능마다 자기 이름의 파일만 쓰고, 공용 목차는 명령이 만든다 — 보관 · 승인 · 병렬에서 부딪히지 않는다.
- 버림: 모든 기능에 문서 — 골격 · 설정 기능의 문서는 그릴 흐름이 없고 비용만 든다.
- 버림: 루프 끝에 문서 전용 에이전트 — 띄울 때마다 시작 비용(수만 토큰)이 들고, 코드를 쓴 구현자보다 코드를 모른다.
- 버림: 검증자에게 문서 모양까지 — 결정론으로 잡히는 것을 모델 판단에 맡기면 놓친다.
