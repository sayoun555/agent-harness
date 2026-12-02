// harness-band(hooks/harness-band.tsx) 시험 — claude plugin test . 로 돈다.
// 엔진 쪽 호출($.session.root · $.fs.exists · $.process.run)은 여기서 답한다. 하네스 CLI 의 한 줄은 tests/run.sh 가 본다.
import { expect, test } from 'claude-code/testing'

const BAND = {
  plugin: 'agent-harness',
  component: 'AbovePrompt',
  props: { hasSurvey: false, bodyColumns: 100 },
} as const

function engine(on: any, { plugged, status }: { plugged: boolean; status: object | null }) {
  on('session.start', (_: unknown, e: { cwd: string }) => ({ cwd: e.cwd }))
  on('session.root', () => ({ value: '/project' }))
  on('fs.exists', () => ({ value: plugged }))
  on('process.run', () => ({
    value: status === null
      ? { exitCode: 1, stdout: '', stderr: 'broken' }
      : { exitCode: 0, stdout: JSON.stringify(status), stderr: '' },
  }))
}

test('하네스가 있으면 상태 한 줄을 그린다', async ($, on) => {
  engine(on, { plugged: true, status: { line: '🧭 하네스 통과 3/10 · 켜짐: 경량 모드', attention: false } })
  await $.session.start({ cwd: '/project', surface: 'terminal', isInteractive: true })
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect((await ui.find({ type: 'Text', text: /하네스 통과 3\/10/ }))?.text).toBe('🧭 하네스 통과 3/10 · 켜짐: 경량 모드')
  await ui.unmount()
})

test('하네스가 없는 프로젝트에서는 그리지 않는다', async ($, on) => {
  engine(on, { plugged: false, status: { line: '🧭 하네스 통과 0/0', attention: false } })
  await $.session.start({ cwd: '/project', surface: 'terminal', isInteractive: true })
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: /하네스/ })).toBeUndefined()
  await ui.unmount()
})

test('상태를 읽지 못하면 그리지 않는다 — 세션을 막지 않는다', async ($, on) => {
  engine(on, { plugged: true, status: null })
  await $.session.start({ cwd: '/project', surface: 'terminal', isInteractive: true })
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect(await ui.find({ type: 'Text', text: /하네스/ })).toBeUndefined()
  await ui.unmount()
})
