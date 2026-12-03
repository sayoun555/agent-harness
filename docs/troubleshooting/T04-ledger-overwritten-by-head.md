# T4. 임시 파일을 못 만들자, 원장의 실패 기록과 막힘 상태가 HEAD 의 옛 원장으로 덮였다

묶음: 샌드박스 루프 (loop.headless.sandbox, 2026-12) · 목차: [README](README.md) · 공통 배경 · 실험 환경 · 끝까지 돌린 결과: [sandbox-loop.md](sandbox-loop.md)

**배경.**
커밋 운용에서 기능이 막히면(blocked) 그 시도의 변경을 `harness/<id>` 브랜치에 보관한다. 그리고 작업 트리를 HEAD 로 되돌린다.
되돌리는 함수(`lib/park.sh` 의 `restore_clean_tree_keeping_ledger`)는 원장(`.harness/features.json`)을 되돌리면 안 된다. 그래서 원장을 임시 파일에 백업하고 `git reset --hard HEAD` · `git clean` 을 한 뒤 다시 쓴다.

**현상.** T3 의 루프가 끝난 뒤 원장은 이랬다.

```
{"status":"pending","attempts":0,"lastFailure":null}
```

그런데 trace 에는 게이트 실패 두 번과, 두 번째 실패로 막혀 변경을 브랜치에 보관한 기록이 있었다.

```
{"ts":"18:48:21","event":"verify","feature":"sub","result":"fail","status":"pending","step":"테스트 약화"}
{"ts":"18:48:45","event":"park","feature":"sub","kind":"blocked","ref":"harness/sub"}
{"ts":"18:48:45","event":"verify","feature":"sub","result":"fail","status":"blocked","step":"테스트 약화"}
```

루프가 끝날 때 커밋된 원장의 diff 는 보관 위치만 더해져 있었다.

```diff
       "status": "pending",
       "attempts": 0,
-      "repeats": 0
+      "repeats": 0,
+      "parked": { "kind": "branch", "ref": "harness/sub", "reason": "blocked" }
```

`harness/sub` 브랜치의 원장도 `pending · attempts 0 · lastFailure null` 이었다. 막힘 상태 · 시도 수 · 실패 사유가 모두 처음 상태로 돌아가 있었다.

**조사 과정.**
1. trace 로는 18:48:45 에 status 가 blocked 가 됐다. 원장은 그 뒤에 덮인 것이다. 그 사이에 원장을 쓰는 것은 보관(park)뿐이다.
2. `restore_clean_tree_keeping_ledger` 를 읽었다.
   ```bash
   backup="$(mktemp)"            # T3 — 샌드박스 안에서 실패, backup=""
   cp "$ledger" "$backup"        # 빈 경로라 실패 (확인하지 않음)
   git reset -q --hard HEAD      # 원장이 HEAD 의 옛 판(시도 0, 사유 없음)으로
   git clean -fdq
   cp "$backup" "$ledger"        # 빈 경로라 실패 — 되살리지 못함
   ```
   백업이 실패했는데 확인하지 않고 되돌렸다. 그 뒤 보관 함수가 보관 위치(`parked`)만 새로 적어 `reason: blocked` 만 남았다.
3. 재발 방지 시험을 먼저 썼다(`TMPDIR=/없는-폴더` 로 park). 고친 첫 판에서 이 시험이 실패했다.
   ```
   ✗ 기대 '{"status":"pending","implementedUnder":true}', 실제 '{"status":"pending","implementedUnder":false}' (원장도 그대로)
   ```
   되돌리기는 막았는데 진행 중 표시(`implementedUnder`)가 사라졌다. 두 번째 결함이다.
   보관 함수 `set_aside_changes`(`lib/record.sh`)가 보관을 시도하기 **전에** 진행 중 표시 · 범위를 지웠다. 보관이 실패해도 그 표시는 이미 사라져, 트리에 남은 변경의 주인을 알 수 없게 된다.

**원인.** 두 결함이 겹쳤다.
- 되돌릴 수 없는 동작(`git reset --hard`) 앞의 준비 단계(원장 백업)가 성공했는지 확인하지 않았다.
- 상태 표시(진행 중 · 범위)를 작업(보관)이 끝나기 전에 지웠다.

샌드박스와 상관없이 위험하다. 임시 폴더가 가득 차거나 권한이 없을 때도 같은 일이 생긴다. 그동안 임시 파일이 실패할 일이 없어 드러나지 않았다.

**해결.**
- 백업이 안 되면 되돌리지 않고 멈춘다(종료 코드 3, "변경은 그대로 있다").
  ```bash
  # 후 (lib/park.sh)
  backup="$(temp_file)" && cp "$ledger" "$backup" \
    || die "$EXIT_CONFIG" "원장을 임시 파일로 옮기지 못해 작업 트리를 되돌리지 않았다(TMPDIR=${TMPDIR:-}) — 변경은 그대로 있다"
  git reset -q --hard HEAD
  ```
- 보관 함수는 보관이 끝난 **뒤에** 진행 중 표시 · 범위를 지운다. 보관(`park_changes` · `park_as_patch`)이 실패하면 멈춘다.
  ```bash
  # 전 (lib/record.sh set_aside_changes)
  set_feature_fields "$id" '{"implementedUnder": null, "scope": null}'
  ref="$(park_changes "$id" …)"
  # 후
  ref="$(park_changes "$id" …)" || die "$EXIT_CONFIG" "$id 의 변경을 보관하지 못했다 — 트리 · 원장을 그대로 두었다"
  set_feature_fields "$id" '{"implementedUnder": null, "scope": null}'
  ```
- 패치 보관(`park_as_patch`)은 패치를 못 만들면 되돌리지 않고 1을 돌려준다.
- 임시 인덱스(`with_temp_index`, `lib/changes.sh`)도 못 만들면 멈춘다. `GIT_INDEX_FILE` 이 빈 문자열이면 git 이 진짜 인덱스를 써서 사람의 스테이징을 건드리기 때문이다.

**버린 방법.**

| 방법 | 버린 이유 |
|---|---|
| 원장을 임시 파일 대신 `.harness/` 안에 백업 | `git clean -fdq` 같은 정리 단계가 바뀔 때마다 그 백업이 지워지지 않는지 따로 챙겨야 한다. 실패를 확인해 되돌리기 전에 멈추는 쪽이 경로가 짧다 |
| `git stash` 로 원장만 빼 두기 | stash 는 사람도 쓰는 공용 스택이다. 루프가 끊기면 하네스의 stash 가 사람의 것과 섞여 남는다 |
| 덮인 원장을 trace 로 다시 계산하기 | trace 는 기록이지 원본이 아니다. 원장이 진실이어야 하는 구조(시도 한도 · 반복 감지)가 깨진다 |

**확인.**
- `test_park_does_not_reset_without_ledger_backup`: `TMPDIR` 이 없는 폴더면 park 가 종료 코드 3 으로 멈추고, 트리의 변경 · 원장의 진행 중 표시가 그대로 남는다.
- park · 판단 요청 · 막힘 관련 기존 시험이 그대로 통과했다.

**배운 점.**
- `reset --hard` · `clean` 처럼 되돌릴 수 없는 동작 앞의 준비 단계는 반드시 성공을 확인한다.
- 상태 표시는 작업이 끝난 뒤에 지운다. 실패하면 표시가 남아 있어야 사람(이나 다음 실행)이 이어받는다.
- 재발 방지 시험을 먼저 쓰면 고친 것 옆의 결함(이번의 순서 문제)이 같이 드러난다.
