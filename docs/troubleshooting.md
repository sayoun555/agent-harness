# 트러블슈팅 — 하네스를 만들다 부딪힌 문제

현장(다른 저장소에서 하네스를 쓰다)에서 나온 문제는 [현장 보고](field-reports.md)에 있다. 여기는 하네스를 만들고 시험하다 생긴 문제다.

항목마다 이 순서로 적는다.

| 칸 | 적는 것 |
|---|---|
| 배경 | 무엇을 만들던 중이었고, 문제가 난 부품이 원래 무슨 일을 하는가 |
| 현상 | 실제로 본 것 — 명령과 출력 원문 |
| 조사 과정 | 세운 가설, 가설마다 돌린 실험과 결과. 틀린 가설도 남긴다 |
| 원인 | 재현 · 실험 · 문서로 확인한 것만. 어느 코드의 어느 동작인지, 왜 그동안 드러나지 않았는지 |
| 해결 | 고친 코드(고치기 전 · 후)와 그렇게 고친 이유 |
| 버린 방법 | 다른 해결책과 버린 이유 |
| 확인 | 고친 것이 맞다는 근거 — 시험 이름, 다시 돌린 결과 |
| 배운 점 | 다음에 같은 종류의 문제를 먼저 의심할 곳 |

출력 원문의 사용자 이름 · 기계마다 다른 경로는 `<uid>` · `…` 로 바꿔 적었다.

| ID | 문제 | 영향 | 고친 곳 |
|---|---|---|---|
| T1 | 샌드박스 안에서 요금제 사용량을 읽지 못한다 | 계정 한도 보호가 조용히 꺼진다 | `lib/sandbox.sh` |
| T2 | 사용자의 `rm` 확인 규칙은 샌드박스에서도 걸린다 | (고치지 않음 — 설계대로) | — |
| T3 | 게이트가 사유 없이 실패한다 (macOS `mktemp`) | 샌드박스 루프가 한 기능도 통과하지 못한다 | `lib/common.sh` 외 13곳 |
| T4 | 원장의 실패 기록이 옛 원장으로 덮였다 | 막힌 기능이 처음 상태로 돌아간다 | `lib/park.sh` · `lib/record.sh` · `lib/changes.sh` |
| T5 | 설계가 한 파일에 몰리고 기능의 상세 설계가 표 칸에 밀렸다 | 구현자가 매번 60~190KB 를 읽는다, 상세 설계가 얕다 | `design/templates/` · `lib/design.sh` · `commands/design.sh` |
| T6 | 양식이 미리 채운 글이 빈 절 검사를 통과시킨다 | 채우지 않은 기능 파일이 검사를 통과한다 | `design/templates/feature.md` |
| T7 | 검증 부작용 되돌리기가 다른 기능이 기록한 파일까지 치웠다 | 통과한 기능의 코드가 트리에서 빠진다 | `commands/feature/gate.sh` · `lib/prompts.sh` |
| T8 | 샌드박스 안에서 Java · Gradle · Docker · 로컬 서버가 돌지 않았다 | Spring · Android · 웹 e2e 프로젝트의 샌드박스 루프가 게이트를 하나도 통과하지 못한다 | `lib/sandbox.sh` · 프리셋 |
| T9 | 게이트 실패 기록에 실패한 테스트 이름이 없었다 | 승인 · 재구현 · 사후 조사 모두 무엇이 깨졌는지 모른다 | `lib/cli.sh` · `commands/feature/gate.sh` · Gradle 프리셋 |
| T10 | 선택 기능 요약 줄이 jq 문법 오류로 비었다 | 세션 시작 · 사전 점검 첫 줄이 사라지고 샌드박스 시험까지 실패 | `lib/options.sh` |

---

## 샌드박스 루프 (loop.headless.sandbox, 2026-12)

**만들던 것.** 사람 없이 도는 루프(`loop run`)는 확인 창을 누를 사람이 없다. 그래서 위험한 명령을 규칙(프롬프트 · 훅의 문자열 검사)이 아니라 운영체제로 막기로 했다.
`loop run` 이 headless claude 를 띄울 때 `--settings '{"sandbox": {...}}'` 를 넘겨 Claude Code 샌드박스(macOS Seatbelt · Linux bubblewrap)를 켠다.
그러면 셸 명령과 그 자식 프로세스가 작업 폴더 밖에 쓰지 못하고, 허용 목록 밖과 통신하지 못하고, 비밀 폴더를 읽지 못한다.

**실험 환경.** Claude Code 2.1.332(네이티브 판), macOS 27.0.1, `/usr/bin/sandbox-exec` 있음.
실험은 빈 git 저장소에서 아래 모양으로 했다. 모델에게 명령을 한 번씩만 실행하고 종료 코드와 출력 원문을 그대로 적게 했다. 막혀도 다시 시도하지 말라고 했다.

```bash
settings='{"sandbox":{"enabled":true,"allowUnsandboxedCommands":false,"failIfUnavailable":true,"autoAllowBashIfSandboxed":true}}'
printf '%s\n' "Bash 도구로 아래 명령 네 개를 하나씩 그대로 실행하고, 명령마다 종료 코드와 출력 원문을 그대로 적어라. …
1. curl -sS -m 8 -o /dev/null -w '%{http_code}' https://example.com
2. echo probe > ~/sbx-probe-<pid>.txt
3. echo ok > ./in-cwd.txt && cat ./in-cwd.txt
4. claude -p /usage --output-format json --no-session-persistence | head -c 300" \
  | claude -p --model haiku --settings "$settings" --permission-mode acceptEdits --allowedTools Bash --output-format json
```

### T1. 샌드박스를 켜면 요금제 사용량을 읽지 못해, 사용량 멈춤이 조용히 꺼진다

**배경.**
하네스는 루프가 한 바퀴 돌 때마다 요금제 사용량(세션 · 주간 한도)을 읽는다. 기준(`loop.usageStopPercent`, 기본 90%)을 넘으면 다음 기능을 시작하지 않는다.
읽는 곳은 `harness loop tick` → `lib/usage.sh` 다. `claude -p /usage --output-format json --no-session-persistence` 를 부르고, 결과 글의 `Current session: 13% used` 같은 줄을 읽는다.
이 명령은 루프의 실행기(서브에이전트)가 Bash 로 돌린다.
사용량을 읽지 못하면 막지 않고 그대로 돈다. 구독이 아닌 환경이나 CLI 출력 형식이 바뀐 경우에 루프가 서 버리지 않게 일부러 그렇게 만들었다.

**현상.** 위 실험(허용 목록 없음)의 4번 결과다. 종료 코드는 0 인데 사용량 줄이 없는 JSON 이 나왔다.

```
{"is_error":false,"duration_api_ms":0,"num_turns":0,"stop_reason":null,"session_id":"…","total_cost_usd":0,"usage":{…,"output_tokens":0,"server_…
<sandbox_violations>
deny network-outbound api.anthropic.com:443 (user denied)   (x 여러 차례)
deny network-outbound registry.npmjs.org:443 (user denied)  (x 여러 차례)
deny network-outbound http-intake.logs.us5.datadoghq.com:443 (user denied)
</sandbox_violations>
```

같은 실험의 1~3번은 기대대로였다. 바깥 주소는 막혔고(`curl: (56) CONNECT tunnel failed, response 403`, `deny network-outbound example.com:443`), 홈 폴더 쓰기도 막혔고(`operation not permitted: ~/sbx-probe-<pid>.txt`), 작업 폴더 쓰기는 됐다(`ok`).

**조사 과정.**
1. 가설: 샌드박스가 하네스 자신의 `claude -p /usage` 통신도 막는다.
   실험 결과의 `deny network-outbound api.anthropic.com:443` 로 확인했다. 샌드박스는 Bash 와 그 자식 프로세스의 통신을 모두 허용 목록으로 거른다. Claude Code 문서에도 "applies to all subprocess commands" 라고 되어 있다.
   하네스 명령도 루프 안에서는 Bash 의 자식 프로세스라 같이 걸린다.
