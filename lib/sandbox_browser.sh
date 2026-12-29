#!/usr/bin/env bash
#
# sandbox_browser.sh — macOS 샌드박스 루프의 브라우저 서버. lib/sandbox.sh 가 source 한다.
#
# 왜: Claude Code 의 macOS 샌드박스(Seatbelt)는 Mach 서비스 등록을 열 설정이 없어 Playwright 의 Chromium · WebKit 이
#   뜨지 못한다(T13, 연구 sandbox-mitigations S01 실험 1). 그래서 e2e 가 인수 기준인 기능은 샌드박스 루프에서 끝나지 않았다.
#   브라우저만 샌드박스 밖에 두고, 대신 하네스가 쓴 좁은 Seatbelt 프로필로 가둔다. 시험 코드 · 개발 서버는 그대로 샌드박스 안이고
#   Playwright 의 원격 연결(PW_TEST_CONNECT_WS_ENDPOINT)로 그 브라우저에 붙는다.
#   실측(S01 실험 5): 그렇게 둔 Playwright Test 4개가 통과했고(시험마다 새 컨텍스트), 브라우저의 바깥 통신은 막혔다.
#
# 브라우저 프로필이 막는 것 / 여는 것 (S01 실험 3 · 4, 이 파일을 쓰며 다시 잰 것):
#   통신        localhost 만 — 바깥 주소 · 유닉스 소켓 연결을 막는다. 유닉스 소켓을 열어 둔 프로필은 Docker 소켓으로 빠져나갔다(200)
#   쓰기        사용자 임시 폴더(getconf DARWIN_USER_TEMP_DIR) 와 /dev 의 몇 곳만 — 그 밖(/opt/homebrew · /tmp 포함)은 막힌다
#   읽기        샌드박스의 denyRead 와 같은 목록을 막는다 — 시험 코드도 같은 파일을 못 읽으므로 새로 열리는 읽기가 없다(실험 6)
#   다른 앱     Apple 이벤트 · 앱 열기(open) · launchd 작업 · 마운트를 막는다 — `open -a` 가 실패했다
#   Mach 조회   연다. 막으면 브라우저가 멈췄다(실험 3 b). 어느 시스템 서비스에 닿는지는 다 세지 못했다(S01 "남는 위험")
#
# 서버 코드는 하네스 캐시(${XDG_CACHE_HOME:-~/.cache}/agent-harness/browser-server/<판>)에 따로 받는다. 저장소의 node_modules 는
#   샌드박스 안의 모델이 고칠 수 있어, 그것을 밖에서 돌리면 고친 코드가 밖에서 돈다. 판은 저장소의 playwright-core 와 같게 한다
#   (원격 연결은 판이 맞아야 한다). 서버는 --unsafe 없이 띄워 클라이언트가 실행 파일 · 브라우저 인자를 정하지 못한다.
#
# Linux · WSL2 에서는 쓰지 않는다 — bubblewrap 안에서 Chromium · WebKit 이 그대로 떴다(S07).
#

browser_server_dir() { printf '%s\n' "${HARNESS_BROWSER_SERVER_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/agent-harness/browser-server}"; }

# 설정이 끄지 않았나 — jq 의 // 는 false 도 빈 값으로 보아 기본값으로 바꾸므로 == false 로 본다
browser_server_allowed() { [[ "$(cfg 'if .loop.headless.sandbox.browserServer == false then "off" else "on" end')" == on ]]; }

# 이 실행에 브라우저 서버를 쓰려 하는가 — 샌드박스 켬 · macOS · 저장소에 Playwright 설정 · 끄지 않음
browser_server_wanted() {
  sandbox_enabled && [[ "$(uname -s)" == Darwin ]] && browser_server_allowed \
    && project_has_playwright_config
}

# 저장소가 쓰는 playwright-core 판 — Playwright 설정 파일의 폴더에서 저장소 뿌리까지 올라가며 node_modules 를 찾는다. 없으면 빈 출력.
browser_server_version() {
  local config dir
  while IFS= read -r config; do
    dir="$(dirname "$config")"
    while :; do
      if [[ -f "$dir/node_modules/playwright-core/package.json" ]]; then
        jq -r '.version // empty' "$dir/node_modules/playwright-core/package.json" 2>/dev/null; return 0
      fi
      [[ "$dir" == "$PROJECT_ROOT" || "$dir" == / ]] && break
      dir="$(dirname "$dir")"
    done
  done < <(find "$PROJECT_ROOT" -maxdepth 3 -name 'playwright.config.*' -not -path '*/node_modules/*' -print 2>/dev/null | LC_ALL=C sort)
  return 0
}

