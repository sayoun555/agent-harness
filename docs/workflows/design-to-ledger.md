# 설계 → 원장

[목차](README.md) · 쓰는 법: [설계 안내](../guide/design.md) · 다음: [루프 한 바퀴](loop.md)

## 한 줄 요약

대화 세션의 Claude 가 `design new` 로 설계 묶음(README + 기능마다 상세 설계 파일)을 만들어 채우고, `design check` · 사람 결정 · 독립 설계 검토 · 사람 확인을 거치면, `design import` 가 검사를 다시 통과한 설계의 기능 분해를 원장에 넣는다 — 루프는 그 원장과 각 기능 파일만 읽는다.

## 그림

**설계 → 원장** — 누가 무엇을 쓰고, 어디서 검사 · 사람 결정 · 검토를 거치는가.

![설계 → 원장 — 개요](img/design-to-ledger.svg)

![설계 → 원장 — 자세히: 단계마다 하는 일 · 왜 · 코드](img/design-to-ledger.detail.svg)

**설계 검사** — `design check` 가 README 와 기능 파일마다 보는 것.

![설계 검사 — 개요](img/design-to-ledger-check.svg)

![설계 검사 — 자세히](img/design-to-ledger-check.detail.svg)

**원장에 넣기** — `design import` 가 원장에 쓰는 것.

![원장에 넣기 — 개요](img/design-to-ledger-import.svg)

![원장에 넣기 — 자세히](img/design-to-ledger-import.detail.svg)

그림은 `flows/design-to-ledger.json` · `flows/design-to-ledger-check.json` · `flows/design-to-ledger-import.json` 에서 그린다(`harness flow render design-to-ledger`).

## 단계

1. **Claude → 기준 · 요구 원천 모으기** → `design criteria` 를 읽고 1차 요구 문서의 요구 ID 를 모은다. `skills/harness/SKILL.md` · `lib/criteria.sh:print_design_criteria`
2. **하네스 → `design new 이름`** → `docs/design/이름/README.md` 양식, 기본 동작 점검 행을 미리. `commands/design.sh:cmd_new`
3. **Claude → README 채우기** → 요구 원천 · 공통 결정 · 기능 분해 · 사람 작업 · 요구 추적. `design/templates/design-group.md`
4. **하네스 → `design new 이름 --features`** → 기능마다 `<id>.md` 양식, 요구 ID 를 미리. `commands/design.sh:new_feature_files`
5. **Claude → 기능 파일 채우기** → V-모델 14절, 연산마다 케이스 3개 이상. `design/templates/feature.md`
6. **하네스 → `design check`** → 문제 · 사람 결정 · 경고. 문제면 5 로. `commands/design.sh:cmd_check`
7. **사람 → 사람 결정 답하기** → `사람 결정: <답>` 으로 바꾸고 다시 검사. (사람)
8. **독립 검토 에이전트 → 설계 검토** → `design review-context` 를 받아 기준 위반 · 빠진 요구를 찾는다. `commands/design.sh:cmd_review_context`
9. **사람 → 설계 요약 확인** → 확인되면 넣는다. (사람)
10. **원장 → `design import`** → 검사를 다시 통과해야 기능마다 `feature add`. `commands/design.sh:cmd_import`

### 설계 검사 — design check 가 보는 것

