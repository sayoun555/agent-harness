#!/usr/bin/env bash
#
# size.sh — 이번 변경으로 한도를 넘은 파일. source 전용. lib/changes.sh · lib/source.sh 가 필요하다.
#   새로 만들었거나 이번에 줄 수가 늘어서 rules.maxFileLines 를 넘은 소스만 고른다.
#   손대지 않은 기존 큰 파일은 고르지 않는다 (이번 기능에서 쪼개라고 하지 않기 위해).
#   한도와 정책(rules.sizePolicy)은 파일마다 그 파일의 설정(워크스페이스)에서 읽는다.
#

# grown_oversized_files [paths...] → "경로<TAB>기준 줄 수<TAB>지금 줄 수<TAB>한도<TAB>정책" 한 줄씩
grown_oversized_files() {
  local max policy file before now
  max="$(cfg '.rules.maxFileLines')"
  policy="$(cfg '.rules.sizePolicy')"
  [[ -z "$max" ]] && ! has_workspaces && return 0
  while IFS= read -r file; do
    [[ -n "$file" ]] || continue
    if use_workspace_for_path "$file"; then max="$(cfg '.rules.maxFileLines')"; policy="$(cfg '.rules.sizePolicy')"; fi
    [[ -n "$max" ]] && is_checked_source "$file" || continue
    now="$(wc -l < "$file" | tr -d ' ')"
    (( now > max )) || continue
    before="$(base_content "$file" | wc -l | tr -d ' ')"
    (( before == 0 || now > before )) && printf '%s\t%s\t%s\t%s\t%s\n' "$file" "$before" "$now" "$max" "$policy"
  done < <(changed_files "$@")
  use_root_config
  return 0
}

describe_grown_oversized() {  # describe_grown_oversized < grown_oversized_files 출력
  awk -F'\t' '{ printf "%s: %s줄 > %s (%s)\n", $1, $3, $4, ($2 == 0 ? "새 파일" : "이번에 " $2 "줄에서 늘어남") }'
}
