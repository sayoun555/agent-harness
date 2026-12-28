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
# Claude 의 파일 도구(Read · Edit · Write) · MCP 서버 · 훅은 샌드박스 밖이다(Claude Code 의 범위). 그쪽은 권한 규칙이 맡는다.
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
    {sandbox: ({
      enabled: true, failIfUnavailable: true, allowUnsandboxedCommands: false, autoAllowBashIfSandboxed: true,
      network: ({allowedDomains: (list("allowedDomains") + [$api] | unique)}
        + (if flag("allowLocalBinding") then {allowLocalBinding: true} else {} end)
        + some(list("allowUnixSockets"); {allowUnixSockets: list("allowUnixSockets")})
        + (if flag("allowAllUnixSockets") then {allowAllUnixSockets: true} else {} end)
        + some(list("allowMachLookup"); {allowMachLookup: list("allowMachLookup")})),
      filesystem: ({allowWrite: list("allowWrite")} + some(list("denyRead"); {denyRead: list("denyRead")}))
    } + some(list("excludedCommands"); {excludedCommands: list("excludedCommands")}))}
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
      #   하나만 만들 수 있어 Playwright Test(시험마다 새 컨텍스트)와 맞지 않는다(현장 보고 Z8 · 트러블슈팅 T13, 실측)
      project_has_playwright_config \
        && echo "macOS 샌드박스 안에서는 Playwright 의 Chromium 이 뜨지 않는다(Mach 서비스 등록 거부 — Claude Code 샌드박스 설정으로 풀 수 없다). acceptance 에 Playwright e2e 가 있는 기능은 게이트에서 실패한다 — 그런 기능이 남았으면 샌드박스를 끄고 돌린다. 검증자의 화면 확인(Playwright MCP)은 샌드박스 밖이라 그대로 된다" ;;
  esac
  return 0
}

# 저장소에 Playwright 시험 설정이 있는가 (깊이 3, node_modules 제외) — 출력을 받은 뒤 본다(T11)
project_has_playwright_config() {
  [[ -n "$(find "$PROJECT_ROOT" -maxdepth 3 -name 'playwright.config.*' -not -path '*/node_modules/*' -print 2>/dev/null)" ]]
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
      [[ ${#missing[@]} -eq 0 ]] || echo "샌드박스에 필요한 패키지가 없다: ${missing[*]} — sudo apt-get install bubblewrap socat (WSL1 은 안 된다, WSL2 를 쓴다)" ;;
    *)
      echo "이 OS($(uname -s))에서는 샌드박스를 켤 수 없다 — macOS · Linux · WSL2 에서 돌린다" ;;
  esac
  return 0
}
