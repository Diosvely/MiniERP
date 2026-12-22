import { describe, expect, it } from 'vitest'
import { constructionMonth, fixedMonth, hotelMonth, invalidForm, invalidValue, onlineMonth, pygRows, retailMonth, servicesMonth, toAssumptions, toForm } from '../src/budgetEngines'
import { friendlyError } from '../src/errors'
import es from '../src/i18n/es'

// Enero de 2027 de los cinco casos (diseño v0.97.0, §3.1); la fase 120 comprueba las mismas cifras en SQL
describe('los cinco motores, en enero de 2027', () => {
  it('comercio: ventas 309.000, coste 225.909,90, mermas 4.532, tarjeta 825,73 y resultado 8.432,37', () => {
    const fixed = fixedMonth([33000, 7500, 13000, 4500, 4000, 3000].map((amount) => ({ amount, growth: 2 })).concat({ amount: 3000 }), 31)
    expect(fixed).toBe(69300)
    const families = [[105000, 28, 2.285714, 0], [21000, 45, 4.285714, 0], [96000, 22, 0.729167, 3], [54000, 25, 0.37037, 7], [24000, 30, 0.833333, 7]]
      .map(([base, margin, shrinkage, tax]) => ({ base, growth: 3, margin, shrinkage, tax }))
    expect(retailMonth({ families, cardShare: 65, cardFee: 0.4, fixed })).toEqual({ sales: 309000, cost: 225909.9, shrinkage: 4532, card: 825.73, result: 8432.37 })
  })
  it('tienda online: ingreso neto 123.060, coste 46.872, pasarela 1.849,18, marketplace 6.300, envíos 29.988 y resultado 13.444,82', () => {
    const fixed = 9000 + fixedMonth([12000, 2000, 500, 800].map((amount) => ({ amount, growth: 2 })), 31)
    expect(fixed).toBe(24606)
    const channels = [{ kind: 'own', orders: 2100, taxed: 30, returns: 8, shipping: 6, feePct: 1.4, feeFixed: 0.25 }, { kind: 'marketplace', orders: 1050, taxed: 20, returns: 12, shipping: 0, feePct: 15, feeFixed: 0 }]
    expect(onlineMonth({ channels, price: 40, cost: 16, resale: 75, tax: 7, shipCost: 9.52, fixed })).toEqual({ income: 123060, goods: 46872, fees: [1849.18, 6300], shipping: 29988, result: 13444.82 })
  })
  it('hotel: 2.666 noches, GOP 179.599,85 (39,63 %), RevPAR 98,90 y resultado 128.599,85', () => {
    const fixed = fixedMonth([{ amount: 157000, growth: 3 }, { amount: 240, per: 'day' }, ...[22000, 6000, 6000, 5000, 4000, 2000, 500].map((amount) => ({ amount, growth: 2 }))], 31)
    expect(hotelMonth({ rooms: 100, days: 31, occupancy: 86, adr: 115, fb: 55, fbCost: 30, commission: 3.72, amenities: 1, fixed, below: 51000 }))
      .toEqual({ nights: 2666, rooms: 306590, food: 146630, gop: 179599.85, gopPct: 39.63, revpar: 98.9, result: 128599.85 })
  })
  it('servicios: ingresos 30.790, IGIC 2.155,30 y resultado 4.046', () => {
    const fixed = fixedMonth([{ amount: 22400, growth: 3 }, ...[1800, 700, 400, 300, 400].map((amount) => ({ amount, growth: 2 }))], 31)
    expect(fixed).toBe(26744)
    expect(servicesMonth({ fees: [{ amount: 18000, growth: 3 }, { amount: 1800, growth: 0 }], hours: 200, rate: 55, realization: 95, tax: 7, fixed })).toEqual({ income: 30790, tax: 2155.3, result: 4046 })
  })
  it('obra: ingresos 98.750, costes 86.666,67, reversión 1.250 y resultado 5.291,66', () => {
    const fixed = fixedMonth([60000, 12000, 500, 24000].map((amount) => ({ amount, per: 'year' })), 31)
    expect(fixed).toBe(8041.67)
    const contracts = [{ income: 480000, cost: 400000, months: 6 }, { income: 56250, cost: 60000, provision: 3750, months: 3 }]
    expect(constructionMonth({ contracts, fixed })).toEqual({ income: 98750, cost: 86666.67, reversal: 1250, result: 5291.66 })
  })
})

