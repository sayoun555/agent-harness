# Claude Design 을 루프가 직접 쓸 수 있는가 — 시험 기록

시험한 날: 2026-12-03. Claude Code 2.1.332, macOS. 모델은 `sonnet`(만들기 · 고치기 · 읽기), `haiku`(도구 목록 확인).

**왜 시험했나.** 현장이 "앱 화면을 Claude Design 에서 다듬고, 기능에 디자인을 붙여 구현자가 읽고 검증자가 대조하게 하자" 고 제안했다.
하네스 세션은 처음에 "올리기 · 다듬기는 사람이 할 일" 이라고 답했다. 근거는 `DesignSync` 도구 설명의 "사용자가 시작한 /design-sync 와만 쓴다" 한 줄뿐이었다.
사용자가 "테스트도 안 하고 안 된다고 끝낼 수는 없다, 샌드박스 환경도 고려하라" 고 해서 실제로 돌려 보았다. 결론은 처음 답이 틀렸다는 것이다.

## 결론

- `/design <브리프>` 는 Claude Code 자신이 `Artifact` 도구로 claude.ai 에 Design 결과물을 만들고 채우는 명령이다. 사람이 디자인하는 것이 아니다.
  - `/design-sync` 는 다른 일을 한다. 로컬 컴포넌트 라이브러리를 디자인 시스템 프로젝트와 맞추는 명령이다.
- 사람 없는 실행(`claude -p`)에서도 된다. 필요한 것은 둘이다.
  - 환경 변수 `CLAUDE_CODE_ARTIFACT=1`
  - `Artifact` 허용 규칙
- 하네스 샌드박스 안에서도 된다. 샌드박스는 Bash 의 claude.ai 연결을 막지만, Artifact 도구는 Claude Code 본체에서 통신해 영향을 받지 않는다.
- 도구를 제한한 하위 에이전트(`tools: Read, Artifact`)도 디자인을 읽는다. 루프의 구현자 · 검증자 자리에 그대로 들어간다.

## 시험

### 1. 사람 없는 실행에는 왜 Artifact 도구가 없나

Claude Code 바이너리의 판정 함수(문자열에서 읽음):

```
function j(){
  if(be()!=="firstParty") return "third_party_provider";
  if(yt()) return "essential_traffic_only";
  if(mi(s.CLAUDE_CODE_ARTIFACT)) return "artifact_env_off";
  if(!He(s.CLAUDE_CODE_ARTIFACT) && !He(s.CLAUDE_CODE_BRIDGE_CHILD_ARTIFACT) && kNs()) return "sdk_default_off";
  return null }
function _re(){ let e=s.CLAUDE_CODE_ENTRYPOINT; return e==="sdk-ts"||e==="sdk-py"||e==="sdk-cli" }
```

`claude -p` 의 진입점은 `sdk-cli` 다. 그래서 `CLAUDE_CODE_ARTIFACT` 가 켜져 있지 않으면 `sdk_default_off` 로 꺼진다. 설정의 `enableArtifact`(/config 의 "Artifacts")와는 다른 판정이다.

| 실행 | 보인 도구(이름에 Artifact · Design) |
|---|---|
| `claude -p`, 설정 없음 | `DesignSync` |
| `claude -p --settings '{"enableArtifact": true}'` | `DesignSync` — 설정으로는 안 켜진다 |
| `CLAUDE_CODE_ARTIFACT=1 claude -p` | `Artifact` · `ArtifactComments` · `ArtifactData` · `DesignSync` |

### 2. 만들기 — `/design`

```
CLAUDE_CODE_ARTIFACT=1 claude -p --model sonnet --output-format json \
  "/design [하네스 시험] 할 일 앱의 빈 목록 화면 하나 — 모바일 세로, 제목 · 빈 상태 안내 · 추가 버튼"
```

- **허용 규칙 없이:** "Design" 유형 찾기(quickstart)까지는 됐다. 결과물을 만드는 `Artifact` 호출은 거절됐다. 응답의 `permission_denials` 에 `Artifact` 가 남았다(확인 창을 누를 사람이 없다). 3턴, 0.15달러.
- **`--allowedTools Artifact` 를 더해:** 결과물이 만들어졌다. 390×844 아트보드 하나에 제목 · 빈 상태 문구 · 추가 버튼이 들어갔다. 링크는 본인만 열 수 있다. 6턴, 36.5초, 0.25달러.

### 3. 샌드박스 안에서 읽기 · 고치기

하네스가 nextjs 프리셋으로 만드는 샌드박스 설정을 그대로 넘겼다. 허용 주소는 `api.anthropic.com` · `registry.npmjs.org` 뿐이고 claude.ai 는 없다.

```
CLAUDE_CODE_ARTIFACT=1 claude -p --model sonnet --settings "$(하네스 sandbox_settings_json)" \
  --allowedTools Artifact ArtifactData -- "결과물을 읽고, 버튼 문구를 바꿔 저장하고, 다시 읽어 확인하고, Bash 로 curl https://claude.ai"
```

