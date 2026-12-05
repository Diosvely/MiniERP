// v0.65.0 · ANÁLISIS HORIZONTAL Y VERTICAL (ADR 0076). Las filas de erp.fs_multi_year (una por año y partida) se
// convierten en una fila por partida con el importe de cada año, el número índice (primer año = 100), la variación
// del último año frente al anterior y el % vertical sobre la base (total activo en el Balance; cifra de negocios en la PyG).
export const VERTICAL_BASE = { balance: 'ACT', pyg: 'P1' }

export function pivotYears(rows) {
  const years = [...new Set((rows ?? []).map((r) => r.year))].sort((a, b) => a - b)
  const lines = new Map()
  for (const r of rows ?? []) {
    if (!lines.has(r.code)) lines.set(r.code, { ...r, amounts: {} })
    lines.get(r.code).amounts[r.year] = Number(r.amount)
  }
  return { years, lines: [...lines.values()].sort((a, b) => a.sort - b.sort) }
}

// Número índice: importe del año / importe del primer año × 100 (sin sentido si el primer año es 0 o de otro signo)
export function indexNumber(amount, base) {
  const b = Number(base)
  if (Math.abs(b) < 0.005 || Math.sign(b) !== Math.sign(Number(amount))) return null
  return Math.round((Number(amount) / b) * 1000) / 10
}

// % vertical: el peso de la partida en la base de ese año
export function verticalPct(amount, baseAmount) {
  const b = Math.abs(Number(baseAmount))
  return b < 0.005 ? null : Math.round((Number(amount) / b) * 1000) / 10
}

// Una fila lista para pintar: importes, índices, % vertical de cada año y la variación del último frente al anterior
export function horizontalRows({ years, lines }, statement) {
  const base = lines.find((l) => l.code === VERTICAL_BASE[statement])
  const first = years[0]
  const last = years[years.length - 1]
  const prev = years[years.length - 2]
  return lines.map((l) => {
    const a = (y) => l.amounts[y] ?? 0
    const change = prev == null ? null : a(last) - a(prev)
    return {
      ...l,
      index: Object.fromEntries(years.map((y) => [y, indexNumber(a(y), a(first))])),
      vertical: Object.fromEntries(years.map((y) => [y, verticalPct(a(y), base?.amounts[y] ?? 0)])),
      change,
      changePct: prev == null || Math.abs(a(prev)) < 0.005 ? null : Math.round((change / Math.abs(a(prev))) * 1000) / 10,
    }
  })
}

// v0.65.0 · El ciclo del dinero (erp.cash_cycle): las fases en días para la línea de tiempo, en orden
export function cyclePhases(c) {
  if (!c) return []
  return [['storage', c.pm_storage], ['production', c.pm_production], ['sale', c.pm_sale], ['collection', c.pm_collection]]
    .filter(([, d]) => d != null && Number(d) > 0)
    .map(([key, d]) => ({ key, days: Number(d) }))
}
