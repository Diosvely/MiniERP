import { useCallback, useEffect, useRef, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money } from '../format'
import { useNotice } from '../notice'
import { monthLabel, quantity, unitMoney } from '../costs'
import { percent } from '../orders'
import { pairedScale } from '../abc'
import ErrorBox from './ErrorBox'
import Loading from './Loading'

// v0.83.0 · COSTES IX · COSTES ABC (ADR 0094): los mismos indirectos del mes de pedidos repartidos por actividades.
// Actividades e inductores, consumo de cada pedido, reparto y capacidad no usada, comparación con la tasa por hora de
// máquina (barras emparejadas) y la conciliación de los dos métodos. Solo análisis: no crea asientos. Todo se calcula
// en SQL (erp.abc_month, 0122); la pantalla solo pregunta y dibuja.
const num = (v) => Number(String(v ?? '').replace(',', '.'))
const nameOf = (x, language) => (language === 'en' ? x.name_en || x.name : x.name)
const driverOf = (x, language) => (language === 'en' ? x.driver_en || x.driver : x.driver)
const descOf = (x, language) => (language === 'en' ? x.description_en || x.description : x.description)

export default function Abc({ company, readOnly }) {
  const { t, language } = useI18n()
  const [months, setMonths] = useState(null)
  const [ym, setYm] = useState('')
  const [data, setData] = useState(null)
  const [error, setError] = useState('')
  const [reload, setReload] = useState(0)
  const canWrite = !readOnly && ['admin', 'accountant'].includes(company.my_role)
  const refresh = useCallback(() => setReload((x) => x + 1), [])

  // Los meses con pedidos (del mes de pedidos de la v0.82)
  useEffect(() => {
    let alive = true
    supabase.rpc('orders_overview', { p_company: company.id }).then(({ data: ov, error: e }) => {
      if (!alive) return
      if (e) return setError(e.code === 'PGRST202' || e.code === '42883' ? 'dbMissing' : e.message)
      const list = ov?.months ?? []
      setMonths(list)
      const last = list.at(-1)
      setYm((cur) => cur || (last ? `${last.year}-${last.month}` : ''))
    })
    return () => { alive = false }
  }, [company.id])

  const [y, mo] = ym.split('-').map(Number)
  useEffect(() => {
    if (!y) return undefined
    let alive = true
    supabase.rpc('abc_month', { p_company: company.id, p_year: y, p_month: mo }).then(({ data: d, error: e }) => {
      if (!alive) return
      if (e) return setError(e.code === 'PGRST202' || e.code === '42883' ? 'dbMissing' : e.message)
      setData(d)
    })
    return () => { alive = false }
  }, [company.id, y, mo, reload])

  if (error) return <section className="tarjeta ancho"><h2>{t('abc.title')}</h2>{error === 'dbMissing' ? <p>{t('abc.dbMissing')}</p> : <ErrorBox error={error} company={company} />}</section>
  if (!months) return <Loading />
  if (!months.length) return <section className="tarjeta ancho"><h2>{t('abc.title')}</h2><p>{t('abc.noOrders')}</p></section>
  if (!data) return <Loading />

  const all = [...months, ...(data.months ?? [])]
  const options = [...new Map(all.map((x) => [`${x.year}-${x.month}`, x])).values()].sort((a, b) => a.year - b.year || a.month - b.month)
  const when = monthLabel(y, mo, language)
  const acts = data.activities ?? []
  const common = { data, when }

  return (
    <>
      <section className="tarjeta ancho">
        <div className="escandallo-cabecera">
          <div>
            <h2>{t('abc.title')}</h2>
            <p className="ayuda">{t('abc.intro')}</p>
          </div>
          <div className="fila">
            <label>{t('cost.month')}
              <select value={ym} onChange={(e) => { setData(null); setYm(e.target.value) }}>
                {options.map((x) => <option key={`${x.year}-${x.month}`} value={`${x.year}-${x.month}`}>{monthLabel(x.year, x.month, language)}</option>)}
              </select>
            </label>
            <span className="insignia solo-analisis">{t('abc.analyticBadge')}</span>
          </div>
        </div>
        <Lesson {...common} />
        <Warning {...common} />
      </section>
      {acts.length > 0 && (
        <>
          <Activities {...common} />
          <Usage {...common} />
          <Assigned {...common} />
          <Comparison {...common} />
          <Unused {...common} />
          <Reconciliation {...common} />
        </>)}
      {canWrite && <Editor key={`${ym}-${reload}`} company={company} year={y} month={mo} data={data} refresh={refresh} />}
    </>
  )
}

