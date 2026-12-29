#!/usr/bin/env bash
#
# prompts.sh — 구현자·검증자 표준 프롬프트. source 전용.
#   lib/features.sh · lib/criteria.sh · lib/cli.sh · lib/changes.sh 가 필요하다(changes.sh: 기능이 건드린 워크스페이스).
#
# 루프(workflows/feature-loop.js), 루프 없이 진행하는 스킬, 사람이 모두 같은 프롬프트를 쓴다.
# 에이전트는 이 프롬프트를 `harness feature start ID`(구현 — 진행 중 표시도 남긴다) · `harness prompt review ID` 로 직접 받아 온다
# (다른 에이전트가 중계하지 않는다 — 긴 글이 중계 중에 잘리거나 바뀌지 않게).
#
# 들어가는 것: 기능 · 설계 문서 · 사람 결정 · 직전 실패 사유 · 품질 기준(공통 + 스택 + 프로젝트) · 규칙.
# 들어가지 않는 것: 작업 경위, 사람의 발언 인용, 스펙에 이미 있는 내용 (필요하면 읽을 절만 가리킨다).
#
# 프롬프트 하나 = 에이전트 하나 = 시도 하나. 같은 에이전트에 후속 지시를 이어 붙이면 컨텍스트가 커지고
# 앞 지시가 흐려지며, 검증자는 독립성을 잃는다. 그래서 프롬프트 맨 위에 이 원칙과 시도 번호를 찍는다.
#

readonly IMPLEMENT_MODES="sequential|isolated|shared|light|solo"
# 검증자: standalone 은 대조표를 스스로 제출한다(스킬 · 사람). loop 는 대조표를 반환만 하고 루프가 제출한다.
#   검증자는 자기가 루프 안에 있는지 알 수 없다. 부르는 쪽이 정해 준다 — 두 번 제출되지 않게.
readonly REVIEW_MODES="standalone|loop"

# ── 구현자 ──────────────────────────────────────────────────────────
#   sequential  기본. 작업 트리에서 혼자 구현한다
#   isolated    커밋 운용 병렬. 자기 워크트리에서 구현하고 harness/wip-<id> 에 커밋한다
#   shared      커밋 없는 병렬. 같은 작업 트리에서 다른 기능과 동시에 구현한다
#   light       경량 모드(loop.mode: light). 혼자 구현하고 게이트까지 스스로 돌린다. 독립 검증은 루프 끝에 한꺼번에
#   solo        단독 모드(loop.mode: solo). 구현자 하나가 세션 지시(prompt solo)를 받고 기능 여럿을 차례로 구현 · 기록한다.
#               기능마다의 지시는 그 기능의 몫만 — 규칙 · 기준은 세션 지시에 한 번(docs/design/solo-mode.md D5)

