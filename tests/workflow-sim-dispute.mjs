// tests/workflow-sim-dispute.mjs — 인수 시험 이의(docs/design/acceptance-disputes.md)를 루프가 LLM 없이 처리하는지 본다.
//
//   node tests/workflow-sim-dispute.mjs
//
//   x  시험이 요구(x 는 2)와 다르다(3 을 본다). 구현자는 x = 2 로 만들고 이의 → 루프가 feature dispute(변경 보관, disputed)
//      → 다음 바퀴 처음에 시험 주인 → 시험을 2 로 고치고 settle fix(시험 파일만 커밋) → 같은 바퀴에 x 를 다시 골라
//      보관한 구현을 되살림 → 게이트 · 검증 · 기록 → passing
//   y  시험이 맞다(y 는 9). 구현자가 y = 1 로 만들고 이의 → 시험 주인이 지킴(settle uphold, 시도 +1)
//      → 다음 구현이 시험에 맞춰 y = 9 → passing
//   시험 주인의 지시에는 구현자의 이의 사유가 없다(D2).

import { execFileSync } from 'node:child_process'
import { readFileSync, writeFileSync, rmSync } from 'node:fs'
import { join } from 'node:path'
import assert from 'node:assert/strict'
import {
  makeProject, addFeature, loadWorkflow, fakeParallel, noBudget, runCommandNode, schemaKeys, mustRun, HARNESS,
  featureIdOf, followBootstrap, checklistVerdict, submitVerdict,
} from './sim-helpers.mjs'

const project = makeProject({ loop: { maxAttempts: 3, repeatLimit: 2 } })
writeFileSync(join(project, 'tests/x.test.sh'), 'grep -q "x = 3" src/x.js\n')
writeFileSync(join(project, 'tests/y.test.sh'), 'grep -q "y = 9" src/y.js\n')
addFeature(project, 'x', 'x 는 2 다', 'bash tests/x.test.sh')
addFeature(project, 'y', 'y 는 9 다', 'bash tests/y.test.sh')
mustRun(project, 'git add -A && git commit -qm init')

const REASON = { x: '요구는 x 가 2 인데 시험은 3 을 본다', y: '9 는 이상하다' }
const implementPrompts = {}
const ownerPrompts = {}
const implementCount = {}
const ownerTypes = new Set()

async function agent(prompt, opts = {}) {
  const keys = schemaKeys(opts)
  if (keys.includes('exitCode')) return runCommandNode(project, prompt)
  if (keys.includes('verdict')) {                          // 시험 주인
    const id = (prompt.match(/prompt test-owner ([\w-]+)/) || [])[1]
    ownerTypes.add(opts.agentType)
    ownerPrompts[id] = followBootstrap(project, prompt)
    if (id === 'x') {
      writeFileSync(join(project, 'tests/x.test.sh'), 'grep -q "x = 2" src/x.js\n')
      mustRun(project, `bash ${HARNESS} feature settle x --verdict fix --reason '요구 문장이 2 다'`)
      return { verdict: 'fix', reason: '요구 문장이 2 다', question: '' }
    }
    mustRun(project, `bash ${HARNESS} feature settle y --verdict uphold --reason 'y 를 9 로 두면 통과한다'`)
    return { verdict: 'uphold', reason: 'y 를 9 로 두면 통과한다', question: '' }
  }
  const id = featureIdOf(prompt)
  if (keys.includes('filesChanged')) {                     // 구현자
    const n = implementCount[id] = (implementCount[id] || 0) + 1
    implementPrompts[`${id}#${n}`] = followBootstrap(project, prompt)
    if (n === 1) {
      writeFileSync(join(project, `src/${id}.js`), `export const ${id} = ${id === 'x' ? 2 : 1};\n`)
      return { needsDecision: false, question: '', summary: id, filesChanged: [`src/${id}.js`], dispute: REASON[id] }
    }
    if (id === 'y') writeFileSync(join(project, 'src/y.js'), 'export const y = 9;\n')
    return { needsDecision: false, question: '', summary: id, filesChanged: [`src/${id}.js`], dispute: '' }
  }
  if (keys.includes('verdictWritten')) return submitVerdict(project, id, checklistVerdict(followBootstrap(project, prompt)))
  throw new Error(`알 수 없는 agent 호출: ${opts.label}`)
}

