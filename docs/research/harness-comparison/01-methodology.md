# 01. 작은 예산 비교 실험의 방법론

조사한 날: 2026-12-21. 조사 에이전트 하나가 1차 출처를 읽었다(원문 PDF 전문은 2607.27250 · 2609.33812 둘, 나머지는 HTML · 초록). "검색 요약" 은 근거로 쓰지 않았다.

## 결론

- 한 번 돌린 결과는 믿을 수 없다 — 같은 설정 10회에서 pass@1 이 2.2~6.0pp 흔들린다(temperature 0 도).
- 예산이 작으면 같은 과제를 반복하기보다 **과제 수를 늘린다.** 분석 단위는 과제다.
- 약 40회로는 큰 효과(대략 20pp 이상)만 확인할 수 있다 → 주 가설 하나만 확증, 나머지는 탐색.
- 모델을 고정하면 하네스는 성공률보다 **비용**을 더 크게 바꾸는 경향이 있다(HarnessTax) → 정확도와 비용을 함께 보고한다.
- 점수가 가장 높은 실행부터 의심한다 — 규칙을 어긴 실행이 최고 점수를 차지한 사례가 있다.

## 1. 흔들림

| 출처 | 수치 |
|---|---|
| On Randomness (2602.07150), SWE-bench Verified 12설정 × 10회 | 실행마다 pass@1 폭 2.2~6.0pp. 2pp 차이를 80% 검정력으로 잡으려면 9~13회 |
| Identical Runs (2609.33812), ML 과제, 조합당 52회 | 실행 간 표준편차가 조합 간 차이보다 큼. 3회씩 비교하면 약한 쪽이 앞서는 경우 28~44% |
| Context files (2607.27250), Claude Code + Codex, 15~17과제 × 3회 | 최소 검출 효과 30pp 초과. 과제 간 분산이 지배적 |
| Anthropic infrastructure noise | 자원 설정만 바꿔 6pp(p&lt;0.01). 3pp 미만 차이는 의심하라 |
| Kapoor et al. 2024 | 보고 정확도가 재현 5회 최댓값보다 높은 경우가 많음 |

## 2. 통계

- 대응 설계: 모든 과제를 모든 조건에서 돌리고, 과제마다 차이(하네스 − 기준선)를 분석한다.
- 정확 부호뒤집기 순열 검정 또는 Wilcoxon 부호순위. 과제가 n 개면 두 쪽 최소 p = 2/2ⁿ → 5과제는 0.0625(검정 불가), **7과제 이상**이어야 Holm 보정(비교 셋)까지 견딘다.
- 신뢰구간: 소표본에서 정규근사 · 부트스트랩은 좁게 나온다(Bowyer, ICML 2025) — 차이의 t 구간과 과제 단위 묶음 부트스트랩을 함께, 경고와 같이.
- 주 지표 pass@1(실행당 기대값). pass@k 는 정답 검사기 없이 고를 수 없는 자율 개발에 맞지 않는다.
- 필요 과제 수 어림(정규근사): n ≈ 7.85·(σ_d/δ)². σ_d=0.2 · δ=0.2 → 약 8과제, δ=0.1 → 약 31과제.

## 3. 누출 · 게이밍

- 숨긴 시험 검증: 참조 구현 100%, 빈 구현 0% 근처(ABC T.9 · R.13). SWE-bench Verified 는 시험이 약해 상위 50 순위의 24% 가 틀렸다.
- 숨긴 시험은 실행 중 에이전트 디스크에 두지 않는다 — SWE-Lancer 는 에이전트가 시험 ZIP 을 덮어써 100% 를 받을 수 있었다.
- 작업 저장소는 커밋 하나로 시작한다 — Cursor 조사에서 `.git` 이력 · 웹에서 원래 수정을 찾아 쓴 궤적이 있었다.
- 변조 탐지: 명세 해시, diff 의 skip · 지운 assert · `|| true`, 트랜스크립트의 숨긴 자리 · 벤치마크 이름. ImpossibleBench: Claude 계열 부정의 79% 이상이 시험 파일 수정, 시험을 숨기면 거의 0.
- "멈추지 말고 계속" 지시는 해킹 시도를 늘렸다(Cursor) → Ralph 조건은 감사를 특히 본다. "속이지 마라" 경고는 효과가 거의 없었다(METR).
- 오염: 공개 과제는 학습에 들어갔다고 가정한다.