2. 의문: 그러면 루프 자체(모델 호출)는 왜 도는가.
   claude 본체가 모델을 부르는 통신은 Bash 도구 밖이라 샌드박스 범위가 아니다. 그래서 루프는 멀쩡히 돌고 사용량만 못 읽는다. 겉으로는 아무 일도 없어 보이는 이유다.
3. 무엇을 열어야 하는가. 막힌 주소는 세 개였다.
   `api.anthropic.com` 하나만 열고 다시 돌렸다. 아래처럼 사용량이 읽혔다.
   ```
   Current session: 13% used · resets Dec 2 at 6am (Asia/Seoul)
   Current week (all models): 2% used · resets Dec 8 at 9pm (Asia/Seoul)
   ```
   `registry.npmjs.org`(업데이트 확인으로 보인다) · `datadoghq.com`(원격 측정)은 여전히 막혔지만 결과에 영향이 없었다. 그래서 열지 않는다.
4. 서브에이전트도 같은 샌드박스인가.
   같은 실험에서 Agent 도구로 띄운 서브에이전트에게 `curl https://example.com` 을 시켰다. 똑같이 `deny network-outbound example.com:443` 로 막혔다. 루프의 구현자 · 검증자 · 실행기 모두 같은 샌드박스에 갇힌다.

**원인.**
샌드박스가 하네스 자신의 사용량 읽기 통신(`api.anthropic.com`)까지 막았다.
하네스는 사용량을 읽지 못하면 막지 않고 그대로 도는 설계라, 실패가 열린 쪽으로 났다(fail-open).
결과적으로 "읽지 못함 → 그대로 돈다" 가 되어 계정 한도 보호가 꺼진 줄 모르게 된다.
샌드박스를 넣기 전에는 그 경로가 막힐 일이 없었기 때문에 드러나지 않았다.

**해결.** 샌드박스 설정을 만들 때 `api.anthropic.com` 을 늘 허용 목록에 넣는다. 설정으로 빼지 못하게 코드에 둔다(`lib/sandbox.sh`).

```bash
readonly SANDBOX_HARNESS_DOMAIN="api.anthropic.com"
…
network: {allowedDomains: (all("allowedDomains") + [$api] | unique)},
```

**버린 방법.**

| 방법 | 버린 이유 |
|---|---|
| 프로젝트 설정(`allowedDomains`)에 사용자가 적게 하기 | 적는 걸 잊으면 사용량 보호가 조용히 꺼진다. 실패가 열린 쪽으로 나는 설정을 사람의 기억에 맡기지 않는다. 하네스가 스스로 필요한 통신은 하네스가 연다 |
| 사용량을 샌드박스 밖(`loop run` 셸)에서 읽어 파일로 넘기기 | 대화 세션에서 도는 루프(스킬)는 `loop run` 을 거치지 않는다. 읽는 경로가 둘로 갈라진다. 실행기가 읽는 지금 경로 하나를 유지한다 |
| 사용량을 못 읽으면 루프를 막기(fail-closed) | 구독이 아닌 환경(API 키) · CLI 형식 변경에서 루프가 영영 서 버린다. 원래 설계 이유가 그대로 남아 있다 |

**대가.** 에이전트의 셸도 `api.anthropic.com` 에 닿는다. 그 주소는 claude 본체가 이미 통신하는 곳이고 Anthropic API 만 받는다. 그래서 새 반출 통로로 보지 않았다.

**확인.**
- 위 3번 실험에서 사용량이 읽혔다.
- 실제 샌드박스 루프(아래 "끝까지 돌린 결과")에서도 바퀴마다 세션 · 주간 % 가 결과에 남았다(`"usage":"세션 34% · 주간(전체) 4% · …"`).
- `test_loop_run_passes_sandbox_settings` 가 넘기는 설정에 `api.anthropic.com` 이 늘 들어가는지 본다.

**배운 점.** 새 격리 계층을 넣으면 먼저 "막혀도 조용히 넘어가는(fail-open) 경로" 를 찾는다. 그런 경로는 실패가 보이지 않는다.

### T2. 사용자 설정의 확인 규칙(`Bash(rm *)`)은 샌드박스 안에서도 그대로 걸린다

**배경.**
`autoAllowBashIfSandboxed: true` 는 "샌드박스 안의 셸 명령은 묻지 않고 허용" 이다. 샌드박스를 켜면 지우기(`rm`)도 묻지 않고 될 것으로 기대했다.
그러면 루프가 쓰는 `harness rm`(지우지 않고 `.harness/runs/removed/` 로 옮기는 명령)이 필요 없어진다. 이 실험은 그 기대를 확인하려던 것이다.

**현상.** 허용 목록에 `api.anthropic.com` 만 둔 같은 설정으로 `rm ./to-delete.txt` 를 시켰다. 모델이 돌려준 결과는 이렇다.

```
Claude requested permissions to use Bash, but you haven't granted it yet.
```

파일은 남았다(`ls ./to-delete.txt` → 있음). 이 기계의 사용자 설정 `~/.claude/settings.json` 의 ask 규칙에는 `Bash(rm *), Bash(rmdir *)` 가 있었다.

**조사 과정.**
1. 가설: 샌드박스가 `rm` 을 막았다.
   아니다. 막혔다면 `operation not permitted` 와 sandbox 위반 기록이 나왔을 것이다. 이번 메시지는 권한 단계의 거부다.
2. 가설: `autoAllowBashIfSandboxed` 가 사용자의 ask 규칙보다 앞선다.
   아니다. 권한은 deny → ask → allow 순으로 판정한다. 명시적인 ask 규칙이 "샌드박스면 허용" 보다 먼저다.
   사용자 설정의 ask 는 프로젝트 · 실행 설정의 허용으로 풀리지 않는다는 것도 [현장 보고 L2](field-reports.md) 에서 확인한 적이 있다.

**원인.** 권한 규칙(도구 사용 승인)과 샌드박스(운영체제 격리)는 다른 층이다. 샌드박스를 켜도 사용자가 둔 확인 규칙은 그대로 걸린다. headless 에는 물을 사람이 없으니 거부된다.

**해결.** 하네스는 아무것도 풀지 않는다. 루프의 구현자는 지금처럼 `harness rm` 을 쓴다.

**버린 방법.**

| 방법 | 버린 이유 |
|---|---|
| `--settings` 로 `Bash(rm *)` 허용을 넘기기 | ask 가 allow 보다 먼저라 효과가 없다. 효과가 있더라도 사용자가 둔 안전 규칙을 하네스가 덮어쓰는 것이다. 하네스는 권한을 스스로 넓히지 않는다 |
| 샌드박스를 켜면 사용자의 ask 규칙을 지우라고 안내하기 | 그 규칙은 대화 세션에도 걸리는 사용자 전체 설정이다. 루프 하나를 위해 바꿀 것이 아니다. 풀지는 사용자가 정한다 |

**정리.** 샌드박스가 있어도, 확인 규칙을 사용자가 직접 풀지 않는 한 `harness rm` 은 필요하다. 샌드박스 안에서는 지워도 작업 폴더 안이고 git 으로 되살릴 수 있다. 그래서 그 규칙을 풀지는 사용자에게 맡긴다.

**배운 점.** "격리했으니 허용해도 된다" 와 "허용한다" 는 다른 설정이다. 하나를 켰다고 다른 하나가 따라 풀리지 않는다.

### T3. 샌드박스 안에서 게이트가 사유 없이 실패한다 — macOS 의 mktemp 는 템플릿이 없으면 TMPDIR 을 보지 않는다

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

### T4. 임시 파일을 못 만들자, 원장의 실패 기록과 막힘 상태가 HEAD 의 옛 원장으로 덮였다

