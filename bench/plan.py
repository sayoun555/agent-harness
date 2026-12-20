# bench/plan.py <시드> <단계 이름> <프로젝트…> → 실행 순서 JSONL(한 줄에 한 실행)
#   사전 등록: 프로젝트 순서와 프로젝트마다 조건 순서를 시드로 섞는다(블록 무작위). 실행 id 는 r001… — 조건 이름이 경로에 드러나지 않게.
import json, random, sys
seed, phase, projects = int(sys.argv[1]), sys.argv[2], sys.argv[3:]
rng = random.Random(seed)
conds = ['plain', 'ralph', 'anthropic-ref', 'harness']
order = projects[:]; rng.shuffle(order)
n = 0
for p in order:
    cs = conds[:]; rng.shuffle(cs)
    for c in cs:
        n += 1
        print(json.dumps({'phase': phase, 'run': f'r{n:03d}', 'project': p, 'condition': c}))
