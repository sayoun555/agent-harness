# 보고 E — 진행 중인 기능과 루프의 반복 (9건)

목차: [README](README.md)

적용 환경은 README 의 표에 있다(커밋 없이 운용 · 순차 루프 · 다른 저장소에서 연 세션).
E1~E6 은 46c368f, E7~E9 는 9be678a · 1a0cccf 에서 고쳤다.
고친 뒤 실제 루프에서 다시 돌려 보지는 않았다. 시험과 시뮬레이션으로만 확인했다([남은 한계](limits.md)).

## E1 — 기록 전인 기능의 변경이 통과한 기능을 drift 로 다시 열었다

**보고.**
- 기록 전인 기능 A 의 변경이 통과한 기능 B 를 drift(검증 뒤 바뀐 파일)로 다시 열었다.
- A 와 B 가 소유권 확인에서 서로를 막았다.
- 통과 기능 6개가 한꺼번에 이렇게 됐다.

**원인.**
- drift 가 진행 중인 기능을 보지 않았다. `drifted_features`(lib/drift.sh)는 통과한 기능의 `verifiedFiles` 해시를 지금 파일과 비교만 했다. 그 파일을 아직 검증 중인 다른 기능이 고쳤는지는 보지 않았다.
- 진행 중 표시(`implementedUnder`)를 지우지 않았다. drift 로 다시 열 때(`reopen_drifted_features`) · 기록할 때(`record_passing`) · reset 할 때 모두 그대로 두었다(46c368f 의 diff).
- 그래서 다시 열린 B 는 "pending 이면서 구현을 시작한 기능" 으로 남아 진행 중으로 보였다. 범위 없는 A 와 B 가 서로를 소유권 확인에서 막았다(docs/ARCHITECTURE.md "검증 후 변경").
- "진행 중" 판정은 소유권 쪽(`unrecorded_others`, lib/record.sh)에만 따로 적혀 있었다.

**반영.** (46c368f)
- `JQ_IN_FLIGHT`(lib/features.sh)에 "진행 중" 을 한 번만 정의한다. verified · reviewed, 또는 pending 이면서 이 트리에서 구현을 시작한 것(isolated 제외)이다.
- 소유권(`unrecorded_others`)과 drift 가 이 정의를 같이 쓴다.
- `in_flight_paths`(lib/drift.sh)가 진행 중 기능이 맡은 파일을 낸다. 범위 없는 진행 중 기능이 있으면 `*`(트리 전체)다.
- `drifted_features` 는 그 파일을 빼고 본다. `*` 이면 drift 판정 전체를 미룬다.
- 기록 · drift 재오픈 · `feature reset` 이 `implementedUnder` 를 지운다.

**왜 이렇게 고쳤나.**
- 진행 중 기능이 맡은 파일의 변경은 아직 검증 중이다. 그 기능이 기록되면 absorb 로 앞 기능의 해시가 맞춰지고, 보관되면 파일이 기준으로 돌아간다. 판정은 그때 끝난다(lib/drift.sh 주석).
- 범위 없는 진행 중 기능은 트리 전체를 자기 변경으로 본다(소유권 규칙). 어느 파일이 그 기능 것인지 모르므로 그동안 drift 를 통째로 미룬다(같은 주석).
- 다시 연 기능은 구현을 시작하지 않은 상태다. 그래서 진행 중 표시를 지운다(docs/ARCHITECTURE.md).
- 정의를 한곳에 모은 이유와 버린 방법은 커밋에 따로 적혀 있지 않다(확인하지 못함).

**시험.** run.sh `test_drift_waits_for_in_flight_feature` · `test_drift_skips_only_files_claimed_by_in_flight_feature` · `test_drift_reopen_clears_implementation_mark`. 커밋 46c368f.

## E2 — 소유권에 막힌 reviewed 기능을 정식 명령으로 풀 수 없었다

**보고.** reviewed 기능이 소유권 확인에 막혔다. 정식 명령으로 빠져나올 수 없어 원장을 손으로 고쳤다.

**원인.**
- `feature claim` 은 pending 에서만 됐다(commands/feature/prepare.sh 의 `require_status`).
- `feature reset` 은 막힘 · 승인 대기 · 판단 대기에서만 됐다(commands/feature/human.sh).
- 그래서 범위 없이 판정을 받은 기능은 범위를 적을 수도, 막는 쪽을 대기열로 돌릴 수도 없었다.

