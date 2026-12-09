# 설치와 쓰기

[안내 목차](README.md) · [기능 목록](../../README.md)

아래 명령의 `harness` 는 프로젝트 안의 `.harness/bin/harness` 다. 설치하면 생긴다.

## 설치

필요한 것: `bash`, `git`, `jq`, Claude Code. macOS 기본 bash 3.2 에서도 돈다.
Windows 는 Git for Windows 의 Git Bash 에서 돈다. CI 는 손으로 고른 OS 에서 돈다(`gh workflow run test -f os=windows-latest`). 0.3.16 에서 세 OS 로 돌렸을 때 Ubuntu · macOS 는 통과, Windows 는 시험 3개가 실패했다(아래 알려진 한계). WSL 안에서는 리눅스와 같다.

쓰려는 프로젝트 폴더에서 한 줄. 다시 실행하면 업데이트다.

```bash
curl -fsSL https://raw.githubusercontent.com/sayoun555/agent-harness/main/install.sh | bash
```

하는 일은 세 가지다.
1. 하네스를 `~/.agent-harness` 에 받는다.
2. 이 프로젝트에 끼운다. 스택(android · spring · nextjs · python · unreal · generic)은 빌드 파일 내용으로 자동 감지하고(Unreal 은 루트의 `.uproject`, Python 은 루트의 `pyproject.toml`), 직접 고르려면 `| bash -s -- --preset spring`.
3. Claude Code 플러그인을 **이 프로젝트에만** 켠다. 다른 프로젝트에는 스킬도 훅도 로드되지 않는다.

끝나면 `.harness/`, `.claude/settings.json`, `.gitignore` 를 커밋한다. 팀원이 clone 하면 같은 설정을 받는다.

**플러그인 업데이트.** 플러그인이 켜진 프로젝트에서는 `.harness/bin/harness` 가 플러그인 캐시의 하네스를 실행한다. 캐시는 버전마다 폴더(`~/.claude/plugins/cache/agent-harness/agent-harness/<버전>/`)라서, 새 버전을 받으려면 아래 순서를 밟고 Claude Code 를 다시 연다 — 다시 열어야 세션 시작 훅이 `.harness/bin/harness` 를 새 버전으로 바꾼다.

```bash
claude plugin marketplace update agent-harness
claude plugin update agent-harness@agent-harness --scope project   # 설치한 범위에 맞춘다
cat .harness/bin/harness                                           # 경로의 버전을 확인한다
```

플러그인이 낡으면 루프가 전용 에이전트를 찾지 못해 기본 에이전트로 돈다(도구 제한이 빠지고 시작 비용이 다섯 배쯤 된다). 루프 결과의 `agentsFallback` · 보고서의 이상 신호로 알 수 있다. git 훅은 init 한 하네스 폴더(`~/.agent-harness`)의 것을 쓴다.

**플러그인 설치 범위.** 프로젝트 설정에서 켜는 것(`enabledPlugins`)과 설치는 따로다. `project` · `local` 범위 설치는 설치할 때의 폴더에서만 실린다. 다른 폴더에만 설치돼 있으면 전용 에이전트 정의가 없어 루프가 조용히 기본 에이전트로 돌았다. 지금은 사전 점검이 `claude plugin list` 로 이 프로젝트에 닿는 설치(사용자 범위, 또는 이 폴더의 프로젝트 · 로컬 범위)를 찾고, 없으면 모델을 부르기 전에 멈추고 `claude plugin install agent-harness@agent-harness --scope project` 를 알려 준다. `claude` 가 없거나 목록을 읽지 못하면 켜짐 설정만 믿는다.

**git 에 아무것도 남기지 않으려면** `| bash -s -- --local --no-commit`.

**Next.js.** `nextjs` 프리셋의 컴파일은 `next typegen` 뒤 `tsc --noEmit` 이다. 라우트 타입은 dev · build 때만 만들어져, 앞 빌드가 남긴 낡은 타입이 옮긴 페이지의 옛 경로를 가리키면 코드가 맞아도 게이트가 TS2307 로 막혔다(현장 보고 AB2). typegen(Next 15.5+)이 다시 만들고 dev 서버가 없으면 `.next/dev/types` 를 지운다. 더 오래된 Next 는 typegen 없이 예전처럼 tsc 만 돈다. 따로 둔 distDir(`.next-e2e` 등)의 타입이 tsconfig 에 들어 있으면 프로젝트가 `compileCommand` 를 다시 적는다.

**Python.** `python` 프리셋은 uv · pytest · ruff 를 쓴다(`uv run pytest -q` · `uv run ruff format --check .`, 컴파일 단계는 없다 — 타입 검사를 쓰면 `compileCommand` 에 넣는다). 기준은 공통 + 백엔드, 기본 동작 점검은 spring 과 같은 S1~S9 다(서버가 아닌 도구 저장소면 설계에서 "해당 없음" 으로 둔다). 새 저장소는 init 때 `pyproject.toml` 이 없을 수 있다 — 빌드 명령은 그 파일이 생긴 뒤에 돈다(`build.requiresFiles`). 골격 기능이 그 파일을 만들면 그 기능의 게이트부터 컴파일 · 포맷 · 테스트가 돈다. 한 번 생긴 빌드 파일이 없어지면 건너뛰지 않는다.