- **읽기:** 파일 48개 가운데 화면 내용은 `project/canvas.json` · `project/Main.dc.html` 둘이었다. 나머지는 Design 유형의 고정 파일이다. 문구와 포인트 색 `#2349C9`(선택지 셋)을 읽었다.
- **고치기:** 버튼 문구를 바꿔 같은 링크에 새 버전으로 저장했다. 다시 읽어 바뀐 것을 확인했다(2290 → 2294 바이트).
- **Bash 의 curl:** `000`, 종료 코드 56(`deny network-outbound claude.ai:443`). 샌드박스는 살아 있다.
- 7턴, 28.9초, 0.37달러.

### 4. 도구를 제한한 하위 에이전트

프로젝트 에이전트 `tools: Read, Artifact` 를 두고, 메인이 Agent 도구로 띄워 읽게 했다. 샌드박스 설정은 3과 같다.
하위 에이전트는 Artifact 를 세 번 불렀다(`read` · `list` · `read paths`). 3에서 바꾼 버튼 문구와 색 값을 돌려주었다. 0.29달러.

## 시작 비용 — 루프가 원본을 바로 읽으면

같은 빈 폴더에서 `claude -p --model haiku --tools <목록> "ok"` 의 입력 토큰 합(입력 + 캐시 쓰기 + 캐시 읽기).

| 환경 변수 | 도구 | 토큰 |
|---|---|---|
| 없음 | Bash | 39,146 |
| `CLAUDE_CODE_ARTIFACT=1` | Bash | 39,470 |
| `CLAUDE_CODE_ARTIFACT=1` | Bash, Artifact | 63,013 · 63,017(두 번) |
| `CLAUDE_CODE_ARTIFACT=1` | Bash, Read, Edit, Write, Grep, Glob → + Artifact | 42,326 → 66,155 |

`Artifact` 도구 하나가 에이전트마다 약 23,500 토큰이다. 루프의 구현자 시도 · 검증자마다 붙는다.

## 쓰기는 막히는가

허용 규칙 없이 읽기만 시키고 쓰기를 한 번 시도하게 했다.
- 기본 권한: 읽기는 되고, `publish` 는 `permission_denials` 로 거절됐다.
- 루프와 같은 인자(`--permission-mode acceptEdits --allowedTools Bash,Read,Edit,Write,Glob,Grep,Workflow,Agent`, 하네스 샌드박스): 같다 — 읽기는 되고 `publish` 는 거절됐다.

## 사본을 저장할 수 있는가

`Artifact` 로 화면 내용 파일만 읽어 저장소 폴더에 저장하게 했다. `project/Main.dc.html`(2,294바이트)과 `project/canvas.json`(294바이트)이 바이트 그대로 저장됐다. 나머지 46개는 Design 유형의 고정 파일이다.
`Main.dc.html` 은 크기 · 색 · 글꼴 · 문구 · 배치를 인라인 스타일로 담는다. 포인트 색은 `{{accent}}` 자리에 들어가고, 기본값은 `data-props` 의 `default` 에 있다. 런타임(`./support.js`)은 사본에 없어 따로 렌더되지는 않는다.

## 하네스가 고른 길

시작 비용(위 표), 쓸 수 있는 조건(1st-party 로그인 · 유료 요금제 · 조직 정책 · SDK 진입점은 기본 꺼짐), 원본이 움직이는 것 때문에, 루프는 원본을 읽지 않는다.
설계 단계의 Claude 가 만든 화면의 사본을 저장소에 두고 루프는 그 사본을 `Read` 로 읽는다. 설계와 버린 선택지: `docs/design/claude-design.md`.

## 끝에서 끝까지 — 샌드박스 루프 (설계 문서의 인수 확인 R3 · R4)

새 저장소(generic 프리셋)에 기능 하나를 두었다. 설정은 다음과 같다.
- 사본: 위에서 저장한 두 파일을 `design/todo/screens/todo-empty/` 에 넣었다.
- 원장: `claudeDesign {link, screens}`.
- acceptance: `index.html` 에 버튼 문구 · 빈 상태 문구 · 포인트 색 `#2349C9` 가 있는가.
- 샌드박스를 켜고, 구현자 · 검증자는 sonnet. 플러그인 정의 없이 기본 에이전트.

`loop run --dry-run` 이 넘기는 명령에 `CLAUDE_CODE_ARTIFACT` 도, claude.ai 허용 주소도 없다.

```
loop run --max 1 → stopReason max-iterations, passing ["todo-empty"]
trace: implement → verify pass → review approve("빈 목록 화면이 설계 사본과 일치하고 기준 위반 없음") → record passing
loop-run costUsd 0.84
```

- 만든 `index.html` 은 사본의 값을 그대로 썼다: 제목 32px · 줄 높이 22px · 본문 15px · 버튼 높이 56px · 위 여백 72px · 높이 844px, 문구 셋.
- 사본 폴더는 한 줄도 바뀌지 않았다(`git diff` 0줄).
