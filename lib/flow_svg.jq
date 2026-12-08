# 워크플로우 그림 — 흐름 정의(JSON) 하나를 늘 같은 디자인의 SVG 로 그린다. 하네스가 이미 요구하는 jq 만 쓴다.
#
#   jq -r --arg view overview -f flow_svg.jq 흐름.json   개요: 역할마다 기둥(스윔레인), 단계 · 넘기는 것 · 갈림 · 코드 위치
#   jq -r --arg view detail   -f flow_svg.jq 흐름.json   자세히: 단계마다 하는 일 · 왜 · 코드 · 넘기는 것 · 갈림
#   jq -r --arg view check    -f flow_svg.jq 흐름.json   흐름 정의 검사 — 문제를 한 줄씩 낸다(빈 출력이면 통과)
#
# 왜 이렇게 나눴나(docs/design/flow-docs.md):
#   - 모델은 내용(단계 · 역할 · 왜 · 코드 위치 · 갈림)만 JSON 으로 쓰고, 모양은 이 파일이 정한다.
#     모델에게 SVG 를 직접 그리게 하면 문서마다 모양이 다르고, 글자 넘침 · 겹침을 스스로 보지 못한다.
#   - 그림 두 장은 같은 정의에서 나온다. 번호 · 이름이 개요 · 자세히 · 문서의 단계에서 어긋나지 않는다.
#   - python 이 아니라 jq 다. 하네스가 요구하는 것은 bash · git · jq 뿐이고(docs/guide/install.md), Windows Git Bash 에는
#     python3 가 없거나 스토어 안내 껍데기만 있는 일이 흔하다.
#   - jq 1.6 에서 돈다(Ubuntu 22.04 기본). 1.7 에 더해진 내장 함수(abs · trim · pick · toarray)와 else 없는 if 를 쓰지 않고,
#     변수 이름에 예약어(label 등)를 쓰지 않는다 — 1.6 은 label 이라는 변수 이름을 문법 오류로 거부한다(T10 과 같은 종류, 실제 1.6 으로 확인).
#
# 흐름 정의(필드 뜻 · 예시는 harness flow spec):
#   title · summary                               그림 머리
#   lanes:  [{id, label, color, human?}]          역할. color 는 아래 accents 의 이름. human: true 면 그 역할의 단계는 code 가 없어도 된다
#   steps:  [{lane, title, text, why, code, out?, next?}]   번호는 순서대로 1, 2, … (문서의 단계 번호와 같다)
#   edges:  [{from, to, label?}]                  건너뛰거나 되돌아가는 화살표(번호로)
#   exits:  [{from, title, text?, label?}]        실패 · 멈춤 갈래 — 오른쪽 "실패 · 멈춤" 기둥으로 빨간 점선.
#                                                 from 은 번호 하나 또는 목록 — 목록이면 그 단계들의 실패가 한 카드로 모인다

# ── Flexoki — ~/.claude/design-library 의 "문서 · 개발 도구" 팔레트. 강조색은 50 · 100 · 600 · 700 ──
def paper: "#FFFCF0";
def bg2: "#F2F0E5";
def ui3: "#CECDC3";
def tx2: "#6F6E69";
def tx: "#100F0F";
def accents: {
  red: ["#FFE1D5", "#FFCABB", "#AF3029", "#942822"],
  orange: ["#FFE7CE", "#FED3AF", "#BC5215", "#9D4310"],
  yellow: ["#FAEEC6", "#F6E2A0", "#AD8301", "#8E6B01"],
  green: ["#EDEECF", "#DDE2B2", "#66800B", "#536907"],
  cyan: ["#DDF1E4", "#BFE8D9", "#24837B", "#1C6C66"],
  blue: ["#E1ECEB", "#C6DDE8", "#205EA6", "#1A4F8C"],
  purple: ["#F0EAEC", "#E2D9E9", "#5E409D", "#4F3685"],
  magenta: ["#FEE4E5", "#FCCFDA", "#A02F6F", "#87285E"]
};
def font: "-apple-system, BlinkMacSystemFont, 'Apple SD Gothic Neo', 'Noto Sans KR', 'Malgun Gothic', 'Segoe UI', sans-serif";
def mono: "'SF Mono', Menlo, Consolas, 'D2Coding', monospace";

