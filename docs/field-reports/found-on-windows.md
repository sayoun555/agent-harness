# Windows 지원에서 찾은 것

목차: [README](README.md)

CI 에 Windows(Git Bash) 실행기를 붙이자 테스트 181개 중 109개가 실패했다. 하네스 본체의 원인은 셋, 나머지는 테스트 쪽 경로 표기였다. Windows 용 하네스를 따로 만들지 않고, OS 차이를 `lib/platform.sh` 한곳에서 흡수한다.

- 실행기를 붙인 커밋은 10a0927(2026-10-19)이다. 고침은 2026-10-19~20 의 커밋들에 있다.
- 같은 커밋이 `.gitattributes` 에 `* text=auto eol=lf` 를 넣었다. 셸 스크립트를 CRLF 로 받으면 bash 가 못 읽는다(파일 주석).
- 본체의 원인 셋은 항목 1~3, 시험 쪽은 항목 4~5, CI 시간은 항목 6 이다.
- Windows 만 따로 보는 시험은 거의 없다. Windows 에서 같은 tests/run.sh · 시뮬레이션 · 퍼즈를 돌리는 것이 시험이다.

## 1 — jq.exe 의 CRLF 때문에 상태 · 경로 비교가 어긋났다

**보고.** 상태 · 경로 비교가 거의 모두 어긋났다(`애드온이 없다: supabase` 뒤에 줄바꿈).

**원인.** 네이티브 `jq.exe` 는 줄 끝을 CRLF 로 낸다. `$(jq -r …)` 로 받은 값 끝에 `\r` 이 붙었다.

**반영.** (599c8d5 · a656eff)
- `lib/platform.sh` 를 새로 두었다. `lib/common.sh` 와 tests/run.sh 가 source 한다.
- Windows 의 bash(Git Bash · MSYS2 · Cygwin, `$OSTYPE` 이 msys* · cygwin*)에서만 `jq` 를 `command jq --binary` 로 감싼다.
- 판정 결과는 `WINDOWS_SHELL` 변수로 남겨 다른 곳도 쓴다(a656eff).

**왜 이렇게 고쳤나.**
- `--binary` 는 LF 를 그대로 낸다(platform.sh 주석).
- 함수 하나로 감싸, jq 를 부르는 곳을 고치지 않고 한곳에서 흡수한다(599c8d5 제목).
- OS 판정은 `$OSTYPE` 으로 한다. bash 변수라 프로세스를 띄우지 않는다. Windows 에서는 프로세스 하나가 비싸다(platform.sh 주석, 항목 6).
- 버린 방법: 확인하지 못함.

**시험.** 이 항목만 보는 시험은 없다. run.sh 의 시험 대부분이 상태를 `jq -r` 로 읽어 비교한다(`status_of` · `field_of`). Windows 에서 돌리면 그것이 지킨다. 커밋 599c8d5.

## 2 — Git Bash 에 shasum 이 없었다

**보고.** 원장 명령이 `필요한 명령이 없다: shasum` 으로 멈췄다.

**원인.**
- Git Bash 에는 perl 의 `shasum` 이 없고 `sha1sum` 만 있다.
- `commands/feature.sh` 가 시작할 때 `require_commands git jq shasum` 으로 확인했다.
- 기준 버전(`criteria_version`, lib/criteria.sh)과 실패 지문(`failure_fingerprint`, lib/features.sh)도 `shasum` 을 불렀다.

**반영.** (a656eff) `SHA1_COMMAND`(lib/platform.sh)가 `shasum` 이 있으면 그것, 없으면 `sha1sum` 이다. 위 세 곳이 이 변수를 쓴다.

**왜 이렇게 고쳤나.**
- 둘의 출력이 같다. 원장에 이미 적힌 해시(기준 버전 · 실패 지문)가 OS 를 옮겨도 그대로 맞는다(platform.sh 주석).
- 버린 방법: 확인하지 못함.

**시험.** 이 항목만 보는 시험은 없다. Windows 에서 원장 명령을 부르는 run.sh 시험이 지킨다. a656eff.

## 3 — (예방) 훅이 받는 Windows 경로의 역슬래시

**보고.** (예방, 실측 아님) 훅이 편집 파일을 프로젝트 기준 경로로 바꾸지 못할 수 있다.

**원인.**
- Windows 프로그램은 경로를 `C:\Users\…` 로 넘긴다. Claude Code 훅 입력의 실제 형식은 확인하지 않았다.
- 경로 정규화(`canonical_path`, lib/common.sh)가 쓰는 `dirname` · `cd` 는 `/` 만 구분자로 본다.

