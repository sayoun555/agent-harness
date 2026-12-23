# 보고 D — 커밋 없는 운용의 기록·보관 (5건)

목차: [README](README.md)

적용 환경은 보고 A 와 같다([README](README.md) 표의 A~D 줄). 보고 A 의 반영(커밋 없는 운용, 566eb4b)을 쓴 뒤 나온 보고다.
이 보고는 처음부터 "원인" 칸이 있었다. 아래 "원인" 의 첫 줄이 그 원문이고, 뒤 줄은 코드에서 확인한 것이다.
근거는 커밋 메시지 · 지금 코드 · `tests/run.sh` · `docs/` 다. 찾지 못한 것은 "확인하지 못함" 으로 적었다.
반영 커밋: 432f8d2 "현장 보고 D"(2026-10-07). 시험은 `tests/run.sh` 의 "같은 트리의 기록·보관 (현장 보고 D)" 묶음에 있다.

## D1 — 범위 없는 기능의 보관이 다른 기능의 변경까지 가져갔다

**보고.** 범위 없는 기능 A 의 위험 판정이 B 의 변경까지 A 의 패치로 보관하고 트리에서 지웠다.

**원인.**
- 원문: 범위가 없으면 트리 전체를 그 기능의 것으로 봤다.
- 코드: 범위(claim)가 없는 기능은 작업 트리 전체를 자기 변경으로 본다(lib/record.sh "소유권" 주석). 위험 파일이면 `feature record` 가 승인 대기로 바꾸고 `set_aside_changes` 로 변경을 보관한 뒤 트리를 되돌린다(432f8d2 직전 commands/feature/record.sh). 범위가 없으니 B 의 변경도 A 의 패치에 담겼다.

**반영.** (432f8d2, `require_sole_owner` in lib/record.sh)
- 범위 없는 기능은, 같은 트리에 기록 전인 다른 기능이 있으면 verify · review · record · approve 가 아무것도 건드리지 않고 멈춘다.
- 기록 전인 다른 기능 = verified · reviewed, 또는 pending 이면서 이 트리에서 구현을 시작한 기능(`implementedUnder.mode` 가 isolated 가 아님). 지금은 `lib/features.sh` 의 `JQ_IN_FLIGHT` 다.
- 멈출 때 푸는 길을 알린다: `feature claim ID --files` 로 범위를 나누거나, 끊긴 기능이면 `feature reset`.
- 그 뒤 넓어진 곳: `feature ask` 도 같은 확인을 거친다(c98e6d9 — 원장 퍼즈가 찾았다). `feature park` 도 거친다(3722ba0).

**왜 이렇게 고쳤나.**
- 누구 변경인지 가를 수 없으면, 게이트 · 검증 · 기록 · 보관 모두 남의 변경까지 판정하거나 치운다. 그래서 아무것도 건드리지 않고 멈춘다(lib/record.sh 주석).
- 이게 없으면 한 기능의 위험 판정 · 보관이 남의 변경까지 트리에서 치우고, 다음 기능은 빈 트리로 통과한다(docs/ARCHITECTURE.md "소유권과 단계별 변경 해시"). D2 가 그 다음 장면이다.
- 남은 한계: 범위도 구현 프롬프트도 없이 손으로 두 기능을 동시에 만들면 게이트 전에는 누구 변경인지 모른다(docs/guide/limits.md).
- 버린 방법은 확인하지 못함.

**시험.** `test_unscoped_feature_stops_when_another_is_in_this_tree` — b 가 구현 중일 때 a 의 verify 가 exit 2, 아무 파일도 치우지 않고 보관본도 없다. `test_claimed_features_record_in_the_same_tree` · `test_ask_does_not_park_changes_of_another_feature`(c98e6d9). 커밋: 432f8d2.

## D2 — 변경이 보관돼 빈 트리가 된 기능이 passing 으로 기록됐다

**보고.** 보관 직후 B 가 빈 트리로 passing 이 됐다.

**원인.**
- 원문: 기록이 "검토 통과" 만 보고 변경이 그대로인지 보지 않았다.
- 코드: 432f8d2 전 `feature record` 는 `require_status reviewed` 만 확인하고 기록했다(commands/feature/record.sh). 게이트 · 검토가 본 변경을 원장에 남기는 필드(`verifiedChange` · `reviewedChange`)가 없어 비교할 것이 없었다.

