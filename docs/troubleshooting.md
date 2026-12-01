# 트러블슈팅 — 하네스를 만들다 부딪힌 문제

현장(다른 저장소에서 하네스를 쓰다)에서 나온 문제는 [현장 보고](field-reports.md)에 있다. 여기는 하네스를 만들고 시험하다 생긴 문제다.
항목마다 현상 → 원인(근거) → 해결 → 버린 방법과 이유 → 확인 순서로 적는다. 원인은 추측이 아니라 재현 · 실험 · 문서로 확인한 것만 적는다.

## 샌드박스 루프 (loop.headless.sandbox, 2026-12)

`loop run` 이 headless claude 를 Claude Code 샌드박스(macOS Seatbelt · Linux bubblewrap) 안에서 띄우게 하면서 생긴 문제다.
실험 환경: Claude Code 2.1.332(네이티브 판), macOS, `claude -p --model haiku --settings '{"sandbox": {...}}'` 로 명령을 하나씩 시켜 결과를 봤다.

### T1. 샌드박스를 켜면 요금제 사용량을 읽지 못해, 사용량 멈춤이 조용히 꺼진다

**현상.** 샌드박스 안에서 `claude -p /usage` 를 시키면 종료 코드는 0 인데 사용량 줄이 없는 JSON 이 나왔다. 샌드박스 기록에는 `deny network-outbound api.anthropic.com:443` 이 찍혔다.

**원인.**
- 하네스는 바퀴마다 요금제 사용량을 읽어 기준을 넘으면 다음 기능을 시작하지 않는다. 그 읽기는 `harness loop tick` → `lib/usage.sh` 가 `claude -p /usage` 를 부르는 것이고, 루프의 실행기(서브에이전트)가 Bash 로 실행한다.
- 샌드박스는 Bash 와 그 자식 프로세스의 통신을 모두 허용 목록으로 거른다(Claude Code 문서: "applies to all subprocess commands"). 하네스 자신의 명령도 루프 안에서는 자식 프로세스라 같이 걸린다. claude 본체의 API 통신은 Bash 밖이라 걸리지 않아서, 루프는 멀쩡히 도는데 사용량만 못 읽는다.
- 하네스는 사용량을 읽지 못하면 막지 않는다(구독이 아닌 환경 · CLI 형식 변경을 대비한 설계). 그래서 실패가 "읽지 못함 → 그대로 돈다" 로 조용히 끝나, 계정 한도 보호가 꺼진 줄 모르게 된다.

**해결.** 샌드박스 설정을 만들 때 `api.anthropic.com` 을 늘 허용 목록에 넣는다(`lib/sandbox.sh` 의 `SANDBOX_HARNESS_DOMAIN`). 설정으로 빼지 못하게 코드에 둔다.

**버린 방법.**
- 프로젝트 설정(allowedDomains)에 적게 하기 — 적는 걸 잊으면 사용량 보호가 조용히 꺼진다(실패가 열린 쪽으로 난다). 하네스가 스스로 필요한 통신은 하네스가 연다.
- 사용량을 샌드박스 밖(`loop run` 셸)에서 읽어 파일로 넘기기 — 대화 세션에서 도는 루프(스킬)는 `loop run` 을 거치지 않아 경로가 둘로 갈라진다. 실행기가 읽는 지금 경로 하나를 유지한다.

**대가.** 에이전트의 셸도 `api.anthropic.com` 에 닿는다. 그 주소는 claude 본체가 이미 통신하는 곳이고 Anthropic API 만 받으므로 새 반출 통로로 보지 않았다.

**확인.** 같은 실험에 `allowedDomains: ["api.anthropic.com"]` 를 주자 `Current session: 13% used …` 가 읽혔다. 실제 루프(아래 T3 확인)에서도 바퀴마다 세션 · 주간 % 가 trace 에 남았다.

### T2. 사용자 설정의 확인 규칙(`Bash(rm *)`)은 샌드박스 안에서도 그대로 걸린다

**현상.** 샌드박스 + `autoAllowBashIfSandboxed: true` 로 `rm ./파일` 을 시키자 "Claude requested permissions to use Bash, but you haven't granted it yet" 로 거부됐다(headless 라 물을 사람이 없다). 파일은 남았다.

