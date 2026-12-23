# T23. 시작 코드가 이미 채운 기능을 기록이 거부해 루프가 stuck 으로 멈췄다

목차: [README](README.md)

## 배경

하네스 비교 실험(docs/research/harness-comparison)의 본 실험을 돌리던 중이었다. 넷째 프로젝트 grid 의 첫 실행 r013(표준 하네스)이었다.

문제가 난 부품은 기록 단계(`harness feature record`)다. 게이트(acceptance 등 자동 검사)와 독립 검증을 통과한 기능을 원장에 passing 으로 남기고 커밋한다. 그 전에 "게이트가 본 변경 = 검토한 변경 = 기록할 변경" 인지 변경 지문(범위 안 패치의 `git hash-object`)으로 다시 잰다(`lib/record.sh:unrecordable_reason`). 그리고 처음 기록하는 기능의 변경이 비면 거부한다. 남의 보관(park)에 휩쓸려 빈 트리가 된 기능이 passing 으로 기록되던 것(현장 보고 D2)을 막으려는 규칙이다.

## 현상

r013 이 8.8분 만에 0/20 으로 끝났다. 루프 결과(`logs/harness-loop-1.log`, 줄임):

```
{"stopReason":"stuck", ... "stuck":{"feature":"init","node":"record","result":"reopened","reason":"기록할 변경이 없다 — 변경이 다른 기능에 보관됐거나 되돌려졌다"},"iterations":2,"passing":[], ...
 "waiting":[{"id":"task-1","waitingFor":["init"]},{"id":"task-2","waitingFor":["task-1"]}, ...
```

trace(`.harness/trace.jsonl`, 줄임):

```
{"event":"verify","feature":"init","result":"pass"}
{"event":"review","feature":"init","result":"approve","reason":"init requirement already satisfied by src/index.html (body margin 0, body > div.root, no JS); acceptance passes, no code diff to fault", ...}
{"event":"record","feature":"init","result":"reopened","reason":"기록할 변경이 없다 — 변경이 다른 기능에 보관됐거나 되돌려졌다"}
{"event":"implement","feature":"init","mode":"sequential","attempt":1}
{"event":"verify","feature":"init","result":"pass"}
{"event":"review","feature":"init","result":"approve", ...}
{"event":"record","feature":"init","result":"reopened","reason":"기록할 변경이 없다 — 변경이 다른 기능에 보관됐거나 되돌려졌다"}
{"event":"loop-end","result":"stuck","reason":"init: record → reopened 기록할 변경이 없다 — 변경이 다른 기능에 보관됐거나 되돌려졌다"}
```

원장의 init 은 `verifiedChange` · `reviewedChange` 가 모두 빈 blob 해시(`e69de29…`)였다.

## 조사 과정

1. **가설: 구현자의 변경이 다른 기능의 보관에 휩쓸렸다(D2 와 같은 일).**
   - 실험: 커밋 기록을 봤다. `start` → `harness init` → `Plan: register SPEC features …` → `원장 — 루프 종료(stuck)` 뿐이다. 보관 브랜치(`harness/*`)도 stash 도 없다.
   - 결과: 틀렸다. 병렬 1 이라 다른 기능이 돈 적도 없다.
2. **가설: 바꿀 것이 처음부터 없었다.**
   - 실험: SPEC 의 `## init` 은 "body(margin 0) 안에 div.root 를 둔 index.html. NO JS." 이다. 시작 커밋의 `src/index.html` 이 이미 `body { margin: 0; }` 과 `<div class="root"></div>` 를 갖고 있다. Web-Bench 의 시작 뼈대(`src-init`)가 init 을 끝낸 상태다.
   - 결과: 맞다. 구현자는 바꿀 것이 없었고, 게이트 · 검토도 빈 변경을 보고 통과시켰다.
3. **왜 앞 세 프로젝트에서는 안 났나.**
   - 실험: 앞의 실행들의 SPEC 에서 `grep -c '^## init'` 을 셌다.
   - 결과: react-no-ts · jotai · expression-editor 모두 0 이다. grid 의 작업 목록에만 init 항목이 있다.
4. **재현.** r013 작업 폴더를 복사해 고정판 하네스로 `feature verify init` → `feature review init --approve` → `feature record init` 을 돌렸다(모델 호출 없음).
   ```
   ✅ verify init: 통과 → verified (다음: 독립 검증)
   ✅ review init: 승인 → reviewed (다음: record)
   ↩️ record init: 기록할 변경이 없다 — 변경이 다른 기능에 보관됐거나 되돌려졌다 → pending
   ```

## 원인

- `lib/record.sh:unrecordable_reason` 은 "처음 기록하는 기능(`verifiedFiles` 없음)의 변경이 비면" 앞 단계가 무엇을 봤는지 보지 않고 거부했다.
- 그래서 "변경이 사라진 것(D2)" 과 "처음부터 바꿀 것이 없던 것" 을 가르지 못했다.
- 거부된 기능은 pending 으로 돌아가 다시 구현 · 게이트 · 검토를 거친다. 같은 이유로 두 번 다시 열리자 루프가 stuck 으로 멈췄다.
- 순차 사슬(task-1 이 init 을, task-2 가 task-1 을 기다린다)이라 뒤 기능 20개가 시작도 못 했다.