**반영.** (432f8d2, lib/record.sh)
- verify 통과 때 `verifiedChange`, 검토 승인 때 `reviewedChange` 에 범위 안 변경의 해시를 남긴다. 해시는 기준 대비 패치를 `git hash-object` 로 잰 값이다.
- review 와 record 가 다시 재서 다르면 pending 으로 되돌린다. 사유: "게이트 후 변경됨" · "검토 후 변경됨".
- 기록할 변경이 비어 있으면(빈 blob 해시) 되돌린다. 사유: "기록할 변경이 없다 — 변경이 다른 기능에 보관됐거나 되돌려졌다".
- 같은 커밋에서 검증자의 대조표 파일 자리를 `.harness/verdicts/<ID>.json` 으로 정했다. 작업 트리에 두면 이 해시 확인에 걸렸다(found-by-harness.md).
- 그 뒤 예외 하나(9be678a, 보고 E): 한 번 기록된 기능이 drift · audit 로 다시 열렸으면 변경이 비는 것이 정상이라 기록한다. 처음 기록하는 기능의 빈 변경은 그대로 거부한다.

**왜 이렇게 고쳤나.**
- 게이트가 본 변경 = 검토한 변경 = 기록할 변경이어야 한다(docs/ARCHITECTURE.md).
- 검증자가 본 것과 다른 코드가 기록되면 검증이 뜻을 잃는다(docs/workflows/record.md).
- 버린 방법은 확인하지 못함.

**시험.** `test_review_reopens_when_tree_changed_after_gate` · `test_record_refuses_when_reviewed_change_is_gone` · `test_record_refuses_when_changed_after_review`. 예외 쪽은 `test_reopened_feature_records_reverification_without_new_change` · `test_never_recorded_feature_still_refuses_empty_change`(9be678a — 뒤에 지움, 아래 덧붙임). 커밋: 432f8d2.

**덧붙임(T23).** 빈 변경 거부는 이제 앞 단계(게이트 · 검토) 지문이 비어 있지 않을 때만 건다. 앞 단계도 빈 변경을 보고 통과시켰으면 기존 코드가 이미 요구를 채운 것으로 보고 기록한다 — 시작 코드가 이미 채운 기능을 거부해 루프가 멈췄다(docs/troubleshooting/T23). 이 항목이 막던 경우(변경을 본 뒤 사라짐)는 그대로 거부한다: `test_record_refuses_when_reviewed_change_is_gone` · `test_light_mode_refuses_change_gone_after_gate`.

## D3 — diff 가 길면 검증 프롬프트가 통째로 비었다

**보고.** diff 가 `maxDiffLines` 를 넘으면 검증 프롬프트가 비었다.

**원인.**
- 원문: `git diff | head` 에서 SIGPIPE + pipefail.
- 코드: 432f8d2 전 commands/review.sh 가 `print_change_diff … | head -n "$(cfg '.review.maxDiffLines')"` 였다(기본 800줄).
- head 가 먼저 끝나면 git 이 SIGPIPE 로 죽는다. 하네스 명령은 `set -euo pipefail` 로 돌아서 그 실패로 프롬프트 전체가 빈 채로 끝났다(review.sh 주석).

**반영.** (432f8d2)
- `print_limited_diff`(commands/review.sh): diff 를 임시 파일에 먼저 쓰고, 그 파일에서 `head` 로 자른다.
- 잘렸으면 "(diff N줄 중 M줄만 보였다. 나머지는 바뀐 파일을 직접 Read 한다)" 를 붙인다.
- `check` 의 같은 모양(`grep … | head -3`)은 `grep -m 3` 으로 바꿨다. grep 이 파일을 직접 읽어 파이프가 없다.

**왜 이렇게 고쳤나.**
- git 은 임시 파일에 끝까지 쓰고, head 는 그 파일을 읽는다. 둘 사이에 파이프가 없다.
- 잘린 사실을 알려 검증자가 나머지를 직접 읽게 했다.
- 같은 종류의 결함(파이프 끝의 소비자가 먼저 끝남)이 2026-12-03 10곳에서 다시 나왔다(보고 Z4, [트러블슈팅 T11](../troubleshooting/T11-early-exit-pipe-sigpipe.md)). 그때 하네스 코드 전체에서 그 모양을 찾는 시험을 더했다(8c31fb3).
- 버린 방법은 확인하지 못함.

