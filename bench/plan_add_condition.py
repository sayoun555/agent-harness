# bench/plan_add_condition.py <계획 JSONL> <시드> <조건> <이 실행 뒤부터> → 조건 하나를 더한 계획 JSONL(표준 출력)
#   본 실험 중에 탐색 조건을 더할 때 쓴다(07-operations.md "탐색 조건 harness-light").
#   - 이미 돌았거나 도는 블록(<이 실행 뒤부터> 까지 나온 프로젝트)에는 그 실행 바로 뒤에, 블록 순서대로 붙인다.
#     왜: 끝난 블록의 다른 조건과 시간 · 판이 덜 벌어지고, 결과도 먼저 나온다.
#   - 남은 블록에는 블록 안 위치를 시드로 고른다(사전 등록의 블록 안 무작위와 같은 생각).
#   - 실행 id 는 기존 마지막 번호 다음부터 실행 순서대로. 기존 줄은 그대로 둔다(결과 · 실행 폴더가 id 로 묶여 있다).
import json, random, sys

path, seed, cond, after = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
rows = [json.loads(l) for l in open(path, encoding='utf-8') if l.strip()]
if any(r['condition'] == cond for r in rows):
    sys.exit(f'이미 {cond} 가 계획에 있다')
ids = [r['run'] for r in rows]
if after not in ids:
    sys.exit(f'계획에 {after} 가 없다')
cut = ids.index(after) + 1
blocks = []                      # 블록 순서(프로젝트가 처음 나온 차례)
for r in rows:
    if r['project'] not in blocks:
        blocks.append(r['project'])
done = [p for p in blocks if any(r['project'] == p for r in rows[:cut])]
rng = random.Random(seed)
n = max(int(i[1:]) for i in ids)
phase = rows[0].get('phase', 'main')

def new(p):
    global n
    n += 1
    return {'phase': phase, 'run': f'r{n:03d}', 'project': p, 'condition': cond, 'exploratory': True}

out = rows[:cut] + [new(p) for p in done]
for p in [b for b in blocks if b not in done]:
    block = [r for r in rows[cut:] if r['project'] == p]
    block.insert(rng.randrange(len(block) + 1), new(p))
    out += block
assert len(out) == len(rows) + len(blocks)
for r in out:
    print(json.dumps(r, ensure_ascii=False))
