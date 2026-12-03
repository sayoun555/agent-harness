# T10. 선택 기능 요약 줄이 jq 문법 오류로 비었다

묶음: 게이트 실패의 원인을 남기기 (현장 보고 X2, 2026-12-03) · 목차: [README](README.md)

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
