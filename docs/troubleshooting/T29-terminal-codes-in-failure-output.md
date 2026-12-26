# T29. 실패 출력에 터미널 제어 문자가 섞여 원장 · 프롬프트로 갔다

## 배경

인수 시험 이의(0.3.29)를 실제 벤치로 확인하려고 탐침 출발점을 만들고 있었다. 모델은 부르지 않았다.
`feature dispute` 는 그 기능의 acceptance 를 다시 돌린다. 실패하면 출력 끝 60줄을 `dispute.failure` 에 남긴다.
이 글은 시험 주인의 프롬프트로 간다. 같은 `STEP_OUTPUT`(`lib/cli.sh:run_step`)이 게이트 실패의 `lastFailure` 로 구현자 프롬프트에도 간다.

## 현상

Web-Bench expression-editor 의 task-18 출발점에서 이의를 걸었다.

```text
$ bash .harness/bin/harness feature dispute task-18 --reason "시험이 요구와 다르다(탐침이 일부러 건 이의)"
⚖️ dispute task-18 → disputed (시험 주인이 판정한다). …
$ jq -c '.features[] | select(.id=="task-18") | .dispute.failure[0:200]' .harness/features.json
"\n\u001b[1A\u001b[2K  10) [chromium] › acceptance/task-18.spec.js:73:1 › completing an operator and a variable keeps syntax highlighting \n\n    Error: \u001b[2mexpect(\u001b[22m\u001b[31mreceived\u001b[39m\u001b[2m).\u001b[22mtoEqual\u001b[2m(\u001b[22"
```

후속 실험 f09 의 `trace.jsonl` 에도 같은 코드(`\u001b[2mexpect(` · `\u001b[31mlocator`)가 남아 있었다. 실제 무인 실행에서도 일어나는 일이다.

## 조사 과정

1. **가설: 셸의 터미널 변수 때문이다(틀림).** 이 셸에는 `COLORTERM=truecolor` · `TERM=xterm-256color` 가 있었다.
   같은 Playwright 명령을 출력을 파일로 받으며 세 번 돌려 ESC 가 든 줄을 셌다(전체 301줄).

   | 환경 | ESC 가 든 줄 |
   |---|---|
   | 그대로 | 97 |
   | `COLORTERM` 뺌 | 97 |
   | `COLORTERM` · `TERM` 뺌 | 97 |

2. **가설: 색을 끄는 변수로 막을 수 있다(틀림).**

   | 환경 | ESC 가 든 줄 |
   |---|---|
   | `FORCE_COLOR=0` | 97 |
   | `NO_COLOR=1` | 121 |

3. **출력을 봤다.** 첫 줄부터 `^[[1A^[[2K[1/12] [chromium] …` 다. 이 시험의 설정은 `reporter: 'line'` 이다(`acceptance/playwright.config.js:17`).

## 원인

- Playwright 의 `line` 보고기는 출력이 터미널이 아니어도 줄을 덮어쓰는 커서 코드(`ESC[1A` · `ESC[2K`)를 낸다.
- 실패한 단언의 메시지(`expect(received).toEqual(…)`)에는 색 코드가 붙는다. 위 실험에서 환경 변수로는 꺼지지 않았다.
- 하네스는 명령 출력의 끝 N 줄을 그대로 `STEP_OUTPUT` 에 담았다. 그래서 이 코드가 원장 · 구현자 프롬프트 · 시험 주인 프롬프트 · 보고서까지 갔다.
- 그동안 드러나지 않은 까닭은 확인하지 못함이다. 지난 후속 실행 아홉 개의 원장(`features.json`)에는 ESC 가 없었고 trace 하나(f09)에만 있었다. 실패 끝 줄이 단언 메시지가 아닌 경우가 많았을 수 있다.

## 해결

출력을 받는 한곳(`run_step`)에서 걷어 낸다. 원본 로그 파일(`STEP_LOG`)은 그대로 둔다.

