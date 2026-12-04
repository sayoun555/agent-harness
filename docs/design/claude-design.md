# 기능 상세 설계: claude-design

설명: 기능에 Claude Design 화면(링크 + 저장소 안 사본)을 붙여, 루프의 구현자가 사본을 읽고 만들고 검증자가 사본과 대조한다.
실제로 어떻게 도는지: [workflows/claude-design.md](../workflows/claude-design.md)

## 목표

- 화면이 있는 기능에 Figma 가 없으면, 설계 단계에서 Claude 가 Artifact 도구로 Claude Design 화면을 만든다. 사람은 보고 고르기만 한다.
- 고른 화면의 파일 사본을 설계 묶음 안 `screens/<기능 id>/` 에 저장하고, 원장에 링크와 사본 폴더를 붙인다.
- 루프의 구현자는 사본을 `Read` 로 읽어 그대로 만들고, 검증자는 사본 · 실제 화면과 대조한다.
- 루프는 Artifact 도구도 claude.ai 연결도 쓰지 않는다. 사본은 저장소의 파일이라 샌드박스 · 사람 없는 실행 · 어떤 OS 에서도 같다.
- 기대는 것: 설계 묶음(`design new` · `design check` · `design import`), 원장의 `figma` 필드와 같은 자리, 구현 지시문(`feature_brief_block`) · 검증 문맥(`review --context`).

## 요구와 인수 기준

| 요구 ID | 내용 | 인수 기준 |
|---|---|---|
| R1 | 현장 제안: "Claude Design 지원 — 기능에 디자인 파일을 붙이고, 구현자가 읽고 검증자가 대조" | Claude Design 화면이 붙은 기능의 구현 지시문에 사본 파일 목록과 만드는 법이, 검증 문맥에 대조 기준이 나온다 |
| R2 | 사용자: "클로드 디자인을 왜 사람이 해?" — 디자인은 Claude 가 만든다 | 하네스 스킬의 설계 단계 안내가 Claude 에게 화면을 만들고 사본을 저장하라고 지시하고, 사람에게는 고르기만 맡긴다 |
| R3 | 사용자: "샌드박스 환경인 것도 고려" — 사람 없는 루프 · 샌드박스에서 돈다 | 샌드박스를 켠 `loop run` 이 claude.ai 허용 주소 · 환경 변수 · 권한 규칙 없이 그 기능을 구현 · 검증한다 |
| R4 | 사용자(기존 원칙): "mcp는 에이전트 마다 나눠야지 다 띄우게 하지말고", 토큰은 실측으로 | 루프의 구현자 · 검증자 시작 비용이 늘지 않는다(새 도구를 주지 않는다) |
| R5 | 설계 묶음이 원장의 원천이다(`design import`) | README 기능 분해의 화면 칸에 Claude Design 링크를 적으면, 검사는 사본을 확인하고 가져오기는 원장에 링크 · 사본을 옮긴다 |

## 현재 코드

- 원장의 화면 기준은 Figma 하나다.
  - `commands/feature/prepare.sh` `cmd_add` 의 `--figma`
  - `commands/feature/manage.sh` `cmd_edit` 의 `--figma`
  - `commands/feature/query.sh` 목록의 `[Figma]`
- 구현 지시문 `lib/prompts.sh` `feature_brief_block` 이 `[화면 기준 — Figma]` 절을 붙인다.
- 검증 문맥 `commands/review.sh` `print_figma_reference` 가 `## 화면 기준 (Figma)` 절을 붙인다.
- 설계 묶음
  - `lib/design.sh` `check_feature_breakdown` 은 화면 칸을 "https 링크 또는 -" 로 검사한다.
  - `commands/design.sh` `new_feature_files` 는 머리에 `화면(Figma): 링크` 를 쓴다.
  - `cmd_features` 와 import 는 화면 칸을 `figma` 로 옮긴다.
- 디자인 참고 문구 `lib/criteria.sh`: "Figma 링크가 있는 화면은 Figma 가 먼저다".
- Figma 기능은 Figma MCP 를 가진 전용 에이전트로 띄운다(`lib/agents.sh`, `workflows/feature-loop.js` `implementerOf` · `reviewerOf`). 이 기능은 그 길을 쓰지 않는다 — 설계 결정 D1.

## 구성 요소

