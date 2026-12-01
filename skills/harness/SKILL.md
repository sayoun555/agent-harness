---
name: harness
description: 하네스가 끼워진 프로젝트(.harness/project.json 이 있음)에서 설계하기(기존 코드를 완성품으로), 기능 목록 만들기, 루프 실행, 상태 확인, 판단 요청에 답하기, 승인, 막힌 기능 재개를 말로 시킬 때 쓴다. 하네스가 없는 프로젝트에서는 쓰지 않는다.
---

# 하네스 조작

## 0. 먼저 확인한다 (다른 것을 읽기 전에)

```bash
test -f .harness/project.json && test -x .harness/bin/harness && echo plugged || echo absent
```

- `absent` 이면 여기서 끝낸다. 사용자에게 한 줄만 말한다: "이 프로젝트에는 하네스가 없습니다. 쓰시려면 `harness init` 으로 끼울 수 있습니다." 이 파일의 나머지는 읽지 않는다.
- `plugged` 이면 아래에서 요청에 맞는 절 하나만 따른다. 모든 명령은 `.harness/bin/harness` 로 부른다.
- 클라우드 · 운영 DB · 배포를 바꾸는 명령(`terraform apply`, `supabase db push`, `oci … create` 등)은 훅이 사람에게 묻는다. 사람이 없는 실행에서는 막힌다. 막히면 우회하지 않는다. 실행할 명령과 이유를 사용자에게 보고하고 그 기능을 멈춘다. 사용자는 승인하거나 `!` 로 직접 실행한다.
- 서브에이전트를 띄우기 전에, 이 세션의 작업 폴더가 이 프로젝트인지 본다. 다른 저장소라면 그 저장소의 CLAUDE.md·메모리가 서브에이전트마다 실려 시작 비용이 커진다. 사용자에게 한 줄 알린다: "이 저장소에서 세션을 다시 열면 서브에이전트 비용이 줄어듭니다."

## 1A. 설계하기 ("이 코드 완성품으로 만들어 줘", "설계부터 해 줘")

기존 코드를 완성품으로 만들거나 규모가 있는 기능이면, 기능 목록 전에 이 절부터 한다.

1. 기준을 읽는다. 설계는 이 기준으로만 한다. 기준마다 "적용 조건" 을 확인하고, 해당하지 않는 기준은 쓰지 않는다.
   ```bash
   .harness/bin/harness design criteria
   ```
2. **요구 원천을 먼저 찾는다.** 요구 명세의 원본(1차 문서)이 어디 있는지 찾는다. 인터페이스 정의·스펙 요약·회의록 같은 파생 문서만 있으면 설계하지 말고, 1차 문서가 어디 있는지 사용자에게 묻는다.
   1차 문서의 요구 ID 를 전부 모아 둔다. 설계 문서의 "요구 추적" 표에 한 줄씩 들어간다.
