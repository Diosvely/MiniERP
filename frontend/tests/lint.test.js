import { describe, expect, it } from 'vitest'
import fs from 'node:fs'
import path from 'node:path'

// v0.88.0 · el lint pasó de 57 avisos a 0. Para que no vuelvan: «npm run lint» (lo que ejecuta la CI) falla con
// cualquier aviso, y una regla nunca se desactiva para un archivo entero, solo en su línea y con el motivo.
const root = new URL('..', import.meta.url).pathname
const pkg = JSON.parse(fs.readFileSync(path.join(root, 'package.json'), 'utf8'))
const ci = fs.readFileSync(path.join(root, '../.github/workflows/ci.yml'), 'utf8')

function files(dir) {
  return fs.readdirSync(dir, { withFileTypes: true }).flatMap((d) =>
    d.isDirectory() ? files(path.join(dir, d.name)) : /\.(js|jsx)$/.test(d.name) ? [path.join(dir, d.name)] : [])
}
const sources = files(path.join(root, 'src')).map((f) => ({ f: path.relative(root, f), text: fs.readFileSync(f, 'utf8') }))

describe('lint sin avisos', () => {
  it('npm run lint falla con cualquier aviso y la CI lo ejecuta', () => {
    expect(pkg.scripts.lint).toMatch(/--max-warnings 0\b/)
    expect(ci).toMatch(/npm run lint/)
  })
  it('ninguna regla se desactiva en bloque (solo eslint-disable-line o -next-line)', () => {
    const block = sources.filter(({ text }) => /eslint-disable(?!-line|-next-line)/.test(text)).map(({ f }) => f)
    expect(block).toEqual([])
  })
})
