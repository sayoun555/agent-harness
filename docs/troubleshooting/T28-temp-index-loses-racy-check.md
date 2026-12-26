# T28 — 임시 인덱스 사본이 git 의 racy 보호를 잃어, 같은 초에 고친 같은 크기 파일을 "안 바뀜" 으로 봤다

[목차](README.md)

## 배경

인수 시험 이의(설계: [acceptance-disputes](../design/acceptance-disputes.md))를 만들던 중이었다. 새 게이트 "시험 보호"(`lib/acceptance.sh:acceptance_guard_blocks`)는 구현자가 인수 시험 파일의 기존 줄을 바꿨는지 본다. 이 게이트는 다른 게이트처럼 기준 트리와 지금 트리를 견준다(`lib/changes.sh:diff_with_base`).

지금 트리는 `current_tree` 가 만든다. 진짜 인덱스를 건드리지 않으려고 임시 인덱스를 쓴다(`with_temp_index`).

- 진짜 인덱스를 임시 파일로 복사한다. 바뀌지 않은 파일을 다시 해시하지 않으려는 것이다(stat 캐시).
- 그 임시 인덱스에 `git add -A` 와 `git write-tree` 를 한다.

이 함수는 게이트 · drift · 보관(park) · 기록이 모두 쓴다.

## 현상

시험 보호 게이트의 단위 시험이 실패했다. 기대값을 바꾼 시험 파일이 게이트를 지나갔다.

```
$ HARNESS_TEST_FILTER='dispute|acceptance_guard|settle_' bash tests/run.sh
    ✗ '시험 보호' 가 없다:
    ✗ 'tests/x.test.sh(−1줄)' 가 없다:
    ✗ 'feature dispute x --reason' 가 없다:
```

손으로 다시 했다. 커밋된 `tests/x.test.sh`(`grep -q "x = 2" src/x.js`)를 `x = 1` 로 바꾸고 바로 게이트를 돌렸다.

```
$ printf 'grep -q "x = 1" src/x.js\n' > tests/x.test.sh; bash …/bin/harness feature verify x
✅ verify x: 통과 → verified (다음: 독립 검증)
```

그런데 같은 저장소에서 `feature reset x` 뒤 다시 돌리면 막혔다.

```
⛔ verify x: 시험 보호 실패 → pending
인수 시험 파일의 기존 줄을 바꾸거나 지웠다: tests/x.test.sh(−1줄)
```

## 조사 과정

1. **가설: 시험 파일 찾기(`acceptance_files`)가 틀렸다.** 함수를 따로 불렀다. `tests/x.test.sh` 를 찾았고, `acceptance_edits` 도 `tests/x.test.sh	1` 을 냈다. 틀린 가설이다.
2. **가설: 처음 verify 만 다른 길로 간다.** 게이트 안에 디버그 줄을 넣고 새 저장소에서 처음부터 다시 했다. 이번에는 막혔다. 디버그 줄을 넣는 동안(`sed` · `cp`) 시간이 흘렀다는 것만 달랐다.
3. **가설: 시간 — git 의 racy 문제.** 시험 파일을 커밋하고 1초 안에 같은 크기로 고치면 stat(크기 · 수정 시각)이 같다.
   - 먼저 git 만으로 재현해 봤다: 커밋 → 같은 크기로 고침 → 인덱스를 `cp` 로 복사 → `git add -A` · `write-tree`. 세 번 모두 바뀐 것을 잡았다. 이 모양으로는 재현되지 않았다(틀린 가설 — 아래 원인에서 왜인지).
   - 하네스 흐름 그대로, `cp` 와 `cp -p`(수정 시각을 지킨다)만 바꿔 세 번씩 돌렸다.

```
== cp
file 1798306084 tests/x.test.sh
index 1798306084
⛔ verify x: 시험 보호 실패 → pending
file 1798306085 tests/x.test.sh
index 1798306085
✅ verify x: 통과 → verified (다음: 독립 검증)
file 1798306087 tests/x.test.sh
index 1798306087
✅ verify x: 통과 → verified (다음: 독립 검증)
== cp -p
file 1798306089 tests/x.test.sh
index 1798306088
⛔ verify x: 시험 보호 실패 → pending
file 1798306090 tests/x.test.sh
index 1798306090
⛔ verify x: 시험 보호 실패 → pending
file 1798306092 tests/x.test.sh
index 1798306091
⛔ verify x: 시험 보호 실패 → pending
```

`cp` 는 셋 가운데 둘을 놓쳤다. 놓친 둘은 시험 파일과 진짜 인덱스의 수정 시각이 같은 초였다. `cp -p` 는 셋 다 잡았다.

## 원인