1. **부르는 쪽 → 문서 찾기** → 폴더 · README · 기능 파일 무엇이든 그 묶음의 README 로. `commands/design.sh:require_doc`
2. **README → 절 · 요구 원천** → 8개 절, 글 절 4개, 1차 문서 하나 이상. `lib/design.sh:check_sections` · `check_requirement_sources`
3. **README → 설계 결정** → 상태 세 가지, 미정 · TBD 는 사람 결정으로. `lib/design.sh:check_decisions` · `undecided_answer`
4. **README → 기능 분해 · 사람 작업** → id · acceptance · 화면 · 사본 · 앞 기능 · 워크스페이스. `lib/design.sh:check_feature_breakdown` · `check_human_tasks`
5. **README → 요구 추적 · 기본 동작** → 요구마다 기능 또는 범위 밖, 점검 항목마다 판단. `lib/design.sh:check_requirement_trace` · `check_baseline`
6. **기능 파일 → 파일 · 절** → 파일이 짝지어 있고 14절, "없음" 에는 이유. `lib/design.sh:check_feature_files` · `check_maybe_none`
7. **기능 파일 → 연산 · 요구 · 검증의 짝** → 케이스 3개, 요구 ↔ 인수 확인. `lib/design.sh:check_operations` · `check_feature_verification`
8. **기능 파일 → 공통 결정 대조 · 주석** → README 와 같은 선택 · 상태. `lib/design.sh:check_shared_decisions`
9. **판정 → 출력** → 문제 · 사람 결정이 없으면 ✅ 종료 0, 아니면 종료 1. `commands/design.sh:cmd_check`

### 원장에 넣기 — design import

1. **import → 검사 다시** → 실패면 원장 그대로 종료 1. `commands/design.sh:cmd_import`
2. **import → 사람 결정 · 기본 동작 모으기** → 기능마다 README + 기능 파일의 결정. `lib/design.sh:feature_decisions_json`
3. **import → 기능 분해 표 읽기** → 선택 열은 머리줄 이름으로. `lib/design.sh:feature_rows_json`
4. **import → 이미 있으면 건너뛰기** → 덮어쓰지 않는다. `commands/design.sh:cmd_import`
5. **feature add → 기능마다 등록** → 앞 기능 · 보안 · 워크스페이스를 다시 확인. `commands/feature/prepare.sh:cmd_add`
6. **원장 → 기능이 들어감** → pending, 표의 순서대로. `lib/common.sh:json_update`
7. **human add → 사람 작업** → `humanTasks` 와 막는 기능의 `waitsFor`. `commands/design.sh:import_human_tasks`
8. **루프 → 원장만 읽는다** → 고를 수 있는 기능을 고르고 기능 파일만 읽게 한다. `lib/features.sh:next_pending_id`

## 코드 단위 — 무엇을 왜

### `commands/design.sh:cmd_new` (`fill_baseline_table` · `add_workspace_column`)

- **받는 것:** 이름(영문 소문자 kebab-case), `--workspaces a,b`, 또는 `--features`.
- **하는 일:** `design.docsDir/이름/README.md` 를 `design-group.md` 로 만든다. 첫 줄 `# 설계 묶음: 이름` 이 묶음 표시다. 기본 동작 점검 표 구분줄 뒤에 프리셋 항목 행을 넣고, 워크스페이스 프로젝트면 기능 분해에 워크스페이스 열을 더한다. 같은 폴더나 `이름.md` 가 있으면 종료 2.
- **돌려주는 것:** 만든 README 경로 한 줄.
- **왜:** 검사가 절 제목 · 열 이름으로 읽으니 양식이 모양을 고정한다(양식 머리 주석). 점검 행은 설계가 플랫폼의 기본 동작을 묻지 않던 것 때문이다(later-requests 6, `test_design_new_prefills_baseline_rows`). 시험: `test_design_new_creates_doc_that_fails_until_filled`. 이름을 kebab-case 로 묶은 이유를 적은 기록은 확인하지 못함.

### `commands/design.sh:new_feature_files`

- **하는 일:** 기능 분해의 기능마다 아직 없는 `<id>.md` 를 `feature.md` 로 만든다. 머리글에 `설명:` · `화면(Figma|Claude Design): …` · `보안: …`, "요구와 인수 기준" 표에 요구 추적에서 그 기능에 이은 요구 ID 행을 넣는다. 있는 파일은 건드리지 않는다.
- **돌려주는 것:** 만든 파일 경로들, 없으면 "기능 분해의 기능마다 파일이 이미 있다". 기능 분해가 비었으면 종료 2.
- **왜 기능마다 파일:** 한 파일 설계는 62~189KB, 구현자가 바퀴마다 통째로 읽고 남의 절을 따를 위험이 있었다(T5).
- **왜 머리글에:** 절 안에 넣으면 만든 직후 파일이 빈 절 검사를 통과한다(T6). 시험: `test_design_new_features_scaffolds_missing_files`.

