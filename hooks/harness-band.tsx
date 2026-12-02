// harness-band — 입력창 위 band 에 하네스 상태 한 줄(통과/전체 · 사람이 손댈 것 · 켜진 선택 기능)을 그린다.
//
// 왜: 세션 시작 문맥의 상태 줄은 Claude 만 읽는다. 사람은 무엇이 켜져 있는지 · 무엇이 막혔는지를 물어봐야 알았다
//   (현장 보고 U1 — "하네스는 기본 샌드박스 맞지?"). band 는 사람 눈에 늘 보인다.
// 무엇을 그리나: harness feature status --line --json 의 한 줄. 판단 필요 · 막힘 · 승인 대기 · 사람 작업이 있으면 노란색.
// 언제 읽나: 세션 시작과 메인 턴이 끝날 때마다(서브에이전트 턴은 건너뛴다 — 루프 안의 구현자 · 검증자 턴마다 읽지 않게).
// 하네스가 없는 프로젝트(.harness/project.json 없음)에서는 아무것도 그리지 않는다. 읽기가 실패해도 그리지 않는다(세션을 막지 않는다).
// Claude Code 2.1.287 이상(mods)에서만 돈다. 그 아래에서는 이 파일을 읽지 않고, 명령 훅(hooks.json 의 hooks)은 그대로 돈다.
import { atom, read, update } from 'claude-code'
import type { EngineInterface, Register } from 'claude-code'

import type { HarnessBand } from '../types'

const band = atom({ plugin: 'agent-harness', key: 'band' } as const, null)

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    const result = await next(e)
    await refresh($)
    return result
  })

  on('turn.complete', async ($, e, next) => {
    const result = await next(e)
    if (!e.agentId) {
      await refresh($)
    }
    return result
  })

  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    const state = await read($, band)
    if (e.props.hasSurvey || state === null) {
      return next(e)
    }
    const { Text } = $.ui.resolve(e)
    return state.attention
      ? <Text color="yellow">{state.line}</Text>
      : <Text dimColor>{state.line}</Text>
  })
}

async function refresh($: EngineInterface) {
  const root = await $.session.root()
  if (!(await $.fs.exists(`${root}/.harness/project.json`))) {
    await update($, band, () => null)
    return
  }
  let next: HarnessBand | null = null
  try {
    const { exitCode, stdout } = await $.process.run(
      ['bash', `${$.plugin.root}/bin/harness`, 'feature', 'status', '--line', '--json'],
      { cwd: root, timeoutMs: 10000 },
    )
    if (exitCode === 0) {
      const parsed = JSON.parse(stdout)
      next = { line: String(parsed.line), attention: parsed.attention === true }
    }
  } catch {
    next = null
  }
  await update($, band, () => next)
}
