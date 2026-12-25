// tests/workflow-sim-recovery.mjs — 루프가 스스로 빠져나와야 하는 경우를 LLM 없이 검증한다 (현장 보고: 같은 자리를 18바퀴).
//
//   node tests/workflow-sim-recovery.mjs
//
// 실행 1  커밋 없이 · 순차 · 세션 작업 디렉터리가 프로젝트 밖 (args.projectRoot)
//         전용 에이전트 이름을 받았지만 이 세션에는 그 정의가 없다 → 기본 에이전트로 바꿔 계속한다
//         a  구현자가 바꾼 파일을 범위로 적는다(claim) → passing
//         r  review 명령은 실행됐는데 응답을 잃었다 → 원장을 다시 읽어 reviewed 면 기록으로 이어 간다 → passing
// 실행 2  held 가 범위 없이 게이트까지 통과한(verified) 채 끊겼다. 변경이 트리에 남아 있어 끊긴 흔적으로 풀지 않고, 루프는 verified 를 고르지 않는다.
//         x 의 구현자는 "이미 되어 있음"(바꾼 파일 없음)
//         x 의 게이트는 소유권 검사에 거부된다(--json 이라 error 한 줄) → 원장이 세지 않는 반복
//         같은 결과가 두 번 연속이면 루프를 멈춘다 (maxIterations 까지 돌지 않는다)
// 실행 3  다음 기능을 고르는 명령의 응답을 잃었다 → 완료로 끝내지 않는다
// 실행 4  요금제 사용량이 기준(90%)을 넘었다 → 다음 기능을 시작하지 않고 멈춘다. 이유가 보고서에 남는다
// 실행 5  앞 기능이 막혔다 → 뒤 기능을 고르지 않고 대기로 끝난다
// 실행 6  판정 제출 명령이 실행되지 않았다(현장 보고 J: 안전 분류기) → 한 번 더 내고, 그래도면 다른 기능으로 넘어가지 않고 멈춘다.
//         대조표 파일은 남아 사람이 그대로 제출할 수 있다
// 실행 7  커밋 운용 · 통과한 기능의 파일을 사람이 고쳐 커밋했다(drift) → 다음 실행은 구현자를 띄우지 않고 게이트 · 검증 · 기록만
// 실행 8  사람이 멈춤을 요청했다(loop stop) → 다음 기능을 시작하지 않고 stopped 로 끝난다. 요청은 한 번 읽고 지운다
// 실행 9  사용량이 기준(90%) 아래여도 기능 하나가 쓴 만큼을 더하면 100% 를 넘는다 → 다음 기능을 시작하지 않는다
// 실행 12 경량 · 앞 실행이 남긴 검토 전 기능 → 새 기능을 고르기 전에 묶음 검증. 루프 몫으로 끝나도 끝의 묶음 검증은 한다(현장 보고 AA1)
// 실행 14 검증자 에이전트가 API 오류로 죽는다(agent() 가 null) → 한 번 다시 띄운다. 두 번 다 죽으면 반려로 세지 않고 멈춘다
// 실행 13 승인 대기에 막혀 끝 단계로 간 사이 사람이 승인 → 풀린 기능을 두고 all-done 이 아니라 more-work(현장 보고 AA3)
// 실행 17 구현자가 사람 판단을 요청해 판단 대기만 남았다 → all-done 이 아니라 needs-human(비교 실험 r048)

