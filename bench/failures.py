#!/usr/bin/env python3
"""bench/failures.py <보고서.json>... — 채점 보고서(GRADE_REPORT 로 남긴 Playwright JSON)에서 실패한 시험을 한 줄씩.

왜: grade.json 은 작업마다 통과 여부만 남긴다. 어떤 단언이 무엇을 받고 떨어졌는지 봐야 실패의 갈래(벤치마크 결함 ·
숨은 요구 · 하네스의 해석)를 나눌 수 있다(docs/research/harness-comparison/11-failure-reading.md).
줄 모양: 작업 :: 시험 이름 [상태] → 첫 오류 줄 · Locator 줄. 표준 라이브러리만 쓴다.
"""
import json
import re
import sys


def clean(text):
    return re.sub(r'\x1b\[[0-9;]*m', '', text or '')


def failures(suite):
    for spec in suite.get('specs', []):
        for test in spec.get('tests', []):
            if test.get('status') == 'expected':
                continue
            result = (test.get('results') or [{}])[-1]
            lines = [l.strip() for l in clean((result.get('error') or {}).get('message', '')).splitlines() if l.strip()]
            locator = next((l for l in lines if l.startswith('Locator')), '')
            task = suite.get('file', '').split('/')[-1].replace('.spec.js', '')
            yield f"{task} :: {spec['title']} [{test.get('status')}] → {(lines[0] if lines else '')[:100]} {locator[:80]}".rstrip()
    for child in suite.get('suites', []):
        yield from failures(child)


if __name__ == '__main__':
    for path in sys.argv[1:]:
        report = json.load(open(path))
        print(f'## {path}')
        for top in report.get('suites', []):
            for line in failures(top):
                print('  ' + line)
