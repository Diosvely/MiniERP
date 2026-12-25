// v1.2.0 · LA CUENTA DE RESULTADOS EN 3D (ADR 0113): de la PyG PYMES (erp.financial_statement) a una escalera. Empieza en las
// ventas y en cada parada se quita (o se suma) un trozo, hasta el resultado. Funciones puras: aquí no hay 3D ni textos.
// Las paradas son las mismas que las de la cascada del informe (BRIDGE_STEPS, ADR 0067). Los gastos llegan en negativo.

const r2 = (x) => Math.round((Number(x) + Number.EPSILON) * 100) / 100
const sum = (list) => r2(list.reduce((a, x) => a + x, 0))

export const STOPS = [
  { key: 'P1', codes: ['P1'] },
  { key: 'P4', codes: ['P4'] },
  { key: 'P6', codes: ['P6'] },
  { key: 'P7', codes: ['P7'] },
  { key: 'P8', codes: ['P8'] },
  { key: 'OTHER', codes: ['P2', 'P3', 'P5', 'P9', 'P10', 'P11', 'P12', 'PA_0'] },
  { key: 'PB', codes: ['P13', 'P14', 'P15', 'P16', 'P17', 'PB_0'] },
  { key: 'TAX', codes: ['P18', 'PD_0'] },
]
export const END = 'PD'
export const CODES = STOPS.flatMap((s) => s.codes)
const OPERATING = STOPS.slice(0, 6).flatMap((s) => s.codes).filter((c) => c !== 'PA_0')

// Las partidas del informe → { código: importe }. Si un total no es la suma de sus partidas, la diferencia no se pierde (*_0)
export function amountsOf(rows) {
  const by = Object.fromEntries((rows ?? []).map((r) => [r.code, r2(r.amount)])), at = (c) => by[c] ?? 0
  const all = {
    ...Object.fromEntries(CODES.map((c) => [c, at(c)])),
    PA_0: r2(at('PA') - sum(OPERATING.map(at))),
    PB_0: r2(at('PB') - sum(['P13', 'P14', 'P15', 'P16', 'P17'].map(at))),
    PD_0: r2(at('PD') - at('PA') - at('PB') - at('P18')),
  }
  return Object.fromEntries(Object.entries(all).filter(([, v]) => v !== 0))
}

// La escalera: cada parada va de un nivel a otro. Las paradas sin importe no salen (las ventas, siempre); «keep» las fija para
// que en el «¿Y si…?» no aparezcan ni desaparezcan. Si se baja de cero, «low» dice cuánto: esa parte se dibuja bajo la línea.
// stairsOf vale para cualquier lista de paradas: la usa también el flujo de efectivo (cash3d.js); la primera sale siempre.
export function stairsOf(list, amounts, keep = null) {
  let level = 0
  const stops = []
  for (const { key, codes } of list) {
    const items = codes.filter((c) => amounts[c]).map((code) => ({ code, amount: r2(amounts[code]) }))
    if (keep ? !keep.includes(key) : key !== list[0].key && !items.length) continue
    const amount = sum(items.map((x) => x.amount)), from = level
    level = r2(level + amount)
    stops.push({ key, items, amount, from, to: level })
  }
  const levels = [0, ...stops.map((s) => s.to)]
  return { stops, result: level, top: Math.max(...levels), low: Math.min(...levels),
           empty: !Object.keys(amounts).length, amount: (code) => r2(amounts[code] ?? 0) }
}
export const buildModel = (amounts, keep = null) => ({ ...stairsOf(STOPS, amounts, keep), sales: r2(amounts.P1 ?? 0) })
export const stopOf = (model, key) => model.stops.find((s) => s.key === key) ?? null

// Qué nombre lleva lo que queda después de una parada. Solo los subtotales del informe tienen nombre oficial.
export function subtotal(model, key) {
  const i = model.stops.findIndex((s) => s.key === key), rest = model.stops.slice(i + 1).map((s) => s.key)
  if (key === END || !rest.length) return 'result'
  if (key === 'P1') return 'sales'
  if (key === 'P4') return 'gross'
  if (key === 'PB') return 'beforeTax'
  return rest.some((k) => !['PB', 'TAX'].includes(k)) ? 'left' : 'operating'
}

// De cada 100 € vendidos (null si no hay ventas)
export const per100 = (model, v) => (model.sales > 0 ? (v / model.sales) * 100 : null)
export const biggestCost = (model) => model.stops.filter((s) => s.amount < 0).sort((a, b) => a.amount - b.amount)[0] ?? null

