// ANÁLISIS HORIZONTAL: comparar una cifra con la del ejercicio anterior (Balance y PyG)

// Fecha de corte del ejercicio anterior (la misma regla que erp.financial_statement, migración 0032):
//   · Balance → su cierre (null = ejercicio completo): es la foto aprobada con la que se compara
//   · PyG     → la misma fecha un año antes (mismo periodo); un 29 de febrero pasa a 28
export function prevCutoff(statement, toDate) {
  if (statement === 'balance' || !toDate) return null
  const md = toDate.slice(4) === '-02-29' ? '-02-28' : toDate.slice(4)
  return `${Number(toDate.slice(0, 4)) - 1}${md}`
}

// Variación en % sobre el valor absoluto del anterior: "+12,5 %" · "−8 %" · "—" si el anterior es 0
export function changePct(amount, prev, language = 'es') {
  const base = Math.abs(Number(prev))
  if (base < 0.005) return '—'
  const v = ((Number(amount) - Number(prev)) / base) * 100
  const n = Math.abs(v).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { maximumFractionDigits: 1 })
  return `${v > 0.05 ? '+' : v < -0.05 ? '−' : ''}${n} %`
}

// v0.60.7 · BALANCE COMPENSADO (ADR 0064): «Comparar con» el ejercicio anterior (lo de siempre) o con el Balance que
// saldría compensando las subcuentas de un mismo subgrupo (erp.fs_compensated).
// v0.65.0 · P-14 (Diosvely, 05-12-2026): por defecto, la MISMA FECHA del año anterior; «prev» es el cierre anterior
export const COMPARE_WITH = ['same', 'prev', 'opening', 'comp']   // v0.64.2 · + el Balance de apertura (ADR 0075)
export const DEFAULT_COMPARE = 'same'

// La fecha con la que se compara el Balance: misma fecha del año anterior (null con «Todo»: el cierre) o el cierre
export function balancePrevDate(compare, toDate) {
  return compare === 'same' ? prevCutoff('pyg', toDate) : null
}

// v0.64.2 · Las partidas cuya apertura no cuadra con el cierre del año anterior (solo si ese año está cerrado: si no,
// todavía no hay apertura que comparar). Filas de erp.fs_opening: amount_opening y amount_close_prev.
export function openingMismatches(rows) {
  if (!rows?.length || !rows[0].prev_closed) return []
  return rows.filter((r) => Math.abs(Number(r.amount_opening) - Number(r.amount_close_prev)) >= 0.005)
}
// Los ratios de los dos Balances (erp.fs_compensated_ratios), en el orden de las tarjetas, y cuántas veces exagera el
// compensado (null si no se puede calcular)
export const COMP_RATIOS = ['LIQ', 'QR', 'CASH', 'DEBT']
export function timesBigger(amount, comp) {
  const a = Number(amount), c = Number(comp)
  if (amount == null || comp == null || !Number.isFinite(a) || !Number.isFinite(c) || Math.abs(a) < 0.00005) return null
  return c / a
}
