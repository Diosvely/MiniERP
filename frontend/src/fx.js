// v0.91.0 · Financiera III: moneda extranjera (ADR 0102). Las mismas reglas que la base de datos (0130), como
// funciones puras para enseñar cifras orientativas en pantalla. El cálculo oficial lo hace siempre SQL.
//   · El tipo se escribe «1 € = x divisa», como lo publica el BCE. Lo escribe quien estudia: el ERP no lo descarga.
//   · Euros = importe en divisa / tipo, al céntimo.
//   · Al cobrar o pagar parte de una factura, sale de libros su parte al tipo en libros (en proporción a la divisa);
//     si se liquida todo lo pendiente, sale todo lo pendiente en euros.
//   · Diferencia: + positiva (768) · − negativa (668).

// Divisas que se ofrecen en el selector (el ERP admite cualquier código de 3 letras)
export const CURRENCIES = ['EUR', 'USD', 'GBP', 'CHF', 'JPY', 'MAD', 'CNY']

// Redondeo al céntimo, como round(x, 2) de PostgreSQL (la mitad, lejos del cero)
export const round2 = (x) => Math.sign(x) * Math.round(Math.abs(x) * 100 + 1e-7) / 100

// Lee un número escrito en español o en inglés («1,10» o «1.10»); null si no es un número positivo
export function parseRate(text) {
  const v = parseFloat(String(text ?? '').trim().replace(/\s/g, '').replace(',', '.'))
  return Number.isFinite(v) && v > 0 ? v : null
}

// Importe en divisa → euros, al tipo «1 € = x divisa»
export const toEur = (amountFc, rate) => round2(amountFc / rate)

// Lo que sale de libros al cobrar o pagar amountFc de una factura con pendingFc pendientes (pendingEur en euros)
export function bookPart(pendingEur, pendingFc, amountFc) {
  if (round2(amountFc) === round2(pendingFc)) return round2(pendingEur)
  return round2((pendingEur * amountFc) / pendingFc)
}

// Diferencia de cambio: cobro (o venta) → euros que entran − euros en libros; pago (o compra) → al revés
export const fxDifference = (type, bookEur, cashEur) =>
  round2(type === 'collection' || type === 'sale' ? cashEur - bookEur : bookEur - cashEur)

// Un cobro o pago en divisa: por cada factura, lo que sale de libros, lo que entra o sale del banco y la diferencia
//   items: [{ invoice_id, pending_fc, pending_eur }] · amounts: { invoice_id: importe en divisa }
export function fxPayment(type, rate, items, amounts) {
  const rows = items.filter((i) => amounts[i.invoice_id] > 0).map((i) => {
    const amountFc = round2(amounts[i.invoice_id])
    const book = bookPart(Number(i.pending_eur), Number(i.pending_fc), amountFc)
    const cash = toEur(amountFc, rate)
    return { invoice_id: i.invoice_id, amountFc, book, cash, difference: fxDifference(type, book, cash) }
  })
  const sum = (k) => round2(rows.reduce((s, r) => s + r[k], 0))
  const gain = round2(rows.filter((r) => r.difference > 0).reduce((s, r) => s + r.difference, 0))
  const loss = round2(rows.filter((r) => r.difference < 0).reduce((s, r) => s - r.difference, 0))
  return { rows, book: sum('book'), cash: sum('cash'), amountFc: sum('amountFc'), gain, loss }
}

// El asiento orientativo de un cobro o pago en divisa (las cuentas de 3 cifras para la diferencia)
export function fxPreviewEntry(type, partnerAccount, cashAccount, p) {
  const lines = []
  if (type === 'payment') {
    lines.push({ account_no: partnerAccount, debit: p.book, credit: 0 })
    if (p.loss > 0) lines.push({ account_no: '668', debit: p.loss, credit: 0 })
    lines.push({ account_no: cashAccount, debit: 0, credit: p.cash })
  } else {
    lines.push({ account_no: cashAccount, debit: p.cash, credit: 0 })
    if (p.loss > 0) lines.push({ account_no: '668', debit: p.loss, credit: 0 })
    lines.push({ account_no: partnerAccount, debit: 0, credit: p.book })
  }
  if (p.gain > 0) lines.push({ account_no: '768', debit: 0, credit: p.gain })
  return lines
}

// El cierre de una factura viva: lo pendiente al tipo de cierre y la diferencia
export function yearEndDifference(invoiceType, pendingFc, bookEur, closingRate) {
  const newEur = toEur(pendingFc, closingRate)
  return { newEur, difference: fxDifference(invoiceType, bookEur, newEur) }
}

// El tipo, escrito en pantalla con hasta 4 decimales: 1,1 → «1,10»
export function rateText(rate, language = 'es') {
  const v = Number(rate)
  if (!Number.isFinite(v)) return ''
  return v.toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { minimumFractionDigits: 2, maximumFractionDigits: 4 })
}

// Un importe en divisa con su código: «10.000,00 USD»
export function fcText(amount, currency, language = 'es') {
  const v = Number(amount)
  return `${v.toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { minimumFractionDigits: 2, maximumFractionDigits: 2, useGrouping: 'always' })} ${currency}`
}
