# T31. Linux CI 에서만 깨지는 시험 둘 — 기계에 기대는 golden 과 샌드박스 시험

## 배경

0.3.30 을 main 에 합친 뒤 CI 를 손으로 돌렸다(Linux · Windows). 이 Mac 에서는 두 로케일 모두 391개가 통과한 뒤였다. CI 는 12월 초부터 돌리지 않았다(Actions 한도, 그 뒤 공개 전환).

- golden 시험(`test_no_workspaces_outputs_are_unchanged`)은 워크스페이스가 없는 프로젝트에서 사람 · 루프가 보는 출력을 `tests/golden/no-workspaces/` 와 글자 그대로 견준다. 출력은 `tests/golden/no-workspaces.sh` 가 만든다.
- `test_sandbox_passes_toolchain_allowances` 는 샌드박스 루프의 허용 값(로컬 포트 · 소켓 · Mach 조회 · 밖에서 도는 명령 · 넘기는 환경 변수)이 `claude --settings` 로 넘어가는지 본다. `fake_platform Darwin` 으로 macOS 인 척한다.

## 현상

Linux 작업(ubuntu-latest, ff59214)이 `tests/run.sh` 에서 실패했다.

```text
    ✗ 기대 '', 실제 'diff -r …/tests/golden/no-workspaces/nextjs-preflight.txt /tmp/tmp.zOY5TJmtVp/nextjs-preflight.txt
  ✗ test_no_workspaces_outputs_are_unchanged
    ✗ 기대 '{"allowLocalBinding":true,"allowUnixSockets":["/var/run/docker.sock"],"allowMachLookup":["com.apple.FSEvents"]}', 실제 ''
    …
  ✗ test_sandbox_passes_toolchain_allowances
통과 389 · 실패 2
```

시험의 사전 점검 출력에는 `⚠️ 샌드박스 루프: macOS 에 sandbox-exec 가 없다 — 샌드박스를 켤 수 없다` 가 있었다.

## 조사 과정

1. **가설: 오늘(0.3.28 ~ 0.3.30) 바꾼 것이 깼다(틀림).** 두 실패를 내는 코드가 처음 들어온 커밋을 찾았다.
   - npx 안내: 33f7b39(2026-12-20).
   - `sandbox-exec` 확인: 9d2630c(2026-12-02).
   - 둘 다 오늘 전 마지막 푸시(a51e1c6)에 이미 있었다. CI 를 안 돌려서 드러나지 않았다.
2. **golden 의 차이를 글자로 봤다.** golden 에는 `화면 확인 MCP 를 검증자에게만 붙이려면 npx 가 필요한데 이 컴퓨터에 없다 …` 가 있고, CI 출력에는 없었다.
3. **샌드박스 확인 코드를 읽었다.** `lib/sandbox.sh:sandbox_platform_problem` 은 Darwin 이면 `[[ -x /usr/bin/sandbox-exec ]]` 를 본다. 절대 경로라 시험의 가짜 PATH 로 대신할 수 없다.

## 원인

- **golden:** 스크립트의 제한 PATH 가 `/usr/bin:/bin:<jq 심>` 이다.
  - 하네스는 `command -v npx` 로 MCP 명령을 찾는다(`lib/agents.sh:agent_mcp_role_state`).
  - 이 Mac 은 npx 가 nvm 폴더에 있어 제한 PATH 에서 안 보였다. Linux 러너는 `/usr/bin` 쪽에서 보였다.
  - golden 이 기계에 따라 갈리는 줄을 담고 있었다.
- **샌드박스 시험:** 시험은 `uname` 만 Darwin 으로 속였다. 하네스는 `/usr/bin/sandbox-exec` 를 직접 본다. Linux 러너에는 그 파일이 없어 샌드박스를 껐고, 넘어간 설정이 비었다.

## 해결

```bash
# tests/golden/no-workspaces.sh — 제한 PATH 에 "있지만 실행하면 실패" 인 npx
printf '#!/bin/sh\nexit 1\n' > "$JQ_DIR/npx"
chmod +x "$JQ_DIR/npx"
```

