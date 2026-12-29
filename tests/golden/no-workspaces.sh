#!/usr/bin/env bash
#
# tests/golden/no-workspaces.sh — 워크스페이스가 없는 프로젝트에서 사람 · 루프가 보는 출력을 한곳에 모은다.
#   bash tests/golden/no-workspaces.sh <harness 실행 파일> <출력 폴더>
#
#   tests/run.sh 의 test_no_workspaces_outputs_are_unchanged 가 이 출력을 tests/golden/no-workspaces/ 와 비교한다.
#   골든은 워크스페이스를 넣기 전 코드(14b3c2e)로 만들었다. 워크스페이스가 없는 프로젝트는 그때와 글자 하나 다르지 않아야 한다.
#   그 뒤 일부러 바꾼 것: spring 컴파일 testClasses · Kotlin stub 패턴 · scopeGlobs 삭제 · build.testCommandWhen (보고 I) · loop.effort · loop.headless.maxWaitMinutes 기본값 · spring 기준 K9 의 Kotlin 표현 · 루프 검증자가 대조표를 파일로 저장(보고 J) · 기준의 언어별 줄과 spring 의 languages(보고 K) · 구현 규칙의 harness rm 한 줄(보고 L) · 조사용 파일 규칙 · 검증 프로토콜 followUps · nextjs 빼는 글롭(보고 M) · 설계 양식의 이유 · 앞 기능 열 · 사람 작업 절 · 요구 추적 쉼표 · 검증 프로토콜의 area · loop.usageBudgetPercent · B9 의 Python 줄(기준 버전) · 빈 소스 check 표시(보고 O · P) · loop.models(보고 Q) · nextjs 점검 항목 W1 · W5 질문과 W9 · W10(보고 S) · loop.mode(경량 모드) · loop.headless.sandbox(샌드박스 루프) · design.references · 설계 묶음(design new 가 README 와 기능마다 상세 설계 파일을 만든다) · 사전 점검 첫 줄의 선택 기능 상태(보고 U) · nextjs Playwright 검증 안내의 화면 결함 목록(research/autonomous-coding.md) · 그 안내의 개발 서버 distDir 주의(보고 V2) · 샌드박스의 빌드 도구 허용(로컬 포트 · 소켓 · 샌드박스 밖 명령 · JAVA_HOME, 읽기 금지를 ~/.docker/config.json 으로 — 보고 W1) · 게이트 실패 요약 끝 줄의 전체 출력 경로와 spring 테스트 명령의 -q 제거(보고 X2) · 선택 기능 목록의 기능마다 전체 테스트(보고 X1) · 샌드박스의 Mach 조회(allowMachLookup, nextjs 는 com.apple.FSEvents — 보고 Z8) · 보안 기준(보안 대상 기능에만 — 시험 기능은 PaymentClient · auth.ts 를 바꿔 보안 글롭(review.securityGlobs) 안전망으로 보안 대상이 된다) · 설계 묶음 양식의 보안 열 · 구현 규칙의 "두 곳이 다르면 둘 다 만족" · 검증 프로토콜의 "둘 다 허용 acceptance 는 근거가 아니다" · 프론트엔드 기준 F2 의 늦게 온 첫 응답(research/harness-comparison/11) · loop.soloBatch · loop.decisions 와 구현 지시의 판단 절(사람 대신 정하고 남긴다 — 모드 규칙 뒤로 옮김, docs/design/assumed-decisions.md) · 선택 기능 목록의 단독 모드(docs/design/solo-mode.md) · 판단 절 앞의 "먼저 찾는다"(research/autonomous-decisions.md) · 판단 절 끝의 인수 시험 규칙과 사전 점검의 testOwner(docs/design/acceptance-disputes.md). · 제한 PATH 의 npx 를 늘 "있음(실행 실패)" 으로 — nextjs 사전 점검의 "npx 가 필요한데 없다" 줄이 빠졌다(기계마다 갈리던 줄, 2026-12-28 Linux CI). · 설정 출력의 loop.headless.autoCompactWindow 기본값(1M, docs/design/context-budget.md R8).
#   골든을 다시 만들 일이 있으면(출력을 일부러 바꿨을 때) 바꾼 하네스로 이 스크립트를 돌려 폴더를 덮고, diff 를 사람이 본다.
#
#   임시 경로는 <PROJECT>, 하네스 경로는 <HARNESS> 로 바꿔 적는다. claude CLI 는 PATH 에서 숨긴다(MCP 상태가 이 기계에 흔들리지 않게).
#
set -uo pipefail

HARNESS_BIN="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
HARNESS_DIR="$(cd "$(dirname "$HARNESS_BIN")/.." && pwd)"
OUT="$2"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"

