# T32. Windows CI — 러너가 죽었고, jq 인자가 너무 길었고, 골든이 git 을 못 찾았다

## 배경

0.3.30 을 main 에 합친 뒤 CI 를 손으로 돌렸다. Linux 는 T31 로 고쳤다. Windows 는 11월 초부터 한 번도 확인하지 못한 채였다(Actions 한도 → 손으로만 돌림).

- `tests/run.sh` 는 시험 391개를 한 셸에서 차례로 돈다. Windows Git Bash 는 프로세스 하나가 비싸서 오래 걸린다.
- 하네스는 jq 에 JSON · 글을 자주 인자(`--arg` · `--argjson`)로 넘긴다.
- 골든 시험은 사람 · 루프가 보는 출력을 `tests/golden/no-workspaces/` 와 글자 그대로 견준다.

## 현상

1. **러너 죽음.** Windows 작업이 `tests/run.sh` 를 2시간 45분 돌다 끝났다. 단계는 "진행 중" 인 채였고 로그는 없었다.
   ```text
   failure: The hosted runner lost communication with the server. Anything in your workflow that terminates the runner process,
   starves it for CPU/Memory, or blocks its network access can cause this error.
   (logs) <Error><Code>BlobNotFound</Code>…
   ```
2. **덩이로 나눠 돌리자** 러너는 죽지 않았다. 대신 덩이 넷에서 하나씩 실패했다.
   ```text
   ✗ test_options_per_workspace_settings_and_light_advice   …/lib/platform.sh: line 14: /c/ProgramData/Chocolatey/bin/jq: Argument list too long
   ✗ test_sandbox_passes_toolchain_allowances               기대 '{"HARNESS_PROBE_HOME":"/fake/jdk"}', 실제 '{"HARNESS_PROBE_HOME":"C:/Program Files/Git/fake/jdk"}'
   ✗ test_no_workspaces_outputs_are_unchanged               > harness check: 이 프로젝트에 하네스가 없다 — 건너뜀
   ✗ test_loop_stop_now_ends_running_loop_and_parks_in_flight   loop run 이 claude 를 띄우지 않았다 … (나중에) ▶ 돌고 있다 — pid 26593 · claude 27431
   ```

## 조사 과정

1. **가설: 어느 시험 하나가 러너를 죽인다(확인 못함).**
   - 로그가 없어 어느 시험인지 알 수 없었다.
   - 그래서 `HARNESS_TEST_SHARD=k/n`(이름 순서로 n 덩이)과 `HARNESS_TEST_TIMES=1`(시험마다 시작 표시 · 걸린 초)을 더해 8덩이로 돌렸다.
   - 여덟 작업 모두 끝났다(15 ~ 56분, 합 약 3시간 20분). 한 덩이 안에서 러너가 죽지 않았다.
   - 한 작업으로 3시간을 넘기면 무엇이 쌓이는지는 확인하지 못했다.
2. **options:** 오류 줄이 그대로 원인을 말했다.
   - `lib/options.sh` 가 해석한 설정 묶음(루트 + 워크스페이스마다)을 `jq --argjson cfgs "$configs"` 로 넘겼다.
   - 워크스페이스 둘에서 Windows 명령줄 한도(약 3만 2천 자)를 넘었다.
3. **샌드박스:** Git Bash(MSYS)는 `/` 로 시작하는 인자를 Windows 프로그램(jq.exe)에 넘길 때 Windows 경로로 바꾼다.
   - Windows 프로그램에는 맞는 변환이다(`/usr/…` 를 모른다). 시험이 POSIX 값만 기대했다.