| 구성 요소 | 파일 | 역할 | 왜 필요한가 | 근거 기준 |
|---|---|---|---|---|
| 원장 필드 · 입력 검사 | lib/screens.sh, commands/feature/prepare.sh, commands/feature/manage.sh, commands/feature/query.sh | `claudeDesign: {link, screens}` 를 넣고 고치고 지운다. 링크 모양 · 사본 폴더 · 화면 기준 하나를 검사한다 | R1 · R5 — 원장이 진실이다 | C1 |
| 구현 지시문 절 | lib/prompts.sh | `[화면 기준 — Claude Design 사본]` 과 사본 파일 목록 | R1 · R3 · R4 | C1 |
| 검증 문맥 절 | commands/review.sh | `## 화면 기준 (Claude Design 사본)` 과 대조 기준 | R1 | C1 |
| 설계 묶음 검사 · 가져오기 | lib/design.sh, commands/design.sh | 화면 칸의 링크를 Figma · Claude Design 으로 가르고, 사본이 없으면 검사가 실패한다 | R5 | C1 |
| 설계 단계 안내 | skills/harness/SKILL.md, lib/criteria.sh | Claude 가 화면을 만들고 사본을 저장하는 법, 사람은 고르기만 | R2 | C2 |
| 문서 | README.md, docs/field-reports/Y-claude-design.md, docs/research/claude-design.md | 쓰는 법 · 버린 선택지의 실측 | R1~R5 | — |

## 인터페이스

### 명령줄 인자

```
harness feature add --id ID --desc 설명 --acceptance 명령 [--design 문서]
                    [--claude-design 링크 [--screens 폴더]] ...
harness feature edit ID [--claude-design 링크 [--screens 폴더]]   # --claude-design '' 이면 지운다
```

- `--claude-design`: `https://claude.ai/artifact/<id>` 또는 `https://claude.ai/code/artifact/<id>`. `<id>` 는 공백 · `?` · `#` 이 없는 문자열이다(제목이 붙은 `<제목>-<id>` 도 받는다).
- `--screens`: 사본 폴더. 프로젝트 기준 상대 경로다. 빼면 `--design` 문서가 있는 폴더의 `screens/<ID>` 를 쓴다.
- `--figma` 와 함께 줄 수 없다.

### 시그니처

```bash
claude_design_json <id> <링크> <사본 폴더|""> <설계 문서|"">   # → {"link": …, "screens": …} (검사 실패면 EXIT_USAGE 로 멈춘다)
screen_files <사본 폴더>                                     # → 폴더 안 일반 파일, 이름 순, 한 줄에 하나(프로젝트 기준 경로)
is_claude_design_link <문자열>                               # → 0 이면 Claude Design 링크
```

불변식: 원장의 한 기능에 `figma` 와 `claudeDesign` 이 함께 있지 않다.

### 파일 형식 — 사본 폴더

- Claude Design 결과물에서 **이 디자인만의 화면 · 캔버스 파일**(`project/*.dc.html`, `project/canvas.json` 등)을 바이트 그대로 저장한다.
  - 예: `design/app/screens/home-empty/Main.dc.html`, `canvas.json`.
- Design 유형의 고정 파일(`artifact-type/…`, `SKILL.md`, `index.html`, `support.js`)은 저장하지 않는다. 모든 디자인에 같고, 결과물 하나에 46개였다(시험 기록).
- `.dc.html` 의 `{{이름}}` 은 같은 파일 `data-props` 의 `default` 값이다.

## 데이터

### 원장 `.harness/features.json` 의 기능

| 필드 | 타입 | 제약 | 설명 |
|---|---|---|---|
| `claudeDesign.link` | string | 필수, 위 링크 모양 | 사람이 여는 원본. 루프는 열지 않는다 |
| `claudeDesign.screens` | string | 필수, 프로젝트 기준 상대 경로, 일반 파일이 하나 이상 있는 폴더 | 구현 · 검증의 계약 |

- 없는 기능에는 필드가 없다.
- 마이그레이션: 없음 — 새 선택 필드라 옛 원장은 그대로 읽힌다.

## 연산 명세

### Claude Design 링크 검사 (`is_claude_design_link`)

- 입력 · 출력: 문자열 → 참 · 거짓.
- 규칙: `^https://claude\.ai/(code/)?artifact/[^[:space:]?#/]+/?$` 에 맞으면 참이다. 대소문자는 구별한다.

