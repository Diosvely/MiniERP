// v0.81.0 · ALMACÉN CON INVENTARIO PERMANENTE (ADR 0092)
// La valoración de verdad vive en SQL (erp.stock_valuate, 0120): el kárdex guardado y la comparación de métodos salen
// de allí. Aquí están las mismas reglas como funciones puras, para las pruebas (Vitest, con el ejemplo del diseño) y
// para que la pantalla explique cada fila; y lo que la pantalla necesita para dibujar el saldo del mes.
//
//   Precio medio ponderado: se recalcula en cada entrada con cantidades y precios
//     (cantidad anterior × precio medio + importe que entra) / (cantidad anterior + cantidad que entra).
//     Las salidas van al precio medio del momento, redondeadas a céntimos; el saldo en € es el acumulado.
//   FIFO: cada entrada es un lote; las salidas toman primero del lote más antiguo, y pueden tomar de varios.
//   Devolución: al coste con el que salió (precio medio: el de esa salida; FIFO: a sus lotes, del último hacia atrás).
//   Recuento: lo contado sustituye a lo teórico; si falta, sale como una salida; si sobra, entra al precio medio
//     (FIFO: al coste del lote más reciente).
//   v1.21.11 (ADR 0142): las salidas y las devoluciones reparten el VALOR que queda: un vale devuelto entero deja el consumo en cero.

const r2 = (x) => Math.round((x + Number.EPSILON) * 100) / 100
const r6 = (x) => Math.round((x + Number.EPSILON) * 1e6) / 1e6
const r3 = (x) => Math.round((x + Number.EPSILON) * 1000) / 1000

// moves: [{ id, kind: 'purchase'|'issue'|'return'|'count', qty, amount (compra), returnOf (devolución), counted (recuento) }]
// devuelve cada movimiento valorado: { …, signedQty, unitCost, value, balanceQty, balanceValue, avgCost, lots }
export function valuate(moves, method = 'average') {
  let bq = 0
  let bv = 0
  let av = null
  const lots = []          // { id, cost, left, qtyIn }
  const taken = {}         // id del vale → [{ lot, qty, cost }] que aún se pueden devolver
  const out = []
  for (const m of moves) {
    let q
    let a = 0
    let uc = null
    let used = null
    if (m.kind === 'purchase') {
      q = m.qty; a = m.amount; uc = r6(a / q)
      if (method === 'average') av = bq <= 0 || av == null ? uc : r6((bv + a) / (bq + q))
      else lots.push({ id: m.id, cost: uc, left: q, qtyIn: q, value: a })
      bq = r3(bq + q); bv = r2(bv + a)
    } else if (m.kind === 'issue' || (m.kind === 'count' && m.counted < bq)) {
      q = m.kind === 'issue' ? m.qty : r3(bq - m.counted)
      if (q > bq) throw new Error(`Not enough stock: there are ${bq} and the voucher asks for ${q}`)
      let tk
      if (method === 'average') {
        uc = av
        a = q === bq ? bv : r2((bv * q) / bq)
        tk = [{ qty: q, cost: av, value: a }]
      } else {
        tk = []
        let rem = q
        lots.forEach((l, i) => {
          if (rem <= 0 || l.left <= 0) return
          const t = Math.min(rem, l.left)
          const part = t === l.left ? l.value : r2((l.value * t) / l.left)
          l.left = r3(l.left - t); l.value = r2(l.value - part); rem = r3(rem - t)
          a = r2(a + part)
          tk.push({ lot: i, qty: t, cost: l.cost, value: part })
        })
        if (q === bq) a = bv
        uc = q > 0 ? r6(a / q) : null
        used = tk.map((x) => ({ lot: x.lot, qty: x.qty, cost: x.cost }))
      }
      if (m.kind === 'issue') taken[m.id] = tk
      bq = r3(bq - q); bv = r2(bv - a); q = -q
    } else if (m.kind === 'return') {
      q = m.qty
      const tk = taken[m.returnOf]
      if (!tk) throw new Error('The return must refer to an issue voucher')
      if (q > tk.reduce((s, x) => s + x.qty, 0)) throw new Error('More is returned than what that voucher took')
      if (method === 'average') {
        uc = tk[0].cost
        a = q === tk[0].qty ? tk[0].value : r2((tk[0].value * q) / tk[0].qty)
        av = bq <= 0 || av == null ? uc : r6((bq * av + q * uc) / (bq + q))
        tk[0].qty = r3(tk[0].qty - q); tk[0].value = r2(tk[0].value - a)
      } else {
        used = []
        let rem = q
        for (let i = tk.length - 1; i >= 0 && rem > 0; i--) {
          const t = Math.min(rem, tk[i].qty)
          if (t <= 0) continue
          const part = t === tk[i].qty ? tk[i].value : r2((tk[i].value * t) / tk[i].qty)
          const l = lots[tk[i].lot]
          l.left = r3(l.left + t); l.value = r2(l.value + part); tk[i].value = r2(tk[i].value - part)
          a = r2(a + part)
          rem = r3(rem - t)
          tk[i].qty = r3(tk[i].qty - t)
          used.push({ lot: tk[i].lot, qty: t, cost: tk[i].cost })
        }
        uc = r6(a / q)
      }
      bq = r3(bq + q); bv = r2(bv + a)
    } else {   // recuento que sobra o cuadra
      const d = r3(m.counted - bq)
      q = d
      if (d > 0) {
        if (method === 'average') {
          if (av == null) throw new Error('There is no cost to value the surplus')
          uc = av
        } else {
          if (!lots.length) throw new Error('There is no cost to value the surplus')
          uc = lots[lots.length - 1].cost
          lots.push({ id: m.id, cost: uc, left: d, qtyIn: d, value: r2(d * uc) })
        }
        a = method === 'average' && bq > 0 ? r2((bv * d) / bq) : r2(d * uc)
        bq = r3(bq + d); bv = r2(bv + a)
      }
    }
    out.push({ ...m, signedQty: q, unitCost: uc, value: a, balanceQty: bq, balanceValue: bv,
      avgCost: method === 'average' ? av : (bq > 0 ? r6(bv / bq) : null), lots: used,
      openLots: method === 'fifo' ? lots.filter((l) => l.left > 0).map((l) => ({ id: l.id, cost: l.cost, left: l.left, qtyIn: l.qtyIn })) : null })
  }
  return out
}

