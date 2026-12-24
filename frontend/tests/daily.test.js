import { describe, it, expect } from 'vitest'
import { addDay, cascadeDomain, cascadeSteps, fixedMonthEnd, formula, light, monthEnd, monthGrid, pace, qty, reportForm, reportPayload, reportTotals, toNumber, tone, variance, workingDays } from '../src/daily'
import es from '../src/i18n/es'
import { friendlyError } from '../src/errors'

// v0.99.0 · «Cada día es fin de mes» (ADR 0110): las mismas cifras de marzo de 2027 de la fábrica que comprueba la fase 122
describe('el ritmo y las previsiones (diseño, §1 y §3)', () => {
  it('mojo rojo: 850 cajas en 9 días de 20, con un plan de 2.000', () => {
    expect(pace(2000, 850, 9, 11)).toEqual({ toDate: 900, compliance: 94.44, pace: 94.44, needed: 104.55, atPace: 1888.89, atPlan: 1950, gap: -111.11, gapAtPlan: -50 })
  })
  it('mojo verde: 480 cajas con un plan de 1.000', () => {
    expect(pace(1000, 480, 9, 11)).toEqual({ toDate: 450, compliance: 106.67, pace: 53.33, needed: 47.27, atPace: 1066.67, atPlan: 1030, gap: 66.67, gapAtPlan: 30 })
  })
  it('sin días hechos no hay ritmo; sin días por hacer no hay ritmo necesario; pasado el plan, hacen falta 0', () => {
    expect(pace(100, 0, 0, 20)).toMatchObject({ compliance: null, pace: null, atPace: null, needed: 5, atPlan: 100 })
    expect(pace(100, 90, 20, 0)).toMatchObject({ needed: null, atPlan: 90, atPace: 90 })
    expect(pace(100, 120, 10, 10).needed).toBe(0)
  })
  it('un día que pesa 1,3 cuenta como 1,3', () => expect(pace(230, 130, 1.3, 1)).toMatchObject({ toDate: 130, compliance: 100, pace: 100, needed: 100 }))
})

describe('el semáforo', () => {
  it('en sus límites; en los costes, al revés', () => {
    expect([98, 97.99, 90, 89.99].map((r) => light('up', r))).toEqual(['green', 'amber', 'amber', 'red'])
    expect([102, 102.01, 110, 110.01].map((r) => light('down', r))).toEqual(['green', 'amber', 'amber', 'red'])
    expect(light('up', null)).toBe('none')
  })
  it('los umbrales se pueden cambiar', () => expect(light('up', 90.91, { green_min: 98, amber_min: 92, cost_green: 102, cost_red: 110 })).toBe('red'))
})

describe('la cascada', () => {
  it('mano de obra: −76,80 − 187,20 + 205,00 = −59,00', () => {
    expect(variance({ planUnits: 1350, units: 1330, norm: 0.32, price: 12, qty: 410, paid: 12.5 })).toEqual({ volume: -76.8, quantity: -187.2, price: 205, total: -59 })
  })
  it('pimienta: −240 + 120 + 210 = +90; hierbas: +90 + 10 + 0 = +100', () => {
    expect(variance({ planUnits: 900, units: 850, norm: 0.8, price: 6, qty: 700, paid: 6.3 })).toEqual({ volume: -240, quantity: 120, price: 210, total: 90 })
    expect(variance({ planUnits: 450, units: 480, norm: 0.6, price: 5, qty: 290, paid: 5 })).toEqual({ volume: 90, quantity: 10, price: 0, total: 100 })
  })
  it('cada paso empieza donde acaba el anterior, y el color depende de si es un coste', () => {
    const c = cascadeSteps([{ cause: 'volume', amount: -76.8 }, { cause: 'productivity', amount: -187.2 }, { cause: 'rate', amount: 205 }, { cause: 'reason', amount: 999 }], 'down')
    expect(c.steps.map((s) => [s.from, s.to, s.tone])).toEqual([[0, -76.8, 'up'], [-76.8, -264, 'up'], [-264, -59, 'down']])
    expect(c).toMatchObject({ total: -59, tone: 'up' })
    expect(cascadeDomain(c)).toEqual({ lo: -264, hi: 0 })
    expect([tone(5, 'up'), tone(-5, 'up'), tone(0, 'up'), tone(5, 'down')]).toEqual(['up', 'down', 'zero', 'down'])
    expect(cascadeDomain(cascadeSteps([], 'up'))).toEqual({ lo: 0, hi: 1 })
  })
  it('la cuenta se escribe con sus números', () => {
    expect(formula([1330, 1350, 0.32, 12], (v) => qty(v, 'es'))).toBe('(1.330 − 1.350) × 0,32 × 12')
    expect(formula(null, String)).toBe('')
  })
})

