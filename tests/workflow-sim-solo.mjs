// tests/workflow-sim-solo.mjs — 단독 모드(loop.mode: solo)를 LLM 없이 검증한다(docs/design/solo-mode.md).
//
//   node tests/workflow-sim-solo.mjs
//
// 가짜 단독 구현자는 실제 에이전트처럼 세션 지시(prompt solo)를 받아, 그 순서(tick → next → start → 구현 → record)를 하네스 명령으로 실제로 돈다.
//
// 실행 1  기능 3개 · soloBatch 2 → 단독 구현자 2번(a·b, c), 기능마다 검증자를 띄우지 않고 끝에 묶음 검증 하나.
//         c 는 첫 기록이 게이트에서 떨어지고 고친 뒤 통과한다(구현자 안에서 다시 기록). b 는 사람 대신 정한 것(assume)을 남긴다
//         → 결과 assumed · 보고서 "대신 정한 것 — 참고"(사람이 할 일 밖) · 상태 줄 "대신 정함 1". 기능 지시는 기준 버전이 같으면 기준 본문을 싣지 않는다.
// 실행 2  묶음 안에서 사람이 멈춤을 요청했다(loop stop) → 구현자가 tick 에서 보고 끝낸다 → 루프는 stopped 로 끝난다
// 실행 3  구현자가 원장을 하나도 바꾸지 못했다 → 같은 묶음을 되풀이하지 않고 stuck(no-progress)으로 멈춘다
// 실행 4  묶음은 첫 기능과 같은 종류끼리만(context-budget R7) — a · b(일반) · c(Figma) · d(일반), 묶음 5 → (a, b) · (c) · (d).
//         예전에는 원장 순서대로 섞어 a ~ d 를 한 묶음에, 남은 기능 하나라도 Figma 면 Figma 구현자로 띄웠다
// 실행 5  묶음 검증을 문맥 예산으로 나눈다(context-budget R4) — 지난 실행의 검증자가 기능당 100K 를 썼고 예산이 150K 면
//         검토 전 기능 셋을 하나씩 셋으로 나눠 검증자를 차례로 띄우고, 제출도 그 기능만 한다

import { writeFileSync, readFileSync, rmSync } from 'node:fs'
import { join } from 'node:path'
import assert from 'node:assert/strict'
import {
  makeProject, addFeature, loadWorkflow, fakeParallel, noBudget, runCommandNode, schemaKeys, mustRun, HARNESS,
  followBootstrap, checklistVerdict, submitVerdict, sh,
} from './sim-helpers.mjs'

const SOLO = { loop: { maxAttempts: 3, repeatLimit: 2, autoCommit: false, mode: 'solo', soloBatch: 2 } }
const harness = (dir, args) => mustRun(dir, `bash ${HARNESS} ${args}`)
const ledgerOf = (dir) => JSON.parse(harness(dir, 'feature list --json'))

