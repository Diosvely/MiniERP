import { simAmount } from './balance3d'
import { tower } from './together'

// v1.5.0 · LOS RATIOS EN 3D (ADR 0116): de las filas de erp.financial_ratios a un muro de fichas y a una maqueta por pregunta. Funciones
// puras: aquí no hay 3D ni textos. Las cifras salen de los componentes (num y den) de los propios ratios; solo el «¿Y si…?» vuelve a
// dividir, con las mismas fórmulas que erp.ratio_parts.

const r2 = (x) => Math.round((Number(x) + Number.EPSILON) * 100) / 100
const r4 = (x) => Math.round((Number(x) + Number.EPSILON) * 10000) / 10000
export const GROUPS = ['liquidity', 'solvency', 'profitability', 'activity', 'cash']
export const HIGH = 5.6          // lo que mide la torre más alta de una maqueta
const COPIES = 12                // con más copias ya no se cuentan: no se dibujan

// Las cifras de la empresa que hay detrás de los ratios
export function figuresOf(rows) {
  const by = Object.fromEntries((rows ?? []).map((r) => [r.code, r])), at = (code, part = 'num', k = 1) => r2((by[code]?.[part] ?? 0) / k)
  return {
    ac: at('CR'), pc: at('CR', 'den'), inv: at('DIO', 'num', 365), cash: at('CASH'), act: at('SOLV'), pas: at('SOLV', 'den'), pn: at('AUT'),
    fin: at('FINC'), sales: at('FINC', 'den'), ebit: at('ROA'), profit: at('ROE'), ebitda: at('EBITDA'),
    cust: at('DSO', 'num', 365), supp: at('DPO', 'num', 365), procur: at('DPO', 'den'), cfo: at('CFO'),
  }
}
export const isEmpty = (f) => Object.values(f).every((v) => !v)

// Las fórmulas de erp.ratio_parts: [numerador, denominador] o [importe]
const PARTS = {
  WC: (f) => [r2(f.ac - f.pc)], CR: (f) => [f.ac, f.pc], QR: (f) => [r2(f.ac - f.inv), f.pc], CASH: (f) => [f.cash, f.pc],
  DEBT: (f) => [f.pas, r2(f.pn + f.pas)], AUT: (f) => [f.pn, f.pas], SOLV: (f) => [f.act, f.pas], DQ: (f) => [f.pc, f.pas], FINC: (f) => [f.fin, f.sales],
  ROA: (f) => [f.ebit, f.act], ROE: (f) => [f.profit, Math.max(f.pn, 0)], OPM: (f) => [f.ebit, f.sales], NPM: (f) => [f.profit, f.sales],
  ATO: (f) => [f.sales, f.act], EBITDA: (f) => [f.ebitda],
  DSO: (f) => [f.cust * 365, f.sales], DPO: (f) => [f.supp * 365, f.procur], DIO: (f) => [f.inv * 365, f.procur],
  CFO: (f) => [f.cfo], CFQ: (f) => [f.cfo, Math.max(f.profit, 0)], CFD: (f) => [f.cfo, f.pc],
}
export function valueOf(code, f) {
  const [num, den] = PARTS[code](f)
  return den === undefined ? r2(num) : den ? r4(num / den) : null
}
export function statusOf(r, v) {
  if (v == null || (r.ref_min == null && r.ref_max == null)) return null
  return r.ref_min != null && v < Number(r.ref_min) ? 'low' : r.ref_max != null && v > Number(r.ref_max) ? 'high' : 'ok'
}
// El color de una ficha: en su zona, fuera de ella o sin zona (tampoco la tiene si no se puede calcular)
export const toneOf = (status) => (status === 'ok' ? 'ok' : status ? 'out' : 'none')
// Los ratios con otras cifras (el «¿Y si…?»)
export const recompute = (rows, f) => rows.filter((r) => PARTS[r.code]).map((r) => {
  const value = valueOf(r.code, f), [num, den = null] = PARTS[r.code](f)
  return { ...r, num, den, value, status: statusOf(r, value) }
})
// Lo que se lee en la ficha: 1,32 · 7,6 % · 71 días · céntimos
export const shown = (r) => (r.value == null ? null : Number(Number(r.value).toFixed({ pct: 3, days: 0, eur: 2 }[r.unit] ?? 2)))
export function changes(before, after) {
  const old = Object.fromEntries(before.map((r) => [r.code, shown(r)]))
  return Object.fromEntries(after.filter((r) => shown(r) !== old[r.code]).map((r) => [r.code, Math.sign((shown(r) ?? 0) - (old[r.code] ?? 0))]))
}
export const count = (rows) => rows.reduce((n, r) => { n[toneOf(r.status)]++; return n }, { ok: 0, out: 0, none: 0 })

