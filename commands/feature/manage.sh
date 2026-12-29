#!/usr/bin/env bash
#
# feature 원장 관리 — start · edit · remove · move. commands/feature.sh 가 source 한다.
#   원장은 훅이 직접 편집을 막는다. 등록한 기능을 고치는 길은 이 명령들뿐이다(현장 보고 H2).
#

# 구현을 시작한다: 표준 구현 프롬프트를 내고, 이 기능을 "구현 시작"(진행 중)으로 남긴다.
#   prompt implement 는 읽기만 한다. 사람이 지시문을 보려고 실행해도 기능이 잡히지 않게 나눴다(현장 보고 H6).
cmd_start() {
  local id="${1:-}"; shift || true
  [[ -n "$id" ]] || die "$EXIT_USAGE" "사용: feature start ID [--mode sequential|isolated|shared] [--json]"
  require_features_file; require_feature "$id"
  [[ "$(flag_value --mode "$@")" == solo ]] && refuse_solo_start_over_unrecorded "$id"
  emit_implement_prompt "$id" --start "$@"
}

# 단독 모드: 앞 기능을 기록하지 않은 채 다른 기능을 시작하지 않는다. 세션 지시는 "기록이 실패하면 원인부터 고쳐 다시 기록" 인데,
#   jotai 실행(research 21)에서 단독 구현자가 "feature record task-5; loop tick; feature next …; feature start …" 를 ; 로 이어 쳐
#   기록이 실패했는데도 task-6 을 시작했다. 지시를 글이 아니라 구조로 지키게 한다.
#   막다른 길은 없다: 고르는 순서가 진행 중인 기능을 맨 앞에 두고(JQ_PICK_ORDER) 같은 기능은 다시 시작할 수 있다. 고칠 수 없는 실패는
#   같은 실패가 되풀이되면 하네스가 막힘(blocked)으로 바꿔 진행 중이 아니게 된다. 사람에게 넘기면(feature ask) 판단 대기다.
#   단독으로 시작한 기능만 본다 — 다른 모드의 진행 중 기능은 루프가 시작 · 끝에서 보관한다(park --resume).
refuse_solo_start_over_unrecorded() {  # refuse_solo_start_over_unrecorded <시작하려는 id>
  local other
  other="$(jq -r --arg id "$1" "$JQ_IN_FLIGHT"' [.features[] | select(.id != $id and in_flight and (.implementedUnder.mode // "") == "solo") | .id] | join(", ")' "$(features_file)")"
  [[ -z "$other" ]] && return 0
  die "$EXIT_USAGE" "단독 모드: $other 를 기록하지 않은 채 $1 을 시작하지 않는다 — 먼저 feature record $other 로 기록한다. 게이트가 떨어지면 사유를 원인부터 고쳐 다시 기록한다(같은 실패가 되풀이되면 하네스가 막힘으로 바꾸고, 그러면 다음 기능으로 간다). 요구 · 환경 문제라 정할 수 없으면 feature ask $other 로 사람에게 넘긴다"
}

# 판정을 받았거나 받는 중인 기능은 완료 기준이 바뀌면 그 판정이 무효다 — 게이트부터 다시
#   승인 대기도 다시 연다 — 보관본은 옛 정의로 만든 것이라, 그대로 승인하면 옛 코드가 새 설명으로 기록된다(현장 보고 Q P2-3).
#   보관본은 남긴다 — 다음 구현자가 참고만 한다(구현 지시문에 그 위치가 나온다).
reopen_for_new_definition() {  # reopen_for_new_definition <id> <무엇이 바뀌었나>
  case "$(feature_field "$1" status)" in
    "$STATUS_VERIFIED"|"$STATUS_REVIEWED")
      set_feature_fields "$1" "$(jq -cn --arg why "$2 바뀌어 게이트부터 다시" '{status: "pending", lastFailure: $why, lastFailureDetail: ""}')" ;;
    "$STATUS_AWAITING")
      set_feature_fields "$1" "$(jq -cn --arg why "$2 바뀌어 승인 대기의 보관본(옛 정의)으로 승인하지 않고 다시 구현" \
        '{status: "pending", lastFailure: $why, lastFailureDetail: "", riskyFiles: null}')" ;;
  esac
  return 0
}

