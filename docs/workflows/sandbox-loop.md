# 샌드박스 루프

[목차](README.md) · 안내: [guide/loop.md](../guide/loop.md) "샌드박스 루프" · macOS 의 브라우저: [sandbox-browser.md](sandbox-browser.md) · 경위: [T1~T4](../troubleshooting/sandbox-loop.md) · [T8](../troubleshooting/T08-sandbox-build-toolchains.md) · [T13](../troubleshooting/T13-macos-sandbox-chromium-and-file-watch.md) · 현장 보고: [W](../field-reports/W-sandbox-toolchains.md) · [Z8](../field-reports/Z-light-mode-second-run.md)

## 한 줄 요약

샌드박스를 켜고(`harness options on sandbox`) `loop run` 을 부르면, 하네스가 이 기계에서 켤 수 있는지 먼저 보고 Claude Code 샌드박스 설정(`--settings` JSON)을 만들어 사람 없는 claude 에 넘긴다. 그 안의 셸 명령은 작업 폴더 밖에 쓰지 못하고, 허용 주소 밖과 통신하지 못하고, 비밀 파일을 읽지 못한다.

## 그림

**전체 흐름** — 켜기부터 격리 안 · 밖으로 갈리는 곳까지.

![샌드박스 루프 — 개요](img/sandbox-loop.svg)

![샌드박스 루프 — 자세히](img/sandbox-loop.detail.svg)

**사전 점검** — 모델을 부르기 전에 이 기계에서 켤 수 있는지, 무엇을 열었는지.

![사전 점검 — 개요](img/sandbox-loop-preflight.svg)

![사전 점검 — 자세히](img/sandbox-loop-preflight.detail.svg)

**설정 JSON 만들기** — 프리셋 · 프로젝트 · 워크스페이스의 목록이 `--settings` 한 줄이 되기까지.

![설정 JSON 만들기 — 개요](img/sandbox-loop-settings.svg)

![설정 JSON 만들기 — 자세히](img/sandbox-loop-settings.detail.svg)

그림은 `flows/sandbox-loop.json` · `flows/sandbox-loop-preflight.json` · `flows/sandbox-loop-settings.json` 에서 그린다(`harness flow render sandbox-loop`).

## 단계

1. **사람 → 켜기** → `options on sandbox` 가 `loop.headless.sandbox.enabled = true` 를 적는다. 못 켜는 기계면 경고. `commands/options.sh:cmd_on` · `lib/options.sh:option_problem`
2. **사람 → loop run** → 대화 세션의 루프는 이 길이 아니다(세션의 `/sandbox`). `commands/loop.sh:cmd_run`
3. **하네스 → 사전 점검** → 못 켜면 모델을 부르지 않고 종료 1. `commands/loop.sh:ready_or_exit` · `commands/feature/prepare.sh:check_sandbox_ready`
4. **하네스 → 설정 JSON 만들기** → 고정 값 넷 · api.anthropic.com · 합친 목록 · env. `lib/sandbox.sh:sandbox_settings_json`
5. **하네스 → claude 인자** → `--settings <JSON>` 을 더한다. `--dry-run` 이면 출력하고 끝. `commands/loop.sh:claude_command`
6. **하네스 → headless claude 띄우기** → 잠금 · 기록 · exec · trace. `commands/loop.sh:run_once`
7. **Claude Code → 샌드박스 켜기** → Seatbelt · bubblewrap. 못 켜면 `failIfUnavailable` 로 멈춘다. (Claude Code)
8. **셸 명령 → 격리 안에서** → Bash 와 그 자식(빌드 · 테스트 · 게이트 · 사용량 읽기). `lib/common.sh:temp_file` · `commands/loop.sh:cmd_tick`
9. **Claude Code → 격리 밖: 파일 도구 · MCP · 훅** → 권한 규칙이 맡는다. `denyRead` 는 Read 막음 규칙으로도 넘긴다. (Claude Code) · `lib/sandbox.sh:sandbox_settings_json`
10. **하네스 → 막힌 기록 모으기** → 세션이 끝나면 대화 기록의 Bash 결과에서 막힌 통신 · 쓰기를 세어 trace · 끝 줄 · 보고서에. 열지는 않는다. `commands/loop.sh:record_sandbox_violations` · `lib/sandbox.sh:sandbox_violations_json`

### 사전 점검 — 이 기계에서 샌드박스를 켤 수 있나

