# T12. 셸로 쓴 파일은 흔적 · stub · 비밀값 검사를 거치지 않고 기록됐다

묶음: 현장 보고 Z3 (2026-12-03) · 목차: [README](README.md)

**배경.**
`harness check` 는 stub 마커 · 하드코딩 비밀값 · 금지 패턴(`rules.forbiddenImports`, severity block)을 막는다. 이 검사가 도는 곳은 셋이었다.
- 훅: `PostToolUse(Edit|Write)` 가 방금 고친 파일에 돌리고, 걸리면 "막음" 과 사유를 모델에게 돌려준다. 고친 내용을 되돌리지는 않는다.
- git 훅(pre-commit · pre-push): 커밋 운용에서만 돈다.
- CI.

게이트(`feature verify`)에는 `check` 단계가 없었다.

**현상.**
현장(커밋 없는 운용, 경량 모드)은 흔적 문구 금지 규칙(`no-tool-trace`, 파일 `*`, 패턴에 "하네스")을 루트와 워크스페이스 넷 모두에 두었다.
그런데 루프 구현자가 쓴 주석 ` * 하네스의 localhost 경고는 이 한 줄로 모은다` 가 그대로 기록됐다.
같은 규칙이 대화 세션의 Write 는 막았다.

하네스 시험 저장소에서 같은 규칙으로 재현했다(고치기 전):
```
$ printf 'export const sub = (a, b) => a - b; // 하네스 경고를 모은다\n' >> src/math.js
$ harness feature verify sub
✅ verify sub: 통과 → verified (다음: 독립 검증)
```

**조사 과정.**
1. 가설: 그 워크스페이스에 규칙이 없다. 아니다 — 루트와 워크스페이스 넷 모두에 같은 규칙이 있었다.
2. 가설: 하위 에이전트에서는 훅이 돌지 않는다. 현장 구현자 기록에서 그 파일을 쓴 호출을 찾았다.
   ```
   2026-12-02T21:37:10Z Bash: cd …/frontend && mkdir -p e2e/support && cat > src/shared/<파일>.ts <<'EOF'
   ```
   Edit · Write 가 아니라 Bash 의 heredoc 이었다. 훅의 matcher(`Edit|Write`)에 걸리지 않는다.
3. 얼마나 흔한가. 같은 루프 실행의 하위 에이전트 기록에서 Bash 로 소스 파일을 쓴 명령(`cat > *.ts|tsx|java|kt|js`, heredoc, tee)을 셌다 — 33번.

**원인.**
검사를 강제하는 곳이 "도구 하나에 건 훅" 뿐이었다.
- 같은 내용을 다른 도구(Bash · python · sed -i · cp)로 쓰면 검사를 거치지 않는다.
- 커밋 없는 운용에는 git 훅도 없다.
- 게이트에 `check` 가 없어 마지막 관문도 없었다.

그동안 드러나지 않은 이유: 대화 세션에서는 모델이 대개 Edit · Write 를 쓴다. 루프 구현자는 파일을 여러 개 한꺼번에 만들 때 heredoc 을 자주 쓴다.

**해결.** 게이트의 크기 검사 다음, 컴파일 전에 `check` 를 돌린다(`commands/feature/gate.sh` `run_gates`).
```bash
# 후
run_step "bash \"$HARNESS_HOME/commands/check.sh\"$([[ ${#SCOPE[@]} -gt 0 ]] && printf ' %q' "${SCOPE[@]}")" \
  || { fail_gate "check"; return; }
```
선택마다 이유:
- **검사 대상:** 범위(claim)가 있으면 그 파일만, 없으면 기준 대비 바뀐 파일이다. 범위가 없을 때는 소유자가 이 기능 하나라(`require_sole_owner`) 바뀐 파일이 곧 이 기능의 것이다. 범위가 있으면 같은 트리의 다른 기능 파일은 그 기능의 게이트가 본다.
- **자리:** 크기 다음 · 컴파일 전이다. check 는 grep 몇 번이라 빠르다. 느린 빌드 · 테스트 전에 실패를 돌려준다.
- **실패 기준:** 차단 항목만 실패한다. 훅 · git 훅과 같은 기준이다. 약한 마커 · 하드코딩 값은 휴리스틱이라 경고로 둔다.
- **실패 사유:** `lastFailure` 는 "check 실패", 요약에는 파일 · 규칙 · 줄이 들어간다. 다시 구현하는 구현자가 그대로 받는다.

**버린 방법.**

| 방법 | 버린 이유 |
|---|---|
| Bash 명령을 훅에서 읽어 heredoc 내용을 검사 | 셸로 파일을 쓰는 길(heredoc · tee · sed -i · python · cp · 빌드 도구 생성물)을 다 읽어 낼 수 없다. 결과물(파일)을 보는 쪽이 확실하다 |
| 구현 지시문에 "파일은 Edit · Write 로만" | 지시는 부탁이다. 지켜지지 않은 것이 이번 보고다 |
| 게이트에서 `check --all` | 손대지 않은 옛 코드 · 다른 기능의 파일 때문에 이 기능이 막힌다 |
| Stop 훅의 `check --all` 경고에 맡김 | 경고만 하고, 루프 하위 에이전트의 끝에서 무엇을 막지 않는다 |

**확인.**
- `test_gate_runs_check_on_files_written_any_way`
  - 셸로 쓴 파일의 금지 문구 → verify 실패("check 실패", 사유에 파일 이름) → 지우면 통과.
  - 범위가 있으면 다른 기능 파일의 stub 은 그 기능의 게이트만 막는다.
- 전체 시험 · 골든.

**배운 점.** 검사를 특정 도구의 훅에만 걸면 그 도구만 막는다. 마지막 강제는 도구와 상관없이 결과물(바뀐 파일)을 보는 게이트에 둔다. 훅은 빨리 알려 주는 용도다.
