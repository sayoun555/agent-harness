#!/usr/bin/env bash
#
# sandbox.sh — 사람 없이 도는 루프(loop run)를 Claude Code 샌드박스 안에서 띄운다. source 전용. lib/usage.sh 의 with_timeout 이 필요하다.
#
# 설정 loop.headless.sandbox 를 Claude Code 의 --settings JSON 으로 옮긴다. 샌드박스는 Claude Code 가 운영체제로 건다
# (macOS Seatbelt · Linux/WSL2 bubblewrap). 셸 명령과 그 자식 프로세스 — 루프의 구현자 · 검증자 · 실행기가 부르는 Bash,
# 빌드, 테스트 — 가 작업 폴더 밖에 쓰지 못하고, 허용 목록 밖과 통신하지 못하고, denyRead 의 파일을 읽지 못한다.
# 규칙(프롬프트 · 훅의 문자열 검사)이 아니라 운영체제가 막으므로 스크립트로 감싸도 빠져나가지 못한다.
#
# 고정하는 것 (설정으로 풀지 않는다):
#   failIfUnavailable: true        샌드박스를 켜지 못하면 claude 가 돌지 않는다 — 조용히 샌드박스 없이 돌지 않게
#   allowUnsandboxedCommands: false 막힌 명령을 샌드박스 밖에서 다시 실행하는 길(dangerouslyDisableSandbox)을 닫는다
#   autoAllowBashIfSandboxed: true  샌드박스 안의 명령은 묻지 않는다 — 사람이 없는 루프다. 사용자 설정의 ask 규칙은 그대로 걸린다
#   api.anthropic.com               하네스가 바퀴마다 요금제 사용량을 읽는다(claude /usage). 막으면 사용량 멈춤이 조용히 꺼진다
#
# 빌드 · 테스트 도구가 샌드박스 안에서 돌려면 더 열어야 하는 것(현장 보고 W1 — 열지 않으면 게이트가 모두 실패했다):
#   allowLocalBinding     로컬 포트를 열고 localhost 에 붙는다(macOS). Gradle 은 시작할 때 로컬 소켓을 열어 이것 없이는
#                         "java.net.SocketException: Operation not permitted" 로 빌드가 서지 않는다. e2e 의 개발 서버도 같다.
#                         대가: 샌드박스 안의 명령이 localhost 의 다른 서비스(로컬 DB 등)에도 붙는다
#   allowUnixSockets      붙어도 되는 유닉스 소켓 경로(macOS). Docker 소켓을 주면 Testcontainers 가 돈다 — 대가가 크다:
#                         Docker 데몬은 샌드박스 밖에서 돌아, 컨테이너로 샌드박스가 막은 폴더에도 닿는다. 프리셋은 주지 않고
#                         쓸 프로젝트가 스스로 적는다. Linux · WSL2 는 경로로 가를 수 없어 allowAllUnixSockets 를 써야 한다
#   excludedCommands      샌드박스 밖에서 돌릴 명령 패턴(Claude Code 의 Bash 규칙 문법, 예: "docker compose *") — 그 명령은
#                         격리되지 않는다. 사전 점검이 목록을 보여 준다
#   envFromCommands       {변수: 명령} — loop run 이 시작할 때 샌드박스 밖에서 명령을 돌려 그 출력을 환경 변수로 넘긴다(이미
#                         값이 있으면 그대로). macOS 의 /usr/bin/java 는 샌드박스 안에서 JDK 를 찾지 못한다("Unable to locate
#                         a Java Runtime") — JAVA_HOME 을 주면 찾는다. 그래서 Java 프리셋은 JAVA_HOME 을 /usr/libexec/java_home 으로
#
# Claude 의 파일 도구(Read · Edit · Write) · MCP 서버 · 훅은 샌드박스 밖이다(Claude Code 의 범위). 그쪽은 권한 규칙이 맡는다 —
#   denyRead 는 Read 막음 규칙(permissions.deny)으로도 넘겨 파일 도구의 읽기도 막는다(sandbox_settings_json).
# 대화 세션에서 돌리는 루프(스킬)에는 걸리지 않는다 — 세션의 /sandbox 로 켠다.
#

readonly SANDBOX_HARNESS_DOMAIN="api.anthropic.com"

