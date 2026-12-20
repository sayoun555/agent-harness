# 하네스 자체의 시험

[안내 목차](README.md) · [기능 목록](../../README.md)

## 테스트

```bash
bash tests/run.sh                     # 결정론 부품(LLM 없이 같은 입력에 같은 결과) 테스트 325개, 모델 호출 없음
node tests/workflow-sim.mjs           # 루프 그래프: LLM 만 가짜, 하네스 명령은 실제 실행. 워크스페이스별 MCP 지시 포함
node tests/workflow-sim-parallel.mjs  # 병렬 분기: 실제 git 워크트리, 충돌 포함
node tests/workflow-sim-ledger.mjs    # 커밋 없는 운용: 커밋 0개 저장소, 같은 트리 병렬, 커밋·ref 0개 확인
node tests/workflow-sim-recovery.mjs  # 복구: 전용 에이전트 없는 세션 · 프로젝트 밖 작업 디렉터리 · 잃은 응답 · 헛도는 반복 · 판정 제출 막힘 · drift 재확인 · 멈춤 요청 · 예상 사용량 멈춤 · 사전 점검의 사용량 · 루프 예산 · 사람 작업 대기 · 실행기 모델 · 경량 모드
node tests/fuzz-ledger.mjs            # 원장 퍼즈: 명령을 무작위 순서로 돌려 규칙끼리 부딪히는 곳을 찾는다 (모델 호출 없음, 시드로 재현)
node tests/mutation.mjs [--jobs N] [id]  # 가드 변이: 차단 가드(tests/mutations.tsv)를 하나씩 꺼서 지정한 시험 가운데 하나가 실패하는지 본다
```

## 가드 변이 시험 (`tests/mutation.mjs`)

가드가 동작해도 그것을 지키는 시험이 없으면, 리팩터링으로 가드가 빠져도 시험이 모두 통과한다. 처음 돌렸을 때 test-guard 의 "케이스 수 감소" 검사를 꺼도 시험 355개가 모두 통과했다 — 케이스를 지우면 단언도 같이 줄어 단언 검사에 먼저 걸렸기 때문이다(그 뒤 `test_guard_fails_when_case_removed_keeping_assertions` 를 더했다).

- 목록 `tests/mutations.tsv`: id · 파일 · 앵커(정확히 한 번 나오는 글) · 바꿀 글 · 잡아야 할 시험(`HARNESS_TEST_FILTER` 정규식) · 설명.
- 러너는 저장소를 임시 폴더에 복사해(.git 빼고) 바꾼다. 앵커가 한 번이 아니면, 셸 파일이 `bash -n` 을 통과하지 못하면, 필터에 맞는 시험이 없으면 "목록 오류" 다 — 문법 오류로 시험이 실패하면 가드를 지킨 것처럼 보이기 때문이다(google/anneal 의 `ci/check_guard_mutation.py` 와 같은 규칙).
- 새 차단 가드를 넣으면 목록에 한 줄 더하고, 고침을 빼면 실패하는 시험이 있는지 여기서 확인한다.
- CI 에는 넣지 않았다(손으로만 도는 CI 의 비용). 전체 43개가 6개씩 병렬로 약 6분(2026-12-20, 0.3.24).

