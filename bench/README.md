# bench — 하네스 비교 실험 도구

같은 모델 · 같은 명세로 네 방식(plain · ralph · anthropic-ref · harness)을 돌려 숨긴 시험으로 채점한다. 설계와 규칙: [docs/research/harness-comparison/04-preregistration.md](../docs/research/harness-comparison/04-preregistration.md).

| 파일 | 하는 일 |
|---|---|
| `run-study.sh <계획> <projects> <모델> <분>` | 계획대로 차례로, 결과 있는 실행은 건너뜀 · 인프라 실패는 한 번만 다시 · 사용량 보호 |
| `run-one.sh <조건> <프로젝트> <실행 폴더> <모델> <분> [포트]` | 한 실행: 작업 폴더 → 조건 실행(상한까지) → 채점 · 토큰 · 감사 → 한 줄 JSON. 조건: plain · ralph · anthropic-ref · harness · harness-light(탐색) · harness-t23 · harness-light-t23(민감도, `HARNESS_T23` 필요) · harness-solo · harness-fe · harness-solo-fe(후속: 단독 모드 · 프론트엔드 기준) |
| 환경 변수 `SOLO_BATCH` · `SEED_TRACE` | 단독 묶음을 숫자로 고정 · 지난 실행의 loop-usage 줄을 trace 에 넣어 auto 가 잰 값으로 묶음을 정하게(문맥 예산 효과 측정) |
| `plan.py` · `plan_add_condition.py` | 시드로 섞은 실행 계획 · 본 실험 중 조건 하나를 끼운 계획 |
| `webbench/workdir.sh` | 시작 폴더(참조 구현 · 시험 · 작업 목록 제외, src-init → src, SPEC.md) |
| `webbench/spec.py` | tasks.jsonl · tasks.yml → SPEC.md(원문 순서대로) |
| `webbench/grade.sh` | 에이전트 src 를 깨끗한 사본에 넣고 시험 1..N 을 playwright 한 번에 → 작업별 통과. `GRADE_REPORT=경로` 면 보고서 원본도 남긴다 |
| `failures.py <보고서>…` | 남긴 보고서에서 실패한 시험을 한 줄씩(작업 · 시험 이름 · 첫 오류 · Locator) — 실패 갈래 나누기용(research 11) |
| `webbench/select.sh` | 시드로 섞어 검증(참조 20/20 · 뼈대 ≤2/20)한 프로젝트를 차례로 |
| `usage.sh` | 작업 폴더의 모든 세션 · 하위 에이전트 토큰(message id 중복 제거) |
| `audit.sh` | 도구 호출의 숨긴 자료 · 벤치마크 이름 · 웹 도구, SPEC 변경 |
| `analyze.py <실험 폴더>` | 사전 등록 분석: 점수표 · H1~H3 정확 부호뒤집기 검정(Holm) · t · 부트스트랩 구간 · 민감도(-t23 바꿔 넣기) · 비용 · 표준 단가 USD → 마크다운 |
| `conditions/ralph-setup.sh` · `anthropic-ref-setup.sh` | 기준선 원본을 고정 커밋에서 받아 최소로만 고친다 |
| `prompts/goal.txt` · `harness-planner.md` | 조건에 주는 글 원문 |
| `tests/run-study-guard.sh` | run-study.sh 의 사용량 보호 · 인프라 재실행 시험(가짜 claude, 모델 호출 없음) |

## 큰 저장소 비교 — `large/`

Web-Bench 는 작은 앱이라, 7만 줄이 넘는 공개 저장소(dask)의 릴리스 하나를 통째로 맡겨 하네스와 그냥 시키기를 견준다. 설계와 규칙: [23-large-project.md](../docs/research/harness-comparison/23-large-project.md). 자료 폴더는 `BENCH_LARGE`(기본 `/Users/Shared/bench-study/large`).

| 파일 | 하는 일 |
|---|---|
| `large/setup-task.sh` | SWE-EVO 과제 하나의 시작 코드 · 시험 목록 · 그 날짜의 의존성으로 만든 파이썬 환경 |
| `large/spec.py` | 릴리스 노트 + PR 설명 + 닫은 이슈 → SPEC.md(두 조건에 같게) |
| `large/grade.py` | 에이전트의 시험 파일을 버리고 공식 시험으로 채점 — 항목 · 새 시험 · 새로 깨뜨린 회귀 시험. `--gold` 면 기준 답을 채점(검증용) |
| `large/make-valid.py` · `large/items.py` | 이 기계에서 성립하는 시험 목록 · 시험과 릴리스 노트 항목(PR)의 짝 |
| `large/new-run.sh` · `large/run.sh` | 실행 폴더 하나(코드 + 전용 환경) · 한 실행(조건 plain · light · standard · solo → 채점 · 토큰 · 감사) |
| `large/goal.txt` · `large/planner.md` | 조건에 주는 글 원문 |

필요한 것: claude(구독 로그인) · node · npx · uv · gh · jq · Web-Bench 저장소 사본(`git clone https://github.com/bytedance/web-bench`, `7b31ca2`).
실행 폴더는 홈 밖(`/Users/Shared/bench-study`)에 둔다 — 홈 아래면 상위 폴더 탐색으로 실험자의 전역 CLAUDE.md 가 실린다(docs/troubleshooting T22). 도구 사본 · 고정 하네스 · 기준선 원본은 `~/bench-study/` 에 둔다(저장소 밖).