// La frase de la lección (§1)
function Lesson({ data }) {
  const { t, language } = useI18n()
  const l = data.lesson
  if (!l) return null
  return (
    <p className="leccion">
      {t('abc.lesson').replace('{o}', descOf(l, language).toLowerCase()).replace('{c}', l.code)
        .replace('{a}', percent(l.margin_traditional_pct, language)).replace('{b}', percent(l.margin_abc_pct, language))
        .replace('{act}', (language === 'en' ? l.activity_name_en || l.activity_name : l.activity_name).toLowerCase())
        .replace('{q}', quantity(l.qty, language)).replace('{d}', driverOf(l, language))}
      {' '}<strong>{t(`abc.lessonDecision.${l.activity === 'PLANCHAS' ? 'PLANCHAS' : 'other'}`)}</strong>
    </p>
  )
}

function Warning({ data }) {
  const { t, language } = useI18n()
  const m = (v) => money(v, language)
  if (data.warning === 'no_activities') return <p className="aviso-texto">{t('abc.noActivities')}</p>
  if (data.warning === 'not_real_overhead') {
    return <p className="cuadre descuadre" role="status">✕ {t('abc.notReal').replace('{a}', m(data.totals?.cost)).replace('{r}', m(data.totals?.real_overhead)).replace('{d}', m(data.totals?.difference))}</p>
  }
  return null
}

// §3.1 · Actividades e inductores
function Activities({ data }) {
  const { t, language } = useI18n()
  const m = (v) => money(v, language)
  const acts = data.activities ?? []
  const tt = data.totals ?? {}
  return (
    <section className="tarjeta ancho">
      <h3>{t('abc.actTitle')}</h3>
      <p className="ayuda">{t('abc.actIntro')}</p>
      <div className="tabla-ancha">
        <table className="tabla-costes tabla-abc">
          <thead><tr><th>{t('abc.col.activity')}</th><th className="num">{t('abc.col.cost')}</th><th>{t('abc.col.driver')}</th>
            <th className="num">{t('abc.col.normal')}</th><th className="num">{t('abc.col.rate')}</th></tr></thead>
          <tbody>
            {acts.map((a) => (
              <tr key={a.code}><td>{nameOf(a, language)}</td><td className="num">{m(a.cost)}</td><td>{driverOf(a, language)}</td>
                <td className="num">{quantity(a.normal, language)}</td>
                <td className="num"><strong>{unitMoney(a.rate, language, 2)}</strong> <small>/ {t('abc.perUnit')}</small>
                  {a.over_normal && <div className="ayuda">{t('abc.overNormal').replace('{q}', quantity(a.actual, language))}</div>}</td></tr>))}
          </tbody>
          <tfoot><tr className="total"><td>{t('abc.total')}</td><td className="num">{m(tt.cost)}</td><td colSpan="3" className="ayuda">
            {tt.matches_real ? t('abc.equalsReal').replace('{r}', m(tt.real_overhead)) : t('abc.notEqualReal').replace('{r}', m(tt.real_overhead))}</td></tr></tfoot>
        </table>
      </div>
      <p className="nota-fuente">ⓘ {t('abc.rateNote')}</p>
    </section>
  )
}