**반영.** (46c368f)
- `feature claim` 이 verified · reviewed 에서도 된다. 범위가 바뀌면 pending 으로 돌리고 `lastFailure` 에 "범위 지정 — <상태> 때 본 변경과 범위가 달라 게이트부터 다시" 를 남긴다.
- `feature reset` 이 통과 전 모든 상태(pending · verified · reviewed 포함)에서 된다. 시도 수 · 범위 · 진행 중 표시를 지우고 작업 트리는 건드리지 않는다.
- 소유권 거부 메시지(`require_sole_owner`)가 claim 은 verified · reviewed 에서도 된다고 알린다.
- 뒤에 커밋 운용에서는 claim 을 거부하게 됐다([원장 퍼즈 2](found-by-ledger-fuzz.md), c98e6d9). 그 운용에서 푸는 길은 reset 이다.

**왜 이렇게 고쳤나.**
- claim: 범위 없이 판정을 받았는데 다른 기능 때문에 기록이 막힌 경우를 위한 것이다. 범위가 바뀌면 게이트가 본 변경이 아니므로 게이트부터 다시 한다(prepare.sh 주석).
- reset: 진행 중에서 빠지면 소유권 판정에서도 빠진다. 다른 기능을 막던 기능을 풀 때 쓴다(human.sh 주석).
- 트리를 건드리지 않는 이유: pending · verified · reviewed 의 변경은 트리에 남아 다음 구현이 이어서 쓴다(human.sh 주석).
- 스킬은 "원장을 손으로 고치지 않는다" 고 적고 이 두 길을 안내한다(skills/harness/SKILL.md).
- 버린 방법: 확인하지 못함.

**시험.** `test_reviewed_feature_claims_scope_to_get_unstuck` · `test_reset_releases_in_flight_feature_without_touching_tree`. 46c368f.

## E3 — 순차 모드에서 범위가 없어 승인한 작업이 다시 열렸다

**보고.** 순차 모드에서 범위가 잡히지 않았다. 검토 뒤 트리가 바뀌면 승인한 작업이 다시 열렸다.

**원인.**
- 루프(workflows/feature-loop.js)는 같은 트리 병렬에서만 구현자가 바꾼 파일을 claim 했다(`claimInSharedTree`). 순차(`runSequential`)는 claim 하지 않았다.
- 범위 없는 기능은 트리 전체를 자기 변경으로 본다. review · record 는 변경 해시를 다시 재서 검토 때와 다르면 pending 으로 되돌린다(docs/ARCHITECTURE.md "소유권과 단계별 변경 해시"). 그래서 트리 어디가 바뀌어도 다시 열렸다.

**반영.** (46c368f)
- 커밋 없이 운용하면 순차에서도 구현자가 보고한 바꾼 파일(`filesChanged`)을 claim 한다. 순차 · 병렬이 같은 함수(`claimChangedFiles`)를 쓴다.
- 다시 claim 하면 범위를 바꾸지 않고 더한다(`(.scope // []) + $files | unique`).
- 뒤에 claim 을 판단 요청(ask)보다 먼저 하게 바꿨다([원장 퍼즈 1](found-by-ledger-fuzz.md)).

**왜 이렇게 고쳤나.**
- 범위가 있으면 게이트 · 검증 · 기록이 그 범위만 본다. 다른 기능의 변경이 트리에 남아 있어도 누구 변경인지 가를 수 있다. 순차든 병렬이든 같다(feature-loop.js 머리 주석).
- 더하는 이유: 앞 시도의 변경도 트리에 남아 있다(prepare.sh 주석).
- 한계: 자동 범위는 구현자가 보고한 파일을 믿는다. 빠뜨린 파일은 그 기능의 기록에 들어가지 않는다([남은 한계](limits.md)).
- 버린 방법: 확인하지 못함.

**시험.** `test_claim_adds_to_existing_scope`, `tests/workflow-sim-recovery.mjs` 실행 1(커밋 없이 · 순차 → 바꾼 파일을 claim → passing). 46c368f.

## E4 — 거부된 게이트를 18바퀴 돌았고, 잃은 응답 때문에 승인된 기능이 기록되지 않았다

**보고.**
- 게이트가 거부(exit 2)되면 루프가 같은 기능을 18바퀴 돌았다. 그 실행은 26분 걸렸다([측정](measurements.md)).
- review 응답을 잃어 승인된 기능이 기록되지 않았다.

