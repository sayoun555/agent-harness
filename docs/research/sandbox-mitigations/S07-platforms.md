# S07. Linux · WSL2 는 끝까지 돌려 보지 않았고, Windows 에는 샌드박스가 없다

목차: [README](README.md) · 출처: [sandbox-loop.md](../../troubleshooting/sandbox-loop.md) · [guide/limits.md](../../guide/limits.md) · 방법: [S00](S00-plan.md)

## 단점

- 샌드박스 루프를 끝까지 돌린 것은 macOS 뿐이다. Linux · WSL2(bubblewrap)는 문서로만 지원한다.
- Windows 네이티브에는 Claude Code 의 Bash 샌드박스가 없다. 문서의 권고는 "A container or VM, or run the Bash sandbox inside WSL2"([문서](https://code.claude.com/docs/en/sandbox-environments))다.

## 실험 — Linux bubblewrap 안의 브라우저

Docker Desktop 안의 Ubuntu 24.04.5(`--privileged`, 커널 7.0.14-linuxkit), bubblewrap 0.9.0, srt 0.0.84, Playwright 1.66.1. 브라우저 하나에 컨텍스트 둘(S01 과 같은 시험).

```
chromium RESULT=FAIL
browserType.launch: ENOENT: no such file or directory, mkdtemp '/tmp/claude/playwright-artifacts-hpWL65'
```

- 처음에는 이렇게 실패했다. srt 는 안에서 `TMPDIR=/tmp/claude` 로 두는데, 그 폴더를 만들어 두지 않았다.
- Claude Code 는 이 폴더를 스스로 만드는 것으로 본다. 하지만 **확인하지 못함.** srt 로 탐침(S05)을 만들면 하네스가 먼저 만들어야 한다.

`mkdir -p $TMPDIR` 뒤:

```
chromium 0 ok0 / chromium 1 ok1 / chromium RESULT=OK
webkit 0 ok0 / webkit 1 ok1 / webkit RESULT=OK
firefox ... [err] Sandbox: CanCreateUserNamespace() clone() failure: EPERM
```
```
touch: cannot touch '/home/pwuser/escape': Read-only file system
curl: (56) CONNECT tunnel failed, response 403
```

- **Chromium · WebKit 은 bubblewrap 안에서 뜬다.** Mach 가 없으니 macOS 의 제약(S01)이 없다.
  - Playwright 는 기본으로 Chromium 자체 샌드박스를 끈다(`chromiumSandbox` 기본 `false`, [Playwright 문서](https://playwright.dev/docs/api/class-browsertype)). 그래서 안쪽에서 user namespace 를 새로 만들 일이 없다.
- **Firefox 는 실패한다.** Firefox 의 자체 샌드박스가 user namespace 를 만들려다 막힌다.
  - srt 는 기본으로 이를 막는다. `allowNestedUserNamespaces` 로 열 수 있다. 하지만 그러면 "treat `denyWrite` and the mandatory denies as not holding"([srt README](https://github.com/anthropics/sandbox-runtime)). 열지 않는다.
- 쓰기 · 통신 막음은 지켜졌다.
- **한계:** Docker Desktop 의 VM 안, `--privileged` 컨테이너다. 맨 Ubuntu 호스트의 AppArmor 제한(아래)은 이 시험에 없다.

## Ubuntu 24.04 의 AppArmor 제한

- Ubuntu 24.04 부터 `kernel.apparmor_restrict_unprivileged_userns` 가 기본으로 켜진다.
- 그러면 bubblewrap 이 만든 namespace 에서 권한이 빠진다. bubblewrap 과 seccomp 층이 돌지 못한다(srt README 의 "Ubuntu 24.04+ note").
- 해결은 그 sysctl 을 끄는 것이다(srt README). [Claude Code 문서](https://code.claude.com/docs/en/sandbox-setup)도 "On Ubuntu, AppArmor can stop bubblewrap from starting" 라고 한다.
- 하네스는 이미 bubblewrap 이 없으면 멈춘다. 하지만 **있는데 AppArmor 로 못 도는 경우**는 claude 의 `failIfUnavailable` 에서야 멈춘다.
- **2026-12-29 맨 Ubuntu 러너 실측(T35):** sysctl 만 끄면 모자랐다. 이 러너는 AppArmor 프로필 `bwrap-userns-restrict` 를 올려 두어, bwrap 의 자식이 user namespace 를 한 겹 더 만들지 못했다(sandbox-runtime 의 seccomp 층이 그것을 쓴다). sysctl 0 과 그 프로필 내리기를 둘 다 해야 sandbox-runtime 이 돌고 Chromium · WebKit 이 떴다.

## 보완안

**1. Linux 를 CI 에서 시험한다(토큰 0).**
- GitHub Actions `ubuntu-latest`(24.04)에서 bubblewrap · socat 을 깔고, srt 로 위 시험과 T8 의 빌드 명령을 돌린다.
- 같은 작업에서 AppArmor sysctl 을 켠 채 한 번, 끈 채 한 번 돌린다. 막힌 상태의 오류 문구를 얻는다.
- **왜:** 공개 저장소의 표준 러너는 무료다. 맨 Ubuntu 호스트라 Docker 안의 시험이 못 보는 AppArmor 를 본다.

**2. 사전 점검에 AppArmor 안내를 더한다.**
- Linux 에서 `/proc/sys/kernel/apparmor_restrict_unprivileged_userns` 가 `1` 이면 bubblewrap 으로 `true` 를 한 번 돌려 본다.
- 실패하면 "Ubuntu 24.04 의 AppArmor 가 bubblewrap 을 막는다 — sysctl 로 끄거나 bwrap AppArmor 프로필을 둔다" 를 적고 멈춘다.
- 하네스는 sysctl 을 바꾸지 않는다. 시스템 설정이고 `sudo` 가 필요하다.

**3. WSL2 는 Linux 와 같은 길로 본다.** Claude Code 문서는 WSL2 를 Linux 와 같이 다룬다(bubblewrap · socat). 직접 돌린 적은 없다 — **확인하지 못함.**

**4. Windows 네이티브는 만들지 않는다. 문서로 길을 안내한다.**

| 길 | 무엇 | 왜 / 한계 |
|---|---|---|
| WSL2 + 하네스 샌드박스 | Linux 와 같다 | Claude Code 문서의 권고. 저장소를 WSL 파일 시스템에 둬야 빠르다 |
| dev container | Claude Code 를 컨테이너에서 돌린다. 기본 거부 방화벽(`init-firewall.sh`) 예제가 있다([문서](https://code.claude.com/docs/en/devcontainer)) | Docker 필요. "do not prevent a malicious project from exfiltrating anything accessible inside the container, including the Claude Code credentials" |
| Docker Sandboxes | Docker 의 에이전트용 microVM. 샌드박스마다 Docker 데몬이 따로 있다([Docker 문서](https://docs.docker.com/sandboxes/)) | 제품 설명은 판매사 자료다. 독립 시험은 없다. 하네스와 함께 돌려 보지 않았다 |
| sandbox-runtime 의 Windows 판 | `srt-win.exe`, 전용 계정 `srt-sandbox` + Windows 필터링 플랫폼으로 통신을 막는다(srt README) | **alpha.** 설치에 관리자 승인 한 번이 필요하다. Claude Code 의 Bash 샌드박스가 이것을 쓰는지는 확인하지 못함 |

- **왜 만들지 않나:** Claude Code 가 Windows 네이티브 Bash 샌드박스를 내지 않았다. 하네스가 따로 격리 층을 만들면 그 경계를 하네스가 책임진다. 현장 사용자도 아직 macOS 뿐이다.

## 버린 방법

| 방법 | 버린 이유 |
|---|---|
| Linux 에서도 S01 의 브라우저 서버 길을 쓴다 | 위 실험 — Chromium 이 bubblewrap 안에서 바로 뜬다. 필요 없다 |
| Firefox 를 위해 `allowNestedUserNamespaces` 를 연다 | 쓰기 막음이 지켜지지 않는다고 srt 가 경고한다. Chromium 으로 시험하면 된다 |
| 하네스가 AppArmor sysctl 을 바꾼다 | 시스템 전체 설정이고 `sudo` 가 필요하다. 사람이 정할 일이다 |
| Windows 용 격리를 하네스가 직접 만든다 | 위 "왜 만들지 않나" |
