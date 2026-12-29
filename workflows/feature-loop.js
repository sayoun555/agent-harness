export const meta = {
  name: 'feature-loop',
  description: '기능 원장의 pending 기능을 하나씩 구현 → 결정론 게이트 → 독립 검증 → 기록하는 제한 루프. 막히거나 위험하면 사람에게 넘긴다.',
  whenToUse: '.harness/features.json 에 acceptance 가 있는 pending 기능이 있을 때. args: { maxIterations, parallel, agents, projectRoot }',
  phases: [
    { title: 'Preflight', detail: '원장 · acceptance · 작업 트리(또는 기준선) 점검' },
    { title: 'Loop', detail: '선택 → 구현 → 게이트 → 검증 → 기록, 기능마다 반복 (경량: 구현자가 게이트까지 → 검토 전 기록 · 단독: 구현자 하나가 기능 여럿을 기록까지)' },
    { title: 'Review', detail: '경량 · 단독 모드: 검토 전으로 기록된 기능을 독립 검증자 하나가 한꺼번에' },
    { title: 'Audit', detail: '통과한 기능의 acceptance 재실행 + 최종 상태' },
  ],
}

// ── 그래프 ─────────────────────────────────────────────────────────
//
//   선택 ─▶ 구현 ─▶ (범위) ─▶ 게이트(verify) ─▶ 검증(대조표 → review) ─▶ 기록(record) ─▶ 선택 …
//            ▲                  │실패              │반려
//            └──────────────────┴──────────────────┘  실패 사유를 다음 구현에 넣는다 (시도 한도 · 반복 감지는 원장이 판정)
//
//   구현 노드에서 스스로 정할 수 없는 설계 결정을 만나면 질문을 남기고 판단 대기로 빠진다.
//   기록 노드에서 위험 파일이면 기록하지 않고 사람 승인 대기로 빠진다.
//   막힘 · 승인 대기 · 판단 대기 기능은 다시 선택되지 않고, 그 변경은 치워서 보관된다.
//
//   커밋 없이 운용하면 구현자가 바꾼 파일을 그 기능의 범위로 적는다(claim). 게이트·검증·기록이 그 범위만 본다.
//   순차든 병렬이든 같다 — 다른 기능의 변경이 트리에 남아 있어도 누구 변경인지 가를 수 있다.
//
//   병렬(parallel ≥ 2) — 구현만 동시에, 게이트부터는 하나씩.
//     커밋 운용   각자 워크트리에서 구현해 harness/wip-<id> 에 커밋 → adopt 로 가져온다
//     커밋 없음   같은 작업 트리에서 구현하고 바꾼 파일을 claim
//
//   원장이 세지 않는 반복(명령 거부 · 응답 없음 · 범위 겹침 · 다시 열림)은 원장의 시도 한도에 걸리지 않는다.
//   같은 기능이 같은 노드에서 같은 결과로, 시도 횟수도 그대로인 채 두 번 연속이면 루프를 멈추고 사람에게 넘긴다.
//
//   경량(loop.mode: light) — 구현자 하나가 게이트(verify)까지 스스로 돌리며 고친다. 루프는 기록 한 번(게이트를 안 돌렸으면 기록이 돌린다)으로
//     검토 전(unreviewed)으로 남기고, 루프 끝에 독립 검증자 하나가 검토 전 기능을 한꺼번에 본다(연결된 MCP 로 화면도). 반려는 다시 연다.
//     순차로만 돈다. 기능당 에이전트가 구현자 1 + 실행기 2~3 이 되고, 검증자는 루프에 하나다.
//
//   단독(loop.mode: solo) — 구현자 하나가 기능 soloBatch 개를 차례로 구현하고, 기능마다 기록(게이트)을 스스로 돌려 검토 전으로 남긴다.
//     묶음마다: 사용량 tick → 고를 기능 확인 → 단독 구현자 → 뒤 원장. 기능별 결과는 구현자의 말이 아니라 앞뒤 원장으로 낸다.
//     묶음 안에서는 구현자가 기능마다 loop tick 으로 멈춤 요청 · 한도를 본다. 끝 검증 · 끝 점검은 경량과 같다(docs/design/solo-mode.md).
//     경량 비용의 절반이 기능마다 새로 뜬 구현자였다(비교 실험 r047 · r049 · r051 · r053 — 구현자 50%, 에이전트 89).
//
// 상태 전이와 지시문은 전부 harness CLI 가 만든다. 이 스크립트는 흐름만 제어한다.

// 세션의 작업 디렉터리가 프로젝트 루트가 아니어도 되도록, 루트를 받으면 거기서 명령을 실행한다.
const PROJECT_ROOT = (args && args.projectRoot) || ''
const HARNESS = PROJECT_ROOT ? `cd ${shellQuote(PROJECT_ROOT)} && .harness/bin/harness` : '.harness/bin/harness'
const MAX_ITERATIONS = (args && args.maxIterations) || 20
const BUDGET_FLOOR = 50000

// 원장은 필요한 필드만 읽는다. 전체에는 실패 출력 · 대조표가 실려 커지고, 명령 실행 에이전트가 옮기는 동안 걸러질 수 있다.
const SELECT_FIELDS = 'id,attempts,figma,recheck'         // 선택: 태그 · 시도 횟수 · 구현자 종류 · 게이트부터 다시 확인할지 (워크스페이스 프로젝트면 workspaces 도 — MCP 지시를 고른다)
const SUMMARY_FIELDS = 'id,status,lastFailure,question,askedAt,dependsOn,waitsFor,assumptions'   // 끝 요약 (dependsOn · waitsFor: 앞 기능 · 사람 작업을 기다리는 기능 · assumptions: 사람 대신 정한 것)
const SOLO_FIELDS = 'id,status,attempts'   // 단독: 묶음 앞뒤 원장 — 기능별 결과(구현자 종류는 묶음의 첫 기능으로 정한다)

// ── 스키마 ─────────────────────────────────────────────────────────
const COMMAND_RESULT = {
  type: 'object',
  properties: {
    exitCode: { type: 'integer' },
    stdout: { type: 'string', description: 'stdout 원문 그대로. 요약·해석 금지.' },
  },
  required: ['exitCode', 'stdout'],
}

const IMPLEMENTATION = {
  type: 'object',
  properties: {
    needsDecision: { type: 'boolean', description: '사람이 정해야 할 설계 결정 때문에 구현하지 않았으면 true' },
    question: { type: 'string', description: 'needsDecision 일 때: 사람에게 묻는 질문 하나와 선택지. 아니면 빈 문자열' },
    summary: { type: 'string', description: '무엇을 어떻게 바꿨는지 2~3문장' },
    filesChanged: { type: 'array', items: { type: 'string' }, description: '바꾸거나 만든 파일 경로 전부' },
    dispute: { type: 'string', description: '인수 시험이 요구와 맞지 않거나 어떤 구현으로도 통과할 수 없어 이의할 때: 어느 단언이 · 왜. 아니면 빈 문자열' },
  },
  required: ['needsDecision', 'question', 'summary', 'filesChanged'],
}

// 시험 주인: 판정을 스스로 남기고(feature settle) 무엇으로 했는지 돌려준다. 루프는 원장으로 확인한다.
const TEST_OWNER_RESULT = {
  type: 'object',
  properties: {
    verdict: { type: 'string', enum: ['fix', 'uphold', 'human'], description: '남긴 판정' },
    reason: { type: 'string', description: '판정 이유 한두 문장' },
    question: { type: 'string', description: 'human 일 때 사람에게 물을 것. 아니면 빈 문자열' },
  },
  required: ['verdict', 'reason', 'question'],
}

// 단독 구현자: 기능별 결과는 원장에서 읽는다. 구현자는 멈췄는지와 요약만 돌려준다.
const SOLO_RESULT = {
  type: 'object',
  properties: {
    stopped: { type: 'boolean', description: 'loop tick 에서 stopRequested 나 stop 이 true 여서 새 기능을 고르지 않고 끝냈으면 true' },
    stopRequested: { type: 'boolean', description: '그중 stopRequested(사람의 멈춤 요청)가 true 였으면 true' },
    summary: { type: 'string', description: '무엇을 했는지 2~3문장' },
  },
  required: ['stopped', 'stopRequested', 'summary'],
}

