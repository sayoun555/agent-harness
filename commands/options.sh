#!/usr/bin/env bash
#
# harness options — 선택 기능 안내. 하네스가 기본으로 꺼 둔 기능, 지금 상태, 켜는 법.
#
#   options [--json]          선택 기능마다 무엇 · 언제 쓰나 · 왜 기본은 꺼져 있나 · 범위 · 지금 상태 ·
#                             이 기계 · 설정에서 켜도 도는가
#   options on 이름 [값]       켠다 — .harness/project.json 에 적는다. 값이 필요한 기능(사용량 몫 · 디자인 참고 자료)은 값을 준다
#   options off 이름           끈다 — project.json 에서 그 설정을 지워 기본값으로 돌린다
#   워크스페이스마다 정하는 기능(기능마다 전체 테스트 · 실행 렌즈)은 워크스페이스가 있으면 값 자리에 워크스페이스 이름을 쉼표로 준다
#     (on 은 빼면 켤 수 있는데 꺼진 곳 모두, off 는 빼면 켜진 곳 모두). 그 워크스페이스의 overrides 에 적는다 —
#     워크스페이스의 빌드 · 실행 렌즈 설정은 루트 값을 물려받지 않아 루트에 적으면 아무 데도 닿지 않는다.
#
#   목록은 presets/_options.json 하나다. 하네스는 공개 범용 도구라 환경을 타거나 검증을 줄이는 기능은 기본으로 꺼 둔다.
#   꺼 두기만 하면 있는 줄도 모르니, init · 세션 시작 · 루프 사전 점검이 이 목록으로 켜짐 · 꺼짐을 한 줄로 알린다.
#   켜고 끄는 것은 사람이 정한다(스킬은 사용자가 말할 때만 실행한다). loop run 이 도는 중에는 바꾸지 않는다 —
#   도는 루프는 시작할 때 읽은 설정으로 끝까지 돈다.
#
set -euo pipefail
source "$HARNESS_HOME/lib/common.sh"
source "$HARNESS_HOME/lib/cli.sh"
source "$HARNESS_HOME/lib/sandbox.sh"
source "$HARNESS_HOME/lib/options.sh"
require_commands jq
project_is_plugged_in || die "$EXIT_CONFIG" "이 프로젝트에 하네스가 없다 (harness init)"
cd "$PROJECT_ROOT"

