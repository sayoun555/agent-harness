# 트러블슈팅 — 하네스를 만들다 부딪힌 문제

현장(다른 저장소에서 하네스를 쓰다)에서 나온 문제는 [현장 보고](../field-reports/README.md)에 있다. 여기는 하네스를 만들고 시험하다 생긴 문제다.

문제 하나에 파일 하나다(`T<번호>-<영문 요약>.md`). 번호는 한 번 주면 바꾸지 않는다 — 커밋 · 코드 주석 · 다른 문서가 그 번호로 가리킨다. 항목마다 이 순서로 적는다.

| 칸 | 적는 것 |
|---|---|
| 배경 | 무엇을 만들던 중이었고, 문제가 난 부품이 원래 무슨 일을 하는가 |
| 현상 | 실제로 본 것 — 명령과 출력 원문 |
| 조사 과정 | 세운 가설, 가설마다 돌린 실험과 결과. 틀린 가설도 남긴다 |
| 원인 | 재현 · 실험 · 문서로 확인한 것만. 어느 코드의 어느 동작인지, 왜 그동안 드러나지 않았는지 |
| 해결 | 고친 코드(고치기 전 · 후)와 그렇게 고친 이유 |
| 버린 방법 | 다른 해결책과 버린 이유 |
| 확인 | 고친 것이 맞다는 근거 — 시험 이름, 다시 돌린 결과 |
| 배운 점 | 다음에 같은 종류의 문제를 먼저 의심할 곳 |

출력 원문의 사용자 이름 · 기계마다 다른 경로는 `<uid>` · `…` 로 바꿔 적었다.

