# T24. 기록을 다시 쓴 뒤 마켓 갱신이 "다른 사람 주소일 수 있다" 며 거부됐다

## 배경

- 저장소를 공개로 바꾸며 기록을 다시 썼다([D01](../decisions/D01-public-history-rewrite.md)). 커밋 번호가 모두 바뀌었다. 같은 이름의 새 저장소에 올렸다.
- Claude Code 는 플러그인 마켓을 git 복제본으로 둔다(`~/.claude/plugins/marketplaces/agent-harness`). `claude plugin marketplace update` 가 이 복제본을 원격에 맞춘다.
- 설치한 플러그인은 버전 폴더(`~/.claude/plugins/cache/agent-harness/agent-harness/<버전>`)에서 돈다. 현장 프로젝트의 shim 도 이 폴더를 실행한다.

## 현상

처음(2026-12-24, 기록을 다시 쓴 직후)과 두 번째(2026-12-25, 0.3.24 를 main 에 올린 뒤) 모두 같은 문구였다.
```
$ claude plugin marketplace update agent-harness
Updating marketplace: agent-harness...✘ Failed to update marketplace(s): Not updated: this GitHub address may belong to somebody else now. Ask whoever runs this marketplace for its current address, and have it changed under extraKnownMarketplaces in the settings that list it. What's installed still works.
```
Claude Code 2.1.356.

## 조사 과정

1. **1차 가설(12-24) — 틀림.** 복제본의 HEAD(옛 기록의 main)가 새 기록의 조상이 아니라서 거부한다고 봤다.
   - 복제본에서 `git fetch origin` 뒤 트리 해시를 비교했다. 옛 HEAD 와 새 `origin/main` 이 모두 `3a937c3c07ee` 였다.
   - `git reset --hard origin/main` 뒤 갱신이 `✔ Successfully updated` 를 냈다. 이것으로 고쳤다고 적었다.
2. **두 번째 거부(12-25).** 0.3.24(cf495b0)를 올린 뒤 같은 문구로 거부했다. 복제본 HEAD 03bb40e 는 cf495b0 의 조상인데도 그랬다. 1차 가설로는 설명이 안 된다.
3. **가설: 로컬에 조상 관계가 없어서 — 틀림.** 복제본이 얕은 복제(`git rev-parse --is-shallow-repository` → `true`)였다. 손으로 `git fetch origin` 을 해 `merge-base --is-ancestor HEAD origin/main` 이 참이 되게 했다. 갱신은 그래도 거부했다.
4. **실행 파일의 문자열.** 거부 문구 바로 옆에 `marketplace update refused: the repository lacks the installed commit`, `--depth=1`, `--filter=tree:0`, `not our ref` 가 있었다.
5. **실제로 도는 git 명령.** `GIT_TRACE=<파일>` 을 켜고 갱신을 돌렸다.
   ```
   git ls-remote -- git@github.com:sayoun555/agent-harness.git HEAD
   git fetch --upload-pack=git-upload-pack --depth=1 --filter=tree:0 --no-tags --no-write-fetch-head -- git@github.com:sayoun555/agent-harness.git dda8abe17bfe5e0e1683292ca44d4fdcb64eb430
   ```
   - dda8abe 는 옛 기록의 0.3.23 커밋이다(새 번호 03bb40e, 공개 전환 때 남긴 번호 대응표로 확인).
6. **그 번호가 어디서 왔나.** 플러그인 설치 기록(`installed_plugins.json`)과 설정 파일에는 없었다. 복제본의 `.git/shallow` 에 있었다.
   - reflog 는 `clone: from …`(dda8abe) → `reset: moving to origin/main`(03bb40e) 였다. 1차 고침의 `reset` 은 얕은 경계를 바꾸지 않는다.

## 원인

- 마켓 복제본은 얕은 복제다. 처음 받은 커밋이 `.git/shallow` 에 경계로 남는다. 이 기계에서는 옛 기록의 dda8abe 였다.
- 받을 새 커밋이 있으면(원격 HEAD ≠ 로컬) Claude Code 는 그 경계 커밋을 원격에서 받아 본다. 새 저장소에는 그 커밋이 없어 `not our ref` 가 나고, 갱신을 거부한다.
  - 같은 주소를 남이 차지해 다른 코드를 내려보내는 것을 막는 장치로 보인다. 의도를 밝힌 문서는 확인하지 못했다.
