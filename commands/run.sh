#!/usr/bin/env bash
#
# harness run ID [--workspace 이름] [--json] — 실행 렌즈를 한 번 돌린다 (설치 → 실행 → 화면 캡처 → 로그 → 정리).
#   --workspace 면 그 워크스페이스의 runtime 을 그 폴더에서 돌린다 (결과는 .harness/runs/<ID>/<시각>-<이름>/ · 원장 lastRuns).
#   runtime.enabled 가 true 면 feature verify 의 마지막 게이트로도 돈다.
#   결과는 .harness/runs/<ID>/<시각>/ 에 남고, 검증 컨텍스트에 스크린샷 경로와 로그가 들어간다.
#
set -euo pipefail
source "$HARNESS_HOME/lib/common.sh"
source "$HARNESS_HOME/lib/cli.sh"
source "$HARNESS_HOME/lib/features.sh"
source "$HARNESS_HOME/lib/runtime.sh"
require_commands jq
project_is_plugged_in || die "$EXIT_CONFIG" "이 프로젝트에 하네스가 없다 (harness init)"
cd "$PROJECT_ROOT"

id="${1:-}"; shift || true
[[ -n "$id" ]] || die "$EXIT_USAGE" "사용: harness run ID [--workspace 이름] [--json]"
require_features_file; require_feature "$id"
workspace="$(flag_value --workspace "$@")"
workspace="${workspace:-$ROOT_WORKSPACE}"
[[ "$workspace" == "$ROOT_WORKSPACE" ]] || { has_workspaces && find_workspace "$workspace"; } \
  || die "$EXIT_USAGE" "그런 워크스페이스가 없다: $workspace (있는 것: $(workspace_names_text))"
( use_workspace "$workspace"; runtime_enabled ) || info "ℹ️ runtime.enabled 가 false 다 — 수동으로 한 번 돌린다"

code=0
run_runtime_lens "$id" "$(date -u +%Y%m%dT%H%M%SZ)" "$workspace" || code=$?
emit "$(json_mode_of "$@")" \
  "$(jq -cn --arg dir "${RUNTIME_DIR#"$PROJECT_ROOT"/}" --argjson ok "$([[ $code -eq 0 ]] && echo true || echo false)" --arg f "$RUNTIME_FAILED_STEP" --arg ws "$workspace" \
     '{ok: $ok, dir: $dir, failedStep: $f} + (if $ws == "-" then {} else {workspace: $ws} end)')" \
  "$([[ $code -eq 0 ]] && echo "✅ run $id: 실행 확인 → ${RUNTIME_DIR#"$PROJECT_ROOT"/}" || echo "⛔ run $id: $RUNTIME_FAILED_STEP 실패 → ${RUNTIME_DIR#"$PROJECT_ROOT"/}")"
exit "$([[ $code -eq 0 ]] && echo 0 || echo "$EXIT_GATE_FAILED")"
