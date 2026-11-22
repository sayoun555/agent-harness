#!/usr/bin/env bash
#
# harness ci — CI 백스톱 한 번에: 전체 check → compile → format → test.
#   로컬 훅을 --no-verify 로 건너뛰어도 여기서 다시 잡힌다.
#   워크스페이스가 있으면 루트 다음에 워크스페이스마다 compile → format → test 를 그 폴더에서 돌린다.
#   폴더가 아직 없는 워크스페이스는 건너뛴다(만들기 전의 앱 · 모듈).
#   빌드 파일(build.requiresFiles)이 아직 없으면 그 폴더의 compile → format → test 를 건너뛴다.
#   설정이 없거나 빌드 파일이 없어 건너뛴 단계가 있으면 마지막 줄이 "통과" 가 아니다 — 돈 단계만 통과한 것이다(현장 보고 P1).
#   HARNESS_STRICT=1 이면 건너뛴 단계를 실패로 친다.
#
set -euo pipefail
source "$HARNESS_HOME/lib/common.sh"
require_commands git jq
project_is_plugged_in || die "$EXIT_CONFIG" "이 프로젝트에 하네스가 없다 (harness init)"
cd "$PROJECT_ROOT"

SKIPPED=()   # 설정이 없거나 빌드 파일이 아직 없어 돌지 않은 단계

stage_label() { if [[ "$2" == "$ROOT_WORKSPACE" ]]; then echo "$1"; else echo "$1($2)"; fi; }   # stage_label <단계> <이름|->

run_stage() {  # run_stage <단계> <이름|-> <build 키>
  local label command
  label="$(stage_label "$1" "$2")"
  command="$(workspace_build_command "$2" "$3")"
  [[ -z "$command" ]] && { echo "⏭️  $label: 설정 없음 (.build.$3)"; SKIPPED+=("$label"); return 0; }
  echo "▶ $label: $command"
  bash -c "$command"
}

run_stages() {  # run_stages <이름|-> — compile → format → test
  local waiting stage
  waiting="$(build_files_waiting "$1" | awk 'NR > 1 { printf ", " } { printf "%s", $0 }')"
  if [[ -n "$waiting" ]]; then
    echo "⏭️  $(stage_label build "$1"): 빌드 파일이 아직 없다($waiting) — compile · format · test 를 건너뛴다 (build.requiresFiles)"
    for stage in compile format test; do SKIPPED+=("$(stage_label "$stage" "$1")"); done
    return 0
  fi
  run_stage compile "$1" compileCommand
  run_stage format "$1" formatCheckCommand
  run_stage test "$1" testCommand
}

bash "$HARNESS_HOME/commands/check.sh" --all
run_stages "$ROOT_WORKSPACE"
if has_workspaces; then
  for name in "${WS_NAMES[@]}"; do
    workspace_dir_exists "$name" || { echo "⏭️  $name: 폴더가 아직 없다 ($(workspace_label "$name"))"; continue; }
    prepare_workspaces "$name"
    run_stages "$name"
  done
fi
if [[ ${#SKIPPED[@]} -eq 0 ]]; then
  echo "✅ harness ci 통과"
  exit 0
fi
skipped="$(printf '%s\n' "${SKIPPED[@]}" | awk 'NR > 1 { printf " · " } { printf "%s", $0 }')"
if [[ "${HARNESS_STRICT:-0}" == "1" ]]; then
  echo "⛔ harness ci: 건너뛴 단계 ${#SKIPPED[@]}개($skipped) — HARNESS_STRICT=1 이라 실패"
  exit "$EXIT_GATE_FAILED"
fi
echo "⚠️ harness ci: 건너뛴 단계 ${#SKIPPED[@]}개($skipped) — 통과가 아니다. 돈 단계만 통과했다 (HARNESS_STRICT=1 이면 실패로 친다)"
