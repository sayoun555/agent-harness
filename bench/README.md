# bench — 하네스 비교 실험 도구

같은 모델 · 같은 명세로 네 방식(plain · ralph · anthropic-ref · harness)을 돌려 숨긴 시험으로 채점한다. 설계와 규칙: [docs/research/harness-comparison/04-preregistration.md](../docs/research/harness-comparison/04-preregistration.md).

| 파일 | 하는 일 |
|---|---|
| `run-one.sh <조건> <프로젝트> <실행 폴더> <모델> <분> [포트]` | 한 실행: 작업 폴더 → 조건 실행(상한까지) → 채점 · 토큰 · 감사 → 한 줄 JSON |
| `webbench/workdir.sh` | 시작 폴더(참조 구현 · 시험 · 작업 목록 제외, src-init → src, SPEC.md) |
| `webbench/spec.py` | tasks.jsonl · tasks.yml → SPEC.md(원문 순서대로) |
| `webbench/grade.sh` | 에이전트 src 를 깨끗한 사본에 넣고 시험 1..N 을 playwright 한 번에 → 작업별 통과 |
| `webbench/select.sh` | 시드로 섞어 검증(참조 20/20 · 뼈대 ≤2/20)한 프로젝트를 차례로 |
| `usage.sh` | 작업 폴더의 모든 세션 · 하위 에이전트 토큰(message id 중복 제거) |
| `audit.sh` | 도구 호출의 숨긴 자료 · 벤치마크 이름 · 웹 도구, SPEC 변경 |
| `conditions/ralph-setup.sh` · `anthropic-ref-setup.sh` | 기준선 원본을 고정 커밋에서 받아 최소로만 고친다 |
| `prompts/goal.txt` · `harness-planner.md` | 조건에 주는 글 원문 |

필요한 것: claude(구독 로그인) · node · npx · uv · gh · jq · Web-Bench 저장소 사본(`git clone https://github.com/bytedance/web-bench`, `7b31ca2`).
기록은 `~/bench-study/` 에 쌓인다(저장소 밖 — 실행 폴더에 숨긴 자료가 섞이지 않게).
