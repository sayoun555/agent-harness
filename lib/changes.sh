#!/usr/bin/env bash
#
# changes.sh — "무엇이 바뀌었나" 를 한곳에서 판단한다. source 전용.
#
# 모든 비교는 git 트리 두 개의 비교다.
#   기준 트리  커밋으로 운용하면 HEAD 의 트리, 커밋 없이 운용하면(또는 커밋이 아직 없으면) 기준선 트리
#   현재 트리  작업 트리 전체(추적·스테이징·untracked)를 임시 인덱스로 찍은 트리
# 트리와 blob 은 git 객체일 뿐 커밋·브랜치가 아니다. 히스토리에 흔적을 남기지 않고, 커밋 0개 저장소에서도 된다.
#
# 하네스 자신의 상태(.harness/)는 비교 대상이 아니다.
# 범위(scope): 경로 목록을 주면 그 경로만 본다. 같은 트리에서 여러 기능을 동시에 구현할 때 기능별로 나눠 본다.
#

readonly HARNESS_PATHSPEC=':(exclude).harness'

baseline_file() { printf '%s\n' "$PROJECT_HARNESS_DIR/baseline.json"; }

empty_tree() { git hash-object -t tree /dev/null; }

has_head_commit() { git rev-parse --verify --quiet HEAD >/dev/null; }

# ── 현재 트리 ───────────────────────────────────────────────────────
# 진짜 인덱스를 복사해 시작하면 바뀌지 않은 파일은 다시 해시하지 않는다(stat 캐시).
with_temp_index() {  # with_temp_index <명령...> — GIT_INDEX_FILE 을 임시 인덱스로 두고 실행
  local index real code=0
  index="$(temp_file)" || return 1   # 못 만들면 멈춘다 — 빈 GIT_INDEX_FILE 이면 git 이 진짜 인덱스를 쓴다
  real="$(git rev-parse --git-path index)"
  if [[ -f "$real" ]]; then cp -p "$real" "$index"; else rm -f "$index"; fi
  GIT_INDEX_FILE="$index" "$@" || code=$?
  rm -f "$index"
  return "$code"
}

# 전체를 담은 뒤 .harness/ 를 뺀다. pathspec 으로 빼면 .harness 가 gitignore 대상인 저장소에서
# git 이 "ignored 경로" 경고를 매번 낸다.
snapshot_worktree() {
  git add -A
  git rm -r -q --cached --ignore-unmatch -- .harness >/dev/null
  git write-tree
}

current_tree() { with_temp_index snapshot_worktree; }

# ── 기준선 ──────────────────────────────────────────────────────────
baseline_tree() {
  local tree
  tree="$(jq -r '.tree // empty' "$(baseline_file)" 2>/dev/null || true)"
  [[ -n "$tree" ]] && git cat-file -e "$tree^{tree}" 2>/dev/null && printf '%s\n' "$tree"
  return 0
}

has_baseline() { [[ -n "$(baseline_tree)" ]]; }

write_baseline() {  # write_baseline <tree>
  mkdir -p "$(dirname "$(baseline_file)")"
  jq -n --arg tree "$1" --arg at "$(utc_now)" '{tree: $tree, savedAt: $at}' > "$(baseline_file)"
}

