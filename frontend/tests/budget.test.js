import { describe, expect, it } from 'vitest'
import { absorbCents, bridgeSteps, budgetGrid, budgetPayload, copyMonthToAll, effectSign, invalidCell, setFixed, setSale, volumeMix } from '../src/budget'

// v0.76.0 · Costes V: el presupuesto 2026 de Salsas Laurisilva y marzo frente a real (§3 del diseño v0.76.0)
const data = {
  products: [{ product: 'R' }, { product: 'V' }, { product: 'P' }],
  sales: [{ month: 1, product: 'R', boxes: '400.000', price: '60.0000' }, { month: 1, product: 'V', boxes: '300.000', price: '62.0000' },
          { month: 1, product: 'P', boxes: '150.000', price: '70.0000' }],
  fixed: [{ month: 1, scope: 'admin', account: '623', amount: '300.00' }, { month: 1, scope: 'factory', account: '64', amount: '10675.00' }],
}
const march = [
  { product: 'R', budgetBoxes: 400, budgetMarginBox: 41.955, actualBoxes: 420 },
  { product: 'V', budgetBoxes: 300, budgetMarginBox: 42.43, actualBoxes: 300 },
  { product: 'P', budgetBoxes: 150, budgetMarginBox: 48.93, actualBoxes: 120 },
]

describe('la rejilla del presupuesto', () => {
  it('copiar enero a todos los meses: los 12 iguales', () => {
    const g = copyMonthToAll(budgetGrid(data), 1)
    for (let m = 1; m <= 12; m++) {
      expect(g.sales.R[m]).toEqual({ boxes: '400', price: '60' })
      expect(g.sales.P[m].boxes).toBe('150')
      expect(g.fixed['factory|64'][m]).toBe('10675')
    }
    const p = budgetPayload(g)
    expect(p.sales).toHaveLength(36)
    expect(p.fixed).toHaveLength(24)
    expect(p.sales.reduce((a, s) => a + s.boxes * s.price, 0)).toBe(53100 * 12)
  })
  it('copiar no cambia la rejilla de entrada y copia también un mes cambiado', () => {
    const g0 = budgetGrid(data)
    const g1 = setFixed(setSale(g0, 'V', 5, 'boxes', '310'), 'admin|623', 5, '350')
    expect(g0.sales.V[5].boxes).toBe('0')
    const g2 = copyMonthToAll(g1, 5)
    expect(g2.sales.V[12].boxes).toBe('310')
    expect(g2.sales.R[1].boxes).toBe('0')
    expect(g2.fixed['admin|623'][2]).toBe('350')
  })
  it('los fijos de fábrica antes que los de administración', () => {
    expect(budgetGrid(data).fixedRows.map((r) => r.key)).toEqual(['factory|64', 'admin|623'])
  })
  it('una celda negativa o que no es un número no vale', () => {
    expect(invalidCell('-1')).toBe(true)
    expect(invalidCell('abc')).toBe(true)
    expect(invalidCell('')).toBe(false)
    expect(invalidCell('12.5')).toBe(false)
  })
})

describe('el reparto con redondeo', () => {
  it('marzo: volumen −433,54 y mezcla −195,26 (R +1.036,54 · V +149,75 · P −1.381,55)', () => {
    const r = volumeMix(march, 36221.70)
    expect(r.volume).toBe(-433.54)
    expect(r.mix).toBe(-195.26)
    expect(r.products.map((p) => p.mix)).toEqual([1036.54, 149.75, -1381.55])
    expect(r.rounding).toBe(0)
  })
  it('el último producto absorbe el céntimo (R 395 · V 295 · P 146): la suma cuadra', () => {
    const b = [{ ...march[0], budgetBoxes: 395 }, { ...march[1], budgetBoxes: 295 }, { ...march[2], budgetBoxes: 146 }]
    const r = volumeMix(b, 36221.70)
    expect(r.rounding).toBe(0.01)
    expect(r.products.map((p) => p.mix)).toEqual([969.58, 152.26, -1306.35])
    expect(Math.round(r.products.reduce((a, p) => a + p.mix, 0) * 100)).toBe(Math.round(r.mix * 100))
  })
  it('con cualquier reparto, la suma siempre es el total exacto', () => {
    let seed = 7
    const rnd = () => { seed = (seed * 16807) % 2147483647; return seed / 2147483647 }
    for (let i = 0; i < 500; i++) {
      const parts = Array.from({ length: 1 + Math.floor(rnd() * 5) }, () => (rnd() - 0.5) * 10000 / 3)
      const total = Math.round(parts.reduce((a, b) => a + b, 0) * 100) / 100
      const { values } = absorbCents(total, parts)
      expect(Math.round(values.reduce((a, b) => a + b, 0) * 100)).toBe(Math.round(total * 100))
      values.forEach((v) => expect(Math.abs(Math.round(v * 100) - v * 100)).toBeLessThan(1e-6))
    }
  })
})

describe('la cascada', () => {
  const partition = { price: 0, volume: -433.54, mix: -195.26, costs: -215, fixed: 0 }
  it('de 22.525,50 a 21.681,70 paso a paso', () => {
    const { steps, check } = bridgeSteps(22525.50, partition, 21681.70)
    expect(steps.map((s) => s.key)).toEqual(['budget', 'price', 'volume', 'mix', 'costs', 'fixed', 'actual'])
    expect(steps[2]).toMatchObject({ kind: 'down', from: 22525.5, to: 22091.96 })
    expect(steps[3].to).toBe(21896.7)
    expect(steps[4].to).toBe(21681.7)
    expect(steps[1].kind).toBe('zero')
    expect(steps[6].value).toBe(21681.7)
    expect(check).toBe(0)
  })
  it('favorable sube y desfavorable baja', () => {
    expect(effectSign(300)).toBe('favourable')
    expect(effectSign(-215)).toBe('unfavourable')
    expect(effectSign(0)).toBe('none')
  })
})