// Las veces que un bloque cabe en otro, dibujadas: copias de cristal encima del primero
function copies(col, key, size, total) {
  const n = size > 0 ? total / size : 0
  if (n <= 1 || n > COPIES) return []
  return Array.from({ length: Math.ceil(n - 1e-9) - 1 }, (_, i) => ({ col, key, kind: 'copy', from: size * (i + 1), to: Math.min(size * (i + 2), total) }))
}
// Un vaso: el cristal es con qué se compara (den) y lo de dentro, lo que se mide (num). Si es negativo, falta
function vase(col, key, color, num, den, u) {
  const glass = Math.max(den, 0)
  return [
    ...(glass ? [{ col, key, kind: 'glass', from: 0, to: glass * u }, ...copies(col, key, glass * u, num * u)] : []),
    ...(num ? [{ col, key, kind: num < 0 ? 'hole' : 'fill', color, from: 0, to: Math.abs(num) * u }] : []),
  ]
}
const scale = (...sizes) => HIGH / Math.max(...sizes.map(Math.abs), 0.01)
const solid = (col, parts, keys, u) => parts.map((p) => ({ col, kind: p.hole ? 'hole' : 'solid', color: p.key, name: p.key, key: keys[p.key], from: p.from * u, to: p.to * u }))

// Una maqueta: columnas (x, w, name) y bloques (col, kind, color, name, from, to; key = el ratio que explica la ficha al tocarlo).
// tops: a qué altura va la etiqueta de cada ratio · side: a qué lado de su columna (−1, 0 encima, 1)
export function boards(f) {
  const pad = (y) => Math.max(y, 0.2), out = {}

  { // ¿Puede pagar? Lo que tiene a mano frente a lo que vence en un año
    const t = tower(['cash', 'recv', 'inv'], { cash: f.cash, recv: r2(f.ac - f.inv - f.cash), inv: f.inv }), u = scale(t.top, f.pc)
    out.liquidity = {
      cols: [{ x: -2, w: 3.6, name: 'have' }, { x: 2, w: 3.6, name: 'due' }],
      blocks: [...solid(0, t.parts, { cash: 'CASH', recv: 'QR', inv: 'CR' }, u), { col: 1, kind: 'solid', color: 'pc', name: 'pc', key: 'CR', from: 0, to: f.pc * u },
        ...copies(1, 'CR', f.pc * u, f.ac * u), ...(f.ac < f.pc ? [{ col: 0, kind: 'hole', name: 'gap', key: 'WC', from: t.top * u, to: Math.max(f.pc, t.top) * u }] : [])],
      tops: { CASH: { col: 0, side: -1, y: pad((f.cash * u) / 2) }, QR: { col: 0, side: -1, y: pad((f.ac - f.inv) * u - 0.4) }, CR: { col: 0, side: -1, y: pad(f.ac * u) },
        WC: { col: 1, side: 1, y: pad(((f.ac + f.pc) / 2) * u) }, ac: { col: 0, side: -1, y: pad((f.ac * u) / 2) }, pc: { col: 1, side: 1, y: pad((f.pc * u) / 2) }, times: { col: 1, side: 0, y: Math.max(f.ac, f.pc) * u } },
    }
  }
  { // ¿De quién es? Lo que tiene y quién lo ha puesto; los intereses, frente a las ventas
    const pnc = r2(f.pas - f.pc), t = tower(['pc', 'pnc', 'pn'], { pc: f.pc, pnc, pn: f.pn }), u = scale(f.act, t.top), u2 = scale(f.sales, f.fin)
    out.solvency = {
      cols: [{ x: -4.7, w: 3.3, name: 'act' }, { x: -0.9, w: 3.3, name: 'whose' }, { x: 5.4, w: 2.8, name: 'sales' }],
      blocks: [{ col: 0, kind: 'solid', color: 'act', name: 'act', key: 'SOLV', from: 0, to: f.act * u }, ...solid(1, t.parts, { pc: 'DQ', pnc: 'DEBT', pn: 'AUT' }, u), ...vase(2, 'FINC', 'pc', f.fin, f.sales, u2)],
      tops: { SOLV: { col: 0, side: 0, y: f.act * u }, AUT: { col: 1, side: 0, y: t.top * u }, DEBT: { col: 1, side: 1, y: pad(Math.min(f.pas, t.top) * u - 0.5) }, DQ: { col: 1, side: 1, y: pad((f.pc * u) / 2 - 0.6) }, FINC: { col: 2, side: 0, y: f.sales * u2 } },
    }
  }
  const three = (names, vases) => ({
    cols: names.map((name, i) => ({ x: (i - 1) * 4.4, w: 3.7, name })), blocks: vases.flatMap(([key, color, num, den, u], i) => vase(i, key, color, num, den, u)),
    tops: Object.fromEntries(vases.map(([key, , num, den, u], i) => [key, { col: i, side: 0, y: Math.max(Math.abs(num), den) * u }])),
  })
  { // ¿Gana lo suficiente? Primero, de lo que vende; después, con lo que tiene
    const u = scale(f.sales, f.ebitda, f.ebit, f.profit)
    out.margin = three(['ebitda', 'ebit', 'net'], [['EBITDA', 'orange', f.ebitda, f.sales, u], ['OPM', 'gold', f.ebit, f.sales, u], ['NPM', 'lime', f.profit, f.sales, u]])
    const own = Math.max(f.pn, 0), v = scale(f.act, own, f.ebit, own ? f.profit : 0)
    out.yield = three(['all', 'owners', 'all'], [['ROA', 'gold', f.ebit, f.act, v], ['ROE', 'lime', own ? f.profit : 0, own, v], ['ATO', 'white', f.sales, f.act, f.sales > f.act ? scale(f.sales) : v]])
  }
  { // ¿Se vuelve dinero? Lo que gana, lo que entra y lo que vence
    const u = scale(f.profit, f.cfo, f.pc), bar = (col, key, color, v) => (v ? [{ col, key, kind: v < 0 ? 'hole' : 'fill', color, from: 0, to: Math.abs(v) * u }] : [])
    out.cash = {
      cols: ['profit', 'cfo', 'pc'].map((name, i) => ({ x: (i - 1) * 4.6, w: 3.7, name })),
      blocks: [...bar(0, 'CFQ', 'lime', f.profit), ...bar(1, 'CFO', 'gold', f.cfo), ...bar(2, 'CFD', 'pc', f.pc)],
      tops: { profit: { col: 0, side: 0, y: Math.abs(f.profit) * u }, CFO: { col: 1, side: 0, y: Math.abs(f.cfo) * u }, CFQ: { col: 1, side: 0, y: Math.abs(f.cfo) * u + 0.5 },
        pc: { col: 2, side: 0, y: f.pc * u }, CFD: { col: 2, side: 0, y: f.pc * u + 0.5 } },
    }
  }
  return out
}
// ¿Cuánto tarda? Un carril por periodo, medidos en días. Los que no caben en la regla se cortan
export function lanes(rows) {
  const list = ['DIO', 'DSO', 'DPO'].map((code) => rows.find((r) => r.code === code)).filter((r) => r?.value != null)
  const longest = Math.max(90, ...list.map((r) => Number(r.value))), max = longest <= 170 ? 180 : longest <= 340 ? 360 : 480, gate = list.find((r) => r.ref_max != null)
  return { max, tick: max > 180 ? 60 : 30, gate: gate ? Number(gate.ref_max) : null, list: list.map((r) => { const d = Math.max(Number(r.value), 0); return { code: r.code, days: Math.min(d, max * 0.97), cut: d > max * 0.97 } }) }
}

