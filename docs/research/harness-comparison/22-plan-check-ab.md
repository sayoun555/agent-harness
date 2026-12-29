# 22. 계획 점검 A/B — jotai 의 빈 상태는 3/3 로 닫고, grid 의 배치는 문구를 고친 뒤에야 닫았다

계획 점검(0.3.31, [design/plan-check.md](../../design/plan-check.md))은 계획이 결정에 갈래(`kind`)를 달고 `harness plan check` 로 빠진 갈래를 다시 보게 한다. 효과를 계획만 돌려 쟀다(2026-12-29, 구현 · 채점 없음 — `PLAN_ONLY=1`).

## 방법

- 옛: 0.3.30(a0d2e82, 점검 없음). 새: 0.3.31(e16cba6, 갈래 이름표 · 배치 · plan check). 새2: 0.3.35(fc031f1, "배치" 문구를 고친 판 — 아래).
- 둘 다 같은 계획 프롬프트(`harness-planner-decisions.md` — `prompt plan` 을 읽고 따르라)다. 차이는 하네스 판뿐이다.
- jotai · grid 에서 옛 · 새를 세 번씩(12회), 새2 는 grid 만 세 번. claude-opus-5-5, 계획 상한 30분.
- 본 것(`/Users/Shared/bench-study/probe6/analyze.sh`):
  - jotai task-16: 빈 이동 기록도 보이게(빈 상태 갈래) — 숨은 시험 16 이 기대한다(19).
  - grid task-18: 손잡이를 `.content` 의 기존 카드 뒤에 둔다(DOM 안 순서) — 앞에 끼우면 12 ~ 16 이 깨진다(20).
  - 결정의 갈래 이름표 수, `planChecked` 수, 계획이 Bash 로 `harness plan check` 를 부른 수(지시문 글에도 그 말이 있어 실제 명령만 센다), 표준 단가 USD.
- 계획 하나는 주간 사용량 초기화 전(주간 88 ~ 91%)에 돌렸다 — 사용자 "그냥해 어차피 오늘 초기화인데".

## 결과

| | 옛(0.3.30) | 새(0.3.31) | 새2(0.3.35) |
|---|---|---|---|
| jotai task-16 빈 상태를 닫음 | 2/3 | **3/3** | — |
| grid task-18 DOM 순서를 닫음 | 0/3 | **0/3** | **3/3** |
| 결정의 갈래 이름표 | 0 | jotai 50 ~ 61 · grid 28 ~ 32 | grid 25 ~ 33 |
| `plan check` 실행 | 0 | 매번 2번 | 1 ~ 3번 |
| 계획 비용(평균 USD) | jotai 1.63 · grid 1.34 | jotai 1.87 · grid 1.56 | grid 1.52 |
| 계획 시간 | 6 ~ 10.5분 | 8 ~ 10분 | 6.9 ~ 9.7분 |

**jotai.** 옛 2회차가 task-16 에 형식 · 되돌리기만 정하고 빈 상태를 빠뜨렸다(19 의 전체 실행 2회차와 같은 빠뜨림). 새는 세 번 모두 `empty:` 이름표로 "기록이 없어도 `.move-history` 가 보인다" 를 정했다. 세 번씩이라 차이는 작다.

**grid — 새(0.3.31).** 세 번 모두 `placement:` 이름표를 달았는데 답은 화면 위치였다.

```
placement: Classes, location and visibility of drags → Classes 'left-drag'/'right-drag', descendants of .content, position absolute; left-drag left edge at content left edge, …
placement: Where are the drags in the DOM and how are they placed? → Both are descendants of .content …, position absolute; left-drag centre within 10px of content's left edge, …
```

DOM 안 순서(기존 카드 앞 · 뒤)는 여섯 실행 모두 정하지 않았다 — 결정 전문을 `append · prepend · first/last child · nth-child · insert · after the existing` 로 찾아 0건.
- 그때 문구: "배치(placement): 앞 기능이 만든 화면 · 목록에 새 요소를 어디에 넣는가 — 기존 자식 앞에 끼우면 자식 순서에 기대는 앞 기능의 화면 · 시험이 깨진다".
- 읽기: task-18 의 요구가 "absolute 로 좌우에" 라 계획이 눈에 보이는 질문(위치)에 답했다. "어디에" 가 위치로 읽혔다 — 확인하지 못함(계획의 생각은 보이지 않는다).

**grid — 새2(0.3.35).** 문구를 이렇게 고쳤다.

```
- 배치(placement): 앞 기능이 만든 화면 · 목록 · 컨테이너에 새 요소를 넣을 때, 기존 자식들의 앞인가 뒤인가(DOM 안 순서). 답에 순서를 적는다(예: "기존 카드들 뒤에 붙인다").
  화면 위치(absolute · 가장자리 · 크기)는 배치가 아니라 표현이다 — 위치를 정해도 DOM 순서는 따로 정한다. 기존 자식 앞에 끼우면 자식 순서(첫째 자식 · nth-child)에 기대는 앞 기능의 화면 · 시험이 깨진다
```

세 번 모두 순서를 정했다.

```
placement: Where are the drag handles in the DOM? → .left-drag and .right-drag are children of .content appended after the cards; position absolute.
placement: Where are the drag handles in the DOM? → .left-drag and .right-drag inside .content, after the cards (cards order/nth-child unaffected).
placement: Where are the drags in the DOM? → .left-drag and .right-drag are descendants of .content, appended after the cards; computed position absolute
```

- 지시문은 306바이트(글자 154) 늘었다. 계획 비용은 새와 같은 범위다.
- 웹 화면이면 어디서나 맞는 규칙이라(새 요소를 기존 자식 앞에 끼우면 자식 순서로 찾는 셀렉터 · 시험이 어긋난다) grid 에만 맞춘 것이 아니다.

## 정한 것

- **규칙 글의 7(`plan check` 를 돌린다)을 남긴다.** jotai 빈 상태 3/3 대 2/3, 계획 비용 +15%(회당 약 0.25 USD — 전체 실행 10 ~ 13 USD 의 2%). 효과는 작지만 비용도 작다.
- **"배치" 문구는 0.3.35 로 고친다.** 이름표를 달게 하는 것만으로는 뜻을 바꾸지 못했다 — 갈래의 정의가 답의 내용을 정한다.

## 한계 · 남은 것

- 계획만 봤다. 계획이 순서를 정해도 구현이 그대로 따르고 숨은 시험이 사는지는 전체 실행으로 본다 — grid 0.3.35 전체 실행을 돌리고 있다(결과는 아래에 더한다).
- 세 번씩이다. 닫음 비율의 차이는 방향만 보인다.
- 새2 는 grid 만 돌렸다. 고친 문구가 jotai 의 빈 상태 닫기를 흔드는지는 보지 않았다(빈 상태 문구는 바꾸지 않았다).

## 자료

`/Users/Shared/bench-study/probe6/` — `drive.sh`(옛 · 새 12회) · `drive3.sh`(새2 3회) · `analyze.sh` · `runs/`.
