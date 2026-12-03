#!/usr/bin/env bash
#
# risk.sh — 사람 승인이 필요한 위험 파일 판정. source 전용.
#   approval.riskGlobs 에 걸리는 변경 파일을 한 줄에 하나씩 출력한다. lib/changes.sh 가 필요하다.
#   워크스페이스 프로젝트면 파일마다 그 파일의 설정 글롭으로, 워크스페이스 기준 경로 → 저장소 기준 경로 순서로 맞춘다.
#

RISK_GLOBS=()
load_risk_globs() { load_globs_from '.approval.riskGlobs'; }   # 지금 설정의 approval.riskGlobs → RISK_GLOBS

load_globs_from() {  # load_globs_from <설정 경로> → RISK_GLOBS
  local glob
  RISK_GLOBS=()
  while IFS= read -r glob; do [[ -n "$glob" ]] && RISK_GLOBS+=("$glob"); done < <(cfg_lines "$1")
  return 0
}

risky_changed_files() { changed_files_matching '.approval.riskGlobs' "$@"; }   # risky_changed_files [paths...]

# 보안 대상 안전망의 파일 — review.securityGlobs(인증 · 보안 · 결제 등). 사람 승인용 riskGlobs 와 따로 둔다:
#   그쪽에는 마이그레이션처럼 되돌리기 어려울 뿐 보안과 무관한 것이 섞여 있다(docs/design/security-criteria.md)
security_changed_files() { changed_files_matching '.review.securityGlobs' "$@"; }   # security_changed_files [paths...]

# changed_files_matching <글롭 설정 경로> [paths...] → 바뀐 파일 가운데 그 글롭에 걸리는 것 (워크스페이스면 파일마다 그 설정으로)
changed_files_matching() {
  local key="$1" file; shift
  load_globs_from "$key"
  [[ ${#RISK_GLOBS[@]} -eq 0 ]] && ! has_workspaces && return 0
  while IFS= read -r file; do
    [[ -n "$file" ]] || continue
    use_workspace_for_path "$file" && load_globs_from "$key"
    [[ ${#RISK_GLOBS[@]} -gt 0 ]] && ws_path_matches_any "$file" "${RISK_GLOBS[@]}" && printf '%s\n' "$file"
  done < <(changed_files "$@")
  use_root_config
  return 0
}
