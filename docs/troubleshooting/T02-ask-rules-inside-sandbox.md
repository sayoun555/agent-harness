# T2. 사용자 설정의 확인 규칙(`Bash(rm *)`)은 샌드박스 안에서도 그대로 걸린다

묶음: 샌드박스 루프 (loop.headless.sandbox, 2026-12) · 목차: [README](README.md) · 공통 배경 · 실험 환경 · 끝까지 돌린 결과: [sandbox-loop.md](sandbox-loop.md)

**배경.**
`autoAllowBashIfSandboxed: true` 는 "샌드박스 안의 셸 명령은 묻지 않고 허용" 이다. 샌드박스를 켜면 지우기(`rm`)도 묻지 않고 될 것으로 기대했다.
그러면 루프가 쓰는 `harness rm`(지우지 않고 `.harness/runs/removed/` 로 옮기는 명령)이 필요 없어진다. 이 실험은 그 기대를 확인하려던 것이다.

**현상.** 허용 목록에 `api.anthropic.com` 만 둔 같은 설정으로 `rm ./to-delete.txt` 를 시켰다. 모델이 돌려준 결과는 이렇다.

```
Claude requested permissions to use Bash, but you haven't granted it yet.
```

파일은 남았다(`ls ./to-delete.txt` → 있음). 이 기계의 사용자 설정 `~/.claude/settings.json` 의 ask 규칙에는 `Bash(rm *), Bash(rmdir *)` 가 있었다.

**조사 과정.**
1. 가설: 샌드박스가 `rm` 을 막았다.
   아니다. 막혔다면 `operation not permitted` 와 sandbox 위반 기록이 나왔을 것이다. 이번 메시지는 권한 단계의 거부다.
2. 가설: `autoAllowBashIfSandboxed` 가 사용자의 ask 규칙보다 앞선다.
   아니다. 권한은 deny → ask → allow 순으로 판정한다. 명시적인 ask 규칙이 "샌드박스면 허용" 보다 먼저다.
   사용자 설정의 ask 는 프로젝트 · 실행 설정의 허용으로 풀리지 않는다는 것도 [현장 보고 L2](../field-reports/L-after-decision-wait.md) 에서 확인한 적이 있다.

**원인.** 권한 규칙(도구 사용 승인)과 샌드박스(운영체제 격리)는 다른 층이다. 샌드박스를 켜도 사용자가 둔 확인 규칙은 그대로 걸린다. headless 에는 물을 사람이 없으니 거부된다.

**해결.** 하네스는 아무것도 풀지 않는다. 루프의 구현자는 지금처럼 `harness rm` 을 쓴다.

**버린 방법.**

| 방법 | 버린 이유 |
|---|---|
| `--settings` 로 `Bash(rm *)` 허용을 넘기기 | ask 가 allow 보다 먼저라 효과가 없다. 효과가 있더라도 사용자가 둔 안전 규칙을 하네스가 덮어쓰는 것이다. 하네스는 권한을 스스로 넓히지 않는다 |
| 샌드박스를 켜면 사용자의 ask 규칙을 지우라고 안내하기 | 그 규칙은 대화 세션에도 걸리는 사용자 전체 설정이다. 루프 하나를 위해 바꿀 것이 아니다. 풀지는 사용자가 정한다 |

**정리.** 샌드박스가 있어도, 확인 규칙을 사용자가 직접 풀지 않는 한 `harness rm` 은 필요하다. 샌드박스 안에서는 지워도 작업 폴더 안이고 git 으로 되살릴 수 있다. 그래서 그 규칙을 풀지는 사용자에게 맡긴다.

**배운 점.** "격리했으니 허용해도 된다" 와 "허용한다" 는 다른 설정이다. 하나를 켰다고 다른 하나가 따라 풀리지 않는다.
