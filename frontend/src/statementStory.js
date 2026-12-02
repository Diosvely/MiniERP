// v0.61.1 · LA PyG Y EL BALANCE QUE SE EXPLICAN (ADR 0067): funciones puras sobre las filas de
// erp.financial_statement ({ code, amount, amount_prev, … }). La PyG llega en Haber − Debe (los gastos en negativo) y
// el Balance con cada masa en positivo.

const n = (x) => (x == null ? null : Number(x))
const byCode = (rows) => Object.fromEntries((rows ?? []).map((r) => [r.code, r]))
const amt = (m, code, field = 'amount') => n(m[code]?.[field]) ?? 0

// % sobre la cifra de negocios (partida 1) del mismo periodo: { código: { cur, prev } } (null si no hay ventas)
export function salesShares(rows) {
  const m = byCode(rows)
  const s = amt(m, 'P1'), sp = amt(m, 'P1', 'amount_prev')
  const out = {}
  for (const r of rows ?? []) {
    out[r.code] = { cur: Math.abs(s) < 0.005 ? null : n(r.amount) / s,
                    prev: r.amount_prev == null || Math.abs(sp) < 0.005 ? null : n(r.amount_prev) / sp }
  }
  return out
}

// El efecto de una variación de la PyG en el resultado: en Haber − Debe, más es mejor para un ingreso y para un gasto
// (un gasto que baja deja de restar): 'up' mejora · 'down' empeora · 'same'
export function effect(amount, prev) {
  if (prev == null) return null
  const d = n(amount) - n(prev)
  return Math.abs(d) < 0.005 ? 'same' : d > 0 ? 'up' : 'down'
}

// Desviación grande: al menos 1.000 € y el 10 % (los umbrales del tablero de Diosvely). Sin año anterior (0), basta
// con el importe.
export const BIG = { amount: 1000, pct: 0.1 }
export function bigDeviation(amount, prev) {
  if (prev == null) return false
  const d = Math.abs(n(amount) - n(prev)), base = Math.abs(n(prev))
  return d >= BIG.amount - 0.005 && (base < 0.005 || d / base >= BIG.pct - 1e-9)
}

// LA CASCADA DEL CAMBIO DEL RESULTADO: del resultado del año anterior al de este, en ocho pasos. Cuadra siempre:
// «otras de explotación» es lo que falta hasta el resultado de explotación (partidas 2, 3, 5 y 9 a 12) y «impuesto»
// lo que falta hasta el resultado del ejercicio.
export const BRIDGE_STEPS = ['P1', 'P4', 'P6', 'P7', 'P8', 'OTHER', 'PB', 'TAX']
export function resultBridge(rows) {
  const m = byCode(rows)
  if (!m.PD || m.PD.amount_prev == null) return null
  const d = (code) => amt(m, code) - amt(m, code, 'amount_prev')
  const main = { P1: d('P1'), P4: d('P4'), P6: d('P6'), P7: d('P7'), P8: d('P8') }
  const r2 = (x) => Math.round(x * 100) / 100
  const steps = {
    ...main,
    OTHER: r2(d('PA') - Object.values(main).reduce((a, x) => a + x, 0)),
    PB: d('PB'),
    TAX: r2(d('PD') - d('PA') - d('PB')),
  }
  return { start: amt(m, 'PD', 'amount_prev'), end: amt(m, 'PD'),
           steps: BRIDGE_STEPS.map((key) => ({ key, value: r2(steps[key]) })) }
}
// Lo que más empeora y lo que más mejora (null si ningún paso va en ese sentido)
export function extremes(steps) {
  const list = (steps ?? []).filter((s) => Math.abs(s.value) >= 0.005)
  const worst = list.filter((s) => s.value < 0).sort((a, b) => a.value - b.value)[0] ?? null
  const best = list.filter((s) => s.value > 0).sort((a, b) => b.value - a.value)[0] ?? null
  return { worst, best }
}

// Los tres márgenes sobre ventas (bruto = ventas + aprovisionamientos, que van en negativo), este periodo y el anterior
export function margins(rows) {
  const m = byCode(rows)
  const one = (f) => {
    const s = amt(m, 'P1', f)
    if (Math.abs(s) < 0.005) return null
    return { gross: (s + amt(m, 'P4', f)) / s, operating: amt(m, 'PA', f) / s, net: amt(m, 'PD', f) / s }
  }
  return { cur: one('amount'), prev: m.P1?.amount_prev == null ? null : one('amount_prev') }
}

// EL BALANCE: el peso de cada masa (fracción del total), a la fecha o del anterior (field 'amount_prev')
export function structure(rows, field = 'amount') {
  const m = byCode(rows)
  const act = amt(m, 'ACT', field), pnp = amt(m, 'PNP', field)
  if (Math.abs(act) < 0.005 || Math.abs(pnp) < 0.005) return null
  return {
    assets: [{ key: 'ANC', share: amt(m, 'ANC', field) / act }, { key: 'AC', share: amt(m, 'AC', field) / act }],
    funding: [{ key: 'PN', share: amt(m, 'PN', field) / pnp }, { key: 'PNC', share: amt(m, 'PNC', field) / pnp },
              { key: 'PC', share: amt(m, 'PC', field) / pnp }],
  }
}
// Fondo de maniobra y endeudamiento del Balance (las fórmulas de Ratios)
export function balanceKeys(rows) {
  const m = byCode(rows)
  const pnp = amt(m, 'PNP')
  return { wc: amt(m, 'AC') - amt(m, 'PC'), debt: Math.abs(pnp) < 0.005 ? null : (amt(m, 'PNC') + amt(m, 'PC')) / pnp }
}

// DESCUBIERTOS: las cuentas de bancos (572 a 575) con saldo acreedor de las tarjetas de saldos al revés (saldo = Debe −
// Haber). La caja (570, 571) no: en negativo es un error y ya resta en el efectivo.
export function overdrafts(cards) {
  return Math.round((cards ?? []).filter((c) => /^57[2-5]/.test(c.account_no ?? '') && Number(c.balance) < 0)
    .reduce((a, c) => a - Number(c.balance), 0) * 100) / 100
}