```bash
# 전
STEP_OUTPUT="$(tail -n "$(cfg '.loop.failureTailLines')" "$STEP_LOG")"
# 뒤
STEP_OUTPUT="$(tail -n "$(cfg '.loop.failureTailLines')" "$STEP_LOG" | strip_terminal_codes)"   # 원본 로그는 그대로 둔다
```

```bash
# lib/common.sh
strip_terminal_codes() { LC_ALL=C sed $'s#\x1b\\[[0-9;?]*[ -/]*[@-~]##g'; }
```

선택마다 까닭:

- **받는 곳에서 걷어 낸다.** 실패 출력은 `STEP_OUTPUT` 하나로 게이트 · 이의 · 보고서에 퍼진다. 이의에서만 걷어 내면 `lastFailure` 에는 그대로 남는다.
- **원본 로그는 그대로 둔다.** 사람이 로그를 터미널로 열면 색이 도움이 된다. 걷어 낸 글은 원장과 프롬프트에만 쓴다.
- **정규식은 CSI 전체다.** ECMA-48 CSI 모양(`ESC [`, 매개 바이트 `0-9;?`, 중간 바이트 `0x20–0x2F`, 끝 바이트 `0x40–0x7E`)이다. 색(`m`)만이 아니라 커서 이동(`A`) · 줄 지우기(`K`) · 커서 숨기기(`?25l`)도 걷는다. 현상의 출력에 셋 다 있었다.
- **`LC_ALL=C`:** 바이트로 다룬다. UTF-8 로케일의 BSD sed 는 잘린 멀티바이트(끝 N 줄 자르기)에서 멈출 수 있다. 한글은 그대로 지나가는 것을 확인했다(아래).
- **구분자 `#`:** 괄호 식 안에 `/` 가 있다. 구분자와 같은 글자를 괄호 안에서 어떻게 읽는지가 sed 마다 다를 수 있어 피했다.

## 버린 방법

| 방법 | 버린 까닭 |
|---|---|
| 명령을 돌릴 때 `FORCE_COLOR=0` · `NO_COLOR=1` 을 준다 | 실험에서 줄지 않았다(97 · 121). 도구마다 따르는 변수도 다르다 |
| 이의(`dispute.failure`)에서만 걷어 낸다 | 같은 글이 게이트 실패(`lastFailure`)로 구현자에게도 간다. 땜빵이다 |
| acceptance 의 보고기를 `list` 로 바꾸게 한다 | 사용자 · 계획 단계가 쓴 시험 설정을 하네스가 정하는 것이다. 색 코드는 단언 메시지에도 있어 남는다 |
| 원본 로그까지 걷어 낸다 | 사람이 볼 때의 색을 잃는다. 원장 · 프롬프트에만 쓰면 충분하다 |

## 확인

- `tests/run.sh` 의 `test_step_output_drops_terminal_codes`: 색 · 커서 코드를 내며 실패하는 시험에 이의를 걸고, `dispute.failure` 에 ESC 가 없고 "FAIL 한글" 은 남는지 본다.
- 손으로 확인(BSD sed, macOS): `printf '\033[31mFAIL\033[0m x 한글\n\033[1A\033[2Kdone \033[?25l/ok\n' | strip_terminal_codes` → `FAIL x 한글` · `done /ok`.
- GNU sed 로는 이 기계에서 돌려 보지 못했다(확인하지 못함). CI 의 Linux · Windows 단계가 같은 단위 시험을 돈다.
- 전체 시험(작업 트리 복사본, 2026-12-27): 통과 386 · 실패 0, 워크플로우 모의 실행 6개 통과.

## 배운 점

- 명령 출력을 사람이 아닌 모델에게 넘길 때는, 출력이 터미널이 아니어도 제어 문자가 섞일 수 있다고 본다. 넘기기 전에 걷어 낸다.
- "환경 변수로 색을 끈다" 는 도구마다 다르다. 끄는 변수를 고르기 전에 실제 출력을 세어 본다.
