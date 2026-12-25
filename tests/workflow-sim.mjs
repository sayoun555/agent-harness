// tests/workflow-sim.mjs — feature-loop 워크플로우의 그래프를 LLM 없이 검증한다.
//
//   node tests/workflow-sim.mjs
//
// agent() 만 가짜로 바꾼다. 하네스 명령(게이트·원장·커밋)은 임시 git 프로젝트에서 실제로 실행된다.
// 구현자·검증자는 기능별 시나리오대로 움직인다. 그래서 그래프의 모든 분기를 결정적으로 밟는다.
//
//   sub  1차 구현 누락 → 게이트 실패 → 2차에 구현 → 통과 → passing
//   div  구현 → 검증자 1차 반려 → 재구현 → 승인 → passing
//   pay   위험 파일(payment) → 커밋 대신 awaiting-approval, 변경은 harness/pay 에 보관
//   tail  pay 다음에 통과 → 그 커밋에 결제 코드가 섞이면 안 된다
//   cache 구현자가 설계 결정을 물음 → needs-decision
//   mul   acceptance 가 늘 실패 → 같은 실패 2회 → blocked

import { execFileSync, spawnSync } from 'node:child_process'
import { mkdtempSync, readFileSync, writeFileSync, appendFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, delimiter } from 'node:path'
import assert from 'node:assert/strict'

const TAIL_FIGMA = 'https://www.figma.com/design/abc?node-id=7-8'
const questions_cache = "Redis 와 메모리 캐시 중 무엇으로? ('it's' 따옴표 포함)"


// ── 임시 프로젝트 ──────────────────────────────────────────────────
// 가짜 claude: `claude mcp list` 에 Playwright 가 연결된 것처럼 답한다 (실제 MCP 설정은 건드리지 않음). /usage 는 공통 가짜 답
const FAKE_BIN = mkdtempSync(join(tmpdir(), 'fake-claude-'))
writeFileSync(join(FAKE_BIN, 'claude'),
  '#!/usr/bin/env bash\n' + FAKE_USAGE_ANSWER + '[[ "$1 $2" == "mcp list" ]] && printf "%s\\n" "playwright: npx -y @playwright/mcp@latest - ✔ Connected" "figma: npx -y figma-developer-mcp --stdio - ✔ Connected"\n',
  { mode: 0o755 })
const ENV = { ...process.env, PATH: `${FAKE_BIN}${delimiter}${process.env.PATH}` }

function sh(cwd, command) {
  return spawnSync('bash', ['-c', command], { cwd, encoding: 'utf8', env: ENV })
}

function makeProject() {
  const dir = mkdtempSync(join(tmpdir(), 'harness-sim-'))
  const run = (c) => { const r = sh(dir, c); if (r.status !== 0) throw new Error(`${c}\n${r.stderr}`) }
  run('git init -q && git config user.email t@e && git config user.name t')
  run('mkdir -p src tests && echo "export const add = (a, b) => a + b;" > src/math.js')
  writeFileSync(join(dir, 'tests/math.test.js'), 'test("adds", () => { expect(add(1, 2)).toBe(3) })\n')
  run(`bash ${HARNESS} init --preset generic --no-git-hooks 2>/dev/null`)
  const configPath = join(dir, '.harness/project.json')
  const config = JSON.parse(readFileSync(configPath, 'utf8'))
  Object.assign(config, {
    testGuard: { testCasePattern: '\\btest\\(', assertionPattern: '\\bexpect\\(', skipPattern: '\\btest\\.skip\\(' },
    loop: { maxAttempts: 3, repeatLimit: 2, effort: { implementer: 'medium' } },
    approval: { riskGlobs: ['*payment*'] },
    app: { startCommand: 'npm run dev' },
    mcp: { recommended: [{ name: 'playwright', detect: '(^|:)playwright$', purpose: '화면 확인',
      install: 'claude mcp add playwright -- npx -y @playwright/mcp@latest',
      reviewHint: 'Playwright MCP 로 화면을 확인한다. 먼저 {startCommand}' }] },
  })
  writeFileSync(configPath, JSON.stringify(config, null, 2))
  const add = (id, desc, acceptance, extra = '') => run(`bash ${HARNESS} feature add --id ${id} --desc '${desc}' --acceptance '${acceptance}' ${extra} 2>/dev/null`)
  add('sub', '빼기', 'grep -q "const sub" src/math.js', '--design docs/design/calc.md')
  add('div', '나누기', 'test -f src/div.js')
  add('pay', '결제', 'test -f src/payment.js')
  add('tail', '꼬리', 'test -f src/tail.js', `--figma '${TAIL_FIGMA}'`)
  add('cache', '캐싱', 'true')
  add('mul', '곱하기', 'false')
  run('git add -A && git commit -qm init')
  return dir
}