1. **loop run → 점검 부르기** → 모델 전에 `feature preflight --json`. `commands/loop.sh:ready_or_exit`
2. **사전 점검 → 선택 기능 첫 줄** → "켜짐: 샌드박스 루프 / 꺼짐: …". `lib/options.sh:options_summary_line`
3. **사전 점검 → 이 OS 에서 켤 수 있나** → `sandbox-exec` · `bwrap`+`socat` + bwrap 한 번 돌려 보기 · 그 밖은 불가. `lib/sandbox.sh:sandbox_platform_problem` · `sandbox_bwrap_problem`
4. **사전 점검 → 연 것 알리기** → 통신 · 쓰기 · 더 연 것 · 환경 변수 이름. `commands/feature/prepare.sh:check_sandbox_ready`
5. **사전 점검 → 샌드박스 밖 명령** → `excludedCommands` 를 따로. `check_sandbox_ready`
6. **사전 점검 → 이 OS 에서 효과 없는 것** → Linux 의 macOS 전용 설정 · macOS 의 Playwright. `lib/sandbox.sh:sandbox_platform_notes`
7. **사전 점검 → 판정** → problems 가 있으면 "모델을 부르지 않았다", 종료 1. `commands/feature/prepare.sh:cmd_preflight`
8. **사람 → 읽고 고치기** → 막히면 `project.json` 목록에 더한다. (사람)

### 설정 JSON 만들기 — 프리셋 · 프로젝트 · 워크스페이스

1. **설정 층 → 층 쌓기** → `_defaults` → 프리셋 → 애드온 → `project.json`, 배열은 교체. `lib/common.sh:load_config`
2. **하네스 → 워크스페이스마다 읽기** → 루트 + 워크스페이스마다 꺼내 배열로. `lib/sandbox.sh:sandbox_lists_json`
3. **샌드박스 밖 셸 → env 계산** → `envFromCommands` 를 지금 셸에서, 10초. `lib/sandbox.sh:sandbox_env_json`
4. **하네스 → 고정 값 넷** → enabled · failIfUnavailable · allowUnsandboxedCommands false · autoAllowBashIfSandboxed. `sandbox_settings_json`
5. **하네스 → 통신** → 합집합 + api.anthropic.com, 로컬 포트 · 소켓 · Mach 조회. `sandbox_settings_json`
6. **하네스 → 파일 · 밖 명령 · env** → allowWrite · denyRead(+ 같은 목록의 `Read(…)` 막음 규칙) · excludedCommands · env. `sandbox_settings_json`
7. **하네스 → JSON 한 줄** → loop run 과 사전 점검이 같은 JSON 을 쓴다. `sandbox_settings_json`

## 코드 단위 — 무엇을 왜

### `commands/options.sh:cmd_on` · `lib/options.sh:option_problem`

- **하는 일:** `.harness/project.json` 의 `loop.headless.sandbox.enabled` 를 `true` 로 적는다. 루프가 돌고 있으면 거부한다. `option_problem` 이 `sandbox_platform_problem` 을 불러, 이 기계에서 못 켜면 "⚠️ 켰지만 지금은 쓰이지 않는다: …" 를 덧붙인다.
- **왜 기본이 꺼짐:** Windows · WSL1 · bubblewrap 없는 Linux 에서는 켜면 루프가 시작하지 않는다. 허용 목록에 없는 저장소를 쓰는 빌드는 막힌다. macOS 에서는 Playwright 의 Chromium 이 샌드박스 안에서 뜨지 않아 브라우저만 밖 좁힌 격리로 띄운다 — 바깥 주소는 열리지 않는다(`presets/_options.json` whyOff, [sandbox-browser.md](sandbox-browser.md)).
- **왜 명령이 따로:** "하네스는 기본 샌드박스 맞지?" 라는 질문에서, 꺼 둔 기능을 하네스가 어디서도 말하지 않았던 것이 드러났다(현장 보고 U1). 시험: `test_options_warn_when_enabled_feature_cannot_run`.

### `commands/loop.sh:cmd_run` · `ready_or_exit`

- **하는 일:** 인자를 읽고 → `ready_or_exit`(사전 점검 · 할 일) → `claude_command` → `--dry-run` 이면 명령줄과 프롬프트를 출력하고 끝, 아니면 잠금 · `run_once`.
- **왜 점검이 설정보다 먼저:** 실패하거나 할 일이 없으면 토큰을 쓰지 않고 끝난다(머리 주석). `--dry-run` 도 점검을 거친다 — 아래 예시의 MINGW64 흉내에서 dry-run 이 종료 1 로 멈췄다.
- **`ready_or_exit` 이 기다리는 경우:** `--wait-for-reset` 이고 problems 가 사용량 한 줄뿐일 때만이다. 샌드박스 문제가 섞이면 바로 "사전 점검 실패 — 모델을 부르지 않았다" 로 끝난다.

### `commands/feature/prepare.sh:check_sandbox_ready`

