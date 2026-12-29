#!/usr/bin/env bash
#
# report.sh — 실행 기록(trace)과 원장에서 사람이 읽는 보고서(Markdown)를 만든다. source 전용.
#   모델을 부르지 않는다. 문제 · 해결 문장은 검증자 · 하네스가 trace 에 이미 남긴 것을 엮는다.
#

report_file() { project_path "$(cfg '.state.reportFile')"; }

# 프로젝트 기준이 이만큼의 검증에서 늘 해당 없음이면 빼라고 제안한다
readonly IDLE_CRITERION_REVIEWS=10

# 표 칸에 넣을 수 있게: 줄바꿈은 공백, | 는 \|. 길면 자른다.
readonly JQ_REPORT_DEFS='
def cell: tostring | gsub("[\r\n]+"; " ") | gsub("\\|"; "\\|") | if length > 400 then .[0:400] + " …" else . end;
def thousands: tostring as $s | if ($s | length) <= 3 then $s else (($s[0:-3] | tonumber) | thousands) + "," + $s[-3:] end;
def minutes($a; $b): ((($b | fromdateiso8601) - ($a | fromdateiso8601)) / 60 | floor);
def problem: (.result == "fail") or (.result == "reject") or (.result == "reopened") or (.result == "overlap")
  or (.result == "regressed") or (.result == "commit-failed") or (.event == "ask") or (.event == "park") or (.event == "reset");