describe('el margen previsto de Salsas: 6.724, 656 menos que el plan', () => {
  it('lo real hasta ayer más el plan de los días que quedan', () => {
    const sales = monthEnd(24000, 10200, 9, 11) + monthEnd(10000, 4800, 9, 11), labour = monthEnd(11520, 5125, 9, 11)
    const materials = monthEnd(9600, 4410, 9, 11) + monthEnd(3000, 1450, 9, 11), energy = monthEnd(1500, 700, 9, 11), ads = fixedMonthEnd(1000, 900, 300)
    expect([sales, labour, materials, energy, ads]).toEqual([33700, 11461, 12790, 1525, 1200])
    expect(sales - labour - materials - energy - ads).toBe(6724)
  })
  it('un gasto fijo que aún no ha llegado se cuenta entero', () => expect(fixedMonthEnd(1000, 200, 0)).toBe(1000))
})

describe('el parte y el calendario', () => {
  const month = { products: [{ id: 'r', name: 'Mojo rojo' }, { id: 'p', name: 'Mojo picón' }], costs: [{ date: '2027-03-02', concept: 'Energía', amount: 78 }],
    plan: [{ kind: 'product', product_id: 'r', concept: 'Mojo rojo', price: 12 }, { kind: 'labour', price: 12 }, { kind: 'material', product_id: 'r', concept: 'Pimienta', price: 6 }, { kind: 'variable', concept: 'Energía', price: 0.5 }],
    reports: [{ date: '2027-03-02', product_id: 'r', boxes: 96, hours: 29, hour_cost: 12.5, sale_price: 12, materials: [{ concept: 'Pimienta', kg: 79, price: 6.3 }] }] }
  it('un día guardado sale con sus números; uno nuevo, con los precios del plan', () => {
    const saved = reportForm(month, '2027-03-02'), fresh = reportForm(month, '2027-03-15')
    expect(saved).toMatchObject({ saved: true, products: [{ boxes: '96', hour_cost: '12,5', materials: [{ kg: '79', price: '6,3' }] }], costs: [{ concept: 'Energía', amount: '78' }] })
    expect(saved.products).toHaveLength(1)   // el mojo picón no está en el plan del mes
    expect(fresh).toMatchObject({ saved: false, products: [{ boxes: '', hour_cost: '12', sale_price: '12', materials: [{ kg: '', price: '6' }] }] })
  })
  it('se manda con números, y un número que no vale no se manda', () => {
    const f = reportForm(month, '2027-03-02')
    expect(reportPayload('e', f, { concept: 'Energía', amount: '300', date: '2027-03-20' })).toEqual({ company_id: 'e', date: '2027-03-02',
      products: [{ product_id: 'r', boxes: 96, hours: 29, hour_cost: 12.5, sale_price: 12, materials: [{ concept: 'Pimienta', kg: 79, price: 6.3 }] }], costs: [{ concept: 'Energía', amount: 78 }, { concept: 'Energía', amount: 300, date: '2027-03-20' }] })
    expect(reportPayload('e', { ...f, products: [{ ...f.products[0], boxes: '-3' }] })).toBeNull()
    expect([toNumber('1,5'), toNumber(''), toNumber('x')]).toEqual([1.5, 0, NaN])
    expect(reportTotals(month)).toEqual({ boxes: { r: 96 }, hours: 29, days: 1 })
  })
  it('marzo de 2027 empieza en lunes y ocupa cinco semanas', () => {
    const days = Array.from({ length: 31 }, (_, i) => ({ day: `2027-03-${String(i + 1).padStart(2, '0')}`, weight: (i % 7) > 4 ? 0 : 1 }))
    const grid = monthGrid(days, 2027, 3)
    expect([grid.length, grid[0][0].day, grid[4][2].day, grid[4][3]]).toEqual([5, '2027-03-01', '2027-03-31', null])
    expect(workingDays(days, 2027, 3)).toBe(23)
    expect([addDay('2027-03-01', -1), addDay('2026-12-31', 1)]).toEqual(['2027-02-28', '2027-01-01'])
  })
})

describe('los errores se explican', () => {
  const t = (k) => k.split('.').reduce((o, p) => o?.[p], es) ?? k
  it.each([
    ['There is no plan for 05/2028: the daily plan comes from the monthly one', 'No hay plan para 05/2028'],
    ['The report needs at least one product', 'le falta un producto'], ['The figures of the report cannot be negative', 'número negativo'], ['There is no report for that day', 'no tiene parte'],
    ['The weight of a day goes from 0 to 10', 'de 0 a 10'], ['The thresholds are not in order: amber below green, and green below red for costs', 'no están en orden'],
  ])('%s', (message, text) => { expect(friendlyError({ message }, t, 'es').title).toContain(text) })
})
