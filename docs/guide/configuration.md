# 설정 · 권한 · 선택 기능 · 워크스페이스

[안내 목차](README.md) · [기능 목록](../../README.md)

## 부품

### `permissions`

루프가 셸 명령마다 묻고 멈추지 않도록 Claude Code 허용 규칙을 `.claude/settings.local.json` 에 넣는다(커밋 안 함). 하네스 자신과 `build` 의 명령(컴파일 · 테스트 · 포맷)만 넣는다. `init` 이 하고, 빌드 명령을 바꾼 뒤에는 사람이 다시 실행한다. 원장의 acceptance 와 루프 안 자동 갱신은 일부러 뺐다 — 에이전트가 쓸 수 있는 값이라, 넣으면 에이전트가 제 권한을 넓히는 길이 된다

### `options`

선택 기능 안내. 하네스가 기본으로 꺼 둔 기능(샌드박스 루프 · 경량 모드 · 병렬 구현 · 루프 사용량 몫 · 기능마다 전체 테스트 · 디자인 참고 자료 · 실행 렌즈)마다 무엇 · 언제 켜나 · 왜 기본은 꺼져 있나 · 범위 · 지금 상태 · 이 기계에서 켜도 도는가를 보여 주고, `options on 이름 [값]` · `off 이름` 으로 `.harness/project.json` 에 적는다. 워크스페이스마다 정하는 기능(기능마다 전체 테스트 · 실행 렌즈)은 값 자리에 워크스페이스 이름을 쉼표로 준다(빼면 켤 수 있는 곳 모두). init · 세션 시작 · 루프 사전 점검이 켜짐 · 꺼짐을 한 줄로 알리고, 켜진 기능이 함께 켜기를 권하는 기능이 꺼져 있으면(경량 모드 → 기능마다 전체 테스트) 그 줄에 경고를 붙인다. Claude Code 2.1.287 이상이면 입력창 위에 상태 한 줄(`🧭 하네스 통과 3/10 · 판단 필요 1 · 켜짐: 경량 모드`, 사람이 손댈 것이 있으면 노란색)이 늘 보인다(`hooks/harness-band.tsx`, `feature status --line`)

## 설정의 층

`presets/_defaults.json` → `presets/<preset>.json` → 언어 층(`languages.<language>`, 아래) → `presets/addons/<addon>.json`(배열은 이어 붙임) → `.harness/project.json` 순서로 덮는다. 객체는 깊게 병합, 배열은 교체.
스택 전용 내용(footgun·판단 기준·테스트 패턴·위험 경로)은 전부 프리셋에 있다. 코어 스크립트와 적대자 프로토콜에는 스택 이름이 나오지 않는다.
이것이 루트 설정이다. 한 저장소에 스택이 여럿이면 폴더마다 설정을 하나씩 더 둔다(아래 워크스페이스).

**언어.** 기준 문장의 언어별 줄(`(Java)` · `(Kotlin)` · `(Python)`)은 그 범위의 프리셋이 아는 언어의 줄만 구현 · 검증 프롬프트에 들어간다(Spring 프로젝트에 Python 줄이 실리지 않는다). 한 스택을 두 언어로 쓰는 프리셋(spring 의 Java · Kotlin)은 언어마다 다른 값(확장자 · 계층 import 규칙의 글롭 · public 메서드를 세는 패턴)을 `languages.<언어>` 에 둔다. project.json(또는 워크스페이스 overrides)에 `"language": "kotlin"` 을 적으면 그 층이 프리셋 바로 위에 얹히고(프로젝트 설정은 여전히 그 위를 덮는다), 기준 문장의 `(Java)` · `(Kotlin)` 줄 가운데 그 언어 줄만 구현 · 검증 프롬프트에 들어간다. 언어를 바꿀 때 overrides 를 걷어 낼 필요가 없다. 비우면 지금처럼 두 언어를 함께 본다. 모르는 언어 · 언어를 고르지 않는 프리셋이면 설정 오류다.

## 워크스페이스

서버 · 웹 · 앱이 한 저장소에 있으면 `project.json` 에 `workspaces` 를 둔다. 폴더마다 프리셋을 하나씩 고른다.

```json
"workspaces": [
  {"name": "server", "dir": "server", "preset": "spring", "overrides": {"build": {"compileCommand": "./gradlew testClasses --console=plain -q"}}},
  {"name": "web", "dir": "frontend", "preset": "nextjs"}
]
```

- **설정.** 워크스페이스의 설정은 `_defaults` → 그 `preset` → 애드온(루트 `addons` 에 자기 `addons` 를 더해 이어 붙임) → `project.json`(`preset` · `addons` · `workspaces` · `build` · `app` · `runtime` 은 빼고) → `overrides` 순서로 덮는다. 배열은 지금처럼 통째로 바뀐다.
  루트 `project.json` 의 값은 모든 워크스페이스에 들어간다. 그래서 `loop` · `state` · `approval` 같은 프로젝트 전체 값은 어느 설정에서 읽어도 같다. 거꾸로, 스택에 묶인 값(`testGuard` · `source` · `rules` 의 패턴)은 루트가 아니라 그 워크스페이스의 `overrides` 에 적는다.
  `build` · `app` · `runtime` 은 폴더에 묶여 있어 물려받지 않는다. 루트 `build` 는 어느 워크스페이스에도 없는 파일(문서 등)을 바꾼 기능에서만 돈다.
  `overrides` 에는 프로젝트 전체 값(`loop` · `state` · `guard` · `governingDoc` · `figma` · `designDocsDir` · `rules.driftIgnore` · `design.docsDir` · `review.maxDiffLines`)을 적지 못한다. 이름 · `dir` 가 겹치거나, `dir` 에 `..` 가 있거나, 없는 프리셋을 고르면 설정 오류(exit 3)다.
  확인은 `harness config --workspace server`, 파일 하나가 따르는 설정은 `harness config --for frontend/src/app/page.tsx` 다.