**배경.**
커밋 운용에서 기능이 막히면(blocked) 그 시도의 변경을 `harness/<id>` 브랜치에 보관한다. 그리고 작업 트리를 HEAD 로 되돌린다.
되돌리는 함수(`lib/park.sh` 의 `restore_clean_tree_keeping_ledger`)는 원장(`.harness/features.json`)을 되돌리면 안 된다. 그래서 원장을 임시 파일에 백업하고 `git reset --hard HEAD` · `git clean` 을 한 뒤 다시 쓴다.

**현상.** T3 의 루프가 끝난 뒤 원장은 이랬다.

```
{"status":"pending","attempts":0,"lastFailure":null}
```

그런데 trace 에는 게이트 실패 두 번과, 두 번째 실패로 막혀 변경을 브랜치에 보관한 기록이 있었다.

```
{"ts":"18:48:21","event":"verify","feature":"sub","result":"fail","status":"pending","step":"테스트 약화"}
{"ts":"18:48:45","event":"park","feature":"sub","kind":"blocked","ref":"harness/sub"}
{"ts":"18:48:45","event":"verify","feature":"sub","result":"fail","status":"blocked","step":"테스트 약화"}
```

루프가 끝날 때 커밋된 원장의 diff 는 보관 위치만 더해져 있었다.

```diff
       "status": "pending",
       "attempts": 0,
-      "repeats": 0
+      "repeats": 0,
+      "parked": { "kind": "branch", "ref": "harness/sub", "reason": "blocked" }
```

`harness/sub` 브랜치의 원장도 `pending · attempts 0 · lastFailure null` 이었다. 막힘 상태 · 시도 수 · 실패 사유가 모두 처음 상태로 돌아가 있었다.

**조사 과정.**
1. trace 로는 18:48:45 에 status 가 blocked 가 됐다. 원장은 그 뒤에 덮인 것이다. 그 사이에 원장을 쓰는 것은 보관(park)뿐이다.
2. `restore_clean_tree_keeping_ledger` 를 읽었다.
   ```bash
   backup="$(mktemp)"            # T3 — 샌드박스 안에서 실패, backup=""
   cp "$ledger" "$backup"        # 빈 경로라 실패 (확인하지 않음)
   git reset -q --hard HEAD      # 원장이 HEAD 의 옛 판(시도 0, 사유 없음)으로
   git clean -fdq
   cp "$backup" "$ledger"        # 빈 경로라 실패 — 되살리지 못함
   ```
   백업이 실패했는데 확인하지 않고 되돌렸다. 그 뒤 보관 함수가 보관 위치(`parked`)만 새로 적어 `reason: blocked` 만 남았다.
3. 재발 방지 시험을 먼저 썼다(`TMPDIR=/없는-폴더` 로 park). 고친 첫 판에서 이 시험이 실패했다.
   ```
   ✗ 기대 '{"status":"pending","implementedUnder":true}', 실제 '{"status":"pending","implementedUnder":false}' (원장도 그대로)
   ```
   되돌리기는 막았는데 진행 중 표시(`implementedUnder`)가 사라졌다. 두 번째 결함이다.
   보관 함수 `set_aside_changes`(`lib/record.sh`)가 보관을 시도하기 **전에** 진행 중 표시 · 범위를 지웠다. 보관이 실패해도 그 표시는 이미 사라져, 트리에 남은 변경의 주인을 알 수 없게 된다.

**원인.** 두 결함이 겹쳤다.
- 되돌릴 수 없는 동작(`git reset --hard`) 앞의 준비 단계(원장 백업)가 성공했는지 확인하지 않았다.
- 상태 표시(진행 중 · 범위)를 작업(보관)이 끝나기 전에 지웠다.

샌드박스와 상관없이 위험하다. 임시 폴더가 가득 차거나 권한이 없을 때도 같은 일이 생긴다. 그동안 임시 파일이 실패할 일이 없어 드러나지 않았다.

**해결.**
- 백업이 안 되면 되돌리지 않고 멈춘다(종료 코드 3, "변경은 그대로 있다").
  ```bash
  # 후 (lib/park.sh)
  backup="$(temp_file)" && cp "$ledger" "$backup" \
    || die "$EXIT_CONFIG" "원장을 임시 파일로 옮기지 못해 작업 트리를 되돌리지 않았다(TMPDIR=${TMPDIR:-}) — 변경은 그대로 있다"
  git reset -q --hard HEAD
  ```
- 보관 함수는 보관이 끝난 **뒤에** 진행 중 표시 · 범위를 지운다. 보관(`park_changes` · `park_as_patch`)이 실패하면 멈춘다.
  ```bash
  # 전 (lib/record.sh set_aside_changes)
  set_feature_fields "$id" '{"implementedUnder": null, "scope": null}'
  ref="$(park_changes "$id" …)"
  # 후
  ref="$(park_changes "$id" …)" || die "$EXIT_CONFIG" "$id 의 변경을 보관하지 못했다 — 트리 · 원장을 그대로 두었다"
  set_feature_fields "$id" '{"implementedUnder": null, "scope": null}'
  ```
- 패치 보관(`park_as_patch`)은 패치를 못 만들면 되돌리지 않고 1을 돌려준다.
- 임시 인덱스(`with_temp_index`, `lib/changes.sh`)도 못 만들면 멈춘다. `GIT_INDEX_FILE` 이 빈 문자열이면 git 이 진짜 인덱스를 써서 사람의 스테이징을 건드리기 때문이다.

**버린 방법.**

| 방법 | 버린 이유 |
|---|---|
| 원장을 임시 파일 대신 `.harness/` 안에 백업 | `git clean -fdq` 같은 정리 단계가 바뀔 때마다 그 백업이 지워지지 않는지 따로 챙겨야 한다. 실패를 확인해 되돌리기 전에 멈추는 쪽이 경로가 짧다 |
| `git stash` 로 원장만 빼 두기 | stash 는 사람도 쓰는 공용 스택이다. 루프가 끊기면 하네스의 stash 가 사람의 것과 섞여 남는다 |
| 덮인 원장을 trace 로 다시 계산하기 | trace 는 기록이지 원본이 아니다. 원장이 진실이어야 하는 구조(시도 한도 · 반복 감지)가 깨진다 |

**확인.**
- `test_park_does_not_reset_without_ledger_backup`: `TMPDIR` 이 없는 폴더면 park 가 종료 코드 3 으로 멈추고, 트리의 변경 · 원장의 진행 중 표시가 그대로 남는다.
- park · 판단 요청 · 막힘 관련 기존 시험이 그대로 통과했다.

**배운 점.**
- `reset --hard` · `clean` 처럼 되돌릴 수 없는 동작 앞의 준비 단계는 반드시 성공을 확인한다.
- 상태 표시는 작업이 끝난 뒤에 지운다. 실패하면 표시가 남아 있어야 사람(이나 다음 실행)이 이어받는다.
- 재발 방지 시험을 먼저 쓰면 고친 것 옆의 결함(이번의 순서 문제)이 같이 드러난다.

### 끝까지 돌린 결과

T1 · T3 · T4 를 고친 뒤 같은 작은 프로젝트(generic, 커밋 운용, 기능 하나, 세션 모델 haiku)를 샌드박스 루프로 다시 돌렸다.

```
{"ts":"18:54:38","event":"implement","feature":"sub"}
{"ts":"18:54:47","event":"verify","feature":"sub","result":"pass"}
{"ts":"18:55:04","event":"review","feature":"sub","result":"approve"}
{"ts":"18:55:08","event":"record","feature":"sub","result":"passing"}
{"ts":"18:55:30","event":"loop-end","result":"all-done"}
19650c0 feat(sub): src/math.js 에 빼기 함수 sub 를 export 한다
```