// 워크트리에서 구현할 때는 결과 브랜치를 함께 돌려준다
const ISOLATED_IMPLEMENTATION = {
  type: 'object',
  properties: {
    ...IMPLEMENTATION.properties,
    branch: { type: 'string', description: '구현을 커밋한 브랜치 이름. needsDecision 이면 빈 문자열' },
  },
  required: [...IMPLEMENTATION.required, 'branch'],
}

// 검증자는 대조표(형식은 review/protocol.md)를 .harness/verdicts/<id>.json 에 저장하고, 저장했는지와 요약만 돌려준다.
// 루프는 그 파일로 제출한다 — 사람이 띄운 검증과 같은 경로. 승인·반려는 하네스가 대조표로 정한다(lib/verdict.sh).
const REVIEW_RESULT = {
  type: 'object',
  properties: {
    verdictWritten: { type: 'boolean', description: '대조표를 .harness/verdicts/<기능 id>.json 에 저장했는가' },
    summary: { type: 'string', description: '한 줄 요약' },
  },
  required: ['verdictWritten', 'summary'],
}
// 검증자가 응답하지 않거나 저장하지 못했으면 빈 대조표를 낸다. 하네스가 "빠진 항목" 으로 반려한다.
const NO_VERDICT = { checks: [], summary: '검증자 응답 없음' }