3. **UX·레퍼런스를 확인한다.** 사용자가 지정한 화면·경험의 기준(참고할 제품·앱, 피할 것, 느낌)을 대화와 이전 기록에서 모은다. 설계 문서의 "UX·레퍼런스" 절에 옮겨 적는다. 화면이 없거나 지정이 없으면 "없음" 이라고 적는다. 비워 두면 검사가 막는다.
4. 사용자가 가리킨 코드를 조사한다. 하드코딩된 곳은 `파일:줄` 로 적고, 이 저장소가 이미 쓰는 관례(폴더 구조·상태 관리·데이터 접근·스타일링)를 찾는다.
5. 양식에서 문서를 만들고 채운다. 절 제목과 표의 열은 바꾸지 않는다.
   ```bash
   .harness/bin/harness design new 이름
   ```
   - 근거 기준 열에는 기준 ID(C1, F2 …)를 적는다.
   - 되돌리기 어려운 결정(스키마·외부 API 계약·인증·공개 URL)은 정하지 말고 상태를 `사람 결정 필요` 로, 선택지를 `선택` 열에 적는다.
   - 구성 요소마다 검증 계획에 한 줄 이상. 테스트 환경이 없으면 "테스트 환경 구성" 을 첫 구성 요소와 첫 기능으로 둔다.
   - 기능 분해의 acceptance 는 검증 계획의 명령에서 가져온다. 칸 안의 파이프는 `\|` 로 쓴다.
   - 설계 결정의 "이유" 칸에 왜 그 선택인가와 버린 선택지를 짧게 적는다(길면 결정 기록 문서 경로). 사람 결정은 이유와 함께 구현 지시문에 들어간다.
   - 기능 분해의 "앞 기능" 칸은 1B 2의 `--depends-on` 과 같은 기준으로만 채운다(없으면 `-`). 앞 기능은 표에서 위에 둔다.
   - 사람이 줘야 하는 산출물(시험용 고정본 · 데이터 검수 · 템플릿 · 정답 라벨) · 사람이 하는 실측에 기대는 기능이 있으면 "사람 작업" 표에 적는다(id · 내용 · 막는 기능). 그 기능을 범위 밖으로 빼지 않는다.
   - 기본 동작 점검: `design criteria` 끝의 "기본 동작 점검 항목" 마다 표에 판단을 남긴다. 항목은 질문이지 의무가 아니다.
     이 설계에 필요하면 `반영`(맡을 기능 id · 방법), 필요 없으면 `해당 없음`(이유), 사용자의 취향·정책이 갈리면 `사람 결정 필요`(선택지).
     예: 데이터를 동시에 고칠 수 있으면 동시 수정 경합은 반영이다. 종료 확인 대화상자처럼 앱 성격에 따라 갈리는 것은 사람 결정이다.
   - 화면을 만드는 기능은 "화면" 칸에 그 화면의 Figma 노드 링크(node-id 포함)를 적는다. 화면 하나에 기능 하나가 기본이다. Figma 가 없으면 `-`.
     Figma 가 없고 `design criteria` 끝에 "디자인 참고 자료" 가 있으면, 그 파일에서 제품에 맞는 팔레트(주 팔레트 + 무채색)를 골라 UX·레퍼런스 절에 이름과 고른 이유를 적는다. 고르기 어려우면 사람 결정으로 묻는다.
   - 워크스페이스 프로젝트면(`.harness/bin/harness config .workspaces` 가 비어 있지 않으면) 기능 분해에 "워크스페이스" 열이 있다. 기능이 바꿀 폴더의 워크스페이스 이름을 적는다. 여럿이면 쉼표로, 폴더 밖 파일(문서 등)만 바꾸면 `-`. 게이트가 그 폴더에서 빌드 · 포맷을 돌리고 그 워크스페이스의 기준이 대조표에 들어간다. 서버 API 를 바꾸고 웹이 그것을 부르면 두 곳을 다 적는다.
     acceptance 는 저장소 루트에서 돈다. 워크스페이스의 테스트는 `cd server && ./gradlew test …` 처럼 적는다.
     문서를 만들 때 `design new 이름 --workspaces server,web` 이면 그 워크스페이스의 기본 동작 점검 항목만 표에 미리 들어간다.
   - 요구 추적: 1차 문서의 요구 ID 마다 기능 · 구성 요소 · 검증을 잇는다. 기능 여럿이 나눠 맡으면 기능 칸에 쉼표로 적는다(요구를 쪼개지 않는다). 이번에 안 하는 요구는 기능을 `범위 밖` 으로 두고 범위 밖 절에 이유를 적는다.
   - 기능 하나가 요구를 너무 많이 맡으면(검사가 경고한다) 기능을 나눈다. 한 구현자에게 몰지 않는다.
