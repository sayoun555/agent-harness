"""사용: grade.py <과제> <채점할 app 폴더> <env 폴더> <결과 json> [--gold] [-n 일꾼수]
에이전트가 고친 시험 파일은 버리고 공식 시험 파일로 덮은 사본에서 F2P · P2P 를 돌린다."""
import json, os, re, shutil, subprocess, sys, tempfile, time
from pathlib import Path
root = Path(os.environ.get('BENCH_LARGE', '/Users/Shared/bench-study/large')); here = Path(__file__).resolve().parent
task, app, env, out = sys.argv[1], Path(sys.argv[2]).resolve(), Path(sys.argv[3]).resolve(), Path(sys.argv[4]).resolve()
gold = '--gold' in sys.argv
workers = sys.argv[sys.argv.index('-n') + 1] if '-n' in sys.argv else '6'
t = root / 'tasks' / task
def test_like(p):
    parts = p.split('/')
    return 'tests' in parts[:-1] or parts[-1] == 'conftest.py' or re.match(r'test_.*\.py$', parts[-1]) is not None
def files(d):
    for r, ds, fs in os.walk(d):
        ds[:] = [x for x in ds if x not in ('.git', '__pycache__', '.harness', '.pytest_cache', 'dask.egg-info', 'node_modules')]
        for f in fs: yield os.path.relpath(os.path.join(r, f), d)
work = Path(tempfile.mkdtemp(prefix='grade-', dir=root))
try:
    off, g = work / 'official', work / 'app'
    subprocess.run(['cp', '-cR', str(t / 'base-src'), str(off)], check=True)
    subprocess.run(['git', 'apply', '--unsafe-paths', '--directory=' + str(off), str(t / 'test.patch')], check=True, cwd=work)
    subprocess.run(['cp', '-cR', str(app), str(g)], check=True)
    if gold: subprocess.run(['git', 'apply', str(t / 'gold.patch')], check=True, cwd=g)
    for p in list(files(g)):
        if test_like(p): (g / p).unlink()
    for p in files(off):
        if test_like(p):
            (g / p).parent.mkdir(parents=True, exist_ok=True); shutil.copy2(off / p, g / p)
    lists = json.load(open(t / ('valid.json' if (t / 'valid.json').exists() else 'tests.json')))
    fs = sorted({x.split('::')[0] for x in lists['f2p'] + lists['p2p']})
    rep = work / 'rep.json'
    e = {k: v for k, v in os.environ.items() if k in ('HOME', 'LANG', 'TMPDIR', 'USER')}
    e |= {'PATH': f'{env}/bin:/usr/bin:/bin:/usr/sbin:/sbin', 'PYTHONPATH': f"{g}:{here/'plugin'}", 'BENCH_REPORT': str(rep), 'PYTHONDONTWRITEBYTECODE': '1'}
    s = time.time()
    r = subprocess.run([str(env / 'bin/python'), '-m', 'pytest', '-p', 'bench_report', '--continue-on-collection-errors', '-n', workers, '--timeout=300', '-q', '--color=no', *fs], cwd=g, env=e, capture_output=True, text=True)
    res = json.load(open(rep)) if rep.exists() else {}
    ok = lambda x: res.get(x) in ('passed', 'xfail')
    o = {'task': task, 'sec': round(time.time() - s), 'code': r.returncode, 'files': fs, 'n': len(res),
         'f2p': {x: res.get(x, 'missing') for x in lists['f2p']}, 'p2p_bad': {x: res.get(x, 'missing') for x in lists['p2p'] if not ok(x)}, 'p2p_n': len(lists['p2p'])}
    if (t / 'items.json').exists():   # 릴리스 노트 항목(PR)마다: 그 항목의 시험이 모두 통과했나
        it = json.load(open(t / 'items.json')); it = it['items'] | ({'짝 없음': it['loose']} if it['loose'] else {})
        o['itemResults'] = {k: sum(ok(x) for x in v) / len(v) for k, v in it.items()}
        o['items'] = len(it); o['itemsOk'] = sum(v == 1 for v in o['itemResults'].values())
    b = root / 'val' / f'{task}.base1.json'   # 고치기 전에도 깨지던 회귀 시험(다음 판 distributed 와 맞물린 것)은 '깨뜨림' 으로 세지 않는다
    was = set(json.load(open(b))['p2p_bad']) if b.exists() else set()
    o['regressed'] = sorted(set(o['p2p_bad']) - was)
    o['f2p_ok'] = sum(ok(x) for x in lists['f2p']); o['tail'] = r.stdout[-3000:] + r.stderr[-1500:]
    json.dump(o, open(out, 'w'), indent=1)
    print(task, 'gold' if gold else 'as-is', f"F2P {o['f2p_ok']}/{len(o['f2p'])} 항목 {o.get('itemsOk')}/{o.get('items')} P2P 깨짐 {len(o['p2p_bad'])}/{o['p2p_n']}(새로 {len(o['regressed'])}) {o['sec']}s code {r.returncode}")
finally:
    shutil.rmtree(work)
