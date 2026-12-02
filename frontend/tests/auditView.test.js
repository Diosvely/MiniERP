import { describe, it, expect } from 'vitest'
import es from '../src/i18n/es.js'
import en from '../src/i18n/en.js'
import { REPORT_RULES } from '../src/reportRules.js'

// v0.61.2 · Auditoría a la vista (ADR 0068): las reglas de cada informe y los textos de la tabla de saldos al revés
describe('reglas que sigue cada informe', () => {
  it('el Balance enseña de la R1 a la R7; la PyG, las de signos, cierre, orden y fechas; Ratios, la R1 y la R8', () => {
    expect(REPORT_RULES.balance).toEqual(['R1', 'R2', 'R3', 'R4', 'R5', 'R6', 'R7'])
    expect(REPORT_RULES.pyg).toEqual(['R2', 'R3', 'R5', 'R7'])
    expect(REPORT_RULES.ratios).toEqual(['R1', 'R8'])
  })
  it('cada regla tiene su texto en los dos idiomas', () => {
    const all = new Set(Object.values(REPORT_RULES).flat())
    expect(all.size).toBe(8)
    for (const d of [es, en]) {
      expect(d.rules.title).toBeTruthy()
      for (const r of all) expect(d.rules[r].length).toBeGreaterThan(40)
    }
  })
  it('las reglas citan su fuente: no compensación, PGC y NIC 34', () => {
    expect(es.rules.R1).toContain('Marco Conceptual')
    expect(es.rules.R5).toContain('RD 1514/2007')
    expect(es.rules.R7).toContain('NIC 34')
  })
})

describe('saldos al revés en tabla y la liquidación por lados', () => {
  it('textos de la tabla y del aviso de AF-46, en los dos idiomas', () => {
    for (const d of [es, en]) {
      for (const k of ['severity', 'account', 'balance', 'should', 'why', 'debit', 'credit']) expect(d.rev.col[k]).toBeTruthy()
      expect(d.rev.views.table).toBeTruthy()
      expect(d.differenceSides).toContain('{o}')
      expect(d.differenceSides).toContain('{i}')
    }
  })
})
