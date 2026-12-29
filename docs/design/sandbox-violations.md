# 기능 상세 설계: sandbox-violations

상태: 구현됨(0.3.32).

설명: 샌드박스를 켠 `loop run` 이 끝나면, 막힌 통신 · 쓰기를 대화 기록에서 모아 trace(`loop-sandbox`) · 끝 줄 · 보고서에 싣는다. 하네스는 아무것도 열지 않는다. 같은 판에서 `denyRead` 를 `Read(…)` 막음 규칙으로도 넘긴다.
근거: [연구 sandbox-mitigations S02 · S03 · S05](../research/sandbox-mitigations/README.md) · 흐름: [workflows/sandbox-loop.md](../workflows/sandbox-loop.md) 단계 9 · 10

## 목표

- 막힌 것을 사람이 루프가 끝난 뒤 본다. 지금은 한 도구 결과 안에만 남아, T8 처럼 사람이 오류를 읽어 원인을 찾았다.
- 허용 목록을 넓힐지는 사람이 정한다. 막힌 것이 유출 시도일 수도 있다(T2 와 같은 원칙).
- 모델을 부르지 않는다(토큰 0). 이미 남는 기록을 읽는다.
- 파일 도구(Read)도 `denyRead` 의 비밀을 읽지 못하게 한다 — 권한 모드를 바꿔도.

## 요구와 인수 기준

| # | 요구 | 인수 기준 |
|---|---|---|
| R1 | 막힌 통신을 센다 | `<sandbox_violations>` 의 `deny network-… <호스트>:<포트>` 를 호스트마다 센다 |
| R2 | 막힌 쓰기를 센다 | 블록의 `deny file-…` 줄과 오류 출력 다섯 모양에서 경로를 센다 |
| R3 | Bash 결과만 | Read 결과의 같은 글은 세지 않는다 |
| R4 | 개인 경로를 남기지 않는다 | 홈은 `~` |
| R5 | 보인다 | trace `loop-sandbox`, 끝 줄 `🧱 샌드박스가 막은 것 — …`, 보고서 "## 샌드박스에 막힌 것 — 마지막 실행" |
| R6 | 열지 않는다 | 설정 파일이 바뀌지 않는다 |
| R7 | 샌드박스를 켠 실행만 | 끄면 `loop-sandbox` 가 없다 |
| R8 | Read 도 막는다 | `permissions.deny` 에 `denyRead` 항목마다 `Read(…)` |

## 현재 코드

- `lib/session_usage.sh` 가 이미 본 세션 · 워커 기록을 찾아 사용량을 읽는다(worker-usage). 같은 길로 읽는다.
- `sandbox_settings_json` 은 `denyRead` 를 `sandbox.filesystem` 에만 넣었다.

## 구성 요소

| 무엇 | 어디 |
|---|---|
| 워커 기록 찾기(나눔) | `lib/session_usage.sh:session_worker_files` |
| 모으기 · 한 줄 | `lib/sandbox.sh:sandbox_violations_json` · `sandbox_violations_line` |
| 기록 | `commands/loop.sh:record_sandbox_violations` ← `run_once` |
| 보고서 절 | `lib/report.sh:build_report` |
| Read 규칙 | `lib/sandbox.sh:sandbox_settings_json` 의 `read_rule` |

## 인터페이스

| 이름 | 모양 |
|---|---|
| trace `loop-sandbox` | `{available, session, network: [{target, count}], files: [{path, how, count}]}` 또는 `{available: false, reason}` |
| 끝 줄 | `🧱 샌드박스가 막은 것 — 통신 <호스트> ×n … / 쓰기 <경로> ×n …. 필요한 것이면 …` (앞 셋씩) |
| `--settings` | `permissions.deny: ["Read(~/.ssh)", "Read(//etc/x)", "Read(./x)"]` |

## 데이터

trace 에 새 이벤트 하나(`loop-sandbox`). 원장 · 설정에는 새 칸이 없다.

## 연산 명세

