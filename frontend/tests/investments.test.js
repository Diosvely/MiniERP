import { describe, it, expect } from 'vitest'
import { CATEGORIES, accountFor, bondYears, effectiveRate, emptyPurchase, initialValue, periodInterest, purchaseEntry, purchasePayload,
  purchaseReady, ratePct, schedule, totalPrice } from '../src/investments'

// v0.89.0 · Financiera I (ADR 0100): el TIE y la tabla como funciones puras, con las cifras del diseño (§3.2)
describe('inversiones financieras · TIE y tabla del bono', () => {
  const r = effectiveRate(4800, 5000, 3, 3)
  it('TIE 4,4538 % (valor inicial 4.800; cupón 150 al año; 5.000 al vencimiento)', () => {
    expect(ratePct(r)).toBe(4.4538)
  })
  it('a la par, el TIE es el cupón', () => {
    expect(ratePct(effectiveRate(5000, 5000, 3, 3))).toBe(3)
  })
  it('la tabla del §3.2: 213,78 / 216,63 / 219,59 y cierra en 0', () => {
    expect(schedule(4800, 5000, 3, 3, r)).toEqual([
      { year: 1, opening: 4800, interest: 213.78, cash: 150, closing: 4863.78 },
      { year: 2, opening: 4863.78, interest: 216.63, cash: 150, closing: 4930.41 },
      { year: 3, opening: 4930.41, interest: 219.59, cash: 5150, closing: 0 },
    ])
  })
  it('los intereses de toda la vida suman lo que se cobra de más: 5.450 − 4.800 = 650', () => {
    const total = schedule(4800, 5000, 3, 3, r).reduce((s, x) => s + x.interest, 0)
    expect(Math.round(total * 100) / 100).toBe(650)
  })
  it('medio año exacto (años de 12 meses iguales): 4.800 × (1,044538^0,5 − 1) = 105,73', () => {
    expect(periodInterest(4800, r, 6)).toBe(105.73)
    expect(periodInterest(4800, 0.044538, 6)).toBe(105.73)
  })
  it('años enteros del bono', () => {
    expect(bondYears('2026-07-01', '2029-06-30')).toBe(3)
    expect(bondYears('2026-07-01', '2028-03-31')).toBeNull()
    expect(bondYears('2026-07-01', '2027-01-31')).toBeNull()
  })
  it('sin datos no hay TIE', () => {
    expect(effectiveRate(0, 5000, 3, 3)).toBeNull()
    expect(effectiveRate(4800, 5000, 3, 0)).toBeNull()
  })
})

describe('inversiones financieras · las tres cajas y la compra', () => {
  it('tres categorías del plan PYMES, en este orden', () => {
    expect(CATEGORIES.map((c) => c.id)).toEqual(['trading', 'amortized_cost', 'cost'])
  })
  it('la cuenta de cada caja', () => {
    expect(accountFor('trading', 'equity')).toBe('540')
    expect(accountFor('trading', 'debt')).toBe('541')
    expect(accountFor('amortized_cost', 'debt', '2026-07-01', '2029-06-30')).toBe('251')
    expect(accountFor('amortized_cost', 'debt', '2026-07-01', '2027-03-31')).toBe('541')
    expect(accountFor('cost', 'equity')).toBe('250')
    expect(accountFor('cost', 'debt')).toBeNull()
    expect(accountFor('amortized_cost', 'equity')).toBeNull()
  })
  it('negociar: la comisión a la 669 (5.000 + 15)', () => {
    const f = { ...emptyPurchase('2026-10-01'), code: 'ACC-01', name: 'Acciones', quantity: '500', unit_price: '10', costs: '15' }
    expect(totalPrice(f)).toBe(5000)
    expect(initialValue(f)).toBe(5000)
    expect(purchaseEntry(f)).toEqual([
      { account: '540', debit: 5000, credit: 0 }, { account: '669', debit: 15, credit: 0 }, { account: '572', debit: 0, credit: 5015 }])
    expect(purchaseReady(f)).toBe(true)
  })
  it('coste amortizado: los costes se suman (4.750 + 50 = 4.800)', () => {
    const f = { ...emptyPurchase('2026-07-01'), category: 'amortized_cost', instrument: 'debt', code: 'BONO-29', name: 'Bono', price: '4750',
      costs: '50', nominal: '5000', coupon_rate: '3', maturity_date: '2029-06-30' }
    expect(initialValue(f)).toBe(4800)
    expect(purchaseEntry(f)).toEqual([{ account: '251', debit: 4800, credit: 0 }, { account: '572', debit: 0, credit: 4800 }])
    expect(purchaseReady(f)).toBe(true)
    expect(purchasePayload(f, 'e')).toMatchObject({ category: 'amortized_cost', price: 4750, costs: 50, nominal: 5000, coupon_rate: 3, maturity_date: '2029-06-30' })
    expect(purchaseReady({ ...f, maturity_date: '2028-03-31' })).toBe(false)
  })
  it('coste: una participación a 3.000', () => {
    const f = { ...emptyPurchase('2026-06-01'), category: 'cost', code: 'PART-01', name: 'Participación', price: '3000' }
    expect(purchaseEntry(f)).toEqual([{ account: '250', debit: 3000, credit: 0 }, { account: '572', debit: 0, credit: 3000 }])
    expect(purchasePayload(f, 'e').nominal).toBeUndefined()
  })
  it('sin código, nombre o precio no se compra', () => {
    expect(purchaseReady(emptyPurchase('2026-06-01'))).toBe(false)
  })
})
