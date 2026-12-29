#!/usr/bin/env bash
#
# reproduction.sh — 버그 수정 기능(feature add --bug)의 시험이 정말 그 버그를 잡는지 본다. source 전용.
#   설계: docs/design/bug-reproduction.md · 흐름: docs/workflows/bug-fix.md
#
#   왜: 고친 뒤 통과하는 시험만으로는 버그를 고쳤는지 알 수 없다. 고치기 전에도 통과하는 시험이면 아무것도 확인하지 않은 것이다.
#   지금까지 게이트는 고친 뒤의 통과만 봤다. 그래서 완료 기준(acceptance)이 통과하면 고친 코드만 기준으로 되돌리고 같은 명령을
#   한 번 더 돌린다 — 실패해야 한다. 모델이 아니라 하네스가 돌리므로 구현자의 말에 기대지 않고, 토큰이 들지 않는다.
#
#   시험 파일은 두고 나머지만 되돌린다. 그래서 재현 시험은 고치는 코드와 다른 시험 파일에 있어야 한다(구현 지시가 그렇게 말한다).
#
#   되돌리는 동안의 안전: 되돌리기 전에 지금 트리(git 객체)와 되돌릴 경로를 .harness/runs/reproduction/<id> 에 적는다. 정상 끝 ·
#   오류 · Ctrl-C · TERM 은 trap 이, 강제 종료(SIGKILL · 정전)는 다음 feature 명령이 되살린다(restore_interrupted_fix).
#

reproduction_note() { printf '%s/runs/reproduction/%s\n' "$PROJECT_HARNESS_DIR" "$1"; }

# 시험 파일인가 — 인수 시험 보호와 같은 이름 관례(lib/acceptance.sh) 또는 그 스택의 시험 경로(source.testPathPattern, 워크스페이스면 그 설정)
is_test_like_path() {
  [[ "$1" =~ $ACCEPTANCE_TEST_PATH_RE ]] && return 0
  if has_workspaces; then ( use_workspace_for_path "$1" || true; is_test_path "$1" ); else is_test_path "$1"; fi
}

# 이 기능이 바꾼 것(범위가 있으면 그 안)을 고친 코드와 시험으로 가른다 → FIX_PATHS · FIX_TESTS
split_fix_from_tests() {
  local path
  FIX_PATHS=(); FIX_TESTS=()
  while IFS= read -r path; do
    [[ -n "$path" ]] || continue
    if is_test_like_path "$path"; then FIX_TESTS+=("$path"); else FIX_PATHS+=("$path"); fi
  done < <(diff_with_base "--name-only" ${SCOPE[@]+"${SCOPE[@]}"})
}