# ~ · 상대 경로 → 절대 경로 (샌드박스 목록의 경로 모양)
browser_server_abs() {  # browser_server_abs <경로>
  case "$1" in
    "~") printf '%s\n' "$HOME" ;;
    "~/"*) printf '%s\n' "$HOME/${1#\~/}" ;;
    /*) printf '%s\n' "$1" ;;
    *) printf '%s\n' "$PROJECT_ROOT/${1#./}" ;;
  esac
}

# 브라우저 서버를 쓸 수 없는 까닭 — 한 줄(쓸 수 있으면 빈 출력). 모델을 부르기 전에 사전 점검 · loop run 이 본다.
browser_server_problem() {
  load_config
  local version dir entry abs
  command -v node >/dev/null 2>&1 || { echo "node 가 없다"; return 0; }
  version="$(browser_server_version)"
  [[ -n "$version" ]] || { echo "Playwright 설정 옆에 설치된 playwright-core 가 없다(npm install 전)"; return 0; }
  [[ "$version" =~ ^[0-9][0-9A-Za-z.+-]*$ ]] || { echo "playwright-core 판을 읽지 못했다: $version"; return 0; }
  # 서버 코드가 샌드박스 안에서 고쳐질 수 있으면 밖에서 돌리지 않는다 — 쓰기를 연 폴더가 캐시를 덮으면 안 된다
  dir="$(browser_server_dir)"
  while IFS= read -r entry; do
    [[ -n "$entry" ]] || continue
    abs="$(browser_server_abs "$entry")"
    [[ "$dir/" == "${abs%/}/"* ]] && { echo "브라우저 서버 캐시($dir)가 샌드박스 쓰기 허용($entry) 안이다 — 샌드박스 안에서 서버 코드를 고칠 수 있다"; return 0; }
  done < <(sandbox_lists_json | jq -r '[.[] | (.allowWrite // [])[]] | unique[]')
  return 0
}

# 브라우저 프로필(Seatbelt) — 표준 출력으로. 읽기 막음은 샌드박스의 denyRead 와 같은 목록이다.
browser_server_profile() {
  load_config   # 설정은 하위 셸($(…))에서 읽힌 적만 있을 수 있다 — 여기서 다시 읽는다(빈 목록이면 읽기 막음이 빠진다)
  local temp entry abs
  temp="$(cd "$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null || echo "${TMPDIR:-/tmp}")" 2>/dev/null && pwd -P)" || temp="/private/tmp"
  sbpl_string() { local s="${1//\\/\\\\}"; printf '"%s"' "${s//\"/\\\"}"; }
  printf '%s\n' '(version 1)' '(allow default)' \
    '(deny network-outbound)' '(allow network-outbound (remote ip "localhost:*"))' \
    '(deny file-write*)'
  printf '(allow file-write* (subpath %s) (literal "/dev/null") (regex #"^/dev/tty") (regex #"^/dev/fd/"))\n' "$(sbpl_string "$temp")"
  while IFS= read -r entry; do
    [[ -n "$entry" ]] || continue
    abs="$(browser_server_abs "$entry")"
    printf '(deny file-read* (subpath %s))\n' "$(sbpl_string "$abs")"
  done < <(sandbox_lists_json | jq -r '[.[] | (.denyRead // [])[]] | unique[]')
  printf '%s\n' '(deny appleevent-send lsopen job-creation file-mount)'
}

# 프로필을 하네스 캐시에 쓴다(샌드박스 안에서 고칠 수 없는 곳) → 경로
browser_profile_write() {
  local profile
  profile="$(browser_server_dir)/browser.sb"
  mkdir -p "$(dirname "$profile")" && browser_server_profile > "$profile" || return 1
  printf '%s\n' "$profile"
}

# 이번 실행의 주소를 정한다 — BROWSER_SERVER_PORT · BROWSER_SERVER_ENDPOINT. 서버는 run_once 가 띄운다(browser_server_start).
#   주소는 claude 를 띄우기 전 --settings 의 env 로 넘겨야 해서 먼저 정한다. 경로는 128비트 무작위 —
#   Playwright 서버는 인증이 없다(docs: "Any client that can reach the port gets full control").
browser_server_plan() {
  BROWSER_SERVER_PORT="$(node -e 'const s = require("net").createServer(); s.listen(0, "127.0.0.1", () => { console.log(s.address().port); s.close(); })' 2>/dev/null || true)"
  [[ "$BROWSER_SERVER_PORT" =~ ^[0-9]+$ ]] || { BROWSER_SERVER_PORT=""; return 1; }
  local secret
  secret="$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
  BROWSER_SERVER_ENDPOINT="ws://127.0.0.1:$BROWSER_SERVER_PORT/$secret"
  export BROWSER_SERVER_PORT BROWSER_SERVER_ENDPOINT
}

# 서버 코드를 캐시에 둔다(없을 때만, npm — 샌드박스 밖 통신). 설치 스크립트는 돌리지 않는다. → 캐시 폴더, 실패면 1
browser_server_install() {
  local version dir
  version="$(browser_server_version)"
  dir="$(browser_server_dir)/$version"
  if [[ "$(jq -r '.version // empty' "$dir/node_modules/playwright-core/package.json" 2>/dev/null)" != "$version" ]]; then
    mkdir -p "$dir" || return 1
    npm install --prefix "$dir" --no-audit --no-fund --ignore-scripts --no-save "playwright-core@$version" >/dev/null 2>&1 || return 1
  fi
  [[ -f "$dir/node_modules/playwright-core/cli.js" ]] || return 1
  printf '%s\n' "$dir"
}

# 서버를 띄운다 — "Listening on" 이 나올 때까지 20초 기다린다. 이 loop run 이 죽으면 서버도 내린다(지킴이).
#   → BROWSER_SERVER_PID, 실패면 1 과 까닭(BROWSER_SERVER_WHY)
browser_server_start() {  # browser_server_start <기록 폴더>
  local dir profile log i
  BROWSER_SERVER_WHY=""
  dir="$(browser_server_install)" || { BROWSER_SERVER_WHY="서버 코드(playwright-core@$(browser_server_version))를 받지 못했다"; return 1; }
  if ! node -e 'const fs = require("fs"); const p = require(process.argv[1]).chromium.executablePath(); process.exit(fs.existsSync(p) ? 0 : 1)' \
      "$dir/node_modules/playwright-core" 2>/dev/null; then
    BROWSER_SERVER_WHY="이 판의 Chromium 이 설치되지 않았다 — 저장소에서 npx playwright install chromium"; return 1
  fi
  profile="$(browser_profile_write)" || { BROWSER_SERVER_WHY="프로필을 쓰지 못했다"; return 1; }
  log="$1/browser-server.log"
  "${HARNESS_SANDBOX_EXEC:-/usr/bin/sandbox-exec}" -f "$profile" node "$dir/node_modules/playwright-core/cli.js" run-server \
    --host 127.0.0.1 --port "$BROWSER_SERVER_PORT" --path "/${BROWSER_SERVER_ENDPOINT##*/}" > "$log" 2>&1 &
  BROWSER_SERVER_PID=$!
  ( parent=$$; while kill -0 "$parent" 2>/dev/null && kill -0 "$BROWSER_SERVER_PID" 2>/dev/null; do sleep 2; done
    kill "$BROWSER_SERVER_PID" 2>/dev/null ) >/dev/null 2>&1 &
  for ((i = 0; i < 40; i++)); do
    grep -q '^Listening on ' "$log" 2>/dev/null && return 0
    kill -0 "$BROWSER_SERVER_PID" 2>/dev/null || break
    sleep 0.5
  done
  BROWSER_SERVER_WHY="서버가 20초 안에 뜨지 않았다 — $(tail -n 3 "$log" 2>/dev/null | tr '\n' ' ')"
  browser_server_stop
  return 1
}

