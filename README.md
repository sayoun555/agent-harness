# agent-harness

프로젝트에 끼워 쓰는 범용 에이전트 하네스. 코어는 여기 한 곳에만 있고, 프로젝트는 `.harness/project.json` 설정만 가진다.

이전 프로젝트 하네스의 파일럿 측정에서 값이 확인된 쪽(검증·강제)을 옮기고, 루프와 그래프를 더했다.
설계 원칙은 하나다. **규칙을 늘리지 않고, 진짜 목표만 확실히 쥔다.** 과제약은 과설계와 게이트 속이기를 부른다.

이 파일은 디렉터리 구조와 기능만 적는다. 설치 · 쓰는 법 · 설정 · 동작의 이유는 [하네스 안내](docs/guide/README.md)에 있다.

## 디렉터리 구조

| 경로 | 무엇 |
|---|---|
| `bin/harness` | 명령 진입점. 프로젝트에는 `.harness/bin/harness` 로 끼워진다 |
| `commands/` | 하위 명령마다 스크립트(`feature` · `design` · `loop` · `options` · `review` …) |
| `lib/` | 명령들이 함께 쓰는 셸 라이브러리(원장 · 설정 · 게이트 · 지시문 · 샌드박스 …) |
| `workflows/` | 루프 워크플로우(`feature-loop.js`) |
| `agents/` | 하네스 전용 서브에이전트 정의(실행기 · 구현자 · 검증자 · Figma · 화면 확인) |
| `skills/` | Claude Code 스킬 — 대화로 설계 · 루프 · 기록을 다룬다 |
| `hooks/` · `types/` | Claude Code 훅 설정과 입력창 위 상태 한 줄(mod), 그 타입 |
| `presets/` | 스택 프리셋(android · spring · nextjs · python · unreal · generic), 애드온(`addons/`), 기본값, 선택 기능 목록 |
| `design/` | 설계 기준(`criteria/`), 설계 양식(`templates/`), 설계 검토 프로토콜 |
| `review/` | 독립 검증 프로토콜 |
| `git-hooks/` · `guard/` | 커밋 · 푸시 전 게이트, 훅 건너뛰기를 막는 git 래퍼 |
| `templates/` | 프로젝트에 두는 양식 — GitHub 워크플로우(CI 백스톱 · 루프 트리거), 워크플로우 문서 · 흐름 정의 |
| `adapters/` | 다른 에이전트 CLI(Codex)용 훅 어댑터 |
| `install.sh` · `.claude-plugin/` | 설치 스크립트, 플러그인 · 마켓플레이스 정보 |
| `tests/` | 결정론 시험(`run.sh`) · 워크플로우 시뮬레이션 · 원장 퍼즈 · 가드 변이(`mutation.mjs`) · 골든 · mod 시험 |
| [`docs/guide/`](docs/guide/README.md) | 기능마다 동작 · 설정 · 이유, 설치와 쓰기, 시험 · 알려진 한계 |
| [`docs/workflows/`](docs/workflows/README.md) | 기능이 실제로 어떻게 도는지 — 그림(개요 · 자세히) · 단계 · 코드 단위의 이유 · 갈림길 · 실제 예시 |
| [`docs/design/`](docs/design/README.md) | 하네스 기능의 상세 설계 |
| [`docs/research/`](docs/research/README.md) | 근거 — 논문 · 업계 자료 · 실측 |
| [`docs/field-reports/`](docs/field-reports/README.md) | 실제 프로젝트에서 나온 문제와 반영 |
| [`docs/troubleshooting/`](docs/troubleshooting/README.md) | 하네스를 만들며 부딪힌 문제와 고친 까닭 |
| [`docs/decisions/`](docs/decisions/README.md) | 저장소 운영 결정 — 공개 전환 등 |
| [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) | 루프 그래프 · 상태 · 소유권 |

## 기능