6. 검사를 돌린다. 문서 문제가 있으면 고치고 다시 돌린다. 요구 추적 요약도 본다.
   ```bash
   .harness/bin/harness design check 문서
   .harness/bin/harness design trace 문서
   ```
   설계 문서가 여럿이면 다 쓴 뒤 `design check --all` · `design trace --all` 로 문서 사이의 겹침(같은 기능 id · 같은 요구)도 본다.
7. `사람 결정 필요` 가 남았으면(설계 결정 · 기본 동작 점검 모두) **한꺼번에** 묻는다. 결정마다 선택지와 각 선택의 대가를 한 줄씩. 답을 받으면 설계 결정은 상태를 `사람 결정: <답>` 으로, 기본 동작은 판단을 `반영` 또는 `해당 없음` 으로 바꾸고 답을 방법·이유에 적는다. 그리고 6으로 돌아간다.
8. 독립 검토를 받는다. 이 설계를 쓰지 않은 서브에이전트(Agent 도구)에게 아래 출력을 주고 기준 위반과 빠진 요구를 찾게 한다. 지적이 타당하면 고치고 6으로 돌아간다.
   ```bash
   .harness/bin/harness design review-context 문서
   ```
9. 설계 요약을 보여 주고 확인을 받는다. 확인되면 원장에 넣고, 설계 문서와 원장만 커밋한다(로컬 설치면 커밋하지 않는다).
   ```bash
   .harness/bin/harness design import 문서
   git add 문서 .harness/features.json && git commit -m "docs(design): 이름 설계와 기능 N개"
   ```
   `design import` 는 검사를 통과하지 못한 설계를 원장에 넣지 않는다.

## 1B. 기능 목록 만들기 ("기획서 보고 기능 목록 만들어 줘")

작고 설계가 이미 분명하면 1A 없이 이 절로 바로 온다.

1. 사용자가 가리킨 문서를 읽는다.
2. 기능을 작게 나눈다. 기능마다 세 가지를 정한다.
   - `id`: 짧은 영문 kebab-case
   - `desc`: 한 문장
   - `acceptance`: 이 기능이 되면 통과하고 안 되면 실패하는 **실행 가능한 명령**. 가능하면 이 저장소의 기존 테스트 명령을 쓴다. 테스트가 없으면 그 기능을 확인하는 가장 작은 명령(특정 테스트 파일 실행, grep, 스크립트)을 쓴다.
   - 앞 기능(`--depends-on`)은 **앞 기능이 고친 파일을 다시 고치거나, 앞 기능의 결과(코드 · 테스트)를 써야 할 때만** 붙인다. 붙이면 앞 기능이 통과할 때까지 루프가 고르지 않는다. 습관처럼 붙이면 모든 기능이 한 줄로 선다.
3. 표로 한 번 보여 주고 확인을 받는다. 확인 전에는 원장에 넣지 않는다.
4. 확인되면 기능마다 추가한다.
   ```bash
   .harness/bin/harness feature add --id ID --desc '설명' --acceptance '명령'
   ```
   워크스페이스 프로젝트면 기능이 바꿀 워크스페이스를 `--workspaces server,web` 으로 붙인다(1A 5의 워크스페이스 열과 같다).
5. 원장 파일만 커밋한다. 다른 파일은 스테이징하지 않는다. 루프는 깨끗한 작업 트리에서만 시작하기 때문이다.
   ```bash
   git add .harness/features.json && git commit -m "chore(harness): 기능 N개 추가"
   ```
   다른 변경이 이미 작업 트리에 있으면 커밋하지 말고, 루프 전에 그 변경을 커밋하거나 stash 해야 한다고 알린다.
6. `.harness/features.json` 은 Edit·Write 로 직접 고치지 않는다. 훅이 거부한다. 등록한 기능은 명령으로 고친다:
   `feature edit ID [--desc …] [--acceptance …] [--depends-on a,b] [--workspaces a,b]` · `feature remove ID` · `feature move ID --before 다른ID`.

## 2A. 루프 실행 ("루프 돌려 줘")