const git = (...args) => execFileSync('git', args, { cwd: project, encoding: 'utf8' }).trim()

try {
  const logs = []
  const run = await loadWorkflow({ agent, parallel: fakeParallel, phase: () => {}, log: (m) => logs.push(m), args: {}, budget: noBudget })
  const result = await run()

  const nodes = result.steps.map((s) => `${s.iteration}:${s.feature}:${s.node}:${s.result}`)
  assert.deepEqual(nodes, [
    '1:x:implement:disputed',
    '2:x:test-owner:settled-fix',
    '2:x:record:passing',
    '3:y:implement:disputed',
    '4:y:test-owner:settled-uphold',
    '4:y:record:passing',
  ])
  assert.equal(result.stopReason, 'all-done')
  assert.deepEqual(result.passing.sort(), ['x', 'y'])
  assert.deepEqual(result.disputed, [])

  // 시험 주인이 고친 시험만 따로 커밋됐다 — 구현은 그 뒤 기능 커밋에
  const commits = git('log', '--format=%s').split('\n')
  assert.ok(commits.includes('test(x): 시험 주인이 인수 시험을 고침 — 요구 문장이 2 다'), commits.join('\n'))
  const testCommit = git('log', '--format=%H', '--grep', '^test(x)')
  assert.equal(git('show', '--name-only', '--format=', testCommit), 'tests/x.test.sh')
  assert.equal(readFileSync(join(project, 'tests/y.test.sh'), 'utf8'), 'grep -q "y = 9" src/y.js\n', '지킨 시험은 그대로')

  // 시험 주인 지시: 요구 · 시험 파일 · 실패 출력은 있고, 구현자의 이의 사유는 없다(D2)
  assert.match(ownerPrompts.x, /인수 시험 파일: tests\/x\.test\.sh/)
  assert.match(ownerPrompts.x, /요구\(설명\): x 는 2 다/)
  assert.ok(!ownerPrompts.x.includes(REASON.x), '시험 주인에게 구현자의 이의 사유를 주면 안 된다')
  assert.ok(!ownerPrompts.y.includes(REASON.y))
  assert.deepEqual([...ownerTypes], [undefined], '플러그인이 꺼져 있으면 기본 에이전트')

  // 다시 구현할 때: 보관한 구현을 되살리고, 판정을 알린다. 지킨 시험은 시도를 하나 쓴다
  assert.match(implementPrompts['x#2'], /시험 이의 때 보관한 이 기능의 앞 시도/)
  assert.match(implementPrompts['x#2'], /\[인수 시험 이의의 판정[^\n]*\n- 시험 주인이 시험을 고쳤다: 요구 문장이 2 다 \(tests\/x\.test\.sh\)/)
  assert.match(implementPrompts['y#2'], /시험 주인이 시험을 지켰다 — 구현을 시험에 맞춘다: y 를 9 로 두면 통과한다/)
  assert.match(implementPrompts['y#2'], /\[직전 시도 실패[^\n]*\] 시험 주인이 시험을 지켰다/)
  // 구현 지시에 인수 시험 규칙이 있다(표준 모드: 결과의 dispute 칸)
  assert.match(implementPrompts['x#1'], /인수 시험\(acceptance 가 돌리는 시험 파일\)은 고치지 않는다/)
  assert.match(implementPrompts['x#1'], /dispute 에 어느 단언이 · 왜를 적어 돌려준다/)
  assert.ok(logs.some((l) => l.includes('x: 시험 주인 → settled-fix')), logs.join('\n'))

  console.log('✓ feature-loop 인수 시험 이의 시뮬레이션 통과')
  console.log('  ' + nodes.join('\n  '))
} finally {
  rmSync(project, { recursive: true, force: true })
}
