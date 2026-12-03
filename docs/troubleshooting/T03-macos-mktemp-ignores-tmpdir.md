# T3. 샌드박스 안에서 게이트가 사유 없이 실패한다 — macOS 의 mktemp 는 템플릿이 없으면 TMPDIR 을 보지 않는다

묶음: 샌드박스 루프 (loop.headless.sandbox, 2026-12) · 목차: [README](README.md) · 공통 배경 · 실험 환경 · 끝까지 돌린 결과: [sandbox-loop.md](sandbox-loop.md)

**배경.**
게이트(`feature verify`)는 빌드 · 테스트 약화 · acceptance 같은 단계를 차례로 돈다.
단계마다 `lib/cli.sh` 의 `run_step` 이 명령 출력을 임시 파일에 받는다. 실패하면 그 출력의 끝을 실패 사유(detail)로 원장에 남긴다. 다음 구현자는 그 사유를 보고 고친다.

**현상.**
첫 실제 샌드박스 루프(작은 프로젝트, `src/math.js` 에 `sub` 를 export 하는 기능 하나, 세션 모델 haiku, 최대 2바퀴)의 결과다.

```json
{"stopReason":"max-iterations", …, "steps":[
  {"iteration":1,"feature":"sub","attempt":1,"node":"gate","result":"pending","reason":"테스트 약화 실패"},
  {"iteration":2,"feature":"sub","attempt":2,"node":"gate","result":"pending","reason":"테스트 약화 실패"}]}
```

두 시도 모두 "테스트 약화" 단계에서 실패했다. 실패 사유(detail)는 비어 있었다. 이 프로젝트(generic 프리셋)에는 테스트 약화 패턴이 없으니 그 단계는 "감시하지 못함" 으로 통과해야 정상이다.

**조사 과정.**
1. 가설: 테스트 약화 검사의 논리가 이 상태에서 틀린다.
   루프가 끝난 작업 트리를 복사해 샌드박스 밖에서 `harness test-guard` 를 돌렸다. 통과했다.
   ```
   ⚠️ test-guard: 감시하지 못했다 — 패턴 미설정 — 프리셋의 testGuard 를 채운다
   test-guard exit=0
   ```
   같은 상태에서 샌드박스 밖이면 통과하므로, 논리가 아니라 환경 문제다.
2. 가설: 단계의 명령이 돌기 전에 실패했다.
   사유가 비어 있다는 것은 출력을 받는 장치부터 실패했다는 뜻일 수 있다. `run_step` 은 출력을 `log="$(mktemp)"` 로 만든 임시 파일에 받는다.
   이 루프에서 그 임시 파일을 처음 만드는 단계가 테스트 약화였다. 앞 단계(빌드 · 포맷)는 generic 프리셋에 없어 건너뛴다.
3. 샌드박스 안에서 임시 파일을 만들어 봤다.
   ```
   TMPDIR=/tmp/claude-<uid>
   mktemp: mkstemp failed on /var/folders/…/T/tmp.x3HtMEUJIk: Operation not permitted
   mktemp= rc=1
   (eval):1: operation not permitted: /tmp/sbx-t.txt
   tmp-write rc=1
   inner TMPDIR=/tmp/claude-<uid>
   mktemp: mkstemp failed on /var/folders/…/T/tmp.tzFpSyuOPe: Operation not permitted
   ```
   샌드박스는 `TMPDIR` 을 `/tmp/claude-<uid>` 로 바꾸고 그곳만 쓰게 연다(`/tmp` 자체도 막힌다). 그런데 `mktemp` 는 `TMPDIR` 이 아니라 `/var/folders/…/T` 에 만들려다 막혔다.
