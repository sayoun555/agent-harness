#!/usr/bin/env bash
#
# platform.sh — OS 차이를 한곳에서 흡수한다. common.sh 와 테스트가 source 한다.
#   이 파일은 source 전용이다. 직접 실행하지 않는다.
#

# Windows 의 bash(Git Bash · MSYS2 · Cygwin)인가. $OSTYPE 은 bash 변수라 프로세스를 띄우지 않는다
# (Windows 에서는 프로세스 하나가 비싸다).
WINDOWS_SHELL=0
case "${OSTYPE:-}" in msys*|cygwin*) WINDOWS_SHELL=1 ;; esac

# 네이티브 jq.exe 는 줄 끝을 CRLF 로 낸다. $(jq -r …) 로 받은 값 끝에 \r 이 붙어 경로 · 상태 비교가
# 모두 어긋난다. --binary 는 LF 그대로 낸다.
if [[ "$WINDOWS_SHELL" -eq 1 ]]; then jq() { command jq --binary "$@"; }; fi

# 내용의 SHA-1. macOS · 리눅스에는 shasum(perl)이 있고, Git Bash 에는 sha1sum 만 있다.
#   둘의 출력은 같다 — 원장에 이미 적힌 해시(기준 버전 · 실패 지문)가 OS 를 옮겨도 그대로 맞는다.
SHA1_COMMAND=shasum
command -v shasum >/dev/null 2>&1 || SHA1_COMMAND=sha1sum

# 이 컴퓨터의 절대 경로를 글에서 지운다 — 저장소 안 경로는 저장소 기준으로, 홈 아래는 ~/ 로. 커밋되는 근거(원장의 재현 출력)에 쓴다.
#   Windows 는 한 폴더를 도구마다 다르게 적는다: git 은 C:/Users/x, Git Bash 는 /c/Users/x, node · java · python 은 C:\Users\x,
#   그것을 JSON 에 담으면 C:\\Users\\x. 한 가지만 바꾸면 나머지로 적힌 사용자 이름이 그대로 커밋된다(T37).
path_spellings() {  # path_spellings <폴더> → 한 줄에 하나, 끝에 구분자까지
  local dir="$1" mixed native escaped
  printf '%s/\n' "$dir"
  [[ "$WINDOWS_SHELL" -eq 1 ]] || return 0
  # -l: RUNNER~1 같은 짧은 이름을 편다. 역슬래시는 bash 치환 대신 cygpath · sed 로 만든다 — 치환 글 속 역슬래시를 bash 3.2 와 5.2 가 다르게 읽는다
  mixed="$(cygpath -m -l -- "$dir")/"; native="$(cygpath -w -l -- "$dir")\\"
  escaped="$(sed 's/\\/&&/g' <<<"$native")"
  printf '%s/\n' "$(cygpath -u -- "$dir")"
  printf '%s\n' "/$(lower_first "${mixed%%:*}")${mixed#*:}"
  local spelling
  for spelling in "$mixed" "$escaped" "$native"; do printf '%s\n' "$spelling" "$(lower_first "$spelling")"; done   # 드라이브 글자는 도구마다 대소문자가 다르다
}
lower_first() { printf '%s%s' "$(tr '[:upper:]' '[:lower:]' <<<"${1:0:1}")" "${1:1}"; }
hide_local_paths() {  # hide_local_paths <글> <저장소 폴더>
  local text="$1" spelling home_mark="~/"   # 바꿀 글을 따옴표로 바로 쓰면 bash 3.2(macOS)가 따옴표까지 남긴다
  while IFS= read -r spelling; do text="${text//"$spelling"/}"; done < <(path_spellings "$2")
  while IFS= read -r spelling; do text="${text//"$spelling"/$home_mark}"; done < <(path_spellings "$HOME")
  printf '%s' "$text"
}
