# 리서치

agent-harness 가 왜 이렇게 생겼는지의 근거.

| 문서 | 내용 |
|---|---|
| [papers.md](papers.md) | 논문과 신뢰도 티어 |
| [industry.md](industry.md) | 하네스·루프·그래프 엔지니어링 업계 자료, 구글, GitHub 생태계 |
| [pilot-evidence.md](pilot-evidence.md) | 이전 프로젝트 하네스의 16개 파일럿 실험과 한계 |
| [base-assessment.md](base-assessment.md) | 이전 하네스가 좋은 베이스였는지, 무엇을 물려받았는지, 어떻게 확정할지 |
| [explorer-accuracy.md](explorer-accuracy.md) | 찾기 전용 에이전트(Haiku)가 긴 코드에서 정확한가 — 질문 12개 · 함정 3개 · 지어냄 대조, 시작 고정 비용 |
| [autonomous-coding.md](autonomous-coding.md) | Anthropic 참고 구현(claude-quickstarts/autonomous-coding)과 나란히 — 같은 뼈대, 하네스가 더한 것과 이유, 가져온 것 · 가져오지 않은 것 |
| [anneal.md](anneal.md) | 같은 이름의 프로젝트 넷(mosonlab · google · tinytownsoftware · KazzyAPI) — headless 세션이 사용자 전역 설정을 얼마나 싣는지 실측(도구 없는 세션 40,504 → 3,997 토큰), 가져올 것 · 가져오지 않을 것 |
| [harness-comparison/](harness-comparison/README.md) | 같은 모델로 다른 하네스(plain · Ralph · Anthropic 참고 구현)와 견주는 실험 — 방법론 · 다른 하네스 · 벤치마크 조사, 사전 등록, 결과 |
| [worker-session-cost.md](worker-session-cost.md) | 워커를 독립 세션으로 돌리면 — 서브에이전트와 같은 일의 시작 입력(격리 3,848 대 3,371), 현장 실행 하나의 워커별 사용량, 격리한 루프에 실리는 MCP, 구조 세 안 비교 |
| [sandbox-mitigations/](sandbox-mitigations/README.md) | 샌드박스 루프의 단점 여덟 가지와 보완안 — 모델 없이 sandbox-runtime 으로 시험(macOS 브라우저 서버 길 e2e 4/4 · Linux bubblewrap 의 Chromium · 막힌 기록 모으기), 권고 순서 |
| [autonomous-decisions.md](autonomous-decisions.md) | 사람 없이 정하기 · 틀린 인수 시험 · 사람에게 알리기 — 업계 · 논문 · 실무 · 내부 실행 네 경로 조사, 고칠 안의 조사 전 · 뒤 |

## 설계 결정과 근거

| 결정 | 근거 | 근거의 강도 |
|---|---|---|
| 루프 종료 조건은 LLM 판단이 아니라 acceptance 명령 | Huang ICLR'24, Kamoi TACL'24, CRITIC ICLR'24 | 강함 (A) |
| 실패 사유와 출력을 다음 시도에 넣는다 | Reflexion NeurIPS'23, Self-Debug ICLR'24 | 강함 (A) |
| 적대자는 구현자와 다른 에이전트, 기본값은 통과 | Zheng NeurIPS'23, 파일럿 ADVERSARY | 중간 (A + 작은 파일럿) |
| 적대자에게 diff 전체와 신규 파일을 준다 | Agent-as-a-Judge (Meta'24) | 중간 (B) |
| 테스트 약화를 결정론으로 검사 | Lee `2605.01471` | 약함 (C) — 방향만 |
| 시도 한도·같은 실패 반복 한도·예산 하한 | SWE-PRM (IBM'25), `2606.01416`, 루프 엔지니어링 `2608.21884` | 중간 (B + C) |
| 규칙 주입을 늘리지 않는다 | 파일럿 COMPLIANCE·BOUNDARY·DRIFT, Lost in the Middle TACL'24, `2510.05381` | 중간 (A + 작은 파일럿) |
| 생성 규칙은 강제하지 않고 과설계도 위반으로 본다 | 파일럿 GENQUALITY, Vercel 도구 축소 사례 | 약함 (파일럿 n=1~2) |
| 병렬 분기를 넣지 않는다 | Cognition·Anthropic 합의, MAST | 중간 |
| 사람 노드: 위험 파일 승인, 막힘, 판단 요청 | Böckeler 2026-04, Osmani 2026-06, `2604.11378` | 약함~중간 (업계 합의, 실험 없음) |
| 통과 못 한 변경은 브랜치에 보관 | 이번 구현에서 찾은 결함(승인 대기 코드가 다음 커밋에 섞임) | 테스트로 확인 |
| 약한 한국어 마커는 경고만 | 이전 프로젝트 트러블슈팅, 이번 파일럿에서 재현 | 사례 2건 |
| 구현자는 인수 시험을 고치지 않고 이의만 남긴다(제안) | ImpossibleBench `2510.20270`, Anthropic · Codex · SWE-agent 관례, 판정자 편향 `2505.16222` | 중간 (A + 업계 관례, 우리 실험 없음) |
| 가정하기 전에 저장소 · 명세 전체에서 찾는다(제안) | Codex 계획 모드, HiL-Bench `2604.09408`, 내부 실행 14 개 | 중간 (B + 내부 사례 n 작음) |

근거가 "약함" 인 줄은 측정으로 바뀔 수 있다. [base-assessment.md](base-assessment.md) 의 비교 실험이 그 측정이다.
