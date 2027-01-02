import { describe, expect, it } from 'vitest'
import { advanceAmount, bookPart, fcText, fxDifference, fxPayment, fxPreviewEntry, fxRefund, parseRate, rateText, round2, toEur, yearEndDifference } from '../src/fx'

// Las cifras del caso «Salsas Laurisilva» (diseño v0.91.0, §3); la fase 114 comprueba las mismas en SQL
describe('la conversión: divisa / tipo, al céntimo', () => {
  it('las operaciones del caso', () => {
    expect(toEur(10000, 1.1)).toBe(9090.91)
    expect(toEur(6000, 1.05)).toBe(5714.29)
    expect(toEur(5000, 1.06)).toBe(4716.98)
    expect(toEur(2000, 1.07)).toBe(1869.16)
    expect(toEur(5000, 1.04)).toBe(4807.69)
    expect(toEur(4000, 1.08)).toBe(3703.7)
    expect(toEur(4000, 1.12)).toBe(3571.43)
  })
  it('redondea como PostgreSQL (la mitad, lejos del cero)', () => {
    expect(round2(0.125)).toBe(0.13)
    expect(round2(-0.125)).toBe(-0.13)
    expect(round2(1.005)).toBe(1.01)
  })
  it('lee el tipo en español o en inglés', () => {
    expect(parseRate('1,10')).toBe(1.1)
    expect(parseRate('1.08')).toBe(1.08)
    expect(parseRate('')).toBeNull()
    expect(parseRate('0')).toBeNull()
    expect(parseRate('-1')).toBeNull()
  })
})

describe('el cobro y el pago: la diferencia de cambio', () => {
  it('cobro parcial de 6.000 USD a 1,05: baja 5.454,55 y +259,74 (768)', () => {
    const book = bookPart(9090.91, 10000, 6000)
    expect(book).toBe(5454.55)
    expect(fxDifference('collection', book, 5714.29)).toBe(259.74)
  })
  it('pago de 5.000 USD a 1,04: baja 4.716,98 y −90,71 (668)', () => {
    expect(bookPart(4716.98, 5000, 5000)).toBe(4716.98)
    expect(fxDifference('payment', 4716.98, 4807.69)).toBe(-90.71)
  })
  it('si se liquida todo, sale todo lo pendiente (sin céntimos sueltos)', () => {
    expect(bookPart(3636.36, 4000, 4000)).toBe(3636.36)
  })
  it('un cobro posterior al cierre usa el tipo en libros puesto al día', () => {
    const p = fxPayment('collection', 1.12, [{ invoice_id: 'f', pending_fc: 4000, pending_eur: 3703.7 }], { f: 4000 })
    expect([p.cash, p.book, p.loss, p.gain]).toEqual([3571.43, 3703.7, 132.27, 0])
    expect(fxPreviewEntry('collection', '430', '572', p)).toEqual([
      { account_no: '572', debit: 3571.43, credit: 0 },
      { account_no: '668', debit: 132.27, credit: 0 },
      { account_no: '430', debit: 0, credit: 3703.7 },
    ])
  })
  it('el asiento del cobro del caso', () => {
    const p = fxPayment('collection', 1.05, [{ invoice_id: 'f', pending_fc: 10000, pending_eur: 9090.91 }], { f: 6000 })
    expect(fxPreviewEntry('collection', '430', '572', p)).toEqual([
      { account_no: '572', debit: 5714.29, credit: 0 },
      { account_no: '430', debit: 0, credit: 5454.55 },
      { account_no: '768', debit: 0, credit: 259.74 },
    ])
  })
  it('el asiento del pago del caso', () => {
    const p = fxPayment('payment', 1.04, [{ invoice_id: 'f', pending_fc: 5000, pending_eur: 4716.98 }], { f: 5000 })
    expect(fxPreviewEntry('payment', '400', '572', p)).toEqual([
      { account_no: '400', debit: 4716.98, credit: 0 },
      { account_no: '668', debit: 90.71, credit: 0 },
      { account_no: '572', debit: 0, credit: 4807.69 },
    ])
  })
})

