# T38. Claude Code 가 /usage 문구를 바꾸자 한도에서 멈추는 보호가 말없이 꺼졌다

## 배경

루프는 요금제 한도에 걸려 기능 중간에 끊기지 않게, 바퀴마다 사용량을 읽고 기준(`loop.usageStopPercent`, 기본 90%) 이상이면 다음 기능을 시작하지 않는다. 값은 `claude -p /usage` 가 내는 글에서 읽는다(`lib/usage.sh:usage_from_text`). 기계가 읽는 형식은 따로 없다.

큰 저장소 비교([research 23](../research/harness-comparison/23-large-project.md))의 실행기를 싼 모델로 시험하던 중이었다. 실행 앞뒤의 사용량을 적어 두게 했다.

## 현상

사용량 칸에 Fable 주간 한도 하나만 남았다.

```
{"result":"ok","limits":[{"name":"Current week (Fable)","percent":0,"resets":"Jan 5, 2027 at 9pm (Asia/Seoul)"}],"highest":0,"stopPercent":90,"stop":false,"summary":"주간(Fable) 0%"}
```

`result` 는 `ok` 이고 `stop` 은 `false` 다. 세션 한도가 95% 여도 똑같이 나왔을 것이다.

## 조사 과정

1. **가설: 계정의 한도가 바뀌었다.** 틀렸다. 사람이 보는 `/usage` 에는 세션 · 전체 주간이 그대로 있었다.
2. **원문을 봤다.** 같은 시각에 두 판을 나란히 불렀다.

   ```
   2.1.332  Current session: 9% used · resets Dec 30 at 4:20pm (Asia/Seoul)
   2.1.356  Current session: 8% used · 2h 40m of 5h · resets Dec 30 at 4:20pm (Asia/Seoul)
   2.1.356  Current week (all models): 6% used · day 1 of 7 · resets Jan 5, 2027 at 9pm (Asia/Seoul)
   2.1.356  Current week (Fable): 0% used · resets Jan 5, 2027 at 9pm (Asia/Seoul)
   ```

   새 판은 `used` 와 `resets` 사이에 지난 시간을 끼웠다. 쓴 것이 없는 한도(Fable)에는 끼우지 않았다.

## 원인

읽는 식이 줄 전체를 맞췄다: `% used( · resets …)?$`. 가운데 글이 끼자 그 줄은 "사용량 줄이 아님" 으로 빠졌다. 모두 빠졌다면 `unavailable` 로 알렸을 것이다. 한 줄은 옛 모양 그대로여서 `ok` 가 됐다.

드러나지 않은 까닭:
- 시험은 옛 문구를 흉내 낸 가짜 `claude` 로 돈다. 진짜 문구가 바뀌어도 통과한다.
- 앞 실험은 Claude Code 를 2.1.332 로 묶어 두었다.
- 틀린 결과가 오류가 아니라 "0%, 멈출 필요 없음" 이었다.

## 해결

`lib/usage.sh:usage_from_text`:

- **이름과 % 만 줄 앞에서 읽는다.** 뒤는 모양을 정하지 않고, 리셋 시각은 `resets` 뒤를 따로 찾는다. 왜: 멈출지 정하는 데 필요한 것은 이름과 % 뿐이다. 나머지는 사람에게 보여 줄 글이라 바뀌어도 판단을 망치면 안 된다.
- **읽지 못한 `Current …` 줄이 있으면 요약에 알린다**("읽지 못한 한도 1줄"). 왜: 이 결함의 나쁜 점은 못 읽은 것이 아니라 조용했던 것이다. 요약은 사전 점검 · 루프 진행 줄 · 보고서에 모두 나온다.
- **읽지 못한 줄이 있어도 루프를 멈추지는 않는다.** 왜: 사용량을 아예 못 읽을 때도 돌게 한 기존 원칙과 같다. 문구가 바뀐 날 모든 루프가 서는 쪽이 더 나쁘다고 봤다.

## 버린 방법

| 방법 | 버린 이유 |
|---|---|
| 새 문구를 식에 하나 더 적는다 | 다음 문구에서 똑같이 깨진다 |
| 사용량 API 를 직접 부른다 | 공개 문서가 없는 주소이고 로그인 토큰을 다뤄야 한다 |
| 못 읽은 줄이 있으면 루프를 멈춘다 | 문구만 바뀌어도 모든 루프가 선다 |

## 확인

- `test_usage_reads_new_wording_and_reports_unread_lines`: 새 문구 · 소수점 · 읽지 못한 줄. 변이 M56 을 잡는다.
- 진짜 Claude Code 2.1.356 에서 `세션 9% · 주간(전체) 6% · 주간(Fable) 0%`. 2.1.332 의 문구도 그대로 읽는다.

## 배운 점

- 사람이 읽는 글을 기계가 읽을 때는 필요한 것만 읽고, 못 읽은 것은 센다. "일부만 읽음" 을 "정상" 으로 내면 안 된다.
- 안전장치가 바깥 프로그램의 글에 기대면, 그 프로그램을 올린 뒤 진짜로 한 번 불러 본다. 가짜로 도는 시험은 이것을 잡지 못한다.