### `commands/design.sh:require_doc` · `lib/design.sh:check_design_unit`

- **하는 일:** 폴더면 그 README, 묶음의 기능 파일이면 옆의 README 로 바꾼다. README 가 묶음이면 `check_design_group`, 아니면 예전 한 파일 문서 검사(`check_design_doc`).
- **왜:** 기능 파일만 주어도 README 와의 짝을 대조하려면 묶음을 봐야 한다(`test_design_group_passes_and_imports_feature_files`). 예전 문서는 그대로 읽는다(T5 "해결", `test_design_check_all_reads_groups_and_old_docs`).

### `lib/design.sh:check_sections` · `check_maybe_none` (`lib/common.sh:section_body`)

- **하는 일:** 절이 있는지, 글이 있어야 하는 절에 주석 아닌 글이 있는지 본다. 해당 없을 수 있는 절은 비면 문제, `없음` 만 있고 이유가 없어도 문제다.
- **왜 주석을 빼나:** 양식의 안내 주석은 내용이 아니다(`lib/design.sh` 머리 주석). 제목은 awk `==` 대신 바이트 비교 — 한글 정렬이 없는 로케일에서 모든 한글 제목이 "같다" 로 나왔다(found-by-harness 2).
- **왜 이유 없는 "없음" 을 막나:** 검토자가 판단할 근거가 없다(T5 검사 표). 시험: `test_design_group_requires_detailed_feature_files`.

### `lib/design.sh:check_requirement_sources`

- **하는 일:** 요구 원천 행마다 종류가 `1차` · `파생`, 판·날짜가 있는지. 1차가 하나도 없으면 문제.
- **왜:** 파생 문서만으로 설계해 요구가 빠졌다(현장 보고 B13, `test_design_check_requires_primary_requirement_source`).

### `lib/design.sh:check_decisions` · `undecided_answer`

- **받는 것:** 문서, (기능 파일이면) README 에 있어 건너뛸 결정 ID.
- **하는 일:** 상태가 `결정됨` 이면 통과, `사람 결정 필요` 면 unresolved, `사람 결정: <답>` 인데 답이 비었거나 미정 · 미결 · 보류 · TBD · ? 로 시작하면 unresolved, 그 밖은 문제. 근거 기준이 비면 문제.
- **왜:** 미정 11건이 통과했다(현장 보고 Q8, `test_design_check_treats_undecided_answer_as_unresolved`). 표 칸은 0x1F 로 나눠 읽는다 — 빈 가운데 칸이 뒤 칸을 밀었다(found-by-harness 8, `test_design_table_keeps_empty_middle_cells`). 시험: `test_design_check_lists_pending_human_decisions` · `test_design_check_rejects_unknown_decision_status`.

### `lib/design.sh:check_feature_breakdown` · `check_feature_depends` · `check_human_tasks`

- **하는 일:** id 형식 · acceptance · 화면 링크 모양, Claude Design 링크면 `screens/<id>/` 사본. 앞 기능은 자기 자신 · 표에서 아래 · 어디에도 없음이 문제. 워크스페이스는 설정에 있어야 한다. 사람 작업은 id 형식 · 중복 · 기능 id 와 겹침 · 막는 기능 존재.
- **왜 앞 기능을 위로:** import 가 위에서부터 넣으므로 표 안에서 순환이 생기지 않는다(현장 보고 O2 · J3, `test_design_import_carries_depends_on_column`).
- **왜 사본:** 루프는 Claude Design 원본을 열지 않고 사본을 읽는다 — 원본 도구는 에이전트마다 약 23,500 토큰(현장 보고 Y1, `test_design_import_routes_claude_design_screens`).
- **확인하지 않는 것:** 보안 칸의 항목 ID(`S2` 등)는 여기서 보지 않는다 — import 의 `feature add` 가 처음 본다(아래 갈림길).