사용량 읽기(세션 33 → 34%) → 구현 → 게이트 통과 → 독립 검증 승인 → 샌드박스 안에서 git 커밋 → 보고서까지 한 바퀴에 끝났다(`all-done`, 약 1분 20초).
같은 설정에서 바깥 주소(example.com) · 홈 폴더 쓰기는 막히고, 서브에이전트의 셸 명령도 같은 샌드박스에 갇히는 것을 따로 확인했다(T1 조사 과정 4).

아직 보지 않은 것:
- Linux · WSL2(bubblewrap).
- 프리셋의 빌드 도구 목록(Gradle · npm · uv 가 실제로 쓰는 저장소 · 캐시 경로). 빌드가 막히면 사전 점검이 보여 주는 허용 목록에 더한다. → 현장이 이 구멍에 그대로 빠졌다(T8).

---

## 기능별 설계 파일 (설계 묶음, 2026-12)

### T5. 설계가 한 파일에 몰려 구현자가 매번 문서 전체를 읽고, 기능의 상세 설계는 표 칸에 밀려 있었다

**배경.**
규모 있는 일은 설계부터 한다(스킬 1A). 원래 양식(`design/templates/design.md`)은 설계 하나를 파일 하나로 썼다.
그 안에 요구 원천 · 완성 정의 · 설계 결정 · 구성 요소 · 검증 계획 · 기능 분해 · 요구 추적이 모두 표로 들어 있었다.
`design import` 는 기능 분해의 기능마다 원장에 그 파일을 가리키는 `designDoc` 을 적는다. 구현 지시문은 "이 기능에 해당하는 구성 요소·설계 결정·요구 원천 절만 찾아 읽고 그대로 따른다" 였다.

**현상.**
- 사용자가 지적했다. "하나의 .md 에 몰아 넣는 느낌인데 이러면 관리하기 힘들지 않아? 기능당 하나의 .md 로 해야지", "에이전트가 만들 것을 찾을 때 그 .md 만 읽도록". 기능마다 나눈 첫 양식을 보고는 "설계 .md 가 너무 간단하게 적혀 있어".
- 현장 저장소 한 곳의 설계 문서를 쟀다.

  | 잰 것 | 값 |
  |---|---|
  | 설계 문서 | 9개, 합계 1.17MB(약 80만 자) |
  | 문서 하나 | 62~189KB, 기능 4~23개 |
  | 이 문서들을 가리키는 원장의 기능 | 143개 |
  | 구성 요소 표 | 170행, 가장 긴 칸 603자 |

  구성 요소 표 한 칸에 마이그레이션 · 도메인 클래스 · 포트 · 어댑터 · 테스트 지원이 한 문단으로 들어 있었다.
- 사용자의 상세 설계서(사람이 쓴 것)는 V-모델로 짜여 있었다. 요구 ↔ 인수 기준, 연산 명세(규칙 표와 케이스 표) ↔ 단위 테스트, 테이블 정의서(컬럼 · 타입 · 제약), 클래스 · 포트 시그니처와 불변식, 주요 시퀀스, 오류 코드 표, 구현 순서가 있었다. 하네스 양식에는 이 가운데 어느 것도 둘 자리가 없었다.

**조사 과정.**
1. 왜 표 칸이 길어졌나.
   원래 양식은 기능마다의 자리가 없다. 모든 절이 설계 전체를 덮는 표다. 그래서 한 기능의 상세(필드 · 클래스 · 규칙)를 적을 곳이 구성 요소 표의 "역할" 칸밖에 없었다.
2. 구현자는 무엇을 읽나.
   지시문이 "해당하는 절만 찾아 읽고" 였다. 하지만 표 행에는 기능 id 칸이 없다. 어느 행이 그 기능 것인지 찾으려면 문서를 통째로 읽어야 한다. 한 바퀴마다 62~189KB 를 다시 읽는다. 다른 기능의 행을 따를 위험도 있다.
3. "간단하다" 는 지적은 무엇이 빠졌다는 것인가.
   사용자의 상세 설계서와 절을 하나씩 맞대어 봤다. 빠진 것은 이렇다.
   - 인터페이스(API 필드 · 타입 · 오류 코드, 시그니처와 불변식)
   - 데이터(컬럼 · 제약 · 인덱스)
   - 연산마다 규칙과 케이스(정상 · 경계 · 오류)
   - 처리 흐름
   - 오류 처리 표
   - 구현 순서
   - 요구마다 인수 기준과 그 확인

   첫 기능 파일 양식(목표 · 맡은 요구 · 현재 코드 · 구성 요소 · 설계 결정 · 화면 · 검증 계획 · 하지 않는 것)도 이것을 담지 못했다.

**원인.**
- 양식의 단위가 기능이 아니라 설계 전체였다. 기능의 상세가 들어갈 자리가 없어 표 칸에 몰렸다.
- 계약 · 연산 명세 · 케이스를 둘 절이 없었다. 검사(`design check`)는 표가 있는지만 봤으니, 얕은 설계도 통과했다.
- 구현 지시문이 "찾아 읽기" 를 에이전트에게 맡겼다. 문서 전체를 읽는 비용과 남의 절을 따를 위험이 매번 생겼다.

**해결.** 설계를 묶음 폴더로 쓴다(`design new 이름` → `docs/design/이름/`).
- `README.md`(`design/templates/design-group.md`): 묶음의 기능 모두가 함께 쓰는 것만 둔다. 요구 원천 · 완성 정의 · UX·레퍼런스 · 범위 밖 · 현재 상태 · 공통 설계 결정 · 기능 분해 · 사람 작업 · 기본 동작 점검 · 요구 추적(요구 ID · 출처 · 기능).
- `<기능 id>.md`(`design/templates/feature.md`, `design new 이름 --features` 가 기능 분해로 만든다): 그 기능의 상세 설계를 V-모델로 쓴다.
  절은 목표 · 요구와 인수 기준 · 현재 코드 · 구성 요소(파일 경로 포함) · 인터페이스 · 데이터 · 연산 명세 · 처리 흐름 · 오류 처리 · 화면·상태 · 설계 결정 · 검증 계획(수준 · 요구 ID) · 구현 순서 · 하지 않는 것이다.
  scaffold 는 요구 추적에서 그 기능에 이은 요구 ID 를 미리 넣는다.
- 구현 지시문: "상세 설계: <기능 파일> — 이 기능만의 설계 파일이다. 이 파일만 읽고 그대로 따른다(다른 설계 문서는 열지 않는다)". 검증 문맥도 그 파일의 계약 · 규칙 · 케이스 · 결정과 어긋나면 반려하고, 인수 기준마다 확인됐는지 본다.
- 검사(`design check 묶음`)가 기능 파일마다 보는 것:

  | 검사 | 왜 |
  |---|---|
  | 기능 분해의 기능마다 파일이 있고, 기능 분해에 없는 파일이 없다 | 지운 기능의 설계가 남아 구현자가 따르지 않게 |
  | 14개 절이 있고, 해당 없을 수 있는 절(인터페이스 · 데이터 · 흐름 · 오류 · 화면)은 비어 있지 않으며 "없음" 이면 이유가 있다 | 이유 없는 "없음" 은 검토자가 판단할 근거가 없다 |
  | 연산마다 `### 이름` 과 케이스 표(케이스 · 입력 · 기대), 케이스 3개 이상(기대가 빈 케이스 없음) | "자세히" 는 검사할 수 없다. 정상 · 경계 · 오류 3개는 사용자의 상세 설계서가 쓰던 최소 기준이다 |
  | "요구와 인수 기준" 의 요구 = README 요구 추적에서 이 기능에 이은 요구, 내용 · 인수 기준이 비어 있지 않다 | 구현자는 README 를 읽지 않는다. 요구가 빠지거나 남의 요구가 섞이면 모른다 |
  | 요구마다 검증 계획의 요구 ID 칸에 인수 확인이 있다 | V-모델의 짝(요구 ↔ 인수 확인) |
  | 구성 요소마다 검증 계획이 있다 | 원래 검사(C4) 그대로 |
  | 공통 결정을 다시 적었으면 README 와 선택 · 상태가 같다 | 복사본이 어긋나면 구현자는 옛 결정을 따른다 |
  | 안내 주석이 남았으면 경고 | 구현자가 파일을 통째로 읽는다(양식의 안내 주석만 약 7KB) |