describe('el cierre: las partidas monetarias al tipo del 31-12', () => {
  it('4.000 USD por cobrar: 3.636,36 → 3.703,70 (+67,34)', () => {
    expect(yearEndDifference('sale', 4000, 3636.36, 1.08)).toEqual({ newEur: 3703.7, difference: 67.34 })
  })
  it('un proveedor en divisa: si el euro baja, se debe más (−)', () => {
    expect(yearEndDifference('purchase', 1000, 900.9, 1.05)).toEqual({ newEur: 952.38, difference: -51.48 })
  })
  it('los totales de 2026: 768 = 327,08, 668 = 90,71, neto +236,37', () => {
    expect(round2(259.74 + 67.34)).toBe(327.08)
    expect(round2(327.08 - 90.71)).toBe(236.37)
    expect(round2(5714.29 - 1869.16 - 4807.69)).toBe(-962.56)
  })
})

describe('en pantalla', () => {
  it('el tipo y el importe en divisa', () => {
    expect(rateText(1.1)).toBe('1,10')
    expect(rateText(1.0825, 'en')).toBe('1.0825')
    expect(fcText(10000, 'USD')).toBe('10.000,00 USD')
    expect(fcText(4000, 'USD')).toBe('4.000,00 USD')
  })
})

// v1.21.12 · ADR 0143: las cifras salen de la norma (ICAC, consulta 2 del BOICAC 108); la fase 149 comprueba las mismas en SQL
describe('anticipos y devoluciones en divisa', () => {
  const ant = (share, account_no = '40700001') => [{ invoice_id: 'a', pending_fc: 2000, pending_eur: 1869.16, advance: { account_no, share } }]
  it('pagar un anticipo de 1,07 a 1,00: del banco salen 2.000 y eso vale', () => {
    const p = fxPayment('payment', 1, ant(1), { a: 2000 })
    expect(p).toMatchObject({ book: 1869.16, cash: 2000, gain: 0, loss: 0, advances: [{ account_no: '40700001', amount: 130.84 }] })
    expect(fxPreviewEntry('payment', '400', '572', p)).toEqual([
      { account_no: '400', debit: 1869.16, credit: 0 }, { account_no: '572', debit: 0, credit: 2000 }, { account_no: '40700001', debit: 130.84, credit: 0 }])
  })
  it('cobrarlo a 1,20: la 438 baja, sin gasto', () => {
    const p = fxPayment('collection', 1.2, ant(1, '43800001'), { a: 2000 })
    expect(p).toMatchObject({ cash: 1666.67, gain: 0, loss: 0 })
    const e = fxPreviewEntry('collection', '430', '572', p)
    expect(e).toContainEqual({ account_no: '43800001', debit: 202.49, credit: 0 })
    expect(round2(e.reduce((s, l) => s + l.debit - l.credit, 0))).toBe(0)
  })
  it('ya descontado, es una deuda normal: a la 668', () => {
    expect(fxPayment('payment', 1, ant(0), { a: 2000 })).toMatchObject({ loss: 130.84, advances: [] })
  })
  it('devolver: 1.000 USD en libros a 833,33, con el dólar a 1,25', () => {
    const i = { invoice_id: 'f', pending_fc: -1000, pending_eur: -833.33 }
    expect(fxRefund(false, 1.25, i, 1000)).toMatchObject({ book: 833.33, cash: 800, gain: 33.33, loss: 0 })
    expect(fxRefund(true, 1.25, i, 1000)).toMatchObject({ book: 833.33, cash: 800, gain: 0, loss: 33.33 })
  })
  it('se descuenta en la divisa, no en euros', () => {
    expect(advanceAmount({ currency_code: 'USD', pending: 1869.16, pending_fc: 2000 })).toBe(2000)
    expect(advanceAmount({ pending: 500 })).toBe(500)
  })
})
