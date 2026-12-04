# 보고 B — 검증의 기준과 프롬프트 (5건)

목차: [README](README.md)

적용 환경은 보고 A 와 같다([README](README.md) 표의 A~D 줄).
근거는 커밋 메시지 · 지금 코드 · `tests/run.sh` · `docs/` 다. 찾지 못한 것은 "확인하지 못함" 으로 적었다.
반영 커밋: 79ad20e(B11~B15, 메시지에 "적용 보고의 11~15번"), 432f8d2(B15 의 전용 에이전트), 7c4cd6b(B15 의 실측). 2026-10-07 ~ 08.

## B11 — 검증자가 "확신 없으면 통과" 라서 구조 문제를 보지 않았다

**보고.** 검증 프롬프트가 "의미 위반만, 확신 없으면 통과" 라서 구조 문제를 보지 않았다.

**원인.** 79ad20e 직전 `review/protocol.md`("의미 적대자 프로토콜")의 문구다.
- "너는 그것들이 못 잡는 **의미** 위반만 본다."
- 막지 않는 것: "확신이 없는 것. **기본값은 통과다.** 근거 없는 반려가 코더를 가두는 쪽이 더 나쁘다."
- 판정은 검증자가 `approved=true|false` 로 직접 냈다.
- 0d4d862(A5)가 공통 코드 기준을 넣은 뒤에도 이 문구는 79ad20e 까지 그대로였다.

**반영.** (79ad20e)
- 반려 기준 셋: REQ(요구 위반) · REG(동작 회귀) · 기준 ID(공통 Q · 스택 K/A … · 프로젝트 P …).
- 검증자는 승인 · 반려를 말하지 않는다. 항목마다 `kept` · `violated`(파일:줄) · `na` 를 적은 대조표를 낸다.
- 하네스가 판정한다(`lib/verdict.sh`): 빠진 항목이 있거나 `violated` 가 하나라도 있으면 반려.
- 프로토콜에서 "의미 위반만" · "확신이 없으면 통과" 를 없앴다. 구조 문제는 기준 위반이라고 적었다.
- 공통 기준에 Q7(필요한 만큼만 — 과설계 금지)을 더했다.
- 대조표는 `--verdict-json` 이나 `--verdict-file` 로 낸다(79ad20e). 432f8d2 가 그 파일의 자리를 `.harness/verdicts/<ID>.json` 으로 정했다.

**왜 이렇게 고쳤나.**
- LLM 이 "승인" 이라고 말하는 것만으로는 통과하지 않게 했다. 빠진 항목은 반려라서 건너뛰지 못한다(lib/verdict.sh 머리 주석).
- 검증자의 "괜찮다" 가 아니라 항목별 근거가 모두 있는지를 본다. 빠진 항목은 확인하지 않은 것이다(docs/workflows/review.md).
- 옛 원칙 일부는 남겼다. 기준에 없는 취향 · 건드리지 않은 기존 코드 · 근거(파일:줄) 없는 의심은 반려하지 않는다(79ad20e 메시지, protocol.md 4절).
- Q7 의 이유: 이전 파일럿에서 구조 규칙을 단순 과제에 일괄 적용하자 과설계가 나와 품질이 떨어졌다(code-common.md Q7).
- 대조표를 파일로 내는 이유: 판정 파일을 작업 트리에 두면 D2 의 변경 해시 확인에 걸렸다(found-by-harness.md). 그 뒤 수 KB 대조표를 명령 한 줄에 실으면 안전 분류기에 막힌 일도 있었다(보고 J, lib/verdict.sh 주석).

**시험.** `test_review_checklist_all_kept_approves` · `test_review_checklist_violation_rejects_with_location` · `test_review_checklist_with_missing_items_rejects` · `test_review_checklist_bad_shape_rejects` · `test_review_checklist_from_file`. 커밋: 79ad20e · 432f8d2.

## B12 — 프로젝트가 쌓은 품질 기준을 넣을 자리가 없었다

**보고.** 프로젝트가 쌓은 품질 기준을 넣을 자리가 없었다.

**원인.**
- 79ad20e 직전 검증 기준은 설정 `review.commonCriteria` · `review.criteria` 에 적힌 파일만 읽었다.
- 설정에 프로젝트 경로를 적는 길은 있었다(`_criteriaAbout`). 정해진 폴더나 추가 명령은 없었다.
- 설정 설명은 "구현자에게는 내용을 주입하지 않고 볼 수 있는 명령만 알려 준다" 였다(0d4d862 의 presets/_defaults.json).