# claude · uimatch 같은 외부 도구를 숨긴 PATH (tests/run.sh 의 path_without_extras 와 같다).
#   claude 를 부르는 명령(init · mcp · preflight)에만 쓴다 — 나머지는 이 기계의 PATH 그대로(Windows 의 column 등).
JQ_DIR="$(mktemp -d)"
printf '#!/bin/sh\nexec "%s" "$@"\n' "$(type -P jq)" > "$JQ_DIR/jq"
chmod +x "$JQ_DIR/jq"
# npx 는 늘 "있지만 실행하면 실패" 로 둔다. 제한 PATH 에 /usr/bin 이 통째로 들어가, npx 가 /usr/bin 에 있는 기계(Linux CI)와
#   없는 기계(nvm 으로 설치한 macOS)에서 사전 점검의 MCP 안내 한 줄이 갈렸다(2026-12-28 CI). 실패하게 두어 uimatch 확인은 지금처럼 "없음" 이다.
# git 도 심으로 둔다 — Windows Git Bash 의 git 은 /usr/bin 이 아니라 /mingw64/bin 에 있어, 제한 PATH 에서 init 이 git 을 못 찾고
#   조용히 실패했다(.harness 가 생기지 않아 nextjs 골든 37개가 모두 달랐다, T32). tests/run.sh 의 path_without_extras 와 같다.
printf '#!/bin/sh\nexec "%s" "$@"\n' "$(type -P git)" > "$JQ_DIR/git"
chmod +x "$JQ_DIR/git"
printf '#!/bin/sh\nexit 1\n' > "$JQ_DIR/npx"
chmod +x "$JQ_DIR/npx"
LIMITED_PATH="/usr/bin:/bin:$JQ_DIR"

h() { bash "$HARNESS_BIN" "$@"; }
h_without_claude() { PATH="$LIMITED_PATH" bash "$HARNESS_BIN" "$@"; }

normalize() {  # normalize < 출력 → 임시 경로를 지운 출력
  local logical physical top
  logical="$PWD"; physical="$(pwd -P)"; top="$(git rev-parse --show-toplevel 2>/dev/null || echo "$PWD")"
  sed -e "s#$top#<PROJECT>#g" -e "s#$physical#<PROJECT>#g" -e "s#$logical#<PROJECT>#g" -e "s#$HARNESS_DIR#<HARNESS>#g"
}

# capture <이름> <명령...> — stdout · stderr · 종료 코드를 한 파일에
capture() {
  local name="$1" out err code=0; shift
  out="$(mktemp)"; err="$(mktemp)"
  "$@" > "$out" 2> "$err" || code=$?
  { echo "--- stdout"; cat "$out"; echo "--- stderr"; cat "$err"; echo "--- exit $code"; } | normalize > "$OUT/$PRESET-$name.txt"
  rm -f "$out" "$err"
}

save_file() {  # save_file <이름> <파일>
  { cat "$2"; } | normalize > "$OUT/$PRESET-$1.txt"
}

write_sources_nextjs() {
  mkdir -p src/app src/lib tests docs
  printf 'export const add = (a: number, b: number) => a + b;\n' > src/lib/math.ts
  printf 'export default function Page({ items }: { items: string[] }) {\n  return <ul className="p-4">{items.map((i) => <li key={i}>{i}</li>)}</ul>;\n}\n' > src/app/page.tsx
  printf 'test("adds", () => {\n  expect(add(1, 2)).toBe(3);\n  expect(add(0, 0)).toBe(0);\n});\n' > tests/math.test.ts
  printf '# 문서\n' > docs/README.md
}

change_sources_nextjs() {
  printf 'export const total = (xs: number[]) => xs.reduce((a, b) => a + b, 0);\n' > src/lib/total.ts
  cat > src/app/pay.tsx <<'TSX'
// 임시 처리: 결제 화면
export default function Pay() {
  return <h1 className="text-[#333] p-[18px]">결제</h1>;
}
fetch("http://localhost:8080/api");
TSX
  printf 'test("total", () => {\n  expect(total([1, 2])).toBe(3);\n});\n' >> tests/math.test.ts
  printf 'export const session = () => null;\n' > src/lib/auth.ts
}

write_sources_spring() {
  mkdir -p src/main/java/com/x/domain src/main/java/com/x/adapter src/test/java/com/x docs
  cat > src/main/java/com/x/domain/Order.java <<'JAVA'
package com.x.domain;

public class Order {
    private final long amount;

    public Order(long amount) { this.amount = amount; }

    public long amount() { return amount; }
}
JAVA
  cat > src/test/java/com/x/OrderTest.java <<'JAVA'
package com.x;

class OrderTest {
    @Test
    void keepsAmount() {
        assertThat(new Order(3).amount()).isEqualTo(3);
    }
}
JAVA
  printf '# 문서\n' > docs/README.md
}

