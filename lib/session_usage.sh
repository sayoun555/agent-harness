#!/usr/bin/env bash
#
# session_usage.sh — loop run 이 띄운 headless 세션과 그 워커(하위 에이전트)가 쓴 토큰을 Claude Code 대화 기록에서 읽는다. source 전용.
#
# 왜: claude -p 의 결과 JSON 은 모델별 합계(modelUsage)만 준다. 어느 워커(구현자 · 검증자 · 실행기)가 얼마를 썼는지는
#   대화 기록에만 있다. 워커를 독립 세션으로 바꾸면 세션마다 결과 JSON 이 생기지만, 그러려면 루프 뼈대(Workflow)를 밖으로
#   옮겨야 한다. 기록을 읽으면 구조를 바꾸지 않고 같은 값을 얻는다(docs/research/worker-session-cost.md · docs/design/worker-usage.md).
#
# 기록 자리(Claude Code 2.1.332 에서 확인):
#   <설정 폴더>/projects/<프로젝트 폴더를 바꾼 이름>/<세션 id>.jsonl          본 세션(워크플로우를 띄운 세션)
#   <설정 폴더>/projects/<…>/<세션 id>/subagents/**/agent-<id>.jsonl         워커 하나에 하나(워크플로우 워커는 subagents/workflows/<runId>/)
#   같은 자리의 agent-<id>.meta.json                                         {description(라벨), agentType, model, workflowPhase …}
#   프로젝트 폴더 이름은 바꾸는 규칙을 따라 하지 않고 세션 id 로 찾는다(projects/*/<세션 id>.jsonl).
#
# 세는 법:
#   - 한 응답이 내용 블록(thinking · text · tool_use)마다 한 줄씩 겹쳐 적힌다(같은 message.id · 같은 usage). id 로 하나만 센다.
#     실측: 현장 워커 하나가 assistant 줄 72 · 고유 id 35.
#   - 입력 = input_tokens + cache_creation_input_tokens + cache_read_input_tokens. 요청마다 시작 문맥이 다시 실리므로 요청 수에 비례한다.
#   - 기록 형식은 Claude Code 내부 형식이라 바뀔 수 있다. 모델별 합을 결과 JSON 의 modelUsage 와 맞춰 보고(matches),
#     다르면 다른 칸을 mismatch 로 남긴다. 실측: 현장 실행 하나(워커 14 + 본 세션)에서 opus · haiku 의 네 칸이 모두 같았다.
#   - 잘린 줄(loop stop --now 가 쓰는 중에 끊은 줄)은 건너뛴다(jq -R 'fromjson?').
#

