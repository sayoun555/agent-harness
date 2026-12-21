# T22. 루프 격리를 켜도 홈 아래 프로젝트에는 전역 CLAUDE.md 가 실렸다 · --settings 는 마지막 것만 쓰였다

목차: [README](README.md)

**배경.** 하네스 비교 실험(docs/research/harness-comparison)의 파일럿을 돌리던 중이었다. 네 조건에 사용자 범위 설정을 싣지 않으려고 모두 `--setting-sources project,local` 을 줬다. 하네스의 루프 격리(`loop.headless.isolate`)도 같은 플래그를 쓰고, 0.3.24 문서는 "격리하면 전역 CLAUDE.md 가 빠진다(하위 에이전트 요청 하나 7,674 → 3,848)" 고 적었다.

**현상.** Anthropic 참고 구현 조건의 에이전트가 한국어로 트러블슈팅 문서 · README 표를 쓰고 있었다 — 실험자의 전역 CLAUDE.md 규칙이다. 기록을 찾아보니 plain 조건(`--setting-sources project,local`)에도 실렸다.
```
Contents of /Users/<uid>/.claude/CLAUDE.md (project instructions, checked into the codebase):
```

**조사 과정.**
- 가설 1: `--setting-sources` 가 CLAUDE.md 에는 안 듣는다. 같은 빈 세션을 홈 아래와 홈 밖에서 견줬다(haiku, "ok 라고만 답해").
  ```
  ~/bench-study/ancestor-test        → 첫 요청 23884 · 전역 규칙 실림 2
  /Users/Shared/bench-ancestor-test  → 첫 요청 19875 · 전역 규칙 실림 0
  ```
  홈 밖에서는 빠진다. 앞의 측정(worker-session-cost.md)은 `/tmp` 에서 쟀다 — 그래서 빠져 보였다.
- 가설 2: 상위 폴더 탐색이다. 공식 문서: "Claude Code loads the CLAUDE.md files from your working directory and its parent directories". 홈 아래 폴더의 상위에 홈이 있고, 홈의 `.claude/CLAUDE.md` 가 그 폴더의 "project" 메모리로 읽힌다. 기록의 꼬리표("project instructions")와 맞다.
- 막는 길: 설정 `claudeMdExcludes`(절대 경로 · glob). 홈 아래에서 `--settings '{"claudeMdExcludes":["<홈>/.claude/CLAUDE.md"]}'` 를 주자 전역 규칙 0 · 19,889 토큰.
- 그런데 그 제외 설정과 다른 설정(deny)을 `--settings` 두 번으로 주자 **deny 만 걸리고 제외는 무시됐다**(전역 규칙 2 · 23,917). `--settings` 는 마지막 것만 쓰인다.
  ```
  B 제외 + deny 두 번: 전역 규칙 2 · 첫 요청 23917 · 답: 막힘
  ```

**원인.**
1. CLAUDE.md 는 `--setting-sources` 가 아니라 작업 폴더의 상위 폴더 탐색으로 실린다. 홈 아래 프로젝트(현장 포함)는 늘 전역 CLAUDE.md 를 "project" 로 싣는다. 하네스의 격리는 이것을 빼지 못했고, 문서는 `/tmp` 측정만 보고 빠진다고 적었다.
2. 하네스는 샌드박스를 켜면 `--settings` 를 하나 붙인다. 사용자가 `loop.headless.claudeArgs` 에 `--settings` 를 넣으면 둘 중 마지막(샌드박스)만 쓰여 사용자 설정이 조용히 사라졌다.
그동안 드러나지 않은 까닭: 둘 다 오류를 내지 않는다. 전역 규칙이 실린 루프도 잘 돈다 — 비용과 행동만 다르다.

**해결.** `commands/loop.sh:loop_settings_json` — claude 에 넘기는 설정을 하나로 합쳐 `--settings` 를 한 번만 준다.
- 사용자가 `claudeArgs` 에 준 `--settings`(파일 경로 또는 JSON)를 따로 모은다.
- 샌드박스 설정을 더한다.
- 격리면 `claudeMdExcludes: [<설정 폴더>/CLAUDE.md, <설정 폴더>/rules/**]` 를 더한다. 설정 폴더는 `CLAUDE_CONFIG_DIR` 또는 `~/.claude`.
- 합칠 때 객체는 깊이, 배열은 이어 붙인다 — 사용자의 deny 와 하네스의 제외가 함께 남는다.
- 왜 `rules/**` 도: 같은 자리의 규칙 파일도 메모리로 읽힐 수 있어서다(문서의 예가 rules 경로를 제외한다). 실제로 실리는지는 확인하지 못했다 — 빼도 해가 없다.

실험 쪽은 실행 폴더를 홈 밖(`/Users/Shared/bench-study`)으로 옮기고, 감사에 "전역 지시가 실린 기록 수" 를 더했다(실험의 등록 뒤 변경).

**버린 방법.**

| 방법 | 버린 이유 |
|---|---|
| 하네스가 `--setting-sources` 를 더 좁힌다(project 만) | CLAUDE.md 는 그 플래그와 상관없이 상위 탐색으로 실린다(위 실측) |
| 프로젝트를 홈 밖으로 옮기라고 안내 | 현장 프로젝트를 옮기게 할 수 없다 |
| `--settings` 를 따로따로 넘김 | 마지막 것만 쓰인다(위 실측) |

**확인.** `test_loop_merges_settings_into_one_and_excludes_global_claude_md`(설정은 한 번 · 사용자 deny 와 샌드박스와 제외가 함께 · 격리를 끄면 제외 없음), 가드 변이 M44 · M45 잡힘. 실측은 위 조사 과정의 출력.

**배운 점.**
- 측정한 폴더의 위치(홈 안 · 밖)가 결과를 바꿀 수 있다. 설정이 "빠진다" 를 주장할 때는 실제 사용 위치에서 다시 잰다.
- 같은 플래그를 여러 번 줄 수 있는지는 문서에 없으면 시험한다 — 조용히 덮인다.
