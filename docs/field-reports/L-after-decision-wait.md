# 보고 L — 판단 대기를 풀고 나서 (2건)

목차: [README](README.md)

보고 J · K 와 같은 모노레포 현장이다(docs/guide/limits.md 의 "보고 I~N · Q"). 그때 현장의 하네스는 0.3.2 였다(L1 의 확인).
항목마다 보고 · 확인 · 원인 · 반영 · 왜 · 시험 순서로 적는다.
근거는 커밋 메시지 · diff · 지금 코드의 주석 · 시험이다. 근거를 찾지 못한 것은 "확인하지 못함" 으로 적었다.

## L1 — 판단 대기로 보관한 변경이 결정 뒤에도 되살아나지 않았다

**보고.**
- 판단 대기로 보관한 변경이 있었다.
- 사람은 "조사용 파일만 빼고 나머지는 보관본대로" 로 결정했다.
- 그런데 다음 시도가 보관본을 되살리지 않았다.

**확인.**
- 맞음 — 판단 대기 때 보관한 변경은 결정 뒤에도 되살아나지 않았다. 다음 시도가 처음부터 만들었다.
- 0.3.2 의 구현 프롬프트는 보관본을 "참고만, 되살리지 않는다" 고 적었다. 결정과 어긋났다(하네스 세션의 실수).

**원인.**
- 원장의 보관 기록 `parked` 에는 `{kind, ref}` 만 있었다. 왜 보관했는지(판단 대기 · 막힘 · 사람 park)가 없어 가를 수 없었다(9d2beec 의 diff).
- 구현 프롬프트(`feature_brief_block`, lib/prompts.sh)는 보관본이 있으면 이유와 상관없이 같은 문장을 넣었다.
  - "반려 사유를 고친 구조로 다시 만든다. 보관본은 참고만 한다(그대로 되살리지 않는다)."
- 결정을 받은 뒤 보관본을 트리에 되살리는 단계가 없었다.

**반영.** 9d2beec (플러그인 0.3.3)
- 보관할 때 이유를 `parked.reason` 에 남긴다: `needs-decision` · `blocked` · `awaiting-approval` · `parked`.
- 예전 원장(이유 없음)은 trace 의 마지막 `park` 사건으로 이유를 본다(`parked_reason`, lib/features.sh).
- 판단 대기의 보관본은 구현을 시작할 때(`feature start`) 지금 트리에 되살린다(`resume_after_decision`, lib/prompts.sh).
  - 되살리면 보관본의 경로를 범위로 잡고 보관본을 지운다. trace 에 `resume` 이 남는다.
  - 프롬프트 맨 위에 "되살렸다 — 결정에 맞춰 이어서 고친다, 처음부터 다시 만들지 않는다" 를 붙인다.
- 충돌하면 보관본을 그대로 두고 프롬프트 맨 위에 알린다.
- 막힘 · 사람 park 의 보관본은 되살리지 않는다(프롬프트에 참고로만 알린다).
- 격리(워크트리) 구현에서는 되살리지 않는다. 보관본이 그 워크트리에 없다.
- 그 뒤 보고 N2(9edeb2a)에서 끊긴 실행의 보관본(`interrupted`)도 같은 방식으로 되살린다.

**왜 이렇게 고쳤나.**
- 되살리는 이유: 결정은 보통 보관한 변경의 일부에 관한 것이고, 나머지 작업은 그대로 유효하다(lib/prompts.sh 주석).
- 결정 직후(`feature decide`)가 아니라 구현을 시작할 때 되살리는 이유: 사람이 결정하는 동안 루프가 이 트리에서 다른 기능을 구현하고 있을 수 있다(같은 주석, docs/guide/loop.md).
- 이유를 원장에 남긴 쓰임: `resume_after_decision` 이 이 값으로 판단 대기의 보관본만 고른다.
- 막힘 · 사람 park 를 되살리지 않는 이유는 기록에 없다(확인하지 못함). 사람 park 는 반려된 시도를 치우는 데 쓴다(보고 J18).