// ── 가짜 agent(): 시나리오 ─────────────────────────────────────────
function makeFakeAgent(project) {
  const calls = { implement: {}, review: {}, reviewPrompts: [], implementPrompts: {}, agentTypes: { runner: new Set(), implement: new Set(), review: new Set() },
    efforts: { runner: new Set(), implement: new Set(), review: new Set() } }
  const bump = (kind, id) => (calls[kind][id] = (calls[kind][id] || 0) + 1)

  const implement = {
    sub: (n) => { if (n >= 2) appendFileSync(join(project, 'src/math.js'), 'export const sub = (a, b) => a - b;\n') },
    div: () => writeFileSync(join(project, 'src/div.js'), 'export const div = (a, b) => a / b;\n'),
    pay: () => writeFileSync(join(project, 'src/payment.js'), 'export const pay = () => true;\n'),
    tail: () => writeFileSync(join(project, 'src/tail.js'), 'export const tail = 1;\n'),
    mul: () => {},
  }
  const questions = { cache: "Redis 와 메모리 캐시 중 무엇으로? ('it's' 따옴표 포함)" }
  const review = { div: (n) => n >= 2 }

  fakeAgent.calls = calls
  return fakeAgent
  async function fakeAgent(prompt, opts = {}) {
    const props = Object.keys((opts.schema && opts.schema.properties) || {})
    if (props.includes('exitCode')) {                       // 결정론 노드: 명령 실제 실행
      if (!prompt.includes('feature preflight')) calls.agentTypes.runner.add(opts.agentType)
      calls.efforts.runner.add(opts.effort)
      const command = prompt.trim().split('\n').pop().replace(/^\.harness\/bin\/harness/, `bash ${HARNESS}`)
      const r = sh(project, command)
      return { exitCode: r.status, stdout: r.stdout }
    }
    const id = featureIdOf(prompt)
    if (props.includes('filesChanged')) {                   // 구현 노드
      calls.implementPrompts[id] = followBootstrap(project, prompt)
      calls.agentTypes.implement.add(opts.agentType)
      calls.efforts.implement.add(opts.effort)
      bump('implement', id)
      if (questions[id]) return { needsDecision: true, question: questions[id], summary: '', filesChanged: [] }
      implement[id](calls.implement[id])
      return { needsDecision: false, question: '', summary: `sim ${id}`, filesChanged: [] }
    }
    if (props.includes('verdictWritten')) {                 // 검증 노드: 대조표를 파일로
      calls.reviewPrompts.push(prompt)
      calls.agentTypes.review.add(opts.agentType)
      calls.efforts.review.add(opts.effort)
      const n = bump('review', id)
      const approved = review[id] ? review[id](n) : true
      const reviewText = followBootstrap(project, prompt)
      return submitVerdict(project, id, checklistVerdict(reviewText, approved ? {} : { Q7: { where: 'src/div.js:1', note: "과설계 — 'it's' 따옴표도 안전해야 한다" } }))
    }
    throw new Error(`알 수 없는 agent 호출: ${opts.label}`)
  }
}

// ── 워크플로우 로드 ────────────────────────────────────────────────
import { loadWorkflow, fakeParallel, featureIdOf, followBootstrap, checklistVerdict, submitVerdict, HARNESS, FAKE_USAGE_ANSWER } from './sim-helpers.mjs'


