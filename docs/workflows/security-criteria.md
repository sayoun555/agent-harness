# 보안 기준 — 필요한 기능에만

[목차](README.md) · 설계: [design/security-criteria.md](../design/security-criteria.md) · 안내: [guide/review.md](../guide/review.md) · 판정: [독립 검증](review.md)

## 한 줄 요약

설계의 보안 칸 · 사람의 `--security` · 게이트의 안전망이 기능을 보안 대상으로 표시하면, 그 기능에만 고른 보안 항목(S1~S10)과 보안 시험이 구현 지시문 · 검증 지시문 · 대조표에 붙고, 다른 기능의 지시문은 한 바이트도 바뀌지 않는다.

## 그림

**표시에서 판정까지** — 누가 표시하고, 어디서 기준이 붙고, 어디서 판정되는가.

![보안 기준 — 개요](img/security-criteria.svg)

![보안 기준 — 자세히](img/security-criteria.detail.svg)

**게이트 안전망** — 7단계 안에서 무엇을 보고 표시하는가.

![보안 안전망 — 개요](img/security-criteria-safety-net.svg)

![보안 안전망 — 자세히](img/security-criteria-safety-net.detail.svg)

그림은 `flows/security-criteria.json` · `flows/security-criteria-safety-net.json` 에서 그린다(`harness flow render security-criteria`).

## 단계

1. **설계 · 사람 → 보안 칸 · `--security`** → `S2, S4 — 남의 기록을 고친다`, 항목을 빼면 그 스택의 S 모두. `skills/harness/SKILL.md` · `design/templates/design-group.md`
2. **하네스 → 표시 읽기** → 항목 · 이유로 나누고 항목이 보안 기준에 있는지 본다. `commands/feature/prepare.sh:security_json` · `lib/criteria.sh:security_criterion_ids` · `commands/design.sh:cmd_import`
3. **원장 → security** → add 는 적고, edit 는 받은 판정을 무효로. `commands/feature/prepare.sh:cmd_add` · `commands/feature/manage.sh:cmd_edit` · `reopen_for_new_definition`
4. **하네스 → 기능 범위 정하기** → `CRITERIA_SECURITY`(yes · no · all) · `CRITERIA_SECURITY_ITEMS`. `lib/workspaces.sh:set_feature_criteria_scope` · `set_feature_security_scope`
5. **하네스 → 기준 조립** → 고른 항목만 담은 사본 · 파일 전체 · 없음. `lib/criteria.sh:review_criteria_files` · `security_items_files`
6. **구현자 → 구현 지시문** → `[보안 대상]` 절 + 고른 기준, 새로 만든 것에만 보안 시험. `lib/prompts.sh:feature_brief_block`
7. **하네스 → 게이트 안전망** → 표시 없이 보안 파일을 바꿨으면 표시. `commands/feature/gate.sh:mark_security_by_risk`
8. **검증자 → 검증 지시문 · 대조표** → S 항목, 구현 뒤 늘었으면 경고. `lib/prompts.sh:emit_review_prompt` · `lib/verdict.sh:review_checklist` · `criteria_change_notice`
9. **하네스 → 판정** → S 항목이 빠지거나 위반이면 반려. `commands/feature/gate.sh:judge_checklist`

### 보안 안전망 — 게이트 통과 때

1. **게이트 → 이미 표시?** → 있으면 그대로. `commands/feature/gate.sh:cmd_verify` · `lib/workspaces.sh:feature_security_state`
2. **게이트 → 볼 파일** → 범위, 없으면 바뀐 파일(삭제 제외). `mark_security_by_risk` · `lib/changes.sh:changed_files`
3. **게이트 → 보안 글롭 맞추기** → `review.securityGlobs`, 워크스페이스면 파일마다 그 설정. `lib/risk.sh:security_changed_files` · `changed_files_matching`
4. **원장 → 표시 · 알림** → `{by: "보안 파일", reason: 파일들}`, 🔒 한 줄. `mark_security_by_risk`
5. **게이트 → 기준 바뀜 경고** → 구현 때 기준 버전과 다르면 늘어난 항목을 알린다. `cmd_verify` · `lib/prompts.sh:criteria_change_notice`
6. **검증자 → 검증 지시문** → 같은 경고 + S 항목. `lib/prompts.sh:review_prompt_header` · `lib/verdict.sh:review_checklist`