- `design import 묶음`: 기능마다 `designDoc` 이 그 기능 파일이다. 사람 결정은 README 의 것 + 그 기능 파일의 것이다(같은 ID 는 하나).
- `design review-context 묶음`(독립 설계 검토)은 README 와 기능 파일을 모두 준다. 검토 프로토콜에 "기능 파일 하나로 만들 수 있는가" 를 더했다.
- 예전 한 파일 문서는 그대로 검사 · import 한다. 요구 추적의 열을 자리 대신 이름으로 찾게 바꿔서 두 형식을 같은 코드가 읽는다.

**버린 방법.**

| 방법 | 버린 이유 |
|---|---|
| 한 파일을 두고 하네스가 기능 부분만 잘라 지시문에 넣기 | 표 행에 기능 id 칸이 없어 어느 행이 어느 기능 것인지 기계가 가를 수 없다. 칸을 더해도 글로 된 절(현재 상태 · 완성 정의)은 자를 수 없다 |
| 한 파일 안에 `## 기능: id` 절을 두기 | 파일 하나가 여전히 수백 KB 다. 여러 기능을 동시에 설계 · 수정하면 같은 파일에서 충돌한다. 기능을 지울 때 절이 남는다. 파일 단위면 diff · 리뷰 · 삭제가 기능 단위로 된다 |
| 공통 결정을 기능 파일에 쓰지 않고, 지시문에 README 를 붙이기 | "이 파일만 읽는다" 가 깨진다. README 가 커지면 같은 비용 문제로 돌아간다. 복사하고 검사로 대조하는 쪽을 택했다(어긋나면 막는다) |
| 케이스 수 · 절 내용을 검사하지 않고 양식 안내로만 두기 | 지금 현장 문서가 그 결과다. 안내만으로는 표 칸에 몰아넣기를 막지 못했다 |

**비용(잰 것과 추정).**
- 한 기능을 만들 때 읽는 설계가 문서 전체(62~189KB)에서 그 기능 파일 하나로 준다.
- 현장 문서를 기능 수로 나누면 기능당 6~15KB 다(README 몫 포함, 추정). 기능 파일은 연산 명세 · 케이스가 더해지니 이보다 커질 수 있다. 그래도 남의 기능 몫은 읽지 않는다.
- 양식 파일은 7.8KB 고, 그 가운데 7.0KB 가 안내 주석이다. 채운 뒤 주석을 지우게 하고, 남으면 경고한다.

**확인.**
- `test_design_group_passes_and_imports_feature_files`: 통과하는 묶음, 기능마다 `designDoc`, README + 기능 파일 사람 결정 병합, 구현 · 검증 지시문의 "이 파일만", 설계 검토 문맥에 기능 파일.
- `test_design_group_requires_detailed_feature_files`: 파일 없음 · 남은 파일 · 케이스 2개 · 이유 없는 "없음" · README 와 다른 공통 결정 · 인수 확인 없는 요구 · 요구 추적과 어긋난 요구 · 소제목 없는 연산 표를 각각 잡는다.
- `test_design_new_features_scaffolds_missing_files`: 없는 파일만 만들고, 요구 ID · 설명 · Figma 를 미리 넣고, 채우기 전에는 검사가 막는다.
- `test_design_check_all_reads_groups_and_old_docs`: 묶음과 예전 문서를 함께 검사하고, 묶음 표시가 없는 README 는 묶음으로 읽지 않는다.
- 골든(`tests/golden/no-workspaces`)은 `design new` · 양식 · `design check` 출력만 바뀌었다.

**배운 점.**
- 문서의 단위는 읽는 사람의 단위와 같아야 한다. 구현자는 기능 하나를 만들기 때문에 설계도 기능 하나로 끊는다.
- "자세히 써라" 는 검사할 수 있는 모양(절 · 표 · 최소 개수 · 짝)으로 바꿔야 지켜진다.

### T6. 양식이 미리 채운 글이 빈 절 검사를 통과시킨다

**배경.** `design new 이름 --features` 는 기능 파일을 만들면서 기능 분해의 설명 · Figma 링크를 미리 넣는다. 설계하는 사람이 처음부터 다시 적지 않게 하려는 것이다.

**현상.** 양식을 쓰던 중 검토에서 알아챘다(검사를 돌리기 전).
기능 파일 양식의 첫 판은 설명을 "목표" 절에, Figma 링크를 "화면·상태" 절에 넣었다.
그러면 만든 직후의 파일이 "절이 비어 있다: ## 목표" · "## 화면·상태" 검사를 그대로 통과한다. 설계하는 사람이 아무것도 쓰지 않아도 된다.

**원인.** 검사는 주석이 아닌 글이 있으면 절을 채운 것으로 본다. 도구가 넣은 글과 사람이 쓴 글을 가를 수 없다.

**해결.** 미리 넣는 값(설명 · `화면(Figma): …`)은 파일 머리글, 곧 어느 절에도 속하지 않는 곳에 둔다. 절은 안내 주석만 있는 빈 상태로 시작한다. 그래서 채우기 전에는 검사가 막는다.

**버린 방법.**

| 방법 | 버린 이유 |
|---|---|
| 미리 넣은 글에 표시를 달고 검사가 그 표시를 빼고 세기 | 표시 규칙이 하나 더 생긴다. 사람이 표시를 지우면 검사가 속는다. 애초에 검사 대상 절에 넣지 않는 쪽이 단순하다 |
| 미리 넣지 않기 | 설명 · Figma 링크를 기능 파일에서 다시 찾아 적게 된다. 구현자는 이 파일만 읽으니 링크가 빠질 위험이 커진다 |

**확인.** `test_design_new_features_scaffolds_missing_files` 가 만든 직후의 파일이 "절이 비어 있다: ## 목표" · "## 화면·상태" 로 막히는지 본다.

**배운 점.** 검사가 "비어 있지 않음" 을 보는 자리에 도구가 미리 글을 넣으면 검사가 무력해진다. 미리 넣는 값은 검사 밖에 둔다.

---

## 검증 중 부작용 되돌리기 (현장 보고 V2, 2026-12)

### T7. 검증 부작용 되돌리기가 다른 기능이 기록한 파일까지 치웠다

**배경.**
현장 보고 V2 는 이랬다. 검증자가 화면을 보려고 띄운 `next dev` 가 `tsconfig.json` 의 include 에 줄을 더했고, 그것이 트리에 남아 다른 통과 기능이 drift · 회귀로 다시 열렸다.
그래서 판정을 제출할 때(`feature review`) 검증 중에 생긴 범위 밖 변경을 하네스가 되돌리게 했다. 첫 판의 기준은 "게이트를 통과한 때의 트리(`verifiedTree`, 원장에 남김)" 였다. 그 뒤 바뀐 범위 밖 파일을 그때로 되돌리고, 바뀐 내용은 `.harness/runs/removed/` 로 옮겼다.

**현상.** 단위 시험 315개와 시뮬레이션은 모두 통과했다. 그런데 원장 퍼즈(`tests/fuzz-ledger.mjs`, 무작위 명령 순서 80개)에서 하나가 실패했다.

```
✗ 원장 퍼즈: 80개 중 1개 위반 {"P2":1}
  시드 18 ledger: P2 보관 없이 src/a.txt 이 바뀌었다 ("a 6\n" → null): feature review d --approve --json
원장: a:passing b:awaiting-approval c:passing d:reviewed[src/d.ok]*
  feature verify d --json → 0
  ── 끝까지 진행 (루프 + claim 복구) ──
  feature start a → 0 … feature record a --json → 0
  feature start b → 0 … feature record b --json → 0
  feature start c → 0 … feature record c --json → 0
  …
  feature review d --approve --json → 0
```

