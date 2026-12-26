#!/usr/bin/env bash
#
# harness hook — 에디터 훅 어댑터 (Claude Code 플러그인 훅, Codex 어댑터가 부른다).
#   stdin 으로 훅 JSON 을 받고, stdout 으로 훅 응답 JSON 을 낸다.
#   하네스가 끼워지지 않은 프로젝트에서는 아무것도 하지 않는다.
#   어떤 경우에도 턴을 멈추게 하지 않는다. 막는 것은 원장 직접 편집과, 사람에게 묻는 원격 변경 명령이다.
#   이 둘은 설정이 깨져도 기본값으로 판정한다(아래 guard_with_fallback).
#
#   harness hook session     SessionStart — 진행 상태 + 기능 원장 요약 주입
#   harness hook pre-edit    PreToolUse(Edit|Write) — 기능 원장 직접 편집 거부
#   harness hook pre-bash    PreToolUse(Bash) — 클라우드 · 운영 DB · 배포를 바꾸는 명령은 사람에게 묻는다
#   harness hook post-edit   PostToolUse(Edit|Write) — 방금 바뀐 파일에 check
#   harness hook stop        Stop — 전체 check, 문제가 있으면 경고만
#
set -euo pipefail
source "$HARNESS_HOME/lib/common.sh"
source "$HARNESS_HOME/lib/features.sh"
source "$HARNESS_HOME/lib/shim.sh"
source "$HARNESS_HOME/lib/governing.sh"
source "$HARNESS_HOME/lib/drift.sh"
source "$HARNESS_HOME/lib/remote.sh"
source "$HARNESS_HOME/lib/sandbox.sh"
source "$HARNESS_HOME/lib/options.sh"

EVENT="${1:-}"
HOOK_INPUT="$(cat 2>/dev/null || true)"

pass_silently() { exit 0; }
project_is_plugged_in || pass_silently
command -v jq >/dev/null 2>&1 || pass_silently

edited_file() { jq -r '.tool_input.file_path // empty' <<<"$HOOK_INPUT" 2>/dev/null || true; }