1. 사전 점검을 먼저 돌린다. 실패하면 문제를 그대로 보여 주고 멈춘다.
   ```bash
   .harness/bin/harness feature preflight
   ```
   출력에 "MCP … 없음" 이나 "인증 필요" 가 있으면 한 줄로 알리고 루프는 그대로 진행한다.
   MCP 는 **절대 스스로 설치하지 않는다.** 사용자가 설치하겠다고 하면 그때 출력에 적힌 설치 명령을 실행한다.
2. 워크플로우 경로를 얻어 Workflow 도구로 실행한다.
   ```bash
   .harness/bin/harness path workflow
   .harness/bin/harness feature preflight --json | jq -c .agents
   .harness/bin/harness path project
   ```
   `Workflow({ scriptPath: "<첫 줄 출력>", args: { maxIterations: 20, agents: <둘째 줄 출력>, projectRoot: "<셋째 줄 출력>" } })`
   agents 를 넘기면 루프의 첫 명령부터 하네스 전용 에이전트를 쓴다(비어 있으면 기본 에이전트).
   이 세션에 그 정의가 없으면(플러그인이 이 세션에 켜져 있지 않으면) 루프가 기본 에이전트로 바꿔 계속한다.
   projectRoot 를 넘기면 세션의 작업 디렉터리가 프로젝트 루트가 아니어도 루트에서 명령을 실행한다.
   경로는 프로젝트 안의 사본이다. 원본 경로로 바꾸지 않는다(작업 디렉터리 밖이라 거부된다).
   세션이 프로젝트 밖(다른 저장소)에서 열려 있으면 Workflow 도구가 이 경로를 거부한다. 그때는 루프 대신 2B 로 진행하거나, 프로젝트에서 세션을 열라고 알린다.
   사용자가 "병렬로" 라고 하면 `args.parallel` 에 동시 구현 수(2~4)를 넣는다.
3. 끝나면 결과를 요약한다: 통과, 판단 필요(질문 그대로), 승인 대기, 막힘(이유 포함), 남은 기능, MCP 제안.
   판단 필요가 있으면 질문을 먼저 보여 주고 답을 받는다.
   `stopReason` 이 `stuck` 이면 같은 기능이 진전 없이 같은 결과를 반복한 것이다. `stuck.reason` 을 그대로 보여 준다.
   `stuck.result` 가 `not-recorded` 면 검증자의 대조표가 원장에 적히지 않은 것이다. 대조표는 `.harness/verdicts/ID.json` 에 남아 있으니, 사용자에게 보여 주고 `stuck.reason` 의 `feature review ID --verdict-file …` 로 제출할지 묻는다. 검증자를 다시 띄우지 않는다.
   "범위 미지정" 이면 6의 "다른 기능 때문에 멈췄을 때" 로 푼다.
   `stopReason` 이 `usage-limit` 이면 요금제 사용량이 기준(`loop.usageStopPercent`, 기본 90%)을 넘어 다음 기능을 시작하지 않은 것이다. `usage` 를 보여 주고 한도가 풀린 뒤 다시 돌리라고 알린다. 루프 중 사용량은 진행 줄에 찍힌다. 루프 밖에서는 `.harness/bin/harness usage`.
   `auditTestsFailed` 가 있으면 루프 끝 전체 테스트(`build.testCommand`)가 깨진 것이다. 어느 기능 때문인지는 모른다 — 보고서의 실패 출력을 보여 주고 고칠지 묻는다.
   `agentsFallback` 이 있으면 전용 에이전트 없이 기본 에이전트로 돈 것이다(도구 제한이 빠지고 비용이 크다). `claude plugin update agent-harness@agent-harness` 뒤 Claude Code 를 다시 열라고 알린다.
   판단 필요 질문은 `askedAt.head`(질문이 나온 커밋)와 함께 보여 준다. 보고서에 "그 뒤 커밋 N개" 가 붙은 질문은 전제가 바뀌었을 수 있다고 알린다.
   `stopReason` 이 `waiting` 이면 남은 기능이 앞 기능 · 사람 작업(`waiting[].waitingFor`)을 기다린다. 그 앞 기능의 승인 · 막힘을 먼저 풀거나, 사람 작업을 끝내라고 알린다(4B).
   `mode` 가 `light`(경량 모드)면 `batchReview` 를 보여 준다 — 루프 끝에 검증자 하나가 검토 전으로 기록된 기능을 한꺼번에 봤다. 반려된 기능은 다시 열렸고 다음 루프가 사유를 들고 고친다. `missing` 은 대조표가 없어 검토 전으로 남은 것이다.
   `report` 경로(`.harness/runs/report.md`)를 알려 준다. 기능별 문제와 해결 · 시간 · 이상 신호가 들어 있다. 루프 없이 진행했으면 `.harness/bin/harness trace report` 로 만든다.

