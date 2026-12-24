# 09. /tmp 의 참고 사본 32개가 지워짐 — macOS 긴급 공간 확보

2026-12-24 07:58 에 찾았다. 지운 것은 macOS 의 공간 확보 서비스(`deleted_helper`)다. 디스크가 98% 찬 상태에서 소프트웨어 업데이트가 배경 내려받기를 시작했다. 이때 긴급 정리가 돌며 72시간 넘게 접근하지 않은 `/tmp` 파일을 지웠다. 실행 결과에는 영향이 없다.

## 배경

- 숨긴 자료는 `/tmp/ext` 에 둔다. 세 폴더다.
  - `web-bench`(벤치마크 원본 · 숨긴 시험)
  - `claude-quickstarts`(anthropic-ref 조건의 원본)
  - `ralph`(ralph 조건의 원본)
- `/tmp` 에 둔 까닭: 에이전트 작업 폴더 밖이다. 또 숨긴 자료 막기 규칙(`permissions.deny`)이 이 경로를 막는다(04 사전 등록).
- 실행이 읽는 것은 두 곳뿐이다.
  - 프로젝트: `/tmp/ext/web-bench/projects`(실험기의 둘째 인자).
  - 참고 구현: `~/bench-study/vendor`(`conditions/anthropic-ref-setup.sh` · ralph 설정). 12-21 07:37 에 만든 사본이다.
- 12-21 22:26 에 멈추며 백업을 만들었다. 사본은 `~/bench-study/ext-backup`(`cp -Rc`), 체크섬 목록은 `~/bench-study/ext-manifest.sha256`(파일 4,040개)이다. 이때 `shasum` 이 `/tmp/ext` 의 모든 파일을 한 번 읽었다. 이 읽기가 아래 원인에서 중요하다.

## 현상

민감도 실행(08)을 띄우기 전 점검에서 체크섬이 맞지 않았다.
```
$ cd /tmp/ext && shasum -a 256 -c --quiet ~/bench-study/ext-manifest.sha256
./claude-quickstarts/.git/HEAD: FAILED open or read
...
./ralph/loop.sh: FAILED open or read
shasum: WARNING: 32 listed files could not be read
```
폴더는 남았고 수정 시각이 12-24 02:41 이었다. web-bench 파일은 모두 맞았다. 지워진 32개는 이렇다.

| 묶음 | 개수 | 파일 |
|---|---|---|
| claude-quickstarts `.git` | 7 | HEAD · config · packed-refs · shallow · refs/heads/main · pack `.idx` · `.pack` |
| claude-quickstarts `autonomous-coding/` | 13 | 폴더 전부(agent.py · client.py · prompts/ 등) |
| claude-quickstarts 빈 `__init__.py` | 8 | computer-use-best-practices 6 · computer-use-demo 1 · pr-review-crew 1 |
| ralph | 4 | AGENTS.md · PROMPT_build.md · PROMPT_plan.md · loop.sh |

web-bench 밖 파일 918개 중 886개는 남았다. 예: `.git/description` · `.git/index` · `ralph/IMPLEMENTATION_PLAN.md` · browser-use-demo 전부.

## 조사 과정

**가설 1 — 사흘 넘게 안 쓴 `/tmp` 파일을 지우는 정리.** 예전 macOS 의 `periodic` 은 3일이 지난 `/tmp` 파일을 지웠다.
- `/etc/periodic/daily/` 는 이 판(macOS 27.0.1)에 없다.
- web-bench 밖 파일은 모두 12-21 01:16~01:32 에 만들었다. 나이로만 고른다면 918개가 다 지워져야 한다. 886개가 남았으므로 "나이만" 으로는 설명이 안 된다. 이 단계에서는 틀린 가설로 보였다(뒤에서 고쳐 읽음).

**가설 2 — 그 시각에 돌던 실행(r015, anthropic-ref, 00:12~02:42:47)이 지웠다.** 폴더 시각 02:41 이 r015 끝과 가깝다.
- r015 감사: `{'hiddenPath': 0, 'clean': True}`. 숨긴 경로에 닿은 기록이 없다.
- r015 는 참고 구현을 `vendor` 에서 읽는다. 버렸다.