// Los pasos. Cada uno: hasta qué parada llega (to), qué título y qué frases tocan con estas cifras (claves de p3d.*; varias
// frases seguidas) y sus importes. Los pasos sin nada que contar no salen.
export function story(model) {
  const has = (k) => stopOf(model, k), v = (k) => has(k)?.amount ?? 0
  const abs = (x) => Math.abs(r2(x)), res = model.result
  const after = (key) => { const y = has(key).to; return { y: abs(y), tail: y < 0 ? 'below' : 'left' } }
  const out = [{ id: 'sales', to: 'P1', title: model.sales > 0 ? 'sales' : 'noSales', text: [model.sales > 0 ? 'sales' : 'noSales'], money: { x: model.sales } }]
  if (has('P4')) {
    const a = after('P4')
    out.push({ id: 'goods', to: 'P4', title: v('P4') < 0 ? 'goods' : 'goodsPlus', text: [v('P4') < 0 ? 'goods' : 'goodsPlus', a.tail === 'left' ? 'gross' : 'below'], money: { x: abs(v('P4')), y: a.y } })
  }
  if (has('P6') || has('P7')) {
    const to = has('P7') ? 'P7' : 'P6', a = after(to), team = v('P6'), other = v('P7')
    const text = team > 0 || other > 0 ? 'runningMixed' : team && other ? 'runningBoth' : team ? 'runningTeam' : 'runningOther'
    out.push({ id: 'running', to, title: 'running', text: [text, a.tail], money: { x: abs(team || other), z: abs(other), y: a.y } })
  }
  if (has('P8') || has('OTHER')) {
    const to = has('OTHER') ? 'OTHER' : 'P8', a = after(to), wear = v('P8'), other = v('OTHER')
    const text = []
    if (wear) text.push(wear < 0 ? 'wear' : 'wearPlus')
    if (has('OTHER')) text.push(`${wear ? 'more' : 'other'}${other > 0 ? 'Plus' : other < 0 ? 'Minus' : 'Zero'}`)
    out.push({ id: 'wear', to, title: wear ? 'wear' : 'other', kicker: wear ? 'wear' : 'other', text: [...text, a.tail], money: { x: abs(wear), z: abs(other), y: a.y } })
  }
  const bank = v('PB'), tax = v('TAX'), text = []
  if (has('PB')) text.push(bank < 0 ? 'bankMinus' : 'bankPlus')
  if (has('TAX')) text.push(tax < 0 ? 'taxMinus' : 'taxPlus')
  else text.push(has('PB') ? (res > 0 ? 'noTax' : 'noTaxLoss') : res > 0 ? 'noBankNoTax' : 'noBankNoTaxLoss')
  out.push({ id: 'bank', to: model.stops.at(-1).key, title: has('PB') || has('TAX') ? (has('PB') && has('TAX') ? 'bank' : has('PB') ? 'bankOnly' : 'taxOnly') : 'noBank',
             text, money: { x: abs(bank), z: abs(tax) } })
  const sign = res > 0 ? 'gain' : res < 0 ? 'loss' : 'zero', big = biggestCost(model)
  out.push({ id: 'result', to: END, title: sign, text: [sign], money: { x: abs(res) } })
  if (model.sales > 0) {
    out.push({ id: 'hundred', to: END, title: `${sign}100`, text: big ? ['hundred', 'compare'] : ['compare'], numbers: { a: Math.abs(per100(model, res)), b: big ? Math.abs(per100(model, big.amount)) : 0 }, stop: big?.key })
  }
  out.push({ id: 'cash', to: END, title: 'cash', text: ['cash', ...(v('P8') < 0 ? ['cashWear'] : [])], money: { x: abs(v('P8')) }, focus: ['P1', ...(has('P8') ? ['P8'] : [])] })
  out.push({ id: 'sim', to: END, title: 'sim', text: ['sim'] })
  return out
}

// ¿Y SI…? Tres mandos sobre estas cifras: el precio (se vende lo mismo, más caro o más barato), el gasto que más pesa entre el
// género y el equipo, y un gasto nuevo al año. El impuesto cambia en la misma proporción que tiene hoy; con pérdidas, cero.
export function knobs(model) {
  const cost = model.amount('P4') <= model.amount('P6') ? 'P4' : 'P6'
  const size = Math.max(model.sales, Math.abs(biggestCost(model)?.amount ?? 0), 100) * 0.02, p = 10 ** Math.floor(Math.log10(size)), k = size / p
  const step = p * (k >= 5 ? 5 : k >= 2 ? 2 : 1)
  return [
    ...(model.sales > 0 ? [{ id: 'price', min: -30, max: 30, step: 5 }] : []),
    ...(model.amount(cost) < 0 ? [{ id: cost === 'P4' ? 'goods' : 'team', code: cost, min: -30, max: 30, step: 5 }] : []),
    { id: 'extra', min: 0, max: r2(step * 20), step, money: true },
  ]
}
export function simulate(amounts, { price = 0, goods = 0, team = 0, extra = 0 }) {
  const before = buildModel(amounts), tax = before.amount('P18'), gross = r2(before.result - tax)
  const out = { ...amounts }
  const times = (code, p) => { if (out[code] && p) out[code] = r2(out[code] * (1 + p / 100)) }
  times('P1', price); times('P4', goods); times('P6', team)
  if (extra) out.P7 = r2((out.P7 ?? 0) - extra)
  if (tax < 0 && gross > 0) {
    const now = r2(buildModel(out).result - tax)
    out.P18 = now > 0 ? r2((now * tax) / gross) : 0
  }
  return out
}
