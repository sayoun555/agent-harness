#!/bin/bash
# 사용: setup-task.sh <짧은 이름> <instance_id> <python> <의존성 기준일> <numpy> <pandas> <pyarrow> <추가 조건...>
set -euo pipefail
root="${BENCH_LARGE:-/Users/Shared/bench-study/large}"
name=$1 iid=$2 py=$3 day=$4 np=$5 pd=$6 pa=$7; shift 7
t=$root/tasks/$name; mkdir -p "$t"; cd "$t"
python3 -I - "$root/data/swe-evo.json" "$iid" "$t" <<'P'
import json,sys
r=next(r for r in json.load(open(sys.argv[1])) if r['instance_id']==sys.argv[2])
t=sys.argv[3]
open(t+'/gold.patch','w').write(r['patch']); open(t+'/test.patch','w').write(r['test_patch'])
open(t+'/problem.txt','w').write(r['problem_statement']); open(t+'/base','w').write(r['base_commit'])
g=lambda k: json.loads(r[k]) if isinstance(r[k],str) else r[k]
json.dump({'f2p':g('FAIL_TO_PASS'),'p2p':g('PASS_TO_PASS')},open(t+'/tests.json','w'))
P
[ -d base-src ] || { mkdir base-src; git -C "$root/mirrors/dask.git" archive "$(cat base)" | tar x -C base-src; }
[ -x venv/bin/python ] || uv venv -q --python "$py" venv
export VIRTUAL_ENV=$t/venv
uv pip install -q --only-binary numcodecs --only-binary h5py --only-binary tables --only-binary mmh3 --only-binary numpy --only-binary pandas --only-binary pyarrow --only-binary scipy --only-binary scikit-learn --only-binary numba --only-binary llvmlite --only-binary lz4 --only-binary fastparquet --only-binary cramjam --only-binary blosc2 --only-binary xxhash --only-binary cytoolz --only-binary msgpack --only-binary psutil --only-binary sparse --only-binary aiohttp --only-binary cryptography --exclude-newer "$day" --exclude-newer-package numcodecs=2023-12-01 --exclude-newer-package h5py=2023-12-01 --exclude-newer-package tables=2024-12-01 --exclude-newer-package mmh3=2023-12-01 --exclude-newer-package psutil=2023-12-01 --exclude-newer-package lz4=2024-12-01 --exclude-newer-package blosc2=2024-12-01 --exclude-newer-package ndindex=2024-12-01 --exclude-newer-package xxhash=2024-12-01 --exclude-newer-package cytoolz=2023-12-01 "numpy==$np" "pandas==$pd" "pyarrow==$pa" "$@" \
  packaging pyyaml click cloudpickle partd fsspec importlib_metadata toolz pytest pytest-cov pytest-rerunfailures \
  pytest-timeout pytest-xdist moto mimesis flask fastparquet h5py tables zarr xarray jsonschema boto3 botocore \
  httpretty aiohttp s3fs cytoolz ipython lz4 numba psutil requests scikit-learn scipy sparse cachey graphviz xxhash mmh3 jinja2 \
  tblib tornado zict sortedcontainers locket msgpack urllib3 setuptools
uv pip freeze > freeze.txt; wc -l < freeze.txt
