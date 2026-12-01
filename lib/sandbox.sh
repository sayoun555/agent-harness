#!/usr/bin/env bash
#
# sandbox.sh — 사람 없이 도는 루프(loop run)를 Claude Code 샌드박스 안에서 띄운다. source 전용.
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
  sandbox_lists_json | jq -c --arg api "$SANDBOX_HARNESS_DOMAIN" '
    def all($key): [.[] | (.[$key] // [])[]] | unique;
    {sandbox: {
      enabled: true, failIfUnavailable: true, allowUnsandboxedCommands: false, autoAllowBashIfSandboxed: true,
      network: {allowedDomains: (all("allowedDomains") + [$api] | unique)},
      filesystem: ({allowWrite: all("allowWrite")} + (all("denyRead") as $d | if ($d | length) > 0 then {denyRead: $d} else {} end))
    }}'
}

# 이 기계에서 샌드박스를 켤 수 있는가 — 안 되면 한 줄 (되면 빈 출력)
sandbox_platform_problem() {
  local missing=()
  case "$(uname -s)" in
    Darwin)
      [[ -x /usr/bin/sandbox-exec ]] || echo "macOS 에 sandbox-exec 가 없다 — 샌드박스를 켤 수 없다" ;;
    Linux)
      command -v bwrap >/dev/null 2>&1 || missing+=(bubblewrap)
      command -v socat >/dev/null 2>&1 || missing+=(socat)
      [[ ${#missing[@]} -eq 0 ]] || echo "샌드박스에 필요한 패키지가 없다: ${missing[*]} — sudo apt-get install bubblewrap socat (WSL1 은 안 된다, WSL2 를 쓴다)" ;;
    *)
      echo "이 OS($(uname -s))에서는 샌드박스를 켤 수 없다 — macOS · Linux · WSL2 에서 돌린다" ;;
  esac
  return 0
}
