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
      if (method === 'average') av = bq <= 0 || av == null ? uc : r6((bq * av + a) / (bq + q))
      else lots.push({ id: m.id, cost: uc, left: q, qtyIn: q })
      bq = r3(bq + q); bv = r2(bv + a)
    } else if (m.kind === 'issue' || (m.kind === 'count' && m.counted < bq)) {
      q = m.kind === 'issue' ? m.qty : r3(bq - m.counted)
      if (q > bq) throw new Error(`Not enough stock: there are ${bq} and the voucher asks for ${q}`)
      let tk
      if (method === 'average') {
        uc = av
        a = q === bq ? bv : r2(q * av)
        tk = [{ qty: q, cost: av }]
      } else {
        tk = []
        let rem = q
        lots.forEach((l, i) => {
          if (rem <= 0 || l.left <= 0) return
          const t = Math.min(rem, l.left)
          l.left = r3(l.left - t); rem = r3(rem - t)
          a = r2(a + r2(t * l.cost))
          tk.push({ lot: i, qty: t, cost: l.cost })
        })
        if (q === bq) a = bv
        uc = q > 0 ? r6(a / q) : null
        used = tk.map((x) => ({ ...x }))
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
        a = r2(q * uc)
        av = bq <= 0 || av == null ? uc : r6((bq * av + q * uc) / (bq + q))
        tk[0].qty = r3(tk[0].qty - q)
      } else {
        used = []
        let rem = q
        for (let i = tk.length - 1; i >= 0 && rem > 0; i--) {
          const t = Math.min(rem, tk[i].qty)
          if (t <= 0) continue
          lots[tk[i].lot].left = r3(lots[tk[i].lot].left + t)
          a = r2(a + r2(t * tk[i].cost))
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
          lots.push({ id: m.id, cost: uc, left: d, qtyIn: d })
        }
        a = r2(d * uc)
        bq = r3(bq + d); bv = r2(bv + a)
      }
    }
    out.push({ ...m, signedQty: q, unitCost: uc, value: a, balanceQty: bq, balanceValue: bv,
      avgCost: method === 'average' ? av : (bq > 0 ? r6(bv / bq) : null), lots: used,
      openLots: method === 'fifo' ? lots.filter((l) => l.left > 0).map((l) => ({ ...l })) : null })
  }
  return out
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
  return { ...t, total: r2(Number(t.consumption) + Number(t.differences) + Number(t.closing_value)) }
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
