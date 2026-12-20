import { describe, expect, it } from 'vitest'
import { cashDate, cashScale, invalidRule, quarterOf, rulesPayload } from '../src/budgetCash'

// v0.85.0 · Costes XI: el calendario de cobros y pagos (las mismas reglas que erp.budget_cash_date, migración 0124)
const days = (n) => ({ pay_rule: 'days', days: n })

describe('el calendario de cobros y pagos', () => {
  it('a 30 días: lo de junio se cobra en julio; lo de diciembre, en enero', () => {
    expect(cashDate(2026, 6, days(30))).toBe('2026-07-15')
    expect(cashDate(2026, 12, days(30))).toBe('2027-01-14')
  })
  it('a 60 días (máximo legal): lo de mayo se paga en julio, también con febrero de por medio', () => {
    expect(cashDate(2026, 5, days(60))).toBe('2026-07-14')
    expect(cashDate(2026, 1, days(60))).toBe('2026-03-16')
    expect(cashDate(2026, 7, days(60))).toBe('2026-09-13')
  })
  it('en el mes (0 días) y el neto de la nómina, a fin de mes', () => {
    expect(cashDate(2026, 7, days(0))).toBe('2026-07-15')
    expect(cashDate(2026, 2, { pay_rule: 'month_end' })).toBe('2026-02-28')
  })
  it('Seguridad Social: el último día del mes siguiente', () => {
    expect(cashDate(2026, 6, { pay_rule: 'next_month' })).toBe('2026-07-31')
    expect(cashDate(2026, 12, { pay_rule: 'next_month' })).toBe('2027-01-31')
    expect(cashDate(2026, 1, { pay_rule: 'next_month' })).toBe('2026-02-28')
  })
  it('IGIC e IRPF: el día 20 del mes siguiente al trimestre', () => {
    const q = { pay_rule: 'quarter', pay_day: 20 }
    expect(cashDate(2026, 4, q)).toBe('2026-07-20')
    expect(cashDate(2026, 6, q)).toBe('2026-07-20')
    expect(cashDate(2026, 9, q)).toBe('2026-10-20')
    expect(cashDate(2026, 12, q)).toBe('2027-01-20')
    expect(cashDate(2026, 1, { pay_rule: 'quarter', pay_day: 31 })).toBe('2026-04-30')
  })
  it('el trimestre de cada mes', () => {
    expect([1, 3, 4, 6, 7, 9, 10, 12].map(quarterOf)).toEqual([1, 1, 2, 2, 3, 3, 4, 4])
  })
  it('una regla sin tipo de cobro no tiene fecha', () => {
    expect(cashDate(2026, 1, {})).toBeNull()
  })
})

describe('las reglas que se editan', () => {
  it('días, día de pago y tipo dentro de sus límites', () => {
    expect(invalidRule({ pay_rule: 'days', days: '30', rate: '7' })).toBe(false)
    expect(invalidRule({ pay_rule: 'days', days: '400', rate: '7' })).toBe(true)
    expect(invalidRule({ pay_rule: 'days', days: '2.5', rate: '7' })).toBe(true)
    expect(invalidRule({ pay_rule: 'quarter', pay_day: '0', rate: '8' })).toBe(true)
    expect(invalidRule({ pay_rule: 'next_month', rate: '' })).toBe(true)
    expect(invalidRule({ pay_rule: 'month_end', rate: '0' })).toBe(false)
  })
  it('solo se manda lo que cada regla usa', () => {
    expect(rulesPayload([
      { concept: 'sales', pay_rule: 'days', days: '30', rate: '7' },
      { concept: 'irpf', pay_rule: 'quarter', pay_day: '20', rate: '8' },
      { concept: 'purchases_food', pay_rule: 'days', days: '60', rate: '0', materials: ['Aceite'] },
    ])).toEqual([
      { concept: 'sales', days: 30, rate: 7 },
      { concept: 'irpf', pay_day: 20, rate: 8 },
      { concept: 'purchases_food', days: 60, rate: 0, materials: ['Aceite'] },
    ])
  })
})

describe('la escala del gráfico', () => {
  it('de 0 a un máximo redondo', () => {
    const s = cashScale([{ collections: 56817, payments: 41423.56, final: 35393.44 }, { collections: 56817, payments: 29375.47, final: 90276.5 }])
    expect(s.lo).toBe(0)
    expect(s.hi).toBe(100000)
    expect(s.ticks).toEqual([0, 25000, 50000, 75000, 100000])
  })
  it('con una necesidad de financiación, el eje baja de 0', () => {
    const s = cashScale([{ collections: 56817, payments: 41423.56, final: -34606.56 }])
    expect(s.lo).toBe(-50000)
    expect(s.hi).toBe(100000)
  })
})

// v0.86.0 · AF-116: la verdura (fresca y perecedera) tiene su propia regla, a 30 días, y también elige sus materiales
describe('AF-116 · la verdura, a 30 días', () => {
  it('la regla de la verdura manda sus materiales y se paga a los 30 días del día 15', () => {
    expect(rulesPayload([{ concept: 'purchases_fresh', pay_rule: 'days', days: '30', rate: '0', materials: ['Pimiento rojo'] }]))
      .toEqual([{ concept: 'purchases_fresh', days: 30, rate: 0, materials: ['Pimiento rojo'] }])
    expect(cashDate(2026, 7, { pay_rule: 'days', days: 30 })).toBe('2026-08-14')
    expect(cashDate(2026, 7, { pay_rule: 'days', days: 60 })).toBe('2026-09-13')
  })
})
