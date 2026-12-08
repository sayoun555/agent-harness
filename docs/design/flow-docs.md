# 기능 상세 설계: flow-docs

설명: 기능을 만들면 사람이 "이 기능이 실제로 어떻게 도는가" 를 빨리 이해하도록 워크플로우 문서를 남긴다. 그림은 보기 좋은 디자인으로, 늘 같은 모양으로 하네스가 그린다. 내용은 흐름과 코드 단위의 "무엇을 · 왜" 까지 상세하게 쓴다.
실제로 어떻게 도는지: [workflows/flow-docs.md](../workflows/flow-docs.md)

## 목표

- 기능 하나에 문서 하나: 한 줄 요약 → 그림 → 단계 → 코드 단위(함수마다 무엇을 왜) → 갈림길 → 실제 예시 → 왜 이렇게 흐르나.
- 그림은 흐름 정의(JSON)에서 하네스가 그린다. 모델은 내용만 쓴다 — 역할 · 단계 · 하는 일 · 왜 · 코드 위치 · 넘기는 것 · 갈림.
- 한 정의에서 그림 두 장: 개요(역할 기둥 · 넘김 · 갈림)와 자세히(단계마다 하는 일 · 왜 · 코드).
- 루프에서도 돈다: 선택 기능(`flow-docs`)을 켜면, 상세 설계에 처리 흐름이 있는 기능의 구현자가 문서를 쓰고, 게이트가 모양을, 검증자가 내용을 본다.
- 하네스 자신의 워크플로우 문서도 같은 도구로 쓴다(`docs/workflows/`).
- 기대는 것:
  - 설계 묶음의 기능 파일(`## 처리 흐름` 절, `lib/design.sh` 양식)
  - 기능마다 범위를 정하는 함수(`lib/workspaces.sh` `set_feature_criteria_scope`)
  - 게이트(`commands/feature/gate.sh` `run_gates`) · 대조표(`lib/verdict.sh` `review_checklist`)
  - 선택 기능 목록(`presets/_options.json`)

## 요구와 인수 기준

| 요구 ID | 내용 | 인수 기준 |
|---|---|---|
| R1 | 사용자: "만들고 기능 설명을 좋은 디자인으로 된 시각적 자료로 워크플로우를 만들어야 해" | 흐름 정의 하나에서 디자인이 정해진 SVG 두 장이 나온다. 같은 정의면 바이트까지 같은 그림이다 |
| R2 | 사용자: "굉장히 상세해야 해 … 흐름, 그리고 코드 단위로 왜 이렇게 해야 하는지" | 정의의 단계마다 하는 일 · 왜 · 코드 위치가 없으면 검사가 실패한다. 문서에 "코드 단위" 절이 없으면 실패한다 |
| R3 | 기능을 만들 때(루프 포함) 문서가 같이 생긴다 | `flow-docs` 를 켜면 처리 흐름이 있는 기능의 구현 지시문에 문서 절이 붙고, 문서가 없거나 낡았으면 게이트가 실패한다 |
| R4 | 문서가 코드와 다르면 안 된다 | 그림이 정의와 다르면 게이트가 실패한다. 검증 대조표에 DOC 항목이 붙어 단계 · 코드 위치 · 왜가 코드와 맞는지 검증자가 판정한다 |
| R5 | 토큰은 실측으로 — 문서가 필요 없는 기능 · 프로젝트의 비용은 그대로 | 꺼져 있거나 처리 흐름이 "없음 — 이유" 인 기능의 구현 지시문에 문서 절이 없다. 켰을 때의 증가를 잰다 |
| R6 | 공용 목차 때문에 보관 · 승인이 부딪히지 않는다(현장 보고 AA4) | 구현자는 목차를 고치지 않는다. 목차는 `harness flow index` 가 문서에서 만든다 |

## 현재 코드

- 워크플로우 문서 8개(`docs/workflows/`)가 mermaid 그림으로 있다. GitHub 기본 모양이고, 상자 안 글이 짧아 "왜" 를 담지 못한다.
- 전역 `CLAUDE.md` 규칙이 "기능마다 워크플로우 문서" 를 말하지만, 루프의 구현자 · 게이트 · 검증자는 문서를 보지 않는다.
- 설계 기능 파일에 `## 처리 흐름` 절이 있다(해당 없으면 "없음 — 이유", `design check` 가 강제).

## 구성 요소