feature_brief_block() {  # feature_brief_block <id>
  local feature_file=false
  is_feature_design_file "$(feature_field "$1" designDoc)" && feature_file=true
  # 설계 묶음의 기능 파일이면 그 파일 하나가 이 기능의 상세 설계다 — 다른 설계 문서를 열지 않는다(토큰 · 엉뚱한 절을 따르는 것을 막는다)
  jq -r --arg id "$1" --arg parked_for "$(parked_reason "$1")" --argjson feature_file "$feature_file" --arg screens "$(screens_list_text "$1")" \
    '.features[] | select(.id == $id) |
    "기능 id: \(.id)\n설명: \(.description)\n완료 기준(acceptance): `\(.acceptance)`"
    + (if .designDoc == null then ""
       elif $feature_file then "\n상세 설계: \(.designDoc) — 이 기능만의 설계 파일이다. 이 파일만 읽고 그대로 따른다(다른 설계 문서는 열지 않는다). 인터페이스 · 데이터 · 연산 명세의 규칙과 케이스 · 오류 처리를 그대로 만들고, 검증 계획대로 확인한다."
       else "\n설계 문서: \(.designDoc) — 이 기능에 해당하는 구성 요소·설계 결정·요구 원천 절만 찾아 읽고 그대로 따른다." end)
    + (if (.figma // "") != "" then "\n\n[화면 기준 — Figma] \(.figma)\n- 이 노드를 Figma MCP 로 열어 레이아웃·간격·색·글꼴·상태(빈·로딩·오류)를 확인하고 그대로 만든다. 파일 전체를 훑지 않는다.\n- 저장소의 디자인 시스템(토큰·공용 컴포넌트)이 있으면 그것으로 표현한다. 값을 하드코딩해 흉내 내지 않는다.\n- Figma 를 열 수 없으면 추측해서 만들지 않는다. 판단 요청(needsDecision)으로 그렇다고 알린다." else "" end)
    + (if .security == null then ""
       else "\n\n[보안 대상] \(.security.reason) (표시: \(.security.by)\(if (.security.items // []) | length > 0 then " · 항목: " + (.security.items | join(", ")) else "" end))"
            + "\n- 아래 품질 기준의 보안 항목(S…)을 지킨다. 각 항목의 확인 방법에 적힌 보안 시험을 이 기능이 새로 만든 경로 · 입력 · 저장에 대해 쓴다 — 검증자가 시험이 있는지와 통과하는지를 본다."
            + "\n- 이미 있는 공용 장치(인증 필터 · 입력 검증기 · CSRF 미들웨어 등, 다른 기능이 만들고 시험한 것)를 쓰기만 하면 그 장치의 시험은 다시 쓰지 않는다. 이 기능의 경로가 그 장치를 거치는지만 시험한다." end)
    # Claude Design 화면은 저장소 안 사본이 계약이다 — 루프에는 원본을 여는 도구(Artifact)가 없다(docs/design/claude-design.md D1)
    + (if .claudeDesign == null then ""
       else "\n\n[화면 기준 — Claude Design 사본] \(.claudeDesign.screens)\n원본(사람이 보는 것): \(.claudeDesign.link)"
            + (if $screens == "" then "\n- 사본 파일이 없다(\(.claudeDesign.screens)) — 추측해서 만들지 않는다. 판단 요청(needsDecision)으로 그렇다고 알린다."
               else "\n사본 파일:\n\($screens)"
                    + "\n- 이 사본이 화면의 계약이다. 파일을 Read 로 읽어 레이아웃 · 크기 · 간격 · 색 · 글꼴 · 문구 · 상태(빈 · 로딩 · 오류)를 확인하고 그대로 만든다. .dc.html 의 {{이름}} 은 같은 파일 data-props 의 default 값이다."
                    + "\n- 원본 링크는 열지 않는다. 사본을 고치지 않는다 — 디자인을 바꿔야 하면 판단 요청으로 알린다."
                    + "\n- 저장소의 디자인 시스템(토큰 · 공용 컴포넌트)이 있으면 그것으로 표현한다. 값을 하드코딩해 흉내 내지 않는다." end) end)
    + (if (.baseline // []) | length > 0
       then "\n\n[이 기능이 맡은 기본 동작 — 설계에서 반영하기로 했다]\n" + ([.baseline[] | "- \(.id) \(.title): \(.how)"] | join("\n"))
       else "" end)
    + ([(.decisions // [])[] | select((.by // "human") != "plan")] as $human
       | if ($human | length) > 0
         then "\n\n[사람이 내린 결정 — 그대로 따른다]\n"
              + ([$human[] | "- \(.question) → \(.answer)" + (if (.reason // "") != "" then " (이유: \(.reason))" else "" end)] | join("\n"))
         else "" end)
    + ([(.decisions // [])[] | select(.by == "plan")] as $plan
       | if ($plan | length) > 0
         then "\n\n[계획에서 정한 것 — 명세 전체를 보고 정한 겉 동작이다. 그대로 따른다. 인수 시험이 이것을 확인한다]\n"
              + ([$plan[] | "- \(.question) → \(.answer)" + (if (.reason // "") != "" then " (근거: \(.reason))" else "" end)] | join("\n"))
         else "" end)
    + (if (.assumptions // []) | length > 0
       then "\n\n[앞 시도에서 사람 대신 정한 것 — 사람이 아직 보지 않았다. 바꿀 까닭이 없으면 그대로 따른다(바꾸면 feature assume 으로 다시 남긴다)]\n"
            + ([.assumptions[] | "- \(.question) → \(.choice)" + (if (.why // "") != "" then " (이유: \(.why))" else "" end)] | join("\n"))
       else "" end)
    + (if (.disputes // []) | length > 0
       then "\n\n[인수 시험 이의의 판정 — 시험은 이 판정대로다. 시험 파일은 고치지 않는다]\n"
            + ([.disputes[] | "- " + (if .verdict == "fix" then "시험 주인이 시험을 고쳤다" else "시험 주인이 시험을 지켰다 — 구현을 시험에 맞춘다" end)
                + ": \(.ownerReason)" + (if (.files // []) | length > 0 then " (\(.files | join(", ")))" else "" end)] | join("\n"))
       else "" end)
    + (if (.followUps // []) | length > 0
       then "\n\n[다른 기능의 검증자가 이 기능에 넘긴 후속 과제 — 이 기능의 범위에서 다룬다]\n" + ([.followUps[] | "- \(.note) (\(.from) 검증에서)"] | join("\n"))
       else "" end)
    + (if (.parked.ref // "") != "" and .status == "pending" then
         (if $parked_for == "needs-decision" or $parked_for == "interrupted" or $parked_for == "disputed"
          then "\n\n[\(if $parked_for == "interrupted" then "실행이 끊겨" elif $parked_for == "disputed" then "시험 이의 때" else "판단 대기 때" end) 보관한 변경이 있다 — \(.parked.ref)] 구현을 시작할 때(feature start) 지금 트리에 되살린다. 되살리지 못했으면(맨 위 알림) 필요한 부분을 보관본에서 가져와 다시 만든다."
          else "\n\n[앞 시도의 변경은 보관돼 있다 — \(.parked.ref)] 실패 · 반려 사유를 고친 구조로 다시 만든다. 보관본은 참고만 한다(그대로 되살리지 않는다)." end)
       else "" end)
    + (if (.attempts // 0) > 0 and (.lastFailure // "") != ""
       then "\n\n[직전 시도 실패 — 이번에 반드시 해결한다. 그 자리를 막는 수정이 아니라 원인을 구조로 해결한다] \(.lastFailure)"
            + (if (.lastFailureDetail // "") != "" then "\n```\n\(.lastFailureDetail)\n```" else "" end)
       else "" end)' "$(features_file)"
}

# 버그 수정 기능(feature add --bug)의 규칙 — 재현 먼저. 게이트가 고친 코드를 빼고 한 번 더 돌린다는 것을 미리 알려, 시험을 고친 코드와
#   가를 수 없게 쓰거나 새 함수만 부르는 시험을 쓰다 떨어지지 않게 한다(lib/reproduction.sh, docs/design/bug-reproduction.md)
bug_fix_rules() {  # bug_fix_rules <id>
  local bug
  bug="$(feature_field "$1" bug)"
  [[ -n "$bug" ]] || return 0
  cat <<RULES

[버그 수정] 증상: $bug
- 고치기 전에 재현한다. 지금 코드에서 이 증상 때문에 실패하는 시험을 먼저 쓰고, 완료 기준을 돌려 실패하는 것과 그 까닭이 증상인지 본다. 그다음 원인을 고친다.
- 시험은 고치는 코드와 다른 시험 파일에, 완료 기준이 돌리는 자리에 쓴다. 고치면서 새로 만든 함수가 아니라 증상이 드러나는 기존 입구(화면 · API · 이미 있는 함수)로 시험한다.
- 게이트가 완료 기준을 통과시킨 뒤 고친 코드만 빼고 한 번 더 돌린다. 그때도 통과하면 버그를 잡지 못하는 시험이라 막는다.
- 재현되지 않으면 짐작으로 고치지 않는다. 무엇을 해 봤는지와 함께 판단 요청으로 알린다.
RULES
}

# 워크스페이스 프로젝트에서 이 기능이 맡은 폴더와 그 폴더의 빌드 명령 (워크스페이스가 없거나 루트뿐이면 빈 출력)
workspace_brief_block() {
  local workspace compile
  for workspace in "${FEATURE_WORKSPACES[@]}"; do
    [[ "$workspace" == "$ROOT_WORKSPACE" ]] && continue
    compile="$(workspace_cfg "$workspace" '.build.compileCommand')"
    if [[ -n "$compile" ]]; then
      printf '워크스페이스: %s — 빌드는 그 폴더에서 `%s`\n' "$(workspace_label "$workspace")" "$compile"
    else
      printf '워크스페이스: %s — 빌드 명령 없음\n' "$(workspace_label "$workspace")"
    fi
  done
  return 0
}

implement_rules() {
  cat <<'RULES'
규칙
- 이 기능에 필요한 만큼만 바꾼다. 요구되지 않은 추상화는 만들지 않는다 (Q7).
- 아래 품질 기준을 지킨다. 독립 검증자가 같은 기준의 대조표로 판정하고, 하나라도 어기면 반려된다.
- 끝내기 전에 acceptance 명령을 직접 실행해 통과를 확인한다.
- 테스트를 지우거나, assertion 을 줄이거나, skip 하지 않는다. 하네스가 감시한다.
- .harness/ 아래 파일을 편집하지 않는다. 판정과 기록은 하네스가 한다.
- 파일 · 폴더를 지울 때는 `rm` 대신 `.harness/bin/harness rm 경로` 를 쓴다(지운 것은 .harness/runs/removed/ 로 옮겨져 되살릴 수 있다).
- 동작을 확인하려고 만드는 코드 · 파일은 저장소 밖 임시 폴더(`$TMPDIR` 등)에 둔다. 저장소에 조사용 파일을 남기지 않는다.
RULES
}

# 정할 수 없는 설계 결정을 만났을 때(loop.decisions). assume(기본): 사람 대신 정하고 feature assume 로 남긴다 — 무인 루프에서는
#   질문에 답할 사람이 없어 기능이 끝까지 판단 대기로 남았다(비교 실험 r048, T25). 되돌릴 수 없는 것만 묻는다(docs/design/assumed-decisions.md).
#   ask: 예전처럼 늘 묻는다. 단독 모드는 기능마다 루프로 돌아가지 않으니 묻는 길이 feature ask 다.
decision_rules() {  # decision_rules <기능 id 또는 자리 표시> <mode>
  local ask dispute
  if [[ "$2" == solo ]]; then
    ask="\`.harness/bin/harness feature ask $1 --question \"질문과 선택지\"\` 로 남기고(변경은 하네스가 보관한다) 다음 기능으로 간다"
    dispute="\`.harness/bin/harness feature dispute $1 --reason \"어느 단언이 · 왜\"\` 로 남기고(변경은 하네스가 보관한다) 다음 기능으로 간다"
  else
    ask="아무 파일도 바꾸지 말고 needsDecision=true 와 질문 하나(선택지 포함)를 돌려준다"
    dispute="dispute 에 어느 단언이 · 왜를 적어 돌려준다(하네스가 이의로 남기고 변경을 보관한다)"
  fi
  printf '\n'
  # 먼저 찾기 — 찾으면 알 수 있는 사실은 판단이 아니다(docs/research/autonomous-decisions.md 1절).
  #   후속 벤치마크에서 잃은 겉 동작 대부분이 저장소 · 뒤 기능 설명에 이미 있던 것이었다: 위치 클래스는 (행,열)인데 기록은 (열,행)으로
  #   정했다(f05 · f08, 옛 판 r038 도), 다시 보기의 처음 표시는 뒤 기능(18) 설명에 힌트가 있었다(research/harness-comparison/15).
  #   Codex 계획 모드도 "Discoverable facts … explore first" 로 나누고, HiL-Bench 는 환경을 탐색할 때 막힘을 61%, 명세만 볼 때 11% 찾았다.
  printf '먼저 찾는다 — 찾으면 알 수 있는 것은 판단이 아니다\n'
  printf -- '- 고르기 전에 찾는다: 저장소에 이미 있는 같은 것의 표현(좌표 순서 · 0/1 기준 · 단위 · 이름 · 문구 · 요소 순서), 다른 기능의 설명(뒤에 올 기능 포함 — `.harness/bin/harness feature list --json --fields id,description`), 설계 문서.\n'
  printf -- '- 찾은 것이 있으면 그대로 따른다. 새로 보이는 표시도 저장소에 있는 같은 것과 같은 표현을 쓴다. 따른 것은 판단이 아니니 남기지 않는다. 찾은 것과 다르게 가야 하면 그것은 판단이다 — 아래 절을 따르고 다르게 간 이유를 적는다.\n'
  printf -- '- 이름·파일 배치 같은 사소한 구현 세부는 기존 코드 관례를 따라 스스로 정한다. 묻지도 남기지도 않는다.\n'
  printf '\n'
  if [[ "$(cfg '.loop.decisions')" == ask ]]; then
    printf '판단 요청\n'
    printf -- '- 기능 설명·저장소 코드·설계 문서·위의 결정으로 정할 수 없는 설계 결정이 있으면, 추측으로 고르지 않는다.\n  %s.\n' "$ask"
  else
    printf '판단 — 사람 대신 정하고 남긴다\n'
    printf -- '- 기능 설명·저장소 코드·설계 문서·위의 결정으로 정할 수 없는 설계 결정이 있어도 멈추지 않는다. 요구 문장을 모두 만족하는 선택지 가운데 되돌리기 쉽고 범위가 가장 작은 것을 고른다.\n'
    printf -- '  고르자마자 남긴다: `.harness/bin/harness feature assume %s --question "질문" --choice "고른 것" --why "이유 · 버린 선택지"` — 사람이 나중에 보고 받아들이거나 바꾼다.\n' "$1"
    printf -- '- 다음은 정하지 않고 묻는다: 데이터를 지우거나 되돌릴 수 없게 바꾸는 것 · 비용이 드는 것(유료 서비스 · 결제) · 비밀값 · 계정 · 외부에 공개하는 것 · 요구끼리 부딪혀 둘 다 만족할 수 없는 것. 묻는 법: %s.\n' "$ask"
  fi
  printf -- '- 요구 안의 두 곳이 서로 다르면(타입 정의와 예시의 이름이 다르다 등) 한쪽만 고르지 않는다. 둘을 함께 만족하게 만들고, 그럴 수 없을 때만 판단을 요청한다. acceptance 가 둘 다 통과시켜도 같다.\n'
  # 인수 시험 — 구현자는 고치지 않고, 틀렸으면 이의한다(docs/design/acceptance-disputes.md). 게이트 "시험 보호" 가 바꾼 줄을 막는다.
  #   f06 은 통과할 수 없는 task-19 시험에 판단 대기로 남아 뒤 기능까지 잃었다 — 판단 요청은 사람이 답해도 구현자가 시험을 고칠 수 없다.
  printf -- '- 인수 시험(acceptance 가 돌리는 시험 파일)은 고치지 않는다. 새 경우를 덧붙이는 것만 된다. 시험이 요구와 맞지 않거나 요구를 만족하는 어떤 구현으로도 통과할 수 없으면(모순 · 불가능한 판정 · 시험 코드 결함) 요구를 어겨 맞추지 않고 이의를 남긴다: %s. 구현하지 않은 시험 주인이 판정한다.\n' "$dispute"
  printf -- '- 이의는 시험이 틀렸을 때만이다. 구현이 어려운 것은 이의가 아니다 — 시험 주인이 시험을 지키면 시도 하나를 쓴다.\n'
}

implement_mode_rules() {  # implement_mode_rules <id> <mode>
  case "$2" in
    sequential)
      echo "- git commit 하지 않는다." ;;
    light)
      echo "- git commit 하지 않는다."
      echo "- 게이트는 네가 돌린다. 다 만들면 \`.harness/bin/harness feature verify $1\` 를 실행한다. 실패하면 출력의 사유를 원인부터 고쳐 다시 실행하고, 통과하면 끝낸다."
      echo "  같은 실패가 되풀이되거나 시도 한도에 닿으면 하네스가 이 기능을 막힘으로 바꾼다 — 그때는 멈추고 사유를 돌려준다."
      auto_commit_enabled || echo "- 커밋 없이 운용한다. verify 전에 바꾼 파일을 범위로 적는다: \`.harness/bin/harness feature claim $1 --files 경로,경로\`"
      echo "- 독립 검증자는 루프 끝에 이 루프의 기능들을 한꺼번에 본다(화면은 실제로 띄워서)."
      echo "- 테스트 코드는 acceptance 가 요구하는 것과, 핵심 규칙(돈 · 권한 · 데이터 변환 · 상태 전이) · 회귀 위험이 큰 곳에만 쓴다. 화면 동작을 확인하려고 테스트를 늘리지 않는다." ;;
    isolated)
      cat <<RULES
- 너는 따로 떨어진 git 워크트리에 있다. 다른 기능이 동시에 다른 워크트리에서 구현되고 있다.
- 의존성(node_modules 등)이 없어 acceptance 를 못 돌리면 건너뛰어도 된다. 하네스가 메인 작업 트리에서 다시 검증한다.
- 구현을 마치면 아래 명령으로 네 브랜치에 커밋하고, branch 에 그 이름을 돌려준다.
\`\`\`bash
git checkout -q -b harness/wip-$1
git add -A -- . ':(exclude).harness'
git commit -q -m "wip($1)"
\`\`\`
RULES
      ;;
    shared)
      cat <<'RULES'
- git commit 하지 않는다.
- 같은 작업 트리에서 다른 기능이 동시에 구현되고 있다. 이 기능에 필요한 파일만 바꾸고, 다른 파일은 건드리지 않는다.
- 빌드·테스트는 잠금을 잡고 실행한다: `.harness/bin/harness lock run -- <명령>`
- 끝나면 filesChanged 에 바꾸거나 만든 파일을 빠짐없이 적는다. 하네스가 그 파일만으로 이 기능을 검증한다.
RULES
      ;;
  esac
}

# 포맷은 검증자가 보지 않고 게이트(formatCheckCommand)가 본다. 구현자가 미리 맞추면 포맷 때문에 다시 도는 바퀴가 없다.
#   워크스페이스 프로젝트면 이 기능의 워크스페이스마다, 그 폴더에서 도는 명령(cd <dir> && …)으로 적는다.
format_rule() {  # format_rule <mode>
  local workspace format check formatter=0
  for workspace in "${FEATURE_WORKSPACES[@]}"; do
    format="$(workspace_build_command "$workspace" formatCommand)"
    check="$(workspace_build_command "$workspace" formatCheckCommand)"
    [[ -z "$format$check" ]] && continue
    if [[ "$1" == shared ]]; then
      [[ -n "$check" ]] && echo "- 포맷은 게이트(\`$check\`)가 본다. 포매터는 다른 기능의 파일까지 바꾸니 돌리지 않는다 — 바꾼 파일을 주변 코드의 포맷에 맞춰 쓴다."
    elif [[ -n "$format" ]]; then
      echo "- 끝내기 전에 \`$format\` 로 포맷을 맞춘다. 게이트가 포맷을 검사한다."
      formatter=1
    else
      echo "- 끝내기 전에 \`$check\` 가 통과하는지 확인한다. 게이트가 같은 검사를 한다."
    fi
  done
  # 워크트리에서는 git 저장소를 찾는 포매터(Spotless ratchet 의 JGit 등)가 실패한다(현장 보고 H10). 게이트는 메인 트리에서 돈다.
  [[ "$1" == isolated && "$formatter" -eq 1 ]] && echo "- 포매터가 이 워크트리에서 실패하면(git 저장소를 찾지 못하는 등) 건너뛴다. 하네스가 메인 작업 트리에서 포맷을 검사한다."
  return 0
}

attempt_number() { echo $(( $(feature_field "$1" attempts) + 1 )); }

one_shot_notice() {  # one_shot_notice <id> <역할>
  printf '[기능 %s · 시도 %s · %s 전용] 이 지시 하나만 처리하고 끝낸다. 끝난 뒤 후속 지시를 받지 않는다.\n' \
    "$1" "$(attempt_number "$1")" "$2"
  printf '후속 작업(반려 수정·추가 요구·새 작업)은 새 에이전트가 새 프롬프트로 한다. 새 작업은 harness feature add 로 새 기능이 된다.\n\n'
}

# 다른 기능의 보관본이 새로 만든 파일 — 승인 · 재개 때 트리로 돌아온다. 같은 이름 · 번호로 새 파일을 만들면 그때 부딪힌다
#   (현장 보고 AA4: 보관된 기능의 트러블슈팅 T22 와 그 사이 다른 기능이 새로 쓴 T22 가 겹쳤다). 보관본이 없으면 아무것도 싣지 않는다.
parked_new_files_block() {  # parked_new_files_block <id>
  local other kind ref files=""
  while IFS=$'\t' read -r other kind ref; do
    case "$kind" in
      patch) [[ -f "$PROJECT_ROOT/$ref" ]] && files+="$(awk '/^diff --git / { p = $4; sub(/^b\//, "", p) } /^new file mode/ { print p }' "$PROJECT_ROOT/$ref")"$'\n' ;;
      branch) files+="$(git diff --name-only --no-renames --diff-filter=A "$ref^" "$ref" 2>/dev/null || true)"$'\n' ;;
    esac
  done < <(jq -r --arg id "$1" '.features[] | select(.id != $id and (.parked.ref // "") != "") | [.id, (.parked.kind // ""), .parked.ref] | @tsv' "$(features_file)")
  files="$(awk 'NF && !seen[$0]++' <<<"$files" | awk 'NR <= 30')"
  [[ -n "$files" ]] || return 0
  printf '\n[다른 기능의 보관본이 새로 만든 파일 — 승인 · 재개 때 트리로 돌아온다. 같은 이름 · 번호로 새 파일을 만들지 않는다]\n'
  sed 's/^/- /' <<<"$files"
}

implement_prompt() {  # implement_prompt <id> <mode> [세션 지시의 기준 버전 — 단독]
  [[ "$2" == solo ]] && { solo_feature_prompt "$1" "${3:-}"; return; }
  one_shot_notice "$1" "구현"
  printf '너는 기능 하나를 구현하는 코더다. 이 저장소의 CLAUDE.md·AGENTS.md 규칙을 따른다.\n\n'
  feature_brief_block "$1"
  bug_fix_rules "$1"
  parked_new_files_block "$1"
  design_reference_brief
  workspace_brief_block
  printf '\n'
  implement_rules
  implement_mode_rules "$1" "$2"
  flow_doc_rules "$1"
  format_rule "$2"
  decision_rules "$1" "$2"
  printf '\n# 품질 기준 (검증 대조표 항목 · 기준 버전 %s)\n\n' "$(criteria_version)"
  print_review_criteria
}

# ── 단독 구현자 ─────────────────────────────────────────────────────
# 기능마다의 지시(feature start ID --mode solo): 그 기능의 몫만 싣는다. 규칙 · 기준은 세션 지시(prompt solo)에 한 번 있다 —
#   기능마다 되풀이하면 맥락이 기능 수만큼 커지고 매 턴 다시 읽는다(docs/design/solo-mode.md D5). 이 기능의 기준 버전이 세션 지시와
#   다르면(보안 표시 · 다른 워크스페이스) 기준을 다시 싣는다 — 그 기능의 대조표 항목이 다르다.
solo_feature_prompt() {  # solo_feature_prompt <id> [세션 지시의 기준 버전]
  local extra version
  version="$(criteria_version)"
  printf '[기능 %s · 시도 %s · 단독 구현] 세션 지시의 순서(시작 → 구현 → 기록)대로 이 기능을 끝낸 뒤 다음 기능으로 간다.\n\n' "$1" "$(attempt_number "$1")"
  feature_brief_block "$1"
  bug_fix_rules "$1"
  parked_new_files_block "$1"
  design_reference_brief
  workspace_brief_block
  extra="$(flow_doc_rules "$1"; format_rule solo)"
  [[ -n "$extra" ]] && printf '\n이 기능에 더하는 규칙\n%s\n' "$extra"
  if [[ -n "$2" && "$2" == "$version" ]]; then
    printf '\n품질 기준: 세션 지시의 기준(버전 %s)과 같다.\n' "$version"
    return 0
  fi
  [[ -n "$2" ]] && printf '\n이 기능의 품질 기준은 세션 지시(버전 %s)와 다르다 — 보안 · 워크스페이스 기준이 붙는다. 이 기능은 아래 기준으로 만든다.\n' "$2"
  printf '\n# 품질 기준 (검증 대조표 항목 · 기준 버전 %s)\n\n' "$version"
  print_review_criteria
}

# 단독 구현자의 세션 지시(harness prompt solo): 절차 · 규칙 · 품질 기준을 한 번에 낸다. 읽기만 한다(원장을 바꾸지 않는다).
#   기준은 보안 기준을 뺀 범위다 — 보안 표시가 붙은 기능은 버전이 달라 기능 지시가 자기 기준을 싣는다.
solo_session_prompt() {  # solo_session_prompt <기능 수> <기준 버전> [같은 종류의 기준 기능]
  local files_hint="" like=""
  [[ -n "${3:-}" ]] && like=" --like $3"
  auto_commit_enabled || files_hint=' --files 바꾼파일,바꾼파일'
  cat <<PROMPT
[단독 구현자] 이 저장소의 남은 기능을 최대 $1개까지 차례로 구현하고 기록한다. 이 저장소의 CLAUDE.md·AGENTS.md 규칙을 따른다.
기능마다 새 에이전트를 띄우지 않는다 — 앞 기능에서 읽은 코드는 다시 읽지 않아도 된다. 대신 기능마다 아래 순서를 빠짐없이 지킨다.

순서 (기능 하나마다)
1. \`.harness/bin/harness loop tick --json\` — 출력의 stopRequested 나 stop 이 true 면 새 기능을 고르지 않고 끝낸다(결과 stopped: true).
2. \`.harness/bin/harness feature next --json --fields id$like\` — id 가 없으면 끝낸다.$([[ -n "$like" ]] && printf ' 묶음은 같은 종류(구현자 종류 · 워크스페이스)끼리만 — 다른 종류가 먼저면 비어서 끝난다.')
3. \`.harness/bin/harness feature start <id> --mode solo --criteria-seen $2\` — 그 기능의 지시다. 아래 규칙 · 품질 기준과 함께 따른다.
4. 구현하고, acceptance 명령을 직접 실행해 통과를 확인한다.
5. \`.harness/bin/harness feature record <id>$files_hint --json\` 로 기록한다. 기록이 게이트(빌드 · 포맷 · 테스트 약화 · acceptance)를 돌리고, 통과하면 검토 전으로 남긴다.
   - result 가 passing 이면 다음 기능으로 간다.
   - 아니면 출력의 사유를 원인부터 고쳐 다시 기록한다. 그 자리만 막는 수정이 아니라 원인을 구조로 고친다.
   - 하네스가 이 기능을 막힘(blocked)으로 바꾸면(같은 실패 되풀이 · 시도 한도) 그 기능은 두고 다음 기능으로 간다.
   - 기록되지 않은 기능이 있으면 다음 기능의 start 가 거부된다 — 기록 · 막힘 · 판단 대기(feature ask) 가운데 하나로 끝낸 뒤 넘어간다.
6. 기능 $1개를 마쳤으면(기록 · 막힘 · 판단 대기 모두 센다) 끝낸다.
PROMPT
  auto_commit_enabled || printf -- '- 커밋 없이 운용한다. 기록할 때 --files 에 이 기능에서 바꾸거나 만든 파일을 빠짐없이 적는다 — 그 파일이 이 기능의 범위다.\n'
  cat <<'PROMPT'
- git commit 하지 않는다. 기록이 한다.
- 독립 검증자는 루프 끝에 이 루프의 기능들을 한꺼번에 본다(화면은 실제로 띄워서).
- 테스트 코드는 acceptance 가 요구하는 것과, 핵심 규칙(돈 · 권한 · 데이터 변환 · 상태 전이) · 회귀 위험이 큰 곳에만 쓴다. 화면 동작을 확인하려고 테스트를 늘리지 않는다.
- 끝나면 stopped(1번에서 멈췄는가)와 무엇을 했는지 2~3문장을 돌려준다.

PROMPT
  implement_rules
  decision_rules "<id>" solo
  printf '\n# 품질 기준 (검증 대조표 항목 · 기준 버전 %s)\n\n' "$2"
  print_review_criteria
}

emit_solo_prompt() {  # emit_solo_prompt [--limit N] [--like ID] [--json]
  local limit version prompt like
  limit="$(flag_value --limit "$@")"
  limit="${limit:-$(solo_batch)}"
  [[ "$limit" =~ ^[1-9][0-9]*$ ]] || die "$EXIT_USAGE" "--limit 은 1 이상의 정수"
  like="$(flag_value --like "$@")"
  [[ -z "$like" ]] || jq -e --arg id "$like" 'any(.features[]; .id == $id)' "$(features_file)" >/dev/null || die "$EXIT_USAGE" "--like 의 기능이 없다: $like"
  CRITERIA_SECURITY=no
  version="$(criteria_version)"
  prompt="$(solo_session_prompt "$limit" "$version" "$like")"
  emit_prompt "$(json_mode_of "$@")" "$(jq -cn --argjson n "$limit" --arg v "$version" '{limit: $n, criteriaVersion: $v}')" "$prompt"
}

# 구현 프롬프트를 낼 때의 기준 버전을 원장에 남긴다. 검증 때 기준이 바뀌었으면 알린다.
# 구현을 시작했다고 남긴다: 그때의 기준(버전·항목)과 구현 위치(mode).
# mode 가 isolated 면 변경은 자기 워크트리에 있다. 그 밖이면 이 작업 트리에 쌓인다(lib/record.sh 의 소유권 판단).
remember_implementation_start() {  # remember_implementation_start <id> <mode>
  set_feature_fields "$1" "$(jq -cn --arg v "$(criteria_version)" --argjson ids "$(criteria_ids_json)" --arg mode "$2" \
    '{implementedUnder: {criteriaVersion: $v, criteriaIds: $ids, mode: $mode}}')"
  trace_add implement "$(jq -cn --arg id "$1" --arg mode "$2" --argjson n "$(attempt_number "$1")" '{feature: $id, mode: $mode, attempt: $n}')"
}

# 구현 시점 기준과 지금 기준이 다르면 한 단락 (같으면 빈 출력)
criteria_change_notice() {  # criteria_change_notice <id>
  local then now added
  then="$(jq -r --arg id "$1" '.features[] | select(.id == $id) | .implementedUnder.criteriaVersion // empty' "$(features_file)")"
  now="$(criteria_version)"
  [[ -z "$then" || "$then" == "$now" ]] && return 0
  added="$(jq -r --arg id "$1" --argjson now "$(criteria_ids_json)" \
    '(.features[] | select(.id == $id) | .implementedUnder.criteriaIds // []) as $old
     | [$now[] | select(. as $x | $old | index($x) | not)] | join(", ")' "$(features_file)")"
  printf '⚠️ 구현 시점의 기준(%s)과 지금 기준(%s)이 다르다.' "$then" "$now"
  [[ -n "$added" ]] && printf ' 구현 뒤에 추가된 항목: %s — 구현자는 이 항목을 모르고 구현했다. 대조표에서 특히 본다.' "$added"
  printf '\n\n'
}

# 판단 대기로 떠날 때 보관한 변경은 결정을 받은 뒤 이어서 쓴다 — 결정은 보통 그 일부에 관한 것이고 나머지 작업은 그대로 유효하다.
#   시험 이의(disputed)도 같다 — 판정은 시험 하나에 관한 것이고, 구현은 시험이 고쳐지면 그대로 통과할 수 있다(f06 task-19).
#   구현을 시작할 때 지금 트리에 되살린다(feature start). 결정 직후(decide)가 아니라 이때 하는 것은, 사람이 결정하는 동안
#   루프가 다른 기능을 이 트리에서 구현하고 있을 수 있어서다. 막힘 · 사람 park 의 보관본은 되살리지 않는다(참고로만 알린다).
#   격리(워크트리) 구현에서는 보관본이 그 워크트리에 없어 되살리지 않는다. → 프롬프트 맨 위에 붙일 한 줄 (할 일이 없으면 빈 출력)
resume_after_decision() {  # resume_after_decision <id> <mode>
  local why
  why="$(parked_reason "$1")"
  [[ "$(feature_field "$1" status)" == "$STATUS_PENDING" && ( "$why" == needs-decision || "$why" == interrupted || "$why" == disputed ) && "$2" != isolated ]] || return 0
  [[ -n "$(parked_ref "$1")" ]] || return 0
  local ref
  ref="$(parked_ref "$1")"
  if bring_back_changes "$1"; then
    adopt_patch_scope "$1"
    drop_parked "$1"
    trace_add resume "$(jq -cn --arg id "$1" --arg ref "$ref" '{feature: $id, result: "resumed", ref: $ref}')"
    if [[ "$why" == interrupted ]]; then
      printf '[실행이 끊겨 보관한 이 기능의 앞 시도(%s)를 지금 트리에 되살렸다 — 판정을 받지 않은 작업이다. 이어서 마무리하고, 처음부터 다시 만들지 않는다]\n' "$ref"
    elif [[ "$why" == disputed ]]; then
      printf '[시험 이의 때 보관한 이 기능의 앞 시도(%s)를 지금 트리에 되살렸다 — 아래 "인수 시험 이의의 판정" 에 맞춰 이어서 고친다. 처음부터 다시 만들지 않는다]\n' "$ref"
    else
      printf '[판단 대기 때 보관한 변경(%s)을 지금 트리에 되살렸다 — 결정에 맞춰 이어서 고친다. 결정과 맞지 않는 부분은 고치거나 빼고, 처음부터 다시 만들지 않는다]\n' "$ref"
    fi
  else
    trace_add resume "$(jq -cn --arg id "$1" --arg ref "$ref" --arg e "${BRING_BACK_ERROR:0:300}" '{feature: $id, result: "conflict", ref: $ref, detail: $e}')"
    printf '[판단 대기 때 보관한 변경(%s)을 지금 트리에 되살리지 못했다(충돌) — 결정에 맞춰 필요한 부분을 보관본에서 가져와 다시 만든다]\n%s\n' "$ref" "$(head -n 5 <<<"$BRING_BACK_ERROR")"
  fi
}

# emit_implement_prompt <id> [--start] [--mode M] [--json]
#   --start 면 구현 시작으로 남긴다(feature start). 없으면 읽기만 한다(prompt implement · feature brief) — 원장을 바꾸지 않는다.
emit_implement_prompt() {
  local id="$1" mode prompt; shift
  mode="$(flag_value --mode "$@")"
  mode="${mode:-sequential}"
  [[ "$mode" =~ ^($IMPLEMENT_MODES)$ ]] || die "$EXIT_USAGE" "--mode 는 sequential · isolated · shared · light · solo"
  set_feature_criteria_scope "$id"   # 워크스페이스 · 기준 범위 (검증 프롬프트 · 대조표 판정과 같은 함수)
  local resumed=""
  # 이 시도가 시작할 때의 트리 — 앞 시도를 되살리기 전에 남긴다(되살린 것도 이 시도의 변경이다). 범위 없는 보관이 이 뒤에 바뀐 것만 담는다(AA5)
  has_flag --start "$@" && remember_attempt_start "$id"
  has_flag --start "$@" && resumed="$(resume_after_decision "$id" "$mode")"
  prompt="$(implement_prompt "$id" "$mode" "$(flag_value --criteria-seen "$@")")"
  [[ -n "$resumed" ]] && prompt="$resumed"$'\n\n'"$prompt"
  has_flag --start "$@" && remember_implementation_start "$id" "$mode"
  emit_prompt "$(json_mode_of "$@")" "$(jq -cn --arg id "$id" --arg mode "$mode" '{id: $id, mode: $mode}')" "$prompt"
}

# ── 검증자 ──────────────────────────────────────────────────────────
review_submit_rule() {  # review_submit_rule <id> <mode>
  if [[ "$2" == loop ]]; then
    cat <<SUBMIT
대조표 JSON 을 .harness/verdicts/$1.json 에 저장한다
(작업 트리의 다른 곳에 파일을 만들면 "게이트 후 변경됨" 으로 반려된다).
제출은 루프가 그 파일로 한다 — feature review 를 직접 실행하지 않는다(두 번 제출된다). 결과로는 저장했는지와 한 줄 요약만 돌려준다.
SUBMIT
    return
  fi
  cat <<SUBMIT
대조표 JSON 을 .harness/verdicts/$1.json 에 저장해 제출한다
(작업 트리의 다른 곳에 파일을 만들면 "게이트 후 변경됨" 으로 반려된다):
  .harness/bin/harness feature review $1 --verdict-file .harness/verdicts/$1.json
SUBMIT
}

review_prompt_header() {  # review_prompt_header <id> <mode>
  one_shot_notice "$1" "검증"
  criteria_change_notice "$1"
  printf '너는 기능 %s 을 구현하지 않은 독립 검증자다. 파일을 고치거나 커밋하지 않는다.\n' "$1"
  printf '아래 프로토콜·기준·대조표 항목·변경을 읽고, 바뀐 파일은 직접 열어 확인한 뒤 대조표를 낸다.\n'
  review_submit_rule "$1" "$2"
  printf '\n'
}

review_prompt() {  # review_prompt <id> <mode>
  review_prompt_header "$1" "$2"
  bash "$HARNESS_HOME/commands/review.sh" --context "$1"
}

# 경량 모드의 묶음 검증: 검토 전으로 기록된 기능 전부를 검증자 하나가 본다(루프 끝). 기능마다 대조표 파일 하나.
batch_review_header() {  # batch_review_header <mode>
  printf '너는 아래 기능들을 구현하지 않은 독립 검증자다. 파일을 고치거나 커밋하지 않는다.\n'
  printf '기능들은 게이트(빌드 · 포맷 · 테스트 약화 · acceptance)만 통과하고 검토 전으로 기록됐다. 기능마다 아래 프로토콜대로 대조표를 만들어\n'
  printf '.harness/verdicts/<기능 id>.json 에 저장한다(기능 하나에 파일 하나, 작업 트리의 다른 곳에 파일을 만들지 않는다).\n'
  printf '화면을 바꾼 기능은 런타임 확인 MCP 가 연결돼 있으면 앱을 띄워 실제 화면으로 확인한다. 테스트 코드가 없는 동작은 이렇게 확인한 결과로 판정한다.\n'
  if [[ "$1" == loop ]]; then
    printf '제출은 루프가 그 파일들로 한다 — feature review 를 직접 실행하지 않는다. 결과로는 저장한 기능 id 와 한 줄 요약만 돌려준다.\n\n'
  else
    printf '다 저장했으면 한꺼번에 제출한다: .harness/bin/harness feature review-batch\n\n'
  fi
}

emit_batch_review_prompt() {  # emit_batch_review_prompt [--mode standalone|loop] [--ids a,b] [--json]
  local mode prompt ids only
  mode="$(flag_value --mode "$@")"
  mode="${mode:-standalone}"
  [[ "$mode" =~ ^($REVIEW_MODES)$ ]] || die "$EXIT_USAGE" "--mode 는 standalone · loop"
  # --ids: 검토 전 기능 가운데 이것만 — 루프가 묶음 검증을 문맥 예산으로 나눌 때(context-budget R4)
  only="$(flag_value --ids "$@")"
  [[ -z "$only" || "$only" =~ ^[A-Za-z0-9._-]+(,[A-Za-z0-9._-]+)*$ ]] || die "$EXIT_USAGE" "--ids 는 쉼표로 이은 기능 id"
  ids="$(unreviewed_ids | { if [[ -n "$only" ]]; then grep -Fx -f <(tr ',' '\n' <<<"$only") || true; else cat; fi; } | lines_to_json)"
  prompt="$(batch_review_header "$mode"; bash "$HARNESS_HOME/commands/review.sh" --batch-context "$only")"
  emit_prompt "$(json_mode_of "$@")" "$(jq -cn --argjson ids "$ids" '{ids: $ids}')" "$prompt"
}

# 검증자가 일을 시작한 때의 작업 트리를 남긴다(.harness/runs/review-start/<id>, 원장은 쓰지 않는다) — 판정을 제출할 때
#   그 사이 검증하며 띄운 도구가 남긴 범위 밖 부작용을 되돌린다(commands/feature/gate.sh 의 undo_review_side_effects, 현장 보고 V2).
remember_review_start() {  # remember_review_start <id>
  [[ "$(feature_field "$1" status)" == "$STATUS_VERIFIED" ]] || return 0
  local tree
  tree="$(current_tree 2>/dev/null)" || return 0
  [[ -n "$tree" ]] || return 0
  mkdir -p "$(dirname "$(review_start_file "$1")")" && printf '%s\n' "$tree" > "$(review_start_file "$1")"
}

# 시험 주인 지시(docs/design/acceptance-disputes.md R4 · D2). 구현자가 인수 시험이 틀렸다고 이의한 기능을, 구현하지 않은 에이전트가
#   요구 · 시험 · 실패 출력만 보고 판정한다. 구현자의 이의 사유는 싣지 않는다 — LLM 판정자는 설명에 끌린다(2505.16222 · 2508.12358).
#   실패 출력은 객관적이라 싣는다. 구현은 보관돼 트리에 없으니 "구현이 없어서 실패" 는 판정의 근거가 아니라고 적는다.
# 계획 — 결정 닫기(docs/design/plan-decisions.md). 구현자는 자기 기능 설명 한 덩이만 받아, 명세에 없는 겉 동작을 혼자 정했다 —
#   후속 실험에서 공통 밖으로 잃은 22개 중 17개(research 15). 명세 전체를 보는 계획이 닫는다(research autonomous-decisions 1절).
#   스킬(1A · 1B) · 무인 계획 · 벤치 탐침이 이 글 하나를 읽는다(D1). 계획은 원장을 만들기 전이라 원장이 없어도 낸다.
plan_rules() {
  cat <<'RULES'
[계획 — 결정 닫기] 기능을 원장에 넣기 전에 한다. 구현자는 자기 기능의 설명 한 덩이만 받는다. 명세 전체와 다른 기능의 설명을 보는 것은 지금뿐이다 — 구현자가 혼자 정하게 될 겉 동작을 여기서 닫는다.

1. 명세 전체를 끝까지 읽은 뒤, 기능마다 열린 겉 동작을 찾는다. 밖에서 보이는데(화면 · 출력 · 응답) 설명이 정하지 않은 것이다.
   - 처음 · 빈 상태(empty): 항목이 없을 때 목록 · 영역이 보이는가, 처음 값(0 · 첫 항목 · 마지막)
   - 표현(format): 좌표 · 순서쌍의 순서, 숫자 · 날짜 · 단위 형식, 문구
   - 동작 뒤(after): 제출 · 로그인 · 삭제 뒤 어디로 가는가, 모달 · 입력이 닫히거나 비는가
   - 순서 · 범위(order): 정렬, 경계값 포함, 끝에서 처음으로 도는가
   - 실패 때(failure): 오류를 어디에 어떤 글로 보이는가
   - 배치(placement): 앞 기능이 만든 화면 · 목록 · 컨테이너에 새 요소를 넣을 때, 기존 자식들의 앞인가 뒤인가(DOM 안 순서). 답에 순서를 적는다(예: "기존 카드들 뒤에 붙인다").
     화면 위치(absolute · 가장자리 · 크기)는 배치가 아니라 표현이다 — 위치를 정해도 DOM 순서는 따로 정한다. 기존 자식 앞에 끼우면 자식 순서(첫째 자식 · nth-child)에 기대는 앞 기능의 화면 · 시험이 깨진다
   밖에서 안 보이는 것(자료 구조 · 파일 나누기 · 이름)은 정하지 않는다 — 구현자 몫이다.
2. 먼저 찾는다 — 찾으면 알 수 있는 사실은 결정이 아니다.
   - 같은 기능의 다른 문장, 다른 기능의 설명(뒤 기능 포함). 뒤 기능이 앞 기능의 겉 동작을 전제하는 경우가 많다(예: 뒤 기능이 앞 기능의 화면에서 무엇을 누르거나 읽는다고 쓰면, 그 요소는 그때 그 모양으로 있어야 한다).
   - 저장소에 이미 있는 같은 것의 표현(이름 속 순서, 기존 형식 · 문구). 같은 대상을 두 곳에서 나타내면 같은 순서 · 형식이다.
   찾았으면 그 근거와 함께 남긴다(4).
3. 찾지 못하면 정한다. 기본값:
   - 요구에 없는 조건 · 동작을 더하지 않는다. 명세가 이름(클래스 · id · 문구)을 준 요소는 비어 있어도 보이게 둔다 — 크기가 0 이면 그려져 있어도 보이지 않는다(빈 목록이면 제목이나 안내 줄을 둔다). 시험도 "있다" 가 아니라 "보인다" 로 확인한다.
   - 요구를 모두 만족하는 읽기 가운데 가장 좁은 것. 저장소 · 명세의 관례를 따르고, 벗어나면 까닭을 적는다.
4. 2 · 3 에서 닫은 것을 그 기능에 남긴다:
   `.harness/bin/harness feature add … --decisions-json '[{"question":"열린 겉 동작","answer":"정한 것","reason":"찾은 곳 또는 기본값","by":"plan","kind":"empty"}]'`
   kind 는 1 의 갈래 이름이다. 이미 넣은 기능이면 `.harness/bin/harness feature edit ID --decisions-json '[…]'`(목록 전체를 바꾼다). 구현 지시에 "계획에서 정한 것" 으로 들어간다.
   따졌지만 정할 것이 없는 갈래는 `--plan-checked empty,failure` 로 남긴다(구현 지시에는 싣지 않는다).
5. 인수 시험이 정한 것을 확인하게 쓴다. 정한 것과 다르게 만들어도 통과하는 시험이면 닫은 것이 아니다. 정하지 않은 것(1 의 밖에서 안 보이는 것)은 단언하지 않는다.
6. 기능마다 몇 개만 — 시험이나 사람이 볼 겉 동작만 닫는다. 모든 세부를 적으려 하지 않는다.
7. 다 넣은 뒤 `.harness/bin/harness plan check` 를 한 번 돌린다. 기능마다 따지지 않은 갈래가 나온다 — 정할 것이 있으면 결정을 더하고(kind 를 붙여), 없으면 `feature edit ID --plan-checked 갈래` 로 남긴다. 한 번만 한다.
RULES
  if [[ "$(cfg '.loop.decisions')" == ask ]]; then
    printf '8. 되돌리기 어렵거나 사용자에게 크게 보이는 것(데이터를 지움 · 밖으로 공개 · 돈)만, 모두 합쳐 3개까지 사용자에게 묻는다. 선택지 2 ~ 4개와 추천 하나를 준다. 답이 없으면 추천으로 정해 남긴다. 나머지는 묻지 않고 정한다.\n'
  else
    printf '8. 사람에게 묻지 않는다 — 답할 사람이 없을 수 있다. 정하고 남긴다. 사람은 보고서의 "계획에서 정한 것" 을 보고 바꿀 수 있다.\n'
  fi
}

emit_plan_prompt() {  # emit_plan_prompt [--json]
  local prompt
  prompt="$(plan_rules)"
  emit_prompt "$(json_mode_of "$@")" '{}' "$prompt"
}

test_owner_prompt() {  # test_owner_prompt <id>
  local id="$1" files failure decisions planned
  files="$(jq -r --arg id "$id" '.features[] | select(.id == $id) | (.dispute.files // []) | join(", ")' "$(features_file)")"
  failure="$(jq -r --arg id "$id" '.features[] | select(.id == $id) | .dispute.failure // ""' "$(features_file)")"
  decisions="$(jq -r --arg id "$id" '.features[] | select(.id == $id) | (.decisions // [])[] | select((.by // "human") != "plan") | "- \(.question) → \(.answer)"' "$(features_file)")"
  planned="$(jq -r --arg id "$id" '.features[] | select(.id == $id) | (.decisions // [])[] | select(.by == "plan") | "- \(.question) → \(.answer)"' "$(features_file)")"
  printf '[기능 %s · 인수 시험 판정 · 시험 주인] 이 지시 하나만 처리하고 끝낸다.\n\n' "$id"
  printf '너는 이 기능을 구현하지 않은 시험 주인이다. 구현자가 이 기능의 인수 시험이 틀렸다고 이의를 남겼다. 이의 사유는 주지 않는다 — 요구 · 시험 · 실패 출력만 보고 따로 판단한다.\n\n'
  jq -r --arg id "$id" '.features[] | select(.id == $id) |
    "기능 id: \(.id)\n요구(설명): \(.description)\n완료 기준(acceptance): `\(.acceptance)`"
    + (if .designDoc == null then "" else "\n설계 문서: \(.designDoc)" end)' "$(features_file)"
  [[ -n "$decisions" ]] && printf '\n사람이 내린 결정\n%s\n' "$decisions"
  # 계획이 정한 겉 동작을 시험이 확인하는 것은 결함이 아니다 — 시험 주인이 그것을 "요구에 없는 단언" 으로 지우지 않게(docs/design/plan-decisions.md R4)
  [[ -n "$planned" ]] && printf '\n계획에서 정한 것(명세 전체를 보고 정한 겉 동작 — 요구와 어긋나지 않으면 시험이 이것을 확인하는 것은 결함이 아니다)\n%s\n' "$planned"
  printf '\n인수 시험 파일: %s — 직접 읽는다.\n' "${files:-(acceptance 명령에서 찾지 못했다 — 명령을 보고 찾는다)}"
  printf '\n실패 출력(이의할 때 acceptance 를 돌린 끝 부분, 구현이 트리에 있을 때)\n```\n%s\n```\n' "$failure"
  cat <<RULES

판정 — 셋 가운데 하나
- uphold: 시험이 요구 문장을 시험하고, 요구를 만족하는 어떤 구현으로든 통과할 수 있다. 이유에 어떻게 하면 통과하는지 쓴다.
- fix: 시험이 요구에 없는 것을 단언하거나, 요구를 만족하는 어떤 구현으로도 통과할 수 없다(서로 모순 · 불가능한 판정 · 시험 코드 결함). 시험 파일만 가장 작게 고친다. 요구 문장의 단언은 지우지 않고 맞게 고친다. 고친 시험이 문법 · 수집 단계에서 도는지 확인한다.
- human: 요구끼리 부딪혀 어떤 시험도 맞을 수 없다. 사람에게 물을 질문 하나를 남긴다.

규칙
- 요구 문장 · 설계 문서 · 사람이 내린 결정 · 저장소에 이미 있는 같은 것의 표현으로 판단한다. 찾으면 알 수 있는 것은 찾고 나서 판정한다.
- 이 기능의 구현은 보관돼 지금 트리에 없다. 구현이 없어 실패하는 것은 판정의 근거가 아니다 — 시험이 요구와 맞는지만 본다.
- 인수 시험 파일 밖은 고치지 않는다. git commit 하지 않는다(하네스가 고친 시험만 담는다).

끝내기 — 판정을 남기고 verdict · reason 을 돌려준다
\`.harness/bin/harness feature settle $id --verdict fix|uphold|human --reason "이유" [--question "사람에게 물을 것"]\`
RULES
}

emit_test_owner_prompt() {  # emit_test_owner_prompt <id> [--json]
  local id="$1" prompt; shift
  [[ "$(feature_field "$id" status)" == "$STATUS_DISPUTED" ]] || die "$EXIT_USAGE" "$id 는 이의 중(disputed)이 아니다 — 시험 주인이 판정할 것이 없다"
  prompt="$(test_owner_prompt "$id")"
  emit_prompt "$(json_mode_of "$@")" "$(jq -cn --arg id "$id" '{id: $id}')" "$prompt"
}

emit_review_prompt() {  # emit_review_prompt <id> [--mode standalone|loop] [--json]
  local id="$1" mode prompt; shift
  mode="$(flag_value --mode "$@")"
  mode="${mode:-standalone}"
  [[ "$mode" =~ ^($REVIEW_MODES)$ ]] || die "$EXIT_USAGE" "--mode 는 standalone · loop"
  set_feature_criteria_scope "$id"
  remember_review_start "$id"
  prompt="$(review_prompt "$id" "$mode")"
  emit_prompt "$(json_mode_of "$@")" "$(jq -cn --arg id "$id" '{id: $id}')" "$prompt"
}
