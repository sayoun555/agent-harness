# Claude Design 화면

[목차](README.md) · 설계: [design/claude-design.md](../design/claude-design.md) · 시험 기록: [research/claude-design.md](../research/claude-design.md) · 현장 보고: [Y](../field-reports/Y-claude-design.md)

## 한 줄 요약

Figma 가 없는 화면은 설계 세션의 Claude 가 Claude Design 으로 만들고 사람은 고르기만 한다. 고른 화면의 파일 사본을 저장소 `screens/<기능 id>/` 에 두고 원장에 링크와 사본 폴더를 붙이면, 루프의 구현자는 그 사본을 `Read` 로 읽어 만들고 검증자는 사본과 대조한다.

## 그림

**전체 흐름** — 설계 세션에서 만들고 고른 화면이 사본으로 저장소에 들어가 루프까지 가는 길.

![Claude Design 화면 — 개요](img/claude-design.svg)

![Claude Design 화면 — 자세히](img/claude-design.detail.svg)

**사본을 원장에 붙이기** — `feature add · edit · design import` 가 링크 · 사본 폴더를 검사하는 순서.

![사본을 원장에 붙이기 — 개요](img/claude-design-attach.svg)

![사본을 원장에 붙이기 — 자세히](img/claude-design-attach.detail.svg)

**루프가 사본을 받는 길** — 구현 지시문 · 검증 문맥에 사본이 실리는 곳.

![루프가 사본을 받는 길 — 개요](img/claude-design-loop.svg)

![루프가 사본을 받는 길 — 자세히](img/claude-design-loop.detail.svg)

그림은 `flows/claude-design.json` · `flows/claude-design-attach.json` · `flows/claude-design-loop.json` 에서 그린다(`harness flow render claude-design`).

## 단계

1. **설계 세션의 Claude → 화면 만들기** → 만들 화면 목록을 한 번 확인받고, Artifact 도구로 Design 결과물을 만든다(브리프: 설명 · 상태 · 팔레트). `skills/harness/SKILL.md` · `lib/criteria.sh:print_design_references`
2. **Claude Design → 결과물 · 링크** → 본인만 여는 `https://claude.ai/artifact/…`. 파일 48개 중 화면 내용은 `*.dc.html` · `canvas.json` 둘. (하네스 밖)
3. **사람 → 고르기 · 고칠 점** → 고칠 점은 말로 전하고 1단계로 돌아간다. (사람)
4. **설계 세션의 Claude → 사본 저장** → 화면 · 캔버스 파일만 `screens/<id>/` 에 바이트 그대로, 화면 칸에 링크. `skills/harness/SKILL.md`
5. **하네스 → design check** → Claude Design 링크인데 사본 폴더가 비면 실패(종료 1). `lib/design.sh:check_feature_breakdown`
6. **하네스 → design import** → `feature add --claude-design` 으로 원장에 `claudeDesign {link, screens}`. `commands/design.sh:cmd_import` · `screen_flag`
7. **루프 구현자 → 사본 읽고 만들기** → 지시문의 사본 목록을 `Read` 로 읽는다. 원본은 열지 않는다. `lib/prompts.sh:feature_brief_block`
8. **루프 검증자 → 사본과 대조** → 사본 · 스크린샷 · 화면 확인 MCP 와 구현을 견준다. `commands/review.sh:print_claude_design_reference`

### 사본을 원장에 붙이기 — feature add · edit · design import

1. **부르는 쪽 → 붙이기 명령** → `--claude-design 링크 [--screens 폴더]`. `--screens` 만 주면 멈춘다. `commands/feature/prepare.sh:cmd_add` · `commands/feature/manage.sh:cmd_edit`
2. **하네스 → 화면 기준은 하나** → add 는 `--figma` 와 함께면 멈춘다. edit 는 고친 뒤의 모양으로 본다. `cmd_add` · `cmd_edit`
3. **하네스 → 링크 모양** → `claude.ai/(code/)artifact/<id>` 가 아니면 멈춘다. `lib/screens.sh:is_claude_design_link`
4. **하네스 → 사본 폴더 정하기** → `--screens`, 없으면 설계 문서 옆 `screens/<id>`. `lib/screens.sh:claude_design_json`
5. **하네스 → 프로젝트 안인가** → 절대 경로는 상대로 바꾸고, 밖이면 멈춘다. `claude_design_json` · `lib/features.sh:project_relative_path`
6. **하네스 → 사본 파일이 있나** → 일반 파일이 없으면 "사본이 없다". `lib/screens.sh:screen_files`
7. **원장 → 적기 · 판정 무효** → `{link, screens}`. edit 이면 verified · reviewed 를 pending 으로. `commands/feature/manage.sh:reopen_for_new_definition`