- 1차 고침 뒤의 "성공" 은 원격 HEAD 와 로컬 HEAD 가 같던 때였다. 받을 것이 없어 경계 확인을 건너뛴 것으로 본다. 그때의 추적을 남기지 않아 직접 보지는 못했다.
- 그래서 기록을 다시 쓴 뒤 첫 "진짜" 갱신(0.3.24)에서야 다시 드러났다.

## 해결

복제본을 옮겨 두고 새로 받았다.
```
$ M=~/.claude/plugins/marketplaces/agent-harness
$ git -C "$M" status --short | wc -l          # 0 — 고친 파일 없음
$ mv "$M" ~/backups/marketplace-agent-harness-shallow-old-20261225
$ git clone --depth 1 git@github.com:sayoun555/agent-harness.git "$M"
$ claude plugin marketplace update agent-harness
✔ Successfully updated marketplace: agent-harness
$ claude plugin update agent-harness@agent-harness
✔ Plugin "agent-harness" updated from 0.3.23 to 0.3.24 for scope local (…). Restart to apply changes.
```
- **새로 받기.** 경계 커밋을 새 기록의 커밋으로 바꾸는 가장 단순한 방법이다. Claude Code 가 쓰는 꼴(얕은 복제, `--depth=1`)과 같게 받았다.
- **주소.** 옛 복제본의 `origin` 과 같은 ssh 주소를 썼다. 마켓 등록(`known_marketplaces.json`)에는 `sayoun555/agent-harness` 만 있어 바꿀 것이 없다.
- **지우지 않고 옮김.** 되돌릴 수 있게 `~/backups` 에 뒀다. 복제본에 고친 파일이 없음을 먼저 봤다.
- **설치 기록은 그대로.** 프로젝트 범위 설치 넷이 옛 번호(669f919 · c073a4a)를 갖고 있다. 하지만 추적에서 원격에 물은 번호는 경계 커밋 하나뿐이었다. 그래서 손대지 않았다.

**다른 기계.** 이 마켓을 공개 전환 전에 추가한 기계는 모두 같은 거부를 만난다. 위 명령으로 고친다. 주소는 그 기계 복제본의 `git remote get-url origin` 을 쓴다(https 일 수 있다).

## 버린 방법

| 방법 | 버린 이유 |
|---|---|
| `fetch` + `reset --hard origin/main`(1차 고침) | 얕은 경계가 옛 커밋 그대로라, 다음 진짜 갱신에서 다시 거부한다 |
| `.git/shallow` 를 손으로 고침 | git 내부 파일이다. 실제로 가진 객체와 어긋나면 저장소가 깨진다 |
| `git fetch --unshallow` | 경계 뒤의 옛 기록을 새 원격이 갖고 있지 않다 |
| 마켓을 지우고 다시 추가 | 거기서 설치한 플러그인(현장 프로젝트들)이 함께 빠질 수 있다 |
| 안내대로 `extraKnownMarketplaces` 주소를 바꿈 | 주소는 바뀌지 않았다. 바꿀 값이 없다 |

## 확인

- 1차 고침과 같은 실수를 피하려고, 받을 커밋이 실제로 있는 상태에서 시험했다.
  ```
  $ git clone -q --depth 3 git@github.com:sayoun555/agent-harness.git "$M"
  $ git -C "$M" reset -q --hard HEAD~1
  로컬: 3ca867d · 경계: af56957 (둘 다 새 기록)
  $ claude plugin marketplace update agent-harness
  ✔ Successfully updated marketplace: agent-harness
  갱신 뒤: cf495b0
  ```
- 플러그인 0.3.24 버전 폴더가 생겼다. 0.1.0 · 0.3.0 · 0.3.8 · 0.3.22 · 0.3.23 폴더도 그대로다.

## 배운 점

- 거부를 고친 뒤 받을 것이 없는 상태의 "성공" 은 확인이 아니다. 뒤로 한 칸 되돌린 복제본처럼, 받을 커밋이 실제로 있는 상태로 시험한다.
- 얕은 복제는 `.git/shallow` 에 경계 커밋을 기억한다. `reset` 은 그것을 바꾸지 않는다.
- 문구만으로 원인을 짐작하지 않는다. 실행 파일 문자열과 `GIT_TRACE` 로 실제로 묻는 명령부터 본다.
- 배포 저장소의 기록을 다시 쓰면 받는 쪽(마켓 복제본 · 다른 기계의 클론)이 모두 끊긴다. 공개 전환 절차에 "받는 쪽 맞추기" 를 넣는다.
