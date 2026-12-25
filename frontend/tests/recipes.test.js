import { describe, it, expect } from 'vitest'
import { USAGE, acceptOrder, consumed, formCost, lineVariance, orderForm, orderParams, recipeCost, recipeForm, recipeOk, recipePayload, usageForm, usageOk, usagePayload, varianceCauses } from '../src/recipes'
import { cascadeSteps } from '../src/daily'
import { friendlyError } from '../src/errors'
import es from '../src/i18n/es'

// v1.6.0 · Escandallos y «¿Acepto este pedido o reserva?» (ADR 0117): las mismas cifras de julio que comprueba la fase 126
const TI = [[0.45, 14, 0.55, 14.5], [0.80, 2.5, 0.95, 2.5], [0.30, 5, 0.30, 5], [0.25, 3, 0.30, 3], [2, 1.5, 2.2, 1.5], [1, 1.45, 1, 1.45]]
const DAYS = 2392
const lines = TI.map(([quantity, price]) => ({ quantity, price }))
const july = TI.map(([quantity, price, realQty, realPrice]) => lineVariance(DAYS, { quantity, price }, DAYS * realQty, realPrice))
const sum = (k) => Math.round(july.reduce((s, x) => s + x[k], 0) * 100) / 100

describe('el escandallo del todo incluido', () => {
  it('15,00 € por persona y día', () => expect(recipeCost(lines)).toBe(15))
  it('lo que se pierde al cocinar encarece: 0,25 kg a 1,20 € con un rendimiento del 80 %', () => expect(recipeCost([{ quantity: 0.25, price: 1.2, yieldPct: 80 }, { quantity: 1, price: 0.02 }])).toBe(0.4))
  it('julio: 35.880 previstos, 41.860 reales y 5.980 de más', () => expect([sum('standard'), sum('real'), sum('total'), sum('quantity'), sum('price')]).toEqual([35880, 41860, 5980, 5322.2, 657.8]))
  it('las cinco líneas de la cascada, y suman la diferencia', () => {
    const causes = varianceCauses(july.map((x, i) => ({ line_id: i, quantity_variance: x.quantity, price_variance: x.price })))
    expect(causes.map((c) => [c.line.line_id, c.kind, c.amount])).toEqual([[0, 'quantity', 3348.8], [0, 'price', 657.8], [1, 'quantity', 897], [3, 'quantity', 358.8], [4, 'quantity', 717.6]])
    expect(cascadeSteps(causes, 'down').total).toBe(5980)
  })
})

describe('¿lo acepto?', () => {
  const group = { units: 40, price: 55, variable: 6.3 }
  it('con sitio: deja 1.948 € y nadie pierde su habitación', () => expect(acceptOrder({ ...group, free: 558, displacedMargin: 133.7 })).toEqual({ unitMargin: 48.7, margin: 1948, displaced: 0, displacedCost: 0, net: 1948, minPrice: 6.3, recommendation: 'accept' }))
  it('al 99 %: 4 libres, 36 noches quitadas a 133,70 €, y se rechaza', () => expect(acceptOrder({ ...group, free: 4, displacedMargin: 133.7 })).toMatchObject({ displaced: 36, displacedCost: 4813.2, net: -2865.2, recommendation: 'reject' }))
  it('aguanta hasta 14 noches quitadas; con 15 ya no', () => expect([14, 15].map((d) => acceptOrder({ ...group, free: 40 - d, displacedMargin: 133.7 }).recommendation)).toEqual(['accept', 'reject']))
  it('el pedido de la imprenta: 2.000 calendarios, 30 horas de máquina y 40 libres', () => expect(acceptOrder({ units: 2000, price: 0.9, variable: 0.375, perUnit: 0.015, free: 40 })).toMatchObject({ margin: 1050, displaced: 0, recommendation: 'accept' }))
  it('sin saber la capacidad, se supone que sobra; a precio de coste, da igual; sin unidades no hay precio mínimo', () => {
    expect(acceptOrder(group).displaced).toBe(0)
    expect(acceptOrder({ units: 10, price: 5, variable: 5 }).recommendation).toBe('indifferent')
    expect(acceptOrder({ units: 0, price: 5, variable: 5 }).minPrice).toBeNull()
  })
})

