# 버그 수정 — 재현 확인

[목차](README.md) · 설계: [design/bug-reproduction.md](../design/bug-reproduction.md) · 바탕 흐름: [gate.md](gate.md) · 안내: [guide/gates.md](../guide/gates.md)

## 한 줄 요약

사람이 `feature add --bug '증상'` 으로 버그 수정을 넣으면, 구현자는 재현 시험부터 쓰고, 게이트(기록 전에 도는 자동 검사)는 완료 기준이 통과한 뒤 **고친 코드만 빼고** 같은 시험을 한 번 더 돌린다. 그때 실패해야 지나간다. 실패한 출력이 원장에 남아 독립 검증자에게 간다.

## 그림

![버그 수정 — 개요](img/bug-fix.svg)

![버그 수정 — 자세히](img/bug-fix.detail.svg)

그림은 `flows/bug-fix.json` 에서 그린다(`harness flow render bug-fix`).

## 단계

1. **사람 → 버그로 넣기** → 원장에 `bug`(증상)가 남는다. 빈 증상은 거부한다. `commands/feature/prepare.sh:cmd_add` · `manage.sh:cmd_edit`
2. **구현자 → 재현 시험 먼저, 그다음 수정** → 지금 코드에서 증상 때문에 실패하는 시험을 쓰고, 실패를 본 뒤 원인을 고친다. `lib/prompts.sh:bug_fix_rules`
3. **게이트 → 고친 코드로 완료 기준** → 보통 게이트 그대로. 떨어지면 여기서 끝. `commands/feature/gate.sh:run_gates`
4. **게이트 → 고친 코드와 시험 가르기** → 이 기능이 바꾼 경로를 시험 모양과 나머지로. `lib/reproduction.sh:split_fix_from_tests`
5. **게이트 → 고친 코드만 빼고 한 번 더** → 되돌리고, 같은 명령을 돌리고, 되살린다. `lib/reproduction.sh:run_without_fix` · `put_fix_back`
6. **게이트 → 실패했나 판정 · 근거 남기기** → 실패면 `reproduction` 을 남기고 지나간다. 통과했거나 돌지 않았으면 막는다. `lib/reproduction.sh:reproduction_blocks`
7. **검증자 → 실패한 까닭이 증상인가** → 증상과 실패 출력을 견준다. `commands/review.sh:print_reproduction`

## 코드 단위 — 무엇을 왜

### `commands/feature/prepare.sh:cmd_add` · `commands/feature/manage.sh:cmd_edit`

- **받는 것:** `--bug '증상'`.
- **하는 일:** 원장에 `bug` 로 남긴다. `edit` 는 앞 재현 근거를 지우고 게이트부터 다시 보게 한다. `''` 면 보통 기능으로 돌린다.
- **왜 증상을 꼭 적나:** 검증자가 실패한 까닭을 견줄 근거다. 참 · 거짓 표시만 두면 견줄 것이 없다.
- **왜 스스로 떼지 못하나:** 루프 안의 에이전트는 `feature edit` 를 쓰지 못한다(기존 규칙, `lib/remote.sh`).

### `lib/prompts.sh:bug_fix_rules`

- **하는 일:** 버그 기능의 구현 지시에만 절 하나(글 약 800바이트)를 붙인다.
- **왜:** 게이트가 무엇을 볼지 모르면 시험을 고친 코드와 한 파일에 쓰거나 새 함수만 부르는 시험을 쓰다 시도를 하나 버린다. 버그가 아닌 기능의 지시문은 그대로다(시험 `test_bug_gate_runs_acceptance_without_the_fix`).

### `lib/reproduction.sh:reproduction_blocks`

- **받는 것:** 기능 id. 게이트가 acceptance 를 통과시킨 바로 뒤에 부른다.
- **하는 일:** 표시가 없거나 한 번 기록된 기능이면 지나간다. 고친 코드가 없으면 막는다. 있으면 `run_without_fix` 의 종료 코드로 정한다.
- **돌려주는 것:** 막으면 0 과 사유(`STEP_OUTPUT`), 지나가면 1 과 원장의 `reproduction`.
- **왜 다시 열린 기능은 보지 않나:** 고친 코드가 이미 기준(커밋 · 기준선)에 들어 있어 뺄 수 없다. 처음 기록할 때 이미 봤다(시험 `test_bug_mark_edit_and_recorded_feature`).
- **왜 출력의 절대 경로를 줄이나:** `reproduction` 은 통과한 뒤에도 원장에 남아 커밋된다. 실제 루프의 스택 추적에 작업 폴더의 절대 경로가 실린 것을 보고 넣었다.

