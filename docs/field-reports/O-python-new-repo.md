# 보고 O — Python 새 저장소, 설계부터 (12건 중 O1~O6)

목차: [README](README.md) · 이어서: [O7~O12](O-python-new-repo-2.md)

## 현장

- 하네스 0.3.8. Python 백엔드 + 서버 렌더링 웹을 새 저장소에 만드는 현장이다.
- generic 프리셋, 커밋으로 운용, 순차 루프.
- 같은 구독을 쓰는 다른 저장소의 루프와 병행했다.
- 설계(1A)부터 시작했다. 독립 검토 지적 15건을 반영하고 기능 22개를 원장에 넣었다.
- 첫 루프에서 5개가 모두 첫 시도에 통과했다(반려 0).
- 예상 멈춤(N2)은 세션 88%에서 "다음 기능이 최대 24%p" 를 보고 의도대로 멈췄다.
- 측정(첫 루프): 기능 5개 · 바퀴 5 · 에이전트 40개 · 하위 에이전트 토큰 약 139만 · 2시간 27분.
  - 기능당 출력 토큰 36k~127k, 세션 사용량 12~24%p.
  - 첫 통과까지 6~78분(세션이 쉰 시간 포함).
- 보고에서 뺀 것: 처음에 `.claude/settings.local.json` 이 무시 목록에 없다고 봤다. init 이 이미 `.git/info/exclude` 에 넣고 있었다(`lib/permissions.sh:57-60`).

반영 커밋: O1~O10 은 `b336b19`(플러그인 0.3.9), O11 은 `894fc3e`, O12 는 `02db8bb`(0.3.10, 보고 Q7 과 같은 반영)다.

## O1 — 요구 하나를 기능 하나에만 맡길 수 있었다

**보고.**
- 요구 추적 표가 요구 하나에 기능 하나만 받는다.
- 여러 기능에 걸친 요구가 있다. 예: 감사 로그 = 이관 트리거 + 전이마다 기록.
- 이것을 적으려고 1차 요구 문서의 요구를 세부 ID 로 쪼갰다(25 → 31). 도구에 맞추려고 원천 문서를 고친 셈이다.
- 같은 요구를 두 줄로 적으면 "두 번 있다" 로 막힌다.

**확인.**
- 맞음 — 기능 칸을 id 하나로 비교했다.
- 기본 동작 점검 표는 쉼표 목록을 받는다. 두 표의 규칙이 달랐다.

**원인.**
- `design check` 의 요구 추적 검사(`lib/design.sh`)가 기능 칸 전체를 기능 id 하나로 보고 기능 분해와 맞췄다.
- 같은 요구 ID 가 두 줄이면 중복으로 막았다. 그래서 나눠 맡는 것을 적을 길이 없었다.

**반영.**
- 요구 추적의 기능 칸과 구성 요소 칸이 쉼표 목록을 받는다(`lib/design.sh`, 설계 양식 `design/templates/design.md` 의 안내 주석).
- id 마다 기능 분해에 있는지 본다.
- 기능별 요구 수(`design trace` · 과부하 경고)는 기능마다 하나로 센다.
- "범위 밖" 은 기능 id 와 섞지 않는다. 일부만 범위 밖이면 요구를 나눈다.

**왜 이렇게 고쳤나.**
- 확인 칸의 근거: 같은 설계 문서의 기본 동작 점검 표는 이미 쉼표 목록을 받았다. 요구 추적만 달랐다.
- 시험 주석의 근거: "도구에 맞추려고 1차 문서의 요구를 쪼갰다" — 원천 문서를 고치지 않게 도구 쪽을 넓혔다.
- "범위 밖" 을 기능 id 와 섞지 않는 이유는 확인하지 못함 — 당시 기록에 없다.

**시험.** `test_design_trace_lets_features_share_a_requirement` (`b336b19`)

## O2 — 기능 사이의 앞뒤(dependsOn)를 설계에서 옮길 수 없었다

**보고.**
- 기능 분해 표에 앞 기능 열이 없다. 그래서 `design import` 가 의존(dependsOn)을 옮기지 못한다.
- 22개 기능이 원장 순서에만 기대고 있다. 예: 이관 기능은 골격 기능이 만든 pyproject 가 필요하다.
- 순차 루프에서는 맞다. parallel ≥ 2 면 앞 기능 전에 시작할 수 있다.

**확인.** 맞음 — 보고 J3 과 같다.

**원인.**
- 기능 분해 표가 id · 설명 · acceptance · 화면 네 칸뿐이었다(`design/templates/design.md`).
- 원장에는 `--depends-on` 이 이미 있었지만(보고 H), import 가 채울 원천이 없었다.

