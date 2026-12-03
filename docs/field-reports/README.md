# 현장 보고와 반영

실제 프로젝트에 하네스를 붙여 쓰면서 나온 문제와, 하네스가 어떻게 바뀌었는지 정리한다.
보고 하나에 파일 하나다(`<보고 글자>-<영문 요약>.md`). 항목마다 소제목 아래에 보고 · 확인 · 반영을 문단으로 적는다. 하네스 스스로 · 퍼즈 · Windows 에서 찾은 것과 측정 · 남은 한계도 각자 파일이다.

아래 표는 처음 보고(A~E)의 적용 환경이다.

| 보고 | 적용 환경 |
|---|---|
| A~D | Android(Kotlin) 신규 저장소. 커밋 0개, "커밋 흔적 금지 · 하네스 파일을 git 에 넣지 않음 · 루프는 쓰지 않음" |
| E | C 펌웨어 저장소. 로컬 전용 설치 · 커밋 없이 운용 · 순차 루프. 세션은 다른 저장소에서 열었다(그 세션에는 플러그인이 없고, 워크플로우는 인라인 사본으로 돌렸다) |

## 목차

| 보고 | 파일 |
|---|---|
| 보고 A — 커밋 없는 운용과 품질 기준 (10건) | [A-no-commit-and-quality.md](A-no-commit-and-quality.md) |
| 보고 B — 검증의 기준과 프롬프트 (5건) | [B-review-criteria-and-prompts.md](B-review-criteria-and-prompts.md) |
| 보고 C — 루프 밖 운용 (6건) | [C-outside-the-loop.md](C-outside-the-loop.md) |
| 보고 D — 커밋 없는 운용의 기록·보관 (5건) | [D-no-commit-records.md](D-no-commit-records.md) |
| 보고 E — 진행 중인 기능과 루프의 반복 (9건) | [E-in-progress-and-loop-repeats.md](E-in-progress-and-loop-repeats.md) |
| 하네스 스스로 찾은 것 | [found-by-harness.md](found-by-harness.md) |
| 원장 퍼즈가 찾은 것 | [found-by-ledger-fuzz.md](found-by-ledger-fuzz.md) |
| Windows 지원에서 찾은 것 | [found-on-windows.md](found-on-windows.md) |
| 그 뒤 추가 | [later-requests.md](later-requests.md) |
| 보고 H — 레거시 리팩터링 현장 (8건) | [H-legacy-refactoring.md](H-legacy-refactoring.md) |
| 보고 H 추가분 — 결제 단계를 돌린 뒤 (6건) | [H2-after-payment-stage.md](H2-after-payment-stage.md) |
| 보고 I — 서버 · 웹 · 앱이 한 저장소에 있는 현장 (7건) | [I-monorepo-server-web-app.md](I-monorepo-server-web-app.md) |
| 보고 J — 모노레포 첫 루프 (18건) | [J-monorepo-first-loop.md](J-monorepo-first-loop.md) |
| 보고 K — 0.3.1 을 쓴 뒤 (7건) | [K-after-0-3-1.md](K-after-0-3-1.md) |
| 보고 L — 판단 대기를 풀고 나서 (2건) | [L-after-decision-wait.md](L-after-decision-wait.md) |
| 보고 M — 0.3.2 로 돌린 뒤 (4건) | [M-after-0-3-2.md](M-after-0-3-2.md) |
| 보고 N — 0.3.2 운행 중 추가 (3건) | [N-during-0-3-2.md](N-during-0-3-2.md) |
| 보고 O — Python 새 저장소, 설계부터 (12건) | [O-python-new-repo.md](O-python-new-repo.md) |
| 보고 P — 설계 전 자료 수집 저장소 (7건) | [P-research-repo-before-design.md](P-research-repo-before-design.md) |
| 보고 Q — 모노레포 0.3.7 운행 (2026-11-21 ~ 23, 9건) | [Q-monorepo-0-3-7.md](Q-monorepo-0-3-7.md) |
| 보고 R — Claude Code Code Mode (관찰 1건) | [R-code-mode.md](R-code-mode.md) |
| 보고 S — 앱 기본기 점검 항목 (제안 1건) | [S-app-basics-checklist.md](S-app-basics-checklist.md) |
| 보고 U — 선택 기능이 꺼져 있는 줄 몰랐다 (사용자 질문 1건) | [U-options-unknown.md](U-options-unknown.md) |
| 보고 V — 모노레포 루프에서 보내려던 결함 셋 (2026-11-25 기록, 2026-12-02 받음) | [V-monorepo-three-defects.md](V-monorepo-three-defects.md) |
| 보고 W — 샌드박스 루프로는 테스트가 돌지 않았다 (2026-12-03) | [W-sandbox-toolchains.md](W-sandbox-toolchains.md) |
| 보고 X — 경량 모드 첫 운행 (2026-12-03) | [X-light-mode-first-run.md](X-light-mode-first-run.md) |
| 보고 Y — Claude Design 연동 제안 (2026-12-03) | [Y-claude-design.md](Y-claude-design.md) |
| 보고 Z — 경량 모드 두 번째 운행과 묶음 옮기기 (2026-12-03) | [Z-light-mode-second-run.md](Z-light-mode-second-run.md) |
| 측정 | [measurements.md](measurements.md) |
| 남은 한계 | [limits.md](limits.md) |

하네스를 만들며 부딪힌 문제는 [트러블슈팅](../troubleshooting/README.md)에 있다.
