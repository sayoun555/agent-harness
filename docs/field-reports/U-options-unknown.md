# 보고 U — 선택 기능이 꺼져 있는 줄 몰랐다 (사용자 질문 1건)

목차: [README](README.md)

T 는 [트러블슈팅](../troubleshooting/README.md)의 번호(T1~)와 헷갈려 건너뛴다.

반영 커밋: `18355c1`(2026-12-02, `harness options`, 플러그인 0.3.15), `f78d542`(같은 날, 입력창 위 상태 한 줄, 0.3.16).

## U1 — 기본으로 꺼 둔 기능을 하네스가 어디서도 말하지 않았다

**보고.**
- 사용자 질문: "하네스는 기본 샌드박스 맞지? 그리고 경량화도 들어가 있고".
- 둘 다 기본은 꺼져 있다는 설명을 들었다.
- 그 뒤의 요청: "그럼 하네스가 안내해야 해, 기능들을".

**확인.**
- 맞음. 기본으로 꺼 둔 이유는 그대로 맞다: 환경을 탐 · 검증을 줄임 · 값이 사람마다 다름.
- 하지만 꺼 둔 기능을 하네스는 어디서도 말하지 않았다(README 뿐).
- 켜는 법도 `.harness/project.json` 의 깊은 경로(`loop.headless.sandbox.enabled`)를 손으로 적는 것뿐이었다.
- 그래서 쓰는 사람은 켜진 줄 알고 돌린다.

**원인.**
- 선택 기능(샌드박스 루프 · 경량 모드 · 병렬 · 사용량 몫 · 디자인 참고 · 실행 렌즈)은 설정 값일 뿐이었다. 목록도, 상태를 보여 주는 명령도 없었다.
- init · 세션 시작 · 루프 사전 점검 어디에도 켜짐 · 꺼짐이 나오지 않았다.
- 쓰는 사람이 그런 기능이 있는 줄도, 지금 꺼져 있는 줄도 몰랐다. 사용자가 물을 때까지 드러나지 않았다(`lib/options.sh` 주석).

**반영.**
- 선택 기능 목록을 한 곳(`presets/_options.json`)에 두었다.
  - 기능마다 무엇 · 언제 켜나 · 왜 기본은 꺼짐 · 범위 · 설정 경로를 적는다.
- `harness options`(`commands/options.sh`)가 그 목록과 지금 상태를 보여 준다.
- 켜도 이 기계에서 돌지 않으면 알린다.
  - 샌드박스 패키지 없음.
  - 실행 렌즈의 화면 명령 없음.
  - 경량 모드가 켜져 있어 병렬이 쓰이지 않음.
- `options on 이름 [값]` · `off 이름` 이 설정을 적고 지운다.
  - 끄면 빈 껍데기를 남기지 않는다.
  - `loop run` 이 도는 중에는 거부한다.
- 알리는 곳은 셋이다.
  - init 끝(처음 끼울 때).
  - 세션 시작 문맥 한 줄(약 210바이트, `commands/hook.sh`).
  - 루프 사전 점검의 첫 줄(`commands/feature/prepare.sh`).
- 기본값은 바꾸지 않았다.
- 뒤이어 입력창 위 band 에 상태 한 줄을 더했다(`hooks/harness-band.tsx`, `feature status --line`, Claude Code 2.1.287 이상).

**왜 이렇게 고쳤나.**
- 목록을 한 파일에 둔 이유: 안내 글과 켜는 경로가 갈라지면 한쪽만 고쳐진다.
- 세션 시작에 상태를 싣는 이유: 에이전트가 "켜져 있어?" 에 맞게 답하려면 상태를 알아야 한다.
- 사전 점검 첫 줄에 싣는 이유: 이번 루프가 어떤 방식으로 도는지 알고 시작하게 한다.
- `loop run` 중에 거부하는 이유: 도는 루프는 시작할 때 읽은 설정으로 끝까지 돈다(`commands/options.sh` 주석).
- 기본값을 바꾸지 않은 이유:
  - 공개 범용 도구에서 샌드박스를 기본으로 켜면 Windows · bubblewrap 없는 Linux 에서 잘 돌던 루프가 시작하지 않는다.
  - 경량 모드를 기본으로 하면 약한 모델에서 검증이 늦어진다.
  - 켜고 끄는 것은 사람이 정한다. 스킬은 사용자가 말할 때만 실행한다.
- band 를 더한 이유: 세션 문맥 줄은 Claude 만 읽어 사람 눈에는 안 보였다(`hooks/harness-band.tsx` 주석, [research/autonomous-coding.md](../research/autonomous-coding.md) "입력창 위 하네스 상태 한 줄").

**시험.**
- `test_options_lists_off_features_with_reasons`, `test_options_on_off_writes_project_config`, `test_options_warn_when_enabled_feature_cannot_run`, `test_options_state_reaches_session_preflight_and_init` (`18355c1`)
- `test_feature_status_line_for_band` (`f78d542`)
- 사전 점검 첫 줄의 상태는 골든 `test_no_workspaces_outputs_are_unchanged` 에도 들어 있다.
- 뒤에 요약 줄이 jq 문법 오류로 빈 결함이 있었다: [T10](../troubleshooting/T10-jq-label-keyword.md).