# 세션 id → 본 세션 기록 경로(.jsonl). 없으면 빈 출력.
session_transcript() {  # session_transcript <세션 id>
  local sid="$1" path
  [[ "$sid" =~ ^[A-Za-z0-9-]+$ ]] || return 0   # 경로 조각으로 쓰므로 모양을 본다
  for path in "$(claude_config_dir)"/projects/*/"$sid".jsonl; do
    [[ -f "$path" ]] && { printf '%s\n' "$path"; return 0; }
  done
  return 0
}

# 본 세션 기록 경로 → 그 세션의 워커(하위 에이전트) 기록 경로들(정렬). 없으면 빈 출력.
session_worker_files() {  # session_worker_files <본 세션 기록>
  local dir="${1%.jsonl}/subagents"
  [[ -d "$dir" ]] || return 0
  find "$dir" -type f -name 'agent-*.jsonl' | LC_ALL=C sort
}

# 결과 JSON(claude -p --output-format json) → trace 의 loop-usage 칸. 늘 JSON 한 줄을 낸다(읽지 못하면 available:false 와 까닭).
#   {available, session, host:{…}, workers:[{label, role, model, phase, feature, requests, input, cacheRead, cacheWrite, output}],
#    matches: true|false|null, mismatch:[{model, field, transcript, result}]}
worker_usage_json() {  # worker_usage_json <결과 파일>
  local result="$1" sid host dir files=() metas=() f
  sid="$(jq -r 'if type == "object" then .session_id // "" else "" end' "$result" 2>/dev/null || true)"
  if [[ -z "$sid" ]]; then
    jq -cn '{available: false, reason: "결과 JSON 에 session_id 가 없다(claude 가 결과를 내기 전에 끝났거나 예전 CLI)"}'
    return 0
  fi
  host="$(session_transcript "$sid")"
  if [[ -z "$host" ]]; then
    jq -cn --arg s "$sid" --arg where "$(claude_config_dir)/projects/*/$sid.jsonl" \
      '{available: false, session: $s, reason: "대화 기록을 찾지 못했다(\($where))"}'
    return 0
  fi
  dir="${host%.jsonl}/subagents"
  while IFS= read -r f; do files+=("$f"); done < <(session_worker_files "$host")
  if [[ -d "$dir" ]]; then
    while IFS= read -r f; do metas+=("$f"); done < <(find "$dir" -type f -name 'agent-*.meta.json' | LC_ALL=C sort)
  fi
  local usage meta
  # 파일마다 고유 응답의 usage 를 모은다. 본 세션 파일이 첫째다.
  usage="$(jq -cnR '
    [inputs | fromjson? | select(type == "object" and .type == "assistant" and (.message.usage | type) == "object")
     | {file: input_filename, id: (.message.id // ""), model: (.message.model // "?"), u: .message.usage}]
    | group_by(.file) | map({file: .[0].file, messages: (group_by(.id) | map(last))})' "$host" ${files[@]+"${files[@]}"})"
  # 워커가 기록한 기능 — Bash 의 "feature record <id>" 명령에서. 단독 구현자처럼 라벨에 기능이 없는 워커의 기능당 문맥을 어림한다(R1)
  local recorded
  recorded="$(jq -cnR '
    [inputs | fromjson? | select(type == "object" and .type == "assistant") | {file: input_filename, c: (.message.content // [])}
     | .c[]? as $b | select(($b | type) == "object" and $b.type == "tool_use" and $b.name == "Bash")
     | {file, id: ((($b.input.command // "") | capture("feature record (?<id>[A-Za-z0-9._-]+)") | .id) // empty)}]
    | group_by(.file) | map({key: .[0].file, value: (map(.id) | unique)}) | from_entries' "$host" ${files[@]+"${files[@]}"} 2>/dev/null || echo '{}')"
  meta='[]'
  if [[ ${#metas[@]} -gt 0 ]]; then
    meta="$(jq -cn '[inputs | {file: (input_filename | sub("\\.meta\\.json$"; ".jsonl")), label: (.description // ""),
             type: (.agentType // ""), phase: (.workflowPhase // "")}]' "${metas[@]}" 2>/dev/null || echo '[]')"
  fi
  jq -cn --arg sid "$sid" --arg host "$host" --argjson usage "$usage" --argjson meta "$meta" --argjson recorded "$recorded" --slurpfile res "$result" '
    # peakContext: 요청 하나의 입력(새 입력 + 캐시 쓰기 + 캐시 읽기)의 최대 — 그 세션이 다다른 문맥 크기(docs/design/context-budget.md R1)
    def sums: {requests: length,
               input: (map(.u.input_tokens // 0) | add // 0),
               cacheWrite: (map(.u.cache_creation_input_tokens // 0) | add // 0),
               cacheRead: (map(.u.cache_read_input_tokens // 0) | add // 0),
               output: (map(.u.output_tokens // 0) | add // 0),
               peakContext: (map((.u.input_tokens // 0) + (.u.cache_creation_input_tokens // 0) + (.u.cache_read_input_tokens // 0)) | max // 0)}
             | .input += .cacheWrite + .cacheRead;
    def models: map(.model) | unique | map(select(. != "<synthetic>")) | join(" · ");
    ($meta | map({key: .file, value: .}) | from_entries) as $byFile
    | ($usage | map({key: .file, value: .messages}) | from_entries) as $msgsByFile
    | ($msgsByFile[$host] // []) as $hostMsgs
    # 응답을 하나도 못 받고 죽은 워커(usage 줄 없음)도 메타가 있으면 요청 0 으로 보인다
    | [ (($usage | map(.file)) + ($meta | map(.file))) | unique[] | select(. != $host) as $file
        | ($msgsByFile[$file] // []) as $msgs
        | ($byFile[$file] // {}) as $m
        | ($m.label // "") as $label
        | {label: (if $label == "" then ($file | split("/") | last | sub("\\.jsonl$"; "")) else $label end),
           role: (($m.type // "") | if . == "" then "?" else sub("^[^:]+:"; "") end),
           model: ($msgs | models), phase: ($m.phase // "")}
          + ((($label | capture("^[^:#]+:(?<id>[^#]+)") | .id) // null) as $f | if $f then {feature: $f} else {} end)
          + (($recorded[$file] // []) as $r | if ($r | length) > 0 then {recorded: $r} else {} end)
          + ($msgs | sums) ]
      | sort_by(-.input) as $workers
    | ([$usage[].messages[]] | group_by(.model) | map(select(.[0].model != "<synthetic>")
        | {key: .[0].model, value: {inputTokens: (map(.u.input_tokens // 0) | add),
                                    cacheCreationInputTokens: (map(.u.cache_creation_input_tokens // 0) | add),
                                    cacheReadInputTokens: (map(.u.cache_read_input_tokens // 0) | add),
                                    outputTokens: (map(.u.output_tokens // 0) | add)}}) | from_entries) as $mine
    | ($res[0] | if type == "object" then .modelUsage else null end) as $theirs
    | (if ($theirs | type) != "object" then null
       else [ (($mine | keys) + ($theirs | keys) | unique)[] as $model
              | ("inputTokens", "cacheCreationInputTokens", "cacheReadInputTokens", "outputTokens") as $field
              | {model: $model, field: $field, transcript: ($mine[$model][$field] // 0), result: ($theirs[$model][$field] // 0)}
              | select(.transcript != .result) ] end) as $diff
    | {available: true, session: $sid,
       host: ({model: ($hostMsgs | models)} + ($hostMsgs | sums)),
       workers: $workers,
       matches: (if $diff == null then null else ($diff | length == 0) end)}
      + (if ($diff // []) | length > 0 then {mismatch: $diff} else {} end)'
}
