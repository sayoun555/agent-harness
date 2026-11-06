#!/usr/bin/env bash
#
# risk.sh — 사람 승인이 필요한 위험 파일 판정. source 전용.
#   approval.riskGlobs 에 걸리는 변경 파일을 한 줄에 하나씩 출력한다. lib/changes.sh 가 필요하다.
#   워크스페이스 프로젝트면 파일마다 그 파일의 설정 글롭으로, 워크스페이스 기준 경로 → 저장소 기준 경로 순서로 맞춘다.
#

RISK_GLOBS=()
load_risk_globs() {  # 지금 설정의 approval.riskGlobs → RISK_GLOBS
  local glob
  RISK_GLOBS=()
  while IFS= read -r glob; do [[ -n "$glob" ]] && RISK_GLOBS+=("$glob"); done < <(cfg_lines '.approval.riskGlobs')
  return 0
}

risky_changed_files() {  # risky_changed_files [paths...]
  local file
  load_risk_globs
  [[ ${#RISK_GLOBS[@]} -eq 0 ]] && ! has_workspaces && return 0
  while IFS= read -r file; do
    [[ -n "$file" ]] || continue
    use_workspace_for_path "$file" && load_risk_globs
    [[ ${#RISK_GLOBS[@]} -gt 0 ]] && ws_path_matches_any "$file" "${RISK_GLOBS[@]}" && printf '%s\n' "$file"
  done < <(changed_files "$@")
  use_root_config
  return 0
}
