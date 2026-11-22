#!/usr/bin/env bash
#
# harness config [-r] [--workspace 이름 | --for 경로] [jq-경로] — defaults → preset → project.json 을 병합한 최종 설정.
#   예: harness config .build      harness config -r .build.compileCommand      (점 없이 build · build.testCommand 로 써도 된다)
#   --workspace 면 그 워크스페이스의 설정, --for 면 그 파일이 따르는 설정(가장 긴 dir 접두사, 없으면 루트).
#   예: harness config --workspace server .build      harness config --for frontend/src/app/page.tsx -r .source.extensions
#
set -euo pipefail
source "$HARNESS_HOME/lib/common.sh"
require_commands jq
project_is_plugged_in || die "$EXIT_CONFIG" "이 프로젝트에 하네스가 없다 (harness init)"

JQ_FLAGS=()
WORKSPACE=""
FOR_PATH=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -r)          JQ_FLAGS+=(-r); shift ;;
    --workspace) [[ -n "${2:-}" ]] || die "$EXIT_USAGE" "사용: harness config --workspace 이름 [jq-경로]"; WORKSPACE="$2"; shift 2 ;;
    --for)       [[ -n "${2:-}" ]] || die "$EXIT_USAGE" "사용: harness config --for 경로 [jq-경로]"; FOR_PATH="$2"; shift 2 ;;
    *)           break ;;
  esac
done
load_config
if [[ -n "$FOR_PATH" ]]; then
  FOR_PATH="${FOR_PATH#"$PROJECT_ROOT"/}"
  WORKSPACE="$(workspace_for_path "$FOR_PATH")"
fi
if [[ -n "$WORKSPACE" && "$WORKSPACE" != "$ROOT_WORKSPACE" ]]; then
  find_workspace "$WORKSPACE" || die "$EXIT_USAGE" "그런 워크스페이스가 없다: $WORKSPACE (있는 것: $(workspace_names_text))"
  use_workspace "$WORKSPACE"
fi
path="${1:-.}"
[[ "$path" =~ ^[A-Za-z_][A-Za-z0-9_.]*$ ]] && path=".$path"   # 이름만 쓴 경로(build)는 jq 경로(.build)로 — jq 는 함수 호출로 읽고 오류를 낸다
jq ${JQ_FLAGS[@]+"${JQ_FLAGS[@]}"} "$path" <<<"$RESOLVED_CONFIG"
