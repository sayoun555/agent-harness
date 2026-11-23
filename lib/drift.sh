#!/usr/bin/env bash
#
# drift.sh — 검증을 통과한 뒤 바뀐 파일 찾기. source 전용. lib/features.sh 가 필요하다.
#
# 기록(record·approve)할 때 그 기능이 바꾼 파일의 내용 해시를 원장의 verifiedFiles 에 남긴다.
# 나중에 그 파일이 바뀌었는데 어떤 검증도 거치지 않았으면, 그 기능은 "검증 후 변경됨" 이다.
#
# 다른 기능이 같은 파일을 고쳐서 검증을 통과하면, 그 변경은 검증된 것이다.
# 그래서 기록할 때 앞서 통과한 기능들의 해시도 새 내용으로 맞춘다(absorb). 정당한 후속 변경으로 앞 기능이 다시 열리지 않는다.
#
# 진행 중인 기능(JQ_IN_FLIGHT)이 맡은 파일의 변경은 아직 검증 중인 변경이다. drift 로 보지 않는다.
# 그 기능이 기록되면 absorb 로 해시가 맞춰지고, 보관되면 파일이 기준으로 되돌아간다. 어느 쪽이든 판정은 그때 끝난다.
# 범위가 없는 진행 중 기능은 트리 전체를 맡는다(lib/record.sh 의 소유권) — 그동안은 drift 판정 전체를 미룬다.
#

readonly DELETED_MARK="(삭제)"

# 감시하지 않는 파일(rules.driftIgnore 글롭): 모든 기능이 고치는 공용 기록 · 색인 문서(목차 · 작업 기록 등).
#   이런 파일을 검증 파일로 남기면 사람이 한 줄만 고쳐도 그 파일을 가진 통과 기능이 전부 다시 열린다(현장 보고 H12).
#   기능 커밋에는 그대로 담긴다. 글롭의 * 는 / 도 넘는다(docs/* = docs 아래 전부).
drift_ignored() {  # drift_ignored <상대 경로> → 감시하지 않으면 0
  local pattern
  while IFS= read -r pattern; do
    # shellcheck disable=SC2053  # 글롭으로 맞춘다
    [[ -n "$pattern" && "$1" == $pattern ]] && return 0
  done < <(cfg_lines '.rules.driftIgnore')
  return 1
}

file_hash() {  # file_hash <상대 경로> → 내용 해시 (없으면 삭제 표시)
  if [[ -f "$1" ]]; then git hash-object -- "$1"; else echo "$DELETED_MARK"; fi
}

hashes_json() {  # hashes_json <경로...> → {"경로": "해시"}
  local path result='{}'
  for path in "$@"; do
    result="$(jq -c --arg p "$path" --arg h "$(file_hash "$path")" '. + {($p): $h}' <<<"$result")"
  done
  printf '%s\n' "$result"
}

