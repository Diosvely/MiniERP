import { describe, expect, it } from 'vitest'
import { closeBand, directionOf, errorBars, errorOf, errorShares, fanScale, isSlight, scenarioEstimate, scenarioResult } from '../src/forecastAccuracy'

// v0.87.0 · Pronóstico II (ADR 0098): el error por tipo y el escenario como funciones puras, con el caso del diseño
// (Salsas Laurisilva, foto del 15-05-2026 y cierre real de mayo). Las cifras de verdad las calcula SQL (fase 110).
const BASE = {
  rows: {
    sales: { actual: 24120, committed: 15580, estimated: 10148, total: 49848 },
    selling_variable: { actual: 0, committed: 0, estimated: 0, total: 0 },
    result: { actual: 9158.48, committed: -233.87, estimated: 7045.98, total: 15970.59 },
  },
}
const PRODUCTS = [
  { product: 'R', actual_boxes: 210, committed_boxes: 120, estimated_price: 60, variable_cost: 18.045 },
  { product: 'V', actual_boxes: 135, committed_boxes: 90, estimated_price: 62, variable_cost: 19.57 },
  { product: 'P', actual_boxes: 45, committed_boxes: 40, estimated_price: 70, variable_cost: 21.07 },
]
const DAYS = { elapsed: 15, left: 16, total: 31 }

describe('¿acertó la previsión?', () => {
  it('el error del resultado: +276,93, un 1,76 %, algo optimista', () => {
    const e = errorOf(15970.59, 15693.66, 15693.66)
    expect(e).toEqual({ error: 276.93, abs: 276.93, pct: 1.76 })
    expect(directionOf(e.error)).toBe('optimistic')
    expect(isSlight(e.pct)).toBe(true)
  })

  it('por partidas: ventas +408,00 y coste variable +131,07 (el % sobre el resultado real)', () => {
    expect(errorOf(49848, 49440, 15693.66).error).toBe(408)
    expect(errorOf(15251.07, 15120, 15693.66).error).toBe(131.07)
    expect(errorOf(15669.41, 15669.41, 15693.66)).toEqual({ error: 0, abs: 0, pct: 0 })
    expect(errorOf(10, 5, 0).pct).toBeNull()
  })

  it('el signo: negativo es pesimista; 0, exacto', () => {
    expect(directionOf(-0.01)).toBe('pessimistic')
    expect(directionOf(0.004)).toBe('exact')
  })

  it('por tipo: real 0, comprometido 0, estimado +276,93 (el 100 %)', () => {
    const kinds = [{ kind: 'actual', error: 0 }, { kind: 'committed', error: 0 }, { kind: 'estimated', error: 276.93 }, { kind: 'fixed', error: 0 }]
    const r = errorShares(kinds)
    expect(r.total).toBe(276.93)
    expect(r.main).toBe('estimated')
    expect(r.shares.map((s) => s.share)).toEqual([0, 0, 100, 0])
    expect(r.ok).toBe(true)
  })

  it('las barras: desde el 0, a la derecha si es optimista', () => {
    const b = errorBars([{ kind: 'actual', error: 0 }, { kind: 'estimated', error: 276.93 }, { kind: 'fixed', error: -100 }])
    expect(b.map((x) => x.side)).toEqual(['none', 'right', 'left'])
    expect(b[1].width).toBe(1)
    expect(Math.round(b[2].width * 1000) / 1000).toBe(0.361)
  })

  it('sin error, ningún tipo manda', () => {
    expect(errorShares([{ kind: 'actual', error: 0 }]).main).toBeNull()
  })
})

describe('escenarios', () => {
  it('ritmo ±10 %: pesimista 201 / 129 / 43 y optimista 246 / 158 / 52', () => {
    const pes = PRODUCTS.map((p) => scenarioEstimate(p.actual_boxes, p.committed_boxes, 15, 16, 0.9))
    const opt = PRODUCTS.map((p) => scenarioEstimate(p.actual_boxes, p.committed_boxes, 15, 16, 1.1))
    expect(pes.map((x) => x.pace)).toEqual([201, 129, 43])
    expect(pes.map((x) => x.estimated)).toEqual([81, 39, 3])
    expect(opt.map((x) => x.pace)).toEqual([246, 158, 52])
    expect(opt.map((x) => x.estimated)).toEqual([126, 68, 12])
  })

  it('los resultados: 14.124,52 / 15.970,59 / 17.683,34', () => {
    const pes = scenarioResult(BASE, PRODUCTS, DAYS, 0.9)
    const base = scenarioResult(BASE, PRODUCTS, DAYS, 1)
    const opt = scenarioResult(BASE, PRODUCTS, DAYS, 1.1)
    expect([pes.sales, base.sales, opt.sales]).toEqual([7488, 10148, 12616])
    expect([pes.margin, base.margin, opt.margin]).toEqual([5199.91, 7045.98, 8758.73])
    expect([pes.result, base.result, opt.result]).toEqual([14124.52, 15970.59, 17683.34])
  })

  it('con ritmo −50 % el estimado queda en 0, nunca negativo', () => {
    const r = scenarioResult(BASE, PRODUCTS, DAYS, 0.5)
    expect(r.products.map((x) => x.estimated)).toEqual([0, 0, 0])
    expect(r.result).toBe(8924.61)
    expect(scenarioEstimate(10, 50, 15, 16, 0).estimated).toBe(0)
  })

  it('el precio medio de lo estimado ±10 %: mismas cajas, 11.162,80 / 9.133,20 de ventas', () => {
    expect(scenarioResult(BASE, PRODUCTS, DAYS, 1, 1.1).sales).toBe(11162.8)
    expect(scenarioResult(BASE, PRODUCTS, DAYS, 1, 0.9).sales).toBe(9133.2)
  })

  it('el cierre real cae entre el pesimista y la base', () => {
    expect(closeBand(15693.66, 14124.52, 15970.59, 17683.34)).toBe('low')
    expect(closeBand(18000, 14124.52, 15970.59, 17683.34)).toBe('above')
    expect(closeBand(100, 14124.52, 15970.59, 17683.34)).toBe('below')
  })

  it('la escala del abanico incluye el 0 y marcas redondas', () => {
    const s = fanScale([9158.48, 14124.52, 17683.34, 15693.66])
    expect(s.lo).toBe(0)
    expect(s.hi).toBeGreaterThanOrEqual(17683.34)
    expect(s.ticks[0]).toBe(0)
    expect(s.ticks.at(-1)).toBe(s.hi)
    const z = fanScale([9158.48, 14124.52, 17683.34], false)
    expect(z).toEqual({ lo: 7500, hi: 20000, ticks: [7500, 10000, 12500, 15000, 17500, 20000] })   // sin el 0: el abanico se ve
  })
})
