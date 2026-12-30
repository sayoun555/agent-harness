# T37. Windows 에서 버그 재현 근거에 사용자 이름이 든 경로가 남았다

## 배경

버그 수정 기능([design/bug-reproduction.md](../design/bug-reproduction.md))은 고친 코드를 뺀 채 완료 기준을 한 번 더 돌리고, 그 실패 출력을 원장(`.harness/features.json`)의 `reproduction.output` 에 남긴다. 원장은 커밋된다. 그래서 출력 속 저장소 · 홈의 절대 경로를 줄여 적는다 — 스택 추적에는 보통 사용자 이름이 든 경로가 실린다.

0.3.36 을 합친 뒤 Windows CI 로 0.3.32 이후 바뀐 것을 한꺼번에 확인했다(손으로 돌림, 8덩이).

## 현상

410개 가운데 406 통과 · 4 실패. 1시간 43분 만에 여덟 덩이가 모두 끝났다.

```
▶ test_bug_gate_runs_acceptance_without_the_fix
  ✗ 기대 'at src/name.js:1 (~/x)', 실제 'at ~/AppData/Local/Temp/tmp.QyVCnXS0Xd/src/name.js:1 (~/x)' (통과 뒤에도 커밋되는 근거에 절대 경로를 남기지 않는다)
▶ test_sandbox_wraps_browser_mcp_in_narrow_profile
  ✗ 기대 '/tmp/tmp.SDSFs4j91j/sandbox-exec', 실제 'C:/Users/RUNNER~1/AppData/Local/Temp/tmp.SDSFs4j91j/sandbox-exec'
▶ test_sandbox_browser_server_problems_stop_before_model
  ✗ '샌드박스 안에서 서버 코드를 고칠 수 있다' 가 없다
▶ test_sandbox_loop_reports_blocked_network_and_writes
  ✗ 기대 '[{"path":"~/.gradle/lock","how":"오류 출력","count":1}]', 실제 '[]'
```

## 조사 과정

1. **재현 근거.** 저장소 경로는 그대로 남고 홈만 `~` 로 바뀌었다. 저장소 경로는 `git rev-parse --show-toplevel` 이 주는 모양(`C:/Users/…`)인데, 시험이 찍은 `$PWD` 는 Git Bash 의 모양(`/c/Users/…`)이었다. 글자가 달라 치환이 맞지 않았다.
2. **더 나쁜 경우가 있다.** `$HOME` 도 `/c/Users/…` 다. 실제 시험 도구(node · java · python)는 `C:\Users\…` 로 찍는다. 그 출력에서는 저장소도 홈도 바뀌지 않아 사용자 이름이 그대로 커밋된다. 시험은 우연히 덜 나쁜 쪽을 잡았다.
3. **나머지 셋.** 샌드박스 루프의 시험이다. 다른 OS 인 척(`fake_platform`)하고 돌면서 `/tmp/…` 경로를 `jq` 에 넘긴다. Git Bash 는 `/` 로 시작하는 인자를 Windows 프로그램에 넘길 때 `C:/…` 로 바꾼다([T32](T32-windows-ci-runner-and-long-args.md) 와 같은 까닭). 샌드박스는 네이티브 Windows 에서 켤 수 없다(`lib/sandbox.sh:sandbox_platform_problem` 이 막는다). 실제 사용에서는 만날 수 없는 실패다.

## 원인

`lib/reproduction.sh` 가 한 폴더를 한 가지 글자로만 찾았다. Windows 에서는 도구마다 네 가지로 적는다.

| 누가 | 모양 |
|---|---|
| git | `C:/Users/x` |
| Git Bash | `/c/Users/x` |
| node · java · python | `C:\Users\x` |
| 위를 JSON 에 담으면 | `C:\\Users\\x` |

드러나지 않은 까닭: 0.3.36 은 macOS 두 로케일과 Linux CI 로만 확인하고 합쳤다. 그 둘에서는 모양이 하나다.

## 해결

`lib/platform.sh:hide_local_paths` 한 곳에서 저장소와 홈의 모든 모양을 바꾼다. `reproduction_blocks` 는 그것을 부른다.

- **왜 platform.sh 인가.** OS 차이를 한곳에서 흡수하는 파일이다. 커밋되는 근거를 새로 남기는 코드가 생기면 같은 함수를 쓴다.
- **왜 저장소를 먼저 바꾸나.** 저장소는 보통 홈 아래에 있다. 홈을 먼저 바꾸면 `~/work/app/src/a.js` 가 되어 저장소 기준 경로가 되지 않는다.
- **왜 드라이브 글자의 대소문자를 둘 다 보나.** 편집기 · 터미널에 따라 `c:\` 로 시작하는 작업 폴더가 있다. 나머지 글자의 대소문자는 보지 않는다 — 저장소 이름이 바뀐 대소문자로 찍히는 경우는 확인하지 못했다.
- **왜 역슬래시를 `cygpath -w` 와 `sed` 로 만드나.** bash 치환 글 속 역슬래시를 3.2(macOS)와 5.2(Git Bash)가 다르게 읽는다.
- **왜 샌드박스 시험 셋은 Windows 에서 건너뛰나.** Windows 에서 켤 수 없는 기능이라 지킬 동작이 없다. macOS · Linux 에서는 그대로 돈다.

## 버린 방법

| 방법 | 버린 이유 |
|---|---|
| 시험의 기대값만 Windows 에 맞춘다 | 결함이 남는다 — 사용자 이름이 커밋된다 |
| `C:\` · `/c/` 로 시작하는 모든 경로를 지운다 | 저장소 밖 경로도 근거일 때가 있다(없는 JDK 의 자리 등) |
| 출력을 원장에 남기지 않는다 | 검증자가 고치기 전 실패의 까닭을 볼 수 없다 — 재현 확인의 목적이다 |
| `MSYS_NO_PATHCONV=1` 로 샌드박스 시험을 돌린다 | `jq.exe` 가 읽어야 하는 진짜 파일 경로까지 바뀌지 않아 다른 시험이 깨진다(T32) |

## 확인

- `test_hide_local_paths_covers_windows_spellings`: 가짜 `cygpath` 로 네 모양 · 소문자 드라이브 · 홈을 어느 OS 에서나 본다. 변이 M55(모양을 하나만 보게 되돌림)를 잡는다.
- 실제 Windows 에서 다시 돌린 결과: 아직 없다(올린 뒤 CI 로 확인할 것).

## 배운 점

- 커밋되는 글에서 경로를 지울 때는 "이 OS 의 도구들이 이 폴더를 몇 가지로 적는가" 를 먼저 센다.
- 개인 정보를 다루는 코드를 더하면 합치기 전에 Windows 덩이 하나라도 돌린다. 전체는 1시간 43분이지만 덩이 하나는 17 ~ 31분이다.
