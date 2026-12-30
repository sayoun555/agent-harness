"""사용: items.py <과제> <끝 커밋> — F2P 시험을 그것을 바꾼 커밋(= 릴리스 노트 항목의 PR)에 짝지어 items.json 을 만든다.
시험 함수의 글이 그 커밋에서 바뀌었으면 그 항목의 시험이다. 함수가 바뀌지 않았으면(모듈 · 픽스처 변경) 그 파일을 바꾼 커밋이 하나일 때만 짝짓는다."""
import ast, json, os, re, subprocess, sys
r = os.environ.get('BENCH_LARGE', '/Users/Shared/bench-study/large') + '/'; n, end = sys.argv[1:3]
G = ['git', '-C', r + 'mirrors/dask.git']
def git(*a):
    p = subprocess.run(G + list(a), capture_output=True, text=True); return p.stdout if p.returncode == 0 else ''
base = open(f'{r}tasks/{n}/base').read().strip()
f2p = json.load(open(f'{r}tasks/{n}/valid.json'))['f2p']
files = {x.split('::')[0] for x in f2p}
def funcs(src):
    try: t = ast.parse(src)
    except SyntaxError: return {}
    L = src.splitlines(); out = {}
    for node in ast.walk(t):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)) and node.name.startswith('test'):
            s = min([d.lineno for d in node.decorator_list] + [node.lineno]); out[node.name] = '\n'.join(L[s-1:node.end_lineno])
    return out
own, touched, title = {}, {}, {}
for line in git('log', '--reverse', '--format=%H%x09%s', f'{base}..{end}').splitlines():
    c, s = line.split('\t', 1); m = re.search(r'#(\d+)', s); pr = m.group(1) if m else c[:8]; title[pr] = s
    for f in set(git('diff', '--name-only', f'{c}~1', c).split()) & files:
        touched.setdefault(f, []).append(pr)
        a, b = funcs(git('show', f'{c}~1:{f}')), funcs(git('show', f'{c}:{f}'))
        for k, v in b.items():
            if a.get(k) != v: own.setdefault((f, k), []).append(pr)
items, loose = {}, []
for x in f2p:
    f, rest = x.split('::', 1); k = rest.split('::')[-1].split('[')[0]
    p = own.get((f, k)) or (touched.get(f) if len(set(touched.get(f, []))) == 1 else None)
    if p: items.setdefault('+'.join(dict.fromkeys(p)), []).append(x)
    else: loose.append(x)
spec = open(f'{r}tasks/{n}/problem.txt').read()
json.dump({'items': items, 'loose': loose, 'title': {k: title[k.split('+')[0]] for k in items}}, open(f'{r}tasks/{n}/items.json', 'w'), indent=1)
print(f'== {n} 커밋 {len(title)} · 시험이 있는 항목 {len(items)} · 짝 없음 {len(loose)}')
for k, v in items.items(): print(f"  {k:12} {len(v):3}  노트에 {'있음' if any(q in spec for q in k.split('+')) else '없음'}  {title[k.split('+')[0]][:80]}")
if loose: print('  짝 없음:', sorted({y.split('[')[0] for y in loose}))
