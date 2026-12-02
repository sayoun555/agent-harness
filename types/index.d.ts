// agent-harness 의 $.state 계약 — hooks/harness-band.tsx 가 그리는 한 줄.
export type HarnessBand = { line: string; attention: boolean }

declare module 'claude-code' {
  interface PluginState {
    'agent-harness': { band: HarnessBand | null }
  }
}
