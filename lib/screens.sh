#!/usr/bin/env bash
#
# screens.sh — Claude Design 화면(링크 + 저장소 안 사본). source 전용. PROJECT_ROOT 가 필요하다.
#
# 설계 단계의 Claude 가 Artifact 도구로 화면을 만들고, 그 화면 · 캔버스 파일을 저장소(설계 문서 옆 screens/<id>/)에
# 바이트 그대로 저장한다. 원장의 claudeDesign 은 {link: 사람이 여는 원본, screens: 루프가 읽는 사본 폴더} 다.
# 루프의 구현자 · 검증자는 사본을 Read 로만 읽는다 — Artifact 도구를 주지 않는다. 그 도구는 에이전트마다 시작 비용이
# 약 23,500 토큰이고(실측), 쓸 수 있는 조건(로그인 · 요금제 · 조직 정책 · SDK 진입점은 기본 꺼짐)이 많고, 원본은 사람이
# 계속 고쳐 기준이 움직인다. 사본은 저장소에 고정된다(docs/design/claude-design.md 설계 결정 D1).
#

# is_claude_design_link <문자열> → 0 이면 Claude Design 링크 (https://claude.ai/artifact/<id> · …/code/artifact/<id>)
is_claude_design_link() {
  [[ "$1" =~ ^https://claude\.ai/(code/)?artifact/[^[:space:]?#/]+/?$ ]]
}

# screen_files <사본 폴더> → 폴더 안 일반 파일(하위 폴더 포함), 이름 순, 프로젝트 기준 경로 한 줄에 하나. 폴더가 없으면 빈 출력
screen_files() {
  local dir="${1%/}"
  [[ -n "$dir" && -d "$PROJECT_ROOT/$dir" ]] || return 0
  (cd "$PROJECT_ROOT" && find "$dir" -type f ! -name '.*' | LC_ALL=C sort)
}

# screens_list_text <id> → 원장의 사본 폴더에 있는 파일을 "- 경로" 줄로 (사본이 없거나 Claude Design 화면이 아니면 빈 출력)
screens_list_text() {
  local screens
  screens="$(jq -r --arg id "$1" '.features[] | select(.id == $id) | .claudeDesign.screens // empty' "$(features_file)")"
  [[ -n "$screens" ]] || return 0
  screen_files "$screens" | sed 's/^/- /'
}

# claude_design_json <id> <링크> <사본 폴더|""> <설계 문서|""> → {"link":…,"screens":…}. 검사에 걸리면 EXIT_USAGE 로 멈춘다.
#   사본 폴더를 빼면 설계 문서가 있는 폴더의 screens/<id> — 설계 묶음의 기능 파일과 같은 곳이라 설계 검토 · 커밋이 함께 간다(D3).
claude_design_json() {
  local id="$1" link="$2" screens="$3" design="$4" dir
  is_claude_design_link "$link" \
    || die "$EXIT_USAGE" "Claude Design 링크는 https://claude.ai/artifact/<id> 다: '$link' (Figma 면 --figma)"
  if [[ -n "$screens" ]]; then
    dir="$screens"
  elif [[ -n "$design" ]]; then
    dir="$(dirname "$design")/screens/$id"
  else
    die "$EXIT_USAGE" "Claude Design 사본 폴더(--screens)를 정할 수 없다 — --design 이나 --screens 를 준다"
  fi
  dir="${dir#./}"; dir="${dir%/}"
  if [[ "$dir" == /* || "$dir" =~ ^[A-Za-z]:[\\/] ]]; then   # 절대 경로면 프로젝트 기준으로 (설계 문서를 절대 경로로 준 경우)
    dir="$(project_relative_path "$dir")" || die "$EXIT_USAGE" "Claude Design 사본 폴더는 프로젝트 안이어야 한다: $dir"
  fi
  [[ "$dir" != /* && "$dir" != ".." && "$dir" != ../* && "$dir" != */../* && "$dir" != */.. ]] \
    || die "$EXIT_USAGE" "Claude Design 사본 폴더는 프로젝트 안이어야 한다(프로젝트 기준 상대 경로): $dir"
  [[ -n "$(screen_files "$dir")" ]] \
    || die "$EXIT_USAGE" "Claude Design 사본이 없다: $dir — 설계 단계에서 Claude 가 Artifact 로 화면 · 캔버스 파일을 이 폴더에 저장한다(docs/design/claude-design.md)"
  jq -cn --arg link "$link" --arg screens "$dir" '{link: $link, screens: $screens}'
}