### `lib/design.sh:check_requirement_trace` · `check_feature_load`

- **하는 일:** 요구 ID 마다 기능(쉼표로 여럿) 또는 `범위 밖`(혼자), 같은 요구 두 줄은 문제. 기능이 `design.maxRequirementsPerFeature` 보다 많은 요구를 맡거나 요구 없이 생겼으면 경고.
- **왜:** 요구 추적으로 빠진 요구를 잡는다(B13, `test_design_check_rejects_unmapped_requirement`). 쉼표는 한 요구를 여럿이 나눠 맡아서다(현장 보고 O1, `test_design_trace_lets_features_share_a_requirement`).

### `lib/design.sh:check_baseline` · `check_baseline_item`

- **하는 일:** 프리셋 점검 항목마다 행이 있고, 반영(맡을 기능 · 방법) · 해당 없음(이유) · 사람 결정 필요(→ unresolved) 가운데 하나. generic 프리셋은 항목이 없어 건너뛴다.
- **왜:** 질문이지 의무가 아니다 — 반영한 항목만 맡은 기능에 붙는다(later-requests 6). 시험: `test_design_check_requires_every_baseline_item` · `test_design_check_validates_baseline_judgments`.

### `lib/design.sh:check_feature_files` · `check_feature_file`

- **하는 일:** 기능 분해 ↔ 파일이 서로 짝인지, 파일마다 14절 · 해당 없음 절 · 연산 · 요구 · 구성 요소 검증 · 요구 검증 · 공통 결정 · 결정 상태를 보고, 문제 앞에 `<id>.md:` 를 붙인다. 안내 주석이 남았으면 경고.
- **왜:** 지운 기능의 설계가 남지 않게, 구현자가 파일 하나로 만들 수 있게(T5). 주석 경고는 양식 7.8KB 가운데 7.0KB 가 주석이라서다(T5).

### `lib/design.sh:check_operations` · `operation_cases`

- **하는 일:** `## 연산 명세` 안의 `### 이름` 마다 첫 칸이 `케이스` 인 표를 찾아 행 수와 기대가 빈 행 수를 센다. 3개 미만 · 기대 빈 칸 · 표 없음은 문제. 소제목이 없으면 `없음 — 이유` 만 받는다.
- **왜 3개:** 정상 · 경계 · 오류는 사용자의 상세 설계서가 쓰던 최소 기준이다(T5). 규칙 표 같은 다른 표는 세지 않는다(함수 주석).

### `lib/design.sh:check_feature_requirements` · `check_feature_verification`

- **하는 일:** "요구와 인수 기준" 의 요구 = README 요구 추적에서 이 기능에 이은 요구, 내용 · 인수 기준 필수. 그 요구마다 검증 계획의 `요구 ID` 칸에 있어야 한다.
- **왜:** 구현자는 README 를 읽지 않는다 — 어긋나도 모른다. 요구 ↔ 인수 확인은 V-모델의 짝이다(T5).

### `lib/design.sh:check_shared_decisions`

- **하는 일:** 기능 파일의 결정 ID 가 README 에도 있으면 선택 · 상태가 같아야 한다. README 표를 끝까지 읽되 처음 맞는 행 하나만 쓴다.
- **왜:** 복사본이 어긋나면 구현자는 옛 결정을 따른다(T5). awk 가 첫 행에서 `exit` 하자 47KB 표에서 SIGPIPE 로 exit 141 이 났다(T11, `test_design_check_reads_large_decision_tables` · `test_no_early_exit_consumer_after_pipe`).

### `commands/design.sh:cmd_check` · `cmd_check_all`