**시험.** `test_review_prompt_survives_diff_larger_than_limit` — `maxDiffLines` 5 에 2만 줄 파일, 프롬프트에 대조표 항목과 "줄 중 5줄만 보였다". `test_no_early_exit_consumer_after_pipe`(8c31fb3, T11) — 파이프 끝에서 먼저 끝내는 소비자가 코드에 다시 생기지 않게. 커밋: 432f8d2.

## D4 — .harness 를 gitignore 한 저장소에서 ignore 경고가 반복됐다

**보고.** `.harness` 가 gitignore 된 저장소에서 ignore 경고가 반복됐다.

**원인.**
- 원문: git add 의 pathspec 에 ignore 경로가 이름으로 들어갔다.
- 코드: 432f8d2 전 현재 트리를 찍는 `snapshot_worktree`(lib/changes.sh)가 `git add -A -- . ':(exclude).harness'` 였다. 모든 변경 비교가 현재 트리를 찍는다(lib/changes.sh 머리 주석).

**반영.** (432f8d2)
```bash
# 전
git rm -r -q --cached --ignore-unmatch -- .harness >/dev/null
git add -A -- . "$HARNESS_PATHSPEC"     # ':(exclude).harness'
# 후
git add -A
git rm -r -q --cached --ignore-unmatch -- .harness >/dev/null
```
임시 인덱스 안에서 하므로 진짜 인덱스는 바뀌지 않는다(`with_temp_index`).

**왜 이렇게 고쳤나.**
- pathspec 으로 빼면 `.harness` 가 gitignore 대상인 저장소에서 git 이 "ignored 경로" 경고를 매번 낸다. 그래서 전체를 담은 뒤 인덱스에서 뺀다(lib/changes.sh 주석).
- `.harness` 는 하네스 자신의 상태라 비교 대상이 아니다(같은 파일 머리 주석).
- 버린 방법은 확인하지 못함.

**시험.** `test_gitignored_harness_dir_does_not_warn` — `.harness` 를 `.gitignore` 에 넣고 verify 출력에 "ignored" 가 없다. 커밋: 432f8d2.

## D5 — 커밋 없는 저장소에서 check 가 아무 파일도 보지 않고 통과했다

**보고.** 커밋 없는 저장소에서 `check` 가 아무 파일도 검사하지 않고 통과했다.

**원인.**
- 원문: staged · 추적 파일만 봤다.
- 코드: 432f8d2 전 commands/check.sh 의 대상은 인자가 없으면 `git diff --cached`(staged), `--all` 이면 `git ls-files`(추적 파일)였다. 커밋 없이 운용하면 새 파일은 staged 도 추적도 아니라 대상이 비었다.

**반영.** (432f8d2)
- 인자 없음: 기준(HEAD 또는 기준선) 대비 바뀐 파일(`changed_files`).
- `--staged`: staged 파일. pre-commit 훅이 이것을 쓴다(git-hooks/pre-commit).
- `--all`: 추적 + untracked(ignore 제외), `.harness` 는 뺀다.
- 단독 `review` 의 인자 없는 대상도 staged 에서 기준 대비 바뀐 파일로 바꿨다(같은 문제, found-by-harness.md).

**왜 이렇게 고쳤나.**
- 다른 명령과 같은 비교를 쓰게 했다. check.sh 주석: "기준(HEAD 또는 기준선) 대비 바뀐 파일 — 다른 명령과 같은 비교".
- 인자 없는 `check` 의 뜻이 바뀌었으므로, pre-commit 훅은 `check --staged` 를 불러 전처럼 staged 파일을 본다(432f8d2 의 git-hooks/pre-commit 변경).
- 버린 방법은 확인하지 못함.

**시험.** `test_check_sees_untracked_files_without_commits` — 커밋 0개, untracked stub 파일에서 `check` · `check --all` 은 exit 1, `check --staged` 는 exit 0. 커밋: 432f8d2.