cmd_edit() {
  local id="${1:-}" patch='{}' changed=() value deps problem claude_design; shift || true
  [[ -n "$id" ]] || die "$EXIT_USAGE" "사용: feature edit ID [--desc 설명] [--acceptance 명령] [--bug 증상] [--decisions-json JSON] [--plan-checked 갈래,…] [--design 문서] [--figma 링크] [--claude-design 링크 [--screens 사본 폴더]] [--depends-on a,b] [--workspaces a,b]  (빈 값이면 지운다: --depends-on '')"
  require_features_file; require_feature "$id"
  if has_flag --desc "$@" || has_flag --acceptance "$@" || has_flag --decisions-json "$@"; then
    [[ "$(feature_field "$id" status)" != "$STATUS_PASSING" ]] \
      || die "$EXIT_USAGE" "통과한 기능($id)의 설명 · 완료 기준은 바꾸지 않는다 — 기록과 어긋난다. 바뀐 요구는 새 기능으로 추가하거나, 결정이 바뀌어 이 기능의 요구가 달라졌으면 feature reopen $id --reason 이유 로 다시 연 뒤 고친다"
  fi
  if has_flag --desc "$@"; then
    value="$(flag_value --desc "$@")"; [[ -n "$value" ]] || die "$EXIT_USAGE" "--desc 는 비울 수 없다"
    patch="$(jq -c --arg v "$value" '. + {description: $v}' <<<"$patch")"; changed+=(설명)
  fi
  if has_flag --acceptance "$@"; then
    value="$(flag_value --acceptance "$@")"; [[ -n "$value" ]] || die "$EXIT_USAGE" "--acceptance 는 비울 수 없다"
    patch="$(jq -c --arg v "$value" '. + {acceptance: $v}' <<<"$patch")"; changed+=("완료 기준")
  fi
  # 버그 표시 — 비우면 지운다. 증상이 바뀌면 앞 재현 근거는 다른 증상의 것이라 함께 지운다(게이트가 다시 본다)
  if has_flag --bug "$@"; then
    patch="$(jq -c --arg v "$(flag_value --bug "$@")" '. + {bug: (if $v == "" then null else $v end), reproduction: null}' <<<"$patch")"; changed+=(버그)
  fi
  # 따졌지만 정할 것이 없는 갈래 — 있던 목록에 더한다(빈 값을 주면 지운다). 바꾸기로 두면 계획이 갈래 하나만 적어 앞서 따진 것을
  #   지우기 쉽다. 구현 · 판정에 쓰이지 않아 통과한 기능도 고치고 다시 열지 않는다(plan-check D7)
  if has_flag --plan-checked "$@"; then
    value="$(plan_checked_json_or_die "$(flag_value --plan-checked "$@")")" || exit "$EXIT_USAGE"
    value="$(jq -c --argjson v "$value" --arg id "$id" '(.features[] | select(.id == $id) | .planChecked // []) as $had
              | if ($v | length) == 0 then [] else ($had + $v | unique) end' "$(features_file)")"
    patch="$(jq -c --argjson v "$value" '. + {planChecked: (if ($v | length) == 0 then null else $v end)}' <<<"$patch")"; changed+=("따진 갈래")
  fi
  # 결정 목록 전체를 바꾼다('[]' 는 지운다) — 계획이 정한 것(by: plan)을 계획 · 사람이 고칠 때(docs/design/plan-decisions.md R3)
  if has_flag --decisions-json "$@"; then
    value="$(decisions_json_or_die "$(flag_value --decisions-json "$@")")" || exit "$EXIT_USAGE"
    patch="$(jq -c --argjson v "$value" '. + {decisions: (if ($v | length) == 0 then null else $v end)}' <<<"$patch")"; changed+=(결정)
  fi
  if has_flag --design "$@"; then
    patch="$(jq -c --arg v "$(flag_value --design "$@")" '. + {designDoc: (if $v == "" then null else $v end)}' <<<"$patch")"; changed+=("설계 문서")
  fi
  if has_flag --figma "$@"; then
    patch="$(jq -c --arg v "$(flag_value --figma "$@")" '. + {figma: (if $v == "" then null else $v end)}' <<<"$patch")"; changed+=(Figma)
  fi
  if has_flag --claude-design "$@"; then
    value="$(flag_value --claude-design "$@")"
    if [[ -z "$value" ]]; then
      patch="$(jq -c '. + {claudeDesign: null}' <<<"$patch")"
    else
      # 사본 폴더를 빼면 설계 문서 옆 screens/<id> — 이번에 바꾸는 설계 문서가 있으면 그것, 없으면 원장의 것.
      #   검사에 걸리면 여기서 멈춘다(값을 먼저 받아 두어야 오류가 jq 의 오류와 섞이지 않는다)
      claude_design="$(claude_design_json "$id" "$value" "$(flag_value --screens "$@")" \
        "$(if has_flag --design "$@"; then flag_value --design "$@"; else feature_field "$id" designDoc; fi)")"
      patch="$(jq -c --argjson v "$claude_design" '. + {claudeDesign: $v}' <<<"$patch")"
    fi
    changed+=("Claude Design")
  elif has_flag --screens "$@"; then
    die "$EXIT_USAGE" "--screens 는 --claude-design 과 함께 준다"
  fi
  if has_flag --security "$@"; then
    value="$(flag_value --security "$@")"
    if [[ -z "$value" ]]; then patch="$(jq -c '. + {security: null}' <<<"$patch")"
    else patch="$(jq -c --argjson v "$(security_json "$value")" '. + {security: $v}' <<<"$patch")"; fi
    changed+=(보안)
  fi
  # 화면 기준은 하나다 — 고친 뒤의 모양으로 본다(Figma 를 지우면서 Claude Design 을 넣는 것은 된다)
  jq -e --arg id "$id" --argjson patch "$patch" '
    (.features[] | select(.id == $id)) + $patch | ((.figma // "") != "" and .claudeDesign != null)' "$(features_file)" >/dev/null \
    && die "$EXIT_USAGE" "화면 기준은 하나다 (Figma 또는 Claude Design) — 한쪽을 '' 로 지우고 넣는다"
  if has_flag --depends-on "$@"; then
    deps="$(depends_on_json "$(flag_value --depends-on "$@")")"
    problem="$(dependency_problem "$id" "$deps")"
    [[ -z "$problem" ]] || die "$EXIT_USAGE" "$problem"
    patch="$(jq -c --argjson v "$deps" '. + {dependsOn: (if ($v | length) == 0 then null else $v end)}' <<<"$patch")"; changed+=("앞 기능")
  fi
  if has_flag --workspaces "$@"; then
    value="$(flag_value --workspaces "$@")"
    require_known_workspaces "$value"
    patch="$(jq -c --argjson v "$(workspaces_json "$value")" '. + {workspaces: (if ($v | length) == 0 then null else $v end)}' <<<"$patch")"; changed+=(워크스페이스)
  fi
  [[ ${#changed[@]} -gt 0 ]] || die "$EXIT_USAGE" "바꿀 것이 없다 (--desc · --acceptance · --bug · --decisions-json · --plan-checked · --design · --figma · --claude-design · --security · --depends-on · --workspaces)"
  # null 은 그 칸을 지운다(설계 문서 · Figma · 앞 기능 · 워크스페이스 해제)
  json_update "$(features_file)" \
    '(.features[] | select(.id == $id)) |= ((. + $patch) | delpaths([$patch | to_entries[] | select(.value == null) | [.key]]))' \
    --arg id "$id" --argjson patch "$patch"
  # 워크스페이스가 바뀌면 게이트가 도는 폴더와 대조표 항목이 바뀐다 — 받은 판정은 무효다.
  #   Claude Design 사본은 구현 · 검증의 계약이라 바뀌면 판정의 근거가 사라진다(설계 결정 D4). Figma 는 링크가 가리키는 노드가
  #   살아서 바뀌어 왔으니 지금처럼 다시 열지 않는다.
  #   보안 표시가 바뀌면 대조표 항목(보안 기준)이 바뀐다 — 같은 까닭으로 다시 연다
  if has_flag --desc "$@" || has_flag --acceptance "$@" || has_flag --decisions-json "$@" || has_flag --design "$@" || has_flag --workspaces "$@" || has_flag --claude-design "$@" || has_flag --security "$@" || has_flag --bug "$@"; then
    reopen_for_new_definition "$id" "$(IFS=,; echo "${changed[*]}") 이(가)"
  fi
  trace_add edit "$(jq -cn --arg id "$id" --arg what "$(IFS=,; echo "${changed[*]}")" '{feature: $id, changed: $what}')"
  echo "✏️ edit $id: $(IFS=,; echo "${changed[*]}") → $(feature_field "$id" status)"
}

cmd_remove() {
  local id="${1:-}" dependents ref
  [[ -n "$id" ]] || die "$EXIT_USAGE" "사용: feature remove ID"
  require_features_file; require_feature "$id"
  dependents="$(jq -r --arg id "$id" '[.features[] | select((.dependsOn // []) | index($id)) | .id] | join(", ")' "$(features_file)")"
  [[ -z "$dependents" ]] || die "$EXIT_USAGE" "$dependents 이(가) $id 에 의존한다 — 먼저 feature edit 로 --depends-on 을 고친다"
  jq -e "$JQ_IN_FLIGHT"' .features[] | select(.id == $id) | in_flight | not' --arg id "$id" "$(features_file)" >/dev/null \
    || die "$EXIT_USAGE" "$id 의 변경이 이 작업 트리에 있을 수 있다(진행 중) — 변경을 정리하고 feature reset 한 뒤 지운다"
  ref="$(parked_ref "$id")"
  json_update "$(features_file)" '.features |= map(select(.id != $id))' --arg id "$id"
  trace_add remove "$(jq -cn --arg id "$id" '{feature: $id}')"
  echo "🗑️ remove $id"
  [[ -n "$ref" ]] && echo "   보관한 변경은 $ref 에 그대로 있다(필요 없으면 지운다)."
  return 0
}

# 대기열 순서를 바꾼다. 루프는 앞에서부터 고른다(앞 기능을 기다리는 기능은 건너뛴다).
cmd_move() {
  local id="${1:-}" anchor position; shift || true
  [[ -n "$id" ]] || die "$EXIT_USAGE" "사용: feature move ID (--before ID | --after ID | --first | --last)"
  require_features_file; require_feature "$id"
  if has_flag --first "$@"; then position=first
  elif has_flag --last "$@"; then position=last
  elif [[ -n "$(flag_value --before "$@")" ]]; then position=before; anchor="$(flag_value --before "$@")"
  elif [[ -n "$(flag_value --after "$@")" ]]; then position=after; anchor="$(flag_value --after "$@")"
  else die "$EXIT_USAGE" "사용: feature move ID (--before ID | --after ID | --first | --last)"; fi
  if [[ -n "${anchor:-}" ]]; then
    require_feature "$anchor"
    [[ "$anchor" != "$id" ]] || die "$EXIT_USAGE" "자기 자신 앞뒤로 옮길 수 없다"
  fi
  json_update "$(features_file)" '
    ([.features[] | select(.id == $id)][0]) as $moved
    | [.features[] | select(.id != $id)] as $rest
    | ($rest | map(.id) | index($anchor)) as $at
    | .features = (if $position == "first" then [$moved] + $rest
                   elif $position == "last" then $rest + [$moved]
                   elif $position == "before" then $rest[:$at] + [$moved] + $rest[$at:]
                   else $rest[:$at + 1] + [$moved] + $rest[$at + 1:] end)' \
    --arg id "$id" --arg position "$position" --arg anchor "${anchor:-}"
  trace_add move "$(jq -cn --arg id "$id" --arg p "$position" --arg a "${anchor:-}" '{feature: $id, position: $p, anchor: $a}')"
  echo "↕️ move $id: $(jq -r '[.features[].id] | join(" → ")' "$(features_file)")"
  # 미루기로 오해하기 쉽다(현장 보고 Z7: --last 로 미룬 기능을 할 일이 없을 때 루프가 골랐다)
  echo "   순서만 바꾼다 — 할 일이 없으면 루프가 이 기능도 고른다. 고르지 않게 하려면 사람 작업으로 막는다: harness human add <작업 id> --task 내용 --blocks $id"
}

# 결정이 바뀌어 통과한 기능의 요구가 달라졌을 때(현장 보고 K2: 서버 언어를 바꿨다). 통과 기록은 history 에 남기고
# pending 으로 되돌린다 — 그 뒤 feature edit 로 설명 · 완료 기준을 고칠 수 있다. 코드와 기록 파일(verifiedFiles)은 그대로 둔다:
# 다음 시도가 지금 코드 위에서 새 요구대로 바꾸고, 검증자는 기록할 때 내용 대비 바뀐 곳을 본다.
cmd_reopen() {
  local id="${1:-}" reason dependents; shift || true
  reason="$(flag_value --reason "$@")"
  [[ -n "$id" && -n "$reason" ]] || die "$EXIT_USAGE" "사용: feature reopen ID --reason 이유(바뀐 결정 등)"
  require_features_file; require_feature "$id"
  [[ "$(feature_field "$id" status)" == "$STATUS_PASSING" ]] \
    || die "$EXIT_USAGE" "$id 는 통과한 기능이 아니다($(feature_field "$id" status)) — 통과 전 기능은 feature edit 로 바로 고친다"
  json_update "$(features_file)" '
    (.features[] | select(.id == $id)) |=
      (.history = ((.history // []) + [{passedAt, reviewNote, reopenedAt: $at, reason: $why}])
       | .status = "pending" | .attempts = 0 | .repeats = 0
       | .lastFailure = ("다시 열림 — " + $why + " (요구가 바뀌었다: 설명 · 완료 기준을 고친 뒤 다시 구현한다)")
       | .lastFailureDetail = "" | .lastFailureFingerprint = "" | .implementedUnder = null | .scope = null
       | del(.passedAt, .recheck))' --arg id "$id" --arg at "$(utc_now)" --arg why "$reason"
  trace_add reopen "$(jq -cn --arg id "$id" --arg r "$reason" '{feature: $id, result: "reopened", reason: $r}')"
  dependents="$(jq -r --arg id "$id" '[.features[] | select(.status == "passing" and ((.dependsOn // []) | index($id))) | .id] | join(", ")' "$(features_file)")"
  echo "🔁 reopen $id → pending (통과 기록은 history 에). 다음: feature edit $id --desc … --acceptance … 로 새 요구를 적는다"
  [[ -z "$dependents" ]] || echo "   이 기능에 기대는 통과 기능: $dependents — 같은 결정으로 요구가 바뀌었으면 함께 다시 연다"
  return 0
}
