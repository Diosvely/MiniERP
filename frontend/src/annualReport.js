// v0.65.1 · LA MEMORIA (ADR 0077): las cifras de cada nota a partir de erp.memory_data. Los saldos llegan con su signo
// contable (deudor +, acreedor −); aquí se ponen como se leen en la memoria.
// v0.98.0 (ADR 0109): comparativos reexpresados y hechos posteriores, y las vinculadas ya con sus operaciones
export const NOTE_KEYS = ['activity', 'basis', 'comparatives', 'result', 'policies', 'fixed_assets', 'fin_assets', 'fin_liabilities',
  'equity', 'tax', 'income', 'grants', 'subsequent', 'related', 'other', 'payment_period']
// Las notas que solo escribe el alumno (sin cifras del ERP)
export const TEXT_ONLY = ['activity', 'policies']

const mv = (d, p) => d?.moves?.[p] ?? { opening: 0, debit: 0, credit: 0, closing: 0 }
const sum = (d, prefixes, f) => prefixes.reduce((s, p) => s + Number(mv(d, p)[f] ?? 0), 0)
const r2 = (v) => Math.round(v * 100) / 100

// Movimiento de una masa del activo (inicial, entradas, salidas, final) o de una cuenta compensadora (amortización)
export function assetMoves(d, prefixes, contra = false) {
  const k = contra ? -1 : 1
  return {
    opening: r2(k * sum(d, prefixes, 'opening')),
    in: r2(contra ? sum(d, prefixes, 'credit') : sum(d, prefixes, 'debit')),
    out: r2(contra ? sum(d, prefixes, 'debit') : sum(d, prefixes, 'credit')),
    closing: r2(k * sum(d, prefixes, 'closing')),
  }
}

export const FIXED_ASSETS = [
  ['intangible', ['20']], ['tangible', ['21']], ['property', ['22']],
  ['depreciation', ['280', '281', '282'], true], ['impairment', ['29'], true],
]
export const FIN_ASSETS = [['longTerm', ['25', '26']], ['customers', ['43', '44']], ['shortTerm', ['53', '54']], ['cash', ['57']]]
// Pasivos financieros: [clave, prefijos a largo, prefijos a corto]
export const FIN_LIABILITIES = [
  ['banks', ['170'], ['520']], ['leasing', ['174'], ['524']],
  ['other', ['171', '173', '175', '176', '177', '178', '179'], ['521', '523', '525', '526', '527', '528', '529']],
  ['trade', [], ['40', '41', '465']],
]
export const EQUITY = [['capital', ['100', '102', '103', '104']], ['reserves', ['110', '112', '113', '114', '115', '118', '119']],
  ['prior', ['120', '121']], ['result', ['129']], ['dividend', ['557']]]

export const credit = (d, prefixes, f = 'closing') => r2(-sum(d, prefixes, f))
export const debit = (d, prefixes, f = 'closing') => r2(sum(d, prefixes, f))
// Un concepto de los fondos propios al cierre. Los movimientos no llevan el asiento de regularización, así que el resultado
// del año se suma aparte: sin él, la nota decía 0,00 (arreglado en la v0.98.0)
export const equityClosing = (d, key, prefixes) => r2(credit(d, prefixes) + (key === 'result' ? Number(d?.pyg?.PD ?? 0) : 0))
// Gasto o ingreso del año (debe − haber de los asientos normales)
export const flow = (d, prefixes) => r2(sum(d, prefixes, 'debit') - sum(d, prefixes, 'credit'))
