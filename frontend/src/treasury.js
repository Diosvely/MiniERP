// v0.62.0 · TESORERÍA I (ADR 0069): funciones puras de la pantalla de Tesorería (se prueban sin pantalla)

// Qué tipo de ficha admite una subcuenta: 570/571 caja · 572-575 cuenta corriente · 5201 póliza de crédito
export function kindsFor(accountNo) {
  const a = String(accountNo ?? '')
  if (/^57[01]/.test(a)) return ['cash']
  if (/^57[2-5]/.test(a)) return ['bank']
  if (/^5201/.test(a)) return ['credit_line']
  return []
}

// El estado de una cuenta a una fecha: { level: 'ok' | 'warn' | 'error', key } para el aviso de la lista
//   caja en negativo: error (no debería pasar: la 570 bloquea los saldos al revés; solo un diario importado la trae así)
//   cuenta corriente por debajo de su límite de descubierto: aviso (puede ser real)
//   póliza: dispuesta (saldo acreedor) dentro o por encima de su límite
export function accountState(kind, balance, limit) {
  const b = Number(balance ?? 0), l = Number(limit ?? 0)
  if (kind === 'cash') return b < -0.005 ? { level: 'error', key: 'cashNegative' } : { level: 'ok', key: null }
  if (kind === 'bank') {
    if (b >= -0.005) return { level: 'ok', key: null }
    return b < -l - 0.005 ? { level: 'warn', key: 'overLimit' } : { level: 'warn', key: 'overdraft' }
  }
  if (kind === 'credit_line') return -b > l + 0.005 ? { level: 'warn', key: 'overLimit' } : { level: 'ok', key: null }
  return { level: 'ok', key: null }
}

// Lo disponible: en caja y bancos, saldo + límite de descubierto; en la póliza, límite − dispuesto
export function available(kind, balance, limit) {
  const b = Number(balance ?? 0), l = Number(limit ?? 0)
  return kind === 'credit_line' ? l + b : b + (kind === 'bank' ? l : 0)
}

// El aviso de erp.cash_check antes de registrar un pago o un traspaso
export function cashWarning(check) {
  if (!check?.warning) return null
  return { key: check.warning, after: Number(check.after), limit: Number(check.limit) }
}

// Un IBAN a la vista: en bloques de 4
export const ibanBlocks = (iban) => (iban ? String(iban).replace(/\s+/g, '').replace(/(.{4})/g, '$1 ').trim() : '')