**반영.** (79ad20e)
- `.harness/criteria/*.md` 를 설정 없이 자동으로 검증 대조표와 구현 프롬프트에 넣는다.
- `harness criteria list|show|add`. `add` 는 `P<번호>` 를 자동으로 붙인다.
- 기준 파일 처리를 `lib/criteria.sh` 로 모았다.
- 그 뒤 더해진 것: 반복된 반려를 기준 제안으로(ed7bc57), `criteria remove`(eeca781), `criteria edit`(4fc3053), 비슷한 기준이 있으면 멈춤(ca93a0c).

**왜 이렇게 고쳤나.**
- 반려가 반복된 항목을 여기 쌓으면 다음 구현 · 검증에 자동으로 들어간다(commands/criteria.sh 머리 주석).
- 기준 본문을 구현 프롬프트에도 넣어 구현 프롬프트가 약 8KB(2.5천 토큰 안팎)로 늘었다. 늘어난 양은 대부분 기준 본문이다. 줄이면 반려가 늘어 재시도 비용이 더 크다고 보고 그대로 두었다(measurements.md).
- 폴더 위치 · 번호 방식을 고른 이유와 버린 방법은 확인하지 못함.

**시험.** `test_project_criteria_join_checklist_and_prompts` · `test_criteria_add_requires_title_and_rule`. 커밋: 79ad20e.

## B13 — 설계가 1차 요구 문서 없이 파생 문서만으로 됐다

**보고.** 설계가 1차 요구 문서 없이 파생 문서만으로 됐다.

**원인.** 79ad20e 직전 설계 양식(`design/templates/design.md`)의 절은 완성 정의 · 범위 밖 · 현재 상태 · 설계 결정 · 구성 요소 · 검증 계획 · 기능 분해뿐이었다. 요구 문서를 적는 절도, 요구를 기능으로 잇는 표도 없었다. `design check` 의 필수 절도 같았다(lib/design.sh `REQUIRED_SECTIONS`).

**반영.** (79ad20e)
- 설계 양식에 "요구 원천" 절: 1차 · 파생 구분, 판 · 날짜. 1차 문서를 하나 이상 반드시 적는다.
- "요구 추적" 표: 요구 ID → 구성 요소 · 기능 · 검증.
- `design check` 가 실패하는 경우: 1차 문서가 없다, 기능 · 구성 요소 · 검증으로 이어지지 않은 요구가 있다.
- `harness design trace`: 요구 추적 요약.
- 지금은 설계 묶음의 README 양식(`design-group.md`)에도 같은 두 절이 있다(1cd5b82).

**왜 이렇게 고쳤나.**
- 요구 추적 표는 "빠뜨린 요구가 없는지 이 표로 확인한다"(양식 주석).
- 다른 문서는 이 보고를 "파생 문서만 보고 설계해 요구가 빠졌다" 로 인용한다(docs/workflows/design-to-ledger.md, docs/research/autonomous-coding.md).
- 버린 방법은 확인하지 못함.

**시험.** `test_design_check_requires_primary_requirement_source` · `test_design_check_rejects_unmapped_requirement` · `test_design_trace_summarizes_coverage`. 커밋: 79ad20e.

## B14 — 루프 밖에서 메인이 서브에이전트 프롬프트를 손으로 썼다

**보고.** 루프 밖에서 메인이 서브에이전트 프롬프트를 손으로 써서 품질이 흔들렸다.

**원인.** 79ad20e 직전에는 프롬프트가 에이전트를 거쳐 전해졌고, 검증 프롬프트는 곳마다 따로 있었다.
- 스킬 2B: 메인이 `feature brief ID` 출력을 받아 구현 서브에이전트에게 "그대로 준다".
- 스킬 2B 의 검증 프롬프트는 스킬에 적힌 한 문장이었다.
- 루프는 실행기 에이전트가 받은 `feature brief` 를 구현자에게 넘겼고, 검증 프롬프트는 `workflows/feature-loop.js` 안에 따로 있었다.

