import { describe, expect, it } from 'vitest'
import { behaviourGroups, breakEven, breakEvenChart, ceilBoxes, marginBase, simChanged, simMaterials, simulateMargin } from '../src/costs'

// v0.75.0 · Costes IV: marzo del caso Salsas Laurisilva (§3 del diseño v0.75.0), como lo devuelve erp.cost_margin
const L = (center, kind, concept, norm, price) => ({ center, kind, concept, norm, price, amount: norm * price })
const red = [L('01', 'material', 'Pimiento rojo', 1.25, 3), L('01', 'variable', 'conversion', 1.25, 0.2),
  L('02', 'material', 'Aceite', 1.35, 5), L('02', 'material', 'Vinagre', 0.375, 1), L('02', 'material', 'Sal y especias', 0.15, 8),
  L('02', 'variable', 'conversion', 3, 0.2), L('03', 'material', 'Frasco y tapa', 12, 0.3), L('03', 'variable', 'conversion', 12, 0.01),
  L('04', 'material', 'Etiqueta', 12, 0.05), L('04', 'material', 'Caja de cartón', 1, 0.6), L('04', 'variable', 'conversion', 1, 0.2)]
const green = red.map((l) => (l.concept === 'Pimiento rojo' ? L('01', 'material', 'Pimiento verde y cilantro', 1.333333, 4)
  : l.center === '01' ? L('01', 'variable', 'conversion', 1.333333, 0.2) : l.concept === 'Vinagre' ? L('02', 'material', 'Vinagre', 0.3, 1) : l))
const hot = red.map((l) => (l.concept === 'Pimiento rojo' ? L('01', 'material', 'Pimienta picona', 1, 6)
  : l.center === '01' ? L('01', 'variable', 'conversion', 1, 0.2) : l.concept === 'Aceite' ? L('02', 'material', 'Aceite', 1.5, 5)
  : l.concept === 'Vinagre' ? L('02', 'material', 'Vinagre', 0.45, 1) : l))
const data = {
  products: [
    { product: 'R', price: '60.00', variable_cost: '18.0450', sold: '420.000', lines: red },
    { product: 'V', price: '62.00', variable_cost: '19.5700', sold: '300.000', lines: green },
    { product: 'P', price: '70.00', variable_cost: '21.0700', sold: '120.000', lines: hot },
  ],
  totals: { fixed: '14325.00', selling_variable: 0 },
  management: { variances: '215.00' },
}
const base = marginBase(data)

describe('margen de contribución y punto muerto (v0.75.0)', () => {
  it('sin cambios, el simulador da las cifras de marzo (§3.1 y §3.2)', () => {
    const s = simulateMargin(base)
    expect(s.products.map((p) => [p.product, p.margin, p.marginTotal])).toEqual([['R', 41.955, 17621.1], ['V', 42.43, 12729], ['P', 48.93, 5871.6]])
    expect(s.margin).toBe(36221.7)
    expect(s.sales).toBe(52200)
    expect(s.average).toBe(43.1211)
    expect(Math.round(s.breakEven.exact * 100) / 100).toBe(332.2)
    expect(s.breakEven.boxes).toBe(333)
    expect(s.breakEven.euros).toBe(20644.12)
    expect(s.breakEven.products).toEqual({ R: 166.1, V: 118.64, P: 47.46 })
    expect(Math.round(s.breakEven.safety * 10000) / 100).toBe(60.45)
    expect(s.result).toBe(21681.7)
    expect(simChanged({})).toBe(false)
  })

  it('picón a 75 €: margen 53,93; margen medio 43,8354; punto muerto 326,79 → 327 cajas (§3.4)', () => {
    const change = { prices: { P: 75 } }
    const s = simulateMargin(base, change)
    expect(s.products.find((p) => p.product === 'P').margin).toBe(53.93)
    expect(s.average).toBe(43.8354)
    expect(Math.round(s.breakEven.exact * 100) / 100).toBe(326.79)
    expect(s.breakEven.boxes).toBe(327)
    expect(s.result).toBe(22281.7)
    expect(simChanged(change)).toBe(true)
  })

  it('aceite a 5,50 €/kg en el estándar: el rojo sube 0,675 €/caja (1,35 kg × 0,50) (§3.4)', () => {
    const s = simulateMargin(base, { materials: { Aceite: 5.5 } })
    const p = Object.fromEntries(s.products.map((x) => [x.product, x]))
    expect(p.R.delta).toBe(0.675)
    expect(p.R.variableCost).toBe(18.72)
    expect(p.R.margin).toBe(41.28)
    expect(p.V.delta).toBe(0.675)
    expect(p.P.delta).toBe(0.75)
    expect(s.margin).toBe(36221.7 - 0.675 * 420 - 0.675 * 300 - 0.75 * 120)
    expect(simMaterials(base).find((m) => m.concept === 'Aceite').price).toBe(5)
  })

  it('cambiar las cajas vendidas o los fijos', () => {
    const s = simulateMargin(base, { sold: { R: 0 }, fixed: '10000' })
    expect(s.boxes).toBe(420)
    expect(s.fixed).toBe(10000)
    expect(s.breakEven.products.R).toBeUndefined()
  })

  it('el punto muerto se redondea hacia arriba (y un entero exacto no sube)', () => {
    expect(ceilBoxes(332.2042)).toBe(333)
    expect(ceilBoxes(300)).toBe(300)
    expect(ceilBoxes(300.0000000001)).toBe(300)
    expect(breakEven({ fixed: 1000, margin: 2000, boxes: 100, sales: 5000 }).boxes).toBe(50)
    expect(breakEven({ fixed: 1000, margin: 0, boxes: 100, sales: 5000 })).toBeNull()
  })

  it('el gráfico: ingresos y costes totales se cruzan en el punto muerto', () => {
    const g = breakEvenChart({ sales: 52200, boxes: 840, margin: 36221.7, fixed: 14325 })
    expect(Math.round(g.breakEven * 100) / 100).toBe(332.2)
    expect(Math.round(g.revenue(g.breakEven) * 100) / 100).toBe(Math.round(g.cost(g.breakEven) * 100) / 100)
    expect(g.xMax).toBeGreaterThanOrEqual(840)
  })

  it('la clasificación, por ámbito y en el orden de las cuentas', () => {
    const g = behaviourGroups([{ scope: 'admin', prefix: '623' }, { scope: 'factory', prefix: '64' }, { scope: 'factory', prefix: '6' }])
    expect(g.factory.map((r) => r.prefix)).toEqual(['6', '64'])
    expect(g.admin.map((r) => r.prefix)).toEqual(['623'])
  })
})
