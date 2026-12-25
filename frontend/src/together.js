import { CASH, RESULT, amountsOf as balanceAmounts, simAmount } from './balance3d'
import { amountsOf as incomeAmounts } from './pyg3d'

// v1.4.0 · LOS TRES INFORMES JUNTOS (ADR 0115): el flujo de efectivo, el Balance y la cuenta de resultados en una mesa, y las dos cifras
// que pasan de uno a otro: el dinero y el resultado. Funciones puras: aquí no hay 3D ni textos. Nada se calcula por otro camino: salen de
// erp.financial_statement (Balance y PyG del modelo PYMES, el año entero) y de erp.cash_flow_check.

const r2 = (x) => Math.round((Number(x) + Number.EPSILON) * 100) / 100
const sum = (list) => r2(list.reduce((a, x) => a + x, 0))
const LOANS = ['PNC.II.1', 'PNC.II.2', 'PNC.II.3', 'PC.II.1', 'PC.II.2', 'PC.II.3']

export const ASSETS = ['cash', 'fixed', 'recv', 'stock', 'other']
export const FUNDS = ['res', 'prior', 'own', 'loan', 'pay']

// Las tres respuestas del ERP → las cifras de la mesa. prior: resultados de otros años que el Balance aún lleva en «Resultado del ejercicio»
export function figuresOf({ balance, pyg, check }) {
  const b = balanceAmounts(balance), p = Object.values(incomeAmounts(pyg)), at = (prefix) => sum(Object.keys(b).filter((c) => c.startsWith(prefix)).map((c) => b[c]))
  const res = sum(p), income = sum(p.filter((x) => x > 0)), cash = b[CASH] ?? 0, recv = at('AC.II.'), stock = b['AC.I'] ?? 0, loan = sum(LOANS.map((c) => b[c] ?? 0))
  return {
    opening: r2(check.cash_opening), tank: r2(check.cash_closing), income, costs: r2(income - res),
    cash, fixed: at('ANC.'), recv, stock, other: r2(at('AC.') - cash - recv - stock),
    res, prior: r2((b[RESULT] ?? 0) - res), own: r2(at('PN.') - (b[RESULT] ?? 0)), loan, pay: r2(at('PC.') + at('PNC.') - loan),
  }
}
export const isEmpty = (g) => ['tank', 'opening', 'income', 'costs', ...ASSETS, ...FUNDS].every((k) => !g[k])

// Una torre: lo que suma, de abajo arriba. Lo que resta (una pérdida, un banco en rojo) se quita de arriba y se dibuja ahí como un hueco:
// así cada torre mide su total más el hueco, y las dos se pueden comparar.
export function tower(keys, g) {
  const minus = keys.filter((k) => g[k] < 0), total = sum(keys.map((k) => g[k])), out = []
  let level = 0
  for (const key of keys.filter((k) => g[k] > 0)) {
    const from = Math.min(level, Math.max(total, 0)); level = r2(level + g[key])
    out.push({ key, amount: g[key], from, to: Math.min(level, Math.max(total, 0)) })
  }
  level = total
  for (const key of minus) { out.push({ key, amount: g[key], from: level, to: r2(level - g[key]), hole: true }); level = r2(level - g[key]) }
  return { parts: out, total, top: Math.max(level, total, 0) }
}

export function buildTable(g) {
  const left = tower(ASSETS, g)
  // El resultado va abajo, frente a su informe; si algo resta, lo de los socios sube arriba, que es de donde se quita
  const right = tower(FUNDS.some((k) => g[k] < 0) ? ['res', 'prior', 'loan', 'pay', 'own'] : FUNDS, g)
  const top = Math.max(left.top, right.top, Math.abs(g.tank))
  // La columna de los resultados: ingresos = gastos + beneficio, o gastos = ingresos + pérdida. Si no cabe a la escala del Balance, se corta
  const loss = g.res < 0, big = loss ? g.income : g.costs, small = Math.min(Math.abs(g.res), top), room = Math.max(top - small, top * 0.25), shown = Math.min(big, room)
  const result = loss
    ? [{ key: 'income', amount: g.income, from: 0, to: shown, cut: shown < big }, { key: 'loss', amount: g.res, from: shown, to: shown + small, hole: true }]
    : [{ key: 'gain', amount: g.res, from: 0, to: small }, { key: 'costs', amount: g.costs, from: small, to: small + shown, cut: shown < big }]
  return { g, left, right, result: result.filter((x) => x.amount), top, assets: left.total, funding: right.total, gap: r2(left.total - right.total),
           cashGap: r2(g.tank - g.cash), partOf: (key) => [...left.parts, ...right.parts].find((x) => x.key === key) ?? null }
}

