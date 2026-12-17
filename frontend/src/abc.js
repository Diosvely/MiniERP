// v0.83.0 · COSTES IX · COSTES ABC (ADR 0094). Las reglas viven en SQL (erp.abc_month, 0122); aquí, las mismas reglas
// como funciones puras (para explicarlas y probarlas) y lo que necesita la pantalla.

const r2 = (x) => Math.round((Number(x) + Number.EPSILON) * 100) / 100

// Coste por inductor = coste de la actividad / cantidad normal del inductor. Si la real supera la normal, se calcula
// sobre la real y no queda capacidad sin usar (§2.3).
export function driverRate(cost, normal, actual) {
  const base = Math.max(Number(normal) || 0, Number(actual) || 0)
  return base > 0 ? Math.round((Number(cost) / base) * 1e6) / 1e6 : 0
}

// El reparto de una actividad entre los pedidos: asignado = coste por inductor × consumo (con redondeo acumulado, así la
// suma es exacta) y capacidad no usada = lo que queda (coste por inductor × (normal − real)), gasto del periodo.
export function allocateActivity({ cost, normal, usage }) {
  const qty = usage.map((u) => Number(u) || 0)
  const actual = qty.reduce((a, b) => a + b, 0)
  const base = Math.max(Number(normal) || 0, actual)
  let cum = 0, prev = 0
  const assigned = qty.map((q) => {
    cum += q
    const now = base > 0 ? r2((cost * cum) / base) : 0
    const share = r2(now - prev)
    prev = now
    return share
  })
  const total = r2(assigned.reduce((a, b) => a + b, 0))
  return { rate: driverRate(cost, normal, actual), actual, assigned, total, unused: r2(cost - total), overNormal: actual > Number(normal) }
}

// Todo el ABC del mes: actividades [{ code, cost, normal }] y consumos { pedido: { actividad: cantidad } }
export function abcMonth(activities, usage) {
  const orders = Object.keys(usage).sort()
  const byOrder = Object.fromEntries(orders.map((o) => [o, 0]))
  let assigned = 0, unused = 0, cost = 0
  const rows = activities.map((a) => {
    const r = allocateActivity({ cost: a.cost, normal: a.normal, usage: orders.map((o) => usage[o]?.[a.code] ?? 0) })
    orders.forEach((o, i) => { byOrder[o] = r2(byOrder[o] + r.assigned[i]) })
    assigned = r2(assigned + r.total); unused = r2(unused + r.unused); cost = r2(cost + Number(a.cost))
    return { code: a.code, ...r }
  })
  return { activities: rows, byOrder, assigned, unused, cost, balanced: r2(assigned + unused) === cost }
}

// Sobrecosteado (el método tradicional le cargaba de más), subcosteado (de menos) o igual
export const verdict = (traditional, abc) => (abc > traditional ? 'under' : abc < traditional ? 'over' : 'equal')

// Las barras emparejadas de la comparación: el mayor importe marca la escala (la misma para todos los pedidos)
export function pairedScale(orders) {
  const max = Math.max(0, ...(orders ?? []).flatMap((o) => [Number(o.overhead_traditional) || 0, Number(o.overhead_abc) || 0]))
  return max > 0 ? max : 1
}
