# 워크플로우 — 기능이 실제로 어떻게 도는가

사람이 읽는 문서다. 기능마다 한 파일이고, 순서는 늘 같다: 한 줄 요약 → 그림(개요 · 자세히) → 단계 → 코드 단위(함수마다 무엇을 왜) → 갈림길 → 실제 예시 → 왜 이렇게 흐르나.
그림은 `flows/<이름>.json` 에서 하네스가 그린다(`harness flow render`). 아래 표는 `harness flow index` 가 문서의 제목 · 한 줄 요약으로 만든다.
만드는 법(무엇을 · 왜)은 [설계](../design/README.md)와 [안내](../guide/README.md)에 있다.

<!-- flow-index: harness flow index 가 만든다. 손으로 고치지 않는다 -->
| 흐름 | 한 줄 요약 |
|---|---|
| [루프 한 바퀴](loop.md) | 사람(또는 cron)이 `harness loop run` 을 부르면, 셸이 토큰 0 으로 점검한 뒤 headless claude 의 루프 워크플로우가 바퀴마다 사용량을 보고 대기 기능 하나를 골라 새 구현자 → 게이트 → 새 검증자 → 기록을 돌리고, 끝에 회귀 점검 · 보고서 · 원장 커밋을 남긴다. |
| [게이트 — `feature verify`](gate.md) | 구현이 끝난 기능에 `harness feature verify ID` 를 부르면, 하네스가 그 기능의 변경에 결정론 검사(모델 없이 늘 같은 답을 내는 검사)를 싼 것부터 돌려 처음 실패한 곳에서 멈추고, 모두 통과하면 그때의 변경 지문과 함께 `verified` 로 적는다. |
| [독립 검증 — 대조표와 판정](review.md) | 게이트를 통과한(verified) 기능을 구현하지 않은 검증자가 `harness prompt review ID` 로 지시문을 받아 대조표(`.harness/verdicts/ID.json`)를 쓰면, `harness feature review ID --verdict-file …` 이 빠진 항목 · 위반을 모델 없이 보고 승인(reviewed)이나 반려(pending — 사유는 다음 구현 지시문으로)를 원장에 적는다. |
| [기록 — 커밋 · 기준선 · 승인](record.md) | 독립 검증을 통과한(reviewed) 기능에 `harness feature record ID` 를 부르면, 하네스가 검토 때 본 변경과 지금 트리가 같은지 다시 재고, 위험 파일이 없으면 원장에 `passing` 과 검증 파일 해시를 쓴 뒤 커밋(커밋 운용) 또는 기준선 갱신(커밋 없는 운용)으로 남기며, 위험 파일이면 변경을 보관한 채 사람 승인(`feature approve`)을 기다린다. |
| [설계 → 원장](design-to-ledger.md) | 대화 세션의 Claude 가 `design new` 로 설계 묶음(README + 기능마다 상세 설계 파일)을 만들어 채우고, `design check` · 사람 결정 · 독립 설계 검토 · 사람 확인을 거치면, `design import` 가 검사를 다시 통과한 설계의 기능 분해를 원장에 넣는다 — 루프는 그 원장과 각 기능 파일만 읽는다. |
| [Claude Design 화면](claude-design.md) | Figma 가 없는 화면은 설계 세션의 Claude 가 Claude Design 으로 만들고 사람은 고르기만 한다. 고른 화면의 파일 사본을 저장소 `screens/<기능 id>/` 에 두고 원장에 링크와 사본 폴더를 붙이면, 루프의 구현자는 그 사본을 `Read` 로 읽어 만들고 검증자는 사본과 대조한다. |
| [보안 기준 — 필요한 기능에만](security-criteria.md) | 설계의 보안 칸 · 사람의 `--security` · 게이트의 안전망이 기능을 보안 대상으로 표시하면, 그 기능에만 고른 보안 항목(S1~S10)과 보안 시험이 구현 지시문 · 검증 지시문 · 대조표에 붙고, 다른 기능의 지시문은 한 바이트도 바뀌지 않는다. |
| [샌드박스 루프](sandbox-loop.md) | 샌드박스를 켜고(`harness options on sandbox`) `loop run` 을 부르면, 하네스가 이 기계에서 켤 수 있는지 먼저 보고 Claude Code 샌드박스 설정(`--settings` JSON)을 만들어 사람 없는 claude 에 넘긴다. 그 안의 셸 명령은 작업 폴더 밖에 쓰지 못하고, 허용 주소 밖과 통신하지 못하고, 비밀 파일을 읽지 못한다. |
| [워크플로우 문서 — 기능을 만들며 그림까지](flow-docs.md) | `flow-docs` 를 켜면, 상세 설계에 처리 흐름이 있는 기능의 구현자가 흐름 정의(JSON)와 문서를 쓰고, 하네스가 그 정의에서 그림 두 장(개요 · 자세히)을 그리며, 게이트가 모양을 · 검증자가 내용을 확인해 기능과 함께 기록한다. |
| [워커별 사용량](worker-usage.md) | `loop run` 이 headless 세션을 끝내면, 하네스가 Claude Code 의 대화 기록에서 워커(구현자 · 검증자 · 실행기 · 본 세션)마다 쓴 토큰을 세어 trace 에 남기고, 보고서에 "워커별 사용량" 절이 생긴다. |
| [사람 대신 정하기 — 정하고 남긴 뒤 알린다](assumed-decisions.md) | 구현자는 먼저 찾는다 — 저장소에 있는 같은 것의 표현 · 다른 기능의 설명으로 알 수 있으면 따르고 남기지 않는다. 그래도 정할 수 없는 설계 결정을 만나면(`loop.decisions: assume`, 기본) 되돌리기 쉬운 쪽을 고르고 `feature assume` 로 남긴 채 구현을 이어 가고, 검증자가 그 선택을 본 뒤, 루프 결과 · 보고서 · 상태 줄이 사람에게 "대신 정한 것" 을 참고로 알린다(할 일이 아니다). |
| [단독 모드 — 구현자 하나가 기능 여럿을](solo-mode.md) | `loop.mode` 가 `solo` 면 루프가 묶음마다 구현자 하나를 띄우고, 그 구현자가 기능 `loop.soloBatch` 개(기본 5)를 차례로 구현 · 기록(게이트)한 뒤, 루프 끝에 검증자 하나가 검토 전 기능을 한꺼번에 보고 보고서를 남긴다. |
<!-- /flow-index -->