change_sources_spring() {
  cat > src/main/java/com/x/domain/Total.java <<'JAVA'
package com.x.domain;

import com.x.infrastructure.Repo;

public class Total {
    // 임시 합계
    public long sum(long a, long b) { return a + b; }
    public long a() { return 1; }
    public long b() { return 2; }
    public long c() { return 3; }
    public long d() { return 4; }
    public long e() { return 5; }
    public long f() { return 6; }
    public long g() { return 7; }
}
JAVA
  cat > src/main/java/com/x/adapter/PaymentClient.java <<'JAVA'
package com.x.adapter;

public class PaymentClient {
    String url = "http://localhost:8080/pay";
}
JAVA
  cat >> src/test/java/com/x/OrderTest.java <<'JAVA'
class TotalTest {
    @Test
    void sums() {
        assertThat(new Total().sum(1, 2)).isEqualTo(3);
    }
}
JAVA
}

run_scenario() {  # run_scenario <preset>
  PRESET="$1"
  local dir
  dir="$(mktemp -d)"
  cd "$dir" || exit 1
  git init -q
  git config user.email test@example.com
  git config user.name test
  # 줄바꿈 변환을 끈다 — Windows 러너는 core.autocrlf=true 라 하네스 안의 git add 가 "LF will be replaced by CRLF" 경고를
  #   stderr 로 내 골든이 갈렸다(T32). Mac · Linux 기본과 같게 둔다. 하네스 쪽은 바꾸지 않는다(저장소의 변환 설정을 따른다)
  git config core.autocrlf false
  "write_sources_$PRESET"
  h_without_claude init --preset "$PRESET" --no-git-hooks >/dev/null 2>&1
  jq '. + {build: {compileCommand: "test -d src && echo compiled", testCommand: "echo tested",
                   formatCommand: "echo formatted $(date)", formatCheckCommand: "test -d src"},
           loop: {maxAttempts: 3, repeatLimit: 2}}' .harness/project.json > .harness/p.tmp && mv .harness/p.tmp .harness/project.json
  git add -A && git commit -qm init

  h feature add --id add-total --desc '합계' --acceptance 'test -n "$(ls src)"' >/dev/null 2>&1
  h feature add --id pay-screen --desc '결제 화면' --acceptance 'test -d src' --design docs/design/pay.md \
    --figma 'https://www.figma.com/design/abc?node-id=1-2' --depends-on add-total >/dev/null 2>&1
  h feature add --id always-fails --desc '실패' --acceptance 'echo "실패 1회" && false' >/dev/null 2>&1

  capture config h config
  capture config-build h config -r .build.compileCommand
  capture check-clean h check
  "change_sources_$PRESET"
  capture check h check
  capture check-all h check --all
  capture test-guard h test-guard --json
  capture risk h risk --json
  capture prompt-implement h prompt implement add-total
  capture prompt-implement-design h prompt implement pay-screen --mode shared
  capture review-criteria h review --criteria
  capture criteria-list h criteria list
  capture verify-fail h feature verify always-fails --json
  capture verify h feature verify add-total --json
  capture prompt-review h prompt review add-total --mode loop
  capture review-missing h feature review add-total --verdict-json '{"checks":[{"id":"REQ","result":"kept"}],"summary":"x"}' --json
  save_file ledger .harness/features.json
  capture next h feature next --json
  capture next-fields h feature next --json --fields id,attempts,figma
  capture list h feature list
  capture list-fields h feature list --json --fields id,status,lastFailure,dependsOn
  capture design-criteria h design criteria
  capture design-new h design new sample
  save_file design-doc docs/design/sample/README.md
  capture design-check h design check docs/design/sample --json
  capture permissions h permissions --json
  save_file permissions-settings .claude/settings.local.json
  capture mcp h_without_claude mcp --json
  capture mcp-text h_without_claude mcp
  capture preflight h_without_claude feature preflight --json
  capture ci h ci
  capture hook-post-edit bash -c "printf '{\"tool_input\":{\"file_path\":\"%s\"}}' \"\$PWD/$HOOK_FILE\" | CLAUDE_PROJECT_DIR=\"\$PWD\" bash \"$HARNESS_BIN\" hook post-edit"
  cd / && rm -rf "$dir"
}

HOOK_FILE=src/app/pay.tsx run_scenario nextjs
HOOK_FILE=src/main/java/com/x/adapter/PaymentClient.java run_scenario spring
rm -rf "$JQ_DIR"