// ── 에이전트 ───────────────────────────────────────────────────────
function shellQuote(text) {
  return "'" + String(text).replace(/'/g, "'\\''") + "'"
}

let currentPhase = 'Preflight'

// 플러그인이 켜져 있으면 preflight 가 하네스 전용 에이전트 이름을 준다 (도구를 필요한 것만 가진 정의).
// 호출하는 쪽(loop run · 스킬)이 이미 preflight 를 돌렸으면 args.agents 로 받아 preflight 부터 쓴다.
// 없으면 기본 에이전트를 쓴다.
let AGENTS = (args && args.agents) || {}

// 하네스 CLI 는 프로젝트 설정만 보고 이름을 준다. 이 세션에 플러그인이 없으면(다른 저장소에서 연 세션 등)
// 그 정의를 띄우지 못한다. 그때는 기본 에이전트로 다시 띄우고, 이번 실행 동안 전용 정의를 쓰지 않는다.
let agentsUnavailable = false
let agentsFallback = ''   // 전용 에이전트를 띄우지 못한 이유 — 결과와 보고서에 남긴다(현장 보고 H13: 설치된 플러그인이 낡으면 매번 이렇게 돈다)
async function spawn(prompt, opts, role) {
  const agentType = role && !agentsUnavailable ? AGENTS[role] : undefined
  if (!agentType) return agent(prompt, opts)
  try {
    return await agent(prompt, { ...opts, agentType })
  } catch (error) {
    log(`전용 에이전트 ${agentType} 를 띄우지 못했다 — 기본 에이전트로 바꾼다 (${(error && error.message) || error})`)
    agentsUnavailable = true
    agentsFallback = `${agentType}: ${(error && error.message) || error}`
    return agent(prompt, opts)
  }
}

// Figma 화면이 붙은 기능은 Figma MCP 를 가진 정의로 띄운다. 그 정의가 없으면(조건 미달) 기본 에이전트.
// 실제 화면을 MCP 로 확인하라는 지시(runtimeHints)가 붙은 검증은 그 MCP 만 가진 화면 확인 검증자(browserReviewer)로.
//   사전 점검이 그 이름을 주지 않았으면(지시의 MCP 를 그 정의가 갖지 않음 · 플러그인 없음) spawn 이 기본 에이전트로 띄운다.
//   Figma 화면이면서 화면 확인 지시도 붙은 기능은 두 MCP 를 다 가진 정의가 없어 기본 에이전트로.
function implementerOf(feature) { return feature.figma ? 'figmaImplementer' : 'implementer' }
function reviewerOf(feature) {
  if (hintsFor(feature).length) return feature.figma ? null : 'browserReviewer'
  return feature.figma ? 'figmaReviewer' : 'reviewer'
}

// ── 결정론 노드: harness CLI 한 줄 실행 ──────────────────────────────
function lastJsonLine(stdout) {
  const text = String(stdout || '').trim()
  const lines = text.split('\n').reverse()
  for (const line of lines) {
    try { return JSON.parse(line) } catch (e) { /* JSON 이 아닌 줄은 건너뛴다 */ }
  }
  // 실행기(모델)가 한 줄 JSON 을 옮겨 적다 토큰 사이에 줄을 바꿀 때가 있다 — 실험에서 haiku 실행기가 1,488자 사전 점검 결과를
  //   두 줄로 나눠 "응답 없음" 으로 사전 점검이 실패했다(docs/field-reports/found-by-harness-2.md 33). 토큰 사이 줄바꿈은 JSON 이 허용하니
  //   한 줄씩이 안 되면 첫 '{' 부터 전체를 한 번 더 읽는다.
  const start = text.indexOf('{')
  if (start >= 0) { try { return JSON.parse(text.slice(start)) } catch (e) { /* 그래도 아니면 없다 */ } }
  return null
}

async function runHarness(command, label) {
  const result = await spawn(
    [
      '다음 셸 명령 하나만 Bash 도구로 그대로 실행하라.',
      '다른 명령을 실행하거나 파일을 수정하지 마라. 결과를 해석하지 말고 exitCode 와 stdout 원문을 반환하라.',
      '',
      `${HARNESS} ${command}`,
    ].join('\n'),
    { label, phase: currentPhase, schema: COMMAND_RESULT, effort: 'low', ...modelFor('runner') },
    'runner'
  )
  return result ? lastJsonLine(result.stdout) : null
}

// 응답이 없거나 명령이 거부됐을 때만 원장을 다시 읽는다. 명령은 끝났는데 응답만 잃었을 수 있다.
function lostReply(reply) { return !reply || reply.result === 'error' }

async function ledgerStatus(feature) {
  const found = await runHarness(`feature show ${feature.id} --fields status --json`, `원장:${feature.id}`)
  return found && found.status ? found.status : null
}

// 답을 잃었는데 원장이 이미 wanted 상태면 그 단계는 된 것이다 — 이어 간다.
async function reached(feature, reply, wanted) {
  return lostReply(reply) && (await ledgerStatus(feature)) === wanted
}

// ── 프롬프트 ───────────────────────────────────────────────────────
// 구현자·검증자 프롬프트는 harness prompt 가 만든다(루프·스킬·사람이 같은 것을 쓴다).
// 에이전트가 그 명령을 직접 실행해 받아 간다. 긴 프롬프트를 다른 에이전트가 중계하지 않게.
const WHERE = PROJECT_ROOT ? `프로젝트 루트는 ${PROJECT_ROOT} 다. 파일 경로와 명령은 이 루트 기준이다.` : ''

function implementPrompt(feature, mode) {
  return [
    `너는 기능 ${feature.id} 을 구현하는 코더다.`,
    WHERE,
    `먼저 \`${HARNESS} feature start ${feature.id} --mode ${mode}\` 를 실행하고, 출력된 지시를 그대로 따른다.`,
  ].filter(Boolean).join('\n')
}

// 사전 점검에서 연결된 MCP 만 검증 지시로 붙인다. 없으면 지시도 없다.
let runtimeHints = []

// 워크스페이스 프로젝트면 MCP 마다 그것을 권한 설정(workspaces, 루트는 -)이 달려 온다.
// 그 워크스페이스의 기능에만 지시를 붙인다 — 게이트가 돈 워크스페이스(선언 ∪ 건드린 곳, verify 결과)가 있으면 그것, 없으면 선언.
// 태그가 없거나 루트가 권한 것은 모든 기능에 붙인다(워크스페이스가 없는 프로젝트는 지금처럼 전부).
function hintsFor(feature) {
  const declared = feature.gateWorkspaces || feature.workspaces || []
  return runtimeHints
    .filter((m) => !m.workspaces || m.workspaces.includes('-') || m.workspaces.some((w) => declared.includes(w)))
    .map((m) => m.reviewHint)
}

function reviewPrompt(feature) {
  const hints = hintsFor(feature)
  const runtime = hints.length
    ? ['', '[런타임 확인 — 연결된 MCP]', ...hints.map((h) => `- ${h}`)].join('\n')
    : ''
  return [
    `너는 기능 ${feature.id} 을 구현하지 않은 독립 검증자다.`,
    WHERE,
    `먼저 \`${HARNESS} prompt review ${feature.id} --mode loop\` 를 실행하고, 출력된 프로토콜대로 대조표를 낸다.`,
    runtime,
  ].filter(Boolean).join('\n')
}

// ── 노드 ───────────────────────────────────────────────────────────
function tagOf(feature) { return `${feature.id}#${feature.attempts + 1}` }
function stepOf(feature, iteration) { return { iteration, feature: feature.id, attempt: feature.attempts + 1 } }

// 노드가 다음으로 넘기지 못했을 때의 기록. 명령이 거부했으면 result 는 error, 응답이 없으면 no-response.
function stopped(step, node, reply, field = 'status') {
  return {
    ...step,
    node,
    result: reply ? (reply[field] || reply.result) : 'no-response',
    reason: reply ? reply.reason || '' : '',
  }
}

// 구현자가 판단을 요청했으면 원장에 질문을 남긴다. 요청하지 않았으면 null.
async function askIfNeeded(feature, work, iteration) {
  if (!(work && work.needsDecision && work.question)) return null
  const asked = await runHarness(`feature ask ${feature.id} --question ${shellQuote(work.question)} --json`, `질문:${tagOf(feature)}`)
  return { ...stepOf(feature, iteration), node: 'implement', result: asked ? asked.status || asked.result : 'no-response', reason: work.question }
}

// 구현자가 인수 시험에 이의했으면 원장에 이의를 남긴다(변경은 하네스가 보관한다). 이의하지 않았으면 null.
//   판단 요청과 같은 길이다 — 구현자는 결과에 적기만 하고, 명령은 메인 작업 트리에서 하네스가 부른다(워크트리 구현도 같다).
async function disputeIfNeeded(feature, work, iteration) {
  if (!(work && work.dispute)) return null
  const disputed = await runHarness(`feature dispute ${feature.id} --reason ${shellQuote(work.dispute)} --json`, `이의:${tagOf(feature)}`)
  return { ...stepOf(feature, iteration), node: 'implement', result: disputed ? disputed.status || disputed.result : 'no-response', reason: work.dispute }
}

// 시험 주인: 바퀴 처음에 이의(disputed, 시험 주인을 기다림)마다 구현하지 않은 에이전트를 띄운다(docs/design/acceptance-disputes.md D5).
//   시험 주인이 판정을 스스로 남긴다(feature settle). 원장이 아직 이의 중이면 사람에게 넘긴다 — human 판정이거나, 응답하지 못했거나,
//   판정을 남기지 못한 것이다(fix 인데 시험을 고치지 않았다 등). 같은 이의를 다음 바퀴에 다시 띄우지 않게 끝을 짓는다.
//   검증자와 같은 모델 · 노력이다 — 시험이 요구와 맞는지 읽는 일이다.
function testOwnerPrompt(id) {
  return [
    `너는 기능 ${id} 의 인수 시험을 판정하는 시험 주인이다. 이 기능을 구현하지 않았다.`,
    WHERE,
    `먼저 \`${HARNESS} prompt test-owner ${id}\` 를 실행하고, 출력된 지시를 그대로 따른다.`,
  ].filter(Boolean).join('\n')
}

async function settleDisputes(ids, iteration) {
  const outcomes = []
  for (const id of ids) {
    const opts = { label: `시험 주인:${id}`, phase: 'Loop', schema: TEST_OWNER_RESULT, ...effortFor('reviewer'), ...modelFor('reviewer') }
    let owner = await spawn(testOwnerPrompt(id), opts, 'testOwner')
    if (owner === null) owner = await spawn(testOwnerPrompt(id), opts, 'testOwner')   // 에이전트 오류 — 한 번 다시
    const status = await ledgerStatus({ id })
    const step = { iteration, feature: id, attempt: 0, node: 'test-owner' }
    if (status !== 'disputed') {
      outcomes.push({ ...step, result: owner ? `settled-${owner.verdict}` : status || 'no-response', reason: owner ? owner.reason : '응답을 잃었지만 원장에 판정이 남았다' })
      continue
    }
    const why = !owner ? '시험 주인이 응답하지 못했다(에이전트 오류 두 번)'
      : owner.verdict === 'human' ? owner.reason
      : `시험 주인의 판정(${owner.verdict})이 남지 않았다 — ${owner.reason}`
    const question = owner && owner.question ? ` --question ${shellQuote(owner.question)}` : ''
    await runHarness(`feature settle ${id} --verdict human --reason ${shellQuote(why)}${question} --json`, `사람에게:${id}`)
    outcomes.push({ ...step, result: 'needs-human', reason: why })
  }
  return outcomes
}

// 커밋 없이 운용할 때: 같은 트리에서 구현했으니, 바꾼 파일을 그 기능의 범위로 적는다. 된 것이면 null.
// 다른 기능의 범위와 겹치면 이번 바퀴에는 게이트로 가지 않는다 (앞 기능이 기록된 뒤 다시 구현).
async function claimChangedFiles(feature, work, iteration) {
  const files = (work && work.filesChanged) || []
  if (!files.length) return null
  const claimed = await runHarness(`feature claim ${feature.id} --files ${shellQuote(files.join(','))} --json`, `범위:${tagOf(feature)}`)
  if (claimed && claimed.result === 'claimed') return null
  return stopped(stepOf(feature, iteration), 'claim', claimed, 'result')
}

// 게이트 → 검증 → 기록. 변경이 이미 메인 작업 트리에 있어야 한다.
async function gateReviewRecord(feature, iteration) {
  const tag = tagOf(feature)
  const step = stepOf(feature, iteration)

  const gate = await runHarness(`feature verify ${feature.id} --json`, `게이트:${tag}`)
  if (!(gate && gate.result === 'pass') && !(await reached(feature, gate, 'verified'))) {
    return stopped(step, 'gate', gate)
  }
  if (gate && Array.isArray(gate.workspaces)) feature.gateWorkspaces = gate.workspaces

  const reviewOpts = { label: `검증:${tag}`, phase: 'Loop', schema: REVIEW_RESULT, ...effortFor('reviewer'), ...modelFor('reviewer') }
  let review = await spawn(reviewPrompt(feature), reviewOpts, reviewerOf(feature))
  // 검증자 에이전트가 죽었으면(API 오류 — agent() 가 null) 빈 대조표를 내지 않는다. 내면 "빠진 항목" 반려로 시도를 세고, 다음 구현자는
  //   자기 잘못이 아닌 사유를 받으며, 두 번이면 막힌다. 한 번 다시 띄우고, 그래도 없으면 반려로 세지 않고 멈춘다 — 기능은 verified 로
  //   남아 다음 실행이 검증부터 한다. mosonlab/anneal 이 공급자 용량 거절을 에이전트 실패로 세던 것을 고친 것과 같다(docs/research/anneal.md).
  //   검증자가 일은 했지만 저장하지 못한 경우(verdictWritten: false)는 그대로 빈 대조표다 — 그건 검증자의 실패다.
  if (review === null) {
    log(`${feature.id}: 검증자가 응답하지 못했다(에이전트 오류) — 한 번 다시 띄운다`)
    review = await spawn(reviewPrompt(feature), reviewOpts, reviewerOf(feature))
    if (review === null) {
      return { ...step, node: 'review', result: 'reviewer-unavailable', halt: true,
        reason: '검증자 에이전트가 두 번 응답하지 못했다(공급자 오류로 보인다) — 반려로 세지 않았다. 기능은 verified 로 남아 다음 실행이 검증부터 한다' }
    }
  }
  const submit = review && review.verdictWritten
    ? `feature review ${feature.id} --verdict-file ${shellQuote(`.harness/verdicts/${feature.id}.json`)} --json`
    : `feature review ${feature.id} --verdict-json ${shellQuote(JSON.stringify(NO_VERDICT))} --json`
  const reviewed = await submitVerdict(feature, submit, tag)
  if (reviewed.notRecorded) {
    // 판정이 원장에 적히지 않으면 이 기능은 verified 로 남아 다시 고르지 않는다. 다른 기능으로 넘어가면 그 위에 쌓이니 멈춘다.
    return { ...step, node: 'review', result: 'not-recorded', halt: true,
      reason: `대조표를 원장에 적지 못했다(${reviewed.why}) — 사람이 제출한다: harness feature review ${feature.id} --verdict-file .harness/verdicts/${feature.id}.json` }
  }
  if (!(reviewed.reply && reviewed.reply.result === 'approve') && !(await reached(feature, reviewed.reply, 'reviewed'))) {
    return stopped(step, 'review', reviewed.reply)
  }

  const recorded = await runHarness(`feature record ${feature.id} --json`, `기록:${tag}`)
  if (await reached(feature, recorded, 'passing')) return { ...step, node: 'record', result: 'passing', reason: '응답을 잃었지만 원장에 기록됨' }
  return stopped(step, 'record', recorded, 'result')
}

// 제출 명령이 응답 없이 끝났거나 거부됐는데 원장이 아직 verified 면 적히지 않은 것이다. 한 번 더 내고, 그래도면 notRecorded.
async function submitVerdict(feature, command, tag) {
  let reply = null
  for (let attempt = 1; attempt <= 2; attempt++) {
    reply = await runHarness(command, attempt === 1 ? `판정:${tag}` : `판정 다시:${tag}`)
    if (!lostReply(reply) || (await ledgerStatus(feature)) !== 'verified') return { reply }
  }
  return { reply, notRecorded: true, why: reply ? reply.reason || reply.result : '응답 없음' }
}

function implement(feature, mode, schema, extra = {}) {
  return spawn(implementPrompt(feature, mode), { label: `구현:${tagOf(feature)}`, phase: 'Loop', schema, ...extra, ...effortFor('implementer'), ...modelFor('implementer') }, implementerOf(feature))
}

// loop.effort 에 정한 값만 넘긴다. 없으면 루프를 띄운 세션의 값을 따른다.
let EFFORT = {}
function effortFor(role) { return EFFORT[role] ? { effort: EFFORT[role] } : {} }
// 역할별 모델(loop.models). 비면 세션 모델. 실행기는 명령 원문만 돌려주니 가벼운 모델로 충분하다(현장 보고 Q P2-6)
// 호출하는 쪽(loop run · 스킬)이 args.models 로 넘기면 사전 점검을 돌리는 첫 실행기부터 그 모델이다 — 넘기지 않던 때는
//   preflight 실행기만 세션 모델(opus)로 돌았다(현장 실행 기록, docs/research/worker-session-cost.md).
let MODELS = (args && args.models) || {}
function modelFor(role) { return MODELS[role] ? { model: MODELS[role] } : {} }

// 범위를 판단 요청보다 먼저 적는다. 판단 대기로 떠나며 보관할 때 그 기능의 파일만 치우게.
//   커밋 운용에는 범위가 없다(트리가 깨끗한 데서 한 기능씩 · 병렬은 워크트리).
async function claimThenAsk(feature, work, iteration, autoCommit) {
  return (autoCommit ? null : await claimChangedFiles(feature, work, iteration))
    || (await askIfNeeded(feature, work, iteration))
    || disputeIfNeeded(feature, work, iteration)
}

// ── 한 바퀴: 순차 ──────────────────────────────────────────────────
// 검증 뒤 바뀌어 다시 연 기능(recheck)은 코드가 이미 기록돼 있다. 구현자를 띄우지 않고 게이트 · 검증부터 한다.
//   실패하면 원장이 recheck 를 지우고 반려 사유를 남기므로, 다음 바퀴에는 그 사유를 들고 구현한다.
const RECHECK = { needsDecision: false, question: '', summary: '구현 없이 다시 확인', filesChanged: [] }
function recheckOnly(feature) {
  if (feature.recheck) log(`${feature.id}: 검증 뒤 바뀌어 다시 열렸다 — 구현 없이 게이트 · 검증부터 (${feature.recheck})`)
  return Boolean(feature.recheck)
}

// ── 한 바퀴: 단독 ──────────────────────────────────────────────────
// 구현자 하나가 기능 soloBatch 개를 차례로(시작 → 구현 → 기록) 한다. 기능별 결과는 앞뒤 원장을 견줘 낸다 — 구현자의 보고는 틀릴 수 있고
//   원장은 하네스가 쓴다(docs/design/solo-mode.md D3). 원장이 하나도 바뀌지 않았으면 진전 없음으로 루프를 멈춘다(같은 묶음을 되풀이하지 않게).
//   멈춤 요청 · 한도를 보고 바로 끝낸 묶음은 진전이 없어도 멈춤으로 치지 않는다 — 루프의 다음 tick · 멈춤이 끝을 정한다.
let soloLedger = null   // 직전 묶음 뒤 원장 — 다음 묶음의 앞 원장(그 사이 원장을 바꾸는 노드가 없다)
let SOLO_BATCH = 1

// 묶음은 첫 기능과 같은 종류(구현자 종류 · 워크스페이스)끼리만 — prompt solo --like 가 feature next --like 를 지시한다(context-budget R7)
function soloPrompt(first) {
  return [
    `너는 이 저장소의 남은 기능을 최대 ${SOLO_BATCH}개까지 차례로 구현하는 코더다(단독 모드).`,
    WHERE,
    `먼저 \`${HARNESS} prompt solo --limit ${SOLO_BATCH} --like ${first}\` 를 실행하고, 출력된 지시를 그대로 따른다.`,
  ].filter(Boolean).join('\n')
}

async function soloLedgerRows(label) {
  const rows = await runHarness(`feature list --json --fields ${SOLO_FIELDS}`, label)
  return Array.isArray(rows) ? rows : null
}

async function runSolo(iteration, first) {
  const before = soloLedger || await soloLedgerRows(`원장#${iteration}`)
  // 묶음이 첫 기능과 같은 종류끼리라 구현자 종류도 첫 기능으로 정한다. 예전에는 남은 기능 하나라도 Figma 면 묶음 전체가 Figma 구현자였다
  const work = await spawn(soloPrompt(first.id), { label: `구현(단독)#${iteration}`, phase: 'Loop', schema: SOLO_RESULT, ...effortFor('implementer'), ...modelFor('implementer') },
    implementerOf(first))
  const after = await soloLedgerRows(`원장 뒤#${iteration}`)
  soloLedger = after
  const stopRequested = Boolean(work && work.stopRequested)
  if (!before || !after) {
    return { stopRequested, outcomes: [{ iteration, feature: '(단독)', attempt: 0, node: 'solo', result: 'ledger-unreadable', reason: '묶음 앞뒤 원장을 읽지 못해 기능별 결과를 낼 수 없다' }] }
  }
  const prior = new Map(before.map((f) => [f.id, f]))
  const outcomes = after
    .filter((f) => { const p = prior.get(f.id); return !p || p.status !== f.status || p.attempts !== f.attempts })
    .map((f) => ({ iteration, feature: f.id, attempt: f.attempts, node: 'solo', result: f.status, reason: '' }))
  if (outcomes.length === 0 && !(work && work.stopped)) {
    outcomes.push({ iteration, feature: '(단독)', attempt: 0, node: 'solo', result: work ? 'no-progress' : 'no-response', halt: true,
      reason: work ? `단독 구현자가 원장을 하나도 바꾸지 못했다 — ${work.summary || ''}` : '단독 구현자가 응답하지 못했다(에이전트 오류) — 진행 중 기능은 loop run 이 끝날 때 보관된다' })
  }
  return { stopRequested, outcomes }
}

// ── 한 바퀴: 경량 ──────────────────────────────────────────────────
// 구현자가 게이트까지 돌렸다. 기록 명령이 게이트를 통과한 기능을 검토 전으로 기록한다(구현자가 게이트를 돌리지 않았으면 기록이 돌린다).
//   커밋 없이 운용하면 구현자가 바꾼 파일을 기록 명령에 함께 넘겨 범위 적기와 기록을 실행기 한 번에 한다(판단 요청이면 따로 적고 묻는다).
async function runLight(feature, iteration, autoCommit) {
  let files = ''
  if (!recheckOnly(feature)) {
    const work = await implement(feature, 'light', IMPLEMENTATION)
    if (work && (work.needsDecision || work.dispute)) return claimThenAsk(feature, work, iteration, autoCommit)
    const changed = (work && work.filesChanged) || []
    if (!autoCommit && changed.length) files = ` --files ${shellQuote(changed.join(','))}`
  }
  const step = stepOf(feature, iteration)
  const recorded = await runHarness(`feature record ${feature.id}${files} --json`, `기록:${tagOf(feature)}`)
  if (recorded && recorded.result === 'passing') return { ...step, node: 'record', result: 'passing' }
  if (await reached(feature, recorded, 'passing')) return { ...step, node: 'record', result: 'passing', reason: '응답을 잃었지만 원장에 기록됨' }
  if (recorded && recorded.result === 'fail') return stopped(step, 'gate', recorded)
  return stopped(step, 'record', recorded, 'result')
}

const BATCH_REVIEW_RESULT = {
  type: 'object',
  properties: {
    saved: { type: 'array', items: { type: 'string' }, description: '대조표를 .harness/verdicts/<id>.json 에 저장한 기능 id' },
    summary: { type: 'string', description: '한 줄 요약' },
  },
  required: ['saved', 'summary'],
}

function batchReviewPrompt(ids) {
  const hints = runtimeHints.map((m) => m.reviewHint)
  const only = ids ? ` --ids ${ids.join(',')}` : ''
  return [
    '너는 이 루프에서 기록된 기능들을 구현하지 않은 독립 검증자다.',
    WHERE,
    `먼저 \`${HARNESS} prompt review --batch --mode loop${only}\` 를 실행하고, 출력된 프로토콜대로 기능마다 대조표를 낸다.`,
    hints.length ? ['', '[런타임 확인 — 연결된 MCP]', ...hints.map((h) => `- ${h}`)].join('\n') : '',
  ].filter(Boolean).join('\n')
}

// 경량: 검토 전으로 기록된 기능 id
async function unreviewedIds() {
  const listed = await runHarness('feature list --json --fields id,unreviewed', '검토 전')
  return (Array.isArray(listed) ? listed : []).filter((f) => f.unreviewed).map((f) => f.id)
}

// 경량 · 단독: 검토 전 기능을 독립 검증자가 한꺼번에 보고, 하네스가 기능마다 판정한다 → [{id, result, reason}] | null
//   REVIEW_CHUNK(사전 점검 — 예산 ÷ 기능당 검증 문맥, context-budget R4)이 있으면 그만큼씩 나눠 검증자를 차례로 띄운다. 없으면 하나가 전부
async function reviewBatch(unreviewed, label) {
  if (REVIEW_CHUNK > 0 && unreviewed.length > REVIEW_CHUNK) {
    let all = []
    for (let i = 0; i < unreviewed.length; i += REVIEW_CHUNK) {
      const part = await reviewChunk(unreviewed.slice(i, i + REVIEW_CHUNK), `${label} · ${i / REVIEW_CHUNK + 1}/${Math.ceil(unreviewed.length / REVIEW_CHUNK)}`)
      if (!part) return all.length ? all : null
      all = all.concat(part)
    }
    return all
  }
  return reviewChunk(unreviewed, label, false)
}

async function reviewChunk(ids, label, split = true) {
  currentPhase = 'Review'
  phase('Review')
  // 화면을 실제로 봐야 하면(연결된 MCP) 그 MCP 만 가진 화면 확인 검증자로 — 없으면 spawn 이 기본 에이전트로 띄운다
  await spawn(batchReviewPrompt(split ? ids : null), { label: `묶음 검증(${ids.length})${label}`, phase: 'Review', schema: BATCH_REVIEW_RESULT, ...effortFor('reviewer'), ...modelFor('reviewer') },
    runtimeHints.length ? 'browserReviewer' : 'reviewer')
  const submitted = await runHarness(`feature review-batch --json${split ? ` --ids ${ids.join(',')}` : ''}`, '묶음 제출')
  const reviews = submitted && Array.isArray(submitted.reviews) ? submitted.reviews : null
  if (reviews) {
    const rejected = reviews.filter((r) => r.result === 'reject')
    log(`묶음 검증${label}: 승인 ${reviews.filter((r) => r.result === 'approve').length} · 반려 ${rejected.length}`
      + (rejected.length ? ` (${rejected.map((r) => r.id).join(', ')} — 다시 열었다. 다음 구현이 사유를 들고 고친다)` : '')
      + (reviews.some((r) => r.result === 'missing') ? ` · 대조표 없음 ${reviews.filter((r) => r.result === 'missing').map((r) => r.id).join(', ')}(검토 전으로 남는다)` : ''))
  }
  return reviews
}

async function runSequential(feature, iteration, autoCommit) {
  if (recheckOnly(feature)) return gateReviewRecord(feature, iteration)
  const work = await implement(feature, 'sequential', IMPLEMENTATION)
  return (await claimThenAsk(feature, work, iteration, autoCommit)) || gateReviewRecord(feature, iteration)
}

// ── 한 바퀴: 병렬 ──────────────────────────────────────────────────
// 커밋 운용: 각자 워크트리에서 구현하고, 결과 브랜치를 하나씩 가져온다. 실패면 그 결과를, 아니면 null.
async function bringInFromWorktree(feature, work, iteration) {
  const branch = (work && work.branch) || `harness/wip-${feature.id}`
  const adopted = await runHarness(`feature adopt ${feature.id} ${shellQuote(branch)} --json`, `가져오기:${tagOf(feature)}`)
  if (adopted && adopted.result === 'adopted') return null
  return stopped(stepOf(feature, iteration), 'adopt', adopted)
}

async function runParallel(batch, iteration, autoCommit) {
  const mode = autoCommit ? 'isolated' : 'shared'
  const schema = autoCommit ? ISOLATED_IMPLEMENTATION : IMPLEMENTATION
  const extra = autoCommit ? { isolation: 'worktree' } : {}
  const rechecks = batch.map(recheckOnly)
  const works = await parallel(batch.map((feature, i) => () => (rechecks[i] ? Promise.resolve(RECHECK) : implement(feature, mode, schema, extra))))

  // 같은 트리면 게이트 전에 모두의 범위를 먼저 적는다. 앞 기능이 기록되면 범위가 풀려서,
  // 하나씩 적으면 겹친 파일이 앞 기능의 변경으로 기록된다.
  const outcomes = []
  const ready = []
  for (let i = 0; i < batch.length; i++) {
    const feature = batch[i]
    const held = await claimThenAsk(feature, works[i], iteration, autoCommit)
    if (held) { outcomes.push(held); continue }
    ready.push({ feature, work: works[i] })
  }
  for (const { feature, work } of ready) {
    const failed = autoCommit && !feature.recheck ? await bringInFromWorktree(feature, work, iteration) : null
    outcomes.push(failed || await gateReviewRecord(feature, iteration))
  }
  return outcomes
}

// ── 원장이 세지 않는 반복 ───────────────────────────────────────────
// 시도 횟수(attempt)가 키에 들어 있다. 원장이 실패를 세면 키가 달라지고, 그 반복은 원장의 한도가 맡는다.
const lastOutcomeOf = {}
function repeatsWithoutProgress(outcome) {
  const key = [outcome.node, outcome.result, outcome.reason, outcome.attempt].join('\u0000')
  const repeated = lastOutcomeOf[outcome.feature] === key
  lastOutcomeOf[outcome.feature] = key
  return repeated
}

// ── 실행 ───────────────────────────────────────────────────────────
phase('Preflight')
const preflight = await runHarness('feature preflight --json', 'preflight')
if (!preflight || !preflight.ok) {
  const problems = preflight ? preflight.problems || [preflight.reason] : ['응답 없음']
  log('preflight 실패 — 루프를 시작하지 않는다.')
  // 끝 기록(loop-end)을 남긴다 — 없으면 loop run 이 이 실행을 "끊긴 실행" 으로 보고 진행 중 기능을 보관하고 종료 1 로 끝냈다
  //   (워크플로우 문서를 쓰며 찾음 — commands/loop.sh run_once 는 loop-end 가 늘었는지로 끝까지 돌았는지 본다)
  await runHarness(`trace report --stop-reason preflight-failed --reason ${shellQuote(problems.join(' · '))} --json`, '보고서')
  return { stopReason: 'preflight-failed', problems }
}
for (const note of preflight.notes || []) log(note)
const AUTO_COMMIT = preflight.autoCommit !== false
AGENTS = preflight.agents || {}
EFFORT = preflight.effort || {}
MODELS = preflight.models || MODELS
if (preflight.models) log(`모델: 실행기 ${MODELS.runner || '세션 모델'} · 구현 ${MODELS.implementer || '세션 모델'} · 검증 ${MODELS.reviewer || '세션 모델'}`)
if (preflight.effort) log(`추론 노력: 구현 ${EFFORT.implementer || '세션 값'} · 검증 ${EFFORT.reviewer || '세션 값'}`)
if (AGENTS.implementer && !agentsUnavailable) log('하네스 전용 에이전트 사용 (도구를 필요한 것만 가진 정의)')
const mcp = Array.isArray(preflight.mcp) ? preflight.mcp : []
runtimeHints = mcp.filter((m) => m.state === 'connected' && m.reviewHint)
const selectFields = preflight.workspaces ? `${SELECT_FIELDS},workspaces` : SELECT_FIELDS
const mcpSuggestions = mcp.filter((m) => m.state !== 'connected')
  .map((m) => ({ name: m.name, state: m.state, purpose: m.purpose, install: m.install }))
if (runtimeHints.length) log(`런타임 검증 MCP 연결됨: ${mcp.filter((m) => m.state === 'connected').map((m) => m.name).join(', ')}`)

const MODE = preflight.mode === 'light' || preflight.mode === 'solo' ? preflight.mode : 'standard'
const LIGHT = MODE === 'light'
const SOLO = MODE === 'solo'
const DEFERRED = LIGHT || SOLO   // 검증을 루프 끝으로 미루는 모드 — 검토 전 기록 · 묶음 검증
const REVIEW_CHUNK = Math.max(0, Number(preflight.reviewChunk) || 0)   // 묶음 검증 한 번의 기능 수(0 = 나누지 않는다, context-budget R4)
if (SOLO) SOLO_BATCH = Math.max(1, Number(preflight.soloBatch) || 1)   // 사전 점검이 정한 수(auto 면 잰 값) — 없으면 넘치지 않는 쪽 1
const PARALLEL = DEFERRED ? 1 : Math.max(1, Number((args && args.parallel) || preflight.parallel || 1))
if (LIGHT) log('경량 모드: 구현자가 게이트까지 돌리고 검토 전으로 기록한다 — 독립 검증은 루프 끝에 한꺼번에')
if (SOLO) log(`단독 모드: 구현자 하나가 기능 ${SOLO_BATCH}개씩 차례로 구현 · 기록한다(검토 전) — 독립 검증은 루프 끝에 한꺼번에`)
if (PARALLEL > 1) log(`병렬 모드: 한 바퀴에 최대 ${PARALLEL}개 기능 동시 구현 (${AUTO_COMMIT ? '워크트리' : '같은 트리 + 범위'})`)
if (!AUTO_COMMIT) log('커밋 없이 운용: 기록은 원장과 기준선에만 남는다')

// 경량 · 단독: 앞 실행이 남긴 검토 전 기능이 있으면 새 기능을 고르기 전에 묶음 검증부터 한다. 사용량 몫으로 끝난 실행은 끝의 묶음 검증을
//   건너뛰었고, 다음 실행도 몫을 다 쓰고 같은 이유로 끝나 검토 전이 계속 쌓였다(현장 보고 AA1: 11개). 이번 실행은 사전 점검이
//   사용량을 통과했으니 돌 여유가 있다. 반려된 기능은 이번 실행의 바퀴가 사유를 들고 고친다.
let leftoverReview = null
if (DEFERRED) {
  const leftover = await unreviewedIds()
  if (leftover.length) {
    log(`앞 실행이 남긴 검토 전 ${leftover.length}개(${leftover.join(', ')}) — 새 기능을 고르기 전에 묶음 검증부터 한다`)
    leftoverReview = await reviewBatch(leftover, ' · 앞 실행 몫')
  }
}

currentPhase = 'Loop'
phase('Loop')
const steps = []
let stopReason = 'max-iterations'
let stuck = null
let usage = null
// 바퀴 사이 사용량이 가장 많이 오른 폭(%p). 기준(usageStopPercent) 아래여도 지금 + 이 폭이 100 에 닿으면 다음 기능을 시작하지 않는다 —
// 기능 하나가 세션의 10% 넘게 써서 기준 아래에서 시작한 기능이 도중에 계정 한도에 걸렸다(현장 보고 N). 세션이 리셋돼 내려간 바퀴는 세지 않는다.
let lastHighest = null
let largestStep = 0
let projectedStop = false
// 이 루프가 쓴 세션 사용량(%p). loop.usageBudgetPercent 가 있으면 그 안에서만 돈다 — 같은 계정의 다른 저장소 루프 몫을 남긴다(현장 보고 O6).
// 계정 사용량만 보이므로 같은 시간에 다른 세션이 쓴 몫도 들어간다. 리셋으로 내려간 바퀴는 세지 않는다.
let lastSession = null
let usedPercent = 0
let largestSessionStep = 0
let budgetStop = null
const sessionPercentOf = (u) => {
  const line = (u.limits || []).find((l) => l.name === 'Current session')
  return line ? Number(line.percent) : Number(u.highest)
}
for (let iteration = 1; iteration <= MAX_ITERATIONS && !stuck; iteration++) {
  if (budget.total && budget.remaining() < BUDGET_FLOOR) { stopReason = 'budget'; break }
  // 요금제 사용량(모델 호출 없음). 읽지 못하면 멈추지 않는다. 한도에 걸려 기능 중간에 끊기기 전에 멈춘다.
  // 사람이 멈춤을 요청했으면(loop stop) 다음 기능을 시작하지 않는다. 사용량과 같은 명령으로 묻는다(바퀴마다 한 번).
  // 누적 출력 토큰을 넘겨 trace 에 남긴다 — 보고서가 바퀴 사이 증가로 기능당 비용을 잰다(모델 호출 없음)
  const read = await runHarness(`loop tick --json --spent ${budget.spent()}`, `사용량#${iteration}`)
  if (read && read.stopRequested) { stopReason = 'stopped'; break }
  usage = read && read.result === 'ok' ? read : null
  if (usage && usage.stop) { stopReason = 'usage-limit'; break }
  // 시험 주인이 판정할 이의가 있으면 먼저 — 판정이 나면 그 기능이 이 바퀴에 다시 골린다(보관한 구현을 되살려)
  if (read && Array.isArray(read.disputes) && read.disputes.length) {
    for (const outcome of await settleDisputes(read.disputes, iteration)) {
      steps.push(outcome)
      log(`[${iteration}/${MAX_ITERATIONS}] ${outcome.feature}: 시험 주인 → ${outcome.result} — ${outcome.reason}`)
    }
  }
  if (usage) {
    if (lastHighest !== null && usage.highest > lastHighest) largestStep = Math.max(largestStep, usage.highest - lastHighest)
    lastHighest = usage.highest
    if (largestStep > 0 && usage.highest + largestStep >= 100) { stopReason = 'usage-limit'; projectedStop = true; break }
    const session = sessionPercentOf(usage)
    if (lastSession !== null && session > lastSession) {
      usedPercent += session - lastSession
      largestSessionStep = Math.max(largestSessionStep, session - lastSession)
    }
    lastSession = session
    const budgetPercent = Number(usage.budgetPercent || 0)
    if (budgetPercent > 0 && (usedPercent >= budgetPercent || (largestSessionStep > 0 && usedPercent + largestSessionStep > budgetPercent))) {
      stopReason = 'usage-limit'
      budgetStop = { used: usedPercent, budget: budgetPercent, step: largestSessionStep, reached: usedPercent >= budgetPercent }
      break
    }
  }

  // 선택 응답을 잃었거나 거부됐으면 할 일이 없는 것이 아니다 — 원장을 읽지 못한 것이다. 완료로 끝내지 않고 멈춘다.
  let outcomes
  let soloStopRequested = false
  if (SOLO) {
    const next = await runHarness(`feature next --json --fields id,figma`, `선택#${iteration}`)
    if (lostReply(next)) { stopReason = 'ledger-unreadable'; break }
    if (!next.id) { stopReason = 'all-done'; break }
    const solo = await runSolo(iteration, next)
    outcomes = solo.outcomes
    soloStopRequested = solo.stopRequested
  } else if (PARALLEL > 1) {
    const batch = await runHarness(`feature next --json --limit ${PARALLEL} --fields ${selectFields}`, `선택#${iteration}`)
    if (!Array.isArray(batch)) { stopReason = 'ledger-unreadable'; break }
    if (batch.length === 0) { stopReason = 'all-done'; break }
    outcomes = await runParallel(batch, iteration, AUTO_COMMIT)
  } else {
    const feature = await runHarness(`feature next --json --fields ${selectFields}`, `선택#${iteration}`)
    if (lostReply(feature)) { stopReason = 'ledger-unreadable'; break }
    if (!feature.id) { stopReason = 'all-done'; break }
    outcomes = [await (LIGHT ? runLight : runSequential)(feature, iteration, AUTO_COMMIT)]
  }
  for (const outcome of outcomes) {
    outcome.outputTokensSoFar = budget.spent()
    steps.push(outcome)
    log(`[${iteration}/${MAX_ITERATIONS}] ${outcome.feature}: ${outcome.node} → ${outcome.result}${usage ? ` · 사용량 ${usage.summary}` : ''}`)
    if (!stuck && (outcome.halt || repeatsWithoutProgress(outcome))) stuck = outcome
  }
  // 단독 구현자가 묶음 안의 loop tick 에서 멈춤 요청을 받았다 — 그 요청은 읽으면 지워지므로 루프의 tick 은 다시 보지 못한다
  if (soloStopRequested && !stuck) { stopReason = 'stopped'; break }
}
if (stuck) {
  stopReason = 'stuck'
  log(stuck.halt ? `${stuck.feature}: ${stuck.node} → ${stuck.result} — 루프를 멈춘다. ${stuck.reason}`
    : `${stuck.feature}: ${stuck.node} → ${stuck.result} 가 진전 없이 두 번 연속 — 루프를 멈춘다. ${stuck.reason}`)
}
if (stopReason === 'ledger-unreadable') log('다음 기능을 고르는 명령이 응답하지 않았다 — 완료가 아니다. 루프를 멈춘다.')
const budgetWhy = (b) => `이 루프가 세션 사용량 ${b.used}%p 를 썼다(예산 loop.usageBudgetPercent ${b.budget}%p)`
  + (b.reached ? '' : ` — 기능 하나가 최대 ${b.step}%p 를 써서 다음 기능이 예산을 넘을 수 있다`)
if (stopReason === 'usage-limit') log(budgetStop ? `${budgetWhy(budgetStop)} — 다음 기능을 시작하지 않는다.`
  : projectedStop
  ? `요금제 사용량 ${usage.summary} — 기능 하나가 최대 ${largestStep}%p 를 써서 다음 기능이 도중에 계정 한도에 걸릴 수 있다. 시작하지 않는다.`
  : `요금제 사용량이 ${usage.stopPercent}% 를 넘었다(${usage.summary}) — 다음 기능을 시작하지 않는다. 한도가 풀린 뒤 다시 돌린다.`)
if (stopReason === 'max-iterations') log(`최대 ${MAX_ITERATIONS}바퀴에 도달 — 남은 기능은 다음 실행에서 이어간다.`)
if (stopReason === 'stopped') log('사람이 멈춤을 요청했다(loop stop) — 다음 기능을 시작하지 않는다. 남은 기능은 다음 실행에서 이어간다.')

// 경량 · 단독: 이번 실행이 검토 전으로 기록한 기능을 독립 검증자 하나가 한꺼번에 본다.
//   건너뛰는 것은 계정이 위험할 때(요금제 기준 · 계정 한도 예상) · 워크플로우 토큰 예산이 바닥날 때 · 사람이 멈췄을 때뿐이다 — 다음 실행
//   첫머리에 본다. 루프 몫(loop.usageBudgetPercent)으로 끝났으면 본다: 몫은 새 기능을 시작하지 않는 기준이고, 검증은 이 루프가 한 일을
//   마무리하는 것이다(현장 보고 AA1 — 몫으로 끝날 때마다 건너뛰어 검토 전이 쌓였다).
let batchReview = leftoverReview
if (DEFERRED) {
  const unreviewed = await unreviewedIds()
  const skip = stopReason === 'stopped' || stopReason === 'budget' || (stopReason === 'usage-limit' && !budgetStop)
  if (unreviewed.length && skip) log(`검토 전 ${unreviewed.length}개(${unreviewed.join(', ')}) — ${stopReason} 로 끝나 묶음 검증은 다음 실행 첫머리에 한다.`)
  if (unreviewed.length && !skip) {
    const reviews = await reviewBatch(unreviewed, '')
    if (reviews) batchReview = [...(batchReview || []), ...reviews]
  }
}

currentPhase = 'Audit'
phase('Audit')
// 사람이 멈춤을 요청했으면 끝 점검(audit — 통과한 기능의 acceptance 를 전부 다시 돌린다)을 건너뛴다. 현장에서 audit 이 몇 분을
//   도는 동안 trace 에 drift · audit 사건이 이어져, 사람은 멈춤 요청이 무시됐다고 보고 즉시 멈춤으로 끊었다(현장 보고 V1).
//   멈춤은 "손을 돌려 달라" 는 뜻이다. 회귀는 다음 루프의 끝 점검이 잡고, 검증 뒤 바뀐 파일은 다음 사전 점검이 다시 연다.
const auditSkipped = stopReason === 'stopped'
if (auditSkipped) log('멈춤 요청 — 끝 점검(audit)을 건너뛴다. 따로 돌리려면 harness feature audit')
const audit = auditSkipped ? null : await runHarness('feature audit --json', 'audit')
// 한꺼번에 너무 많이 깨졌으면 하네스가 다시 열지 않았다(loop.auditReopenLimit) — 트리 · 환경 문제로 보고 사람에게 넘긴다(현장 보고 AA7)
const auditSuspect = audit && Array.isArray(audit.suspect) ? audit.suspect : []
if (auditSuspect.length > 0) log(`끝 점검: 통과 기능 ${auditSuspect.length}개가 한꺼번에 깨져 다시 열지 않았다 — 트리 · 환경을 고친 뒤 harness feature audit`)
const ledger = await runHarness(`feature list --json --fields ${SUMMARY_FIELDS}`, '원장')
const features = Array.isArray(ledger) ? ledger : []
// 고를 기능이 없어 끝났어도 앞 기능(막힘 · 승인 대기 등)을 기다리는 기능이 남았으면 완료가 아니다
const statusOf = new Map(features.map((f) => [f.id, f.status]))
// 사람 작업(waitsFor)을 기다리는 기능도 같다 — 사람이 harness human done 하면 이어서 한다
const waiting = features
  .filter((f) => f.status === 'pending')
  .map((f) => ({ id: f.id, waitingFor: [
    ...(f.dependsOn || []).filter((d) => statusOf.get(d) !== 'passing'),
    ...(f.waitsFor || []).map((t) => `${t}(사람 작업)`)] }))
  .filter((w) => w.waitingFor.length > 0)
// 끝 단계(끝 점검 · 원장 읽기) 사이에 고를 기능이 생겼으면 할 일이 끝난 것이 아니다 — 끝 점검이 다시 연 기능, 그 사이 사람이
//   승인해 풀린 기능, 끝낸 사람 작업. 현장에서 승인 대기에 막혀 끝 단계로 간 루프가, 그 사이 승인으로 풀린 기능을 두고 all-done 으로
//   끝났다(현장 보고 AA3). loop run 은 more-work 면 한 번 더 돈다.
const readyNow = features
  .filter((f) => f.status === 'pending' && (f.waitsFor || []).length === 0
    && (f.dependsOn || []).every((d) => statusOf.get(d) === 'passing'))
  .map((f) => f.id)
// 고를 기능도, 기다리는 기능도 없는데 사람 손이 필요한 기능이 남았으면 그것도 완료가 아니다 — 판단 대기 · 승인 대기 · 막힘.
//   무인 실행이 판단 대기 하나를 남기고 all-done 으로 끝나, 결과만 보면 다 된 것으로 읽혔다(비교 실험 r048,
//   docs/research/harness-comparison/06-results.md). waiting 이 먼저다 — 막힌 기능에 기대는 기능이 있으면 그 대기가 더 구체적이다.
const needsHuman = features
  .filter((f) => ['needs-decision', 'awaiting-approval', 'blocked', 'disputed'].includes(f.status))
  .map((f) => `${f.id}(${f.status})`)
if (stopReason === 'all-done' && readyNow.length > 0) {
  stopReason = 'more-work'
  log(`끝 단계 사이에 고를 기능이 생겼다: ${readyNow.join(', ')} — 끝 점검이 다시 열었거나 그 사이 승인 · 사람 작업이 끝났다. 다시 돌리면 이어서 한다.`)
} else if (stopReason === 'all-done' && waiting.length > 0) {
  stopReason = 'waiting'
  log(`남은 기능은 앞 기능 · 사람 작업을 기다린다: ${waiting.map((w) => `${w.id} ← ${w.waitingFor.join(', ')}`).join(' · ')} — 앞 기능을 풀거나(승인 대기면 harness feature approve) 사람 작업을 끝내면(harness human done) 이어서 한다.`)
} else if (stopReason === 'all-done' && needsHuman.length > 0) {
  stopReason = 'needs-human'
  log(`고를 기능은 없지만 사람 손이 필요한 기능이 남았다: ${needsHuman.join(' · ')} — 판단(harness feature decide) · 승인(harness feature approve) · 막힘(원인을 고친 뒤 harness feature reset) · 시험 이의(시험을 보고 harness feature settle)를 풀면 이어서 한다.`)
}
// 사람이 읽는 보고서(기능별 문제와 해결 · 시간 · 이상 신호). 하네스가 trace 로 만든다 — 모델은 명령 하나만 실행한다.
const stopWhy = stuck ? `${stuck.feature}: ${stuck.node} → ${stuck.result} ${stuck.reason || ''}`
  : stopReason === 'usage-limit' ? (budgetStop ? `${usage.summary} — ${budgetWhy(budgetStop)}`
    : projectedStop
    ? `${usage.summary} — 기능 하나가 최대 ${largestStep}%p 를 써서 다음 기능이 계정 한도(100%)를 넘을 수 있다`
    : `${usage.summary} (기준 ${usage.stopPercent}%)`)
  : auditSkipped ? '사람이 멈췄다(loop stop) — 끝 점검(audit)은 건너뛰었다. 따로 돌리려면 harness feature audit' : ''
const stopNote = (stopWhy ? ` --reason ${shellQuote(stopWhy)}` : '') + (agentsFallback ? ` --agents-fallback ${shellQuote(agentsFallback)}` : '')
  + (preflight.effort ? ` --effort ${shellQuote(JSON.stringify(EFFORT))}` : '')
  + (DEFERRED ? ` --mode ${MODE}` : '')
const report = await runHarness(`trace report --stop-reason ${stopReason}${stopNote} --spent ${budget.spent()} --json`, '보고서')
// 구현자가 사람 대신 정한 것(feature assume) — 사람이 받아들이거나 바꿀 때까지 남는다(docs/design/assumed-decisions.md)
const assumed = features
  .filter((f) => Array.isArray(f.assumptions) && f.assumptions.length > 0)
  .map((f) => ({ id: f.id, status: f.status, assumptions: f.assumptions.map((a) => ({ question: a.question, choice: a.choice })) }))
//   할 일이 아니라 참고다(0.3.28) — 보고서 "대신 정한 것" 절에 있고, 바꾸고 싶은 것만 사람이 고른다.
if (assumed.length) log(`사람 대신 정한 것 ${assumed.reduce((n, f) => n + f.assumptions.length, 0)}개(${assumed.map((f) => f.id).join(', ')}) — 참고: 보고서 "대신 정한 것". 바꾸려면 harness feature decide ID --answer …`)
const byStatus = (status) => features
  .filter((f) => f.status === status)
  .map((f) => ({ id: f.id, reason: f.lastFailure || '' }))

return {
  stopReason,
  usage: usage ? usage.summary : null,                // 마지막으로 읽은 요금제 사용량 (usage-limit 이면 한도가 풀린 뒤 다시)
  usageUsedPercent: lastSession === null ? null : usedPercent,   // 이 루프를 도는 동안 오른 세션 사용량(%p, 다른 세션 몫 포함)
  stuck: stuck ? { feature: stuck.feature, node: stuck.node, result: stuck.result, reason: stuck.reason } : null,  // 사람: 이유를 보고 claim · reset 등으로 푼다
  autoCommit: AUTO_COMMIT,
  mode: MODE,
  batchReview,                                        // 경량 · 단독: 묶음 검증 결과 [{id, result: approve|reject|missing|error, reason}]
  assumed,                                            // 참고: 구현자가 사람 대신 정한 것 — 바꾸려면 harness feature decide ID --answer
  agentsFallback: agentsFallback || null,             // 사람: 전용 에이전트 없이 돌았다 — 플러그인을 업데이트 · 재설치한다
  iterations: steps.length,
  passing: byStatus('passing').map((f) => f.id),
  needsDecision: features                             // 사람: harness feature decide ID --answer 답
    .filter((f) => f.status === 'needs-decision').map((f) => ({ id: f.id, question: f.question, askedAt: f.askedAt || null })),  // askedAt.head: 질문이 나온 커밋
  awaitingApproval: byStatus('awaiting-approval'),    // 사람: harness feature approve ID
  disputed: byStatus('disputed').map((f) => f.id),    // 인수 시험 이의 — 시험 주인 · 사람의 판정을 기다린다. 사람: 시험을 보고 harness feature settle ID --verdict fix|uphold
  blocked: byStatus('blocked'),                       // 사람: 원인 해결 후 harness feature reset ID
  interrupted: [...byStatus('verified'), ...byStatus('reviewed')].map((f) => f.id),  // 판정 뒤 기록 전에 끊긴 기능
  pending: byStatus('pending').map((f) => f.id),
  waiting,                                            // 사람: 앞 기능(waitingFor)을 승인 · reset 하거나 사람 작업을 끝내면(harness human done) 이어서 한다
  auditRegressions: audit && Array.isArray(audit.regressed) ? audit.regressed : [],
  auditSkipped,                                       // 멈춤 요청으로 끝 점검을 건너뛰었다 — 사람: 필요하면 harness feature audit
  auditTestsFailed: audit && Array.isArray(audit.testsFailed) ? audit.testsFailed : [],   // 사람: 전체 테스트가 깨졌다 — 어느 기능인지는 모른다
  auditSuspect,                                       // 사람: 한꺼번에 깨져 다시 열지 않은 통과 기능 — 트리 · 환경을 고친 뒤 harness feature audit
  mcpSuggestions,                                     // 사람: 설치할지 결정 (하네스는 설치하지 않는다)
  report: report && report.path ? report.path : null, // 사람: 기능별 문제와 해결 · 시간 · 할 일
  steps,
}
