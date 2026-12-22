// v0.97.0 · PRESUPUESTO GENERAL POR MOTORES (ADR 0108). Un mismo presupuesto para cualquier negocio: el motor estima los
// ingresos y los costes variables, y lo demás (costes fijos, tesorería y balance previsto) es común. Las cifras las calcula
// SQL (0136: erp.budget_model_get, erp.budget_balance); aquí están el formulario de las hipótesis, cómo se agrupan las
// filas en pantalla y las cuentas de un mes de cada motor como funciones puras, para Vitest (las mismas que la fase 120).

import { round2 } from './fx'

export const ENGINES = ['factory', 'retail', 'online', 'hotel', 'services', 'construction']
export const MONTHS = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]
export const FIXED_KINDS = ['cost', 'payroll', 'depreciation']
export const PER = ['month', 'day', 'year']

// ---------------------------------------------------------------------------------------------------------------------
// LAS HIPÓTESIS QUE SE ESCRIBEN. unit: pct · eur · num · days (plazo) · day (día del mes). monthly: admite un valor por mes.
const f = (key, unit, monthly = false) => ({ key, unit, monthly })
export const FIELDS = {
  retail: [f('growth', 'pct', true), f('card_share', 'pct', true), f('card_fee', 'pct', true)],
  online: [f('price', 'eur', true), f('cost', 'eur', true), f('resale', 'pct', true), f('ship_cost', 'eur', true), f('ship_taxed', 'eur', true), f('tax', 'pct', true),
    f('purchase_day', 'day'), f('purchase_days', 'days')],
  hotel: [f('occupancy', 'pct', true), f('adr', 'eur', true), f('fb', 'eur', true), f('fb_cost', 'pct', true), f('commission', 'pct', true), f('amenities', 'eur', true), f('rooms', 'num'),
    f('credit_share', 'pct', true), f('credit_days', 'days'), f('deposits', 'eur', true), f('tax', 'pct', true), f('food_tax', 'pct', true), f('food_day', 'day'), f('food_days', 'days')],
  services: [f('hours', 'num', true), f('rate', 'eur', true), f('realization', 'pct', true), f('fee_days', 'days'), f('hour_days', 'days'), f('tax', 'pct', true), f('outlays', 'eur', true), f('outlay_days', 'days')],
  construction: [f('collect_days', 'days'), f('retention', 'pct'), f('sub_retention', 'pct'), f('materials_day', 'day'), f('materials_days', 'days'), f('sub_day', 'day'), f('sub_days', 'days'), f('tax', 'pct', true)],
}
export const COMMON = [f('tax_rate', 'pct')]
export const PAYROLL = [f('ss_share', 'pct'), f('worker', 'pct'), f('irpf', 'pct')]
// La lista propia de cada motor: familias, canales, igualas u obras nuevas. add: se pueden añadir filas
export const LISTS = {
  retail: { key: 'families', add: false, fields: [f('growth', 'pct'), f('shrinkage', 'pct')] },
  online: { key: 'channels', add: false, fields: [f('growth', 'pct'), f('returns', 'pct'), f('taxed', 'pct'), f('returns_taxed', 'pct'), f('shipping', 'eur'), f('fee_pct', 'pct'), f('fee_fixed', 'eur')] },
  services: { key: 'fees', add: false, fields: [f('growth', 'pct')] },
  construction: { key: 'new_contracts', add: true, fields: [f('price', 'eur'), f('cost', 'eur'), f('from', 'num'), f('to', 'num'), f('materials', 'pct'), f('subcontract', 'pct'), f('tax', 'pct')] },
}
const FIXED_NUMBERS = ['amount', 'growth', 'tax', 'withholding', 'days']

const parse = (v) => (Array.isArray(v) ? v.map(parse) : Number(String(v).trim().replace(',', '.')))
const blank = (v) => !Array.isArray(v) && String(v ?? '').trim() === ''