// §3.2 · Consumo de inductores por pedido
function Usage({ data }) {
  const { t, language } = useI18n()
  const acts = data.activities ?? []
  const orders = data.orders ?? []
  return (
    <section className="tarjeta ancho">
      <h3>{t('abc.useTitle')}</h3>
      <p className="ayuda">{t('abc.useIntro')}</p>
      <div className="tabla-ancha">
        <table className="tabla-costes tabla-abc">
          <thead><tr><th>{t('abc.col.driver')}</th>
            {orders.map((o) => <th key={o.code} className="num"><span className="codigo">{o.code}</span> {descOf(o, language)}</th>)}
            <th className="num">{t('abc.col.actual')}</th><th className="num">{t('abc.col.normal')}</th></tr></thead>
          <tbody>
            {acts.map((a) => (
              <tr key={a.code}><td>{driverOf(a, language)}</td>
                {orders.map((o) => <td key={o.code} className={`num ${o.verdict === 'under' ? 'resalta' : ''}`}>{quantity(o.activities?.[a.code]?.qty ?? 0, language)}</td>)}
                <td className="num">{quantity(a.actual, language)}</td><td className="num">{quantity(a.normal, language)}</td></tr>))}
          </tbody>
        </table>
      </div>
    </section>
  )
}

// §3.3 · Indirectos asignados con ABC y capacidad no usada
function Assigned({ data }) {
  const { t, language } = useI18n()
  const m = (v) => money(v, language)
  const acts = data.activities ?? []
  const orders = data.orders ?? []
  const tt = data.totals ?? {}
  return (
    <section className="tarjeta ancho">
      <h3>{t('abc.asgTitle')}</h3>
      <p className="ayuda">{t('abc.asgIntro')}</p>
      <div className="tabla-ancha">
        <table className="tabla-costes tabla-abc">
          <thead><tr><th>{t('abc.col.activity')}</th>
            {orders.map((o) => <th key={o.code} className="num"><span className="codigo">{o.code}</span></th>)}
            <th className="num">{t('abc.col.assigned')}</th><th className="num">{t('abc.col.unused')}</th></tr></thead>
          <tbody>
            {acts.map((a) => (
              <tr key={a.code}><td>{nameOf(a, language)}</td>
                {orders.map((o) => <td key={o.code} className="num">{m(o.activities?.[a.code]?.amount ?? 0)}</td>)}
                <td className="num">{m(a.assigned)}</td>
                <td className="num">{m(a.unused)}{Number(a.idle_qty) > 0 && <small className="ayuda"> ({quantity(a.idle_qty, language)} × {unitMoney(a.rate, language, 2)})</small>}</td></tr>))}
          </tbody>
          <tfoot><tr className="total"><td>{t('abc.total')}</td>
            {orders.map((o) => <td key={o.code} className="num">{m(o.overhead_abc)}</td>)}
            <td className="num">{m(tt.assigned)}</td><td className="num">{m(tt.unused)}</td></tr></tfoot>
        </table>
      </div>
      <p className={`cuadre ${tt.balanced ? 'ok' : 'descuadre'}`} role="status">
        {tt.balanced ? '✓' : '✕'} {t('abc.balance').replace('{a}', m(tt.assigned)).replace('{u}', m(tt.unused)).replace('{c}', m(tt.cost))}</p>
    </section>
  )
}