// ── 실행 · 단언 ────────────────────────────────────────────────────
const project = makeProject()
try {
  const logs = []
  const fakeAgent = makeFakeAgent(project)
  const run = await loadWorkflow({
    agent: fakeAgent,
    parallel: fakeParallel,
    phase: () => {},
    log: (m) => logs.push(m),
    args: { maxIterations: 20 },
    budget: { total: null, spent: () => 0, remaining: () => Infinity },
  })
  const result = await run()

  // 승인 대기(pay) · 막힘(mul) · 판단 대기(cache)가 남았다 — 고를 기능이 없어도 완료가 아니다(0.3.25 전에는 all-done)
  assert.equal(result.stopReason, 'needs-human')
  assert.deepEqual(result.passing.sort(), ['div', 'sub', 'tail'])
  assert.deepEqual(result.awaitingApproval.map((f) => f.id), ['pay'])
  assert.deepEqual(result.blocked.map((f) => f.id), ['mul'])
  assert.deepEqual(result.needsDecision.map(({ id, question }) => ({ id, question })), [{ id: 'cache', question: questions_cache }])
  assert.match(result.needsDecision[0].askedAt.head, /^[0-9a-f]{7,}$/, '질문이 나온 커밋을 함께 돌려준다(낡은 질문 판단용)')
  assert.deepEqual(result.interrupted, [])
  assert.deepEqual(result.auditRegressions, [])

  const nodes = result.steps.map((s) => `${s.feature}:${s.node}:${s.result}`)
  assert.deepEqual(nodes, [
    'sub:gate:pending',              // 1차 구현 누락
    'sub:record:passing',            // 실패 사유를 받고 2차에 통과
    'div:review:pending',            // 검증자 반려
    'div:record:passing',            // 반려 사유를 받고 통과
    'pay:record:awaiting-approval',  // 위험 파일 → 사람 승인
    'tail:record:passing',           // 보관 덕분에 결제 코드 없이 커밋
    'cache:implement:needs-decision',// 추측 대신 질문
    'mul:gate:pending',
    'mul:gate:blocked',              // 같은 실패 2회 → 막힘
  ])

  const commits = execFileSync('git', ['log', '--format=%s'], { cwd: project, encoding: 'utf8' }).trim().split('\n')
  // 판단 대기(cache) · 막힘(mul) 으로 바뀐 원장은 루프 끝에 원장만 커밋된다(현장 보고 H8)
  assert.deepEqual(commits, ['chore(harness): 원장 — 루프 종료(needs-human)', 'feat(tail): 꼬리', 'feat(div): 나누기', 'feat(sub): 빼기', 'init'])
  const ledgerCommit = execFileSync('git', ['show', '--name-only', '--format=', 'HEAD'], { cwd: project, encoding: 'utf8' }).trim()
  assert.equal(ledgerCommit, '.harness/features.json')
  const tailFiles = execFileSync('git', ['show', '--name-only', '--format=', 'HEAD~1'], { cwd: project, encoding: 'utf8' })
  assert.ok(!tailFiles.includes('payment'), `꼬리 커밋에 결제 코드가 섞였다:\n${tailFiles}`)
  const parked = execFileSync('git', ['show', 'harness/pay:src/payment.js'], { cwd: project, encoding: 'utf8' })
  assert.match(parked, /export const pay/)
  const trace = readFileSync(join(project, '.harness/trace.jsonl'), 'utf8').trim().split('\n').map((l) => JSON.parse(l))
  assert.equal(trace.filter((t) => t.event === 'verify').length, 8)
  assert.equal(trace.find((t) => t.event === 'ask').question, questions_cache)
  // 작은따옴표가 든 LLM 반려 사유가 셸을 거쳐 그대로 기록돼야 한다 (명령 주입 방지 확인)
  const reviews = trace.filter((t) => t.event === 'review')
  assert.equal(reviews.find((t) => t.result === 'reject').reason, "Q7 src/div.js:1 — 과설계 — 'it's' 따옴표도 안전해야 한다")
  assert.equal(reviews.filter((t) => t.result === 'approve').length, 4, '승인도 원장 기록으로 남는다 (sub, div, pay, tail)')

  // 설계에서 온 기능은 구현자에게 설계 문서가 전달되고, 아닌 기능에는 없다
  assert.match(fakeAgent.calls.implementPrompts.sub, /설계 문서: docs\/design\/calc\.md/)
  assert.doesNotMatch(fakeAgent.calls.implementPrompts.div, /설계 문서:/)

  // 연결된 MCP 는 검증자 지시로 붙고, 설치 제안은 비어야 한다
  assert.ok(fakeAgent.calls.reviewPrompts.length > 0)
  for (const p of fakeAgent.calls.reviewPrompts) {
    assert.match(p, /\[런타임 확인 — 연결된 MCP\]/)
    assert.match(p, /Playwright MCP 로 화면을 확인한다\. 먼저 npm run dev/)
  }
  assert.deepEqual(result.mcpSuggestions, [])

  // 플러그인이 이 프로젝트에서 켜져 있으면 하네스 전용 에이전트를 쓴다.
  // 검증자는 MCP 로 화면을 봐야 해서(위 지시) 그 MCP(Playwright)만 가진 화면 확인 검증자로 띄운다 — 켜진 MCP 를 모두 물려받는 기본 에이전트가 아니다
  const types = fakeAgent.calls.agentTypes
  assert.deepEqual([...types.runner], ['agent-harness:harness-runner'])
  // Figma 화면이 붙은 tail 은 Figma MCP 를 가진 정의로, 나머지는 가벼운 정의로 구현한다
  assert.deepEqual([...types.implement], ['agent-harness:harness-implementer', 'agent-harness:harness-figma-implementer'])
  assert.match(fakeAgent.calls.implementPrompts.tail, /\[화면 기준 — Figma\] https:\/\/www\.figma\.com\/design\/abc\?node-id=7-8/)
  // Figma 화면이면서 화면 확인 지시도 붙은 tail 은 두 MCP 를 다 가진 정의가 없어 기본 에이전트(undefined)로
  assert.deepEqual([...types.review].sort(), ['agent-harness:harness-browser-reviewer', undefined])

  // loop.effort 에 정한 역할만 그 값으로 띄우고, 정하지 않은 검증자는 세션 값(옵션 없음)을 따른다
  const efforts = fakeAgent.calls.efforts
  assert.deepEqual([...efforts.implement], ['medium'])
  assert.deepEqual([...efforts.review], [undefined])
  assert.deepEqual([...efforts.runner], ['low'])
  assert.match(readFileSync(join(project, '.harness/runs/report.md'), 'utf8'), /\(추론 노력: 구현 medium · 검증 세션 값\)/)

  console.log('✓ feature-loop 그래프 시뮬레이션 통과')
  console.log('  ' + nodes.join('\n  '))
} finally {
  rmSync(project, { recursive: true, force: true })
}

