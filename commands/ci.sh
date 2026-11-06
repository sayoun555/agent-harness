#!/usr/bin/env bash
#
# harness ci — CI 백스톱 한 번에: 전체 check → compile → format → test.
#   로컬 훅을 --no-verify 로 건너뛰어도 여기서 다시 잡힌다.
#   워크스페이스가 있으면 루트 다음에 워크스페이스마다 compile → format → test 를 그 폴더에서 돌린다.
#   폴더가 아직 없는 워크스페이스는 건너뛴다(만들기 전의 앱 · 모듈).
#
set -euo pipefail
source "$HARNESS_HOME/lib/common.sh"
require_commands git jq
project_is_plugged_in || die "$EXIT_CONFIG" "이 프로젝트에 하네스가 없다 (harness init)"
cd "$PROJECT_ROOT"

run_configured() {  # run_configured <label> <jq-path>
  local command
  command="$(cfg "$2")"
  [[ -z "$command" ]] && { echo "⏭️  $1: 설정 없음 ($2)"; return 0; }
  echo "▶ $1: $command"
  bash -c "$command"
}

run_workspace_configured() {  # run_workspace_configured <label> <워크스페이스> <build 키>
  local command
  command="$(workspace_build_command "$2" "$3")"
  [[ -z "$command" ]] && { echo "⏭️  $1($2): 설정 없음 (.build.$3)"; return 0; }
  echo "▶ $1($2): $command"
  bash -c "$command"
}

bash "$HARNESS_HOME/commands/check.sh" --all
run_configured compile '.build.compileCommand'
run_configured format '.build.formatCheckCommand'
run_configured test '.build.testCommand'
if has_workspaces; then
  for name in "${WS_NAMES[@]}"; do
    workspace_dir_exists "$name" || { echo "⏭️  $name: 폴더가 아직 없다 ($(workspace_label "$name"))"; continue; }
    prepare_workspaces "$name"
    run_workspace_configured compile "$name" compileCommand
    run_workspace_configured format "$name" formatCheckCommand
    run_workspace_configured test "$name" testCommand
  done
fi
echo "✅ harness ci 통과"
