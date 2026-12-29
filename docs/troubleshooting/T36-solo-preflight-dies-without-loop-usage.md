# T36. 단독 모드의 사전 점검이 loop-usage 가 없는 trace 에서 말없이 죽었다

## 배경

0.3.33 의 문맥 예산([design/context-budget.md](../design/context-budget.md))은 지난 실행의 `loop-usage`(trace 의 워커별 사용량)에서 기능당 문맥을 읽어 단독 모드의 묶음 크기를 정한다.
- `lib/features.sh:feature_context_samples` · `review_context_samples` 가 trace 에서 `loop-usage` 줄을 `grep` 으로 고른다.
- 사전 점검(`commands/feature/prepare.sh:check_mode_config`)은 단독 모드면 묶음 크기 줄과, 숫자로 고정한 묶음이 예산을 넘는지를 알린다.

계획 점검 A/B(research 22) 뒤 grid 전체 실행을 0.3.35 로 돌리던 중이었다.

## 현상

```
12-29 21:11 시작 grid 0.3.35
12-29 21:26 끝 grid 0.3.35 → {"minutes":10.4,"killedAtCap":false,"passed":0,"tasks":20}
```

루프 기록 셋이 모두 한 줄이었다.

```
harness: 사전 점검 실패 — 모델을 부르지 않았다
```

`feature preflight` 를 손으로 돌려도 아무 출력 없이 종료 1 이었다.

## 조사 과정

1. **가설: 사전 점검이 문제를 찾았다.** `--json` 도, 글 출력도 비어 있었다. 문제 목록을 낸 것이 아니라 도중에 죽었다.
2. **추적(`HARNESS_TRACE=feature`).** 마지막 줄들:
   ```
   ++ grep '"event":"loop-usage"' …/work/.harness/trace.jsonl
   ++ jq -r 'select(.available == true) | .workers[]? …'
   ++ tail -n 20
   + p75=
   ```
   `p75` 를 대입한 직후 끝났다.
3. **원인 확인.** 그 trace 에는 계획이 남긴 사건만 있고 `loop-usage` 는 없었다. `grep` 이 "찾지 못함" 으로 1 을 낸다. 하네스는 `set -euo pipefail` 이라 파이프 전체가 1 이 되고, 본 셸의 대입(`p75="$(feature_context_p75)"`)에서 스크립트가 끝났다.
4. **왜 다른 곳은 지나갔나.** 현장 다섯 곳(경량 · 표준)은 사전 점검이 돌았다. 같은 함수를 부르는 `review_chunk` · `solo_batch` 는 명령 치환(`$(…)`) 안에서 돌고, 명령 치환 안은 `set -e` 를 물려받지 않는다(bash 기본). 죽는 것은 단독 모드에서 `check_mode_config` 가 본 셸에서 대입하는 한 줄뿐이었다.

## 원인

- `grep` 이 고를 줄이 없을 때 1 을 내는 것을 받지 않았다. pipefail 아래에서 그 1 이 파이프 끝까지 올라갔다.
- 영향: 단독 모드이고, trace 는 있는데 `loop-usage` 가 아직 없는 프로젝트 — 단독을 처음 켠 거의 모든 프로젝트의 첫 루프가 시작하지 못한다. 0.3.33 부터.
- 그동안 드러나지 않은 이유:
  - 시험(`test_solo_batch_follows_measured_context`)의 첫 사전 점검은 trace 파일이 아예 없을 때라 `[[ -f ]] || return 0` 으로 빠졌다.
  - jotai 측정(research 21)은 고정 5 쪽 사전 점검 때 trace 가 없었고, auto 쪽은 넣은 기록(`loop-usage`)이 있었다.
  - 현장은 단독 모드를 쓰지 않는다.

## 해결

```
before: grep '"event":"loop-usage"' "$file" 2>/dev/null | jq …
after:  { grep '"event":"loop-usage"' "$file" 2>/dev/null || true; } | jq …
```

- 두 함수(`feature_context_samples` · `review_context_samples`) 모두. 고를 줄이 없으면 표본이 비고, 묶음은 1 · 나누기는 0 이 된다(설계대로).
- 왜 부르는 쪽이 아니라 여기서: 표본 함수가 "없음" 을 정상으로 돌려주는 것이 맞다. 부르는 곳마다 `|| true` 를 붙이면 다음에 부르는 곳이 또 빠뜨린다.
- 시험: 첫 사전 점검 앞에 trace 에 다른 사건 한 줄을 넣었다. 고치기 전에는 그 시험이 떨어지고(`통과 0 · 실패 1`), 고친 뒤에는 통과한다.

## 버린 방법

| 방법 | 버린 이유 |
|---|---|
| `check_mode_config` 의 대입에만 `|| true` | 같은 표본 함수를 부르는 다른 곳이 본 셸로 옮겨지면 다시 죽는다 |
| `set -e` 를 그 함수에서 끄기 | 다른 실패까지 숨긴다 |
| `grep -c` 로 먼저 세고 부르기 | 한 번 더 읽고, 같은 함정(0 이면 1)이 있다 |

## 확인

- `test_solo_batch_follows_measured_context` — trace 에 `edit` 한 줄만 있을 때 사전 점검 `ok: true` · `soloBatch: 1`. 고치기 전 실패, 고친 뒤 통과. 단독 · 모드 관련 39개 통과.
- 0/20 이 났던 grid 작업 폴더에서 고친 판으로 사전 점검: `{"ok":true,"soloBatch":1,"problems":0}`.

## 배운 점

- `set -e · pipefail` 셸에서 `grep` 으로 고르는 파이프는 "없음" 이 실패가 된다. 고를 것이 없을 수 있는 `grep` 은 늘 `|| true` 로 감싼다.
- 시험의 "기록이 없다" 는 두 가지다: 파일이 없다 · 파일은 있는데 그 줄이 없다. 둘 다 본다.
- 효과 측정에서 0 점이 나오면 점수보다 먼저 루프가 돌았는지(루프 기록) 본다.