describe('el formulario de las hipótesis', () => {
  const h = { occupancy: [86, 50, 86, 86, 86, 86, 86, 86, 86, 86, 86, 86], adr: 115, tax_rate: 25, payroll: { ss_share: 24, worker: 6.35 },
    fixed: [{ name: 'Energía', name_en: 'Energy', amount: 22000, growth: 2, tax: 3 }, { name: 'Comidas', amount: 240, per: 'day' }, { name: 'Seguros', amount: 2000, below: true }] }
  it('lo que se guarda sin tocar nada es lo que había', () => {
    expect(toAssumptions('hotel', toForm('hotel', h))).toEqual(h)
    const shop = { growth: 3, invoice_days: [1, 16], families: [{ code: 'FRE', shrinkage: 2.285714 }], payroll: {}, fixed: [], otro: 1 }
    expect(toAssumptions('retail', toForm('retail', shop))).toEqual(shop)
  })
  it('la coma decimal vale, y lo vacío no se envía', () => {
    const form = toForm('hotel', h)
    expect(toForm('hotel', { adr: 98.9 }).values.adr).toBe('98,9')
    form.values.adr = '115,5'; form.values.fb = ''
    expect(toAssumptions('hotel', form)).toMatchObject({ adr: 115.5 })
    expect(toAssumptions('hotel', form)).not.toHaveProperty('fb')
  })
  it('no deja guardar una ocupación de más del 100 %, una realización negativa ni un coste sin nombre', () => {
    expect(invalidValue('101', { key: 'occupancy', unit: 'pct' })).toBe(true)
    expect(invalidValue('-5', { key: 'realization', unit: 'pct' })).toBe(true)
    expect(invalidValue('120', { key: 'realization', unit: 'pct' })).toBe(false)
    expect(invalidValue('mucho', { key: 'adr', unit: 'eur' })).toBe(true)
    const form = toForm('hotel', h)
    expect(invalidForm('hotel', form)).toBe(false)
    expect(invalidForm('hotel', { ...form, fixed: [{ ...form.fixed[0], name: ' ' }] })).toBe(true)
    expect(invalidForm('hotel', { ...form, values: { ...form.values, occupancy: [...form.values.occupancy.slice(1), ''] } })).toBe(true)
  })
})

describe('las filas del resultado', () => {
  const rows = [{ section: 'income', concept: 'sales', label: 'A', months: ['1.10', '2'], total: '3.10' }, { section: 'income', concept: 'sales', label: 'B', months: [1, 1], total: 2 },
    { section: 'variable', concept: 'shrinkage', label: 'A', months: [0.1, 0.2], total: 0.3 }, { section: 'variable', concept: 'shrinkage', label: 'B', months: [0.2, 0.1], total: 0.3 }]
  it('los costes variables se juntan por concepto; los ingresos, no', () => {
    const out = pygRows(rows)
    expect(out).toHaveLength(3)
    expect(out[2]).toMatchObject({ label: null, months: [0.3, 0.3], total: 0.6 })
    expect(pygRows(rows, true)).toHaveLength(4)
  })
})

describe('los errores del presupuesto, en lenguaje llano', () => {
  const t = (k) => k.split('.').reduce((o, x) => o?.[x], es) ?? k
  it.each([
    ['Budget assumption occupancy: it goes from 0 to 100 (not 101)', '«Ocupación» no puede ser 101'],
    ['Budget assumption adr: it must be a number', 'no se entiende'],
    ['Every fixed cost needs a name', 'falta el nombre'],
    ['Every family needs its code', 'falta el nombre'],
    ['The assumption occupancy does not belong to the retail engine', 'otro tipo de negocio'],
    ['The hotel engine does not match this company: its sector is retail', 'no es el de esta empresa'],
    ['Unknown budget engine: x', 'Elige un tipo'],
    ['The factory engine needs the 2027 budget by boxes: create it first', 'por cajas de 2027'],
    ['The hotel engine needs the number of rooms', 'Faltan datos'],
    ['Family NOPE does not exist: write its sales and its margin', 'NOPE no existe'],
    ['The budget has no income: there is no data from 2026 and the assumptions do not give any', 'no tiene ingresos'],
    ['New contract D: it costs more than its price. A contract with an expected loss needs its provision', 'cuesta más'],
    ['New contract D: the last month is before the first one', 'Revisa la obra'],
  ])('%s', (message, expected) => { expect(friendlyError(message, t).title).toContain(expected) })
})
