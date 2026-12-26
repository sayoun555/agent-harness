# 11. 실패 기록 읽기 — 숨긴 시험이 무엇에서 떨어뜨렸나

[목차](README.md) · 앞: [10-analysis.md](10-analysis.md)

## 한 줄 요약

하네스(표준, 민감도 판)가 틀린 27개를 갈래로 나눴다.

| 갈래 | 개수 |
|---|---|
| 다른 조건도 틀린 것 — 원인은 읽지 않음 | 12 |
| 정답 코드에만 있는 규칙(숨은 요구) | 6 |
| 모호한 요구를 "둘 다 허용" 으로 통과시킴 | 3 |
| 벤치마크 결함(문제 문장 ≠ 숨긴 시험) | 2 |
| 늦게 온 첫 응답이 사용자 입력을 덮어씀 | 2 |
| 요구 밖 동작을 더함 · 확인 못함 | 2 |

- 검증으로 막을 수 있었던 것은 "둘 다 허용" 과 "늦게 온 첫 응답" 의 5개다. 이 둘을 고쳤다(아래 "고친 것").
- 결함과 숨은 요구 8개는 문제 문장만으로는 맞힐 수 없다. 다섯 조건이 함께 틀린 작업이 많은 이유다.

## 무엇을 어떻게 읽었나

- **대상.** 하네스 실행 중 실패가 있는 것 전부(표준 · 경량, 민감도 판 포함)와, 공통 실패를 견줄 다른 조건 몇 개. 17회다.
- **방법.** 실행이 남긴 `work/src` 를 같은 숨긴 시험으로 다시 채점하고, Playwright 보고서 원본을 남겨 실패한 단언을 읽었다.
  - 다시 채점한 실패 작업 묶음은 17회 모두 원래 `grade.json` 과 같았다.
  - 의심 가는 곳은 문제 문장(`tasks.yml` · `tasks.jsonl`), 정답 코드(`src/`), 하네스가 쓴 acceptance 와 대조했다.

```
$ GRADE_REPORT=/tmp/r029.json bench/webbench/grade.sh <web-bench>/projects/mobx <runs>/r029-…/work/src 3297
{"project":"mobx","tasks":20,"passed":16,"firstFail":8,…}
$ python3 -I bench/failures.py /tmp/r029.json
  task-13 :: Only the author can see edit and delete buttons for their blog [unexpected] → … locator('.edit-btn')
  task-14 :: Attempt to undo another user's comment [unexpected] → … locator('.comment-text:has-text("user1 comment")')
  task-18 :: Can share a game as a blog post [unexpected] → … locator('.list-item:has-text("My Awesome Gomoku Game")')
  task-9 :: Search Blogs [unexpected] → Error: expect(locator).toBeHidden() failed Locator: getByText('Morning')
```

## 갈래 1 — 벤치마크 결함: react · react-no-ts 9

- **문제 문장:** "The Title of BlogForm is 'Edit Form' in this case."
- **숨긴 시험:** `getByText('Edit Blog')` 가 보여야 한다.
- **정답 코드:** `{editMode ? 'Edit Blog' : 'Create Blog'}` (react `BlogForm.tsx:70`, react-no-ts `BlogForm.jsx:119`).

문장대로 만들면 반드시 떨어진다. 두 프로젝트에서 다섯 조건이 모두 9번을 틀렸다(react 의 plain · ref 는 6~9번도 틀림).

## 갈래 2 — 숨은 요구: jotai · mobx 9 · 13 · 14

숨긴 시험이 보는 규칙이 문제 문장 어디에도 없다. 정답 코드에만 있다.

| 작업 | 숨긴 시험 | 정답 코드 |
|---|---|---|
| 9 | 검색하면 선택된 글 "Morning" 이 사라져야 한다 | 검색 결과가 오면 `selectedBlogAtom` 을 0 으로(첫 결과) |
| 13 | 남의 글에는 수정 · 삭제 버튼이 없어야 한다 | `canEditDelete = !author \|\| author === user` |
| 14 | 다른 사용자가 되돌리기(Ctrl+Z)를 눌러도 남의 댓글은 남아야 한다 | 현재 사용자 · 현재 글의 마지막 댓글만 지움 |

