import { describe, expect, it } from 'vitest'
import { classifyLease, exchangeResults, goodwillOf, leaseSchedule, presentValue, shortTermAfter } from '../src/leasing'

// Las cifras del caso «Salsas Laurisilva» (diseño v0.90.0, §3); la fase 113 comprueba las mismas en SQL
describe('leasing de la furgoneta (al tipo del contrato)', () => {
  const rows = leaseSchedule({ value: 30000, instalment: 672.02, periods: 48, annualRate: 5, option: 1000 })
  it('cuotas 1 y 2', () => {
    expect([rows[0].interest, rows[0].reduction]).toEqual([125.0, 547.02])
    expect([rows[1].interest, rows[1].reduction]).toEqual([122.72, 549.3])
  })
  it('de julio a diciembre: 715,62 de intereses y 3.316,50 de deuda', () => {
    const six = rows.slice(0, 6)
    expect(Math.round(six.reduce((s, r) => s + r.interest, 0) * 100) / 100).toBe(715.62)
    expect(Math.round(six.reduce((s, r) => s + r.reduction, 0) * 100) / 100).toBe(3316.5)
    expect(rows[5].balance).toBe(26683.5)
  })
  it('corto plazo: 6.716,78 al alta y 6.886,46 a 31-12', () => {
    expect(shortTermAfter(rows, 0)).toBe(6716.78)
    expect(shortTermAfter(rows, 6)).toBe(6886.46)
  })
  it('la cuota 48 deja la deuda en la opción y ajusta 0,20', () => {
    const last = rows[47]; const prev = rows[46]
    expect(last.payment).toBe(1672.02)
    expect(Math.round((prev.balance - (last.payment - 1000 - last.interest)) * 100) / 100).toBe(1000)
    expect(Math.round((last.interest - Math.round(prev.balance * 0.05 / 12 * 100) / 100) * 100) / 100).toBe(0.2)
    expect(last.balance).toBe(0)
  })
  it('el valor actual de los pagos es 30.000,17 (la cuota está redondeada)', () => {
    const pays = Array.from({ length: 48 }, (_, i) => (i === 47 ? 1672.02 : 672.02))
    expect(Math.round(presentValue(pays, 0.05 / 12) * 100) / 100).toBe(30000.17)
  })
})

describe('las 3 preguntas', () => {
  it('opción casi segura: financiero, en la vida del bien', () => {
    const c = classifyLease({ transfers_ownership: false, option_certain: true, major_part: false }, 48, 96)
    expect(c.kind).toBe('finance'); expect(c.depreciationMonths).toBe(96); expect(c.termShare).toBe(50)
  })
  it('tres «no»: operativo', () => {
    expect(classifyLease({ transfers_ownership: false, option_certain: false, major_part: false }, 24, 96).kind).toBe('operating')
  })
  it('solo el plazo: financiero, en el plazo', () => {
    expect(classifyLease({ transfers_ownership: false, option_certain: false, major_part: true }, 84, 96).depreciationMonths).toBe(84)
  })
  it('sin responder, sin resultado', () => {
    expect(classifyLease({ transfers_ownership: true }).kind).toBeNull()
  })
})

describe('permuta y compra de un negocio', () => {
  it('la carretilla: comercial 13.000 y −1.250; no comercial 14.250', () => {
    const r = exchangeResults({ cost: 9000, accumulated: 750, fairValueGiven: 7000, cashPaid: 6000, fairValueReceived: 15000, taxRate: 7 })
    expect(r.netBookValue).toBe(8250)
    expect(r.commercial).toEqual({ cost: 13000, result: -1250 })
    expect(r.nonCommercial).toEqual({ cost: 14250, capped: false, loss: 0 })
    expect(r.tax).toEqual({ output: 490, input: 910 })
  })
  it('no comercial con tope: el valor razonable del recibido', () => {
    const r = exchangeResults({ cost: 9000, accumulated: 750, fairValueGiven: 7000, cashPaid: 6000, fairValueReceived: 14000 })
    expect(r.nonCommercial).toEqual({ cost: 14000, capped: true, loss: -250 })
  })
  it('fondo de comercio: 15.000 − 11.000 = 4.000; si el precio es menor, no vale', () => {
    expect(goodwillOf(15000, [{ fair_value: 11000 }])).toEqual({ price: 15000, assets: 11000, goodwill: 4000, valid: true })
    expect(goodwillOf(10000, [{ fair_value: 11000 }]).valid).toBe(false)
  })
})