- **하는 일:** 위 검사를 모아 문제 · 사람 결정 · 경고 순서로 출력. `ok` 는 문제와 사람 결정이 모두 없을 때만. `--all` 은 설계 폴더의 문서마다 검사하고, 같은 기능 id · 사람 작업 id 가 두 문서에 있으면 문제, 같은 요구면 경고.
- **돌려주는 것:** 종료 0 · 1, `--json` 이면 `{ok, problems, unresolved, warnings}`.
- **왜 --all:** 문서 사이의 겹침은 문서 하나씩으로는 못 본다(현장 보고 J4, `test_design_check_all_looks_across_docs`).

### `commands/design.sh:cmd_review_context`

- **하는 일:** `design/review-protocol.md` · 적용 기준 · 기본 동작 항목 · 디자인 참고 자료 · README · 기능 파일 전부를 한 출력으로.
- **왜:** 검토자는 "이 설계대로 만들면 완성 정의에 닿는가 · 되돌리기 어려운 결정이 숨었나 · 과설계인가 · 기능 파일 하나로 만들 수 있나" 를 본다(검토 프로토콜). 설계를 쓴 에이전트가 아닌 쪽에 맡기는 근거는 코드 검증과 같은 원칙이고 강도 "중간"(`docs/research/README.md`). 설계 검토만 잰 측정은 확인하지 못함.

### `commands/design.sh:cmd_import`

- **받는 것:** 설계 문서(폴더 · README · 기능 파일).
- **하는 일:** `cmd_check` 를 조용히 → 실패면 다시 보이고 종료 1. 사람 결정 · 기본 동작을 모으고, 기능 분해를 위에서부터 읽어 원장에 없는 id 마다 `feature add`(designDoc · decisions · 화면 · workspaces · depends-on · security by 설계 · baseline-json). 끝에 사람 작업.
- **돌려주는 것:** `➕ 설계 … → 기능 N개 추가 (이미 있어 건너뜀 M개) · 사람 작업 K개`.
- **왜 원장 쓰기를 feature add 로:** 원장은 정해진 명령으로만 바뀐다(`lib/features.sh` 머리 주석). 앞 기능 순환 · 보안 항목 · 워크스페이스 확인을 손으로 넣을 때와 같이 거친다.
- **왜 건너뛰나:** 다시 불러도 원장이 바뀌지 않는다(`test_design_import_adds_features_with_design_reference`). 문서를 고친 뒤 맞추는 `--update` 는 결정 대기(현장 보고 J6). 덮어쓰지 않게 고른 이유는 확인하지 못함.

### `lib/design.sh:human_decisions_json` · `feature_decisions_json` · `baseline_by_feature_json`

- **하는 일:** 결정 표에서 `사람 결정: <답>` 만 `{question: "ID 결정", answer, reason?}` 으로. 묶음이면 README + 기능 파일(같은 ID 는 README 쪽). 반영한 기본 동작을 `{기능 id: [{id, title, how}]}` 로.
- **왜:** 사람 결정을 프롬프트마다 손으로 복사했다(현장 보고 A10). 이유가 없으면 버린 선택지로 돌아간다(현장 보고 O7). 시험: `test_design_import_carries_human_decisions_into_features` · `test_design_import_carries_decision_reasons` · `test_design_import_attaches_baseline_to_its_feature`.

### `commands/design.sh:import_human_tasks`

- **하는 일:** "사람 작업" 행마다 `harness human add` — 원장 `humanTasks` 에 open 으로, 막는 기능의 `waitsFor` 에 id. 이미 있는 id 는 건너뛴다.
- **왜:** 사람이 줘야 하는 산출물을 적을 곳이 없어 기능을 범위 밖으로 뺐고 보고서의 "사람이 할 일" 이 비었다(현장 보고 O8, `test_design_import_carries_human_tasks` · `test_human_tasks_hold_features_until_done`).

## 갈림길