### 설계 — 요구에서 원장까지 ([안내](docs/guide/design.md) · [흐름](docs/workflows/design-to-ledger.md))
- **설계 기준 · 양식** — 공통 · 스택 · 프로젝트 기준과 V-모델 기능 설계 양식(`design criteria` · `design new`).
- **설계 묶음** — README(함께 쓰는 것) + 기능마다 상세 설계 파일 하나. 구현자 · 검증자는 자기 기능 파일만 읽는다.
- **설계 검사** — 빈 절 · 요구 추적 · 인수 기준 · 케이스 표 · 공통 결정 일치를 검사하고, 통과한 설계만 원장에 넣는다(`design check` · `design import`).
- **화면 기준** — 기능에 Figma 노드나 Claude Design 화면(저장소 안 사본)을 붙여 구현자가 따르고 검증자가 대조한다([Claude Design 흐름](docs/workflows/claude-design.md)).

### 게이트 — 결정론 검사 ([안내](docs/guide/gates.md) · [흐름](docs/workflows/gate.md))
- **check** — 새로 더한 stub 마커 · 하드코딩 시크릿은 막고(원래 있던 줄은 막지 않는다), 약한 마커 · 파일 크기 · 하드코딩 값은 경고한다.
- **test-guard** — 테스트 케이스 · assertion 이 줄거나 skip 이 늘면 막는다.
- **컴파일 · 포맷 · 전체 테스트** — 기능마다 또는 루프 끝에 스택의 빌드 명령을 돌린다.
- **위험 파일 승인 · 원격 변경 확인** — 결제 · 인증 같은 파일은 사람이 승인하고, 클라우드 · 운영 DB 를 바꾸는 명령은 사람에게 묻는다.
- **실행 렌즈 · Figma 렌즈** — 앱을 띄워 화면 · 로그를 검증자에게 주고, 렌더 결과를 디자인과 잰다(선택).
- **CI 백스톱** — 전체 검사를 CI 에서 한 번 더.

### 원장 — 기능의 상태와 소유권 ([안내](docs/guide/ledger.md) · [기록 흐름](docs/workflows/record.md))
- **기능 원장** — 게이트 통과 → 독립 검증 → 기록의 상태 기계. 직접 편집은 훅이 막는다.
- **앞 기능 · 사람 작업** — 의존하는 기능 · 사람이 줄 산출물이 끝날 때까지 기다린다.
- **소유권 · 기준선 · drift** — 같은 트리의 여러 기능을 가르고, 커밋 없이도 기록하고, 검증 뒤 손으로 바뀐 파일을 찾아 다시 연다.
- **사람이 하는 일** — 판단 요청 · 승인 · 사람 작업을 원장에 남겨 루프가 멈추지 않고 돈다. 되돌리기 쉬운 설계 결정은 구현자가 사람 대신 정하고 남긴 뒤 알린다([흐름](docs/workflows/assumed-decisions.md)).
- **인수 시험 이의** — 구현자는 인수 시험을 고치지 못한다(게이트 "시험 보호"). 시험이 틀렸으면 이의하고, 구현하지 않은 시험 주인이 지키거나 고친다([흐름](docs/workflows/acceptance-disputes.md)).
- **버그 수정 재현 확인** — `feature add --bug` 로 넣은 수정은, 고친 코드만 빼고 시험을 한 번 더 돌려 고치기 전에는 실패했는지 본다([흐름](docs/workflows/bug-fix.md)).
- **계획에서 결정 닫기** — 명세 전체를 보는 계획이 기능마다 열린 겉 동작(빈 상태 · 표현 · 동작 뒤 등)을 찾거나 정해 결정 · 인수 시험에 남긴다. 구현자는 따른다([흐름](docs/workflows/plan-decisions.md)).

### 독립 검증 ([안내](docs/guide/review.md) · [흐름](docs/workflows/review.md) · [보안 기준 흐름](docs/workflows/security-criteria.md))
- **검증 문맥** — 기준 · 대조표 · footgun · 변경 diff · 게이트 경고를 구현자와 다른 검증자에게 준다.
- **대조표 판정** — 빠진 항목이나 위반이 있으면 하네스가 반려한다.
- **표준 프롬프트 · 검증 기준 관리** — 루프 · 스킬 · 사람이 같은 프롬프트를 쓰고, 프로젝트 기준을 더하고 고친다.
- **보안 기준** — 보안이 필요한 기능(설계의 보안 칸 · 위험 파일을 바꾼 기능)에만 OWASP 기반 기준과 보안 시험을 붙인다. 다른 기능의 지시문은 그대로다.