**Unreal(초안).** 실제 엔진으로 아직 돌려 보지 않았다. Epic Games Launcher 로 Unreal Engine 5 를 설치하고(macOS 는 Xcode 도), 루트에 `.uproject` 가 있는 저장소에서 init 하면 `unreal` 프리셋이 붙는다. init 은 빌드(UnrealBuildTool 로 `<프로젝트>Editor` 빌드) · 테스트(에디터를 화면 없이 띄워 `<프로젝트>` 로 시작하는 자동화 테스트를 돌리고 보고서의 실패 수를 본다) 명령을 프로젝트 이름 · `EngineAssociation` 버전 · OS 에 맞춰 project.json 에 쓴다. 엔진이 기본 설치 경로가 아니면(소스 빌드 · Linux) `UE_ROOT` 를 둔다. 빌드 산출물 폴더(`Binaries/` · `Intermediate/` · `Saved/` · `DerivedDataCache/`)는 무시 목록에 넣는다 — 하네스는 untracked 파일도 변경으로 보기 때문이다. 프리셋의 `ignorePaths` 가 그 목록이다.

**애드온.** 스택은 프리셋 하나지만, 함께 쓰는 서비스 · 인프라는 애드온으로 여러 개 얹는다. 저장소에 흔적이 있으면 자동으로 붙는다(`supabase/config.toml` · `@supabase/supabase-js`, `*.tf`). 직접 고르려면 `| bash -s -- --addons supabase,terraform`.

| 애드온 | 더하는 것 |
|---|---|
| `supabase` | 위험 파일(마이그레이션 · config) 승인, 공개 환경 변수의 service_role 키 차단, 기본 동작 점검 SB1~SB7(RLS · 키 노출 · 스토리지 권한 · 마이그레이션 · 인증 흐름 · 실시간 구독 · 함수 비밀), RLS 관련 검증 주의 사항 |
| `terraform` | Oracle Cloud · AWS · GCP · Azure 공통. `.tf` 변경은 사람 승인, 기본 동작 점검 IF1~IF7(상태 저장소 · 비밀 · 공개 범위 · 최소 권한 · 삭제 보호 · 비용 · 환경 분리), 열린 인바운드 · 코드 속 비밀 · 재생성 같은 검증 주의 사항 |

애드온은 프리셋의 목록(점검 항목 · 위험 파일 · 주의 사항)에 더하기만 하고, 컴파일 명령 같은 하나뿐인 값은 바꾸지 않는다.

| 옵션 | 하는 일 |
|---|---|
| `--local` | 추적 대상 파일을 건드리지 않는다. 무시 목록은 `.git/info/exclude`, 플러그인은 `.claude/settings.local.json`, 설계 문서는 `.harness/design/` |
| `--no-commit` | 하네스가 커밋·브랜치·ref 를 만들지 않는다 (`loop.autoCommit: false`). 기록은 원장과 기준선에만 남는다 |

## 쓰기: Claude Code 에서 말로

| 이렇게 말하면 | 하네스가 하는 일 |
|---|---|
| "이 코드 완성품으로 만들어 줘", "설계부터 해 줘" | 설계 기준으로 설계 문서 작성 → 사람이 정할 결정을 한꺼번에 질문 → 검사·독립 검토 → 확인하면 원장에 추가 |
| "PLAN.md 보고 기능 목록 만들어 줘" | 기능과 acceptance 명령을 표로 제안 → 확인하면 원장에 추가하고 원장만 커밋 |
| "루프 돌려 줘" | 사전 점검 → feature-loop 실행 → 통과·판단 필요·승인 대기·막힘·MCP 제안 요약 |
| "루프는 안 써", "하나씩 해 줘" | 루프 없이 기능마다 구현 서브에이전트 → 게이트 → 검증 서브에이전트 → 기록 (스킬 2B) |
| "어디까지 됐어", "막힌 거 뭐 있어" | 원장 상태와 막힌 이유 |
| "캐싱은 Redis로 해" | 판단을 기다리던 기능에 결정을 붙여 다시 대기열에 |
| "결제 기능 승인해 줘" | 보관한 변경(브랜치 또는 패치)의 diff 를 보여 주고 승인 |
| "그거 다시 해 줘" | 원인을 확인한 막힌 기능을 다시 대기열에 |
| "루프 어디까지 돌았어", "루프 멈춰" | `loop status` 로 상태를 보여 주고, 멈춤은 지금 기능을 마치고(`loop stop`) — "당장" 이면 `--now` |
| "한도 풀리면 다시 돌려" | `loop run --detach --wait-for-reset` 으로 떼어 띄운다 |
| "그 결정 바뀌었어, 다시 해 줘" | 통과한 기능을 다시 열고(`feature reopen`) 새 요구를 적는다 |
| "기능마다 비용 얼마나 썼어" | 보고서의 기능당 비용 · 실행 합계 절을 보여 준다 |
| "라벨 다 달았어", "고정본 넣었어" | 그 사람 작업을 끝내(`human done`) 기다리던 기능을 푼다 |
| "오늘 조사한 거 기록해 둬" | 루프 밖에서 한 일을 `trace note` 로 남긴다 — 보고서의 "메모" 에 모인다 |

스킬은 첫 단계에서 `.harness/project.json` 이 있는지 확인하고, 없으면 한 줄만 알리고 끝난다.
훅은 모델 밖의 셸 스크립트라 하네스가 없는 곳에서는 출력 없이 끝난다(토큰 0).
