# 게이트 — `feature verify`

[목차](README.md) · 부품 설명: [게이트 안내](../guide/gates.md)

## 한 줄 요약

구현이 끝난 기능에 `feature verify` 를 하면, 하네스가 결정론 검사를 정해진 순서로 돌린다. 처음 실패한 곳에서 멈추고 그 사유와 전체 출력을 남긴다. 모두 통과하면 기능이 `verified` 가 된다.

## 그림

```mermaid
flowchart LR
  S["1 크기"] --> K["2 check"] --> C["3 컴파일"] --> F["4 포맷"] --> G["5 시험 약화"] --> A["6 acceptance"] --> T["7 전체 테스트(설정 시)"] --> R["8 실행 확인(설정 시)"]
  R --> P["9 통과: verified · 보안 표시 안전망"]
  K -. 실패 .-> X["실패: 사유 · 전체 출력 · 시도 수"]
  A -. 실패 .-> X
```

## 단계

1. **크기** → 파일 크기 정책이 `block-growth` 면, 이번 변경으로 한도를 넘은 파일이 있을 때 막는다. `commands/feature/gate.sh:size_blocks_gate`
2. **check** → 그 기능의 바뀐 파일(범위가 있으면 범위)에서 stub 마커 · 비밀값 · 금지 패턴을 막는다. `commands/check.sh`
3. **컴파일** → 그 기능이 닿은 워크스페이스마다 `build.compileCommand`. `run_build_step`
4. **포맷** → `build.formatCheckCommand`.
5. **시험 약화** → 시험 케이스 · assertion 이 줄거나 skip 이 늘면 막는다. `commands/test-guard.sh`
6. **acceptance** → 그 기능의 완료 기준 명령(저장소 루트에서 한 번).
7. **전체 테스트** → `build.testCommandWhen` 이 `verify` 인 워크스페이스만 `build.testCommand`.
8. **실행 확인** → 실행 렌즈를 켠 워크스페이스만, 앱을 띄워 화면 · 로그를 모은다. `commands/run.sh`
9. **통과** → `verified` 로 적고, 보안 표시가 없는데 보안 파일을 바꿨으면 보안 대상으로 표시한다. `cmd_verify` · `mark_security_by_risk`

빌드 · 시험 명령은 빌드 잠금 안에서 돈다(같은 트리의 다른 에이전트와 겹치지 않게). `run_locked_step`

## 갈림길

| 상황 | 어떻게 알아채나 | 다음 |
|---|---|---|
| 한 단계 실패 | 명령의 종료 코드 | 거기서 멈춘다. 원장에 사유 · 끝 40줄 · 전체 출력 경로를 남기고 시도 수 +1 → 대기 |
| 같은 실패가 반복 | 실패 지문(fingerprint) | 막힘으로 두고 변경을 보관한다 |
| 시도 한도 넘음 | `loop.maxAttempts` | 막힘 |
| 범위 없는 다른 기능이 트리에 있음 | 소유권 검사 | 멈춘다 — `feature claim` 으로 범위를 나눈다 |

실패한 단계의 전체 출력은 `.harness/runs/gate/<기능>.log` 에 남는다. 끝 40줄만으로는 원인이 빠지는 도구가 있어서다([T9](../troubleshooting/T09-gate-failure-detail-lost.md)).

## 실제 예시

```
$ harness feature verify sub          # acceptance 가 아직 실패
⛔ verify sub: acceptance 실패 → pending

(전체 출력: .harness/runs/gate/sub.log)

$ harness feature verify sub          # 고친 뒤
✅ verify sub: 통과 → verified (다음: 독립 검증)

$ harness feature verify login        # 보안 파일(src/auth.js)을 바꾼 기능
✅ verify login: 통과 → verified (다음: 독립 검증)
🔒 login: 보안 파일(src/auth.js)을 바꿔 보안 대상으로 표시했다 — 검증 대조표에 보안 기준이 들어간다
```

## 왜 이렇게 흐르나

- **싼 검사부터.** 크기 · check 는 몇 초도 안 걸린다. 느린 빌드 · 시험 전에 실패를 돌려준다.
- **check 를 게이트에도.** 편집 훅은 Edit · Write 에만 걸려, 셸로 쓴 파일은 검사를 거치지 않고 기록됐다([T12](../troubleshooting/T12-check-bypassed-by-shell-writes.md)).
- **acceptance 다음에 전체 테스트.** 그 기능의 완료 기준부터 본다. 다른 기능의 시험을 깨뜨렸는지는 그다음이다(현장 보고 X1).
- **처음 실패에서 멈춤.** 사유 하나를 분명히 돌려줘야 다음 시도가 그것을 고친다.
