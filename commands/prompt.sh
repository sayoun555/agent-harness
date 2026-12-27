#!/usr/bin/env bash
#
# harness prompt — 구현자·검증자 표준 프롬프트.
#   implement ID [--mode sequential|isolated|shared] [--json]   읽기만 한다. 구현을 시작할 때는 feature start (진행 중 표시)
#   review ID [--mode standalone|loop] [--json]   loop 면 검증자가 직접 제출하지 않는다(루프가 제출)
#   review --batch [--mode standalone|loop] [--json]   경량 · 단독 모드: 검토 전으로 기록된 기능 전부를 검증자 하나가 본다
#   solo [--limit N] [--json]   단독 모드: 구현자 하나가 기능 여럿을 차례로 하는 세션 지시(절차 · 규칙 · 기준 한 번)
#   test-owner ID [--json]   인수 시험 이의(disputed)를 구현하지 않은 시험 주인이 판정하는 지시(docs/design/acceptance-disputes.md)
#   plan [--json]   계획 — 결정 닫기: 명세 전체를 보는 계획이 열린 겉 동작을 닫는 규칙(docs/design/plan-decisions.md). 원장이 없어도 된다
#
#   루프·스킬·사람이 모두 이 명령에서 같은 프롬프트를 받는다. 에이전트가 직접 실행해 받아 간다.
#   기능 · 설계 문서 · 사람 결정 · 직전 실패 사유 · 품질 기준(공통 + 스택 + .harness/criteria/)이 자동으로 들어간다.
#
set -euo pipefail
source "$HARNESS_HOME/lib/common.sh"
source "$HARNESS_HOME/lib/cli.sh"
source "$HARNESS_HOME/lib/features.sh"
source "$HARNESS_HOME/lib/changes.sh"
source "$HARNESS_HOME/lib/trace.sh"
source "$HARNESS_HOME/lib/criteria.sh"
source "$HARNESS_HOME/lib/prompts.sh"
require_commands jq
project_is_plugged_in || die "$EXIT_CONFIG" "이 프로젝트에 하네스가 없다 (harness init)"
cd "$PROJECT_ROOT"
load_config

role="${1:-}"; id="${2:-}"
if [[ "$role" == plan ]]; then shift; emit_plan_prompt "$@"; exit 0; fi
if [[ "$role" == review && "$id" == --batch ]]; then shift 2; require_features_file; emit_batch_review_prompt "$@"; exit 0; fi
if [[ "$role" == solo ]]; then shift; require_features_file; emit_solo_prompt "$@"; exit 0; fi
[[ "$role" =~ ^(implement|review|test-owner)$ && -n "$id" ]] || die "$EXIT_USAGE" "사용: harness prompt <implement|review|test-owner> ID [--mode M] [--json]  ·  harness prompt review --batch [--mode M]  ·  harness prompt solo [--limit N]  ·  harness prompt plan"
shift 2
require_features_file; require_feature "$id"
case "$role" in
  implement) emit_implement_prompt "$id" "$@" ;;
  review)    emit_review_prompt "$id" "$@" ;;
  test-owner) emit_test_owner_prompt "$id" "$@" ;;
esac
