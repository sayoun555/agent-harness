# 보고 AB — 보관이 인덱스의 이름 변경을 남김 · 낡은 라우트 타입 (0.3.22, 2026-12-09)

[목차](README.md) · 적용 환경: 서버 · 웹 모노레포(Java · Next), 커밋 없는 운용, 경량 모드

## AB1 — 보관(park)이 인덱스에 올라간 이름 변경을 되돌리지 않는다

**보고.** 구현자가 화면 파일들을 `git mv` 로 새 폴더(`frontend/src/app/(user)/…`)로 옮겼다(인덱스에 rename). 컴파일 실패로 막혀 보관된 뒤, 작업 트리는 옛 경로로 돌아왔는데 인덱스는 그대로였다: `git status --porcelain` 이 `RD <옛 경로> -> <새 경로>` 와 옛 경로들의 `??`. 다음 구현자가 헷갈리고, 인덱스를 보는 계산이 어긋날 수 있다. 현장은 `git reset -q -- frontend/src/app` 으로 맞췄다. 요청: 보관 때 범위 경로의 인덱스도 되돌리거나, 구현 지시에 "git mv · git add 로 인덱스를 건드리지 말 것" 을 넣는다.

**확인.** 하네스 쪽에서 그대로 재현했다(커밋 없는 운용 · 커밋 운용 둘 다).
```
R  src/app/error.tsx -> src/app/(user)/error.tsx        ← 보관 전
RD src/app/error.tsx -> src/app/(user)/error.tsx        ← 보관 뒤
?? src/app/error.tsx
```

**원인.** 보관의 되돌리기(`lib/changes.sh:restore_from_base`)는 임시 인덱스로 작업 트리만 기준 내용으로 바꾼다. 실제 인덱스는 건드리지 않아, 구현자가 올린 것(`git mv` · `git add`)이 남았다. 커밋 운용의 범위 보관(0.3.22 부터 시작 뒤 바뀐 경로만 — AA5)도 같은 함수를 써서 같았다. 범위 없는 커밋 운용 보관(트리 전체 `git reset --hard`)은 인덱스까지 되돌려 드러나지 않았다.

**반영(0.3.23).** 되돌린 경로의 실제 인덱스를 HEAD 로 되돌린다(`unstage_paths` → `git reset -q -- 경로`). 작업 트리는 건드리지 않는다.

**왜 이렇게 고쳤나.**
- 지시문 한 줄(인덱스를 건드리지 말라)은 버렸다 — 구현자가 지키지 않으면 같은 일이 나고, 지시문은 시도마다 실린다. 보관이 스스로 정리하면 어느 구현자든 같다.
- 커밋이 없는 저장소(HEAD 없음)는 건드리지 않는다. 그런 저장소에서는 스테이징이 사람이 파일을 남기는 유일한 자리일 수 있다(현장 보고 A — 커밋 0개 운용).
- 되돌리는 경로는 보관한 경로뿐이다(범위 · 시작 뒤 바뀐 경로). 그 밖에 사람이 스테이징한 것은 그대로다.

**시험.** `test_park_unstages_what_the_attempt_staged`(두 운용, 옛 코드에서는 둘 다 `RD …` 로 실패) · `test_park_keeps_index_without_head_commit`.

## AB2 — 페이지를 옮기면 낡은 라우트 타입 때문에 컴파일 게이트가 막힌다

**보고.** 위 기능이 막힌 원인: 옛 빌드가 남긴 라우트 타입(`.next/types` · `.next/dev/types` · `.next-e2e/types` 의 `validator.ts`)이 옮기기 전 경로를 가리켜 `tsc` 가 TS2307 로 실패했다. 페이지 경로를 옮기는 기능이면 게이트 전에 생성 타입을 지우고 `next typegen` 하라고 nextjs 프리셋 안내에 넣을 만하다는 제안.

**확인.** Next.js 문서(next CLI):
- 라우트 타입은 원래 `next dev` · `next build` 때만 만들어져, `tsc --noEmit` 만 돌리면 라우트 타입을 제대로 검사하지 못한다.
- `next typegen`(15.5.0 부터)은 빌드 없이 `<distDir>/types` 를 만들고, dev 서버가 돌고 있지 않으면 `.next/dev/types` 를 지운다 — "옮기거나 지운 라우트의 타입이 타입 검사를 깨지 않게".
- 문서가 권하는 꼴이 `next typegen && tsc --noEmit` 이다.

**반영(0.3.23).** nextjs 프리셋의 `build.compileCommand` 를 `npx --no-install next typegen; npx tsc --noEmit` 로 바꿨다.

**왜 이렇게 고쳤나.**
- 안내 문구가 아니라 명령으로: 게이트가 낡은 생성물을 보면 코드가 맞아도 실패한다. 게이트가 늘 새로 만든 라우트 타입을 보게 하면 어느 기능이든 같다. 라우트 타입을 실제로 검사하게 되는 덤도 있다.
- 실패해도 tsc 를 돈다: 15.5 보다 오래된 Next 에는 typegen 이 없다. `;` 뒤 명령의 결과가 게이트의 결과라 그때는 예전과 같다(typegen 의 오류 줄이 출력에 섞이는 것만 다르다).
- 처음에는 `{ … >/dev/null 2>&1 || true; } && …` 로 썼다. 골든을 다시 만들다 `harness permissions` 가 이 명령을 `Bash({ npx …)` · `Bash(})` 같은 엉터리 허용 규칙으로 나누는 것을 보고 바꿨다 — 허용 규칙은 `&&` · `||` · `;` · `|` 로만 나눈다(`lib/permissions.sh`, Claude Code 가 명령을 나누는 방식과 같다).
- `--no-install`: 의존성이 없을 때 npx 가 next 를 내려받지 않게 한다.
- 남는 것: 프로젝트가 따로 둔 distDir(`.next-e2e` 등)의 타입은 typegen 이 만들지 않는다. 그 폴더가 tsconfig 에 들어 있으면 프로젝트가 compileCommand 를 다시 적는다(예: 그 폴더의 types 를 지우는 줄을 앞에).
- 비용: 게이트마다 typegen 한 번(라우트 수에 따라 몇 초). 재지 않았다.

**시험.** 골든(nextjs 설정 출력)에 새 명령이 들어 있다. 실제 Next 프로젝트로 돌려 보지는 않았다 — 하네스 시험 환경에는 Next 가 없다.