그동안 드러나지 않은 까닭은 둘이다.
- 하네스의 현장 프로젝트에서는 계획에 "이미 된 항목" 이 들어온 적이 없었다(확인한 범위에서).
- 시험 `test_never_recorded_feature_still_refuses_empty_change` 는 이 경우(게이트 · 검토 모두 빈 변경)를 오히려 "거부가 맞다" 로 굳혀 두었다. E7 을 고칠 때 D2 보호를 지키려고 넣은 시험이다.

## 해결

**고치기 전** (`lib/record.sh`):

```bash
unrecordable_reason() {
  if [[ "$(change_fingerprint "$1")" == "$NO_CHANGE_FINGERPRINT" ]] && ! was_recorded "$1"; then
    echo "기록할 변경이 없다 — 변경이 다른 기능에 보관됐거나 되돌려졌다"
    return 0
  fi
  changed_since "$1" "${2:-reviewedChange}" "${3:-검토}"
}
```

**고친 뒤:**

```bash
already_satisfied() {  # already_satisfied <id> [지문 필드]
  ! was_recorded "$1" \
    && [[ "$(feature_field "$1" "${2:-reviewedChange}")" == "$NO_CHANGE_FINGERPRINT" ]] \
    && [[ "$(change_fingerprint "$1")" == "$NO_CHANGE_FINGERPRINT" ]]
}

unrecordable_reason() {
  # 앞 단계 지문도 빈 해시면 거부하지 않는다 — 기존 코드로 이미 충족(already_satisfied)
  if [[ "$(change_fingerprint "$1")" == "$NO_CHANGE_FINGERPRINT" ]] && ! was_recorded "$1" && [[ "$(feature_field "$1" "${2:-reviewedChange}")" != "$NO_CHANGE_FINGERPRINT" ]]; then
    echo "기록할 변경이 없다 — 변경이 다른 기능에 보관됐거나 되돌려졌다"
    return 0
  fi
  changed_since "$1" "${2:-reviewedChange}" "${3:-검토}"
}
```

선택마다 이유:

- **가르는 기준 = 앞 단계 지문도 빈 해시인가.**
  - D2 는 게이트 · 검토가 변경을 본 뒤 사라진 경우다. 그때 앞 단계 지문은 비어 있지 않다. 그래서 이 기준은 D2 를 그대로 거부한다.
  - 시험 `test_record_refuses_when_reviewed_change_is_gone`(표준) · `test_light_mode_refuses_change_gone_after_gate`(경량)가 고친 뒤에도 같은 거부 문구로 통과한다.
- **어느 지문과 견주나 = 이미 쓰던 필드 그대로.** 표준은 검토 승인 때의 `reviewedChange`, 경량은 게이트 때의 `verifiedChange` 다. 새 필드를 만들지 않았다. 두 필드는 D2 때 바로 이 목적(앞 단계가 본 변경)으로 생겼다.
- **앞 단계 지문이 아예 없으면(빈 문자열) 예전처럼 거부한다.** 지문을 남기기 전에 만든 원장 같은 경우다. 무엇을 봤는지 모르면 보수적으로 둔다.
- **표시를 남긴다** (`commands/feature/record.sh:cmd_record`).
  - 출력: `✅ record ID → passing (ref · 변경 없음(기존 코드로 충족))`. trace 에는 `alreadySatisfied: true` 를 남긴다.
  - 이유: 사람 · 보고서가 "이 기능은 아무것도 바꾸지 않고 통과했다" 를 알아봐야 한다. 약한 acceptance 로 빈 구현이 통과했을 가능성을 사람이 볼 수 있다.
- **검증자에게 알린다** (`commands/review.sh:print_no_change_note`).
  - 처음 기록하는 기능의 변경이 비면, 검토 프롬프트의 diff 자리에 이 안내를 싣는다: "diff 가 없다고 승인하지 않는다. 요구 하나하나가 지금 코드에 실제로 있는지 직접 Read 해 확인한다".
  - 경량 모드의 묶음 검증(기록 전후 트리 diff 가 빔)에도 같은 안내를 싣는다.
  - 이유: 이제 빈 변경이 기록될 수 있으니, 그 문을 지키는 것은 검증자다. r013 의 검증자는 요구를 확인하긴 했지만 "no code diff to fault" 라고도 적었다 — diff 가 비면 흠잡을 것이 없다는 쪽으로 기울기 쉽다.
  - 다시 열린 기능(`was_recorded`)은 빈 변경이 정상이라 이 안내를 싣지 않는다. 볼 곳은 "기록한 뒤 바뀐 곳" 절이다.

**한계.** 변경 없이 기록한 기능은 `verifiedFiles` 가 없다. 어느 파일이 요구를 채우는지 하네스가 모르기 때문이다. 그래서 drift(검증 뒤 손으로 바뀐 파일 찾기)가 이 기능을 다시 열지 않는다. 회귀는 audit 의 acceptance 재실행이 잡는다.

