# 기능 설계

하네스 기능 하나에 파일 하나다. 그 파일만 읽고 만들 수 있게 V-모델로 쓴다(요구 ↔ 인수 기준, 연산 명세 ↔ 단위 시험, 설계 결정 · 이유 · 버린 선택지).

| 기능 | 파일 |
|---|---|
| Claude Design 화면 — 설계 단계의 Claude 가 만들고 루프는 저장소 안 사본을 읽는다 | [claude-design.md](claude-design.md) |
| 보안 기준 — 보안이 필요한 기능에만 OWASP 기준과 보안 시험을 붙인다 | [security-criteria.md](security-criteria.md) |
| 워크플로우 문서 — 흐름 정의에서 그림 두 장을 그리고, 루프의 구현자 · 게이트 · 검증자가 문서를 쓰고 확인한다 | [flow-docs.md](flow-docs.md) |
| 워커별 사용량 — loop run 이 끝난 뒤 대화 기록에서 워커마다 쓴 토큰을 읽어 trace · 보고서에 싣는다 | [worker-usage.md](worker-usage.md) |
| 에이전트별 MCP — loop run 이 MCP 서버를 그것을 쓰는 에이전트(화면 확인 · Figma)에게만 붙인다 | [agent-mcp.md](agent-mcp.md) |
| 단독 모드 — 구현자 하나가 기능 여럿을 차례로 구현 · 기록하고, 검증은 루프 끝에 한꺼번에 | [solo-mode.md](solo-mode.md) |
| 사람 대신 정하기 — 구현자가 되돌리기 쉬운 설계 결정을 정하고 남긴 뒤 사람에게 알린다 | [assumed-decisions.md](assumed-decisions.md) |
| 인수 시험 이의 — 구현자는 시험을 고치지 않고 이의하며, 구현하지 않은 시험 주인이 판정한다 | [acceptance-disputes.md](acceptance-disputes.md) |
| 계획에서 결정 닫기 — 명세 전체를 보는 계획이 열린 겉 동작을 찾아 정하고 결정 · 인수 시험에 남긴다 | [plan-decisions.md](plan-decisions.md) |
| 계획 점검(0.3.31, 효과 측정 전) — 결정에 갈래를 달고 하네스가 기능마다 따지지 않은 갈래를 센다, "배치" 갈래 추가 | [plan-check.md](plan-check.md) |
| 버그 수정 재현 확인(0.3.36) — 게이트가 고친 코드를 빼고 시험이 실패하는지 본다 | [bug-reproduction.md](bug-reproduction.md) |
| 문맥 예산(0.3.33 — 묶음 검토 나누기 R4 는 남음) — 기능당 문맥을 재서 단독 묶음 크기를 정하고, 같은 종류끼리만 묶는다(현장 기능 하나 = Web-Bench 의 8 ~ 14배) | [context-budget.md](context-budget.md) |
| 샌드박스에 막힌 것(0.3.32) — 샌드박스 루프가 끝나면 막힌 통신 · 쓰기를 대화 기록에서 모아 보이고, denyRead 를 Read 막음 규칙으로도 | [sandbox-violations.md](sandbox-violations.md) |
| 샌드박스 루프의 브라우저(0.3.32) — macOS 에서 브라우저 · 화면 확인 MCP 만 샌드박스 밖 좁힌 격리로 띄운다 | [sandbox-browser.md](sandbox-browser.md) |