4. 샌드박스 밖에서 재현했다.
   ```
   $ TMPDIR=/tmp/sbx-tmpdir-check mktemp
   /var/folders/…/T/tmp.wvbqKkkMhn                  ← TMPDIR 을 무시한다
   $ TMPDIR=/tmp/sbx-tmpdir-check bash -c 'source lib/common.sh; temp_file'
   /tmp/sbx-tmpdir-check/harness.cxaoLJ             ← 템플릿을 주면 따른다
   ```
   `man mktemp`(macOS)의 설명이 이를 뒷받침한다. "If the -t prefix option is given, mktemp will generate a template string based on the prefix and the _CS_DARWIN_USER_TEMP_DIR configuration variable if available. Fallback locations if _CS_DARWIN_USER_TEMP_DIR is not available are TMPDIR, …"
   인자 없는 `mktemp` 는 `-t tmp` 처럼 동작하고, macOS 에서는 `_CS_DARWIN_USER_TEMP_DIR`(=`/var/folders/…/T`)이 늘 있으니 `TMPDIR` 은 보지 않는다.
   GNU(리눅스 · Git Bash)의 `mktemp` 는 `TMPDIR` 을 따른다. 그래서 macOS 에서만 생긴다.

**원인.** 이렇게 이어졌다.
1. 샌드박스가 쓰기를 `TMPDIR`(`/tmp/claude-<uid>`)에만 연다.
2. macOS 의 템플릿 없는 `mktemp` 는 `TMPDIR` 을 무시하고 `/var/folders/…/T` 에 만들려다 막힌다.
3. `run_step` 의 `log` 가 빈 문자열이 된다.
4. 빈 경로로의 리다이렉트가 실패해 단계가 실패를 돌려준다. 출력도 빈 채다.
5. 사유 없는 "테스트 약화 실패" 가 된다.

샌드박스 밖에서는 `/var/folders/…/T` 에 쓸 수 있어서 그동안 드러나지 않았다.
`mktemp` 를 부르는 곳이 코어에 13곳 있었다. 모두 같은 위험이었다.

**해결.**
- 임시 파일은 `temp_file`(`lib/common.sh`) 하나로 만든다. 템플릿 경로를 주면 macOS 도 그 자리에 만든다.
  ```bash
  # 전: 13곳에서 제각각
  log="$(mktemp)"
  # 후: 늘 $TMPDIR 아래
  temp_file() { mktemp "${TMPDIR:-/tmp}/harness.XXXXXX"; }
  log="$(temp_file)"
  ```
  코어의 템플릿 없는 `mktemp` 13곳을 모두 바꿨다. 다시 생기지 않게 테스트가 막는다(`test_temp_files_follow_tmpdir` — `bin` · `commands` · `lib` 에서 템플릿 없는 `mktemp` 를 찾으면 실패).
- 그래도 임시 파일을 못 만들면 사유를 남긴다. `run_step` 이 "명령 출력을 받을 임시 파일을 만들지 못했다(TMPDIR=…)" 를 사유로 돌려준다. 다시는 빈 사유로 실패하지 않는다.

**버린 방법.**

| 방법 | 버린 이유 |
|---|---|
| 샌드박스 설정에 `/var/folders/…/T` 쓰기를 열기 | 그 폴더는 그 사용자의 모든 앱이 쓰는 임시 폴더다. 샌드박스 밖과 섞이는 통로가 된다. 리눅스에는 없는 경로라 OS 마다 다르게 적어야 한다 |
| `mktemp -t harness` | macOS 에서는 `-t` 도 `_CS_DARWIN_USER_TEMP_DIR` 이 먼저다. 템플릿 경로를 직접 주는 것만 `TMPDIR` 을 확실히 따른다 |
| 하네스가 `TMPDIR` 을 `/var/folders/…/T` 로 되돌리기 | 샌드박스가 정한 쓰기 위치를 하네스가 어기는 것이다. 막히는 것도 그대로다 |

**확인.**
- `test_temp_files_follow_tmpdir` 통과.
- 고친 뒤 같은 샌드박스 루프가 게이트 · 검증 · 기록까지 지나갔다(아래 "끝까지 돌린 결과").

**배운 점.**
- 사유가 비어 있는 실패는 "명령이 돌기 전에 실패했다" 는 신호다. 출력을 받는 장치(임시 파일 · 파이프)부터 의심한다.
- 같은 명령이 플랫폼마다 다르게 동작하면(BSD 와 GNU) 기본값에 기대지 말고 인자로 못박는다.
