// tests/mutation.mjs — 가드 변이 시험. 차단 가드를 하나씩 꺼서, 지정한 시험 가운데 하나가 실패하는지 본다.
//
//   node tests/mutation.mjs [--jobs N] [id...]
//
// 왜: 가드가 동작해도 그것을 지키는 시험이 없으면, 리팩터링으로 가드가 조용히 빠져도 아무도 모른다. 하네스 시험 355개를
//   돌리던 때 test-guard 의 "케이스 수 감소" 검사를 꺼도 모두 통과했다(가드 변이 M08). 고침을 만들 때 "고침을 빼고 시험이
//   실패하는지" 를 손으로 보던 것을 목록으로 굳힌다 — google/anneal 의 ci/check_guard_mutation.py 와 같은 방식(docs/research/anneal.md).
//
// 목록: tests/mutations.tsv (id · 파일 · 앵커 · 바꿀 글 · 시험 필터 · 설명)
//   - 앵커는 파일에서 정확히 한 번 나와야 한다 — 두 번이면 어느 것을 껐는지 모르고, 0 번이면 가드가 옮겨졌다(목록을 고친다).
//   - 셸 파일은 바꾼 뒤 bash -n 이 통과해야 한다 — 문법 오류로 시험이 실패하면 가드를 지킨 것처럼 보인다(가짜 kill).
//   - 원본에서 그 시험들이 통과하는 것은 전체 시험(bash tests/run.sh)이 먼저 통과한 것으로 갈음한다.
// 저장소를 임시 폴더에 복사해(.git 빼고) 바꾸므로 작업 트리는 건드리지 않는다. 손으로, 릴리스 전에 돌린다(CI 는 손으로만 — 비용).

import { readFileSync, writeFileSync, cpSync, mkdtempSync, rmSync } from 'node:fs'
import { tmpdir, cpus } from 'node:os'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { spawn, spawnSync } from 'node:child_process'

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..')
const args = process.argv.slice(2)
const jobsAt = args.indexOf('--jobs')
const JOBS = jobsAt >= 0 ? Number(args[jobsAt + 1]) : Math.max(1, Math.floor(cpus().length / 2))
const only = args.filter((a, i) => a !== '--jobs' && (jobsAt < 0 || i !== jobsAt + 1))

const mutants = readFileSync(join(ROOT, 'tests/mutations.tsv'), 'utf8').split('\n')
  .filter((line) => line && !line.startsWith('#'))
  .map((line) => { const [id, file, anchor, replacement, filter, description] = line.split('\t'); return { id, file, anchor, replacement, filter, description } })
  .filter((m) => only.length === 0 || only.includes(m.id))

function count(text, part) { let n = 0, at = text.indexOf(part); while (at >= 0) { n++; at = text.indexOf(part, at + part.length) } return n }

function prepare(m) {
  const dir = mkdtempSync(join(tmpdir(), `harness-mut-${m.id}-`))
  cpSync(ROOT, dir, { recursive: true, filter: (src) => !src.split('/').includes('.git') })
  const path = join(dir, m.file)
  const text = readFileSync(path, 'utf8')
  const n = count(text, m.anchor)
  if (n !== 1) return { dir, invalid: `앵커가 ${n}번 나온다(정확히 한 번이어야 한다)` }
  writeFileSync(path, text.replace(m.anchor, () => m.replacement))
  if (m.file.endsWith('.sh')) {
    const syntax = spawnSync('bash', ['-n', path], { encoding: 'utf8' })
    if (syntax.status !== 0) return { dir, invalid: `바꾼 뒤 bash -n 실패: ${syntax.stderr.trim().split('\n')[0]}` }
  }
  return { dir }
}

function runTests(m, dir) {
  return new Promise((resolve) => {
    const child = spawn('bash', ['tests/run.sh'], { cwd: dir, env: { ...process.env, HARNESS_TEST_FILTER: m.filter } })
    let out = ''
    child.stdout.on('data', (d) => { out += d })
    child.stderr.on('data', () => {})
    child.on('close', (code) => {
      const killedBy = [...out.matchAll(/^\s+✗ (test_\S+)/gm)].map((x) => x[1])
      const ran = (out.match(/^\s+[✓✗] test_/gm) || []).length
      resolve({ code, killedBy, ran })
    })
  })
}

async function one(m) {
  const { dir, invalid } = prepare(m)
  try {
    if (invalid) return { ...m, result: 'INVALID', note: invalid }
    const r = await runTests(m, dir)
    if (r.ran === 0) return { ...m, result: 'INVALID', note: `필터에 맞는 시험이 없다: ${m.filter}` }
    return { ...m, result: r.code !== 0 ? 'KILLED' : 'SURVIVED', note: r.code !== 0 ? `잡은 시험: ${r.killedBy.join(', ')}` : `시험 ${r.ran}개가 모두 통과 — 이 가드를 지키는 시험이 없다` }
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
}

const results = []
let next = 0
await Promise.all(Array.from({ length: Math.min(JOBS, mutants.length) }, async () => {
  while (next < mutants.length) {
    const m = mutants[next++]
    const r = await one(m)
    results.push(r)
    console.log(`${r.result === 'KILLED' ? '✓' : '✗'} ${r.id} ${r.result} — ${r.description} · ${r.note}`)
  }
}))

const bad = results.filter((r) => r.result !== 'KILLED')
console.log(`\n변이 ${results.length}개: 잡힘 ${results.length - bad.length} · 살아남음 ${bad.filter((r) => r.result === 'SURVIVED').length} · 목록 오류 ${bad.filter((r) => r.result === 'INVALID').length}`)
process.exit(bad.length ? 1 : 0)
