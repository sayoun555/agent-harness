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
```