- 문장 전체를 "only · own · author can" 으로 찾아도 없다.
- 그래서 jotai 9 · 13 · 14 와 mobx 9 · 13 · 14 는 다섯 조건이 함께 틀렸다. 검증을 고쳐도 맞힐 수 없다.

## 갈래 3 — 모호한 요구를 "둘 다 허용" 으로: 하네스만 틀림

### expression-editor 8 · 9 (r011, 표준)

- **문제 문장:** 타입 정의는 `Program = { type; children: SyntaxNode[] }`, 바로 아래 예시는 모두 `body: [...]`.
- **하네스 계획(acceptance 주석 원문):** "the type definition names the Program list `children` while the examples use `body`. Either key is accepted." 그리고 `const list = p.body || p.children`.
- **구현자:** `children` 하나만 만들었다. 원장 메모: "Program 리스트 키는 타입 정의대로 children (예시의 body 와 모호하나 acceptance 가 둘 다 허용)".
- **검증자:** 모호함을 적고("이후 기능에서 키를 하나로 확정할 것") 승인했다. 아무도 확정하지 않았다.
- **숨긴 시험:** `body`. 8번이 떨어지고, 9번은 `parse(…).body[0]` 에서 "Cannot read properties of undefined (reading '0')".

다른 조건은 어떻게 했나 — 같은 모호함을 다르게 풀었다(`parse('')` 의 키를 직접 찍음):

| 실행 | 조건 | Program 의 키 |
|---|---|---|
| r011 | harness | type · source · children · range |
| r039 | harness-light | type · source · body · range |
| r012 | plain | type · source · **body · children** · range |
| r009 | anthropic-ref | type · source · **body · children** · range |
| r010 | ralph | type · body · source · range |

plain 과 ref 는 둘 다 넣었다. 그러면 어느 쪽 해석이든 맞는다.

### grid 11 (r046 표준 · r047 경량)

- **문제 문장:** "when page width is less than 400px, display the first 3 rows in rightbar."
- **숨긴 시험:** 7번째 칸부터 `toBeAttached()` 이면서 `not.toBeVisible()`. Playwright 에서 스크롤 밖으로 잘린 요소는 여전히 "보임" 이다.
- **하네스 acceptance(r046):** `const hidden = r.height < 1 || r.top >= rb.bottom - 1` — 숨김과 잘림을 둘 다 통과시켰다. 구현은 잘림(높이 3행분 + 넘침)을 골랐다.
- plain · ralph · ref 는 11번을 통과했다.

### 공통점

계획 단계가 모호함을 알아챘다. 그런데 한 갈래를 고르지도, 둘 다 요구하지도 않고 둘 다 통과시켰다. 구현자는 그 안에서 약한 쪽을 골랐고, 검증자는 acceptance 통과를 근거로 승인했다.

- 실험의 계획 프롬프트(`bench/prompts/harness-planner.md`)는 "가장 그럴듯한 해석을 고르고 주석에 적으라" 고 했다. 계획 에이전트가 이를 따르지 않았다.
- 실험 조건이라 그 프롬프트는 고치지 않는다. 하네스 본체의 구현 지시 · 검증 프로토콜 · acceptance 쓰는 법을 고쳤다.

## 갈래 4 — 늦게 온 첫 응답: jotai · mobx 18 (표준)

- **숨긴 시험:** `/game` 으로 **바로** 들어가 오목을 두고, 끝나면 "Share to Blog" 로 글을 올린 뒤 `/` 에서 그 글을 찾는다.
- **하네스 acceptance:** 늘 홈(`/`)에서 목록이 뜬 것을 기다린 뒤 🎮 를 눌러 게임으로 갔다(`gotoGame` → `gotoHome`).
- **원인:** 앱이 처음 뜰 때 `/api/blogs`(가짜 서버 지연 500ms)를 부르고, 도착하면 목록을 통째로 바꾼다(`this.blogs = blogs`). 홈을 거치면 목록이 먼저 와서 문제가 없다. 바로 들어가면 공유가 먼저 되고, 늦게 온 응답이 그 글을 지운다.

같은 순서를 시각으로 재현했다(`/game` 으로 바로 들어가 9수 → 공유 → 1.5초 뒤 목록). 채점과 같은 준비(`grade.sh`)에 시험 파일만 이것으로 바꿔 돌렸다:

