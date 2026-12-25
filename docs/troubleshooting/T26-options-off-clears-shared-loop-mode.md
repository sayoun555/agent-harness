# T26 — 단독 모드인데 선택 기능이 "꺼짐" 이고, `options off light` 가 단독을 지웠다

[목차](README.md)

## 배경

단독 모드(`loop.mode: "solo"`, [설계](../design/solo-mode.md))를 만들고 워크플로우 문서의 "실제 예시" 를 예제 저장소에서 돌리던 중이었다.

선택 기능 안내(`lib/options.sh`, 목록은 `presets/_options.json`)는 기본으로 꺼 둔 기능마다 켜짐 · 꺼짐을 알린다. 세션 시작 · 루프 사전 점검 첫 줄 · 상태 줄(입력창 위 band)이 이 목록을 쓴다. `harness options on|off 이름` 은 그 기능의 설정 경로에 값을 적거나 지운다.

경량 모드는 `kind: "equals"` 항목이다 — `loop.mode` 가 `"light"` 면 켜짐. 단독 모드도 같은 경로 `loop.mode` 를 쓴다.

## 현상

예제 저장소의 `.harness/project.json` 은 `loop.mode: "solo"` 다(단독 모드를 구현한 작업 트리, 목록을 고치기 전).

```
$ harness feature status --line
🧭 하네스 통과 2/2 · 확인할 결정 1 · 선택 기능 꺼짐

$ harness feature preflight --json | jq -r '.notes[0]'
선택 기능 — 켜짐: 없음 / 꺼짐: 샌드박스 루프 · 경량 모드 · 병렬 구현 · … (무엇인지 · 켜는 법: harness options)
```

단독으로 도는데 "켜짐: 없음" 이다. 사람은 루프가 표준으로 돈다고 읽는다.

고치기 전 하네스(0.3.26)로 경량을 끄면:

```
$ harness options off light
⏹ 껐다: 경량 모드 — 기본값으로 돌렸다
   .harness/project.json 을 커밋한다 — 팀원 · 다른 기계의 루프가 같은 설정을 받는다
$ jq .loop.mode .harness/project.json
null
```

켜져 있지도 않은 경량을 "껐다" 고 하고, 실제로는 단독 모드를 지워 표준으로 돌렸다.

## 조사 과정

1. 가설: 상태 줄이 `loop.mode` 를 직접 읽는다 → 틀렸다. `status_line_json` 은 `options_state_json` 의 켜진 기능 이름을 쓴다. 목록(`_options.json`)에 단독 항목이 없으니 켜진 것이 없다.
2. 가설: `options off` 는 켜진 기능만 끈다 → 틀렸다. `commands/options.sh:cmd_off` 는 상태를 보지 않고 그 경로를 지운다(`unset_place`). 지운 뒤에도 켜져 있을 때만 꺼진 값을 다시 적는다.
3. 확인: `bool` · `count` 처럼 경로를 혼자 쓰는 기능은 "꺼진 것을 다시 끄기" 가 해가 없다. `equals` 는 경로를 다른 값과 나눠 쓴다 — 경로를 지우면 다른 값(단독)도 사라진다.

## 원인

- `presets/_options.json` 에 단독 모드 항목이 없었다. 단독 모드를 만들며 설정 점검(`check_mode_config`) · 기록 · 지시는 고쳤지만, 선택 기능 목록은 `loop.mode` 를 경량만의 것으로 알고 있었다.
- `commands/options.sh:cmd_off` 가 꺼진 기능에도 경로를 지웠다. `loop.mode` 를 쓰는 값이 `light` 하나뿐이던 동안은 드러나지 않았다 — 지울 다른 값이 없었다.

## 해결

1. 목록에 단독 모드 항목을 더했다(`id: solo`, `kind: equals`, `on: "solo"`). 무엇 · 언제 · 왜 꺼 두나 · 병렬을 쓰지 않음(overrides) · 기능마다 전체 테스트 권함(recommends)은 경량과 같은 근거로 적었다. 왜 꺼 두나에는 "품질은 아직 벤치마크로 확인하지 못했다" 를 넣었다 — 확인한 것만 적는다.
2. `cmd_off` 는 워크스페이스마다가 아닌 기능이 이미 꺼져 있으면 설정을 건드리지 않고 알린다.

