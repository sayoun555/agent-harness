# 독립 검증 — 대조표와 판정

[목차](README.md) · 기준 · 설정: [검증 안내](../guide/review.md) · 앞 단계: [게이트](gate.md) · 다음 단계: [기록](record.md) · 보안 항목: [보안 기준](security-criteria.md)

## 한 줄 요약

게이트를 통과한(verified) 기능을 구현하지 않은 검증자가 `harness prompt review ID` 로 지시문을 받아 대조표(`.harness/verdicts/ID.json`)를 쓰면, `harness feature review ID --verdict-file …` 이 빠진 항목 · 위반을 모델 없이 보고 승인(reviewed)이나 반려(pending — 사유는 다음 구현 지시문으로)를 원장에 적는다.

## 그림

**표준 모드** — 기능마다 검증자 하나, 기록 전에.

![독립 검증 — 개요](img/review.svg)

![독립 검증 — 자세히](img/review.detail.svg)

**판정 자세히** — 7단계 "대조표 판정" 안에서 무엇을 어떤 순서로 보는가.

![판정 자세히 — 개요](img/review-verdict.svg)

![판정 자세히 — 자세히](img/review-verdict.detail.svg)

**경량 모드** — 검토 전으로 기록하고 루프 끝에 한꺼번에.

![경량 모드 묶음 검증 — 개요](img/review-batch.svg)

![경량 모드 묶음 검증 — 자세히](img/review-batch.detail.svg)

그림은 `flows/review.json` · `flows/review-verdict.json` · `flows/review-batch.json` 에서 그린다(`harness flow render review`).

## 단계

1. **루프 → 검증자 띄우기** → 한 줄 지시 "prompt review ID --mode loop 를 실행하라". 화면 지시가 붙으면 화면 확인 검증자, Figma 면 Figma 검증자. `workflows/feature-loop.js:gateReviewRecord` · `reviewerOf` · `reviewPrompt`
2. **하네스 → 검증 지시문** → 기능 범위를 정하고 지금 트리를 `.harness/runs/review-start/ID` 에 남긴 뒤 프로토콜 · 기준 · 대조표 항목 · 변경 · 게이트 경고를 낸다. `lib/prompts.sh:emit_review_prompt` · `remember_review_start` · `commands/review.sh:print_context`
3. **검증자 → 코드 · 화면 확인** → 바뀐 파일을 직접 읽고, 필요하면 화면을 띄운다. 고치지 않는다. `review/protocol.md` · `agents/harness-reviewer.md`
4. **검증자 → 대조표 저장** → 모든 항목에 kept · violated · na. 루프에는 저장 여부와 요약만. `lib/prompts.sh:review_submit_rule` · `lib/verdict.sh:verdict_file_for`
5. **루프 → 제출** → `feature review ID --verdict-file …`, 저장하지 못했으면 빈 대조표. 응답을 잃으면 한 번 더. 검증자 에이전트가 죽었으면(null) 빈 대조표를 내지 않고 한 번 다시 띄우고, 또 죽으면 멈춘다(0.3.23). `workflows/feature-loop.js:submitVerdict` · `gateReviewRecord`
6. **하네스 → 상태 · 변경 확인** → 검증 중 범위 밖 부작용을 되돌리고, 게이트 뒤 범위 안이 바뀌었으면 다시 연다. `commands/feature/gate.sh:cmd_review` · `undo_review_side_effects` · `lib/record.sh:changed_since`
7. **하네스 → 대조표 판정** → 형식 → 빠진 항목 → 위반. `commands/feature/gate.sh:judge_checklist` · `lib/verdict.sh:evaluate_verdict`
8. **원장 → 기록 칸** → 기준별 결과 · 후속 과제를 trace 에, 대조표를 `lastReview` 에. `judge_checklist` · `hand_over_follow_ups`
9. **원장 → 승인 · 반려** → reviewed + 변경 지문, 또는 시도 +1 · 사유. 대조표 파일은 지운다. `approve_review` · `reject_review` · `forget_submitted_verdict`
10. **루프 → 기록으로** → approve 이거나 원장이 reviewed 면 `feature record`. `workflows/feature-loop.js:gateReviewRecord`

