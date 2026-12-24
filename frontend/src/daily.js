// v0.99.0 · «CADA DÍA ES FIN DE MES» (ADR 0110): las fórmulas del plan diario, el flash y la cascada, como funciones puras.
// Las cifras de la pantalla las calcula SQL (0138); aquí están las mismas fórmulas para las pruebas y lo que hace falta
// para dibujar: el semáforo con su icono, los pasos de la cascada y los números escritos en un parte.
const r2 = (v) => (v < 0 ? -1 : 1) * Math.round((Math.abs(v) + 1e-9) * 100) / 100
const div = (a, b) => (b ? a / b : null)

// Ritmo y previsiones de una cantidad que se acumula. elapsed y left: los días hechos y los que quedan, con su peso
export function pace(plan, done, elapsed, left) {
  const toDate = div(plan * elapsed, elapsed + left), rate = div(done, elapsed)
  const atPace = rate == null ? null : done + rate * left, atPlan = done + (div(plan * left, elapsed + left) ?? 0)
  return {
    toDate: toDate == null ? null : r2(toDate), compliance: toDate ? r2((100 * done) / toDate) : null, pace: rate == null ? null : r2(rate),
    needed: left > 0 ? r2(Math.max(plan - done, 0) / left) : null, atPace: atPace == null ? null : r2(atPace), atPlan: r2(atPlan),
    gap: atPace == null ? null : r2(atPace - plan), gapAtPlan: r2(atPlan - plan),
  }
}

// El semáforo. ratio: real ÷ plan, en %. direction: 'up' (más es mejor) o 'down' (un coste)
export const THRESHOLDS = { green_min: 98, amber_min: 90, cost_green: 102, cost_red: 110 }
export function light(direction, ratio, k = THRESHOLDS) {
  if (ratio == null) return 'none'
  if (direction === 'down') return ratio > k.cost_red ? 'red' : ratio > k.cost_green ? 'amber' : 'green'
  return ratio < k.amber_min ? 'red' : ratio < k.green_min ? 'amber' : 'green'
}

// La cascada de un coste: volumen, cantidad (a precio del plan) y precio (con la cantidad real)
export function variance({ planUnits, units, norm, price, qty, paid }) {
  const volume = r2((units - planUnits) * norm * price), quantity = r2((qty - units * norm) * price), rate = r2((paid - price) * qty)
  return { volume, quantity, price: rate, total: r2(volume + quantity + rate) }
}

// Lo previsto de un concepto a fin de mes: lo real hasta ayer más el plan de los días que quedan
export const monthEnd = (plan, actual, elapsed, left) => r2(actual + (plan * left) / (elapsed + left))
// Un gasto fijo: lo gastado y lo comprometido; si no llega al plan, se supone que se gastará
export const fixedMonthEnd = (plan, spent, committed) => r2(Math.max(plan, spent + committed))

// Los pasos de la cascada para dibujarla: cada causa empieza donde acaba la anterior; al final, la diferencia. Los avisos
// de detalle (el motivo de una merma) no suman: van aparte. good: si el paso ayuda al resultado
const DETAIL = ['reason']
export const isDetail = (c) => DETAIL.includes(c.cause)
export function cascadeSteps(causes, direction) {
  let at = 0
  const steps = (causes ?? []).filter((c) => !isDetail(c)).map((c) => {
    const amount = Number(c.amount), from = at
    at = r2(at + amount)
    return { ...c, amount, from, to: at, tone: tone(amount, direction) }
  })
  return { steps, total: at, tone: tone(at, direction) }
}
export const tone = (amount, direction) => (amount === 0 ? 'zero' : (amount > 0) === (direction !== 'down') ? 'up' : 'down')

// El dominio de la cascada, siempre con el 0 dentro
export function cascadeDomain({ steps, total }) {
  const all = [0, total, ...steps.flatMap((s) => [s.from, s.to])]
  const lo = Math.min(...all), hi = Math.max(...all)
  return lo === hi ? { lo: 0, hi: 1 } : { lo, hi }
}

// [a, b, c…] se lee (a − b) × c × …
export function formula(calc, fmt) {
  if (!calc || calc.length < 2) return ''
  return [`(${fmt(calc[0])} − ${fmt(calc[1])})`, ...calc.slice(2).map(fmt)].join(' × ')
}

// Una cantidad: sin decimales si es entera; si no, con dos (o cuatro en una norma pequeña: 0,32 horas por caja)
export function qty(v, language) {
  if (v == null) return '—'
  const n = Number(v), whole = Math.abs(n - Math.round(n)) < 0.005
  return n.toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { minimumFractionDigits: whole ? 0 : 2, maximumFractionDigits: whole ? 0 : 2, useGrouping: 'always' })
}