### 루프 — 사람 없이 돌리기 ([안내](docs/guide/loop.md) · [흐름](docs/workflows/loop.md) · [샌드박스 흐름](docs/workflows/sandbox-loop.md))
- **루프 워크플로우** — 위 부품을 잇는 제한 루프. 순차 · 병렬, 같은 실패 반복이면 멈춘다.
- **loop run** — 사람 없이 실행 · 떼어 띄우기 · 사용량 리셋 뒤 다시 돌기 · 상태 · 멈춤 · cron · GitHub 트리거.
- **사용량 지키기** — 요금제 사용량을 바퀴마다 읽어 한도 · 루프 몫에서 멈춘다.
- **샌드박스 루프 · 경량 · 단독 모드 · 모델 선택** — 운영체제 격리 안에서 돌리기, 검증을 루프 끝에 묶기, 구현자 하나에 기능 여럿 맡기기([흐름](docs/workflows/solo-mode.md)), 역할마다 모델 고르기(선택).
  - 샌드박스에 막힌 통신 · 쓰기를 끝에 모아 보이고(열지는 않는다), macOS 에서는 브라우저 · 화면 확인 MCP 만 밖 좁힌 격리로 띄운다([흐름](docs/workflows/sandbox-browser.md)).
- **루프 격리** — 루프를 사용자 범위 설정(전역 CLAUDE.md · MCP · 훅)과 떼어 돌린다. 요청마다 실리는 시작 입력이 준다(선택, [근거](docs/research/worker-session-cost.md)).
- **루프 안 가드** — 루프의 에이전트는 승인 · 결정 · 판정 기준을 바꾸지 못하고, 셸로 바꾼 기준은 검증자 · 보고서에 드러난다. 대화 세션은 그대로다.

### 기록 ([안내](docs/guide/records.md))
- **trace** — 노드마다 한 줄 JSONL. 반복 감지 · 비용 · 실험의 원천.
- **보고서** — 기능별 문제와 해결, 시간 · 반려 수, 반복된 기준, 이상 신호, 사람이 할 일을 모델 없이 엮는다.
- **워커별 사용량** — `loop run` 이 끝나면 대화 기록에서 구현자 · 검증자 · 실행기마다 쓴 토큰을 세어 보고서에 싣는다. 결과 JSON 의 합과 맞춰 본다([설계](docs/design/worker-usage.md) · [흐름](docs/workflows/worker-usage.md)).
- **워크플로우 문서** — 흐름 정의(JSON)에서 그림 두 장(개요 · 자세히)을 늘 같은 디자인으로 그리고, 문서의 절 · 번호 · 그림이 최신인지 검사한다(`flow`). 선택 기능 `flow-docs` 를 켜면 루프의 구현자가 기능마다 쓰고 게이트 · 검증자가 확인한다([안내](docs/guide/flow-docs.md) · [흐름](docs/workflows/flow-docs.md)).

### 설정과 운용 ([설정](docs/guide/configuration.md) · [전용 에이전트와 MCP](docs/guide/agents-and-mcp.md))
- **선택 기능 안내** — 기본으로 꺼 둔 기능마다 무엇 · 왜 꺼짐 · 켜는 법을 알리고 켜고 끈다(`options`).
- **허용 규칙** — 루프가 하네스 · 빌드 명령마다 묻고 멈추지 않게 한다(`permissions`).
- **워크스페이스** — 서버 · 웹 · 앱이 한 저장소에 있으면 폴더마다 스택 설정을 따로 쓴다.
- **전용 서브에이전트** — 도구를 필요한 것만 가진 구현자 · 검증자 · 실행기(시작 비용이 기본 에이전트의 약 1/5). MCP 서버는 쓰는 에이전트(화면 확인 · Figma)에게만 붙인다([설계](docs/design/agent-mcp.md)).
- **MCP 확인** — 프리셋이 권하는 MCP 의 연결 상태를 본다.
- **입력창 위 상태 한 줄** — 통과 수 · 사람이 손댈 것 · 켜진 선택 기능.
- **rm · lock** — 되살릴 수 있게 지우기, 같은 트리의 빌드 잠금.
