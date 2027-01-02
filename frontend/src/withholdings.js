// v1.21.9 · RETENCIONES: sumas de la pantalla (ADR 0140). Las cifras salen de la base de datos; aquí solo se suman en céntimos.
const cents = (v) => Math.round(Number(v ?? 0) * 100)
const sum = (rows, k) => rows.reduce((s, r) => s + cents(r[k]), 0) / 100

// Un perceptor con dos tipos (15 % y 7 %) cuenta una vez. Los de la nómina ya vienen contados en el resumen
export function countRecipients(detail, summary, form) {
  const people = new Set(detail.filter((d) => d.side === 'withheld' && d.form === form && d.source !== 'payroll').map((d) => d.recipient_key))
  return people.size + summary.filter((r) => r.form === form && r.withholding_code === 'payroll').reduce((s, r) => s + Number(r.recipients), 0)
}

// Lo que está en la 4751 y todavía no toca declarar
export const bridge = (waiting) => sum(waiting, 'amount')

export function annualTotals(rows) {
  return { recipients: new Set(rows.map((r) => r.recipient_key)).size, base: sum(rows, 'base'), amount: sum(rows, 'amount'),
    q1: sum(rows, 'q1'), q2: sum(rows, 'q2'), q3: sum(rows, 'q3'), q4: sum(rows, 'q4') }
}
