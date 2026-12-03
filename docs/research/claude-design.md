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

## 하네스에 넣는다면 (아직 넣지 않았다)

Figma 를 붙인 길과 같은 모양이 맞다.
Figma 는 디자인 링크가 있는 기능만 Figma MCP 를 가진 전용 구현자 · 검증자를 쓴다. 시작 토큰을 아끼려고 MCP 를 에이전트마다 나눈 결정과도 같다.

| 할 일 | 근거 |
|---|---|
| `loop run` 이 `CLAUDE_CODE_ARTIFACT=1` 을 넘긴다 — 디자인 링크가 있는 기능이 있을 때만 | 시험 1: 없으면 사람 없는 실행에 도구가 없다 |
| 루프 허용 규칙에 `Artifact` | 시험 2: 없으면 확인 창에서 거절된다 |
| 기능에 디자인 링크 필드, 그 기능만 `Artifact` 를 가진 구현자 · 검증자 | 시험 4: 제한한 하위 에이전트도 읽는다. 다른 기능의 에이전트에는 도구를 주지 않는다 |
| 샌드박스 허용 주소는 더하지 않는다 | 시험 3: Artifact 는 샌드박스 밖 본체에서 통신한다. Bash 에 claude.ai 를 열 이유가 없다 |
| 디자인 만들기(`/design`)는 설계 단계에서 Claude 가 한다 | 시험 2: 사람이 그리지 않는다. 사람은 결과를 보고 고르기만 한다 |

확인하지 못한 것:
- 구현자에게 읽기만 허용하는 규칙. 구현자가 디자인을 고치면 안 된다. `Artifact` 의 규칙 내용(`Artifact(...)`)으로 동작을 나눌 수 있는지는 보지 않았다.
- Linux · Windows 와 조직 계정의 정책(`allow_cobalt_plinth_*`).
- 한 기능에 화면이 여러 장일 때 읽기 비용.
