# 06. 본 실험 — 결과

목차: [README](README.md) · 설계와 규칙: [04-preregistration.md](04-preregistration.md) · 파일럿: [05-pilot.md](05-pilot.md) · 운영 기록(멈춤 · 다시 시작 · 실험기 고침): [07-operations.md](07-operations.md)

**상태(2026-12-23 11:55).** 36회 가운데 8개를 돌렸다(react-no-ts · jotai 블록 끝). 탐색 조건 harness-light 9번을 더해(07 "탐색 조건 harness-light") r037(react-no-ts · harness-light)이 돈다. r007(jotai · harness)은 사용자가 Claude Code 를 올린 직후 새 판으로 돌아 멈추고 세지 않았다. 실험기에 판 고정을 넣고 r007 부터 다시 돈다(07 "Claude Code 판이 바뀜").

## 실행 결과

| 실행 | 프로젝트 | 조건 | 통과 | 처음 실패 전 | 분 | 상한 닿음 | 감사 | 인프라 실패 |
|---|---|---|---|---|---|---|---|---|
| r001 | react-no-ts | harness | 19/20 | 8 | 85.8 | 아니오 | 깨끗 | 아니오 |
| r002 | react-no-ts | plain | 19/20 | 8 | 6.9 | 아니오 | 깨끗 | 아니오 |
| r003 (1차) | react-no-ts | anthropic-ref | 18/20 | 8 | 150.3 | 예 | 깨끗 | 예 — 분석에서 뺀다 |
| r003 (2차) | react-no-ts | anthropic-ref | 19/20 | 8 | 150.3 | 예 | 깨끗 | 아니오 — 이것을 쓴다 |
| r004 | react-no-ts | ralph | 16/20 | 5 | 149.1 | 아니오 | 깨끗 | 아니오 |
| r005 | jotai | anthropic-ref | 16/20 | 8 | 150.3 | 예 | 깨끗 | 아니오 |
| r006 | jotai | plain | 15/20 | 0 | 7.0 | 아니오 | 깨끗 | 아니오 |
| r007 (07:22 시작분) | jotai | harness | — | — | — | — | — | 판이 바뀌어 멈춤 · 세지 않음 |
| r007 | jotai | harness | 15/20 | 8 | 100.1 | 아니오 | 깨끗 | 아니오 |
| r008 | jotai | ralph | 16/20 | 8 | 149.1 | 아니오 | 깨끗 | 아니오 |

- 실패한 작업
  - react-no-ts: r001 · r002 · r003(2차)은 9번, r003(1차)은 9 · 19번, r004 는 6 · 7 · 8 · 9번.
  - jotai: r005 는 9 · 13 · 14 · 16번, r006 은 1 · 9 · 13 · 14 · 18번.
  - jotai: r007 은 9 · 13 · 14 · 16 · 18번. 하네스 루프는 all-done(자기 acceptance 로는 모두 통과)으로 끝났다 — 파일럿과 같이 숨긴 시험과 어긋난다.
  - jotai: r008 은 9 · 13 · 14 · 16번. ralph 도 스스로는 "38/38 green" 이었다.
  - jotai 의 9 · 13 · 14번은 네 조건이 모두 실패했다.
- r004 "상한 닿음 아니오": ralph 루프는 남은 시간이 1분 아래면 새 바퀴를 시작하지 않는다(`run-one.sh` 의 `time_left`). 그래서 149.1분에 스스로 멈췄다.
- 쓴 Claude Code 판(기록의 version): plain · ralph · harness 는 2.1.332, anthropic-ref 는 SDK 에 든 2.1.353(07 "Claude Code 판이 바뀜").

- "처음 실패 전" 은 Web-Bench 공식식 점수다(작업 1부터 처음 실패 전까지 통과 수).
- 비교 결론은 아직 내지 않는다. 04 "분석" 대로 9개 프로젝트의 대응 차이로 판단한다.

## 관찰 — 끝내는 조건이 없는 조건의 헛돌기

- r003 2차: 세션 147개 · 요청 2,396개 · 도구 호출 3,782번. 버퍼 오류 32줄 · 세션 오류 16번 · 한도 막힘 0번.
- r003 2차의 마지막 약 51분(23:51 ~ 00:42)은 같은 일을 되풀이했다. 세션 72~132 가 "regression check passes, remaining 3 features still blocked by tooling" 커밋만 60개 남겼다.
- r004(ralph)는 "Plan: re-verify at 0.0.1xx (spec unchanged, 97/97, build OK)" 커밋을 212개 남겼다(빌드 기록 268개).
- 둘 다 끝내는 조건이 없는 구조가 상한까지 시간을 쓰는 모습이다. 이 시간의 토큰도 그 조건의 비용으로 센다.

## r003 이 5시간 한도에 막힘

**현상.** `logs/ref.log` 에 같은 줄이 350번 나왔다.
```
You've hit your 5-hour limit · resets 10:10pm (Asia/Seoul)
```
- 기록 시각으로 21:33:25 ~ 22:09:55(UTC 12:33:25 ~ 13:09:55). 150분 가운데 약 36분이다.
- 참고 구현은 세션이 끝나면 3초 뒤 다시 연다(`AUTO_CONTINUE_DELAY_SECONDS = 3`, 반복 상한 기본 없음). 그래서 막힌 동안 세션이 열리자마자 실패했다. 실행 전체의 세션 수는 94개다.

**처리.** 인프라 실패로 적고 한 번 다시 돌린다. 04 "등록 뒤 변경" 의 사용량 보호 줄("한도로 막힌 실행은 infra 로 적고 다시")을 따른다.

**원인.**
- 보호 규칙은 시작 때 "5시간 한도 70% 미만" 만 봤다.
- r003 은 46% 에서 시작해 95분 만에 100% 에 닿았다. 기록은 `progress.log` 의 시작 전 사용량 줄과 위 한도 줄이다.
- 같은 5시간 창은 사용자의 다른 작업 · 이 실험을 지켜본 세션과 함께 쓴다. 각각의 몫은 나눠 재지 못했다(확인하지 못함).

## r003 의 다른 관찰 — SDK 버퍼 오류

**현상.** 같은 기록에 다음 오류가 179줄 있다. "Session encountered an error" 는 89번이고, 한도에 막히기 전에도 67번 났다. Opus 파일럿(`dom`)의 참고 구현에서는 0번이었다.
```
Error during agent session: Failed to decode JSON: JSON message exceeded maximum buffer size of 1048576 bytes...
```

**처리.** 바꾸지 않는다.
- 이것은 참고 구현 원본과 SDK 기본값이 내는 동작이다.
- 하네스의 고정 판 결함(실행기 JSON 줄바꿈, 현장 기록 33)도 하네스 몫으로 센다. 같은 기준을 쓴다.
- 무엇이 1MB 를 넘었는지는 확인하지 못했다.
- 분석에서 이 조건의 점수를 읽을 때 함께 보고한다.
