import { describe, expect, it } from 'vitest'
import { acceptPreview, billActions, billRoot, billTotals, isOverdue, remitSelection } from './bills'

const b = (o) => ({ id: o.id ?? 'x', direction: 'receivable', status: 'portfolio', amount: 100, expenses: 0, due_date: '2026-05-01', ...o })

describe('Cartera de efectos (v0.64.0)', () => {
  it('la raíz de las cuentas de efectos sale de la cuenta del tercero', () => {
    expect(billRoot('43000001')).toBe('431')
    expect(billRoot('44000003')).toBe('441')
    expect(billRoot('40000002')).toBe('401')
    expect(billRoot('41000009')).toBe('411')
    expect(billRoot('57200001')).toBeNull()
  })
  it('el asiento de la aceptación: 4310 D / 430 H para un cliente; 400 D / 401 H para un proveedor', () => {
    expect(acceptPreview('receivable', '43000001', 1070)).toEqual([
      { account_no: '4310', debit: 1070, credit: 0 }, { account_no: '43000001', debit: 0, credit: 1070 }])
    expect(acceptPreview('payable', '40000001', 50)).toEqual([
      { account_no: '40000001', debit: 50, credit: 0 }, { account_no: '401', debit: 0, credit: 50 }])
  })
  it('las acciones según el estado: la remesa no se deshace efecto a efecto', () => {
    expect(billActions(b({}))).toEqual(['collect', 'unpaid', 'undo'])
    expect(billActions(b({ direction: 'payable' }))).toEqual(['pay', 'undo'])
    expect(billActions(b({ status: 'collection' }))).toEqual(['collect', 'unpaid'])
    expect(billActions(b({ status: 'unpaid' }))).toEqual(['recover', 'undo'])
    expect(billActions(b({ status: 'paid' }))).toEqual(['undo'])
    expect(billActions(b({ status: 'cancelled' }))).toEqual([])
  })
  it('las cifras: el impagado suma los gastos repercutidos; lo anulado no cuenta', () => {
    const t = billTotals([b({ amount: 1070 }), b({ status: 'collection', amount: 535.5 }), b({ status: 'unpaid', amount: 535, expenses: 3 }),
                          b({ direction: 'payable', amount: 2140 }), b({ status: 'cancelled', amount: 999 }), b({ status: 'paid', amount: 1 })])
    expect(t).toEqual({ portfolio: 1070, collection: 535.5, unpaid: 538, payable: 2140 })
  })
  it('la remesa: solo efectos a cobrar en cartera', () => {
    const list = [b({ id: 'a', amount: 10.1 }), b({ id: 'b', amount: 20.2 }), b({ id: 'c', status: 'collection' }), b({ id: 'd', direction: 'payable' })]
    expect(remitSelection(list, ['a', 'b', 'c', 'd'])).toEqual({ n: 2, total: 30.3 })
  })
  it('vencido sin cobrar', () => {
    expect(isOverdue(b({}), '2026-05-02')).toBe(true)
    expect(isOverdue(b({}), '2026-05-01')).toBe(false)
    expect(isOverdue(b({ status: 'paid' }), '2026-06-01')).toBe(false)
  })
})