- **하는 일:** 꺼져 있으면 아무것도 안 한다. 켜져 있으면 `sandbox_platform_problem` 이 낸 문제를 problems 에 넣고, 없으면 `sandbox_settings_json` 을 만들어 연 것 · 샌드박스 밖 명령 · OS 별 주의를 notes 에 넣는다.
- **왜:** claude 도 `failIfUnavailable` 로 멈추지만 모델을 부르기 전에 알린다. 빌드가 막히면 여기 보이는 목록에 더한다(함수 앞 주석). 더 연 것까지 보이는 것은 현장 보고 W1 반영이다.
- **알아 둘 것:** 사전 점검은 `bash commands/feature.sh preflight` 로 따로 돈다. 그래서 `envFromCommands`(예: `/usr/libexec/java_home`)가 loop run 한 번에 두 번 돈다 — 점검에서 한 번, `claude_command` 에서 한 번.
- **시험:** `test_preflight_stops_sandbox_loop_where_it_cannot_run` · `test_sandbox_joins_workspace_stacks`.

### `lib/sandbox.sh:sandbox_platform_problem`

- **하는 일:** `uname -s` 가 Darwin 이면 `/usr/bin/sandbox-exec` 실행 가능, Linux 면 `bwrap` · `socat` 이 PATH 에 있는지 본다. 그 밖은 "이 OS(…)에서는 샌드박스를 켤 수 없다". 안 되면 한 줄, 되면 빈 출력.
- **왜:** Claude Code 샌드박스가 macOS 는 Seatbelt, Linux · WSL2 는 bubblewrap 을 쓴다(머리 주석).
- **WSL1:** `uname -s` 가 Linux 라 패키지만 보면 지나간다. 커널 이름(`uname -r`)이 "Microsoft" 면 WSL1 로 보고 멈춘다(WSL2 는 "microsoft-standard-WSL2"). 예전에는 알아보지 않아 claude 의 `failIfUnavailable` 에서야 멈췄다 — 이 문서를 쓰며 찾아 0.3.22 에서 고쳤다. WSL1 에서 실제로 돌려 본 기록은 확인하지 못함(커널 이름은 Microsoft 문서의 형식).
- **bubblewrap 을 돌려 보고, 안에서 한 겹 더(0.3.32, `sandbox_bwrap_problem`):** 패키지가 있어도 샌드박스가 못 도는 기계가 있다. 바깥 bwrap 을 돌리고, 되면 그 안에서 `unshare -Ur`(user namespace 한 겹 더)를 돌린다. Claude Code 샌드박스의 seccomp 층이 그 일을 한다. 예전에는 모델을 부른 뒤 claude 의 `failIfUnavailable` 에서야 멈췄다.
  - 왜 한 겹 더: 맨 Ubuntu 24.04 러너에서 바깥 bwrap 은 됐는데 sandbox-runtime 은 `nested userns is capability-restricted` 로 실패했다. 상태 넷에서 이 탐침만 sandbox-runtime 과 성패가 같았다(T35).
  - 고칠 길(`sandbox_userns_fix`): 이 기계에 해당하는 것만 — sysctl 이 1 이면 그것을 끄고, `/etc/apparmor.d/bwrap-userns-restrict` 가 있으면 내린다. 실측: 둘 다 해야 돌았다(sysctl 만으로는 모자랐다). 보호가 약해지는 대가를 함께 적고, 하네스는 바꾸지 않는다.
  - 바깥부터 못 돌면: AppArmor 제한(sysctl 1) 또는 권한 없는 컨테이너(Docker 실측: `bwrap: No permissions to create new namespace…`, `--privileged` 는 지나갔다).
  - 시험: `test_preflight_stops_when_bubblewrap_cannot_run`(가짜 bwrap · `HARNESS_USERNS_SYSCTL` · `HARNESS_BWRAP_PROFILE` 틈). 맨 Ubuntu 는 손으로 도는 CI `sandbox-linux`(`tests/sandbox-linux-smoke.sh`).

### `lib/sandbox.sh:sandbox_platform_notes` · `project_has_playwright_config`

- **하는 일:** Linux 에서는 `allowLocalBinding` · (`allowAllUnixSockets` 없는) `allowUnixSockets` · `allowMachLookup` 이 효과 없다고 한 줄씩. macOS 에서는 저장소 깊이 3(node_modules 제외)에 `playwright.config.*` 가 있으면 브라우저 서버를 쓸 수 있는지 알린다 — 쓸 수 있으면 판과 막는 것, 없으면 까닭과 예전 안내. 막지 않는다.
- **왜:** Chromium 은 시작할 때 Mach 서비스를 등록하는데, Claude Code 의 macOS 샌드박스에는 등록을 여는 설정이 없다 — `allowMachLookup: ["*"]` 로도 실패했다(T13). 그래서 브라우저만 밖 좁힌 격리로 띄운다([sandbox-browser.md](sandbox-browser.md)). 쓸 수 없어도 멈추지 않는 것은 e2e 가 acceptance 가 아닌 기능은 정상으로 돌기 때문이다(T13 해결 2).
- **왜 find 출력을 받은 뒤 보나:** `find | grep -q` 는 pipefail 아래에서 SIGPIPE 로 "없다" 로 뒤집힌다(T11).
- **시험:** `test_sandbox_passes_toolchain_allowances` · `test_sandbox_browser_server_problems_stop_before_model`.