### 루프가 사본을 받는 길 — 구현 지시문 · 검증 문맥

1. **루프 → 구현자 띄우기** → "먼저 `feature start ID` 를 실행하라" 한 줄. 기본 구현자 그대로. `workflows/feature-loop.js:implementPrompt` · `implementerOf`
2. **하네스 → 사본 목록 다시 읽기** → 원장의 사본 폴더를 그 자리에서 훑는다. `lib/screens.sh:screens_list_text`
3. **하네스 → 지시문 절 붙이기** → 사본 목록과 만드는 법. 목록이 비면 판단 요청 문구. `lib/prompts.sh:feature_brief_block`
4. **구현자 → Read 로 읽고 만들기** → 샌드박스여도 같다. `commands/feature/manage.sh:cmd_start` · `lib/prompts.sh:emit_implement_prompt`
5. **하네스 → 게이트** → Claude Design 만의 검사는 없다. `commands/feature/gate.sh:cmd_verify`
6. **루프 → 검증자 띄우기** → "먼저 `prompt review ID --mode loop`". `workflows/feature-loop.js:reviewPrompt` · `reviewerOf`
7. **하네스 → 검증 문맥 절** → 사본 목록 · 대조 기준. 목록이 비면 violated. `commands/review.sh:print_claude_design_reference`
8. **검증자 → 대조 · 대조표** → REQ 를 kept · violated 로, 판정은 하네스가. `lib/verdict.sh:evaluate_verdict`

## 코드 단위 — 무엇을 왜

### `skills/harness/SKILL.md` (설계 단계 안내)

- **하는 일:** 설계 세션의 Claude 에게 지시한다. 화면 칸이 있는 기능에 Figma 가 없으면 화면 목록을 한 번 확인받고, Artifact 도구로 만들고, 사람에게 고르게 하고, 화면 · 캔버스 파일만 `screens/<기능 id>/` 에 바이트 그대로 저장하라고 한다. 도구가 없으면(SDK 세션 · `/config` 의 Artifacts 꺼짐 · 조직 정책) 사람에게 말하고 팔레트 길로 간다.
- **왜 Claude 가 만드나:** 사용자: "클로드 디자인을 왜 사람이 해?"(설계 R2 · D6). 처음 세션은 `DesignSync` 도구 설명 한 줄만 보고 "사람이 할 일" 이라고 답했다. 시험하니 사람 없는 실행에서도 `/design` 이 결과물을 만들었다(research §2, 현장 보고 Y1).
- **왜 고정 파일을 빼나:** 결과물 48개 중 46개가 Design 유형의 고정 파일이고 모든 디자인에 같다. 화면 내용은 `project/Main.dc.html`(2,294바이트) · `project/canvas.json`(294바이트) 둘이다(research "사본을 저장할 수 있는가").
- **확인하지 못함:** 화면 목록을 "한 번 확인받는" 이유를 적은 기록은 찾지 못했다. 시험 기록상 결과물 하나에 36.5초 · 0.25달러가 들었다는 사실만 있다.

### `lib/screens.sh:is_claude_design_link`

- **받는 것 · 돌려주는 것:** 문자열 → 0(Claude Design 링크) · 1.
- **하는 일:** `^https://claude\.ai/(code/)?artifact/[^[:space:]?#/]+/?$` 에 맞는지 본다.
- **왜:** 화면 칸 하나에서 링크 모양으로 Figma · Claude Design 을 가른다(설계 "화면 칸 가르기"). 케이스 5개(정상 · code 경로 · Figma · 스킴 없음 · 하위 경로)는 설계 연산 명세에 있다. 하위 경로를 거절하는 이유는 확인하지 못함.
- **시험:** `test_claude_design_attaches_screens_to_feature`.