relative_to_project() {
  local path root
  path="$(canonical_path "$1")"
  root="$(canonical_path "$PROJECT_ROOT/.")"; root="${root%/.}"
  [[ "$path" == "$root"/* ]] && path="${path#"$root"/}"
  printf '%s\n' "$path"
}

# ── SessionStart ────────────────────────────────────────────────────
progress_block() {
  local file
  file="$(project_path "$(cfg '.state.progressFile')")"
  [[ -s "$file" ]] || return 0
  printf '진행 상태 (%s, 이전 세션 핸드오프):\n' "$(cfg '.state.progressFile')"
  head -n 40 "$file" | sed 's/^/  /'
}

on_session() {
  local context
  ensure_shim || true   # 새로 clone 한 저장소에도 스킬이 쓸 shim 을 둔다 (토큰 0, 셸에서 처리)
  ensure_workflow_copy  # 스킬이 Workflow 도구에 넘길 사본 (작업 디렉터리 안이어야 한다)
  # 선택 기능 한 줄 — 무엇이 켜져 있는지 에이전트가 알아야 "샌드박스 켜져 있어?" 에 맞게 답하고 안내한다
  context="$(printf '🧭 하네스\n%s\n%s\n%s\n' "$(features_summary)" "$(options_summary_line 2>/dev/null || true)" "$(progress_block)")"
  context="$context
기능 원장은 직접 편집하지 않는다. 추가는 .harness/bin/harness feature add, 통과 판정은 harness 가 한다."
  jq -cn --arg ctx "$context" '{hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: $ctx}}'
}

# ── PreToolUse ──────────────────────────────────────────────────────
on_pre_edit() {
  local target ledger
  target="$(edited_file)"
  [[ -z "$target" ]] && pass_silently
  load_config   # 이 셸에서 읽는다 — $( ) 안에서 설정 오류로 멈추면 빈 값으로 계속 가서 가드가 열린다
  ledger="$(canonical_path "$(features_file)")"
  # 루프 안에서는 판정 기준 파일(project.json · 프로젝트 기준)도 고치지 않는다 — 고치면 게이트 · 대조표가 바뀐 기준으로 판정한다
  if in_harness_loop && [[ "$(canonical_path "$target")" == "$(canonical_path "$PROJECT_CONFIG")" || "$(canonical_path "$target")" == "$(canonical_path "$PROJECT_HARNESS_DIR")/criteria/"* ]]; then
    jq -cn --arg reason "루프 안에서는 판정 기준(.harness/project.json · .harness/criteria/)을 고치지 않는다 — 게이트 · 검증이 바뀐 기준으로 판정하게 된다. 기준이 틀렸다고 보면 이유를 결과로 돌려주고 멈춘다." \
      '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $reason}}'
    return
  fi
  if [[ "$(canonical_path "$target")" != "$ledger" ]]; then
    [[ -n "$CONFIG_BROKEN" ]] || { point_to_governing_docs "$target"; return; }
    jq -cn --arg ctx "$CONFIG_BROKEN" '{hookSpecificOutput: {hookEventName: "PreToolUse", additionalContext: $ctx}}'
    return
  fi
  jq -cn --arg reason "기능 원장($(cfg '.state.featuresFile'))은 직접 편집할 수 없다. 기능 추가는 '.harness/bin/harness feature add --id ID --desc 설명 --acceptance 명령', 통과 판정은 'harness feature verify ID' 가 한다." \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $reason}}'
}

# 원격을 바꾸는 명령은 사람에게 묻는다(ask). 사람이 없는 실행(헤드리스 · 루프)에서는 물을 수 없어 실행되지 않는다.
on_pre_bash() {
  local command why
  command="$(jq -r '.tool_input.command // empty' <<<"$HOOK_INPUT" 2>/dev/null || true)"
  [[ -z "$command" ]] && pass_silently
  load_config   # on_pre_edit 와 같은 이유
  if implementer_settle_command "$command" "$(jq -r '.agent_type // empty' <<<"$HOOK_INPUT" 2>/dev/null || true)"; then
    jq -cn --arg reason "🛑 구현자는 인수 시험 이의를 판정하지 않는다(feature settle 은 구현하지 않은 시험 주인 · 사람의 몫). 시험이 틀렸다고 보면 이의만 남기고 다음으로 간다." \
      '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $reason}}'
    return
  fi
  if loop_human_only_command "$command"; then
    jq -cn --arg reason "🛑 루프 안에서는 사람의 결정 · 판정 기준을 바꾸는 명령(승인 · 결정 · acceptance 수정 · 기준 · 선택 기능)을 실행하지 않는다. 막힌 이유와 필요한 결정을 결과로 돌려주고 멈춘다 — 사람이 정한다." \
      '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $reason}}'
    return
  fi
  why="$(remote_command_reason "$command")"
  [[ -z "$why" ]] && pass_silently
  jq -cn --arg reason "🛑 원격 변경 명령 — $why. 되돌리기 어렵고 돈이 들 수 있어 하네스는 에이전트가 직접 실행하지 않게 한다. 사람이 승인하거나 직접 실행한다(Claude Code 에서는 ! 로). 에이전트는 실행할 명령과 이유를 보고하고 멈춘다." \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "ask", permissionDecisionReason: $reason}}'
}

# 막지 않는다. 지배 문서가 설정돼 있으면 한 줄로 알려 줄 뿐이다.
point_to_governing_docs() {
  local docs
  docs="$(governing_docs_for "$(relative_to_project "$1")" | paste -sd ',' - | sed 's/,/ · /g')"
  [[ -z "$docs" ]] && pass_silently
  jq -cn --arg ctx "📐 이 파일을 지배하는 설계 문서: $docs — 통째로 읽지 말고 관련 절만 찾아 읽는다." \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", additionalContext: $ctx}}'
}

# ── PostToolUse ─────────────────────────────────────────────────────
# 이미 검증을 통과한 기능의 파일을 고치면, 그 변경은 어떤 검증도 거치지 않는다. 바로 알린다.
verified_owner_notice() {  # verified_owner_notice <상대 경로>
  local owners
  [[ -f "$(features_file)" ]] || return 0
  owners="$(passing_features_owning "$1" | paste -sd ',' -)"
  [[ -z "$owners" ]] && return 0
  printf '📌 %s 은 이미 검증을 통과한 기능(%s)의 파일이다. 이 변경은 검증되지 않았다.\n' "$1" "$owners"
  printf '   새 작업이면 harness feature add 로 새 기능을 올린다. 그대로 두면 다음 루프의 사전 점검이 그 기능을 다시 연다.\n'
}

on_post_edit() {
  local target relative output notice
  target="$(edited_file)"
  [[ -z "$target" || ! -f "$target" ]] && pass_silently
  relative="$(relative_to_project "$target")"
  if ! output="$(cd "$PROJECT_ROOT" && bash "$HARNESS_HOME/commands/check.sh" "$relative" 2>&1)"; then
    jq -cn --arg reason "하네스 결정론 게이트 실패 — 지금 고친다:
$output" '{decision: "block", reason: $reason}'
    return
  fi
  grep -q '⚠️' <<<"$output" || output=""
  notice="$(cd "$PROJECT_ROOT" && verified_owner_notice "$relative")"
  [[ -z "$output$notice" ]] && pass_silently
  jq -cn --arg ctx "$(printf '%s\n%s' "$output" "$notice" | awk 'NF')" \
    '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext: $ctx}}'
}

# ── Stop ────────────────────────────────────────────────────────────
on_stop() {
  local output
  output="$(cd "$PROJECT_ROOT" && bash "$HARNESS_HOME/commands/check.sh" --all 2>&1)" && pass_silently
  jq -cn --arg msg "⚠️ 하네스 check 경고 (커밋 전에 고칠 것):
$output" '{systemMessage: $msg}'
}

# ── 설정이 깨졌을 때 ─────────────────────────────────────────────────
# 가드(원장 직접 편집 거부 · 원격 변경 명령 묻기)는 설정이 깨져도 열리지 않는다.
#   Claude Code 는 훅이 2 가 아닌 코드로 끝나면 막지 않고 지나간다. 설정 오류(die 3)로 끝나면 가드가 꺼진다.
#   그래서 가드 훅이 설정 오류로 끝나면 기본값 + project.json 의 나머지(preset · addons · workspaces 를 뺀 것)로
#   한 번 더 판정한다. 정상일 때는 추가 비용이 없다.
fallback_config() {
  jq -s '.[0] * ((.[1] | objects | del(.preset, .addons, .workspaces)) // {})' "$DEFAULTS_FILE" "$PROJECT_CONFIG" 2>/dev/null \
    || jq '.' "$DEFAULTS_FILE"
}

config_broken_notice() {  # config_broken_notice <오류> → 에이전트에게 붙이는 한 줄
  printf '⚠️ 하네스 설정 오류 — 고칠 때까지 게이트 · 검사가 돌지 않는다. 먼저 %s 를 고친다: %s' \
    "${PROJECT_CONFIG#"$PROJECT_ROOT"/}" "$(sed 's/^harness: //' <<<"$1" | tail -n 1)"
}

guard_with_fallback() {  # guard_with_fallback <핸들러>
  local out err rc=0
  err="$(temp_file)"
  out="$("$1" 2>"$err")" || rc=$?
  if [[ "$rc" -ne "$EXIT_CONFIG" ]]; then
    cat "$err" >&2; rm -f "$err"
    [[ -n "$out" ]] && printf '%s\n' "$out"
    return "$rc"
  fi
  RESOLVED_CONFIG="$(fallback_config)"; ROOT_RESOLVED_CONFIG="$RESOLVED_CONFIG"
  CONFIG_BROKEN="$(config_broken_notice "$(cat "$err")")"; rm -f "$err"
  "$1"
}

CONFIG_BROKEN=""

case "$EVENT" in
  session)   on_session ;;
  pre-edit)  guard_with_fallback on_pre_edit ;;
  pre-bash)  guard_with_fallback on_pre_bash ;;
  post-edit) on_post_edit ;;
  stop)      on_stop ;;
  *)         die "$EXIT_USAGE" "사용: harness hook <session|pre-edit|pre-bash|post-edit|stop>" ;;
esac