### `lib/common.sh:load_config` (샌드박스 목록의 층)

- **하는 일:** `_defaults.json` → 프리셋 → 애드온 → `project.json` 을 깊게 합친다. 배열은 교체, 애드온 배열만 이어 붙인다(저장소 CLAUDE.md "설정").
- **기본값:** `_defaults.json` 은 `enabled: false`, `denyRead` 8개(`~/.ssh` · `~/.aws` · `~/.gnupg` · `~/.config/gcloud` · `~/.azure` · `~/.kube` · `~/.docker/config.json` · `~/.netrc`), 나머지 빈 목록. 프리셋: nextjs · spring · android · python 이 저장소 · 캐시를, nextjs · spring · android 가 로컬 포트를, spring · android 가 `JAVA_HOME` 을, nextjs 가 FSEvents 를 적는다.
- **주의:** 배열이 교체라 프로젝트가 `allowedDomains` 를 적으면 프리셋 목록이 사라진다. 워크스페이스 설정에도 `project.json` 의 `loop` 가 얹혀, 워크스페이스마다의 프리셋 주소도 함께 사라진다(아래 예시). 안내는 "프리셋 것도 함께 적는다"(guide/loop.md).

### `lib/sandbox.sh:sandbox_lists_json`

- **하는 일:** 루트 설정의 `loop.headless.sandbox` 와, 워크스페이스마다 서브셸에서 `use_workspace` 로 바꾼 설정의 같은 칸을 꺼내 JSON 배열로 모은다.
- **왜:** 한 루프가 어느 폴더의 빌드든 돌린다(함수 주석). 시험: `test_sandbox_joins_workspace_stacks`.

### `lib/sandbox.sh:sandbox_env_json`

- **하는 일:** 모든 층의 `envFromCommands` 를 이름마다 하나로(처음 것) 모은다. 이름이 변수 모양이 아니거나 이미 환경에 값이 있으면 건너뛴다. 명령을 `with_timeout 10 bash -c` 로 지금 셸(샌드박스 밖)에서 돌려 첫 줄을 값으로 한다. 빈 출력은 넣지 않는다.
- **왜 밖에서 계산:** macOS 의 `/usr/bin/java` 는 샌드박스 안에서 JDK 를 찾지 못한다("Unable to locate a Java Runtime"). JDK 경로는 기계마다 달라 프리셋에 경로로 적지 않는다(T8, 현장 보고 W1). 어느 시스템 호출이 막히는지는 T8 에서도 확인하지 못했다.
- **왜 이미 있는 값은 그대로:** claude 가 그 값을 물려받는다(시험 단언 "이미 값이 있으면 그대로 둔다 — claude 가 물려받는다").
- **10초:** 값의 근거는 확인하지 못함. `with_timeout` 은 perl 의 alarm, 없으면 coreutils 의 `timeout`, 둘 다 없으면 제한 없이 돈다(`lib/usage.sh:with_timeout`, 0.3.22 에서 `timeout` 을 더했다).
- **시험:** `test_sandbox_passes_toolchain_allowances`(빈 출력 · 이미 있는 값).

### `lib/sandbox.sh:sandbox_settings_json`