```js
page.on('response', (r) => { if (r.url().includes('/api/blogs')) log.push(`blogs ${Date.now() - t0}ms`) })
await page.goto('/game')
for (const [x, y] of [[1,1],[2,1],[2,2],[3,2],[3,3],[4,3],[4,4],[5,4],[5,5]]) await page.locator(`.chess-pos-${x}-${y}`).click()
await page.locator('.share-to-blog-btn').click()
await page.locator('.title-input').fill('Probe Game'); await page.locator('.description-input').fill('d')
await page.locator('.share-submit').click(); log.push(`shared ${Date.now() - t0}ms`)
await page.waitForTimeout(1500)
log.push(`items: ${(await page.locator('.list-item').allTextContents()).join(' | ')}`)
```


| 실행 | 조건 | 공유 | 목록 도착 | 남은 목록 |
|---|---|---|---|---|
| r029 | harness · mobx | 382ms | 616ms | Morning · Travel · API Blog |
| r044 | harness-light · mobx | 637ms | 583ms | … · Probe Game |
| r007 | harness · jotai | 417ms | 634ms | Morning · Travel · API Blog |
| r038 | harness-light · jotai | 651ms | 580ms | … · Probe Game |
| r005 | anthropic-ref · jotai | 540ms | 581ms | … · Probe Game |

- 경량(r044 · r038)도 목록을 통째로 바꾸는 같은 코드다(r044 `applyFetchedBlogs`). 공유가 목록 도착보다 늦게 되어 통과했을 뿐이다.
- ref(r005)는 공유가 먼저 되었는데도 글이 남았다 — 합치도록 만들었다.
- 정답 코드(jotai · mobx `App.tsx`)는 목록이 올 때까지 "Blog is loading" 만 그려 게임 화면을 열지 않는다.

## 경량만 틀린 것 — 고칠 목록 7(경량 끝 검토)의 재료

| 작업 | 경량 | 표준 | 숨긴 시험이 본 것 |
|---|---|---|---|
| form 6 | r049 틀림 | r048 통과 | 순위 끌기가 30초 시간 초과 — r048 끝 점검이 잡아 되돌린 그 회귀([06](06-results.md) r048) |
| form 10 | r049 틀림 | r048 통과 | `.contents .contents-item:nth-child(1)` 가 15개 — 항목마다 따로 감싸 형제가 아님 |
| grid 19 | r047 틀림 | r046 통과 | 왼쪽 손잡이를 끌면 `.leftbar` 폭이 바뀌어야 함. 경량은 `.content` 폭만 바꾸는 해석 |
| react-no-ts 13 | r037 틀림 | r001 통과 | "Check Update Position When Browser Resize" 30초 시간 초과 — 원인은 읽지 않음 |

세 개(6 · 10 · 19)는 표준의 기능마다 검증에서는 통과했다. 경량의 루프 끝 묶음 검토는 이렇게 봤다.

- r047(grid)은 21개를 모두 승인했다.
- r049(form)는 10번을 반려했다. 사유는 품질(Q4, 끌기 코드 복사)이었고, 고친 뒤에도 숨긴 시험은 형제 구조 때문에 틀렸다([06](06-results.md) r049).

### 결론 — 묶음 검토는 바꾸지 않는다(고칠 목록 7, 2026-12-26)

세 개를 하나씩 다시 읽었다. 경량의 묶음 검토가 기능마다의 검증보다 약해서 놓친 것으로 볼 근거가 없다.

- **form 6 — 숨긴 시험과 acceptance 의 끌기 방식이 달랐다.**
  - r048(표준)의 끝 점검이 task-6 회귀를 잡았다. trace 에 `{"event":"audit","feature":"task-6","result":"regressed"}` 한 줄이 있다. 끝 점검은 회귀만 trace 에 남긴다(`commands/feature/gate.sh:cmd_audit`).
  - r049(경량)의 trace 에는 audit 줄이 없다. 끝 점검이 돌았는데 task-6 acceptance 가 통과했다는 뜻이다.
  - 두 실행의 `acceptance/task-6.spec.js` 가 다르다. 계획 세션이 실행마다 따로 썼기 때문이다. r048 은 도움 함수 `dragToHalf`(helpers.js:116)로 끌고, r049 는 Playwright `dragTo` 로 끈다("native HTML5 drag & drop and pointer/mouse-event implementations" 를 함께 움직인다고 주석에 적었다).
  - r049 의 구현은 자기 acceptance 의 `dragTo` 는 통과했고, 숨긴 시험의 끌기에서는 30초 시간 초과였다. 갈린 것은 acceptance 를 어떻게 썼느냐다 — 묶음 검토가 아니다.