// §3.4 · Comparación con el reparto tradicional: barras emparejadas (SVG a mano) y la tabla
function Comparison({ data }) {
  const { t, language } = useI18n()
  const m = (v) => money(v, language)
  const orders = data.orders ?? []
  const sign = (v) => `${Number(v) > 0 ? '+' : Number(v) < 0 ? '−' : ''}${m(Math.abs(Number(v) || 0))}`
  const pct = (v) => (v == null ? '' : ` (${percent(v, language)} %)`)
  return (
    <section className="tarjeta ancho">
      <h3>{t('abc.cmpTitle')}</h3>
      <p className="ayuda">{t('abc.cmpIntro')}</p>
      <PairedBars orders={orders} />
      <div className="tabla-ancha">
        <table className="tabla-costes tabla-abc tabla-comparar-abc">
          <thead><tr><th />{orders.map((o) => <th key={o.code} className={`num ${o.verdict === 'under' ? 'resalta' : ''}`}><span className="codigo">{o.code}</span> {descOf(o, language)}</th>)}</tr></thead>
          <tbody>
            <tr><td>{t('abc.cmp.traditional')}</td>{orders.map((o) => <td key={o.code} className="num">{m(o.overhead_traditional)}</td>)}</tr>
            <tr><td>{t('abc.cmp.abc')}</td>{orders.map((o) => <td key={o.code} className="num">{m(o.overhead_abc)}</td>)}</tr>
            <tr className="subtotal"><td>{t('abc.cmp.difference')}</td>{orders.map((o) => (
              <td key={o.code} className={`num ${o.verdict === 'under' ? 'resalta' : ''}`}>{sign(o.difference)}<br /><small>{t(`abc.verdict.${o.verdict}`)}</small></td>))}</tr>
            <tr><td>{t('abc.cmp.costTrad')}</td>{orders.map((o) => <td key={o.code} className="num">{m(o.cost_traditional)}</td>)}</tr>
            <tr className="destacada"><td>{t('abc.cmp.costAbc')}</td>{orders.map((o) => <td key={o.code} className="num">{m(o.cost_abc)}</td>)}</tr>
            <tr><td>{t('abc.cmp.marginTrad')}</td>{orders.map((o) => <td key={o.code} className="num">{o.margin_traditional == null ? '—' : `${m(o.margin_traditional)}${pct(o.margin_traditional_pct)}`}</td>)}</tr>
            <tr className="destacada"><td>{t('abc.cmp.marginAbc')}</td>{orders.map((o) => <td key={o.code} className={`num ${o.verdict === 'under' ? 'resalta' : ''}`}>{o.margin_abc == null ? '—' : `${m(o.margin_abc)}${pct(o.margin_abc_pct)}`}</td>)}</tr>
          </tbody>
        </table>
      </div>
      <p className="nota-fuente">ⓘ {t('abc.cmpNote')}</p>
    </section>
  )
}

