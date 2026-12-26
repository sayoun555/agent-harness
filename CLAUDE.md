# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

프로젝트에 끼워 쓰는 범용 에이전트 하네스다. 코어는 이 저장소에만 있고, 각 프로젝트는 `.harness/project.json` 설정과 원장만 가진다. 기능 목록은 `README.md`, 기능마다 동작 · 설정 · 이유는 `docs/guide/`, 루프 그래프 · 상태 · 소유권은 `docs/ARCHITECTURE.md`, 결정의 근거는 `docs/research/`, 현장에서 나온 문제와 반영은 `docs/field-reports/`, 만들다 부딪힌 문제는 `docs/troubleshooting/`, 기능 설계는 `docs/design/` 에 있다.

## 명령

```bash
bash tests/run.sh                      # 결정론 테스트 전체 (모델 호출 없음, 테스트마다 임시 git 저장소)
bash tests/run.sh 이름조각              # 이름에 이 문자열이 들어간 테스트만 (정규식 아님)
LC_ALL=en_US.UTF-8 bash tests/run.sh   # 로캘이 달라도 같아야 한다 — 푸시 전에 둘 다 돌린다
node tests/workflow-sim.mjs            # 루프 그래프: 에이전트만 가짜, 하네스 명령은 실제 실행
node tests/workflow-sim-parallel.mjs   # 병렬(워크트리 · 충돌)
node tests/workflow-sim-ledger.mjs     # 커밋 없는 운용
node tests/workflow-sim-recovery.mjs   # 복구(전용 에이전트 없음 · 잃은 응답 · 헛도는 반복)
node tests/fuzz-ledger.mjs             # 원장 퍼즈 (--seeds N --steps N --jobs N, 시드로 재현)
node tests/mutation.mjs [--jobs N] [id] # 가드 변이: 차단 가드를 하나씩 꺼서 지정 시험이 실패하는지(tests/mutations.tsv) — 릴리스 전에 손으로, 약 4분
claude plugin validate .               # 플러그인 매니페스트 · 훅 · 에이전트 검사
claude plugin test .                   # mod(hooks/harness-band.tsx) 시험 — tests/mods/*.test.tsx
bash tests/golden/no-workspaces.sh bin/harness tests/golden/no-workspaces   # 골든 다시 만들기 (아래 참고)
```

빌드 단계는 없다. 런타임은 bash · git · jq(필수), node(워크플로우 · 시뮬레이션), claude CLI(선택)다. CI(`.github/workflows/test.yml`)는 손으로만 돈다(`gh workflow run test -f os=ubuntu-latest`, `all` 이면 Ubuntu · macOS · Windows(Git Bash)). 손으로만 두는 까닭: 비공개이던 동안(2026-12-24 공개 전) Actions 분을 쓰고 Windows 는 2배 · macOS 는 10배로 세서 올릴 때마다 돌리면 한 달 몫이 하루에 끝났다. 공개 저장소의 표준 러너는 지금 무료지만 정책은 바뀔 수 있어 그대로 손으로 둔다. 푸시 전 검사는 위 명령을 로컬에서 돌린다.

## 구조 — 여러 파일을 읽어야 보이는 것

**CLI.** `bin/harness` 는 `commands/<명령>.sh` 로 넘기기만 한다. `feature` 는 `commands/feature/*.sh` 를 source 해서 하위 명령을 나눈다. `lib/*.sh` 는 source 전용이다. 명령의 도움말(`harness help 명령`, `--help`)은 그 스크립트의 머리 주석이다 — 사용법을 바꾸면 머리 주석을 고친다. 종료 코드: 0 통과 · 1 게이트 실패 · 2 사용법 · 3 설정 오류(`lib/common.sh`), `loop run` 은 4(이미 실행 중)도 쓴다.