| 상황 | 어떻게 알아채나 | 다음 |
|---|---|---|
| 빈 절 · 이유 없는 "없음" | `design check` | 채운다(해당 없으면 "없음 — 이유") |
| 기능 분해가 빈 채 `--features` | 종료 2 | 기능을 먼저 적는다 |
| 1차 요구 문서 없음 | `check_requirement_sources` | 1차 문서를 찾아 적는다 |
| 사람 결정 필요 · 미정 | ❓ 목록 | 사람에게 묻고 `사람 결정: <답>` |
| 공통 결정이 README 와 다름 | `check_shared_decisions` | README · 기능 파일을 같게 |
| 앞 기능이 아래 · 없음 | `check_feature_depends` | 위로 옮기거나 그 문서 먼저 import |
| Claude Design 사본 없음 | `check_feature_breakdown` | `screens/<id>/` 에 저장 |
| 같은 기능 id 가 두 문서에 | `check --all` | 한 문서로 모은다 |
| 검사 실패로 import | `cmd_import` 의 검사 | 종료 1, 원장 그대로 |
| 원장에 이미 있는 id | 원장 조회 | 건너뜀(덮어쓰지 않음) |
| 보안 칸의 없는 항목(S99 등) | `feature add` 가 거부 | 종료 2, 앞서 넣은 기능은 남음 |

마지막 줄은 검사를 통과한 뒤 import 도중에 난다. 아래 예시에서 `sec-save` 만 원장에 들어가고 멈췄다.

## 실제 예시

빈 저장소(generic 프리셋)에서 메모 앱 설계 묶음을 만들었다.

```
$ harness design new memo
docs/design/memo/README.md
$ harness design check docs/design/memo
⛔ 문서 문제
   - 절이 비어 있다: ## 완성 정의
   - 절이 비어 있다: ## UX·레퍼런스
   - 절이 비어 있다: ## 범위 밖
   - 절이 비어 있다: ## 현재 상태
   - 요구 원천이 비어 있다 — 1차 요구 문서를 적는다
   - 기능 분해가 비어 있다
   - 요구 추적이 비어 있다 — 1차 문서의 요구 ID 마다 한 줄
$ harness design new memo --features
harness: README 의 기능 분해가 비어 있다 — 기능을 먼저 적는다
```

README 에 기능 둘(`memo-save`, `memo-list` — 앞 기능 `memo-save`), 사람 작업 하나, 결정 D1(사람 결정 필요)을 적은 뒤:

```
$ harness design new memo --features
docs/design/memo/memo-save.md
docs/design/memo/memo-list.md
$ harness design check docs/design/memo
⛔ 문서 문제
   - memo-save.md: 절이 비어 있다: ## 목표
   …
   - memo-save.md: 요구 R1 의 인수 기준이 비어 있다 — 끝났음을 사용자 쪽에서 확인하는 문장
   - memo-save.md: 구성 요소가 하나도 없다
   - memo-save.md: 검증 계획이 하나도 없다 (C4)
   …
❓ 사람 결정 필요
   - D1 저장 위치: 로컬 파일 / 서버
⚠️ 경고 (막지 않음)
   - memo-save.md: 안내 주석(<!-- -->)이 남아 있다 — 구현자가 이 파일을 통째로 읽으니 채운 절의 주석은 지운다
   …
```

기능 파일을 채우고(D1 은 README 와 같게 다시 적음) 결정을 바꿔 가며:

```
$ harness design import docs/design/memo
❓ 사람 결정 필요
   - D1 저장 위치: 로컬 파일 / 서버
harness: 설계 검사를 통과하지 못해 원장에 넣지 않았다. 위 문제와 사람 결정을 먼저 해결한다.
$ harness design check docs/design/memo   # README 의 D1 을 "사람 결정: 미정" 으로
⛔ 문서 문제
   - memo-save.md: 결정 D1 가 README 와 다르다 — 공통 결정은 같은 선택 · 상태로 적는다 (README: 로컬 파일 / 서버 / 사람 결정: 미정)
   - memo-list.md: 결정 D1 가 README 와 다르다 — …
❓ 사람 결정 필요
   - D1 저장 위치: 로컬 파일 / 서버
$ harness design check docs/design/memo   # README · 기능 파일 모두 "사람 결정: 로컬 파일"
✅ design check 통과 — 기능 목록으로 넘어갈 수 있다
$ harness design import docs/design/memo
➕ 설계 docs/design/memo/README.md → 기능 2개 추가 (이미 있어 건너뜀 0개) · 사람 작업 1개
```

원장에 들어간 것(`jq` 로 줄였다):

```
{"id":"memo-save","status":"pending","designDoc":"docs/design/memo/memo-save.md","decisions":[{"question":"D1 저장 위치","answer":"로컬 파일","reason":"서버는 계정이 필요하다"}],"dependsOn":null,"waitsFor":null}
{"id":"memo-list","status":"pending","designDoc":"docs/design/memo/memo-list.md","decisions":[…],"dependsOn":["memo-save"],"waitsFor":["sample-memos"]}
$ harness design import docs/design/memo   # 한 번 더
➕ 설계 docs/design/memo/README.md → 기능 0개 추가 (이미 있어 건너뜀 2개)
$ harness feature next
memo-save
```

보안 칸에 이 프로젝트에 없는 항목을 적은 묶음(`sec`)은 검사를 통과하고 import 도중에 멈췄다.

```
$ harness design check docs/design/sec
✅ design check 통과 — 기능 목록으로 넘어갈 수 있다
$ harness design import docs/design/sec
usage: paste [-s] [-d delimiters] file ...
harness: 보안 항목 S99 가 이 프로젝트의 보안 기준에 없다 (있는 것: )
$ jq -r '.features[].id' .harness/features.json
memo-save
memo-list
sec-save
```

`usage: paste …` 와 빈 "있는 것" 은 macOS 의 BSD `paste` 가 파일 인자 없이 표준 입력을 읽지 않아서다(`commands/feature/prepare.sh:16`).

## 왜 이렇게 흐르나

- **쓰는 것은 모델, 판정은 하네스.** Claude 가 문서를 쓰고, 모양(절 · 짝 · 최소 개수)은 `design check` 가 모델 없이 본다. "자세히" 를 검사할 수 있는 모양으로 바꿔야 지켜진다(T5 "배운 점").
- **사람 결정은 문제와 따로.** 문서 문제는 Claude 가 고치고, 되돌리기 어려운 결정은 사람에게 한꺼번에 묻는다(설계 기준 C2, SKILL 1A-8).
- **검사 → 검토 → 확인 → import 순서.** 기계가 잡을 것을 먼저 걸러 검토자가 판단거리에만 쓰게 한다. 이 순서를 실험으로 정한 기록은 확인하지 못함.
- **import 가 검사를 다시.** 검사를 건너뛰거나 그 뒤 고친 설계도 원장에 못 들어간다(`test_design_import_refuses_until_decisions_are_made`).
- **루프는 원장만.** 기능은 자기 기능 파일 하나를 가리키고, 구현자는 그 파일만 읽는다(T5, docs/ARCHITECTURE.md "설계에서 루프까지").
- 버림: 한 파일 설계를 하네스가 기능별로 잘라 주기 — 표 행에 기능 id 칸이 없어 기계가 가를 수 없다(T5).
- 버림: 공통 결정을 기능 파일에 쓰지 않고 README 를 지시문에 붙이기 — "이 파일만 읽는다" 가 깨진다(T5).
- 버림: 설명 글의 `(앞: …)` 을 읽어 의존으로 걸기 — 하네스 형식이 아니라 현장 관례다. 앞 기능 열을 둔다(현장 보고 J3 · O2).
- 버림: 미리 넣은 글에 표시를 달고 검사가 빼고 세기 — 표시를 지우면 검사가 속는다(T6).