# 범위의 경로 가운데 git 이 담을 수 있는 것: 기준 트리에 있거나(바뀜 · 지워짐), 지금 트리에 있고 무시 목록에 없는 것.
#   담을 수 없는 경로가 하나라도 섞이면 git add 가 아무것도 담지 않는다. 그런데도 write-tree 는 옛 트리를 내서, 기록한 기능의
#   파일이 기준선에 들어가지 않은 채 갱신 시각만 바뀌었다(현장 보고 Q1 — 뒤에 범위 없는 기능을 보관할 때 그 파일이 쓸려 나갔다).
#   트리에도 기준에도 없는 경로(만들었다 지운 조사용 파일)는 담을 것이 없고, 무시 목록의 파일은 트리 스냅숏도 담지 않는다.
stageable_paths() {  # stageable_paths <tree> <paths...> → 한 줄씩
  local tree="$1" in_tree ignored path; shift
  [[ $# -gt 0 ]] || return 0
  in_tree=$'\n'"$(git -c core.quotePath=false ls-tree -r --name-only "$tree" -- "$@" 2>/dev/null)"$'\n'
  ignored=$'\n'"$(printf '%s\n' "$@" | git check-ignore --no-index --stdin 2>/dev/null || true)"$'\n'
  for path in "$@"; do
    if [[ "$in_tree" == *$'\n'"$path"$'\n'* ]]; then printf '%s\n' "$path"; continue; fi
    [[ -e "$path" || -L "$path" ]] || continue
    [[ "$ignored" == *$'\n'"$path"$'\n'* ]] && continue
    printf '%s\n' "$path"
  done
}

# 범위를 주면 기존 기준선에서 그 경로만 지금 상태로 바꾼다. 다른 기능의 진행 중 변경은 기준선에 섞지 않는다.
snapshot_paths_over() {  # snapshot_paths_over <tree> <paths...> → 새 트리 (git 이 담지 못하면 1)
  local tree="$1" path paths=(); shift
  git read-tree "$tree" || return 1
  while IFS= read -r path; do [[ -n "$path" ]] && paths+=("$path"); done < <(stageable_paths "$tree" "$@")
  if [[ ${#paths[@]} -gt 0 ]]; then git add -A -- "${paths[@]}" >/dev/null || return 1; fi
  git write-tree
}

# 트리가 그 경로들을 지금 내용대로 담았는가 — 다른 경로를 한 줄씩 (지금 없는 파일은 트리에도 없어야 한다, 무시 목록은 보지 않는다)
tree_mismatches() {  # tree_mismatches <tree> <paths...>
  local tree="$1" path; shift
  while IFS= read -r path; do
    [[ -z "$path" ]] && continue
    if [[ -f "$path" ]]; then
      [[ "$(git rev-parse -q --verify "$tree:$path" 2>/dev/null)" == "$(git hash-object -- "$path")" ]] || printf '%s\n' "$path"
    elif [[ ! -e "$path" ]]; then
      git cat-file -e "$tree:$path" 2>/dev/null && printf '%s\n' "$path"
    fi
  done < <(stageable_paths "$tree" "$@")
  return 0
}

# baseline_save [paths...] → 실패하면 1 (BASELINE_ERROR). 범위를 담았는지 바로 확인한다 — 조용히 넘어가지 않는다.
BASELINE_ERROR=""
baseline_save() {
  local tree mismatched
  if [[ $# -eq 0 ]] || ! has_baseline; then
    tree="$(current_tree)" || { BASELINE_ERROR="작업 트리를 담지 못했다"; return 1; }
  else
    tree="$(with_temp_index snapshot_paths_over "$(baseline_tree)" "$@")" || { BASELINE_ERROR="git 이 범위의 경로를 담지 못했다"; return 1; }
    mismatched="$(tree_mismatches "$tree" "$@" | paste -sd, -)"
    [[ -z "$mismatched" ]] || { BASELINE_ERROR="기준선에 지금 내용이 들어가지 않았다: $mismatched"; return 1; }
  fi
  write_baseline "$tree"
}

# 커밋 없이 운용할 때 하네스 밖에서 커밋된 파일: 작업 트리가 HEAD 와 같은데 기준선과 다르다. 하네스는 이 운용에서 커밋하지
#   않으므로 HEAD 와 같은 내용은 사람 · 다른 세션이 이미 받아들인 것이다. 기준선을 그 경로에서 지금 내용으로 맞추지 않으면
#   park 가 커밋된 내용을 옛 기준선으로 되돌리고, 범위 없는 기능의 변경 · 기록에 끼어든다(현장 보고 N).
#   담는 것은 lib/drift.sh 의 absorb_accepted_into_baseline (통과 기능이 검증한 내용과 함께).
#   HEAD 에도 작업 트리에도 없는 경로는 "깨끗하다" 로 보이지만, 그 경로를 지운 커밋이 있을 때만 하네스 밖 커밋이다.
#   한 번도 커밋된 적 없는 파일(커밋 없는 운용에서 통과한 기능이 만든 파일)이 트리에 없는 것은 진행 중인 기능이 지운 것이다.
#   그것을 기준선에 담으면 그 기능의 삭제가 기록에서 빠지고(기준선과 같아져 변경이 아니게 된다), 그 파일을 검증한 통과 기능의
#   해시가 맞춰지지 않아 drift 로 다시 열렸다(현장 보고 V3).
committed_outside_baseline() {  # → 그런 경로 한 줄씩
  auto_commit_enabled && return 0
  has_head_commit && has_baseline || return 0
  local path
  while IFS= read -r path; do
    [[ -n "$path" && -z "$(git status --porcelain --untracked-files=all -- "$path" 2>/dev/null)" ]] || continue
    if [[ ! -e "$path" && ! -L "$path" ]] && ! git cat-file -e "HEAD:$path" 2>/dev/null \
       && [[ -z "$(git rev-list -n 1 HEAD -- "$path" 2>/dev/null)" ]]; then
      continue
    fi
    printf '%s\n' "$path"
  done < <(git diff --name-only --no-renames "$(baseline_tree)" HEAD -- . "$HARNESS_PATHSPEC")
  return 0
}

# ── 기준 트리 ───────────────────────────────────────────────────────
uses_head_as_base() { auto_commit_enabled && has_head_commit; }

base_tree() {
  if uses_head_as_base; then git rev-parse 'HEAD^{tree}'; return; fi
  if has_baseline; then baseline_tree; return; fi
  empty_tree
}

base_label() {
  if uses_head_as_base; then echo "HEAD"
  elif has_baseline; then echo "기준선($(jq -r .savedAt "$(baseline_file)"))"
  else echo "빈 트리(기준선 없음)"; fi
}

# ── 비교 ────────────────────────────────────────────────────────────
# 모든 비교는 이 함수를 거친다. 경로를 주지 않으면 전체, 주면 그 경로만.
# .harness/ 는 양쪽에서 뺀다 — 커밋 운용에서 HEAD 트리에는 원장이 있지만 현재 트리에는 없어서,
# 빼지 않으면 원장이 "삭제됨" 으로 나온다.
#   이름 변경 감지는 늘 끈다(--no-renames). 켜 두면 옮긴 파일이 R 한 줄로 나와 --diff-filter=A(새 파일) · D(지운 파일) 어디에도
#   들지 않는다 — 보관(park)이 옮긴 파일의 옛 경로를 되살리지 않고 새 경로를 치우지 않아 트리가 컴파일되지 않았다(현장 보고 AA7,
#   docs/troubleshooting/T17). 사용자의 git 설정(diff.renames)과 상관없이 같은 답을 내려는 것이기도 하다.
#   사람 · 검증자에게 보이는 diff 처럼 옮김을 짧게 보이고 싶은 곳만 옵션에 -M 을 준다(뒤에 오는 옵션이 이긴다).
diff_trees() {  # diff_trees <base> <current> <git diff 옵션> [paths...]
  local base="$1" current="$2" options="$3"; shift 3
  [[ $# -eq 0 ]] && set -- .
  # shellcheck disable=SC2086  # 옵션은 공백 없는 단어들이다
  git diff --no-renames $options "$base" "$current" -- "$@" "$HARNESS_PATHSPEC"
}

diff_with_base() { local options="$1"; shift; diff_trees "$(base_tree)" "$(current_tree)" "$options" "$@"; }

changed_files() { diff_with_base "--name-only --diff-filter=ACM" "$@"; }  # 추가·수정 (삭제 제외, 옮긴 파일은 새 경로가 추가로 나온다)
deleted_files() { diff_with_base "--name-only --diff-filter=D" "$@"; }
print_change_diff() { diff_with_base "--no-color" "$@"; }                    # 새 파일·삭제·바이너리 포함

base_files() { git ls-tree -r --name-only "$(base_tree)"; }

base_content() {  # base_content <path> → 기준 트리에서의 내용 (없으면 빈 출력)
  git show "$(base_tree):$1" 2>/dev/null || true
}

# ── 되돌리기 (커밋 없이 운용할 때의 보관) ────────────────────────────
patch_against_base() { diff_with_base "--binary" "$@"; }  # git apply 로 되살릴 수 있는 패치

restore_from_base() {  # restore_from_base [paths...] — 범위 안의 작업 트리를 기준 트리로 되돌린다
  local base current added
  base="$(base_tree)"
  current="$(current_tree)"
  added="$(diff_trees "$base" "$current" "--name-only --diff-filter=A" "$@")"
  with_temp_index checkout_tree_paths "$base" "$current" "$@"
  # 새로 만든 파일을 지우고, 그 때문에 비게 된 폴더도 지운다 — 옮긴 파일의 새 폴더가 빈 채 남지 않게(현장 보고 AA7).
  #   rmdir -p 는 비지 않은 폴더에서 멈춘다. git 은 빈 폴더를 추적하지 않아 기준에 있던 폴더를 지우는 일은 없다.
  [[ -n "$added" ]] && while IFS= read -r path; do
    rm -f -- "$path"
    [[ "$path" == */* ]] && rmdir -p -- "${path%/*}" 2>/dev/null
  done <<<"$added"
  unstage_paths "$@"
  return 0
}

# 실제 인덱스에서 그 경로를 HEAD 로 되돌린다(작업 트리는 건드리지 않는다). 위의 되돌리기는 임시 인덱스로 작업 트리만 바꿔서,
#   구현자가 git mv · git add 로 올린 것이 인덱스에 남았다 — 보관 뒤 "RD 옛 경로 -> 새 경로" 와 "?? 옛 경로" 가 보였다(현장 보고 AB1).
#   HEAD 가 없는 저장소(커밋 0개)는 건드리지 않는다 — 스테이징이 사람이 파일을 남기는 유일한 자리일 수 있다(현장 보고 A).
unstage_paths() {  # unstage_paths [paths...]
  has_head_commit || return 0
  [[ $# -eq 0 ]] && set -- .
  git reset -q -- "$@" "$HARNESS_PATHSPEC" >/dev/null 2>&1 || true
}

checkout_tree_paths() {  # checkout_tree_paths <base> <current> [paths...] — 수정·삭제된 파일을 기준 내용으로
  local base="$1" current="$2" paths; shift 2
  paths="$(diff_trees "$base" "$current" "--name-only --diff-filter=MDT" "$@")"
  [[ -z "$paths" ]] && return 0
  git read-tree "$base"
  while IFS= read -r path; do git checkout-index -f -- "$path"; done <<<"$paths"
}
