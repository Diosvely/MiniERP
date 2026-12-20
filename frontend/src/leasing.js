// v0.90.0 · FINANCIERA II · LEASING, PERMUTA Y COMPRA DE UN NEGOCIO (ADR 0101)
// Las cuentas las hace la base de datos (0129: erp.lease_classify, erp.loan_calc, erp.asset_exchange_preview y
// erp.business_combination_preview). Aquí, las mismas reglas como funciones puras, para enseñar la respuesta mientras se
// escribe y para que Vitest compruebe las cifras del caso (tests/leasing.test.js).

const r2 = (v) => Math.round((Number(v) + Number.EPSILON) * 100) / 100
const num = (v) => (String(v ?? '').trim() === '' ? NaN : Number(String(v).trim().replace(',', '.')))

export const LEASE_QUESTIONS = ['transfers_ownership', 'option_certain', 'major_part']

// Las 3 preguntas: con un «sí», financiero. La vida para amortizar: la del bien si la propiedad pasa o la opción es casi
// segura; si no, el menor del plazo y la vida
export function classifyLease(answers, termMonths, lifeMonths) {
  const missing = LEASE_QUESTIONS.filter((q) => typeof answers?.[q] !== 'boolean')
  if (missing.length) return { kind: null, missing, yes: [] }
  const yes = LEASE_QUESTIONS.filter((q) => answers[q])
  const term = Number(termMonths) || null
  const life = Number(lifeMonths) || null
  const own = answers.transfers_ownership || answers.option_certain
  return {
    kind: yes.length > 0 ? 'finance' : 'operating', missing: [], yes,
    termShare: term && life ? Math.round((term / life) * 1000) / 10 : null,
    depreciationMonths: life ? (own ? life : Math.min(term ?? life, life)) : null,
  }
}

// Valor actual de unos pagos (uno al final de cada periodo) a un tipo por periodo
export function presentValue(payments, rate) {
  return payments.reduce((s, p, i) => s + p / (1 + rate) ** (i + 1), 0)
}

// El cuadro del leasing al tipo del contrato: interés = lo pendiente × tipo (al céntimo); la última cuota ajusta el
// redondeo para que, pagada la cuota, quede justo la opción de compra (que se paga con ella)
export function leaseSchedule({ value, instalment, periods, annualRate, frequency = 12, option = 0 }) {
  const rate = annualRate / 100 / frequency
  const rows = []
  let balance = r2(value)
  for (let n = 1; n <= periods; n++) {
    const payment = n === periods ? r2(instalment + option) : r2(instalment)
    const interest = n === periods ? r2(payment - balance) : r2(balance * rate)
    const reduction = r2(payment - interest)
    balance = r2(balance - reduction)
    rows.push({ n, payment, interest, reduction, balance })
  }
  return rows
}

// Lo que se devuelve en los 12 meses siguientes a una cuota (para el corto plazo del alta y del cierre)
export function shortTermAfter(rows, paid, months = 12) {
  return r2(rows.filter((r) => r.n > paid && r.n <= paid + months).reduce((s, r) => s + r.reduction, 0))
}

// Permuta: los dos resultados, comercial y no comercial
export function exchangeResults({ cost, accumulated, impairment = 0, fairValueGiven, cashPaid, fairValueReceived, taxRate = 0 }) {
  const fv = num(fairValueGiven); const cash = num(cashPaid) || 0; const fvr = num(fairValueReceived)
  if (Number.isNaN(fv)) return null
  const nbv = r2(cost - accumulated - impairment)
  const nc = r2(nbv + cash)
  const capped = !Number.isNaN(fvr) && fvr < nc
  return {
    netBookValue: nbv,
    commercial: { cost: r2(fv + cash), result: r2(fv - nbv) },
    nonCommercial: { cost: capped ? r2(fvr) : nc, capped, loss: capped ? r2(fvr - nc) : 0 },
    tax: { output: r2((fv * taxRate) / 100), input: r2(((fv + cash) * taxRate) / 100) },
  }
}

// Compra de un negocio: lo pagado por encima del valor razonable de los activos es el fondo de comercio
export function goodwillOf(price, assets) {
  const p = num(price)
  const total = r2((assets ?? []).reduce((s, a) => s + (num(a.fair_value) || 0), 0))
  if (Number.isNaN(p)) return null
  return { price: r2(p), assets: total, goodwill: r2(p - total), valid: p - total >= 0 }
}