// Barras emparejadas por pedido: tradicional (gris) frente a ABC (color principal). El pedido subcosteado lleva una
// banda de fondo y la palabra «subcosteado»: el color nunca va solo. Cada barra dice su importe; el título de cada
// grupo hace de ayuda al pasar el ratón.
const H = 260, PAD = { l: 8, r: 8, t: 40, b: 46 }
function PairedBars({ orders }) {
  const { t, language } = useI18n()
  const box = useRef(null)
  const [width, setWidth] = useState(640)
  useEffect(() => {
    const el = box.current
    if (!el || typeof ResizeObserver === 'undefined') return undefined
    const ro = new ResizeObserver(([e]) => setWidth(Math.max(280, Math.round(e.contentRect.width))))
    ro.observe(el)
    return () => ro.disconnect()
  }, [])
  const W = Math.min(width, 760)
  const max = pairedScale(orders) * 1.08
  const y = (v) => PAD.t + ((max - v) * (H - PAD.t - PAD.b)) / max
  const slot = (W - PAD.l - PAD.r) / Math.max(orders.length, 1)
  const bw = Math.min(56, slot * 0.3)
  const short = W < 520
  const locale = language === 'en' ? 'en-GB' : 'es-ES'
  const amount = (v) => (short && v >= 1000 ? `${(v / 1000).toLocaleString(locale, { maximumFractionDigits: 2 })} ${t('kpi.thousand')}` : money(v, language))
  const summary = t('abc.chart.summary') + ' ' + orders.map((o) => `${o.code}: ${money(o.overhead_traditional, language)} → ${money(o.overhead_abc, language)} (${t(`abc.verdict.${o.verdict}`)})`).join('; ')
  return (
    <figure className="barras-emparejadas" ref={box}>
      <div className="leyenda-barras" aria-hidden="true">
        <span><i className="muestra tradicional" />{t('abc.chart.traditional')}</span>
        <span><i className="muestra abc" />{t('abc.chart.abc')}</span>
      </div>
      <svg viewBox={`0 0 ${W} ${H}`} width={W} height={H} role="img" aria-label={summary}>
        <line className="cero" x1={PAD.l} x2={W - PAD.r} y1={y(0)} y2={y(0)} />
        {orders.map((o, i) => {
          const cx = PAD.l + slot * i + slot / 2
          const tv = Number(o.overhead_traditional) || 0, av = Number(o.overhead_abc) || 0
          const under = o.verdict === 'under'
          return (
            <g key={o.code} className={`par ${under ? 'subcosteado' : ''}`}>
              <title>{`${o.code} · ${t('abc.chart.traditional')} ${money(tv, language)} · ${t('abc.chart.abc')} ${money(av, language)} · ${t(`abc.verdict.${o.verdict}`)}`}</title>
              {under && <rect className="banda" x={cx - slot / 2 + 4} y={4} width={slot - 8} height={H - 8} rx="6" />}
              {under && <text className="marca" x={cx} y={20} textAnchor="middle">▲ {t('abc.verdict.under')}</text>}
              <rect className="barra tradicional" x={cx - bw - 1} y={y(tv)} width={bw} height={Math.max(y(0) - y(tv), 1.5)} rx="3" />
              <rect className="barra abc" x={cx + 1} y={y(av)} width={bw} height={Math.max(y(0) - y(av), 1.5)} rx="3" />
              {/* en pantallas estrechas los importes no caben centrados: cada uno se abre hacia su lado */}
              <text className="valor" x={short ? cx - 3 : cx - bw / 2 - 1} y={y(tv) - 6} textAnchor={short ? 'end' : 'middle'}>{amount(tv)}</text>
              <text className="valor" x={short ? cx + 3 : cx + bw / 2 + 1} y={y(av) - 6} textAnchor={short ? 'start' : 'middle'}>{amount(av)}</text>
              <text className="etiqueta" x={cx} y={H - 24} textAnchor="middle">{o.code}</text>
              <text className="etiqueta suave" x={cx} y={H - 8} textAnchor="middle">{descOf(o, language)}</text>
            </g>
          )
        })}
      </svg>
      <figcaption className="ayuda">{t('abc.chart.caption')}</figcaption>
    </figure>
  )
}

// La capacidad no usada, actividad por actividad (barras horizontales sobre el coste de la actividad)
function Unused({ data }) {
  const { t, language } = useI18n()
  const m = (v) => money(v, language)
  const acts = data.activities ?? []
  const tt = data.totals ?? {}
  return (
    <section className="tarjeta ancho">
      <h3>{t('abc.unTitle')}</h3>
      <p className="ayuda">{t('abc.unIntro')}</p>
      <ul className="capacidad-abc">
        {acts.map((a) => {
          const used = Number(a.cost) > 0 ? (Number(a.assigned) / Number(a.cost)) * 100 : 0
          return (
            <li key={a.code}>
              <div className="fila-capacidad"><span>{nameOf(a, language)}</span>
                <span className="num"><strong>{m(a.unused)}</strong> <small className="ayuda">{Number(a.unused) > 0
                  ? t('abc.unQty').replace('{q}', quantity(a.idle_qty, language)).replace('{d}', driverOf(a, language)).replace('{r}', unitMoney(a.rate, language, 2))
                  : t('abc.unNone')}</small></span></div>
              <div className="barra-capacidad" role="img" aria-label={t('abc.unAria').replace('{a}', nameOf(a, language)).replace('{u}', percent(used, language)).replace('{n}', m(a.unused))}>
                <span className="usada" style={{ width: `${used}%` }} /><span className="no-usada" style={{ width: `${100 - used}%` }} />
              </div>
            </li>)
        })}
      </ul>
      <p className="leccion">{t('abc.unLesson').replace('{a}', m(tt.unused)).replace('{t}', m(tt.idle_traditional))}</p>
    </section>
  )
}

