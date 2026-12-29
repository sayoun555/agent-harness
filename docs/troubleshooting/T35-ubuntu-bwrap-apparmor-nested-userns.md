# T35. 맨 Ubuntu 24.04 에서 bubblewrap 은 도는데 샌드박스는 돌지 않았다 — sysctl 만으로는 모자랐다

## 배경

0.3.32 에서 Linux 사전 점검이 bubblewrap 을 한 번 돌려 보게 했다(`lib/sandbox.sh:sandbox_bwrap_problem`).
- 목적: Ubuntu 24.04 의 AppArmor 제한(`kernel.apparmor_restrict_unprivileged_userns=1`)처럼 패키지가 있어도 샌드박스가 못 도는 기계를, 모델을 부르기 전에 알아본다.
- 근거로 삼은 것: sandbox-runtime README 의 "Ubuntu 24.04+ note" — 제한을 sysctl 로 끄라고 한다.
- 맨 Ubuntu 호스트는 Docker 안에서 흉내 낼 수 없어(AppArmor 없음) 손으로 도는 CI 작업 `sandbox-linux`(`tests/sandbox-linux-smoke.sh`)를 함께 만들었다.

## 현상

`sandbox-linux` 첫 실행(GitHub Actions ubuntu-latest, main 의 dd7f861):

```
apparmor_restrict_unprivileged_userns=1
✗ 제한이 켜져 있는데 사전 점검이 알리지 않았다: []
✓ 제한을 끄면 사전 점검을 지나간다
✗ chromium: 출력 없음
✗ webkit: 출력 없음
✓ 홈 쓰기는 막힌다: apply-seccomp: write /proc/self/setgroups (nested userns is capability-restricted; caller must provide CAP_SYS_ADMIN): Permission denied
✗ 바깥 통신: [apply-seccomp: write /proc/self/setgroups (nested userns is capability-restricted; caller must provide CAP_SYS_ADMIN): Permission denied]
```

- 사전 점검은 제한이 켜진 기계를 지나쳤다.
- sysctl 을 끈 뒤에도 sandbox-runtime 이 seccomp 층에서 실패했다.
- "홈 쓰기는 막힌다" 의 ✓ 는 거짓이었다 — 명령 자체가 돌지 않아 파일이 생기지 않은 것이다(점검 스크립트의 결함, 아래 해결 3).

## 조사 과정

1. **가설: sysctl 을 끄면 된다(README).** 위 현상 — 끈 뒤에도 실패. 틀린 가설.
2. **진단을 넣어 상태마다 쟀다.** 탐침 셋: 바깥 bwrap 한 겹 · 그 안에서 `unshare -Ur`(user namespace 한 겹 더) · sandbox-runtime.
   ```
   kernel 7.0.0-1021-aws · bubblewrap 0.11.1 · apparmor_restrict_unprivileged_userns=1
   bwrap AppArmor 프로필 파일: bwrap-userns-restrict glycin.bwrap lxc-usernsexec unprivileged_userns
   올라간 프로필:  :glycin:bwrap bwrap unpriv_bwrap unprivileged_userns
     그대로                    bwrap: ok     안쪽 userns: unshare: write failed /proc/self/uid_map: Operation not permitted  srt: …(nested userns is capability-restricted …)
     sysctl 0                  bwrap: ok     안쪽 userns: unshare: write failed /proc/self/uid_map: Operation not permitted  srt: …(nested userns is capability-restricted …)
     sysctl 0 + bwrap-userns-restrict 내림  bwrap: ok     안쪽 userns: ok     srt: srt-ok
     sysctl 1 + 프로필 내림    bwrap: wrap: loopback: Failed RTM_NEWADDR: Operation not permitted  …
   ```
3. **결과:**
   - 바깥 bwrap 은 네 상태 가운데 셋에서 됐다. 샌드박스의 성패와 맞지 않는다.
   - "안쪽 한 겹" 탐침은 네 상태 모두 sandbox-runtime 과 성패가 같았다.
   - sysctl 0 과 `bwrap-userns-restrict` 프로필 내리기를 **둘 다** 해야 돌았다. 그 상태에서 Chromium · WebKit 이 뜨고, 홈 쓰기(`Read-only file system`) · 바깥 통신(403)은 막혔다.

## 원인

