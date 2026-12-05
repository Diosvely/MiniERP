import { describe, expect, it } from 'vitest'
import { cyclePhases, horizontalRows, indexNumber, pivotYears, verticalPct } from './horizontal'

const r = (year, code, amount, sort = 1) => ({ year, code, amount, sort, label: code, level: 0, is_total: false })

describe('Análisis horizontal y vertical (v0.65.0)', () => {
  it('pasa de una fila por año a una fila por partida, con los años en orden', () => {
    const p = pivotYears([r(2026, 'ACT', 37300), r(2025, 'ACT', 29500), r(2025, 'AC', 29500, 2), r(2026, 'AC', 37300, 2)])
    expect(p.years).toEqual([2025, 2026])
    expect(p.lines.map((l) => l.code)).toEqual(['ACT', 'AC'])
    expect(p.lines[0].amounts).toEqual({ 2025: 29500, 2026: 37300 })
  })
  it('número índice con el primer año = 100; sin base o con cambio de signo no tiene sentido', () => {
    expect(indexNumber(37300, 29500)).toBe(126.4)
    expect(indexNumber(5, 0)).toBeNull()
    expect(indexNumber(-5, 10)).toBeNull()
  })
  it('% vertical sobre la base del año', () => {
    expect(verticalPct(2000, 37300)).toBe(5.4)
    expect(verticalPct(1, 0)).toBeNull()
  })
  it('las filas: índice, vertical y variación del último año', () => {
    const rows = horizontalRows(pivotYears([r(2025, 'ACT', 200), r(2026, 'ACT', 250), r(2025, 'X', 50, 2), r(2026, 'X', 25, 2)]), 'balance')
    const x = rows.find((l) => l.code === 'X')
    expect(x.index).toEqual({ 2025: 100, 2026: 50 })
    expect(x.vertical).toEqual({ 2025: 25, 2026: 10 })
    expect(x.change).toBe(-25)
    expect(x.changePct).toBe(-50)
    expect(horizontalRows(pivotYears([r(2026, 'ACT', 1)]), 'balance')[0].change).toBeNull()
  })
  it('las fases del ciclo del dinero, sin las que no aplican', () => {
    expect(cyclePhases({ pm_storage: 202.8, pm_production: null, pm_sale: null, pm_collection: 382.5 }))
      .toEqual([{ key: 'storage', days: 202.8 }, { key: 'collection', days: 382.5 }])
    expect(cyclePhases(null)).toEqual([])
  })
})