### `lib/reproduction.sh:split_fix_from_tests` · `is_test_like_path`

- **하는 일:** 기준 대비 바뀐 경로(범위가 있으면 그 안)를 시험 모양과 나머지로 가른다.
- **왜 이름 관례인가:** 인수 시험 보호와 같은 관례(`tests/` · `*.test.*` · `test_*.py` · `*Test.java` …)를 쓴다. 같은 파일을 한쪽은 시험, 다른 쪽은 코드로 보지 않게 한다. 스택마다의 `source.testPathPattern` 도 본다(워크스페이스면 그 설정).
- **한계:** 소스 파일 안에 든 시험(Rust 의 `mod tests` 등)은 고친 코드와 함께 빠진다. 그러면 "이 시험은 버그를 잡지 못한다" 로 막고, 시험 파일을 따로 쓰라고 알린다.

### `lib/reproduction.sh:run_without_fix` · `put_fix_back` · `restore_interrupted_fix`

- **하는 일:** 지금 트리의 git 객체와 되돌릴 경로 · pid 를 `.harness/runs/reproduction/<id>` 에 적는다. 고친 경로만 기준으로 되돌리고, 같은 명령을 빌드 잠금 안에서 돌리고, 적어 둔 트리대로 되살린 뒤 같은지 확인한다.
- **왜 제자리인가:** 의존성(node_modules · 가상 환경)이 있어야 시험이 돈다. 따로 만든 워크트리에는 없다.
- **왜 패치가 아니라 트리인가:** 되돌린 사이 시험이 같은 경로에 파일을 만들면(스냅숏) 패치가 붙지 않는다. 트리에서 꺼내면 덮는다.
- **끊기면:** Ctrl-C · TERM 은 trap 이 그 자리에서 되살린다. 강제 종료(SIGKILL · 정전)는 다음 `feature` 명령이 기록을 보고 되살린다. 기록의 pid 가 살아 있으면 건드리지 않는다 — 상태 줄이 그 사이 `feature list` 를 부른다. 시험 `test_bug_gate_restores_fix_after_kill` 이 KILL · TERM · 도는 중의 `list` 를 모두 본다.

### `lib/cli.sh:step_did_not_run_reason`

- **하는 일:** 방금 돈 명령의 종료 코드가 75(빌드 잠금을 못 잡음) · 126 · 127(실행 못 함)이면 그 까닭을 낸다.
- **왜:** 돌지 못한 것도 0 이 아니라, 실패를 근거로 쓰는 곳에서는 거짓 근거가 된다. 시험 이의(`feature dispute`)에도 같은 구멍이 있어 함께 막았다(시험 `test_dispute_needs_a_test_that_ran`).

### `commands/review.sh:print_reproduction`