// ── 워크스페이스: MCP 지시는 그 MCP 를 권한 워크스페이스의 기능에만 ──────────
//   web(nextjs) 이 Playwright 를 권한다. web 기능의 검증자는 "cd web && npm run dev" 로 띄우라는 지시를 받고(기본 에이전트),
//   server 기능의 검증자는 지시 없이 가벼운 전용 정의로 뜬다.
function makeWorkspaceProject() {
  const dir = mkdtempSync(join(tmpdir(), 'harness-sim-ws-'))
  const run = (c) => { const r = sh(dir, c); if (r.status !== 0) throw new Error(`${c}\n${r.stderr}`) }
  run('git init -q && git config user.email t@e && git config user.name t')
  run('mkdir -p src tests web/src/app server/src && echo "export const add = (a, b) => a + b;" > src/math.js')
  writeFileSync(join(dir, 'tests/math.test.js'), 'test("adds", () => { expect(add(1, 2)).toBe(3) })\n')
  writeFileSync(join(dir, 'web/src/app/page.tsx'), 'export default function Page() { return null }\n')
  writeFileSync(join(dir, 'server/src/Main.kt'), 'fun main() {}\n')
  run(`bash ${HARNESS} init --preset generic --no-git-hooks 2>/dev/null`)
  const configPath = join(dir, '.harness/project.json')
  const config = JSON.parse(readFileSync(configPath, 'utf8'))
  Object.assign(config, {
    testGuard: { testCasePattern: '\\btest\\(', assertionPattern: '\\bexpect\\(', skipPattern: '\\btest\\.skip\\(' },
    loop: { maxAttempts: 3, repeatLimit: 2 },
    workspaces: [
      { name: 'server', dir: 'server', preset: 'generic', overrides: { source: { extensions: ['kt'] } } },
      { name: 'web', dir: 'web', preset: 'nextjs', overrides: { build: { compileCommand: 'test -d src' } } },
    ],
  })
  writeFileSync(configPath, JSON.stringify(config, null, 2))
  const add = (id, desc, acceptance, extra) => run(`bash ${HARNESS} feature add --id ${id} --desc '${desc}' --acceptance '${acceptance}' ${extra} 2>/dev/null`)
  add('ui', '화면', 'test -f web/src/app/new.tsx', '--workspaces web')
  add('api', 'API', 'test -f server/src/Api.kt', '--workspaces server')
  add('tweak', '선언 없이 웹을 고침', 'test -f web/src/app/tweak.tsx', '')
  run('git add -A && git commit -qm init')
  return dir
}