git 문서(`Documentation/technical/racy-git.adoc`, Context7 로 확인)가 설명하는 보호가 사본에서 꺼졌다.

- git 은 stat 정보가 같으면 파일이 안 바뀐 것으로 본다. 같은 초에 같은 크기로 고치면 stat 이 같아 보일 수 있다("racily clean").
- 그래서 git 은 "파일의 `st_mtime` 이 인덱스 파일 자신의 시각과 같거나 더 늦으면" 내용까지 비교한다.
- `with_temp_index` 는 인덱스를 `cp` 로 복사했다. 사본의 수정 시각은 복사한 때(지금)가 된다. 진짜 인덱스에서는 "같은 초라 내용을 본다" 였던 항목이, 사본에서는 "인덱스보다 오래됐다" 로 보여 stat 만 믿었다.

git 만으로 한 재현이 잡힌 까닭: 커밋이 인덱스를 쓸 때 racily clean 항목의 크기를 0 으로 적는다(같은 문서의 둘째 보호). 그 뒤 인덱스를 다시 쓰는 일이 없으면 크기가 달라 잡힌다. 하네스 흐름은 그 사이 `feature add` 커밋 · `feature start` 가 인덱스를 다시 써서 항목이 "깨끗함" 으로 다시 적혔다고 본다 — 이 부분은 인덱스 내용을 열어 확인하지 못함.

그동안 드러나지 않은 까닭: 실제 루프에서 사람 · 에이전트가 파일을 고치는 것은 마지막 인덱스 쓰기보다 몇 초 뒤라 같은 초가 드물다. 같은 크기로 고쳐야 하는 것도 조건이다(`2` → `1` 같은 한 글자 기대값 바꾸기가 딱 그렇다). 시험은 모든 단계를 1초 안에 하므로 처음 드러났다.

## 해결

```diff
-  if [[ -f "$real" ]]; then cp "$real" "$index"; else rm -f "$index"; fi
+  if [[ -f "$real" ]]; then cp -p "$real" "$index"; else rm -f "$index"; fi
```

- **왜 `cp -p` 인가.** 사본이 진짜 인덱스와 같은 수정 시각을 가지면, git 이 진짜 인덱스에서 하던 racy 판단을 사본에서도 그대로 한다. stat 캐시(이 함수가 사본을 쓰는 까닭)는 그대로 살아 있다.
- **범위.** `with_temp_index` 한 곳이다. 게이트 · drift · 보관 · 기록이 모두 이 함수를 거쳐 함께 고쳐진다.
- **이식성.** `cp -p` 는 macOS · Linux · Git for Windows(bash) 모두 같은 뜻이다(POSIX `cp -p`: 수정 · 접근 시각과 모드를 지킨다).

## 버린 방법

| 방법 | 버린 까닭 |
|---|---|
| 사본 없이 빈 임시 인덱스에서 `git add -A` | 매번 모든 파일을 해시한다. 큰 저장소에서 게이트마다 느려진다(이 함수가 사본을 쓰는 원래 까닭) |
| `git update-index --really-refresh` 를 사본에 | 모든 항목을 다시 확인해 위와 같은 비용이다 |
| 사본에 `core.useNanosec`(나노초 비교) | git 문서상 시각 정밀도가 파일 시스템마다 달라 기본이 아니다. 1초 안의 수정도 나노초가 같을 수 있는 시스템이 있다 |
| 시험에서 `sleep 1` | 결함을 숨긴다. 실제 루프에서도 드물게 같은 일이 난다 |

## 확인

- 위 비교(같은 흐름, `cp` 셋 중 둘 놓침 → `cp -p` 셋 다 잡음).
- `tests/run.sh` 의 `test_acceptance_guard_blocks_edited_tests_but_allows_appending` 이 통과한다.
- 전체 시험을 작업 트리의 복사본에서 다시 돌렸다(2026-12-27). 다른 결과는 바뀌지 않았다.
  - `tests/run.sh`: 통과 385 · 실패 0. 골든 비교(`test_no_workspaces_outputs_are_unchanged`)도 포함이다.
  - 워크플로우 모의 실행 6개(`workflow-sim*.mjs`): 모두 통과.
  - `fuzz-ledger.mjs --seeds 40 --steps 20`: 80개 순서(ledger · commit 운용) × 20단계, 위반 없음.

## 배운 점

- 임시 인덱스 · 사본으로 git 상태를 다룰 때는 인덱스의 수정 시각도 상태의 일부다. 복사하면 `-p` 로 지킨다.
- "가끔만 놓친다" 면 먼저 시간(같은 초)과 크기(같은 크기 수정)를 의심한다. 디버그 줄을 넣어 고쳐지면 그 사이 흐른 시간을 의심한다.
