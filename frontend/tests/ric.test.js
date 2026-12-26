import { describe, expect, it } from 'vitest'
import { EXAMPLE, amountOf, ffeReserve, followDate, investmentForm, investmentOk, investmentPayload, monthEnd, monthReserve, ricEntries, ricExample, ricFigures, ricLimit, securitiesLeft, splitParts } from '../src/ric'

// v1.9.0 (ADR 0120): las mismas cifras que comprueba la fase 129 en SQL
const input = { profit: 600000, dividend: 100000, legal: 0, rate: 25 }
describe('tope de la RIC · 600.000 de beneficio', () => {
  it('el tope es 406.451,61, igual que la división', () => {
    const l = ricLimit(input)
    expect(l.limit).toBe(406451.61)
    expect(l.limited_by).toBe('profit')
    expect(l.first).toBe(315000)
    expect(Math.floor(100 * l.first / l.divisor) / 100).toBe(406451.61)
    expect(l.laps.slice(0, 2)).toEqual([{ ric: 315000, saving: 78750, next: 385875 }, { ric: 385875, saving: 96468.75, next: 401821.88 }])
  })
  it('con 300.000: impuesto 75.000, ahorro 75.000 y quedan 525.000', () => {
    const x = ricExample(EXAMPLE)
    expect(x.without).toMatchObject({ tax: 150000, net: 450000 })
    expect(x.chosen).toMatchObject({ tax: 75000, saving: 75000, net: 525000, voluntary: 125000, ok: true })
    expect(ricExample({ ...EXAMPLE, amount: '406451,62' }).chosen.ok).toBe(false)
  })
  it('con un beneficio pequeño y sin dividendo, la base nunca baja de cero', () => {
    const l = ricLimit({ profit: 1000, dividend: 0, legal: 0, rate: 25 })
    expect(l.limit).toBeLessThanOrEqual(1000)
    expect(ricFigures({ profit: 1000, dividend: 0, legal: 0, rate: 25 }, 1000).tax).toBe(0)
    expect(ricLimit({ profit: 1000, dividend: 900, legal: 0, rate: 25 })).toMatchObject({ limit: 0, limited_by: 'none' })
    expect(ricLimit({ profit: -500, dividend: 0, legal: 0, rate: 25 }).limit).toBe(0)
  })
  it('lo que no es un número no se calcula', () => {
    for (const bad of [{ profit: 'x' }, { rate: '101' }, { amount: '-1' }]) expect(ricExample({ ...EXAMPLE, ...bad })).toBeNull()
    expect(ricExample({ ...EXAMPLE, amount: '' }).chosen).toBeNull()
  })
  it('los importes, con sus puntos de millar', () => {
    expect(['600.000', '600000', '406.451,61', '', 'x', '-1'].map(amountOf)).toEqual([600000, 600000, 406451.61, 0, NaN, NaN])
    expect(ricExample({ ...EXAMPLE, profit: '600.000' }).limit).toBe(406451.61)
  })
  it('las partes suman el beneficio y los asientos cuadran', () => {
    const { chosen, without } = ricExample(EXAMPLE)
    for (const f of [chosen, without]) expect(splitParts(f).reduce((a, p) => a + p.value, 0)).toBe(600000)
    expect(ricEntries(chosen)).toEqual([
      { key: 'tax', lines: [{ account: '6300', debit: 75000, credit: 0 }, { account: '4752', debit: 0, credit: 75000 }] },
      { key: 'distribution', lines: [{ account: '129', debit: 525000, credit: 0 }, { account: '526', debit: 0, credit: 100000 }, { account: '1149', debit: 0, credit: 300000 }, { account: '113', debit: 0, credit: 125000 }] },
    ])
  })
})

describe('plan de inversión', () => {
  const f = { ...investmentForm(null), description: 'Cocina', amount: '70000', date: '2028-05-31' }
  it('planificada, con su fecha; hecha, con su bien', () => {
    expect(investmentOk(f)).toBe(true)
    expect(investmentOk({ ...f, date: '' })).toBe(false)
    expect(investmentOk({ ...f, done: true, in_service: '2028-05-31' })).toBe(false)
    expect(investmentOk({ ...f, done: true, asset: 'a' })).toBe(true)
    expect(investmentOk({ ...f, kind: 'D', done: true, in_service: '2028-05-31' })).toBe(true)
    expect(investmentPayload('x', f)).toMatchObject({ allocation_id: 'x', amount: 70000, planned_date: '2028-05-31', asset_id: null, in_service_date: null })
  })
  it('los valores, la mitad como mucho', () => {
    expect(securitiesLeft(300000, [{ id: 1, kind: 'D', amount: 100000 }, { id: 2, kind: 'A', amount: 50000 }])).toBe(50000)
    expect(securitiesLeft(300000, [{ id: 1, kind: 'D', amount: 100000 }], 1)).toBe(150000)
  })
  it('el seguimiento abre hoy, o al acabar el año de la dotación', () => {
    expect(followDate(2026, '2026-07-01')).toBe('2026-12-31')
    expect(followDate(2026, '2028-07-01')).toBe('2028-07-01')
  })
})

describe('reserva de reposición', () => {
  it('julio: 416.594,71 × 4 % = 16.663,79', () => {
    expect(monthReserve(416594.71, 4)).toBe(16663.79)
    expect(monthReserve(-10, 4)).toBe(0)
    expect(ffeReserve([{ revenue: 416594.71, spent: 1000, depreciation: 30000 }, { revenue: 100, spent: 0, depreciation: 30000 }], 4)).toEqual({ reserve: 16667.79, spent: 1000, balance: 15667.79, depreciation: 60000 })
    expect(monthEnd('2026-07-01')).toBe('2026-07-31')
    expect(monthEnd('2026-02-01')).toBe('2026-02-28')
  })
})