## 2B. 루프 없이 진행 ("루프는 안 써", "하나씩 해 줘")

루프를 쓰지 않아도 **구현과 검증은 기능마다 서로 다른 서브에이전트**가 한다. 메인 에이전트는 직접 구현하지 않고, 자기가 구현한 것을 자기가 검증하지 않는다.
서브에이전트 프롬프트는 **직접 쓰지 않는다.** 아래 한 줄만 주면 서브에이전트가 표준 프롬프트(기능 · 설계 · 사람 결정 · 직전 실패 · 품질 기준)를 스스로 받아 간다. 경위 설명이나 사용자 발언을 덧붙이지 않는다.

기능마다 아래를 차례로 한다. `feature next` 가 고르는 순서를 따른다 — 반려돼 변경이 트리에 남은 기능을 먼저 준다.
기능에 `recheck` 가 있으면(검증 뒤 바뀌어 다시 연 기능, `feature next --json --fields id,recheck`) 1을 건너뛰고 2부터 한다. 코드는 이미 기록돼 있다.

서브에이전트는 **한 번 쓰고 버린다.** 시도마다 새 구현 서브에이전트, 검증마다 새 검증 서브에이전트를 띄운다. 끝난 서브에이전트에 후속 지시를 이어 붙이지 않는다(SendMessage 로 이어 가지 않는다). 새로 할 일이 생기면 `feature add` 로 원장에 넣고 새 서브에이전트에게 맡긴다.

서브에이전트 종류(subagent_type)는 목록에 하네스 전용 정의가 있으면 그것을 쓴다. 도구를 필요한 것만 가져서 시작 비용이 기본 에이전트의 약 1/5이다.
구현은 `agent-harness:harness-implementer`, 검증은 `agent-harness:harness-reviewer`. 목록에 없으면 기본 에이전트를 쓴다.
검증자가 MCP 로 실제 화면을 확인해야 하면(검증 프롬프트에 MCP 지시가 있으면) 검증만 기본 에이전트로 띄운다. 전용 검증자에게는 MCP 도구가 없다.
기능에 Figma 링크가 있으면(`feature list` 에 `[Figma]` 표시) 구현은 `agent-harness:harness-figma-implementer`, 검증은 `agent-harness:harness-figma-reviewer` 로 띄운다. Figma MCP 를 가진 정의다.
사전 점검이 "Figma MCP 가 연결돼 있지 않다" 고 하면 Figma 기능은 기본 에이전트로 띄운다.

1. **구현 서브에이전트**(Agent 도구)를 띄운다. 프롬프트는 이 한 줄이다.
   > 먼저 `.harness/bin/harness feature start ID` 를 실행하고, 출력된 지시를 그대로 따른다.

   구현자가 판단을 요청하면 `feature ask ID --question '질문'` 으로 남기고 다음 기능으로 간다.
   커밋 없이 운용하면(`loop.autoCommit: false`) 구현자가 보고한 바꾼 파일을 그 기능의 범위로 적는다. 루프도 같은 일을 한다.
   ```bash
   .harness/bin/harness feature claim ID --files a,b
   ```
