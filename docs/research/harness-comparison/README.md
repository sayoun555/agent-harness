# 하네스 비교 실험 — 같은 모델로 다른 하네스와 견준다

**왜.** 사용자 질문 "우리 하네스가 다른 사람들 것에 비해 괜찮은가" 에 근거로 답하려고 한다. 만듦새 · 검증 장치 비교(이미 있는 [autonomous-coding.md](../autonomous-coding.md) 등)는 있지만, 같은 일을 시켜 결과를 견준 적이 없었다(2026-12-21).
**어떻게.** 리서치 세 갈래(방법론 · 다른 하네스 · 벤치마크) → 사전 등록(설계 동결) → 파일럿 → 본 실험.

| 문서 | 내용 |
|---|---|
| [01-methodology.md](01-methodology.md) | 작은 예산 비교 실험의 방법론 — 반복 수 · 통계 · 누출 막기 · 비용 회계 · 타당성 위협 |
| [02-harnesses.md](02-harnesses.md) | 다른 하네스들과 모델을 고정한 공개 비교 결과 |
| [03-benchmarks.md](03-benchmarks.md) | 다기능 · 숨긴 시험 벤치마크 후보와 고른 것(Web-Bench) |
| [04-preregistration.md](04-preregistration.md) | 사전 등록 — 가설 · 과제 · 조건 · 지표 · 분석 · 규칙(본 실행 전 동결), 등록 뒤 변경 |
| [05-pilot.md](05-pilot.md) | 파일럿 — Fable 1차(한도 문제로 Opus 로 바꿈), Opus 2차 |
| [06-results.md](06-results.md) | 본 실험 결과 — 실행별 점수 · 관찰(헛돌기 · r003 한도 막힘 · SDK 버퍼 오류) |
| [07-operations.md](07-operations.md) | 본 실험 운영 기록 — 멈춤 · 다시 시작 · 사용량 보호 · ralph 몫 실측 · Claude Code 판 고정 · 경량 조건 추가 · /tmp 정리 |
| [08-sensitivity-t23.md](08-sensitivity-t23.md) | 민감도 실행 — init 이 있는 네 프로젝트에서 표준 · 경량을 고정판 + T23 고침만으로 다시 |
| [09-tmp-purge.md](09-tmp-purge.md) | /tmp 의 참고 사본 32개가 지워진 일 — 디스크 98% 에서 macOS 긴급 정리, atime 규칙, 갱신 작업 |
| [10-analysis.md](10-analysis.md) | 주 분석 — H1~H3 검정(확인하지 못함) · init 유무로 나눈 두 덩어리 · 민감도(T23 만 고치면 같은 수준) · 비용(USD 다시 계산) · 상위 점수 실행 기록 읽기 |
| [11-failure-reading.md](11-failure-reading.md) | 실패 기록 읽기 — 하네스 실패 27개를 갈래로(벤치마크 결함 · 숨은 요구 · "둘 다 허용" · 늦게 온 첫 응답), 그로부터 고친 검증 규칙(0.3.26), 경량만 틀린 셋을 다시 읽고 묶음 검토를 바꾸지 않기로 한 까닭 |
| [12-followup.md](12-followup.md) | 후속 실행 계획 — 0.3.26 검증 규칙이 고치려던 작업과 단독 모드(0.3.27)를 같은 벤치마크로 다시(탐색, 조건마다 한 번) · 결과 요약 |
| [13-followup-rules.md](13-followup-rules.md) | 후속 ① 0.3.26 규칙(f02 ~ f05) — 대상 작업은 넷 다 통과, 사람 대신 정한 선택 8 건이 점수를 떨어뜨림(고쳐 보기로 확인) · 고칠 거리 후보 |
| [14-followup-solo.md](14-followup-solo.md) | 후속 ② 단독 모드(f01 · f06 ~ f09) — 끝까지 돌고 실행 비용 최소(경량의 87%), 점수 합 76 · 경량 83 · 표준 79(실행별로 단독 탓은 안 보임) |
| [15-followup-findings.md](15-followup-findings.md) | 후속 종합 — 공통 밖에서 잃은 22 개의 갈래(구현자의 겉 동작 선택 17 · 인수 시험 결함 4), 되풀이된 모양, 고칠 거리 추천 순서 |
| [16-probe-search-first.md](16-probe-search-first.md) | 탐침 ① "먼저 찾기" 규칙 A/B(12회) — 통과 수 · 비용은 같음, 겨냥한 좌표 순서는 새 2/3 · 옛 1/3(확인하지 못함), 남은 실패는 저장소에 답이 없는 겉 동작 |
| [17-probe-acceptance-disputes.md](17-probe-acceptance-disputes.md) | 탐침 ③ 인수 시험 이의 — f06 재현 2회 모두 이의 → 시험 주인 fix → 잃었던 19 · 20 통과, 반대 경우 2회 모두 uphold(첫 시도가 T30 을 찾음), 고친 시험 하나는 단언이 약해짐 |
| [18-probe-plan-decisions.md](18-probe-plan-decisions.md) | 탐침 ④ 계획에서 결정 닫기 — 새 계획이 좌표 순서 · 리플레이 시작 수를 5 대 0 으로 닫음(빈 기록 "보인다" 는 문구를 고친 뒤), 그 정의로 구현한 task-16 이 0/14 → 3/3. 독립 검증 아님 |
| [19-full-runs-0330.md](19-full-runs-0330.md) | 전체 실행 — 하네스 0.3.30(1 ~ 4단계) 단독, 하네스만 두 번씩 다시 돌림: jotai 15 → 16 · 15, grid 11 → 12 · 12. 오른 자리는 계획이 닫은 겉 동작뿐이고 매번 닫히지는 않음. jotai 는 두 번 다 11 ~ 16% 싸고 반려 7 → 1 |
| [20-grid-content-order.md](20-grid-content-order.md) | grid 에서 하네스가 약했던 까닭 — 모드가 아니라 task-18 손잡이를 `.content` 맨 앞에 끼워 자식 순서로 찾는 12 ~ 16 의 숨은 시험이 어긋남. 손잡이만 뒤로 옮기면 12 → 15 |
| [21-context-budget-solo.md](21-context-budget-solo.md) | 단독 모드 문맥 예산의 효과 — jotai 같은 판에서 auto(묶음 10)가 고정 5 보다 24% 싸고 33% 빠름, 점수 16 대 17(갈린 task-18 은 지난 실행 4번 중 3번 실패). 현장 기록 재생에서 auto 묶음 1. 동시 실행이 포트 3211 로 부딪힌 사고와 드러난 단독 모드 약점 |
| [22-plan-check-ab.md](22-plan-check-ab.md) | 계획 점검 A/B(계획만) — jotai 빈 상태를 새 판 3/3(옛 2/3), grid 손잡이 DOM 순서는 옛 · 새 0/3 → "배치" 문구를 DOM 안 순서로 고친 0.3.35 에서 3/3, grid 전체 실행 12 → 16(13 ~ 16 이 삶). 계획 비용 +15%. 규칙 7 은 남긴다 |
| [23-large-project.md](23-large-project.md) | 큰 저장소(dask 릴리스 셋, 변경 21 ~ 39개)에서 하네스 대 그냥 시키기 — 사전 등록. 과제 · 채점 검증 · 정답이 새는 길 · 규칙. 결과는 아직 |

실행 도구: 저장소의 `bench/`(작업 폴더 · 조건 실행 · 채점 · 토큰 · 감사 · 분석).
