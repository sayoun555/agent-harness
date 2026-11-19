#!/usr/bin/env bash
#
# harness rm 경로... — 파일 · 폴더를 지운다. 그 자리에서 없애지 않고 .harness/runs/removed/<시각>/ 로 옮긴다.
#
#   사용자 설정이 rm · git clean · find -delete 를 사람에게 묻게 해 두면, 사람이 없는 루프의 구현자는 파일을 지울 수 없다
#   (Claude Code 는 deny → ask → allow 순으로 보고, 프로젝트의 허용으로는 그 ask 를 풀지 못한다 — 현장 보고 L2).
#   이 명령은 지운 것을 옮겨 두므로 언제든 되살린다. 그 안전장치가 지키려는 것(되살릴 수 없는 삭제)은 그대로 지킨다.
#   프로젝트 밖 · .git · .harness 아래 · 없는 경로는 지우지 않는다. 하나라도 그러면 아무것도 옮기지 않는다.
#   되살리기: mv .harness/runs/removed/<시각>/<경로> <경로>
#   테스트 파일을 지우면 테스트 약화 감시(test-guard)가 게이트에서 그대로 잡는다.
#
set -euo pipefail
source "$HARNESS_HOME/lib/common.sh"
source "$HARNESS_HOME/lib/cli.sh"
source "$HARNESS_HOME/lib/trace.sh"
require_commands jq
project_is_plugged_in || die "$EXIT_CONFIG" "이 프로젝트에 하네스가 없다 (harness init)"
cd "$PROJECT_ROOT"

readonly REMOVED_DIR=".harness/runs/removed"   # runs/ 는 gitignore — 옮긴 것이 변경으로 잡히지 않는다

# 지울 경로를 프로젝트 기준 상대 경로로 (안 되는 경로면 멈춘다). ../ 와 심볼릭 링크 폴더를 풀어 본다.
removable_path() {  # removable_path <경로> → 상대 경로
  local path="$1" absolute root relative
  [[ "$path" == /* || "$path" =~ ^[A-Za-z]:[\\/] ]] || path="$PROJECT_ROOT/${path#./}"
  path="${path%/}"
  [[ -e "$path" || -L "$path" ]] || die "$EXIT_USAGE" "없는 경로다: $1"
  absolute="$(canonical_path "$path")"
  root="$(canonical_path "$PROJECT_ROOT")"
  [[ "$absolute" == "$root/"* ]] || die "$EXIT_USAGE" "프로젝트 밖 경로는 지우지 않는다: $1"
  relative="${absolute#"$root"/}"
  case "$relative" in
    .git|.git/*|.harness|.harness/*) die "$EXIT_USAGE" "하네스 · git 이 관리하는 경로는 지우지 않는다: $1" ;;
  esac
  printf '%s\n' "$relative"
}

[[ $# -gt 0 ]] || die "$EXIT_USAGE" "사용: harness rm 경로... (옮겨 둔다 — 되살리기: mv $REMOVED_DIR/<시각>/<경로> <경로>)"
paths=()
for arg in "$@"; do paths+=("$(removable_path "$arg")"); done   # 먼저 모두 확인한다

destination="$REMOVED_DIR/$(date -u +%Y%m%dT%H%M%SZ)-$$"   # 같은 초에 두 번 지워도 겹치지 않게
for path in "${paths[@]}"; do
  mkdir -p "$destination/$(dirname "$path")"
  mv -- "$path" "$destination/$path"
done
trace_add rm "$(printf '%s\n' "${paths[@]}" | lines_to_json | jq -c --arg to "$destination" '{paths: ., to: $to}')"
echo "🗑️ rm: ${paths[*]} → $destination/ (되살리기: mv $destination/<경로> <경로>)"