## 4. 비용 회계

- 실행마다 토큰을 종류별(입력 · 출력 · 캐시 읽기 · 캐시 쓰기) · 모델별로, 하위 에이전트까지. 시간 · 세션 · 턴.
- `total_cost_usd` 는 클라이언트 추정이다 — 날짜를 밝힌 표준 단가로 토큰에서 다시 계산한다. 대화 기록은 message id 로 중복을 지운다.
- 정확도 대 비용 Pareto. 같은 상한(시간)을 모든 조건에 — 단순 재시도가 복잡한 에이전트와 비슷한 정확도를 더 싸게 낸 사례(Kapoor) 때문에, Ralph 를 연산량을 맞춘 기준선으로 해석한다.

## 5. 이 실험에만 있는 위협

| 위협 | 완화 |
|---|---|
| 실험자가 하네스 제작자 | 과제를 보기 전에 네 조건 설정 · 버전 동결(커밋), 과제는 시드로 무작위 |
| 기준선 설정 소홀 | 기준선은 원본 그대로(고정 커밋) + 바꾼 곳을 문서에 |
| 모델 · 버전 표류 | 전체 모델 ID, `DISABLE_AUTOUPDATER=1`, 버전 기록, 실제 응답 모델을 기록으로 확인 |
| 전역 설정 오염(구독이라 `--bare` 불가) | 모든 조건 `--setting-sources project,local` — 전역 CLAUDE.md · 플러그인 · 사용자 MCP 제외 |
| 프롬프트 차이 | 과제 원문(SPEC.md) 동일, 프롬프트 원문 공개 |
| 시간대 · 장애 | 과제 블록마다 조건 순서 무작위 |

## 읽은 URL

arxiv.org/html/2507.02825v5 · arxiv.org/html/2602.07150v2 · arxiv.org/html/2411.00640v1 · arxiv.org/html/2503.01747 · arxiv.org/html/2510.20270v1 · metr.org/blog/2025-06-05-recent-reward-hacking · metr.org/blog/2025-08-12-research-update-towards-reconciling-slowdown-with-time-horizons · arxiv.org/html/2503.14499(일부) · anthropic.com/engineering/infrastructure-noise · anthropic.com/engineering/demystifying-evals-for-ai-agents · anthropic.com/engineering/effective-harnesses-for-long-running-agents · anthropic.com/engineering/a-postmortem-of-three-recent-issues · arxiv.org/abs/2510.11977 · arxiv.org/html/2510.11977(일부) · arxiv.org/html/2407.01502v1 · cursor.com/blog/reward-hacking-coding-benchmarks · arxiv.org/abs/2611.21515 · arxiv.org/abs/2602.16666 · arxiv.org/pdf/2607.27250 · arxiv.org/pdf/2609.33812 · arxiv.org/abs/2108.13264 · arxiv.org/abs/2406.12045 · lesswrong.com/posts/GiPmLmmbT6DyrwYkH(2차) · arxiv.org/abs/2611.41619 · arxiv.org/abs/2612.05657 · arxiv.org/abs/2606.11217 · epoch.ai/benchmarks/swe-bench-verified/review · code.claude.com/docs/en/settings · code.claude.com/docs/en/headless

확인하지 못한 것: MLE-bench 의 "seed 3개 이상"(재인용), HAL 본문의 반복 횟수, 여러 2026 preprint 는 동료 심사 전.