- **파일이 따르는 설정.** `dir` 가 가장 긴 접두사인 워크스페이스다. 경로 조각 단위로 맞춘다(`frontend` 는 `frontend-admin/` 을 품지 않는다). 어디에도 없으면 루트이고, 이름은 `-` 로 적는다.
  글롭과 경로 정규식(`approval.riskGlobs` · `rules.forbiddenImports[].files` · `source.mainGlobs` · `source.testPathPattern`)은 워크스페이스 기준 경로로 먼저, 그다음 저장소 기준 경로로 맞춘다. 프리셋이 저장소 루트 기준(`src/*` · `supabase/migrations/*`)으로 쓰여 있기 때문이다.
- **기능.** 원장의 `workspaces` 에 그 기능이 바꿀 워크스페이스를 적는다. 설계 문서 기능 분해의 "워크스페이스" 열에서 `design import` 가 옮기고, `feature add|edit --workspaces a,b` 로도 적는다. 바꾸면 판정을 받은 기능은 게이트부터 다시 한다.
  게이트와 기준이 쓰는 워크스페이스는 선언 ∪ 이번 변경이 건드린 곳이다. 선언했지만 아직 건드리지 않은 곳도 컴파일한다 — 서버 API 를 바꾼 기능은 웹이 여전히 컴파일돼야 끝난다. 선언하지 않았는데 건드린 곳도 돌고, 검증 컨텍스트가 그렇다고 알린다. 이름을 바꿔 다른 워크스페이스로 옮긴 파일은 두 곳을 다 센다. 문서만 바꾼 기능은 루트 게이트만 돈다.

| 단계 | 워크스페이스가 있을 때 |
|---|---|
| check · 크기 | 파일마다 그 파일의 설정 |
| 컴파일 · 포맷 | 기능의 워크스페이스마다 그 폴더에서(`cd frontend && …`), 빌드 잠금 안에서. 단계 이름이 `컴파일(web)` 이라 같은 실패의 반복도 워크스페이스마다 갈린다 |
| 테스트 약화 | 전체를 한 번 보되, 테스트 파일을 워크스페이스별로 묶어 그 패턴으로 세고 비교한다(`server: assertion 12 → 10`). 패턴이 없는 묶음은 보지 않고, 사전 점검이 "테스트 약화를 감시하지 않는 워크스페이스" 로 알린다. 테스트를 다른 워크스페이스로 옮기면 옮긴 쪽 합계가 줄어 실패한다 |
| acceptance | 저장소 루트에서 한 번. 설계 문서에 `cd server && …` 로 적는다 |
| 실행 렌즈 | `runtime.enabled` 인 워크스페이스마다 그 폴더에서. 결과는 원장 `lastRuns[]` 에 워크스페이스마다 하나 |
| 기능의 워크스페이스 | 원장에 선언한 것 ∪ 이번 변경이 건드린 것. 둘 다 비면(drift 로 다시 연 기능 · 이미 구현돼 있던 기능) 루트와 폴더가 있는 워크스페이스 전부 — 루트 build 가 빈 모노레포에서 컴파일 없이 통과하지 않게 |
| 기준 · 대조표 · footgun | 기능의 워크스페이스(루트 파일을 바꿨으면 루트도)의 것을 합친다. 같은 기준 파일은 한 번. 구현 프롬프트 · 검증 프롬프트 · 대조표 판정이 같은 범위를 쓴다. 구현 프롬프트에 "워크스페이스: server (server/ · spring) — 빌드는 그 폴더에서 `…`" 줄과 그 폴더의 포맷 명령이 들어간다 |
| 기본 동작 점검 | 루트 ∪ 그 설계 문서의 워크스페이스 항목만 요구한다. `design new 이름 --workspaces a,b` 는 그 항목만 표에 미리 넣는다(없으면 전부) |
| MCP | 같은 이름은 하나로 모으고 권한 워크스페이스를 단다. 루프는 그 워크스페이스의 기능(게이트가 돈 워크스페이스 — 선언하지 않고 건드린 곳도)의 검증자에게만 지시를 붙인다. `{startCommand}` 는 `cd frontend && npm run dev` 가 된다 |
| 허용 규칙 · ci | 워크스페이스마다의 빌드 명령(컴파일 · 테스트 · 포맷)도 넣고 돌린다. 폴더가 아직 없는 워크스페이스는 ci 가 건너뛴다 |
| 사전 점검 | 포맷 검사를 워크스페이스마다 그 폴더에서 돌린다. 폴더가 아직 없으면 알리고 건너뛴다(그 워크스페이스를 선언한 기능은 그 폴더의 빌드 명령이 있으면 게이트에서 실패한다). 원장의 기능이 설정에 없는 워크스페이스를 가리키면 루프를 시작하지 않는다 |

`workspaces` 가 없는 프로젝트는 넣기 전과 출력이 글자 하나 다르지 않다. `tests/golden/no-workspaces/` 에 넣기 전 코드의 출력(설정 · check · 프롬프트 · 원장 · 설계 · 허용 규칙 · MCP · 사전 점검)이 있고, 테스트가 매번 비교한다.
