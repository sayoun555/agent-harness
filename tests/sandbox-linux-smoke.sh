#!/usr/bin/env bash
#
# sandbox-linux-smoke.sh — 맨 Linux 호스트(GitHub Actions ubuntu-latest)에서 샌드박스 루프의 바탕을 모델 없이 본다.
#   .github/workflows/sandbox-linux.yml 이 부른다. Docker 안 시험은 AppArmor 가 없어 보지 못한 것을 본다(연구 sandbox-mitigations S07).
#
#   1. 하네스 사전 점검: AppArmor 의 user namespace 제한이 켜져 있으면 "bubblewrap 이 돌지 못한다 — AppArmor …" 로 멈추고,
#      끄면 지나가는가(lib/sandbox.sh:sandbox_bwrap_problem).
#   2. sandbox-runtime(Claude Code 샌드박스와 같은 bubblewrap 격리) 안에서 Chromium · WebKit 이 뜨고, 쓰기 · 통신은 막히는가.
#
# 필요: sudo(sysctl), node, bubblewrap · socat · ripgrep · jq. 판은 연구 때와 같게 고정한다(srt 0.0.84, Playwright 1.66.1).
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SYSCTL=/proc/sys/kernel/apparmor_restrict_unprivileged_userns
FAIL=0
fail() { echo "✗ $*"; FAIL=1; }
ok() { echo "✓ $*"; }

# ── 1. 사전 점검 ──
proj="$(mktemp -d)"
( cd "$proj" && git init -q && bash "$ROOT/bin/harness" init --preset generic --no-git-hooks >/dev/null 2>&1 \
  && jq '.loop.headless.sandbox.enabled = true' .harness/project.json > x && mv x .harness/project.json )
problems() { ( cd "$proj" && bash "$ROOT/bin/harness" feature preflight --json 2>/dev/null | jq -r '[.problems[] | select(test("bubblewrap|샌드박스"))] | join(" / ")' ); }
before="$(cat "$SYSCTL" 2>/dev/null || echo 없음)"
echo "apparmor_restrict_unprivileged_userns=$before"
if [[ "$before" == 1 ]]; then
  out="$(problems)"
  [[ "$out" == *"AppArmor 가 권한 없는 user namespace 를 막는다"* ]] && ok "제한이 켜져 있으면 사전 점검이 멈춘다: $out" || fail "제한이 켜져 있는데 사전 점검이 알리지 않았다: [$out]"
  sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0 >/dev/null
fi
out="$(problems)"
[[ -z "$out" ]] && ok "제한을 끄면 사전 점검을 지나간다" || fail "제한을 껐는데 문제가 남았다: [$out]"

# ── 2. sandbox-runtime 안의 브라우저 ──
lab="$(mktemp -d)"
cd "$lab" || exit 1
npm init -y >/dev/null && npm i --no-audit --no-fund @anthropic-ai/sandbox-runtime@0.0.84 @playwright/test@1.66.1 >/dev/null 2>&1 || fail "npm 설치 실패"
npx playwright install --with-deps chromium webkit >/dev/null 2>&1 || fail "브라우저 설치 실패"
cat > launch.js <<'JS'
const pw = require('playwright');
(async () => { const kind = process.argv[2]; try { const b = await pw[kind].launch({ timeout: 30000 });
  for (let i = 0; i < 2; i++) { const c = await b.newContext(); const p = await c.newPage(); await p.setContent(`<p>ok${i}</p>`); await p.textContent('p'); await c.close(); }
  await b.close(); console.log('RESULT=OK'); } catch (e) { console.log('RESULT=FAIL', String(e.message).split('\n').slice(0, 3).join(' | ')); } })();
JS
printf '{"network":{"allowedDomains":[],"deniedDomains":[]},"filesystem":{"denyRead":["~/.ssh"],"allowWrite":["%s","/tmp"],"denyWrite":[]}}\n' "$lab" > deny.json
for kind in chromium webkit; do
  # srt 는 안에서 TMPDIR 를 /tmp/claude 로 두고 만들지 않는다(S07 실험) — 먼저 만든다
  res="$(timeout 120 node_modules/.bin/srt --settings deny.json -c "mkdir -p \$TMPDIR && node launch.js $kind" 2>&1 | grep RESULT= | tail -n 1)"
  [[ "$res" == RESULT=OK ]] && ok "bubblewrap 안에서 $kind 브라우저가 뜬다(컨텍스트 둘)" || fail "$kind: ${res:-출력 없음}"
done
res="$(node_modules/.bin/srt --settings deny.json -c "touch $HOME/escape-probe" 2>&1 | tail -n 1)"
[[ ! -e "$HOME/escape-probe" ]] && ok "홈 쓰기는 막힌다: $res" || { fail "홈에 썼다"; rm -f "$HOME/escape-probe"; }
res="$(node_modules/.bin/srt --settings deny.json -c "curl -sS -m 10 https://example.com -o /dev/null" 2>&1 | tail -n 1)"
[[ "$res" == *403* || "$res" == *"Could not"* || "$res" == *"Failed"* ]] && ok "바깥 통신은 막힌다: $res" || fail "바깥 통신: [$res]"

[[ "$before" == 1 ]] && sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=1 >/dev/null
rm -rf "$proj" "$lab"
exit "$FAIL"