**시험.**
- `test_decided_feature_resumes_parked_changes_when_started`
- `test_decided_feature_keeps_parked_changes_when_they_conflict`
- `test_parked_by_hand_is_not_resumed`
- `test_decided_feature_resumes_from_branch_in_commit_mode`
- 커밋 9d2beec.

## L2 — 구현자가 파일을 지울 수 없어 조사용 파일이 남았다

**보고.**
- 구현자가 파일을 지울 수 없다.
- 그래서 조사용 파일이 저장소에 남는다.
- 현장은 프로젝트 기준 P14(조사용 파일을 만들지 않는다)로 막았다.
- 현장은 `harness rm` 을 제안했다.

**확인.**
- 맞음.
- 원인은 하네스가 아니라 사용자 설정의 `ask` 규칙(`Bash(rm *)` · `git clean` · `find -delete` …)이다.
- Claude Code 는 deny → ask → allow 순으로 보고, 설정 범위를 가리지 않는다.
- 그래서 프로젝트 · CLI 의 허용으로는 풀리지 않는다.
- headless 에서는 물을 사람이 없어 거부된다.

**원인.**
- 확인 칸과 같다. 사용자 설정의 확인 규칙이 루프의 구현자에게도 걸린다.
- 샌드박스를 켜도 같다. 뒤에 따로 실험했다([T2](../troubleshooting/T02-ask-rules-inside-sandbox.md)).
  - `rm ./to-delete.txt` → "Claude requested permissions to use Bash, but you haven't granted it yet." 파일은 남았다.

**반영.** 299440e (플러그인 0.3.4)
- 처음 기록은 결정 대기였다. `harness rm` 은 사용자가 일부러 둔 안전장치를 하네스 명령 이름으로 돌아가는 것이라, 저장소 주인이 정한다고 적었다.
- 저장소 주인이 정했다: `harness rm 경로...`(commands/rm.sh).
- 지우지 않고 `.harness/runs/removed/<시각>-<프로세스 번호>/` 로 옮긴다. 되살리기는 `mv`.
- trace 에 `rm` 사건이 남는다.
- 프로젝트 밖 · `.git` · `.harness` 아래 · 없는 경로는 거부한다.
- 하나라도 거부되면 아무것도 옮기지 않는다(먼저 모두 확인한다).
- 구현 지시문에 "`rm` 대신 `.harness/bin/harness rm 경로` 를 쓴다" 한 줄을 넣었다.

**왜 이렇게 고쳤나.**
- 안전장치를 비켜 가는 것이지만, 그 장치가 막으려는 "되살릴 수 없는 삭제" 는 생기지 않는다(옮겨 둔다).
- 테스트 파일을 지우면 테스트 약화 감시가 게이트에서 그대로 잡는다(commands/rm.sh 주석).
- 옮길 곳을 `.harness/runs/` 아래로 둔 이유: 무시 목록이라 옮긴 것이 변경으로 잡히지 않는다(commands/rm.sh 주석).
- 폴더 이름에 프로세스 번호를 붙인 이유: 같은 초에 두 번 지워도 겹치지 않게(commands/rm.sh 주석).
- 버린 방법(T2 에 적은 것):
  - `--settings` 로 `Bash(rm *)` 허용을 넘기기: ask 가 allow 보다 먼저라 효과가 없다. 효과가 있어도 사용자의 안전 규칙을 하네스가 덮어쓰는 것이다.
  - 사용자의 ask 규칙을 지우라고 안내하기: 대화 세션에도 걸리는 사용자 전체 설정이다. 루프 하나를 위해 바꿀 것이 아니다.
- 남은 한계: 사용자 확인 규칙을 비켜 간다. 옮겨 두는 것이 그 대가다(docs/guide/limits.md).

**시험.**
- `test_harness_rm_moves_files_aside_and_refuses_unsafe_paths` — 옮겨 두고 되살릴 수 있다, 옮긴 곳은 변경이 아니다, 안 되는 경로가 하나라도 있으면 아무것도 옮기지 않는다, 구현 지시문의 한 줄.
- 커밋 299440e.
