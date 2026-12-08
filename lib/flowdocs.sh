#!/usr/bin/env bash
#
# flowdocs.sh — 워크플로우 문서: 사람이 "이 기능이 실제로 어떻게 도는가" 를 빨리 이해하게 하는 문서. source 전용(lib/common.sh 가 부른다).
#
# 흐름 하나 = 흐름 정의 <폴더>/flows/<이름>.json + 하네스가 그린 그림 두 장
#   <폴더>/img/<이름>.svg         개요 — 역할마다 기둥, 단계 · 넘기는 것 · 갈림 · 코드 위치
#   <폴더>/img/<이름>.detail.svg  자세히 — 단계마다 하는 일 · 왜 · 코드 · 넘기는 것 · 갈림
# 문서 하나 = <폴더>/<이름>.md — 같은 이름의 흐름(과 <이름>-… 로 시작하는 딸린 흐름)의 그림을 싣고
#   한 줄 요약 · 그림 · 단계 · 코드 단위 · 갈림길 · 실제 예시 · 왜 이렇게 흐르나 를 쓴다.
# 흐름 정의는 모델(구현자 · 대화 세션의 Claude)이 쓰고 그림은 하네스가 그린다(lib/flow_svg.jq) — 설계: docs/design/flow-docs.md
#

readonly FLOW_SVG="$HARNESS_HOME/lib/flow_svg.jq"
readonly FLOW_DOC_TEMPLATE="$HARNESS_HOME/templates/flow-doc.md"
readonly FLOW_JSON_TEMPLATE="$HARNESS_HOME/templates/flow.json"
readonly FLOW_SPEC="$HARNESS_HOME/templates/flow-spec.md"
readonly FLOW_DOC_SECTIONS="한 줄 요약|그림|단계|코드 단위|갈림길|실제 예시|왜 이렇게 흐르나"
readonly FLOW_INDEX_BEGIN="<!-- flow-index: harness flow index 가 만든다. 손으로 고치지 않는다 -->"
readonly FLOW_INDEX_END="<!-- /flow-index -->"
readonly FLOW_DIR_DEFAULT="docs/workflows"
readonly FLOW_NAME_PATTERN='^[A-Za-z0-9][A-Za-z0-9._-]*$'