- **하는 일:** `load_config` → 목록 → env → jq 로 `{sandbox: {고정 값 넷, network, filesystem, excludedCommands?}, permissions?, env?}` 한 줄. 목록은 합집합(`unique`), 참거짓은 한 곳이라도 true 면 true, 빈 목록 · 빈 env 는 싣지 않는다.
- **왜 고정 값 넷:** `failIfUnavailable` — 샌드박스 없이 조용히 돌지 않게. `allowUnsandboxedCommands: false` — 막힐 때마다 모델이 스스로 밖으로 나가는, 고른 적 없는 탈출을 닫는다(T8 버린 방법). `autoAllowBashIfSandboxed` — 물을 사람이 없다(머리 주석).
- **왜 api.anthropic.com 은 늘:** 바퀴마다 `claude -p /usage` 로 사용량을 읽는다. 막으면 읽기가 조용히 실패하고, 못 읽으면 그대로 도는 설계라 사용량 멈춤이 꺼졌다(T1). 사람이 적게 두지 않는다 — 잊으면 조용히 꺼진다(T1 버린 방법).
- **왜 denyRead 는 `~/.docker/config.json`:** 폴더째 막으면 Docker Desktop 소켓(`~/.docker/run/docker.sock`)에도 닿지 못했다(현장 보고 W1).
- **왜 denyRead 를 `Read(…)` 막음 규칙으로도:** `denyRead` 는 셸 명령만 막는다. 파일 도구(Read)는 샌드박스 밖이다. Claude Code 는 Read 막음 규칙을 `denyRead` 에 더하지만 반대로는 하지 않는다(docs: settings-reference). 지금은 `acceptEdits` 가 작업 폴더 밖 읽기를 물어 headless 에서 거부되는 것에 기댄다. 사용자가 루프 인자의 모드를 `auto` 로 바꾸면 작업 폴더 밖도 묻지 않고 읽는다. 막음 규칙은 모든 모드에서 걸린다(연구 sandbox-mitigations S02).
  - 경로 문법(docs: permissions): `~/x` 홈 · `//x` 절대 경로(`/x` 하나는 설정 파일 기준 상대 경로다) · `./x` 지금 폴더. 폴더를 가리키면 그 안의 파일도 막힌다 — 그래서 항목마다 규칙 하나다.
  - 버림: `permissions.blockReadsOutsideWorkingDirectories` — 구현자가 `~/.gradle` · `~/.m2` 의 라이브러리 소스를 읽을 길까지 닫는다. 막을 것은 비밀 몇 곳이다.
- **확인하지 못함:** 빈 목록을 싣지 않는 이유를 이 함수에 적은 기록은 없다. 저장소 규칙 "새 출력 필드는 값이 있을 때만"(CLAUDE.md)과 같은 모양이다.
- **시험:** `test_loop_run_passes_sandbox_settings`(Read 규칙의 세 경로 모양) · `test_sandbox_passes_toolchain_allowances` · `test_loop_merges_settings_into_one_and_excludes_global_claude_md`(사용자 막음 규칙과 이어 붙는다).

### `commands/loop.sh:claude_command` · `run_once`

- **하는 일:** `claude_command` 는 `-p --output-format json` + `loop.headless.claudeArgs` + `--plugin-dir` + (켜져 있으면) `--settings`. `run_once` 는 잠금에 pid · 기록을 적고, 프롬프트를 표준 입력으로 넘기며 `exec` 로 claude 가 된다. 끝나면 `loop-run` trace 를 남기고, `loop-end` 기록이 늘지 않았으면 `record_unfinished_loop` 로 보고서를 대신 남긴다.
- **왜 설정을 인자로:** 하네스가 샌드박스를 거는 곳은 이 한 곳이다. 그래서 대화 세션에서 스킬로 도는 루프에는 걸리지 않는다 — 세션의 `/sandbox` 로 켠다(lib/sandbox.sh 머리 주석).
- **왜 끝까지 돌았나를 기록 수로:** claude 의 종료 코드는 워크플로우가 끊겨도 0 이다(`loop_end_count` 주석).

### `commands/loop.sh:record_sandbox_violations` · `lib/sandbox.sh:sandbox_violations_json` · `sandbox_violations_line`

- **받는 것:** headless 결과 JSON(`session_id`). 샌드박스를 켠 실행에서만 부른다(`run_once`).
- **하는 일:** `session_transcript` · `session_worker_files`(lib/session_usage.sh)로 본 세션과 워커의 기록을 찾는다. Bash 의 `tool_use` id 를 모으고, 그 id 의 `tool_result` 글만 본다.
  - 막힌 통신: `<sandbox_violations>` 블록의 `deny network-… <호스트>:<포트>` 를 호스트마다 센다. 블록의 `deny file-…` 줄은 쓰기 쪽으로.
  - 막힌 쓰기: 오류 출력의 아는 모양 다섯(zsh · BSD · node EPERM · bubblewrap 읽기 전용 · node EROFS)에서 경로를 뽑는다.
  - 홈 경로는 `~` 로 줄인다.
- **돌려주는 것:** `{available, session, network: [{target, count}], files: [{path, how, count}]}`. trace 에 `loop-sandbox` 로 남긴다. 막힌 것이 있으면 끝 줄 `🧱 샌드박스가 막은 것 — …` 을 찍는다.
- **왜 이렇게:**
  - 막힌 것은 한 도구 결과 안에만 남았다. T8 은 사람이 오류를 읽어 원인을 찾았다. 이미 남는 기록이라 토큰 0 · 새 권한이 없다(연구 sandbox-mitigations S03).
  - 쓰기 막힘은 블록에 안 붙을 때가 있어 오류 출력도 본다. 이 기계의 샌드박스 실험 세션 기록에서 쓰기 막힘은 `(eval):1: operation not permitted: ~/sbx-probe-….txt` 로만 남았다.
  - Bash 결과만 본다. 구현자가 이 블록이 적힌 문서를 Read 로 읽으면 그 글이 세어지기 때문이다.
  - 하네스는 무엇도 열지 않는다. 막힌 것이 유출 시도일 수도 있다(T2 와 같은 원칙).