**반영.** (79ad20e)
- 표준 프롬프트 `harness prompt implement|review ID`(`lib/prompts.sh`). 기능 · 설계 · 사람 결정 · 직전 실패 · 품질 기준이 자동으로 들어간다. `feature brief` 도 같은 것이다.
- 루프와 스킬은 서브에이전트에게 "이 명령을 실행하라" 한 줄만 준다.
- 요구를 많이 맡은 기능은 `design check` 가 경고한다(`design.maxRequirementsPerFeature`, 기본 6).
- 그 뒤 a3b88a2(보고 H6)부터 구현자의 한 줄은 `feature start ID` 다. `prompt implement` 는 읽기만 하고, `feature start` 는 구현 시작도 원장에 남긴다.

**왜 이렇게 고쳤나.**
- 긴 프롬프트를 다른 에이전트가 중계하지 않는다. 중계 중에 잘리거나 바뀌지 않게 하려는 것이다(lib/prompts.sh 머리 주석).
- 루프 · 스킬 · 사람이 같은 프롬프트를 쓴다(lib/prompts.sh 머리 주석).
- 경위 설명 · 사람 발언 인용 · 스펙에 이미 있는 내용은 넣지 않고, 읽을 절만 가리킨다(같은 주석).
- 요구 수를 막지 않고 경고만 하는 이유 · 6 이라는 값의 근거는 확인하지 못함.

**시험.** `test_prompt_implement_carries_everything_useful` · `test_prompt_review_is_self_contained` · `test_design_check_warns_when_feature_carries_too_many_requirements` · `test_prompt_implement_only_reads_and_start_marks`(a3b88a2). 커밋: 79ad20e.

## B15 — 서브에이전트 하나를 띄우는 비용이 컸다

**보고.** 서브에이전트 시작 비용이 컸다. 원인으로 다른 저장소의 CLAUDE.md, 켜진 플러그인 · MCP 를 들었다.

**원인.**
- 서브에이전트는 시작할 때 세션의 CLAUDE.md, 메모리, 켜진 플러그인 · MCP 의 스킬과 도구 목록을 모두 싣는다(docs/guide/agents-and-mcp.md).
- 432f8d2 전에는 하네스 전용 에이전트 정의(`agents/`)가 없었다. 루프는 명령 실행까지 기본 에이전트로 띄웠다(found-by-harness.md).
- 기능마다 구현 · 검증 에이전트를 띄우므로 이 비용이 기능 수만큼 곱해진다(같은 안내).

**반영.**
- 운용 가이드(79ad20e): 대상 저장소에서 연 세션으로 작업한다, 쓰지 않는 플러그인 · MCP 는 끈다, 서브에이전트 프롬프트는 한 줄. 처음에는 README 에 있었고 지금은 docs/guide/agents-and-mcp.md "운용 가이드" 다(f59b54e).
- 하네스 전용 에이전트 정의(432f8d2): `harness-runner`(Bash 만) · `harness-implementer` · `harness-reviewer`. 플러그인이 켜져 있으면 preflight 가 이름을 알려 주고 루프가 쓴다.
- MCP 로 화면을 봐야 하는 검증은 기본 에이전트로 띄웠다. 2026-12-02 에 Playwright MCP 만 가진 `harness-browser-reviewer` 로 나눴다(1eb9036).
- 7c4cd6b: loop run 과 스킬이 에이전트 이름을 루프 인자로 넘겨 첫 명령(preflight)부터 전용 정의를 쓴다.

**왜 이렇게 고쳤나.** 도구를 필요한 것만 가지면 켜진 플러그인 · MCP 의 스킬과 도구 목록이 실리지 않는다. 실측(플러그인 5개 · MCP 18개 환경, 빈 지시, measurements.md):

| 서브에이전트 | 시작 토큰 |
|---|---|
| 기본(general-purpose) | 21,701 |
| `harness-implementer` | 4,065 |
| `harness-reviewer` | 3,511 |

- 실제 루프(작은 기능 하나, 한 바퀴에 통과)의 서브에이전트 토큰 합계: 기본 에이전트 440,475 · 465,418, 전용 정의 208,997(7c4cd6b).
- 프로젝트 CLAUDE.md 는 전용 정의에서도 그대로 실린다(같은 측정). 다른 저장소에서 연 세션이면 그 저장소의 CLAUDE.md · 메모리가 실리므로 운용 가이드로 다룬다.
- 버린 방법은 확인하지 못함.

**시험.** `test_preflight_reports_plugin_agents_only_when_enabled`(432f8d2). 운용 가이드 문구를 보는 시험은 없음. 커밋: 79ad20e · 432f8d2 · 7c4cd6b.
