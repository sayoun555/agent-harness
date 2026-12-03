#!/usr/bin/env bash
#
# detect.sh — 저장소의 빌드 파일을 보고 스택 · 포매터를 알아낸다. source 전용.
#   init 이 프리셋 · 포맷 명령을 채울 때 쓰고, 사전 점검이 다시 본다 — 새 저장소는 init 때 빌드 파일이 없어서
#   골격 기능이 만든 뒤에야 알 수 있다(현장 보고 O4). 파일 이름과 내용만 읽는다(명령을 실행하지 않는다).
#

# 빌드 파일 이름만 보면 Android 와 Spring 이 둘 다 Gradle 이라 구분되지 않는다. 내용을 본다.
project_has_file() {  # project_has_file <이름> — 깊이 4 안에 그 이름의 파일이 있나
  # 출력을 받은 뒤 본다 — find | grep -q 는 찾은 것이 많으면 find 가 SIGPIPE 를 받아 pipefail 로 "없다" 가 된다(트러블슈팅 T11)
  [[ -n "$(find "$PROJECT_ROOT" -maxdepth 4 -name "$1" -not -path '*/node_modules/*' -not -path '*/.git/*' -not -path '*/build/*' \
    -print 2>/dev/null)" ]]
}

build_files_mention() {  # build_files_mention <정규식> — 루트·모듈의 Gradle·Maven 파일
  local file
  for file in "$PROJECT_ROOT"/build.gradle* "$PROJECT_ROOT"/*/build.gradle* "$PROJECT_ROOT"/pom.xml \
              "$PROJECT_ROOT"/gradle/libs.versions.toml; do
    [[ -f "$file" ]] && grep -qE "$1" "$file" && return 0
  done
  return 1
}

package_json_depends_on() {  # package_json_depends_on <패키지>
  [[ -f "$PROJECT_ROOT/package.json" ]] \
    && jq -e --arg p "$1" '((.dependencies // {}) + (.devDependencies // {})) | has($p)' "$PROJECT_ROOT/package.json" >/dev/null 2>&1
}

uproject_file() { find "$PROJECT_ROOT" -maxdepth 1 -name '*.uproject' -print 2>/dev/null | awk 'NR == 1'; }   # head 로 끊지 않는다(T11)

detect_preset() {
  if [[ -n "$(uproject_file)" ]]; then
    echo unreal
  elif project_has_file AndroidManifest.xml || build_files_mention 'com\.android\.(application|library)'; then
    echo android
  elif build_files_mention 'org\.springframework\.boot'; then
    echo spring
  elif package_json_depends_on next; then
    echo nextjs
  elif [[ -f "$PROJECT_ROOT/pyproject.toml" ]]; then
    echo python
  else
    echo generic
  fi
}

# 포매터 감지: 빌드 파일에 이미 설정된 도구만 쓴다. 없는 도구를 기본값으로 넣으면 모든 기능이 그 게이트에서 막힌다.
#   → {tool, formatCommand, formatCheckCommand} 또는 {}
detect_format_commands() {
  local maven="mvn"
  [[ -x "$PROJECT_ROOT/mvnw" ]] && maven="./mvnw"
  if build_files_mention 'com\.diffplug\.spotless'; then
    jq -cn '{tool: "Spotless", formatCommand: "./gradlew spotlessApply --console=plain -q", formatCheckCommand: "./gradlew spotlessCheck --console=plain -q"}'
  elif build_files_mention 'org\.jlleitschuh\.gradle\.ktlint'; then
    jq -cn '{tool: "ktlint", formatCommand: "./gradlew ktlintFormat --console=plain -q", formatCheckCommand: "./gradlew ktlintCheck --console=plain -q"}'
  elif build_files_mention 'spotless-maven-plugin'; then
    jq -cn --arg m "$maven" '{tool: "Spotless", formatCommand: "\($m) -q spotless:apply", formatCheckCommand: "\($m) -q spotless:check"}'
  elif package_json_depends_on prettier; then
    jq -cn '{tool: "Prettier", formatCommand: "npx prettier --write .", formatCheckCommand: "npx prettier --check ."}'
  else
    echo '{}'
  fi
}

