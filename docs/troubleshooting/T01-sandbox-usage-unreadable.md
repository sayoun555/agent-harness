# T1. 샌드박스를 켜면 요금제 사용량을 읽지 못해, 사용량 멈춤이 조용히 꺼진다

묶음: 샌드박스 루프 (loop.headless.sandbox, 2026-12) · 목차: [README](README.md) · 공통 배경 · 실험 환경 · 끝까지 돌린 결과: [sandbox-loop.md](sandbox-loop.md)

**배경.**
하네스는 루프가 한 바퀴 돌 때마다 요금제 사용량(세션 · 주간 한도)을 읽는다. 기준(`loop.usageStopPercent`, 기본 90%)을 넘으면 다음 기능을 시작하지 않는다.
읽는 곳은 `harness loop tick` → `lib/usage.sh` 다. `claude -p /usage --output-format json --no-session-persistence` 를 부르고, 결과 글의 `Current session: 13% used` 같은 줄을 읽는다.
이 명령은 루프의 실행기(서브에이전트)가 Bash 로 돌린다.
사용량을 읽지 못하면 막지 않고 그대로 돈다. 구독이 아닌 환경이나 CLI 출력 형식이 바뀐 경우에 루프가 서 버리지 않게 일부러 그렇게 만들었다.

**현상.** 위 실험(허용 목록 없음)의 4번 결과다. 종료 코드는 0 인데 사용량 줄이 없는 JSON 이 나왔다.

```
{"is_error":false,"duration_api_ms":0,"num_turns":0,"stop_reason":null,"session_id":"…","total_cost_usd":0,"usage":{…,"output_tokens":0,"server_…
<sandbox_violations>
deny network-outbound api.anthropic.com:443 (user denied)   (x 여러 차례)
deny network-outbound registry.npmjs.org:443 (user denied)  (x 여러 차례)
deny network-outbound http-intake.logs.us5.datadoghq.com:443 (user denied)
</sandbox_violations>
```

같은 실험의 1~3번은 기대대로였다. 바깥 주소는 막혔고(`curl: (56) CONNECT tunnel failed, response 403`, `deny network-outbound example.com:443`), 홈 폴더 쓰기도 막혔고(`operation not permitted: ~/sbx-probe-<pid>.txt`), 작업 폴더 쓰기는 됐다(`ok`).

**조사 과정.**
1. 가설: 샌드박스가 하네스 자신의 `claude -p /usage` 통신도 막는다.
   실험 결과의 `deny network-outbound api.anthropic.com:443` 로 확인했다. 샌드박스는 Bash 와 그 자식 프로세스의 통신을 모두 허용 목록으로 거른다. Claude Code 문서에도 "applies to all subprocess commands" 라고 되어 있다.
   하네스 명령도 루프 안에서는 Bash 의 자식 프로세스라 같이 걸린다.
2. 의문: 그러면 루프 자체(모델 호출)는 왜 도는가.
   claude 본체가 모델을 부르는 통신은 Bash 도구 밖이라 샌드박스 범위가 아니다. 그래서 루프는 멀쩡히 돌고 사용량만 못 읽는다. 겉으로는 아무 일도 없어 보이는 이유다.
3. 무엇을 열어야 하는가. 막힌 주소는 세 개였다.
   `api.anthropic.com` 하나만 열고 다시 돌렸다. 아래처럼 사용량이 읽혔다.
   ```
   Current session: 13% used · resets Dec 2 at 6am (Asia/Seoul)
   Current week (all models): 2% used · resets Dec 8 at 9pm (Asia/Seoul)
   ```
   `registry.npmjs.org`(업데이트 확인으로 보인다) · `datadoghq.com`(원격 측정)은 여전히 막혔지만 결과에 영향이 없었다. 그래서 열지 않는다.
4. 서브에이전트도 같은 샌드박스인가.
   같은 실험에서 Agent 도구로 띄운 서브에이전트에게 `curl https://example.com` 을 시켰다. 똑같이 `deny network-outbound example.com:443` 로 막혔다. 루프의 구현자 · 검증자 · 실행기 모두 같은 샌드박스에 갇힌다.

**원인.**
샌드박스가 하네스 자신의 사용량 읽기 통신(`api.anthropic.com`)까지 막았다.
하네스는 사용량을 읽지 못하면 막지 않고 그대로 도는 설계라, 실패가 열린 쪽으로 났다(fail-open).
결과적으로 "읽지 못함 → 그대로 돈다" 가 되어 계정 한도 보호가 꺼진 줄 모르게 된다.
샌드박스를 넣기 전에는 그 경로가 막힐 일이 없었기 때문에 드러나지 않았다.

**해결.** 샌드박스 설정을 만들 때 `api.anthropic.com` 을 늘 허용 목록에 넣는다. 설정으로 빼지 못하게 코드에 둔다(`lib/sandbox.sh`).

```bash
readonly SANDBOX_HARNESS_DOMAIN="api.anthropic.com"
…
network: {allowedDomains: (all("allowedDomains") + [$api] | unique)},
```

**버린 방법.**

| 방법 | 버린 이유 |
|---|---|
| 프로젝트 설정(`allowedDomains`)에 사용자가 적게 하기 | 적는 걸 잊으면 사용량 보호가 조용히 꺼진다. 실패가 열린 쪽으로 나는 설정을 사람의 기억에 맡기지 않는다. 하네스가 스스로 필요한 통신은 하네스가 연다 |
| 사용량을 샌드박스 밖(`loop run` 셸)에서 읽어 파일로 넘기기 | 대화 세션에서 도는 루프(스킬)는 `loop run` 을 거치지 않는다. 읽는 경로가 둘로 갈라진다. 실행기가 읽는 지금 경로 하나를 유지한다 |
| 사용량을 못 읽으면 루프를 막기(fail-closed) | 구독이 아닌 환경(API 키) · CLI 형식 변경에서 루프가 영영 서 버린다. 원래 설계 이유가 그대로 남아 있다 |

**대가.** 에이전트의 셸도 `api.anthropic.com` 에 닿는다. 그 주소는 claude 본체가 이미 통신하는 곳이고 Anthropic API 만 받는다. 그래서 새 반출 통로로 보지 않았다.

**확인.**
- 위 3번 실험에서 사용량이 읽혔다.
- 실제 샌드박스 루프(아래 "끝까지 돌린 결과")에서도 바퀴마다 세션 · 주간 % 가 결과에 남았다(`"usage":"세션 34% · 주간(전체) 4% · …"`).
- `test_loop_run_passes_sandbox_settings` 가 넘기는 설정에 `api.anthropic.com` 이 늘 들어가는지 본다.

**배운 점.** 새 격리 계층을 넣으면 먼저 "막혀도 조용히 넘어가는(fail-open) 경로" 를 찾는다. 그런 경로는 실패가 보이지 않는다.