// ¿Y SI…? Ocho operaciones de ejemplo, sin impuestos y sin guardar nada. move: qué cambia en el Balance («res» es también la cuenta de
// resultados, y «cash», el flujo de efectivo)
export function operations(g) {
  const x = simAmount(sum(ASSETS.map((k) => g[k])))
  return [
    { id: 'sell', x, move: { cash: x, res: x } },
    { id: 'invoice', x, move: { recv: x, res: x } },
    { id: 'collect', x, move: { cash: x, recv: -x } },
    { id: 'expense', x, move: { cash: -x, res: -x } },
    { id: 'machine', x, move: { cash: -x, fixed: x } },
    { id: 'wear', x, move: { fixed: -x, res: -x } },
    { id: 'loan', x, move: { cash: x, loan: x } },
    { id: 'repay', x, move: { cash: -x, loan: -x } },
  ]
}
export const canApply = (g, op) => Object.entries(op.move).every(([k, d]) => d >= 0 || k === 'res' || g[k] + d >= 0)
export function applyOp(g, op) {
  const out = { ...g }, { res = 0, cash = 0 } = op.move
  for (const [k, d] of Object.entries(op.move)) out[k] = r2(out[k] + d)
  out.tank = r2(out.tank + cash)
  if (res > 0) out.income = r2(out.income + res); else out.costs = r2(out.costs - res)
  return out
}
// Qué se mueve en cada informe. El Balance cambia siempre, a veces solo por dentro
export const moved = (op) => ({ cash: op.move.cash ?? 0, res: op.move.res ?? 0, assets: sum(ASSETS.map((k) => op.move[k] ?? 0)) })
export const verdict = (op) => { const m = moved(op); return m.res && m.cash ? 'opAll' : m.res ? 'opNoCash' : 'opNoRes' }

// Los pasos. money: importes sin signo · signedMoney: con signo · op: la operación que se enseña
export function story(table) {
  const { g } = table, abs = (x) => Math.abs(r2(x)), sign = (v) => (v > 0 ? 'Plus' : v < 0 ? 'Minus' : 'Zero'), diff = r2(g.cash - g.res)
  const ops = operations(g), op = (...ids) => ids.map((id) => ops.find((o) => o.id === id)).find((o) => canApply(g, o))
  const out = [
    { id: 'hook', title: 'hook', text: ['hook'], signedMoney: { a: g.res, b: g.tank, c: table.assets } },
    { id: 'ask', title: 'ask', text: ['ask'] },
    { id: 'result', title: `result${sign(g.res)}`, text: [`result${sign(g.res)}`, ...(g.prior ? [`prior${sign(g.prior)}`] : [])], money: { x: abs(g.res), y: abs(g.prior) }, settled: true },
    { id: 'money', title: g.res ? 'money' : 'moneyOnly', text: table.cashGap ? ['moneyGap'] : [`money${sign(g.cash)}`], money: { x: abs(g.cash) }, signedMoney: { a: g.tank, b: g.cash }, settled: true },
    { id: 'rest', title: 'rest', text: diff ? ['rest', 'restHow'] : ['restSame'], money: { z: abs(diff) } },
  ]
  for (const [id, o] of [['all', op('sell')], ['noCash', op('invoice')], ['noRes', op('machine', 'loan')]]) out.push({ id, title: verdict(o), text: [], op: o })
  out.push({ id: 'sim', title: 'sim', text: ['sim'] })
  return out
}
