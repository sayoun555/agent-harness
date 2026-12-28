#!/usr/bin/env bash
#
# options.sh — 선택 기능 안내. source 전용. lib/sandbox.sh 가 필요하다(이 기계에서 샌드박스를 켤 수 있는가).
#
# 목록은 presets/_options.json 하나다 — 안내(무엇 · 언제 · 왜 기본은 꺼짐 · 범위)와 켜는 법(설정 경로 · 값)이 함께 있다.
#   하네스는 공개 범용 도구라 환경을 타거나 검증을 줄이거나 값이 사람마다 다른 기능은 기본으로 꺼 둔다.
#   꺼 두기만 하면 쓰는 사람이 그런 기능이 있는 줄도, 지금 꺼져 있는 줄도 모른다(사용자가 "하네스는 기본 샌드박스지?" 라고
#   물을 때까지 몰랐다). 그래서 harness options · init · 세션 시작 · 루프 사전 점검이 이 목록으로 상태를 알린다.
#
# 워크스페이스마다 정하는 기능(perWorkspace — 빌드 · 실행 렌즈 설정)은 워크스페이스마다 읽는다.
#   워크스페이스의 설정은 루트의 build · runtime 을 물려받지 않는다(lib/workspaces.sh). 루트 값만 보면
#   모노레포에서 "꺼짐" 이라고 잘못 알리고, 켜도 아무 워크스페이스에도 닿지 않는다(현장 보고 X1 을 보다 찾았다).
#

readonly OPTIONS_CATALOG="$HARNESS_HOME/presets/_options.json"