sandbox_enabled() { [[ "$(cfg '.loop.headless.sandbox.enabled')" == true ]]; }

# 루트와 모든 워크스페이스의 목록을 합친다 — 한 루프가 어느 폴더의 빌드든 돌린다
sandbox_lists_json() {  # → [{allowedDomains, allowWrite, denyRead}, ...]
  local name
  {
    jq -c '.loop.headless.sandbox // {}' <<<"$RESOLVED_CONFIG"
    if has_workspaces; then
      for name in "${WS_NAMES[@]}"; do ( use_workspace "$name"; jq -c '.loop.headless.sandbox // {}' <<<"$RESOLVED_CONFIG" ); done
    fi
  } | jq -sc '.'
}

sandbox_settings_json() {  # → claude --settings 에 넘길 JSON 한 줄
  load_config
  local lists env
  lists="$(sandbox_lists_json)"
  env="$(sandbox_env_json "$lists")"
  jq -c --arg api "$SANDBOX_HARNESS_DOMAIN" --argjson env "$env" '
    def list($key): [.[] | (.[$key] // [])[]] | unique;
    def flag($key): any(.[]; .[$key] == true);
    def some($v; $obj): if ($v | length) > 0 then $obj else {} end;
    # denyRead 는 셸 명령만 막는다. 파일 도구(Read)는 샌드박스 밖이라 같은 목록을 권한 막음 규칙으로도 넘긴다 — 막음 규칙은
    #   권한 모드와 상관없이 걸린다(auto · bypassPermissions 에서도). 지금은 acceptEdits 가 작업 폴더 밖 읽기를 물어 headless 에서
    #   거부되는 것에 기대지만, 사용자가 루프 인자의 모드를 바꾸면 그 보호가 사라진다(docs/research/sandbox-mitigations/S02).
    #   규칙의 경로 문법(docs: permissions): ~/x 는 홈, //x 는 절대 경로, ./x 는 지금 폴더. 폴더를 가리키면 그 안의 파일도 막힌다.
    def read_rule: if startswith("~/") or startswith("./") then "Read(\(.))"
                   elif startswith("/") then "Read(/\(.))"
                   else "Read(./\(.))" end;
    {sandbox: ({
      enabled: true, failIfUnavailable: true, allowUnsandboxedCommands: false, autoAllowBashIfSandboxed: true,
      network: ({allowedDomains: (list("allowedDomains") + [$api] | unique)}
        + (if flag("allowLocalBinding") then {allowLocalBinding: true} else {} end)
        + some(list("allowUnixSockets"); {allowUnixSockets: list("allowUnixSockets")})
        + (if flag("allowAllUnixSockets") then {allowAllUnixSockets: true} else {} end)
        + some(list("allowMachLookup"); {allowMachLookup: list("allowMachLookup")})),
      filesystem: ({allowWrite: list("allowWrite")} + some(list("denyRead"); {denyRead: list("denyRead")}))
    } + some(list("excludedCommands"); {excludedCommands: list("excludedCommands")}))}
    + some(list("denyRead"); {permissions: {deny: (list("denyRead") | map(read_rule))}})
    + some($env; {env: $env})' <<<"$lists"
}

# envFromCommands 를 샌드박스 밖(지금 셸)에서 돌려 {변수: 값} 으로. 이미 환경에 값이 있거나 명령이 빈 출력이면 넣지 않는다.
#   명령은 프로젝트 설정 · 프리셋이 적은 것이다(빌드 명령과 같은 출처). 10초 안에 끝나지 않으면 건너뛴다.
sandbox_env_json() {  # sandbox_env_json <목록 JSON> → {변수: 값}
  local name command value env='{}'
  while IFS=$'\t' read -r name command; do
    [[ -n "$name" && -n "$command" ]] || continue
    [[ "$name" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue
    [[ -n "${!name:-}" ]] && continue
    value="$(with_timeout 10 bash -c "$command" 2>/dev/null | awk 'NR == 1' || true)"
    [[ -n "$value" ]] && env="$(jq -c --arg n "$name" --arg v "$value" '. + {($n): $v}' <<<"$env")"
  done < <(jq -r '[.[] | (.envFromCommands // {}) | to_entries[]] | unique_by(.key) | .[] | "\(.key)\t\(.value)"' <<<"$1")
  printf '%s\n' "$env"
}

# 이번 실행에서 샌드박스가 막은 것 — loop run 이 세션이 끝난 뒤 본 세션 · 워커의 대화 기록에서 읽는다(모델 호출 없음).
#   왜: 막힌 것은 한 도구 결과 안에만 남아, 루프가 끝난 뒤 사람이 허용 목록을 고칠 근거가 없었다(T8 은 사람이 오류를 읽어 찾았다).
#   어디에 남나(연구 sandbox-mitigations S03, 이 기계의 샌드박스 세션 기록에서 확인):
#     - 막힌 통신: Bash 결과 끝의 <sandbox_violations> 블록 — "deny network-outbound registry.npmjs.org:443 (user denied)".
#       같은 블록에 파일 동작(deny file-write-create <경로>)이 올 수도 있어 동작 이름으로 가른다.
#     - 막힌 쓰기: 블록 없이 명령의 오류 출력으로만 남을 때가 있다 — 도구마다 문구가 달라 아는 모양만 센다:
#       zsh "operation not permitted: <경로>" · BSD "touch: <경로>: Operation not permitted" · node "EPERM: operation not permitted, open '<경로>'"
#       · Linux bubblewrap 의 읽기 전용 "'<경로>': Read-only file system" · node "EROFS: read-only file system, open '<경로>'".
#       샌드박스가 아닌 까닭(SIP 등)으로 난 같은 문구도 섞일 수 있다 — 보고서는 "샌드박스 탓일 수 있는" 으로 적는다.
#   하네스는 무엇도 열지 않는다. 막힌 것이 유출 시도일 수도 있다 — 열지는 사람이 정한다(T2 와 같은 원칙).
#   홈 경로는 ~ 로 줄인다(보고서에 개인 경로를 남기지 않는다).
sandbox_violations_json() {  # sandbox_violations_json <결과 파일> → {available, network:[{target, count}], files:[{path, how, count}]}
  local sid host files=()
  sid="$(jq -r 'if type == "object" then .session_id // "" else "" end' "$1" 2>/dev/null || true)"
  [[ -n "$sid" ]] || { jq -cn '{available: false, reason: "결과 JSON 에 session_id 가 없다"}'; return 0; }
  host="$(session_transcript "$sid")"
  [[ -n "$host" ]] || { jq -cn --arg s "$sid" '{available: false, session: $s, reason: "대화 기록을 찾지 못했다"}'; return 0; }
  while IFS= read -r f; do files+=("$f"); done < <(session_worker_files "$host")
  jq -cnR --arg sid "$sid" --arg home "$HOME" '
    def tilde: if $home != "" and startswith($home + "/") then "~" + .[($home | length):] else . end;
    [inputs | fromjson? | select(type == "object")] as $lines
    # Bash 결과만 본다 — Read 로 이 블록이 적힌 문서를 읽은 결과를 세지 않게(도구 이름은 assistant 쪽 tool_use 에 있다)
    | [$lines[] | select(.type == "assistant") | .message.content | if type == "array" then .[] else empty end
       | select(type == "object" and .type == "tool_use" and .name == "Bash") | .id] as $bash
    | [$lines[] | select(.type == "user") | .message.content
     | if type == "array" then .[] else empty end
     | select(type == "object" and .type == "tool_result" and ((.tool_use_id // "") as $id | $bash | index($id) != null)) | .content
     | if type == "array" then map(.text? // "" | strings) | join("\n") elif type == "string" then . else "" end] as $texts
    | [$texts[] | [scan("<sandbox_violations>\n?([\\s\\S]*?)</sandbox_violations>")[0]] | .[] | split("\n")[]
       | capture("^deny (?<op>[a-z*-]+) (?<target>[^ ]+)")] as $blocks
    | [$texts[] | (
         [scan("operation not permitted: ([^\\s:]+)")[0]],
         [scan("(?m)^[A-Za-z0-9_.-]+: ([/~][^:\\n]*): Operation not permitted")[0]],
         [scan("EPERM: operation not permitted, [a-z]+ \u0027([^\u0027]+)\u0027")[0]],
         [scan("\u0027(/[^\u0027]+)\u0027: Read-only file system")[0]],
         [scan("EROFS: read-only file system, [a-z]+ \u0027([^\u0027]+)\u0027")[0]]
       ) | .[] | {path: tilde, how: "오류 출력"}] as $stderr
    | {available: true, session: $sid,
       network: ([$blocks[] | select(.op | startswith("network")) | .target] | group_by(.) | map({target: .[0], count: length}) | sort_by(-.count, .target)),
       files: (([$blocks[] | select(.op | startswith("file")) | {path: (.target | tilde), how: .op}] + $stderr)
               | group_by(.path) | map({path: .[0].path, how: (map(.how) | unique | join(" · ")), count: length}) | sort_by(-.count, .path))}' \
    "$host" ${files[@]+"${files[@]}"}
}

# loop run 이 끝에 한 줄로 알린다 — 막힌 것이 없으면 빈 출력
sandbox_violations_line() {  # sandbox_violations_line <sandbox_violations_json 출력>
  jq -r 'select(.available == true and ((.network | length) + (.files | length)) > 0)
    | "샌드박스가 막은 것 — "
      + ([(if (.network | length) > 0 then "통신 " + (.network[0:3] | map("\(.target) ×\(.count)") | join(" · ")) else empty end),
          (if (.files | length) > 0 then "쓰기 " + (.files[0:3] | map("\(.path) ×\(.count)") | join(" · ")) else empty end)] | join(" / "))
      + ". 필요한 것이면 loop.headless.sandbox.allowedDomains · allowWrite 에 적는다 — 열기 전에 왜 필요한지 본다(보고서의 \"샌드박스에 막힌 것\")"' <<<"$1" 2>/dev/null || true
}

# 이 기계에서 효과가 없는 설정 — 사전 점검이 한 줄씩 알린다(막지 않는다)
sandbox_platform_notes() {  # sandbox_platform_notes <설정 JSON>
  case "$(uname -s)" in
    Linux)
      jq -r '.sandbox.network
        | (if .allowLocalBinding then "allowLocalBinding 은 Linux · WSL2 에서 효과가 없다 — 명령마다 localhost 가 따로다. 다른 명령이 띄운 서버에 붙어야 하면 그 명령을 excludedCommands 로 뺀다" else empty end),
          (if (((.allowUnixSockets // []) | length) > 0) and ((.allowAllUnixSockets // false) | not) then "allowUnixSockets 는 Linux · WSL2 에서 쓰이지 않는다 — 소켓이 필요하면 allowAllUnixSockets(모든 소켓)를 켠다" else empty end),
          (if ((.allowMachLookup // []) | length) > 0 then "allowMachLookup 은 macOS 에서만 쓰인다 — Linux · WSL2 에는 Mach 서비스가 없다" else empty end)' <<<"$1" ;;
    Darwin)
      # macOS 샌드박스(Seatbelt)는 Mach 서비스 등록(mach-register)을 허용하는 설정이 없다. Chromium 은 시작할 때 자기 서비스를
      #   등록해서(bootstrap_check_in) 뜨지 못한다 — allowMachLookup 을 모두 열어도 같다. 단일 프로세스 모드는 뜨지만 컨텍스트를
      #   하나만 만들 수 있어 Playwright Test(시험마다 새 컨텍스트)와 맞지 않는다(현장 보고 Z8 · 트러블슈팅 T13, 실측).
      #   그래서 브라우저만 샌드박스 밖 좁힌 프로필로 띄운다(lib/sandbox_browser.sh). 쓸 수 없을 때만 예전 안내를 낸다.
      project_has_playwright_config || return 0
      local why=""
      if ! browser_server_allowed; then why="loop.headless.sandbox.browserServer 가 false"
      else why="$(browser_server_problem)"; fi
      if [[ -z "$why" ]]; then
        echo "Playwright 브라우저는 샌드박스 밖 브라우저 서버(playwright-core $(browser_server_version))로 띄운다 — 통신 localhost 만 · 쓰기 사용자 임시 폴더만 · denyRead 그대로. 시험은 PW_TEST_CONNECT_WS_ENDPOINT 로 붙고, 시험 코드 · 개발 서버는 샌드박스 안이다. 브라우저가 바깥 주소(CDN 글꼴 등)는 불러오지 못한다"
      else
        echo "macOS 샌드박스 안에서는 Playwright 의 Chromium 이 뜨지 않는다(Mach 서비스 등록 거부 — Claude Code 샌드박스 설정으로 풀 수 없다). 브라우저 서버를 쓸 수 없다: $why. acceptance 에 Playwright e2e 가 있는 기능은 게이트에서 실패한다 — 그런 기능이 남았으면 고치거나 샌드박스를 끄고 돌린다. 검증자의 화면 확인(Playwright MCP)은 샌드박스 밖이라 그대로 된다"
      fi ;;
  esac
  return 0
}

# 저장소에 Playwright 시험 설정이 있는가 (깊이 3, node_modules 제외) — 출력을 받은 뒤 본다(T11)
project_has_playwright_config() {
  [[ -n "$(find "$PROJECT_ROOT" -maxdepth 3 -name 'playwright.config.*' -not -path '*/node_modules/*' -print 2>/dev/null)" ]]
}

# 패키지가 있어도 샌드박스가 돌지 못할 수 있다 — bubblewrap 을 돌리고, 그 안에서 user namespace 를 한 겹 더 만들어 본다
#   (1초 안팎, 모델 호출 없음). 못 하면 한 줄.
#   왜 한 겹 더: Claude Code 샌드박스(sandbox-runtime)의 seccomp 층이 bubblewrap 안에서 user namespace 를 하나 더 만든다.
#   맨 Ubuntu 24.04(GitHub Actions 러너, bubblewrap 0.11.1)에서 바깥 bwrap 은 됐는데 sandbox-runtime 이
#   "nested userns is capability-restricted" 로 실패했다. 상태 넷에서 "안쪽 한 겹" 탐침의 성패가 sandbox-runtime 과 같았다(T35):
#     그대로 실패 · sysctl 만 0 실패 · sysctl 0 + bwrap-userns-restrict 프로필 내림 됨 · sysctl 1 + 프로필 내림 바깥부터 실패.
#   그래서 sandbox-runtime README 의 "sysctl 을 끈다" 만으로는 모자란다 — Ubuntu 가 bwrap 에 붙인 AppArmor 프로필이 bwrap 의
#   자식(unpriv_bwrap)에서 권한을 뺀다. 둘 다 시스템 보안 설정이라 하네스는 바꾸지 않는다 — 고칠 길과 대가만 알린다.
#   예전(0.3.32 처음)에는 바깥 bwrap 만 돌려 봐서 이 기계를 지나쳤다 — 모델을 부른 뒤 claude 의 failIfUnavailable 에서야 멈춘다.
#   권한 없는 컨테이너는 바깥 bwrap 부터 못 돈다. 시험 틈: HARNESS_USERNS_SYSCTL · HARNESS_BWRAP_PROFILE(AppArmor 설정 · 프로필 경로).
sandbox_bwrap_problem() {
  local out inner sysctl="${HARNESS_USERNS_SYSCTL:-/proc/sys/kernel/apparmor_restrict_unprivileged_userns}"
  local profile="${HARNESS_BWRAP_PROFILE:-/etc/apparmor.d/bwrap-userns-restrict}"
  if ! out="$(with_timeout 10 bwrap --ro-bind / / --dev /dev --proc /proc --unshare-all true 2>&1)"; then
    out="$(printf '%s' "$out" | awk 'NF { print; exit }')"
    if [[ "$(cat "$sysctl" 2>/dev/null)" == 1 ]]; then
      echo "bubblewrap 이 돌지 못한다(${out:-종료 코드만}) — AppArmor 가 권한 없는 user namespace 를 막는다(kernel.apparmor_restrict_unprivileged_userns=1). $(sandbox_userns_fix "$sysctl" "$profile")"
    else
      echo "bubblewrap 이 돌지 못한다(${out:-종료 코드만}) — 권한 없는 컨테이너 안이면 namespace 를 만들 수 없다. 컨테이너를 --privileged 로 띄우거나 호스트(또는 WSL2)에서 돌린다"
    fi
    return 0
  fi
  command -v unshare >/dev/null 2>&1 || return 0   # 안쪽 탐침 도구가 없으면 바깥만 본다
  inner="$(with_timeout 10 bwrap --ro-bind / / --dev /dev --proc /proc --unshare-all -- unshare -Ur true 2>&1)" && return 0
  inner="$(printf '%s' "$inner" | awk 'NF { print; exit }')"
  echo "bubblewrap 안에서 user namespace 를 한 겹 더 만들지 못한다(${inner:-종료 코드만}) — Claude Code 샌드박스의 seccomp 층이 그것을 쓴다(실측: 이 상태에서 sandbox-runtime 이 \"nested userns is capability-restricted\" 로 실패했다). $(sandbox_userns_fix "$sysctl" "$profile")"
}

# 고칠 길 — 이 기계에 있는 것만 적는다. 둘 다 시스템 보안 설정이라 대가를 함께 적는다(T35 의 실측: 둘 다 해야 돌았다)
sandbox_userns_fix() {  # sandbox_userns_fix <sysctl 파일> <bwrap 프로필>
  local steps=()
  [[ "$(cat "$1" 2>/dev/null)" == 1 ]] && steps+=("sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0")
  [[ -f "$2" ]] && steps+=("sudo apparmor_parser -R $2")
  if [[ ${#steps[@]} -eq 0 ]]; then
    echo "이 기계의 AppArmor 설정이나 user namespace 정책을 확인한다. 하네스는 시스템 설정을 바꾸지 않는다"
  else
    local joined; joined="$(printf '%s · ' "${steps[@]}")"
    echo "돌게 하려면: ${joined% · }(재부팅 뒤에도 두려면 /etc/sysctl.d 와 /etc/apparmor.d/disable 에). Ubuntu 가 권한 없는 user namespace 악용을 막으려고 켠 설정이라 끄면 그 보호가 약해진다 — 사람이 정한다. 하네스는 시스템 설정을 바꾸지 않는다"
  fi
}

# 이 기계에서 샌드박스를 켤 수 있는가 — 안 되면 한 줄 (되면 빈 출력)
sandbox_platform_problem() {
  local missing=()
  case "$(uname -s)" in
    Darwin)
      # HARNESS_SANDBOX_EXEC: 시험용 틈 — macOS 인 척하는 시험(fake_platform Darwin)이 Linux CI 에서도 설정 전달을 보게 한다.
      #   Claude Code 는 /usr/bin/sandbox-exec 를 부른다. 실제 macOS 에서는 늘 거기 있어 기본값을 바꾸지 않는다.
      [[ -x "${HARNESS_SANDBOX_EXEC:-/usr/bin/sandbox-exec}" ]] || echo "macOS 에 sandbox-exec 가 없다 — 샌드박스를 켤 수 없다" ;;
    Linux)
      # WSL1 은 uname -s 가 Linux 라 패키지만 보면 지나간다. 커널 이름(uname -r)이 "Microsoft" 면 WSL1 — WSL2 는 "microsoft-standard-WSL2".
      #   bubblewrap 이 돌지 않아 claude 의 failIfUnavailable 에서야 멈췄다(워크플로우 문서를 쓰며 찾음). 모델을 부르기 전에 알린다.
      case "$(uname -r 2>/dev/null)" in
        *WSL2*) ;;
        *Microsoft*) echo "WSL1 에서는 샌드박스를 켤 수 없다(bubblewrap 이 돌지 않는다) — WSL2 로 옮기거나 샌드박스를 끈다"; return 0 ;;
      esac
      command -v bwrap >/dev/null 2>&1 || missing+=(bubblewrap)
      command -v socat >/dev/null 2>&1 || missing+=(socat)
      [[ ${#missing[@]} -eq 0 ]] || { echo "샌드박스에 필요한 패키지가 없다: ${missing[*]} — sudo apt-get install bubblewrap socat (WSL1 은 안 된다, WSL2 를 쓴다)"; return 0; }
      sandbox_bwrap_problem ;;
    *)
      echo "이 OS($(uname -s))에서는 샌드박스를 켤 수 없다 — macOS · Linux · WSL2 에서 돌린다" ;;
  esac
  return 0
}

source "$HARNESS_HOME/lib/sandbox_browser.sh"