| 케이스 | 입력 | 기대 |
|---|---|---|
| 정상 | `https://claude.ai/artifact/TestOnly0000000000000000` | 참 |
| code 경로 | `https://claude.ai/code/artifact/abc123` | 참 |
| Figma 링크 | `https://www.figma.com/design/x?node-id=1-2` | 거짓 |
| 스킴 없음 | `claude.ai/artifact/abc` | 거짓 |
| 하위 경로 | `https://claude.ai/artifact/abc/files` | 거짓 |

### 사본 폴더 정하기 · 확인 (`claude_design_json`)

- 입력: 기능 id, 링크, `--screens`(없으면 ""), `--design`(없으면 "").
- 출력: `{link, screens}`. 검사에 걸리면 `EXIT_USAGE` 와 이유 한 줄.
- 규칙(위에서부터 처음 걸린 것):
  1. 링크가 Claude Design 링크가 아니면 → "Claude Design 링크는 https://claude.ai/artifact/… 다: '<값>' (Figma 면 --figma)".
  2. `--screens` 가 있으면 그것, 없고 `--design` 이 있으면 `dirname(설계 문서)/screens/<id>`. 둘 다 없으면 → "사본 폴더(--screens)를 정할 수 없다 — --design 이나 --screens 를 준다".
  3. 폴더가 프로젝트 밖이면 → "사본 폴더는 프로젝트 안이어야 한다".
  4. 폴더에 일반 파일이 하나도 없으면 → "사본이 없다: <폴더> — 설계 단계에서 Claude 가 Artifact 로 화면 파일을 저장한다(docs/design/claude-design.md)".

| 케이스 | 입력 | 기대 |
|---|---|---|
| 설계 문서 옆 기본 폴더 | id=home, design=`design/app/home.md`, 폴더에 파일 2개 | `{link, screens: "design/app/screens/home"}` |
| 폴더를 직접 줌 | screens=`ui/screens/home` (파일 1개) | `screens: "ui/screens/home"` |
| 폴더가 비었음 | 기본 폴더가 빈 폴더 | 멈춤 — "사본이 없다" |
| 정할 수 없음 | design · screens 둘 다 없음 | 멈춤 — "--design 이나 --screens" |
| 링크 모양이 틀림 | link=`https://www.figma.com/…` | 멈춤 — "Figma 면 --figma" |
| 프로젝트 밖 | screens=`../x` | 멈춤 — "프로젝트 안이어야" |

### 화면 기준은 하나

- 규칙: add 에 `--figma` 와 `--claude-design` 이 함께 오면 멈춘다. edit 에서 한쪽을 넣을 때 다른 쪽이 원장에 있으면 멈춘다. 지우기(`''`)는 언제나 된다.

| 케이스 | 입력 | 기대 |
|---|---|---|
| add 에 둘 다 | `--figma F --claude-design C` | 멈춤 — "화면 기준은 하나다" |
| Figma 기능에 edit 로 Claude Design | 원장 figma=F, `--claude-design C` | 멈춤 |
| Figma 를 지우고 Claude Design | `--figma '' --claude-design C` | 성공 — figma 없음, claudeDesign 있음 |

### 설계 묶음의 화면 칸 가르기

- 규칙: 화면 칸이 `-` · 빈 값이면 없음, Claude Design 링크면 `claudeDesign`(사본 = `<묶음 폴더>/screens/<id>`), 그 밖의 `https://` 는 지금처럼 `figma`. 검사는 Claude Design 링크인데 사본 폴더에 파일이 없으면 실패한다.

| 케이스 | 화면 칸 | 기대 |
|---|---|---|
| Figma | `https://www.figma.com/…` | import → `figma` |
| Claude Design + 사본 | `https://claude.ai/artifact/abc`, `screens/<id>/` 에 파일 | check 통과, import → `claudeDesign` |
| Claude Design, 사본 없음 | 같은 링크, 폴더 없음 | check 실패 — "사본이 없다" |
| 없음 | `-` | 화면 필드 없음 |

## 처리 흐름

