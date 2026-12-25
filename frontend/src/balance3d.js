// v1.1.0 · EL BALANCE EN 3D (ADR 0112): del Balance PYMES (erp.financial_statement) a dos torres de bloques y a los
// pasos que lo explican. Funciones puras: aquí no hay 3D ni textos, solo qué se enseña con las cifras de la empresa.
// Nada se calcula de nuevo: cada bloque es una partida del informe, con su importe.

const r2 = (x) => Math.round((Number(x) + Number.EPSILON) * 100) / 100
const sum = (list) => r2(list.reduce((a, x) => a + x, 0))

// Cada masa con sus partidas, de abajo arriba. Lado −1 = activo; 1 = patrimonio neto y pasivo. Lo que gira y lo que
// vence pronto van abajo, uno frente a otro: así se compara el fondo de maniobra a simple vista. El resultado va arriba
// del todo, porque es lo que crece o mengua cada año.
export const MASSES = [
  { key: 'AC', side: -1, leaves: ['AC.VI', 'AC.V', 'AC.IV', 'AC.III', 'AC.II.1', 'AC.II.2', 'AC.II.3', 'AC.I'] },
  { key: 'ANC', side: -1, leaves: ['ANC.VI', 'ANC.V', 'ANC.IV', 'ANC.III', 'ANC.II', 'ANC.I'] },
  { key: 'PC', side: 1, leaves: ['PC.V', 'PC.IV.2', 'PC.IV.1', 'PC.III', 'PC.II.3', 'PC.II.2', 'PC.II.1', 'PC.I'] },
  { key: 'PNC', side: 1, leaves: ['PNC.V', 'PNC.IV', 'PNC.III', 'PNC.II.3', 'PNC.II.2', 'PNC.II.1', 'PNC.I'] },
  { key: 'PN', side: 1, leaves: ['PN.A1.I', 'PN.A1.II', 'PN.A1.IV', 'PN.A1.VI', 'PN.A1.III', 'PN.A1.V', 'PN.A1.VIII', 'PN.A2', 'PN.A1.VII'] },
]
export const CASH = 'AC.VI', RESULT = 'PN.A1.VII'
const restOf = (mass) => `${mass}.0`   // lo que la masa tenga fuera de las partidas de arriba (hoy, nada)
export const LEAVES = MASSES.flatMap((m) => [...m.leaves, restOf(m.key)].map((code) => ({ code, mass: m.key, side: m.side })))

// Las partidas del informe → { código: importe }. Si una masa no es la suma de sus partidas, la diferencia no se pierde
export function amountsOf(rows) {
  const by = Object.fromEntries((rows ?? []).map((r) => [r.code, r2(r.amount)]))
  const out = {}
  for (const m of MASSES) {
    for (const c of m.leaves) if (by[c]) out[c] = by[c]
    const rest = r2((by[m.key] ?? 0) - sum(m.leaves.map((c) => by[c] ?? 0)))
    if (rest) out[restOf(m.key)] = rest
  }
  return out
}

// Las dos torres. Una altura no puede ser negativa, así que:
//   · lo que resta dentro de una masa (una pérdida, unas reservas negativas) se quita de los bloques de arriba y se
//     guarda en «lost»: se dibuja como un hueco encima;
//   · si la masa entera es negativa (patrimonio neto negativo), no tiene bloques: el hueco va en la otra torre (lo que
//     falta para llegar a lo que se debe).
export function buildModel(amounts) {
  const blocks = [], masses = {}, holes = []
  for (const { key, side, leaves } of MASSES) {
    const items = [...leaves, restOf(key)].map((code) => ({ code, mass: key, side, amount: r2(amounts[code] ?? 0) }))
    const total = sum(items.map((x) => x.amount))
    const lost = sum(items.filter((x) => x.amount < 0).map((x) => -x.amount))
    let eat = total < 0 ? Infinity : lost
    for (const x of [...items].reverse()) {
      const h = Math.max(x.amount, 0), out = Math.min(h, eat)
      x.solid = r2(h - out); eat -= out
    }
    blocks.push(...items)
    masses[key] = { key, side, total, lost, height: Math.max(total, 0) }
    if (total < 0) holes.push({ side: -side, amount: -total, mass: key })
    else if (lost > 0 && (key === 'PN' || key === 'ANC')) holes.push({ side, amount: lost, mass: key })
  }
  const side = (s) => sum(MASSES.filter((m) => m.side === s).map((m) => masses[m.key].total))
  const height = (s) => sum([...MASSES.filter((m) => m.side === s).map((m) => masses[m.key].height), ...holes.filter((h) => h.side === s).map((h) => h.amount)])
  const assets = side(-1), funding = side(1)
  return { blocks, masses, holes, assets, funding, gap: r2(assets - funding), top: Math.max(height(-1), height(1)),
           empty: blocks.every((b) => !b.amount), amount: (code) => r2(amounts[code] ?? 0) }
}

// Las etiquetas del «pieza a pieza»: las partidas de menos del 2,5 % de la torre van juntas (si hay dos o más en la misma
// masa); una que resta va siempre con su nombre.
export const SMALL = 0.025
export function labelGroups(model) {
  const out = []
  for (const { key } of MASSES) {
    const items = model.blocks.filter((b) => b.mass === key && b.amount !== 0)
    // Una masa en negativo no tiene bloques: una sola etiqueta con su total, y sus partidas dentro
    if (model.masses[key].total < 0) { out.push({ id: `${key}.negative`, items, amount: model.masses[key].total, negative: true }); continue }
    const small = items.filter((b) => b.amount > 0 && b.amount < model.top * SMALL)
    if (small.length < 2) { out.push(...items.map((b) => ({ id: b.code, items: [b], amount: b.amount }))); continue }
    out.push(...items.filter((b) => !small.includes(b)).map((b) => ({ id: b.code, items: [b], amount: b.amount })),
      { id: `${key}.small`, items: small, amount: sum(small.map((b) => b.amount)) })
  }
  return out
}

