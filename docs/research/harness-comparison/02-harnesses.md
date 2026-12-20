# 02. 다른 하네스들과 모델을 고정한 공개 비교

조사한 날: 2026-12-21. 조사 에이전트 하나가 1차 출처(저장소 README · 공식 글 · 논문)를 읽었다. 별(★)은 그날 GitHub API 값.

## 결론

- 모델을 고정하고 하네스만 바꾸면 점수가 크게 달라질 수 있다: Terminal-Bench 2.0 리더보드에서 같은 모델끼리 6~21.6pp, SWE-bench Verified 관찰 연구에서 최대 29.8pp.
- 어느 하네스도 모든 벤치마크에서 이기지 않는다 — Claude Code 는 Opus 4.6 · TB2 에서 하네스 10개 중 꼴찌, Opus 4.5 · CORE-Bench Hard 에서는 35pp 앞섰다.
- 자동 하네스 최적화의 이득은 엄격하게 재면(같은 예산 · held-out) 사라졌다(+0.0pp, 2607.12227).
- **장시간 다기능 앱 개발 루프를 모델 고정으로 통제 비교한 공개 연구는 없다.** 독립 검토자 · 이전 기능 회귀 검사의 효과를 떼어 잰 연구도 없다 — 이 실험이 채우는 빈자리다.
- 시험 보호는 근거가 있다(ImpossibleBench): Claude 계열 부정의 79% 이상이 시험 수정, 시험을 숨기면 거의 0.

## 하네스 표

a 독립 검토 · b 결정적 게이트가 "끝" 을 정함 · c 이전 기능 회귀 · d 시험 · 목록 보호 · e 비용 통제.

| 하네스 | a | b | c | d | e | 공개 증거 | ★ |
|---|---|---|---|---|---|---|---|
| Anthropic autonomous-coding | 없음 | 아니오 | 부분(1~2개) | 프롬프트만 | max-iterations | 수치 없음 | 22,788 |
| Anthropic harness design(2026-03) | 예 | 아니오 | 없음 | — | 없음 | n=1/조건 | 코드 없음 |
| Ralph(Huntley) | 없음 | 부분 | 시험 의존 | 없음 | 없음 | 일화 | 1,783 |
| LangChain deepagents | 없음 | 아니오 | 없음 | 없음 | 시간 예산 | TB2 52.8→66.5 | 32,119 |
| GitHub spec-kit | 부분 | 아니오 | 부분 | 프롬프트 | 없음 | 없음 | 156,364 |
| BMAD + bmad-loop | 예 | 예 | 부분 | 부분 | 예 | 없음 | 57,071 / 213 |
| claude-task-master | 없음 | 아니오 | 없음 | 없음 | 반복 상한 | 없음 | 28,640 |
| obra/superpowers | 예 | 아니오 | 부분 | 없음 | 없음 | 수치 없음 | 341,193 |
| GSD | 부분 | 부분 | 부분 | — | — | 없음 | 64,030 |
| Gas Town | 부분 | 예 | 예 | 부분 | — | 없음 | 19,159 |
| **이 하네스** | 예 | 예 | 예(전부 다시) | 훅 · 시험 약화 게이트 | 사용량 멈춤 · 몫 | 이 실험 | 비공개 |

우리와 가장 가까운 설계는 BMAD + bmad-loop(LLM 없는 제어 루프 · verify 명령 · 새 세션 리뷰 · 예산)다.

## 모델 고정 비교(공개)

| 출처 | 결과 | 주의 |
|---|---|---|
| Terminal-Bench 2.0 원 논문(2601.11868) | Opus 4.5: Terminus 2 57.8 / Claude Code 52.1. "model selection is usually more important than agent scaffold" | 단일 과제 터미널 일 |
| LangChain deepagents | TB2 52.8 → 66.5 | 같은 벤치로 반복 튜닝, 장치별 기여 없음 |
| Rethinking Harness Evolution(2607.12227) | 같은 예산이면 하네스 진화 67.4 < 병렬 샘플링 72.3, held-out +0.0 | — |
| Stop Comparing … Without Disclosing the Harness(2605.23950) | 하네스 8.5~13.0pp vs 모델 2.5~5.0pp | 저자 설계 하네스 |
| Coding Agents Have Converged(2609.17394) | 같은 모델 하네스 간 중앙값 15.6pp, 같은 제출 재제출끼리도 5.4pp | 관찰 연구 |
| METR(2026-02, HCAST) | Opus 4.5: ReAct vs Claude Code 유의차 없음 | wrapper 거침 |
| SWE-agent(2405.15793) | 18.0 vs shell-only 11.0 | 오래된 모델 |
| ImpossibleBench(2510.20270) | 시험 숨기면 부정 거의 0 | — |

## 공통 한계(이 실험의 근거)

모든 공개 비교는 독립된 단일 과제(수분~수시간)였다. 여러 기능을 쌓는 앱 개발 · 이전 기능 회귀를 누적해 재는 비교는 없었다. 장기 앱 사례(Anthropic · Cursor · OpenAI · C compiler)는 n=1 사례와 비용 보고다.

## 읽은 URL

anthropic.com/engineering/effective-harnesses-for-long-running-agents · /harness-design-long-running-apps · /building-c-compiler · /infrastructure-noise · github.com/anthropics/claude-quickstarts(autonomous-coding) · github.com/anthropics/claude-plugins-official(ralph-loop) · langchain.com/blog/improving-deep-agents-with-harness-engineering · openai.com/index/harness-engineering · developers.openai.com/blog/run-long-horizon-tasks-with-codex · ghuntley.com/ralph · cursor.com/blog/scaling-agents · cursor.com/blog/self-driving-codebases · kiro.dev/docs/specs(·/correctness) · kiro.dev/blog/property-based-testing · tbench.ai/leaderboard/terminal-bench/2.0 · hal.cs.princeton.edu/corebench_hard · metr.org/notes/2026-02-13-measuring-time-horizon-using-claude-code-and-codex · epoch.ai/benchmarks/swe-bench-verified · aider.chat/2023/12/21/unified-diffs.html · arXiv 2603.28052 · 2604.25850 · 2607.12227 · 2606.09498 · 2605.23950 · 2601.11868 · 2510.11977 · 2405.15793 · 2611.41619 · 2609.17394 · 2510.20270 · GitHub README(gh API): deepagents · spec-kit · BMAD-METHOD · bmad-loop · claude-task-master · SuperClaude · wshobson/agents · superpowers · snarktank/ralph · ralph-orchestrator · frankbria/ralph-claude-code · ghuntley/how-to-ralph-wiggum · gsd · OpenSpec · oh-my-claudecode · gastown.