**원인.**
- 거부 사유는 stderr 에만 남았다(`die`, lib/common.sh). 루프는 stdout 의 마지막 JSON 줄만 읽는다(`lastJsonLine`). 그래서 루프에는 "응답 없음" 이었다.
- 원장의 시도 한도 · 반복 감지는 원장이 센 실패(게이트 실패 · 반려)만 본다. 명령 거부 · 응답 없음은 세지 않아 한도에 걸리지 않았다(docs/ARCHITECTURE.md "종료 조건").
- review 응답이 없으면 루프는 그 바퀴를 끝냈다. 명령이 실행돼 원장이 reviewed 여도 기록으로 가지 않았다(46c368f 전 코드: `if (!reviewed || reviewed.result !== 'approve') return …`).

**반영.** (46c368f)
- `--json` 으로 부른 명령은 거부할 때도 stdout 에 `{result: "error", exitCode, reason}` 한 줄을 낸다(lib/common.sh `JSON_ERRORS`).
- 응답이 없거나 거부면 루프가 원장을 다시 읽는다(`lostReply` · `reached`). 이미 다음 상태(verified · reviewed · passing)면 이어 간다. 지금은 `feature show ID --fields status` 로 그 기능만 읽는다(E9).
- 같은 기능 · 노드 · 결과 · 사유가 시도 수도 그대로인 채 두 번 연속이면 `stuck` 으로 멈춘다(`repeatsWithoutProgress`). 이유는 결과의 `stuck` 에 담는다.

**왜 이렇게 고쳤나.**
- stdout 한 줄: 루프는 stdout 의 JSON 만 읽는다. 없으면 "응답 없음" 과 "명령이 거부함" 을 가르지 못한다(lib/common.sh 주석).
- 이 설정은 export 하지 않는다. 그 명령이 안에서 부르는 다른 명령에는 번지지 않게 한다(같은 주석).
- 원장 다시 읽기: 명령은 끝났는데 응답만 잃었을 수 있다(feature-loop.js 주석).
- 반복 키에 시도 수를 넣는다. 원장이 실패를 세면 키가 달라지고, 그 반복은 원장의 한도가 맡는다(feature-loop.js 주석).

버린 방법:

| 방법 | 버린 이유 |
|---|---|
| `stuck` 인 기능만 건너뛰고 계속 | 같은 원인이 다른 기능도 막는 경우가 많다([남은 한계](limits.md)) |

**시험.** `test_json_mode_reports_refusal_on_stdout`, workflow-sim-recovery.mjs 실행 1(review 응답을 잃었지만 원장이 reviewed → 기록) · 실행 2(소유권 거부가 두 번 → `stuck`, maxIterations 까지 돌지 않음). 46c368f.

## E5 — 다른 저장소에서 연 세션에서 전용 에이전트와 상대 경로가 깨졌다

**보고.**
- 다른 저장소에서 연 세션에서 루프가 하네스 전용 에이전트를 못 찾았다.
- 상대 경로 명령이 깨졌다.

**원인.**
- CLI 는 프로젝트 설정만 보고 전용 에이전트 이름을 준다. 세션에 플러그인이 없으면 그 정의를 띄우지 못한다(feature-loop.js 주석).
- 명령은 작업 디렉터리가 프로젝트라고 가정했다. 루프는 명령을 `.harness/bin/harness` 상대 경로로 불렀다(46c368f 전 `const HARNESS`).

**반영.** (46c368f)
- 전용 정의를 띄우지 못하면 기본 에이전트로 다시 띄운다. 그 실행 동안은 전용 정의를 쓰지 않는다(`spawn` · `agentsUnavailable`).
- `harness path project` 를 더했다(commands/path.sh). `loop run`(commands/loop.sh)과 스킬이 그 값을 `args.projectRoot` 로 넘긴다.
- 루트를 받으면 명령을 `cd <루트> && .harness/bin/harness …` 로 실행한다. 구현 · 검증 지시에도 루트를 알린다.
- 뒤에 기본 에이전트로 돈 이유를 결과(`agentsFallback`)와 보고서에 남기게 했다(7c9238c, 보고 H 추가분).
- 그대로 둔 것: 워크플로우 사본이 세션 작업 디렉터리 밖이면 Workflow 도구가 거부한다. 스킬이 루프 없는 2B 로 안내한다.