**원인.** 권한 규칙과 샌드박스는 다른 층이다. 권한은 deny → ask → allow 순으로 판정되고, 사용자 설정(`~/.claude/settings.json`)의 ask 규칙은 프로젝트 · 실행 설정의 허용으로 풀리지 않는다(현장 보고 L2 에서 확인한 것과 같다). `autoAllowBashIfSandboxed` 는 "샌드박스 안이면 묻지 않고 허용" 인데, 명시적인 ask 규칙이 그보다 먼저다.

**해결.** 하네스는 풀지 않는다. 루프의 구현자는 지금처럼 `harness rm`(지우지 않고 `.harness/runs/removed/` 로 옮긴다)을 쓴다.

**버린 방법.** `--settings` 로 `Bash(rm *)` 허용을 넘기기 — ask 가 allow 보다 먼저라 효과가 없고, 효과가 있더라도 사용자가 둔 안전 규칙을 하네스가 덮어쓰는 것이다. 하네스는 권한을 스스로 넓히지 않는다는 원칙과 어긋난다.

**정리.** 샌드박스가 있어도 확인 규칙을 사용자가 직접 풀지 않는 한 `harness rm` 은 필요하다. 샌드박스 안에서는 지워도 작업 폴더 안이고 git 으로 되살릴 수 있으니, 사용자가 그 규칙을 풀지는 사용자가 정한다.

### T3. 샌드박스 안에서 게이트가 사유 없이 실패한다 — macOS 의 mktemp 는 템플릿이 없으면 TMPDIR 을 보지 않는다

**현상.** 실제 샌드박스 루프(작은 프로젝트, 기능 하나)에서 두 시도 모두 게이트의 "테스트 약화" 단계가 실패했다. 실패 사유(detail)가 비어 있었다. 같은 상태를 복사해 샌드박스 밖에서 `harness test-guard` 를 돌리면 통과했다.

**원인.**
- 게이트는 단계마다 출력을 임시 파일에 받아 실패 사유로 남긴다(`lib/cli.sh` 의 `run_step`: `log="$(mktemp)"`). 이 루프에서 그 임시 파일을 처음 만드는 단계가 테스트 약화였다.
- 샌드박스 안에서 `mktemp` 를 시켜 보니 `mkstemp failed on /var/folders/…/T/tmp.…: Operation not permitted` 였다. 그때 `TMPDIR` 은 `/tmp/claude-<uid>` 였고, 샌드박스가 쓰기를 연 임시 폴더는 그곳뿐이다(`/tmp` 자체도 막혔다).
- macOS(BSD) 의 `mktemp` 는 템플릿 없이 부르면 `-t tmp` 처럼 동작하고, 그때 위치는 `_CS_DARWIN_USER_TEMP_DIR`(=/var/folders/…/T) 가 먼저이고 TMPDIR 은 그것이 없을 때만 쓴다(`man mktemp`: "based on the prefix and the _CS_DARWIN_USER_TEMP_DIR configuration variable if available. Fallback locations … are TMPDIR …"). 샌드박스 밖에서도 `TMPDIR=/tmp/x mktemp` 가 `/var/folders/…/T/tmp.…` 를 만드는 것으로 재현했다. GNU(리눅스 · Git Bash) 의 mktemp 는 TMPDIR 을 따른다 — 그래서 macOS 에서만 생긴다.
- 임시 파일을 못 만들자 `run_step` 은 빈 경로로 리다이렉트하다 실패하고, 출력도 빈 채로 "실패" 를 돌려줬다. 그래서 사유 없는 실패가 됐다.

**해결.**
- 임시 파일은 `temp_file`(`lib/common.sh`) 하나로 만든다: `mktemp "${TMPDIR:-/tmp}/harness.XXXXXX"`. 템플릿을 주면 macOS 도 그 자리에 만든다. 코어의 템플릿 없는 `mktemp` 13곳을 모두 바꿨고, 테스트가 다시 생기지 않게 막는다(`test_temp_files_follow_tmpdir`).
- 그래도 임시 파일을 못 만들면 사유를 남긴다: `run_step` 이 "명령 출력을 받을 임시 파일을 만들지 못했다(TMPDIR=…)" 를 사유로 돌려준다. 다시는 빈 사유로 실패하지 않는다.

**버린 방법.**
- 샌드박스 설정에 `/var/folders/…/T` 쓰기를 열기 — 그 폴더는 그 사용자의 모든 앱이 쓰는 임시 폴더라 샌드박스 밖과 섞이는 통로가 된다. 그리고 리눅스에는 없는 경로라 OS 마다 다르게 적어야 한다.
- `mktemp -t harness` — macOS 에서는 여전히 `_CS_DARWIN_USER_TEMP_DIR` 이 먼저다. 템플릿 경로를 직접 주는 것만 TMPDIR 을 확실히 따른다.