def describe:
  if .event == "implement" then "구현 시작(시도 \(.attempt // "?"))"
  elif .event == "verify" and .result == "pass" then "게이트 통과"
  elif .event == "verify" then "**문제** 게이트 실패(\(.step // "?")) → \(.status // "?")" + (if (.detail // "") != "" then ": \(.detail)" else "" end)
  elif .event == "review" and .result == "approve" then "검토 승인: \(.reason // "")"
  elif .event == "review" then "**문제** 검토 반려 → \(.status // "?"): \(.reason // "")"
  elif .event == "drift" then "**문제** 검증 뒤 파일이 바뀌어 다시 엶: \(.files // "")"
  elif .result == "reopened" then "**문제** 다시 엶(\(.event)): \(.reason // "")"
  elif .event == "claim" then "**문제** 범위가 다른 기능과 겹침: \(.files // "")"
  elif .event == "ask" then "**판단 요청** \(.question // "")"
  elif .event == "decide" then "**사람 결정** \(.answer // "")"
  elif .event == "park" then "변경 보관(\(.kind // "")): \(.ref // "")"
  elif .event == "reset" then "사람이 대기열로 되돌림"
  elif .event == "note" then "메모: \(.note // "")"
  elif .event == "audit" then "**문제** 감사에서 회귀"
  elif .result == "passing" then "기록 → passing" + (if (.ref // "") != "" then " (\(.ref))" else "" end)
  elif .result == "awaiting-approval" then "위험 파일 — 사람 승인 대기"
  elif .result == "commit-failed" then "**문제** 커밋 실패(git 훅)"
  else "\(.event) \(.result // "")" end;
'

# build_report <trace.jsonl> <features.json> <생성 시각> → Markdown
build_report() {  # build_report <trace> <원장> <지금> [낡은 질문 JSON] [기준 목록 JSON]
  local stale="${4:-}" catalog="${5:-}"
  [[ -n "$stale" ]] || stale='{}'
  [[ -n "$catalog" ]] || catalog='{}'
  jq -rn --slurpfile ledger "$2" --arg now "$3" --argjson stale "$stale" --argjson catalog "$catalog" --argjson IDLE_REVIEWS "$IDLE_CRITERION_REVIEWS" "$JQ_REPORT_DEFS$JQ_QUESTION_AGE"'
    [inputs] as $t
    | ($ledger[0].features // []) as $f
    | ($f | map({key: .id, value: .}) | from_entries) as $byId
    | [$t[] | select(.feature != null)] as $ft
    | [
        "# 하네스 실행 보고서",
        "",
        "만든 시각 \($now) · 기록 \($t | length)줄" + (if ($t | length) > 0 then " (\($t[0].ts) ~ \($t[-1].ts))" else "" end),
        "trace 와 원장에서 하네스가 만든다(모델 호출 없음). 문장은 검증자 · 하네스가 남긴 사유 그대로다.",
        "",
        "## 요약",
        "",
        "| 상태 | 기능 수 |", "|---|---|",
        ($f | group_by(.status) | map("| \(.[0].status) | \(length) |") | .[]),
        "",
        (if any($t[]; .event == "loop-end") then
          "루프 종료: " + ([$t[] | select(.event == "loop-end")] | .[-3:] | map("\(.ts) \(.result)" + (if .result == "stopped" and (.reason // "") != "" then " — \(.reason | cell)" else "" end) + (if .mode == "light" then " (경량)" elif .mode == "solo" then " (단독)" else "" end) + (if .effort then " (추론 노력: 구현 \(.effort.implementer // "세션 값") · 검증 \(.effort.reviewer // "세션 값"))" else "" end)) | join(" · "))
         else empty end),
        ([$f[] | select(.status == "passing" and .unreviewed == true) | .id] | if length == 0 then empty
         else "검토 전으로 기록된 기능(경량 · 단독 모드 — 다음 루프 끝에 묶음 검증): " + join(", ") end),
        "",
        "## 트러블슈팅 — 기능별 문제와 해결",
        "",
        ( [$ft | group_by(.feature)[] | select(any(.[]; problem))] as $troubled
          | if ($troubled | length) == 0 then "문제가 기록된 기능이 없다."
            else ($troubled[] | (
              "### \(.[0].feature) (지금: \($byId[.[0].feature].status // "원장에 없음"))",
              "",
              "| 시각 | 내용 |", "|---|---|",
              (.[] | "| \(.ts) | \(describe | cell) |"),
              ""))
            end ),
        "",
        "## 기능당 시간 · 시도 (통과한 기능)",
        "",
        "처음 통과할 때까지다(구현 시작이 기록돼 있으면 거기서부터, 없으면 첫 게이트부터). 세션이 쉰 시간도 들어 있다. 반려 · 실패는 처음 통과 전까지 센다.",
        "",
        "| 기능 | 반려 · 실패 | 분 |", "|---|---|---|",
        ( $ft | group_by(.feature)[]
          | (map(.result == "passing") | index(true)) as $i
          | select($i != null)
          | .[0:$i + 1] as $run
          | "| \(.[0].feature) | \([$run[] | select(.result == "fail" or .result == "reject")] | length) | \(minutes($run[0].ts; $run[-1].ts)) |" ),
        "",
        ( [$t | to_entries[] | select(.value.event == "tick" and (.value.outputTokens | type) == "number")
             | {at: .key, tokens: .value.outputTokens, session: .value.session}] as $ticks
          | [range(0; ($ticks | length) - 1) as $i | $ticks[$i] as $a | $ticks[$i + 1] as $b
              | select($b.tokens >= $a.tokens)
              | select(any($t[($a.at + 1):$b.at][]; .event == "loop-end") | not)
              | {features: ([$t[($a.at + 1):$b.at][]
                             | select(.feature != null and (.event | IN("implement", "verify", "review", "record", "ask", "adopt")))
                             | .feature] | unique),
                 tokens: ($b.tokens - $a.tokens),
                 usage: (if ($a.session | type) == "number" and ($b.session | type) == "number" and $b.session >= $a.session
                         then $b.session - $a.session else null end)}
              | select(.features | length > 0)]
          | group_by(.features | join(" + "))
          | map({name: (.[0].features | join(" + ")), rounds: length, tokens: (map(.tokens) | add),
                 usage: (if any(.[]; .usage == null) then null else (map(.usage) | add) end)})
          | sort_by(-.tokens)
          | if length == 0 then empty
            else ("## 기능당 비용", "",
                  "루프가 바퀴마다 남긴 누적 출력 토큰 · 세션 사용량의 증가다(모델 호출 없음). 출력 토큰은 그 바퀴에 루프 · 구현자 · 검증자 · 실행기가 쓴 것을 합한 값이고, 한 바퀴에 기능이 여럿이면(병렬) 함께 센다. 입력 · 캐시 토큰은 아래 실행 합계에 있다.", "",
                  "| 기능 | 바퀴 | 출력 토큰 | 세션 사용량 |", "|---|---|---|---|",
                  (.[] | "| \(.name) | \(.rounds) | \(.tokens) | \(if .usage == null then "—" else "\(.usage)%p" end) |"), "")
            end ),
        ( [$t[] | select(.event == "loop-run" and (.costUsd | type) == "number")]
          | if length == 0 then empty
            else ("## 실행 합계 — headless 루프", "",
                  "loop run 한 번의 claude 세션 전체(서브에이전트 포함)다. 구독이면 비용은 청구액이 아니라 API 단가로 환산한 값이다.", "",
                  "| 시각 | 비용(USD) | 출력 토큰 | 입력 · 캐시 읽기 · 캐시 쓰기 | 턴 | 분 |", "|---|---|---|---|---|---|",
                  (.[] | "| \(.ts) | \(((.costUsd * 100) | round) / 100) | \(.outputTokens // 0) | \(.inputTokens // 0) · \(.cacheReadTokens // 0) · \(.cacheWriteTokens // 0) | \(.turns // 0) | \(((.durationMs // 0) / 60000) | floor) |"), "")
            end ),
        # 워커별 사용량 — loop run 이 세션이 끝난 뒤 대화 기록에서 읽어 남긴 마지막 loop-usage(commands/loop.sh:record_worker_usage).
        #   마지막 loop-end 가 그보다 뒤면 마지막 실행은 loop run 밖(대화 세션)에서 돌았다 — 앞 실행 값을 이번 것처럼 보이지 않는다.
        ( ([$t[] | select(.event == "loop-usage")] | last) as $u
          | ([$t[] | select(.event == "loop-end")] | last) as $end
          | def row: "| \(.requests | thousands) | \(.input | thousands) | \(.cacheRead | thousands) | \(.output | thousands) |";
            def total: {requests: (map(.requests) | add), input: (map(.input) | add), cacheRead: (map(.cacheRead) | add), output: (map(.output) | add)};
          if $u == null then empty
          elif $end != null and $end.ts > $u.ts then
            ("## 워커별 사용량", "", "마지막 실행은 loop run 밖(대화 세션)에서 돌아 워커별 사용량을 읽지 않았다 — loop run 으로 돌린 실행만 잰다. 앞 실행의 값은 `.harness/trace.jsonl` 의 loop-usage 에 있다.", "")
          elif $u.available != true then
            ("## 워커별 사용량", "", "읽지 못했다: \($u.reason // "" | cell)", "")
          else
            ("## 워커별 사용량 — 마지막 실행", "",
             "세션 `\(($u.session // "")[0:8])` · 워커 \($u.workers | length)개. "
             + (if $u.matches == true then "대화 기록의 합계가 결과 JSON 의 모델별 합계와 같다."
                elif $u.matches == false then "**대화 기록의 합계가 결과 JSON 과 다르다** — "
                  + ($u.mismatch[0:3] | map("\(.model) \(.field) 기록 \(.transcript | thousands) · 결과 \(.result | thousands)") | join(" · "))
                  + ". Claude Code 의 기록 형식이 바뀌었을 수 있다. 아래 표는 기록 기준이다."
                else "결과 JSON 에 모델별 합계가 없어 맞춰 보지 못했다." end),
             "",
             "입력 = 새 입력 + 캐시 쓰기 + 캐시 읽기. 시스템 프롬프트 · 도구 정의 같은 시작 문맥이 요청마다 다시 실리므로 요청 수에 비례한다. 대화 기록에서 읽었다(모델 호출 없음).",
             "",
             "| 역할 | 워커 | 요청 | 입력 | 그중 캐시 읽기 | 출력 |", "|---|---|---|---|---|---|",
             ($u.workers | group_by(.role) | map({role: .[0].role, n: length} + total) | sort_by(-.input)[]
               | "| \(.role | cell) | \(.n) " + row),
             "| 본 세션(워크플로우를 띄움) | 1 " + ($u.host | row),
             "",
             ( [$u.workers[] | select(.feature != null)] | group_by(.feature)
               | map({feature: .[0].feature, n: length} + total) | sort_by(-.input)
               | if length == 0 then empty
                 else ("### 기능별", "", "라벨에 기능 id 가 있는 워커(구현 · 게이트 · 검증 · 기록 …)만 묶는다. 묶음 검증처럼 여러 기능을 한 번에 본 워커는 나누지 않는다.", "",
                       "| 기능 | 워커 | 요청 | 입력 | 그중 캐시 읽기 | 출력 |", "|---|---|---|---|---|---|",
                       (.[] | "| \(.feature | cell) | \(.n) " + row), "")
                 end ),
             # 예산을 넘은 기능 — 계획이 기능을 더 작게 나눌 거리(context-budget R5). 단독 구현자는 최대 ÷ 기록한 기능 수로 어림한다
             ( ($u.contextBudget // 0) as $b
               | [$u.workers[] | select((.role // "") | test("implementer")) | select((.peakContext // 0) > 0)
                  | if .feature then {feature, peak: .peakContext}
                    elif ((.recorded // []) | length) > 0 then (.peakContext / (.recorded | length) | floor) as $p | .recorded[] | {feature: ., peak: $p}
                    else empty end]
               | group_by(.feature) | map({feature: .[0].feature, peak: (map(.peak) | max)}) | map(select($b > 0 and .peak > $b)) | sort_by(-.peak)
               | if length == 0 then empty
                 else ("### 문맥 예산(\($b / 1000 | floor)K)을 넘은 기능 — 나눌 후보", "",
                       "기능 하나의 구현자 문맥이 예산을 넘었다. 압축 · 창 넘침의 위험이 크다 — 계획에서 더 작은 기능으로 나누는 것을 본다(단독 구현자는 최대 ÷ 기록한 기능 수로 어림했다).", "",
                       (.[] | "- \(.feature | cell): 최대 \(.peak / 1000 | floor)K"), "")
                 end ),
             "### 입력이 큰 워커", "",
             "| 워커 | 역할 | 모델 | 요청 | 입력 | 그중 캐시 읽기 | 출력 |", "|---|---|---|---|---|---|---|",
             ($u.workers[0:10][] | "| \(.label | cell) | \(.role | cell) | \(.model | cell) " + row),
             (if ($u.workers | length) > 10 then "", "나머지 \(($u.workers | length) - 10)개는 `.harness/trace.jsonl` 의 loop-usage 에 있다." else empty end),
             "")
          end ),
        # 샌드박스에 막힌 것 — 샌드박스를 켠 loop run 이 세션이 끝난 뒤 대화 기록에서 모은 마지막 loop-sandbox(commands/loop.sh:record_sandbox_violations).
        #   워커별 사용량과 같이, 마지막 loop-end 가 그보다 뒤면(대화 세션에서 돈 실행) 앞 실행 값을 싣지 않는다.
        ( ([$t[] | select(.event == "loop-sandbox")] | last) as $s
          | ([$t[] | select(.event == "loop-end")] | last) as $end
          | if $s == null or ($end != null and $end.ts > $s.ts) then empty
            elif $s.available != true then ("## 샌드박스에 막힌 것", "", "읽지 못했다: \($s.reason // "" | cell)", "")
            elif (($s.network | length) + ($s.files | length)) == 0 then ("## 샌드박스에 막힌 것 — 마지막 실행", "", "없다.", "")
            else ("## 샌드박스에 막힌 것 — 마지막 실행", "",
                  "샌드박스를 켠 실행의 셸 명령 결과에서 모았다(대화 기록, 모델 호출 없음). 하네스는 아무것도 열지 않는다 — 막힌 것이 유출 시도일 수도 있다. 필요한 것만 `loop.headless.sandbox.allowedDomains` · `allowWrite` 에 적는다.", "",
                  (if ($s.network | length) > 0 then ("| 막힌 통신 | 횟수 |", "|---|---|", ($s.network[0:15][] | "| \(.target | cell) | \(.count) |"),
                     (if ($s.network | length) > 15 then "", "나머지 \(($s.network | length) - 15)곳은 `.harness/trace.jsonl` 의 loop-sandbox 에 있다." else empty end), "") else empty end),
                  (if ($s.files | length) > 0 then ("| 막힌 쓰기(샌드박스 탓일 수 있는 것) | 어디서 봤나 | 횟수 |", "|---|---|---|",
                     ($s.files[0:15][] | "| \(.path | cell) | \(.how | cell) | \(.count) |"),
                     (if ($s.files | length) > 15 then "", "나머지 \(($s.files | length) - 15)곳은 `.harness/trace.jsonl` 의 loop-sandbox 에 있다." else empty end), "") else empty end))
            end ),
        "## 기능을 넘어 반복된 반려 기준",
        "",
        "품질 기준 ID(Q2 · P1 …)만 센다. REQ(요구) · REG(회귀)는 기능마다 다른 내용이라 반복으로 보지 않는다.",
        "",
        ( [$t | to_entries[] | .key as $at | .value | select(.feature != null and .event == "review" and .result == "reject")
            | {at: $at, feature, reason: (.reason // ""), id: ((.reason // "") | capture("^(?<id>[A-Z]+[0-9]+)").id // empty)}] as $rej
          | ($rej | group_by(.id) | map({id: .[0].id, features: (map(.feature) | unique)}) | map(select(.features | length >= 2))) as $rep
          | if ($rep | length) == 0 then "없음."
            else ("| 기준 | 기능 수 | 기능 |", "|---|---|---|",
                  ($rep[] | "| \(.id) | \(.features | length) | \(.features | join(", ")) |"),
                  "",
                  "### 제안 — 프로젝트 기준으로 쌓기",
                  "",
                  "구현자가 일반 기준을 이 프로젝트 코드에 맞게 읽지 못해 같은 반려가 반복된 것이다. 지적에서 반복된 구체 패턴을 규칙으로 적어 쌓으면 다음 구현 프롬프트와 대조표에 들어간다. `--from` 으로 쌓은 뒤에는 그 뒤 반려가 다시 반복될 때만 여기 나온다.",
                  "",
                  ( [ $rep[] | .id as $id
                      | ([$t | to_entries[] | select(.value.event == "criteria-add" and .value.from == $id) | .key] | max // -1) as $since
                      | [$rej[] | select(.id == $id and .at > $since)] as $fresh
                      | ($fresh | map(.feature) | unique) as $fs
                      | select(($fs | length) >= 2)
                      | ($catalog[$id] // {}) as $c
                      | "- **\($id)** \($c.title // "") — 반려 \($fresh | length)번 · 기능 \($fs | join(", "))",
                        ($fresh[-3:][] | "  - \(.feature): \(.reason | cell)"),
                        (if $c.project == true
                         then "  - → 이미 프로젝트 기준이다. `.harness/criteria/` 의 \($id) 규칙을 위 지적처럼 더 구체적으로 고친다"
                         else "  - → `harness criteria add --from \($id) --title \((($c.title // $id) + " — 이 프로젝트") | @sh) --rule \("<위 지적에서 반복된 구체 패턴>" | @sh)`" end) ]
                    | if length == 0 then "없음 — 반복된 기준은 모두 프로젝트 기준으로 쌓았다." else .[] end ))
            end ),
        "",
        ( [$t | to_entries[] | select(.value.event == "review" and (.value.na | type) == "array")] as $rv
          | [ $catalog | to_entries[] | select(.value.project == true) | .key as $id | .value.title as $title
              | ([$t | to_entries[] | select(.value.event == "criteria-add" and .value.id == $id) | .key] | max // -1) as $since
              | [$rv[] | select(.key > $since) | .value | select(any((.kept + .violated + .na)[]; . == $id))] as $seen
              | select(($seen | length) >= $IDLE_REVIEWS and all($seen[]; any(.na[]; . == $id)))
              | "- **\($id)** \($title) — 붙인 뒤 이 기준이 든 검증 \($seen | length)번 모두 해당 없음 → 이 프로젝트에 더는 맞지 않으면 `harness criteria remove \($id) --why \("<뺀 이유>" | @sh)`" ]
          | if length == 0 then empty
            else ("## 프로젝트 기준 정리 — 늘 해당 없는 기준", "",
                  "검증 \($IDLE_REVIEWS)번 이상 늘 해당 없음이었다. 기준은 구현 · 검증 프롬프트마다 들어가고, 쌓이면 구현자가 필요 없이 몸을 사린다. 반려가 없는 것만으로는 빼지 않는다 — 지켜지고 있는 규칙일 수 있다.", "",
                  .[], "")
            end ),
        ( [$t[] | select(.event == "review" and (.followUps | type) == "array") | .ts as $ts | .feature as $f
            | .followUps[] | {ts: $ts, feature: $f, area: (.area // ""), note: (.note // ""), handedTo: (.handedTo // [])}]
          | reverse | unique_by([.feature, .area, .note]) | sort_by(.ts)   # 재검증마다 같은 과제가 다시 온다 — 마지막 것만(현장 보고 Q P3-3)
          | map("- \(.ts) \(.feature)" + (if .area != "" then " [\(.area | cell)]" else "" end) + ": \(.note | cell)"
                + (if (.handedTo | length) > 0 then " → \(.handedTo | join(", ")) 의 구현 지시문에 붙였다" else "" end))
          | if length == 0 then empty
            else ("## 후속 과제 — 검증자가 남긴 것", "",
                  "판정에 들어가지 않은 것이다(설계 · 다른 기능 · 운영). area 가 아직 통과하지 않은 기능 id 면 그 기능의 구현 지시문에 붙는다. 나머지는 기능으로 만들거나 설계 문서에 옮긴다.", "", .[], "")
            end ),
        ( [$t[] | select(.event == "note") | "- \(.ts)" + (if .feature then " \(.feature)" else "" end) + ": \(.note // "" | cell)"]
          | if length == 0 then empty
            else ("## 메모 — 루프 밖에서 남긴 것", "", "`harness trace note` 로 남긴 것이다(조사 · 수집 · 손으로 돌린 시험 · 버린 시도).", "", .[], "")
            end ),
        "## 하네스 이상 신호",
        "",
        ( [ ($t[] | select(.event == "loop-end" and (.result == "stuck" or .result == "ledger-unreadable" or .result == "budget" or .result == "usage-limit" or .result == "interrupted"))
              | "- \(.ts) 루프가 멈춤(\(.result))" + (if (.reason // "") != "" then ": \(.reason | cell)" else "" end)),
            ($t[] | select(.event == "agents-fallback") | "- \(.ts) 전용 에이전트를 띄우지 못해 기본 에이전트로 돌았다(도구 제한이 빠진다): \(.reason | cell) → 플러그인 업데이트 · 재설치 `claude plugin update agent-harness@agent-harness`"),
            ($t[] | select(.event == "rules-changed") | "- \(.ts) \(.feature): 루프를 시작한 뒤 판정 기준이 바뀌었다 — 누가 왜 바꿨는지 본다: \(.changes | cell)"),
            ($t[] | select(.event == "audit" and .result == "suspect") | "- \(.ts) 끝 점검에서 통과 기능 \(.count)개가 한꺼번에 깨져 다시 열지 않았다(한도 \(.limit)) — 기능이 아니라 트리 · 환경(남은 파일 · 컴파일 · 테스트 DB)을 본다. 고친 뒤 `harness feature audit`: \(.features | join(", ") | cell)"),
            ($t[] | select(.event == "audit" and .result == "tests-failed") | "- \(.ts) 루프 끝 전체 테스트 실패(\(.step)) — 어느 기능이 깨뜨렸는지는 모른다. 고친 뒤, 자주 깨지면 build.testCommandWhen 을 verify 로 둔다: \(.detail // "" | cell)"),
            ($t[] | select(.event == "preflight" and .result == "released-stale") | "- \(.ts) 끊긴 실행이 남긴 진행 중 표시를 풀었다: \(.features)"),
            ($t[] | select(.event == "review-side-effects") | "- \(.ts) \(.feature) 검증 중 바뀐 파일을 검증자가 일을 시작한 때로 되돌렸다(검증하며 띄운 서버 · 도구의 부작용, T7): \(.files | cell) — 바뀐 내용은 \(.backup)"),
            ($t[] | select(.event == "loop-park") | "- \(.ts) 루프가 끝날 때 트리에 남은 시도를 보관했다" + (if .parked != "" then ": \(.parked) — 다음 구현이 되살려 이어서 한다" else "" end) + (if .kept != "" then " · 보관하지 못함: \(.kept)" else "" end)),
            ($t[] | select(.event == "loop-usage" and .matches == false) | "- \(.ts) 워커별 사용량: 대화 기록의 합계가 결과 JSON 과 달랐다 — Claude Code 의 기록 형식이 바뀌었을 수 있다(lib/session_usage.sh)"),
            ($t[] | select(.event == "loop-run" and .exitCode != 0) | "- \(.ts) 헤드리스 루프가 종료 코드 \(.exitCode) 로 끝남 (\(.log))") ]
          | if length == 0 then "없음." else .[] end ),
        "",
        "## 사람이 할 일",
        "",
        ( [ ($f[] | select(.status == "needs-decision") | "- 판단: \(.id) — \(.question // "" | cell)\(question_age($stale)) → `harness feature decide \(.id) --answer …`"),
            ($f[] | select(.status == "awaiting-approval") | "- 승인: \(.id) → `harness feature approve \(.id)`"),
            ($f[] | select(.status == "blocked") | "- 막힘: \(.id) — \(.lastFailure // "" | cell) → 원인을 푼 뒤 `harness feature reset \(.id)`"),
            # 인수 시험 이의 — 사람이 판정할 것만(시험 주인을 기다리는 것은 다음 루프가 처리한다, docs/design/acceptance-disputes.md R7)
            ($f[] | select(.status == "disputed" and (.dispute.waitingFor // "") == "human")
              | "- 시험 이의: \(.id) — \((.dispute.question // .dispute.ownerReason // .dispute.reason // "") | cell) (시험: \((.dispute.files // []) | join(", "))) → 시험을 고쳤으면 `harness feature settle \(.id) --verdict fix --reason …`, 그대로면 `--verdict uphold --reason …`"),
            (($ledger[0].humanTasks // [])[] | select(.status == "open")
              | "- 사람 작업: \(.id) — \(.task | cell)" + (if (.blocks // []) | length > 0 then " (막는 기능: \(.blocks | join(", ")))" else "" end)
                + " → 끝나면 `harness human done \(.id)`"),
            ($f as $all | $f[] | select(.status == "pending")
              | ([(.dependsOn // [])[] as $d | $all[] | select(.id == $d and .status != "passing") | "\(.id)(\(.status))"]
                 + [(.waitsFor // [])[] | "\(.)(사람 작업)"]) as $w
              | select($w | length > 0) | "- 대기: \(.id) ← \($w | join(", ")) — 앞 기능이 기록되거나 사람 작업이 끝나면 루프가 이어서 고른다") ]
          | if length == 0 then "없음." else .[] end ),
        # 사람 대신 정한 것은 할 일이 아니라 참고다(0.3.28, docs/research/autonomous-decisions.md 3절). 할 일에 두면 한 실행에 40 건이
        #   "확인:" 으로 쌓여(후속 실험 f04) 진짜 할 일(판단 · 승인 · 막힘)이 묻혔다 — SRE 의 "무시해도 되는 경보" 이고, 승인 요청의 93% 는
        #   그냥 받아들여진다(Anthropic auto mode). 숨기지는 않는다: 새것부터 열 줄, 나머지는 개수와 전체를 보는 명령.
        ( [$f[] | . as $a | (.assumptions // [])[] | {at: (.at // ""), line: ("- \($a.id): \(.question | cell) → \(.choice | cell)"
              + (if (.why // "") != "" then " (이유: \(.why | cell))" else "" end) + (if $a.status == "passing" then " · 기록됨" else "" end))}]
          | sort_by(.at) | reverse | map(.line)
          | if length == 0 then empty
            else ("", "## 대신 정한 것 — 참고", "",
                  "구현자가 찾아도 알 수 없어 사람 대신 정한 것이다. 할 일이 아니다 — 그대로 두면 그대로 간다. 바꾸고 싶은 것만 `harness feature decide ID --answer …`(기록된 기능은 다시 열려 다음 구현이 고친다).", "",
                  .[0:10][],
                  (if length > 10 then "- 외 \(length - 10)건 — 전체: `harness feature list --json --fields id,assumptions`" else empty end))
            end ),
        # 계획에서 정한 것 — 참고(docs/design/plan-decisions.md R5). 명세에 없어 계획이 명세 전체를 보고 닫은 겉 동작이다.
        #   할 일이 아니다(대신 정한 것과 같은 까닭). 원장 순서대로 열 줄, 나머지는 개수와 전체를 보는 명령.
        ( [$f[] | . as $a | (.decisions // [])[] | select(.by == "plan") | "- \($a.id): \(.question | cell) → \(.answer | cell)"]
          | if length == 0 then empty
            else ("", "## 계획에서 정한 것 — 참고", "",
                  "명세에 없어 계획이 명세 전체를 보고 정한 겉 동작이다. 할 일이 아니다 — 인수 시험이 이것을 확인한다. 바꾸고 싶은 것만 `harness feature edit ID --decisions-json …` 과 인수 시험을 함께 고친다(기록된 기능은 먼저 `harness feature reopen ID --reason …`).", "",
                  .[0:10][],
                  (if length > 10 then "- 외 \(length - 10)건 — 전체: `harness feature list --json --fields id,decisions`" else empty end))
            end ),
        # 판정한 인수 시험 이의 — 참고(시험 주인이 시험을 고쳤거나 지켰다). 고친 시험은 독립 검증이 한 번 더 봤다(R8)
        ( [$f[] | . as $a | (.disputes // [])[] | {at: (.at // ""), line: ("- \($a.id): \(if .verdict == "fix" then "시험을 고침" else "시험을 지킴" end) — \(.ownerReason | cell)"
              + (if .verdict == "fix" and ((.files // []) | length) > 0 then " (\(.files | join(", ")))" else "" end))}]
          | sort_by(.at) | reverse | map(.line)
          | if length == 0 then empty
            else ("", "## 시험 이의 — 참고", "",
                  "구현자가 인수 시험이 틀렸다고 이의했고, 구현하지 않은 시험 주인이 판정했다. 할 일이 아니다 — 고친 시험이 마음에 들지 않으면 시험을 고쳐 커밋한다.", "",
                  .[0:10][], (if length > 10 then "- 외 \(length - 10)건" else empty end))
            end )
      ] | .[]
  ' "$1"
}