4. **loop stop:** 같은 시험의 뒤 단언에서 "돌고 있다 — pid …" 가 나왔다. 루프는 떴지만 10초 안에 뜨지 못했다.
5. **골든 — 가설: check 만 프로젝트를 못 찾는다(틀림).**
   - `HARNESS_TRACE=1` 로 모든 명령을 `bash -x` 로 돌렸다. 그러자 골든 파일이 전부 달라졌고, 시험이 차이를 40줄에서 잘라 원인을 못 봤다.
   - 명령 하나만 추적하게(`HARNESS_TRACE=check`) 하고, 추적 중에는 차이를 자르지 않게 했다.
   - 추적에서 `[[ -f <PROJECT>/.harness/project.json ]]` 가 거짓이었다. 추적 중 하네스를 못 찾으면 폴더 목록을 남기게 했다.
   - 목록에 `.harness` 가 아예 없었다. 전체 차이를 다시 세니 nextjs 골든 37개가 달랐다. "넷만 다르다" 는 40줄에서 잘린 착시였다.
6. **골든 — 원인 확인.**
   - 골든 스크립트는 `init` 을 제한 PATH(`/usr/bin:/bin` + jq 심)로 돌린다. Git Bash 의 git 은 `/mingw64/bin` 에 있다.
   - init 이 git 을 못 찾고 실패했다. 출력은 `/dev/null` 로 버려졌다.
   - git 심을 넣자 37개 → 3개가 됐다.
   - 남은 셋은 Windows 러너의 `core.autocrlf=true` 가 낸 "LF will be replaced by CRLF" 경고였다. 시나리오 저장소에 `core.autocrlf false` 를 넣자 하나만 남았다.
   - 마지막 하나(spring 의 검증 지시)는 "Argument list too long" 이었다. 지시문 전체를 `--arg p "$prompt"` 로 넘기고 있었다.

## 원인

| 증상 | 원인 | 종류 |
|---|---|---|
| options 빈 출력 | 큰 설정 묶음을 `--argjson` 으로 | **제품 결함** — 워크스페이스가 있는 Windows 프로젝트에서 `harness options` 가 깨진다 |
| 검증 지시 JSON 이 빔 | `emit` 이 글로 낼 때도 JSON 을 만들며 지시문을 `--arg` 로 | **제품 결함** — `--json` 으로 받으면 큰 지시가 빈 값이 된다 |
| 샌드박스 값 변환 | MSYS 경로 변환 | 시험이 POSIX 값만 기대함 |
| loop stop | Windows 가 느려 10초 안에 claude 가 안 뜸 | 시험의 기다림이 짧음 |
| 골든 37개 | 제한 PATH 에 git 이 없어 init 실패 | 시험 환경 |
| 골든 CRLF 경고 | 러너의 `core.autocrlf=true` | 시험 환경 |
| 러너 죽음 | 확인하지 못함(긴 단일 실행에서 무엇이 쌓인 것으로 봄) | — |

그동안 드러나지 않은 까닭: Windows CI 를 11월 초부터 돌리지 않았다. 이 Mac 의 명령줄 한도는 훨씬 크다(`getconf ARG_MAX` 약 1MB).

## 해결

```bash
# lib/options.sh — 설정 묶음을 파일로
cfg_file="$(temp_file)"; printf '%s' "$configs" > "$cfg_file"
states="$(jq -c --slurpfile cfgsfile "$cfg_file" '$cfgsfile[0] as $cfgs | …')"   # option_problem 도 같은 파일

# lib/cli.sh — 지시문은 표준 입력으로, JSON 은 JSON 으로 받을 때만
emit_prompt() { if [[ "$1" -eq 1 ]]; then printf '%s' "$3" | jq -Rsc --argjson extra "$2" '$extra + {prompt: .}'; else printf '%s\n' "$3"; fi; }
```