cmd_list() {
  local states
  states="$(options_state_json)"
  if has_flag --json "$@"; then printf '%s\n' "$states"; return; fi
  echo "선택 기능 — 하네스는 아래 기능을 기본으로 꺼 둔다(이유는 항목마다). 켜기: harness options on 이름 [값] · 끄기: harness options off 이름"
  jq -r '.[] |
    (.workspaces // false) as $ws
    | "\n[\(if .enabled then "켜짐" else "꺼짐" end)] \(.title) (\(.id))"
    + (if $ws then
         " — 켜진 곳: \(.current | if length > 0 then join(", ") else "없음" end) / 꺼진 곳: \(.missing | if length > 0 then join(", ") else "없음" end)"
       elif .enabled and .kind != "bool" and .kind != "equals" then " — 지금: \(.current | if type == "array" then join(", ") else tostring end)" else "" end)
    + "\n  무엇: \(.what)"
    + "\n  언제 켜나: \(.when)"
    + "\n  왜 기본은 꺼짐: \(.whyOff)"
    + "\n  범위: \(.scope)"
    + (if .ready == null then ""
       elif .problem == "" then "\n  이 기계 · 설정: 켜면 돈다"
       else "\n  ⚠️ 이 기계 · 설정: \(.problem)" end)
    + (if .ready == null and .problem != "" then "\n  ⚠️ \(.problem)" else "" end)
    + (if .advice != "" then "\n  ⚠️ 함께 볼 것: \(.advice)" else "" end)
    + (if $ws then
         (if (.missing | length) > 0 then "\n  켜기: harness options on \(.id) [워크스페이스,…]  (빼면 꺼진 곳 모두: \(.missing | join(", ")))" else "" end)
         + (if .enabled then "\n  끄기: harness options off \(.id) [워크스페이스,…]" else "" end)
       elif .enabled then "\n  끄기: harness options off \(.id)"
       elif .on == null then "\n  켜기: \(.example)  (\(.value))"
       else "\n  켜기: harness options on \(.id)" + (if .value then " [\(.value)]" else "" end) end)' <<<"$states"
}

option_of() {  # option_of <id> → 카탈로그 항목 (없으면 멈춘다)
  local option
  option="$(jq -c --arg id "$1" '.options[] | select(.id == $id)' "$OPTIONS_CATALOG")"
  [[ -n "$option" ]] || die "$EXIT_USAGE" "그런 선택 기능이 없다: $1 (있는 것: $(jq -r '[.options[].id] | join(", ")' "$OPTIONS_CATALOG"))"
  printf '%s\n' "$option"
}

# 켤 값 → JSON. 값을 주지 않으면 카탈로그의 on 값, 값이 꼭 필요한 기능이면 예를 보여 주고 멈춘다.
value_json() {  # value_json <항목 JSON> <값>
  local option="$1" value="$2" kind
  kind="$(jq -r .kind <<<"$option")"
  if [[ -z "$value" ]]; then
    jq -e '.on != null' <<<"$option" >/dev/null \
      || die "$EXIT_USAGE" "$(jq -r '"\(.title): 값이 필요하다 — \(.value). 예: \(.example)"' <<<"$option")"
    jq -c .on <<<"$option"
    return
  fi
  case "$kind" in
    bool|equals) die "$EXIT_USAGE" "$(jq -r .title <<<"$option"): 값을 받지 않는다 — harness options on $(jq -r .id <<<"$option")" ;;
    count)   [[ "$value" =~ ^[0-9]+$ && "$value" -ge 2 ]] || die "$EXIT_USAGE" "값이 맞지 않다: '$value' — $(jq -r .value <<<"$option")"
             printf '%s\n' "$value" ;;
    percent) [[ "$value" =~ ^[0-9]+$ && "$value" -ge 1 && "$value" -le 100 ]] || die "$EXIT_USAGE" "값이 맞지 않다: '$value' — $(jq -r .value <<<"$option")"
             printf '%s\n' "$value" ;;
    paths)   split_commas "$value" | lines_to_json ;;
    *)       die "$EXIT_CONFIG" "카탈로그의 kind 를 모른다: $kind" ;;
  esac
}

# 꺼진 값 — 지운 뒤에도 프리셋 · 애드온이 켜 두었으면 project.json 에 이 값을 적어 끈다.
#   카탈로그에 off 가 있으면 그 값(기능마다 전체 테스트의 꺼짐은 "" 가 아니라 audit 이다 — "" 면 루프 끝 전체 테스트까지 꺼진다)
off_value_json() {  # off_value_json <항목 JSON>
  jq -c 'if has("off") then .off
         else {bool: false, equals: "", count: 1, percent: 0, paths: []}[.kind] end' <<<"$1"
}

is_per_workspace() { jq -e '.perWorkspace == true' <<<"$1" >/dev/null && has_workspaces; }   # is_per_workspace <항목 JSON>

# 설정 한 곳(루트 "-" 또는 워크스페이스 이름)에 값을 적는다 / 지운다. 워크스페이스는 그 overrides 에.
set_place() {  # set_place <곳> <경로 JSON> <값 JSON>
  if [[ "$1" == "-" ]]; then
    json_update "$PROJECT_CONFIG" 'setpath($p; $v)' --argjson p "$2" --argjson v "$3"
  else
    json_update "$PROJECT_CONFIG" '(.workspaces[] | select(.name == $n)) |= (.overrides = ((.overrides // {}) | setpath($p; $v)))' \
      --arg n "$1" --argjson p "$2" --argjson v "$3"
  fi
}