# 적어 둔 트리대로 되살린다. 시험이 그 경로에 남긴 것(스냅숏 등)도 덮는다. 되살리지 못하면 기록을 두고 1 — 다음 명령이 다시 해 본다.
put_fix_back() {  # put_fix_back <기록 파일>
  local note="$1" tree path paths=()
  [[ -f "$note" ]] || return 0
  tree="$(awk 'NR == 1' "$note")"
  while IFS= read -r path; do
    [[ -n "$path" ]] || continue
    paths+=("$path")
    if git cat-file -e "$tree:$path" 2>/dev/null; then
      mkdir -p -- "$(dirname -- "$path")" && git --literal-pathspecs restore --source="$tree" --worktree -- "$path" 2>/dev/null
    else
      rm -f -- "$path"
    fi || true
  done < <(awk 'NR > 2' "$note")
  if [[ ${#paths[@]} -gt 0 && -n "$(diff_trees "$tree" "$(current_tree)" "--name-only" "${paths[@]}")" ]]; then
    printf '⛔ 재현 확인 때 되돌린 코드를 되살리지 못했다 — 원래 내용은 git 트리 %s 에 있다: git restore --source=%s --worktree -- %s\n' \
      "$tree" "$tree" "$(printf '%q ' "${paths[@]}")" >&2
    return 1
  fi
  rm -f "$note"
}

# 강제 종료로 되돌린 채 남은 코드를 되살린다. 재현 확인을 돌리는 프로세스가 살아 있으면 건드리지 않는다(상태 줄이 그 사이 list 를 부른다).
restore_interrupted_fix() {
  local note pid
  for note in "$PROJECT_HARNESS_DIR"/runs/reproduction/*; do
    [[ -f "$note" ]] || continue
    pid="$(awk 'NR == 2' "$note")"
    [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null && continue
    put_fix_back "$note" && echo "↩️ 끊긴 재현 확인이 되돌려 둔 ${note##*/} 의 코드를 되살렸다" >&2
  done
  return 0
}

# 고친 코드(FIX_PATHS)만 기준으로 되돌리고 명령을 돌린 뒤 되살린다 → STEP_CODE · STEP_OUTPUT. 되살리지 못하면 멈춘다.
run_without_fix() {  # run_without_fix <id> <명령>
  local note tree
  note="$(reproduction_note "$1")"
  tree="$(current_tree)" && [[ -n "$tree" ]] || die "$EXIT_CONFIG" "$1 의 재현을 확인하지 못했다 — 지금 트리를 읽지 못했다(TMPDIR=${TMPDIR:-}). 아무것도 바꾸지 않았다"
  mkdir -p "$(dirname "$note")"
  printf '%s\n' "$tree" "$$" "${FIX_PATHS[@]}" > "$note"
  # shellcheck disable=SC2064  # 지금 값으로 굳힌다
  trap "put_fix_back $(printf '%q' "$note")" EXIT
  trap 'exit 143' INT TERM HUP
  restore_from_base "${FIX_PATHS[@]}"
  run_locked_step "$2" || true
  trap - EXIT INT TERM HUP
  put_fix_back "$note" || die "$EXIT_CONFIG" "$1 의 고친 코드를 되살리지 못해 멈춘다(위 줄의 명령으로 되살린다)"
}

# 게이트 "재현": acceptance 가 통과한 뒤 부른다. 막으면 0 과 STEP_OUTPUT(사유), 지나가면 1 — 원장의 reproduction 에 근거를 남긴다.
#   한 번 기록된 기능이 다시 열린 것(drift · audit · 묶음 검증 반려)은 보지 않는다 — 고친 코드가 이미 기준에 들어 있어 뺄 수 없고, 처음 기록할 때 봤다.
reproduction_blocks() {  # reproduction_blocks <id>
  local id="$1" acceptance why="" output home_mark="~/"   # 치환할 글을 따옴표로 바로 쓰면 bash 3.2(macOS)가 따옴표까지 남긴다
  [[ -n "$(feature_field "$id" bug)" ]] || return 1
  was_recorded "$id" && return 1
  acceptance="$(feature_field "$id" acceptance)"
  split_fix_from_tests
  if [[ ${#FIX_PATHS[@]} -eq 0 ]]; then
    why="시험 말고 고친 코드가 없는데 완료 기준이 통과한다 — 이 버그가 재현되지 않았다."
  else
    run_without_fix "$id" "$acceptance"
    case "$STEP_CODE" in
      0) why="고친 코드를 빼도 완료 기준이 통과한다 — 이 시험은 버그를 잡지 못한다(뺀 것: $(join_paths "${FIX_PATHS[@]}")).
$([[ ${#FIX_TESTS[@]} -eq 0 ]] && echo "이 기능이 더한 시험 파일이 없다. " || echo "남긴 시험: $(join_paths "${FIX_TESTS[@]}"). ")증상이 드러나는 시험을 고치는 코드와 다른 시험 파일(tests/ · *.test.* · test_*.py · *Test.java 등)에, 완료 기준이 돌리는 자리에 쓴다." ;;
      *) why="$(step_did_not_run_reason)"
         [[ -n "$why" ]] && why="고친 코드를 빼니 완료 기준이 돌지 않았다 — $why. 시험을 돌리는 데 필요한 것(스크립트 · 설정)과 고친 코드를 가를 수 없으면 증상을 시험 파일로 따로 쓴다." ;;
    esac
  fi
  if [[ -n "$why" ]]; then
    drop_step_log; STEP_LOG=""
    STEP_OUTPUT="$why
재현할 수 없으면 짐작으로 고치지 않고 판단 요청으로 알린다(증상: $(feature_field "$id" bug))."
    trace_add reproduce "$(jq -cn --arg id "$id" '{feature: $id, result: "not-reproduced"}')"
    return 0
  fi
  # 통과한 뒤에도 원장에 남아 커밋된다 — 저장소 · 홈의 절대 경로를 줄인다(스택 추적에 개인 경로가 실린다)
  output="${STEP_OUTPUT//"$PROJECT_ROOT"\//}"
  output="${output//"$HOME"\//$home_mark}"
  [[ -z "${output//[[:space:]]/}" ]] && output="(명령이 아무것도 출력하지 않았다)"
  [[ ${#output} -gt 3000 ]] && output="…${output: -3000}"
  drop_step_log
  set_feature_fields "$id" "$(jq -cn --arg at "$(utc_now)" --argjson code "$STEP_CODE" --arg out "$output" \
    --argjson reverted "$(printf '%s\n' "${FIX_PATHS[@]}" | lines_to_json)" --argjson tests "$(printf '%s\n' ${FIX_TESTS[@]+"${FIX_TESTS[@]}"} | lines_to_json)" \
    '{reproduction: {at: $at, code: $code, reverted: $reverted, tests: $tests, output: $out}}')"
  trace_add reproduce "$(jq -cn --arg id "$id" --argjson code "$STEP_CODE" '{feature: $id, result: "reproduced", code: $code}')"
  return 1
}

join_paths() { printf '%s\n' "$@" | awk 'NR <= 8 { printf "%s%s", (NR > 1 ? ", " : ""), $0 } END { if (NR > 8) printf " 외 %d개", NR - 8 }'; }