describe('los formularios', () => {
  const saved = { id: 'r', code: 'TI', name: 'Todo incluido', name_en: 'All inclusive', service_unit: 'person_day', family: 'COC', bundle: 'TI', people_per_unit: 2, written_units: null,
    components: [{ id: 'a', name: 'Pan', name_en: 'Bread', kind: 'food', unit: 'kg', quantity: 0.25, standard_price: 3, yield_pct: 100 }],
    lines: [{ line_id: 'a', name: 'Pan', standard_price: 3, initial_qty: 40, purchased_qty: 717.6, final_qty: 40, other_qty: 0, real_price: 3 }] }
  it('un escandallo guardado va y vuelve igual, y enseña su coste antes de guardar', () => {
    const f = recipeForm(saved)
    expect([f.lines[0].quantity, recipeOk(f), formCost(f)]).toEqual(['0,25', true, 0.75])
    expect(recipePayload('e', f)).toMatchObject({ recipe_id: 'r', people_per_unit: 2, name_en: 'All inclusive', lines: [{ id: 'a', quantity: 0.25, standard_price: 3, yield_pct: 100, name_en: 'Bread' }] })
    expect(recipePayload('e', { ...f, name: 'Media pensión' }).name_en).toBeNull()
  })
  it('no deja guardar uno vacío ni un rendimiento imposible', () => {
    expect(recipeOk(recipeForm(null))).toBe(false)
    const f = recipeForm(saved)
    expect(['0', '101', 'x', ''].map((yieldPct) => recipeOk({ ...f, lines: [{ ...f.lines[0], yieldPct }] }))).toEqual([false, false, false, false])
    expect(recipeOk({ ...f, code: 'con espacio' })).toBe(false)
  })
  it('lo gastado: lo que había más lo comprado menos lo que queda', () => {
    const f = usageForm(saved)
    expect(consumed(f.lines[0])).toBeCloseTo(717.6)
    expect([usageOk(f, false), usageOk(f, true), usageOk({ ...f, units: '10' }, true)]).toEqual([true, false, true])
    expect(usageOk({ ...f, lines: [{ ...f.lines[0], final_qty: '9999' }] }, false)).toBe(false)
    expect(usagePayload('e', saved, '2026-07-01', f)).toEqual({ company_id: 'e', recipe_id: 'r', month: '2026-07-01', units: null, lines: [{ line_id: 'a', ...Object.fromEntries(USAGE.map((k) => [k, saved.lines[0][k]])) }] })
  })
  it('la petición: lo vacío no se manda, y con un dato malo no se calcula', () => {
    const params = { check_in: '2026-07-13', rooms: 10, nights: 4, price: 55, displaced_price: 140, variable_costs: [{ key: 'laundry', amount: 2.3 }] }
    const f = orderForm('hotel', params)
    expect(orderParams('hotel', f)).toEqual(params)
    expect(orderParams('hotel', { ...f, expected_pct: '99' }).expected_pct).toBe(99)
    expect([{ expected_pct: '101' }, { rooms: '0' }, { check_in: '' }, { price: 'x' }, { costs: [{ key: 'laundry', amount: '-1' }] }].map((x) => orderParams('hotel', { ...f, ...x }))).toEqual([null, null, null, null, null])
    expect(orderParams('order', orderForm('order', null))).toBeNull()
  })
})

describe('los errores, en claro', () => {
  const t = (k) => k.split('.').reduce((o, p) => o?.[p], es) ?? k
  it('cada uno con su frase', () => {
    expect(friendlyError('Recipe TI already exists', t).title).toBe('Ya hay un escandallo con el código TI')
    expect(friendlyError('The consumption adds up to 99000.00 and the count of the family says 48423.95', t)).toMatchObject({ title: 'Lo gastado suma 99.000,00 € y el recuento dice 48.423,95 €', to: 'retail_margin' })
    expect(friendlyError('Component Pan: the yield goes from more than 0 to 100 %', t).title).toBe('Revisa el rendimiento de «Pan»')
    expect(friendlyError('Write the number of rooms of the hotel', t).to).toBe('retail_sector')
  })
})