**규칙.**
- 블록: `<sandbox_violations>` 와 `</sandbox_violations>` 사이 줄 가운데 `^deny (?<op>[a-z*-]+) (?<target>[^ ]+)`. `op` 가 network 로 시작하면 통신, file 로 시작하면 쓰기.
- 오류 출력: zsh `operation not permitted: <경로>` · BSD `<명령>: <경로>: Operation not permitted` · node `EPERM: operation not permitted, <동작> '<경로>'` · bubblewrap `'<경로>': Read-only file system` · node `EROFS: read-only file system, <동작> '<경로>'`.
- Bash 결과: assistant 의 `tool_use`(name `Bash`) id 와 같은 `tool_use_id` 의 결과만.
- 정렬: 횟수 내림차순, 같으면 이름순. 보고서는 15곳까지, 끝 줄은 3곳까지.
- Read 규칙: `~/x` → `Read(~/x)`, `/x` → `Read(//x)`, 그 밖 → `Read(./x)`(`./` 로 시작하면 그대로).

| 경우 | 입력 | 결과 |
|---|---|---|
| 정상 | Bash 결과에 npm 레지스트리 막힘 둘 | `network: [{registry.npmjs.org:443, 2}]` |
| 정상 | 워커 기록에 `touch: <홈>/.gradle/lock: Operation not permitted` | `files: [{~/.gradle/lock, 오류 출력, 1}]` |
| 경계 | Read 결과에 같은 블록 | 세지 않는다 |
| 경계 | 샌드박스 끔 | `loop-sandbox` 없음 |
| 오류 | 기록을 못 찾음 | `{available: false, reason}` — 보고서 "읽지 못했다" |

## 처리 흐름

`run_once`: claude 끝 → `record_worker_usage` → (샌드박스면) `record_sandbox_violations` → 보고서 다시 만들기. 멈춤 · 끊김도 그 앞에서 기록한다. 동시 수정 없음.

## 오류 처리

| 상황 | 결과 |
|---|---|
| 결과 JSON 에 session_id 없음 | `available: false` |
| 기록 파일 없음 | `available: false`, 루프는 그대로 |
| jq 실패 | "대화 기록을 읽다가 실패했다" |

## 화면·상태

없음 — CLI · 보고서다. 막힌 것이 없으면 끝 줄을 찍지 않고 보고서에 "없다." 를 쓴다.

## 설계 결정

| 결정 | 이유 | 버린 선택지 |
|---|---|---|
| 기록에서 읽는다 | 이미 남는다. 토큰 0. 이 기계의 지난 실험 기록에서 `api.anthropic.com ×14`(T1 원인)를 찾았다 | 모델에게 고치라고 시키기 — 설정은 사용자 결정, 토큰이 든다 |
| 오류 출력도 본다 | 쓰기 막힘은 블록 없이 오류로만 남았다(S03 실험 1) | 블록만 — 쓰기를 놓친다 |
| 열지 않는다 | 유출 시도일 수 있다(T2) | 자동 허용 |
| Read 막음 규칙 | 막음 규칙은 모든 권한 모드에서 걸린다(docs: best-practices). Claude Code 는 Read 막음을 denyRead 에 더할 뿐 반대는 없다 | `blockReadsOutsideWorkingDirectories` — 라이브러리 소스 읽기까지 막는다 |

## 검증 계획

| 요구 | 확인 |
|---|---|
| R1 ~ R7 | `test_sandbox_loop_reports_blocked_network_and_writes` |
| R8 | `test_loop_run_passes_sandbox_settings` · `test_loop_merges_settings_into_one_and_excludes_global_claude_md` |
| 실제 기록 | 이 기계의 지난 샌드박스 실험 세션 기록에 돌림(워크플로우 문서 실제 예시) |

## 구현 순서

1. `session_worker_files` 나누기 → 2. 모으기 · 한 줄 → 3. trace · 끝 줄 → 4. 보고서 절 → 5. Read 규칙 → 6. 시험 · 문서.

## 하지 않는 것

- 막힌 경로를 묶어 부모 폴더를 제안하기 — 무엇을 열지는 사람이 본다.
- 모르는 오류 문구 배우기 — 다섯 모양만 센다. 놓친 쓰기 막힘은 확인하지 못한다.