**설정.** `presets/_defaults.json` → `presets/<preset>.json` → `presets/addons/*.json` → `.harness/project.json` 순으로 깊게 병합한다(배열은 교체, 애드온 배열은 이어 붙임). 스택 전용 내용(패턴 · footgun · 기준 · 명령)은 프리셋에만 둔다 — 코어 스크립트와 검증 프로토콜에는 스택 이름이 나오지 않는다. 워크스페이스(`workspaces`)가 있으면 폴더마다 설정을 하나씩 더 해석한다(`lib/workspaces.sh`, 파일은 가장 긴 경로 접두사의 설정). `load_config` 는 해석한 설정을 `RESOLVED_CONFIG` 에 둔다. 훅처럼 자주 도는 경로는 부모 셸에서 한 번 부르고 `$( )` 안에서 재사용한다.

**원장과 기록.** 프로젝트의 `.harness/features.json` 이 기능 상태 기계다: pending → verified(결정론 게이트) → reviewed(독립 검증) → passing(기록), 그 밖에 needs-decision · blocked · 승인 대기. 단계를 넘을 때 범위 안 변경의 해시를 남기고 다음 단계에서 다시 잰다(`lib/record.sh`) — 검증자가 코드를 고치거나 남의 변경이 섞이면 여기서 걸린다. 모든 명령은 `.harness/trace.jsonl` 에 사건을 남기고, `trace report`(`lib/report.sh`, jq 만, 모델 호출 없음)가 사람이 읽는 보고서를 만든다. 승인 · 반려는 검증자의 대조표로 하네스가 정한다(`lib/verdict.sh`) — 모델의 "승인" 말로는 통과하지 않는다.

**루프.** `workflows/feature-loop.js` 는 Claude Code Workflow 스크립트다. 스스로 파일을 읽거나 쓰지 않는다. 하네스 CLI 명령은 `harness-runner` 서브에이전트(effort low)로 실행하고 출력의 마지막 JSON 줄을 읽는다. 구현자 · 검증자 프롬프트는 CLI 가 만든다(`lib/prompts.sh`, `feature start` · `prompt review`) — 스킬 · 루프 · 사람이 같은 프롬프트를 쓴다. 판정과 상태 전이는 전부 CLI 가 한다. 스크립트는 `.harness/bin/feature-loop.js` 로 복사돼 돌고, 사람 없이 돌릴 때는 `harness loop run` 이 headless claude 로 띄운다(`commands/loop.sh`).

**플러그인.** `.claude-plugin/` · `hooks/hooks.json` · `agents/*.md` · `skills/harness/SKILL.md` 가 Claude Code 플러그인이다. 훅은 모두 `harness hook <이벤트>` 로 들어온다(`commands/hook.sh`). Claude Code 훅은 종료 코드 2 만 막는다 — 설정 오류(3)로 끝나면 가드가 열리므로, 가드 훅은 설정이 깨져도 기본값으로 다시 판정한다. `agents/` 의 정의는 도구를 필요한 것만 가진다(검증자는 편집 도구 없음). 현장에 내보낼 변경이면 무엇이든(CLI · 워크플로우 포함) `.claude-plugin/plugin.json` 의 version 을 올린다 — 플러그인 캐시는 버전마다 폴더(`~/.claude/plugins/cache/agent-harness/agent-harness/<version>/`)이고, 같은 버전이면 `claude plugin update` 가 새 코드를 받지 않는다.

**프로젝트와의 연결.** 프로젝트의 `.harness/bin/harness` 는 하네스의 `bin/harness` 를 실행하는 shim 이다(`lib/shim.sh`, 머신마다 달라 gitignore). 가리키는 곳은 그 shim 을 마지막으로 쓴 하네스다 — 플러그인이 켜진 세션이면 세션 시작 훅이 플러그인 캐시(버전 폴더)의 것으로 다시 쓰고, `init` · `install.sh` 로 썼으면 그 체크아웃이다. 워크플로우 사본(`.harness/bin/feature-loop.js`)도 같은 하네스에서 `loop run` · 세션 시작 때 갱신된다. git 훅은 `core.hooksPath` 로 `init` 한 체크아웃의 `git-hooks/` 를 가리킨다. 그래서 체크아웃을 그대로 쓰는 현장이 있으면 그 작업 트리를 고치지 않고, 개발은 별도 git worktree 에서 한다.

