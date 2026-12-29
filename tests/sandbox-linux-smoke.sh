#!/usr/bin/env bash
#
# sandbox-linux-smoke.sh — 맨 Linux 호스트(GitHub Actions ubuntu-latest)에서 샌드박스 루프의 바탕을 모델 없이 본다.
#   .github/workflows/sandbox-linux.yml 이 부른다. Docker 안 시험은 AppArmor 가 없어 보지 못한 것을 본다(연구 sandbox-mitigations S07).
#
#   0. 진단: 커널 · AppArmor 설정 · bubblewrap 용 AppArmor 프로필, 그리고 상태마다(그대로 / sysctl 끔 / bwrap 프로필 내림)
#      세 탐침이 되는지 — 바깥 bwrap 한 겹 · 그 안에서 user namespace 한 겹 더(seccomp 층이 하는 일) · sandbox-runtime.
#      첫 실행(0.3.32)에서 바깥 bwrap 은 됐는데 sandbox-runtime 의 seccomp 층이 "nested userns is capability-restricted" 로
#      실패했다 — sysctl 을 끈 뒤에도. 무엇이 그것을 푸는지 여기서 잰다(T35).
#   1. 하네스 사전 점검이 그 기계 상태를 알아보는가(lib/sandbox.sh:sandbox_bwrap_problem).
#   2. sandbox-runtime(Claude Code 샌드박스와 같은 bubblewrap 격리) 안에서 Chromium · WebKit 이 뜨고, 쓰기 · 통신은 막히는가.
#
# 필요: sudo(sysctl · apparmor_parser), node, bubblewrap · socat · ripgrep · jq. 판은 연구 때와 같게(srt 0.0.84, Playwright 1.66.1).
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SYSCTL=/proc/sys/kernel/apparmor_restrict_unprivileged_userns
FAIL=0
fail() { echo "✗ $*"; FAIL=1; }
ok() { echo "✓ $*"; }

lab="$(mktemp -d)"
( cd "$lab" && npm init -y >/dev/null && npm i --no-audit --no-fund @anthropic-ai/sandbox-runtime@0.0.84 @playwright/test@1.66.1 >/dev/null 2>&1 ) || fail "npm 설치 실패"
printf '{"network":{"allowedDomains":[],"deniedDomains":[]},"filesystem":{"denyRead":["~/.ssh"],"allowWrite":["%s","/tmp"],"denyWrite":[]}}\n' "$lab" > "$lab/deny.json"
srt() { ( cd "$lab" && timeout 120 node_modules/.bin/srt --settings deny.json -c "$1" 2>&1 ); }

# ── 0. 진단 ──
echo "== 진단"
echo "kernel $(uname -r) · $(bwrap --version) · apparmor_restrict_unprivileged_userns=$(cat "$SYSCTL" 2>/dev/null || echo 없음)"
echo "bwrap AppArmor 프로필 파일: $(ls /etc/apparmor.d 2>/dev/null | grep -iE 'bwrap|userns' | tr '\n' ' ')"
echo "올라간 프로필: $(sudo aa-status 2>/dev/null | grep -iE 'bwrap|unpriv' | sort -u | tr -s ' \n' ' ')"
probe() {
  local a b c
  a="$(bwrap --ro-bind / / --dev /dev --proc /proc --unshare-all true 2>&1 && echo ok)"
  b="$(bwrap --ro-bind / / --dev /dev --proc /proc --unshare-all -- unshare -Ur true 2>&1 && echo ok)"
  c="$(srt 'echo srt-ok')"
  printf '  %-28s bwrap: %-6s 안쪽 userns: %-6s srt: %s\n' "$1" "$(tail -c 60 <<<"$a" | tr '\n' ' ')" "$(tail -c 80 <<<"$b" | tr '\n' ' ')" "$(tail -c 120 <<<"$c" | tr '\n' ' ')"
}
before="$(cat "$SYSCTL" 2>/dev/null || echo 없음)"
probe "그대로"
[[ "$before" == 1 ]] && { sudo sysctl -qw kernel.apparmor_restrict_unprivileged_userns=0; probe "sysctl 0"; }
profile=""
for f in /etc/apparmor.d/bwrap-userns-restrict /etc/apparmor.d/bwrap; do [[ -f "$f" ]] && profile="$f" && break; done
if [[ -n "$profile" ]]; then
  sudo apparmor_parser -R "$profile" >/dev/null 2>&1 && probe "sysctl 0 + $(basename "$profile") 내림"
  [[ "$before" == 1 ]] && { sudo sysctl -qw kernel.apparmor_restrict_unprivileged_userns=1; probe "sysctl 1 + 프로필 내림"; sudo sysctl -qw kernel.apparmor_restrict_unprivileged_userns=0; }
