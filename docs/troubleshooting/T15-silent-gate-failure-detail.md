# T15. 출력 없이 실패한 게이트의 사유가 비었다

묶음: 워크플로우 문서(docs/design/flow-docs.md, 2026-12-08) · 목차: [README](README.md)

**배경.** 게이트 워크플로우 문서의 "실제 예시" 를 지어내지 않으려고 빈 저장소에서 게이트를 실제로 돌렸다. acceptance 는 `grep -q '안녕하세요' greet.txt` 이고 일부러 틀린 문구를 두었다. 게이트는 실패한 단계의 출력 끝 40줄을 요약으로, 전체 출력을 `.harness/runs/gate/ID.log` 로 남긴다(T9).

**현상.**
```
$ harness feature verify greet
⛔ verify greet: acceptance 실패 → pending

(전체 출력: .harness/runs/gate/greet.log)
$ cat .harness/runs/gate/greet.log
$ harness feature show greet --fields lastFailureDetail
{"lastFailureDetail":"\n(전체 출력: .harness/runs/gate/greet.log)"}
```
요약은 빈 줄, 로그는 0바이트다. 다음 구현자의 지시문에 실리는 것은 "acceptance 실패" 와 빈 파일 경로뿐이다.

**조사 과정.**
- `grep -q` 는 맞든 틀리든 아무것도 출력하지 않는다. 종료 코드만 다르다.
- `lib/cli.sh:run_step` 은 출력만 남기고 종료 코드는 버린다. `fail_gate` 는 출력이 비어도 로그를 옮기고 경로를 붙인다.
- `grep -q` · `test -f` 처럼 아무것도 내지 않는 acceptance 는 드물지 않다. 하네스 시험(`tests/run.sh`)의 기능 acceptance 대부분이 `grep -q` 로 쓰여 있다. 현장 설계의 acceptance 가 얼마나 그런지는 세어 보지 못했다.

**원인.** 실패 요약이 "출력이 있다" 를 전제했다. 출력이 없는 실패에서는 남길 사실(종료 코드)을 버리고 빈 것을 남겼다. T9 를 고칠 때 본 실패는 모두 출력이 긴 경우(Spring 시험)라 드러나지 않았다.

**해결.**
```bash
# 고치기 전 (commands/feature/gate.sh)
FAILED_DETAIL="$STEP_OUTPUT"
FAILED_LOG="$(keep_step_log "${GATE_FEATURE:-gate}")"

# 고친 뒤
FAILED_DETAIL="$STEP_OUTPUT"
if [[ -n "$STEP_LOG" && -z "$(tr -d '[:space:]' < "$STEP_LOG")" ]]; then
  FAILED_DETAIL="(명령이 아무것도 출력하지 않고 종료 코드 ${STEP_CODE:-?} 로 끝났다)"
  drop_step_log; FAILED_LOG=""
  return 1
fi
```
- `run_step` 이 종료 코드를 `STEP_CODE` 에 남긴다 — 버리던 유일한 사실이다.
- 판정은 로그 파일 전체가 공백뿐인가로 한다. 끝 40줄(`STEP_OUTPUT`)로 보면 앞쪽에 출력이 있고 끝이 빈 줄인 경우를 "출력 없음" 으로 잘못 본다.
- 빈 로그는 남기지 않는다. 읽을 것이 없는 파일 경로는 사람을 헛걸음시킨다.
- `STEP_LOG` 가 없는 단계(크기 초과 — 명령이 아니다)는 이 분기를 타지 않는다.

**버린 방법.**

| 방법 | 버린 이유 |
|---|---|
| acceptance 를 `grep` (‑q 없이)로 쓰라고 안내 | 이미 쓰인 설계 · 원장이 많고, 다른 무출력 명령(`test -f`)도 같다 |
| 실패한 명령 줄 전체를 요약에 싣기 | 원장에 acceptance 가 이미 있고, 빌드 명령은 길다. 종료 코드만으로 "출력 없이 실패" 가 전해진다 |

**확인.** `test_gate_failure_without_output_reports_exit_code`. 다시 돌린 출력:
```
⛔ verify greet: acceptance 실패 → pending
(명령이 아무것도 출력하지 않고 종료 코드 1 로 끝났다)
```
T9 의 시험(`test_gate_keeps_full_output_of_failed_step`)도 그대로 통과한다.

**배운 점.** 실패 처리를 고칠 때는 출력이 긴 경우와 없는 경우를 둘 다 돌린다. 문서의 "실제 예시" 를 실제로 돌리는 것이 결함을 찾는 시험이 된다.
