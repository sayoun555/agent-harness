# T11. 큰 결정 표에서 design check 가 아무 출력 없이 exit 141 로 끝났다

묶음: 현장 보고 Z4 (2026-12-03) · 목차: [README](README.md)

**배경.**
`design check` 는 설계 묶음의 기능 파일마다 공통 결정을 README 결정 표와 대조한다(`check_shared_decisions`, `lib/design.sh`).
결정 ID 마다 README 표에서 그 행을 찾는데, 표 칸을 뽑는 `table_cells`(sed · tr 파이프)의 출력을 awk 가 받아 첫 행에서 `exit` 했다.
하네스의 모든 명령은 `set -euo pipefail` 로 돈다. 파이프의 어느 단계든 실패하면 파이프 전체가 실패하고, 실패한 대입문은 명령을 끝낸다.

**현상.**
현장이 큰 설계를 묶음 형식으로 옮기며 `design check` 를 8번 돌렸다. 모두 아무 출력 없이 exit 141 이었다.
- README 결정 표는 47,594바이트였고, 이유 열을 빼도 29,211바이트였다.
- 표가 9,987바이트인 다른 묶음은 통과했다.

하네스 시험 저장소에서 결정 표를 65KB 넘게 키워 같은 증상을 만들었다(고치기 전):
```
    ✗ 기대 '0', 실제 '141' (큰 결정 표에서도 검사가 끝까지 돈다: )
    ✗ 'calc-sub.md: 결정 D2 가 README 와 다르다' 가 없다:
```

**조사 과정.**
1. 현장의 가설: awk 의 `exit` 로 앞 단계가 SIGPIPE 를 받는다. 코드(`lib/design.sh:629`)가 그 모양이었다.
   ```bash
   row="$(table_cells "$index" "설계 결정" | awk -F"$CELL" -v id="$id" '... { print; exit }')"
   ```
   - 141 은 128 + 13(SIGPIPE)이다.
   - 출력이 파이프 버퍼에 다 들어가면 앞 단계는 awk 가 끝나기 전에 쓰기를 마쳐 신호를 받지 않는다. 표가 작은 묶음이 통과한 까닭이다.
   - 정확히 몇 바이트부터인지(기계 · OS 의 파이프 버퍼 크기)는 확인하지 못했다. 시험은 넉넉히 65,536바이트를 넘겨 만든다.
2. 같은 모양이 더 있는지 하네스 코드 전체에서 찾았다. 파이프 끝에서 먼저 끝내는 소비자는 `head`, `grep -q`, `grep -m`, awk 의 `exit` 이다. 9곳이 더 나왔다.

| 곳 | 소비자 | 앞 단계가 커지면 |
|---|---|---|
| `lib/detect.sh` `project_has_file` | `find … \| grep -q .` | 찾은 파일이 많으면 "없다" 로 뒤집힌다(빌드 파일 감지) |
| `commands/init.sh` 애드온 감지 | `find *.tf … \| grep -q .` | `.tf` 가 많은 저장소에서 terraform 애드온이 붙지 않는다 |
| `commands/loop.sh` 마지막 로그 | `ls -t … \| head -n 1` | 로그가 많으면 대입문이 실패해 `loop status` 가 끝난다 |
| `lib/design.sh` `has_column` · 앞 기능 검사 · `baseline_row` | `grep -q` · `grep -m 1` | 표가 크면 열 · 행이 "없다" 로 뒤집힌다 |
| `commands/criteria.sh` 세 곳 | `grep -qxF` | 기준 목록이 크면 "없는 기준" 으로 뒤집힌다 |
| `lib/detect.sh` `uproject_file` · `lib/sandbox.sh` env 명령 | `head -n 1` | 출력이 크면 대입문 실패(sandbox 쪽은 `\|\| true` 로 가려져 있었다) |

