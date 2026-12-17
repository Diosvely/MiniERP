import { describe, expect, it } from 'vitest'
import { barWidth, changedParams, dropLine, makeOrBuy, minPrice, scarceResource, specialOrder } from '../src/decisions'

// v0.84.0 · Los cinco casos del diseño (§3): las mismas cifras que la fase 107 en SQL
const PRINT = { price: 1800, units: 2000, material: 600, labour_hours: 25, labour_rate: 15, labour_avoidable: false, machine_hours: 30,
  variable_overhead_rate: 5, fixed_overhead_rate: 15, free_machine_hours: 40, displaced_margin_per_hour: 0, sunk: 0 }
const SCARCE = { hours: 160, hours_per_kg: 0.16, products: [
  { code: 'R', margin: 41.955, kg: 1.25, demand: 420 },
  { code: 'V', margin: 42.43, kg: 1.333333, demand: 300 },
  { code: 'P', margin: 48.93, kg: 1, demand: 150 }] }
const DROP = { boxes: 300, margin: 42.43, avoidable_fixed: 2400, freed_capacity_margin: 0 }
const BUY = { boxes: 300, buy_price: 30, variable_cost: 19.57, avoidable_fixed: 2400, freed_capacity_margin: 0 }

describe('pedido especial (§3.1)', () => {
  const r = specialOrder(PRINT)
  it('relevante 750, ganancia 1.050; con el coste completo, 225', () => {
    expect(r.relevantCost).toBe(750)
    expect(r.result).toBe(1050)
    expect(r.fullCostGain).toBe(225)
    expect(r.recommendation).toBe('accept')
  })
  it('no cuentan la mano de obra fija (375) ni los indirectos fijos (450)', () => {
    expect(r.totals.excluded).toBe(825)
    expect(r.lines.find((l) => l.key === 'labour')).toMatchObject({ column: 'excluded', reason: 'fixed_salary' })
  })
  it('oportunidad 0 si sobra capacidad', () => expect(r.totals.opportunity).toBe(0))
})

describe('precio mínimo (§3.2)', () => {
  it('750 con capacidad libre', () => expect(minPrice({ ...PRINT, sunk: 200 })).toMatchObject({ minPrice: 750, recommendation: 'min_free' }))
  it('sin capacidad: 750 + el margen del pedido desplazado', () => {
    expect(minPrice({ ...PRINT, free_machine_hours: 10, displaced_margin_per_hour: 25 })).toMatchObject({ minPrice: 1250, opportunity: 500, recommendation: 'min_busy' })
  })
  it('el hundido no cambia nada', () => {
    expect(minPrice({ ...PRINT, sunk: 5000 }).minPrice).toBe(750)
    expect(specialOrder({ ...PRINT, sunk: 200 }).result).toBe(1050)
  })
})

describe('recurso escaso (§3.3)', () => {
  const r = scarceResource(SCARCE)
  it('margen por hora 209,78 / 198,89 / 305,81', () => expect(r.products.map((x) => x.marginPerHour)).toEqual([209.78, 198.89, 305.81]))
  it('por hora: P 150 / R 420 / V 243 con 35.271,09 en 159,84 h', () => {
    expect(r.byHour).toMatchObject({ order: ['P', 'R', 'V'], boxes: { P: 150, R: 420, V: 243 }, margin: 35271.09, hours: 159.84 })
  })
  it('por caja: P 150 / R 360 / V 300 con 35.172,30', () => {
    expect(r.byBox).toMatchObject({ order: ['P', 'V', 'R'], boxes: { P: 150, R: 360, V: 300 }, margin: 35172.3, hours: 160 })
  })
  it('diferencia 98,79: +2.517,30 del rojo y −2.418,51 del verde', () => {
    expect(r.difference).toBe(98.79)
    expect(r.totals.result).toBe(98.79)
    expect(r.lines.map((l) => [l.column, l.product, l.amount])).toEqual([['differential', 'R', 2517.3], ['opportunity', 'V', -2418.51]])
  })
  it('con horas de sobra, los dos órdenes dan lo mismo', () => expect(scarceResource({ ...SCARCE, hours: 500 }).recommendation).toBe('same'))
})

describe('cerrar una línea (§3.4)', () => {
  it('cerrar el verde: −12.729 + 2.400 = −10.329', () => expect(dropLine(DROP)).toMatchObject({ result: -10329, recommendation: 'keep' }))
})

describe('hacer o comprar (§3.5)', () => {
  it('comprar cuesta 729 más: fabricar', () => expect(makeOrBuy(BUY)).toMatchObject({ result: -729, recommendation: 'make' }))
  it('con oportunidad de prueba cambia de signo', () => expect(makeOrBuy({ ...BUY, freed_capacity_margin: 1000 })).toMatchObject({ result: 271, recommendation: 'buy' }))
})

describe('pantalla', () => {
  it('la barra, en % de la escala', () => {
    expect(barWidth(-10329, 12729)).toBe(81.1)
    expect(barWidth(0, 0)).toBe(0)
    expect(barWidth(500, 100)).toBe(100)
  })
  it('los datos cambiados respecto al caso, sin mirar el orden de las claves', () => {
    const caseP = { case: 'x', product: 'V', boxes: 300, products: [{ kg: 1.25, code: 'R', demand: 420, margin: 41.955 }] }
    expect(changedParams({ boxes: 300, products: [{ code: 'R', margin: 41.955, kg: 1.25, demand: 420 }] }, caseP)).toEqual([])
    expect(changedParams({ boxes: 250, products: [{ code: 'R', margin: 41.955, kg: 1.25, demand: 400 }] }, caseP)).toEqual(['boxes', 'products'])
  })
})