// 세션 지시의 순서를 그대로 돈다. hooks: { beforeRecord(id, attempt), afterStart(id, text) } — 기능마다 다르게 굴 때
function soloImplementer(project, hooks = {}) {
  return (prompt) => {
    const session = followBootstrap(project, prompt)
    const limit = Number((prompt.match(/--limit (\d+)/) || [])[1])
    const seen = (session.match(/--criteria-seen ([0-9a-f]+)/) || [])[1]
    assert.ok(seen, '세션 지시가 기준 버전을 준다')
    let done = 0
    while (done < limit) {
      const tick = JSON.parse(harness(project, 'loop tick --json'))
      if (tick.stopRequested || tick.stop) return { stopped: true, stopRequested: Boolean(tick.stopRequested), summary: `${done}개 하고 멈춤` }
      // 세션 지시가 준 고르기 명령을 그대로 — 같은 종류끼리만 고르는 --like 가 붙어 있어야 한다(context-budget R7)
      const pick = (session.match(/`\.harness\/bin\/harness (feature next --json --fields id[^`]*)`/) || [])[1]
      assert.match(pick || '', /--like \S+/, '세션 지시의 고르기가 같은 종류로 묶는다')
      const next = JSON.parse(harness(project, pick))
      if (!next.id) break
      const text = harness(project, `feature start ${next.id} --mode solo --criteria-seen ${seen}`)
      if (hooks.afterStart) hooks.afterStart(next.id, text)
      for (let attempt = 1; attempt <= 3; attempt++) {
        if (hooks.beforeRecord) hooks.beforeRecord(next.id, attempt)
        else writeFileSync(join(project, `src/${next.id}.js`), `export const ${next.id} = 1;\n`)
        const r = sh(project, `bash ${HARNESS} feature record ${next.id} --files src/${next.id}.js --json`)
        const out = JSON.parse(r.stdout.trim().split('\n').pop())
        if (out.result === 'passing' || out.status === 'blocked') break
      }
      done++
    }
    return { stopped: false, stopRequested: false, summary: `${done}개` }
  }
}

function batchReviewer(project) {
  return (prompt) => {
    const text = followBootstrap(project, prompt)
    const saved = []
    for (const part of text.split(/^# 기능 /m).slice(1)) {
      const id = part.split('\n')[0].trim()
      submitVerdict(project, id, checklistVerdict(part))
      saved.push(id)
    }
    return { saved, summary: `${saved.length}개` }
  }
}

async function runWith(project, { implement, review }, logs = []) {
  const kinds = { solo: 0, batch: 0, runner: 0, perFeature: 0 }
  async function agent(prompt, opts = {}) {
    const keys = schemaKeys(opts)
    if (keys.includes('exitCode')) { kinds.runner++; return runCommandNode(project, prompt) }
    if (keys.includes('stopRequested')) { kinds.solo++; return implement(prompt) }
    if (keys.includes('saved')) { kinds.batch++; return review(prompt) }
    kinds.perFeature++
    throw new Error(`단독 모드에서 기능마다 구현자 · 검증자를 띄우면 안 된다: ${opts.label}`)
  }
  const run = await loadWorkflow({ agent, parallel: fakeParallel, phase: () => {}, log: (m) => logs.push(m), args: {}, budget: noBudget })
  return { result: await run(), kinds }
}

// ── 실행 1 ─────────────────────────────────────────────────────────
async function runSoloNormal() {
  const project = makeProject(SOLO)
  for (const id of ['a', 'b', 'c']) addFeature(project, id, id, `test -f src/${id}.js`)
  const starts = []
  const implement = soloImplementer(project, {
    afterStart(id, text) {
      starts.push(id)
      assert.match(text, new RegExp(`\\[기능 ${id} · 시도 1 · 단독 구현\\]`))
      assert.match(text, /품질 기준: 세션 지시의 기준\(버전 [0-9a-f]+\)과 같다/, '기준 버전이 같으면 기준 본문을 다시 싣지 않는다')
      assert.doesNotMatch(text, /# 품질 기준/)
      if (id === 'b') harness(project, `feature assume b --question '목록을 어떻게 정렬할까' --choice '만든 순서' --why '요구에 정렬이 없다 · 이름순은 버림'`)
    },
    beforeRecord(id, attempt) {
      if (id === 'c' && attempt === 1) return   // 첫 기록은 파일 없이 — 게이트에서 떨어진다
      writeFileSync(join(project, `src/${id}.js`), `export const ${id} = 1;\n`)
    },
  })
  try {
    const session = harness(project, 'prompt solo --limit 2')
    assert.match(session, /\[단독 구현자\] 이 저장소의 남은 기능을 최대 2개까지/)
    assert.match(session, /loop tick --json/)
    assert.match(session, /feature record <id> --files 바꾼파일,바꾼파일 --json/, '커밋 없이 운용하면 범위를 함께 넘긴다')
    assert.match(session, /판단 — 사람 대신 정하고 남긴다/)
    assert.match(session, /feature assume <id> --question/)
    assert.match(session, /# 품질 기준 \(검증 대조표 항목 · 기준 버전/)
    const logs = []
    const { result, kinds } = await runWith(project, { implement, review: batchReviewer(project) }, logs)
    assert.equal(result.mode, "solo", JSON.stringify(result))
    assert.equal(result.stopReason, 'all-done', logs.join(' | '))
    assert.deepEqual(starts, ['a', 'b', 'c'])
    assert.equal(kinds.solo, 2, '기능 3개 · 묶음 2 → 단독 구현자 2번')
    assert.equal(kinds.batch, 1, '끝에 묶음 검증 하나')
    assert.equal(kinds.perFeature, 0)
    const ledger = ledgerOf(project)
    for (const id of ['a', 'b', 'c']) {
      assert.equal(ledger.find((f) => f.id === id).status, 'passing', id)
      assert.equal(ledger.find((f) => f.id === id).unreviewed, undefined, `${id}: 묶음 검증이 승인했다`)
    }
    assert.equal(ledger.find((f) => f.id === 'c').attempts, 1, 'c 는 게이트 실패 한 번을 원장이 셌다')
    assert.deepEqual(result.steps.filter((s) => s.node === 'solo').map((s) => [s.feature, s.result]),
      [['a', 'passing'], ['b', 'passing'], ['c', 'passing']])
    assert.deepEqual(result.assumed, [{ id: 'b', status: 'passing', assumptions: [{ question: '목록을 어떻게 정렬할까', choice: '만든 순서' }] }])
    assert.ok(logs.some((m) => m.includes('사람 대신 정한 것 1개(b)')), logs.join(' | '))
    const report = readFileSync(join(project, result.report), 'utf8')
    assert.match(report, /all-done \(단독\)/)
    // 사람 대신 정한 것은 할 일이 아니라 참고 절에 — 사람이 할 일에는 없다(0.3.28)
    const reference = report.slice(report.indexOf('## 대신 정한 것 — 참고'))
    assert.match(reference, /- b: 목록을 어떻게 정렬할까 → 만든 순서 \(이유: 요구에 정렬이 없다 · 이름순은 버림\) · 기록됨/)
    assert.doesNotMatch(report.slice(report.indexOf('## 사람이 할 일'), report.indexOf('## 대신 정한 것')), /목록을 어떻게 정렬할까/)
    assert.match(harness(project, 'feature status --line'), /대신 정함 1/)
    console.log(`✓ 실행 1: 단독 — 기능 3개에 구현자 ${kinds.solo} · 묶음 검증 ${kinds.batch} · 실행기 ${kinds.runner}, 사람 대신 정한 것은 참고로 알린다`)
  } finally {
    rmSync(project, { recursive: true, force: true })
  }
}

// ── 실행 2 ─────────────────────────────────────────────────────────
async function runSoloStopRequested() {
  const project = makeProject(SOLO)
  for (const id of ['a', 'b']) addFeature(project, id, id, `test -f src/${id}.js`)
  const implement = soloImplementer(project, {
    beforeRecord(id) {
      writeFileSync(join(project, `src/${id}.js`), `export const ${id} = 1;\n`)
      if (id === 'a') harness(project, 'loop stop')   // a 를 하는 동안 사람이 멈춤을 요청했다
    },
  })
  try {
    const { result, kinds } = await runWith(project, { implement, review: batchReviewer(project) })
    assert.equal(result.stopReason, 'stopped')
    assert.equal(kinds.solo, 1)
    const ledger = ledgerOf(project)
    assert.equal(ledger.find((f) => f.id === 'a').status, 'passing')
    assert.equal(ledger.find((f) => f.id === 'b').status, 'pending', '멈춤 요청 뒤에는 새 기능을 고르지 않는다')
    assert.equal(kinds.batch, 0, '멈췄으면 묶음 검증은 다음 실행 첫머리에 한다')
    console.log('✓ 실행 2: 단독 — 묶음 안의 멈춤 요청을 구현자가 tick 에서 보고, 루프는 stopped 로 끝난다')
  } finally {
    rmSync(project, { recursive: true, force: true })
  }
}

// ── 실행 3 ─────────────────────────────────────────────────────────
async function runSoloNoProgress() {
  const project = makeProject(SOLO)
  addFeature(project, 'a', 'a', 'test -f src/a.js')
  try {
    const { result, kinds } = await runWith(project, {
      implement: () => ({ stopped: false, stopRequested: false, summary: '아무것도 하지 않음' }),
      review: batchReviewer(project),
    })
    assert.equal(result.stopReason, 'stuck')
    assert.equal(result.stuck.node, 'solo')
    assert.equal(result.stuck.result, 'no-progress')
    assert.match(result.stuck.reason, /원장을 하나도 바꾸지 못했다 — 아무것도 하지 않음/)
    assert.equal(kinds.solo, 1, '진전 없는 묶음을 되풀이하지 않는다')
    console.log('✓ 실행 3: 단독 — 진전 없는 묶음은 한 번에 멈춘다(stuck)')
  } finally {
    rmSync(project, { recursive: true, force: true })
  }
}

// ── 실행 4 ─────────────────────────────────────────────────────────
async function runSoloSameKind() {
  const project = makeProject({ loop: { ...SOLO.loop, soloBatch: 5 } })
  addFeature(project, 'a', 'a', 'test -f src/a.js')
  addFeature(project, 'b', 'b', 'test -f src/b.js')
  addFeature(project, 'c', 'c', 'test -f src/c.js', "--figma 'https://www.figma.com/design/abc?node-id=1-2'")
  addFeature(project, 'd', 'd', 'test -f src/d.js')
  const batches = []
  const base = soloImplementer(project, { afterStart(id) { batches[batches.length - 1].push(id) } })
  const implement = (prompt) => {
    batches.push([(prompt.match(/--like ([^\s`]+)/) || [])[1]])
    return base(prompt)
  }
  try {
    const { result, kinds } = await runWith(project, { implement, review: batchReviewer(project) })
    assert.equal(result.stopReason, 'all-done', JSON.stringify(result.steps))
    // 첫 칸은 루프가 고른 묶음의 첫 기능(--like), 나머지는 그 묶음에서 시작한 기능
    assert.deepEqual(batches, [['a', 'a', 'b'], ['c', 'c'], ['d', 'd']], '종류가 바뀌는 곳에서 묶음을 끊는다 — 앞 기능을 건너뛰지 않는다')
    assert.equal(kinds.solo, 3)
    console.log('✓ 실행 4: 단독 — 묶음은 같은 종류(일반 · Figma)끼리만, 종류가 바뀌면 끊는다')
  } finally {
    rmSync(project, { recursive: true, force: true })
  }
}

