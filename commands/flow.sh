#!/usr/bin/env bash
#
# harness flow <spec|new|render|check|index> — 워크플로우 문서(사람이 읽는 "기능이 실제로 어떻게 도는가")와 그 그림.
#   흐름 정의(flows/<이름>.json)를 쓰면 하네스가 그림 두 장을 늘 같은 디자인으로 그린다:
#   img/<이름>.svg(개요 — 역할 · 넘기는 것 · 갈림) · img/<이름>.detail.svg(자세히 — 단계마다 하는 일 · 왜 · 코드).
#
#   spec                      흐름 정의 형식과 쓰는 법
#   new 이름 [제목]           문서 양식(<이름>.md)과 정의 틀(flows/<이름>.json)을 만든다. 있는 파일은 건드리지 않는다
#   render [이름...]          정의를 검사하고 그림을 다시 그린다 (이름을 빼면 전부)
#   check [이름...]           정의 · 그림이 최신인지 · 문서의 절 · 단계 번호 수를 검사한다. 이름을 빼면 전부와 목차까지. 문제가 있으면 1
#   index                     목차(README.md)의 표를 문서 제목 · 한 줄 요약으로 다시 만든다
#   --dir 폴더                문서 폴더(프로젝트 기준). 기본은 flowDocs.dir, 하네스를 끼우지 않은 저장소면 docs/workflows
#
# 설계 · 이유: docs/design/flow-docs.md
#
set -euo pipefail
source "$HARNESS_HOME/lib/common.sh"

DIR_ARG=""
NAMES=()
parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --dir) DIR_ARG="${2:-}"; shift 2 || die "$EXIT_USAGE" "--dir 에 폴더가 없다" ;;
      -*) die "$EXIT_USAGE" "알 수 없는 옵션: $1" ;;
      *) NAMES+=("$1"); shift ;;
    esac
  done
}

require_names_valid() {
  local name
  for name in ${NAMES[@]+"${NAMES[@]}"}; do
    valid_flow_name "$name" || die "$EXIT_USAGE" "이름은 영문 · 숫자 · . _ - 만 쓴다(파일 이름이 된다): $name"
  done
}

cmd_new() {
  [[ ${#NAMES[@]} -ge 1 ]] || die "$EXIT_USAGE" "사용: harness flow new 이름 [제목]"
  local name="${NAMES[0]}" title="${NAMES[*]:1}" dir made=()
  valid_flow_name "$name" || die "$EXIT_USAGE" "이름은 영문 · 숫자 · . _ - 만 쓴다(파일 이름이 된다): $name"
  [[ -n "$title" ]] || title="$name"
  dir="$(flow_dir "$DIR_ARG")"
  mkdir -p "$dir/flows" "$dir/img"
  if [[ ! -f "$dir/$name.md" ]]; then
    NAME="$name" TITLE="$title" awk '{ gsub(/\{\{NAME\}\}/, ENVIRON["NAME"]); gsub(/\{\{TITLE\}\}/, ENVIRON["TITLE"]); print }' \
      "$FLOW_DOC_TEMPLATE" > "$dir/$name.md"
    made+=("$name.md")
  fi
  if [[ ! -f "$dir/flows/$name.json" ]]; then
    jq --arg t "$title" '.title = $t' "$FLOW_JSON_TEMPLATE" > "$dir/flows/$name.json"
    made+=("flows/$name.json")
  fi
  if [[ ${#made[@]} -eq 0 ]]; then
    echo "이미 있다: $name.md · flows/$name.json — 그대로 둔다"
  else
    echo "만들었다(${dir#"$PROJECT_ROOT"/}): ${made[*]}"
  fi
  echo "다음: flows/$name.json 을 채우고(harness flow spec) → harness flow render $name → $name.md 의 절을 채운다 → harness flow check $name"
}

cmd_render() {
  require_names_valid
  local dir name flow failed=0 flows=()
  dir="$(flow_dir "$DIR_ARG")"
  if [[ ${#NAMES[@]} -eq 0 ]]; then
    while IFS= read -r flow; do flows+=("$flow"); done < <(all_flows "$dir")
  else
    for name in "${NAMES[@]}"; do
      while IFS= read -r flow; do flows+=("$flow"); done < <(flows_of_doc "$dir" "$name")
      [[ -n "$(flows_of_doc "$dir" "$name")" ]] || { echo "⛔ flows/$name.json 이 없다 — harness flow new $name"; failed=1; }
    done
  fi
  local out
  for flow in ${flows[@]+"${flows[@]}"}; do
    if out="$(flow_render "$dir" "$flow")"; then
      echo "✅ img/$flow.svg · img/$flow.detail.svg"
    else
      echo "⛔ $flow — 정의에 문제가 있어 그리지 않았다:"; sed 's/^/   /' <<<"$out"; failed=1
    fi
  done
  [[ ${#flows[@]} -gt 0 || "$failed" -eq 1 ]] || echo "그릴 흐름이 없다 — ${dir#"$PROJECT_ROOT"/}/flows/*.json"
  return "$failed"
}

cmd_check() {
  require_names_valid
  local dir name problems="" names=() flow
  dir="$(flow_dir "$DIR_ARG")"
  if [[ ${#NAMES[@]} -gt 0 ]]; then
    names=("${NAMES[@]}")
  else
    # 전부: 같은 이름의 문서가 있는 흐름은 문서째로, 딸린 흐름은 그 문서가 본다. 어느 문서에도 실리지 않은 흐름은 따로 알린다.
    while IFS= read -r flow; do
      if [[ -f "$dir/$flow.md" ]]; then names+=("$flow")
      elif ! grep -qlF "img/$flow.svg" "$dir"/*.md 2>/dev/null; then problems+="flows/$flow.json: 어느 문서도 이 그림을 싣지 않았다"$'\n'
      fi
    done < <(all_flows "$dir")
  fi
  for name in ${names[@]+"${names[@]}"}; do problems+="$(flow_problems "$dir" "$name")"$'\n'; done
  [[ ${#NAMES[@]} -gt 0 ]] || problems+="$(flow_index_problems "$dir")"$'\n'
  problems="$(awk 'NF' <<<"$problems")"
  if [[ -n "$problems" ]]; then
    echo "⛔ 워크플로우 문서 (${dir#"$PROJECT_ROOT"/}):"
    sed 's/^/- /' <<<"$problems"
    return "$EXIT_GATE_FAILED"
  fi
  echo "✅ 워크플로우 문서: ${names[*]:-없음}"
}

cmd_index() {
  local dir
  dir="$(flow_dir "$DIR_ARG")"
  mkdir -p "$dir"
  flow_index_write "$dir"
  echo "✅ 목차: ${dir#"$PROJECT_ROOT"/}/README.md ($(flow_doc_names "$dir" | awk 'END { print NR }')개)"
}

main() {
  local sub="${1:-}"
  shift || true
  parse_args "$@"
  case "$sub" in
    spec) cat "$FLOW_SPEC" ;;
    new) cmd_new ;;
    render) cmd_render ;;
    check) cmd_check ;;
    index) cmd_index ;;
    *) die "$EXIT_USAGE" "사용: harness flow <spec|new|render|check|index> [이름...] [--dir 폴더]" ;;
  esac
}

main "$@"
