// v0.98.0 · Financiera IV: errores, criterios, estimaciones y vinculadas (ADR 0109). Las mismas reglas que la base de datos
// (0137), como funciones puras, para enseñar el asiento antes de confirmar. El cálculo oficial lo hace siempre SQL.
import { round2 } from './fx'

// Lo que cambia de un ejercicio ya cerrado, neto de su impuesto. gross: + sube las reservas · − las baja
export function taxEffect(gross, rate) {
  const tax = round2((gross * rate) / 100)
  return { tax, net: round2(gross - tax) }
}

// La cuenta del impuesto según el signo: más a pagar (4752) o a recuperar (4709)
export const taxAccount = (gross) => (gross >= 0 ? '4752' : '4709')

// El asiento de la corrección: la cuenta corregida contra reservas (113 o 121) y el impuesto. Nunca la PyG
export function priorLines(accountNo, gross, rate, reserve = '113', taxAcc = taxAccount(gross)) {
  if (!accountNo || !gross) return []
  const { tax, net } = taxEffect(gross, rate)
  return [[accountNo, gross], [reserve, -net], [taxAcc, -tax]].filter(([, v]) => v !== 0)
    .map(([account_no, v]) => ({ account_no, debit: Math.max(v, 0), credit: Math.max(-v, 0) }))
}

// Amortización tras un cambio de estimación: el valor neto que queda, menos el residual, entre los meses que quedan.
// Lo ya amortizado no se toca. null si ya no quedan meses o el residual no cabe
export function depreciationAfter({ net, residual = 0, lifeMonths, usedMonths }) {
  const left = lifeMonths - usedMonths
  if (!(left > 0) || residual < 0 || residual >= net) return null
  const base = net - residual
  return { left, monthly: round2(base / left), yearly: round2((base / left) * Math.min(12, left)) }
}

// Factura con parte vinculada: qué va a gasto o ingreso y qué a reservas. Compra más cara o venta más barata de lo que
// vale: reparto al socio. Al revés: aportación del socio
export function relatedSplit(type, price, fair) {
  const difference = round2(price - fair)
  const effect = difference === 0 ? 'none' : (difference > 0) === (type === 'purchase') ? 'distribution' : 'contribution'
  return { fair: round2(fair), difference: Math.abs(difference), effect }
}

// Un hecho posterior: solo entre el cierre y la formulación (el tope lo da la base de datos)
export const inWindow = (date, endingDate, limit) => Boolean(date) && date > endingDate && date <= limit

export const RELATIONS = ['shareholder', 'shareholder_company', 'director', 'family', 'group']

// «2.400,50» o «2400.50» → 2400.5 (0 si no es un número)
export function amountOf(text) {
  const s = String(text ?? '').trim().replace(/\s/g, '')
  const v = Number(s.includes(',') ? s.replace(/\./g, '').replace(',', '.') : s)
  return Number.isFinite(v) ? v : 0
}