browser_server_stop() {
  [[ -n "${BROWSER_SERVER_PID:-}" ]] || return 0
  kill "$BROWSER_SERVER_PID" 2>/dev/null || true
  wait "$BROWSER_SERVER_PID" 2>/dev/null || true
  BROWSER_SERVER_PID=""
}

# ── 화면 확인 MCP(검증자의 Playwright MCP)를 같은 프로필로 감싼다 ──────────────
# 왜: MCP 서버는 Claude Code 샌드박스 밖에서 제한 없이 돈다(docs: sandbox-environments). 검증자가 browser_navigate 로 아무 주소에나
#   가면 샌드박스의 허용 목록을 거치지 않는다 — 주소에 데이터를 실어 내보낼 수 있다. Playwright MCP 의 --allowed-origins 는
#   "does not serve as a security boundary" 라 쓸 수 없다(연구 sandbox-mitigations S02).
# 실측(이 파일을 쓰며, 모델 없이 MCP 프로토콜로): 프로필 안에서 localhost 화면 열기 · 캡처는 되고 바깥 주소는
#   net::ERR_NAME_NOT_RESOLVED 로 막혔다. 그러려면 셋이 더 필요했다:
#   --no-sandbox   Chrome 의 보조 프로세스가 자기 샌드박스를 다시 걸다 막혀(forbidden-sandbox-reinit) 화면이 죽었다. 바깥 프로필이 가둔다
#                  — Playwright 가 시험용 브라우저에 기본으로 하는 것(chromiumSandbox false)과 같은 선택이다
#   --isolated     기본 프로필 폴더(~/Library/Caches/ms-playwright/mcp-*)는 쓰기가 막힌다 — 메모리 프로필로
#   --output-dir   기본은 작업 폴더의 .playwright-mcp — 쓰기가 막힌다. 사용자 임시 폴더 아래로
# 서버 코드는 하네스 캐시(<캐시>/mcp/<판>, current 가 가리킨다)에 받는다 — npx 는 프로필 안에서 저장소에 닿지 못한다.
# 감싸는 정의는 "npx [-y] @playwright/mcp[@판] [그 밖 인자]" 모양뿐이다. 다른 모양(사용자가 바꾼 정의)은 그대로 두고 사전 점검이 알린다.