```
설계 단계 (대화 세션, 사람 + Claude)
  Claude: Artifact 도구로 Design 유형 결과물을 만든다 (/design <브리프> 와 같은 일)
  사람: 링크를 열어 보고 고른다 · 고칠 점을 말한다 → Claude 가 고친다
  Claude: 화면 · 캔버스 파일을 <묶음>/screens/<id>/ 에 바이트 그대로 저장, README 화면 칸에 링크
  harness design check  ← 사본이 없으면 실패
  harness design import ← 원장에 claudeDesign {link, screens}
루프 (사람 없음, 샌드박스)
  구현자: 지시문의 사본 목록을 Read → 만든다 (Artifact 도구 · claude.ai 연결 없음)
  게이트 → 검증자: 검증 문맥의 사본 · 실행 확인 스크린샷 · 화면 확인 MCP 로 대조
```

- 동시 수정: 없음 — 사본은 설계 단계에서만 바뀐다. 구현자 지시문은 사본을 고치지 말라고 한다.

## 오류 처리

| 상황 | 감지 | 응답 · 코드 | 보이는 것 | 기록 |
|---|---|---|---|---|
| 링크 모양이 틀림 | `is_claude_design_link` | EXIT_USAGE(2) | "Claude Design 링크는 …" | 없음 |
| 사본 폴더가 없거나 빔 (add · edit) | `screen_files` 가 빈 출력 | EXIT_USAGE(2) | "사본이 없다: <폴더> — …" | 없음 |
| 사본 폴더가 없거나 빔 (설계 검사) | `check_feature_breakdown` | 검사 실패 | "기능 <id> 의 Claude Design 사본이 없다: <폴더>" | 없음 |
| Figma 와 함께 | add · edit 검사 | EXIT_USAGE(2) | "화면 기준은 하나다 (Figma 또는 Claude Design)" | 없음 |
| 루프 중 사본이 지워짐 | 지시문의 파일 목록이 빔 | 구현자가 판단 요청 | 지시문: "사본이 없으면 추측하지 않고 판단을 요청한다" | 원장의 판단 요청 |

## 화면·상태

없음 — 하네스는 CLI 와 지시문만 만든다. 화면은 이 기능이 붙는 프로젝트의 것이다.

## 설계 결정

| ID | 결정 | 선택 | 근거 기준 | 상태 | 이유 |
|---|---|---|---|---|---|
| D1 | 루프가 디자인을 어떻게 읽나 | 저장소 안 사본을 `Read` 로 | C1 | 결정됨 | 아래 "D1 의 근거" |
| D2 | 원장 필드 모양 | `claudeDesign: {link, screens}` 하나 | C1 | 결정됨 | 링크(사람용)와 사본(루프의 계약)은 함께 있어야 뜻이 있다 — 따로 두면 하나만 남는 상태가 생긴다 |
| D3 | 사본 폴더 기본 위치 | 설계 문서 옆 `screens/<id>` | C1 | 결정됨 | 설계 묶음의 기능 파일과 같은 곳에 두면 설계 검토 · 커밋이 함께 간다. 다른 곳이면 `--screens` |
| D4 | Claude Design 링크 · 사본을 바꾸면 | 판정을 무효로 하고 게이트부터 다시(설계 문서를 바꿀 때와 같다) | C1 | 결정됨 | 사본이 계약이라 바뀌면 받은 판정의 근거가 사라진다. Figma 는 링크가 가리키는 노드가 살아서 바뀌니 지금처럼 다시 열지 않는다(이 기능에서 Figma 동작은 건드리지 않는다) |
| D5 | Figma 와 함께 | 막는다 | C1 | 결정됨 | 두 기준이 다르면 구현자 · 검증자가 무엇을 따를지 모른다 |
| D6 | 디자인을 만드는 쪽 | 설계 단계의 Claude(Artifact 도구), 사람은 고르기 | C2 | 결정됨 | R2. 시험: 사람 없는 실행에서도 `/design` 이 결과물을 만들었다(research). 고르기는 취향 · 제품 결정이라 사람 |

### D1 의 근거 — 버린 선택지: 루프가 Artifact 도구로 원본을 바로 읽기

시험(`docs/research/claude-design.md`)에서 이 길도 돌았다.
- `CLAUDE_CODE_ARTIFACT=1` 을 주면 사람 없는 실행 · 하네스 샌드박스 · 도구를 제한한 하위 에이전트에서 읽힌다.
- 허용 규칙을 넣지 않으면 쓰기(`publish`)는 루프의 `acceptEdits` 에서도 거절된다.

그래도 버렸다.

