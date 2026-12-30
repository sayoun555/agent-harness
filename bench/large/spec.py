"""사용: spec.py <과제> — 릴리스 노트 원문 + 노트에 나온 PR 의 설명 + 그 PR 이 닫은 이슈 글로 SPEC.md 를 만든다(두 조건에 같게 준다).
노트 한 줄만으로는 숨긴 시험이 보는 이름 · 값을 알 수 없는 항목이 있다. PR 설명은 사람이 코드를 쓰기 전에 받는 요구에 가깝다.
코드 차이 · 커밋 · 댓글은 넣지 않는다."""
import json, os, re, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
r = os.environ.get('BENCH_LARGE', '/Users/Shared/bench-study/large') + '/'
def get(num):
    p = subprocess.run(['gh', 'api', f'repos/dask/dask/issues/{num}'], capture_output=True, text=True)
    return json.loads(p.stdout) if p.returncode == 0 else None
def clean(b):
    b = re.sub(r'<!--.*?-->', '', b or '', flags=re.S)
    b = '\n'.join(l for l in b.splitlines() if not re.match(r'\s*- \[[ xX]\]', l))   # PR 양식의 확인 칸
    b = re.sub(r'\n{3,}', '\n\n', b).strip()
    return b if len(b) <= 8000 else b[:8000] + '\n…(줄임)'
n = sys.argv[1]; note = open(f'{r}tasks/{n}/problem.txt').read().strip()
prs = list(dict.fromkeys(re.findall(r':pr:`(\d+)`', note)))
with ThreadPoolExecutor(6) as ex: got = dict(zip(prs, ex.map(get, prs)))
closes = {p: [q for q in dict.fromkeys(re.findall(r'(?:[Cc]lose[sd]?|[Ff]ix(?:e[sd])?|[Rr]esolve[sd]?)[:\s]+(?:https://github.com/dask/dask/issues/|dask/dask#|#)(\d+)', (got[p] or {}).get('body') or '')) if q not in prs] for p in prs}
iss = sorted({q for v in closes.values() for q in v})
with ThreadPoolExecutor(6) as ex: igot = dict(zip(iss, ex.map(get, iss)))
out = ['# Release specification', '', '## Release notes', '', note, '', '## Details of each change', '']
for p in prs:
    g = got[p]
    if not g: out += [f'### {p}', '', '(no description)', '']; print('없음', p); continue
    out += [f"### {p}: {g['title']}", '', clean(g['body']) or '(no description)', '']
    for q in closes[p]:
        if igot.get(q): out += [f"#### Related issue {q}: {igot[q]['title']}", '', clean(igot[q]['body']), '']
s = '\n'.join(out); open(f'{r}tasks/{n}/SPEC.md', 'w').write(s)
print(n, 'PR', len(prs), '이슈', len(iss), '글자', len(s), 'diff 블록', len(re.findall(r'```(?:diff|suggestion)', s)))