// §2.7 · Conciliación de los dos métodos y el resultado (sin asientos)
function Reconciliation({ data }) {
  const { t, language } = useI18n()
  const m = (v) => money(v, language)
  const r = data.reconciliation ?? {}
  const tr = r.traditional ?? {}, ab = r.abc ?? {}
  const acc = data.accounting ?? {}
  return (
    <section className="tarjeta ancho">
      <h3>{t('abc.recTitle')}</h3>
      <p className="ayuda">{t('abc.recIntro')}</p>
      <div className="dos-columnas">
        <table className="tabla-costes tabla-cuadre">
          <caption>{t('abc.rec.traditional')}</caption>
          <tbody>
            <tr><td>{t('abc.rec.sold')}</td><td className="num">{m(tr.sold)}</td></tr>
            {Number(tr.finished) !== 0 && <tr><td>+ {t('abc.rec.finished')}</td><td className="num">{m(tr.finished)}</td></tr>}
            <tr><td>+ {t('abc.rec.idle')}</td><td className="num">{m(tr.idle)}</td></tr>
            <tr><td>+ {t('abc.rec.remainder')}</td><td className="num">{m(tr.remainder)}</td></tr>
            <tr><td>+ {t('abc.rec.wip')}</td><td className="num">{m(tr.wip)}</td></tr>
            <tr className="total"><td>=</td><td className="num">{m(tr.total)}</td></tr>
          </tbody>
        </table>
        <table className="tabla-costes tabla-cuadre">
          <caption>{t('abc.rec.abc')}</caption>
          <tbody>
            <tr><td>{t('abc.rec.sold')}</td><td className="num">{m(ab.sold)}</td></tr>
            {Number(ab.finished) !== 0 && <tr><td>+ {t('abc.rec.finished')}</td><td className="num">{m(ab.finished)}</td></tr>}
            <tr><td>+ {t('abc.rec.unused')}</td><td className="num">{m(ab.unused)}</td></tr>
            <tr><td>+ {t('abc.rec.wip')}</td><td className="num">{m(ab.wip)}</td></tr>
            <tr className="total"><td>=</td><td className="num">{m(ab.total)}</td></tr>
          </tbody>
        </table>
      </div>
      <p className={`cuadre ${r.equal ? 'ok' : 'descuadre'}`} role="status">
        {r.equal ? <>✓ {t('abc.recOk').replace('{a}', m(tr.total))}</> : <>✕ {t('abc.recOff')}</>}</p>
      <p className="leccion">{t('abc.resultLesson').replace('{r}', m(acc.result)).replace('{w}', m(acc.wip_booked))
        .replace('{x}', m(acc.wip_abc)).replace('{b}', m(acc.abc_result))}</p>
      <p className="nota-fuente">ⓘ {t('abc.normNote')}</p>
    </section>
  )
}