```bash
# lib/sandbox.sh — 전
[[ -x /usr/bin/sandbox-exec ]] || echo "macOS 에 sandbox-exec 가 없다 — 샌드박스를 켤 수 없다" ;;
# 뒤
[[ -x "${HARNESS_SANDBOX_EXEC:-/usr/bin/sandbox-exec}" ]] || echo "macOS 에 sandbox-exec 가 없다 — 샌드박스를 켤 수 없다" ;;
```

```bash
# tests/run.sh — fake_platform Darwin 은 가짜 sandbox-exec 도 두고, 시험이 그 경로를 가리킨다
[[ "$1" == Darwin ]] && printf '#!/bin/sh\nexit 0\n' > "$dir/sandbox-exec"
local -x HARNESS_SANDBOX_EXEC="$platform/sandbox-exec"
```

선택마다 까닭:

- **npx 를 "있음" 으로 고정.**
  - 대부분의 개발 기계에는 npx 가 있다. 그래서 golden 이 흔한 경우를 보인다.
  - 실행하면 실패하게 둔 것은 uimatch 확인(`npx --no-install uimatch version`)이 지금처럼 "없음" 으로 남게 하려는 것이다.
  - golden 은 다시 만들었다. 차이는 npx 안내 한 줄이 빠진 것뿐이고, CI 출력과 같다.
- **샌드박스 확인 경로에 시험용 틈.**
  - 시험의 목적은 설정 값이 넘어가는지다. OS 와 무관하다.
  - 기본값은 그대로 `/usr/bin/sandbox-exec` 다. Claude Code 도 그 경로를 부르고, 실제 macOS 에서는 늘 있다.
- **`local -x`.** 시험들은 같은 셸에서 차례로 돈다. `export` 면 뒤 시험으로 샌다. 함수 안에서만 살아 있게 했다(bash 3.2 에도 있다).

## 버린 방법

| 방법 | 버린 까닭 |
|---|---|
| 샌드박스 시험을 macOS 에서만 돌리기 | Linux · Windows CI 가 설정 전달을 다시 보지 않는다. 목적이 OS 와 무관하다 |
| 확인을 `command -v sandbox-exec` 로 바꾸기 | PATH 의 가짜에 속아 실제로는 못 켜는 샌드박스를 켤 수 있다. 제품 동작이 바뀐다 |
| golden 에서 npx 를 숨기기 | `/usr/bin/npx` 가 있는 기계에서는 PATH 로 숨길 수 없다 |
| golden 비교에서 그 줄만 빼기 | 비교가 느슨해진다. 출력이 갈리지 않게 만드는 쪽이 낫다 |

## 확인

- 이 Mac: 관련 시험 34개(`no_workspaces|sandbox|preflight|agent_mcp|mcp`) 통과 · 실패 0.
- golden 을 다시 만들어 견줬다. 차이는 npx 안내 한 줄뿐이었다.
- Linux CI(ubuntu-latest, 1f3b6b3, 2026-12-28): 통과 391 · 실패 0, 워크플로우 모의 실행 모두 통과, 퍼즈 40 씨앗 위반 없음(23분). Linux 작업 하나만 떴다 — 같은 날 고친 matrix include 확인.
- Windows 는 확인하지 못했다. 앞선 실행(ff59214)이 `tests/run.sh` 2시간 45분 뒤 "hosted runner lost communication" 으로 끝났다 — 이 항목과 다른 문제라 따로 본다.

## 배운 점

- golden 에는 기계에 따라 갈리는 줄이 섞이기 쉽다. 그런 줄은 PATH 를 숨기지 말고 고정한다.
- 시험이 OS 를 속일 때는 하네스가 보는 모든 것(절대 경로 포함)을 함께 속여야 한다.
- CI 를 오래 안 돌리면 이런 결함이 쌓인다. 합치기 전에 Linux 한 번은 돌린다.