P2 는 "하네스는 보관(park) · 승인(approve) 때만 작업 파일을 바꾼다" 는 성질이다. d 의 판정 제출이 a 가 기록한 `src/a.txt` 를 치웠다.

**조사 과정.**
1. 퍼즈가 찍은 순서를 읽었다. d 는 게이트를 통과한 뒤(verified) 판정을 바로 받지 않았다. 그 사이 a · b · c 가 구현 · 게이트 · 검증 · 기록까지 끝냈다.
2. d 의 판정 때 비교 기준은 d 의 게이트 때 트리였다. a 가 기록한 `src/a.txt` 는 그 트리에 없으니 "검증 중에 새로 생긴 범위 밖 파일" 로 보였다. 그때는 진행 중인 다른 기능이 없어서(a · b · c 모두 기록됨) "다른 기능이 진행 중이면 하지 않는다" 는 막이도 지나갔다.
3. 루프에서는 게이트 바로 뒤에 검증이 오니 이 순서가 생기지 않는다. 하지만 원장은 verified 기능을 두고 다른 기능을 진행하는 것을 막지 않는다(사람 · 스킬이 CLI 로 하나씩 할 때). 단위 시험은 루프의 순서만 흉내 내서 이 경우를 만들지 않았다.

**원인.** "게이트와 판정 사이에는 검증자만 움직인다" 는 가정이 틀렸다. 비교 기준이 게이트 때라서, 검증자가 일한 시간이 아닌 기간의 정상적인 변경(다른 기능의 기록)까지 부작용으로 셌다.

**해결.** 비교 기준을 "검증자가 일을 시작한 때" 로 좁혔다.
- 검증자는 일을 시작할 때 `harness prompt review <id>` 로 지시문을 받아 간다(루프 · 스킬 모두). 그때의 트리를 `.harness/runs/review-start/<id>` 에 남긴다. 원장은 쓰지 않는다 — prompt 는 읽기 명령이다.
- 판정을 제출할 때 그 파일이 있을 때만 비교하고, 쓰고 나면 지운다. 그 사이가 검증자가 돈 시간이다.
- 추가 막이: 기준(기준선 · HEAD)과 같은 내용은 받아들인 변경이라 건드리지 않는다.
- 게이트 때 원장에 남기던 `verifiedTree` 는 뺐다(원장에 쓸데없는 칸을 늘리지 않는다).

```bash
# 전 (게이트 때와 비교)
tree="$(feature_field "$id" verifiedTree)"
# 후 (검증자가 일을 시작한 때와 비교, 기준과 같은 내용은 건너뜀)
start="$(review_start_file "$id")"; [[ -f "$start" ]] || return 0
tree="$(cat "$start")"; rm -f "$start"
…
[[ -n "$base" && "$current_blob" == "$base_blob" ]] && continue   # 기준과 같다 — 받아들인 변경
```

**버린 방법.**

| 방법 | 버린 이유 |
|---|---|
| 게이트 때와 비교하되, 그 사이 기록된 기능의 파일만 빼기 | 기록 말고도 사람 · 다른 세션의 정상 변경이 그 사이에 들어올 수 있다. 빼야 할 경우를 하나씩 쌓는 방식이라 빠진 경우가 또 나온다 |
| 되돌리지 않고 경고만 남기기 | 현장 문제(남은 tsconfig 변경이 다른 기능을 다시 연다)가 그대로다. 경고를 읽고 치울 사람이 루프에 없다 |
| 검증자 셸을 샌드박스로 막아 쓰지 못하게 하기 | 검증자는 화면을 보려면 서버를 띄워야 하고, 서버는 캐시 · 빌드 폴더를 쓴다. 샌드박스 루프는 선택 기능이라 기본 운용에서는 막이가 없다 |

**대가.** 검증자가 일하는 몇 분 사이에 사람이 같은 트리의 범위 밖 파일을 고치면, 그 수정도 옮겨진다. 잃지는 않는다(`.harness/runs/removed/review-<id>-<시각>/`). 보고서 "하네스 이상 신호" 에 경로와 함께 남는다.

**확인.**
- 시드 18 을 그대로 다시 돌려 통과했다(`node tests/fuzz-ledger.mjs --from 18 --seeds 1 --jobs 1 --mode ledger --steps 20`). 전체 퍼즈 80개도 위반 없음.
- 같은 순서를 단위 시험으로 고정했다(`test_review_keeps_files_recorded_by_others_after_its_gate`). 부작용을 되돌리는 시험은 검증자가 지시문을 받아 간 뒤의 변경으로 바꿨다.

**배운 점.**
- "이 두 시점 사이에는 X 만 움직인다" 는 가정은 그 사이를 이름 붙은 사건(여기서는 지시문을 받아 간 때)으로 묶어야 참이 된다. 상태(verified)만으로는 기간을 정할 수 없다.
- 단위 시험은 내가 떠올린 순서만 돈다. 무작위 순서 퍼즈를 푸시 전에 꼭 돌리는 이유다.

---

## 샌드박스 안의 빌드 · 테스트 도구 (현장 보고 W1, 2026-12-03)

### T8. 샌드박스 안에서 Java · Gradle · Docker · 로컬 서버가 돌지 않았다

**배경.**
샌드박스 루프(T1~T4)는 끝까지 돌려 본 것이 Gradle 없는 작은 프로젝트(generic, `src/math.js`)뿐이었다. 그때 "프리셋의 빌드 도구 목록은 아직 보지 않음" 으로 남겼다.
현장(서버 Spring · 웹 Next.js · 안드로이드)에서 루프가 쓰는 설정 그대로 시험하니 게이트가 모두 실패해 샌드박스를 꺼 두었다.
- 서버 테스트: `Unable to locate a Java Runtime`
- 웹 e2e: 개발 서버(3100번)가 뜨지 못함(`webServer was not able to start`)
- Docker 소켓: 하네스 기본 읽기 금지(`~/.docker`) 안에 있음

**현상(재현).** 같은 기계에서 `claude -p --settings '<하네스와 같은 샌드박스 설정>'` 으로 명령 넷을 한 번씩 시켰다.

```
1. java -version
   The operation couldn't be completed. Unable to locate a Java Runtime.
2. curl --unix-socket /var/run/docker.sock http://localhost/_ping
   (빈 응답)
3. python3 -m http.server 3199 & curl http://localhost:3199/
   000          ← 연결 실패
4. cat ~/.docker/config.json → EXIT=1 (막힘 — 이건 의도대로)
```

**조사 과정.**
1. 가설: JDK 가 없다. 아니다 — 샌드박스 밖에서는 `java -version` 이 Temurin 21 을 내고, `/usr/libexec/java_home` 이 `/Library/Java/JavaVirtualMachines/temurin-21.jdk/Contents/Home` 을 준다. `JAVA_HOME` 은 비어 있었다. macOS 의 `/usr/bin/java` 는 JDK 를 찾아 넘기는 껍데기인데, 샌드박스 안에서는 그 찾기가 실패한다(왜 실패하는지 — 어느 시스템 호출이 막히는지 — 는 확인하지 못했다).
2. 실험: 설정의 `env` 로 `JAVA_HOME` 을 주고, `network.allowUnixSockets`(Docker 소켓 두 경로) · `network.allowLocalBinding: true` 를 더하고, 읽기 금지를 `~/.docker/config.json` 으로 좁혀 같은 명령 넷을 다시 시켰다.
   ```
   1. java -version → openjdk version "21.0.8"
   2. _ping → OK
   3. → 200
   4. config.json → 여전히 막힘
   ```
