import { describe, expect, it } from 'vitest'
import { cardFee, cashCycle, cashDifference, cashSplit, dailyTotal, marginGap, marginPct, paymentPeriod, stockDays, theoreticalCost, unknownShrink } from '../src/retail'

// Las cifras del caso «Autoservicio Tajinaste Rojo» (diseño v0.92.0, §3); la fase 115 comprueba las mismas en SQL
const RATES = { IGIC0: 0, IGIC3: 3, IGIC7: 7 }
const DAY = [
  { base: 3500, tax_code: 'IGIC0' }, { base: 700, tax_code: 'IGIC0' }, { base: 3200, tax_code: 'IGIC3' },
  { base: 1800, tax_code: 'IGIC7' }, { base: 800, tax_code: 'IGIC7' },
]

describe('la caja del día', () => {
  it('10.000 de ventas + 278 de IGIC = 10.278', () => {
    const d = dailyTotal(DAY, RATES)
    expect(d.base).toBe(10000)
    expect(d.tax).toBe(278)
    expect(d.total).toBe(10278)
    expect(d.taxes.find((x) => x.code === 'IGIC7')).toEqual({ code: 'IGIC7', base: 2600, tax: 182 })
  })
  it('35 % en efectivo, 65 % con tarjeta y la comisión del 0,4 %', () => {
    const { cash, card } = cashSplit(10278, 35)
    expect(cash).toBe(3597.3)
    expect(card).toBe(6680.7)
    expect(cardFee(card, 0.4)).toBe(26.72)
    expect(card - cardFee(card, 0.4)).toBeCloseTo(6653.98, 2)
  })
  it('el descuadre del 20 de enero: faltan 10 €', () => {
    expect(cashDifference(3587.3, 3597.3)).toBe(-10)
    expect(cashDifference(3600, 3597.3)).toBe(2.7)
  })
  it('acepta comas y vacíos', () => {
    expect(dailyTotal([{ base: '100,50', tax_code: 'IGIC7' }, { base: '', tax_code: 'IGIC0' }], RATES).total).toBe(107.54)
  })
})

describe('el método del margen', () => {
  it('coste teórico y merma desconocida de frescos en enero', () => {
    expect(theoreticalCost(105000, 28)).toBe(75600)
    expect(unknownShrink(18000, 78500, 75600, 1900, 18500)).toBe(500)
  })
  it('las cinco familias suman 1.150 de merma desconocida', () => {
    const f = [[18000, 78500, 105000, 28, 1900, 18500], [1500, 12450, 21000, 45, 900, 1500], [52000, 76580, 96000, 22, 300, 53000],
      [30000, 41200, 54000, 25, 100, 30500], [20000, 17000, 24000, 30, 50, 20000]]
    const u = f.map(([i, p, s, m, k, e]) => unknownShrink(i, p, theoreticalCost(s, m), k, e))
    expect(u).toEqual([500, 0, 400, 100, 150])
    expect(u.reduce((a, b) => a + b, 0)).toBe(1150)
  })
  it('agosto: la avería baja el margen de frescos al 20,75 %', () => {
    expect(marginPct(120750 - 95700, 120750)).toBe(20.75)
    const g = marginGap({ sales: 120750, real_cost: 95700, target_margin: 28, known_shrink: 8185, unknown_shrink: 575, rebates: 0 })
    expect(g.real).toBe(20.75)
    expect(g.known).toBe(6.78)
    expect(g.unknown).toBe(0.48)
    expect(marginGap({ sales: 0, real_cost: 0 })).toBeNull()
  })
})

describe('los indicadores de enero', () => {
  it('días de stock, periodo medio de pago y ciclo del dinero', () => {
    expect(stockDays(121500, 123500, 223730, 31)).toBe(16.97)
    expect(paymentPeriod([{ purchases: 78500, payment_days: 30 }, { purchases: 12450, payment_days: 30 }, { purchases: 76580, payment_days: 60 },
      { purchases: 41200, payment_days: 60 }, { purchases: 17000, payment_days: 60 }])).toBe(47.91)
    expect(cashCycle(16.97, 0, 47.91)).toBe(-30.94)
    expect(stockDays(1, 1, 0, 31)).toBeNull()
    expect(paymentPeriod([])).toBeNull()
  })
  it('margen bruto y resultado sobre ventas', () => {
    expect(marginPct(76270, 300000)).toBe(25.42)
    expect(marginPct(7458.4, 300000)).toBe(2.49)
    expect(marginPct(1, 0)).toBeNull()
  })
})