### `lib/screens.sh:claude_design_json`

- **받는 것:** 기능 id, 링크, `--screens`(없으면 ""), 설계 문서(없으면 "").
- **하는 일:** 링크 모양 → 폴더 정하기(`--screens`, 없으면 `dirname(설계 문서)/screens/<id>`) → `./` · 끝 `/` 떼기 → 절대 경로면 프로젝트 기준으로 → 프로젝트 밖 · `..` 거절 → 파일이 하나도 없으면 거절. 처음 걸린 곳에서 `EXIT_USAGE`(2)로 멈춘다.
- **돌려주는 것:** `{"link": …, "screens": …}` 한 줄.
- **왜 기본 폴더가 설계 문서 옆:** 설계 묶음의 기능 파일과 같은 곳이라 설계 검토 · 커밋이 함께 간다(D3). `design check` 가 사본을 찾는 자리와도 같다.
- **왜 프로젝트 안만:** 사본은 저장소에 고정되고 diff 로 보여야 계약이 된다(D1). 절대 경로 변환은 설계 문서를 절대 경로로 준 경우를 위한 것이다(코드 주석). Windows 경로(`C:\`)도 같은 길로 간다.
- **버린 것:** 하네스 CLI 가 claude.ai 에서 사본을 받아 오기 — CLI 에는 claude.ai 로 읽는 길이 없다. Artifact 는 Claude 의 도구다(설계 "버린 선택지").

### `lib/screens.sh:screen_files` · `screens_list_text`

- **하는 일:** `screen_files` 는 폴더 안 일반 파일(하위 폴더 포함, `.` 으로 시작하는 이름 제외)을 `LC_ALL=C` 이름 순으로 낸다. 폴더가 없으면 빈 출력이다. `screens_list_text` 는 원장의 `claudeDesign.screens` 로 그것을 불러 `- 경로` 줄로 만든다.
- **왜 지시문마다 다시 훑나:** 원장에 붙인 뒤 사본이 지워졌으면 그 자리에서 드러난다. 구현자는 판단 요청, 검증자는 violated 로 간다(시험 `test_claude_design_reaches_brief_and_review`).
- **확인하지 못함:** 숨김 파일을 빼는 이유와 C 로캘로 고정한 이유를 적은 곳은 찾지 못했다. 아래 예시에서 `.DS_Store` 가 목록에서 빠지는 것은 보았다.

### `lib/design.sh:check_feature_breakdown` (Claude Design 부분)

- **하는 일:** 기능 분해의 화면 칸이 `-` · 빈 값 · `https://` 링크인지 보고, Claude Design 링크면 `<설계 문서 폴더>/screens/<id>` 에 파일이 있는지 본다. 없으면 검사 문제 한 줄.
- **왜:** 사본 없이 원장에 넣으면 구현자가 볼 것이 없다(함수 안 주석). `design import` 는 이 검사를 통과해야만 원장에 넣는다(`cmd_import`).
- **시험:** `test_design_import_routes_claude_design_screens`.

### `commands/design.sh:cmd_import` · `screen_flag`

- **하는 일:** 검사를 통과한 설계의 기능마다 `feature add` 를 부른다. 화면 칸이 Claude Design 링크면 `--claude-design`, 그 밖의 링크면 `--figma`(`screen_flag`). 사본 폴더는 넘기지 않는다 — `--design <기능 설계>` 옆 `screens/<id>` 가 기본이다.
- **왜:** 설계 묶음이 원장의 원천이다(R5). 링크와 사본을 한 필드 `claudeDesign` 에 두는 것은 따로 두면 하나만 남는 상태가 생기기 때문이다(D2).

### `commands/feature/prepare.sh:cmd_add` · `commands/feature/manage.sh:cmd_edit`

- **하는 일:** add 는 `--figma` 와 함께면 바로 멈추고 `claude_design_json` 을 부른다. edit 는 `claude_design_json`(사본 폴더: 이번 `--design`, 없으면 원장의 `designDoc`) 뒤에 "고친 뒤 figma 와 claudeDesign 이 함께 있는가" 를 본다. `--claude-design ''` 은 지운다. `--screens` 만 오면 둘 다 멈춘다.
- **왜 화면 기준은 하나:** 두 기준이 다르면 구현자 · 검증자가 무엇을 따를지 모른다(D5). edit 를 고친 뒤 모양으로 보는 것은 "Figma 를 지우면서 Claude Design 을 넣는 것은 된다"(함수 안 주석) — `--figma '' --claude-design C` 를 한 번에 받는다(시험 단언 `[null,"ui/home"]`).
- **시험:** `test_claude_design_attaches_screens_to_feature`(검사에 걸린 기능은 원장에 들어가지 않는다는 단언 포함).

### `commands/feature/manage.sh:reopen_for_new_definition`

- **하는 일:** edit 에 `--claude-design` 이 있으면 부른다. verified · reviewed 면 pending 으로 돌리고 `lastFailure` 에 "Claude Design 이(가) 바뀌어 게이트부터 다시" 를 적는다. 승인 대기면 옛 정의의 보관본으로 승인하지 않고 다시 구현하게 pending 으로 돌린다. 값이 같아도 다시 연다(플래그가 있는지만 본다).
- **왜:** 사본이 계약이라 바뀌면 받은 판정의 근거가 사라진다(D4). Figma 는 링크가 가리키는 노드가 살아서 바뀌어 와서 다시 열지 않는다(함수 앞 주석).
- **주의:** 사본 폴더의 파일만 다시 저장하고 `feature edit` 를 하지 않으면 다시 열리지 않는다 — 설계의 "하지 않는 것"(자동으로 다시 열기)과 같다. 사람이 `feature edit` 나 `feature reopen` 을 한다.
- **시험:** `test_claude_design_change_reopens_judged_feature`.

### `lib/prompts.sh:feature_brief_block` (Claude Design 절)

- **하는 일:** `claudeDesign` 이 있으면 `[화면 기준 — Claude Design 사본]` 폴더 · 원본 링크를 싣는다. 목록이 있으면 파일 목록과 만드는 법(Read · `{{이름}}` 풀이 · 원본 열지 않기 · 사본 고치지 않기 · 디자인 시스템 우선)을, 없으면 "추측하지 않고 판단 요청" 만 싣는다.
- **왜 Read 만:** Artifact 도구를 루프에 주면 에이전트마다 약 23,500토큰이다(`--tools Bash` 39,470 → `Bash,Artifact` 63,013 · 63,017, research "시작 비용"). 쓸 조건(1st-party 로그인 · 요금제 · 조직 정책 · `sdk_default_off`)도 많고, 원본은 사람이 고쳐 기준이 움직인다(D1).
- **왜 `{{이름}}` 풀이:** 사본의 `Main.dc.html` 은 포인트 색을 `{{accent}}` 자리에 두고 기본값을 `data-props` 의 `default` 에 둔다. 런타임(`support.js`)이 사본에 없어 렌더되지 않는다(research).
- **버린 것:** 디자인 전용 구현자 · 검증자(Artifact 도구) — 사본을 읽는 데는 기본 `Read` 로 충분하다(설계 "그 밖에 버린 것").

### `commands/review.sh:print_claude_design_reference`

- **하는 일:** 검증 문맥(`print_feature_context`)에 `## 화면 기준 (Claude Design 사본)` 절을 붙인다. 사본 목록, 대조할 것, 실행 확인 스크린샷 · 화면 확인 MCP 와의 비교, "구현이 사본을 고쳤으면 위반". 목록이 비면 "kept 로 적지 않고 violated".
- **왜:** 현장 제안의 "검증자가 대조"(R1). 사본은 설계 단계에서만 바뀐다 — 구현 중에 사본을 고친 것은 위반으로 친다(절 문구). 경량 모드의 묶음 검증도 기능마다 같은 함수를 부른다.

### `workflows/feature-loop.js:implementerOf` · `reviewerOf`

- **하는 일:** Figma 기능만 Figma MCP 를 가진 정의(`figmaImplementer` · `figmaReviewer`)로 띄운다. Claude Design 기능은 기본 정의 그대로다.
- **왜:** 루프의 에이전트 정의 · 도구 · 넘기는 인자가 바뀌지 않아야 시작 비용이 늘지 않는다(R4, 인수 기준 "agents/ diff 없음"). 샌드박스 루프의 `--dry-run` 명령줄에도 `CLAUDE_CODE_ARTIFACT` · claude.ai 가 없다(research "끝에서 끝까지").

## 갈림길

| 상황 | 어떻게 알아채나 | 다음 |
|---|---|---|
| 세션에 Artifact 도구가 없음 | 도구 목록 | 사람에게 알리고 팔레트 길 |
| 사본 폴더가 없음 · 빔 (설계) | `design check` | 종료 1, import 하지 않음 |
| 링크 모양이 틀림 | `is_claude_design_link` | 종료 2, 원장 그대로 |
| 사본 폴더를 정할 수 없음 · 밖 | `claude_design_json` | 종료 2, 원장 그대로 |
| Figma 와 함께 | add · edit 검사 | 종료 2 "화면 기준은 하나다" |
| 판정 받은 뒤 edit | `--claude-design` 플래그 | pending, 게이트부터 |
| 루프 중 사본이 지워짐 | 지시문 목록이 빔 | 구현자 판단 요청 · 검증자 violated |
| 사본만 다시 저장 | (알아채지 않음) | 사람이 `feature edit` · `reopen` |

## 실제 예시

빈 저장소(generic 프리셋)에 설계 문서 `docs/design/todo.md`(한 파일 양식)를 두고, 기능 분해의 화면 칸에 시험용 링크 `https://claude.ai/artifact/TestOnly0000000000000000` 을 적었다. 사본 자리에는 시험(`make_screens`)과 같은 자리 파일 두 개를 두었다 — 실제 Claude Design 결과물이 아니다. 출력은 그대로 옮겼다.

```
$ harness design check docs/design/todo.md; echo "exit=$?"   # 사본 폴더가 없을 때
⛔ 문서 문제
   - 기능 todo-empty 의 Claude Design 사본이 없다: docs/design/screens/todo-empty — 설계 단계에서 Claude 가 Artifact 로 화면 · 캔버스 파일을 그 폴더에 저장한다
exit=1
$ ls -A docs/design/screens/todo-empty      # 자리 파일 둘 + 빈 .DS_Store
.DS_Store
Main.dc.html
canvas.json
$ harness design check docs/design/todo.md
✅ design check 통과 — 기능 목록으로 넘어갈 수 있다
$ harness design import docs/design/todo.md
➕ 설계 docs/design/todo.md → 기능 1개 추가 (이미 있어 건너뜀 0개)
$ harness feature show todo-empty --fields status,claudeDesign
{"status":"pending","claudeDesign":{"link":"https://claude.ai/artifact/TestOnly0000000000000000","screens":"docs/design/screens/todo-empty"}}
```

구현 지시문(`prompt implement`)과 검증 문맥(`prompt review`)의 해당 절 — `.DS_Store` 는 목록에 없다.

```
[화면 기준 — Claude Design 사본] docs/design/screens/todo-empty
원본(사람이 보는 것): https://claude.ai/artifact/TestOnly0000000000000000
사본 파일:
- docs/design/screens/todo-empty/Main.dc.html
- docs/design/screens/todo-empty/canvas.json
- 이 사본이 화면의 계약이다. 파일을 Read 로 읽어 … 그대로 만든다. .dc.html 의 {{이름}} 은 같은 파일 data-props 의 default 값이다.
- 원본 링크는 열지 않는다. 사본을 고치지 않는다 — 디자인을 바꿔야 하면 판단 요청으로 알린다.
…
## 화면 기준 (Claude Design 사본): docs/design/screens/todo-empty
…
- 구현이 사본 파일을 고쳤으면 위반이다 — 사본은 설계 단계에서만 바뀐다.
```

검사에 걸리는 입력(모두 종료 2, 원장 그대로):

```
harness: Claude Design 링크는 https://claude.ai/artifact/<id> 다: 'https://www.figma.com/design/x?node-id=1-2' (Figma 면 --figma)
harness: Claude Design 사본 폴더(--screens)를 정할 수 없다 — --design 이나 --screens 를 준다
harness: Claude Design 사본이 없다: docs/design/screens/x3 — 설계 단계에서 Claude 가 Artifact 로 화면 · 캔버스 파일을 이 폴더에 저장한다(docs/design/claude-design.md)
harness: Claude Design 사본 폴더는 프로젝트 안이어야 한다(프로젝트 기준 상대 경로): ../outside
harness: 화면 기준은 하나다 (Figma 또는 Claude Design)
```

판정을 받은 뒤 같은 링크로 다시 붙이면 다시 열린다. 사본 폴더를 치우면 지시문 · 검증 문맥이 바뀐다.

```
$ harness feature verify todo-empty
✅ verify todo-empty: 통과 → verified (다음: 독립 검증)
$ harness feature edit todo-empty --claude-design https://claude.ai/artifact/TestOnly0000000000000000
✏️ edit todo-empty: Claude Design → pending
$ harness feature show todo-empty --fields status,lastFailure
{"status":"pending","lastFailure":"Claude Design 이(가) 바뀌어 게이트부터 다시"}
$ mv docs/design/screens/todo-empty /tmp/…; harness prompt implement todo-empty
…
[화면 기준 — Claude Design 사본] docs/design/screens/todo-empty
원본(사람이 보는 것): https://claude.ai/artifact/TestOnly0000000000000000
- 사본 파일이 없다(docs/design/screens/todo-empty) — 추측해서 만들지 않는다. 판단 요청(needsDecision)으로 그렇다고 알린다.
$ harness prompt review todo-empty
…
- 사본 파일이 없다 — REQ 를 kept 로 적지 않는다. violated 로 "사본이 없어 화면을 확인하지 못함" 이라고 적는다.
```

화면 만들기와 실제 루프는 돈이 들어 이 문서를 쓰며 다시 돌리지 않았다. 아래는 [시험 기록](../research/claude-design.md)에 남은 결과다(2026-12-03, sonnet).

```
/design (사람 없는 실행, --allowedTools Artifact) → 390×844 화면 하나, 6턴 · 36.5초 · 0.25달러
샌드박스 loop run --max 1 → stopReason max-iterations, passing ["todo-empty"]
trace: implement → verify pass → review approve("빈 목록 화면이 설계 사본과 일치하고 기준 위반 없음") → record passing
loop-run costUsd 0.84 · 사본 폴더 git diff 0줄
```

## 왜 이렇게 흐르나

- **만드는 쪽과 고르는 쪽을 나눔.** Claude 가 만들고 사람은 고른다. 만들기는 사람 없는 실행에서도 됐고(research §2), 고르기는 취향 · 제품 결정이다(D6).
- **경계는 사본.** 설계 세션(Artifact 도구가 있는 곳)과 루프(없는 곳) 사이에 저장소의 파일만 넘어간다. 그래서 루프는 샌드박스 · 사람 없는 실행 · 어떤 OS 에서도 같고(R3), 시작 비용이 늘지 않는다(R4).
- **검사는 원장에 들어가기 전에.** `design check` 와 `claude_design_json` 이 사본 없는 기능을 원장에 넣지 않는다. 루프 중에 사본이 사라지는 경우는 지시문 · 검증 문맥이 다시 훑어 잡는다.
- **판정은 사본에 묶임.** 링크 · 사본을 다시 붙이면 받은 판정을 버린다(D4). 사본만 고치고 다시 붙이지 않는 것은 잡지 않는다 — 설계 문서를 고칠 때와 같은 범위다.
- 버림: 루프가 Artifact 도구로 원본을 바로 읽기 — 에이전트마다 약 23,500토큰, 쓸 조건이 많고, 원본이 움직인다(D1 근거 표).
- 버림: 사본에 렌더한 이미지 — 렌더에 Design 유형 런타임이 필요하고 시험하지 않았다. 검증자는 실행 확인 스크린샷 · 화면 확인 MCP 로 실제 화면을 본다.
- 버림: 사본에 고정 파일 46개까지 — 모든 디자인에 같고 화면 내용이 없다.