- **파일 · 표준 입력.** 길이 한도가 없다. 프로세스 치환(`<(…)`)은 쓰지 않았다 — 네이티브 jq.exe 가 MSYS 의 `/dev/fd` 경로를 열지 못한다.
- **키 순서 유지.** `$extra + {prompt: .}` 로 prompt 가 끝에 온다. 루프 · 골든이 보는 JSON 모양이 전과 같다.
- **샌드박스는 시험 값만.** 변환은 Windows 에서 맞는 동작이라 제품은 두었다. 값을 경로 아닌 `fake-jdk` 로.
- **기다림 60초.** `wait_until` 은 조건이 맞으면 바로 돌아온다. 빠른 기계에서는 그대로다.
- **골든 시험 환경.** 제한 PATH 에 git 심(단위 시험의 `path_without_extras` 와 같다), 시나리오 저장소에 `core.autocrlf false`. 하네스의 git 동작은 바꾸지 않았다 — 저장소의 변환 설정을 따라야 내부 스냅숏이 사용자의 git 과 같다.
- **조사 도구(남긴다).**
  - `HARNESS_TEST_SHARD` · `HARNESS_TEST_TIMES`, `HARNESS_TRACE=명령`.
  - 추적 중 하네스를 못 찾으면 폴더 목록을 남긴다.
  - 워크플로우 입력 `shards` · `shard_count` · `filter` · `trace`. 필터가 있으면 모의 실행 · 퍼즈는 건너뛴다.
  - 작업 시간 한도 300분 — 시간 초과로 끝나면 로그가 남는다.

## 버린 방법

| 방법 | 버린 까닭 |
|---|---|
| 러너가 죽은 원인을 단일 실행으로 더 파기 | 몇 시간씩 걸리고 로그가 남지 않는다. 덩이로 나누면 죽지 않고, 결함은 덩이 안에서 다 드러났다 |
| `MSYS_NO_PATHCONV=1` 로 경로 변환을 끄기 | Windows 프로그램에 넘기는 경로를 망가뜨린다. 변환은 맞는 동작이다 |
| 하네스 git 을 `-c core.autocrlf=false` 로 | CRLF 로 체크아웃한 저장소에서 내부 스냅숏이 모든 줄을 바뀐 것으로 본다 |
| 골든에서 CRLF 경고 줄만 지우기 | 비교가 느슨해진다. 환경을 고정하는 쪽이 낫다 |
| `--argjson` 을 모두 찾아 한꺼번에 바꾸기 | 대부분 작은 값이다. CI 가 드러낸 큰 값 두 곳(설정 묶음 · 지시문)부터 고쳤다. 다른 곳은 덩이 CI 로 계속 본다 |

## 확인

- Windows 필터 실행: options · 샌드박스 · loop stop · 골든 넷 모두 통과(골든 268초).
- 이 Mac: 관련 시험 61개 · options 13개 통과.
- Windows 8덩이 전체(254fb20, CI 실행 52417285016): **394 통과 · 실패 0.** 러너 끊김 없음.
  - 덩이마다 15~20분. 0번 덩이만 89분이다 — 시뮬레이션 6개와 퍼즈(Windows 는 시드 6)를 그 덩이에서만 돌린다(workflow 의 `matrix.shard == 0`). 그 단계들도 통과했다(잡 성공).
  - 한 잡으로 돌리던 때는 2시간 45분 뒤 끊겼다. 나눈 뒤 가장 긴 잡이 89분이다.
- 이 Mac, 254fb20, 두 로케일(기본 · en_US.UTF-8): 각각 394 통과 · 실패 0. 기본 로케일에서 시뮬레이션 6개 통과, 퍼즈(80개 순서 × 20단계) 위반 없음.
- Linux CI 는 이번 고침들 뒤에 다시 돌리지 않았다. 앞 실행(T31 고침 뒤)은 391 통과였다. 합치기 전에 다시 돈다.

## 배운 점

- 오래 안 돌린 OS 의 CI 는 결함이 쌓인다. 합치기 전에 한 번은 돌린다.
- 로그가 사라지는 실패는 나눠서 돌린다. 하나가 죽어도 어느 덩이인지는 남는다.
- 비교 시험이 출력을 자르면, 처음 보이는 차이가 원인이라고 믿지 않는다(넷 → 실제 37).
- Windows 에서는 큰 값을 명령줄 인자로 넘기지 않는다. 파일이나 표준 입력으로 넘긴다.
- 추적은 범위를 좁혀서 켠다. 모두 켜면 보고 싶은 곳이 묻힌다.