# 워크플로우 문서 폴더(절대 경로). 하네스를 끼우지 않은 저장소에서도 쓴다(기본 docs/workflows).
flow_dir() {  # flow_dir [폴더 — 프로젝트 기준]
  local dir="${1:-}"
  [[ -z "$dir" ]] && project_is_plugged_in && dir="$(cfg '.flowDocs.dir')"
  [[ -z "$dir" ]] && dir="$FLOW_DIR_DEFAULT"
  [[ "$dir" == /* ]] || dir="$PROJECT_ROOT/$dir"
  printf '%s\n' "${dir%/}"
}

valid_flow_name() { [[ "$1" =~ $FLOW_NAME_PATTERN ]]; }   # valid_flow_name <이름>

# 문서 <이름> 이 싣는 흐름: <이름> 과 <이름>-… (딸린 흐름 — 게이트의 실패 처리처럼 한 문서의 둘째 그림)
flows_of_doc() {  # flows_of_doc <폴더> <이름> → 흐름 이름 한 줄씩 (정의 파일이 있는 것만)
  local file
  [[ -f "$1/flows/$2.json" ]] && echo "$2"
  for file in "$1/flows/$2"-*.json; do [[ -f "$file" ]] && basename "$file" .json; done
  return 0
}

all_flows() {  # all_flows <폴더> → 흐름 이름 한 줄씩
  local file
  for file in "$1"/flows/*.json; do [[ -f "$file" ]] && basename "$file" .json; done
  return 0
}

# 흐름 정의의 문제 한 줄씩 (비면 통과). 그림을 그리기 전에 본다.
flow_spec_problems() {  # flow_spec_problems <폴더> <흐름>
  local file="$1/flows/$2.json"
  [[ -f "$file" ]] || { echo "flows/$2.json 이 없다 — harness flow new 로 틀을 만든다"; return 0; }
  jq empty "$file" >/dev/null 2>&1 || { echo "flows/$2.json 이 JSON 이 아니다: $(jq empty "$file" 2>&1 | head -1)"; return 0; }
  jq -r --arg view check -f "$FLOW_SVG" "$file" | sed "s|^|flows/$2.json: |"
}

flow_render_to() {  # flow_render_to <폴더> <흐름> <overview|detail> <출력>
  jq -r --arg view "$3" -f "$FLOW_SVG" "$1/flows/$2.json" > "$4"
}

# 그림 두 장을 다시 그린다. 흐름 정의에 문제가 있으면 그리지 않고 1.
flow_render() {  # flow_render <폴더> <흐름>
  local problems
  problems="$(flow_spec_problems "$1" "$2")"
  [[ -n "$problems" ]] && { printf '%s\n' "$problems"; return 1; }
  mkdir -p "$1/img"
  flow_render_to "$1" "$2" overview "$1/img/$2.svg" && flow_render_to "$1" "$2" detail "$1/img/$2.detail.svg"
}

# 그림이 흐름 정의와 같은가 — 지금 다시 그려 바이트로 견준다(그림은 늘 같은 입력에서 같은 출력이다)
flow_image_problems() {  # flow_image_problems <폴더> <흐름>
  local view image tmp
  tmp="$(temp_file)" || { echo "임시 파일을 만들지 못해 그림을 견주지 못했다"; return 0; }
  for view in overview detail; do
    image="img/$2.svg"; [[ "$view" == detail ]] && image="img/$2.detail.svg"
    if [[ ! -f "$1/$image" ]]; then echo "$image 가 없다 — harness flow render $2"; continue; fi
    flow_render_to "$1" "$2" "$view" "$tmp" && cmp -s "$tmp" "$1/$image" \
      || echo "$image 가 flows/$2.json 과 다르다(정의를 고친 뒤 다시 그리지 않았다) — harness flow render $2"
  done
  rm -f "$tmp"
}

# 단계 절의 번호 목록 줄 수 — 하위 제목(###) 앞까지. 딸린 흐름의 단계는 ### 아래에 쓴다.
doc_step_count() {  # doc_step_count <문서>
  section_body "$1" "단계" prefix | awk '/^### / { exit } /^[0-9]+\. / { n++ } END { print n + 0 }'
}

# 문서의 문제 한 줄씩 (비면 통과): 절이 있고 채워졌는가 · 그림을 싣는가 · 단계 번호가 흐름과 같은가
flow_doc_problems() {  # flow_doc_problems <폴더> <이름>
  local dir="$1" name="$2" doc="$1/$2.md" section flow steps listed
  [[ -f "$doc" ]] || { echo "$name.md 가 없다 — harness flow new $name"; return 0; }
  while IFS= read -r section; do
    if ! grep -q "^## $section" "$doc"; then echo "$name.md: 절이 없다: ## $section"; continue; fi
    [[ -n "$(section_body "$doc" "$section" prefix | awk 'NF')" ]] || echo "$name.md: 절이 비어 있다: ## $section"
  done < <(tr '|' '\n' <<<"$FLOW_DOC_SECTIONS")
  while IFS= read -r flow; do
    grep -qF "img/$flow.svg" "$doc" || echo "$name.md: 그림 img/$flow.svg 를 싣지 않았다"
    grep -qF "img/$flow.detail.svg" "$doc" || echo "$name.md: 그림 img/$flow.detail.svg 를 싣지 않았다"
  done < <(flows_of_doc "$dir" "$name")
  [[ -f "$dir/flows/$name.json" ]] || return 0
  steps="$(jq '.steps | length' "$dir/flows/$name.json" 2>/dev/null || echo 0)"
  listed="$(doc_step_count "$doc")"
  [[ "$steps" == "$listed" ]] || echo "$name.md: ## 단계 의 번호 목록이 ${listed}줄인데 흐름(flows/$name.json)은 ${steps}단계다 — 그림의 번호와 맞춘다"
}

# 한 문서(와 그 흐름들)의 문제 모두
flow_problems() {  # flow_problems <폴더> <이름>
  local flow problems
  [[ -n "$(flows_of_doc "$1" "$2")" ]] || { echo "flows/$2.json 이 없다 — harness flow new $2"; return 0; }
  while IFS= read -r flow; do
    problems="$(flow_spec_problems "$1" "$flow")"
    if [[ -n "$problems" ]]; then printf '%s\n' "$problems"; else flow_image_problems "$1" "$flow"; fi
  done < <(flows_of_doc "$1" "$2")
  flow_doc_problems "$1" "$2"
}

# ── 목차 ── README.md 의 표시 사이 표를 문서들의 제목 · 한 줄 요약으로 만든다
#   구현자마다 목차에 한 줄씩 더하면, 보관(승인 대기)된 기능의 패치가 같은 목차를 고친 다른 기능과 부딪힌다(현장 보고 AA4).
#   그래서 목차는 손으로 쓰지 않고 이 명령이 만든다. 순서는 지금 표의 순서를 지키고 새 문서는 이름 순으로 뒤에 붙인다.
doc_title() { sed -n '1s/^# //p' "$1"; }   # doc_title <문서>
doc_summary() {  # doc_summary <문서> → 한 줄 요약 절의 첫 문장 줄 (표 칸에 넣게 | 를 바꾼다)
  section_body "$1" "한 줄 요약" prefix | awk 'NF { print; exit }' | sed 's/|/\\|/g'
}

flow_doc_names() {  # flow_doc_names <폴더> → 흐름 정의가 같은 이름으로 있는 문서 이름 (지금 목차 순서, 그다음 이름 순)
  local dir="$1" readme="$1/README.md"
  {
    [[ -f "$readme" ]] && awk -v b="$FLOW_INDEX_BEGIN" -v e="$FLOW_INDEX_END" '
      index($0, b) == 1 { inside = 1; next } index($0, e) == 1 { inside = 0 }
      inside { while (match($0, /\]\([^)]*\.md\)/)) { s = substr($0, RSTART + 2, RLENGTH - 3); sub(/\.md$/, "", s); print s; $0 = substr($0, RSTART + RLENGTH) } }' "$readme"
    all_flows "$dir" | sort
  } | awk '!seen[$0]++' | while IFS= read -r name; do
    [[ -f "$dir/$name.md" && -f "$dir/flows/$name.json" ]] && echo "$name"
  done
  return 0
}

flow_index_table() {  # flow_index_table <폴더>
  local name
  printf '| 흐름 | 한 줄 요약 |\n|---|---|\n'
  while IFS= read -r name; do
    printf '| [%s](%s.md) | %s |\n' "$(doc_title "$1/$name.md")" "$name" "$(doc_summary "$1/$name.md")"
  done < <(flow_doc_names "$1")
}

# README 의 표시 사이를 새 표로 바꾼 내용 (표시가 없으면 빈 출력)
flow_index_rendered() {  # flow_index_rendered <폴더>
  local readme="$1/README.md" table
  [[ -f "$readme" ]] && grep -qF "$FLOW_INDEX_BEGIN" "$readme" && grep -qF "$FLOW_INDEX_END" "$readme" || return 0
  table="$(flow_index_table "$1")"
  TABLE="$table" awk -v b="$FLOW_INDEX_BEGIN" -v e="$FLOW_INDEX_END" '
    index($0, b) == 1 { print; print ENVIRON["TABLE"]; skip = 1; next }
    index($0, e) == 1 { skip = 0 }
    !skip { print }' "$readme"
}

flow_index_problems() {  # flow_index_problems <폴더>
  local readme="$1/README.md"
  [[ -f "$readme" ]] || { echo "README.md(목차)가 없다 — harness flow index"; return 0; }
  grep -qF "$FLOW_INDEX_BEGIN" "$readme" || { echo "README.md 에 목차 표시가 없다 — harness flow index 가 표시와 표를 넣는다"; return 0; }
  [[ "$(flow_index_rendered "$1")" == "$(cat "$readme")" ]] || echo "README.md 의 목차가 문서와 다르다 — harness flow index"
}

flow_index_write() {  # flow_index_write <폴더> → README.md 를 만들거나 표를 다시 쓴다
  local readme="$1/README.md" tmp
  if [[ ! -f "$readme" ]]; then
    printf '# 워크플로우 — 기능이 실제로 어떻게 도는가\n\n사람이 읽는 문서다. 기능마다 한 파일, 순서는 늘 같다: 한 줄 요약 → 그림 → 단계 → 코드 단위 → 갈림길 → 실제 예시 → 왜 이렇게 흐르나.\n' > "$readme"
  fi
  grep -qF "$FLOW_INDEX_BEGIN" "$readme" || printf '\n%s\n%s\n' "$FLOW_INDEX_BEGIN" "$FLOW_INDEX_END" >> "$readme"
  tmp="$(temp_file)" || return 1
  flow_index_rendered "$1" > "$tmp" && mv "$tmp" "$readme"
}

# ── 루프의 기능 ── flowDocs.enabled 이고 기능의 상세 설계에 처리 흐름이 있으면 그 기능의 워크플로우 문서를 쓴다
#   처리 흐름이 "없음 — 이유" 인 기능(골격 · 설정 · 한 단계짜리)은 쓰지 않는다 — 그림으로 보일 흐름이 없다.
#   이름은 기능 id 다. 기능마다 따로 두어 보관 · 병렬 구현에서 남의 문서와 부딪히지 않게 한다.
FLOW_DOC_NEEDED=no   # set_feature_flow_doc_scope 가 정한다 — 구현 지시문 · 게이트 · 대조표가 같은 값을 본다

feature_flow_doc_state() {  # feature_flow_doc_state <id> → yes | no
  [[ "$(cfg '.flowDocs.enabled')" == true ]] || { echo no; return 0; }
  local design flow
  design="$(feature_field "$1" designDoc)"
  is_feature_design_file "$design" || { echo no; return 0; }
  [[ "$design" == /* ]] || design="$(project_path "$design")"
  flow="$(section_body "$design" "처리 흐름" | awk 'NF { print; exit }')"
  if [[ -z "$flow" || "$flow" == 없음* ]]; then echo no; else echo yes; fi
}

set_feature_flow_doc_scope() { FLOW_DOC_NEEDED="$(feature_flow_doc_state "$1")"; }   # set_feature_flow_doc_scope <id>

flow_dir_rel() { local dir; dir="$(cfg '.flowDocs.dir')"; dir="${dir:-$FLOW_DIR_DEFAULT}"; printf '%s\n' "${dir%/}"; }   # 프로젝트 기준

flow_doc_paths() {  # flow_doc_paths <id> → 이 기능의 문서 파일들(프로젝트 기준) 한 줄씩
  local dir
  dir="$(flow_dir_rel)"
  printf '%s\n' "$dir/$1.md" "$dir/flows/$1.json" "$dir/img/$1.svg" "$dir/img/$1.detail.svg"
}

# 대조표 DOC 항목의 제목 — 검증자가 볼 파일과 볼 것을 한 줄에 (lib/verdict.sh review_checklist)
flow_doc_check_title() {
  printf '워크플로우 문서(%s/<기능 id>.md · flows/<기능 id>.json)의 단계 · 코드 위치 · 왜 · 실제 예시가 지금 코드와 맞음 — 없는 함수 · 지어낸 근거 · 돌리지 않은 출력이 있으면 violated\n' "$(flow_dir_rel)"
}

# 구현 지시문의 워크플로우 문서 절 (FLOW_DOC_NEEDED 일 때만). 형식 전체를 싣지 않고 harness flow spec 을 가리킨다 —
#   형식(약 60줄)은 처음 한 번만 읽으면 되고, 지시문은 구현자 시도마다 실린다.
flow_doc_rules() {  # flow_doc_rules <id>
  [[ "${FLOW_DOC_NEEDED:-no}" == yes ]] || return 0
  local dir
  dir="$(flow_dir_rel)"
  cat <<RULES

[워크플로우 문서 — 이 기능은 상세 설계에 처리 흐름이 있다. 사람이 "실제로 어떻게 도는가" 를 읽을 문서를 함께 쓴다]
- 파일: $dir/$1.md(문서) · $dir/flows/$1.json(흐름 정의). 틀은 \`.harness/bin/harness flow new $1 "제목"\`, 정의 형식은 \`.harness/bin/harness flow spec\`.
- 흐름 정의의 단계마다 text(하는 일) · why(왜 이렇게 — 설계 결정 · 시험 · 측정 같은 근거) · code(이 기능의 실제 \`파일:함수\`)를 쓴다. 근거를 모르면 지어내지 않고 "확인하지 못함" 이라고 쓴다.
- 문서는 한 줄 요약 · 그림 · 단계(그림 번호와 같게) · 코드 단위(함수마다 무엇을 왜) · 갈림길 · 실제 예시(직접 돌린 명령과 출력 원문) · 왜 이렇게 흐르나 를 채운다.
- 그림(SVG)은 손으로 쓰지 않는다. \`.harness/bin/harness flow render $1\` 로 그린다. 끝내기 전에 \`.harness/bin/harness flow check $1\` 를 돌려 통과를 확인한다(게이트가 같은 검사를 돌린다).
- 목차($dir/README.md)는 고치지 않는다 — 여러 기능이 같은 목차를 고치면 보관 · 승인 때 부딪힌다. 목차는 \`harness flow index\` 가 만든다.
RULES
  auto_commit_enabled || echo "- 커밋 없이 운용하면 이 문서 파일들($dir/$1.md · $dir/flows/$1.json · $dir/img/$1.svg · $dir/img/$1.detail.svg)도 claim 범위에 넣는다."
}