// Las hipótesis guardadas → textos para escribir. Lo que el formulario no conoce se guarda en rest y vuelve igual.
// En español, con coma decimal
export function toForm(engine, h = {}, language = 'es') {
  const text = (v) => (v == null ? '' : Array.isArray(v) ? v.map(text) : language === 'en' ? String(v) : String(v).replace('.', ','))
  const fields = [...FIELDS[engine], ...COMMON], list = LISTS[engine]
  const known = new Set([...fields.map((x) => x.key), 'payroll', 'fixed', 'invoice_days', list?.key])
  return {
    values: Object.fromEntries(fields.map((x) => [x.key, text(h[x.key])])),
    payroll: Object.fromEntries(PAYROLL.map((x) => [x.key, text(h.payroll?.[x.key])])),
    invoiceDays: h.invoice_days ? h.invoice_days.join(', ') : null,
    list: list ? (h[list.key] ?? []).map((row) => ({ ...row, ...Object.fromEntries(list.fields.map((x) => [x.key, text(row[x.key])])) })) : [],
    fixed: (h.fixed ?? []).map((row) => ({ ...row, kind: row.kind ?? 'cost', per: row.per ?? 'month', ...Object.fromEntries(FIXED_NUMBERS.map((k) => [k, text(row[k])])) })),
    rest: Object.fromEntries(Object.entries(h).filter(([k]) => !known.has(k))),
  }
}

// Un objeto con los números escritos; lo vacío no se envía (SQL usa su valor por defecto)
const numbers = (row, keys) => {
  const out = { ...row }
  for (const k of keys) { if (blank(out[k])) delete out[k]; else out[k] = parse(out[k]) }
  return out
}
export function toAssumptions(engine, form) {
  const list = LISTS[engine]
  const out = { ...form.rest, ...numbers(form.values, Object.keys(form.values)), payroll: numbers(form.payroll, Object.keys(form.payroll)) }
  if (form.invoiceDays != null) out.invoice_days = form.invoiceDays.split(/[,;\s]+/).filter(Boolean).map(Number)
  if (list) out[list.key] = form.list.map((row) => numbers(row, list.fields.map((x) => x.key)))
  out.fixed = form.fixed.map((row) => {
    const x = numbers(row, FIXED_NUMBERS)
    if (x.kind === 'cost') delete x.kind
    if (x.per === 'month') delete x.per
    return x
  })
  return out
}

// ¿Está mal escrito? Solo lo que se ve sin conocer los datos: que sea un número y que esté entre sus límites
const LIMITS = { pct: [0, 100], eur: [0, 1e9], num: [0, 1e9], days: [0, 365], day: [1, 31] }
export function invalidValue(v, field) {
  if (Array.isArray(v)) return v.some((x) => blank(x) || invalidValue(x, field))
  if (blank(v)) return false
  const n = parse(v)
  const [lo, hi] = field.key === 'growth' ? [-100, 1000] : field.key === 'realization' ? [0, 200] : ['from', 'to'].includes(field.key) ? [1, 12] : LIMITS[field.unit]
  return !Number.isFinite(n) || n < lo || n > hi
}
const FIXED_FIELDS = [f('amount', 'eur'), f('growth', 'pct'), f('tax', 'pct'), f('withholding', 'pct'), f('days', 'days')]
export function invalidForm(engine, form) {
  const list = LISTS[engine]
  return [...FIELDS[engine], ...COMMON].some((x) => invalidValue(form.values[x.key], x)) || PAYROLL.some((x) => invalidValue(form.payroll[x.key], x))
    || (form.invoiceDays != null && form.invoiceDays.split(/[,;\s]+/).filter(Boolean).some((x) => invalidValue(x, f('d', 'day'))))
    || form.list.some((row) => list.fields.some((x) => invalidValue(row[x.key], x)) || blank(row.code) || (list.add && ['price', 'cost', 'from', 'to'].some((k) => blank(row[k]))))
    || form.fixed.some((row) => blank(row.name) || blank(row.amount) || FIXED_FIELDS.some((x) => invalidValue(row[x.key], x)))
}

// ---------------------------------------------------------------------------------------------------------------------
// LAS FILAS DE LA PyG. Por defecto, los costes variables se juntan por concepto (el coste de las 5 familias, en una fila);
// con detail, una fila por línea.
export function pygRows(rows, detail = false) {
  const out = []
  for (const r of rows ?? []) {
    const months = r.months.map(Number)
    const same = !detail && r.section === 'variable' && out.find((x) => x.section === r.section && x.concept === r.concept)
    if (same) {
      same.months = same.months.map((v, i) => round2(v + months[i]))
      same.total = round2(same.total + Number(r.total)); same.label = null; same.label_en = null
    } else out.push({ ...r, months, total: Number(r.total), key: `${r.section}/${r.concept}/${r.label ?? ''}/${r.below}` })
  }
  return out
}

