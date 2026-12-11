import { describe, expect, it } from 'vitest'
import { balanceState, buildupBars, chartScale, defaultMonth, destinationParts, equivalentUnits, inputsByCenter, maxAccumulated,
         monthLabel, nameOf, niceCeil, perJar, scrapSplit,
         productSteps, quantity, unitMoney } from '../src/costs'

// Los pasos de R del caso Salsas Laurisilva (§4.4 del diseño v0.72.0), como los devuelve erp.cost_month_calc
const R = [
  { product: 'R', center: '02', step: 2, kind: 'production', unit: 'kg', qty_out: 1200, received: 2500, materials: 3330, conversion: 1800, accumulated: 7630 },
  { product: 'R', center: '01', step: 1, kind: 'production', unit: 'kg', qty_out: 450, received: 0, materials: 1500, conversion: 1000, accumulated: 2500 },
  { product: 'R', center: '03', step: 3, kind: 'production', unit: 'jar', qty_out: 4800, received: 7630, materials: 1440, conversion: 1440, accumulated: 10510 },
  { product: 'R', center: '04', step: 4, kind: 'production', unit: 'box', qty_out: 400, received: 10510, materials: 480, conversion: 880, accumulated: 11870 },
  { product: 'R', center: '05', step: 5, kind: 'finished', unit: 'box', qty_out: 400, received: 11870, materials: 0, conversion: 1000, accumulated: 12870 },
]
const calc = { steps: [...R, { product: 'P', center: '05', step: 5, accumulated: 6950 }] }

describe('el escandallo fase a fase', () => {
  it('ordena los pasos de un producto por el flujo', () => {
    expect(productSteps(calc, 'R').map((s) => s.center)).toEqual(['01', '02', '03', '04', '05'])
    expect(productSteps(calc, 'X')).toEqual([])
  })
  it('cada barra crece desde lo recibido con lo añadido en el centro', () => {
    const bars = buildupBars(productSteps(calc, 'R'))
    expect(bars.map((b) => b.top)).toEqual([2500, 7630, 10510, 11870, 12870])
    expect(bars[1]).toMatchObject({ received: 2500, materials: 3330, conversion: 1800, added: 5130 })
    // lo recibido en cada centro es lo acumulado en el anterior
    bars.slice(1).forEach((b, i) => expect(b.received).toBe(bars[i].top))
    expect(bars[4].top / bars[4].qtyOut).toBe(32.175)
  })
})

describe('la escala del gráfico', () => {
  it('redondea el máximo hacia arriba a 1, 2, 2,5 o 5 por una potencia de 10', () => {
    expect(niceCeil(12870)).toBe(20000)
    expect(niceCeil(2400)).toBe(2500)
    expect(niceCeil(5000)).toBe(5000)
    expect(niceCeil(0)).toBe(1)
  })
  it('usa la misma escala para todos los productos y pone 4 tramos', () => {
    expect(maxAccumulated(calc)).toBe(12870)
    const s = chartScale(maxAccumulated(calc))
    expect(s.max).toBe(20000)
    expect(s.ticks).toEqual([0, 5000, 10000, 15000, 20000])
    expect(s.y(0, 200)).toBe(200)
    expect(s.y(20000, 200)).toBe(0)
    expect(s.y(10000, 200)).toBe(100)
  })
})

describe('el cuadre y el parte', () => {
  it('cuadra si ninguna cuenta tiene diferencia', () => {
    expect(balanceState({ balance: [{ account: '601', difference: 0 }, { account: '64', difference: '0.00' }] }).ok).toBe(true)
    const off = balanceState({ balance: [{ account: '601', difference: 0 }, { account: '623', difference: 10 }] })
    expect(off.ok).toBe(false)
    expect(off.off.map((r) => r.account)).toEqual(['623'])
    expect(balanceState({ balance: [] }).ok).toBe(false)
  })
  it('suma materiales y conversión de cada centro (sin el de mermas)', () => {
    const centers = [{ id: 'a', code: '01', kind: 'production' }, { id: 'm', code: '47', kind: 'scrap' }]
    const inputs = [{ center_id: 'a', concept: 'material', amount: '1500', sort: 1 }, { center_id: 'a', concept: 'labour', amount: 2000, sort: 2 },
                    { center_id: 'a', concept: 'other', amount: 200, sort: 3 }]
    const [c] = inputsByCenter(inputs, centers)
    expect(inputsByCenter(inputs, centers)).toHaveLength(1)
    expect(c).toMatchObject({ materials: 1500, conversion: 2200, total: 3700 })
  })
})