# 지우고, 비어 버린 상위 객체도 지운다 — project.json 에 빈 껍데기를 남기지 않는다
unset_place() {  # unset_place <곳> <경로 JSON>
  local prune='delpaths([$p]) | reduce range(($p | length) - 1; 0; -1) as $i (.; if getpath($p[0:$i]) == {} then delpaths([$p[0:$i]]) else . end)'
  if [[ "$1" == "-" ]]; then
    json_update "$PROJECT_CONFIG" "$prune" --argjson p "$2"
  else
    json_update "$PROJECT_CONFIG" "(.workspaces[] | select(.name == \$n)) |= (.overrides = ((.overrides // {}) | $prune) | if .overrides == {} then del(.overrides) else . end)" \
      --arg n "$1" --argjson p "$2"
  fi
}

# 워크스페이스마다 정하는 기능의 대상 — 이름을 주면 그 워크스페이스들(없는 이름이면 멈춘다), 빼면 on 은 꺼진 곳 모두 · off 는 켜진 곳 모두
places_for() {  # places_for <상태 JSON> <이름들|""> <on|off> → 한 줄에 하나
  local state="$1" names="$2" name
  if [[ -n "$names" ]]; then
    while IFS= read -r name; do
      find_workspace "$name" || die "$EXIT_USAGE" "그런 워크스페이스가 없다: $name (있는 것: $(workspace_names_text))"
      printf '%s\n' "$name"
    done < <(split_commas "$names")
    return 0
  fi
  if [[ "$3" == on ]]; then
    jq -e '(.applicable | length) > 0' <<<"$state" >/dev/null || die "$EXIT_USAGE" "$(jq -r '"\(.title): \(.needsMissing)"' <<<"$state")"
    jq -e '(.missing | length) > 0' <<<"$state" >/dev/null || die "$EXIT_USAGE" "$(jq -r '"\(.title): 켤 수 있는 곳은 이미 모두 켜져 있다(\(.current | join(", ")))"' <<<"$state")"
    jq -r '.missing[]' <<<"$state"
  else
    jq -e '(.current | length) > 0' <<<"$state" >/dev/null || die "$EXIT_USAGE" "$(jq -r '"\(.title): 켜진 곳이 없다"' <<<"$state")"
    jq -r '.current[]' <<<"$state"
  fi
}

