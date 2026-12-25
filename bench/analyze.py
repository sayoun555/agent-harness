#!/usr/bin/env python3
"""하네스 비교 실험의 분석 — 사전 등록(04 "분석")대로 계산해 마크다운으로 낸다.

사용: python3 -I bench/analyze.py <실험 폴더>
  실험 폴더에는 plan.jsonl · progress.log · runs/ 가 있다(run-study.sh 가 만든 것).

무엇을 세나
- 실행마다 progress.log 의 결과 줄(run-one.sh 가 낸 한 줄 JSON)을 쓴다. 같은 실행이 두 번이면
  인프라 실패(infra: true)가 아닌 마지막 것을 쓴다(04 "인프라 실패는 한 번 다시").
- 결과 줄 바로 앞의 "▶ 실행 프로젝트 조건 → 폴더" 줄로 실행 폴더를 찾아 usage.json · grade.json 을 읽는다.

검정(04 "질문과 가설" · "분석")
- H1 harness > plain, H2 harness > ralph, H3 harness > anthropic-ref. 9개 프로젝트의 대응 차이.
- 정확 부호뒤집기 순열 검정(두 쪽): 차이의 부호를 2^n 가지로 모두 뒤집어, 평균의 절댓값이
  관측값 이상인 비율. H2 · H3 은 Holm 보정.
- 차이 평균의 t 95% 구간과 프로젝트 단위 부트스트랩 95% 구간(10,000번, 시드 고정).
- harness-light(탐색) · 민감도(-t23)는 같은 계산을 하되 확증 검정이 아니라고 적는다.
"""
import json, math, os, random, sys, itertools
from collections import defaultdict

MAIN = ['harness', 'plain', 'ralph', 'anthropic-ref']
SEED = 20261221            # 사전 등록 날짜 — 부트스트랩 재현용
BOOT = 10000
# 표준 단가(USD / 백만 토큰) — claude-opus-5-5, Claude API 스킬의 모델 표(2026-12-10 캐시)와 prompt-caching 문서.
# 캐시 쓰기는 5분 TTL 1.25× · 1시간 TTL 2× 다. usage.json 에 TTL 구분이 없어 둘 다 계산해 하한 · 상한으로 낸다.
PRICE = {'input': 4.0, 'output': 20.0, 'cacheRead': 0.20, 'cacheWrite5m': 5.0, 'cacheWrite1h': 8.0}
T975 = {1: 12.706, 2: 4.303, 3: 3.182, 4: 2.776, 5: 2.571, 6: 2.447, 7: 2.365, 8: 2.306, 9: 2.262, 10: 2.228}


def load(study):
    plan = [json.loads(l) for l in open(os.path.join(study, 'plan.jsonl')) if l.strip()]
    results, folder = {}, None
    for line in open(os.path.join(study, 'progress.log'), encoding='utf-8'):
        line = line.rstrip('\n')
        if line.startswith('▶ ') and ' → ' in line:
            folder = line.split(' → ', 1)[1].strip()
        elif line.startswith('{"run"'):
            d = json.loads(line)
            if d.get('infra'):
                continue
            d['folder'] = folder
            results[d['run']] = d
    for d in results.values():
        f = d['folder'] or ''
        f = f if os.path.isabs(f) else os.path.join(study, f)
        try:
            u = json.load(open(os.path.join(f, 'usage.json')))
            m = [v for v in u.get('byModel', {}).values()]
            d['requests'] = u.get('requests', 0)
            d['output'] = sum(x.get('output', 0) for x in m)
            d['cacheRead'] = sum(x.get('cacheRead', 0) for x in m)
            d['cacheWrite'] = sum(x.get('cacheWrite', 0) for x in m)
            d['input'] = sum(x.get('input', 0) for x in m)
            d['models'] = sorted(u.get('byModel', {}).keys())
        except (OSError, ValueError):
            d['requests'] = d['output'] = d['cacheRead'] = d['cacheWrite'] = d['input'] = None
            d['models'] = []
        try:
            d['firstFail'] = json.load(open(os.path.join(f, 'grade.json'))).get('firstFail')
        except (OSError, ValueError):
            d['firstFail'] = None
    return plan, results


