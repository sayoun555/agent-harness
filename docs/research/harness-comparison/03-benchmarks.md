# 03. 벤치마크 — 다기능 · 숨긴 시험

조사한 날: 2026-12-21. 조사 에이전트 하나(하위 에이전트 넷)가 논문 · 저장소를 읽었고, 추천에 쓴 핵심 수치는 원문을 다시 열어 확인했다.

## 결론

**Web-Bench**(bytedance/web-bench, 2025-05, Apache-2.0)를 쓴다. 프로젝트 50개 × 서로 의존하는 작업 20개, 숨긴 Playwright e2e 로 채점하고 작업마다 앞 작업 시험까지 다시 돌린다(회귀).

왜 순차 · 다기능인가: 단일 과제에서는 모델을 고정하면 하네스 차이가 작다(NL2Repo 1점 미만, TB2 2~6점, HarnessTax 는 성공률 거의 같고 비용만 다름). 같은 모델이라도 과제를 이어 하면 점수가 크게 떨어진다 — SWE-Milestone 80% 넘음 → 38%, FeatureArc 62.7 → 28.5(뒤 단계 실패의 72.9% 가 앞 단계 결함을 물려받았고 앞선 실패의 약 95% 를 에이전트가 몰랐다). 기능마다 검증 · 회귀 감사가 노리는 실패가 이것이다.

## 후보(요약)

| 이름 | 형식 | 채점 | 고르지 않은 이유 |
|---|---|---|---|
| **Web-Bench** | 웹앱, 의존 작업 20개 | 숨긴 Playwright, 회귀 포함 | (고름) |
| SlopCodeBench | Python CLI/API, 체크포인트마다 명세 추가 | 숨긴 시험 4종 | 2순위 — 웹이 아니고 체크포인트 순차라 "전체 명세" 로 바꾸기 어렵다. 다음 단계 후보 |
| NL2Repo-Bench | 긴 문서 → 저장소 | 숨긴 pytest | 정답이 채점 이미지에 든 결함(#21), OpenHands 전용 |
| SWE-Milestone | 실제 릴리스 마일스톤 연속 | 컨테이너 F2P/P2P | 구간당 2~4.4h — 예산 초과 |
| Commit0 | 명세 + 비운 뼈대 | 시험이 에이전트에게 보임 | 숨기지 않음 |
| SWE-bench 계열 · SWE-Lancer · FeatBench | 과제 하나에 기능 하나 | 숨긴 시험 | 다기능이 아님 |
| BOBA · FeatureArc · VCB 1-100 | 순차 | — | 공개 안 됨 |

## Web-Bench 를 이렇게 쓴다(공식과 다른 점)

- **전체 명세 방식.** 공식은 작업을 하나씩 준다. 이 실험은 init · task-1..20 설명을 원문 그대로 이어 붙인 SPEC.md 하나를 주고, 끝에 시험 1~20 으로 채점한다 — 기능을 나누는 일까지 각 조건이 하게 해야 하네스의 분해 · 기능별 검증이 시험된다(조사 추천의 "비공식 모드").
- 공식 지표(처음 실패한 작업 전까지의 수)도 함께 낸다.
- 시작 폴더: 참조 구현(src) · 시험(test) · 작업 목록 · readme 를 뺀 프로젝트 + src-init 를 src 로. 의존성은 미리 설치.
- 채점기(`bench/webbench/grade.sh`)는 에이전트의 src 만 깨끗한 사본에 넣는다. 검증: react 에서 참조 구현 20/20, 시작 뼈대 0/20.
  - 첫 채점기는 참조 구현이 11/20 이었다 — 시험이 쓰는 도우미(`@web-bench/test-util`)를 뺐기 때문이다. 저장소의 libraries/test-util 을 넣어 고쳤다.
- 오염: 2025-05 공개라 학습에 들어갔을 수 있다. 네 조건이 같은 과제를 받으므로 비교는 공정하지만, 모든 조건이 천장에 닿으면 차이가 안 보인다 — 파일럿에서 본다. 웹 검색 · 가져오기는 막는다.

## 읽은 URL(대표)

arxiv.org/abs/2505.07473 · github.com/bytedance/web-bench(wiki · agent_service.py · tools/evaluator · libraries/test-util/test.sh · projects/react · 이슈) · huggingface.co/datasets/bytedance-research/Web-Bench · arxiv.org/abs/2603.24755 · github.com/SprocketLab/slop-code-bench · arxiv.org/html/2512.12730v2 · arxiv.org/html/2603.13428v4 · github.com/DeepCommit-ai/SWE-Milestone · arxiv.org/abs/2610.37434 · arxiv.org/abs/2611.02207 · arxiv.org/abs/2605.24110 · arxiv.org/abs/2612.05657 · arxiv.org/html/2601.11868v1 · github.com/harbor-framework/harbor · docs.harborframework.com(multi-step) · arxiv.org/abs/2412.01769 · arxiv.org/html/2503.07010v2 · arxiv.org/html/2509.22237v2 · arxiv.org/html/2505.16975v3 · arxiv.org/html/2502.12115v4 · swebench.com. 전체 목록은 조사 보고 원문(이 세션 기록)에 있다.