```bash
# 전: 상태를 보지 않고 지운다
places=(-)
...
unset_place "$place" "$path"

# 후: 꺼져 있으면 그대로 두고 지금 값을 보여 준다
places=(-)
if ! reload_state_of "$id" | jq -e '.enabled' >/dev/null; then
  reload_state_of "$id" | jq -r --argjson p "$path" '"이미 꺼져 있다: \(.title)" + (…" — 지금 loop.mode = \"solo\""…)'
  return 0
fi
```

- 왜 모든 kind 에 거는가: 꺼진 기능을 다시 끄는 것은 어느 kind 든 할 일이 없다. `equals` 만 가르면 다음에 경로를 나눠 쓰는 kind 가 생길 때 또 빠진다.
- 왜 종료 0 인가: 사람이 원한 상태(경량 꺼짐)는 이미 이루어져 있다. 실패로 끝내면 스크립트가 멈춘다.
- 왜 지금 값을 보여 주나: "꺼져 있다" 만 보면 경량을 끄려던 사람이 왜 루프가 여전히 검증을 미루는지 모른다. 단독이 켜져 있음을 알려야 한다.

고친 뒤:

```
$ harness options off light
이미 꺼져 있다: 경량 모드 — 지금 loop.mode = "solo"
$ jq -c .loop.mode .harness/project.json
"solo"
$ harness feature status --line
🧭 하네스 통과 2/2 · 확인할 결정 1 · 켜짐: 단독 모드
```

## 버린 방법

| 방법 | 버린 이유 |
|---|---|
| 경량 항목을 "모드" 항목 하나로 바꾸고 값(light · solo)을 받게 | `equals` 기능은 값을 받지 않는다는 규칙(`value_json`)과 시험 · 안내 문장이 모두 바뀐다. 켜짐 줄에 "모드(solo)" 처럼 나와 무엇이 켜졌는지 덜 드러난다 |
| `cmd_off` 에서 `equals` 일 때만 경로 값을 견주어 지우기 | 위 "왜 모든 kind" 와 같다. 꺼진 기능을 끄는 일은 어느 kind 든 없어도 된다 |
| 꺼진 기능을 끄면 종료 2 | 원한 상태가 이미 이루어져 있다. 끄는 명령을 되풀이하는 스크립트가 깨진다 |

## 확인

- `test_options_light_and_solo_share_loop_mode` — 단독을 켜면 상태 줄 · 사전 점검이 "켜짐: 단독 모드", `off light` 는 단독을 지우지 않는다, 경량을 켜면 단독은 꺼짐, 경량을 끄면 `loop.mode` 가 지워진다.
- `test_options_lists_off_features_with_reasons` · `test_options_state_reaches_session_preflight_and_init` — 목록 순서와 "꺼짐" 줄에 단독 모드.
- 골든 `nextjs-preflight.txt` · `spring-preflight.txt` — 사전 점검 첫 줄에 단독 모드가 더해진 것 말고는 그대로.
- `HARNESS_TEST_FILTER='no_workspaces|solo|decisions|assume|loop_mode|light_mode|options'` → 통과 22 · 실패 0.

## 배운 점

- 설정 값 하나에 새 값(모드)을 더하면, 그 값을 읽는 곳만이 아니라 **그 경로를 "켜짐 · 꺼짐" 으로 아는 곳**(선택 기능 목록 · 상태 줄 · `options off`)을 함께 찾는다. `grep '"mode"' presets/_options.json` 이 첫 확인이다.
- 끄기 · 지우기 명령은 "지금 켜져 있는가" 를 먼저 본다. 경로를 나눠 쓰는 설정에서 무조건 지우기는 남의 값을 지운다.
- 문서의 "실제 예시" 를 실제로 돌리는 것이 시험이 됐다 — 꾸며 쓴 예시였으면 지나쳤다.