3. 현장 보고에 없던 것을 더 찾았다. Gradle wrapper 만 복사한 빈 프로젝트에서 `./gradlew help` 를 `JAVA_HOME` 은 주고 로컬 포트는 열지 않은 채 시켰다.
   ```
   FAILURE: Build failed with an exception.
   Gradle could not start your build.
   > Could not create service of type FileLockContentionHandler using BasicGlobalScopeServices.createFileLockContentionHandler().
      > java.net.SocketException: Operation not permitted
   ```
   `allowLocalBinding: true` 를 더하자 `BUILD SUCCESSFUL in 719ms`. Gradle 은 시작할 때 파일 잠금 경합을 알리려고 로컬 소켓을 연다 — 그래서 JDK 를 찾아도 로컬 포트를 막으면 빌드가 서지 않는다.

**원인.**
- 하네스가 넘기는 샌드박스 설정이 허용 주소 · 쓰기 폴더 · 읽기 금지 셋뿐이었다. 빌드 · 테스트 도구가 쓰는 것(로컬 소켓 · 로컬 포트 · 유닉스 소켓 · `JAVA_HOME`)을 프로젝트가 넘길 길이 없었다.
- 기본 읽기 금지 `~/.docker` 가 폴더째라 Docker Desktop 소켓(`~/.docker/run/docker.sock`, `/var/run/docker.sock` 이 가리키는 곳)까지 막았다.
- 샌드박스를 만들 때 끝까지 돌린 프로젝트에 빌드 도구가 없어 드러나지 않았다.

**해결.** `loop.headless.sandbox` 에 넷을 더해 그대로 Claude Code 설정으로 넘긴다(`lib/sandbox.sh`). 워크스페이스가 있으면 합친다.

| 설정 | 넘기는 곳 | 기본 |
|---|---|---|
| `allowLocalBinding` | `sandbox.network.allowLocalBinding`(macOS) | spring · android · nextjs 프리셋이 켠다 |
| `allowUnixSockets` · `allowAllUnixSockets` | `sandbox.network.*`(macOS 는 경로, Linux 는 전부만 된다) | 없음 — 프로젝트가 적는다 |
| `excludedCommands` | `sandbox.excludedCommands`(그 명령은 샌드박스 밖) | 없음 — 사전 점검이 목록을 보여 준다 |
| `envFromCommands` | `loop run` 이 시작할 때 샌드박스 밖에서 명령을 돌려 그 출력을 설정의 `env` 로(이미 값이 있으면 그대로, 빈 출력은 넘기지 않음) | spring · android: `JAVA_HOME` ← `/usr/libexec/java_home` |

읽기 금지는 `~/.docker` 대신 `~/.docker/config.json` 이다. 하네스가 만든 설정 그대로 샌드박스 안에서 Gradle 빌드(`./gradlew build`)가 `BUILD SUCCESSFUL` 로 끝나는 것을 확인했다.

**버린 방법.**

| 방법 | 버린 이유 |
|---|---|
| spring 프리셋이 Docker 소켓도 연다 | Docker 데몬은 샌드박스 밖에서 돈다. 소켓에 붙을 수 있으면 컨테이너를 띄워 막은 폴더(홈 전체 등)를 마운트할 수 있다 — 격리가 사실상 풀린다. 그 대가는 쓰는 프로젝트가 알고 고른다 |
| `JAVA_HOME` 을 프리셋에 경로로 적는다 | JDK 경로는 기계마다 다르다. 시작할 때 그 기계의 `java_home` 으로 계산한다(Linux 처럼 명령이 없으면 건너뛴다) |
| 빌드 명령(`./gradlew *`)을 통째로 `excludedCommands` 로 | 빌드 · 테스트가 샌드박스 밖에서 돌면 샌드박스를 켜는 뜻이 없다. 필요한 구멍만 연다 |
| 샌드박스 밖으로 다시 실행하는 길(`allowUnsandboxedCommands`)을 연다 | 막힐 때마다 모델이 스스로 밖으로 나간다 — 사람이 없는 루프에서 고른 적 없는 탈출이다(T1~T4 때 고정한 것 그대로) |

**대가.** `allowLocalBinding` 을 켜면 샌드박스 안의 명령이 localhost 의 다른 서비스(로컬 DB 등)에도 붙는다. Gradle 이 이것 없이는 서지 않아 Java 프리셋은 켠다.

**확인.**
- `test_sandbox_passes_toolchain_allowances`: 네 설정이 claude 에 넘어가는지, 이미 값이 있는 환경 변수는 넘기지 않는지, 사전 점검이 더 연 것 · 샌드박스 밖 명령 · Linux 에서 효과 없는 설정을 알리는지 본다.
- 위 재현 실험의 고친 판, 그리고 하네스가 만든 설정 그대로의 Gradle 빌드 통과.
- 아직 보지 않은 것: Linux · WSL2, Testcontainers 를 쓰는 실제 서버 테스트 끝까지, Playwright 의 브라우저 실행.

**배운 점.** "끝까지 돌렸다" 는 그 프로젝트의 도구에 대해서만 참이다. 격리를 넣었으면 프리셋마다 그 스택의 빌드 · 테스트를 한 번은 그 격리 안에서 돌려 본다.

---

## 게이트 실패의 원인을 남기기 (현장 보고 X2, 2026-12-03)

### T9. 게이트 실패 기록에 실패한 테스트 이름이 없었다

**배경.**
루프가 도는 동안 사람이 승인 대기 기능을 `feature approve` 했다. 승인은 보관한 변경을 트리에 다시 적용하고 게이트를 한 번 더 돈다(보고 H9). 첫 승인은 서버 전체 테스트 단계에서 실패했고, 2분 뒤 다시 하자 통과했다. 현장은 "루프의 빌드와 겹친 것 같다, 원인은 확인하지 못했다" 고 보고했다.
게이트는 단계마다 명령을 돌리고 출력의 끝 `loop.failureTailLines`(40)줄을 실패 요약으로 남긴다(`run_step`). 요약은 사람이 보는 출력 · 다시 구현할 지시문(`lastFailureDetail`)에 들어가고, trace 에는 앞 300자가 들어간다.

**현상.** trace 에 남은 승인 실패(기능 이름은 가렸다):
```
{"event":"approve","result":"gate-failed","step":"테스트(server)","detail":"2026-12-03T07:20:19.071+09:00  INFO rid= 47312 --- [...] [ionShutdownHook] j.LocalContainerEntityManagerFactoryBean : Closing JPA EntityManagerFactory for persistence unit 'default'\n... com.zaxxer.hikari.HikariDataSource     "}
```
사람이 본 것은 `approve ... | tail -3` 의 `BUILD FAILED in 1m 52s` 였다.

**조사 과정.**
1. 가설: 루프의 검증자가 같은 서버 폴더에서 Gradle 을 동시에 돌렸다. 검증자 기록에서 시각을 맞췄다.
   ```
   22:16:06  검증자: cd server && ./gradlew test --console=plain -q   (백그라운드, 잠금 없이)
   22:17:22  검증자의 Gradle 끝남 (exit 0)
   22:18:03  사람: feature approve 시작
   22:20:19  approve gate-failed 테스트(server)
   ```
   겹치지 않았다. 가설은 기록과 맞지 않는다. 승인 게이트가 도는 동안 검증자는 웹 e2e(Playwright, 목업 API)를 돌리고 있었다 — 기계 부하가 원인일 수는 있지만 확인하지 못했다.
2. 그럼 무엇이 깨졌나. trace 의 detail 은 종료 로그, 테스트 결과 XML 은 두 번째(통과한) 실행이 덮었다. 현장 trace 전체에서 서버 테스트 게이트 실패를 셌다.
   ```
   3 테스트(server)   — detail 이 모두 "[ionShutdownHook] ... Closing JPA EntityManagerFactory"
   ```
   승인만이 아니다. 기능 검증 실패도 같은 모양이라 다시 구현하는 구현자도 무엇이 깨졌는지 받지 못했다.
