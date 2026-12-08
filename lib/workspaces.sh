#!/usr/bin/env bash
#
# workspaces.sh — 폴더마다 스택이 다른 저장소(워크스페이스). source 전용. lib/common.sh 가 source 한다.
#
#   project.json:  "workspaces": [{"name": "server", "dir": "server", "preset": "spring", "addons": [], "overrides": {}}]
#
#   워크스페이스의 설정 = defaults → 그 preset → 애드온(루트 것 + 자기 것, 배열은 이어 붙임)
#                        → project.json(preset · addons · workspaces · build · app · runtime 은 빼고) → overrides
#     project.json 의 나머지(loop · state · guard · approval · design.docsDir …)는 어느 설정에서 읽어도 같다.
#     그래서 루트로 되돌리기를 하나 빠뜨려도 원장 위치 · 실패 기록 같은 프로젝트 전체 값은 어긋나지 않는다.
#     build · app · runtime 은 폴더에 묶여 물려받지 않는다. 루트 build 는 어느 워크스페이스에도 없는 파일의 것이다.
#     overrides 에는 프로젝트 전체 값(loop · state · guard · governingDoc · figma · designDocsDir · rules.driftIgnore ·
#     design.docsDir · review.maxDiffLines)을 적지 못한다. 배열은 지금처럼 통째로 바뀐다.
#   파일은 dir 가 가장 긴 접두사인 워크스페이스를 따른다. 경로 조각 단위로 맞춘다(frontend 는 frontend-admin/ 을 품지 않는다).
#   어디에도 없으면 루트이고, 이름은 - 로 적는다.
#   글롭 · 경로 정규식은 워크스페이스 기준 경로로 먼저, 그다음 저장소 기준 경로로 맞춘다(프리셋은 저장소 루트 기준으로 쓰여 있다).
#
#   설정은 RESOLVED_CONFIG 하나다. 워크스페이스 설정으로 바꾼 셸은 use_root_config 로 되돌린다.
#   바꾼 채로 끝내기 싫은 곳은 ( use_workspace W; … ) 처럼 서브셸 안에서 바꾼다 — 나가면 저절로 루트다.
#   bash 3.2 에는 연관 배열이 없어 같은 순서의 배열(WS_*)로 둔다. 워크스페이스 설정은 처음 쓸 때 만든다.
#

readonly ROOT_WORKSPACE="-"
readonly WORKSPACE_ROW_SEP=$'\037'

ACTIVE_WORKSPACE="$ROOT_WORKSPACE"
WS_NAMES=()
WS_DIRS=()
WS_PRESETS=()
WS_LAYER_FILES=()   # 프리셋 파일 + 애드온 파일, 한 줄에 하나
WS_CONFIGS=()       # 해석한 설정 (처음 쓸 때 채운다)

