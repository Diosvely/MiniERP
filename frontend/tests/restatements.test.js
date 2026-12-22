import { describe, expect, it } from 'vitest'
import { amountOf, depreciationAfter, inWindow, priorLines, relatedSplit, taxEffect } from '../src/restatements'

// v0.98.0 · las mismas cifras que la fase 121 (ADR 0109)
describe('efecto en el impuesto', () => {
  it('el error del seguro: 2.400 menos el 25 % son 1.800 a reservas', () => {
    expect(taxEffect(2400, 25)).toEqual({ tax: 600, net: 1800 })
    expect(priorLines('480', 2400, 25)).toEqual([
      { account_no: '480', debit: 2400, credit: 0 }, { account_no: '113', debit: 0, credit: 1800 }, { account_no: '4752', debit: 0, credit: 600 }])
  })
  it('si baja las reservas, el impuesto se recupera en la 4709', () => {
    expect(priorLines('310', -29.14, 25)).toEqual([
      { account_no: '310', debit: 0, credit: 29.14 }, { account_no: '113', debit: 21.85, credit: 0 }, { account_no: '4709', debit: 7.29, credit: 0 }])
  })
  it('siempre cuadra, y sin impuesto no hay línea de impuesto', () => {
    for (const g of [0.01, 33.33, -1234.57]) {
      const sum = (k) => Math.round(priorLines('480', g, 25).reduce((a, l) => a + l[k], 0) * 100)
      expect(sum('debit')).toBe(sum('credit'))
    }
    expect(priorLines('480', 2400, 0, '121').map((l) => l.account_no)).toEqual(['480', '121'])
  })
})

describe('amortización tras el cambio de estimación', () => {
  it('el molino: 48.000 a 10 años pasa a 6 tras un año', () => {
    expect(depreciationAfter({ net: 43200, lifeMonths: 72, usedMonths: 12 })).toEqual({ left: 60, monthly: 720, yearly: 8640 })
  })
  it('el valor residual también cuenta', () => {
    expect(depreciationAfter({ net: 43200, residual: 7200, lifeMonths: 72, usedMonths: 12 }).monthly).toBe(600)
  })
  it('sin meses por delante, o si el residual no cabe, no hay cuota', () => {
    expect(depreciationAfter({ net: 43200, lifeMonths: 12, usedMonths: 12 })).toBeNull()
    expect(depreciationAfter({ net: 100, residual: 100, lifeMonths: 24, usedMonths: 12 })).toBeNull()
  })
})

describe('partes vinculadas', () => {
  it('comprar más caro, o vender más barato, es un reparto al socio; al revés, una aportación', () => {
    expect(relatedSplit('purchase', 6000, 5000)).toEqual({ fair: 5000, difference: 1000, effect: 'distribution' })
    expect(relatedSplit('sale', 4000, 5000).effect).toBe('distribution')
    expect(relatedSplit('purchase', 4000, 5000).effect).toBe('contribution')
    expect(relatedSplit('sale', 6000, 5000).effect).toBe('contribution')
    expect(relatedSplit('sale', 5000, 5000)).toEqual({ fair: 5000, difference: 0, effect: 'none' })
  })
})

describe('hechos posteriores e importes', () => {
  it('solo entre el cierre y la formulación', () => {
    expect(inWindow('2026-12-31', '2026-12-31', '2027-03-31')).toBe(false)
    expect(inWindow('2027-02-15', '2026-12-31', '2027-03-31')).toBe(true)
    expect(inWindow('2027-04-01', '2026-12-31', '2027-03-31')).toBe(false)
  })
  it('lee importes con coma o con punto', () => {
    expect(['2.400,50', '2400.5', '', 'x'].map(amountOf)).toEqual([2400.5, 2400.5, 0, 0])
  })
})
