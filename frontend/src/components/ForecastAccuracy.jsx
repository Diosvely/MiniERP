import { useCallback, useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { useNotice } from '../notice'
import { money, shortDate } from '../format'
import { nameOf, quantity } from '../costs'
import { dbMissing, errorBars, isSlight } from '../forecastAccuracy'
import ErrorBox from './ErrorBox'
import Loading from './Loading'

// v0.87.0 · PRONÓSTICO II · ¿ACERTÓ LA PREVISIÓN? (ADR 0098, AF-117). Se elige una foto guardada y se compara, tal como
// se guardó (sin recalcular), con el cierre real del mes en formato de gestión (erp.forecast_accuracy_calc, 0126): la
// tabla por partida, el reparto del error por tipo (real, comprometido, estimado, fijos) con una barra y el detalle del
// estimado por producto. «Guardar la medición» la deja en el historial (erp.measure_forecast), con un diálogo antes.
// Medir no cambia la foto ni crea asientos. Solo se mide una foto de un mes cerrado.
const ROWS = [['sales', 1], ['variable', -1], ['selling_variable', -1], ['margin', 0], ['fixed', -1], ['extraordinary', -1], ['result', 0]]
const KIND_ORDER = ['actual', 'committed', 'estimated', 'fixed']

export default function ForecastAccuracy({ company, readOnly }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [snapshots, setSnapshots] = useState(null)
  const [runId, setRunId] = useState(null)
  const [data, setData] = useState(null)
  const [error, setError] = useState('')
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  const [reload, setReload] = useState(0)
  const canWrite = !readOnly && ['admin', 'accountant'].includes(company.my_role)

  useEffect(() => {
    let alive = true
    supabase.rpc('forecast_snapshots', { p_company: company.id }).then(({ data: d, error: e }) => {
      if (!alive) return
      if (e) return setError(dbMissing(e) ? 'dbMissing' : e.message)
      const list = d.snapshots ?? []
      setSnapshots(list)
      // por defecto, la foto base más antigua de un mes cerrado (la del caso); si no hay, la más nueva
      const closed = list.filter((s) => s.month_state === 'closed')
      const pick = [...closed].reverse().find((s) => (s.scenario ?? 'base') === 'base') ?? closed[0] ?? list[0]
      setRunId((r) => (r && list.some((s) => s.id === r) ? r : pick?.id ?? null))
    })
    return () => { alive = false }
  }, [company.id, reload])

  const snap = snapshots?.find((s) => s.id === runId)
  const closed = snap?.month_state === 'closed'
  useEffect(() => {
    if (!runId || !closed) return
    let alive = true
    supabase.rpc('forecast_accuracy_calc', { p_run: runId }).then(({ data: d, error: e }) => {
      if (!alive) return
      if (e) return setError(dbMissing(e) ? 'dbMissing' : e.message)
      setError(''); setData(d)
    })
    return () => { alive = false }
  }, [runId, closed])

  const measure = useCallback(async () => {
    setBusy(true)
    const res = await supabase.rpc('measure_forecast', { p: { run_id: runId } })
    setBusy(false); setConfirming(false)
    if (res.error) return notice.error(res.error, { company })
    setReload((n) => n + 1)
    const m = (v) => money(v, language)
    notice.success({ title: t('pron.acc.measured'), lines: [res.data.new ? t('pron.acc.measuredHelp').replace('{e}', m(res.data.error)).replace('{p}', pct(res.data.error_pct, language)) : t('pron.acc.measuredSame')] })
  }, [company, runId, notice, t, language])

  const title = <h2>{t('pron.acc.title')}</h2>
  if (error) return <section className="tarjeta">{title}{error === 'dbMissing' ? <p>{t('pron.dbMissing')}</p> : <ErrorBox error={error} company={company} />}</section>
  if (!snapshots) return <section className="tarjeta">{title}<Loading /></section>

  const m = (v) => money(v, language)
  const signed = (v) => `${Number(v) > 0 ? '+' : ''}${m(v)}`
  const q = (v) => quantity(v, language)
  const snapLabel = (s) => t('pron.acc.snapLabel').replace('{d}', shortDate(s.cutoff_date))
    .replace('{s}', t(`pron.acc.scenario.${s.scenario ?? 'base'}`)).replace('{r}', m(s.result))

  const picker = (
    <section className="tarjeta prevision">
      <div className="escandallo-cabecera">
        <div>{title}<p className="ayuda">{t('pron.acc.intro')}</p></div>
        <div className="fila">
          {snapshots.length > 0 && (
            <label>{t('pron.acc.snapshot')}
              <select value={runId ?? ''} onChange={(e) => { setData(null); setConfirming(false); setRunId(e.target.value) }}>
                {snapshots.map((s) => <option key={s.id} value={s.id}>{snapLabel(s)}</option>)}
              </select>
            </label>)}
          <span className="insignia solo-analisis">{t('pron.badge')}</span>
        </div>
      </div>
      {snapshots.length === 0 && <p>{t('pron.acc.none')}</p>}
      {snap && !closed && <p className="aviso-suave">{t(`pron.acc.state.${snap.month_state}`)}</p>}
    </section>)

  if (!snap || !closed) return picker
  if (!data || data.run.id !== runId) return <>{picker}<section className="tarjeta"><Loading /></section></>

  const monthName = new Date(Date.UTC(data.run.year, data.run.month - 1, 1)).toLocaleDateString(language === 'en' ? 'en-GB' : 'es-ES', { month: 'long', timeZone: 'UTC' })
  const Month = monthName.charAt(0).toUpperCase() + monthName.slice(1)
  const dayMonth = new Date(`${data.run.cutoff_date}T00:00:00Z`).toLocaleDateString(language === 'en' ? 'en-GB' : 'es-ES', { day: 'numeric', month: 'long', timeZone: 'UTC' })
  const kinds = KIND_ORDER.map((k) => data.kinds.find((x) => x.kind === k)).filter(Boolean)
  const bars = errorBars(kinds)
  const main = data.kinds.find((x) => x.kind === data.main_kind)
  const direction = t(`pron.acc.direction.${data.direction}`)
  const directionText = data.direction !== 'exact' && isSlight(data.error_pct)
    ? direction.replace(language === 'en' ? 'was ' : 'fue ', `${language === 'en' ? 'was' : 'fue'} ${t('pron.acc.slightly')} `)
    : direction
  const mx = data.matrix
  const costing = data.costing ?? {}
  const sellingShown = Number(data.rows.selling_variable.forecast) !== 0 || Number(data.rows.selling_variable.real) !== 0

  return (
    <>
      {picker}
      <section className="tarjeta prevision acierto">
        <p className="gancho">{t('pron.acc.question').replace('{d}', dayMonth).replace('{f}', m(data.forecast_result)).replace('{m}', Month).replace('{r}', m(data.actual_result))}</p>
        <div className="kpis-margen kpis-tres">
          <div><span>{t('pron.acc.kpiForecast').replace('{d}', shortDate(data.run.cutoff_date))}</span><strong>{m(data.forecast_result)} €</strong></div>
          <div><span>{t('pron.acc.kpiReal').replace('{m}', monthName)}</span><strong>{m(data.actual_result)} €</strong></div>
          <div className="destacado"><span>{t('pron.acc.kpiError')}</span><strong>{signed(data.error)} €</strong>
            <small>{t('pron.acc.kpiErrorHelp').replace('{p}', pct(data.error_pct, language))}</small></div>
        </div>
        <p><strong>{directionText}</strong></p>

        <h3>{t('pron.acc.tableTitle')}</h3>
        <div className="tabla-ancha">
          <table className="tabla-costes tabla-acierto">
            <caption className="sr-solo">{t('pron.acc.tableCaption').replace('{d}', shortDate(data.run.cutoff_date)).replace('{m}', monthName)}</caption>
            <thead><tr><th>{t('pron.acc.concept')}</th><th className="num">{t('pron.acc.colForecast')}</th><th className="num">{t('pron.acc.colReal')}</th>
              <th className="num destacada">{t('pron.acc.colError')}</th><th className="num">{t('pron.acc.colPct')}</th></tr></thead>
            <tbody>
              {ROWS.filter(([k]) => k !== 'selling_variable' || sellingShown).map(([k, sign]) => {
                const r = data.rows[k]
                return (
                  <tr key={k} className={k === 'result' ? 'total' : k === 'margin' ? 'subtotal' : ''}>
                    <td>{sign < 0 ? '− ' : sign === 0 ? '= ' : ''}{k === 'result' ? t('pron.acc.resultRow') : t(`pron.row.${k}`)}</td>
                    <td className="num">{m(r.forecast)}</td><td className="num">{m(r.real)}</td>
                    <td className={`num destacada ${errClass(r.error)}`}><strong>{signed(r.error)}</strong></td>
                    <td className="num">{k === 'result' ? `${pct(r.error_pct, language)} %` : ''}</td>
                  </tr>)
              })}
            </tbody>
          </table>
        </div>
        <p className="ayuda">{t('pron.acc.tableHelp')}</p>
      </section>

      <section className="tarjeta prevision">
        <h2>{t('pron.acc.kindTitle')}</h2>
        <p className="ayuda">{t('pron.acc.kindIntro')}</p>
        {main && Number(data.error) !== 0 && (
          <p className="gancho">{t('pron.acc.main').replace('{p}', pct(main.share, language, 1)).replace('{k}', t(`pron.acc.mainKind.${main.kind}`))}</p>)}
        <div className="tabla-ancha">
          <table className="tabla-costes tabla-acierto">
            <thead><tr><th>{t('pron.acc.kindCol')}</th><th className="num">{t('pron.acc.kindForecast')}</th><th className="num">{t('pron.acc.kindReal')}</th>
              <th className="num destacada">{t('pron.acc.colError')}</th><th className="col-barra">{t('pron.acc.barLabel')}</th></tr></thead>
            <tbody>
              {kinds.map((x, i) => (
                <tr key={x.kind}>
                  <td>{x.kind !== 'fixed' && <span className={`chip-tipo ${x.kind}`}>{t(`pron.kind.${x.kind}`)}</span>} {t(`pron.acc.kindRow.${x.kind}`)}
                    <small className="ayuda bloque">{t(`pron.acc.kindHelp.${x.kind}`)}</small></td>
                  <td className="num">{m(x.forecast)}</td><td className="num">{m(x.real)}</td>
                  <td className={`num destacada ${errClass(x.error)}`}><strong>{signed(x.error)}</strong></td>
                  <td className="col-barra"><ErrorBar bar={bars[i]} kind={x.kind} label={`${t(`pron.acc.kindRow.${x.kind}`)}: ${signed(x.error)} €`} /></td>
                </tr>))}
              <tr className="total"><td>{t('pron.why.total')}</td><td /><td />
                <td className={`num destacada ${errClass(data.error)}`}><strong>{signed(data.error)}</strong></td><td /></tr>
            </tbody>
          </table>
        </div>
        {data.main_kind === 'estimated' && <p className="aviso-suave"><strong>{t('pron.lesson')}</strong></p>}
      </section>

      <section className="tarjeta prevision">
        <h2>{t('pron.acc.productsTitle')}</h2>
        <p className="ayuda">{t('pron.acc.productsIntro')}</p>
        <div className="tabla-ancha">
          <table className="tabla-costes compacta">
            <thead><tr><th>{t('cost.col.product')}</th><th className="num">{t('pron.acc.colEstimated')}</th><th className="num">{t('pron.acc.colSold')}</th>
              <th className="num destacada">{t('pron.acc.colDiff')}</th></tr></thead>
            <tbody>
              {data.products.map((x) => (
                <tr key={x.product}>
                  <td><span className="codigo">{x.product}</span> {nameOf(x, language)}</td>
                  <td className="num">{q(x.forecast.estimated.boxes)}</td><td className="num">{q(x.real.estimated.boxes)}</td>
                  <td className={`num destacada ${errClass(x.estimated_boxes_error)}`}><strong>{Number(x.estimated_boxes_error) > 0 ? '+' : ''}{q(x.estimated_boxes_error)}</strong></td>
                </tr>))}
            </tbody>
          </table>
        </div>
        <p className="formula">{t('pron.acc.productsTotals').replace('{f}', m(mx.sales.estimated.forecast)).replace('{r}', m(mx.sales.estimated.real))
          .replace('{cf}', m(mx.variable.estimated.forecast)).replace('{cr}', m(mx.variable.estimated.real))}</p>
        <p className="ayuda">{t('pron.acc.productsHelp')}</p>
        <p className="ayuda">{costing.has_costing ? t('pron.acc.costing').replace('{v}', m(costing.variances)) : t('pron.acc.noCosting').replace('{m}', Month)}</p>
      </section>

      <section className="tarjeta">
        {snap.measured && <p className="ayuda">{t('pron.acc.history').replace('{n}', snap.measured.count)
          .replace('{d}', new Date(snap.measured.measured_at).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { dateStyle: 'short', timeStyle: 'short' }))}</p>}
        {canWrite && !confirming && <button type="button" onClick={() => setConfirming(true)}>{t('pron.acc.measure')}</button>}
        {confirming && (
          <div className="anular">
            <p>{t('pron.acc.measureConfirm').replace('{d}', shortDate(data.run.cutoff_date)).replace('{e}', signed(data.error))}</p>
            <div className="fila">
              <button type="button" className="secundario" onClick={() => setConfirming(false)}>{t('cancel')}</button>
              <button type="button" disabled={busy} onClick={measure}>{t('pron.acc.measureDo')}</button>
            </div>
          </div>)}
        <p className="aviso-suave">{t('pron.notPyg')} {t('pron.fictitious')}</p>
      </section>
    </>
  )
}

const errClass = (v) => (Number(v) > 0 ? 'error-optimista' : Number(v) < 0 ? 'error-pesimista' : '')

// Un porcentaje con coma en español
function pct(v, language, digits = 2) {
  if (v == null) return '—'
  return Number(v).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { minimumFractionDigits: digits, maximumFractionDigits: digits })
}

// La barra del error de un tipo: desde el centro (0), a la derecha si la previsión fue optimista, a la izquierda si fue
// pesimista. SVG a mano.
function ErrorBar({ bar, kind, label }) {
  const W = 160, H = 16, mid = W / 2, w = bar.width * (mid - 2)
  return (
    <svg className="barra-error" viewBox={`0 0 ${W} ${H}`} width={W} height={H} role="img" aria-label={label}>
      <line x1={mid} x2={mid} y1={0} y2={H} className="cero" />
      {bar.side !== 'none' && (
        <rect x={bar.side === 'right' ? mid : mid - w} y={3} width={Math.max(w, 1)} height={H - 6} rx={2} className={`tramo ${kind}`} />)}
    </svg>)
}
