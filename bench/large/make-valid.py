"""사용: make-valid.py <과제...> — 이 기계에서 성립하는 채점 목록(valid.json)을 만든다.
F2P: 기준 답 두 번 모두 통과 · 고치기 전 실패. P2P: 기준 답 두 번 모두 통과(공식 목록 안에서만)."""
import json, os, sys
r = os.environ.get('BENCH_LARGE', '/Users/Shared/bench-study/large') + '/'
for n in sys.argv[1:]:
    T = json.load(open(f'{r}tasks/{n}/tests.json'))
    g1, g2, b = (json.load(open(f'{r}val/{n}.{t}.json')) for t in ('gold1', 'gold2', 'base1'))
    ok = lambda o, x: o['f2p'].get(x) in ('passed', 'xfail')
    f = [x for x in T['f2p'] if ok(g1, x) and ok(g2, x) and not ok(b, x)]
    p = [x for x in T['p2p'] if x not in g1['p2p_bad'] and x not in g2['p2p_bad']]
    flaky = sorted(set(g1['p2p_bad']) ^ set(g2['p2p_bad']))
    json.dump({'f2p': f, 'p2p': p}, open(f'{r}tasks/{n}/valid.json', 'w'), indent=0)
    print(n, 'F2P', len(f), '/', len(T['f2p']), 'P2P', len(p), '/', len(T['p2p']), '흔들린 것', flaky, '고치기 전 P2P 깨짐', len([x for x in p if x in b['p2p_bad']]))
