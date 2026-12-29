#!/usr/bin/env bash
#
# harness feature — 기능 원장. 루프의 상태와 종료 조건이 여기 있다.
#
#   조회     list [--json] · next [--json] [--limit N] · status [--json]   (--json 에 --fields a,b 면 그 필드만)
#            status --line [--json]                                 한 줄 요약(통과/전체 · 사람이 볼 것 · 켜진 선택 기능) — 입력창 위 band 가 쓴다
#            show ID [--fields a,b]                                 기능 하나 (JSON 한 줄)
#            brief ID [--mode M] [--json]                           harness prompt implement 와 같다 (읽기만)
#   준비     add --id ID --desc 설명 --acceptance 명령 [--design 문서] [--decisions-json JSON] [--plan-checked 갈래,…] [--depends-on a,b] [--workspaces a,b]
#                --bug 증상                                       버그 수정 — 게이트가 고친 코드를 빼고 acceptance 를 한 번 더 돌려 실패하는지 본다
#            edit ID [--desc] [--acceptance] [--bug] [--decisions-json] [--plan-checked] [--design] [--figma] [--depends-on a,b] [--workspaces a,b]   등록한 기능 고치기 (원장은 직접 편집 금지)
#            remove ID · move ID (--before ID | --after ID | --first | --last)
#            start ID [--mode M] [--json]                          구현 시작: 구현 프롬프트 + 진행 중 표시 (구현자가 실행)
#            claim ID --files 경로,경로                            같은 트리에서 기능이 맡은 파일 (범위에 더한다)
#            preflight [--json]                                    시작 전 점검 (커밋 없이 운용하면 기준선 저장 · 요금제 사용량이 멈출 기준이면 실패)
#   판정     verify ID [--json]                                    크기 → check → (워크플로우 문서) → 컴파일 → 포맷 → 테스트 약화 → acceptance (→ 재현 → 전체 테스트 → 실행 렌즈). 통과면 verified
#                                                                  워크스페이스 프로젝트면 컴파일 · 포맷 · 실행 렌즈는 기능의 워크스페이스마다 그 폴더에서
#            review ID --verdict-json JSON | --verdict-file 파일     독립 검증자의 대조표. 승인·반려는 하네스가 정한다
#            review ID --approve [--reason 근거] | --reject --reason 이유   사람이 직접 판정할 때
#            reject ID --reason 이유                               review --reject 와 같다
#            review-batch [--json]                                 경량 모드: 검토 전으로 기록된 기능을 대조표 파일(.harness/verdicts/<id>.json)로 한꺼번에 판정
#                                                                  (승인이면 검토 전 표시를 지우고, 반려면 다시 연다)
#            audit [--json]                                        passing 기능의 acceptance 재실행 + 검증 후 변경 다시 열기
#            drift [--json] [--reopen]                             검증을 통과한 뒤 바뀐 파일이 있는 기능
#   기록     record ID [--json]                                    reviewed → passing (commit 은 같은 명령). 경량 모드면 게이트만 통과해도 기록한다
#                                                                  (검토 전 · 게이트를 안 돌렸으면 돌린다 · --files a,b 면 범위를 먼저 적는다)
#            approve ID                                            위험 파일 승인 → passing
#            adopt ID 브랜치 [--json]                              커밋 운용 병렬: 워크트리 결과 가져오기
#   사람     ask ID --question 질문 · decide ID --answer 답
#            assume ID --question 질문 --choice 고른것 [--why 이유]   구현자가 사람 대신 정한 것을 남긴다(loop.decisions: assume)
#            decide ID --accept                                    그 가정을 결정으로 옮긴다 · decide ID --answer 답 은 가정을 바꾼다(통과한 기능은 다시 연다)
#            reset ID                                              통과 전 기능을 대기열 처음으로 (작업 트리는 그대로)
#            reopen ID --reason 이유                               통과한 기능을 다시 연다(바뀐 결정). 통과 기록은 history 에, 그 뒤 edit 로 요구를 고친다
#            park ID [--dry-run | --resume]                        진행 중인 기능의 이번 시도 변경을 보관하고 그 범위를 기준으로 되돌린다 (--dry-run: 파일별 미리 보기,
#                                                                  --resume: 끊긴 시도 — 다음 구현을 시작할 때 되살린다)
#                                                                  (반려 사유 · 시도 수는 남긴다 — 남은 변경이 다른 기능을 막을 때)
#
#   상태: pending → verified → reviewed → passing   (dependsOn 의 앞 기능이 모두 passing 이어야 고른다)
#         막힘(blocked) · 승인 대기(awaiting-approval) · 판단 대기(needs-decision) 로 떠나는 기능의 변경은
#         치워서 보관한다. 커밋 운용이면 harness/<ID> 브랜치, 아니면 .harness/parked/<ID>.patch.
#
set -euo pipefail
source "$HARNESS_HOME/lib/common.sh"
source "$HARNESS_HOME/lib/cli.sh"
source "$HARNESS_HOME/lib/trace.sh"
source "$HARNESS_HOME/lib/features.sh"
source "$HARNESS_HOME/lib/changes.sh"
source "$HARNESS_HOME/lib/source.sh"
source "$HARNESS_HOME/lib/size.sh"
source "$HARNESS_HOME/lib/risk.sh"
source "$HARNESS_HOME/lib/park.sh"
source "$HARNESS_HOME/lib/record.sh"
source "$HARNESS_HOME/lib/mcp.sh"
source "$HARNESS_HOME/lib/agents.sh"
source "$HARNESS_HOME/lib/criteria.sh"
source "$HARNESS_HOME/lib/verdict.sh"
source "$HARNESS_HOME/lib/prompts.sh"
source "$HARNESS_HOME/lib/drift.sh"
source "$HARNESS_HOME/lib/runtime.sh"
source "$HARNESS_HOME/lib/usage.sh"
source "$HARNESS_HOME/lib/detect.sh"
source "$HARNESS_HOME/lib/sandbox.sh"
source "$HARNESS_HOME/lib/options.sh"
source "$HARNESS_HOME/lib/acceptance.sh"
source "$HARNESS_HOME/lib/reproduction.sh"
for part in query prepare manage gate record human dispute; do
  source "$HARNESS_HOME/commands/feature/$part.sh"
done
require_commands git jq "$SHA1_COMMAND"
project_is_plugged_in || die "$EXIT_CONFIG" "이 프로젝트에 하네스가 없다 (harness init)"
cd "$PROJECT_ROOT"
load_config

main() {
  local sub="${1:-}"; shift || true
  restore_interrupted_fix
  case "$sub" in
    list|next|status|show) require_features_file; "cmd_$sub" "$@" ;;
    brief|start|edit|remove|move|add|claim|preflight|verify|review|reject|audit|drift|record|approve|adopt|ask|assume|decide|reset|park|reopen|dispute|settle) "cmd_$sub" "$@" ;;
    review-batch)     cmd_review_batch "$@" ;;
    commit)           cmd_record "$@" ;;
    *) die "$EXIT_USAGE" "사용: harness feature <list|next|status|show|brief|start|edit|remove|move|add|claim|preflight|verify|review|review-batch|reject|audit|drift|record|approve|adopt|ask|assume|decide|reset|park|reopen|dispute|settle>" ;;
  esac
}

main "$@"
