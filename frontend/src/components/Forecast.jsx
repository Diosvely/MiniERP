import { useCallback, useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { useNotice } from '../notice'
import { money, shortDate } from '../format'
import { nameOf, quantity, unitMoney } from '../costs'
import { FORECAST_ROWS, KINDS, kindShares } from '../forecast'
import ForecastBar from './ForecastBar'
import ForecastAccuracy from './ForecastAccuracy'
import ForecastScenarios from './ForecastScenarios'
import ErrorBox from './ErrorBox'
import Loading from './Loading'

// v0.86.0 · PRONÓSTICO I · PREVISIÓN DE GESTIÓN DEL CIERRE DE MES (ADR 0097): «hoy es 15 de mayo: ¿cómo cerraré el
// mes?». Lo calcula erp.forecast_month (0125): lo real hasta la fecha de corte (por devengo), lo comprometido (pedidos
// confirmados, nómina en borrador, amortización, contratos, finiquitos) y lo estimado (el ritmo de ventas del mes), frente
// al presupuesto. Cada importe dice de qué tipo es (color y texto) y se puede abrir para ver de dónde sale
// (erp.forecast_zoom). «Guardar foto» guarda la previsión con sus líneas (erp.save_forecast), con un diálogo antes.
// No crea asientos ni es una PyG: es una previsión de gestión.
// v0.87.0 · PRONÓSTICO II (ADR 0098): tres pestañas. «Previsión» (la de la v0.86), «¿Acertó?» (la foto frente al cierre
// real, erp.forecast_accuracy_calc) y «Escenarios» (optimista, base y pesimista, erp.forecast_scenarios).
const dbMissing = (e) => e && ['PGRST202', '42883', 'PGRST205', '42P01'].includes(e.code)
const TABS = ['now', 'accuracy', 'scenarios']

export default function Forecast({ company, readOnly }) {
  const { t } = useI18n()
  const [tab, setTab] = useState('now')
  return (
    <>
      <div className="pestanas pestanas-presupuesto" role="tablist" aria-label={t('pron.tabsLabel')}>
        {TABS.map((k) => (
          <button key={k} type="button" role="tab" aria-selected={tab === k} className={tab === k ? 'activa' : ''} onClick={() => setTab(k)}>
            {t(`pron.tab.${k}`)}
          </button>))}
      </div>
      {tab === 'now' && <ForecastNow company={company} readOnly={readOnly} />}
      {tab === 'accuracy' && <ForecastAccuracy company={company} readOnly={readOnly} />}
      {tab === 'scenarios' && <ForecastScenarios company={company} readOnly={readOnly} />}
    </>
  )
}

function ForecastNow({ company, readOnly }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [cutoff, setCutoff] = useState(null)
  const [snapshots, setSnapshots] = useState(null)
  const [data, setData] = useState(null)
  const [error, setError] = useState('')
  const [zoom, setZoom] = useState(null)          // { section, kind, product, label }
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  const [reload, setReload] = useState(0)
  const canWrite = !readOnly && ['admin', 'accountant'].includes(company.my_role)

  useEffect(() => {
    let alive = true
    supabase.rpc('forecast_snapshots', { p_company: company.id }).then(({ data: d, error: e }) => {
      if (!alive) return
      if (e) return setError(dbMissing(e) ? 'dbMissing12' : e.message)
      setSnapshots(d.snapshots ?? [])
      setCutoff((c) => c ?? d.default_cutoff)
    })
    return () => { alive = false }
  }, [company.id, reload])

  useEffect(() => {
    if (!cutoff) return
    let alive = true
    supabase.rpc('forecast_month', { p_company: company.id, p_cutoff: cutoff }).then(({ data: d, error: e }) => {
      if (!alive) return
      if (e) return setError(dbMissing(e) ? 'dbMissing12' : e.message)
      setError(''); setData(d)
    })
    return () => { alive = false }
  }, [company.id, cutoff])

  const save = useCallback(async () => {
    setBusy(true)
    const res = await supabase.rpc('save_forecast', { p: { company_id: company.id, cutoff_date: cutoff } })
    setBusy(false); setConfirming(false)
    if (res.error) return notice.error(res.error, { company })
    setReload((n) => n + 1)
    notice.success({ title: t('pron.saved'), lines: [t('pron.savedHelp').replace('{d}', shortDate(cutoff)).replace('{n}', res.data.lines)] })
  }, [company, cutoff, notice, t])

  const title = <h2>{t('pron.title')}</h2>
  if (error) return <section className="tarjeta">{title}{error === 'dbMissing12' ? <p>{t('pron.dbMissing')}</p> : <ErrorBox error={error} company={company} />}</section>
  if (!data || data.cutoff_date !== cutoff) return <section className="tarjeta">{title}<Loading /></section>

  const m = (v) => money(v, language)
  const q = (v) => quantity(v, language)
  const rows = data.rows
  const monthName = new Date(Date.UTC(data.year, data.month - 1, 1)).toLocaleDateString(language === 'en' ? 'en-GB' : 'es-ES', { month: 'long', timeZone: 'UTC' })
  const dayMonth = new Date(`${cutoff}T00:00:00Z`).toLocaleDateString(language === 'en' ? 'en-GB' : 'es-ES', { day: 'numeric', month: 'long', timeZone: 'UTC' })
  const vb = data.vs_budget
  const shares = kindShares(rows.sales)
  const empty = Number(rows.sales.total) === 0 && Number(rows.fixed.total) === 0
  const open = (section, kind, product = null, label = '') => setZoom((z) => (z && z.section === section && z.kind === kind && z.product === product ? null : { section, kind, product, label }))

  // Un importe de la tabla: un botón que abre su origen, con el color y el nombre de su tipo
  const amount = (key, kind) => {
    const v = Number(rows[key]?.[kind] ?? 0)
    const zoomable = !['margin', 'result'].includes(key) && v !== 0
    const text = m(v)
    const active = zoom && zoom.section === key && zoom.kind === kind && !zoom.product
    if (!zoomable) return <span className={`importe-tipo ${kind}`}>{v === 0 && kind !== 'actual' && !['margin', 'result'].includes(key) ? '—' : text}</span>
    return (
      <button type="button" className={`importe-tipo ${kind}${active ? ' activo' : ''}`} aria-expanded={!!active}
        title={t('pron.zoomTitle').replace('{k}', t(`pron.kind.${kind}`))}
        onClick={() => open(key, kind, null, `${t(`pron.row.${key}`)} · ${t(`pron.kind.${kind}`)}`)}>
        {text}<span className="sr-solo"> ({t(`pron.kind.${kind}`)})</span>
      </button>)
  }

  return (
    <>
      <section className="tarjeta prevision">
        <div className="escandallo-cabecera">
          <div>
            {title}
            <p className="ayuda">{t('pron.question').replace('{d}', dayMonth)}</p>
          </div>
          <div className="fila">
            <label>{t('pron.cutoff')}<input type="date" value={cutoff} onChange={(e) => { if (e.target.value) { setZoom(null); setCutoff(e.target.value) } }} /></label>
            <span className="insignia solo-analisis">{t('pron.badge')}</span>
          </div>
        </div>
        <p className="ayuda">{t('pron.intro').replace('{e}', data.days.elapsed).replace('{l}', data.days.left).replace('{t}', data.days.total)}</p>

        {empty ? <p>{t('pron.empty').replace('{m}', monthName)}</p> : (
          <>
            <div className="kpis-margen kpis-tres">
              <div className="destacado"><span>{t('pron.kpiResult').replace('{m}', monthName)}</span><strong>{m(rows.result.total)} €</strong>
                {data.has_budget && <small>{t('pron.kpiVsBudget').replace('{b}', m(rows.result.budget)).replace('{d}', m(vb.total))}</small>}</div>
              <div><span>{t('pron.kpiBoxes')}</span><strong>{q(data.boxes.total)}</strong>
                {data.boxes.budget != null && <small>{t('pron.kpiBoxesBudget').replace('{b}', q(data.boxes.budget))}</small>}</div>
              <div><span>{t('pron.kpiEstimated')}</span><strong>{m(rows.sales.estimated)} €</strong>
                <small>{t('pron.kpiEstimatedHelp').replace('{p}', String(data.estimated_share).replace('.', language === 'en' ? '.' : ','))}</small></div>
            </div>

            <ul className="tipos-prevision" aria-label={t('pron.kindsTitle')}>
              {KINDS.map((k, i) => (
                <li key={k} className={k}><span className="muestra" /><strong>{t(`pron.kind.${k}`)}</strong> {t(`pron.kindHelp.${k}`)}
                  <small className="ayuda bloque">{t('pron.salesShare').replace('{p}', String(shares[i]).replace('.', language === 'en' ? '.' : ','))}</small></li>))}
            </ul>

            <div className="tabla-ancha">
              <table className="tabla-costes tabla-prevision">
                <caption className="sr-solo">{t('pron.tableCaption').replace('{m}', monthName)}</caption>
                <thead>
                  <tr><th>{t('pron.concept')}</th>
                    {KINDS.map((k) => <th key={k} className={`num col-${k}`}><span className={`chip-tipo ${k}`}>{t(`pron.kind.${k}`)}</span></th>)}
                    <th className="num destacada">{t('pron.colForecast')}</th>
                    <th className="num">{t('pron.colBudget')}</th></tr>
                </thead>
                <tbody>
                  {FORECAST_ROWS.map(([key, sign]) => (
                    <tr key={key} className={key === 'result' ? 'total' : key === 'margin' ? 'subtotal' : ''}>
                      <td>{sign < 0 ? '− ' : key === 'margin' || key === 'result' ? '= ' : ''}{t(`pron.row.${key}`)}
                        {key === 'fixed' && <small className="ayuda bloque">{t('pron.fixedHelp').replace('{e}', data.days.elapsed).replace('{t}', data.days.total)}</small>}
                        {key === 'selling_variable' && Number(rows.selling_variable.total) === 0 && <small className="ayuda bloque">{t('pron.sellingNone')}</small>}</td>
                      {KINDS.map((k) => <td key={k} className={`num col-${k}`}>{amount(key, k)}</td>)}
                      <td className="num destacada"><strong>{m(rows[key].total)}</strong></td>
                      <td className="num">{rows[key].budget == null ? '—' : m(rows[key].budget)}</td>
                    </tr>))}
                </tbody>
              </table>
            </div>
            <p className="ayuda">{t('pron.tableHelp')}</p>
            <p className="aviso-suave">{t('pron.notPyg')}</p>
          </>)}
      </section>

      {zoom && !empty && <ForecastZoom company={company} cutoff={cutoff} zoom={zoom} data={data} onClose={() => setZoom(null)} />}

      {!empty && (
        <section className="tarjeta">
          <h2>{t('pron.bar.title')}</h2>
          <ForecastBar result={rows.result} />
          <p className="ayuda">{t('pron.bar.help')}</p>
        </section>)}

      {!empty && data.has_budget && (
        <section className="tarjeta explicacion-prevision">
          <h2>{t('pron.why.title')}</h2>
          <p className="gancho">{Number(vb.total) < 0
            ? t('pron.why.below').replace('{d}', dayMonth).replace('{m}', monthName).replace('{x}', m(-vb.total))
            : t('pron.why.above').replace('{d}', dayMonth).replace('{m}', monthName).replace('{x}', m(vb.total))}</p>
          <div className="tabla-ancha">
            <table className="tabla-costes compacta">
              <thead><tr><th>{t('pron.why.cause')}</th><th className="num">{t('pron.why.amount')}</th></tr></thead>
              <tbody>
                <tr><td>{t('pron.why.margin').replace('{n}', q(data.boxes.total)).replace('{b}', q(data.boxes.budget))}
                  <small className="ayuda bloque">{t('pron.why.marginDetail').replace('{v}', m(vb.volume)).replace('{x}', m(vb.mix)).replace('{p}', m(vb.price)).replace('{s}', m(vb.selling))}</small></td>
                  <td className="num">{m(vb.margin)}</td></tr>
                <tr><td>{t('pron.why.fixed')}</td><td className="num">{m(vb.fixed)}</td></tr>
                {Number(vb.extraordinary) !== 0 && <tr><td>{t('pron.why.extraordinary')}
                  <small className="ayuda bloque">{[...new Set(data.lines.filter((l) => l.section === 'extraordinary').map((l) => l.employee))].join(', ')}</small></td>
                  <td className="num">{m(vb.extraordinary)}</td></tr>}
                <tr className="total"><td>{t('pron.why.total')}</td><td className="num"><strong>{m(vb.total)}</strong></td></tr>
              </tbody>
            </table>
          </div>
          <p className="formula">{t('pron.why.check').replace('{f}', m(rows.result.total)).replace('{b}', m(rows.result.budget)).replace('{d}', m(vb.total))} ✓</p>
          <p className="ayuda">{t('pron.why.noCostVariances')}</p>
        </section>)}

      {!empty && (
        <section className="tarjeta">
          <h2>{t('pron.products.title')}</h2>
          <div className="tabla-ancha">
            <table className="tabla-costes compacta">
              <thead><tr><th>{t('cost.col.product')}</th>
                <th className="num">{t('pron.kind.actual')}</th><th className="num">{t('pron.products.pace')}</th>
                <th className="num">{t('pron.kind.committed')}</th><th className="num">{t('pron.kind.estimated')}</th>
                <th className="num">{t('pron.products.total')}</th><th className="num">{t('pron.products.vc')}</th></tr></thead>
              <tbody>
                {data.products.map((x) => (
                  <tr key={x.product}>
                    <td><span className="codigo">{x.product}</span> {nameOf(x, language)}</td>
                    <td className="num">{q(x.actual_boxes)}</td><td className="num">{q(x.pace_boxes)}</td>
                    <td className="num">{q(x.committed_boxes)}</td>
                    <td className="num"><button type="button" className="importe-tipo estimated" onClick={() => open('sales', 'estimated', x.product, `${t('pron.row.sales')} · ${nameOf(x, language)} · ${t('pron.kind.estimated')}`)}>{q(x.estimated_boxes)}</button></td>
                    <td className="num"><strong>{q(x.total_boxes)}</strong></td>
                    <td className="num">{unitMoney(x.variable_cost, language, 4)}</td>
                  </tr>))}
              </tbody>
            </table>
          </div>
          <p className="ayuda">{t('pron.products.help').replace('{e}', data.days.elapsed).replace('{l}', data.days.left)}</p>
        </section>)}

      <section className="tarjeta">
        <h2>{t('pron.snap.title')}</h2>
        <p className="ayuda">{t('pron.snap.help')}</p>
        {canWrite && !confirming && !empty && <button type="button" onClick={() => setConfirming(true)}>{t('pron.snap.save')}</button>}
        {confirming && (
          <div className="anular">
            <p>{t('pron.snap.confirm').replace('{d}', shortDate(cutoff)).replace('{r}', m(rows.result.total))}</p>
            <div className="fila">
              <button type="button" className="secundario" onClick={() => setConfirming(false)}>{t('cancel')}</button>
              <button type="button" disabled={busy} onClick={save}>{t('pron.snap.do')}</button>
            </div>
          </div>)}
        {snapshots && snapshots.length > 0 ? (
          <div className="tabla-ancha">
            <table className="tabla-costes compacta">
              <thead><tr><th>{t('pron.snap.cutoff')}</th><th className="num">{t('pron.snap.result')}</th><th className="num">{t('pron.colBudget')}</th>
                <th className="num">{t('pron.snap.lines')}</th><th>{t('pron.snap.saved')}</th></tr></thead>
              <tbody>
                {snapshots.map((s) => (
                  <tr key={s.id}>
                    <td>{shortDate(s.cutoff_date)}{s.scenario && s.scenario !== 'base' && <small className="ayuda"> · {t(`pron.acc.scenario.${s.scenario}`)}</small>}</td><td className="num">{m(s.result)}</td>
                    <td className="num">{s.budget_result == null ? '—' : m(s.budget_result)}</td><td className="num">{s.lines}</td>
                    <td>{new Date(s.created_at).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { dateStyle: 'short', timeStyle: 'short' })}</td>
                  </tr>))}
              </tbody>
            </table>
          </div>) : <p className="ayuda">{t('pron.snap.none')}</p>}
      </section>
    </>
  )
}