## 코드 단위 — 무엇을 왜

### `commands/feature/prepare.sh:security_json`

- **받는 것:** `--security` 값(`S2, S4 — 이유` 또는 `이유`), 표시한 쪽(`설계` · `사람`, 기본 사람).
- **하는 일:** 정규식 `^(S숫자(, S숫자)*) (—|-) (이유)$` 이면 항목과 이유로 나눈다. 항목마다 `security_criterion_ids` 에 있는지 보고, 없으면 사용 오류(2). 이유가 비면 사용 오류.
- **돌려주는 것:** `{by, reason}` + 항목이 있으면 `items`.
- **왜 이유가 필수:** 왜 보안 대상인지가 검증자의 판단 근거다(함수 머리 주석). 시험: `test_security_criteria_only_for_marked_features`(빈 이유 → 2).
- **왜 항목:** 쓰지 않는 항목의 기준 · 시험을 싣지 않는다 — 사용자 "같은 테스트를 반복할 필요는 없잖아"(R5, 설계 결정 D6). 시험: `test_security_items_limit_criteria`.

### `lib/criteria.sh:security_criterion_ids`

- **하는 일:** 기준 범위를 비운 subshell 에서 `review.securityCriteria` 파일의 `## S숫자.` 제목 ID 를 모두 낸다.
- **왜 범위를 비우나:** 표시를 받는 때는 기능 범위가 정해지기 전이다. 프로젝트에 있는 보안 항목 전부와 맞춰 본다(함수 주석 "기능 범위와 상관없이 있는 것 모두").

### `commands/design.sh:cmd_import` · `commands/feature/manage.sh:cmd_edit`

- **import:** 기능 분해 표의 "보안" 칸이 `-` 나 빈 칸이 아니면 `feature add --security 칸 --security-by 설계` 로 넘긴다. 시험: `test_design_import_carries_security_column`.
- **edit:** `--security ''` 는 지우고, 값이면 `security_json` 을 거친다. verified · reviewed 면 `reopen_for_new_definition` 으로 pending.
- **왜 판정 무효:** 표시가 바뀌면 대조표 항목이 바뀐다 — 받은 판정의 근거가 사라진다(설계 결정 D4). 시험: `test_security_mark_edit_reopens`.

### `lib/workspaces.sh:set_feature_criteria_scope` · `set_feature_security_scope` · `feature_security_state`

- **하는 일:** 기능의 워크스페이스로 기준 범위를 정하고, 원장 `security` 가 있으면 `CRITERIA_SECURITY=yes`, 없으면 `no`, 고른 항목을 `CRITERIA_SECURITY_ITEMS` 에 둔다. 기능 없이 부르면 기본값 `all` 그대로다.
- **부르는 곳:** 구현 지시문(`emit_implement_prompt`) · 검증 지시문(`emit_review_prompt`, `review.sh --context`) · 묶음 지시문(`print_batch_context`) · 판정(`judge_checklist`). 게이트 통과 뒤(`cmd_verify`)에는 안전망이 표시를 바꿨을 수 있어 `set_criteria_scope` · `set_feature_security_scope` 를 다시 부르고 경고를 낸다.
- **왜 한 함수:** 같은 기능에 대해 셋이 같은 기준 목록을 봐야 대조표가 어긋나지 않는다 — 설계 문서의 불변식. 시험: `test_security_criteria_only_for_marked_features` 가 판정까지 본다.

### `lib/criteria.sh:review_criteria_files`