import { mkdtempSync, writeFileSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import assert from 'node:assert/strict'
import {
  makeProject, addFeature, loadWorkflow, fakeParallel, noBudget, runCommandNode, schemaKeys, mustRun, HARNESS,
  featureIdOf, followBootstrap, checklistVerdict, submitVerdict, SIM_ENV,
} from './sim-helpers.mjs'

const LEDGER = { loop: { maxAttempts: 3, repeatLimit: 2, autoCommit: false } }
const elsewhere = mkdtempSync(join(tmpdir(), 'other-repo-'))   // 세션이 열린 다른 저장소
const ledgerOf = (dir) => JSON.parse(mustRun(dir, `bash ${HARNESS} feature list --json`))

// ── 실행 1 ─────────────────────────────────────────────────────────
async function runRecovery() {
  const project = makeProject(LEDGER)
  addFeature(project, 'a', '에이', 'test -f src/a.js')
  addFeature(project, 'r', '알', 'test -f src/r.js')
  const typedCalls = []
  const labels = []

  async function agent(prompt, opts = {}) {
    labels.push(opts.label)
    if (opts.agentType) {   // 이 세션에는 플러그인 정의가 없다
      typedCalls.push(opts.agentType)
      throw new Error(`Agent type '${opts.agentType}' not found`)
    }
    const keys = schemaKeys(opts)
    if (keys.includes('exitCode')) {
      if (/feature (list|next|show) /.test(prompt)) assert.match(prompt, /--fields /, '원장은 필요한 필드만 읽는다')
      if (/feature list /.test(prompt)) assert.match(prompt, /--fields id,status,lastFailure,question/, '모든 기능을 읽는 것은 끝 요약뿐이다')
      const result = runCommandNode(elsewhere, prompt)
      if (/feature review r /.test(prompt)) return { exitCode: result.exitCode, stdout: '' }   // 실행은 됐는데 응답을 잃었다
      return result
    }
    const id = featureIdOf(prompt)
    if (keys.includes('filesChanged')) {
      assert.ok(prompt.includes(`프로젝트 루트는 ${project} `), "프롬프트가 프로젝트 루트를 알려야 한다")  // 경로를 정규식에 넣으면 Windows 의 \ 가 이스케이프가 된다
      followBootstrap(elsewhere, prompt)
      writeFileSync(join(project, `src/${id}.js`), `export const ${id} = 1;\n`)
      return { needsDecision: false, question: '', summary: id, filesChanged: [`src/${id}.js`] }
    }
    if (keys.includes('verdictWritten')) {
      const review = followBootstrap(elsewhere, prompt)
      assert.ok(!review.includes('--verdict-file'), '루프 안의 검증자는 직접 제출하지 않는다')
      return submitVerdict(project, id, checklistVerdict(review))
    }
    throw new Error(`알 수 없는 agent 호출: ${opts.label}`)
  }

  const agents = { runner: 'agent-harness:harness-runner', implementer: 'agent-harness:harness-implementer', reviewer: 'agent-harness:harness-reviewer' }
  try {
    const run = await loadWorkflow({
      agent, parallel: fakeParallel, phase: () => {}, log: () => {}, budget: noBudget,
      args: { projectRoot: project, agents },
    })
    const result = await run()
    assert.equal(result.stopReason, 'all-done')
    const nodes = result.steps.map((s) => `${s.feature}:${s.node}:${s.result}`)
    assert.deepEqual(nodes, ['a:record:passing', 'r:record:passing'])
    assert.deepEqual(typedCalls, [agents.runner], '전용 정의는 한 번 실패한 뒤 다시 쓰지 않는다')
    assert.match(result.agentsFallback, /agent-harness:harness-runner: Agent type .* not found/, '기본 에이전트로 돈 이유가 결과에 남는다')
    assert.match(readFileSync(join(project, result.report), 'utf8'), /전용 에이전트를 띄우지 못해 기본 에이전트로 돌았다/, '보고서의 이상 신호에도')
    assert.ok(labels.includes('범위:a#1') && labels.includes('범위:r#1'), '순차에서도 바꾼 파일을 범위로 적는다')
    assert.ok(labels.includes('원장:r'), '응답을 잃으면 원장을 다시 읽는다')
    assert.deepEqual(ledgerOf(project).map((f) => f.status), ['passing', 'passing'])
    console.log('✓ 실행 1: 전용 에이전트 대체 · projectRoot · 순차 범위 · 잃은 응답 복구')
    console.log('  ' + nodes.join('\n  '))
  } finally {
    rmSync(project, { recursive: true, force: true })
  }
}

// ── 실행 2 ─────────────────────────────────────────────────────────
async function runStuck() {
  const project = makeProject(LEDGER)
  addFeature(project, 'x', '엑스', 'true')
  addFeature(project, 'held', '홀드', 'true')
  mustRun(project, `bash ${HARNESS} feature preflight >/dev/null 2>&1; bash ${HARNESS} feature start held >/dev/null && echo 'export const held = 1;' > src/held.js && bash ${HARNESS} feature verify held >/dev/null`)
  let implemented = 0

  async function agent(prompt, opts = {}) {
    const keys = schemaKeys(opts)
    if (keys.includes('exitCode')) return runCommandNode(project, prompt)
    if (keys.includes('filesChanged')) {
      followBootstrap(project, prompt)
      implemented++
      return { needsDecision: false, question: '', summary: '이미 되어 있음', filesChanged: [] }
    }
    throw new Error(`알 수 없는 agent 호출: ${opts.label}`)
  }

  try {
    const logs = []
    const run = await loadWorkflow({ agent, parallel: fakeParallel, phase: () => {}, log: (m) => logs.push(m), args: {}, budget: noBudget })
    const result = await run()
    assert.equal(result.stopReason, 'stuck')
    assert.ok(logs.includes('[1/20] x: gate → error · 사용량 세션 10% · 주간(전체) 5%'), `진행 줄에 사용량이 붙는다: ${logs.join(' | ')}`)
    assert.deepEqual(result.steps.map((s) => `${s.iteration}:${s.feature}:${s.node}:${s.result}`), ['1:x:gate:error', '2:x:gate:error'])
    assert.equal(result.stuck.feature, 'x')
    assert.match(result.stuck.reason, /범위 미지정 — 기록 전인 다른 기능\(held\)/)
    assert.equal(implemented, 2, '두 바퀴에서 멈춘다')
    assert.equal(result.report, '.harness/runs/report.md')
    const report = readFileSync(join(project, result.report), 'utf8')
    assert.match(report, /루프가 멈춤\(stuck\): x: gate → error 범위 미지정/, '멈춘 이유가 보고서의 이상 신호에 남는다')
    console.log('✓ 실행 2: 원장이 세지 않는 반복을 두 번째에 멈춘다 · 보고서에 이유가 남는다')
  } finally {
    rmSync(project, { recursive: true, force: true })
  }
}

// ── 실행 3 ─────────────────────────────────────────────────────────
// 다음 기능을 고르는 명령의 응답을 잃었다 → 완료(all-done)가 아니라 원장을 못 읽은 것으로 멈춘다
async function runLostSelection() {
  const project = makeProject(LEDGER)
  addFeature(project, 'a', '에이', 'true')
  async function agent(prompt, opts = {}) {
    if (!schemaKeys(opts).includes('exitCode')) throw new Error(`구현까지 가면 안 된다: ${opts.label}`)
    if (/feature next/.test(prompt)) return null
    return runCommandNode(project, prompt)
  }
  try {
    const run = await loadWorkflow({ agent, parallel: fakeParallel, phase: () => {}, log: () => {}, args: {}, budget: noBudget })
    const result = await run()
    assert.equal(result.stopReason, 'ledger-unreadable')
    assert.deepEqual(result.pending, ['a'])
    console.log('✓ 실행 3: 선택 응답을 잃으면 완료로 끝내지 않는다')
  } finally {
    rmSync(project, { recursive: true, force: true })
  }
}

// ── 실행 4 ─────────────────────────────────────────────────────────
async function runUsageLimit() {
  // 사전 점검이 이미 기준 이상을 보면 실행기 하나로 멈춘다 — 실행기 여럿을 띄운 뒤 첫 바퀴에서 멈추지 않는다(현장 보고 O5)
  const blocked = makeProject(LEDGER)
  addFeature(blocked, 'a', '에이', 'true')
  const runners = []
  async function blockedAgent(prompt, opts = {}) {
    runners.push(opts.label)
    if (!schemaKeys(opts).includes('exitCode')) throw new Error(`구현까지 가면 안 된다: ${opts.label}`)
    return runCommandNode(blocked, prompt, { ...SIM_ENV, FAKE_USAGE_PERCENT: '95' })
  }
  try {
    const run = await loadWorkflow({ agent: blockedAgent, parallel: fakeParallel, phase: () => {}, log: () => {}, args: {}, budget: noBudget })
    const result = await run()
    assert.equal(result.stopReason, 'preflight-failed')
    assert.match(result.problems.join(' '), /요금제 사용량이 멈출 기준\(90%\)에 닿았다 — 세션 95% · 주간\(전체\) 5% · 리셋 soon/)
    // 실행기는 사전 점검과 끝 기록(보고서) 둘뿐 — 끝 기록이 없으면 loop run 이 끊긴 실행으로 보고 진행 중 기능을 보관했다
    assert.deepEqual(runners.length, 2, `실행기는 사전 점검 · 보고서: ${runners.join(', ')}`)
    const ends = readFileSync(join(blocked, '.harness/trace.jsonl'), 'utf8').split('\n').filter((l) => l.includes('"event":"loop-end"'))
    assert.equal(JSON.parse(ends.at(-1)).result, 'preflight-failed', '끝 기록에 사전 점검 실패')
  } finally {
    rmSync(blocked, { recursive: true, force: true })
  }

  // 사전 점검 뒤에 기준을 넘으면 바퀴 사이에서 멈춘다
  const project = makeProject(LEDGER)
  addFeature(project, 'a', '에이', 'true')
  const env = { ...SIM_ENV, FAKE_USAGE_PERCENT: '95' }
  async function agent(prompt, opts = {}) {
    if (!schemaKeys(opts).includes('exitCode')) throw new Error(`구현까지 가면 안 된다: ${opts.label}`)
    if (/feature next/.test(prompt)) throw new Error('사용량이 넘었으면 다음 기능을 고르지 않는다')
    return runCommandNode(project, prompt, /loop tick/.test(prompt) ? env : SIM_ENV)
  }
  try {
    const run = await loadWorkflow({ agent, parallel: fakeParallel, phase: () => {}, log: () => {}, args: {}, budget: noBudget })
    const result = await run()
    assert.equal(result.stopReason, 'usage-limit')
    assert.equal(result.usage, '세션 95% · 주간(전체) 5%')
    assert.deepEqual(result.pending, ['a'])
    const report = readFileSync(join(project, result.report), 'utf8')
    assert.match(report, /루프가 멈춤\(usage-limit\): 세션 95% · 주간\(전체\) 5% \(기준 90%\)/)
    console.log('✓ 실행 4: 요금제 사용량이 기준을 넘으면 사전 점검에서, 또는 다음 기능 전에 멈춘다 · 보고서에 이유가 남는다')
  } finally {
    rmSync(project, { recursive: true, force: true })
  }
}

// ── 실행 5 ─────────────────────────────────────────────────────────
// 앞 기능이 막혔다 → 그 기능에 의존하는 기능은 고르지 않는다. 끝은 완료(all-done)가 아니라 대기(waiting)
async function runWaiting() {
  const project = makeProject(LEDGER)
  addFeature(project, 'a', '에이', 'false')
  mustRun(project, `bash ${HARNESS} feature add --id b --desc 비 --acceptance true --depends-on a >/dev/null 2>&1`)
  mustRun(project, `bash ${HARNESS} feature add --id c --desc 씨 --acceptance true >/dev/null 2>&1`)
  mustRun(project, `bash ${HARNESS} human add labels --task '정답 라벨' --blocks c >/dev/null 2>&1`)
  const implementedIds = []
  async function agent(prompt, opts = {}) {
    const keys = schemaKeys(opts)
    if (keys.includes('exitCode')) return runCommandNode(project, prompt)
    if (keys.includes('filesChanged')) {
      followBootstrap(project, prompt)
      implementedIds.push(featureIdOf(prompt))
      writeFileSync(join(project, 'src/a.js'), `export const a = ${implementedIds.length};\n`)
      return { needsDecision: false, question: '', summary: '구현', filesChanged: ['src/a.js'] }
    }
    throw new Error(`알 수 없는 agent 호출: ${opts.label}`)
  }
  try {
    const run = await loadWorkflow({ agent, parallel: fakeParallel, phase: () => {}, log: () => {}, args: {}, budget: noBudget })
    const result = await run()
    assert.ok(implementedIds.every((id) => id === 'a'), `앞 기능이 막히거나 사람 작업이 남은 동안 b · c 를 구현하지 않는다: ${implementedIds}`)
    assert.deepEqual(result.blocked.map((f) => f.id), ['a'])
    assert.equal(result.stopReason, 'waiting')
    assert.deepEqual(result.waiting, [{ id: 'b', waitingFor: ['a'] }, { id: 'c', waitingFor: ['labels(사람 작업)'] }])
    const report = readFileSync(join(project, result.report), 'utf8')
    assert.match(report, /- 대기: b ← a\(blocked\)/)
    assert.match(report, /- 사람 작업: labels — 정답 라벨 \(막는 기능: c\)/)
    console.log('✓ 실행 5: 앞 기능이 막히거나 사람 작업이 남으면 뒤 기능을 고르지 않고 대기로 끝난다 · 보고서의 사람이 할 일에 남는다')
  } finally {
    rmSync(project, { recursive: true, force: true })
  }
}

// ── 실행 6 ─────────────────────────────────────────────────────────
async function runReviewNotRecorded() {
  const project = makeProject(LEDGER)
  addFeature(project, 'a', '에이', 'true')
  addFeature(project, 'b', '비', 'true')
  const implementedIds = []
  let submissions = 0
  async function agent(prompt, opts = {}) {
    const keys = schemaKeys(opts)
    if (keys.includes('exitCode')) {
      if (/\.harness\/bin\/harness feature review a /.test(prompt)) {
        submissions++
        return { exitCode: -1, stdout: '명령을 실행하지 않았다. 실행 요청이 안전 분류기에 막혔다.' }
      }
      return runCommandNode(project, prompt)
    }
    const id = featureIdOf(prompt)
    if (keys.includes('filesChanged')) {
      followBootstrap(project, prompt)
      implementedIds.push(id)
      writeFileSync(join(project, `src/${id}.js`), `export const ${id} = 1;\n`)
      return { needsDecision: false, question: '', summary: id, filesChanged: [`src/${id}.js`] }
    }
    if (keys.includes('verdictWritten')) return submitVerdict(project, id, checklistVerdict(followBootstrap(project, prompt)))
    throw new Error(`알 수 없는 agent 호출: ${opts.label}`)
  }
  try {
    const run = await loadWorkflow({ agent, parallel: fakeParallel, phase: () => {}, log: () => {}, args: {}, budget: noBudget })
    const result = await run()
    assert.equal(result.stopReason, 'stuck')
    assert.equal(submissions, 2, '한 번 더 낸다')
    assert.deepEqual(implementedIds, ['a'], '판정이 적히지 않은 기능 위에 다른 기능을 쌓지 않는다')
    assert.equal(result.stuck.node, 'review')
    assert.equal(result.stuck.result, 'not-recorded')
    assert.match(result.stuck.reason, /harness feature review a --verdict-file \.harness\/verdicts\/a\.json/)
    assert.equal(ledgerOf(project).find((f) => f.id === 'a').status, 'verified')
    const report = readFileSync(join(project, result.report), 'utf8')
    assert.match(report, /루프가 멈춤\(stuck\): a: review → not-recorded 대조표를 원장에 적지 못했다/)
    mustRun(project, `bash ${HARNESS} feature review a --verdict-file .harness/verdicts/a.json >/dev/null`)
    assert.equal(ledgerOf(project).find((f) => f.id === 'a').status, 'reviewed', '남은 대조표로 사람이 바로 제출한다')
    assert.throws(() => readFileSync(join(project, '.harness/verdicts/a.json')), '제출한 대조표 파일은 지운다(원장에 남았다)')
    console.log('✓ 실행 6: 판정 제출이 막히면 한 번 더 내고 멈춘다 · 대조표 파일로 사람이 제출한다')
  } finally {
    rmSync(project, { recursive: true, force: true })
  }
}

// ── 실행 7 ─────────────────────────────────────────────────────────
async function runRecheckAfterDrift() {
  const project = makeProject({ loop: { maxAttempts: 3, repeatLimit: 2 } })
  addFeature(project, 'a', '에이', 'grep -q "const a" src/a.js')
  mustRun(project, 'git add -A && git commit -qm "원장"')
  const implemented = []
  const reviewContexts = []
  async function agent(prompt, opts = {}) {
    const keys = schemaKeys(opts)
    if (keys.includes('exitCode')) return runCommandNode(project, prompt)
    const id = featureIdOf(prompt)
    if (keys.includes('filesChanged')) {
      followBootstrap(project, prompt)
      implemented.push(id)
      writeFileSync(join(project, 'src/a.js'), 'export const a = 1;\n')
      return { needsDecision: false, question: '', summary: id, filesChanged: ['src/a.js'] }
    }
    if (keys.includes('verdictWritten')) {
      const review = followBootstrap(project, prompt)
      reviewContexts.push(review)
      return submitVerdict(project, id, checklistVerdict(review))
    }
    throw new Error(`알 수 없는 agent 호출: ${opts.label}`)
  }
  const globals = { agent, parallel: fakeParallel, phase: () => {}, log: () => {}, args: {}, budget: noBudget }
  try {
    assert.equal((await (await loadWorkflow(globals))()).stopReason, 'all-done')
    assert.deepEqual(implemented, ['a'])
    mustRun(project, 'echo "// 사람이 고친 주석" >> src/a.js && git commit -qam "사람 손질"')
    const result = await (await loadWorkflow(globals))()
    assert.equal(result.stopReason, 'all-done')
    assert.deepEqual(implemented, ['a'], '다시 연 기능은 구현자를 띄우지 않는다')
    assert.equal(ledgerOf(project).find((f) => f.id === 'a').status, 'passing')
    assert.match(reviewContexts.at(-1), /## 기록한 뒤 바뀐 곳[\s\S]*\+\/\/ 사람이 고친 주석/, '검증자가 기록 뒤 바뀐 곳을 본다')
    console.log('✓ 실행 7: 검증 뒤 바뀌어 다시 연 기능은 구현 없이 게이트 · 검증 · 기록만 한다')
  } finally {
    rmSync(project, { recursive: true, force: true })
  }
}

// ── 실행 8 ─────────────────────────────────────────────────────────
async function runStopRequested() {
  const project = makeProject(LEDGER)
  addFeature(project, 'a', '에이', 'true')
  mustRun(project, 'mkdir -p .harness/runs && echo after-current > .harness/runs/stop')
  const commands = []
  async function agent(prompt, opts = {}) {
    if (!schemaKeys(opts).includes('exitCode')) throw new Error(`멈춤 요청이 있으면 구현하지 않는다: ${opts.label}`)
    commands.push(prompt)
    return runCommandNode(project, prompt)
  }
  try {
    const logs = []
    const run = await loadWorkflow({ agent, parallel: fakeParallel, phase: () => {}, log: (m) => logs.push(m), args: {}, budget: noBudget })
    const result = await run()
    assert.equal(result.stopReason, 'stopped')
    assert.deepEqual(result.pending, ['a'])
    assert.ok(logs.some((m) => m.includes('사람이 멈춤을 요청했다')), logs.join(' | '))
    assert.throws(() => readFileSync(join(project, '.harness/runs/stop')), '요청은 한 번 읽고 지운다')
    // 멈춤이면 끝 점검(audit)을 건너뛴다 — 몇 분 도는 동안 멈춤이 무시된 것으로 보였다(현장 보고 V1)
    assert.equal(result.auditSkipped, true)
    assert.ok(!commands.some((c) => c.includes('feature audit --json')), '끝 점검을 돌리지 않는다')
    assert.match(readFileSync(join(project, '.harness/runs/report.md'), 'utf8'), /끝 점검\(audit\)은 건너뛰었다/)
    console.log('✓ 실행 8: 멈춤 요청이 있으면 다음 기능을 시작하지 않고 끝 점검도 건너뛴다')
  } finally {
    rmSync(project, { recursive: true, force: true })
  }
}

// ── 실행 9 ─────────────────────────────────────────────────────────
async function runProjectedUsageStop() {
  const project = makeProject(LEDGER)
  for (const id of ['a', 'b', 'c']) addFeature(project, id, id, `test -f src/${id}.js`)
  const percents = [10, 50, 75]   // 첫 기능이 40%p 를 썼다 → 75 + 40 ≥ 100
  const implemented = []
  let ticks = 0
  async function agent(prompt, opts = {}) {
    const keys = schemaKeys(opts)
    if (keys.includes('exitCode')) {
      const env = /loop tick/.test(prompt) ? { ...SIM_ENV, FAKE_USAGE_PERCENT: String(percents[ticks++] ?? 99) } : SIM_ENV
      return runCommandNode(project, prompt, env)
    }
    const id = featureIdOf(prompt)
    if (keys.includes('filesChanged')) {
      followBootstrap(project, prompt)
      implemented.push(id)
      writeFileSync(join(project, `src/${id}.js`), `export const ${id} = 1;\n`)
      return { needsDecision: false, question: '', summary: id, filesChanged: [`src/${id}.js`] }
    }
    if (keys.includes('verdictWritten')) return submitVerdict(project, id, checklistVerdict(followBootstrap(project, prompt)))
    throw new Error(`알 수 없는 agent 호출: ${opts.label}`)
  }
  try {
    const logs = []
    const run = await loadWorkflow({ agent, parallel: fakeParallel, phase: () => {}, log: (m) => logs.push(m), args: {}, budget: noBudget })
    const result = await run()
    assert.equal(result.stopReason, 'usage-limit')
    assert.deepEqual(implemented, ['a', 'b'], '세 번째 기능은 시작하지 않는다')
    assert.ok(logs.some((m) => m.includes('최대 40%p')), logs.join(' | '))
    const report = readFileSync(join(project, result.report), 'utf8')
    assert.match(report, /다음 기능이 계정 한도\(100%\)를 넘을 수 있다/)
    console.log('✓ 실행 9: 기능 하나가 쓴 만큼을 더하면 한도를 넘으면 다음 기능을 시작하지 않는다')
  } finally {
    rmSync(project, { recursive: true, force: true })
  }
}

// ── 실행 10 ────────────────────────────────────────────────────────
// 루프 예산(loop.usageBudgetPercent): 이 루프가 쓴 세션 사용량 + 기능 하나가 쓴 최대 폭이 예산을 넘으면 다음 기능을 시작하지 않는다(현장 보고 O6)
async function runUsageBudgetStop() {
  const project = makeProject({ loop: { ...LEDGER.loop, usageBudgetPercent: 40 } })
  for (const id of ['a', 'b', 'c']) addFeature(project, id, id, `test -f src/${id}.js`)
  const percents = [10, 30, 45]   // a 가 20%p, b 가 15%p → 쓴 것 35 + 최대 20 > 40
  const implemented = []
  const runnerModels = []
  let ticks = 0
  async function agent(prompt, opts = {}) {
    const keys = schemaKeys(opts)
    if (keys.includes('exitCode')) {
      runnerModels.push(opts.model || '세션')
      const env = /loop tick/.test(prompt) ? { ...SIM_ENV, FAKE_USAGE_PERCENT: String(percents[ticks++] ?? 99) } : SIM_ENV
      return runCommandNode(project, prompt, env)
    }
    const id = featureIdOf(prompt)
    if (keys.includes('filesChanged')) {
      followBootstrap(project, prompt)
      implemented.push(id)
      writeFileSync(join(project, `src/${id}.js`), `export const ${id} = 1;\n`)
      return { needsDecision: false, question: '', summary: id, filesChanged: [`src/${id}.js`] }
    }
    if (keys.includes('verdictWritten')) return submitVerdict(project, id, checklistVerdict(followBootstrap(project, prompt)))
    throw new Error(`알 수 없는 agent 호출: ${opts.label}`)
  }
  try {
    const logs = []
    const run = await loadWorkflow({ agent, parallel: fakeParallel, phase: () => {}, log: (m) => logs.push(m), args: {}, budget: noBudget })
    const result = await run()
    assert.equal(result.stopReason, 'usage-limit')
    assert.deepEqual(implemented, ['a', 'b'], '세 번째 기능은 시작하지 않는다')
    assert.equal(result.usageUsedPercent, 35)
    assert.equal(runnerModels[0], '세션', '사전 점검은 설정을 읽기 전이라 세션 모델')
    assert.ok(runnerModels.slice(1).every((m) => m === 'haiku'), `그 뒤 실행기는 loop.models.runner(haiku): ${runnerModels}`)
    assert.ok(logs.some((m) => m.includes('이 루프가 세션 사용량 35%p 를 썼다(예산 loop.usageBudgetPercent 40%p)')), logs.join(' | '))
    const report = readFileSync(join(project, result.report), 'utf8')
    assert.match(report, /기능 하나가 최대 20%p 를 써서 다음 기능이 예산을 넘을 수 있다/)
    console.log('✓ 실행 10: 루프 예산을 넘을 것 같으면 다음 기능을 시작하지 않는다')
  } finally {
    rmSync(project, { recursive: true, force: true })
  }
}

// ── 실행 11 ────────────────────────────────────────────────────────
// 경량 모드(loop.mode: light): 기능마다 구현자 하나(게이트는 기록이 돌린다), 검증자는 루프 끝에 하나가 한꺼번에. 반려는 다시 연다.
async function runLightMode() {
  const project = makeProject({ loop: { ...LEDGER.loop, mode: 'light' } })
  for (const id of ['a', 'b']) addFeature(project, id, id, `test -f src/${id}.js`)
  const implemented = []
  const kinds = { implement: 0, review: 0, batch: 0, runner: 0 }
  async function agent(prompt, opts = {}) {
    const keys = schemaKeys(opts)
    if (keys.includes('exitCode')) { kinds.runner++; return runCommandNode(project, prompt) }
    if (keys.includes('filesChanged')) {
      kinds.implement++
      const text = followBootstrap(project, prompt)
      assert.match(text, /게이트는 네가 돌린다/, '경량 구현 지시문')
      assert.match(text, /테스트 코드는 acceptance 가 요구하는 것과, 핵심 규칙/)
      const id = featureIdOf(prompt)
      implemented.push(id)
      writeFileSync(join(project, `src/${id}.js`), `export const ${id} = 1;\n`)
      return { needsDecision: false, question: '', summary: id, filesChanged: [`src/${id}.js`] }
    }
    if (keys.includes('saved')) {
      kinds.batch++
      const text = followBootstrap(project, prompt)
      const saved = []
      for (const part of text.split(/^# 기능 /m).slice(1)) {
        const id = part.split('\n')[0].trim()
        submitVerdict(project, id, checklistVerdict(part, id === 'b' ? { REQ: { where: 'src/b.js:1', note: '요구와 다르다' } } : {}))
        saved.push(id)
      }
      return { saved, summary: `${saved.length}개` }
    }
    if (keys.includes('verdictWritten')) { kinds.review++; throw new Error('경량 모드에서 기능마다 검증자를 띄우면 안 된다') }
    throw new Error(`알 수 없는 agent 호출: ${opts.label}`)
  }
  try {
    const logs = []
    const run = await loadWorkflow({ agent, parallel: fakeParallel, phase: () => {}, log: (m) => logs.push(m), args: { parallel: 3 }, budget: noBudget })
    const result = await run()
    assert.equal(result.mode, 'light')
    assert.deepEqual(implemented, ['a', 'b'], '기능마다 구현자 하나, 순차(parallel 무시)')
    assert.deepEqual(kinds, { implement: 2, review: 0, batch: 1, runner: kinds.runner })
    assert.deepEqual(result.batchReview.map((r) => [r.id, r.result]), [['a', 'approve'], ['b', 'reject']])
    const ledger = ledgerOf(project)
    assert.equal(ledger.find((f) => f.id === 'a').status, 'passing')
    assert.equal(ledger.find((f) => f.id === 'a').unreviewed, undefined, '승인하면 검토 전 표시를 지운다')
    assert.equal(ledger.find((f) => f.id === 'b').status, 'pending', '반려하면 다시 연다')
    assert.match(ledger.find((f) => f.id === 'b').lastFailure, /리뷰 반려\(기록 뒤 검증\): REQ/)
    assert.ok(logs.some((m) => m.includes('묶음 검증: 승인 1 · 반려 1')), logs.join(' | '))
    // 반려로 다시 연 b 는 지금 고를 수 있다 — 할 일이 남았으니 all-done 이 아니다(현장 보고 AA3)
    assert.equal(result.stopReason, 'more-work')
    assert.ok(logs.some((m) => m.includes('끝 단계 사이에 고를 기능이 생겼다: b')), logs.join(' | '))
    const report = readFileSync(join(project, result.report), 'utf8')
    assert.match(report, /more-work \(경량\)/)
    console.log(`✓ 실행 11: 경량 모드 — 기능마다 구현자 하나, 검증자는 루프 끝에 하나(에이전트 ${kinds.implement + kinds.batch + kinds.runner}개, 그중 실행기 ${kinds.runner})`)
  } finally {
    rmSync(project, { recursive: true, force: true })
  }
}

// ── 실행 12 ────────────────────────────────────────────────────────
// 경량: 앞 실행이 검토 전으로 남긴 x 를 새 기능(a)보다 먼저 묶음 검증한다. 루프 몫(usageBudgetPercent)으로 끝나도 끝의 묶음 검증은 한다.
async function runLightLeftoverAndBudget() {
  const project = makeProject({ loop: { ...LEDGER.loop, mode: 'light', usageBudgetPercent: 15 } })
  for (const id of ['x', 'a', 'b']) addFeature(project, id, id, `test -f src/${id}.js`)
  writeFileSync(join(project, 'src/x.js'), 'export const x = 1;\n')
  mustRun(project, `bash ${HARNESS} feature record x --files src/x.js >/dev/null 2>&1`)   // 앞 실행이 기록하고 묶음 검증 전에 끝난 것
  assert.equal(ledgerOf(project).find((f) => f.id === 'x').unreviewed, true)
  const order = []
  const percents = [10, 30]   // a 가 20%p 를 써서 몫(15%p)을 넘는다 → b 는 시작하지 않는다
  let ticks = 0
  async function agent(prompt, opts = {}) {
    const keys = schemaKeys(opts)
    if (keys.includes('exitCode')) {
      const env = /loop tick/.test(prompt) ? { ...SIM_ENV, FAKE_USAGE_PERCENT: String(percents[ticks++] ?? 99) } : SIM_ENV
      return runCommandNode(project, prompt, env)
    }
    if (keys.includes('filesChanged')) {
      followBootstrap(project, prompt)
      const id = featureIdOf(prompt)
      order.push(`구현 ${id}`)
      writeFileSync(join(project, `src/${id}.js`), `export const ${id} = 1;\n`)
      return { needsDecision: false, question: '', summary: id, filesChanged: [`src/${id}.js`] }
    }
    if (keys.includes('saved')) {
      const text = followBootstrap(project, prompt)
      const saved = []
      for (const part of text.split(/^# 기능 /m).slice(1)) {
        const id = part.split('\n')[0].trim()
        submitVerdict(project, id, checklistVerdict(part))
        saved.push(id)
      }
      order.push(`검증 ${saved.join(',')}`)
      return { saved, summary: `${saved.length}개` }
    }
    throw new Error(`알 수 없는 agent 호출: ${opts.label}`)
  }
  try {
    const logs = []
    const run = await loadWorkflow({ agent, parallel: fakeParallel, phase: () => {}, log: (m) => logs.push(m), args: {}, budget: noBudget })
    const result = await run()
    assert.deepEqual(order, ['검증 x', '구현 a', '검증 a'], '앞 실행 몫을 먼저, 몫으로 끝나도 이번 몫을 끝에')
    assert.equal(result.stopReason, 'usage-limit')
    assert.deepEqual(result.batchReview.map((r) => [r.id, r.result]), [['x', 'approve'], ['a', 'approve']])
    const ledger = ledgerOf(project)
    assert.ok(ledger.every((f) => f.unreviewed === undefined), '검토 전이 남지 않는다')
    assert.ok(logs.some((m) => m.includes('앞 실행이 남긴 검토 전 1개(x)')), logs.join(' | '))
    console.log('✓ 실행 12: 경량 — 앞 실행의 검토 전을 먼저 검증하고, 루프 몫으로 끝나도 이번 몫을 검증한다')
  } finally {
    rmSync(project, { recursive: true, force: true })
  }
}

// ── 실행 13 ────────────────────────────────────────────────────────
// pay 는 위험 파일이라 승인 대기, b 는 pay 를 기다린다. 루프가 끝 단계(audit)에 있는 사이 사람이 승인하면 b 가 풀린다 → more-work.
async function runApprovedDuringEnd() {
  const project = makeProject({ ...LEDGER, approval: { riskGlobs: ['*pay*'] } })
  addFeature(project, 'pay', '결제', 'test -f src/pay.js')
  mustRun(project, `bash ${HARNESS} feature add --id b --desc 비 --acceptance true --depends-on pay >/dev/null 2>&1`)
  let approved = ''
  async function agent(prompt, opts = {}) {
    const keys = schemaKeys(opts)
    if (keys.includes('exitCode')) {
      if (/feature audit/.test(prompt) && !approved) approved = mustRun(project, `bash ${HARNESS} feature approve pay 2>&1`)
      return runCommandNode(project, prompt)
    }
    const id = featureIdOf(prompt)
    if (keys.includes('filesChanged')) {
      followBootstrap(project, prompt)
      writeFileSync(join(project, `src/${id}.js`), `export const ${id} = 1;\n`)
      return { needsDecision: false, question: '', summary: id, filesChanged: [`src/${id}.js`] }
    }
    if (keys.includes('verdictWritten')) return submitVerdict(project, id, checklistVerdict(followBootstrap(project, prompt)))
    throw new Error(`알 수 없는 agent 호출: ${opts.label}`)
  }
  try {
    const logs = []
    const run = await loadWorkflow({ agent, parallel: fakeParallel, phase: () => {}, log: (m) => logs.push(m), args: {}, budget: noBudget })
    const result = await run()
    assert.match(approved, /pay 을 기다리던 기능이 풀렸다: b — 돌고 있는 루프는 다음 바퀴에 고르고, 루프가 없으면 harness loop run/)
    assert.equal(result.stopReason, 'more-work', '승인 대기뿐이라 끝 단계로 갔지만 그 사이 풀렸다')
    assert.ok(logs.some((m) => m.includes('끝 단계 사이에 고를 기능이 생겼다: b')), logs.join(' | '))
    console.log('✓ 실행 13: 끝 단계 사이에 승인으로 풀린 기능이 있으면 all-done 이 아니라 more-work · 승인이 풀린 기능을 알린다')
  } finally {
    rmSync(project, { recursive: true, force: true })
  }
}

// ── 실행 14 ────────────────────────────────────────────────────────
async function runReviewerUnavailable() {
  const project = makeProject(LEDGER)
  addFeature(project, 'a', 'a', 'test -f src/a.js')
  let reviewerCalls = 0
  async function agent(prompt, opts = {}) {
    const keys = schemaKeys(opts)
    if (keys.includes('exitCode')) return runCommandNode(project, prompt)
    if (keys.includes('filesChanged')) {
      followBootstrap(project, prompt)
      writeFileSync(join(project, 'src/a.js'), 'export const a = 1;\n')
      return { needsDecision: false, question: '', summary: 'a', filesChanged: ['src/a.js'] }
    }
    if (keys.includes('verdictWritten')) { reviewerCalls++; return null }   // 공급자 오류로 죽은 검증자
    throw new Error(`알 수 없는 agent 호출: ${opts.label}`)
  }
  try {
    const logs = []
    const run = await loadWorkflow({ agent, parallel: fakeParallel, phase: () => {}, log: (m) => logs.push(m), args: {}, budget: noBudget })
    const result = await run()
    assert.equal(reviewerCalls, 2, '한 번 다시 띄운다')
    assert.equal(result.stopReason, 'stuck')
    assert.equal(result.stuck.result, 'reviewer-unavailable')
    const a = ledgerOf(project).find((f) => f.id === 'a')
    assert.equal(a.status, 'verified', '반려로 세지 않는다 — 다음 실행이 검증부터')
    assert.ok(!(a.lastFailure || '').includes('빠진 항목'), `빈 대조표로 반려하지 않았다: ${a.lastFailure}`)
    console.log('✓ 실행 14: 검증자가 죽으면 한 번 다시 띄우고, 그래도면 반려로 세지 않고 멈춘다')
  } finally {
    rmSync(project, { recursive: true, force: true })
  }
}

// 실행 15: loop run 이 args.models 를 넘기면 사전 점검을 돌리는 첫 실행기부터 그 모델로 뜬다. 넘기지 않으면 첫 실행기만
//   세션 모델(model 없음)이다 — 현장 실행 기록에서 실행기 13개 가운데 preflight 하나만 opus 였다(docs/research/worker-session-cost.md).
//   사전 점검 뒤에는 둘 다 결과의 모델(기본 haiku)이다.
async function runModelsFromArgs() {
  for (const [args, expected] of [[{ models: { runner: 'haiku' } }, 'haiku'], [{}, undefined]]) {
    const project = makeProject(LEDGER)
    addFeature(project, 'a', 'a', 'test -f src/a.js')
    const firstModel = {}
    async function agent(prompt, opts = {}) {
      const keys = schemaKeys(opts)
      if (keys.includes('exitCode')) {
        if (!(opts.label in firstModel)) firstModel[opts.label] = opts.model
        return runCommandNode(project, prompt)
      }
      if (keys.includes('filesChanged')) return { needsDecision: true, question: '어느 쪽?', summary: '', filesChanged: [] }
      throw new Error(`알 수 없는 agent 호출: ${opts.label}`)
    }
    try {
      const run = await loadWorkflow({ agent, parallel: fakeParallel, phase: () => {}, log: () => {}, args, budget: noBudget })
      await run()
      assert.equal(firstModel.preflight, expected, `사전 점검 실행기의 모델 (args ${JSON.stringify(args)})`)
      assert.equal(firstModel['선택#1'], 'haiku', '사전 점검 뒤에는 결과의 모델')
    } finally {
      rmSync(project, { recursive: true, force: true })
    }
  }
  console.log('✓ 실행 15: args.models 를 받으면 사전 점검 실행기부터 그 모델로 뜬다')
}

// 실행 16: 실행기가 한 줄 JSON 을 옮겨 적다 토큰 사이에 줄을 바꿔도 결과를 읽는다 — 실험에서 haiku 실행기가 사전 점검 결과를 두 줄로 나눠
//   "응답 없음" 으로 루프가 시작하지 못했다(found-by-harness-2 의 33).
async function runSplitJsonReply() {
  const project = makeProject(LEDGER)
  addFeature(project, 'a', 'a', 'test -f src/a.js')
  async function agent(prompt, opts = {}) {
    const keys = schemaKeys(opts)
    if (keys.includes('exitCode')) {
      const r = runCommandNode(project, prompt)
      if (opts.label === 'preflight') {
        const at = r.stdout.indexOf(',"', Math.floor(r.stdout.length / 2))
        if (at > 0) r.stdout = r.stdout.slice(0, at) + '\n' + r.stdout.slice(at)
      }
      return r
    }
    if (keys.includes('filesChanged')) return { needsDecision: true, question: '어느 쪽?', summary: '', filesChanged: [] }
    throw new Error(`알 수 없는 agent 호출: ${opts.label}`)
  }
  try {
    const run = await loadWorkflow({ agent, parallel: fakeParallel, phase: () => {}, log: () => {}, args: {}, budget: noBudget })
    const result = await run()
    assert.notEqual(result.stopReason, 'preflight-failed', '두 줄로 나뉜 사전 점검 결과를 읽는다')
    console.log('✓ 실행 16: 실행기가 JSON 을 두 줄로 나눠 옮겨도 읽는다')
  } finally {
    rmSync(project, { recursive: true, force: true })
  }
}

// ── 실행 17 ────────────────────────────────────────────────────────
// 고를 기능도, 기다리는 기능도 없지만 판단 대기가 남았다 → 완료(all-done)가 아니라 needs-human.
//   무인 실행이 판단 대기 하나를 남기고 all-done 으로 끝나, 결과만 보면 다 된 것으로 읽혔다(비교 실험 r048).
async function runOnlyDecisionLeft() {
  const project = makeProject(LEDGER)
  addFeature(project, 'a', '에이', 'true')
  async function agent(prompt, opts = {}) {
    const keys = schemaKeys(opts)
    if (keys.includes('exitCode')) return runCommandNode(project, prompt)
    if (keys.includes('filesChanged')) {
      followBootstrap(project, prompt)
      return { needsDecision: true, question: '레이아웃을 (A) 촘촘하게 (B) 순서 바꾸기 중 어느 쪽으로?', summary: '판단 필요', filesChanged: [] }
    }
    throw new Error(`알 수 없는 agent 호출: ${opts.label}`)
  }
  try {
    const run = await loadWorkflow({ agent, parallel: fakeParallel, phase: () => {}, log: () => {}, args: {}, budget: noBudget })
    const result = await run()
    assert.deepEqual(result.needsDecision.map((f) => f.id), ['a'])
    assert.equal(result.stopReason, 'needs-human')
    const end = readFileSync(join(project, '.harness/trace.jsonl'), 'utf8').trim().split('\n')
      .map((l) => JSON.parse(l)).filter((e) => e.event === 'loop-end').pop()
    assert.equal(end.result, 'needs-human')
    console.log('✓ 실행 17: 판단 대기만 남으면 all-done 이 아니라 needs-human 으로 끝난다')
  } finally {
    rmSync(project, { recursive: true, force: true })
  }
}

try {
  await runRecovery()
  await runStuck()
  await runLostSelection()
  await runUsageLimit()
  await runWaiting()
  await runReviewNotRecorded()
  await runRecheckAfterDrift()
  await runStopRequested()
  await runProjectedUsageStop()
  await runUsageBudgetStop()
  await runLightMode()
  await runLightLeftoverAndBudget()
  await runApprovedDuringEnd()
  await runReviewerUnavailable()
  await runModelsFromArgs()
  await runSplitJsonReply()
  await runOnlyDecisionLeft()
} finally {
  rmSync(elsewhere, { recursive: true, force: true })
}