**시스템 로그.** `/usr/bin/log show --start '2026-12-24 02:39:30' --end '2026-12-24 02:43:30' --style compact` → 165,363줄. 많이 남긴 프로세스는 `Storage` 17,746 · `deleted_helper` 17,259 · `deleted` 12,230 이었다. 차례대로 줄이면 이렇다(원문, 앞 시각 생략 · 줄임).
```
02:40:13.204 softwareupdated  BackgroundActions: Automatic check parameters: autoDownload=YES, ...
02:40:13.219 softwareupdated  BackgroundActivity: Starting background download now.
02:40:13.306 deleted          activating connection: ... name=com.apple.cache_delete.peer[712]...
02:40:13.327 deleted          User specified CACHE_DELETE_URGENCY: 4
02:40:13.430 mobileassetd     determining reclaimable space | urgency:4(EMERGENCY), volume:/System/Volumes/Data
02:41:25.854 deleted_helper   1911 purge_orphans ENTRY urgency: 4 : <private> freespace: 9068011520
02:41:25.854 deleted_helper   1930 purge_orphans urgency: 4, pruning tmp dirs
02:41:25.869 deleted_helper   171 pruneDir rmdir'ing <private>
```
- PID 712 는 `/System/Library/CoreServices/Software Update.app/.../suhelperd` 다(`ps -p 712`).
- 02:41:25~02:41:40 의 `deleted_helper` 메시지: `pruneDir unlink'ing` 2,679 · `pruneDir rmdir'ing` 3,215 · `Could not rmdir ...: Directory not empty` 1,920. 경로는 `<private>` 로 가려져 어느 파일인지는 로그로 볼 수 없다.
- 같은 서비스의 긴급도 1 호출(02:40:13 · 02:40:21)은 `clearing: /private/var/dirs_cleaner/` 만 하고 `pruning tmp dirs` 가 없다. tmp 정리는 긴급도 4 에서만 보였다.
- 남은 공간: 02:40:13 에 7,511,973,888 B, 02:41:25 에 9,068,011,520 B. 지금 `df -h`: `460Gi 398Gi 10Gi 98%`.

**왜 32개만인가 — atime 이 읽을 때마다 바뀌지 않는다.** 실험으로 확인했다.
```
-- 만든 직후
a a=1798068140.173906289 m=1798068140.173962782
e a=1798068140.173996903 m=1798068140.173996903        (e 는 빈 파일)
-- 첫 읽기 뒤 (2초 뒤 cat)
a a=1798068142.204527283 m=1798068140.173962782        ← 바뀜
e a=1798068140.173996903                               ← 안 바뀜
-- 두 번째 읽기 뒤 (다시 2초 뒤 cat)
a a=1798068142.204527283                               ← 안 바뀜
e a=1798068140.173996903                               ← 안 바뀜
```
- 쓴 뒤 처음 읽으면 atime 이 바뀐다. 그 뒤 곧 다시 읽으면 바뀌지 않는다. 빈 파일은 읽어도 바뀌지 않는다.
- 정확히 몇 시간이 지나야 다시 바뀌는지는 확인하지 못했다(Linux 의 relatime 은 24시간이다).

이 규칙을 32개에 대 보면 맞는다.
- 12-21 22:26 의 `shasum` 은 모든 파일을 읽었다. 만든 뒤 한 번도 읽지 않은 파일은 이때 atime 이 22:26 이 됐다. 정리 시각에 72시간이 안 돼 남았다(886개).
- 그보다 먼저 읽은 파일은 atime 이 그때로 굳었다. `shasum` 이 읽어도 바뀌지 않았다.
  - `.git` 7개는 `git log` · `rev-parse` 가 읽는 파일(HEAD · config · packed-refs · shallow · refs · pack)과 같다. 이 명령들이 읽지 않는 `description` · `index` · `hooks/` 는 남았다.
  - `autonomous-coding/` 와 ralph 의 네 파일은 조사 · 사본 만들기 때 읽은 파일이다. 읽지 않은 `IMPLEMENTATION_PLAN.md` 는 남았다.
  - 그 읽기의 정확한 시각은 확인하지 못했다(조사용 하위 에이전트 기록은 보지 않았다). 남은 파일 · 지운 파일의 갈림이 "먼저 읽었나" 와 맞는다는 것까지가 확인한 것이다.
- 빈 파일은 atime 이 만든 시각(12-21 01:16)에 머문다. web-bench 밖 빈 파일 8개가 모두 지워졌다(8/8).

**대조군 — web-bench 의 빈 파일 9개는 남았다.** 같은 종류의 빈 파일이지만 web-bench 는 12-21 02:54:46 에 받았다. 정리 시각(12-24 02:41:25)에 나이가 71시간 47분이다. 지워진 빈 파일은 73시간 25분이다. 그래서 기준은 71.8~73.4시간 사이다. 72시간(3일)과 맞는다. Apple 문서로 규칙을 확인하지는 못했다.

## 원인

1. 디스크가 98% 찼다(남은 공간 약 7.5~10 GB). 실험 폴더는 3 GB 남짓이고, 나머지는 실험 밖 사용이다.
2. 12-24 02:40:13 에 소프트웨어 업데이트가 정기 확인 뒤 배경 내려받기(`autoDownload=YES`)를 시작했다. `suhelperd` 가 공간을 긴급도 4(EMERGENCY)로 요청했다.
3. 02:41:25 에 `deleted_helper` 가 긴급 정리의 한 단계로 tmp 폴더를 정리했다(`pruning tmp dirs`). 72시간 넘게 접근하지 않은 파일을 지우고 빈 폴더를 지웠다.
4. `/tmp/ext` 의 파일 중 atime 이 12-21 02:41 보다 이른 것이 32개였다. 그 까닭은 위 "atime 이 읽을 때마다 바뀌지 않는다" 다.