browser_mcp_dir() { printf '%s/mcp\n' "$(browser_server_dir)"; }

# 감쌀 때인가 — 샌드박스 · macOS · 브라우저 격리를 끄지 않음(Linux 의 MCP 는 감싸지 않는다 — 시험하지 않았다)
browser_mcp_wrap_wanted() { sandbox_enabled && [[ "$(uname -s)" == Darwin ]] && browser_server_allowed; }

# 정의 JSON 하나 → 감싼 정의. 감쌀 모양이 아니면 그대로 낸다.
browser_mcp_wrap_definition() {  # browser_mcp_wrap_definition <정의 JSON>
  local temp
  temp="$(cd "$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null || echo "${TMPDIR:-/tmp}")" 2>/dev/null && pwd -P)" || temp="/private/tmp"
  jq -c --arg sx "${HARNESS_SANDBOX_EXEC:-/usr/bin/sandbox-exec}" --arg profile "$(browser_server_dir)/browser.sb" \
        --arg cli "$(browser_mcp_dir)/current/node_modules/@playwright/mcp/cli.js" --arg out "$temp/harness-playwright-mcp" '
    if .command == "npx" and ([(.args // [])[] | select(test("^@playwright/mcp(@[^ ]+)?$"))] | length) == 1 then
      .command = $sx
      | .args = (["-f", $profile, "node", $cli]
                 + [(.args // [])[] | select(. != "-y" and . != "--yes" and (test("^@playwright/mcp(@[^ ]+)?$") | not))]
                 + ["--isolated", "--no-sandbox", "--output-dir", $out])
    else . end' <<<"$1"
}

# 에이전트 정의 파일(loop run 의 --agents)의 화면 확인 MCP 를 감싼다 → 감쌌으면 0, 감쌀 것이 없었으면 1
browser_mcp_wrap_defs() {  # browser_mcp_wrap_defs <정의 파일> <서버 이름>
  local file="$1" server="$2" def wrapped
  def="$(jq -c --arg s "$server" '[.[] | (.mcpServers // [])[] | .[$s] // empty] | first // empty' "$file" 2>/dev/null)"
  [[ -n "$def" ]] || return 1
  wrapped="$(browser_mcp_wrap_definition "$def")"
  [[ "$wrapped" != "$def" ]] || return 1
  jq -c --arg s "$server" --argjson w "$wrapped" 'map_values(.mcpServers |= map(if has($s) then {($s): $w} else . end))' "$file" > "$file.tmp" \
    && mv "$file.tmp" "$file"
}

# 서버 코드를 캐시에 둔다 — 저장소의 최신 판을 묻고(npm view), 없으면 받는다. 물을 수 없으면(오프라인) 이미 받은 판을 쓴다.
browser_mcp_install() {
  local dir version
  dir="$(browser_mcp_dir)"
  version="$(npm view @playwright/mcp version 2>/dev/null | tail -n 1 || true)"
  if [[ "$version" =~ ^[0-9][0-9A-Za-z.+-]*$ ]]; then
    if [[ ! -f "$dir/$version/node_modules/@playwright/mcp/cli.js" ]]; then
      mkdir -p "$dir/$version" && npm install --prefix "$dir/$version" --no-audit --no-fund --ignore-scripts --no-save "@playwright/mcp@$version" >/dev/null 2>&1 || return 1
    fi
    ln -sfn "$version" "$dir/current" || return 1
  fi
  [[ -f "$dir/current/node_modules/@playwright/mcp/cli.js" ]]
}
