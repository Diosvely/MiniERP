// v0.89.0 · FINANCIERA I · INVERSIONES FINANCIERAS (ADR 0100): las tres categorías del plan PYMES (NRV 8.ª).
// El cálculo que cuenta lo hace la base de datos (0128: erp.fa_effective_rate, erp.fa_schedule, erp.fa_year_end…).
// Aquí, las mismas reglas como funciones puras para la vista previa de la compra y para las pruebas (Vitest).

// Las tres cajas, en el orden de la pantalla, con la cuenta de la inversión y quién puede entrar
export const CATEGORIES = [
  { id: 'trading', instruments: ['equity', 'debt'], account: { equity: '540', debt: '541' } },
  { id: 'amortized_cost', instruments: ['debt'], account: { debt: '251' } },
  { id: 'cost', instruments: ['equity'], account: { equity: '250' } },
]

const num = (v) => Number(String(v ?? '').replace(',', '.'))
const round2 = (v) => Math.round((v + Number.EPSILON) * 100) / 100

// Años enteros de un bono (cupón anual en cada aniversario); null si no son años enteros
export function bondYears(purchase, maturity) {
  if (!purchase || !maturity) return null
  const a = new Date(`${purchase}T00:00:00Z`)
  const b = new Date(`${maturity}T00:00:00Z`)
  b.setUTCDate(b.getUTCDate() + 1)
  const months = (b.getUTCFullYear() - a.getUTCFullYear()) * 12 + (b.getUTCMonth() - a.getUTCMonth()) - (b.getUTCDate() < a.getUTCDate() ? 1 : 0)
  return months >= 12 && months % 12 === 0 && b.getUTCDate() === a.getUTCDate() ? months / 12 : null
}

// El TIE: el tipo que iguala el valor inicial con los cobros (cupones y nominal al final). Bisección, como en SQL
export function effectiveRate(initial, nominal, couponRate, years) {
  if (!(initial > 0) || !(nominal > 0) || !(years >= 1)) return null
  const c = nominal * couponRate / 100
  let lo = -0.99
  let hi = 10
  for (let i = 0; i < 200 && hi - lo > 1e-14; i++) {
    const m = (lo + hi) / 2
    let pv = 0
    for (let t = 1; t <= years; t++) pv += (c + (t === years ? nominal : 0)) / (1 + m) ** t
    if (pv > initial) lo = m
    else hi = m
  }
  return (lo + hi) / 2
}

// La tabla del coste amortizado: el valor de cada año se redondea a céntimos y el interés es la diferencia
export function schedule(initial, nominal, couponRate, years, rate) {
  const c = round2(nominal * couponRate / 100)
  let b = initial
  let prev = round2(initial)
  const rows = []
  for (let t = 1; t <= years; t++) {
    const cash = c + (t === years ? nominal : 0)
    b = b * (1 + rate) - cash
    let closing = round2(b)
    if (t === years && Math.abs(closing) < 0.01) closing = 0
    rows.push({ year: t, opening: prev, interest: round2(closing - prev + cash), cash, closing })
    prev = closing
  }
  return rows
}

// El interés de un periodo de menos de un año, con meses enteros: valor × ((1 + TIE)^(meses/12) − 1)
export const periodInterest = (carrying, rate, months) => round2(carrying * ((1 + rate) ** (months / 12) - 1))

// La cuenta de la inversión según la caja (y si la deuda vence en menos de un año, a corto)
export function accountFor(category, instrument, purchase, maturity) {
  const cat = CATEGORIES.find((c) => c.id === category)
  if (!cat || !cat.instruments.includes(instrument)) return null
  if (instrument === 'debt' && category === 'amortized_cost' && purchase && maturity) {
    const limit = new Date(`${purchase}T00:00:00Z`)
    limit.setUTCFullYear(limit.getUTCFullYear() + 1)
    if (new Date(`${maturity}T00:00:00Z`) <= limit) return '541'
  }
  return cat.account[instrument]
}

// El formulario de compra
export const emptyPurchase = (date) => ({
  category: 'trading', instrument: 'equity', code: '', name: '', purchase_date: date, quantity: '', unit_price: '', price: '',
  costs: '', nominal: '', coupon_rate: '', maturity_date: '', cash_account_no: '57200001',
})

// El precio total: precio por título × títulos, o el total
export const totalPrice = (f) => (num(f.quantity) > 0 && num(f.unit_price) > 0 ? round2(num(f.quantity) * num(f.unit_price)) : round2(num(f.price)))

// El valor inicial: precio + costes (coste amortizado y coste: criterio del ERP) o solo el precio (negociar: costes a la PyG)
export const initialValue = (f) => round2(totalPrice(f) + (f.category === 'trading' ? 0 : num(f.costs)))

// El asiento de la compra que se propone en pantalla (lo contabiliza la base de datos)
export function purchaseEntry(f) {
  const price = totalPrice(f)
  const costs = round2(num(f.costs) || 0)
  const acc = accountFor(f.category, f.instrument, f.purchase_date, f.maturity_date)
  if (!acc || !(price > 0)) return []
  const lines = [{ account: acc, debit: initialValue(f), credit: 0 }]
  if (f.category === 'trading' && costs > 0) lines.push({ account: '669', debit: costs, credit: 0 })
  lines.push({ account: '572', debit: 0, credit: round2(price + costs) })
  return lines
}

// ¿Se puede comprar? (los datos mínimos de cada caja)
export function purchaseReady(f) {
  if (!f.code.trim() || !f.name.trim() || !f.purchase_date || !(totalPrice(f) > 0)) return false
  if (!accountFor(f.category, f.instrument, f.purchase_date, f.maturity_date)) return false
  if (f.category === 'amortized_cost') return num(f.nominal) > 0 && num(f.coupon_rate) >= 0 && bondYears(f.purchase_date, f.maturity_date) != null
  return true
}

// Lo que se manda a erp.fa_post_purchase
export function purchasePayload(f, companyId) {
  const p = {
    company_id: companyId, code: f.code.trim(), name: f.name.trim(), instrument: f.instrument, category: f.category,
    purchase_date: f.purchase_date, price: totalPrice(f), costs: num(f.costs) || 0, cash_account_no: f.cash_account_no,
  }
  if (num(f.quantity) > 0) p.quantity = num(f.quantity)
  if (f.instrument === 'debt') Object.assign(p, { nominal: num(f.nominal) || null, coupon_rate: num(f.coupon_rate), maturity_date: f.maturity_date || null })
  return p
}

// Los activos de una caja
export const inBox = (assets, category) => (assets ?? []).filter((a) => a.category === category)

// El TIE en porcentaje con cuatro decimales (4,4538 %)
export const ratePct = (rate) => (rate == null ? null : Math.round(Number(rate) * 1e6) / 1e4)