**반영.**
- 기능 분해에 선택 열 "앞 기능" 을 두었다. import 가 `--depends-on` 으로 옮긴다(`commands/design.sh`, `lib/design.sh`).
- 앞 기능은 표에서 위에 있거나 원장에 이미 있는 기능만 받는다.
- 선택 열(앞 기능 · 워크스페이스)은 자리 대신 머리줄 이름으로 찾는다.

**왜 이렇게 고쳤나.**
- 설명 글의 `(앞: …)` 을 읽지 않고 열을 둔 이유: 그 표기는 하네스 형식이 아니라 현장 관례였다. J3 에서 이미 "설명 글을 파싱하기보다 앞 기능 열" 을 권했다([J3](J-monorepo-first-loop.md)).
- 위에 있는 기능만 받는 이유: import 가 위에서부터 넣으므로 표 안에서 순환이 생기지 않는다(`lib/design.sh` 주석).
- 머리줄 이름으로 찾는 이유: 열이 없는 예전 문서도, 선택 열을 어느 자리에 둔 문서도 그대로 읽는다(`lib/design.sh` 주석).

**시험.** `test_design_import_carries_depends_on_column` (`b336b19`)

## O3 — Python 프리셋이 없었다

**보고.**
- Python 프리셋이 없다. generic 은 공통 기준(C1~C5)만 있고 기본 동작 점검이 비어 있다.
- project.json 에 `"language": "python"` 을 두면 "언어를 고르는 프리셋이 아니다" 로 거부된다.
- spring 프리셋의 기본 동작 점검(S1~S9)과 backend · frontend 기준을 project.json 에 손으로 옮겼다.
- `backend.md` 의 B9 는 Java · Kotlin 표현만 적는다.

**확인.** 맞음.

**원인.**
- 프리셋이 generic · spring · nextjs · android · unreal 뿐이었다.
- `language` 는 프리셋이 밝힌 언어 층(보고 K3) 안에서만 고른다. generic 에는 언어 층이 없어 거부됐다.

**반영.**
- `presets/python.json`: uv · pytest · ruff, 기준 common + backend, 기본 동작 S1~S9, Python 테스트 약화 패턴(`testGuard`).
- init 이 `pyproject.toml` 로 이 프리셋을 고른다(`lib/detect.sh`).
- `design/criteria/backend.md` B9 에 (Python) 줄을 더했다.
- 기준의 언어별 줄은 다른 프리셋의 언어 줄도 뺀다(`lib/criteria.sh`).
- generic 에 `language: python` 을 두면 오류가 `"preset": "python"` 을 가리킨다(`lib/common.sh`).

**왜 이렇게 고쳤나.**
- 다른 프리셋의 언어 줄을 빼는 이유: Spring 프로젝트에 Python 줄이 실리지 않게 하려는 것이다. 구현 프롬프트 크기는 그대로다.
- 컴파일 명령을 두지 않은 이유: Python 은 컴파일 단계가 없다. 타입 검사를 쓰면 `compileCommand` 에 mypy · pyright 를 넣는다(`presets/python.json` `_about`).
- 서버를 기준으로 기준 · 점검을 든 이유: 서버가 아닌 도구 저장소면 점검 항목을 "해당 없음" 으로 두고 맞지 않는 기준은 프로젝트 설정으로 뺀다(같은 `_about`).

**시험.** `test_python_preset_is_detected_and_keeps_python_lines`, `test_spring_criteria_drop_python_lines_even_without_language` (`b336b19`)

## O4 — 새 저장소에서는 빌드 명령을 비워 둔 사이 게이트가 돌지 않았다

**보고.**
- 새 저장소에서는 init 이 빌드 파일을 못 찾아 빌드 명령을 비워 둔다.
- 첫 기능(골격) 뒤에 사람이 채워야 한다.
- 채우기 전에 지난 기능에는 전체 테스트(audit) · 포맷 게이트가 없다.
- 이번에는 첫 루프의 5개가 그렇게 지났다. 검증자 후속 과제가 알려 줘서 루프 뒤에 채웠다.

**확인.** 맞음 — 루프 전에 채우면 사전 점검이 멈춘다.

**원인.**
- init 은 저장소의 빌드 파일을 보고 프리셋 · 포매터를 채운다. 빌드 파일이 없으면 고를 것이 없다.
- 명령을 미리 채우면 그 명령이 돌 파일(pyproject.toml)이 없어 사전 점검이 실패한다.
- 그래서 "비워 둔다 → 사람이 채운다" 사이에 지나간 기능은 게이트를 받지 못했다.

