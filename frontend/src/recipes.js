// v1.6.0 · ESCANDALLOS y «¿ACEPTO ESTE PEDIDO O RESERVA?» (ADR 0117): las fórmulas como funciones puras. Las cifras de la pantalla
// las calcula SQL (0142: erp.recipe_line_cost, erp.recipe_line_variance, erp.accept_order_calc); aquí están las mismas para Vitest
// y para los formularios, que enseñan el coste antes de guardar, y lo que hace falta para dibujar la cascada.
import { toNumber } from './daily'

const r2 = (v) => (v < 0 ? -1 : 1) * Math.round((Math.abs(v) + 1e-9) * 100) / 100

// ---------- El escandallo ----------
// quantity es lo que llega al plato: si se pierde al limpiar o cocinar, hay que comprar más
export const lineCost = ({ quantity, price, yieldPct = 100 }) => quantity * price / (yieldPct / 100)
export const recipeCost = (lines) => r2(lines.reduce((s, l) => s + lineCost(l), 0))

// La desviación de un componente: la cantidad de más, al precio previsto; lo demás es precio
export function lineVariance(units, line, realQty, realPrice) {
  const standard = r2(units * lineCost(line)), real = r2(realQty * realPrice)
  const quantity = r2((realQty - units * line.quantity / ((line.yieldPct ?? 100) / 100)) * line.price)
  return { standard, real, quantity, price: r2(real - standard - quantity), total: r2(real - standard) }
}

// Las causas para la cascada: por componente, primero la cantidad y después el precio. Lo que no cambia no sale
export const varianceCauses = (lines) => (lines ?? []).flatMap((l) => ['quantity', 'price']
  .map((kind) => ({ kind, line: l, amount: Number(l[`${kind}_variance`] ?? 0) })).filter((c) => c.amount !== 0))

// ---------- ¿Lo acepto? ----------
// free nulo: no se sabe cuánta capacidad queda, y se supone que sobra
export function acceptOrder({ units, price, variable, perUnit = 1, free = null, displacedMargin = 0 }) {
  const margin = r2(units * (price - variable)), needed = units * perUnit
  const displaced = free == null ? 0 : Math.max(needed - Math.max(free, 0), 0), cost = r2(displaced * displacedMargin), net = r2(margin - cost)
  return { unitMargin: r2(price - variable), margin, displaced, displacedCost: cost, net, minPrice: units > 0 ? r2(variable + cost / units) : null,
    recommendation: net > 0 ? 'accept' : net < 0 ? 'reject' : 'indifferent' }
}

// Una cantidad o un precio por unidad, con los decimales que hagan falta (de dos a cuatro): 0,375 € y no 0,38 €
export const fine = (v, language) => (v == null ? '—' : Number(v).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { minimumFractionDigits: 2, maximumFractionDigits: 4, useGrouping: 'always' }))

// ---------- Los formularios ----------
const comma = (v) => (v == null ? '' : String(Number(Number(v).toFixed(6))).replace('.', ','))
const text = (v) => String(v ?? '').trim()
const positive = (v) => text(v) !== '' && toNumber(v) > 0
const amount = (v) => text(v) !== '' && toNumber(v) >= 0

export const emptyLine = () => ({ name: '', kind: 'food', unit: 'kg', quantity: '', price: '', yieldPct: '100' })
export function recipeForm(r) {
  if (!r) return { code: '', name: '', service_unit: 'portion', family: '', bundle: '', people: '1', lines: [emptyLine()] }
  return { id: r.id, code: r.code, name: r.name, was: r.name, name_en: r.name_en, service_unit: r.service_unit, family: r.family ?? '', bundle: r.bundle ?? '', people: comma(r.people_per_unit),
    lines: r.components.map((l) => ({ id: l.id, name: l.name, was: l.name, name_en: l.name_en, kind: l.kind, unit: l.unit, quantity: comma(l.quantity), price: comma(l.standard_price), yieldPct: comma(l.yield_pct) })) }
}
export const lineOk = (l) => text(l.name) !== '' && positive(l.quantity) && amount(l.price) && positive(l.yieldPct) && toNumber(l.yieldPct) <= 100
export const recipeOk = (f) => /^[0-9A-Za-z]{1,8}$/.test(text(f.code)) && text(f.name) !== '' && positive(f.people) && f.lines.length > 0 && f.lines.every(lineOk)
export const formCost = (f) => recipeCost(f.lines.filter(lineOk).map((l) => ({ quantity: toNumber(l.quantity), price: toNumber(l.price), yieldPct: toNumber(l.yieldPct) })))
// Al cambiar un nombre, el inglés de antes ya no vale
const english = (x) => (text(x.name) === x.was ? x.name_en ?? null : null)
export const recipePayload = (company, f) => ({ company_id: company, recipe_id: f.id ?? null, code: text(f.code), name: text(f.name), name_en: english(f), service_unit: f.service_unit, family: f.family || null, bundle: f.bundle || null,
  people_per_unit: toNumber(f.people), lines: f.lines.map((l) => ({ id: l.id ?? null, name: text(l.name), name_en: english(l), kind: l.kind, unit: l.unit, quantity: toNumber(l.quantity), standard_price: toNumber(l.price), yield_pct: toNumber(l.yieldPct) })) })

