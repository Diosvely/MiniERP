import { describe, expect, it } from 'vitest'
import fs from 'node:fs'

// Regresión: frontend/package.json se quedó en 0.60.9 mientras el CHANGELOG llegaba a la 0.69.0.
// La versión de la web es siempre la última del CHANGELOG (y la del package-lock, la misma).
const read = (p) => fs.readFileSync(new URL(p, import.meta.url), 'utf8')
const pkg = JSON.parse(read('../package.json'))
const lock = JSON.parse(read('../package-lock.json'))
const latest = read('../../CHANGELOG.md').match(/^## \[(\d+\.\d+\.\d+)\]/m)?.[1]

describe('versión', () => {
  it('package.json lleva la última versión del CHANGELOG', () => {
    expect(latest).toMatch(/^\d+\.\d+\.\d+$/)
    expect(pkg.version).toBe(latest)
  })
  it('package-lock.json dice lo mismo', () => {
    expect(lock.version).toBe(pkg.version)
    expect(lock.packages[''].version).toBe(pkg.version)
  })
})
