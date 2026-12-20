# bench/webbench/spec.py <Web-Bench 프로젝트 폴더> → 에이전트에게 줄 SPEC.md (표준 출력)
#   tasks.jsonl 또는 tasks.yml 의 init · task-1..N 설명을 원문(영어) 그대로 순서대로 이어 붙인다 — 네 조건이 같은 글을 받는다.
#   "전체 명세" 방식이다: Web-Bench 공식은 작업을 하나씩 주지만, 이 실험은 조건마다 스스로 기능을 나누게 한다(docs/research/harness-comparison).
import json, sys, re, pathlib
p = pathlib.Path(sys.argv[1])
if (p / 'tasks.jsonl').exists():
    items = [json.loads(l) for l in (p / 'tasks.jsonl').read_text().splitlines() if l.strip()]
else:
    import yaml
    items = yaml.safe_load((p / 'tasks.yml').read_text())
def key(t):
    m = re.match(r'task-(\d+)$', t['id']); return (0, 0) if t['id'] == 'init' else (1, int(m.group(1)) if m else 999)
items = sorted([t for t in items if t['id'] == 'init' or re.match(r'task-\d+$', t['id'])], key=key)
out = ['# SPEC', '', 'Implement every task below, in order. Later tasks build on earlier ones and must not break them.', '']
for t in items:
    out += [f"## {t['id']}", '', str(t['description']).strip(), '']
print('\n'.join(out))