// Lo que se escribe en el parte: coma o punto; vacío es 0; algo que no es un número o es negativo no vale
export function toNumber(text) {
  const s = String(text ?? '').trim()
  if (s === '') return 0
  const n = Number(s.replace(',', '.'))
  return Number.isFinite(n) && n >= 0 ? n : NaN
}

// El formulario de un día: lo guardado o, si no hay parte, vacío con los precios del plan. Todo en texto, como se escribe
const show = (v) => (v == null ? '' : String(Number(v)).replace('.', ','))
export function reportForm(month, date) {
  const plan = month.plan, saved = month.reports.filter((r) => r.date === date)
  const rate = plan.find((x) => x.kind === 'labour')?.price
  const planned = plan.filter((x) => x.kind === 'product').map((x) => x.product_id)
  const products = month.products.filter((p) => planned.includes(p.id) || saved.some((r) => r.product_id === p.id)).map((p) => {
    const r = saved.find((x) => x.product_id === p.id)
    const names = [...new Set([...plan.filter((x) => x.kind === 'material' && (x.product_id === p.id || !x.product_id)).map((x) => x.concept), ...(r?.materials ?? []).map((m) => m.concept)])]
    return {
      id: p.id, name: p.name, name_en: p.name_en, boxes: show(r?.boxes), hours: show(r?.hours), hour_cost: show(r?.hour_cost ?? rate),
      sale_price: show(r?.sale_price ?? plan.find((x) => x.kind === 'product' && x.product_id === p.id)?.price),
      materials: names.map((concept) => {
        const m = r?.materials.find((x) => x.concept === concept)
        return { concept, kg: show(m?.kg), price: show(m?.price ?? plan.find((x) => x.kind === 'material' && x.concept === concept)?.price) }
      }),
    }
  })
  const concepts = [...new Set([...plan.filter((x) => x.kind === 'variable' || x.kind === 'fixed').map((x) => x.concept), ...month.costs.filter((c) => c.date === date).map((c) => c.concept)])]
  return { date, products, costs: concepts.map((concept) => ({ concept, amount: show(month.costs.find((c) => c.date === date && c.concept === concept)?.amount) })), saved: saved.length > 0 }
}

// Lo que se manda a erp.save_production_report; null si algún número no vale
export function reportPayload(companyId, form, committed) {
  const n = (v) => toNumber(v)
  const products = form.products.map((p) => ({ product_id: p.id, boxes: n(p.boxes), hours: n(p.hours), hour_cost: n(p.hour_cost), sale_price: String(p.sale_price).trim() === '' ? null : n(p.sale_price),
    materials: p.materials.map((m) => ({ concept: m.concept, kg: n(m.kg), price: n(m.price) })) }))
  const costs = [...form.costs.map((c) => ({ concept: c.concept, amount: n(c.amount) })), ...(committed?.concept && String(committed.amount).trim() !== '' ? [{ concept: committed.concept, amount: n(committed.amount), date: committed.date }] : [])]
  const bad = products.some((p) => [p.boxes, p.hours, p.hour_cost, p.sale_price ?? 0, ...p.materials.flatMap((m) => [m.kg, m.price])].some(Number.isNaN)) || costs.some((c) => Number.isNaN(c.amount))
  return bad || !products.length ? null : { company_id: companyId, date: form.date, products, costs }
}

// Los totales de un mes de partes, por producto, y las horas
export function reportTotals(month) {
  const boxes = {}
  let hours = 0
  for (const r of month.reports) { boxes[r.product_id] = (boxes[r.product_id] ?? 0) + Number(r.boxes); hours += Number(r.hours) }
  return { boxes, hours: r2(hours), days: new Set(month.reports.map((r) => r.date)).size }
}

// El calendario de un mes en semanas de lunes a domingo, con huecos para cuadrar
export function monthGrid(days, year, month) {
  const key = `${year}-${String(month).padStart(2, '0')}`
  const list = days.filter((d) => d.day.startsWith(key))
  if (!list.length) return []
  const blank = (new Date(`${list[0].day}T00:00:00Z`).getUTCDay() + 6) % 7
  const cells = [...Array(blank).fill(null), ...list]
  while (cells.length % 7) cells.push(null)
  return Array.from({ length: cells.length / 7 }, (_, i) => cells.slice(i * 7, i * 7 + 7))
}
export const workingDays = (days, year, month) => days.filter((d) => d.day.startsWith(`${year}-${String(month).padStart(2, '0')}`) && Number(d.weight) > 0).length
export const addDay = (iso, n) => new Date(Date.parse(`${iso}T00:00:00Z`) + n * 86400000).toISOString().slice(0, 10)

// El nombre de una cosa que se mide, en el idioma elegido: «Cajas de Mojo rojo»
export const metricName = (x, t, language) => t(`dd.metric.${x.metric}`).replace('{l}', (language === 'en' && x.label_en) || x.label || '')