- **하는 일:** `review.commonCriteria` → `review.criteria` → 보안 기준 → `.harness/criteria/*.md`. 보안 기준은 `yes` + 항목이면 사본, `yes` 면 파일 전체, `all` 이면 전체, `no` 면 없음.
- **돌려주는 것:** 파일 경로 목록. 구현 지시문 본문 · 대조표 항목(`criterion_index`) · 기준 버전(`criteria_version`)이 모두 이 목록에서 나온다.
- **왜 기능에만:** 사용자 "보안이 필요한 기능만 보안 테스트가 들어가야지"(R2), "기본 토큰량 늘어?"(R3). 모두에 붙이면 지시문마다 약 1,500~1,800 토큰이 는다(설계 문서 버린 선택지 · 확인 결과).
- **왜 `all` 이면 보이나:** `criteria list` 가 있는 기준을 숨기면 사람이 모른다(설계 결정 D5).

### `lib/criteria.sh:security_items_files`

- **하는 일:** 보안 기준 파일마다 머리(원칙 · 공용 장치 문구)와 고른 항목의 절만 남긴 사본을 `.harness/runs/criteria/<파일>.<항목-항목>.md` 에 쓴다. 고른 항목이 그 파일에 없으면 사본을 목록에 넣지 않는다.
- **왜 사본:** 같은 항목이면 같은 내용이라 기준 버전 해시가 흔들리지 않는다(함수 주석). 실측: 항목 둘(S2 · S4) +932 토큰, 서버 모두 +1,813(설계 문서 확인 결과).

### `lib/prompts.sh:feature_brief_block` (보안 대상 절)

- **하는 일:** `security` 가 있으면 `[보안 대상] 이유 (표시: by · 항목: …)` 와 두 줄 — "확인 방법의 보안 시험을 이 기능이 새로 만든 경로 · 입력 · 저장에 대해 쓴다", "이미 있는 공용 장치는 거치는지만 시험한다".
- **왜:** 인증 필터 같은 장치는 만든 기능이 한 번 시험한다. 쓰는 기능마다 다시 쓰면 같은 시험이 쌓인다(설계 결정 D7). 보안 기준 파일 머리도 검증자에게 같은 말을 한다 — 공용 장치의 시험이 없다는 이유로 반려하지 않는다.

### `commands/feature/gate.sh:mark_security_by_risk`

- **받는 것:** 기능 ID, json 모드. `cmd_verify` 가 통과를 적은 뒤 부른다(`SCOPE` 는 게이트가 정한 것).
- **하는 일:** 이미 `security` 가 있으면 끝. 아니면 `security_changed_files` 로 보안 파일을 찾아 `{by: "보안 파일", reason: "a, b"}` 로 적고 🔒 한 줄을 낸다(--json 이면 stderr).
- **왜:** 설계가 보안 칸을 빠뜨려도 인증 · 결제 변경은 보안 기준으로 검증받는다(R4, 함수 머리 주석). 항목을 고르지 않는 이유의 기록은 확인하지 못함. 시험: `test_gate_marks_security_when_risky_files_change`.

### `lib/risk.sh:security_changed_files` · `changed_files_matching`

- **하는 일:** 바뀐 파일(또는 범위)마다 그 파일의 설정(워크스페이스면 그 워크스페이스)의 `review.securityGlobs` 로 맞춘다. 워크스페이스 기준 경로 → 저장소 기준 경로 순서다(파일 머리 주석).
- **왜 `securityGlobs` 를 따로:** 처음에는 사람 승인용 `approval.riskGlobs` 를 썼다. 그 목록에는 마이그레이션(flyway · liquibase · alembic)처럼 되돌리기 어려울 뿐 보안과 무관한 것이 있어 스키마만 바꾸는 기능까지 보안 대상이 됐다(설계 문서 "위험 파일 안전망", 사용자 지적 "보안 조건이 뭐야"). 시험이 `src/migration_1.sql` 은 표시하지 않음을 본다.

### `lib/prompts.sh:criteria_change_notice`

- **하는 일:** 구현을 시작할 때(`feature start`) 남긴 기준 버전 · 항목과 지금을 비교해, 다르면 "구현 뒤에 추가된 항목: …" 한 단락. 게이트 통과 출력(--json 이 아닐 때)과 검증 지시문 머리에 쓴다.
- **왜:** 안전망이 표시하면 구현자는 그 항목을 모르고 구현한 뒤다. 검증자가 그 항목을 특히 본다. 시험: `test_review_warns_when_criteria_changed_after_implementation`.