- **한계:** 오류 문구가 다른 도구의 쓰기 막힘은 놓친다. SIP 같은 다른 까닭의 같은 문구도 섞일 수 있어 보고서는 "샌드박스 탓일 수 있는 것" 으로 적는다.
- **버림:** 막힌 호스트를 자동으로 허용 목록에 더하기 — 하네스가 스스로 권한을 넓힌다. 모델에게 고치라고 시키기 — 샌드박스 설정은 사용자 결정이고 토큰이 든다.
- **시험:** `test_sandbox_loop_reports_blocked_network_and_writes`(끄면 안 모음 · Read 결과 제외 · 워커 기록 · ~ · 보고서 · 아무것도 안 엶).

### `lib/common.sh:temp_file` (격리 안의 하네스 명령)

- **하는 일:** 임시 파일을 늘 `${TMPDIR:-/tmp}/harness.XXXXXX` 로 만든다.
- **왜:** 샌드박스는 쓰기를 `TMPDIR`(`/tmp/claude-<uid>`)에만 연다. macOS 의 템플릿 없는 `mktemp` 는 `TMPDIR` 을 무시하고 `/var/folders/…/T` 에 만들려다 막혀, 게이트가 사유 없이 실패했다(T3). 코어의 `mktemp` 13곳을 바꿨다. 시험: `test_temp_files_follow_tmpdir`.

## 갈림길

| 상황 | 어떻게 알아채나 | 다음 |
|---|---|---|
| 이 OS 에서 못 켬 | 사전 점검 | 종료 1, 모델 부르지 않음 |
| WSL1 | `uname -r` 이 Microsoft | 점검이 멈춤(모델 안 부름) |
| bubblewrap 이 못 돎(AppArmor · 컨테이너) | 사전 점검이 bwrap 을 돌려 봄 | 점검이 멈춤 — sysctl 또는 컨테이너 권한 |
| claude 가 샌드박스를 못 켬 | loop-end 기록 없음 | 보고서 대신, 종료 1 |
| 저장소 · 캐시가 막힘 | 명령 실패 → 게이트 실패 · 끝 줄 🧱 · 보고서 "샌드박스에 막힌 것" | 필요한 것만 목록에 더한다 |
| Java · Gradle (macOS) | (프리셋이 연다) | 로컬 포트 · JAVA_HOME(T8) |
| Docker 를 쓰는 시험 | 소켓 거부 | 프로젝트가 소켓을 적는다 |
| macOS · Playwright e2e | 사전 점검 안내 | 브라우저만 밖 좁힌 격리로([sandbox-browser.md](sandbox-browser.md)) |
| 개발 서버 감시 EMFILE | (nextjs 프리셋이 연다) | FSEvents 조회(T13) |
| 사용자의 `Bash(rm *)` 확인 | 권한 거부 | `harness rm`(T2) |
| 루트에 목록을 적음 | 점검 목록에 프리셋 것이 없음 | 프리셋 것도 함께 적는다 |

Docker 소켓을 열면 격리가 사실상 풀린다 — 데몬이 샌드박스 밖이라 컨테이너로 막은 폴더에 닿는다(T8). 그래서 프리셋은 열지 않고 프로젝트가 대가를 알고 적는다.

## 실제 예시

빈 저장소에 `harness init --preset nextjs` → `options on sandbox` → 기능 하나. 임시 저장소 경로는 `<임시 저장소>` 로 바꿨다.

