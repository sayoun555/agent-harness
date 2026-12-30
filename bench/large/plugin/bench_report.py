# 시험마다 결과를 한 줄씩 적는 pytest 플러그인. 화면 글을 해석하지 않으려고 쓴다(-rA 글은 이름에 공백이 있으면 깨진다).
import json, os
R = {}
def pytest_runtest_logreport(report):
    o = R.get(report.nodeid)
    if report.when == "call" or report.outcome != "passed":
        if report.outcome == "failed" or o is None:
            R[report.nodeid] = "xfail" if hasattr(report, "wasxfail") and report.outcome == "skipped" else report.outcome
def pytest_sessionfinish(session):
    if os.environ.get("PYTEST_XDIST_WORKER"): return
    json.dump(R, open(os.environ["BENCH_REPORT"], "w"))
