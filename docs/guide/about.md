# 다른 도구와 근거

[안내 목차](README.md) · [기능 목록](../../README.md)

## 다른 도구

- **git 훅**: `init` 이 `core.hooksPath` 를 하네스의 `git-hooks/` 로 건다. pre-commit 은 `check --staged`, pre-push 는 `check --all`. 끄려면 `--no-git-hooks`.
- **`--no-verify` 차단**: `export PATH="$HOME/.agent-harness/guard/bin:$PATH"`
- **Codex**: `.harness/bin/harness init --codex` 가 `.codex/hooks.json` 을 만든다.
- **CI**: `.harness/bin/harness init --ci` 가 워크플로우를 만든다. 저장소 변수 `HARNESS_REPO`·`HARNESS_REF` 로 이 하네스를 버전 고정 참조한다.
- **명령으로 직접**: `.harness/bin/harness --help`(명령 목록), `harness help <명령>` · `harness <명령> [하위명령] --help`(그 명령의 사용법)

## 근거

왜 이렇게 만들었는지는 [docs/research/](../research/README.md) 에 있다. 논문과 신뢰도 티어, 업계 자료, 이전 하네스의 파일럿 측정, 베이스 평가, 결정마다의 근거 강도.
구조는 [docs/ARCHITECTURE.md](../ARCHITECTURE.md).
현장 보고와 그에 따른 변경은 [docs/field-reports/](../field-reports/README.md). 하네스를 만들며 부딪힌 문제와 고친 까닭은 [docs/troubleshooting/](../troubleshooting/README.md).
