#!/usr/bin/env bash
# bench/conditions/anthropic-ref-setup.sh <놓을 폴더> <목표 문장> <SPEC.md> — Anthropic 참고 구현을 고정 커밋에서 받아 최소로만 고친다.
#   출처: github.com/anthropics/claude-quickstarts autonomous-coding/ @ 9089c6a (2026-12-17).
#   고친 것 셋: (1) ANTHROPIC_API_KEY 확인 제거 — 구독 로그인으로 돈다(SDK 가 claude CLI 를 띄운다)
#               (2) claude_code_sdk → claude_agent_sdk 이름만 — 0.0.25 가 지금 CLI 의 rate_limit_event 를 몰라 첫 세션이 죽었다(실측)
#               (3) setting_sources=["project","local"] — 다른 조건의 --setting-sources 와 같게(등록 뒤 변경)
#   app_spec.txt = 목표 문장 + SPEC.md 원문. 나머지(프롬프트 · 보안 훅 · 샌드박스 · 퍼피티어 MCP · 루프)는 원본 그대로.
set -euo pipefail
dest="$1"; goal="$2"; spec="$3"
cache="$HOME/bench-study/vendor/claude-quickstarts"
if [[ ! -d "$cache/autonomous-coding" ]]; then
  git clone -q https://github.com/anthropics/claude-quickstarts "$cache" && git -C "$cache" checkout -q 9089c6a
fi
if [[ ! -x "$HOME/bench-study/ref-venv/bin/python" ]]; then
  uv venv -q "$HOME/bench-study/ref-venv" && uv pip install -q --python "$HOME/bench-study/ref-venv/bin/python" 'claude-agent-sdk==0.2.200'
fi
rm -rf "$dest"; cp -R "$cache/autonomous-coding" "$dest"
cd "$dest"
python3 - <<'PY'
import re
s = open('client.py').read()
s = re.sub(r'    api_key = os.environ.get\("ANTHROPIC_API_KEY"\)\n    if not api_key:\n        raise ValueError\(\n(?:.*\n){2}        \)\n', '    # bench: 구독 로그인 — API 키 확인만 뺐다\n', s, count=1)
s = s.replace('from claude_code_sdk import ClaudeCodeOptions, ClaudeSDKClient', 'from claude_agent_sdk import ClaudeAgentOptions as ClaudeCodeOptions, ClaudeSDKClient')
s = s.replace('from claude_code_sdk.types import HookMatcher', 'from claude_agent_sdk import HookMatcher')
# (3) 다른 조건과 같은 설정 범위 — SDK 0.2.200 은 기본으로 user 범위(전역 CLAUDE.md · 사용자 맥락)를 싣는다(파일럿에서 이 조건만 사용자 문서 규칙을 따름)
assert s.count('max_turns=1000,') == 1
s = s.replace('max_turns=1000,', 'max_turns=1000,\n            setting_sources=["project", "local"],', 1)
open('client.py', 'w').write(s)
a = open('agent.py').read().replace('from claude_code_sdk import ClaudeSDKClient', 'from claude_agent_sdk import ClaudeSDKClient')
open('agent.py', 'w').write(a)
d = open('autonomous_agent_demo.py').read()
d = re.sub(r'    if not os.environ.get\("ANTHROPIC_API_KEY"\):\n(?:        .*\n)+?        return\n', '', d, count=1)
open('autonomous_agent_demo.py', 'w').write(d)
for f in ('client.py', 'agent.py', 'autonomous_agent_demo.py'):
    assert 'claude_code_sdk' not in open(f).read(), f
assert 'ANTHROPIC_API_KEY environment variable not set' not in open('client.py').read()
PY
{ printf '%s\n\n' "$goal"; cat "$spec"; } > prompts/app_spec.txt