| 구성 요소 | 파일 | 역할 | 왜 필요한가 |
|---|---|---|---|
| 그림 도구 | lib/flow_svg.jq | 정의 → 개요 · 자세히 SVG, 정의 검사 | R1 · R2 |
| 명령 | commands/flow.sh, lib/flowdocs.sh | spec · new · render · check · index | R1 · R4 · R6 |
| 양식 | templates/flow-doc.md, templates/flow.json, templates/flow-spec.md | 문서 절 · 정의 틀 · 형식 설명 | R2 |
| 루프 연결 | lib/workspaces.sh, lib/prompts.sh, commands/feature/gate.sh, lib/verdict.sh | 범위 · 지시문 절 · 게이트 단계 · DOC 항목 | R3 · R4 |
| 설정 · 선택 기능 | presets/_defaults.json(flowDocs), presets/_options.json(flow-docs) | 켜기 · 폴더 | R3 · R5 |
| 하네스 문서 | docs/workflows/*.md, flows/*.json, img/*.svg | 하네스 자신의 흐름 | R1 · R2 |

## 인터페이스

### 명령줄

```
harness flow spec                        정의 형식과 쓰는 법
harness flow new 이름 [제목]             문서 양식 · 정의 틀 (있으면 건드리지 않음)
harness flow render [이름…]              정의 검사 → 그림 두 장 (빼면 전부)
harness flow check [이름…]               정의 · 그림 최신 · 문서 절 · 단계 번호 수 (빼면 전부 + 목차). 문제면 1
harness flow index                       README.md 표시 사이의 표를 다시 만든다
--dir 폴더                               기본 flowDocs.dir, 하네스가 없는 저장소면 docs/workflows
```

종료 코드: 0 통과 · 1 문제 있음 · 2 사용법(이름에 영문 · 숫자 · `._-` 밖의 글자).

### 흐름 정의 (`flows/<이름>.json`)

| 필드 | 타입 | 필수 | 범위 · 규칙 |
|---|---|---|---|
| title | 문자열 | 예 | |
| summary | 문자열 | 아니오 | 그림 머리, 세 줄까지 보인다 |
| lanes[] | {id, label, color, human?} | 예 | color ∈ orange · blue · purple · cyan · green · yellow · magenta · red, id 겹침 금지 |
| steps[] | {lane, title, text, why, code?, out?, next?} | 예 | 1~10개, lane 은 lanes 의 id, code 는 문자열 · 문자열 배열, human 역할이 아니면 code 필수 |
| edges[] | {from, to, label?} | 아니오 | 1~단계 수 |
| exits[] | {from, title, text?, label?} | 아니오 | from 은 번호 · 번호 배열, title 필수 |

### 설정

```json
"flowDocs": { "enabled": false, "dir": "docs/workflows" }
```

워크스페이스 overrides 에는 둘 수 없다(프로젝트 전체 값 — 문서 폴더는 저장소에 하나).

### 시그니처

```
flow_problems <폴더> <이름>          문서와 그 흐름들의 문제 한 줄씩 (비면 통과)
flow_render <폴더> <흐름>            정의에 문제가 있으면 그리지 않고 1
feature_flow_doc_state <id>          yes | no — flowDocs.enabled ∧ 기능 파일 ∧ 처리 흐름이 "없음…" 이 아님
set_feature_flow_doc_scope <id>      FLOW_DOC_NEEDED 를 정한다 (set_feature_criteria_scope 가 부른다)
```

불변식: 구현 지시문 · 게이트 · 대조표 판정이 같은 `FLOW_DOC_NEEDED` 를 본다 — 지시문에 없던 DOC 로 반려되지 않는다.

## 데이터

- 원장 필드는 더하지 않는다. 필요 여부는 설정과 설계 파일에서 매번 계산한다 — 설계를 고치면 바로 따라간다.
- 파일: `<dir>/<id>.md` · `<dir>/flows/<id>.json` · `<dir>/img/<id>.svg` · `<dir>/img/<id>.detail.svg`. 딸린 흐름은 `<id>-<무엇>`.
- 목차: `<dir>/README.md` 의 `<!-- flow-index … -->` 와 `<!-- /flow-index -->` 사이. 밖의 글은 건드리지 않는다.

## 연산 명세

### 정의 검사 (`flow_svg.jq` `problems`)

- 규칙: 위 인터페이스 표. 문제마다 한 줄, 단계 번호를 붙인다. 문제가 하나라도 있으면 그리지 않는다.

| 케이스 | 입력 | 기대 |
|---|---|---|
| 정상 | 단계 3, 모두 text · why · code | 빈 출력 |
| why 없음 | steps[0].why = "" | "단계 1: why 가 없다 — …" |
| 사람 역할 | lane.human = true, code 없음 | 문제 아님 |
| 경계 | 단계 11 | "단계가 11개다 — 10개 이하로 …" |
| 오류 | exits.from = [1, 9] (단계 3) | "exits 의 from 이 단계 번호(1~3)가 아니다: 9" |

### 그림이 최신인가 (`flow_image_problems`)

- 규칙: 지금 다시 그려 `cmp` 로 견준다. 같은 정의 → 같은 바이트(R1)가 전제다.

| 케이스 | 입력 | 기대 |
|---|---|---|
| 정상 | render 직후 | 문제 없음 |
| 설명만 바꿈 | text 수정 | detail 만 "다르다" (개요에는 text 가 없다) |
| 그림 없음 | img 지움 | "img/x.svg 가 없다" |

### 문서 검사 (`flow_doc_problems`)

- 규칙: 절 일곱이 모두 있고(제목이 그 글로 시작) 주석을 뺀 본문이 있다. 문서가 같은 이름 · 딸린 흐름의 그림 둘씩을 싣는다. `## 단계` 의 번호 목록 줄 수(첫 `###` 앞까지) = 본 흐름의 단계 수.

| 케이스 | 입력 | 기대 |
|---|---|---|
| 정상 | 단계 3줄, 흐름 3단계 | 통과 |
| 번호 빠짐 | 2줄, 3단계 | "번호 목록이 2줄인데 … 3단계다" |
| 딸린 흐름 | `### 환불` 아래 2줄 | 본 흐름 수에 세지 않는다 |
| 그림 빠짐 | detail 링크 없음 | "그림 img/x.detail.svg 를 싣지 않았다" |

### 기능에 필요한가 (`feature_flow_doc_state`)

| 케이스 | 입력 | 기대 |
|---|---|---|
| 꺼짐 | flowDocs.enabled false | no |
| 흐름 있음 | 기능 파일의 처리 흐름 "사용자 → API → 저장" | yes |
| 없음 | "없음 — 설정 파일 하나" | no |
| 설계 없음 | designDoc 이 기능 파일이 아님 | no |

### 글자 폭 · 줄바꿈 (`width` · `wrap` · `wrap_code`)

- 한글 · 한자 · 전각 1em, 라틴 0.32~0.64em, 고정폭 라틴 0.6em. 코드는 `:` `/` `_` `-` 뒤에서 끊고, 그래도 길면 글자 단위.

| 케이스 | 입력 | 기대 |
|---|---|---|
| 짧은 코드 | `gate.sh:run_gates` | 한 줄 |
| 긴 함수 이름 | `workspaces.sh:set_feature_security_scope` (개요 168px) | `workspaces.sh:set_` / `feature_security_scope` |
| 빈 값 | null | 줄 없음 |

## 처리 흐름

[workflows/flow-docs.md](../workflows/flow-docs.md) 의 그림과 단계. 요지: 구현자 → `flow new` → 정의 · 문서 작성 → `flow render` → `flow check` → 게이트(check 다음) → 검증자 DOC → 기록. 목차는 사람이 `flow index`.

## 오류 처리

| 상황 | 감지 | 응답 · 코드 | 보이는 것 | 기록 |
|---|---|---|---|---|
| 정의가 JSON 이 아님 | `jq empty` | 1 | "flows/x.json 이 JSON 이 아니다: …" | 게이트 실패면 trace |
| 정의 문제 | `problems` | render 1, 그리지 않음 | 문제 줄 | — |
| 게이트에서 문서 문제 | `flow check` 종료 1 | 게이트 실패 "워크플로우 문서" | 문제 줄 + 로그 경로 | 원장 lastFailure |
| DOC 빠짐 · 위반 | 대조표 | 반려 | 반려 사유 | 원장 lastReview |

## 화면·상태

없음 — 명령줄 출력뿐이다. 그림 자체의 상태(빈 흐름)는 정의 검사가 막는다(steps 가 비면 문제).

## 설계 결정

| ID | 결정 | 선택 | 이유 |
|---|---|---|---|
| D1 | 그림을 누가 그리나 | 모델은 JSON, 하네스가 SVG | 모델이 SVG 를 그리면 문서마다 모양이 다르고 글자 넘침 · 겹침을 스스로 보지 못한다. 결정론이면 게이트가 "최신인가" 를 바이트로 본다 |
| D2 | 무엇으로 그리나 | jq | 하네스의 요구는 bash · git · jq 뿐이다(`docs/guide/install.md`). jq 1.6 · 1.7 출력이 바이트까지 같음을 실제 1.6 바이너리로 확인했다 |
| D3 | 그림 몇 장 | 개요 + 자세히 | 개요는 역할 수만큼 넓어 GitHub 본문에서 줄어든다(5역할 1,240px). 자세히는 폭 960 으로 글이 줄지 않고 "왜" 를 문단으로 담는다 |
| D4 | 디자인 | Flexoki, 역할마다 강조색 하나, 실패는 빨간 점선 기둥 | 디자인 라이브러리의 "문서 · 개발 도구" 팔레트. 같은 색이 같은 역할을 뜻한다 |
| D5 | 상세함을 어떻게 지키나 | 단계마다 text · why · code 필수, 문서에 "코드 단위" 절 필수 | R2. 검사가 없으면 모델이 짧게 끝낸다 |
| D6 | 루프의 어느 기능에 | 설계의 처리 흐름이 "없음 — 이유" 가 아닌 기능 | 골격 · 설정 기능에는 그릴 흐름이 없다. 설계가 이미 그 판단을 적는다 |
| D7 | 문서 이름 | 기능 id | 기능마다 따로 두어 보관 · 병렬 구현에서 남의 문서와 부딪히지 않는다 |
| D8 | 목차 | 손으로 쓰지 않고 `flow index` | R6 — 공용 목차를 기능마다 고치면 보관본 승인이 충돌했다(현장 보고 AA4) |
| D9 | 게이트 위치 | check 다음, 빌드 앞 | 몇 초짜리 검사라 싼 것부터 원칙(게이트 흐름) |
| D10 | 기본값 | 꺼짐(선택 기능) | 구현자 출력이 는다. 사람이 읽지 않는 프로젝트에는 비용만 든다 |

버린 선택지:

| 선택지 | 버린 이유 |
|---|---|
| mermaid 그대로 | GitHub 기본 모양, 상자 안 글이 짧아 "왜" 를 못 담는다 |
| python 렌더러(처음 만든 것) | 하네스가 요구하지 않는 런타임. Windows Git Bash 에 없는 일이 흔하다 |
| graphviz · d2 | 따로 설치해야 하고 모양을 세밀하게 정하기 어렵다 |
| 모델이 SVG 를 직접 | D1 |
| 여러 기능이 문서 하나를 함께 | 보관 · 병렬에서 같은 파일을 고친다(D7) |
| 목차 줄을 구현자가 더함 | D8 |

## 검증 계획

| 구성 요소 | 수준 | 케이스 · 시나리오 | 명령 | 요구 ID |
|---|---|---|---|---|
| 그림 | 통합 | 두 장 · 같은 바이트 · 넘김 이름표 · 코드 줄바꿈 | bash tests/run.sh (test_flow_render_draws_two_figures_deterministically) | R1 |
| 정의 검사 | 통합 | why · code · color · 낡은 그림 · 사람 역할 | (test_flow_check_requires_why_code_and_fresh_figures) | R2 · R4 |
| 문서 검사 | 통합 | 단계 수 · 절 · 그림 · 딸린 흐름 | (test_flow_check_matches_doc_sections_and_step_numbers) | R2 |
| 목차 | 통합 | 순서 유지 · 새 문서 · 실리지 않은 흐름 | (test_flow_index_keeps_order_and_adds_new_docs) | R6 |
| 루프 연결 | 통합 | 꺼짐 · 켬 · 없음 기능 · 게이트 · DOC 판정 | (test_flow_docs_option_covers_prompt_gate_and_checklist) | R3 · R4 · R5 |
| jq 1.6 | 정적 + 수동 | 예약어 이름 · 1.6 바이너리 비교 | (test_jq_programs_avoid_names_jq16_rejects) | D2 |
| 토큰 | 인수 | 지시문 켬 · 끔 | claude -p 로 잰다 | R5 |

## 구현 순서

1. 그림 도구(개요 · 자세히 · 검사)와 게이트 흐름 하나로 모양을 눈으로 확인한다.
2. `harness flow` 명령 · 양식.
3. 루프 연결(범위 · 지시문 · 게이트 · DOC) · 선택 기능.
4. 시험 · jq 1.6 확인 · 토큰 실측.
5. 하네스 문서 9개를 새 형식으로.

## 하지 않는 것

- 목차를 루프가 자동으로 고치기 — 공용 파일이라 보관 · 승인과 부딪힌다. 사람이 `flow index`.
- 그림을 PNG 로 내기 — SVG 는 GitHub 에서 그대로 보이고 글자가 선명하다.
- 시퀀스 다이어그램 같은 다른 그림 종류 — 지금 흐름들은 스윔레인으로 충분하다. 필요해지면 정의에 view 를 더한다.

## 확인 결과 (구현 뒤)

- 시험 7개가 통과한다(위 표의 이름 + `test_gate_failure_without_output_reports_exit_code`).
- jq 1.6(공식 1.6 바이너리)과 1.7.1 의 출력이 하네스 흐름 전부에서 바이트까지 같다. 처음에는 1.6 이 `$label` 변수를 거부했다([T14](../troubleshooting/T14-jq16-reserved-variable.md)).
- 토큰(haiku, `--tools ""`, 입력 토큰 합): 같은 기능의 구현 지시문 켬 45,457 · 끔 44,874 → **+583**. 처리 흐름이 없는 기능 · 꺼진 프로젝트는 0. 구현자가 문서를 쓰는 출력 토큰은 기능마다 달라 아직 재지 않았다.
- 게이트 문서를 쓰며 돌린 실제 예시에서 출력 없는 실패의 사유가 비는 것을 찾아 고쳤다([T15](../troubleshooting/T15-silent-gate-failure-detail.md)).