## 갈림길

| 상황 | 어떻게 알아채나 | 다음 |
|---|---|---|
| 없는 항목(`S99`) | `security_json` | 종료 2, 원장에 넣지 않음 |
| 이유가 빔 | `security_json` | 종료 2 |
| 판정 받은 기능의 표시를 바꿈 | `cmd_edit` | pending, 게이트부터 |
| 스택에 보안 기준이 없음 | `review.securityCriteria` 가 빔 | 표시돼도 기본 기준만 |
| 보안 글롭에 안 걸림(마이그레이션 등) | `security_changed_files` 빈 출력 | 표시 안 함, 승인 대기는 따로 |
| 구현 뒤 안전망이 표시 | 기준 버전 비교 | 게이트 출력 · 검증 지시문에 경고 |
| 대조표에 S 항목 빠짐 | `missing_checklist_ids` | 반려 → pending |

android · unreal · generic 프리셋은 `review.securityCriteria` 가 비어 있다. 서버 · 웹과 항목이 달라(내보낸 컴포넌트 · 저장소 · 네트워크 설정) 필요해지면 만든다(설계 문서 버린 선택지).

## 실제 예시

generic 프리셋 저장소에 python 프리셋과 같은 보안 설정을 넣었다: `review.securityCriteria = ["security-backend.md"]`, `review.securityGlobs = ["*auth*","*security*","*permission*","*payment*"]`, 비교용으로 `approval.riskGlobs = ["*migration*"]`. 보안과 무관한 기능 `plain` 의 구현 지시문은 설정 전후로 같다.

```
$ harness prompt implement plain > before.txt   # 보안 설정 전 · 후
$ wc -c before.txt after.txt
   10560 before.txt
   10560 after.txt
$ cmp before.txt after.txt && echo 같다
같다
```

표시와 항목 고르기:

```
$ harness feature add --id edit-record --desc "기록 고치기" --acceptance true --security "S2, S4 — 남의 기록을 고친다"
➕ 기능 추가: edit-record
$ harness feature add --id x --desc x --acceptance true --security "S99 — 없는 항목"
usage: paste [-s] [-d delimiters] file ...
harness: 보안 항목 S99 가 이 프로젝트의 보안 기준에 없다 (있는 것: )
$ harness feature add --id y --desc y --acceptance true --security ""
harness: 보안 대상의 이유를 적는다 (예: --security 'S2, S4 — 남의 기록을 고친다', 항목을 빼면 그 스택의 보안 항목 모두)
$ harness feature add --id all --desc "로그인" --acceptance true --security "인증 — 비밀번호 · 세션"
$ jq -c '.features[] | {id, security}' .harness/features.json
{"id":"plain","security":null}
{"id":"edit-record","security":{"by":"사람","reason":"남의 기록을 고친다","items":["S2","S4"]}}
{"id":"all","security":{"by":"사람","reason":"인증 — 비밀번호 · 세션"}}
```

`S99` 줄의 "있는 것:" 이 빈 것은 macOS 의 BSD `paste` 가 `-` 없이 stdin 을 읽지 않아서다(결함 — `security_json` 의 `paste -sd ' '`). 종료 코드 2 로 멈추는 것은 맞다.

구현 지시문 크기는 `plain` 10,560 · `edit-record`(S2 · S4) 13,217 · `all`(S1~S6) 15,413바이트다. `edit-record` 에는 이렇게 붙는다:

```
[보안 대상] 남의 기록을 고친다 (표시: 사람 · 항목: S2, S4)
- 아래 품질 기준의 보안 항목(S…)을 지킨다. 각 항목의 확인 방법에 적힌 보안 시험을 이 기능이 새로 만든 경로 · 입력 · 저장에 대해 쓴다 — 검증자가 시험이 있는지와 통과하는지를 본다.
- 이미 있는 공용 장치(인증 필터 · 입력 검증기 · CSRF 미들웨어 등, 다른 기능이 만들고 시험한 것)를 쓰기만 하면 그 장치의 시험은 다시 쓰지 않는다. 이 기능의 경로가 그 장치를 거치는지만 시험한다.
…
# 보안 기준 — 서버 (보안 대상 기능에만)
…
## S2. 남의 자원에 닿지 못한다 (객체 수준 인가)
## S4. 입력은 서버에서 검증하고 받을 필드를 정한다
$ ls .harness/runs/criteria/
security-backend.S2-S4.md
$ harness prompt review edit-record | sed -n '/^## 대조표 항목/,/^$/p' | tail -3
- S2: 남의 자원에 닿지 못한다 (객체 수준 인가)
- S4: 입력은 서버에서 검증하고 받을 필드를 정한다

```

안전망 — 표시 없는 `pay` 를 `feature start` 로 시작해 `src/payment.js` 를 만들고, `mig` 는 `src/migration_1.sql` 만 만들었다:

```
$ harness feature verify pay
✅ verify pay: 통과 → verified (다음: 독립 검증)
🔒 pay: 보안 파일(src/payment.js)을 바꿔 보안 대상으로 표시했다 — 검증 대조표에 보안 기준이 들어간다
⚠️ 구현 시점의 기준(9064c2f6026b)과 지금 기준(480b134aad72)이 다르다. 구현 뒤에 추가된 항목: S1, S2, S3, S4, S5, S6 — 구현자는 이 항목을 모르고 구현했다. 대조표에서 특히 본다.
$ harness feature verify mig
✅ verify mig: 통과 → verified (다음: 독립 검증)
$ jq -c '.features[] | select(.id=="mig") | .security' .harness/features.json
null
$ harness risk
🔐 risk: 사람 승인이 필요한 변경
   src/migration_1.sql
```

표시를 바꾸면 받은 판정이 무효가 되고, S 항목을 뺀 대조표는 반려된다:

```
$ harness feature edit mig --security "S4 — 스키마 입력 검증"
✏️ edit mig: 보안 → pending
$ harness feature review edit-record --verdict-file .harness/verdicts/edit-record.json   # REQ · REG · Q1~Q9 만 채움
↩️ review edit-record: 반려 → pending
$ harness feature show edit-record --fields status,attempts,lastFailure
{"status":"pending","attempts":1,"lastFailure":"리뷰 반려: 검증 대조표에 빠진 항목: S2, S4"}
```

## 왜 이렇게 흐르나

- **표시는 원장 한 칸, 붙이는 곳은 범위 함수 하나.** 표시하는 길이 셋(설계 · 사람 · 안전망)이어도 결과는 `security` 한 칸이다. 그 칸을 읽는 곳은 `set_feature_criteria_scope` 하나라 구현 · 검증 · 판정이 같은 항목을 본다.
- **설계가 먼저, 안전망은 뒤.** 설계에서 표시해야 구현자가 보안 기준을 받고 시험을 쓴다. 안전망은 바뀐 파일이 정해진 게이트 통과 때만 돌 수 있으니, 그때는 구현 뒤다 — 그래서 경고로 검증자에게 넘긴다(SKILL.md).
- **고른 항목만, 새로 만든 것만.** 사용자 요구 R5 와 실측(+932 대 +1,813 토큰)이 근거다.
- **무관한 기능은 바이트까지 그대로.** 시험이 지시문 문자열 전체를 비교한다(`test_security_criteria_only_for_marked_features`).
- 버림: 모든 기능에 보안 기준 — 지시문마다 약 1,500 토큰(기준 하나 251 토큰 실측), 사용자 요구 R2.
- 버림: 보안 항목 하나로 묶기 — 어느 점을 어겼는지가 note 에만 남는다(설계 결정 D2).
- 버림: 파일 이름 · 키워드로 자동 판단 — 이름이 보안을 말해 주지 않는다(예: `account.ts`).
- 버림: 안전망에 `approval.riskGlobs` — 마이그레이션까지 보안 대상이 됐다.
- 버림: npm audit · gitleaks 같은 도구 — 기능이 아니라 프로젝트 단위 검사라 이 설계 밖이다.