refuse_while_loop_runs() {
  local lock pid
  lock="$PROJECT_HARNESS_DIR/loop.lock"
  [[ -f "$lock" ]] || return 0
  pid="$(head -1 "$lock" 2>/dev/null || true)"
  [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null \
    && die "$EXIT_USAGE" "loop run 이 도는 중이다(pid $pid) — 도는 루프는 시작할 때의 설정으로 끝까지 돈다. 끝난 뒤 바꾼다"
  return 0
}

# 바꾼 설정을 다시 읽어 그 기능의 상태를 본다 (이 셸의 설정 캐시를 비운다)
reload_state_of() {  # reload_state_of <id>
  RESOLVED_CONFIG=""
  options_state_json | jq -c --arg id "$1" '.[] | select(.id == $id)'
}

remind_commit() {  # 프로젝트 설정이 git 에 잡히면 커밋하라고 한다 (로컬 설치는 무시 목록이라 잡히지 않는다)
  git check-ignore -q "$PROJECT_CONFIG" 2>/dev/null && return 0
  echo "   .harness/project.json 을 커밋한다 — 팀원 · 다른 기계의 루프가 같은 설정을 받는다"
}

cmd_on() {
  local id="${1:-}" value="${2:-}" option path value_json state places=() place
  [[ -n "$id" ]] || die "$EXIT_USAGE" "사용: harness options on 이름 [값] (목록: harness options)"
  option="$(option_of "$id")"
  path="$(jq -c .path <<<"$option")"
  if is_per_workspace "$option"; then   # 값 자리는 워크스페이스 이름들이다
    value_json="$(value_json "$option" "")"
    while IFS= read -r place; do places+=("$place"); done < <(places_for "$(reload_state_of "$id")" "$value" on)
    [[ ${#places[@]} -gt 0 ]] || exit "$EXIT_USAGE"   # places_for 가 멈추며 이유를 적었다
    refuse_while_loop_runs
    for place in "${places[@]}"; do set_place "$place" "$path" "$value_json"; done
    state="$(reload_state_of "$id")"
    echo "✅ 켰다: $(jq -r .title <<<"$option") — 워크스페이스 $(join_places "${places[@]}") 의 overrides.$(jq -r 'join(".")' <<<"$path") = $(jq -c . <<<"$value_json")"
    jq -r 'if (.missing | length) > 0 then "   아직 꺼진 곳: \(.missing | join(", "))" else empty end' <<<"$state"
  else
    value_json="$(value_json "$option" "$value")"
    refuse_while_loop_runs
    set_place - "$path" "$value_json"
    state="$(reload_state_of "$id")"
    echo "✅ 켰다: $(jq -r .title <<<"$option") — .harness/project.json 의 $(jq -r 'join(".")' <<<"$path") = $(jq -c . <<<"$value_json")"
  fi
  jq -r 'if .problem != "" then "⚠️ 켰지만 지금은 쓰이지 않는다: \(.problem)" else empty end' <<<"$state"
  jq -r 'if .advice != "" then "⚠️ 함께 볼 것: \(.advice)" else empty end' <<<"$state"
  jq -r '"   범위: \(.scope)"' <<<"$option"
  remind_commit
}

cmd_off() {
  local id="${1:-}" names="${2:-}" option path places=() place
  [[ -n "$id" ]] || die "$EXIT_USAGE" "사용: harness options off 이름 (목록: harness options)"
  option="$(option_of "$id")"
  path="$(jq -c .path <<<"$option")"
  if is_per_workspace "$option"; then
    while IFS= read -r place; do places+=("$place"); done < <(places_for "$(reload_state_of "$id")" "$names" off)
    [[ ${#places[@]} -gt 0 ]] || exit "$EXIT_USAGE"
  else
    [[ -z "$names" ]] || die "$EXIT_USAGE" "$(jq -r .title <<<"$option"): 끌 때는 값을 받지 않는다 — harness options off $id"
    places=(-)
    # 이미 꺼져 있으면 설정을 건드리지 않는다. 경로를 함께 쓰는 기능(loop.mode 의 경량 · 단독)은 지우면 켜져 있는 다른 쪽이 꺼진다
    #   — 단독 모드에서 off light 가 loop.mode 를 지워 표준으로 돌렸다(단독 모드를 목록에 넣으며 찾았다)
    if ! reload_state_of "$id" | jq -e '.enabled' >/dev/null; then
      reload_state_of "$id" | jq -r --argjson p "$path" '"이미 꺼져 있다: \(.title)"
        + (if (.current // "") != "" and .kind == "equals" then " — 지금 \($p | join(".")) = \(.current | tojson)" else "" end)'
      return 0
    fi
  fi
  refuse_while_loop_runs
  for place in "${places[@]}"; do
    unset_place "$place" "$path"
    # 지운 뒤에도 프리셋 · 애드온이 켜 두었으면 꺼진 값을 적는다
    if reload_state_of "$id" | jq -e --arg n "$place" 'if .workspaces then (.current | index($n)) != null else .enabled end' >/dev/null; then
      set_place "$place" "$path" "$(off_value_json "$option")"
    fi
  done
  if is_per_workspace "$option"; then
    echo "⏹ 껐다: $(jq -r .title <<<"$option") — 워크스페이스 $(join_places "${places[@]}") 를 기본값으로 돌렸다"
  else
    echo "⏹ 껐다: $(jq -r .title <<<"$option") — 기본값으로 돌렸다"
  fi
  remind_commit
}

join_places() { local IFS=,; printf '%s\n' "$*" | sed 's/,/, /g'; }   # join_places <곳...> → "a, b"

case "${1:-list}" in
  list|--json) [[ "${1:-}" == list ]] && shift; cmd_list "$@" ;;
  on)          shift; cmd_on "$@" ;;
  off)         shift; cmd_off "$@" ;;
  *)           die "$EXIT_USAGE" "사용: harness options [--json] | on 이름 [값] | off 이름" ;;
esac