### 판정 자세히 — 대조표에서 승인 · 반려까지

1. **판정 → 항목 목록** → REQ · REG (+ 워크플로우 문서를 쓰는 기능이면 DOC — [워크플로우 문서 흐름](flow-docs.md)) + 범위의 기준 ID. `lib/workspaces.sh:set_feature_criteria_scope` · `lib/verdict.sh:review_checklist`
2. **판정 → 형식** → `checks[].id` · `result` 가 맞는가. `valid_verdict_shape`
3. **판정 → 빠진 항목** → 목록에 있고 대조표에 없는 ID. `missing_checklist_ids`
4. **판정 → 위반** → violated 를 "ID 위치 — 설명" 으로. 없으면 승인. `violations_text` · `evaluate_verdict`
5. **원장 · trace → 기준별 결과 · 후속 과제** → kept · violated · na, followUps 넘기기, `lastReview`. `judge_checklist` · `hand_over_follow_ups`
6. **원장 → 승인 적기** → reviewed · reviewNote · reviewedChange. `approve_review`
7. **원장 → 반려 적기** → `record_failure` → pending 또는 blocked(보관). `reject_review` · `set_aside_if_blocked`
8. **다음 구현자 → 지시문** → [직전 시도 실패] 에 반려 사유. `lib/prompts.sh:feature_brief_block`

### 경량 모드 — 루프 끝 묶음 검증

1. **하네스 → 검토 전으로 기록** → `unreviewed: true` · `recordedChange{from, to}`. `commands/feature/record.sh:cmd_record`
2. **루프 → 묶음 검증 할지** → 실행 첫머리(앞 실행이 남긴 검토 전)와 끝(이번 실행 몫). 끝은 계정 한도 · 토큰 예산 · 멈춤으로 끝났으면 다음 실행 첫머리로 미룬다 — 루프 몫으로 끝났으면 한다(현장 보고 AA1). `workflows/feature-loop.js:unreviewedIds` · `reviewBatch`
3. **루프 → 묶음 검증자 띄우기** → 검증자 하나, "prompt review --batch --mode loop". 잰 검증 문맥이 예산을 넘으면 `reviewChunk` 씩 나눠 차례로(`--ids`, context-budget R4). `batchReviewPrompt`
4. **하네스 → 묶음 지시문** → 프로토콜 한 번, 기능마다 기준 묶음 · 항목 · 기록한 diff. `lib/prompts.sh:emit_batch_review_prompt` · `commands/review.sh:print_batch_context`
5. **묶음 검증자 → 기능마다 대조표** → `.harness/verdicts/ID.json` 하나씩. `lib/prompts.sh:batch_review_header`
6. **하네스 → review-batch 판정** → 파일이 없으면 missing, 있으면 같은 대조표 판정. `commands/feature/gate.sh:cmd_review_batch` · `review_recorded`
7. **원장 → 승인** → 검토 전 표시를 지운다. `review_recorded`
8. **원장 → 반려 → 다시 열기** → pending, 코드는 기준에 둔다. `review_recorded` · `record_failure`

## 코드 단위 — 무엇을 왜

### `workflows/feature-loop.js:reviewerOf` · `reviewPrompt`