- **form 10 — 숨긴 선택자가 요구한 구조.** 숨긴 시험은 `.contents-item` 이 서로 형제이기를 본다. 문제 문장에는 감싸는 구조가 없다. 경량 묶음 검토는 이 기능을 반려했지만(품질 Q4), 고친 뒤에도 구조는 그대로였다. 갈래 2(숨은 요구)와 같은 종류다.
- **grid 19 — 해석이 갈렸다.** "adjust content width" 를 경량은 `.content` 폭으로, 숨긴 시험은 `.leftbar` 폭으로 읽었다. 둘 다 문장으로는 맞는 읽기다. 갈래 3(모호한 요구)과 같은 종류다.
- **합으로는 같다.** 바꿔 넣은 9개 프로젝트의 통과 합이 표준 153 · 경량 153 이다([10](10-analysis.md)). 합이 같으니 경량만 틀린 것과 표준만 틀린 것의 개수가 같다.

그래서 묶음 검토의 절차 · 기준은 그대로 둔다. 고칠 곳이 있다면 acceptance 쪽이다 — 끌기처럼 구현 방식이 여럿인 동작을 acceptance 가 한 방식으로만 시험하는 문제다. 지금은 사례가 하나라 일반 규칙으로 만들 근거가 모자라다(확인하지 못함).

버림: 묶음 검토에 "기능마다 검증과 같은 깊이" 를 더 요구 — 세 사례 모두 검토 깊이로 막을 수 있었다는 근거가 없고, 검증자 토큰이 는다.

## 하네스만 틀린 다른 것

- **form 14(표준 · 경량 모두):** 숨긴 시험은 체크박스가 `:invalid` 이면 안 된다고 본다. 하네스는 알림창에 더해 체크박스 하나에 `setCustomValidity` 를 걸었다(r048 `MultiSelectionQuestion.js:54`). 문제 문장은 "use alert dialog" 뿐이다. 요구 밖 동작을 더한 경우다 — 일반 규칙으로 만들 근거가 하나라 고치지 않았다.
- **expression-editor 14(r011):** 숨긴 시험에서 진단 개수가 0. 8 · 9 의 키 문제에서 이어진 것인지 확인하지 못함.

## 읽지 않은 것

다른 조건도 함께 틀린 12개는 원인을 읽지 않았다. 한 줄 오류만 남긴다.

| 작업 | 다른 조건 | 첫 오류 |
|---|---|---|
| jotai 16 | ralph · ref 도 틀림 | `.move-history` 가 hidden |
| expression-editor 15 | 모두 틀림 | `(foo AND bar` 에 "Syntax Error" 가 안 보임 |
| grid 10 · 12 · 18 · 20 | 10 · 20 은 모두, 12 는 plain · ref, 18 은 ralph | 막대 높이 · 카드 최소 높이 · `.content` CSS · 끌기 방향 |
| form 1 · 12 · 16 · 19 | 1 · 12 는 모두, 16 은 ralph, 19 는 plain · ralph | 빈 질문 legend · `:optional`/`:invalid` 개수 · 목차 번호 · 섞기 결과 |
| esmodule 18 · 19 | ralph · ref 도 틀림 | JSON 가져오기 · data URL |

## 점수를 어떻게 다시 읽나

- 하네스가 고칠 수 있었던 5개를 모두 맞혔다면, 민감도 판 합계는 153 → 158 이다. plain 156 · ref 158 과 같은 수준이다(10 "민감도"). 이 계산은 가정이다 — 고친 판으로 다시 돌리지 않았다.
- 숨은 요구 · 결함 8개는 조건 비교에 영향이 없다. 모두가 똑같이 틀린다.

## 고친 것(0.3.26)

