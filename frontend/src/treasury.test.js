import { describe, expect, it } from 'vitest'
import { accountState, available, cashWarning, ibanBlocks, kindsFor } from './treasury'
import es from './i18n/es'
import en from './i18n/en'

describe('Tesorería I (v0.62.0)', () => {
  it('el tipo de ficha sale del prefijo de la cuenta', () => {
    expect(kindsFor('57000001')).toEqual(['cash'])
    expect(kindsFor('57200003')).toEqual(['bank'])
    expect(kindsFor('52010001')).toEqual(['credit_line'])
    expect(kindsFor('43000001')).toEqual([])
  })
  it('la caja en negativo es un error; el banco en descubierto, un aviso', () => {
    expect(accountState('cash', -10, 0).level).toBe('error')
    expect(accountState('cash', 10, 0).level).toBe('ok')
    expect(accountState('bank', -500, 1000).key).toBe('overdraft')
    expect(accountState('bank', -1500, 1000).key).toBe('overLimit')
    expect(accountState('credit_line', -12000, 10000).key).toBe('overLimit')
    expect(accountState('credit_line', -8000, 10000).level).toBe('ok')
  })
  it('lo disponible suma el descubierto o lo que queda de la póliza', () => {
    expect(available('cash', 300, 0)).toBe(300)
    expect(available('bank', -200, 1000)).toBe(800)
    expect(available('credit_line', -8000, 10000)).toBe(2000)
  })
  it('el aviso de cash_check y el IBAN en bloques', () => {
    expect(cashWarning({ warning: null })).toBeNull()
    expect(cashWarning({ warning: 'cash_negative', after: -5, limit: 0 })).toEqual({ key: 'cash_negative', after: -5, limit: 0 })
    expect(ibanBlocks('ES0012345678901234567890')).toBe('ES00 1234 5678 9012 3456 7890')
  })
  it('los textos existen en los dos idiomas', () => {
    for (const d of [es, en]) {
      expect(d.nav.treasury.label).toBeTruthy()
      for (const k of ['cash_negative', 'over_limit']) expect(d.tre.warn[k]).toContain('{x}')
      for (const k of ['cash', 'bank', 'credit_line']) expect(d.tre.kinds[k]).toBeTruthy()
      expect(d.adv.deduct).toContain('{n}')
      expect(d.pay.cancelledOn).toContain('{d}')
    }
  })
})
