# 기록 — 커밋 · 기준선 · 승인

[목차](README.md) · 운용 방식: [원장 안내](../guide/ledger.md)

## 한 줄 요약

검증을 통과한 기능을 `feature record` 하면 그 변경을 남기고 `passing` 이 된다. 커밋 운용이면 커밋, 커밋 없는 운용이면 기준선(git 트리 객체)이다. 위험 파일을 바꿨으면 기록하지 않고 변경을 보관한 채 사람 승인을 기다린다.

## 그림

```mermaid
flowchart TD
  A["1 feature record"] --> B{"2 위험 파일?"}
  B -- 예 --> P["3 변경 보관 · 승인 대기"]
  P --> Q["5 feature approve: 되가져와 게이트 다시"]
  Q --> R
  B -- 아니오 --> R["4 커밋 또는 기준선 갱신 → passing"]
```

## 단계

1. **`feature record ID`** → 검증이 본 변경과 지금 변경이 같은지(해시)부터 본다. 다르면 기록하지 않는다. `commands/feature/record.sh:cmd_record`
2. **위험 파일 판정** → 바뀐 파일이 `approval.riskGlobs`(결제 · 인증 · 마이그레이션 등)에 걸리는가. `lib/risk.sh:risky_changed_files`
3. **위험하면 보관** → 변경을 보관하고(커밋 운용: `harness/<id>` 브랜치, 아니면 `.harness/parked/<id>.patch`) 트리를 되돌린다. 기능은 `awaiting-approval`. 다음 기능의 기록에 섞이지 않게 하려는 것이다. `lib/park.sh`
4. **아니면 기록** → 커밋 운용은 `feat(<id>): 설명` 커밋, 커밋 없는 운용은 기준선 갱신. 기능은 `passing`. `lib/record.sh:record_passing`
5. **사람 승인**(`feature approve ID`) → 보관한 변경을 지금 트리에 다시 적용한다. 그 위에서 게이트를 한 번 더 돈 뒤 기록한다. 게이트가 실패하면 기록하지 않고 다시 보관한다. `commands/feature/record.sh:cmd_approve`

경량 모드는 게이트 통과 직후 "검토 전" 으로 기록하고, 기록 전후의 기준 트리를 남긴다. 루프 끝 묶음 검증이 그 diff 를 본다.

## 갈림길

| 상황 | 어떻게 알아채나 | 다음 |
|---|---|---|
| 검증 뒤 변경이 바뀜 | 변경 해시 비교 | 기록하지 않음 — 게이트부터 다시 |
| 기록할 변경이 비었음 | 변경 해시 | 기록하지 않음 |
| 프로젝트 git 훅이 커밋을 막음 | 커밋 실패 | 변경을 보관하고 막힘 — 사람이 본다 |
| 승인 때 게이트 실패 | `cmd_approve` | 다시 보관, 승인 대기 유지. 실패 출력은 `.harness/runs/gate/<id>.log` |

## 실제 예시

```
$ harness feature record sub
✅ record sub → passing (0d16dba)

$ harness feature record pay          # src/pay.js 가 위험 파일
🔐 record pay: 위험 파일 변경 → 승인 대기 (harness feature approve pay)
src/pay.js

$ harness feature list
passing            sub  빼기 함수
awaiting-approval  pay  결제
```

## 왜 이렇게 흐르나

- **해시 비교.** 검증자가 본 것과 다른 코드가 기록되면 검증이 뜻을 잃는다.
- **위험 파일은 사람.** 결제 · 인증 · 스키마 같은 되돌리기 어려운 변경은 에이전트가 혼자 확정하지 않는다.
- **승인 때 게이트를 다시.** 보관한 변경은 그 뒤 쌓인 변경 위로 다시 적용된다. 그대로 커밋하면 검증하지 않은 조합이 된다(현장 보고 H9).
- **보관 후 트리 되돌리기.** 승인 대기 변경이 다음 기능의 커밋에 섞이지 않게 한다.