// ¿Y SI…? Ocho operaciones de ejemplo, sin impuestos y sin guardar nada
export function operations(f) {
  const x = simAmount(f.act), gain = (v) => ({ ebit: v, ebitda: v, profit: v, pn: v }), cash = (v) => ({ cash: v, ac: v })
  return [
    { id: 'sell', x, move: { ...gain(x), ...cash(x), act: x, sales: x, cfo: x } },
    { id: 'invoice', x, move: { ...gain(x), cust: x, ac: x, act: x, sales: x } },
    { id: 'collect', x, move: { cash: x, cust: -x, cfo: x } },
    { id: 'expense', x, move: { ...gain(-x), ...cash(-x), act: -x, cfo: -x } },
    { id: 'pay', x, move: { ...cash(-x), act: -x, supp: -x, pc: -x, pas: -x, cfo: -x } },
    { id: 'goods', x, move: { inv: x, ac: x, act: x, supp: x, pc: x, pas: x } },
    { id: 'machine', x, move: cash(-x) },   // el activo no cambia: sale dinero y entra la máquina
    { id: 'loan', x, move: { ...cash(x), act: x, pas: x } },
  ]
}
export const canApply = (f, op) => ['cash', 'cust', 'supp'].every((k) => (op.move[k] ?? 0) >= 0 || f[k] + op.move[k] >= 0)
export const applyOp = (f, op) => Object.entries(op.move).reduce((out, [k, d]) => ({ ...out, [k]: r2(out[k] + d) }), f)