```
$ harness options on sandbox
✅ 켰다: 샌드박스 루프 — .harness/project.json 의 loop.headless.sandbox.enabled = true
   범위: harness loop run 에만 걸린다. …
$ harness feature preflight
✅ preflight 통과
ℹ️ 선택 기능 — 켜짐: 샌드박스 루프 / 꺼짐: 경량 모드 · 병렬 구현 · … (무엇인지 · 켜는 법: harness options)
ℹ️ 샌드박스 루프(loop run): 통신 api.anthropic.com · registry.npmjs.org · 쓰기 작업 폴더 · ~/.npm만 연다 · 더 연 것: 로컬 포트 · Mach 조회 com.apple.FSEvents — 대화 세션의 루프에는 걸리지 않는다(/sandbox)
$ harness loop run --dry-run
CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS=0 claude -p --output-format json --permission-mode acceptEdits --allowedTools Bash\,Read\,Edit\,Write\,Glob\,Grep\,Workflow\,Agent --autocompact 1000000 --agents <임시 저장소>/.harness/runs/agents.json --settings \{\"sandbox\":\{\"enabled\":true\,\"failIfUnavailable\":true\,\"allowUnsandboxedCommands\":false\,\"autoAllowBashIfSandboxed\":true\,\"network\":\{\"allowedDomains\":\[\"api.anthropic.com\"\,\"registry.npmjs.org\"\]\,\"allowLocalBinding\":true\,\"allowMachLookup\":\[\"com.apple.FSEvents\"\]\}\,\"filesystem\":\{\"allowWrite\":\[\"~/.npm\"\]\,\"denyRead\":\[\"~/.aws\"\,\"~/.azure\"\,\"~/.config/gcloud\"\,\"~/.docker/config.json\"\,\"~/.gnupg\"\,\"~/.kube\"\,\"~/.netrc\"\,\"~/.ssh\"\]\}\}\,\"permissions\":\{\"deny\":\[\"Read\(~/.aws\)\"\,\"Read\(~/.azure\)\"\,\"Read\(~/.config/gcloud\)\"\,\"Read\(~/.docker/config.json\)\"\,\"Read\(~/.gnupg\)\"\,\"Read\(~/.kube\)\"\,\"Read\(~/.netrc\)\"\,\"Read\(~/.ssh\)\"\]\}\} <프롬프트>

하네스 루프를 실행한다. 다른 일은 하지 않는다.
Workflow 도구를 다음 인자로 한 번 호출한다: { "scriptPath": "<임시 저장소>/.harness/bin/feature-loop.js", … }
```

`--agents` 는 이 기계의 사용자 설정에 화면 확인 MCP 가 있어 붙었다(에이전트별 MCP, lib/agents.sh). `permissions.deny` 의 `Read(…)` 는 `denyRead` 와 같은 목록이다.

막힌 기록 모으기를 이 기계의 지난 샌드박스 실험 세션 기록(T1 을 찾던 세션)에 돌렸다. 결과 JSON 은 그 세션 id 만 담아 만들었다.

```
$ sandbox_violations_json <결과 JSON> | jq -c '{network: .network[0:3], files}'
{"network":[{"target":"api.anthropic.com:443","count":14},{"target":"registry.npmjs.org:443","count":8},{"target":"example.com:443","count":1}],"files":[{"path":"~/sbx-probe-18597.txt","how":"오류 출력","count":1}]}
$ sandbox_violations_line "$j"
샌드박스가 막은 것 — 통신 api.anthropic.com:443 ×14 · registry.npmjs.org:443 ×8 · example.com:443 ×1 / 쓰기 ~/sbx-probe-18597.txt ×1. 필요한 것이면 loop.headless.sandbox.allowedDomains · allowWrite 에 적는다 — 열기 전에 왜 필요한지 본다(보고서의 "샌드박스에 막힌 것")
```

- `api.anthropic.com` ×14 가 T1 의 원인이다(사용량 읽기가 막혔다). 지금은 하네스가 늘 연다.
- 쓰기 막힘은 블록이 아니라 오류 출력에서만 잡혔다.

`playwright.config.ts` 를 두고 `npm install` 한 저장소(macOS)에서는 사전 점검 notes 에 한 줄이 더해진다. 설치 전이면 까닭과 예전 안내가 나온다.

```
loop.headless.sandbox: Playwright 브라우저는 샌드박스 밖 브라우저 서버(playwright-core 1.66.1)로 띄운다 — 통신 localhost 만 · 쓰기 사용자 임시 폴더만 · denyRead 그대로. …
loop.headless.sandbox: macOS 샌드박스 안에서는 Playwright 의 Chromium 이 뜨지 않는다(…). 브라우저 서버를 쓸 수 없다: Playwright 설정 옆에 설치된 playwright-core 가 없다(npm install 전). …
```

Windows 를 흉내 냈다(PATH 앞에 `MINGW64_NT-10.0` 을 내는 가짜 `uname`, 시험 `fake_platform` 과 같은 방법). 요금제 사용량 줄은 이 예시와 무관해 줄였다.

```
$ PATH="<가짜 uname>:$PATH" harness loop run --dry-run; echo "exit=$?"
⛔ preflight 실패
   - …(요금제 사용량 줄)
   - loop.headless.sandbox: 이 OS(MINGW64_NT-10.0)에서는 샌드박스를 켤 수 없다 — macOS · Linux · WSL2 에서 돌린다
harness: 사전 점검 실패 — 모델을 부르지 않았다
exit=1
```

워크스페이스 둘(server: spring, web: nextjs)인 저장소. 이 기계의 사용량이 멈출 기준에 닿아 있어 `loop.usageStopPercent` 를 0(끔)으로 두고 돌렸다. `S` 는 `loop run --dry-run` 첫 줄에서 `--settings` 값을 떼어 내는 셸 함수다(`sed` 둘).