2. 결정론 게이트를 돌린다. 실패하면 1로 돌아간다(실패 사유가 다음 프롬프트에 자동으로 들어간다).
   ```bash
   .harness/bin/harness feature verify ID
   ```
3. **검증 서브에이전트**를 구현자와 다른 Agent 호출로 띄운다. 프롬프트는 이 한 줄이다.
   > 먼저 `.harness/bin/harness prompt review ID` 를 실행하고, 출력된 프로토콜대로 대조표를 만들어 제출한다.

   검증자가 대조표를 `.harness/verdicts/ID.json` 에 저장해 `feature review ID --verdict-file` 로 제출한다. 승인·반려는 하네스가 대조표로 정한다. 반려면 1로 돌아간다.
4. 기록한다. 커밋할지는 설정(`loop.autoCommit`)이 정한다.
   ```bash
   .harness/bin/harness feature record ID
   ```

**경량 모드**(`.harness/bin/harness config -r .loop.mode` 가 `light`)면 기능마다 검증 서브에이전트를 띄우지 않는다. 구현 서브에이전트는 `feature start ID --mode light` 의 지시대로 게이트까지 스스로 돌린다. 끝나면 `.harness/bin/harness feature record ID`(검토 전으로 기록)를 하고 다음 기능으로 간다. 기능을 다 만든 뒤 검증 서브에이전트 하나에 이 한 줄을 준다.
> 먼저 `.harness/bin/harness prompt review --batch` 를 실행하고, 출력된 프로토콜대로 기능마다 대조표를 저장한 뒤 제출한다.

여러 기능을 같은 작업 트리에서 동시에 구현하면, 각 구현자가 바꾼 파일을 `feature claim ID --files a,b` 로 적은 뒤 2~4를 하나씩 한다. 빌드는 `.harness/bin/harness lock run -- <명령>` 으로 잠금을 잡는다.

## 2C. 반복되는 반려를 기준으로 쌓는다

같은 종류의 반려가 두 번 이상 나오면, 다음 구현에서 미리 피하도록 프로젝트 기준에 붙인다. 이후 모든 구현 프롬프트와 검증 대조표에 자동으로 들어간다.
`trace report` 의 "제안" 칸이 반복된 기준마다 지적 원문과 `criteria add --from <ID>` 초안을 준다. `--rule` 은 지적에서 반복된 구체 패턴으로 채운다.
`criteria add` 가 "제목이 비슷한 기준" 을 보이고 멈추면 그 기준을 읽고 사용자에게 묻는다: 같은 규칙이면 쌓지 않는다, 이 프로젝트에서 그 기준 대신 따를 것이면 `--overrides ID`, 다른 규칙이면 `--distinct`.
결정이 바뀌어 통과한 기능의 요구가 달라지면 새 기능을 만들지 말고 `feature reopen ID --reason '결정'` 뒤 `feature edit` 로 요구를 고친다.
```bash
.harness/bin/harness criteria add --title '같은 정보를 두 번 담지 않는다' --rule '한 값은 한 필드에만 둔다' \
  --when '상태·설정 값을 새로 둘 때' --check '같은 의미의 필드가 둘이면 지적'
.harness/bin/harness criteria list
```

보고서의 "프로젝트 기준 정리" 에 기준이 올라오면(검증 10번 이상 늘 해당 없음), 그 기준과 이유를 사용자에게 보여 주고 뺄지 묻는다. 빼라고 하면 `.harness/bin/harness criteria remove P<번호> --why '<이유>'`. 사용자에게 묻지 않고 빼지 않는다.

