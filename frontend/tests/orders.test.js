import { describe, expect, it } from 'vitest'
import { allocate, idleCost, listTotals, orderSheet, overheadBars, overheadClose, overheadRate, remainderSmall } from '../src/orders'

// v0.82.0 · La imprenta del diseño (§3): las mismas cifras que la fase 105 en SQL
describe('la tasa predeterminada (§3.1)', () => {
  it('96.000 / 4.800 h = 20 €/h (15 fija + 5 variable)', () => {
    expect(overheadRate(72000, 24000, 4800)).toEqual({ fixed: 15, variable: 5, rate: 20 })
  })
  it('sin capacidad normal no hay tasa', () => expect(overheadRate(1, 1, 0)).toBeNull())
})

describe('la hoja de costes del pedido (§3.2)', () => {
  it('P-101 catálogos: 2.000 + 2.250 + 2.800 = 7.050; margen 2.450 (25,8 %)', () => {
    expect(orderSheet({ issues: 2100, returns: 100, labourHours: 150, hourCost: 15, machineHours: 140, rate: 20, price: 9500 }))
      .toEqual({ material: 2000, labour: 2250, applied: 2800, cost: 7050, margin: 2450, marginPct: 25.8 })
  })
  it('P-102 carteles: 3.600 y margen 1.200 (25,0 %)', () => {
    const s = orderSheet({ issues: 1050, labourHours: 90, hourCost: 15, machineHours: 60, rate: 20, price: 4800 })
    expect([s.cost, s.margin, s.marginPct]).toEqual([3600, 1200, 25])
  })
  it('P-103 folletos: 8.550, sin precio no hay margen', () => {
    const s = orderSheet({ issues: 2650, labourHours: 180, hourCost: 15, machineHours: 160, rate: 20 })
    expect([s.cost, s.margin]).toEqual([8550, null])
  })
})

describe('el cierre de los indirectos (§3.3) y la regla del 5 %', () => {
  const c = overheadClose({ fixed: 6100, variable: 1850, applied: 7200, actualHours: 360, normalHours: 400 })
  it('subactividad 610 y resto 140 (1,9 %) al coste de ventas', () => {
    expect(c).toEqual({ real: 7950, idle: 610, remainder: 140, difference: 750, pct: 1.9, rule: 'cost_of_sales' })
  })
  it('por encima de lo normal no hay subactividad', () => expect(idleCost(6100, 420, 400)).toBe(0))
  it('hasta el 5 % es poco importante; más, se reparte', () => {
    expect(remainderSmall(360, 7200)).toBe(true)
    expect(remainderSmall(-360, 7200)).toBe(true)
    expect(remainderSmall(361, 7200)).toBe(false)
    expect(overheadClose({ fixed: 6100, variable: 2650, applied: 7200, actualHours: 360, normalHours: 400 }).rule).toBe('allocate')
  })
  it('el reparto en proporción a lo aplicado suma exactamente el resto', () => {
    const a = allocate(940, [2800, 1200, 3200])
    expect(a).toEqual([365.56, 156.66, 417.78])
    expect(a.reduce((x, y) => x + y, 0)).toBeCloseTo(940, 6)
  })
  it('la cascada va de los reales (7.950) a los aplicados (7.200)', () => {
    const b = overheadBars({ real: 7950, idle: 610, remainder: 140 })
    expect(b.map((x) => x.to)).toEqual([7950, 7340, 7200, 7200])
    expect(b[2].kind).toBe('down')
  })
})

describe('la lista de pedidos', () => {
  it('suma el margen solo de lo terminado o entregado', () => {
    expect(listTotals([{ status: 'delivered', cost: 7050, price: 9500, margin: 2450 }, { status: 'delivered', cost: 3600, price: 4800, margin: 1200 },
      { status: 'open', cost: 8550, price: 12000 }])).toEqual({ cost: 19200, price: 14300, margin: 3650 })
  })
})

describe('percent', () => {
  it('siempre con un decimal', async () => {
    const { percent } = await import('../src/orders.js')
    expect(percent(25, 'es')).toBe('25,0')
    expect(percent(25.81, 'es')).toBe('25,8')
    expect(percent(1.94, 'en')).toBe('1.9')
  })
})
