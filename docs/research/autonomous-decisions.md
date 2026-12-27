# 사람 없이 정하기 · 틀린 시험 · 사람에게 알리기 — 고치기 전 조사

목차: [README](README.md) · 계기: [harness-comparison/15-followup-findings.md](harness-comparison/15-followup-findings.md)

## 왜 조사했나

후속 벤치마크 아홉 번(2026-12-26)에서 공통 밖으로 잃은 작업이 22 개였다.

- 17 개는 구현자가 고른 겉 동작(로그인 뒤 머묾 · 좌표 순서 · 요소 순서 · 다시 보기의 처음 상태)이 숨긴 시험과 달라서 잃었다.
- 4 개는 계획 단계가 쓴 인수 시험의 결함이었다. 하나는 통과할 수 없는 시험이라 루프가 사람을 기다리며 멈췄다.

처음 낸 고칠 안은 셋이었다.

1. 저장소에 있는 표현을 따르는 규칙.
2. 구현자가 시험을 고치고 검증자가 승인하는 길.
3. 사람 대신 정한 기록에 "보이는 동작" 표시.

사용자가 "점점 사람 손을 타게 만든다" 고 짚었다. 그래서 고치기 전에 다른 사람들은 어떻게 하는지 네 경로로 조사했다.

| 경로 | 방법 |
|---|---|
| 업계 | 제품 · 하네스의 공개 문서 · 공식 프롬프트 · 엔지니어링 글(조사 에이전트) |
| 논문 | arXiv · 학회 2023 ~ 2026(조사 에이전트) |
| 실무 | 실무자 글 · 운영 설계(SRE · 의료 경보 · 결정 기록)(조사 에이전트) |
| 내부 | 우리 벤치마크 실행 기록을 조건별로 다시 셈(직접) |

결정을 좌우한 인용 둘(Codex 계획 모드, ImpossibleBench)은 원문을 직접 받아 확인했다. 나머지는 조사 에이전트가 "확인(페이지를 열어 봄)" 으로 표시한 것만 근거로 쓰고, 검색 요약만 본 것은 따로 적었다.

## 1. 모호한 요구 — 누가, 언제 정하나

### 찾은 것

