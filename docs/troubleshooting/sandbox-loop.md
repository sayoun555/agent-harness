# 샌드박스 루프 (loop.headless.sandbox, 2026-12) — 묶음 배경

T1 ~ T4 가 함께 쓰는 배경 · 실험 환경과, 넷을 고친 뒤 끝까지 돌린 결과다. 목차: [README](README.md)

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

## 끝까지 돌린 결과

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
- 프리셋의 빌드 도구 목록(Gradle · npm · uv 가 실제로 쓰는 저장소 · 캐시 경로). 빌드가 막히면 사전 점검이 보여 주는 허용 목록에 더한다. → 현장이 이 구멍에 그대로 빠졌다([T8](T08-sandbox-build-toolchains.md)).
