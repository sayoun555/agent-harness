# T14. 워크플로우 그림 도구가 jq 1.6 에서 컴파일되지 않았다

묶음: 워크플로우 문서 그림(docs/design/flow-docs.md, 2026-12-08) · 목차: [README](README.md)

**배경.** 워크플로우 그림을 그리는 `lib/flow_svg.jq` 를 새로 썼다. 하네스가 요구하는 jq 는 버전을 못 박지 않았고, Ubuntu 22.04 의 기본 jq 는 1.6 이다. 이 기계의 jq 는 1.7.1 이라 시험이 모두 통과했다. 그래서 공식 1.6 바이너리(jqlang/jq 릴리스의 `jq-osx-amd64`)를 받아 같은 정의를 그려 보았다.

**현상.**
```
$ ./jq16 -r --arg view overview -f lib/flow_svg.jq docs/workflows/flows/gate.json
jq: error: syntax error, unexpected label, expecting IDENT (Unix shell quoting issues?) at <top-level>, line 81:
def pill($x; $y; $label; $color; $stroke):
jq: 1 compile error
```
check · overview · detail 세 가지 모두 같은 줄에서 멈췄다. 출력은 0바이트.

**조사 과정.**
- 가설 1: 1.7 에 더해진 내장 함수(abs · trim · pick)를 썼다 → 오류가 함수 호출이 아니라 정의의 인자 자리(line 81)를 가리켜 아니다.
- 가설 2: 예약어 `label` 이 변수 이름에서도 막힌다 → 1.6 으로 하나씩 시험했다.
  ```
  echo '{"label":"a"}' | ./jq16 '.label'                  → "a"
  echo '{"label":"a"}' | ./jq16 '{label: .["label"]}'     → 됨
  ```
  필드 접근 · 객체 키는 되고, `$label` 변수만 거부된다. 1.7 은 받아들인다.

**원인.** jq 1.6 의 문법은 `label` 을 예약어로 읽어 `$` 뒤에도 IDENT 로 받지 않는다. 1.7 에서 고쳐져 이 기계의 시험으로는 드러나지 않았다. T10 은 같은 예약어를 함수 이름으로 쓴 것이었다 — 같은 종류를 두 번 밟았다.

**해결.** 변수 이름을 `$caption` 으로 바꿨다(세 곳). 다시 1.6 으로 모든 흐름 정의를 check · overview · detail 로 그려 1.7.1 출력과 `cmp` 로 견줬다 — 모두 바이트까지 같다.
같은 일이 다시 들어오지 않게 정적 시험을 더했다. 1.6 바이너리를 CI 에 두는 대신 이름을 직접 본다 — CI 의 Ubuntu 는 24.04(jq 1.7.1)라 1.6 을 따로 받아야 하고, 문제는 늘 "예약어를 이름으로" 한 가지였다.

**버린 방법.**

| 방법 | 버린 이유 |
|---|---|
| jq 1.7 이상을 요구한다 | Ubuntu 22.04 · 오래된 맥 패키지 사용자를 아무 이득 없이 밀어낸다 |
| CI 에 jq 1.6 바이너리를 받아 시험 | Actions 분을 쓴다(CI 는 손으로만 돈다). 정적 검사로 같은 실수를 잡는다 |

**확인.** `test_jq_programs_avoid_names_jq16_rejects`(lib/*.jq 의 `$예약어` · `def 예약어` 를 찾는다). 1.6 · 1.7.1 출력 비교는 손으로 한 번 했다.

**배운 점.** jq 프로그램을 새로 쓰면 1.6 으로 한 번 돌린다. 예약어(`label` · `if` · `reduce` · `foreach` · `try` · `catch` · `def` · `import` · `include` · `and` · `or` · `not`)는 함수 · 변수 이름으로 쓰지 않는다.
