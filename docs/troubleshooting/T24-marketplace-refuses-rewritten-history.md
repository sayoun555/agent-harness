# T24. 기록을 다시 쓴 뒤 마켓 갱신이 "다른 사람 주소일 수 있다" 며 거부됐다

## 배경

- 저장소를 공개로 바꾸며 기록을 다시 썼다([D01](../decisions/D01-public-history-rewrite.md)). 커밋 번호가 모두 바뀌었다. 같은 이름의 새 저장소에 올렸다.
- Claude Code 는 플러그인 마켓을 git 복제본으로 둔다(`~/.claude/plugins/marketplaces/agent-harness`). `claude plugin marketplace update` 가 이 복제본을 원격에 맞춘다.
- 설치한 플러그인은 버전 폴더(`~/.claude/plugins/cache/agent-harness/agent-harness/<버전>`)에서 돈다. 현장 프로젝트의 shim 도 이 폴더를 실행한다.

## 현상

```
$ claude plugin marketplace update agent-harness
Updating marketplace: agent-harness...✘ Failed to update marketplace(s): Not updated: this GitHub address may belong to somebody else now. Ask whoever runs this marketplace for its current address, and have it changed under extraKnownMarketplaces in the settings that list it. What's installed still works.
```
Claude Code 2.1.356. 마켓 복제본은 옛 기록의 main(옛 번호)에 서 있었다.

## 조사 과정

- 가설: 주소는 그대로이고 기록만 바뀌었다. 로컬 복제본의 커밋이 새 원격 기록에 없어서, Claude Code 가 저장소 주인이 바뀐 것으로 본다.
  - 같은 주소의 저장소를 남이 차지해 다른 코드를 내려보내는 공격을 막는 장치로 보인다. 판정 규칙의 원문은 확인하지 못했다.
- 확인: 복제본에서 `git fetch origin` 뒤 트리 해시를 비교했다. 지금 HEAD 와 새 `origin/main` 모두 `3a937c3c07ee` 이다. 파일 내용은 같고 커밋만 다르다.

## 원인

마켓 복제본의 커밋이 새 기록의 조상이 아니다. 기록을 다시 쓰면 모든 커밋 번호가 바뀐다. 그래서 갱신이 주소를 의심하고 멈춘다. 설치된 버전 폴더는 그대로라 도는 것은 깨지지 않는다.

## 해결

복제본을 새 기록으로 옮기고 갱신을 다시 돌렸다.
```
$ M=~/.claude/plugins/marketplaces/agent-harness
$ git -C $M fetch origin
$ git -C $M reset --hard origin/main      # 트리가 같아 파일은 하나도 안 바뀐다
$ claude plugin marketplace update agent-harness
✔ Successfully updated marketplace: agent-harness
```
- 이 방법인 까닭: 트리 해시가 같다. 그래서 `reset --hard` 가 바꾸는 것은 커밋 기록뿐이다. 복제본에 사람이 고친 파일도 없었다(`git status --short` 0줄).
- 설치 목록(`claude plugin list`)과 버전 폴더(0.1.0 · 0.3.0 · 0.3.8 · 0.3.22 · 0.3.23)는 그대로였다.

**다른 기계.** 이 마켓을 전에 추가한 기계는 모두 같은 거부를 만난다. 같은 세 줄로 고친다. 복제본에 고친 파일이 있으면 먼저 `git status` 로 본다.

## 버린 방법

| 방법 | 버린 이유 |
|---|---|
| 마켓을 지우고 다시 추가 | 마켓을 지우면 거기서 설치한 플러그인이 함께 빠질 수 있다. 현장 루프가 버전 폴더를 쓰는 중이라 위험하다 |
| 안내대로 `extraKnownMarketplaces` 주소를 바꿈 | 주소는 바뀌지 않았다. 바꿀 값이 없다 |
| 그대로 둠 | 설치된 것은 돌지만 새 버전을 받지 못한다 |

## 확인

- `claude plugin marketplace update agent-harness` → `✔ Successfully updated marketplace: agent-harness`.
- 복제본 HEAD 가 새 main(noreply 작성자)이다. 바뀐 파일 0개.

## 배운 점

- 배포 저장소의 기록을 다시 쓰면 받는 쪽(마켓 복제본 · 다른 기계의 클론)이 모두 끊긴다. 공개 전환 절차에 "받는 쪽 맞추기" 를 넣는다.
- 트리 해시가 같은지부터 보면 `reset --hard` 가 안전한지 바로 안다.