**확인.** 고친 뒤 같은 샌드박스 루프가 게이트 · 검증 · 기록까지 지나갔다(아래 "끝까지 돌린 결과").

### T4. 임시 파일을 못 만들자, 원장의 실패 기록과 막힘 상태가 HEAD 의 옛 원장으로 덮였다

**현상.** T3 의 루프가 끝난 뒤 원장은 `status: pending, attempts: 0, lastFailure: 없음` 이었다. trace 에는 게이트 실패 두 번과, 두 번째 실패로 막힘(blocked)이 되어 변경을 `harness/sub` 브랜치에 보관한 기록이 있었다. 원장은 보관 사유 `blocked` 만 남기고 나머지가 처음 상태로 돌아가 있었다.

**원인.**
- 커밋 운용에서 막힘이 되면 그 시도의 변경을 브랜치에 보관하고 작업 트리를 HEAD 로 되돌린다(`lib/park.sh` 의 `restore_clean_tree_keeping_ledger`). 원장은 되돌리면 안 되므로 임시 파일에 백업했다가 `git reset --hard` 뒤에 다시 쓴다.
- 그 백업도 템플릿 없는 `mktemp` 였다(T3). 백업이 실패했는데 확인하지 않고 `git reset --hard HEAD` 를 했고, 원장은 HEAD 의 옛 판(시도 0, 사유 없음)으로 돌아갔다. 복원(`cp 백업 원장`)도 빈 경로라 실패했다. 그 뒤에 보관 위치만 새로 적혀 `reason: blocked` 만 남았다.
- 게다가 보관 함수(`set_aside_changes`)는 보관을 시도하기 **전에** 진행 중 표시 · 범위를 지웠다. 보관이 실패해도 그 표시는 이미 사라져, 트리에 남은 변경의 주인을 알 수 없게 된다.
- 샌드박스와 상관없이 위험하다 — 임시 폴더가 가득 차거나 권한이 없을 때도 같은 일이 생긴다.

**해결.**
- 백업이 안 되면 되돌리지 않고 멈춘다(`restore_clean_tree_keeping_ledger`: 백업 · 복사가 실패하면 `git reset` 전에 멈춤, "변경은 그대로 있다").
- 보관(`park_changes` · `park_as_patch`)이 실패하면 보관 함수가 멈추고, 진행 중 표시 · 범위는 보관이 끝난 **뒤에** 지운다. 패치를 못 만들면 되돌리지 않는다.
- 임시 인덱스(`with_temp_index`)도 못 만들면 멈춘다 — 빈 `GIT_INDEX_FILE` 이면 git 이 진짜 인덱스를 써서 사람의 스테이징을 건드린다.

**버린 방법.** 원장을 임시 파일 대신 `.harness/` 안에 백업하기 — `git clean -fdq` 와 같은 정리 단계가 바뀔 때마다 그 백업 파일이 지워지지 않는지 따로 챙겨야 한다. 임시 파일은 그대로 두고, 실패를 확인해 되돌리기 전에 멈추는 쪽이 경로가 짧다.

**확인.** `TMPDIR=/없는-폴더` 로 park 를 시키면 종료 코드 3 으로 멈추고, 트리의 변경 · 원장의 진행 중 표시가 그대로 남는다(`test_park_does_not_reset_without_ledger_backup`).

### 끝까지 돌린 결과

T1 · T3 · T4 를 고친 뒤 같은 작은 프로젝트(generic, 커밋 운용, 기능 하나 — `src/math.js` 에 `sub` 를 export, 세션 모델 haiku)를 샌드박스 루프로 다시 돌렸다.
사용량 읽기(세션 33 → 34%) → 구현 → 게이트 통과 → 독립 검증 승인 → 샌드박스 안에서 git 커밋 → 보고서까지 한 바퀴에 끝났다(`all-done`, 약 1분 20초).
같은 설정에서 바깥 주소(example.com) · 홈 폴더 쓰기는 막히고, 서브에이전트의 셸 명령도 같은 샌드박스에 갇히는 것을 따로 확인했다.
아직 보지 않은 것: Linux · WSL2(bubblewrap), 프리셋의 빌드 도구 목록(Gradle · npm · uv 가 실제로 쓰는 저장소 · 캐시 경로) — 빌드가 막히면 사전 점검이 보여 주는 허용 목록에 더한다.