# 기록할 때: 이 기능이 바꾼 파일을 남기고, 앞서 통과한 기능들의 같은 파일 해시를 새 내용으로 맞춘다
remember_verified_files() {  # remember_verified_files <id> <경로...>
  local id="$1" hashes path watched=(); shift
  for path in "$@"; do drift_ignored "$path" || watched+=("$path"); done
  [[ ${#watched[@]} -eq 0 ]] && return 0
  hashes="$(hashes_json "${watched[@]}")"
  json_update "$(features_file)" '
    .features |= map(
      if .id == $id then .verifiedFiles = $h
      elif .status == "passing" and (.verifiedFiles // null) != null
        then .verifiedFiles |= with_entries(if $h[.key] then .value = $h[.key] else . end)
      else . end)' --arg id "$id" --argjson h "$hashes"
}

# 진행 중인 기능이 맡은 파일: 한 줄에 하나. 범위 없는 진행 중 기능이 있으면 "*" 한 줄(트리 전체)
in_flight_paths() {
  jq -r --arg root "$PROJECT_ROOT/" "$JQ_IN_FLIGHT$JQ_SCOPE"'
    [.features[] | select(in_flight)] as $f
    | if any($f[]; scope_paths($root) | length == 0) then "*" else ($f | map(scope_paths($root)[]) | unique[]) end' "$(features_file)"
}

# 통과한 기능 중 파일이 검증 뒤에 바뀐 것 (진행 중인 기능이 맡은 파일은 뺀다): "ID<TAB>경로,경로"
drifted_features() {
  local id stored path changed held
  held="$(in_flight_paths)"
  [[ "$held" == "*" ]] && return 0
  while IFS=$'\t' read -r id stored; do
    [[ -z "$id" ]] && continue
    changed=""
    while IFS=$'\t' read -r path hash; do
      [[ -n "$path" && "$(file_hash "$path")" != "$hash" ]] || continue
      drift_ignored "$path" && continue   # 설정을 나중에 더해도 이미 남은 해시로 다시 열지 않는다
      grep -qxF -- "$path" <<<"$held" && continue
      changed="${changed:+$changed,}$path"
    done < <(jq -r 'to_entries[] | "\(.key)\t\(.value)"' <<<"$stored")
    [[ -n "$changed" ]] && printf '%s\t%s\n' "$id" "$changed"
  done < <(jq -r '.features[] | select(.status == "passing" and (.verifiedFiles // null) != null)
                  | "\(.id)\t\(.verifiedFiles | tojson)"' "$(features_file)")
  return 0
}

# 검증 후 바뀐 기능을 다시 대기열로. 다음 루프가 게이트·검증을 다시 한다.
#   다시 연 기능은 아직 구현을 시작하지 않은 것이다 — 진행 중 표시(implementedUnder)를 지운다.
#   코드는 이미 기록돼 있고 바뀐 것은 기록 뒤의 변경이다. 그래서 구현부터 다시 하지 않고 게이트 · 검증부터 한다(recheck).
#   망가진 곳만 다시 확인한다 — 게이트나 검증이 실패하면 그때 반려 사유를 들고 구현한다(현장 보고 J11).
#   커밋 없이 운용하면 바뀐 파일을 그 기능의 범위로 둔다. 범위가 없으면 진행 중인 다른 기능이 있을 때
#   소유권 확인에서 막힌다(범위 없는 기능은 트리 전체를 자기 변경으로 본다).
reopen_drifted_features() {  # → 다시 연 기능 "ID<TAB>경로들" 한 줄씩
  local id files scoped=false
  auto_commit_enabled || scoped=true
  while IFS=$'\t' read -r id files; do
    [[ -z "$id" ]] && continue
    set_feature_fields "$id" "$(jq -cn --arg f "$files" --argjson scoped "$scoped" \
      '{status: "pending", implementedUnder: null, recheck: "drift",
        lastFailure: ("검증 후 변경됨: " + $f), lastFailureDetail: "", lastFailureFingerprint: ""}
       + (if $scoped then {scope: ($f | split(","))} else {} end)')"
    trace_add drift "$(jq -cn --arg id "$id" --arg f "$files" '{feature: $id, result: "reopened", files: $f}')"
    printf '%s\t%s\n' "$id" "$files"
  done < <(drifted_features)
  return 0
}

# 통과한 기능이 검증한 내용 그대로인데 기준선이 다른 파일 — 기준선이 기록을 놓친 것이다(현장 보고 Q1). 그대로 두면 범위 없는
#   기능을 보관할 때 그 파일을 "기준선과 다른 변경" 으로 보고 치워, 통과한 코드가 트리에서 사라진다. 내용이 검증한 해시와 같을 때만
#   담는다(그 뒤 손으로 바뀐 파일은 drift 가 맡는다). 원장 전체를 보므로 git 호출은 묶는다(파일마다 부르지 않는다).
verified_outside_baseline() {  # → 경로 한 줄씩
  auto_commit_enabled && return 0
  has_baseline || return 0
  local candidates path hash
  candidates="$( { git -c core.quotePath=false ls-tree -r "$(baseline_tree)" | awk -F'\t' '{ split($1, meta, " "); print "T\t" $2 "\t" meta[3] }'
                   jq -r --arg deleted "$DELETED_MARK" '[.features[] | select(.status == "passing") | (.verifiedFiles // {}) | to_entries[]
                       | select(.value != $deleted)] | unique_by(.key) | .[] | "V\t\(.key)\t\(.value)"' "$(features_file)"; } \
    | awk -F'\t' '$1 == "T" { blob[$2] = $3; next } blob[$2] != $3 { print $2 "\t" $3 }')"
  [[ -z "$candidates" ]] && return 0
  while IFS=$'\t' read -r path hash; do
    [[ -f "$path" && "$(git hash-object -- "$path")" == "$hash" ]] && printf '%s\n' "$path"
  done <<<"$candidates"
  return 0
}

# 하네스 밖에서 받아들인 변경(커밋 · 통과 기능이 검증한 내용)을 기준선에 담는다 → 담은 경로 한 줄씩. 담지 못하면 멈춘다.
absorb_accepted_into_baseline() {
  local path paths=()
  while IFS= read -r path; do [[ -n "$path" ]] && paths+=("$path"); done < <({ committed_outside_baseline; verified_outside_baseline; } | awk '!seen[$0]++')
  [[ ${#paths[@]} -eq 0 ]] && return 0
  baseline_save "${paths[@]}" || die "$EXIT_CONFIG" "기준선을 맞추지 못했다 — $BASELINE_ERROR"
  printf '%s\n' "${paths[@]}"
}

# 검증 뒤 바뀐 파일 가운데 통과한 기능 둘 이상이 함께 가진 문서(소스가 아닌 파일) — 공용 기록(결정 기록 · 변경 기록 · 목차)으로 보인다.
#   그대로 다시 열면 사람이 한 줄 덧붙일 때마다 그 파일을 가진 통과 기능이 전부 다시 열린다(현장 보고 O10).
#   소스는 넣지 않는다 — 여러 기능이 함께 고친 코드가 바뀌면 다시 검증하는 것이 drift 의 목적이다.
shared_drifted_records() {  # → "경로<TAB>기능, 기능" 한 줄씩
  local path owners
  while IFS= read -r path; do
    [[ -z "$path" ]] && continue
    has_checked_extension "$path" && continue
    owners="$(passing_features_owning "$path" | paste -sd, -)"
    [[ "$owners" == *,* ]] && printf '%s\t%s\n' "$path" "${owners//,/, }"
  done < <(drifted_features | cut -f2 | tr ',' '\n' | sort -u)
  return 0
}

# 이 파일을 검증한 통과 기능 (편집 직후 경고용): ID 한 줄씩
passing_features_owning() {  # passing_features_owning <상대 경로>
  jq -r --arg p "$1" '.features[] | select(.status == "passing" and ((.verifiedFiles // {}) | has($p))) | .id' "$(features_file)"
}