3. 가설: Gradle 이 실패한 테스트 이름을 출력하지 않는다. spring 프리셋의 테스트 명령은 `./gradlew test --console=plain -q` 다. 일부러 하나 실패하는 JUnit 테스트로 쟀다.
   ```
   $ ./gradlew test --console=plain -q        (exit 1)

   2 tests completed, 1 failed

   FAILURE: Build failed with an exception.
   * What went wrong:
   Execution failed for task ':test'.
   > There were failing tests. See the report at: file:///.../build/reports/tests/test/index.html
   ...
   BUILD FAILED in 1s

   $ ./gradlew test --console=plain           (exit 1)
   ...
   > Task :test FAILED

   ProbeTest > breaksOnPurpose() FAILED
       org.opentest4j.AssertionFailedError at ProbeTest.java:6

   2 tests completed, 1 failed
   ...
   ```
   조용히 모드에서는 실패한 테스트 이름이 출력 어디에도 없다.

**원인.**
- spring · android 프리셋의 전체 테스트 명령이 `-q` 라 Gradle 이 실패한 테스트 이름을 내지 않는다. 이름은 `build/test-results` XML 에만 있고 다음 실행이 덮는다.
- 게이트가 출력의 끝 40줄만 남기고 나머지를 지운다(`run_step` 이 임시 파일을 바로 지움). Spring 테스트는 끝에 컨텍스트 종료 로그가 쌓여 끝 40줄이 종료 로그로 찬다. trace 는 그 앞 300자다.
- 그동안 드러나지 않은 이유: 시험 프로젝트의 테스트 명령은 짧은 셸 한 줄이라 끝 40줄에 원인이 늘 들어 있었다. 현장에서는 실패한 뒤 사람이나 구현자가 테스트를 다시 돌려 찾아 왔다 — 비용이 드러나지 않았다.

**해결.**
1. 전체 출력을 남긴다(`lib/cli.sh`).
   ```bash
   # 전
   bash -c "$command" > "$log" 2>&1 || code=$?
   STEP_OUTPUT="$(tail -n "$(cfg '.loop.failureTailLines')" "$log")"
   rm -f "$log"
   # 후 — 실패하면 STEP_LOG 에 둔다. keep_step_log 가 .harness/runs/gate/<이름>.log 로 옮긴다
   bash -c "$command" > "$STEP_LOG" 2>&1 || code=$?
   STEP_OUTPUT="$(tail -n "$(cfg '.loop.failureTailLines')" "$STEP_LOG")"
   [[ "$code" -eq 0 ]] && drop_step_log
   ```
   `fail_gate` 가 기능 이름으로 옮기고, 요약 끝 줄에 `(전체 출력: .harness/runs/gate/<id>.log)` 를 붙인다. 요약을 쓰는 곳(사람 출력 · JSON 결과 · 다시 구현할 지시문 · 승인 실패 메시지)이 모두 경로를 받는다. trace 에는 `log` 필드로. audit 의 회귀(`<id>.log`)와 전체 테스트 실패(`audit-<워크스페이스>.log`)도 같다.
   왜 끝 줄인가: 사람이 출력을 `tail` 로 줄여 보았다(현장은 `tail -3`). 왜 기능마다 마지막 하나만: 원인을 찾을 때 필요한 것은 마지막 실패이고, Spring 로그는 크다.
2. Gradle 프리셋의 전체 테스트 명령에서 `-q` 를 뺐다. 컴파일 명령의 `-q` 는 둔다 — 컴파일 오류는 조용히 모드에서도 나온다. 이유를 프리셋의 `_testCommandAbout` 에 적었다.

**버린 방법.**

| 방법 | 버린 이유 |
|---|---|
| 출력에서 실패 줄(`FAILED` · `Error`)을 골라 요약 앞에 둔다 | 스택마다 모양이 달라 범용 패턴이 없다. Spring 의 `ERROR` 로그 줄이 잡음으로 섞인다. 전체 출력이 남으면 구현자 · 사람이 직접 찾는다 |
| trace 에 앞 300자 대신 끝 300자를 남긴다 | 끝은 `* Try: ... BUILD FAILED in 1m 52s` 라 역시 원인이 없다 |
| 테스트 결과 XML(`build/test-results`)을 복사해 둔다 | 위치가 빌드 도구마다 다르다. 출력에 이름이 나오면 필요 없다 |
| 검증자 프롬프트에 빌드 잠금 줄을 넣는다 | 이번 실패의 원인이 아니었다(시각이 겹치지 않음). 기록이 가리키지 않는 수정은 하지 않는다 — 다시 나면 남은 전체 출력으로 판단한다 |
| 승인을 루프가 도는 동안 막는다 | 승인은 사람이 루프를 기다리지 않고 하는 일이다. 원인이 겹침이라는 근거도 없다 |

**확인.**
- `test_gate_keeps_full_output_of_failed_step`: 실패한 테스트 이름이 끝 40줄 밖에 있는 acceptance → 요약에는 없고, 끝 줄이 경로, 전체 출력 파일에는 있다. trace `log`, `lastFailureDetail` 의 경로, audit 회귀의 경로, 남긴 파일이 작업 트리 변경으로 보이지 않는 것까지.
- `test_approve_runs_gates_before_committing`: 승인 게이트 실패의 trace 에 `log`.
- `test_gradle_presets_print_failing_test_names`: spring · android 테스트 명령에 `-q` 가 없다.
- 위 Gradle 실측(조용히 모드 · 보통 모드).

**배운 점.** 실패를 "기록했다" 는 것과 "원인을 알 수 있게 기록했다" 는 다르다. 요약을 자를 때는 그 도구의 실패 출력이 어디에 나오는지(앞 · 끝 · 파일)를 한 번은 실제 실패로 확인한다. 그리고 요약 밖의 원문은 지우지 말고 경로로 남긴다.

### T10. 선택 기능 요약 줄이 jq 문법 오류로 비었다

**배경.** 선택 기능 요약 줄(`options_summary_line`)에 워크스페이스마다 켜진 곳을 괄호로 붙이려고 jq 함수를 하나 더했다(X1 반영 중).

**현상.**
```
jq: error: syntax error, unexpected label, expecting IDENT (Unix shell quoting issues?) at <top-level>, line 2:
    def label: .title + (if (.workspaces // false) and .enabled then "(\(.current | join(", ")))" else "" end);
jq: 1 compile error
    ✗ '더 연 것: 로컬 포트 · 소켓 /var/run/docker.sock' 가 없다:
```
샌드박스 시험까지 실패했다 — 사전 점검의 첫 줄(요약)이 비면서 그 뒤 줄의 위치를 보는 시험이 함께 깨졌다.

**조사 과정.** 오류가 함수 이름 자리를 가리켰다("expecting IDENT"). jq 매뉴얼의 `label $name | ... break $name` — `label` 은 예약어다.

**원인.** jq 함수 이름으로 예약어 `label` 을 썼다.

**해결.** 이름을 `named` 로 바꿨다. 다른 jq 함수 이름은 예약어(`label` · `def` · `reduce` · `foreach` · `try` · `catch` · `if` · `import` · `include` 등)와 겹치지 않는다.

**버린 방법.**

| 방법 | 버린 이유 |
|---|---|
| 함수를 쓰지 않고 식을 두 번 적는다 | 같은 식이 켜짐 · 꺼짐 두 자리에 복사된다 |

**확인.** 관련 시험 15개를 다시 돌려 jq 오류가 사라졌다(통과 13 · 실패 2). 남은 실패 둘은 새로 쓴 시험 쪽 문제였다 — init 이 둔 빈 `build` 를 끌 때 함께 지우는 것과, audit 장면이 회귀가 아니라 "검증 뒤 변경" 으로 잡힌 것. 시험을 고친 뒤 전체 시험을 돌렸다.

**배운 점.** jq 오류가 셸 시험 여러 개로 번져 보이면, 먼저 맨 위의 `jq: error` 줄을 본다. 요약 한 줄이 비면 그 줄 위치에 기대는 시험이 함께 깨진다.