export const USAGE = ['initial_qty', 'purchased_qty', 'final_qty', 'other_qty', 'real_price']
export const usageForm = (r) => ({ units: comma(r.written_units), lines: r.lines.map((l) => ({ line_id: l.line_id, line: l, ...Object.fromEntries(USAGE.map((k) => [k, l[k] == null ? (k === 'real_price' ? comma(l.standard_price) : '') : comma(l[k])])) })) })
export const consumed = (l) => toNumber(l.initial_qty) + toNumber(l.purchased_qty) - toNumber(l.final_qty) - toNumber(l.other_qty)
export const usageOk = (f, needsUnits) => (needsUnits ? positive(f.units) : text(f.units) === '' || positive(f.units)) && f.lines.every((l) => USAGE.every((k) => toNumber(l[k]) >= 0) && consumed(l) >= 0)
export const usagePayload = (company, r, month, f) => ({ company_id: company, recipe_id: r.id, month, units: text(f.units) === '' ? null : toNumber(f.units),
  lines: f.lines.map((l) => ({ line_id: l.line_id, ...Object.fromEntries(USAGE.map((k) => [k, toNumber(l[k])])) })) })

// La petición. Lo que se deja vacío no se manda: SQL lo saca del mes o supone que sobra capacidad
export const ORDER_FIELDS = {
  hotel: { ask: ['check_in', 'rooms', 'nights', 'price'], other: ['expected_pct', 'displaced_price'] },
  order: { ask: ['units', 'price'], other: ['capacity_per_unit', 'free_capacity', 'displaced_margin', 'full_cost'] },
}
const OWN = [...new Set(Object.values(ORDER_FIELDS).flatMap((g) => [...g.ask, ...g.other]))]
const DEFAULT_COSTS = { hotel: ['amenities', 'laundry', 'energy'], order: ['materials'] }
export function orderForm(kind, params) {
  if (!params) return { ...Object.fromEntries(OWN.map((k) => [k, ''])), recipe: '', costs: DEFAULT_COSTS[kind].map((key) => ({ key, amount: '' })) }
  return { ...Object.fromEntries(OWN.map((k) => [k, k === 'check_in' ? params[k] ?? '' : comma(params[k])])), recipe: params.recipe ?? '', costs: (params.variable_costs ?? []).map((c) => ({ ...c, amount: comma(c.amount) })) }
}
export function orderParams(kind, f) {
  const g = ORDER_FIELDS[kind], need = g.ask.every((k) => (k === 'check_in' ? f[k] !== '' : k === 'price' ? amount(f[k]) : positive(f[k])))
  const costs = f.costs.filter((c) => text(c.amount) !== '' || text(c.name) !== '')
  const bad = [...g.other.filter((k) => !(toNumber(f[k]) >= 0) || (k === 'expected_pct' && toNumber(f[k]) > 100)), ...costs.filter((c) => !amount(c.amount) || (!c.key && text(c.name) === '')).map(() => 'costs')]
  if (!need || bad.length) return null
  const out = Object.fromEntries([...g.ask, ...g.other].filter((k) => text(f[k]) !== '').map((k) => [k, k === 'check_in' ? f[k] : toNumber(f[k])]))
  return { ...out, ...(f.recipe ? { recipe: f.recipe } : {}), variable_costs: costs.map((c) => ({ ...c, amount: toNumber(c.amount) })) }
}
