# T17. 보관(park)이 옮긴 파일을 반만 되돌려 통과 기능 74개가 회귀로 열렸다

묶음: 현장 보고 AA7(2026-12-08, 0.3.19 경량 모드) · 목차: [README](README.md)

**배경.** 커밋 없이 운용하면(`loop.autoCommit: false`) 위험 파일을 바꾼 기능은 기록 때 승인 대기가 되고, 그 변경을 패치(`.harness/parked/ID.patch`)로 보관한 뒤 트리를 기준선으로 되돌린다(`lib/record.sh:park_as_patch` → `lib/changes.sh:restore_from_base`). 승인하면 패치를 다시 적용한다.

**현상.** 현장 원문(요지).
```
- 기능이 서버 클래스 하나를 한 패키지 폴더에서 다른 패키지 폴더로 옮겼다(보관본에 rename from/to).
  verify 통과 뒤 awaiting-approval 로 park.
- park 뒤 트리: 옛 파일은 지워진 채( D <옛 폴더>/<클래스>.java), 새 폴더는 추적 안 된 채로 남았다.
- 같은 실행의 끝 점검(audit)이 통과 기능 74개를 모두 regressed 로 열었다.
- feature approve → "보관한 변경을 지금 트리에 적용하다 충돌했다 … <클래스>.java: No such file or directory"
```
(현장 파일 · 기능 이름은 가렸다.)
하네스 쪽 재현(커밋 없는 운용, 파일 하나를 옮기고 위험 파일로 지정):
```
--- after park:
 D src/old/A.java
?? src/shared/A.java
--- patch:
diff --git a/src/old/A.java b/src/shared/A.java
rename from src/old/A.java
rename to src/shared/A.java
```

**조사 과정.**
- 가설 1: 구현 중 `harness rm` 으로 지운 원본이 기준선에서도 빠졌다 → 재현은 `harness rm` 없이 `mv` 만으로 같은 증상이 나 아니다.
- 가설 2: 되돌릴 파일을 고르는 diff 가 옮김을 놓친다 → `restore_from_base` 는 새 파일을 `--diff-filter=A`, 고치거나 지운 파일을 `--diff-filter=MDT` 로 고른다. git 은 기본으로 이름 변경을 감지해(`diff.renames`, git 2.9 부터 기본 켜짐) 옮긴 파일을 `R` 한 줄로 낸다. `R` 은 A 에도 D 에도 들지 않는다 — 옛 경로는 되살리지 않고 새 경로는 지우지 않는다. 재현과 일치한다.
- 같은 모양을 찾았다. `diff_trees` 는 모든 비교가 거치는 함수인데 이름 변경 감지를 끄지 않았다. 몇 곳(`lib/workspaces.sh` 의 워크스페이스 판정, `commands/feature/human.sh`)은 이미 `--no-renames` 를 따로 붙이고 있었다 — 같은 문제를 자리마다 막아 온 흔적이다. 커밋 전 check(`check --staged`)의 `--diff-filter=ACM` 도 옮긴 파일(R)을 빼고 검사했다.

**원인.** 비교 함수가 git 의 이름 변경 감지를 그대로 써서, 파일 이름 목록으로 고르는 곳(A · D · M 필터)이 옮긴 파일을 놓쳤다. 옮김이 드문 데다, 그동안의 보관은 대부분 파일을 고치거나 새로 만든 기능이라 드러나지 않았다.
74개가 열린 것은 그다음 일이다. 반만 되돌린 트리(옛 클래스가 없고 새 클래스는 남음)는 서버가 컴파일되지 않아, 끝 점검이 돌린 acceptance 가 모두 실패했고 끝 점검은 실패한 기능을 하나하나 다시 열었다.

**해결.**
1. `diff_trees` 가 늘 `--no-renames` 를 붙인다. 옮긴 파일은 옛 경로 D + 새 경로 A 로 나와 필터가 둘 다 잡는다. 사용자의 git 설정과도 상관없어진다. 따로 붙이던 곳은 지웠다.
   - 검증자에게 보이는 diff(`commands/review.sh`)만 `-M` 을 준다 — 옮김을 짧게 보여 diff 한도(`review.maxDiffLines`)를 아낀다. git 은 뒤에 온 옵션을 따른다.
   - `check --staged` 도 `--no-renames` 로 새 경로를 검사한다.