const biggest = (model, side) => model.blocks.filter((b) => b.side === side && b.amount > 0).sort((a, b) => b.amount - a.amount)[0] ?? null
const pct = (part, total) => (total > 0 ? Math.round((part / total) * 100) : 0)

// Los siete pasos. Cada uno: qué se resalta (view), qué título y qué frase tocan con estas cifras (claves de b3d.*) y sus
// importes (vars) y partidas (names), que la pantalla escribe en el idioma elegido.
export function story(model) {
  const { AC, ANC, PN, PNC, PC } = model.masses
  const debt = r2(PNC.total + PC.total), cash = model.amount(CASH), result = model.amount(RESULT)
  const wc = r2(AC.total - PC.total), a = biggest(model, -1), f = biggest(model, 1)
  const day = pct(AC.total, model.assets), own = pct(PN.total, model.funding)
  return [
    { id: 'sides', title: model.gap ? 'sidesGap' : 'sides', text: model.gap ? 'sidesGap' : PN.total < 0 ? 'sidesNegative' : 'sides',
      money: { x: model.assets, y: debt, z: Math.abs(PN.total), d: Math.abs(model.gap) } },
    { id: 'assets', title: 'assets', text: ANC.total <= 0 ? 'assetsDay' : AC.total <= 0 ? 'assetsLong' : 'assets', numbers: { a: 100 - day, b: day } },
    { id: 'origin', title: 'origin', text: PN.total < 0 ? 'originNegative' : debt <= 0 ? 'originOwn' : 'origin',
      numbers: { a: own, b: 100 - own }, money: { x: debt, y: model.assets, z: Math.abs(PN.total) } },
    { id: 'detail', title: 'detail', text: a && f ? 'detail' : 'detailOne', names: { a: a?.code ?? f?.code, b: f?.code } },
    { id: 'result', title: result > 0 ? 'gain' : result < 0 ? 'loss' : 'zero',
      text: result > 0 ? (PN.total < 0 ? 'gainNegative' : cash > 0 ? 'gain' : 'gainNoCash') : result < 0 ? (PN.total < 0 ? 'lossNegative' : 'loss') : 'zero',
      money: { x: Math.abs(result), y: cash, z: Math.abs(PN.total) } },
    { id: 'wc', title: 'wc', text: PC.total <= 0 ? 'wcNoDebt' : wc < 0 ? 'wcShort' : 'wc', money: { x: AC.total, y: PC.total, z: Math.abs(wc) }, wc },
    { id: 'sim', title: 'sim', text: 'sim' },
  ]
}

// ¿Y SI…? Operaciones de ejemplo sobre estas cifras, sin impuestos. El importe se adapta al tamaño de la empresa: 1, 2 o
// 5 seguido de ceros, cerca del 8 % del activo. No se guarda nada.
export function simAmount(assets) {
  const target = Math.max(Number(assets) * 0.08, 100), p = 10 ** Math.floor(Math.log10(target)), k = target / p
  return p * (k >= 5 ? 5 : k >= 2 ? 2 : 1)
}
export function operations(model) {
  const x = simAmount(model.assets), half = r2(x / 2)
  const goods = model.amount('AC.I') >= half
  const payable = model.amount('PC.IV.1') >= model.amount('PC.IV.2') ? 'PC.IV.1' : 'PC.IV.2'
  return [
    { id: 'loan', x, move: { 'PNC.II.1': x, [CASH]: x }, flow: [['PNC.II.1', CASH]] },
    { id: 'asset', x, move: { [CASH]: -x, 'ANC.II': x }, flow: [[CASH, 'ANC.II']] },
    { id: 'credit', x, move: { 'PC.IV.1': x, 'AC.I': x }, flow: [['PC.IV.1', 'AC.I']] },
    goods
      ? { id: 'sell', x, half, move: { 'AC.I': -half, 'AC.II.1': x, [RESULT]: half }, flow: [[RESULT, 'AC.II.1'], ['AC.I', 'AC.II.1']] }
      : { id: 'service', x, move: { 'AC.II.1': x, [RESULT]: x }, flow: [[RESULT, 'AC.II.1']] },
    { id: 'collect', x, move: { 'AC.II.1': -x, [CASH]: x }, flow: [['AC.II.1', CASH]] },
    { id: 'pay', x, move: { [payable]: -x, [CASH]: -x }, flow: [] },
    { id: 'expense', x, move: { [CASH]: -x, [RESULT]: -x }, flow: [] },
  ]
}
// Nadie paga con un dinero que no tiene ni cobra una factura que no existe. El resultado sí puede pasar a pérdida
export const canApply = (amounts, op) => Object.entries(op.move).every(([c, d]) => d >= 0 || c === RESULT || r2((amounts[c] ?? 0) + d) >= 0)
export function applyOp(amounts, op) {
  const out = { ...amounts }
  for (const [c, d] of Object.entries(op.move)) out[c] = r2((out[c] ?? 0) + d)
  return out
}

// La clave de textos de una partida: 'PN.A1.VII' → 'PN_A1_VII' (el punto separa niveles en t())
export const leafKey = (code) => code.replaceAll('.', '_')
export const fill = (text, vars) => Object.entries(vars).reduce((s, [k, v]) => s.replaceAll(`{${k}}`, v), text)
