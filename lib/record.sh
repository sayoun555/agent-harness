#!/usr/bin/env bash
#
# record.sh — 기록 정책. source 전용. lib/changes.sh · lib/park.sh · lib/features.sh · lib/drift.sh 가 필요하다.
#
# 명령 코드는 운용 방식을 모른다. 여기 세 가지만 부른다.
#   record_passing     통과를 남긴다
#   set_aside_changes  통과하지 못하고 떠나는 기능의 변경을 치우고 보관한다
#   bring_back_changes 보관한 변경을 되가져온다 (승인)
#
#                 커밋으로 운용 (autoCommit: true)        원장만 (autoCommit: false)
#   통과           git 커밋                              원장 passing + 기준선 갱신
#   보관           harness/<id> 브랜치 + 트리 되돌림       .harness/parked/<id>.patch + 기준선으로 되돌림
#   되가져오기     브랜치 cherry-pick                     git apply
#
# 원장의 parked 필드: {kind: "branch"|"patch", ref: "<브랜치 이름|패치 경로>", reason: "needs-decision"|"blocked"|"awaiting-approval"|"parked"}
#

readonly PARKED_DIR_NAME="parked"

parked_patch_path() { printf '%s\n' "$PROJECT_HARNESS_DIR/$PARKED_DIR_NAME/$1.patch"; }

# feature_scope 는 lib/features.sh 에 있다 (prompt · review 처럼 이 파일을 싣지 않는 명령도 쓴다)

scope_of() {  # scope_of <id> → SCOPE 배열을 채운다
  SCOPE=()
  local path
  while IFS= read -r path; do [[ -n "$path" ]] && SCOPE+=("$path"); done < <(feature_scope "$1")
  return 0
}

# ── 소유권 ──────────────────────────────────────────────────────────
# 범위(claim)가 없는 기능은 작업 트리 전체를 자기 변경으로 본다. 그래서 이 트리에 변경이 남아 있을 수 있는
# 다른 기능이 있으면 누구 변경인지 가를 수 없다. 이때 게이트·검증·기록·보관을 하면 남의 변경까지 판정하거나
# 보관하고 되돌린다. 아무것도 건드리지 않고 멈춘다.
#   이 트리에 변경이 있을 수 있는 기능 = 진행 중인 기능 (lib/features.sh 의 JQ_IN_FLIGHT).
unrecorded_others() {  # unrecorded_others <id> → 그런 다른 기능 (쉼표로)
  jq -r --arg id "$1" "$JQ_IN_FLIGHT"'
    [.features[] | select(.id != $id and in_flight) | .id] | join(", ")' "$(features_file)"
}