// ── 실행 5 ─────────────────────────────────────────────────────────
async function runSoloSplitReview() {
  const project = makeProject({ loop: { ...SOLO.loop, soloBatch: 3, contextBudget: 150000 } })
  for (const id of ['a', 'b', 'c']) addFeature(project, id, id, `test -f src/${id}.js`)
  // 지난 실행의 기록: 묶음 검증 하나가 기능 둘에 최대 200K → 기능당 100K → 150K ÷ 100K = 1
  writeFileSync(join(project, '.harness/trace.jsonl'), JSON.stringify({ ts: '2026-12-29T00:00:00Z', event: 'loop-usage', available: true,
    workers: [{ label: '묶음 검증(2)', role: 'harness-reviewer', peakContext: 200000 }] }) + '\n', { flag: 'a' })
  const reviewed = []
  const review = (prompt) => {
    const only = (prompt.match(/--ids ([^\s`]+)/) || [])[1]
    assert.ok(only, '나눈 묶음 검증은 --ids 로 그 기능만 받는다')
    reviewed.push(only)
    return batchReviewer(project)(prompt)
  }
  try {
    const { result, kinds } = await runWith(project, { implement: soloImplementer(project), review })
    assert.equal(result.stopReason, 'all-done', JSON.stringify(result.steps))
    assert.equal(kinds.batch, 3, '기능 셋 · 한 번에 하나 → 검증자 셋')
    assert.deepEqual(reviewed, ['a', 'b', 'c'])
    for (const id of ['a', 'b', 'c']) assert.equal(ledgerOf(project).find((f) => f.id === id).unreviewed, undefined, `${id}: 승인됐다`)
    console.log('✓ 실행 5: 단독 — 묶음 검증을 문맥 예산으로 나눠 검증자를 차례로 띄운다')
  } finally {
    rmSync(project, { recursive: true, force: true })
  }
}

await runSoloNormal()
await runSoloStopRequested()
await runSoloNoProgress()
await runSoloSameKind()
await runSoloSplitReview()