2. 보관이 되돌린 뒤 범위 안이 기준과 같은지 확인한다(`park_as_patch`). 다르면 보관본은 두고, 남은 경로를 알리고 멈춘다. 반만 되돌린 트리로 drift · audit 이 돌지 않게 하는 안전망이다 — 다른 이유로 되돌리지 못해도 같은 사고가 나지 않는다.
3. 새 파일을 지워 비게 된 폴더도 지운다(`rmdir -p`, 비지 않은 폴더에서 멈춘다).
4. 끝 점검은 실패를 먼저 모으고, `loop.auditReopenLimit`(기본 5)보다 많으면 다시 열지 않는다. trace · 보고서 · 루프 결과(`auditSuspect`)에 "트리 · 환경 문제로 보인다" 와 첫 실패를 남긴다.

```bash
# 고치기 전 (lib/changes.sh)
git diff $options "$base" "$current" -- "$@" "$HARNESS_PATHSPEC"
# 고친 뒤
git diff --no-renames $options "$base" "$current" -- "$@" "$HARNESS_PATHSPEC"
```

해결 안의 선택:
- **필터가 아니라 비교 함수에서 끈 이유:** 이름 목록을 쓰는 곳이 여럿이다(되돌리기 · 바뀐 파일 · 지운 파일 · 워크스페이스 · 사람 작업). 자리마다 붙이면 다음에 쓰는 곳이 또 빠뜨린다.
- **패치도 rename 대신 지움 + 추가가 되는 것:** 옮긴 파일 내용이 패치에 두 번(지움 · 추가) 실린다. `git apply` 는 둘 다 같은 결과다. 이미 만든 rename 패치도 그대로 적용된다. 변경 지문(`verifiedChange`)은 패치의 해시라, 올리기 전에 검증한 기능 가운데 파일을 옮긴 기능은 한 번 "변경됨" 으로 다시 열릴 수 있다.
- **한도 5:** 실측으로 정하지 않았다. 반만 되돌린 보관 한 번이 74개를 열었다(AA7). 같은 운행에서 테스트 DB 가 앞서 간 일로 3개가 열렸다(AA2). 기능 하나의 변경이 다른 기능 여러 개의 acceptance 를 한꺼번에 깨는 일은 드물다고 보고, 그 사이에서 골랐다. 프로젝트가 바꾼다(0 이면 끔).
- **넘으면 하나도 열지 않는 이유:** 일부만 열면 무엇이 진짜 회귀인지 섞인다. 사람이 원인을 고친 뒤 audit 을 다시 돌리면 그때 남는 것이 회귀다.

**버린 방법.**

| 방법 | 버린 이유 |
|---|---|
| `restore_from_base` 의 필터에만 `R` 을 더한다 | R 은 새 경로 한 줄이라 옛 경로를 되살리지 못한다. 다른 이름 목록 자리도 그대로 남는다 |
| 보관을 늘 `git stash` 로 | 범위(claim)가 있는 보관은 그 경로만 치워야 한다 — stash 는 트리 전체다 |
| audit 앞에서 컴파일을 한 번 돌린다 | 컴파일이 되는 고장(테스트 DB 상태 · 남은 설정 파일)은 못 잡는다. 한꺼번에 깨짐을 보는 쪽이 원인을 가리지 않는다 |
| 한꺼번에 깨지면 기능을 열되 "의심" 으로 표시 | 열린 기능은 루프가 다시 구현한다 — 74개면 사용량을 다 쓴다(현장이 실제로 셸 반복으로 되돌려야 했다) |

**확인.**
- `test_park_restores_moved_file_in_ledger_mode` · `test_park_restores_moved_file_in_commit_mode`
- `test_park_stops_when_tree_is_not_restored`(되돌리지 못한 파일이 있으면 보관본을 두고 멈춤)
- `test_audit_does_not_reopen_mass_failures`
- `test_check_staged_covers_renamed_files`
- `--no-renames` 를 잠시 빼면 앞의 보관 시험과 check 시험이 실패한다(옛 경로가 안 되살아나고 빈 폴더가 남음, 옮긴 파일의 비밀값이 통과).
- 처음 쓴 check 시험은 고침 없이도 통과했다. 파일이 5줄이라 git 이 이름 변경으로 보지 않았다(유사도 50% 미만 → A + D). 31줄로 늘려 `R` 이 나오는 것을 시험 안에서 먼저 확인하게 했다.

**배운 점.** git 의 이름 목록(`--name-only` · `--diff-filter`)을 쓰면 이름 변경 감지부터 의심한다. 기본값이 켜져 있고 사용자 설정으로 바뀐다. 보관 · 되돌리기처럼 트리를 바꾸는 단계는 끝난 뒤 결과를 확인한다 — 다음 단계가 망가진 트리를 기정사실로 받는다.