// v1.21.11 · ABONOS DEL PROVEEDOR (ADR 0142). La cuenta de compras a la que pertenece una cuenta: la 6081 y la 6091 son de la 601
export function purchaseAccountOf(accountNo) {
  const no = String(accountNo ?? '').trim()
  if (/^60[12]/.test(no)) return no.slice(0, 3)
  return /^60[689][12]/.test(no) ? `60${no[3]}` : null
}
// Los materiales que puede llevar una línea de factura recibida. En una compra, los de su cuenta; en un abono, los que trajo la
// factura que se corrige (lines: sus líneas con material), o los de la cuenta si no hay factura concreta (un rappel)
export function materialChoices({ accountNo, materials, credit, lines }) {
  const acc = purchaseAccountOf(accountNo)
  if (!acc || (!credit && !/^60[12]/.test(String(accountNo).trim()))) return []
  const own = (materials ?? []).filter((m) => m.purchase_account === acc)
  if (!credit || !lines) return own.map((m) => ({ key: m.code, material: m.code, name: m.name, name_en: m.name_en, unit: m.unit }))
  return lines.flatMap((l) => own.filter((m) => m.id === l.material_id)
    .map((m) => ({ key: `${m.code}/${l.line_no}`, material: m.code, name: m.name, name_en: m.name_en, unit: m.unit, line_no: l.line_no, quantity: l.quantity, amount: l.amount })))
}
// Lo que se manda al elegir uno: en un abono, con cantidad es una devolución y sin ella, una rebaja de precio
export function materialTarget(choices, line, credit) {
  const c = choices.find((x) => x.key === line.material_key)
  if (!c) return {}
  const quantity = Number(String(line.quantity ?? '').replace(',', '.')) || 0
  return { material: c.material, ...(credit && line.credit_mode !== 'return' ? {} : { quantity }), ...(credit && c.line_no ? { corrected_line_no: c.line_no } : {}) }
}
// Qué le falta a la línea para registrarla: 'material' (un abono de una factura con material), 'mode' o 'quantity'
export function materialMissing(choices, line, credit, required = false) {
  if (!choices.length) return null
  if (!choices.some((x) => x.key === line.material_key)) return required ? 'material' : null
  if (credit && !line.credit_mode) return 'mode'
  return (!credit || line.credit_mode === 'return') && !(Number(String(line.quantity ?? '').replace(',', '.')) > 0) ? 'quantity' : null
}