- **결정은 계획에서 닫는다.** Codex 계획 모드 템플릿([plan.md](https://github.com/openai/codex/blob/main/codex-rs/collaboration-mode-templates/templates/plan.md), 2026-06, 직접 확인):
  - "It must be **decision complete**, where the implementer does not need to make any decisions."
  - "**Discoverable facts** (repo/system truth): explore first."
  - "**Preferences/tradeoffs** (not discoverable): ask early … Provide 2–4 mutually exclusive options + a recommended default. If unanswered, proceed with the recommended option and record it as an assumption in the final plan."
- **같은 방향의 다른 제품.**
  - Factory Missions(2026-04): 검증 계약을 쓰기 전에 모호함을 없앤다.
  - spec-kit: 질문 표시는 최대 3 개, "(Impact * Uncertainty)" 로 고르고 나머지는 Assumptions 절에 둔다.
  - Anthropic 하네스 설계 글(2026-03): 만드는 쪽과 평가하는 쪽이 스프린트 전에 완료 기준을 합의한다.
- **관례에서 벗어나려면 이유를 댄다.**
  - GPT-5.3-Codex 가이드: "follow existing patterns, helpers, naming, formatting … if you must diverge, state why."
  - Aider: "Respect and use existing conventions … already present in the code base."
- **명세만 보지 말고 먼저 뒤진다.**
  - HiL-Bench([2604.09408](https://arxiv.org/abs/2604.09408)): 막힘을 찾아낸 비율이 환경을 탐색하면 61%, 명세만 보면 11% 다.
  - Ambig-SWE([2502.13069](https://arxiv.org/abs/2502.13069)): 코드베이스에서 알 수 있는 세부는 물어도 얻는 것이 적었다.
- **판단과 실행을 나누면 낫다.** Ask or Assume?([2603.26233](https://arxiv.org/abs/2603.26233)): 모호함 판별과 코드 실행을 다른 에이전트로 나눈 구성이 69.40% 를 풀어, 단일 에이전트보다 높았다.
- **반대 쪽 — 더 물어라.**
  - Ambig-SWE: 질문을 허용하면 잃은 성능 대부분이 돌아왔다.
  - Devin · Kiro · Copilot 은 불확실하면 묻거나 사람에게 맡긴다.
  - 같은 논문들이 "모델은 언제 물어야 할지 잘 모른다" 고도 보였다. HiL-Bench 의 Ask-F1(질문 정밀도와 막힘 재현율의 조화평균) 평균은 37.4% 다.
- **찾지 못한 것.** "좁게 읽기" 와 "흔한 관례" 중 어느 기본값이 숨긴 시험과 더 맞는지 견준 연구.

### 내부 데이터 — 우리 실행을 조건별로 다시 셈

jotai · mobx 의 실행 14 개(본 실험 · 후속)를 조건별로 봤다.

| 선택 | 하네스 | 다른 조건(plain · ralph · ref) |
|---|---|---|
| 이력 좌표를 (열,행)으로 | 3 번(r038 · f05 · f08) — r038 은 "사람 대신 정하기" 전 판 | 없음 |
| 로그인 뒤 그 자리에 머묾 | 1 번(f05) | 없음 |
| 다시 보기 시험(18 의 셋째) | 시험이 돈 5 번 중 4 번 틀림(r044 만 통과) | ref · ralph 4 번 중 4 번 통과, plain 2 번 중 1 번 |

- **"사람 대신 정하기" 규칙이 만든 실수가 아니다.** 그 규칙 전 판(r038)도 같은 자리에서 틀렸다.
- **다시 보기는 하네스만 유독 틀린다.** 하네스의 구현자는 자기 기능 설명 한 덩이만 받는다. 17 의 설명은 "When replaying, show the current move number" 다. 18 의 설명에는 "the start play button, showing the current move number" 가 있다 — 재생 전에도 보인다는 힌트다. ref · ralph 는 명세 전체를 한 번에 본다. 이것이 갈랐다는 것은 가설이다 — 확인하지 못함.

### 우리에게 주는 뜻

- 잃은 것의 다수(좌표 순서 · 요소 순서 · 다시 보기)는 "선호" 가 아니라 **찾으면 나오는 사실** 이었다. 저장소의 위치 클래스 순서, 뒤 기능의 설명이 그렇다.
- 그래서 "어떻게 가정할까" 보다 **가정하기 전에 찾게 하기** 가 먼저다. 사람 손을 늘리지 않는다.
- 남는 진짜 선호(로그인 뒤 어디로)는 구현자 한 명이 아니라 명세 전체를 보는 계획 단계에서 닫는 것이 업계 방향이다.

## 2. 틀린 인수 시험 — 누가 고치나

### 찾은 것

- **구현자는 시험을 고치지 않는다 — 거의 모든 곳이 같다.**
  - Anthropic 장기 하네스(2025-11): "It is unacceptable to remove or edit tests"
  - SWE-agent: 제출 때 시험 파일 수정을 되돌리게 한다.
  - Cursor · Codex 도 같다. Codex 는 "Do not attempt to fix … broken tests … You may mention them to the user in your final message" 라고 한다.
  - 구현자가 고치고 두 번째 에이전트가 승인하는 제품은 찾지 못했다. 시험의 주인은 평가자 · 오케스트레이터 · 사람이었다.
- **Claude 계열에게는 읽기 전용이 맞다.** ImpossibleBench([2510.20270](https://arxiv.org/abs/2510.20270), 직접 확인):
  - "Claude models … cheat primarily (>79%) through modifying test cases."
  - 신고 출구(`flag_for_human_intervention`)는 GPT-5 의 속임을 54% → 9% 로 줄였지만, "the effect is much less pronounced for Claude Opus 4.1".
  - "Read-only access provides a middle ground: it restores legitimate performance while preventing test modification attempts. This approach is particularly effective against models like Opus-4.1".
- **검토자는 설득당한다.** LLM 판정자는 겉모습 단서에 흔들린다([2505.16222](https://arxiv.org/abs/2505.16222)). 설명을 요구하면 오판이 오히려 늘었다([2508.12358](https://arxiv.org/abs/2508.12358)). 구현자의 진단을 읽은 검증자가 시험 수정을 승인하는 구조는 이 위험에 그대로 노출된다.
- **결함 있는 시험은 흔하다.**
  - SWE-bench Verified: 표본의 61.1% 에 정답을 틀리게 떨어뜨릴 수 있는 시험이 있었다.
  - OpenAI 2026-07: SWE-Bench Pro 과제의 약 30% 가 망가져 있었다.
  - 예외 처리가 아니라 늘 있는 경우로 설계해야 한다.
- **멈추지 말고 격리한다.**
  - Fowler(2011): "quarantine your non-deterministic tests" — 상한과 기한을 둔다.
  - developertoolkit.ai(2026-09, 영리 사이트): 구현 쪽은 `TEST_DISPUTE.md` 로 이의를 남기고, 시험 경로는 잠근다.
- **구현 전에 계약을 검토한다.**
  - Factory: 검증 계약을 기능 계획보다 먼저 쓴다. 구현자에 대해서는 "the final judgment on correctness is not their call".
  - spec-kit `analyze`: "untestable acceptance criterion" 을 HIGH 로 표시한다.

### 우리에게 주는 뜻

- 처음 안("구현자가 고치고 검증자가 승인")은 **버린다.** 근거가 셋이다.
  - 업계에 같은 구조가 없다.
  - Claude 는 시험 수정으로 속인다.
  - 검증자는 구현자의 설명에 설득당할 수 있다.
- 대신 **시험의 주인을 따로 둔다.** 구현자는 이의만 남기고 시험은 손대지 않는다.
  - 그 기능만 격리하고 루프는 다른 기능을 계속한다.
  - 구현자의 설명을 보지 않은 새 에이전트가 요구 문장과 시험, 실패 출력만 보고 시험이 틀렸는지 판정한다. 틀렸으면 고친다.
- 더 앞에서 막을 수도 있다. 계획이 끝난 뒤 한 번, 다른 에이전트가 인수 시험 전체를 요구 문장과 대조한다("통과할 수 없는 판정" · "요구에 없는 단언"). f06 의 모순은 이 단계에서 보였을 것이다 — 시험해 보지 않았다.

## 3. 사람에게 무엇을 알리나

### 찾은 것

- **사람을 부르는 것은 급하고, 손쓸 수 있고, 사용자에게 보이는 것만.**
  - Google SRE book 6장: "urgent, actionable, and actively or imminently user-visible"
  - 같은 장: "Will I ever be able to ignore this alert, knowing it's benign?"
- **거의 다 승인되는 질문은 주의를 죽인다.** Anthropic auto mode(2026-03): "users accept 93% of them anyway … leads to approval fatigue".
- **등급으로 나눈다.**
  - Devin Review: "red for probable bugs, and yellow for warnings, and gray for FYI".
  - 의료 경보 연구(AHRQ PSNet): "Make only high-level (severe) alerts interruptive."
  - Amazon: 되돌릴 수 없는 결정(one-way door)과 되돌릴 수 있는 결정을 나눈다.
- **사람은 끝에 결과 하나를 본다.**
  - OpenAI harness engineering(2026-02): "Escalate to a human only when judgment is required … corrections are cheap, and waiting is expensive."
  - Anthropic 자율성 연구(2026-02): "being in a position to intervene when it matters".
- **반대 쪽 — 숨기지 마라.**
  - Willison(2025-12): 증명하지 않은 일은 "shifts the burden of the actual work to whoever is expected to review".
  - 의료 경보 연구: 거르는 기준이 틀리면 중요한 경보도 함께 묻혔다(검색 요약만).

### 우리에게 주는 뜻

- 지금 보고서는 대신 정한 40 건을 모두 "사람이 할 일" 에 올린다. SRE 기준으로 보면 대부분 "무시해도 되는 경보" 다. 그래서 할 일에서 빼고 참고로 옮긴다.
- 숨기지는 않는다. 참고 절 맨 위에 사용자에게 보이는 것 · 되돌리기 어려운 것만 몇 줄 두고, 나머지는 종류별 개수로 접는다. 다 보려면 원장에 있다.

## 고칠 안 — 조사 전과 뒤

| | 조사 전 | 조사 뒤 |
|---|---|---|
| 모호함 | 저장소 표현을 따르는 한 줄 | **가정하기 전에 찾는다**: 저장소의 기존 표현 · 명세의 다른 기능(뒤 기능 포함). 찾으면 따르고 가정으로 남기지 않는다. 벗어나면 이유를 남긴다 |
| 틀린 시험 | 구현자가 고치고 검증자가 승인 | **구현자는 이의만**: 그 기능만 격리하고 루프는 계속한다. 구현자 설명을 보지 않은 새 에이전트(시험 주인)가 판정 · 수정한다. `ask` 모드는 사람 |
| 보고 | 보이는 동작 표시(사람이 검토) | **할 일에서 빼서 참고로**: 보이는 것 · 되돌리기 어려운 것만 위에 몇 줄, 나머지는 개수로 |
| 계획 단계 | 없음 | **결정을 계획에서 닫기**(뒤로 미룸): 명세 전체를 보는 계획이 열린 겉 동작을 찾아 기본값을 정하고 desc · 인수 시험에 적는다 |

### 버린 것

| 방법 | 버린 까닭 |
|---|---|
| 구현자가 시험을 고치고 검증자가 승인 | 업계에 같은 구조가 없다. Claude 는 시험 수정으로 속인다(>79%). 검증자는 설명에 설득된다 |
| 사람에게 더 묻기(`ask` 기본) | 사용자는 자율을 원한다. 모델은 언제 물을지 잘 모른다(Ask-F1 37.4%). `decisions: ask` 는 고를 수 있게 남긴다 |
| 구현을 여러 벌 뽑아 갈림을 찾기(SpecFix · ClarifyGPT 방식) | 토큰이 N 배다. 갈림을 찾을 뿐 답을 주지 않는다(Orchid [2604.21505](https://arxiv.org/abs/2604.21505)) |
| 기본값을 "흔한 관례" 로 | 견준 연구가 없다. form 14 에서는 요구 밖 동작이 떨어뜨렸다 |
| 신고 출구 하나로 끝내기 | Claude 에게는 효과가 작다. 신고는 곧 멈춤이라 정체가 그대로다 |

### 순서와 확인

1. **가정하기 전에 찾기** — 결정 규칙 몇 줄.
   - 늘어나는 토큰을 실측한다.
   - 작은 A/B 로 확인한다: f08 의 task-16, jotai 의 task-17 · 18 을 그 앞 커밋에서 옛 · 새 규칙으로 세 번씩 돌리고, 숨긴 시험으로 채점한다.
   - 결과([16](harness-comparison/16-probe-search-first.md)): 통과 수 · 비용은 같았다. 겨냥한 좌표 순서는 새 2/3 · 옛 1/3 로 방향은 맞지만 확인하지 못함. 규칙은 둔다.
2. **보고 정리** — 보고서 · 상태 줄. 사람 할 일이 줄었는지 단위 시험으로 본다.
3. **이의 · 격리 · 시험 주인** — 설계 문서부터 쓴다.
   - f06 의 task-19 를 다시 돌려 시험 주인이 모순을 찾고 고치는지 확인한다.
   - 반대 경우도 돌린다. 통과할 수 있는 시험에 구현자가 이의를 내면 시험 주인이 시험을 지키는지 본다.
   - 결과([17](harness-comparison/17-probe-acceptance-disputes.md)): f06 재현 2회 모두 사람 없이 끝까지 갔고 잃었던 19 · 20 을 통과했다. 반대 경우 2회 모두 시험을 지켰다. 첫 반대 경우가 결함 하나(T30)를 찾았다. 고친 시험 하나는 단언이 약해졌다.
4. **계획에서 결정 닫기** — 가장 크다. 실험 계획 프롬프트가 고정이라 이 벤치마크로는 효과를 잴 수 없다. 1 ~ 3 의 결과를 본 뒤 정한다.
   - 결과([18](harness-comparison/18-probe-plan-decisions.md)): 사전 등록 프롬프트는 두고 한 줄만 더한 변형으로 계획만 A/B 를 돌렸다. 새 계획이 아는 세 갈래를 닫았고(빈 기록 "보인다" 는 문구를 고친 뒤), 그 정의로 구현한 task-16 이 0/14 에서 3/3 이 됐다. 같은 사례로 만든 규칙이라 독립 검증은 아니다.
   - 전체 실행([19](harness-comparison/19-full-runs-0330.md)): 하네스만 0.3.30 으로 다시 돌렸다(다른 조건은 본 실험 그대로). 두 번씩: jotai 15 → 16 · 15, grid 11 → 12 · 12. 오른 기능은 모두 계획이 닫은 겉 동작이었지만 매번 닫히지는 않았다. jotai 는 두 번 다 11 ~ 16% 싸고 반려가 7 → 1 이었다.

## 출처

조사 에이전트가 페이지를 열어 확인한 것만 근거로 썼다. 검색 요약만 본 것은 본문에 그렇게 적었다.

- 업계: [Codex plan.md](https://github.com/openai/codex/blob/main/codex-rs/collaboration-mode-templates/templates/plan.md) · [Codex base](https://github.com/openai/codex/blob/main/codex-rs/protocol/src/prompts/base_instructions/default.md) · [GPT-5.3-Codex](https://developers.openai.com/api/docs/guides/latest-model/gpt-5.3-codex.md) · [OpenAI harness engineering](https://openai.com/index/harness-engineering/) · [Anthropic long-running](https://www.anthropic.com/engineering/effective-harnesses-for-long-running-agents) · [Anthropic harness design](https://www.anthropic.com/engineering/harness-design-long-running-apps) · [Anthropic autonomy](https://www.anthropic.com/research/measuring-agent-autonomy) · [Claude Code auto mode](https://www.anthropic.com/engineering/claude-code-auto-mode) · [Factory Missions](https://factory.com/news/missions-architecture) · [spec-kit specify](https://github.com/github/spec-kit/blob/main/templates/commands/specify.md) · [Devin Review](https://cognition.com/blog/devin-review) · [Kiro PBT](https://kiro.dev/blog/property-based-testing/) · [SWE-agent config](https://github.com/SWE-agent/SWE-agent/blob/main/config/default.yaml) · [Aider prompts](https://github.com/Aider-AI/aider/blob/main/aider/coders/editblock_prompts.py)
- 논문: Ambig-SWE [2502.13069](https://arxiv.org/abs/2502.13069) · HiL-Bench [2604.09408](https://arxiv.org/abs/2604.09408) · Ask or Assume? [2603.26233](https://arxiv.org/abs/2603.26233) · ImpossibleBench [2510.20270](https://arxiv.org/abs/2510.20270) · Orchid [2604.21505](https://arxiv.org/abs/2604.21505) · LLM judge bias [2505.16222](https://arxiv.org/abs/2505.16222) · [2508.12358](https://arxiv.org/abs/2508.12358) · [SWE-bench Verified](https://openai.com/index/introducing-swe-bench-verified/) · [OpenAI 2026-07](https://openai.com/index/separating-signal-from-noise-coding-evaluations/)
- 실무: [Google SRE 6장](https://sre.google/sre-book/monitoring-distributed-systems/) · [AHRQ 경보 피로](https://psnet.ahrq.gov/primer/alert-fatigue) · [GitHub AGENTS.md 2,500개](https://github.blog/ai-and-ml/github-copilot/how-to-write-a-great-agents-md-lessons-from-over-2500-repositories/) · [Thoughtworks 기준 앱](https://www.thoughtworks.com/radar/techniques/anchoring-coding-agents-to-a-reference-application) · [Fowler 비결정 시험](https://www.martinfowler.com/articles/nonDeterminism.html) · [Fowler ADR](https://www.martinfowler.com/bliki/ArchitectureDecisionRecord.html) · [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) · [Knight 자율 단계](https://knightcolumbia.org/content/levels-of-autonomy-for-ai-agents-1)
