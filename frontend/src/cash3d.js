import { simAmount } from './balance3d'
import { biggestCost, stairsOf, stopOf } from './pyg3d'

// v1.3.0 · EL FLUJO DE EFECTIVO EN 3D (ADR 0114): el dinero es un depósito con tres tuberías (negocio, inversión y financiación), y la
// del negocio se explica por los dos métodos: el directo (cobros y pagos) y el indirecto (del beneficio al dinero).
// Funciones puras: aquí no hay 3D ni textos. Las cifras son las de erp.cash_flow_statement y erp.cash_flow_check, sin recalcular.

const r2 = (x) => Math.round((Number(x) + Number.EPSILON) * 100) / 100
const sum = (list) => r2(list.reduce((a, x) => a + x, 0))

export const PIPES = [{ key: 'neg', activity: 'A' }, { key: 'inv', activity: 'B' }, { key: 'fin', activity: 'C' }]
export const DIRECT = [
  ...['DA1', 'DA2', 'DA3', 'DA4', 'DA5', 'DA6'].map((key) => ({ key, codes: [key] })),
  { key: 'DA7', codes: ['DA7', 'DA_0'] },
]
export const INDIRECT = [
  { key: 'IA1', codes: ['IA1'] },
  { key: 'IA2', codes: ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h'].map((x) => `IA2${x}`) },
  { key: 'RECEIV', codes: ['IA3b'] },
  { key: 'STOCK', codes: ['IA3a'] },
  { key: 'PAY', codes: ['IA3d'] },
  { key: 'WORK', codes: ['IA3c', 'IA3e'] },
  { key: 'IA4', codes: ['IA4a', 'IA4b', 'IA4c', 'IA4d', 'IA_0'] },
]
export const DEND = 'DEND', IEND = 'IEND'   // el final de cada camino

// Un camino: sus paradas y, si el total del informe no es la suma de sus partidas, la diferencia en «*_0» (no se pierde)
function path(stops, rows, total, rest) {
  const by = Object.fromEntries((rows ?? []).map((r) => [r.code, r2(r.amount)]))
  const codes = stops.flatMap((s) => s.codes), all = Object.fromEntries(codes.map((c) => [c, by[c] ?? 0]))
  all[rest] = r2((by[total] ?? 0) - sum(codes.map((c) => by[c] ?? 0)))
  return stairsOf(stops, Object.fromEntries(Object.entries(all).filter(([, v]) => v !== 0)))
}

// Todo lo que hace falta: { check, direct, indirect } tal como llegan del ERP → el modelo. method: el elegido en la pantalla
export function buildCash({ check, direct, indirect }, method = 'direct') {
  const flows = (m) => Object.fromEntries(PIPES.map((p) => [p.key, r2(check[m]?.[p.activity] ?? 0)]))
  const both = { direct: flows('direct'), indirect: flows('indirect') }, opening = r2(check.cash_opening), closing = r2(check.cash_closing)
  return {
    method, opening, closing, flows: both[method], both, balanced: !!check.balanced,
    direct: path(DIRECT, direct, 'DA', 'DA_0'), indirect: path(INDIRECT, indirect, 'IA', 'IA_0'),
    cross: (check.cross_entries ?? []).find((e) => Number(e.activities?.A ?? 0) !== 0)?.description ?? null,
    empty: !opening && !closing && PIPES.every((p) => !both.direct[p.key] && !both.indirect[p.key]),
  }
}
// El nivel del depósito con las tuberías abiertas hasta ahora, y entre qué dos alturas se mueve (bajo cero, números rojos)
export const levelOf = (opening, flows) => r2(opening + sum(Object.values(flows)))
export function range(cash, level = 0) {
  const steps = [cash.opening]
  for (const { key } of PIPES) steps.push(r2(steps.at(-1) + cash.flows[key]))
  return { top: Math.max(0, level, ...steps), low: Math.min(0, level, ...steps) }
}

// Los pasos. flows: las tuberías ya abiertas · pipe: la que se abre ahora · to: hasta qué parada llega la escalera
export function story(cash) {
  const { opening, closing, flows, direct, indirect } = cash, abs = (x) => Math.abs(r2(x)), none = { neg: 0, inv: 0, fin: 0 }
  const profit = indirect.amount('IA1'), sign = (v) => (v > 0 ? 'Plus' : v < 0 ? 'Minus' : 'Zero')
  const out = [
    { id: 'hook', view: 'tank', flows, title: closing > 0 ? 'hook' : 'hookNone', text: [`profit${sign(profit)}`, closing > 0 ? 'cash' : closing < 0 ? 'cashRed' : 'cashNone'], money: { p: abs(profit), c: abs(closing) } },
    { id: 'idea', view: 'tank', flows: none, title: 'idea', text: [`opening${sign(opening)}`, 'idea'], money: { o: abs(opening) } },
    { id: 'neg', view: 'tank', pipe: 'neg', flows: { ...none, neg: flows.neg }, title: `neg${sign(flows.neg)}`, text: [`neg${sign(flows.neg)}`], money: { x: abs(flows.neg) } },
  ]
  if (flows.inv) out.push({ id: 'inv', view: 'tank', pipe: 'inv', flows: { ...flows, fin: 0 }, title: `inv${sign(flows.inv)}`, text: [`inv${sign(flows.inv)}`, ...(flows.fin ? [] : ['noFin'])], money: { x: abs(flows.inv) } })
  if (flows.fin) out.push({ id: 'fin', view: 'tank', pipe: 'fin', flows, title: `fin${sign(flows.fin)}`, text: [`fin${sign(flows.fin)}`, ...(flows.inv ? [] : ['noInv'])], money: { x: abs(flows.fin) } })
  if (!flows.inv && !flows.fin) out.push({ id: 'closed', view: 'tank', flows, title: 'closed', text: ['closed'], money: {} })
  const end = out.at(-1)
  end.text = [...end.text, closing < 0 ? 'endsRed' : 'ends']; end.money = { ...end.money, c: abs(closing) }; end.settled = true

  const paid = biggestCost(direct), a = direct.result, b = indirect.result
  out.push(
    { id: 'dIn', view: 'direct', to: 'DA1', title: 'dIn', text: ['dHow', direct.amount('DA1') > 0 ? 'dIn' : 'dInNone'], money: { x: abs(direct.amount('DA1')) } },
    { id: 'dOut', view: 'direct', to: DEND, title: 'dOut', text: [paid ? 'dOut' : 'dOutNone', a < 0 ? 'short' : 'left'], money: { b: abs(paid?.amount ?? 0), y: abs(a) }, stop: paid?.key },
    { id: 'iProfit', view: 'indirect', to: 'IA1', title: 'iProfit', text: [`iProfit${sign(profit)}`], money: { x: abs(profit) } },
  )
  const adjust = stopOf(indirect, 'IA2'), wear = indirect.amount('IA2a')
  if (adjust) out.push({ id: 'iAdjust', view: 'indirect', to: 'IA2', title: 'iAdjust', text: [wear > 0 ? 'iWear' : 'iNoWear', ...(wear > 0 && adjust.items.length === 1 ? [] : [`iAll${sign(adjust.amount)}`])], money: { w: abs(wear), z: abs(adjust.amount) } })
  const work = ['RECEIV', 'STOCK', 'PAY'].filter((k) => stopOf(indirect, k)?.amount).map((k) => `${k}${sign(stopOf(indirect, k).amount)}`)
  out.push({ id: 'iWork', view: 'indirect', to: IEND, title: work.length ? 'iWork' : 'iEnd', text: [...work, b < 0 ? 'short' : 'left'],
             money: { r: abs(stopOf(indirect, 'RECEIV')?.amount ?? 0), k: abs(stopOf(indirect, 'STOCK')?.amount ?? 0), d: abs(stopOf(indirect, 'PAY')?.amount ?? 0), y: abs(b) } })
  const same = a === b, others = ['inv', 'fin'].some((k) => cash.both.direct[k] !== cash.both.indirect[k])
  out.push({ id: 'both', view: 'both', to: DEND, settled: true, title: same ? 'both' : 'bothDiff',
             text: same ? ['bothWhat', a < 0 ? 'bothShort' : 'bothLeft', ...(others ? ['bothOthers'] : [])] : ['bothDiff', cash.cross ? 'bothCross' : 'bothMix', 'bothTotal'],
             money: { y: abs(a) }, signedMoney: { a, b, t: levelOf(0, cash.both.direct) }, entry: cash.cross })
  out.push({ id: 'sim', view: 'sim', flows, title: 'sim', text: ['sim'] })
  return out
}

// ¿Y SI…? Operaciones de ejemplo: casi todas mueven el dinero sin tocar el beneficio. Sin impuestos y sin guardar nada.
export function operations(cash) {
  const x = simAmount(Math.max(Math.abs(cash.closing), Math.abs(cash.flows.neg), cash.opening) * 1.5)
  return [
    { id: 'late', x, pipe: 'neg', cash: -x, profit: 0 },
    { id: 'machine', x, pipe: 'inv', cash: -x, profit: 0 },
    { id: 'loan', x, pipe: 'fin', cash: x, profit: 0 },
    { id: 'repay', x, pipe: 'fin', cash: -x, profit: 0 },
    { id: 'wait', x, pipe: 'neg', cash: x, profit: 0 },
    { id: 'sale', x, pipe: 'neg', cash: x, profit: x },
  ]
}
export const play = (state, op) => ({ flows: { ...state.flows, [op.pipe]: r2(state.flows[op.pipe] + op.cash) }, profit: r2(state.profit + op.profit), op })