| 어디 | 무엇 | 늘어난 양(실측) |
|---|---|---|
| 구현 지시(`lib/prompts.sh:implement_rules`) | 요구 안의 두 곳이 다르면 한쪽만 고르지 않고 둘 다 만족하게, 안 되면 판단 요청. acceptance 가 둘 다 통과시켜도 같다 | +261 바이트 · +119 토큰, 시도마다 |
| 검증 프로토콜(`review/protocol.md` 3절) | acceptance 가 해석 여럿을 통과시키면 통과는 근거가 아니다. 요구 원문(예시 · 출력 형태)과 직접 대조, 어긋나면 REQ | +300 바이트 · +137 토큰, 검증마다 |
| acceptance 쓰는 법(`skills/harness/SKILL.md`) | "둘 중 아무거나 통과" 로 쓰지 않는다 | 스킬 문서(대화 세션에서 한 번) |
| 프론트엔드 기준 F2(`design/criteria/frontend.md`) | 처음 가져온 서버 데이터가 그 사이 사용자가 만든 것을 덮지 않는다(합치거나, 다 올 때까지 쓰는 화면을 열지 않는다). 확인: 다른 화면 주소로 바로 들어가 첫 데이터 전에 조작 | +213 토큰, 그 기준을 쓰는 프로젝트(nextjs)만 |

**토큰은 어떻게 쟀나.** `claude -p --model claude-opus-5-5 --tools ""` 에 "읽고 ok 라고만 답해" + 더한 글을 주고 입력 합(`input + cache_creation + cache_read`)을 기준(같은 앞글만)과 견줬다. 기준은 두 번 모두 17,424 였다. 각 묶음의 첫 호출은 약 3,900 토큰 크게 나왔다(21,301 · 23,307) — 이유는 확인하지 못했고, 같은 값이 두 번 나온 것만 썼다.

### 왜 이 방법인가

- **둘 다 만족 → 안 되면 판단 요청.** 실험에서 두 조건(plain · ref)이 둘 다 넣어 맞혔다. 한쪽을 고르면 반은 틀린다. 둘을 함께 만족할 수 없는 경우만 사람이 정할 일이다 — 하네스의 판단 요청(needs-decision) 규칙과 같은 길이다.
- **검증자에게도.** r011 의 검증자는 모호함을 알아챘지만 acceptance 통과를 근거로 승인했다. 구현자 규칙만으로는 구현자가 지나치면 끝이다.
- **프론트엔드 기준에.** 늦게 온 응답 문제는 화면 앱의 상태 다루기다. 스택 기준(F2 "상태를 나눠서 다룬다")의 일이고, 코어 규칙에 넣으면 화면 없는 프로젝트에도 실린다. 실험은 generic 프리셋이라 이 기준이 실리지 않았다 — 실험 결과로 효과를 보일 수는 없다.

### 버린 방법

| 방법 | 버린 이유 |
|---|---|
| 실험 계획 프롬프트를 고치기 | 실험 조건이다. 고치면 이미 돈 53회와 견줄 수 없다 |
| 모호하면 늘 판단 요청 | 무인 실행에서는 아무도 답하지 않는다(r048 이 그렇게 멈췄다, T25). 둘 다 만족할 수 있으면 물을 필요가 없다 |
| 숨은 요구까지 맞히려는 규칙("글쓴이만 수정 · 삭제" 같은 흔한 관례를 기본으로) | 문장에 없는 동작을 더하는 규칙이다. form 14 처럼 요구 밖 동작이 오히려 떨어뜨린다 |
| "깊은 주소로 바로 들어가 보기" 를 모든 검증에 | 화면 없는 프로젝트에는 뜻이 없다. 스택 기준에 둔다 |
| 경량 묶음 검토를 지금 고치기 | 근거가 셋(form 6 · 10, grid 19)이고 원인이 서로 다르다. 고칠 목록 7에서 따로 본다 |

## 확인하지 못한 것

- 고친 판으로 실험을 다시 돌리지 않았다. 고친 규칙이 실제로 r011 · r046 · r029 의 실패를 막는지는 모른다.
- expression-editor 14 · react-no-ts 13(경량)의 원인.
- 다른 조건도 틀린 12개의 원인.