## 지켜야 하는 것

- **bash 3.2 호환**(macOS 기본): 연관 배열 · `mapfile` · `${var,,}` 를 쓰지 않는다. `sed -i` 는 BSD · GNU 문법이 달라 쓰지 않는다. Windows Git Bash 를 위해 jq 는 `lib/platform.sh` 의 래퍼(`--binary`)를 거치고, 경로 비교는 `canonical_path` 로 맞춘다. 스크립트는 `set -euo pipefail` — `while read` 안의 실패한 마지막 명령이 함수 전체를 끝내지 않게 주의한다.
- **워크스페이스 없는 프로젝트의 출력은 골든과 글자 하나 다르지 않아야 한다**(`test_no_workspaces_outputs_are_unchanged`). 출력을 일부러 바꿨으면 골든을 다시 만들고, diff 가 의도한 것뿐인지 보고, `tests/golden/no-workspaces.sh` 머리 주석의 "일부러 바꾼 것" 에 적는다. `_defaults.json` 에 키를 더하면 config 골든이 바뀐다. 새 출력 필드는 값이 있을 때만 실어 기존 출력을 지키는 쪽을 먼저 본다.
- **테스트.** `tests/run.sh` 는 PATH 앞에 기본 가짜 `claude` 를 둔다(플러그인은 사용자 범위로 설치됐다고 답하고 나머지는 실패) — 결과가 이 머신의 설치 상태에 흔들리지 않게. 개별 테스트는 자기 가짜(`fake_claude_bin` · `fake_loop_claude` · `plugin_list_claude`)를 앞에 둔다. `assert_exit` 는 뒤의 인자를 모두 명령에 넘긴다(설명 인자 없음). 새 테스트는 고친 줄을 일부러 깨 봐서 실제로 잡는지 확인한다.
- **권한 · 가드.** 허용 규칙(`harness permissions`)을 에이전트가 쓸 수 있는 데이터(원장의 acceptance, 워크스페이스 설정 등)에서 자동으로 넓히지 않는다. 기준을 느슨하게 하는 명령(`criteria remove`)은 진행 중인 기능이 있으면 거부한다 — 루프 안 에이전트가 자기가 어긴 기준을 빼지 못하게.
- **규칙을 늘리지 않는다.** 하네스의 원칙은 "진짜 목표만 확실히 쥔다" 이다. 땜빵(그 자리만 막는 수정) 대신 원인을 구조로 고치고, 에이전트 지시문 · 기준을 늘리는 변경은 현장 근거나 측정이 있을 때만 한다. 토큰 · 비용 판단은 실측으로 한다.
- **글.** 사용자 출력 · 주석 · 문서는 한국어, 짧은 문장이다. 현장 프로젝트 이름은 쓰지 않는다.
- **문서 구조.** 쌓이는 문서는 폴더 하나에 항목마다 .md 하나, 폴더의 `README.md` 는 목차만 둔다. 한 파일이 300줄을 넘거나 주제가 섞이면 나눈다. 표 칸에는 짧은 값만 둔다.
  - 현장 보고: `docs/field-reports/<보고 글자>-<영문 요약>.md`. 항목마다 `## <ID>` 소제목 아래 **보고 · 확인 · 반영** 을 문단으로 쓰고, 목차 표에 한 줄을 더한다.
  - 트러블슈팅: `docs/troubleshooting/T<번호>-<영문 요약>.md`(배경 · 현상 · 조사 과정 · 원인 · 해결 · 버린 방법 · 확인 · 배운 점). 번호는 바꾸지 않는다 — 코드 주석 · 커밋이 번호로 가리킨다.
  - 기능 설계: `docs/design/<기능>.md`. 연구 · 실측 기록: `docs/research/<주제>.md`.
- **커밋 · 푸시.** 커밋 메시지에 AI 공동 작성자나 트레일러를 넣지 않는다. 작업은 `test/<이름>` 브랜치에서 하고, 공개 저장소라 push 와 main 병합은 저장소 주인이 확인한 뒤에 한다.