| ID | 문제 | 영향 | 고친 곳 |
|---|---|---|---|
| [T1](T01-sandbox-usage-unreadable.md) | 샌드박스 안에서 요금제 사용량을 읽지 못한다 | 계정 한도 보호가 조용히 꺼진다 | `lib/sandbox.sh` |
| [T2](T02-ask-rules-inside-sandbox.md) | 사용자의 `rm` 확인 규칙은 샌드박스에서도 걸린다 | (고치지 않음 — 설계대로) | — |
| [T3](T03-macos-mktemp-ignores-tmpdir.md) | 게이트가 사유 없이 실패한다 (macOS `mktemp`) | 샌드박스 루프가 한 기능도 통과하지 못한다 | `lib/common.sh` 외 13곳 |
| [T4](T04-ledger-overwritten-by-head.md) | 원장의 실패 기록이 옛 원장으로 덮였다 | 막힌 기능이 처음 상태로 돌아간다 | `lib/park.sh` · `lib/record.sh` · `lib/changes.sh` |
| [T5](T05-design-in-one-file.md) | 설계가 한 파일에 몰리고 기능의 상세 설계가 표 칸에 밀렸다 | 구현자가 매번 60~190KB 를 읽는다, 상세 설계가 얕다 | `design/templates/` · `lib/design.sh` · `commands/design.sh` |
| [T6](T06-template-text-passes-empty-check.md) | 양식이 미리 채운 글이 빈 절 검사를 통과시킨다 | 채우지 않은 기능 파일이 검사를 통과한다 | `design/templates/feature.md` |
| [T7](T07-review-side-effect-undo-too-wide.md) | 검증 부작용 되돌리기가 다른 기능이 기록한 파일까지 치웠다 | 통과한 기능의 코드가 트리에서 빠진다 | `commands/feature/gate.sh` · `lib/prompts.sh` |
| [T8](T08-sandbox-build-toolchains.md) | 샌드박스 안에서 Java · Gradle · Docker · 로컬 서버가 돌지 않았다 | Spring · Android · 웹 e2e 프로젝트의 샌드박스 루프가 게이트를 하나도 통과하지 못한다 | `lib/sandbox.sh` · 프리셋 |
| [T9](T09-gate-failure-detail-lost.md) | 게이트 실패 기록에 실패한 테스트 이름이 없었다 | 승인 · 재구현 · 사후 조사 모두 무엇이 깨졌는지 모른다 | `lib/cli.sh` · `commands/feature/gate.sh` · Gradle 프리셋 |
| [T10](T10-jq-label-keyword.md) | 선택 기능 요약 줄이 jq 문법 오류로 비었다 | 세션 시작 · 사전 점검 첫 줄이 사라지고 샌드박스 시험까지 실패 | `lib/options.sh` |
| [T11](T11-early-exit-pipe-sigpipe.md) | 큰 결정 표에서 design check 가 출력 없이 exit 141 | 큰 설계를 검사할 수 없고, 같은 모양 9곳은 큰 입력에서 결과가 뒤집힌다 | `lib/design.sh` · `lib/detect.sh` · `commands/init.sh` · `commands/criteria.sh` · `commands/loop.sh` |
| [T12](T12-check-bypassed-by-shell-writes.md) | 셸로 쓴 파일이 흔적 · stub · 비밀값 검사를 거치지 않았다 | 금지 문구 · stub 이 그대로 기록된다 | `commands/feature/gate.sh` |
| [T13](T13-macos-sandbox-chromium-and-file-watch.md) | macOS 샌드박스에서 Chromium 이 뜨지 않고 파일 감시가 EMFILE | 웹 e2e 가 acceptance 인 기능이 샌드박스 루프에서 실패한다 | `lib/sandbox.sh` · nextjs 프리셋 |
| [T14](T14-jq16-reserved-variable.md) | 워크플로우 그림 도구가 jq 1.6 에서 컴파일되지 않았다 | Ubuntu 22.04 기본 jq 에서 그림 · 문서 검사가 모두 멈춘다 | `lib/flow_svg.jq` |
| [T15](T15-silent-gate-failure-detail.md) | 출력 없이 실패한 게이트의 사유가 비었다 | 다음 구현자가 무엇이 틀렸는지 모른다 | `commands/feature/gate.sh` · `lib/cli.sh` |
| [T16](T16-flow-figure-layout.md) | 워크플로우 그림에서 글자가 넘치고 화살표 · 이름표가 가려졌다 | 그림이 읽히지 않는다 | `lib/flow_svg.jq` |
| [T17](T17-park-half-reverts-moved-file.md) | 보관이 옮긴 파일을 반만 되돌려 통과 기능 74개가 회귀로 열렸다 | 트리가 컴파일되지 않고, 끝 점검이 통과 기능을 모두 다시 연다 | `lib/changes.sh` · `lib/record.sh` · `commands/feature/gate.sh` |
| [T18](T18-isolation-figure-without-conditions.md) | 루프 격리의 효과를 측정 조건 없이 옮겨 적었다(도구 없는 세션의 3,997) | 구조 판단에 틀린 숫자를 썼다 | `presets/_options.json` · `docs/guide/loop.md` · `commands/loop.sh` |
| [T19](T19-isolation-drops-user-mcp-silently.md) | 루프 격리가 local 범위 MCP 를 못 보고, 사용자 범위 화면 확인 MCP 를 조용히 뺐다 | 격리하면 화면 확인 검증이 빠진 채 돈다 | `lib/mcp.sh` · `commands/feature/prepare.sh` |
| [T20](T20-loaded-plugin-agents-unused.md) | 격리한 루프가 하네스를 실어 놓고도 전용 에이전트를 쓰지 않았다 | 실행기 한 번 약 28,000 토큰(전용이면 약 8,400) | `lib/agents.sh` · `commands/loop.sh` |
| [T21](T21-agent-scoped-mcp.md) | MCP 를 쓰는 에이전트에게만 붙이려다 부딪힌 것 넷(플러그인 정의 무시 · `${변수}` 안 펼침 · 환경 물려받음 · 같은 이름 겹침) | 사용자 MCP 를 정리하면 Figma 에이전트가 쓸 서버가 사라진다 | `lib/agents.sh` · `commands/loop.sh` · `lib/mcp.sh` |
| [T22](T22-ancestor-claude-md-under-isolation.md) | 루프 격리를 켜도 홈 아래 프로젝트에는 전역 CLAUDE.md 가 실렸다 · `--settings` 는 마지막 것만 쓰였다 | 격리의 절감 · 개인 규칙 분리가 현장에서 안 됐다, 사용자 설정이 샌드박스 설정에 덮였다 | `commands/loop.sh` |
| [T23](T23-already-satisfied-feature-stuck.md) | 시작 코드가 이미 채운 기능을 기록이 "기록할 변경이 없다" 로 거부해 루프가 stuck 으로 멈췄다 | 비교 실험 r013(grid) 0/20 — 뒤 기능 20개가 시작도 못 함 | `lib/record.sh` · `commands/feature/record.sh` · `commands/review.sh` |
| [T24](T24-marketplace-refuses-rewritten-history.md) | 기록을 다시 쓴 뒤 마켓 갱신이 "다른 사람 주소일 수 있다" 며 거부했다 | 새 버전을 받지 못함(설치된 것은 돎) | 마켓 복제본을 새로 받기(얕은 경계가 옛 커밋) |
| [T25](T25-all-done-with-decision-left.md) | 사람 판단을 기다리는 기능을 남기고 루프가 all-done 으로 끝났다 | 결과 한 단어만 보면 다 된 것으로 읽힘(비교 실험 r048) | `workflows/feature-loop.js` 끝 판정에 `needs-human` |
| [T26](T26-options-off-clears-shared-loop-mode.md) | 단독 모드인데 선택 기능이 "꺼짐", `options off light` 가 단독을 지웠다 | 목록에 단독이 없고 끄기가 상태를 안 봄 | `presets/_options.json` 단독 항목 · `commands/options.sh:cmd_off` |
| [T27](T27-token-measure-mcp-drift.md) | 지시 토큰을 재는데 같은 글이 4,000 토큰씩 다르게 나왔다 | 빈 입력 기준이 흔들려 늘어난 토큰이 틀림 | 재는 명령에 MCP 끄기(`--strict-mcp-config` + 빈 `--mcp-config`) |
| [T28](T28-temp-index-loses-racy-check.md) | 같은 초에 같은 크기로 고친 시험 파일을 게이트가 "안 바뀜" 으로 봤다 | 시험 수정이 시험 보호 게이트를 지나감(드묾) | `lib/changes.sh:with_temp_index` 의 인덱스 복사를 `cp -p` 로 |
| [T29](T29-terminal-codes-in-failure-output.md) | 실패 출력의 색 · 커서 코드가 원장 · 프롬프트로 갔다 | 시험 주인 · 구현자가 읽는 실패 글에 `\u001b[…` 가 섞임 | `lib/cli.sh:run_step` 에서 `strip_terminal_codes`(원본 로그는 그대로) |
| [T30](T30-loop-skips-owner-dispute.md) | 시험 주인을 기다리는 이의만 남으면 loop run 이 "할 일이 없다" 로 끝났다 | 이의가 판정되지 않고 영영 남음 | `commands/loop.sh:pending_count` 가 `owner_dispute` 도 센다 |
| [T31](T31-linux-ci-env-dependent-tests.md) | Linux CI 에서만 깨지는 시험 둘 — 기계에 기대는 golden(npx) 과 샌드박스 시험(/usr/bin/sandbox-exec) | 389 통과 · 2 실패(Linux) | golden 의 npx 고정, `HARNESS_SANDBOX_EXEC` 시험 틈 |
| [T32](T32-windows-ci-runner-and-long-args.md) | Windows CI — 러너가 죽었고, jq 인자가 너무 길었고, 골든이 git 을 못 찾았다 | 2시간 45분 뒤 러너 연결 끊김 · 덩이마다 1개 실패 | 덩이 CI · 큰 값은 파일/표준 입력으로 · 골든 PATH 에 git 심 |
| [T33](T33-mcp-chrome-in-nested-seatbelt.md) | 좁힌 Seatbelt 프로필 안에서 Playwright MCP 의 Chrome 이 죽었다 | Target crashed(forbidden-sandbox-reinit) | `--no-sandbox` · `--isolated` · `--output-dir` 임시 |
| [T34](T34-bash-function-name-collision.md) | 새 라이브러리의 함수가 같은 이름의 기존 함수를 덮었다 | 화면 확인 MCP 가 검증자에게서 빠짐 | 새 함수 이름 바꿈 · 겹침 검사 |
| [T35](T35-ubuntu-bwrap-apparmor-nested-userns.md) | 맨 Ubuntu 24.04 에서 bubblewrap 은 도는데 샌드박스는 못 돌았다 — sysctl 만으로 모자람 | 사전 점검이 지나침 · seccomp 층 nested userns 실패 | 안쪽 한 겹 탐침 · sysctl + bwrap-userns-restrict 둘 다 안내 |
| [T36](T36-solo-preflight-dies-without-loop-usage.md) | 단독 모드 사전 점검이 loop-usage 없는 trace 에서 말없이 죽었다(grep 의 1 · pipefail · set -e) | 첫 단독 루프가 시작 못 함 — grid 0.3.35 0/20 | 표본 함수에서 `{ grep … || true; }` |
| [T37](T37-windows-local-path-in-evidence.md) | Windows 에서 버그 재현 근거에 사용자 이름이 든 경로가 남았다 | Windows CI 406 통과 · 4 실패 | `lib/platform.sh:hide_local_paths` 가 경로의 네 모양을 모두 바꿈 |
| [T38](T38-usage-wording-disables-stop.md) | Claude Code 2.1.356 이 /usage 문구를 바꾸자 한도에서 멈추는 보호가 말없이 꺼졌다 | 세션 · 전체 주간 줄이 빠지고 `Fable 0%` 만 읽힘 | `lib/usage.sh` 가 이름 · % 만 읽고, 못 읽은 줄은 요약에 알림 |
| [T39](T39-check-blocks-existing-code.md) | 원래 있던 코드의 `NotImplementedError` 때문에 게이트가 모든 구현을 막았다 | 큰 기존 저장소에서 0/8(그냥 시키면 7/8) | `check` 가 새로 더한 줄만 막음 |

T1 ~ T4 의 공통 배경 · 실험 환경 · 끝까지 돌린 결과: [sandbox-loop.md](sandbox-loop.md)