// ---------------------------------------------------------------------------------------------------------------------
// LAS CUENTAS DE UN MES
const sum = (xs) => round2(xs.reduce((a, b) => a + b, 0))
const pct = (v, p) => round2(v * p / 100)

// Los costes fijos: { amount, growth, per, days } → importe del mes. per = 'day': por día del mes; 'year': la doceava parte
export function fixedMonth(rows, days, month = 1) {
  return sum(rows.map((r) => {
    const up = 1 + (r.growth ?? 0) / 100
    if (r.per === 'day') return round2(r.amount * days * up)
    if (r.per === 'year') { const y = round2(r.amount * up); return round2(round2(y * month / 12) - round2(y * (month - 1) / 12)) }
    return round2(r.amount * up)
  }))
}

// Comercio: ventas de cada familia × su crecimiento; coste teórico por su margen; mermas y comisión de la tarjeta
export function retailMonth({ families, cardShare, cardFee, fixed }) {
  const rows = families.map((x) => {
    const sales = round2(x.base * (1 + x.growth / 100))
    return { sales, cost: round2(sales * (1 - x.margin / 100)), shrinkage: pct(sales, x.shrinkage), gross: round2(sales + pct(sales, x.tax)) }
  })
  const sales = sum(rows.map((r) => r.sales)), cost = sum(rows.map((r) => r.cost)), shrinkage = sum(rows.map((r) => r.shrinkage))
  const card = round2(sum(rows.map((r) => r.gross)) * cardShare / 100 * cardFee / 100)
  return { sales, cost, shrinkage, card, result: round2(sales - cost - shrinkage - card - fixed) }
}

// Tienda online: lo que se espera que vuelva se resta en el mes de la venta; la mercancía vendible que vuelve baja el coste
export function onlineMonth({ channels, price, cost, resale, tax, shipCost, fixed }) {
  const rows = channels.map((c) => {
    const taxed = Math.round(c.orders * c.taxed / 100)
    const product = round2(c.orders * price), returns = pct(product, c.returns), shipping = round2((c.orders - taxed) * c.shipping)
    const charged = c.kind === 'marketplace' ? product : product + shipping + round2(taxed * price * tax / 100)
    return { net: round2(product - returns + shipping), fee: round2(pct(charged, c.feePct) + round2(c.orders * c.feeFixed)),
      cost: round2(c.orders * cost - round2(returns * cost / price * resale / 100)), ship: round2(c.orders * shipCost) }
  })
  const income = sum(rows.map((r) => r.net)), goods = sum(rows.map((r) => r.cost)), shipping = sum(rows.map((r) => r.ship)), fees = rows.map((r) => r.fee)
  return { income, goods, fees, shipping, result: round2(income - goods - shipping - sum(fees) - fixed) }
}

// Hotel: noches = habitaciones × días × ocupación. El GOP es antes de seguros, tributos, intereses y amortización
export function hotelMonth({ rooms, days, occupancy, adr, fb, fbCost, commission, amenities, fixed, below }) {
  const available = rooms * days, nights = Math.round(available * occupancy / 100)
  const room = round2(nights * adr), food = round2(nights * fb), income = round2(room + food)
  const variable = sum([pct(food, fbCost), pct(room, commission), round2(nights * amenities)])
  const gop = round2(income - variable - fixed)
  return { nights, rooms: room, food, gop, gopPct: income ? round2(gop / income * 100) : null, revpar: available ? round2(room / available) : null, result: round2(gop - below) }
}

// Servicios: igualas + horas × tarifa × realización
export function servicesMonth({ fees, hours, rate, realization, tax, fixed }) {
  const worked = round2(hours * rate * realization / 100)
  const income = sum([...fees.map((x) => round2(x.amount * (1 + x.growth / 100))), worked])
  return { income, tax: pct(income, tax), result: round2(income - fixed) }
}

// Obra: lo que le falta a cada contrato (ingreso, coste y provisión), repartido por igual en los meses que le quedan
export function constructionMonth({ contracts, fixed }) {
  const share = (key) => sum(contracts.map((c) => round2((c[key] ?? 0) / c.months)))
  const income = share('income'), cost = share('cost'), reversal = share('provision')
  return { income, cost, reversal, result: round2(income - cost + reversal - fixed) }
}