# ── 목록 읽기 · 검사 ────────────────────────────────────────────────
# 검사를 통과하면 "이름 · dir · preset · 애드온(쉼표)" 행, 아니면 "!" 로 시작하는 문제 행을 낸다.
readonly JQ_WORKSPACE_ROWS='
  def kebab: type == "string" and test("^[a-z0-9]+(-[a-z0-9]+)*$");
  def trimdir: if type == "string" then sub("/+$"; "") else . end;
  def dir_problem:
    if type != "string" or (trimdir | . == "" or . == ".") then "dir 에 저장소 안의 폴더를 저장소 기준 상대 경로로 적는다"
    elif test("[[:cntrl:]]") then "dir 에 제어 문자(줄바꿈 등)를 쓰지 않는다"
    elif startswith("/") or test("^[A-Za-z]:") then "dir 는 저장소 기준 상대 경로다 (/ 로 시작하지 않는다)"
    elif startswith("-") then "dir 는 - 로 시작하지 않는다 (명령의 옵션으로 읽힌다)"
    elif test("(^|/)\\.\\.?(/|$)") or test("\\\\") or test("//") then "dir 에 . · .. · \\ · // 를 쓰지 않는다"
    else empty end;
  def project_wide:
    . as $o
    | [ ("loop", "state", "guard", "governingDoc", "figma", "designDocsDir", "flowDocs", "preset", "addons", "workspaces")
        | select(. as $k | $o | has($k)) ]
      + [ (["rules", "driftIgnore"], ["design", "docsDir"], ["review", "maxDiffLines"])
          | select(. as $p | ($o[$p[0]] | type) == "object" and ($o[$p[0]] | has($p[1]))) | join(".") ];
  def problems_of($i):
    if type != "object" then ["workspaces[\($i)] 는 {name, dir, preset, addons, overrides} 객체다"]
    else (if (.name | kebab) then .name else "workspaces[\($i)]" end) as $label
      | [ (if (.name | kebab) then empty else "\($label): name 은 영문 소문자 kebab-case 다" end),
          (.dir | dir_problem | "\($label): \(.)"),
          (if ((.preset // "") | type) == "string" then empty else "\($label): preset 은 프리셋 이름 하나다" end),
          (if ((.addons // []) | type == "array" and all(.[]; type == "string")) then empty else "\($label): addons 는 애드온 이름 배열이다" end),
          (if ((.overrides // {}) | type) != "object" then "\($label): overrides 는 객체다"
           else (.overrides // {}) | project_wide[] | "\($label): overrides 에 프로젝트 전체 값 \(.) 을 적을 수 없다 — project.json 에 적는다" end) ]
    end;
  (if (.addons | type) == "array" then .addons else [] end) as $root_addons
  | (.workspaces // []) as $ws
  | if ($ws | type) != "array" then "!\u001fworkspaces 는 배열이다 — [{name, dir, preset, addons, overrides}]"
    else
      ( [ $ws | to_entries[] | .key as $i | .value | problems_of($i)[] ]
        + [ [$ws[] | objects | .name | select(kebab)] | group_by(.)[] | select(length > 1) | "같은 이름의 워크스페이스가 둘 이상이다: \(.[0])" ]
        + [ [$ws[] | objects | .dir | strings | trimdir] | group_by(.)[] | select(length > 1) | "같은 dir 의 워크스페이스가 둘 이상이다: \(.[0])" ]
      ) as $problems
      | if ($problems | length) > 0 then $problems[] | "!\u001f\(.)"
        else $ws[]
          | ($root_addons + [(.addons // [])[] | select(. as $a | $root_addons | index($a) | not)]) as $addons
          | "\(.name)\u001f\(.dir | trimdir)\u001f\(if (.preset // "") == "" then "generic" else .preset end)\u001f\($addons | join(","))"
        end
    end'

load_workspaces() {
  WS_NAMES=(); WS_DIRS=(); WS_PRESETS=(); WS_LAYER_FILES=(); WS_CONFIGS=()
  local line problems=() name dir preset addons layers addon file list
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    if [[ "$line" == "!$WORKSPACE_ROW_SEP"* ]]; then problems+=("${line#*"$WORKSPACE_ROW_SEP"}"); continue; fi
    IFS="$WORKSPACE_ROW_SEP" read -r name dir preset addons <<<"$line"
    file="$(preset_file_for "$preset")"
    [[ -f "$file" ]] || { problems+=("$name: 프리셋이 없다: $preset ($file)"); continue; }
    layers="$file"
    list=()
    IFS=',' read -r -a list <<<"$addons"
    for addon in ${list[@]+"${list[@]}"}; do
      file="$(addon_file_for "$addon")"
      [[ -f "$file" ]] || { problems+=("$name: 애드온이 없다: $addon ($file)"); continue; }
      layers="$layers"$'\n'"$file"
    done
    WS_NAMES+=("$name"); WS_DIRS+=("$dir"); WS_PRESETS+=("$preset"); WS_LAYER_FILES+=("$layers"); WS_CONFIGS+=("")
  done < <(jq -r "$JQ_WORKSPACE_ROWS" "$PROJECT_CONFIG")
  [[ ${#problems[@]} -eq 0 ]] && return 0
  die "$EXIT_CONFIG" "워크스페이스 설정이 틀렸다 ($PROJECT_CONFIG) — $(printf '%s; ' "${problems[@]}" | sed 's/; $//')"
}

has_workspaces() { load_config; [[ ${#WS_NAMES[@]} -gt 0 ]]; }

find_workspace() {  # find_workspace <이름> → WS_INDEX (없으면 1)
  local i=0
  while (( i < ${#WS_NAMES[@]} )); do
    [[ "${WS_NAMES[$i]}" == "$1" ]] && { WS_INDEX="$i"; return 0; }
    i=$((i + 1))
  done
  return 1
}

workspace_names_text() { local IFS=,; printf '%s\n' "${WS_NAMES[*]:-}"; }

# 이 워크스페이스의 설정을 처음 쓸 때 만든다(이미 있으면 그대로). 바꾸지는 않는다.
resolve_workspace_config() {  # resolve_workspace_config <번호>
  local i="$1" layers=() line
  [[ -n "${WS_CONFIGS[$i]:-}" ]] && return 0
  while IFS= read -r line; do [[ -n "$line" ]] && layers+=("$line"); done <<<"${WS_LAYER_FILES[$i]}"
  WS_CONFIGS[$i]="$(jq -s --arg name "${WS_NAMES[$i]}" "$JQ_STACK_LAYERS$JQ_LANGUAGE_LAYER"'
    .[-1] as $project
    | (first($project.workspaces[] | select(.name == $name)) | .overrides // {}) as $overrides
    | with_language(reduce .[2:-1][] as $addon (.[0] * .[1]; stack(.; $addon));
        ($project | del(.preset, .addons, .workspaces, .build, .app, .runtime)) * $overrides)' \
    "$DEFAULTS_FILE" "${layers[@]}" "$PROJECT_CONFIG")" \
    || die "$EXIT_CONFIG" "워크스페이스 ${WS_NAMES[$i]} 의 설정 병합 실패 — JSON 문법을 확인하라: $PROJECT_CONFIG"
  local problem
  problem="$(language_problem "${WS_CONFIGS[$i]}")"
  [[ -z "$problem" ]] || die "$EXIT_CONFIG" "워크스페이스 ${WS_NAMES[$i]}: $problem"
}

# 서브셸에서 바꿔 읽기 전에 부모 셸에서 미리 만들어 둔다(서브셸에서 만든 설정은 나오면 사라진다).
prepare_workspaces() {  # prepare_workspaces <이름|->...
  local name
  for name in "$@"; do
    [[ "$name" == "$ROOT_WORKSPACE" ]] && continue
    find_workspace "$name" && resolve_workspace_config "$WS_INDEX"
  done
  return 0
}

# ── 설정 바꾸기 ─────────────────────────────────────────────────────
use_root_config() {
  [[ -n "$ROOT_RESOLVED_CONFIG" ]] && RESOLVED_CONFIG="$ROOT_RESOLVED_CONFIG"
  ACTIVE_WORKSPACE="$ROOT_WORKSPACE"
  return 0
}

use_workspace() {  # use_workspace <이름|-> — 이 셸의 설정(cfg 가 읽는 것)을 그 워크스페이스의 것으로
  load_config
  [[ "$1" == "$ROOT_WORKSPACE" ]] && { use_root_config; return 0; }
  find_workspace "$1" || die "$EXIT_CONFIG" "그런 워크스페이스가 없다: $1 (있는 것: $(workspace_names_text))"
  resolve_workspace_config "$WS_INDEX"
  RESOLVED_CONFIG="${WS_CONFIGS[$WS_INDEX]}"
  ACTIVE_WORKSPACE="$1"
}

# 파일 하나가 어느 워크스페이스인가: FOUND_WORKSPACE(이름 또는 -) · FOUND_WORKSPACE_DIR · FOUND_RELATIVE(워크스페이스 기준 경로)
#   출력 대신 변수에 담는다 — 파일마다 서브셸을 띄우지 않게(Windows 에서는 프로세스 하나가 비싸다).
locate_workspace() {  # locate_workspace <저장소 기준 경로>
  load_config
  local path="${1#./}" i=0 dir best=-1 best_length=0
  while (( i < ${#WS_DIRS[@]} )); do
    dir="${WS_DIRS[$i]}"
    if [[ "$path" == "$dir" || "$path" == "$dir"/* ]] && (( ${#dir} > best_length )); then best="$i"; best_length="${#dir}"; fi
    i=$((i + 1))
  done
  FOUND_INDEX="$best"
  if (( best < 0 )); then
    FOUND_WORKSPACE="$ROOT_WORKSPACE"; FOUND_WORKSPACE_DIR=""; FOUND_RELATIVE="$1"
    return 0
  fi
  FOUND_WORKSPACE="${WS_NAMES[$best]}"; FOUND_WORKSPACE_DIR="${WS_DIRS[$best]}"
  FOUND_RELATIVE="${path#"$FOUND_WORKSPACE_DIR"}"; FOUND_RELATIVE="${FOUND_RELATIVE#/}"
}

workspace_for_path() { locate_workspace "$1"; printf '%s\n' "$FOUND_WORKSPACE"; }

# 파일의 워크스페이스 설정으로 바꾼다. 바꿨으면 0, 이미 그 설정이면 1 — 읽어 둔 규칙을 다시 읽을지 정한다.
use_workspace_for_path() {  # use_workspace_for_path <저장소 기준 경로>
  locate_workspace "$1"
  [[ "$FOUND_WORKSPACE" == "$ACTIVE_WORKSPACE" ]] && return 1
  use_workspace "$FOUND_WORKSPACE"
  return 0
}

# 글롭을 워크스페이스 기준 경로로 먼저, 그다음 저장소 기준 경로로 맞춘다. 루트 파일은 한 번만 맞춘다.
ws_path_matches_any() {  # ws_path_matches_any <저장소 기준 경로> <glob...>
  local path="$1"; shift
  locate_workspace "$path"
  [[ "$FOUND_WORKSPACE" != "$ROOT_WORKSPACE" ]] && path_matches_any "$FOUND_RELATIVE" "$@" && return 0
  path_matches_any "$path" "$@"
}

# ── 그 폴더에서 도는 명령 ────────────────────────────────────────────
workspace_dir_command() {  # workspace_dir_command <이름|-> <명령> → 루트면 그대로, 워크스페이스면 cd <dir> && 명령 (빈 명령이면 빈 출력)
  [[ -z "$2" ]] && return 0
  [[ "$1" == "$ROOT_WORKSPACE" ]] && { printf '%s\n' "$2"; return 0; }
  find_workspace "$1" || return 1
  printf 'cd %q && %s\n' "${WS_DIRS[$WS_INDEX]}" "$2"
}

workspace_cfg() { ( use_workspace "$1"; cfg "$2" ); }   # workspace_cfg <이름|-> <jq-경로>

workspace_build_command() {  # workspace_build_command <이름|-> <build 키> → 그 폴더에서 도는 빌드 명령 (설정 없으면 빈 출력)
  [[ -n "$(build_files_waiting "$1")" ]] && return 0   # 빌드 파일이 아직 없다 — 건너뛴다
  workspace_dir_command "$1" "$(workspace_cfg "$1" ".build.$2")"
}

# 빌드 명령이 기대는 파일(build.requiresFiles, 그 폴더 기준)이 아직 없으면 빌드 명령(컴파일 · 포맷 · 테스트)을 건너뛴다.
#   새 저장소에서는 골격 기능이 pyproject.toml 같은 빌드 파일을 만들기 전까지 명령이 돌 수 없다(현장 보고 O4) — 사전 점검이
#   막히거나, 사람이 명령을 비워 뒀다가 채우는 사이 지나간 기능이 게이트를 받지 못한다. 만든 기능의 게이트부터 돈다.
#   한 번 생긴 파일(HEAD 나 기준선에 있다)이 없어졌으면 건너뛰지 않는다 — 빌드 파일을 지워 게이트를 피하지 못하게.
build_files_waiting() {  # build_files_waiting <이름|-> → 아직 없는 파일(저장소 기준 경로) 한 줄씩
  local files dir="" file path tree
  files="$( use_workspace "$1"; cfg_lines '.build.requiresFiles' )"
  [[ -z "$files" ]] && return 0
  if [[ "$1" != "$ROOT_WORKSPACE" ]]; then find_workspace "$1" || return 0; dir="${WS_DIRS[$WS_INDEX]%/}/"; fi
  tree="$(jq -r '.tree // empty' "$PROJECT_HARNESS_DIR/baseline.json" 2>/dev/null || true)"
  while IFS= read -r file; do
    [[ -z "$file" ]] && continue
    path="$dir${file#./}"
    [[ -e "$PROJECT_ROOT/$path" ]] && continue
    git -C "$PROJECT_ROOT" cat-file -e "HEAD:$path" 2>/dev/null && continue
    [[ -n "$tree" ]] && git -C "$PROJECT_ROOT" cat-file -e "$tree:$path" 2>/dev/null && continue
    printf '%s\n' "$path"
  done <<<"$files"
  return 0
}

workspace_dir_exists() {  # workspace_dir_exists <이름|->
  [[ "$1" == "$ROOT_WORKSPACE" ]] && return 0
  find_workspace "$1" && [[ -d "$PROJECT_ROOT/${WS_DIRS[$WS_INDEX]}" ]]
}

# 사람이 읽는 이름: "server (server/ · spring)" · 루트는 "루트"
workspace_label() {  # workspace_label <이름|->
  [[ "$1" == "$ROOT_WORKSPACE" ]] && { echo "루트"; return 0; }
  find_workspace "$1" && printf '%s (%s/ · %s)\n' "$1" "${WS_DIRS[$WS_INDEX]}" "${WS_PRESETS[$WS_INDEX]}"
}

# 프리셋까지만: "server (spring)" · 루트는 "루트 (generic)"
workspace_stack_label() {  # workspace_stack_label <이름|->
  local preset
  if [[ "$1" == "$ROOT_WORKSPACE" ]]; then
    preset="$(jq -r '.preset // empty' "$PROJECT_CONFIG" 2>/dev/null || true)"
    printf '루트 (%s)\n' "${preset:-generic}"
    return 0
  fi
  find_workspace "$1" && printf '%s (%s)\n' "$1" "${WS_PRESETS[$WS_INDEX]}"
}

workspaces_summary_json() {  # → [{name, dir, preset}] (사전 점검 결과에 싣는다)
  local i=0
  while (( i < ${#WS_NAMES[@]} )); do
    printf '%s\t%s\t%s\n' "${WS_NAMES[$i]}" "${WS_DIRS[$i]}" "${WS_PRESETS[$i]}"
    i=$((i + 1))
  done | jq -Rsc 'split("\n") | map(select(length > 0) | split("\t") | {name: .[0], dir: .[1], preset: .[2]})'
}

# ── 원장의 워크스페이스 (feature add · edit --workspaces) ─────────────
# require_known_workspaces <a,b> — 모르는 이름이면 멈춘다. 부모 셸에서 부른다($( ) 안에서 멈추면 명령이 계속 간다).
require_known_workspaces() {
  local name
  while IFS= read -r name; do
    [[ -z "$name" || "$name" == "$ROOT_WORKSPACE" ]] && continue
    has_workspaces || die "$EXIT_USAGE" "이 프로젝트에는 워크스페이스가 없다 — --workspaces 는 project.json 에 workspaces 를 둔 뒤에 쓴다"
    find_workspace "$name" || die "$EXIT_USAGE" "그런 워크스페이스가 없다: $name (있는 것: $(workspace_names_text))"
  done < <(split_commas "$1")
  return 0
}

# workspaces_json <a,b> → 원장에 적을 JSON 배열. - (루트)는 적지 않는다 — 폴더 밖 파일을 바꾸면 루트 게이트는 저절로 돈다
workspaces_json() { split_commas "$1" | awk -v root="$ROOT_WORKSPACE" '$0 != root && !seen[$0]++' | lines_to_json; }

# ── 기능의 워크스페이스 ── lib/features.sh · lib/changes.sh 가 필요하다 ──
declared_workspaces() {  # declared_workspaces <id> → 원장에 적힌 워크스페이스
  jq -r --arg id "$1" '.features[] | select(.id == $id) | (.workspaces // [])[]' "$(features_file)"
}

# 이번 변경(기능 범위 안)이 건드린 워크스페이스: 설정 순서로, 어느 워크스페이스에도 없는 파일이 있으면 맨 뒤에 -.
#   이름 바꾸기는 지운 쪽과 만든 쪽을 둘 다 센다(--no-renames) — 두 워크스페이스의 게이트가 함께 돈다.
touched_workspaces() {  # touched_workspaces <id>
  local scope=() path hit=" " name
  while IFS= read -r path; do [[ -n "$path" ]] && scope+=("$path"); done \
    < <(feature_scope "$1")
  while IFS= read -r path; do
    [[ -z "$path" ]] && continue
    locate_workspace "$path"
    [[ "$hit" == *" $FOUND_WORKSPACE "* ]] || hit="$hit$FOUND_WORKSPACE "
  done < <(diff_with_base "--name-only" ${scope[@]+"${scope[@]}"})
  for name in ${WS_NAMES[@]+"${WS_NAMES[@]}"}; do [[ "$hit" == *" $name "* ]] && echo "$name"; done
  [[ "$hit" == *" $ROOT_WORKSPACE "* ]] && echo "$ROOT_WORKSPACE"
  return 0
}

# 이 기능의 게이트 · 기준이 쓰는 설정 = 선언 ∪ 건드린 곳 (선언 순서, 그다음 설정 순서).
#   선언했지만 아직 건드리지 않은 워크스페이스도 넣는다 — 서버 API 를 바꾼 기능은 웹이 여전히 컴파일돼야 끝난다.
#   둘 다 비면(drift 로 다시 연 기능 · 이미 구현돼 있던 기능) 루트와 폴더가 있는 워크스페이스 전부다.
#   루트 하나로 두면 모노레포는 루트 build 가 보통 비어 있어 컴파일 없이 통과한다.
feature_workspaces() {  # feature_workspaces <id>
  has_workspaces || { echo "$ROOT_WORKSPACE"; return 0; }
  local found name
  found="$({ declared_workspaces "$1"; touched_workspaces "$1"; } | awk 'NF && !seen[$0]++')"
  if [[ -n "$found" ]]; then printf '%s\n' "$found"; return 0; fi
  while IFS= read -r name; do workspace_dir_exists "$name" && echo "$name"; done < <(all_config_names)
  return 0
}

FEATURE_WORKSPACES=("$ROOT_WORKSPACE")

# FEATURE_WORKSPACES 를 채우고 그 설정을 미리 만든다. 원장의 이름이 설정에 없으면 멈춘다(사전 점검이 먼저 잡는다).
load_feature_workspaces() {  # load_feature_workspaces <id>
  local name
  FEATURE_WORKSPACES=()
  while IFS= read -r name; do [[ -n "$name" ]] && FEATURE_WORKSPACES+=("$name"); done < <(feature_workspaces "$1")
  [[ ${#FEATURE_WORKSPACES[@]} -gt 0 ]] || FEATURE_WORKSPACES=("$ROOT_WORKSPACE")
  for name in "${FEATURE_WORKSPACES[@]}"; do
    [[ "$name" == "$ROOT_WORKSPACE" ]] || find_workspace "$name" \
      || die "$EXIT_CONFIG" "기능 $1 의 워크스페이스 $name 이(가) 설정에 없다 — 설정에 되살리거나 feature edit $1 --workspaces 로 고친다"
  done
  prepare_workspaces "${FEATURE_WORKSPACES[@]}"
}

# ── 기준의 범위 ─────────────────────────────────────────────────────
# 기준(검증 · 설계 · 기본 동작 점검)은 범위의 설정마다 모아 합친다: 루트(범위에 - 가 있으면) → 워크스페이스(설정 순서).
# 범위가 비면 전부(루트 ∪ 모든 워크스페이스) — 기능 없이 부르는 criteria list · review --criteria · 보고서.
# 구현 프롬프트 · 검증 프롬프트 · 대조표 판정이 같은 함수(feature_workspaces)로 범위를 정해서 대조표 항목이 같다.
CRITERIA_SCOPE=()
# 보안 기준(review.securityCriteria)을 더하는가: all(기능 없이 부름 — 있는 기준을 모두 보인다) · yes · no.
#   기능 범위를 정하는 함수가 같이 정한다 — 구현 지시문 · 검증 지시문 · 대조표 판정이 같은 목록을 본다(docs/design/security-criteria.md)
CRITERIA_SECURITY=all
CRITERIA_SECURITY_ITEMS=""   # 고른 보안 항목(빈칸으로) — 비면 그 스택의 보안 항목 모두

set_criteria_scope() { CRITERIA_SCOPE=("$@"); prepare_workspaces "$@"; }   # set_criteria_scope <이름|->...

set_feature_criteria_scope() {  # set_feature_criteria_scope <id> → FEATURE_WORKSPACES 와 기준 범위 · 보안 기준 여부 · 워크플로우 문서 여부
  load_feature_workspaces "$1"
  set_criteria_scope "${FEATURE_WORKSPACES[@]}"
  set_feature_security_scope "$1"
  set_feature_flow_doc_scope "$1"   # lib/flowdocs.sh — 구현 지시문 · 게이트 · 대조표(DOC)가 같은 값을 본다
}

set_feature_security_scope() {  # set_feature_security_scope <id> → CRITERIA_SECURITY · CRITERIA_SECURITY_ITEMS
  CRITERIA_SECURITY="$(feature_security_state "$1")"
  CRITERIA_SECURITY_ITEMS="$(jq -r --arg id "$1" '[.features[] | select(.id == $id) | (.security.items // [])[]] | join(" ")' "$(features_file)")"
}

# 원장에 보안 표시(security)가 있으면 yes — 설계의 보안 칸 · 사람 · 게이트의 위험 파일 안전망이 붙인다
feature_security_state() {  # feature_security_state <id> → yes | no
  jq -r --arg id "$1" 'if any(.features[]; .id == $id and .security != null) then "yes" else "no" end' "$(features_file)"
}

all_config_names() {   # 루트(-) 그다음 워크스페이스. 워크스페이스가 없으면 - 하나(printf 에 인자가 없으면 빈 줄을 내서 따로 거른다)
  echo "$ROOT_WORKSPACE"
  [[ ${#WS_NAMES[@]} -eq 0 ]] || printf '%s\n' "${WS_NAMES[@]}"
}

scope_config_names() {  # → 범위의 설정 이름: 루트(-) 먼저, 그다음 워크스페이스(설정 순서)
  has_workspaces || { echo "$ROOT_WORKSPACE"; return 0; }
  [[ ${#CRITERIA_SCOPE[@]} -eq 0 ]] && { all_config_names; return 0; }
  local joined=" ${CRITERIA_SCOPE[*]} " name
  [[ "$joined" == *" $ROOT_WORKSPACE "* ]] && echo "$ROOT_WORKSPACE"
  for name in "${WS_NAMES[@]}"; do [[ "$joined" == *" $name "* ]] && echo "$name"; done
  return 0
}

# 범위의 설정마다 그 배열의 원소. 워크스페이스가 있으면 같은 원소는 처음 것만 남긴다.
scoped_config_lines() {  # scoped_config_lines <jq-경로...>
  local name path
  if ! has_workspaces; then
    for path in "$@"; do cfg_lines "$path"; done
    return 0
  fi
  while IFS= read -r name; do
    ( use_workspace "$name"; for path in "$@"; do cfg_lines "$path"; done )
  done < <(scope_config_names) | awk '!seen[$0]++'
}