def sign_flip_p(diffs):
    n = len(diffs)
    obs = abs(sum(diffs))
    hit = 0
    for signs in itertools.product((1, -1), repeat=n):
        if abs(sum(s * d for s, d in zip(signs, diffs))) >= obs - 1e-9:
            hit += 1
    return hit / 2 ** n


def t_ci(diffs):
    n = len(diffs)
    mean = sum(diffs) / n
    if n < 2:
        return mean, None, None
    sd = math.sqrt(sum((d - mean) ** 2 for d in diffs) / (n - 1))
    h = T975.get(n - 1, 1.96) * sd / math.sqrt(n)
    return mean, mean - h, mean + h


def boot_ci(diffs, seed=SEED):
    rnd = random.Random(seed)
    n = len(diffs)
    means = sorted(sum(rnd.choice(diffs) for _ in range(n)) / n for _ in range(BOOT))
    return means[int(0.025 * BOOT)], means[int(0.975 * BOOT) - 1]


def holm(ps):
    order = sorted(range(len(ps)), key=lambda i: ps[i])
    adj, run = [0.0] * len(ps), 0.0
    for rank, i in enumerate(order):
        run = max(run, min(1.0, (len(ps) - rank) * ps[i]))
        adj[i] = run
    return adj


def usd(r, write_key):
    if r.get('output') is None:
        return None
    return (r['input'] * PRICE['input'] + r['output'] * PRICE['output'] + r['cacheRead'] * PRICE['cacheRead']
            + r['cacheWrite'] * PRICE[write_key]) / 1e6


def fmt(x, nd=2):
    return '—' if x is None else (f'{x:.{nd}f}' if isinstance(x, float) else str(x))


def compare_rows(label, a, b, projects, score, note=''):
    pairs = [(p, score.get((p, a)), score.get((p, b))) for p in projects]
    pairs = [(p, x, y) for p, x, y in pairs if x is not None and y is not None]
    diffs = [x - y for _, x, y in pairs]
    if not diffs:
        return None
    mean, lo, hi = t_ci(diffs)
    blo, bhi = boot_ci(diffs)
    return {'label': label, 'n': len(diffs), 'diffs': diffs, 'mean': mean, 't': (lo, hi),
            'boot': (blo, bhi), 'p': sign_flip_p(diffs), 'note': note}