# ── 글자 폭 어림 — 브라우저 없이 줄을 나누려면 폭을 미리 알아야 한다 ──
#   한글 · 한자 · 전각은 1em. 라틴은 글자마다 좁게(대문자 0.64, i · l · 문장부호 0.32, 나머지 0.56).
#   고정폭(코드)은 라틴 0.6em — 비례 글꼴 값으로 재면 코드 위치가 카드 밖으로 넘친다(만들며 실제로 넘쳤다).
def wide: (. >= 4352 and . <= 4447) or (. >= 11904 and . <= 42191) or (. >= 44032 and . <= 55215)
  or (. >= 63744 and . <= 64255) or (. >= 65040 and . <= 65135) or (. >= 65280 and . <= 65376) or (. >= 65504 and . <= 65510);
def narrow: . as $c | [105, 108, 46, 44, 58, 59, 39, 33, 124, 40, 41, 91, 93, 123, 125, 183] | any(. == $c);
def em_prop: if wide or . == 8212 then 1 elif . >= 8592 and . <= 8703 then 0.9 elif . == 32 then 0.3
  elif . >= 65 and . <= 90 then 0.64 elif . == 64 or . == 37 or . == 38 then 0.64 elif narrow then 0.32 else 0.56 end;
def em_mono: if wide then 1 else 0.6 end;
def width($size; $mono): explode | map(if $mono then em_mono else em_prop end) | (add // 0) * $size;

# 한 토막이 폭보다 길면 글자 단위로 자른다(경로 · 긴 낱말)
def chop($size; $mono; $w):
  reduce explode[] as $c ({out: [], cur: [], cw: 0};
    ([$c] | implode | width($size; $mono)) as $d
    | if .cw + $d > $w and (.cur | length) > 0 then .out += [.cur | implode] | .cur = [$c] | .cw = $d
      else .cur += [$c] | .cw += $d end)
  | .out + (if (.cur | length) > 0 then [.cur | implode] else [] end);

# 토막을 앞에서부터 폭 안에 채운다
def fill($size; $mono; $w; $tokens; $joiner):
  reduce ($tokens[] | select(. != "")) as $t ({lines: [], line: ""};
    (if .line == "" then $t else .line + $joiner + $t end) as $cand
    | if ($cand | width($size; $mono)) <= $w then .line = $cand
      else (if .line != "" then .lines += [.line] else . end)
        | ($t | chop($size; $mono; $w)) as $parts
        | .lines += $parts[:-1] | .line = $parts[-1] end)
  | .lines + (if .line != "" then [.line] else [] end);

def wrap($size; $w): if . == null or . == "" then [] else fill($size; false; $w; split(" "); " ") end;
# 코드 위치는 빈칸이 거의 없다 — ':' · '/' · '_' · '-' 뒤에서 끊어야 "파일:" / "함수" 로 읽힌다.
#   글자 단위로 자르면 "set_feature_security_scop" / "e" 처럼 이름이 깨진다(만들며 실제로 깨졌다).
def wrap_code($size; $w): if . == null or . == "" then [] else fill($size; true; $w; [scan("[^:/_ -]+[:/_ -]?|[:/_ -]")]; "") end;

# ── SVG 조각 ──
def f: (. * 10 | round) / 10 | tostring;
def text($x; $y; $s; $size; $fill; $weight; $anchor; $family):
  "<text x=\"\($x | f)\" y=\"\($y | f)\" font-family=\"\($family)\" font-size=\"\($size)\" font-weight=\"\($weight)\" fill=\"\($fill)\" text-anchor=\"\($anchor)\">\($s | @html)</text>";
def rect($x; $y; $w; $h; $rx; $attrs): "<rect x=\"\($x | f)\" y=\"\($y | f)\" width=\"\($w | f)\" height=\"\($h | f)\" rx=\"\($rx)\" \($attrs)/>";
def pill($x; $y; $caption; $color; $stroke):
  (($caption | width(11; false)) + 16) as $w
  | rect($x - $w / 2; $y - 10; $w; 20; 10; "fill=\"\(paper)\" stroke=\"\($stroke)\""),
    text($x; $y + 4; $caption; 11; $color; 600; "middle"; font);
def defs:
  "<defs>"
  + "<marker id=\"arrow\" viewBox=\"0 0 10 10\" refX=\"9\" refY=\"5\" markerWidth=\"7\" markerHeight=\"7\" orient=\"auto-start-reverse\"><path d=\"M0,0 L10,5 L0,10 z\" fill=\"\(tx2)\"/></marker>"
  + "<marker id=\"arrow-red\" viewBox=\"0 0 10 10\" refX=\"9\" refY=\"5\" markerWidth=\"7\" markerHeight=\"7\" orient=\"auto-start-reverse\"><path d=\"M0,0 L10,5 L0,10 z\" fill=\"\(accents.red[2])\"/></marker>"
  + "<filter id=\"shadow\" x=\"-10%\" y=\"-10%\" width=\"120%\" height=\"130%\"><feDropShadow dx=\"0\" dy=\"1.5\" stdDeviation=\"1.6\" flood-color=\"#100F0F\" flood-opacity=\"0.10\"/></filter>"
  + "</defs>";
def codes: if .code == null then [] elif (.code | type) == "array" then .code else [.code] end;
def num: if type == "number" then . else (tonumber? // 0) end;
# exits 의 from — 번호 하나 또는 번호 목록(여러 단계의 실패가 같은 곳으로 갈 때)
def froms: if type == "array" then map(num) else [num] end;

# 머리: 제목 · 요약 · 범례(역할 색). 돌려주는 값: {svg: [...], h: 머리 높이}
def header($flow; $lanes; $w; $M):
  ($flow.summary // "" | wrap(13.5; $w - 2 * $M))[:3] as $sum
  | ($M + 52 + ($sum | length) * 20 + 10) as $ly
  | {h: ($ly + 30 - $M),
     svg: ([text($M; $M + 26; $flow.title; 22; tx; 700; "start"; font)]
       + [$sum | to_entries[] | text($M; $M + 52 + .key * 20; .value; 13.5; tx2; 400; "start"; font)]
       + (reduce $lanes[] as $l ({x: $M, out: []};
           accents[$l.color] as $c
           | .out += [rect(.x; $ly; 12; 12; 3; "fill=\"\($c[2])\""), text(.x + 18; $ly + 10.5; $l.label; 12; tx2; 500; "start"; font)]
           | .x += 18 + ($l.label | width(12; false)) + 22) | .out))};

# ── 개요: 세로 스윔레인 ─────────────────────────────────────────────
#   역할(lane)마다 기둥, 시간은 위에서 아래로, 한 줄에 한 단계. 카드에는 제목과 코드 위치만 — 설명은 자세히 그림이 맡는다.
#   다음 단계로 가는 화살표는 카드 아래 → 다음 카드 위(꺾은선), 넘기는 것(out)을 이름표로.
#   건너뛰거나 되돌아가는 화살표는 왼쪽 여백 길로 돈다 — 가운데로 그으면 사이의 카드 뒤에 숨는다(만들며 실제로 숨었다).
def overview:
  . as $flow
  # 왼쪽 여백(건너뛰기 · 되돌아가기 길)은 가장 넓은 이름표가 첫 기둥의 카드를 덮지 않을 만큼 — 고정 64px 이면
  #   "한도 · 할 일 없음" 같은 이름표가 카드 번호를 덮었다(T16)
  | ([64] + [($flow.edges // [])[] | ((.label // "") | width(11; false)) + 16 + 20] | max) as $G
  | 36 as $M | 224 as $LW | 196 as $CW | 44 as $LH | 40 as $RG | 14 as $P
  | ($flow.exits // []) as $exits
  | ($flow.lanes + (if ($exits | length) > 0 then [{id: "__exit", label: "실패 · 멈춤", color: "red"}] else [] end)) as $lanes
  | ($lanes | to_entries | map({key: .value.id, value: .key}) | from_entries) as $li
  | ($M * 2 + $G + ($lanes | length) * $LW) as $W
  | header($flow; $lanes; $W; $M) as $head
  | ($M + $head.h) as $laneTop
  | [$flow.steps | to_entries[] | .key as $i | .value as $s
      | ($s.title | wrap(14; $CW - 2 * $P - 30)) as $title
      # 개요의 코드 위치는 폴더를 뺀다(gate.sh:run_gates) — 좁은 기둥에서 폴더가 줄 하나씩 먹는다. 전체 경로는 자세히 그림에
      | [$s | codes[] | sub("^.*/(?<b>[^/]+:)"; "\(.b)") | sub("^.*/(?<b>[^/:]+)$"; "\(.b)") | wrap_code(11; $CW - 2 * $P)[]] as $code
      | {n: ($i + 1), s: $s, title: $title, code: $code,
         h: ([$P + 6 + ($title | length) * 19 + (if ($code | length) > 0 then 6 + ($code | length) * 15 else 0 end) + $P, 54] | max)}] as $cards0
  # 실패 카드의 이름표(label)는 선 위가 아니라 카드 안 머리에 둔다 — 실패 기둥이 바로 옆이면 선이 짧아 이름표가 카드를 덮는다
  | [$exits[] | . as $e | ($e.title | wrap(13.5; $CW - 2 * $P)) as $t | ($e.text // "" | wrap(12; $CW - 2 * $P)) as $b
      | (if ($e.label // "") != "" then 26 else 0 end) as $lh
      | ($e.from | froms) as $fs
      | {e: $e, from: $fs[0], froms: $fs, title: $t, body: $b, lh: $lh,
         h: ($P + 4 + $lh + ($t | length) * 18 + (if ($b | length) > 0 then 4 + ($b | length) * 16 else 0 end) + $P)}] as $ex0
  | [range(0; $cards0 | length) as $i | ([$cards0[$i].h] + [$ex0[] | select(.froms == [$i + 1]) | .h] | max)] as $rowH
  | (reduce $rowH[] as $h ({ys: [], y: ($laneTop + $LH + 18)}; .ys += [.y] | .y += $h + $RG)) as $rows
  | ($rows.y - $RG + 26 + $M) as $H
  | [$cards0[] | . + {x: ($M + $G + $li[.s.lane] * $LW + ($LW - $CW) / 2), y: ($rows.ys[.n - 1] + ($rowH[.n - 1] - .h) / 2)}] as $cards
  # 여러 단계에서 모이는 카드는 그 단계들이 차지한 높이의 가운데에 둔다
  | [$ex0[] | (.froms | min) as $a | (.froms | max) as $b
      | . + {x: ($M + $G + $li["__exit"] * $LW + ($LW - $CW) / 2),
             y: (($rows.ys[$a - 1] + $rows.ys[$b - 1] + $rowH[$b - 1]) / 2 - .h / 2)}] as $exs
  | ($cards | length) as $N
  # 다음 단계로 — 꺾은선, 넘기는 것은 꺾인 가로줄 가운데 이름표
  | [$cards[] | select(.n < $N and .s.next != false) | . as $a | $cards[.n] as $b
      | ($a.x + $CW / 2) as $ax | ($a.y + $a.h) as $ay | ($b.x + $CW / 2) as $bx | ($b.y) as $by | ($ay + ($by - $ay) / 2) as $my
      | {path: (if ($ax - $bx) * ($ax - $bx) > 1 then "M\($ax | f),\($ay | f) L\($ax | f),\($my | f) L\($bx | f),\($my | f) L\($bx | f),\($by - 2 | f)"
                else "M\($ax | f),\($ay | f) L\($bx | f),\($by - 2 | f)" end),
         label: ($a.s.out // ""), lx: (($ax + $bx) / 2), ly: $my}] as $nexts
  # 건너뛰기 · 되돌아가기 — 여백 길. 화살표마다 트랙을 따로, 이름표가 가까우면 아래로 비킨다
  | (reduce (($flow.edges // []) | to_entries[]) as $e ({paths: [], pills: [], used: []};
      ($cards[($e.value.from | num) - 1]) as $a | ($cards[($e.value.to | num) - 1]) as $b
      | ($M + 14 + ($e.key % 3) * 16) as $gx
      | ($a.y + $a.h * 0.68) as $sy | ($b.y + $b.h * 0.32) as $ey
      | .paths += ["<path d=\"M\($a.x | f),\($sy | f) L\($gx | f),\($sy | f) L\($gx | f),\($ey | f) L\($b.x - 2 | f),\($ey | f)\" fill=\"none\" stroke=\"\(tx2)\" stroke-width=\"1.6\" stroke-linejoin=\"round\" marker-end=\"url(#arrow)\"/>"]
      | if ($e.value.label // "") == "" then . else
          (($e.value.label | width(11; false)) + 16) as $pw
          | (.used) as $used
          | (reduce range(0; 12) as $_ (($sy + $ey) / 2; . as $y | if any($used[]; (. - $y) * (. - $y) < 24 * 24) then $y + 26 else $y end)) as $y
          | .used += [$y]
          | .pills += [pill([$gx, 10 + $pw / 2] | max; $y; $e.value.label; tx2; ui3)] end)) as $gut
  # 실패 · 멈춤 — 같은 줄 오른쪽 기둥으로 빨간 점선
  #   여러 단계에서 모이면: 단계마다 가로줄을 세로 모음줄까지, 모음줄 하나, 모음줄에서 카드로 화살표 하나.
  #   단계마다 꺾은선을 따로 그리면 겹친 점선의 마디가 어긋나 실선처럼 보인다.
  | [$exs[] | . as $e | ($e.x - 2) as $x2 | ($e.y + $e.h / 2) as $ey
      | if ($e.froms | length) == 1 then
          $cards[$e.from - 1] as $s | ($s.x + $CW) as $x1 | ($s.y + $s.h / 2) as $sy
          | (if ($sy - $ey) * ($sy - $ey) < 1 then "M\($x1 | f),\($sy | f) L\($x2 | f),\($ey | f)"
             else "M\($x1 | f),\($sy | f) L\(($x1 + $x2) / 2 | f),\($sy | f) L\(($x1 + $x2) / 2 | f),\($ey | f) L\($x2 | f),\($ey | f)" end) as $d
          | "<path d=\"\($d)\" fill=\"none\" stroke=\"\(accents.red[2])\" stroke-width=\"1.6\" stroke-dasharray=\"5 4\" marker-end=\"url(#arrow-red)\"/>"
        else
          ($e.x - 16) as $bx
          | [$e.froms[] | $cards[. - 1] | {x1: (.x + $CW), sy: (.y + .h / 2)}] as $src
          | ([$src[].sy, $ey] | min) as $top | ([$src[].sy, $ey] | max) as $bot
          | ($src[] | "<path d=\"M\(.x1 | f),\(.sy | f) L\($bx | f),\(.sy | f)\" fill=\"none\" stroke=\"\(accents.red[2])\" stroke-width=\"1.6\" stroke-dasharray=\"5 4\"/>"),
            "<path d=\"M\($bx | f),\($top | f) L\($bx | f),\($bot | f)\" fill=\"none\" stroke=\"\(accents.red[2])\" stroke-width=\"1.6\" stroke-dasharray=\"5 4\"/>",
            "<path d=\"M\($bx | f),\($ey | f) L\($x2 | f),\($ey | f)\" fill=\"none\" stroke=\"\(accents.red[2])\" stroke-width=\"1.6\" marker-end=\"url(#arrow-red)\"/>"
        end] as $fails
  | ([
      "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\($W | f)\" height=\"\($H | f)\" viewBox=\"0 0 \($W | f) \($H | f)\">",
      defs,
      rect(0; 0; $W; $H; 14; "fill=\"\(paper)\"")
    ]
    + $head.svg
    + [$lanes[] | accents[.color] as $c | ($M + $G + $li[.id] * $LW) as $x
        | rect($x + 6; $laneTop; $LW - 12; $H - $laneTop - $M + 8; 12; "fill=\"\($c[0])\" fill-opacity=\"0.55\""),
          rect($x + 6; $laneTop; $LW - 12; $LH - 8; 10; "fill=\"\($c[1])\""),
          text($x + $LW / 2; $laneTop + 23; .label; 13; $c[3]; 700; "middle"; font)]
    + [$nexts[] | "<path d=\"\(.path)\" fill=\"none\" stroke=\"\(tx2)\" stroke-width=\"1.6\" marker-end=\"url(#arrow)\"/>"]
    + $gut.paths
    + $fails
    # 카드 — 화살표 위에 그린다
    + [$cards[] | . as $c | accents[$lanes[$li[$c.s.lane]].color] as $a
        | rect($c.x; $c.y; $CW; $c.h; 10; "fill=\"\(paper)\" stroke=\"\(ui3)\" filter=\"url(#shadow)\""),
          rect($c.x; $c.y; 5; $c.h; 2.5; "fill=\"\($a[2])\""),
          "<circle cx=\"\($c.x + $P + 11 | f)\" cy=\"\($c.y + $P + 11 | f)\" r=\"11\" fill=\"\($a[2])\"/>",
          text($c.x + $P + 11; $c.y + $P + 15.5; ($c.n | tostring); 12; paper; 700; "middle"; font),
          ($c.title | to_entries[] | text($c.x + $P + 30; $c.y + $P + 16 + .key * 19; .value; 14; tx; 700; "start"; font)),
          ($c.code | to_entries[] | text($c.x + $P; $c.y + $P + 6 + ($c.title | length) * 19 + 6 + 11 + .key * 15; .value; 11; $a[3]; 500; "start"; mono))]
    + [$exs[] | . as $e | accents.red as $a
        | rect($e.x; $e.y; $CW; $e.h; 10; "fill=\"\($a[0])\" stroke=\"\($a[1])\""),
          (if $e.lh > 0 then (("✕ " + $e.e.label | width(10.5; false)) + 16) as $pw
             | rect($e.x + $P; $e.y + $P; $pw; 19; 9.5; "fill=\"\($a[1])\""),
               text($e.x + $P + $pw / 2; $e.y + $P + 13.5; "✕ " + $e.e.label; 10.5; $a[3]; 700; "middle"; font) else empty end),
          ($e.title | to_entries[] | text($e.x + $P; $e.y + $P + $e.lh + 15 + .key * 18; .value; 13.5; $a[3]; 700; "start"; font)),
          ($e.body | to_entries[] | text($e.x + $P; $e.y + $P + $e.lh + 4 + ($e.title | length) * 18 + 4 + 12 + .key * 16; .value; 12; tx2; 400; "start"; font))]
    # 이름표는 카드보다 위에 — 가려지지 않게
    + [$nexts[] | select(.label != "") | pill(.lx; .ly; .label; tx2; ui3)]
    + $gut.pills
    + ["</svg>"])
  | join("\n");

# ── 자세히: 단계마다 카드 한 장 ────────────────────────────────────
#   왼쪽 시간선(번호 원, 역할 색)과 넓은 카드. 카드 안은 이름표 칸(하는 일 · 왜 · 코드 · 넘김 · 갈림)과 값 칸.
#   폭 960 — GitHub 본문 폭에 거의 그대로 들어가 글자가 줄지 않는다(개요는 역할 수만큼 넓어져 줄어든다).
#   "왜" 줄은 바탕을 깔아 눈에 띄게 한다 — 이 문서의 목적이 순서보다 이유를 전하는 데 있다.
def detail:
  . as $flow
  | 960 as $W | 36 as $M | 18 as $P | 88 as $cx | 64 as $lab | 16 as $gap
  | ($W - $M - $cx) as $cw | ($cw - 2 * $P - $lab) as $vw
  | ($flow.lanes | map({key: .id, value: .}) | from_entries) as $lane
  | header($flow; $flow.lanes; $W; $M) as $head
  | ($flow.steps | length) as $N
  | [$flow.steps | to_entries[] | .key as $i | .value as $s | ($i + 1) as $n
      | accents[$lane[$s.lane].color] as $a
      | (($lane[$s.lane].label | width(11.5; false)) + 20) as $chip
      | ($s.title | wrap(15.5; $cw - 2 * $P - $chip - 12)) as $title
      | ([ {label: "하는 일", lines: [$s.text | wrap(13; $vw)[] | {s: ., size: 13, fill: tx, family: font, weight: 400}]},
           {label: "왜", why: true, lines: [$s.why | wrap(13; $vw)[] | {s: ., size: 13, fill: tx, family: font, weight: 400}]},
           {label: "코드", lines: [$s | codes[] | wrap_code(11.5; $vw)[] | {s: ., size: 11.5, fill: $a[3], family: mono, weight: 500}]},
           {label: "넘김", lines: (if ($s.out // "") != "" and $s.next != false and $n < $N
              then ["→ \($n + 1). \($flow.steps[$n].title) — \($s.out)" | wrap(12.5; $vw)[] | {s: ., size: 12.5, fill: tx2, family: font, weight: 500}]
              else [] end)},
           {label: "갈림", lines: (
              # 여러 단계가 같은 실패 카드로 가면 설명은 첫 단계에만 — 같은 문장이 단계마다 되풀이되지 않게
              [($flow.exits // [])[] | select(any(.from | froms[]; . == $n)) | (.from | froms[0]) as $first
                | "✕ \(.label // "실패") → \(.title)\(if $first != $n then " (\($first)단계와 같다)" elif (.text // "") != "" then " — " + .text else "" end)" | wrap(12.5; $vw)[]
                | {s: ., size: 12.5, fill: accents.red[3], family: font, weight: 500}]
              + [($flow.edges // [])[] | select((.from | num) == $n) | (.to | num) as $to
                | "↪ \(if (.label // "") != "" then .label + " → " else "→ " end)\($to). \($flow.steps[$to - 1].title)" | wrap(12.5; $vw)[]
                | {s: ., size: 12.5, fill: tx2, family: font, weight: 500}])}
         ] | map(select((.lines | length) > 0))
           | map(. + {h: ((.lines | map(.size + 7) | add) + 8)})) as $rows
      | {n: $n, s: $s, a: $a, chip: $chip, title: $title, rows: $rows,
         h: ($P + ([($title | length) * 21, 22] | max) + 10 + ($rows | map(.h + 4) | add // 0) + $P - 4)}] as $cards0
  | (reduce $cards0[] as $c ({out: [], y: ($M + $head.h + 8)}; .out += [$c + {y: .y}] | .y += $c.h + $gap)) as $lay
  | $lay.out as $cards
  | ($lay.y - $gap + $M) as $H
  | ($M + 22) as $lx
  | ([
      "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\($W)\" height=\"\($H | f)\" viewBox=\"0 0 \($W) \($H | f)\">",
      defs,
      rect(0; 0; $W; $H; 14; "fill=\"\(paper)\"")
    ]
    + $head.svg
    # 시간선 — 다음 단계로 바로 가지 않는 곳(next: false)은 점선
    + [range(0; $N - 1) as $i | $cards[$i] as $a | $cards[$i + 1] as $b
        | "<line x1=\"\($lx)\" y1=\"\($a.y + 30 | f)\" x2=\"\($lx)\" y2=\"\($b.y + 30 | f)\" stroke=\"\(ui3)\" stroke-width=\"2\"\(if $a.s.next == false then " stroke-dasharray=\"4 4\"" else "" end)/>"]
    + [$cards[] | . as $c | $c.a as $a
        | "<circle cx=\"\($lx)\" cy=\"\($c.y + 30 | f)\" r=\"14\" fill=\"\($a[2])\" stroke=\"\(paper)\" stroke-width=\"3\"/>",
          text($lx; $c.y + 34.5; ($c.n | tostring); 13; paper; 700; "middle"; font),
          rect($cx; $c.y; $cw; $c.h; 12; "fill=\"\(paper)\" stroke=\"\(ui3)\" filter=\"url(#shadow)\""),
          rect($cx; $c.y; 5; $c.h; 2.5; "fill=\"\($a[2])\""),
          rect($cx + $P; $c.y + $P; $c.chip; 22; 11; "fill=\"\($a[1])\""),
          text($cx + $P + $c.chip / 2; $c.y + $P + 15; $lane[$c.s.lane].label; 11.5; $a[3]; 700; "middle"; font),
          ($c.title | to_entries[] | text($cx + $P + $c.chip + 12; $c.y + $P + 16 + .key * 21; .value; 15.5; tx; 700; "start"; font)),
          (($c.y + $P + ([($c.title | length) * 21, 22] | max) + 10) as $y0
            | reduce $c.rows[] as $r ({y: $y0, out: []};
                .y as $ry
                | .out += (if $r.why then [rect($cx + $P - 6; $ry; $cw - 2 * $P + 12; $r.h; 8; "fill=\"\(bg2)\"")] else [] end)
                # 줄 상자(글자 크기 + 7) 가운데에 글자가 오게 — 기준선 = 상자 위 + 상자/2 + 글자 크기 × 0.35
                | ($r.lines[0].size + 7) as $lh0
                | .out += [text($cx + $P; $ry + 4 + $lh0 / 2 + $r.lines[0].size * 0.35; $r.label; 11.5; (if $r.why then $a[3] else tx2 end); 700; "start"; font)]
                | .out += [reduce $r.lines[] as $l ({y: ($ry + 4), out: []};
                    ($l.size + 7) as $lh
                    | .out += [text($cx + $P + $lab; .y + $lh / 2 + $l.size * 0.35; $l.s; $l.size; $l.fill; $l.weight; "start"; $l.family)]
                    | .y += $lh) | .out[]]
                | .y += $r.h + 4) | .out[])]
    + ["</svg>"])
  | join("\n");

# ── 흐름 정의 검사 ──────────────────────────────────────────────────
#   그림이 그려지는지만 보지 않는다. 단계마다 하는 일(text) · 왜(why) · 코드 위치(code)가 있어야 통과한다 —
#   이 문서의 목적이 "어느 코드가 무엇을 왜 하는가" 를 전하는 데 있어서다(사람 역할의 단계는 code 가 없어도 된다).
def problems:
  . as $f
  | if ($f | type) != "object" then "흐름 정의가 JSON 객체가 아니다"
    else
      ([("title", "lanes", "steps") | select(($f[.] // null) == null) | "\(.) 가 없다"]) as $missing
      | if ($missing | length) > 0 then $missing[]
        else
          ($f.lanes | map(.id)) as $ids
          | ($f.steps | length) as $n
          | ($f.lanes | map({key: (.id | tostring), value: .}) | from_entries) as $lane
          | (if $n == 0 then "steps 가 비었다" else empty end),
            (if $n > 10 then "단계가 \($n)개다 — 10개 이하로. 크면 흐름을 나눠 그림을 여럿 둔다" else empty end),
            ($f.lanes[] | select(((.color // "") as $c | accents | has($c)) | not)
              | "역할 \(.id) 의 color 는 \(accents | keys | join(" · ")) 가운데 하나여야 한다: \(.color)"),
            ($f.lanes[] | select((.label // "") == "") | "역할 \(.id) 에 label 이 없다"),
            ($ids | group_by(.)[] | select(length > 1) | "역할 id 가 겹친다: \(.[0])"),
            ($f.steps | to_entries[] | (.key + 1) as $i | .value as $s
              | (if any($ids[]; . == $s.lane) | not then "단계 \($i): lane 이 lanes 에 없다: \($s.lane)" else empty end),
                (("title", "text", "why") | select((($s[.] // "") | tostring) == "")
                  | if . == "why" then "단계 \($i): why 가 없다 — 이 단계를 왜 이렇게 하는지(근거) 를 쓴다"
                    elif . == "text" then "단계 \($i): text 가 없다 — 이 단계에서 누가 무엇을 하고 무엇이 남는지 쓴다"
                    else "단계 \($i): title 이 없다" end),
                (if ($s.code // null) != null and (($s.code | type) != "string") and (($s.code | type) != "array" or any($s.code[]; type != "string"))
                   then "단계 \($i): code 는 문자열이나 문자열 배열이다" else empty end),
                (if ($lane[$s.lane | tostring].human // false) != true and ([$s | codes[] | select(. != "")] | length) == 0
                   then "단계 \($i): code 가 없다 — 이 단계를 하는 코드 위치(파일:함수)를 쓴다(사람 역할이면 lanes 에 human: true)" else empty end)),
            (($f.edges // [])[] | . as $e | ("from", "to") | . as $k | ($e[$k] | num) as $v
              | select($v < 1 or $v > $n) | "edges 의 \($k) 가 단계 번호(1~\($n))가 아니다: \($e[$k])"),
            (($f.exits // [])[] | . as $e
              | (if ($e.from | type) == "array" and ($e.from | length) == 0 then "exits 의 from 이 빈 목록이다" else empty end),
                ($e.from | froms[] | select(. < 1 or . > $n) | "exits 의 from 이 단계 번호(1~\($n))가 아니다: \(.)"),
                (if ($e.title // "") == "" then "exits(from \($e.from)) 에 title 이 없다" else empty end))
        end
    end;

if $view == "overview" then overview
elif $view == "detail" then detail
elif $view == "check" then problems
else error("view 는 overview · detail · check 가운데 하나") end
