# 루프 한 바퀴

[목차](README.md) · 설정 · 이유: [루프 안내](../guide/loop.md)

## 한 줄 요약

사람이 `harness loop run`(또는 대화 세션에서 "루프 돌려 줘")을 하면, 하네스가 원장의 대기 기능을 하나씩 골라 **구현 → 게이트 → 독립 검증 → 기록**하고, 끝에 회귀 점검과 보고서를 남긴다.

## 그림

```mermaid
flowchart TD
  A["1 loop run"] --> B["2 사전 점검"]
  B -- 문제 --> X["멈춤: 이유 출력, 모델 호출 없음"]
  B --> C["3 사용량 · 멈춤 요청 확인"]
  C -- 한도 · 멈춤 --> E["8 끝 점검(audit)"]
  C --> D["4 다음 기능 고르기"]
  D -- 없음 --> E
  D --> F["5 구현자(서브에이전트)"]
  F --> G["6 게이트 → 검증 → 기록"]
  G --> C
  E --> R["9 보고서"]
```

## 단계

1. **사람 → `loop run`** → 사람 없는 `claude -p` 를 띄워 루프 워크플로우를 돌린다. 샌드박스를 켰으면 그 설정을 함께 넘긴다. `commands/loop.sh:cmd_run` · `run_once` · `claude_command`
2. **워크플로우 → 사전 점검**(`feature preflight`) → 작업 트리 · 설정 · 플러그인 설치 · 샌드박스 · 선택 기능 상태를 본다. 문제가 있으면 구현자를 띄우기 전에 멈춘다. `commands/feature/prepare.sh:cmd_preflight`
3. **바퀴마다 사용량 확인**(`loop tick`) → 요금제 사용량 · 루프 몫 · 사람의 멈춤 요청을 읽는다. `commands/loop.sh:cmd_tick`, `workflows/feature-loop.js` 의 바퀴 반복
4. **다음 기능 고르기**(`feature next`) → 대기 기능 가운데 앞 기능 · 사람 작업이 끝난 첫 기능. `commands/feature/query.sh:cmd_next`
5. **구현자**(서브에이전트, 기능마다 새로) → 하네스가 만든 구현 지시문(기능 설명 · 상세 설계 · 품질 기준 · 직전 실패)을 받아 구현한다. 판단이 필요하면 판단 요청으로 멈춘다. `workflows/feature-loop.js:implement` · `askIfNeeded`, `lib/prompts.sh:emit_implement_prompt`
6. **게이트 → 검증 → 기록** → `feature verify`([게이트](gate.md)) → 다른 서브에이전트가 대조표를 채우고 `feature review`([독립 검증](review.md)) → `feature record`([기록](record.md)). `workflows/feature-loop.js:gateReviewRecord`
7. **경량 모드면 다르게** → 구현자가 게이트까지 스스로 돌리고 "검토 전" 으로 기록한다. 검증은 루프 끝에 한 번에 한다(`feature review-batch`). `workflows/feature-loop.js:runLight`
8. **끝 점검**(`feature audit`) → 통과한 기능의 acceptance 를 다시 돌리고, 검증 뒤 손으로 바뀐 파일을 찾고, 설정이면 전체 테스트를 돈다. 깨진 기능은 대기로 되돌린다. `commands/feature/gate.sh:cmd_audit`
9. **보고서**(`trace report`) → trace 와 원장에서 `.harness/runs/report.md` 를 만든다. 모델을 부르지 않는다.

## 갈림길

| 상황 | 어떻게 알아채나 | 다음 |
|---|---|---|
| 사전 점검 문제 | `preflight` 의 problems | 모델을 부르지 않고 끝난다(`loop run` 이 이유 출력) |
| 사용량 한도 · 루프 몫 다 씀 | `loop tick` | 다음 기능을 시작하지 않고 끝 점검으로 |
| 사람이 `loop stop` | `loop tick` 의 stopRequested | 지금 기능을 마치고 끝 점검으로 |
| 구현자가 판단 요청 | 구현자 응답 needsDecision | 그 기능을 판단 대기로 두고 다음 기능 |
| 게이트 · 검증 실패 | `verify` · `review` 결과 | 원장이 시도 수를 세고 대기로. 한도 · 같은 실패 반복이면 막힘 |
| 명령 응답을 잃음 | 응답 없음 · 거부 | 원장을 다시 읽어 이미 그 상태면 이어 간다(`reached`) |
| 원장이 세지 않는 같은 결과가 두 번 | 반복 감지 | `stuck` 으로 루프를 멈춘다 |

## 실제 예시

Claude Design 사본이 붙은 기능 하나를 샌드박스 루프로 돌린 기록이다([research/claude-design.md](../research/claude-design.md)).

```
loop run --max 1 → stopReason max-iterations, passing ["todo-empty"]
trace: implement → verify pass → review approve("빈 목록 화면이 설계 사본과 일치하고 기준 위반 없음") → record passing
loop-run costUsd 0.84
```

## 왜 이렇게 흐르나

- **판정은 하네스, 일은 에이전트.** 통과 여부는 결정론 게이트와 다른 검증자가 정하고, 원장 상태는 CLI 로만 바뀐다. 모델의 자기 평가는 믿기 어렵다는 연구 근거가 있다([research/autonomous-coding.md](../research/autonomous-coding.md)).
- **기능마다 새 구현자.** 한 에이전트에 후속 지시를 이어 붙이자 25만 토큰을 넘었다(현장 보고 C1).
- **바퀴마다 사용량.** 기능 하나가 세션의 10% 넘게 써서, 기준 아래에서 시작한 기능이 도중에 계정 한도에 걸렸다(현장 보고 N).
- **원장 다시 읽기.** 명령은 끝났는데 응답만 잃는 일이 있었다. 같은 일을 두 번 하지 않으려고 원장을 진실로 본다.
- 버린 흐름: 한 에이전트가 구현과 검증을 함께 하는 것 — 자기 구현의 빈틈을 보지 못한다.