def main(study):
    plan, res = load(study)
    projects = []
    for p in plan:
        if p['project'] not in projects:
            projects.append(p['project'])
    conds = []
    for p in plan:
        if p['condition'] not in conds:
            conds.append(p['condition'])
    score, ff = {}, {}
    for r in res.values():
        score[(r['project'], r['condition'])] = r['passed']
        ff[(r['project'], r['condition'])] = r.get('firstFail')
    init_projects = sorted({r['project'] for r in res.values() if r['condition'].endswith('-t23')} |
                           {p['project'] for p in plan if p['condition'].endswith('-t23')}, key=projects.index)

    print(f'실행 결과 {len(res)}개 / 계획 {len(plan)}개. 결과 없는 실행: '
          + (', '.join(p['run'] for p in plan if p['run'] not in res) or '없음'))
    flagged = [r['run'] for r in res.values() if not r.get('clean')]
    print(f'감사에 걸린 실행: {", ".join(flagged) or "없음"}')
    other_models = sorted({m for r in res.values() for m in r['models']})
    print(f'기록에 나온 모델: {", ".join(other_models)}\n')

    # 점수표
    shown = [c for c in conds if any((p, c) in score for p in projects)]
    print('## 점수표 — 통과 작업 수(0~20)\n')
    print('| 프로젝트 | ' + ' | '.join(shown) + ' |')
    print('|---|' + '---|' * len(shown))
    for p in projects:
        print(f'| {p} | ' + ' | '.join(fmt(score.get((p, c))) for c in shown) + ' |')
    print('| **평균** | ' + ' | '.join(
        fmt(sum(score[(p, c)] for p in projects if (p, c) in score) /
            max(1, sum(1 for p in projects if (p, c) in score)), 1) for c in shown) + ' |\n')

    print('## 공식식 점수 — 처음 실패 전까지 통과 수\n')
    print('| 프로젝트 | ' + ' | '.join(shown) + ' |')
    print('|---|' + '---|' * len(shown))
    for p in projects:
        print(f'| {p} | ' + ' | '.join(fmt(ff.get((p, c))) for c in shown) + ' |')
    print()

    def table(title, rows, holm_idx=None):
        rows = [r for r in rows if r]
        if holm_idx:
            adj = holm([rows[i]['p'] for i in holm_idx])
            for k, i in enumerate(holm_idx):
                rows[i]['holm'] = adj[k]
        print(f'## {title}\n')
        print('| 비교 | n | 차이(프로젝트 순) | 평균 차이 | t 95% 구간 | 부트스트랩 95% 구간 | p(정확 부호뒤집기) | Holm p |')
        print('|---|---|---|---|---|---|---|---|')
        for r in rows:
            print(f"| {r['label']} | {r['n']} | {' · '.join(f'{d:+d}' for d in r['diffs'])} | {r['mean']:+.2f} | "
                  f"{fmt(r['t'][0])} ~ {fmt(r['t'][1])} | {r['boot'][0]:+.2f} ~ {r['boot'][1]:+.2f} | "
                  f"{r['p']:.4f} | {fmt(r.get('holm'), 4)} |")
        print()

    table('확증 검정 — 고정판(사전 등록 H1~H3)', [
        compare_rows('H1 harness − plain', 'harness', 'plain', projects, score),
        compare_rows('H2 harness − ralph', 'harness', 'ralph', projects, score),
        compare_rows('H3 harness − anthropic-ref', 'harness', 'anthropic-ref', projects, score),
    ], holm_idx=[1, 2])

    # 민감도: init 프로젝트의 harness · harness-light 를 -t23 결과로 바꿔 넣는다(08)
    sens = dict(score)
    replaced = []
    for p in init_projects:
        for base in ('harness', 'harness-light'):
            if (p, base + '-t23') in score:
                sens[(p, base)] = score[(p, base + '-t23')]
                replaced.append(f'{p}/{base}')
    print(f"민감도 표에서 바꿔 넣은 칸: {', '.join(replaced) or '아직 없음'}\n")
    table('민감도 — init 네 프로젝트를 고친 판(T23) 결과로 바꿔 넣음(08, 확증 아님)', [
        compare_rows('harness − plain', 'harness', 'plain', projects, sens),
        compare_rows('harness − ralph', 'harness', 'ralph', projects, sens),
        compare_rows('harness − anthropic-ref', 'harness', 'anthropic-ref', projects, sens),
    ])

    rest = [p for p in projects if p not in init_projects]
    table('탐색 — harness-light 와 init 없는 프로젝트(확증 아님)', [
        compare_rows('harness-light − plain', 'harness-light', 'plain', projects, score),
        compare_rows('harness-light − harness', 'harness-light', 'harness', projects, score),
        compare_rows('harness-light − plain(민감도)', 'harness-light', 'plain', projects, sens),
        compare_rows(f'harness − plain(init 없는 {len(rest)}개)', 'harness', 'plain', rest, score),
        compare_rows(f'harness-light − plain(init 없는 {len(rest)}개)', 'harness-light', 'plain', rest, score),
        compare_rows(f'harness-light − harness(init 없는 {len(rest)}개)', 'harness-light', 'harness', rest, score),
        compare_rows(f'harness − ralph(init 없는 {len(rest)}개)', 'harness', 'ralph', rest, score),
        compare_rows(f'harness − anthropic-ref(init 없는 {len(rest)}개)', 'harness', 'anthropic-ref', rest, score),
    ])

    # 비용
    def cost_tables(title, keep, results=None):
        by = defaultdict(list)
        for r in (results if results is not None else list(res.values())):
            if r['project'] in keep:
                by[r['condition']].append(r)
        print(f'## 비용 — {title}\n')
        print('| 조건 | 실행 | 평균 분 | 평균 요청 | 평균 출력 토큰 | 평균 캐시 읽기 | 통과 합 | 통과 하나당 출력 토큰 | 통과 하나당 분 |')
        print('|---|---|---|---|---|---|---|---|---|')
        for c in shown:
            rs = by[c]
            if not rs:
                continue
            n = len(rs)
            out = sum(r['output'] or 0 for r in rs)
            mins = sum(r['minutes'] for r in rs)
            passed = sum(r['passed'] for r in rs)
            print(f"| {c} | {n} | {mins / n:.1f} | "
                  f"{sum(r['requests'] or 0 for r in rs) / n:,.0f} | {out / n:,.0f} | "
                  f"{sum(r['cacheRead'] or 0 for r in rs) / n:,.0f} | {passed} | "
                  f"{(f'{out / passed:,.0f}' if passed else '—')} | {(f'{mins / passed:.2f}' if passed else '—')} |")
        print()
        print(f'## USD — {title}(표준 단가로 다시 계산, 구독이라 청구액이 아니다)\n')
        print('캐시 쓰기를 5분 TTL($5/M)로 본 값 ~ 1시간 TTL($8/M)로 본 값.\n')
        print('| 조건 | 실행 평균 USD | 합 USD | 통과 하나당 USD |')
        print('|---|---|---|---|')
        for c in shown:
            rs = by[c]
            if not rs:
                continue
            lo = sum(usd(r, 'cacheWrite5m') or 0 for r in rs)
            hi = sum(usd(r, 'cacheWrite1h') or 0 for r in rs)
            passed = sum(r['passed'] for r in rs)
            pp = f'{lo / passed:.2f} ~ {hi / passed:.2f}' if passed else '—'
            print(f'| {c} | {lo / len(rs):.2f} ~ {hi / len(rs):.2f} | {lo:.0f} ~ {hi:.0f} | {pp} |')
        print()

    cost_tables('9개 프로젝트 전체', set(projects))
    # 민감도 보기: init 프로젝트의 harness · harness-light 실행을 -t23 실행으로 바꾼 결과 묶음
    swapped = {(r['project'], r['condition'][:-4]) for r in res.values() if r['condition'].endswith('-t23')}
    sens_runs = [dict(r, condition=r['condition'][:-4]) if r['condition'].endswith('-t23') else r
                 for r in res.values() if (r['project'], r['condition']) not in swapped]
    if swapped:
        cost_tables('9개 프로젝트, init 네 프로젝트는 고친 판(민감도)', set(projects), sens_runs)
    cost_tables(f'init 없는 {len(rest)}개 프로젝트만', set(rest))
    print('## 실행별 — 점수 · 분 · 출력 토큰 · USD(5분 TTL 가정)\n')
    print('| 실행 | 프로젝트 | 조건 | 통과 | 공식식 | 분 | 상한 | 출력 토큰 | USD |')
    print('|---|---|---|---|---|---|---|---|---|')
    for run in sorted(res):
        r = res[run]
        print(f"| {run} | {r['project']} | {r['condition']} | {r['passed']} | {fmt(r.get('firstFail'))} | "
              f"{r['minutes']} | {'예' if r.get('killedAtCap') else ''} | {fmt(r.get('output'))} | "
              f"{fmt(usd(r, 'cacheWrite5m'))} |")

if __name__ == '__main__':
    if len(sys.argv) != 2:
        sys.exit('사용: python3 -I bench/analyze.py <실험 폴더>')
    main(sys.argv[1])
