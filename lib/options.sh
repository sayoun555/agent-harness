#!/usr/bin/env bash
#
# options.sh — 선택 기능 안내. source 전용. lib/sandbox.sh 가 필요하다(이 기계에서 샌드박스를 켤 수 있는가).
#
# 목록은 presets/_options.json 하나다 — 안내(무엇 · 언제 · 왜 기본은 꺼짐 · 범위)와 켜는 법(설정 경로 · 값)이 함께 있다.
#   하네스는 공개 범용 도구라 환경을 타거나 검증을 줄이거나 값이 사람마다 다른 기능은 기본으로 꺼 둔다.
#   꺼 두기만 하면 쓰는 사람이 그런 기능이 있는 줄도, 지금 꺼져 있는 줄도 모른다(사용자가 "하네스는 기본 샌드박스지?" 라고
#   물을 때까지 몰랐다). 그래서 harness options · init · 세션 시작 · 루프 사전 점검이 이 목록으로 상태를 알린다.
#

readonly OPTIONS_CATALOG="$HARNESS_HOME/presets/_options.json"

# 해석한 설정 기준으로 선택 기능마다 상태 → [{id, title, …카탈로그, current, enabled, problem}]
#   enabled 는 kind 로 정한다(설정 문자열을 jq 로 eval 하지 않는다 — 목록에 식을 두면 그 식이 틀려도 모른다).
#   problem: 켜도 이 기계 · 설정에서 돌지 않는 이유(없으면 "") — 켜기 전에 알아야 한다.
options_state_json() {
  load_config
  local states id problems='{}'
  states="$(jq -c --argjson cfg "$RESOLVED_CONFIG" '
    .options | map(. as $o | ($cfg | getpath($o.path)) as $v
      | . + {current: $v, enabled: (
          if $o.kind == "bool" then $v == true
          elif $o.kind == "equals" then $v == $o.on
          elif $o.kind == "count" then ($v | if type == "number" then . else 1 end) > 1
          elif $o.kind == "percent" then ($v | if type == "number" then . else 0 end) > 0
          elif $o.kind == "paths" then ($v | if type == "array" then length else 0 end) > 0
          else false end)})' "$OPTIONS_CATALOG")"
  while IFS= read -r id; do
    [[ -n "$id" ]] && problems="$(jq -c --arg id "$id" --arg p "$(option_problem "$id")" '. + {($id): $p}' <<<"$problems")"
  done < <(jq -r '.[] | select(.ready != null) | .id' <<<"$states")
  # 다른 기능이 켜져 있어 쓰이지 않는 기능(경량 모드 → 병렬 구현)도 problem 으로 알린다
  jq -c --argjson p "$problems" '
    ([.[] | select(.enabled) | (.overrides // {}) | to_entries[]] | from_entries) as $over
    | map(. + {problem: ([($p[.id] // ""), (if .enabled then ($over[.id] // "") else "" end)] | map(select(. != "")) | join(" · "))})' <<<"$states"
}

# option_problem <id> → 켜도 돌지 않는 이유 한 줄 (돌면 빈 출력)
option_problem() {
  case "$1" in
    sandbox) sandbox_platform_problem ;;
    runtime)
      jq -r '
        .runtime as $r
        | if (($r.screens // []) | length) == 0 then "찍을 화면 명령(runtime.screens)이 없다 — android · nextjs 프리셋에는 있다. 다른 스택은 project.json 에 적는다"
          elif ([($r.setup // [])[], ($r.screens // [])[] | .command] + [$r.log] | map(. // "") | any(contains("{appId}"))) and (($r.appId // "") == "")
          then "앱 id(runtime.appId)가 비어 있다 — 명령이 {appId} 를 쓴다. project.json 에 적는다"
          else empty end' <<<"$RESOLVED_CONFIG" ;;
  esac
  return 0
}

# 한 줄 요약 — 세션 시작 · 루프 사전 점검 · init 이 쓴다. 켜진 기능이 돌지 않을 이유가 있으면 붙인다.
options_summary_line() {
  options_state_json | jq -r '
    def titles(f): [.[] | select(f) | .title] | join(" · ");
    "선택 기능 — 켜짐: " + (titles(.enabled) | if . == "" then "없음" else . end)
    + " / 꺼짐: " + (titles(.enabled | not) | if . == "" then "없음" else . end)
    + " (무엇인지 · 켜는 법: harness options)"
    + ([.[] | select(.enabled and .problem != "") | " ⚠️ \(.title): \(.problem)"] | join(""))'
}