**반영.**
- `build.requiresFiles`(python 프리셋은 `pyproject.toml`): 그 파일이 없으면 그 폴더의 빌드 명령을 건너뛴다(`lib/workspaces.sh`).
- 사전 점검 · `ci` 가 건너뛴다고 알린다(`commands/feature/prepare.sh`, `commands/ci.sh`).
- 파일을 만든 기능의 게이트부터 돈다. 사람이 채우는 사이가 없다.
- 한 번 생긴 파일(HEAD · 기준선에 있다)이 없어지면 건너뛰지 않는다.
- 프리셋에 명령이 없는 스택은 사전 점검이 init 의 포매터 감지(`detect_format_commands`, `lib/detect.sh`)를 다시 돌려 채울 값을 보인다.

**왜 이렇게 고쳤나.**
- 한 번 생긴 파일을 따지는 이유: 빌드 파일을 지워 게이트를 피하지 못하게 한다(`lib/workspaces.sh` 주석).
- 채울 값을 보이기만 하는 이유: 채우는 것은 사람이다. 허용 규칙도 다시 만들어야 한다(`commands/feature/prepare.sh` 주석).
- 포매터는 빌드 파일에 이미 설정된 것만 쓴다. 없는 도구를 기본값으로 넣으면 모든 기능이 그 게이트에서 막힌다(`lib/detect.sh` 주석).

**시험.** `test_build_commands_wait_for_required_build_file`, `test_preflight_notes_missing_test_command_and_detected_formatter` (`b336b19`)

## O5 — 사전 점검이 사용량을 보지 않아, 한도 위에서 루프가 시작했다

**보고.**
- 사전 점검이 사용량을 보지 않는다.
- 주간 93%(기준 90%)에서 `feature preflight` 는 통과했다.
- 루프는 실행기 5개(하위 에이전트 토큰 25,980, 38초)를 띄운 뒤 첫 바퀴 전에 usage-limit 으로 멈췄다.

**확인.** 맞음 — 루프만 바퀴마다 사용량을 읽었다.

**원인.** 사용량 확인(`loop.usageStopPercent`)이 워크플로(`workflows/feature-loop.js`)의 바퀴 사이에만 있었다. 사전 점검(`commands/feature/prepare.sh`)에는 없었다.

**반영.**
- 사전 점검이 사용량을 읽는다(`claude /usage`, 모델 호출 없음). 기준 이상이면 실패하고 리셋 시각을 보인다.
- 워크플로는 사전 점검 실행기 하나로 멈춘다.
- `loop run --wait-for-reset` 은 사용량만 막았으면 기준 아래로 내려올 때까지 기다렸다가 돈다(`commands/loop.sh`).

**왜 이렇게 고쳤나.**
- 사전 점검이 보지 않으면 실행기 여럿을 띄운 뒤 첫 바퀴 전에 멈춰, 같은 계정의 다른 세션 몫을 쓴다(`commands/feature/prepare.sh` 주석).
- 사용량을 읽지 못하면(구독이 아님 등) 막지 않는다(같은 주석). 그 까닭은 확인하지 못함 — 당시 기록에 없다.

**시험.** `test_loop_preflight_waits_when_usage_is_over_the_stop_line`, `tests/workflow-sim-recovery.mjs` 실행 4 (`b336b19`)

## O6 — 같은 계정의 두 루프가 사용량을 나눌 방법이 없었다

**보고.**
- 같은 구독을 쓰는 두 저장소의 루프가 계정 한도를 나눠 쓴다.
- 기능 하나에 세션 사용량 12~24%p 가 들었다.
- 멈춤 기준은 계정 전체 사용량만 본다. 한 루프가 마감이 있는 다른 저장소 루프의 몫까지 쓸 수 있다.

**확인.** 현장 관찰.

**원인.** 루프의 멈춤 기준(`loop.usageStopPercent`)이 계정 전체 사용량(%)만 비교했다. 이 루프가 얼마나 썼는지는 세지 않았다.

**반영.**
- `loop.usageBudgetPercent`(기본 0 = 끔, `presets/_defaults.json`).
- 이 루프를 시작한 뒤 세션 사용량이 오른 폭을 바퀴마다 더한다. 리셋으로 내려간 바퀴는 뺀다(`workflows/feature-loop.js`).
- 그 폭이 예산에 닿거나, 기능 하나가 쓴 최대 폭을 더하면 넘을 것 같으면 다음 기능을 시작하지 않는다.
- 계정 사용량만 보이므로 같은 시간에 다른 세션이 쓴 몫도 들어간다(보수적으로 멈춘다).

**왜 이렇게 고쳤나.**
- 같은 계정의 다른 저장소 루프 몫을 남기려는 것이다(`workflows/feature-loop.js` 주석).
- 저장소별 사용량은 보이지 않는다. 계정 사용량의 오른 폭으로 셀 수밖에 없고, 그래서 다른 세션 몫까지 들어간다(같은 주석).
- 기본을 끈 이유: 값이 사람마다 다르다(`presets/_options.json` 의 선택 기능 목록, 보고 U1).

**시험.** `tests/workflow-sim-recovery.mjs` 실행 10 (`b336b19`)
