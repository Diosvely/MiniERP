import { describe, expect, it } from 'vitest'
import { destinationParts, standardRows, varianceBars, varianceSign, varianceTable } from '../src/costs'

// v0.74.0 · Costes III: las desviaciones de marzo del caso Salsas Laurisilva (§3.6 del diseño v0.74.0), como las
// devuelve erp.cost_month_calc (variances)
const L = (center, product, type, concept, amount) => ({ center, product, type, concept, amount })
const calc = {
  variances: {
    lines: [
      L('01', 'R', 'price', 'Pimiento rojo', 0), L('01', 'R', 'quantity', 'Pimiento rojo', 0), L('01', 'R', 'conversion', 'conversion', 0),
      L('02', 'R', 'price', 'Aceite', 108), L('02', 'V', 'price', 'Aceite', 72), L('02', 'P', 'price', 'Aceite', 30),
      L('02', 'V', 'quantity', 'Vinagre', 5), L('02', 'V', 'price', 'Vinagre', 0),
      L('02', 'R', 'conversion', 'conversion', 0), L('03', 'V', 'conversion', 'conversion', -12.5),
      L('01', 'V', 'yield', 'abnormal_scrap', 140),
    ],
    by_center: [{ center: '01', price: 0, quantity: 0, conversion: 0, yield: 140, total: 0 },
                { center: '02', price: 210, quantity: 5, conversion: 0, yield: 0, total: 215 }],
    by_product: [{ product: 'R', price: 108, quantity: 0, conversion: 0, yield: 0, total: 108 },
                 { product: 'V', price: 72, quantity: 5, conversion: 0, yield: 0, total: 77 },
                 { product: 'P', price: '30.00', quantity: 0, conversion: 0, yield: 0, total: '30.00' }],
  },
}

describe('desviaciones (v0.74.0)', () => {
  it('el gráfico: una barra por tipo y concepto, de la más desfavorable a la más favorable, sin las de 0', () => {
    const bars = varianceBars(calc)
    expect(bars.map((b) => [b.type, b.concept ?? b.center, b.amount])).toEqual([
      ['price', 'Aceite', 210], ['quantity', 'Vinagre', 5], ['conversion', '03', -12.5]])
    expect(bars[0].products).toEqual({ R: 108, V: 72, P: 30 })
  })
  it('la merma anormal (rendimiento) no entra en el gráfico: ya va a la PyG', () => {
    expect(varianceBars(calc).some((b) => b.type === 'yield')).toBe(false)
  })
  it('la tabla por producto: 108 / 77 / 30 = 215', () => {
    const t = varianceTable(calc, 'product')
    expect(t.rows.map((r) => r.total)).toEqual([108, 77, 30])
    expect(t.total).toEqual({ price: 210, quantity: 5, conversion: 0, yield: 0, total: 215 })
  })
  it('la tabla por centro: el CC 02 215 (precio 210 + cantidad 5)', () => {
    const t = varianceTable(calc, 'center')
    expect(t.rows[1]).toEqual({ key: '02', price: 210, quantity: 5, conversion: 0, yield: 0, total: 215 })
    expect(t.total.yield).toBe(140)
  })
  it('desfavorable si el real supera al estándar', () => {
    expect(varianceSign(108)).toBe('unfavourable')
    expect(varianceSign(-3)).toBe('favourable')
    expect(varianceSign(0)).toBe('none')
  })
  it('sin desviaciones (mes sin ficha), listas vacías', () => {
    expect(varianceBars({})).toEqual([])
    expect(varianceTable({}, 'center')).toEqual({ rows: [], total: { price: 0, quantity: 0, conversion: 0, yield: 0, total: 0 } })
  })
  it('«Dónde ha ido el coste» de marzo: la subactividad, un tramo más a la PyG', () => {
    const d = destinationParts({ destination: { incurred: 26941, finished: 26927, wip: 0, wip_opening: 625, abnormal: 0, subactivity: 639, outside: 2300, difference: 0 } })
    expect(d.parts.map((p) => p.key)).toEqual(['finished', 'wip', 'abnormal', 'subactivity'])
    expect(d.total).toBe(27566)
    expect(d.parts[3].share).toBeCloseTo(639 / 27566, 10)
  })
  it('la ficha de un producto, línea a línea', () => {
    const sheet = { lines: [{ product: 'R', center: '02', kind: 'conversion', concept: 'conversion', unit: 'kg', norm: '3', price: '1.52', amount: '4.56' },
                            { product: 'V', center: '01', kind: 'material', concept: 'x', unit: 'kg', norm: 1, price: 4, amount: 4 }] }
    expect(standardRows(sheet, 'R')).toEqual([{ center: '02', kind: 'conversion', concept: 'conversion', unit: 'kg', norm: 3, price: 1.52, amount: 4.56 }])
  })
})