**왜 이렇게 고쳤나.**
- 플러그인이 꺼져 있을 때 기본 에이전트를 쓰는 것은 원래 규칙이다(docs/ARCHITECTURE.md "서브에이전트 종류"). 정의가 없는 세션도 같은 길로 보낸다.
- 그 실행 동안 다시 시도하지 않는 이유는 기록에 없다(확인하지 못함).
- Workflow 거부를 그대로 둔 이유: Claude Code 쪽 제약이라 하네스가 풀 수 없다([남은 한계](limits.md)).
- 권하는 운용은 대상 저장소에서 세션을 여는 것이다(docs/guide/agents-and-mcp.md).

**시험.** workflow-sim-recovery.mjs 실행 1(작업 디렉터리가 프로젝트 밖 · `args.projectRoot` · 정의가 없는 에이전트 이름 → 기본 에이전트로 계속). run.sh 에서 `path project` 를 보는 시험은 찾지 못했다. 46c368f.

## E6 — 선택 응답을 잃었는데 루프가 "완료" 로 끝났다

**보고.** 다음 기능을 고르는 명령의 응답을 잃었는데 루프가 "완료" 로 끝냈다.

**원인.** 선택 결과가 없으면 응답 유무를 가리지 않고 all-done 으로 봤다(46c368f 전 코드).
- 순차: `if (!feature || !feature.id) { stopReason = 'all-done' }`
- 병렬: `if (!Array.isArray(batch) || batch.length === 0) { stopReason = 'all-done' }`

**반영.** (46c368f)
- 빈 결과(순차 `{}` · 병렬 `[]`)만 all-done 이다.
- 응답이 없거나 `{result: "error"}` 면 `ledger-unreadable` 로 멈춘다.

**왜 이렇게 고쳤나.**
- 선택 응답을 잃었으면 할 일이 없는 것이 아니다. 원장을 읽지 못한 것이다(feature-loop.js 주석).
- `feature next --json` 은 고를 기능이 없을 때 `{}` 를 낸다(commands/feature/query.sh). 그래서 "없음" 과 "응답 없음" 을 가를 수 있다.
- 버린 방법: 확인하지 못함.

**시험.** workflow-sim-recovery.mjs 실행 3(`runLostSelection`). 46c368f.

## E7 — 다시 연 기능을 재검증해도 "기록할 변경이 없다" 로 거부됐다

**보고.** 다시 연 기능을 재검증해 승인받아도 "기록할 변경이 없다" 로 기록을 거부했다.

**원인.**
- 그 기능의 코드는 이미 기준에 들어 있어 diff 가 비었다.
- 빈 변경 거부(보고 D2)는 처음 기록하는 기능을 위한 것이었다. 그런데 `unrecordable_reason`(lib/record.sh)은 기능을 가리지 않고 빈 변경을 거부했다.

**반영.** (9be678a)
- 한 번 기록된 기능(`verifiedFiles` 가 있다, `was_recorded`)은 변경 없이 다시 검증한 것도 기록한다.
- 기록할 때 앞서 검증한 파일(`previously_verified_paths`)을 지금 내용으로 다시 남긴다.
- 처음 기록하는 기능의 빈 변경은 그대로 거부한다.
- 뒤에 drift 로 다시 연 기능은 구현자를 띄우지 않고 게이트 · 검증 · 기록만 하게 했다(`recheck`, b7d4c73).

**왜 이렇게 고쳤나.**
- 다시 열린 기능은 변경이 없는 것이 정상이다. 지금 코드를 다시 게이트 · 검토한 것을 기록한다(lib/record.sh 주석).
- 지금 내용으로 다시 남기는 이유: 이번 게이트 · 검토가 지금 내용을 봤다(같은 주석).
- D2 가 막던 경우는 그대로 걸린다. 다시 구현한 변경이 남에게 휩쓸려 사라지면 검토 때 해시(`reviewedChange`)와 달라진다(같은 주석).
- 버린 방법: 확인하지 못함.

**시험.** `test_reopened_feature_records_reverification_without_new_change` · `test_never_recorded_feature_still_refuses_empty_change`. 9be678a.

**덧붙임(T23).** "처음 기록하는 기능의 빈 변경은 그대로 거부한다" 는 뒤에 좁혔다. 앞 단계도 빈 변경을 봤으면 기록한다(docs/troubleshooting/T23). 그래서 `test_never_recorded_feature_still_refuses_empty_change` 는 지우고 `test_already_satisfied_feature_records_without_change` 로 바꿨다.