**왜 그동안 드러나지 않았나.**
- tmp 정리는 긴급도 4 에서만 돈다(위 로그). 디스크가 이만큼 찬 뒤에야 불렸다.
- `/tmp/ext` 를 12-21 에 만들었다. 12-24 02:41 이 72시간을 넘긴 파일이 생길 수 있는 첫 무렵이었다.

**영향.** 실행에는 없다.
- 지워진 것은 조사 때 받은 사본이다. 실행은 web-bench 와 `vendor` 만 쓴다.
- web-bench 는 02:54 에 받아 72시간이 되기 13분 전이었다. 그래서 모두 남았다. 체크섬 4,040개가 맞는다.
- r015 는 상한(150분)으로 끝났다(`killedAtCap: True`, 150.3분). 작업 폴더는 `/Users/Shared/bench-study` 다.

**위험이었던 것.** 남은 프로젝트(table · react · mobx · esmodule)의 web-bench 파일도 atime 이 12-21 이었다. 예: `table/tasks.jsonl` 은 `Dec 21 03:11:35`. 다음 긴급 정리 때 지워질 수 있었다. 다음 업데이트 확인은 로그상 12-24 20:38 이다(`Next check=2026. 12. 24. 오후 8:38`).

## 해결

- 백업에서 없는 파일만 되살렸다. `rsync -a --ignore-existing ~/bench-study/ext-backup/ /tmp/ext/` 뒤 체크섬 4,040개 일치.
  - `--ignore-existing` 인 까닭: 남은 파일은 체크섬이 맞았다. 덮어쓸 까닭이 없다.
  - 부작용: rsync 가 폴더 수정 시각을 백업 값으로 바꿔 02:41 흔적이 지워졌다. 원인은 로그로 찾았다.
- `/tmp/ext` 의 모든 파일 atime 을 지금으로 바꿨다(`find /tmp/ext -exec touch -a {} +`).
  - `touch -a` 는 읽기와 달리 atime 을 바로 쓴다. 빈 파일에도 먹는다. 확인: 빈 `__init__.py` 의 atime 이 `12-24 07:59` 다.
  - 내용 · 수정 시각은 그대로라 체크섬은 같다.
- 6시간마다 같은 갱신을 하는 작업을 띄웠다. 명령: `nohup bash -c 'while :; do find /tmp/ext -exec touch -a {} + 2>/dev/null; sleep 21600; done' &`.
  - 6시간인 까닭: 기준이 72시간이라 열두 번의 여유가 있다. 한 번에 0.18초(`/usr/bin/time`)라 비용이 없다.
  - 본 실험이 끝나면 멈춘다.
- 디스크 비우기는 사용자 파일이라 사용자가 정한다. 비우면 긴급 정리 자체가 덜 돈다.
  - 12-24 08:4x 사용자 승인으로 다시 받을 수 있는 캐시 두 곳만 비웠다. `npm cache clean --force`(`~/.npm/_cacache` 15G) · `uv cache clean`(`Removed 76278 files (4.2GiB)`).
  - `~/.npm/_npx`(2.3G)는 남겼다. 그때 돌던 MCP 서버(`npm exec @playwright/mcp@latest` 등 41개)가 거기서 코드를 읽는다. 지우면 도는 서버가 깨진다.
  - 결과: `df -h` 남은 공간 8.8Gi → 25Gi(98% → 94%). 도는 실행(r020)과 MCP 서버는 그대로였다.

## 버린 방법

| 방법 | 버린 이유 |
|---|---|
| 벤치마크를 `/tmp` 밖으로 옮김 | `permissions.deny` 경로와 실험기 인자가 바뀐다. 이미 돈 실행과 조건이 달라진다 |
| 체크섬 점검을 자주 돌림 | 읽기는 atime 을 늘 바꾸지 않는다. 빈 파일은 아예 안 바뀐다(위 실험) |
| 소프트웨어 업데이트 자동 내려받기 끄기 | 사용자 기기 설정이다. 다른 큰 쓰기도 긴급 정리를 부를 수 있어 원인을 다 막지 못한다 |
| 실험이 내 쪽에서 디스크를 비움 | 사용자 파일을 지우는 일이라 사용자가 정한다 |

## 확인

- `cd /tmp/ext && shasum -a 256 -c --quiet ~/bench-study/ext-manifest.sha256` → 출력 없음(4,040개 일치).
- `find /tmp/ext -type f -atime +2 | wc -l` → `0`.
- 갱신 작업 PID 39701 이 돈다(`ps -p 39701`).

## 배운 점

- macOS 에서 `/tmp` 는 재부팅만이 아니라 디스크가 찼을 때도 비워진다. 긴 실험 전에 남은 공간을 본다.
- 접근 시각으로 지우는 정리에는 "읽기" 가 방패가 되지 않는다. 지킬 파일은 `touch -a` 로 직접 갱신하거나 `/tmp` 밖에 둔다.
- 누가 지웠는지는 `log show` 로 그 시각을 떠서 `deleted` · `deleted_helper` 의 `urgency` · `pruning tmp dirs` 를 먼저 본다.
- 나이로 안 맞는다고 나이 가설을 버리기 전에, 그 시각 값이 실제로 어떻게 바뀌는지부터 잰다.