require_sole_owner() {  # require_sole_owner <id>
  local others
  scope_of "$1"
  [[ ${#SCOPE[@]} -gt 0 ]] && return 0
  others="$(unrecorded_others "$1")"
  [[ -z "$others" ]] && return 0
  die "$EXIT_USAGE" "범위 미지정 — 기록 전인 다른 기능($others)의 변경이 같은 트리에 섞여 있을 수 있어 $1 의 변경을 가를 수 없다. $(sole_owner_remedy "$1")"
}

sole_owner_remedy() {  # sole_owner_remedy <id> → 운용 방식에 맞는 푸는 길
  if [[ "$(feature_field "$1" status)" == "$STATUS_AWAITING" ]]; then
    echo "막고 있는 기능을 먼저 기록하거나 feature park 그ID 로 보관한 뒤 승인한다."
    return
  fi
  if auto_commit_enabled; then
    echo "한 기능씩 구현·기록한다. 막고 있는 기능이 끊긴 것이면 feature reset 그ID (커밋 운용에서는 범위를 나누지 않는다)."
  else
    echo "feature claim $1 --files 경로,경로 로 범위를 나누거나(verified·reviewed 에서도 된다), 막고 있는 기능이 끊긴 것이면 feature reset 그ID."
  fi
}

# ── 게이트가 본 변경 = 검토한 변경 = 기록할 변경 ─────────────────────
# 단계를 통과할 때 범위 안 변경의 해시를 남기고(verifiedChange · reviewedChange), 다음 단계에서 다시 잰다.
# 달라졌으면 앞 단계가 본 것이 아니다. 앞 단계는 변경을 봤는데 기록할 때 비었으면 남의 보관에 휩쓸렸거나 되돌려진 것이다.
# 앞 단계도 빈 변경을 봤으면 기존 코드가 이미 요구를 채운 것이다(already_satisfied).
readonly NO_CHANGE_FINGERPRINT="e69de29bb2d1d6434b8b29ae775ad8c2e48c5391"   # 빈 내용의 git blob 해시

change_fingerprint() {  # change_fingerprint <id> → 범위 안 변경의 해시 (변경이 없으면 NO_CHANGE_FINGERPRINT)
  scope_of "$1"
  patch_against_base ${SCOPE[@]+"${SCOPE[@]}"} | git hash-object --stdin
}

# changed_since <id> <앞 단계가 남긴 필드> <앞 단계 이름> → 달라졌으면 이유 (같거나 기록이 없으면 빈 출력)
changed_since() {
  local before
  before="$(feature_field "$1" "$2")"
  [[ -n "$before" && "$(change_fingerprint "$1")" != "$before" ]] && echo "$3 후 변경됨 — $3 때 본 변경과 지금 트리가 다르다"
  return 0
}

# 한 번 기록된 기능(verifiedFiles 가 있다)이 drift · audit 로 다시 열렸으면, 그 코드는 이미 기준에 들어 있다.
# 그래서 다시 검증할 때 변경이 없는 것이 정상이다 — 지금 코드를 다시 게이트·검토한 것을 기록한다.
# 다시 구현한 변경이 남에게 휩쓸려 사라진 경우는 검토 때 해시(reviewedChange)와 달라져서 따로 걸린다.
was_recorded() {  # was_recorded <id>
  jq -e --arg id "$1" '.features[] | select(.id == $id) | (.verifiedFiles // null) | type == "object"' \
    "$(features_file)" >/dev/null
}

previously_verified_paths() {  # previously_verified_paths <id> → 앞서 기록할 때 검증한 파일
  jq -r --arg id "$1" '.features[] | select(.id == $id) | (.verifiedFiles // {}) | keys[]' "$(features_file)"
}

# 처음 기록하는 기능인데 앞 단계(게이트 · 검토)도 빈 변경을 보고 통과시켰다 — 기존 코드가 이미 요구를 채운 것이다.
#   시작 뼈대가 이미 가진 항목(Web-Bench grid 의 init)이 이렇게 온다. 거부하면 그 기능이 매번 다시 열려 루프가 stuck 으로 멈추고,
#   뒤 기능이 모두 그것을 기다리다 시작도 못 했다(docs/troubleshooting/T23). 변경이 남에게 휩쓸려 사라진 경우(현장 보고 D2)는
#   앞 단계 지문이 비어 있지 않아 이 판정에 들지 않는다.
already_satisfied() {  # already_satisfied <id> [지문 필드]
  ! was_recorded "$1" \
    && [[ "$(feature_field "$1" "${2:-reviewedChange}")" == "$NO_CHANGE_FINGERPRINT" ]] \
    && [[ "$(change_fingerprint "$1")" == "$NO_CHANGE_FINGERPRINT" ]]
}

unrecordable_reason() {  # unrecordable_reason <id> [지문 필드 단계] → 기록하면 안 되는 이유 (없으면 빈 출력)
  # 앞 단계 지문도 빈 해시면 거부하지 않는다 — 기존 코드로 이미 충족(already_satisfied)
  if [[ "$(change_fingerprint "$1")" == "$NO_CHANGE_FINGERPRINT" ]] && ! was_recorded "$1" && [[ "$(feature_field "$1" "${2:-reviewedChange}")" != "$NO_CHANGE_FINGERPRINT" ]]; then
    echo "기록할 변경이 없다 — 변경이 다른 기능에 보관됐거나 되돌려졌다"
    return 0
  fi
  changed_since "$1" "${2:-reviewedChange}" "${3:-검토}"
}

# 다음 단계로 넘기지 않고 대기열로 되돌린다 (다시 게이트부터)
reopen_feature() {  # reopen_feature <id> <node> <json-mode> <이유>
  set_feature_fields "$1" "$(jq -cn --arg p "$4" '{status: "pending", lastFailure: $p, lastFailureDetail: ""}')"
  trace_add "$2" "$(jq -cn --arg id "$1" --arg p "$4" '{feature: $id, result: "reopened", reason: $p}')"
  emit "$3" "$(result_json "$1" reopened "$4")" "↩️ $2 $1: $4 → pending"
  return "$EXIT_GATE_FAILED"
}

# ── 통과 ────────────────────────────────────────────────────────────
RECORD_ERROR=""
RECORD_REF=""

commit_passing() {  # commit_passing <id> <suffix>
  local id="$1" suffix="$2" log
  git add -A
  log="$(temp_file)"
  if git commit -q -m "feat($id): $(feature_field "$id" description)" \
       -m "harness: acceptance 통과 — $(feature_field "$id" acceptance)$suffix" > "$log" 2>&1; then
    rm -f "$log"
    RECORD_REF="$(git rev-parse --short HEAD)"
    return 0
  fi
  RECORD_ERROR="$(tail -n 20 "$log")"
  rm -f "$log"
  git reset -q
  return 1
}

# touched_paths → 이 기능이 바꾼 파일 (SCOPE 가 있으면 그 안에서). scope_of 다음에 부른다.
touched_paths() {
  changed_files ${SCOPE[@]+"${SCOPE[@]}"}
  deleted_files ${SCOPE[@]+"${SCOPE[@]}"}
}

# record_passing <id> <suffix> <status-on-failure> → 실패하면 원장을 되돌리고 1 (RECORD_FAILURE 한 줄 · RECORD_ERROR 자세히)
RECORD_FAILURE=""
#   통과 표시와 검증한 파일의 해시(drift)를 커밋 전에 원장에 함께 쓴다. 커밋에 원장이 같이 담긴다.
#   다시 열렸던 기능이면 앞서 검증한 파일도 지금 내용으로 다시 남긴다 — 이번 게이트·검토가 지금 내용을 봤다.
record_passing() {
  local id="$1" suffix="$2" rollback_status="$3" ledger_before path touched=()
  scope_of "$id"   # 범위는 원장을 바꾸기 전에 읽는다 (기준선을 이 기능의 경로만 갱신하려고)
  while IFS= read -r path; do
    [[ -n "$path" ]] && touched+=("$path")
  done < <({ touched_paths; previously_verified_paths "$id"; } | awk '!seen[$0]++')
  ledger_before="$(cat "$(features_file)")"
  set_feature_fields "$id" "$(jq -cn --arg at "$(utc_now)" '{status: "passing", passedAt: $at, scope: null, implementedUnder: null}')"
  remember_verified_files "$id" ${touched[@]+"${touched[@]}"}
  if auto_commit_enabled; then
    RECORD_FAILURE="git 커밋 실패 (훅 차단 등)"
    commit_passing "$id" "$suffix" && { rm -f "$(attempt_start_file "$id")"; return 0; }   # 시작 기록은 그 시도에만 속한다
    printf '%s\n' "$ledger_before" > "$(features_file)"   # 다른 기능의 해시 갱신까지 되돌린다
    set_feature_fields "$id" "$(jq -cn --arg s "$rollback_status" '{status: $s}')"
    return 1
  fi
  if ! baseline_save ${SCOPE[@]+"${SCOPE[@]}"}; then   # 담지 못했으면 통과로 남기지 않는다 — 뒤 기능을 보관할 때 이 기능의 파일이 쓸려 나간다(현장 보고 Q1)
    printf '%s\n' "$ledger_before" > "$(features_file)"
    set_feature_fields "$id" "$(jq -cn --arg s "$rollback_status" '{status: $s}')"
    RECORD_FAILURE="기준선 갱신 실패"
    RECORD_ERROR="$BASELINE_ERROR"
    return 1
  fi
  RECORD_REF="기준선 갱신"
  rm -f "$(attempt_start_file "$id")"   # 시작 기록은 그 시도에만 속한다 — 다시 열린 기능의 보관이 오래된 기록을 쓰지 않게
}

# ── 보관 ────────────────────────────────────────────────────────────
park_as_patch() {  # park_as_patch <id> [paths...] → 패치 경로 (변경이 없으면 빈 출력)
  local id="$1" patch; shift
  patch="$(parked_patch_path "$id")"
  mkdir -p "$(dirname "$patch")"
  patch_against_base "$@" > "$patch" || { rm -f "$patch"; return 1; }   # 패치를 못 만들면 되돌리지 않는다
  [[ -s "$patch" ]] || { rm -f "$patch"; return 0; }
  restore_from_base "$@" || return 1
  # 되돌린 뒤 범위 안이 기준과 같은지 확인한다 — 반만 되돌린 트리로 다음 단계(drift · audit)가 돌면, 컴파일이 깨진 트리에서
  #   통과 기능 전부가 회귀로 열렸다(현장 보고 AA7: 옮긴 파일의 옛 경로가 지워진 채 남아 74개). 남았으면 보관본은 두고 멈춘다.
  #   이 함수는 $( ) 안에서 불려 변수로는 사유를 넘기지 못한다 — 표준 오류로 낸다. 목록은 awk 로 줄인다(head 는 파이프를 일찍 닫는다 — T11).
  local left
  left="$(diff_with_base "--name-only" "$@" | awk 'NR <= 5' | paste -sd, - | sed 's/,/, /g')"
  if [[ -n "$left" ]]; then
    printf '보관한 뒤에도 트리가 기준과 다르다: %s — 보관본(%s)은 그대로 두었다. 남은 파일을 기준대로 돌린 뒤 다시 한다\n' \
      "$left" "${patch#"$PROJECT_ROOT"/}" >&2
    return 1
  fi
  printf '%s\n' "${patch#"$PROJECT_ROOT"/}"
}

# ── 이 시도의 변경 ── 범위 없는 기능을 보관할 때 무엇이 이 시도의 것인가
#   구현을 시작할 때(feature start, 앞 시도를 되살리기 전) 트리를 남기고, 보관할 때 그 뒤에 바뀐 경로만 이 시도의 변경으로 본다.
#   예전에는 기준과 다른 트리 전체를 담아, 시도가 시작되기 전에 사람이 만들어 둔 추적 전 문서까지 판단 대기 보관이 쓸어 가 지웠다
#   (현장 보고 AA5). 시도 도중에 사람이 만든 파일은 여전히 가를 수 없다 — 범위(claim)를 적거나 루프가 쉴 때 만든다.
attempt_start_file() { printf '%s/runs/attempt-start/%s\n' "$PROJECT_HARNESS_DIR" "$1"; }

remember_attempt_start() {  # remember_attempt_start <id>
  local tree
  tree="$(current_tree 2>/dev/null)" || return 0
  [[ -n "$tree" ]] || return 0
  mkdir -p "$(dirname "$(attempt_start_file "$1")")" && printf '%s\n' "$tree" > "$(attempt_start_file "$1")"
}

attempt_start_tree() {  # attempt_start_tree <id> → 시작 때의 트리 (기록이 없거나 git 이 치웠으면 빈 출력)
  local tree
  tree="$(cat "$(attempt_start_file "$1")" 2>/dev/null || true)"
  [[ -n "$tree" ]] && git cat-file -e "$tree^{tree}" 2>/dev/null && printf '%s\n' "$tree"
  return 0
}

# ── 루프 중 판정 기준 변경 ── 루프 안의 에이전트가 셸로 기준 파일을 고치는 길은 훅이 막지 못한다(Edit · Write · 하네스 명령만 본다).
#   그래서 드러나게 한다: 루프를 시작할 때(사전 점검) 판정 기준의 사본을 남기고, 루프 안의 게이트가 그 뒤 바뀐 것을 찾으면 그 기능에
#   적어 검증자 문맥 · 보고서에 보인다. 막지는 않는다 — 사람이 루프 도중에 자기 터미널에서 고칠 수도 있다.
#   google/anneal 의 "규칙을 바꾸는 변경은 사람이 보는 면으로" (docs/research/anneal.md). 같은 사용자 권한 안에서 완전히 막을 수는 없다.
rules_snapshot_dir() { printf '%s/runs/rules-at-loop-start\n' "$PROJECT_HARNESS_DIR"; }

remember_rules_at_loop_start() {
  local dir
  dir="$(rules_snapshot_dir)"
  rm -rf "$dir" && mkdir -p "$dir" || return 0
  [[ -f "$PROJECT_CONFIG" ]] && cp "$PROJECT_CONFIG" "$dir/project.json"
  [[ -d "$PROJECT_HARNESS_DIR/criteria" ]] && cp -R "$PROJECT_HARNESS_DIR/criteria" "$dir/criteria"
  [[ -f "$(features_file)" ]] && jq '[.features[] | {key: .id, value: .acceptance}] | from_entries' "$(features_file)" > "$dir/acceptance.json"
  return 0
}

# rules_changed_since_loop_start <id> → 바뀐 것(요약 줄 + diff 앞부분), 없거나 사본이 없으면 빈 출력
rules_changed_since_loop_start() {
  local dir out="" before now
  dir="$(rules_snapshot_dir)"
  [[ -d "$dir" ]] || return 0
  if [[ -f "$dir/project.json" ]] && ! cmp -s "$dir/project.json" "$PROJECT_CONFIG"; then
    out+="- .harness/project.json 이 바뀌었다:"$'\n'"$(diff -u "$dir/project.json" "$PROJECT_CONFIG" 2>/dev/null | awk 'NR > 2 && NR <= 42')"$'\n'
  fi
  if [[ -d "$dir/criteria" || -d "$PROJECT_HARNESS_DIR/criteria" ]] \
     && ! diff -r "$dir/criteria" "$PROJECT_HARNESS_DIR/criteria" >/dev/null 2>&1; then
    out+="- 프로젝트 기준(.harness/criteria/)이 바뀌었다:"$'\n'"$(diff -ru "$dir/criteria" "$PROJECT_HARNESS_DIR/criteria" 2>/dev/null | awk 'NR <= 40')"$'\n'
  fi
  if [[ -f "$dir/acceptance.json" ]]; then
    before="$(jq -r --arg id "$1" '.[$id] // empty' "$dir/acceptance.json")"
    now="$(feature_field "$1" acceptance)"
    [[ -n "$before" && "$before" != "$now" ]] && out+="- 이 기능의 acceptance 가 바뀌었다: \`$before\` → \`$now\`"$'\n'
  fi
  printf '%s' "$out"
}

# set_aside_changes <id> <kind> — 변경을 치우고 원장에 위치를 적는다
#   변경이 트리를 떠나므로 진행 중 표시와 범위를 함께 푼다. 범위를 쥔 채로 두면 그 파일을 고쳐야 하는
#   다른 기능의 claim 이 계속 거부된다. 승인으로 되가져오면 보관본의 경로로 범위를 다시 잡는다(adopt_patch_scope).
#   진행 중 표시 · 범위는 보관한 뒤에 푼다 — 보관이 실패하면(멈춤) 트리에 남은 변경의 주인 표시를 잃지 않게(docs/troubleshooting/T04-ledger-overwritten-by-head.md).
set_aside_changes() {
  local id="$1" kind="$2" ref="" parked='null' start now path paths=() left="" nothing=0
  scope_of "$id"   # 풀기 전에 읽는다 — 보관할 경로다
  auto_commit_enabled || absorb_accepted_into_baseline >/dev/null   # 받아들인 내용(커밋 · 통과 기능이 검증한 것)을 보관하고 되돌리지 않게
  if [[ ${#SCOPE[@]} -gt 0 ]]; then
    paths=("${SCOPE[@]}")
  else
    start="$(attempt_start_tree "$id")"
    if [[ -n "$start" ]]; then
      # 지금 트리를 읽지 못하면(임시 파일 · TMPDIR) 아무것도 건드리지 않고 멈춘다 — 보관 경로의 다른 실패와 같다(T03 · T04)
      now="$(current_tree)" && [[ -n "$now" ]] \
        || die "$EXIT_CONFIG" "$id 의 변경을 보관하지 못했다 — 지금 트리를 읽지 못했다(TMPDIR=${TMPDIR:-}). 트리 · 원장을 그대로 두었다"
      while IFS= read -r path; do [[ -n "$path" ]] && paths+=("$path"); done < <(diff_trees "$start" "$now" "--name-only")
      # 시작 전부터 기준과 달랐고 그 뒤 그대로인 경로는 남긴다 — 사람 · 다른 일의 것이다. 남긴 것을 알린다
      left="$(diff_trees "$(base_tree)" "$now" "--name-only" | awk 'NR == FNR { mine[$0] = 1; next } !($0 in mine)' <(printf '%s\n' ${paths[@]+"${paths[@]}"}) - | paste -sd, - | sed 's/,/, /g')"
      [[ -n "$left" ]] && printf '↪︎ %s: 시도를 시작하기 전부터 있던 변경은 보관하지 않고 남겼다: %s\n' "$id" "$left" >&2
      [[ ${#paths[@]} -eq 0 ]] && nothing=1   # 시작한 뒤 바뀐 것이 없다(판단 요청은 파일을 바꾸지 않는다) — 보관할 것이 없다
    fi
  fi
  if [[ "$nothing" -eq 1 ]]; then
    :
  elif auto_commit_enabled; then
    ref="$(park_changes "$id" "wip($id): $kind — $(feature_field "$id" description)" ${paths[@]+"${paths[@]}"})" \
      || die "$EXIT_CONFIG" "$id 의 변경을 보관하지 못했다 — 트리 · 원장을 그대로 두었다"
    parked='{"kind":"branch"}'
  else
    ref="$(park_as_patch "$id" ${paths[@]+"${paths[@]}"})" \
      || die "$EXIT_CONFIG" "$id 의 변경을 보관하지 못했다 — 원장을 그대로 두었다(사유는 위 줄)"
    parked='{"kind":"patch"}'
  fi
  set_feature_fields "$id" '{"implementedUnder": null, "scope": null}'
  [[ -z "$ref" ]] && return 0
  set_feature_fields "$id" "$(jq -cn --argjson p "$parked" --arg ref "$ref" --arg why "$kind" '{parked: ($p + {ref: $ref, reason: $why})}')"
  trace_add park "$(jq -cn --arg id "$id" --arg kind "$kind" --arg ref "$ref" --arg left "$left" '{feature: $id, kind: $kind, ref: $ref} + (if $left != "" then {left: $left} else {} end)')"
}

set_aside_if_blocked() {  # set_aside_if_blocked <id> <status>
  [[ "$2" == "$STATUS_BLOCKED" ]] && set_aside_changes "$1" "blocked"
  return 0
}

parked_kind() { jq -r --arg id "$1" '.features[] | select(.id == $id) | .parked.kind // empty' "$(features_file)"; }
parked_ref()  { jq -r --arg id "$1" '.features[] | select(.id == $id) | .parked.ref // empty' "$(features_file)"; }

# ── 되가져오기 ──────────────────────────────────────────────────────
BRING_BACK_ERROR=""

# bring_back_changes <id> → 실패하면 1 (BRING_BACK_ERROR). 보관한 것이 없으면 그대로 0
bring_back_changes() {
  local id="$1" kind ref log
  kind="$(parked_kind "$id")"
  ref="$(parked_ref "$id")"
  case "$kind" in
    branch)
      unpark_changes "$ref" && return 0
      BRING_BACK_ERROR="$UNPARK_ERROR"; return 1 ;;
    patch)
      log="$(temp_file)"
      if git apply --binary "$PROJECT_ROOT/$ref" > "$log" 2>&1 || apply_merging_shared_records "$PROJECT_ROOT/$ref" >> "$log" 2>&1; then
        rm -f "$log"
        SCOPE_FROM_PATCH="$(git apply --numstat "$PROJECT_ROOT/$ref" | cut -f3)"
        return 0
      fi
      BRING_BACK_ERROR="$(tail -n 20 "$log")"; rm -f "$log"; return 1 ;;
  esac
  return 0
}

# 패치가 그대로 들지 않을 때, 걸린 것이 공용 기록(rules.driftIgnore — 목차 · 작업 기록)뿐이면 양쪽 줄을 모두 남겨 합친다.
#   승인 대기로 보관된 사이 다른 기능들이 같은 목차에 줄을 더해 approve 가 "patch does not apply" 로 실패했다(현장 보고 AA4).
#   공용 기록은 줄을 더하는 파일이라 git merge-file --union(양쪽 줄을 모두 남김)이 맞다. 원본 · 보관본은 패치의 index 줄
#   해시(--binary 라 전체 해시)로 꺼낸다. 다른 파일이 걸렸거나 해시가 없으면 1 — 예전처럼 사람이 푼다.
apply_merging_shared_records() {  # apply_merging_shared_records <패치> → 합쳤으면 0
  local patch="$1" path shared=() excludes=() pre post base theirs
  while IFS= read -r path; do
    [[ -n "$path" && -f "$path" ]] && drift_ignored "$path" && shared+=("$path")
  done < <(git apply --numstat "$patch" 2>/dev/null | cut -f3)
  [[ ${#shared[@]} -gt 0 ]] || return 1
  for path in "${shared[@]}"; do excludes+=("--exclude=$path"); done
  git apply --check --binary "${excludes[@]}" "$patch" || return 1
  for path in "${shared[@]}"; do
    read -r pre post < <(awk -v f="$path" '/^diff --git / { cur = $4; sub(/^b\//, "", cur) } /^index / && cur == f { split($2, h, /\.\./); print h[1], h[2] }' "$patch")
    git cat-file -e "$pre" 2>/dev/null && git cat-file -e "$post" 2>/dev/null || return 1
  done
  git apply --binary "${excludes[@]}" "$patch" || return 1
  for path in "${shared[@]}"; do
    read -r pre post < <(awk -v f="$path" '/^diff --git / { cur = $4; sub(/^b\//, "", cur) } /^index / && cur == f { split($2, h, /\.\./); print h[1], h[2] }' "$patch")
    base="$(temp_file)"; theirs="$(temp_file)"
    git cat-file -p "$pre" > "$base"; git cat-file -p "$post" > "$theirs"
    git merge-file --union "$path" "$base" "$theirs" || true   # --union 은 충돌을 남기지 않는다(양쪽 줄을 모두 둔다)
    rm -f "$base" "$theirs"
  done
  printf '공용 기록은 양쪽 줄을 모두 남겨 합쳤다(rules.driftIgnore): %s\n' "${shared[*]}"
}

# 되가져온 패치가 건드린 경로를 기능의 범위로 둔다 (원장 운용에서 기준선을 그 경로만 갱신하려고)
SCOPE_FROM_PATCH=""
# 보관본이 패치면 그 경로를 범위로 잡는다(커밋 없는 운용). 브랜치 보관(커밋 운용)은 범위를 쓰지 않는다.
scope_from_parked_patch() {  # scope_from_parked_patch <id>
  [[ "$(parked_kind "$1")" == patch && -f "$PROJECT_ROOT/$(parked_ref "$1")" ]] || return 0
  SCOPE_FROM_PATCH="$(git apply --numstat "$PROJECT_ROOT/$(parked_ref "$1")" 2>/dev/null | cut -f3)"
  adopt_patch_scope "$1"
}

adopt_patch_scope() {  # adopt_patch_scope <id>
  [[ -z "$SCOPE_FROM_PATCH" ]] && return 0
  set_feature_fields "$1" "$(lines_to_json <<<"$SCOPE_FROM_PATCH" | jq -c '{scope: .}')"
}

# undo_bring_back <id> — 되가져온 변경을 트리에서 다시 뺀다(보관본은 그대로). 승인 전 게이트가 실패했을 때
undo_bring_back() {
  case "$(parked_kind "$1")" in
    branch) restore_clean_tree_keeping_ledger ;;
    patch)  git apply -R --binary "$PROJECT_ROOT/$(parked_ref "$1")" ;;
  esac
  set_feature_fields "$1" '{"scope":null}'
}

drop_parked() {  # drop_parked <id> — 되가져온 뒤 보관본을 지운다
  delete_parked_store "$(parked_kind "$1")" "$(parked_ref "$1")"
  set_feature_fields "$1" '{"parked":null}'
}

delete_parked_store() {  # delete_parked_store <kind> <ref> — 보관본(브랜치 · 패치 파일)만 지운다. 원장은 건드리지 않는다
  case "$1" in
    branch) git branch -D -q "$2" 2>/dev/null || true ;;
    patch)  rm -f "$PROJECT_ROOT/$2" ;;
  esac
  return 0
}