describe('formatos', () => {
  it('coste por caja y por frasco con los decimales que hagan falta', () => {
    expect(unitMoney(32.175, 'es')).toBe('32,175')
    expect(unitMoney(33.85, 'es')).toBe('33,85')
    expect(unitMoney(perJar(32.175, 12), 'es', 5)).toBe('2,68125')
    expect(unitMoney(32.175, 'en')).toBe('32.175')
    expect(perJar(10, 0)).toBeNull()
  })
  it('cantidades, nombres y meses en los dos idiomas', () => {
    expect(quantity(10800, 'es')).toBe('10.800')
    expect(nameOf({ name: 'Envasado', name_en: 'Filling' }, 'en')).toBe('Filling')
    expect(nameOf({ name: 'Envasado', name_en: null }, 'en')).toBe('Envasado')
    expect(monthLabel(2026, 1, 'es')).toBe('enero de 2026')
    expect(monthLabel(2026, 1, 'en')).toBe('January 2026')
  })
})

// v0.73.0 · Costes II (ADR 0084): febrero del caso Salsas Laurisilva (§4 del diseño v0.73.0)
describe('costes II: unidades equivalentes, merma anormal y destino del coste', () => {
  it('unidades equivalentes: 100 kg a medio hacer cuentan como 50 kg de trabajo', () => {
    expect(equivalentUnits(750, 100, 50)).toEqual({ material: 850, conversion: 800 })
    expect(equivalentUnits(1200, 0, 0)).toEqual({ material: 1200, conversion: 1200 })
  })
  it('la merma: hasta el 10 % es normal; lo que pasa, anormal', () => {
    expect(scrapSplit(400, 60, 10)).toEqual({ normal: 40, abnormal: 20 })
    expect(scrapSplit(500, 50, 10)).toEqual({ normal: 50, abnormal: 0 })
    expect(scrapSplit(500, 30, 10)).toEqual({ normal: 30, abnormal: 0 })
    expect(scrapSplit(500, 50, null)).toEqual({ normal: 50, abnormal: 0 })
  })
  it('dónde ha ido el coste del mes: 28.345 + 625 + 140 = 29.110, la administración aparte', () => {
    const d = destinationParts({ destination: { incurred: 29110, finished: 28345, wip: 625, wip_opening: 0, abnormal: 140, outside: 2300, difference: 0 } })
    expect(d.total).toBe(29110)
    expect(d.ok).toBe(true)
    expect(d.outside).toBe(2300)
    expect(d.parts.map((p) => p.key)).toEqual(['finished', 'wip', 'abnormal'])
    expect(d.parts.reduce((s, p) => s + p.share, 0)).toBeCloseTo(1, 10)
    expect(d.parts[2].from).toBeCloseTo((28345 + 625) / 29110, 10)
    expect(destinationParts({})).toBeNull()
  })
  it('la barra del verde en el 01: entra 2.520 y pasan 2.380 (140 a la PyG)', () => {
    const [b] = buildupBars([{ product: 'V', center: '01', step: 1, kind: 'production', unit: 'kg', qty_out: 340, received: 0,
      materials: 1720, conversion: 800, accumulated: 2380, abnormal_cost: 140, wip_value: 0 }])
    expect(b).toMatchObject({ gross: 2520, top: 2380, kept: 140, abnormal: 140 })
  })
  it('el mes que se abre: el primero en borrador; si no hay, el último', () => {
    const months = [{ id: 'f', year: 2026, month: 2, status: 'draft' }, { id: 'e', year: 2026, month: 1, status: 'draft' }]
    expect(defaultMonth(months).id).toBe('e')
    expect(defaultMonth([{ ...months[0], status: 'closed' }, { ...months[1], status: 'closed' }]).id).toBe('f')
    expect(defaultMonth([])).toBeNull()
  })
})