// Los pasos. text: claves de sus frases · los que no tienen nada que contar no salen
export function story(rows) {
  const f = figuresOf(rows), v = Object.fromEntries(rows.map((r) => [r.code, r.value == null ? null : Number(r.value)])), n = count(rows)
  const spare = r2(f.ac - f.pc), ops = operations(f), op = ['machine', 'loan'].map((id) => ops.find((o) => o.id === id)).find((o) => canApply(f, o))
  const share = v.DEBT == null ? null : v.DEBT * 100
  return [
    { id: 'hook', board: 'wall', text: ['hook'] },
    ...(f.ac || f.pc ? [
      { id: 'idea', board: 'liquidity', text: [f.pc <= 0 ? 'ideaNone' : v.CR >= 1 ? 'idea' : 'ideaLess'] },
      { id: 'liquidity', board: 'liquidity', text: ['liquidity', spare >= 0 ? 'spare' : 'short', ...(f.inv < 0 ? ['stockNeg'] : [])] },
    ] : []),
    ...(f.act || f.pas ? [{ id: 'solvency', board: 'solvency', text: [f.pn < 0 ? 'owesMore' : share < 1 ? 'ownsAll' : 'share'] }] : []),
    ...(f.sales || f.ebitda || f.ebit || f.profit ? [{ id: 'margin', board: 'margin', text: [f.sales > 0 ? 'margin' : 'noSales', ...(f.ebit < 0 || f.profit < 0 ? ['red'] : [])] }] : []),
    ...(f.act && (f.sales || f.ebit || f.profit) ? [{ id: 'yield', board: 'yield', text: ['yield', ...(f.pn <= 0 ? ['noRoe'] : [])] }] : []),
    ...(['DIO', 'DSO', 'DPO'].some((c) => v[c]) ? [{ id: 'activity', board: 'activity', text: ['activity', ...(v.DPO > 365 ? ['overYear'] : v.DPO > 60 ? ['late'] : [])] }] : []),
    ...(f.cfo || f.profit ? [{ id: 'cash', board: 'cash', text: [f.cfo < 0 ? 'cashOut' : f.profit <= 0 ? 'cashLoss' : v.CFQ >= 1 ? 'cashGood' : 'cashLess'] }] : []),
    { id: 'all', board: 'wall', text: ['all'], count: n },
    ...(op ? [{ id: 'example', board: 'wall', text: [], op }] : []),
    { id: 'sim', board: 'wall', text: ['sim'] },
  ]
}