- **하는 일:** 검증 문맥(묶음 검증 포함)에 증상 · 뺀 파일 · 종료 코드 · 출력을 싣는다.
- **왜 검증자가 보나:** 새로 만든 함수를 부르다 "이름을 찾지 못함" 으로 실패해도 종료 코드는 같다. SWE-Factory([2506.10954](https://arxiv.org/pdf/2506.10954))는 이런 경우를 error2pass 로 따로 가른다. 까닭이 증상인지는 뜻을 읽어야 안다.

## 갈림길

| 상황 | 어떻게 알아채나 | 다음 |
|---|---|---|
| 고친 코드를 빼도 통과 | 종료 코드 0 | "재현" 실패 → pending, 시험을 고친다 |
| 고친 코드가 없는데 통과 | 바뀐 경로가 시험뿐 | "재현" 실패 → pending |
| 명령이 돌지 않음 | 75 · 126 · 127 | "재현" 실패, 까닭을 보인다 |
| 구현자가 재현하지 못함 | 구현자의 판단 요청 | 사람에게 — 무엇을 해 봤는지와 함께 |
| 같은 실패 되풀이 | `loop.repeatLimit` | 막힘 → 사람 |
| 실패한 까닭이 증상이 아님 | 검증자 | REQ 위반으로 반려 |
| 확인 중 강제 종료 | 남은 기록 · 죽은 pid | 다음 명령이 되살린다 |
| 되살린 뒤에도 다름 | 트리 비교 | 종료 3, git 트리와 명령을 보인다 |

## 실제 예시

버그가 든 `src/name.js`(빈 이름에도 200)를 두고 돌렸다. 먼저 약한 시험(`test -f src/name.js`)이다.

```
$ harness feature add --id fix-name --desc '빈 이름은 400' --bug '빈 이름으로 저장하면 200(400 이어야 한다)' --acceptance 'bash tests/name.test.sh'
➕ 기능 추가: fix-name
$ harness feature verify fix-name; echo "exit=$?"
⛔ verify fix-name: 재현 실패 → pending
고친 코드를 빼도 완료 기준이 통과한다 — 이 시험은 버그를 잡지 못한다(뺀 것: src/name.js).
남긴 시험: tests/name.test.sh. 증상이 드러나는 시험을 고치는 코드와 다른 시험 파일(tests/ · *.test.* · test_*.py · *Test.java 등)에, 완료 기준이 돌리는 자리에 쓴다.
재현할 수 없으면 짐작으로 고치지 않고 판단 요청으로 알린다(증상: 빈 이름으로 저장하면 200(400 이어야 한다)).
exit=1
```

증상을 잡는 시험으로 바꾸자 지나갔다.

```
$ harness feature verify fix-name
✅ verify fix-name: 통과 → verified (다음: 독립 검증)
$ harness feature show fix-name --fields reproduction
{"reproduction":{"at":"2026-12-29T22:36:44Z","code":1,"reverted":["src/name.js"],"tests":["tests/name.test.sh"],"output":"빈 이름 저장: 기대 400, 실제 200"}}
```

**실제 모델로 한 번(2026-12-30, 경량 모드, 구현 · 검증 sonnet).** 매출 보고서가 끝 날짜의 주문을 빠뜨리는 저장소다. 기존 시험은 모두 통과하고 완료 기준은 `npm test` 전체다. 증상은 보고서에 나고 원인은 두 파일 아래 `src/range.js` 에 있다.

```
구현자: feature start → 코드 읽기 → tests/report.test.js 에 시험 추가 → src/range.js 수정
-export const dayEnd = (day) => Date.parse(`${day}T00:00:00Z`)
+export const dayEnd = (day) => Date.parse(`${day}T23:59:59.999Z`)
trace: implement → reproduce(reproduced) → verify(pass) → record(passing) → review(approve) → loop-end(all-done)
reproduction.output(줄임): actual: count: 1, total: 200 · expected: count: 2, total: 250 · AssertionError
```

- 한 번에 통과했다. 2분, 0.28 USD(표준 단가).
- 확인하지 못함: 모델이 약한 시험을 썼을 때 게이트의 사유를 보고 고쳐 쓰는지는 이 실행에서 나오지 않았다.

## 왜 이렇게 흐르나

- **고친 뒤에 거꾸로 확인한다.** 처음에는 구현을 시작할 때 시험을 한 번 돌려 실패하는지 보려 했다. 시험 파일이 아직 없어서 난 실패도 재현으로 세고, 완료 기준이 `npm test` 전체면 고치기 전 통과가 정상이라 반대로 막는다. 그래서 버렸다.
- **하네스가 돌린다.** 구현자가 "재현했다" 고 적게 하면 말에 기댄다. 병렬 모드의 워크트리에는 의존성이 없어 구현자가 돌리지도 못한다.
- **표시한 기능만.** 새 기능은 고치기 전 코드가 없다. 시험을 두 번 도는 시간도 든다.
- **까닭은 검증자, 사실은 하네스.** 하네스는 실패했다는 사실까지만 안다.
- 버림: 수정 전용 하네스 · 모드 — 같은 게이트 · 검증 · 원장이 두 벌이 된다.
- 버림: 한두 파일짜리 버그도 원장에 넣기 — 작은 일에는 하네스 비용이 이득보다 크다([research 결과](../research/harness-comparison/README.md)). 스킬은 바로 고치고 `feature audit` 를 돌리게 한다.