**원인.**
`pipefail` 아래에서 파이프 끝의 소비자가 입력을 다 읽기 전에 끝나면, 앞 단계가 SIGPIPE 로 죽고 그 실패가 파이프의 결과가 된다.
- 결과가 대입문이면 명령이 끝난다.
- 결과가 조건이면 참 · 거짓이 뒤집힌다.

그동안 드러나지 않은 이유: 시험 저장소의 표 · 파일 목록이 모두 작았다. 입력이 파이프 버퍼보다 커야만 터진다.

**해결.** 소비자가 입력을 끝까지 읽게 바꿨다. 쓰임새마다 방법이 다르다.
1. 하나만 고를 때 — 끝까지 읽되 하나만 출력한다.
   ```bash
   # 전
   awk '... { print; exit }'          ls -t … | head -n 1
   # 후
   awk '!found && ... { print; found = 1 }'   ls -t … | awk 'NR == 1'
   ```
   왜: 출력은 같고, 앞 단계는 끝까지 쓰고 정상 종료한다. 결정 표 대조의 비용은 표 한 번 읽기 그대로다.
2. 있는지만 볼 때 — 출력을 먼저 받고 그다음에 검사한다.
   ```bash
   # 전
   find … -print 2>/dev/null | grep -q .
   table_rows … | cut -f1 | grep -qxF -- "$dep"
   # 후
   [[ -n "$(find … -print 2>/dev/null)" ]]
   grep -qxF -- "$dep" <<<"$(table_rows … | cut -f1)"
   ```
   왜: 명령 치환은 끝까지 읽는다. `[[ -n ]]` 은 find 가 읽지 못한 폴더 때문에 0 이 아닌 값으로 끝나도 "찾은 것이 있는가" 만 본다. 예전의 `find | grep -q` 는 그 경우에도 pipefail 로 "없다" 가 됐다.
3. 다시 생기지 않게 `test_no_early_exit_consumer_after_pipe` 를 더했다. 하네스 코드에서 파이프 뒤의 `head` · `grep -q/-m` · awk `exit`(END 블록 밖)를 찾아 실패시킨다.
   - 대상 폴더: lib · commands · bin · hooks · git-hooks · guard · adapters · install.sh.
   - 왜 정적 검사인가: 이 결함은 입력이 클 때만 터져서, 기능 시험으로는 자리마다 큰 입력을 만들어야 잡힌다.

**버린 방법.**

| 방법 | 버린 이유 |
|---|---|
| 그 자리에서만 `set +o pipefail` | 앞 단계의 진짜 실패(파일을 못 읽음 등)까지 가린다. pipefail 을 켠 까닭이 사라진다 |
| `\|\| true` 를 붙인다 | 조건으로 쓰는 곳은 결과가 여전히 뒤집힌다. 대입문은 살지만 오류를 숨긴다(sandbox 쪽이 이미 이 모양이었다) |
| SIGPIPE 를 무시하게(`trap '' PIPE`) | 앞 단계가 신호 대신 쓰기 오류(EPIPE)로 0 이 아닌 값을 낸다 — 같은 문제가 남고 오류 줄까지 섞인다 |
| 보고된 한 줄만 고친다 | 같은 모양 9곳이 큰 입력을 만나면 같은 식으로 터진다 |

**확인.**
- `test_design_check_reads_large_decision_tables`: 결정 표를 65,536바이트 넘게 만든다. 고치기 전 exit 141 → 고친 뒤 0 이고, 결정을 바꾸면 대조도 그대로 걸린다.
- `test_no_early_exit_consumer_after_pipe`: 통과(남은 곳 0).
- 전체 시험.

**배운 점.** `pipefail` 스크립트에서 입력을 다 읽지 않는 소비자는 입력 크기에 비례해 터지는 시한폭탄이다. 표 · 목록을 읽는 함수에는 큰 입력 시험을 하나씩 둔다. 증상이 "출력 없이 141" 이면 먼저 파이프 끝을 본다.
