// v0.64.0 · CARTERA DE EFECTOS I (ADR 0073): letras de cambio y pagarés, a cobrar y a pagar. La base de datos decide
// (erp.create_bill, remit_bills, settle_bill, bill_unpaid, recover_bill, undo_bill_step, undo_remittance); aquí solo
// lo que la pantalla necesita para enseñar y avisar antes.
const cents = (v) => Math.round(Number(v ?? 0) * 100)

// La raíz de las cuentas de efectos según la cuenta del tercero: 430 → 431 · 440 → 441 · 400 → 401 · 410 → 411
export function billRoot(partnerAccountNo) {
  const p = String(partnerAccountNo ?? '').slice(0, 3)
  return { 430: '431', 440: '441', 400: '401', 410: '411' }[p] ?? null
}

// El asiento de la aceptación, para enseñarlo antes de contabilizar
export function acceptPreview(direction, partnerAccountNo, total) {
  const root = billRoot(partnerAccountNo)
  if (!root) return []
  if (direction === 'receivable') {
    return [{ account_no: `${root}0`, debit: total, credit: 0 }, { account_no: partnerAccountNo, debit: 0, credit: total }]
  }
  return [{ account_no: partnerAccountNo, debit: total, credit: 0 }, { account_no: root, debit: 0, credit: total }]
}

// Lo que se puede hacer con un efecto según su estado (la remesa se deshace entera, desde Remesas)
export function billActions(bill) {
  if (!bill) return []
  const r = bill.direction === 'receivable'
  switch (bill.status) {
    case 'portfolio': return r ? ['collect', 'unpaid', 'undo'] : ['pay', 'undo']
    case 'collection':
    case 'discounted':   // v0.64.1 · al vencer: atendido o impagado
    case 'factored': return ['collect', 'unpaid']
    case 'unpaid': return ['recover', 'undo']
    case 'paid':
    case 'recovered': return ['undo']
    default: return []
  }
}

// Las cifras de arriba: a cobrar en cartera, en gestión de cobro e impagado (con los gastos repercutidos); a pagar
export function billTotals(bills) {
  const t = { portfolio: 0, collection: 0, discounted: 0, factored: 0, unpaid: 0, payable: 0 }
  for (const b of bills ?? []) {
    if (b.direction === 'payable') { if (b.status === 'portfolio') t.payable += cents(b.amount) }
    else if (b.status === 'unpaid') t.unpaid += cents(b.amount) + cents(b.expenses)
    else if (b.status in t) t[b.status] += cents(b.amount)
  }
  return Object.fromEntries(Object.entries(t).map(([k, v]) => [k, v / 100]))
}

// Los efectos que se pueden remesar y lo que suma la selección
export const remittable = (bills) => (bills ?? []).filter((b) => b.direction === 'receivable' && b.status === 'portfolio' && b.instrument !== 'factoring')
export function remitSelection(bills, ids) {
  const sel = remittable(bills).filter((b) => ids.includes(b.id))
  return { n: sel.length, total: sel.reduce((s, b) => s + cents(b.amount), 0) / 100 }
}

// v0.64.1 · Los intereses del descuento: nominal × tipo anual × días hasta el vencimiento / 360 (año comercial), efecto
// a efecto. Es una propuesta: la liquidación del banco manda y se puede cambiar.
export function discountInterest(bills, ratePct, date) {
  const r = Number(ratePct) || 0
  const days = (b) => Math.max(0, Math.round((Date.parse(`${b.due_date}T00:00:00Z`) - Date.parse(`${date}T00:00:00Z`)) / 86400000))
  return Math.round((bills ?? []).reduce((s, b) => s + Number(b.amount) * r / 100 * days(b) / 360, 0) * 100) / 100
}

// ¿Vencido sin cobrar? (para marcarlo en la tabla)
export const isOverdue = (bill, today) =>
  ['portfolio', 'collection', 'discounted', 'factored'].includes(bill.status) && bill.direction === 'receivable' && bill.due_date < today