**반영.**
- `canonical_path` 가 Windows 에서 `\` 를 `/` 로 바꾼다(a656eff).
- 처음 기록(7b3fda7)은 "Windows 의 Claude Code 는 훅 입력에 `C:\Users\…` 를 넘기고" 라고 단정했다. 형식을 확인하지 않았으므로 37b365a 에서 "예방, 실측 아님" 으로 고쳤다.
- 뒤에 플러그인 설치 경로 비교(`comparable_path`, lib/agents.sh)가 이 함수를 쓰고, Windows 에서는 대소문자도 맞춘다(f8c31fe, 보고 J).

**왜 이렇게 고쳤나.** 확인하지 못함 — 기록은 위 원인뿐이다. 실측하지 않고 넣은 이유도 기록에 없다.

**시험.** 없음 — `\` 경로를 넣는 시험은 찾지 못했다. a656eff.

## 4 — 시험의 루트 표기가 하네스와 달랐고, 줄인 PATH 에서 jq 가 사라졌다

**보고.**
- 테스트가 하네스와 다른 루트 표기(`/c/…` 대 `C:/…`)로 비교했다.
- 외부 도구를 숨기려고 줄인 PATH(`/usr/bin:/bin`)에서 jq 까지 사라졌다.

**원인.**
- git 은 `C:/…`, `$PWD` 는 `/c/…` 로 낸다. 하네스는 루트를 git 최상위로 구하고, 시험은 `$(pwd -P)` 로 비교했다(a656eff 의 diff).
- Windows 의 jq 는 `/usr/bin` 밖에 있다.

**반영.**
- 시험도 루트를 git 최상위로 구한다(`project_root`, tests/run.sh, a656eff).
- 줄인 PATH 는 `path_without_extras` 로 만든다. jq 를 부르는 작은 스크립트를 둔 폴더를 붙인다(a656eff).
- 뒤에 git 도 같이 남겼다. Windows Git Bash 의 git 은 `/mingw64/bin` 에 있어 "필요한 명령이 없다: git" 으로 멈췄다(1331e48).
- 같은 커밋에서, Git Bash 가 jq.exe 에 넘기는 `/tmp/…` 인자를 `C:/…` 로 바꿔 적는 것도 시험 쪽에서 맞췄다(1331e48).

**왜 이렇게 고쳤나.**
- 하네스와 같은 방법으로 루트를 구해야 표기가 같다(run.sh 주석).
- 외부 도구(claude · uimatch)는 숨기고, 하네스가 꼭 쓰는 jq 는 남긴다(run.sh 주석).
- 버린 방법: 확인하지 못함.

**시험.**
- 도우미를 쓰는 시험: `test_path_workflow_is_a_copy_inside_the_project`(`project_root`) · `test_mcp_unknown_without_claude_cli` · `test_figma_skips_without_engine_or_token`(`path_without_extras`) 등. a656eff.
- `/tmp` 인자 변환을 맞춘 시험: `test_design_references_reach_design_implement_and_review`. 1331e48.
- 1331e48 의 두 고침은 Windows 에서 다시 돌려 보지 않았다(docs/guide/limits.md).

## 5 — 시뮬레이션이 Windows 경로를 bash 에 넘기지 못했다

**보고.** 시뮬레이션이 bash 에 경로를 넘기지 못했다.

**원인.**
- Node 의 `D:\a\…` 를 bash 명령 문자열에 넣으면 bash 가 역슬래시를 이스케이프로 먹었다.
- 같은 종류가 셋 더 있었다.
  - PATH 구분자가 Windows 에서는 `;` 다.
  - `import()` 는 Windows 절대 경로를 URL 이 아니라서 거부한다.
  - 경로를 넣은 정규식에서는 `\` 가 이스케이프가 된다.

**반영.**
- `bashPath`(tests/sim-helpers.mjs)가 `\` 를 `/` 로 바꾼다. `HARNESS` 경로와 병렬 시뮬레이션의 워크트리 경로가 쓴다(b39118a · 321d65b).
- PATH 는 `path.delimiter` 로 잇는다(b39118a).
- 워크플로우는 `pathToFileURL(file).href` 로 불러온다(0c80264).
- 복구 시뮬레이션의 루트 단언은 정규식 대신 문자열 포함으로 본다(76da51c).

**왜 이렇게 고쳤나.**
- 각 고침의 이유는 위 원인 그대로다(sim-helpers.mjs · workflow-sim-recovery.mjs 주석).
- 경로 바꾸기를 `bashPath` 도우미 하나로 모았다(321d65b 제목).
- 버린 방법: 확인하지 못함.

**시험.** 시뮬레이션 자체(tests/workflow-sim*.mjs)를 Windows 에서 돌리는 것이 시험이다. 이 항목만 보는 시험은 없다. b39118a · 0c80264 · 321d65b · 76da51c.

## 6 — Windows CI 가 3시간 걸렸다

**보고.** Windows CI 가 3시간 걸렸다(테스트 50분 · 퍼즈 2시간, macOS 는 합쳐 15분).

**원인.** 하네스는 명령마다 jq · git 프로세스를 많이 띄운다. Windows 는 프로세스 하나가 열 배쯤 비싸다.

**반영.**
- 퍼즈는 Windows 에서 시드 6개, 다른 OS 는 40개로 돈다(.github/workflows/test.yml `fuzz-seeds`, 161b416).
- 뒤 단계는 앞 단계가 실패해도 돈다(`if: ${{ !cancelled() }}`, 76da51c). OS 하나가 실패해도 나머지 OS 는 돈다(`fail-fast: false`, 10a0927).
- 뒤에 CI 를 손으로만, 고른 OS 로 돌게 바꿨다(1331e48). 비공개 저장소라 Actions 분을 Windows 2배 · macOS 10배로 센다. 올릴 때마다 세 OS 로 돌리자 한 달 몫을 하루에 썼다.

**왜 이렇게 고쳤나.**
- 퍼즈가 보는 원장 규칙은 OS 와 무관하다. Windows 에서는 OS 차이가 퍼즈 경로에서도 깨지지 않는지만 본다(test.yml 주석).
- 앞 단계가 실패해도 돌리는 이유: 한 번에 다 본다(test.yml 주석).
- 프로세스 수 자체를 줄이는 방법을 검토했는지는 확인하지 못함.

**시험.** 없음 — CI 설정이다. 161b416 · 76da51c.

## 남은 한계

- 실제 Windows 의 Claude Code 에서 설치 · 훅 · 루프를 돌려 보지는 않았다.
- 명령 하나가 macOS 보다 열 배쯤 느리다.
- 0.3.16 을 CI 로 돌렸을 때(2026-12-02) 시험 309개 통과 · 3개 실패였다. 지금 상태는 [docs/guide/limits.md](../guide/limits.md) 에 있다.