루트 `project.json` 에 `allowedDomains: ["example.org"]` 를 적으면 두 프리셋의 주소가 모두 사라진다. 쓰기 폴더 · 로컬 포트 · env 는 남는다.

```
$ S | jq -c '.sandbox.network, .sandbox.filesystem.allowWrite, .env'
{"allowedDomains":["api.anthropic.com","example.org"],"allowLocalBinding":true,"allowMachLookup":["com.apple.FSEvents"]}
["~/.gradle","~/.m2","~/.npm"]
{"JAVA_HOME":"/Library/Java/JavaVirtualMachines/temurin-21.jdk/Contents/Home"}
```

`allowedDomains` 를 지우면 두 스택이 합쳐진다. `JAVA_HOME` 이 이미 있으면 env 를 넘기지 않는다.

```
$ S | jq -c '.sandbox.network.allowedDomains'
["api.anthropic.com","downloads.gradle-dn.com","downloads.gradle.org","plugins.gradle.org","registry.npmjs.org","repo.maven.apache.org","repo1.maven.org","services.gradle.org"]
$ harness feature preflight | grep 샌드박스
…
ℹ️ 샌드박스 루프(loop run): 통신 api.anthropic.com · downloads.gradle-dn.com · … · services.gradle.org · 쓰기 작업 폴더 · ~/.gradle · ~/.m2 · ~/.npm만 연다 · 더 연 것: 로컬 포트 · Mach 조회 com.apple.FSEvents · 넘기는 환경 변수: JAVA_HOME — 대화 세션의 루프에는 걸리지 않는다(/sandbox)
$ JAVA_HOME=/opt/mine harness loop run --dry-run | head -1 | sed … | jq -c '.env // "env 없음"'   # S 와 같은 sed
"env 없음"
```

실제 모델 루프는 돈이 들어 이 문서를 쓰며 다시 돌리지 않았다. 기록된 결과: 작은 프로젝트를 샌드박스 루프로 한 바퀴(구현 → 게이트 → 검증 승인 → 샌드박스 안 git 커밋, `all-done`, 약 1분 20초, [sandbox-loop.md](../troubleshooting/sandbox-loop.md)). 현장 설정(nextjs · spring + Docker 소켓)에서 서버 `./gradlew test` 는 통과, 웹 `playwright test` 는 `bootstrap_check_in … Permission denied (1100)`(현장 보고 Z8).

## 왜 이렇게 흐르나

- **운영체제로 막는다.** 사람 없는 루프에는 확인 창을 누를 사람이 없다. 규칙(프롬프트 · 훅의 문자열 검사)은 스크립트로 감싸면 빠져나가지만 격리는 그렇지 않다(lib/sandbox.sh 머리 주석).
- **점검이 먼저, 그다음 설정.** 못 켜는 기계면 모델을 부르기 전에 멈춘다. claude 의 `failIfUnavailable` 은 점검이 못 알아챈 경우(WSL1 등)의 둘째 그물이다.
- **막힌 것은 모아 보이되 열지 않는다.** 루프가 끝나면 사람이 무엇이 막혔는지 본다. 여는 것은 사람이 정한다 — 막힌 것이 유출 시도일 수도 있다(T2 와 같은 원칙).
- **알린 것 = 넘긴 것.** 사전 점검과 `loop run` 이 같은 `sandbox_settings_json` 을 부른다. 빌드가 막히면 점검이 보여 준 목록에 더한다.
- **필요한 구멍만.** 로컬 포트 · FSEvents 조회 · `JAVA_HOME` 처럼 실측으로 막힌 것만 프리셋이 연다(T8 · T13). Docker 소켓 · 빌드 명령 전체는 열지 않는다.
- **하네스가 쓰는 통신은 하네스가 연다.** api.anthropic.com 은 설정으로 빼지 못한다 — 빠지면 사용량 보호가 조용히 꺼진다(T1).
- 버림: 빌드 명령(`./gradlew *`)을 통째로 `excludedCommands` — 빌드 · 테스트가 밖에서 돌면 켜는 뜻이 없다(T8).
- 버림: `allowUnsandboxedCommands` 열기 — 사람 없는 루프에서 고른 적 없는 탈출이다(T8).
- 버림: 사용량을 샌드박스 밖에서 읽어 파일로 넘기기 — 대화 세션의 루프는 `loop run` 을 거치지 않아 읽는 길이 둘로 갈린다(T1).
- 버림: `/var/folders/…/T` 쓰기를 열기 — 모든 앱이 쓰는 임시 폴더라 밖과 섞이고, Linux 에는 없는 경로다(T3).
- 버림: `allowMachLookup: ["*"]` — 조회만 열어 Chromium 은 그대로 실패하고 격리만 약해진다(T13).