// Cambiar el reparto de los indirectos entre actividades y los consumos (análisis: no toca la contabilidad)
function Editor({ company, year, month, data, refresh }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [acts, setActs] = useState((data.activities ?? []).map((a) => ({ code: a.code, name: a.name, name_en: a.name_en ?? '', driver: a.driver,
    driver_en: a.driver_en ?? '', cost: String(a.cost), normal: String(a.normal) })))
  const orders = data.orders ?? []
  const [use, setUse] = useState(Object.fromEntries(orders.map((o) => [o.code,
    Object.fromEntries((data.activities ?? []).map((a) => [a.code, String(o.activities?.[a.code]?.qty ?? 0)]))])))
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  const m = (v) => money(v, language)
  const total = acts.reduce((s, a) => s + (num(a.cost) || 0), 0)
  const real = Number(data.totals?.real_overhead) || 0
  const change = (i, k) => (e) => setActs((r) => r.map((x, j) => (j === i ? { ...x, [k]: e.target.value } : x)))
  const changeUse = (o, a) => (e) => setUse((u) => ({ ...u, [o]: { ...u[o], [a]: e.target.value } }))

  async function save() {
    setBusy(true)
    const { error } = await supabase.rpc('save_abc_activities', { p: { company_id: company.id, year, month,
      activities: acts.map((a) => ({ ...a, cost: num(a.cost), normal: num(a.normal) })) } })
    if (error) { setBusy(false); setConfirming(false); return notice.error(error, { company }) }
    for (const o of orders) {
      const lines = acts.filter((a) => a.code).map((a) => ({ activity: a.code.toUpperCase(), qty: num(use[o.code]?.[a.code] ?? 0) || 0 }))
      const { error: e } = await supabase.rpc('save_abc_usage', { p: { company_id: company.id, year, month, order: o.code, lines } })
      if (e) { setBusy(false); setConfirming(false); return notice.error(e, { company }) }
    }
    setBusy(false); setConfirming(false)
    notice.success({ title: t('abc.saved'), lines: [t('abc.savedHelp')] })
    refresh()
  }

  return (
    <section className="tarjeta ancho">
      <h3>{t('abc.editTitle')}</h3>
      <p className="ayuda">{t('abc.editIntro')}</p>
      <div className="tabla-ancha">
        <table className="tabla-costes tabla-abc-editar">
          <thead><tr><th>{t('abc.col.code')}</th><th>{t('abc.col.activity')}</th><th>{t('abc.col.driver')}</th><th className="num">{t('abc.col.cost')}</th>
            <th className="num">{t('abc.col.normal')}</th>{orders.map((o) => <th key={o.code} className="num"><span className="codigo">{o.code}</span></th>)}<th /></tr></thead>
          <tbody>
            {acts.map((a, i) => (
              <tr key={i}>
                <td><input value={a.code} size={9} aria-label={t('abc.col.code')} onChange={change(i, 'code')} /></td>
                <td><input value={a.name} aria-label={t('abc.col.activity')} onChange={change(i, 'name')} /></td>
                <td><input value={a.driver} aria-label={t('abc.col.driver')} onChange={change(i, 'driver')} /></td>
                <td className="num"><input inputMode="decimal" size={8} value={a.cost} aria-label={t('abc.col.cost')} onChange={change(i, 'cost')} /></td>
                <td className="num"><input inputMode="decimal" size={5} value={a.normal} aria-label={t('abc.col.normal')} onChange={change(i, 'normal')} /></td>
                {orders.map((o) => <td key={o.code} className="num"><input inputMode="decimal" size={5} aria-label={`${o.code} · ${a.driver}`}
                  value={use[o.code]?.[a.code] ?? '0'} onChange={changeUse(o.code, a.code)} /></td>)}
                <td><button type="button" className="secundario" aria-label={t('abc.removeActivity')} onClick={() => setActs((x) => x.filter((_, j) => j !== i))}>✕</button></td>
              </tr>))}
          </tbody>
        </table>
      </div>
      <p className={`cuadre ${Math.round(total * 100) === Math.round(real * 100) ? 'ok' : 'descuadre'}`} role="status">
        {Math.round(total * 100) === Math.round(real * 100) ? '✓' : '✕'} {t('abc.editCheck').replace('{a}', m(total)).replace('{r}', m(real))}</p>
      <div className="fila">
        <button type="button" className="secundario" onClick={() => setActs((x) => [...x, { code: '', name: '', name_en: '', driver: '', driver_en: '', cost: '', normal: '' }])}>+ {t('abc.addActivity')}</button>
        {!confirming && <button type="button" disabled={busy} onClick={() => setConfirming(true)}>{t('abc.save')}</button>}
      </div>
      {confirming && (
        <div className="anular">
          <p>{t('abc.confirm').replace('{m}', monthLabel(year, month, language))}</p>
          <div className="fila">
            <button type="button" className="secundario" onClick={() => setConfirming(false)}>{t('cancel')}</button>
            <button type="button" disabled={busy} onClick={save}>{t('abc.save')}</button>
          </div>
        </div>)}
    </section>
  )
}