## E8 — 검증자와 루프가 판정을 두 번 제출했다

**보고.** 검증자가 판정을 직접 제출했는데 루프가 한 번 더 제출해 오류가 났다.

**원인.** 검증 프롬프트가 "루프 밖에서 혼자 실행할 때는 제출" 이라고만 했다(432f8d2 의 lib/prompts.sh). 검증자는 자기가 루프 안인지 모른다.

**반영.** (9be678a)
- `prompt review ID --mode standalone|loop`(lib/prompts.sh `REVIEW_MODES`). 기본은 standalone 이다.
- standalone 은 검증자가 대조표를 스스로 제출한다(스킬 · 사람이 부를 때).
- loop 는 검증자가 제출하지 않는다. 루프는 늘 `--mode loop` 로 부른다.
- 뒤에 loop 모드도 대조표를 `.harness/verdicts/<id>.json` 에 저장하고 루프가 `--verdict-file` 로 제출하게 바꿨다(579edb9, 보고 J 추가분). 대조표를 명령 인자로 넘기면 실행기에서 안전 분류기에 막혔기 때문이다.

**왜 이렇게 고쳤나.**
- 루프 안인지는 부르는 쪽만 안다. 그래서 부르는 쪽이 모드를 정한다.
- 버린 방법: 확인하지 못함.

**시험.** `test_review_prompt_in_loop_mode_leaves_submission_to_loop`, workflow-sim-recovery.mjs 단언 "루프 안의 검증자는 직접 제출하지 않는다". 9be678a.

## E9 — 원장 전체 출력이 걸러져 루프가 멈췄다

**보고.** `feature list --json`(원장 전체) 출력이 반복해서 걸러져 루프가 멈췄다.

**원인.**
- 루프는 상태만 필요한데 실패 출력 · 대조표가 실린 원장 전체를 읽었다. 응답을 잃었을 때의 상태 확인과 끝 요약이 모두 `feature list --json` 이었다(46c368f).
- 고친 다음 날 보고 E 의 워크플로우 기록을 집계했다(5de8e2d). 원장이 약 80KB 였고, 명령 실행 에이전트가 stdout 을 원문 그대로 다시 써서 돌려준다.
- 원장 전체 읽기 12번이 에이전트 시간의 45%(1,604 / 3,593초), 출력 토큰의 81%(202,523)였다([측정](measurements.md)).
- 출력의 무엇이 걸렸는지는 확인하지 못했다([남은 한계](limits.md)).

**반영.** (9be678a · 1a0cccf)
- `feature list` · `next --json` 에 `--fields a,b`(commands/feature/query.sh `fields_filter`). 이름 꼴이 틀리면 거부한다.
- 기능 하나만 읽는 `feature show ID`(1a0cccf).
- 그때 루프가 읽은 것: 선택에 id · attempts · figma, 상태 확인에 그 기능의 status, 끝 요약에 id · status · lastFailure · question.
- 구현자 · 검증자가 받는 지시는 루프를 거치지 않고 `prompt` 가 원장 전체에서 만든다. 그래서 줄지 않는다.
- 지금 읽는 필드는 늘었다. 선택은 `id,attempts,figma,recheck`(워크스페이스면 workspaces 도), 끝 요약은 `id,status,lastFailure,question,askedAt,dependsOn,waitsFor` 다(feature-loop.js).
- 경량 모드는 끝 묶음 검증 전에 `feature list --json --fields id,unreviewed` 로 모든 기능을 한 번 더 읽는다(6b80f0b).

**왜 이렇게 고쳤나.**
- 출력이 크면 에이전트가 옮기는 동안 오래 걸리고, 잘리거나 걸러진다(query.sh 주석). 필요한 필드만 읽어 양을 줄였다.
- 바꾼 뒤 끝 요약은 2.1KB, 상태 확인은 기능 하나의 상태 약 20바이트다([측정](measurements.md)).
- 무엇이 걸렸는지 찾지 않고 양을 줄인 것이다. 다른 방법을 검토했는지는 확인하지 못함.

**시험.** `test_ledger_reads_can_pick_fields` · `test_show_reads_one_feature`, workflow-sim-recovery.mjs 단언 "원장은 필요한 필드만 읽는다" · "모든 기능을 읽는 것은 끝 요약뿐이다"(실행 1, 표준 모드). 9be678a · 1a0cccf.