# 설정 묶음 → {"-": 루트 설정, <워크스페이스>: 그 설정, …} (워크스페이스가 없으면 루트 하나)
options_configs_json() {
  load_config
  local i=0 names=""
  if has_workspaces; then
    prepare_workspaces "${WS_NAMES[@]}"
    names="$(printf '%s\n' "${WS_NAMES[@]}")"
  fi
  {
    printf '%s\n' "$ROOT_RESOLVED_CONFIG"
    while (( i < ${#WS_NAMES[@]} )); do printf '%s\n' "${WS_CONFIGS[$i]}"; i=$((i + 1)); done
  } | jq -cn --arg names "$names" '
    [inputs] as $c | ($names | split("\n") | map(select(. != ""))) as $n
    | {"-": $c[0]} + ([range(0; $n | length) as $i | {($n[$i]): $c[$i + 1]}] | add // {})'
}

# 해석한 설정 기준으로 선택 기능마다 상태 → [{id, title, …카탈로그, current, enabled, problem, advice}]
#   enabled 는 kind 로 정한다(설정 문자열을 jq 로 eval 하지 않는다 — 목록에 식을 두면 그 식이 틀려도 모른다).
#   perWorkspace 기능은 워크스페이스마다 본다: current 는 켜진 곳 이름들, missing 은 켤 수 있는데 꺼진 곳(needs 가 채워진 곳).
#   problem: 켜도 이 기계 · 설정에서 돌지 않는 이유(없으면 "") — 켜기 전에 알아야 한다.
#   advice: 켜진 기능이 함께 켜기를 권하는 기능(recommends)이 꺼진 곳이 있으면 그 이유와 켜는 법.
options_state_json() {
  local configs states id problems='{}' cfg_file
  configs="$(options_configs_json)"
  # 해석한 설정(루트 + 워크스페이스마다)은 파일로 넘긴다 — 명령줄 인자(--argjson)로 넘기면 워크스페이스 둘에서 Windows 의
  #   명령줄 한도(약 3만 2천 자)를 넘어 "Argument list too long" 으로 비었다(T32, Windows CI).
  cfg_file="$(temp_file)"
  printf '%s' "$configs" > "$cfg_file"
  states="$(jq -c --slurpfile cfgsfile "$cfg_file" '$cfgsfile[0] as $cfgs |
    def on_value($o; $v):
      if $o.kind == "bool" then $v == true
      elif $o.kind == "equals" then $v == $o.on
      elif $o.kind == "count" then ($v | if type == "number" then . else 1 end) > 1
      elif $o.kind == "percent" then ($v | if type == "number" then . else 0 end) > 0
      elif $o.kind == "paths" then ($v | if type == "array" then length else 0 end) > 0
      else false end;
    def filled: if type == "array" then length > 0 elif type == "string" then . != "" else . != null end;
    (($cfgs | keys | length) > 1) as $ws
    | .options | map(. as $o
      | if ($o.perWorkspace // false) then
          # 워크스페이스 프로젝트의 루트는 그 설정이 뜻을 갖거나 켜져 있을 때만 센다(루트에는 보통 빌드 명령이 없다)
          [$cfgs | to_entries[]
            | {name: .key, on: on_value($o; .value | getpath($o.path)),
               applies: ($o.needs == null or (.value | getpath($o.needs) | filled))}
            | select(($ws | not) or .name != "-" or .on or .applies)] as $places
          | ([$places[] | select(.on) | .name]) as $on
          | . + {current: (if $ws then $on else ($cfgs["-"] | getpath($o.path)) end),
                 enabled: (($on | length) > 0),
                 workspaces: $ws,
                 applicable: [$places[] | select(.applies) | .name],
                 missing: [$places[] | select(.applies and (.on | not)) | .name]}
        else
          ($cfgs["-"] | getpath($o.path)) as $v | . + {current: $v, enabled: on_value($o; $v)}
        end)' "$OPTIONS_CATALOG")"
  while IFS= read -r id; do
    [[ -n "$id" ]] && problems="$(jq -c --arg id "$id" \
      --arg p "$(option_problem "$id" "$(jq -c --arg id "$id" '.[] | select(.id == $id)' <<<"$states")" "$cfg_file")" \
      '. + {($id): $p}' <<<"$problems")"
  done < <(jq -r '.[] | select(.ready != null) | .id' <<<"$states")
  # 다른 기능이 켜져 있어 쓰이지 않는 기능(경량 모드 → 병렬 구현)도 problem 으로 알린다
  rm -f "$cfg_file"
  jq -c --argjson p "$problems" '
    ([.[] | select(.enabled) | (.overrides // {}) | to_entries[]] | from_entries) as $over
    | map(. + {problem: ([
          (if (.perWorkspace // false) and (.applicable | length) == 0 then (.needsMissing // "") else "" end),
          ($p[.id] // ""),
          (if .enabled then ($over[.id] // "") else "" end)] | map(select(. != "")) | join(" · "))})
    | (map({key: .id, value: .}) | from_entries) as $by
    | map(. + {advice: (if .enabled | not then "" else
          [(.recommends // {}) | to_entries[] | $by[.key] as $t
           | select($t != null)
           | ($t.missing // (if $t.enabled then [] else ["-"] end)) as $off
           | select(($off | length) > 0)
           | .value + ". "
             + (if $t.workspaces then "꺼진 곳: \($off | join(" · ")). 켜기: harness options on \($t.id) \($off | join(","))"
                else "켜기: harness options on \($t.id)" end)]
          | join(" · ") end)})' <<<"$states"
}

# option_problem <id> <그 기능의 상태 JSON> <설정 묶음 파일> → 켜도 돌지 않는 이유 한 줄 (돌면 빈 출력). 설정 묶음은 파일로 받는다(T32)
option_problem() {
  case "$1" in
    sandbox) sandbox_platform_problem ;;
    runtime)   # 찍을 화면이 없는 경우는 needsMissing 이 알린다. 여기서는 켤 수 있는 곳마다 앱 id 를 본다
      jq -r --slurpfile cfgsfile "$3" '$cfgsfile[0] as $cfgs |
        .workspaces as $ws
        | [.applicable[] as $n | $cfgs[$n].runtime as $r
           | select(([($r.setup // [])[], ($r.screens // [])[] | .command] + [$r.log] | map(. // "") | any(contains("{appId}")))
                    and (($r.appId // "") == ""))
           | (if $ws then "\($n): " else "" end) + "앱 id(runtime.appId)가 비어 있다 — 명령이 {appId} 를 쓴다. project.json 에 적는다"]
        | join(" · ")' <<<"$2" ;;
  esac
  return 0
}

# 한 줄 요약 — 세션 시작 · 루프 사전 점검 · init 이 쓴다. 켜진 기능이 돌지 않을 이유 · 함께 켤 것이 있으면 붙인다.
#   워크스페이스마다 정하는 기능은 켜진 곳을 괄호로 적는다 — 일부만 켜져 있으면 "켜짐" 만으로는 어디서 도는지 모른다.
options_summary_line() {
  options_state_json | jq -r '
    def named: .title + (if (.workspaces // false) and .enabled then "(\(.current | join(", ")))" else "" end);
    def titles(f): [.[] | select(f) | named] | join(" · ");
    "선택 기능 — 켜짐: " + (titles(.enabled) | if . == "" then "없음" else . end)
    + " / 꺼짐: " + (titles(.enabled | not) | if . == "" then "없음" else . end)
    + " (무엇인지 · 켜는 법: harness options)"
    + ([.[] | select(.enabled and .problem != "") | " ⚠️ \(.title): \(.problem)"] | join(""))
    + ([.[] | select(.enabled and .advice != "") | " ⚠️ \(.title): \(.advice)"] | join(""))'
}