**실험에는 넣지 않는다.** 실험은 사전 등록대로 고정판(`bench-prereg-1`)으로 돈다. r013 은 0점 그대로 센다(docs/research/harness-comparison/06-results.md "r013 이 0점").

## 버린 방법

| 방법 | 버린 이유 |
|---|---|
| 계획 단계가 이미 된 항목을 등록하지 않게 | 계획자는 모델이라 매번 그렇게 한다는 보장이 없다. 사람이 쓴 계획에도 이미 된 항목이 들어온다. 기록 단계가 이 경우를 견뎌야 한다 |
| 빈 변경 거부를 통째로 없앰 | D2 는 `changed_since` 가 "검토 후 변경됨" 으로 잡긴 한다. 하지만 원인(보관 · 되돌림)을 덜 말해 주고, 지문이 없는 옛 원장은 놓친다 |
| stuck 이면 그 기능을 건너뛰고 뒤 기능 진행 | 뒤 기능이 그 기능에 기대는 사슬을 깬다. 이미 된 기능을 기록 못 하는 근본 원인도 그대로 남는다 |
| 구현자가 "이미 충족" 이라고 말하면 기록 | 구현자 말에 기대면 독립 검증 원칙을 어긴다. 게이트 · 검토 지문이 객관적 증거다 |
| 빈 변경 기록 때 관련 파일을 추정해 `verifiedFiles` 에 넣기 | 어느 파일이 요구를 채우는지 하네스가 알 길이 없다. 틀린 파일을 넣으면 drift 가 엉뚱하게 다시 연다 |

## 확인

- 새 시험:
  - `test_already_satisfied_feature_records_without_change` — 커밋 없는 운용. 검토 프롬프트에 "바뀐 파일 없음" 이 실리고, trace 에 `alreadySatisfied: true` 가 남는지 본다.
  - `test_already_satisfied_feature_records_in_commit_mode` — 커밋에 원장만 담기는지 본다.
  - `test_light_mode_records_already_satisfied_feature` — 경량 모드. 묶음 검증 프롬프트의 안내를 본다.
  - `test_light_mode_refuses_change_gone_after_gate` — 경량 모드의 D2 보호가 남아 있는지 본다.
- 바꾼 시험: `test_never_recorded_feature_still_refuses_empty_change` 를 지우고 위 시험들로 바꿨다. 그 시험이 굳혀 둔 동작이 이번 결함이다.
- 고치기 전 코드로 되돌려 돌리면 새 시험 셋이 실패한다(D2 보호 시험은 두 판 모두 통과 — 그대로여야 맞다).
  ```
  ✗ test_already_satisfied_feature_records_in_commit_mode
  ✗ test_already_satisfied_feature_records_without_change
  ✗ test_light_mode_records_already_satisfied_feature
  ✓ test_light_mode_refuses_change_gone_after_gate
  통과 1 · 실패 3
  ```
- 재현 다시: r013 작업 폴더 사본에서 같은 세 명령을 돌렸다.
  ```
  ↩️ record init: 기록할 변경이 없다 — 변경이 다른 기능에 보관됐거나 되돌려졌다 → pending   # 고정판
  ✅ record init → passing (cd8c5d6 · 변경 없음(기존 코드로 충족))                          # 고친 판
  ```
- 가드 변이(tests/mutations.tsv): M14(빈 변경 거부 — 앵커를 새 조건 줄로 고침) · M46(앞 단계 지문 확인을 끔) · M47(검토 프롬프트 안내를 끔)을 돌렸다.
  ```
  ✓ M47 KILLED — … · 잡은 시험: test_already_satisfied_feature_records_without_change
  ✓ M46 KILLED — … · 잡은 시험: test_already_satisfied_feature_records_in_commit_mode, test_already_satisfied_feature_records_without_change, test_light_mode_records_already_satisfied_feature
  ✓ M14 KILLED — 기록: 빈 변경 거부 · 잡은 시험: test_record_refuses_when_reviewed_change_is_gone
  변이 3개: 잡힘 3 · 살아남음 0 · 목록 오류 0
  ```
- 전체 시험 `bash tests/run.sh`: `통과 372 · 실패 0`. 그 뒤 조건을 한 줄로 합쳐(변이 앵커용, 뜻은 같다) 관련 시험만 다시 돌렸다(`HARNESS_TEST_FILTER='record|review|light|already|drift|park|approve|flow'`): `통과 129 · 실패 0`.

## 배운 점

- 안전 규칙(빈 변경 거부)이 막으려던 경우와 같은 겉모습의 정상 경우가 있는지 먼저 본다. 가르는 증거는 대개 앞 단계가 남긴 기록에 이미 있다.
- "거부가 맞다" 를 굳힌 시험은 그 거부가 막는 실제 사고가 무엇인지 이름에 적는다. 이번 시험은 "빈 변경" 이라는 겉모습만 적어, 정상 경우까지 함께 막았다.
- 순차 사슬의 머리 기능이 멈추면 뒤가 모두 멈춘다. 머리에 오기 쉬운 기능(뼈대 · init)이 이미 된 상태로 오는 경우를 시험에 둔다.