- **받는 것 · 하는 일:** 기능(`figma`, 게이트가 돌려준 워크스페이스). 그 기능에 붙는 화면 확인 지시(`hintsFor`)가 있으면 `browserReviewer`, Figma 면 `figmaReviewer`, 둘 다면 기본 에이전트, 아니면 `reviewer`. 지시문은 한 줄 + 화면 지시.
- **왜:** 구현자와 다른 에이전트가 판정한다 — LLM 심판의 자기 선호 편향(research/papers.md 의 Zheng NeurIPS'23, research/autonomous-coding.md "검증"). 도구를 필요한 것만 가진 정의는 시작 토큰이 기본 21,701 → 3,511(보고 B15), 화면 확인은 24,120 → 12,138(1eb9036). 지시문을 한 줄로 두는 것은 긴 프롬프트를 중계하면 잘리거나 바뀌어서다(보고 B14). 시험: `test_preflight_offers_browser_reviewer_only_for_its_mcp`.

### `lib/prompts.sh:emit_review_prompt` · `remember_review_start` · `commands/review.sh:print_context`

- **받는 것:** 기능 ID, `--mode standalone|loop`(기본 standalone), `--json`.
- **하는 일:** `set_feature_criteria_scope` → (verified 면) 지금 트리를 `.harness/runs/review-start/ID` 에 → 머리(일회용 표시 · 기준 바뀜 경고 · 제출 규칙) + `review.sh --context`(프로토콜 · 기준 본문 · footgun · 대조표 항목 · 기능 · 설계 · 화면 기준 · 바뀐 파일 · diff · 게이트 경고 · 실행 확인). 원장은 쓰지 않는다.
- **왜 모드:** 검증자는 자기가 루프 안인지 몰라 검증자와 루프가 두 번 제출했다 — 부르는 쪽이 정한다(보고 E8, `test_review_prompt_in_loop_mode_leaves_submission_to_loop`).
- **왜 시작 트리:** 판정 때 "검증자가 일한 사이" 를 가르는 기준이다. 상태(verified)만으로는 기간을 정할 수 없었다(T7).
- **왜 diff 를 파일에 먼저:** `git diff | head` 가 SIGPIPE 로 죽어 지시문이 통째로 비었다(보고 D3, `test_review_prompt_survives_diff_larger_than_limit`).
- **왜 "바뀐 파일 없음" 안내:** 처음 기록하는 기능의 변경이 비면(기존 코드가 이미 요구를 채운다고 본 것) diff 대신 "요구가 지금 코드에 있는지 직접 Read 해 확인하라" 를 싣는다(`print_no_change_note`). diff 가 비면 "흠잡을 변경이 없다" 로 승인하기 쉽다 — 비교 실험 r013 의 검증자가 "no code diff to fault" 로 승인했다(T23). 다시 열린 기능은 빈 변경이 정상이라 싣지 않는다. 시험: `test_already_satisfied_feature_records_without_change` · `test_light_mode_records_already_satisfied_feature`.

### `lib/prompts.sh:review_submit_rule` · `lib/verdict.sh:verdict_file_for`

- **하는 일:** 대조표 자리를 `.harness/verdicts/ID.json` 으로 정한다. loop 모드는 "저장만, 제출은 루프가", standalone 은 제출 명령까지 알려 준다.
- **왜 파일:** 수 KB 대조표를 명령 인자로 실었더니 안전 분류기에 막혀 기능이 verified 에 남았다(보고 J10). `.harness/` 는 트리 비교 밖이라 작업 트리에 둘 때처럼 "게이트 후 변경됨" 에 걸리지 않는다(found-by-harness 9). 시험: `test_review_checklist_from_file`.

### `workflows/feature-loop.js:submitVerdict`

- **하는 일:** 제출 명령을 낸다. 응답을 잃었는데(`lostReply`) 원장이 아직 verified 면 한 번 더. 그래도면 `notRecorded` 로 루프를 멈추고 사람이 낼 명령을 이유에 적는다.
- **왜 멈추나:** 루프는 pending 만 고른다. 적히지 않은 기능은 verified 로 남아 다시 고르지 않고, 다른 기능이 그 위에 쌓인다(보고 J10). 시험: workflow-sim-recovery 실행 6 `runReviewNotRecorded`.

### `commands/feature/gate.sh:cmd_review`

- **받는 것:** ID 와 `--verdict-file` · `--verdict-json`(검증자) 또는 `--approve` · `--reject --reason`(사람). `--json`.
- **하는 일:** passing + unreviewed 면 경량 경로(`review_recorded`). 아니면 verified 확인 → 소유권 → 인자 확인(대조표 · `--approve` · `--reject --reason`) → 부작용 되돌리기 → `changed_since verifiedChange` → 대조표 판정 → 표준 자리 파일 지우기.
- **왜 인자 확인이 되돌리기보다 먼저(0.3.22):** 되돌리기는 검증자가 일을 시작한 때의 기록을 한 번 쓰고 지운다. 예전에는 대조표 파일이 없어 사용 오류(2)로 끝나도 기록을 먼저 써 버려, 다시 낼 때 그 사이 부작용을 되돌리지 못했다(이 문서를 쓰며 찾음). 시험: `test_review_undoes_side_effects_of_tools_the_reviewer_ran`.
- **돌려주는 것:** 승인 · 반려 모두 종료 0(결과는 `result`), 게이트 후 변경 1, 상태 · 사용법 · 파일 없음 2.
- **왜 판정을 CLI 에:** 루프 · 스킬 · 사람이 같은 판정을 받는다. LLM 이 "승인" 이라고 말하는 것만으로는 통과하지 않는다(lib/verdict.sh 머리 주석).

### `commands/feature/gate.sh:undo_review_side_effects`

- **하는 일:** 시작 트리 파일이 있을 때만(읽고 지운다), 그 사이 **범위 밖**에서 바뀐 파일을 그때로 되돌리고 새 파일은 `.harness/runs/removed/review-ID-시각/` 로 옮긴다. 기준(기준선 · HEAD)과 같은 내용은 건드리지 않는다. 범위가 없거나 다른 기능이 진행 중이면 하지 않는다.
- **왜:** 검증자가 띄운 `next dev` 가 `tsconfig.json` include 에 줄을 더해 다른 통과 기능이 drift · 회귀로 열렸다(보고 V2). 비교를 게이트 때로 둔 첫 판은 게이트와 판정 사이에 남이 기록한 파일까지 치웠다(T7, 원장 퍼즈 시드 18). 범위 안은 되돌리지 않고 다시 연다 — 사람이 섞은 작업을 지우지 않는다. 시험: `test_review_undoes_side_effects_of_tools_the_reviewer_ran` · `test_review_keeps_files_recorded_by_others_after_its_gate`.

### `lib/record.sh:changed_since`

- **하는 일:** 원장의 지문(`verifiedChange`)과 지금 범위 안 변경의 지문이 다르면 "게이트 후 변경됨 — …" 을 낸다. `cmd_review` 는 `reopen_feature` 로 pending 에 돌린다.
- **왜:** 게이트가 본 변경 = 검토한 변경 = 기록할 변경이어야 한다(보고 D2). 검증자가 셸로 코드를 고쳐도 여기서 걸린다 — 독립성은 도구 제한이 아니라 해시가 지킨다(보고 J2). 시도 수에 세지 않는 이유의 기록은 확인하지 못함. 시험: `test_review_reopens_when_tree_changed_after_gate`.

### `commands/feature/gate.sh:judge_checklist` · `lib/verdict.sh:evaluate_verdict`

- **하는 일:** 범위를 다시 정하고 `evaluate_verdict` — 형식(`valid_verdict_shape`) → 빠진 ID(`missing_checklist_ids`) → violated(`violations_text`) 순으로 첫 문제에서 반려, 없으면 승인(사유 = summary). 형식이 맞으면 `REVIEW_CHECKS`(kept · violated · na, followUps)를 만들고 대조표 원문을 `lastReview` 에 적는다.
- **왜 같은 범위 함수:** 지시문이 보인 항목과 판정하는 항목이 같아야 한다(lib/workspaces.sh 주석). 시험: `test_review_checklist_unions_workspace_criteria`.
- **왜 빠지면 반려:** 예전 프로토콜의 "확신 없으면 통과" 는 구조 문제를 보지 않았다(보고 B11). 시험: `test_review_checklist_with_missing_items_rejects` · `test_review_checklist_bad_shape_rejects` · `test_review_checklist_violation_rejects_with_location` · `test_review_checklist_all_kept_approves`.
- **lastReview:** 대조표를 원장에 남겨 파일을 지울 수 있게 한다(lib/verdict.sh 주석). 하네스 안에서 이 칸을 읽는 코드는 찾지 못했다.

### `commands/feature/gate.sh:hand_over_follow_ups`

- **하는 일:** followUps 의 `area` 에서 id 꼴 낱말을 뽑아, 아직 통과하지 않은 다른 기능 id 면 그 기능의 `followUps` 에 붙이고 기록에 `handedTo` 를 남긴다.
- **왜:** 후속 과제가 요약 글에 묻혔고(보고 M4), 보고서에만 쌓여 다음 구현자가 몰랐다 — 5개 기능에서 15건(보고 O9). 통과한 기능에는 붙이지 않는다(다시 구현하지 않는다). 시험: `test_review_follow_ups_reach_the_named_feature` · `test_review_follow_ups_are_collected_in_report`.

### `commands/feature/gate.sh:approve_review` · `reject_review` · `forget_submitted_verdict`

- **approve:** reviewed · reviewNote · reviewedChange(지문). 기록이 다시 재서 다르면 "검토 후 변경됨"(보고 D2, `test_record_refuses_when_changed_after_review`).
- **reject:** `record_failure("리뷰 반려: …")` — 시도 3 · 같은 사유 2번이면 blocked 로 변경을 보관. 게이트 실패와 같은 한도다(보고 E4, `test_feature_reject_records_review_failure`).
- **forget:** 표준 자리의 파일로 낸 제출이면 그 파일을 지운다. 남으면 커밋 운용에서 트리가 깨끗하지 않다(보고 J10). 게이트 통과 때도 앞 시도의 파일을 지운다 — 낡은 판정이 제출되지 않게(`test_verify_clears_stale_verdict_and_missing_file_is_an_error`).

### `commands/feature/gate.sh:review_recorded` · `cmd_review_batch` · `commands/review.sh:print_batch_context`

- **하는 일:** 경량 모드에서 검토 전 기능마다 대조표 파일이 있으면 `review_recorded`(같은 `judge_checklist`), 없으면 missing. 승인은 표시만 지우고, 반려는 `record_failure` 로 다시 연다(보관 없음). 묶음 지시문은 프로토콜 한 번, 같은 기준은 "위 기준 묶음 N 과 같다", diff 는 `recordedChange` 의 from → to.
- **왜:** 기능마다 검증자를 띄우는 시간 · 사용량을 줄인다(presets/_options.json light). 기록된 코드는 되돌리지 않는다 — 뒤 기능이 그 위에 쌓였을 수 있다(보고 Z2). 검증 중 부작용 되돌리기는 이 경로에 없다(field-reports/limits.md). 기능마다 subshell 로 판정하는 이유의 기록은 확인하지 못함. 시험: `test_light_mode_records_gated_feature_and_batch_review_settles_it`, workflow-sim-recovery 실행 11 `runLightMode`.

## 갈림길

| 상황 | 어떻게 알아채나 | 다음 |
|---|---|---|
| 검증자가 저장 못 함 | `verdictWritten: false` | 빈 대조표 제출 → 반려 |
| 검증자 에이전트가 죽음(API 오류) | `agent()` 가 null | 한 번 다시 띄움. 또 죽으면 반려로 세지 않고 멈춤(verified 로 남음) |
| 제출이 두 번 막힘 | 원장이 아직 verified | 루프 멈춤(not-recorded) |
| 대조표 파일 없음 | `--verdict-file` 검사 | 종료 2, verified 그대로 |
| 게이트 뒤 범위 안 변경 | `changed_since` | pending, 시도 세지 않음 |
| 범위 밖 부작용 | 시작 트리와 비교 | 되돌림 + 보관, 판정은 계속 |
| 형식 틀림 · 빠짐 · 위반 | `evaluate_verdict` | 반려 → pending |
| 같은 반려 2번 · 시도 3번 | `record_failure` | blocked, 변경 보관 |
| 구현 뒤 기준이 바뀜 | 기준 버전 비교 | 지시문 머리에 경고 |
| 경량: 파일 없음 | review-batch | missing, 검토 전으로 남음 |

반려된 기능은 다음 바퀴의 새 구현자가 사유를 들고 다시 만든다. 막힌 기능은 사람이 원인을 본 뒤 `harness feature reset ID` 로 되돌린다.

## 실제 예시

빈 저장소(generic 프리셋)에 `src/math.js` 와 기능 `sub`(acceptance `grep -q "const sub" src/math.js`)를 두고 게이트를 통과시킨 뒤 돌렸다. 대조표는 `review --context` 의 항목으로 만들었다.

```
$ harness prompt review sub --mode loop | head -8      # 전체 179줄 · 15,016바이트
[기능 sub · 시도 1 · 검증 전용] 이 지시 하나만 처리하고 끝낸다. 끝난 뒤 후속 지시를 받지 않는다.
…
너는 기능 sub 을 구현하지 않은 독립 검증자다. 파일을 고치거나 커밋하지 않는다.
아래 프로토콜·기준·대조표 항목·변경을 읽고, 바뀐 파일은 직접 열어 확인한 뒤 대조표를 낸다.
대조표 JSON 을 .harness/verdicts/sub.json 에 저장한다
(작업 트리의 다른 곳에 파일을 만들면 "게이트 후 변경됨" 으로 반려된다).
제출은 루프가 그 파일로 한다 — feature review 를 직접 실행하지 않는다(두 번 제출된다). 결과로는 저장했는지와 한 줄 요약만 돌려준다.
$ harness prompt review sub --mode loop | sed -n '/^## 대조표 항목/,/^$/p'
## 대조표 항목 (전부 채운다: kept · violated · na)
- REQ: 요구 위반 없음 (기능 설명·acceptance·설계 결정·요구 원천)
- REG: 기존 동작 회귀 없음
- Q1: 정석으로 해결한다 — 땜빵 금지
…
- Q9: 함수는 한 가지 일만, 분기는 얕게
$ harness feature review sub --verdict-json '{"checks":[{"id":"REQ","result":"kept","note":"빼기 추가"}],"summary":"승인"}'
↩️ review sub: 반려 → pending
$ harness feature show sub --fields status,attempts,repeats,lastFailure
{"status":"pending","attempts":1,"repeats":1,"lastFailure":"리뷰 반려: 검증 대조표에 빠진 항목: REG, Q1, Q2, Q3, Q4, Q5, Q6, Q7, Q8, Q9"}
```

다시 verify 한 뒤 Q8 을 violated 로 적은 파일로 내면 위치와 고칠 방법이 사유가 되고, 다음 구현 지시문에 실린다. 파일은 지워진다.

```
$ harness feature review sub --verdict-file .harness/verdicts/sub.json --json
{"id":"sub","result":"reject","status":"pending","attempts":2,"reason":"리뷰 반려: Q8 src/math.js:2 — a, b 가 무엇인지 이름이 말하지 않음 — minuend, subtrahend 로","detail":""}
$ harness feature brief sub | grep '직전 시도'
[직전 시도 실패 — 이번에 반드시 해결한다. 그 자리를 막는 수정이 아니라 원인을 구조로 해결한다] 리뷰 반려: Q8 src/math.js:2 — …
```

고치고 모든 항목을 채우면(Q3 은 na):

```
$ harness feature review sub --verdict-file .harness/verdicts/sub.json
✅ review sub: 승인 → reviewed (다음: record)
$ tail -1 .harness/trace.jsonl
{"ts":"…","event":"review","feature":"sub","result":"approve","reason":"빼기 추가, 이름 고침","kept":["REQ","REG","Q1","Q2","Q4","Q5","Q6","Q7","Q8","Q9"],"violated":[],"na":["Q3"]}
```

게이트 뒤 파일을 고치거나, 대조표 없이 내거나, 옛 모양으로 내면:

```
$ harness feature review mul --verdict-file .harness/verdicts/mul.json   # verify 뒤 src/math.js 를 고침
↩️ review mul: 게이트 후 변경됨 — 게이트 때 본 변경과 지금 트리가 다르다 → pending
$ harness feature review mul --verdict-file .harness/verdicts/mul.json   # 다시 verify, 파일은 쓰지 않음
harness: 대조표 파일이 없다: .harness/verdicts/mul.json — 검증자가 저장하지 않았다
$ harness feature review mul --verdict-json '{"approved": true}' --json
{"id":"mul","result":"reject","status":"pending","attempts":1,"reason":"리뷰 반려: 검증 대조표 형식이 틀렸다 (checks[].id · result=kept|violated|na)","detail":""}
```

커밋 없는 운용(범위 `src/x.js`)에서 지시문을 받아 간 뒤 dev 서버가 한 일처럼 `tsconfig.json` 을 고치고 `.next-check/` 를 만들었다:

```
$ harness feature review x --verdict-file .harness/verdicts/x.json
↩️ review x: 검증 중 바뀐 파일 2개를 게이트 때로 되돌렸다(검증하며 띄운 도구의 부작용): .next-check/out.txt,tsconfig.json — 바뀐 내용은 .harness/runs/removed/review-x-20261208T102611Z
✅ review x: 승인 → reviewed (다음: record)
```

경량 모드(`harness options on light`)에서 `sub` · `mul` 을 `feature record` 로 기록한 뒤(`✅ record sub → passing (cf173cf · 검토 전)`), 묶음 지시문은 기능 둘에 16,207바이트였다. `mul` 만 REQ 위반으로 냈다:

```
$ harness feature review-batch
sub: approve — 빼기 확인
mul: reject — 리뷰 반려: REQ src/math.js:3 — 설명은 곱하기인데 0 을 곱하는 경우 시험이 없다
$ harness feature show mul --fields status,attempts,unreviewed,lastFailure
{"status":"pending","attempts":1,"unreviewed":null,"lastFailure":"리뷰 반려(기록 뒤 검증): REQ src/math.js:3 — 설명은 곱하기인데 0 을 곱하는 경우 시험이 없다"}
$ harness feature review-batch --json   # 대조표 없이 기록된 div 하나
{"result":"ok","reviews":[{"id":"div","result":"missing"}]}
```

## 왜 이렇게 흐르나

- **판정은 하네스가, 근거는 검증자가.** 검증자는 항목마다 근거를 적고, 승인 · 반려는 모델 없이 정한다. "괜찮다" 는 말이 아니라 빠진 항목이 없는지를 본다(보고 B11).
- **지시문 · 판정이 같은 범위 함수.** 구현 지시문 · 검증 지시문 · 판정이 모두 `set_feature_criteria_scope` 를 부른다. 그래서 워크스페이스 · 보안 대상에 따라 항목이 달라져도 셋이 어긋나지 않는다.
- **제출 전에 트리부터 본다.** 판정은 게이트가 본 그 코드의 것이어야 한다. 그래서 대조표를 읽기 전에 부작용을 되돌리고 지문을 잰다(보고 D2 · V2).
- **대조표는 파일, 결과는 원장.** 명령 인자는 분류기에 막혔고(보고 J10), 파일은 제출 뒤 지운다. 남는 것은 원장 · trace 다.
- **경량 모드는 같은 판정을 늦게.** 검증 시점만 루프 끝으로 옮기고 판정 규칙은 같다. 대가는 반려될 기능 위에 뒤 기능이 쌓일 수 있다는 것이다(docs/guide/loop.md).
- 버림: 검증자가 `approved: true` 로 직접 판정 — "확신 없으면 통과" 로 구조 문제를 놓쳤다(보고 B11).
- 버림: 대조표를 결과로 돌려받아 명령 인자로 제출 — 안전 분류기에 막혔다(보고 J10).
- 버림: 루프가 verified 도 다시 고르기 — 멈추고 남은 파일로 제출하면 된다(보고 J10).
- 버림: 검증자를 기본 에이전트로 바꾸지 않기 — 독립성은 도구 제한이 아니라 지문이 지킨다(보고 J2).
- 버림: 부작용을 경고만 하기 · 검증자 셸을 샌드박스로 막기 — 치울 사람이 루프에 없고, 서버는 빌드 폴더를 써야 한다(T7).