| 이유 | 근거 |
|---|---|
| 에이전트를 띄울 때마다 약 23,500 토큰 | 실측: `--tools Bash` 39,470 → `Bash,Artifact` 63,013(두 번 재어 63,017). 환경 변수만으로는 +324. 구현자 시도 · 검증자마다 붙는다 |
| 쓸 수 있는 조건이 많다 | 1st-party 로그인 · 유료 요금제 · 조직 정책(`allow_cobalt_plinth_*`) · `/config` Artifacts · SDK 진입점은 기본 꺼짐(`sdk_default_off`). 하나라도 빠지면 루프가 디자인을 못 본다 |
| 기준이 움직인다 | 원본은 사람이 계속 고칠 수 있다. 구현 · 검증 사이에 바뀌면 같은 기능을 다른 기준으로 판정한다. 사본은 저장소에 고정되고 diff 로 보인다 |
| 사본으로 충분하다 | 화면 파일은 크기 · 색 · 글꼴 · 문구 · 배치를 인라인 스타일로 담는다(시험한 결과물: 2,294바이트 HTML + 294바이트 캔버스) |

그 밖에 버린 것:

| 선택지 | 버린 이유 |
|---|---|
| 디자인 전용 구현자 · 검증자(Artifact 도구) | 위 D1 — 사본을 읽는 데는 기본 도구 `Read` 로 충분하다 |
| 사본에 Design 유형 고정 파일까지 | 모든 디자인에 같은 46개 파일이다. 화면 내용이 없다 |
| 사본에 렌더한 이미지 | 렌더하려면 Design 유형 런타임(`support.js`)이 필요하고 시험하지 않았다. 검증자는 실행 확인 스크린샷 · 화면 확인 MCP 로 실제 화면을 본다 |
| 하네스 CLI 가 사본을 받아 온다 | CLI 에는 claude.ai 로 읽는 길이 없다(Artifact 는 Claude 의 도구다). 받아 오기는 설계 단계의 Claude 가 한다 |

## 검증 계획

| 구성 요소 | 수준 | 케이스 · 시나리오 | 명령 | 요구 ID |
|---|---|---|---|---|
| 원장 필드 · 입력 검사 | 단위 | 링크 검사 5 · 사본 폴더 6 · 화면 기준 하나 3 케이스 | bash tests/run.sh (test_claude_design_attaches_screens_to_feature) | R1, R5 |
| 구현 지시문 절 | 통합 | 지시문에 사본 목록 · 링크 · "Read 로" · "고치지 않는다" · 판단 요청 문구 | bash tests/run.sh (test_claude_design_reaches_brief_and_review) | R1, R3, R4 |
| 검증 문맥 절 | 통합 | 검증 문맥에 `## 화면 기준 (Claude Design 사본)` 과 대조 기준 | 같은 시험 | R1 |
| 설계 묶음 검사 · 가져오기 | 통합 | 화면 칸 가르기 4 케이스 | bash tests/run.sh (test_design_import_routes_claude_design_screens) | R5 |
| 시작 비용 | 인수 | 루프 에이전트 정의 · 도구가 바뀌지 않음(agents/ diff 없음), 지시문 증가는 바이트로 잰다 | git diff --stat agents/ | R4 |
| 샌드박스 루프 | 인수 | 기능 하나를 샌드박스 loop run 으로 구현 · 검증(모델 호출, 손으로 한 번) | harness loop run --max 1 | R3 |
| 설계 단계 안내 | 인수 | 스킬 문구 확인 | grep -n "screens/" skills/harness/SKILL.md | R2 |

## 구현 순서

1. `lib/screens.sh`(링크 검사 · 사본 폴더 · 파일 목록)와 add · edit · list. 단위 케이스 시험부터 쓴다 — 실패를 보고 구현한다.
2. 구현 지시문 · 검증 문맥 절. 통합 시험.
3. 설계 묶음의 검사 · 새 기능 파일 머리 · 가져오기. 통합 시험.
4. 스킬 · 디자인 참고 문구 · README · 현장 보고 · 이 문서의 결과 갱신.
5. 전체 검사(두 로케일 · 시뮬레이션 · 퍼즈 · 플러그인 검사 · 골든), 개인정보 검사.

## 하지 않는 것

- 하네스 CLI 가 claude.ai 에서 디자인을 받아 오기(D1 · 버린 선택지).
- 사본이 바뀌었을 때 통과한 기능을 자동으로 다시 열기. 설계 문서가 바뀔 때와 같다 — 사람이 `feature reopen`.
- Figma 기능의 동작 변경.
