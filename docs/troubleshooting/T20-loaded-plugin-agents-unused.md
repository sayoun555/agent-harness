# T20. 격리한 루프가 하네스를 실어 놓고도 전용 에이전트를 쓰지 않았다

목차: [README](README.md)

**배경.** 워커별 사용량([../design/worker-usage.md](../design/worker-usage.md))을 만들고 실제 루프로 확인하던 중이었다.
루프 격리를 켜면 사용자 설정이 빠진다. 그래서 사용자 설정으로만 켠 하네스 플러그인도 빠진다. 0.3.23 은 그때 `loop run` 이 이 하네스를 `--plugin-dir` 로 직접 싣게 했다(`commands/loop.sh:claude_command`).
루프는 전용 에이전트 이름(`agent-harness:harness-runner` 등)을 워크플로우 인자 `agents` 와 사전 점검 결과로 받는다(`lib/agents.sh:plugin_agents_json`). 이름이 없으면 기본 에이전트를 띄운다. 기본 에이전트는 모든 도구를 가져 시작 문맥이 크다.

**현상.** 임시 프로젝트(플러그인을 프로젝트 설정에서 켜지 않음, 격리 · 모델 haiku)에서 실제 `loop run` 을 돌렸다. 기능 하나가 통과했다. 새 보고서 절이 이렇게 나왔다(trace 의 loop-usage, 일부).
```
검증:sub#1	workflow-subagent	claude-haiku-5-5	5	104422	80663	1818
구현:sub#1	workflow-subagent	claude-haiku-5-5	5	95158	74033	1129
preflight	workflow-subagent	claude-haiku-5-5	2	28484	13429	750
사용량#2	workflow-subagent	claude-haiku-5-5	2	28305	21696	417
…(실행기 11개 모두 workflow-subagent, 약 28,000 씩)
```
역할이 모두 `workflow-subagent`(기본 에이전트)였다. `--dry-run` 의 명령줄에는 `--plugin-dir <하네스>` 가 있었다 — 정의는 세션에 실렸다.

**조사 과정.**
- 가설 1: `--plugin-dir` 로 실은 플러그인의 에이전트 이름이 설치한 플러그인과 다르다. 고친 뒤 같은 이름(`agent-harness:harness-runner`)으로 띄우니 떴다(아래 확인). 이름 문제는 아니다.
- 가설 2: 이름을 주는 쪽이 "실었다" 는 것을 모른다. `plugin_agents_json` 을 읽었다. 첫 줄이 `plugin_enabled_for_project || { echo '{}'; return 0; }` — 프로젝트 설정의 `enabledPlugins` 만 본다. `loop run` 이 `--plugin-dir` 로 실은 경우를 모른다. 맞다.
- 같은 모양이 하나 더 있다: 사람이 `loop run --plugin-dir <경로>` 를 줘도 프로젝트 설정에서 켜지 않았으면 이름을 주지 않았다.

**원인.** 플러그인을 싣는 곳(`claude_command`)과 이름을 주는 곳(`plugin_agents_json`)이 서로 다른 조건을 봤다. 싣는 쪽은 "프로젝트 설정에서 켜지 않았으면 직접 싣는다", 이름을 주는 쪽은 "프로젝트 설정에서 켰을 때만 준다". 직접 실은 경우가 정확히 이름을 받지 못하는 경우였다.
그동안 드러나지 않은 까닭: `init` 의 기본은 프로젝트 설정에서 플러그인을 켜는 것이라 현장은 이 길을 타지 않는다. 또 기본 에이전트로 돌아도 루프는 통과한다 — 비용만 커진다. 워커별 사용량이 생기기 전에는 역할 이름을 볼 곳이 없었다.

**해결.**
- `claude_command` 가 실은 플러그인 폴더를 `HARNESS_PLUGIN_DIR` 로 내보낸다(직접 준 `--plugin-dir` 와 격리가 더한 것 모두).
  - **환경 변수인 이유:** 이름은 두 곳에서 쓴다. 하나는 `loop run` 이 만드는 워크플로우 인자(같은 프로세스), 하나는 세션 안의 사전 점검(실행기가 Bash 로 부르는 자식 프로세스)이다. 둘 다 환경을 물려받는다. `HARNESS_LOOP=1` 이 이미 같은 길로 가고 있다.
- `plugin_agents_json` 은 `plugin_loaded_by_loop`(그 폴더에 `.claude-plugin/plugin.json` 이 있다)이면 프로젝트 설정 · 설치 확인을 건너뛰고 이름을 준다.
  - **plugin.json 을 확인하는 이유:** `loop run --plugin-dir` 에 하네스가 아닌 폴더를 줘도 이름을 주면 없는 에이전트를 부른다. 시험이 `/no/such/dir` 를 준다.

**버린 방법.**

| 방법 | 버린 이유 |
|---|---|
| 격리하면 프로젝트 설정에 플러그인을 켜라고 사전 점검이 멈춘다 | 사람 일을 하나 늘린다. 하네스가 이미 싣고 있으니 이름만 주면 된다 |
| 워크플로우가 이름 없이도 정의를 찾아 쓴다 | Workflow 스크립트는 세션에 어떤 정의가 있는지 알 수 없다. 이름은 바깥에서 줘야 한다 |
| `loop_prompt` 의 인자에만 이름을 넣는다 | 사전 점검 결과의 `agents` 가 인자를 덮는다(`AGENTS = preflight.agents || {}`). 사전 점검도 알아야 한다 |

**확인.**
- 시험 `test_isolated_loop_names_agents_of_plugin_it_loads`: 격리하지 않고 켜지도 않았으면 `{}`, 격리하면 `--plugin-dir` 와 실행기 이름, 세션 안의 사전 점검도 이름, 하네스가 아닌 폴더면 `{}`. 가드 변이 M38 잡힘.
- 같은 임시 프로젝트를 새로 만들어 실제 `loop run` 을 다시 돌렸다(기능 하나 통과, 기록 합계 = 결과 JSON).

  | 워커 | 고치기 전(기본 에이전트) | 고친 뒤(전용 에이전트) |
  |---|---|---|
  | 실행기 한 번 | 약 28,000 | 약 8,400 |
  | 검증자 | 104,422 | 51,516 |
  | 구현자 | 95,158 | 45,843 |
  | 워커 13개 합 | 509,522 | 190,921 |

**배운 점.**
- 무엇을 싣는 조건과 그것을 쓰는 조건이 다른 곳에 있으면, 한쪽만 바뀐 경우를 시험한다.
- 비용 결함은 통과 · 실패로 드러나지 않는다. 워커별 사용량처럼 역할 이름과 크기를 보는 곳이 있어야 보인다.