const wsProject = makeWorkspaceProject()
try {
  const reviewPrompts = {}
  const reviewerTypes = {}
  const writes = {
    ui: () => writeFileSync(join(wsProject, 'web/src/app/new.tsx'), 'export const New = () => null\n'),
    api: () => writeFileSync(join(wsProject, 'server/src/Api.kt'), 'fun api() = 1\n'),
    tweak: () => writeFileSync(join(wsProject, 'web/src/app/tweak.tsx'), 'export const Tweak = () => null\n'),
  }
  const run = await loadWorkflow({
    agent: async (prompt, opts = {}) => {
      const props = Object.keys((opts.schema && opts.schema.properties) || {})
      if (props.includes('exitCode')) {
        const r = sh(wsProject, prompt.trim().split('\n').pop().replace(/^\.harness\/bin\/harness/, `bash ${HARNESS}`))
        return { exitCode: r.status, stdout: r.stdout }
      }
      const id = featureIdOf(prompt)
      if (props.includes('filesChanged')) {
        followBootstrap(wsProject, prompt)
        writes[id]()
        return { needsDecision: false, question: '', summary: `sim ${id}`, filesChanged: [] }
      }
      reviewPrompts[id] = prompt
      reviewerTypes[id] = opts.agentType
      return submitVerdict(wsProject, id, checklistVerdict(followBootstrap(wsProject, prompt)))
    },
    parallel: fakeParallel,
    phase: () => {},
    log: () => {},
    args: { maxIterations: 10 },
    budget: { total: null, spent: () => 0, remaining: () => Infinity },
  })
  const result = await run()
  assert.equal(result.stopReason, 'all-done')
  assert.deepEqual(result.passing.sort(), ['api', 'tweak', 'ui'])
  assert.match(reviewPrompts.ui, /\[런타임 확인 — 연결된 MCP\]/)
  assert.match(reviewPrompts.ui, /먼저 백그라운드로 띄운다: cd web && npm run dev/)
  assert.doesNotMatch(reviewPrompts.api, /런타임 확인/, 'server 기능에는 Playwright 지시를 붙이지 않는다')
  assert.equal(reviewerTypes.ui, 'agent-harness:harness-browser-reviewer', 'MCP 로 화면을 볼 검증자는 그 MCP 만 가진 정의')
  assert.equal(reviewerTypes.api, 'agent-harness:harness-reviewer', '지시가 없는 검증자는 가벼운 전용 정의')
  assert.match(reviewPrompts.tweak, /cd web && npm run dev/, '선언하지 않고 web 을 바꾼 기능도 web 의 MCP 지시를 받는다')
  console.log('✓ 워크스페이스: MCP 지시는 그 워크스페이스의 기능에만')
} finally {
  rmSync(wsProject, { recursive: true, force: true })
  rmSync(FAKE_BIN, { recursive: true, force: true })
}