fi

# ── 1. 사전 점검 — 지금 상태(위 진단의 마지막 상태)에서 sandbox-runtime 이 되는지와 같아야 한다 ──
proj="$(mktemp -d)"
( cd "$proj" && git init -q && bash "$ROOT/bin/harness" init --preset generic --no-git-hooks >/dev/null 2>&1 \
  && jq '.loop.headless.sandbox.enabled = true' .harness/project.json > x && mv x .harness/project.json )
problems() { ( cd "$proj" && bash "$ROOT/bin/harness" feature preflight --json 2>/dev/null | jq -r '[.problems[] | select(test("bubblewrap|샌드박스"))] | join(" / ")' ); }
check_preflight() {  # 이름
  local out srt_ok
  out="$(problems)"; srt_ok="$( [[ "$(srt 'echo srt-ok')" == *srt-ok* ]] && echo yes || echo no)"
  if [[ "$srt_ok" == yes && -z "$out" ]]; then ok "$1: 샌드박스가 되고 사전 점검도 지나간다"
  elif [[ "$srt_ok" == no && -n "$out" ]]; then ok "$1: 샌드박스가 안 되고 사전 점검이 멈춘다 — $out"
  else fail "$1: 샌드박스 $srt_ok 인데 사전 점검 [$out]"; fi
}
check_preflight "지금 상태"
[[ -n "$profile" ]] && { sudo apparmor_parser -r "$profile" >/dev/null 2>&1; [[ "$before" == 1 ]] && sudo sysctl -qw kernel.apparmor_restrict_unprivileged_userns=1; check_preflight "처음 상태로 되돌림"; }

# ── 2. sandbox-runtime 안의 브라우저 — 샌드박스가 되는 상태로 놓고 본다 ──
if [[ "$(srt 'echo srt-ok')" != *srt-ok* ]]; then
  sudo sysctl -qw kernel.apparmor_restrict_unprivileged_userns=0 2>/dev/null
  [[ -n "$profile" ]] && sudo apparmor_parser -R "$profile" >/dev/null 2>&1
fi
if [[ "$(srt 'echo srt-ok')" == *srt-ok* ]]; then
  ( cd "$lab" && npx playwright install --with-deps chromium webkit >/dev/null 2>&1 ) || fail "브라우저 설치 실패"
  cat > "$lab/launch.js" <<'JS'
const pw = require('playwright');
(async () => { const kind = process.argv[2]; try { const b = await pw[kind].launch({ timeout: 30000 });
  for (let i = 0; i < 2; i++) { const c = await b.newContext(); const p = await c.newPage(); await p.setContent(`<p>ok${i}</p>`); await p.textContent('p'); await c.close(); }
  await b.close(); console.log('RESULT=OK'); } catch (e) { console.log('RESULT=FAIL', String(e.message).split('\n').slice(0, 3).join(' | ')); } })();
JS
  for kind in chromium webkit; do
    # srt 는 안에서 TMPDIR 를 /tmp/claude 로 두고 만들지 않는다(S07 실험) — 먼저 만든다
    res="$(srt "mkdir -p \$TMPDIR && node launch.js $kind" | grep RESULT= | tail -n 1)"
    [[ "$res" == RESULT=OK ]] && ok "bubblewrap 안에서 $kind 브라우저가 뜬다(컨텍스트 둘)" || fail "$kind: ${res:-출력 없음}"
  done
  res="$(srt "touch $HOME/escape-probe; echo touch-exit=\$?" | tail -n 2 | tr '\n' ' ')"
  [[ ! -e "$HOME/escape-probe" && "$res" == *touch-exit=1* ]] && ok "홈 쓰기는 막힌다: $res" || { fail "홈 쓰기: [$res]"; rm -f "$HOME/escape-probe"; }
  res="$(srt "curl -sS -m 10 https://example.com -o /dev/null; echo curl-exit=\$?" | tail -n 2 | tr '\n' ' ')"
  [[ "$res" == *403* && "$res" != *curl-exit=0* ]] && ok "바깥 통신은 막힌다: $res" || fail "바깥 통신: [$res]"
else
  fail "어떤 상태에서도 sandbox-runtime 이 돌지 않아 브라우저를 보지 못했다"
fi

# 처음 상태로 되돌린다
[[ -n "$profile" ]] && sudo apparmor_parser -r "$profile" >/dev/null 2>&1
[[ "$before" == 1 ]] && sudo sysctl -qw kernel.apparmor_restrict_unprivileged_userns=1
rm -rf "$proj" "$lab"
exit "$FAIL"