// El zoom de un importe: de dónde sale (facturas, pedidos, ritmo, nómina en borrador, amortización, contratos, finiquito)
function ForecastZoom({ company, cutoff, zoom, data, onClose }) {
  const { t, language } = useI18n()
  const [res, setRes] = useState(null)
  const [error, setError] = useState('')
  const m = (v) => money(v, language)
  const q = (v) => quantity(v, language)
  const variable = zoom.section === 'variable'
  const sum = (list, k) => Math.round(list.reduce((a, x) => a + Number(x[k] ?? 0), 0) * 100) / 100
  const vcOf = (code) => Number(data.products.find((x) => x.product === code)?.variable_cost ?? 0)

  const key = `${cutoff}|${zoom.section}|${zoom.kind}|${zoom.product ?? ''}`
  useEffect(() => {
    let alive = true
    supabase.rpc('forecast_zoom', { p: { company_id: company.id, cutoff_date: cutoff, section: zoom.section, kind: zoom.kind, product: zoom.product } })
      .then(({ data: d, error: e }) => {
        if (!alive) return
        if (e) return setError(e.message)
        setError(''); setRes({ key, ...d })
      })
    return () => { alive = false }
  }, [company.id, cutoff, zoom, key])

  let body = <Loading />
  if (error) body = <ErrorBox error={error} company={company} />
  else if (res && res.key === key) {
    const items = res.items
    if (zoom.section === 'fixed') {
      const share = `${data.days.elapsed}/${data.days.total}`
      const fixedLines = data.lines.filter((l) => l.section === 'fixed' && l.kind === zoom.kind)
      const part = (v) => (zoom.kind === 'actual' ? Math.round(Number(v) * data.days.elapsed / data.days.total * 100) / 100 : null)
      body = (
        <>
          <p className="formula">{zoom.kind === 'actual' ? t('pron.zoom.accrued').replace('{s}', share) : t('pron.zoom.rest').replace('{s}', share)}</p>
          <h4>{t('pron.zoom.payroll')}</h4>
          <div className="tabla-ancha"><table className="tabla-costes compacta">
            <thead><tr><th>{t('pron.zoom.employee')}</th><th className="num">{t('pron.zoom.gross')}</th><th className="num">{t('pron.zoom.ss')}</th><th className="num">{t('pron.zoom.cost')}</th></tr></thead>
            <tbody>
              {items.payroll.employees.map((x) => (
                <tr key={x.code}><td>{x.name}{x.leaving && <small className="ayuda"> · {t('pron.zoom.leaving')}</small>}</td>
                  <td className="num">{m(Number(x.salary) + Number(x.extra_accrual))}</td><td className="num">{m(x.ss_employer)}</td><td className="num">{m(x.employer_cost)}</td></tr>))}
              <tr className="total"><td>{t('pron.zoom.payrollTotal')}</td><td className="num">{m(items.payroll.gross)}</td><td className="num">{m(items.payroll.ss_employer)}</td>
                <td className="num"><strong>{m(items.payroll.employer_cost)}</strong></td></tr>
            </tbody>
          </table></div>
          <p className="ayuda">{t('pron.zoom.payrollHelp')}</p>
          <h4>{t('pron.zoom.assets')}</h4>
          <div className="tabla-ancha"><table className="tabla-costes compacta">
            <thead><tr><th>{t('pron.zoom.asset')}</th><th>{t('pron.zoom.account')}</th><th className="num">{t('pron.zoom.month')}</th></tr></thead>
            <tbody>{items.assets.map((x) => <tr key={x.code}><td>{x.name}</td><td>{x.account}</td><td className="num">{m(x.amount)}</td></tr>)}</tbody>
          </table></div>
          <h4>{t('pron.zoom.contracts')}</h4>
          <div className="tabla-ancha"><table className="tabla-costes compacta">
            <thead><tr><th>{t('pron.concept')}</th><th>{t('pron.zoom.account')}</th><th className="num">{t('pron.zoom.month')}</th></tr></thead>
            <tbody>{items.contracts.map((x) => <tr key={x.concept}><td>{language === 'en' ? x.concept_en || x.concept : x.concept}</td><td>{x.account}</td><td className="num">{m(x.amount)}</td></tr>)}</tbody>
          </table></div>
          <h4>{t('pron.zoom.lines')}</h4>
          <div className="tabla-ancha"><table className="tabla-costes compacta">
            <thead><tr><th>{t('pron.concept')}</th><th>{t('pron.zoom.account')}</th><th className="num">{t('pron.zoom.month')}</th>
              <th className="num">{t(`pron.kind.${zoom.kind}`)}</th></tr></thead>
            <tbody>
              {fixedLines.map((l, i) => (
                <tr key={i}><td>{l.concept}{part(l.month_amount) != null && part(l.month_amount) !== Number(l.amount) && <small className="ayuda"> · {t('pron.zoom.rounding')}</small>}</td>
                  <td>{l.account}</td><td className="num">{m(l.month_amount)}</td><td className="num">{m(l.amount)}</td></tr>))}
              <tr className="total"><td colSpan={2}>{t('pron.why.total')}</td><td className="num">{m(sum(fixedLines, 'month_amount'))}</td>
                <td className="num"><strong>{m(sum(fixedLines, 'amount'))}</strong></td></tr>
            </tbody>
          </table></div>
        </>)
    } else if (zoom.section === 'extraordinary' || zoom.section === 'selling_variable') {
      body = (
        <ul className="lineas-zoom">
          {items.filter((l) => l.kind === zoom.kind).map((l, i) => (
            <li key={i}>{l.concept} <span className="ayuda">({l.account}{l.date ? ` · ${shortDate(l.date)}` : ''})</span>: <strong>{m(l.amount)}</strong></li>))}
          {zoom.section === 'extraordinary' && <li className="ayuda">{t('pron.zoom.terminationHelp')}</li>}
        </ul>)
    } else if (zoom.kind === 'estimated') {
      body = (
        <ul className="lineas-zoom">
          {items.map((x) => (
            <li key={x.product}><strong>{x.product} · {x.name}</strong>: {t('pron.zoom.pace')
              .replace('{a}', q(x.actual_boxes)).replace('{e}', x.elapsed).replace('{l}', x.left).replace('{p}', q(x.pace_boxes))
              .replace('{c}', q(x.committed_boxes)).replace('{x}', q(x.estimated_boxes))}
              {' '}{variable
                ? t('pron.zoom.paceCost').replace('{x}', q(x.estimated_boxes)).replace('{v}', unitMoney(x.variable_cost, language, 4)).replace('{r}', m(Number(x.estimated_boxes) * Number(x.variable_cost)))
                : t('pron.zoom.paceSales').replace('{x}', q(x.estimated_boxes)).replace('{v}', unitMoney(x.price, language, 2)).replace('{r}', m(x.amount))}</li>))}
        </ul>)
    } else {
      const orders = zoom.kind === 'committed'
      body = (
        <div className="tabla-ancha"><table className="tabla-costes compacta">
          <thead><tr><th>{orders ? t('pron.zoom.delivery') : t('pron.zoom.date')}</th><th>{orders ? t('pron.zoom.order') : t('pron.zoom.invoice')}</th>
            <th>{t('pron.zoom.customer')}</th><th>{t('cost.col.product')}</th><th className="num">{t('pron.zoom.boxes')}</th>
            <th className="num">{variable ? t('pron.products.vc') : t('pron.zoom.amount')}</th>{variable && <th className="num">{t('pron.zoom.stdCost')}</th>}</tr></thead>
          <tbody>
            {items.map((x, i) => (
              <tr key={i}><td>{shortDate(x.date)}</td><td>{x.document}</td><td>{x.partner}</td><td><span className="codigo">{x.product}</span></td>
                <td className="num">{q(x.boxes)}</td>
                {variable ? <><td className="num">{unitMoney(vcOf(x.product), language, 4)}</td><td className="num">{m(Math.round(Number(x.boxes) * vcOf(x.product) * 100) / 100)}</td></>
                  : <td className="num">{m(x.amount)}</td>}</tr>))}
            <tr className="total"><td colSpan={4}>{t('pron.why.total')}</td><td className="num">{q(sum(items, 'boxes'))}</td>
              {variable ? <><td /><td className="num"><strong>{m(items.reduce((a, x) => a + Math.round(Number(x.boxes) * vcOf(x.product) * 100) / 100, 0))}</strong></td></>
                : <td className="num"><strong>{m(sum(items, 'amount'))}</strong></td>}</tr>
          </tbody>
        </table></div>)
    }
  }

  return (
    <section className="tarjeta zoom-nivel ancho zoom-prevision" aria-live="polite">
      <div className="escandallo-cabecera">
        <h3>{t('pron.zoom.title').replace('{w}', zoom.label)}</h3>
        <button type="button" className="secundario" onClick={onClose}>{t('pron.zoom.close')}</button>
      </div>
      {body}
    </section>)
}