- sandbox-runtime 의 seccomp 층은 bubblewrap 안에서 user namespace 를 하나 더 만든다(README "The command stays in the namespaces made for it").
- 이 러너의 Ubuntu 는 bubblewrap 에 AppArmor 프로필 `bwrap-userns-restrict` 를 올려 둔다. bwrap 자신은 user namespace 를 만들 수 있지만, 그 자식은 `unpriv_bwrap` 로 갇혀 권한이 빠진다. 그래서 안쪽 한 겹을 만들지 못한다. 이 프로필은 sysctl 과 따로 걸린다.
- 사전 점검이 바깥 한 겹만 돌려 봐서 지나쳤다. README 의 안내는 이 프로필이 올라간 기계에서는 모자랐다.
- 확인하지 못함: Ubuntu 데스크톱 기본 설치에서도 이 프로필이 올라가 있는지, Claude Code 에 든 샌드박스가 sandbox-runtime 0.0.84 와 같은 길로 실패하는지(모델 필요).

## 해결

1. **탐침을 한 겹 더(`lib/sandbox.sh:sandbox_bwrap_problem`).**
   ```
   before: bwrap --ro-bind / / --dev /dev --proc /proc --unshare-all true
   after:  위가 되면 이어서 bwrap … --unshare-all -- unshare -Ur true
   ```
   - 왜: 진단의 네 상태에서 이 탐침만 sandbox-runtime 과 성패가 같았다.
   - `unshare` 가 없으면(최소 배포판) 바깥만 본다 — 없는 도구로 거짓 실패를 내지 않는다.
2. **고칠 길을 실측대로(`sandbox_userns_fix`).** 이 기계에 해당하는 것만 적는다.
   - sysctl 이 1 이면 `sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0`.
   - `/etc/apparmor.d/bwrap-userns-restrict` 가 있으면 `sudo apparmor_parser -R …`.
   - 대가도 함께 적는다: Ubuntu 가 권한 없는 user namespace 악용을 막으려고 켠 설정이다. 하네스는 바꾸지 않는다 — 사람이 정한다.
3. **점검 스크립트를 고쳤다.** 상태별 진단을 남기고, "막혔다" 는 명령의 종료 코드까지 본다(`touch-exit=1` · `curl-exit≠0`). 샌드박스가 돌지 않아 생긴 거짓 ✓ 를 막는다.

## 버린 방법

| 방법 | 버린 이유 |
|---|---|
| README 대로 sysctl 만 안내 | 실측 — 끈 뒤에도 실패했다 |
| 하네스가 sysctl · AppArmor 를 바꾼다 | 시스템 전체 보안 설정이고 sudo 가 필요하다. 사람이 정한다 |
| 사전 점검이 sandbox-runtime 을 깔아 돌려 본다 | npm 설치 · 판 맞추기가 든다. 한 겹 더 만드는 탐침이 같은 성패를 보였다 |
| 바깥 bwrap 탐침을 그대로 둔다 | 이 러너를 지나쳤다(현상) |

## 확인

- `test_preflight_stops_when_bubblewrap_cannot_run` — 바깥 실패(AppArmor · 컨테이너) · 안쪽 실패(sysctl 1 · 0) 네 갈래.
- `sandbox-linux` 다시 실행(395fcbf, 실행 52444394475): 모두 ✓.
  ```
  ✓ 지금 상태: 샌드박스가 되고 사전 점검도 지나간다
  ✓ 처음 상태로 되돌림: 샌드박스가 안 되고 사전 점검이 멈춘다 — loop.headless.sandbox: bubblewrap 안에서 user namespace 를 한 겹 더 만들지 못한다(unshare: write failed /proc/self/uid_map: Operation not permitted) — … 돌게 하려면: su…
  ✓ bubblewrap 안에서 chromium 브라우저가 뜬다(컨텍스트 둘)
  ✓ bubblewrap 안에서 webkit 브라우저가 뜬다(컨텍스트 둘)
  ✓ 홈 쓰기는 막힌다: touch: cannot touch '/home/runner/escape-probe': Read-only file system touch-exit=1
  ✓ 바깥 통신은 막힌다: curl: (7) CONNECT tunnel failed, response 403 curl-exit=7
  ```

## 배운 점

- 격리를 미리 확인하는 탐침은 실제 격리가 하는 일을 따라 한다. 바깥 한 겹이 되는 것과 샌드박스가 도는 것은 다르다.
- 판매사 README 의 안내도 실제 기계에서 한 번 잰다. 이 러너에는 README 가 말하지 않은 프로필이 더 있었다.
- "막혔다" 를 확인할 때는 명령이 돌았는지(종료 코드)부터 본다.