루프 밖에서 한 일(조사 · 자료 수집 · 손으로 돌린 시험 · 버린 시도)은 한 줄씩 trace 에 남긴다. 보고서의 "메모" 에 모인다.
```bash
.harness/bin/harness trace note '무엇을 했고 무엇을 버렸나' [--feature ID]
```

## 3. 상태 ("어디까지 됐어", "막힌 거 뭐 있어")

```bash
.harness/bin/harness feature list
.harness/bin/harness feature status
.harness/bin/harness loop status      # loop run 으로 돌고 있는 루프
```
`feature status` 는 진행 중인 기능(기록 전 — 변경이 트리에 있다)과 그 범위도 보여 준다. "범위 없음" 경고가 있으면 그 기능이 기록할 때 트리의 기록 전 변경을 모두 가져간다고 알린다.
사용자가 루프를 멈추라고 하면 `loop stop`(지금 기능을 마치고) 이 기본이다. "당장" 이면 `loop stop --now` — 진행 중인 기능은 park 된다. 프로세스를 직접 찾아 죽이지 않는다.
막힌 기능은 `lastFailure` 와 `lastFailureDetail` 을 함께 보여 준다: `.harness/bin/harness feature list --json`

## 4. 판단 요청에 답하기 ("캐싱은 Redis로 해")

`needs-decision` 기능의 질문과 사용자의 답을 짝지어 전달한다. 답은 사용자의 말 그대로 쓴다.
```bash
.harness/bin/harness feature decide ID --answer '사용자의 답'
```
기능이 다시 대기열에 들어간다. 루프를 다시 돌릴지 묻는다.

## 4B. 사람 작업 ("고정본 넣었어", "라벨 다 달았어")

사람 작업은 루프가 하지 않는 일이다. 끝날 때까지 막는 기능을 고르지 않는다. 사용자가 끝냈다고 하면:
```bash
.harness/bin/harness human list
.harness/bin/harness human done ID --note '무엇을 어디에 두었나'
```
설계 문서 밖에서 생긴 사람 작업은 `human add ID --task '내용' --blocks 기능` 으로 넣는다.

## 5. 승인 ("결제 기능 승인해 줘")

승인 대기 기능의 변경은 치워서 보관돼 있다. 위치는 원장의 `parked.ref` 다.
- 커밋으로 운용하면 브랜치: `git diff HEAD <ref>`
- 커밋 없이 운용하면 패치 파일: 그 파일을 그대로 보여 준다

`riskyFiles` 와 함께 보여 주고, 사용자가 승인하면:
```bash
.harness/bin/harness feature approve ID
```

## 6. 막힌 기능 재개 ("그거 다시 해 줘")

사용자가 원인을 확인했거나 고쳤을 때만 재개한다. 원인을 모른 채 재개하지 않는다.
```bash
.harness/bin/harness feature reset ID
```
그다음 루프를 다시 돌릴지 묻는다.

**다른 기능 때문에 멈췄을 때** ("범위 미지정 — 기록 전인 다른 기능(…)").
범위 없는 기능은 트리 전체를 자기 변경으로 보기 때문에, 같은 트리에 진행 중인 다른 기능이 있으면 멈춘다. 원장을 손으로 고치지 않는다.
커밋으로 운용하면 claim 은 거부된다(아래 reset 만 쓴다).
- 멈춘 기능이 바꾼 파일을 알면 범위를 적는다. verified · reviewed 에서도 된다(게이트부터 다시 한다).
  `.harness/bin/harness feature claim ID --files a,b`
- 막고 있는 기능이 실제로는 진행 중이 아니면(구현을 시작했다가 끊김) 그 기능을 reset 한다. 작업 트리는 건드리지 않는다.
  `.harness/bin/harness feature reset 막고있는ID`
어느 쪽인지 모르면 `feature list --json` 의 상태와 `git status` 를 보여 주고 사용자에게 묻는다.

## 7. 회귀 확인 ("통과한 거 아직 괜찮아?")

```bash
.harness/bin/harness feature audit
```