// Los totales de un periodo (los movimientos ya valorados): compras, consumo de los vales (vales − devoluciones),
// diferencias de inventario (gasto si falta, ingreso si sobra) y el almacén final. Total = consumo + diferencias + final.
export function periodTotals(rows) {
  const sum = (f) => r2(rows.reduce((s, x) => s + f(x), 0))
  const purchases = sum((x) => (x.kind === 'purchase' ? x.value : 0))
  const consumption = sum((x) => (x.kind === 'issue' ? x.value : x.kind === 'return' ? -x.value : 0))
  const differences = sum((x) => (x.kind === 'count' ? (x.signedQty < 0 ? x.value : -x.value) : 0))
  const closing = rows.length ? rows[rows.length - 1].balanceValue : 0
  return { purchases, consumption, differences, closing, total: r2(consumption + differences + closing) }
}

// Los totales de la base de datos (erp.stock_period_totals) con su total
export function withTotal(t) {
  if (!t) return null
  return { ...t, total: r2(Number(t.consumption) - Number(t.spent ?? 0) + Number(t.differences) + Number(t.closing_value)) }
}

// El saldo en cantidad a lo largo del mes, como escalones: [{ day, qty }] desde el día 1 (con la existencia inicial)
// hasta el último día del mes. Varios movimientos del mismo día dejan el saldo del último.
export function balanceSteps(moves, opening, lastDay) {
  const pts = [{ day: 1, qty: Number(opening ?? 0) }]
  for (const m of moves ?? []) {
    const day = Number(String(m.date).slice(8, 10))
    const qty = Number(m.balance_qty)
    if (pts.length && pts[pts.length - 1].day === day) pts[pts.length - 1].qty = qty
    else pts.push({ day, qty })
  }
  pts.push({ day: lastDay + 1, qty: pts[pts.length - 1].qty })
  return pts
}

// El camino SVG de los escalones, en una caja de ancho w y alto h (eje x: días 1 a lastDay + 1; eje y: 0 al máximo)
export function stepPath(pts, lastDay, w, h, pad = 4) {
  const max = Math.max(1, ...pts.map((p) => p.qty))
  const x = (d) => pad + ((d - 1) / lastDay) * (w - 2 * pad)
  const y = (q) => h - pad - (q / max) * (h - 2 * pad)
  let d = `M ${x(pts[0].day).toFixed(1)} ${y(pts[0].qty).toFixed(1)}`
  for (let i = 1; i < pts.length; i++) {
    d += ` H ${x(pts[i].day).toFixed(1)} V ${y(pts[i].qty).toFixed(1)}`
  }
  return { d, max, x, y }
}

// El texto de los lotes de un movimiento FIFO: «200 × 5,00 + 250 × 5,40»
export function lotsText(lots, fmtQty, fmtCost) {
  return (lots ?? []).map((l) => `${fmtQty(l.qty)} × ${fmtCost(l.cost)}`).join(' + ')
}

// Los meses del almacén: desde el de inicio hasta el del último movimiento (o el de hoy, si es más tarde)
export function monthsFrom(start, last, today) {
  if (!start) return []
  const out = []
  let y = Number(String(start).slice(0, 4))
  let m = Number(String(start).slice(5, 7))
  const endIso = [String(last ?? ''), today ?? new Date().toISOString().slice(0, 10)].sort().at(-1)
  const ey = Number(endIso.slice(0, 4))
  const em = Number(endIso.slice(5, 7))
  while ((y < ey || (y === ey && m <= em)) && out.length < 36) {
    out.push({ year: y, month: m })
    m += 1; if (m > 12) { m = 1; y += 1 }
  }
  return out.reverse()
}
