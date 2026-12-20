import { useCallback, useEffect, useRef, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { useNotice } from '../notice'
import { money, shortDate } from '../format'
import { quantity } from '../costs'
import { closeBand, dbMissing, fanScale } from '../forecastAccuracy'
import ErrorBox from './ErrorBox'
import Loading from './Loading'

// v0.87.0 · PRONÓSTICO II · ESCENARIOS (ADR 0098, AF-119). Pesimista, base y optimista a una fecha de corte
// (erp.forecast_scenarios, 0126): el ritmo de ventas estimado × (1 ± %) y, si se quiere, el precio medio de lo
// estimado × (1 ± %). Lo real y lo comprometido no cambian. Tres columnas, los controles y un abanico en SVG a mano con
// el cierre real marcado si el mes ya cerró. Un escenario no es una foto, salvo que se guarde (con un diálogo antes).
const KEYS = ['pessimistic', 'base', 'optimistic']

export default function ForecastScenarios({ company, readOnly }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [cutoff, setCutoff] = useState(null)
  const [pace, setPace] = useState(10)
  const [price, setPrice] = useState(0)
  const [data, setData] = useState(null)
  const [error, setError] = useState('')
  const [saving, setSaving] = useState(null)        // 'optimistic' | 'pessimistic' mientras se confirma
  const [busy, setBusy] = useState(false)
  const canWrite = !readOnly && ['admin', 'accountant'].includes(company.my_role)

  useEffect(() => {
    let alive = true
    supabase.rpc('forecast_snapshots', { p_company: company.id }).then(({ data: d, error: e }) => {
      if (!alive) return
      if (e) return setError(dbMissing(e) ? 'dbMissing' : e.message)
      setCutoff((c) => c ?? d.default_cutoff)
    })
    return () => { alive = false }
  }, [company.id])

  const paceOk = Number.isFinite(pace) && pace >= 0 && pace <= 100
  const priceOk = Number.isFinite(price) && price >= 0 && price <= 50
  useEffect(() => {
    if (!cutoff || !paceOk || !priceOk) return
    let alive = true
    supabase.rpc('forecast_scenarios', { p_company: company.id, p_cutoff: cutoff, p_params: { pace_pct: pace, price_pct: price } })
      .then(({ data: d, error: e }) => {
        if (!alive) return
        if (e) return setError(dbMissing(e) ? 'dbMissing' : e.message)
        setError(''); setData(d)
      })
    return () => { alive = false }
  }, [company.id, cutoff, pace, price, paceOk, priceOk])

  const save = useCallback(async () => {
    setBusy(true)
    const res = await supabase.rpc('save_forecast', { p: { company_id: company.id, cutoff_date: cutoff, scenario: saving, pace_pct: pace, price_pct: price } })
    setBusy(false); setSaving(null)
    if (res.error) return notice.error(res.error, { company })
    notice.success({ title: t('pron.sc.saved'), lines: [t('pron.savedHelp').replace('{d}', shortDate(cutoff)).replace('{n}', res.data.lines)] })
  }, [company, cutoff, saving, pace, price, notice, t])

  const title = <h2>{t('pron.sc.title')}</h2>
  if (error) return <section className="tarjeta">{title}{error === 'dbMissing' ? <p>{t('pron.dbMissing')}</p> : <ErrorBox error={error} company={company} />}</section>
  if (!data || data.cutoff_date !== cutoff) return <section className="tarjeta">{title}<Loading /></section>

  const m = (v) => money(v, language)
  const q = (v) => quantity(v, language)
  const sc = Object.fromEntries(data.scenarios.map((s) => [s.key, s]))
  const base = sc.base
  const codes = base.products.map((p) => p.product)
  const triple = (s, k) => codes.map((c) => q(s.products.find((p) => p.product === c)?.[k] ?? 0)).join(' / ')
  const common = Number(base.rows.result.total) - Number(base.rows.result.estimated)
  const p = data.params
  const keyHelp = (k) => {
    const parts = [t(`pron.sc.keyHelp.${k}`).replace('{p}', fmtNum(p.pace_pct, language))]
    if (k !== 'base' && Number(p.price_pct) > 0) parts.push(t('pron.sc.priceHelp').replace('{s}', k === 'optimistic' ? '+' : '−').replace('{p}', fmtNum(p.price_pct, language)))
    return parts.join(' · ')
  }
  const real = data.close ? Number(data.close.result) : null
  const band = real == null ? null : closeBand(real, sc.pessimistic.rows.result.total, base.rows.result.total, sc.optimistic.rows.result.total)
  const keyName = (k) => t(`pron.sc.key.${k}`).toLowerCase()
  const empty = Number(base.rows.sales.total) === 0 && Number(base.rows.fixed.total) === 0

  return (
    <>
      <section className="tarjeta prevision escenarios">
        <div className="escandallo-cabecera">
          <div>{title}<p className="ayuda">{t('pron.sc.intro')}</p></div>
          <div className="fila">
            <label>{t('pron.cutoff')}<input type="date" value={cutoff} onChange={(e) => { if (e.target.value) setCutoff(e.target.value) }} /></label>
            <span className="insignia solo-analisis">{t('pron.badge')}</span>
          </div>
        </div>
        <div className="fila controles-escenario">
          <label>{t('pron.sc.pace')}
            <input type="number" min="0" max="100" step="1" value={Number.isFinite(pace) ? pace : ''} aria-invalid={!paceOk}
              onChange={(e) => setPace(e.target.value === '' ? NaN : Number(e.target.value))} /></label>
          <input type="range" min="0" max="50" step="1" value={Math.min(Number.isFinite(pace) ? pace : 0, 50)} aria-label={t('pron.sc.pace')}
            onChange={(e) => setPace(Number(e.target.value))} />
          <label>{t('pron.sc.price')}
            <input type="number" min="0" max="50" step="1" value={Number.isFinite(price) ? price : ''} aria-invalid={!priceOk}
              onChange={(e) => setPrice(e.target.value === '' ? NaN : Number(e.target.value))} /></label>
        </div>
        {(!paceOk || !priceOk) && <p className="aviso-suave">{!paceOk ? t('err.scPace.title') : t('err.scPrice.title')}</p>}

        {empty ? <p>{t('pron.empty').replace('{m}', shortDate(cutoff))}</p> : (
          <>
            <div className="tabla-ancha">
              <table className="tabla-costes tabla-escenarios">
                <caption className="sr-solo">{t('pron.sc.tableCaption').replace('{d}', shortDate(cutoff))}</caption>
                <thead><tr><th />{KEYS.map((k) => (
                  <th key={k} className={`num ${k === 'base' ? 'destacada' : ''}`}>{t(`pron.sc.key.${k}`)}<small className="ayuda bloque">{keyHelp(k)}</small></th>))}</tr></thead>
                <tbody>
                  <tr><td>{t('pron.sc.row.pace').replace('{l}', data.days.left).replace('{e}', data.days.elapsed).replace('{c}', codes.join(' / '))}</td>
                    {KEYS.map((k) => <td key={k} className={`num ${k === 'base' ? 'destacada' : ''}`}>{triple(sc[k], 'pace_boxes')}</td>)}</tr>
                  <tr><td>{t('pron.sc.row.estimated').replace('{c}', codes.join(' / '))}</td>
                    {KEYS.map((k) => <td key={k} className={`num ${k === 'base' ? 'destacada' : ''}`}>{triple(sc[k], 'estimated_boxes')}</td>)}</tr>
                  <tr><td>{t('pron.sc.row.sales')}</td>{KEYS.map((k) => <td key={k} className={`num ${k === 'base' ? 'destacada' : ''}`}>{m(sc[k].rows.sales.estimated)}</td>)}</tr>
                  <tr><td>{t('pron.sc.row.margin')}</td>{KEYS.map((k) => <td key={k} className={`num ${k === 'base' ? 'destacada' : ''}`}>{m(sc[k].rows.margin.estimated)}</td>)}</tr>
                  <tr className="total"><td>{t('pron.sc.row.result')}</td>
                    {KEYS.map((k) => <td key={k} className={`num ${k === 'base' ? 'destacada' : ''}`}><strong>{m(sc[k].rows.result.total)}</strong></td>)}</tr>
                </tbody>
              </table>
            </div>
            <p className="ayuda">{t('pron.sc.same').replace('{x}', m(common))}</p>
            <p className="ayuda">{t('pron.products.help').replace('{e}', data.days.elapsed).replace('{l}', data.days.left)}</p>
          </>)}
      </section>

      {!empty && (
        <section className="tarjeta prevision">
          <h2>{t('pron.sc.fanTitle')}</h2>
          <ForecastFan data={data} sc={sc} real={real} />
          <p className="ayuda">{t('pron.sc.fanHelp')}</p>
          {real == null ? <p className="ayuda">{t('pron.sc.notClosed')}</p> : (
            <p className="gancho">{band === 'low' || band === 'high'
              ? t('pron.sc.closeIn').replace('{r}', m(real)).replace('{a}', keyName(band === 'low' ? 'pessimistic' : 'base')).replace('{b}', keyName(band === 'low' ? 'base' : 'optimistic'))
              : t('pron.sc.closeOut').replace('{r}', m(real)).replace('{w}', t(band === 'below' ? 'pron.sc.closeBelow' : 'pron.sc.closeAbove'))}</p>)}
          <p className="aviso-suave"><strong>{t('pron.lesson')}</strong></p>
        </section>)}

      <section className="tarjeta">
        <p className="ayuda">{t('pron.sc.notSnapshots')}</p>
        {canWrite && !empty && !saving && (
          <div className="fila">
            {['pessimistic', 'optimistic'].map((k) => (
              <button key={k} type="button" className="secundario" onClick={() => setSaving(k)}>{t('pron.sc.save')} · {t(`pron.sc.key.${k}`)}</button>))}
          </div>)}
        {saving && (
          <div className="anular">
            <p>{t('pron.sc.saveConfirm').replace('{s}', keyName(saving)).replace('{d}', shortDate(cutoff)).replace('{r}', m(sc[saving].rows.result.total))}</p>
            <div className="fila">
              <button type="button" className="secundario" onClick={() => setSaving(null)}>{t('cancel')}</button>
              <button type="button" disabled={busy} onClick={save}>{t('pron.sc.saveDo')}</button>
            </div>
          </div>)}
        <p className="aviso-suave">{t('pron.notPyg')} {t('pron.fictitious')}</p>
      </section>
    </>
  )
}

function fmtNum(v, language) {
  return Number(v).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { maximumFractionDigits: 2 })
}

// EL ABANICO DEL RESULTADO. Eje horizontal: los días que quedan del mes, de la fecha de corte al último día. Arranca en
// el resultado real a la fecha de corte (un punto) y se abre en tres líneas hasta el último día: pesimista, base y
// optimista, con la zona entre el pesimista y el optimista sombreada. Si el mes ya cerró, un rombo marca el cierre real.
// La escala vertical no empieza en 0, para que el abanico se vea. SVG a mano (sin librerías).
function ForecastFan({ data, sc, real }) {
  const { t, language } = useI18n()
  const box = useRef(null)
  const [width, setWidth] = useState(720)
  useEffect(() => {
    const el = box.current
    if (!el || typeof ResizeObserver === 'undefined') return
    const ro = new ResizeObserver(([e]) => setWidth(Math.max(300, Math.round(e.contentRect.width))))
    ro.observe(el)
    return () => ro.disconnect()
  }, [])
  const narrow = width < 560
  const pad = { t: 14, r: narrow ? 96 : 150, b: 34, l: narrow ? 46 : 60 }
  const W = width, H = narrow ? 240 : 280
  const { elapsed, total } = data.days
  const toDate = Number(sc.base.rows.result.actual)
  const ends = Object.fromEntries(KEYS.map((k) => [k, Number(sc[k].rows.result.total)]))
  const { lo, hi, ticks } = fanScale([toDate, ...Object.values(ends), ...(real == null ? [] : [real])], false)
  const X = (d) => pad.l + 24 + ((d - elapsed) / Math.max(total - elapsed, 1)) * (W - pad.l - 24 - pad.r)
  const Y = (v) => pad.t + (1 - (v - lo) / (hi - lo)) * (H - pad.t - pad.b)
  const fmt = (v) => money(v, language)
  const short = (v) => (Math.abs(v) >= 1000 ? `${(v / 1000).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { maximumFractionDigits: 1 })}k` : String(Math.round(v)))
  const x0 = X(elapsed), x1 = X(total), y0 = Y(toDate)
  const days = [elapsed, Math.round((elapsed + total) / 2), total].filter((d, i, a) => a.indexOf(d) === i)
  const summary = `${t('pron.sc.fanSummary').replace('{a}', fmt(ends.pessimistic)).replace('{b}', fmt(ends.base)).replace('{c}', fmt(ends.optimistic))}${real == null ? '' : ` · ${t('pron.sc.fanReal')}: ${fmt(real)} €`}`
  // las etiquetas de la derecha, sin pisarse (como mínimo 14 px entre una y otra)
  const labels = [...KEYS.map((k) => ({ k, v: ends[k], y: Y(ends[k]) })), ...(real == null ? [] : [{ k: 'real', v: real, y: Y(real) }])].sort((a, b) => a.y - b.y)
  for (let i = 1; i < labels.length; i++) if (labels[i].y - labels[i - 1].y < 14) labels[i].y = labels[i - 1].y + 14

  return (
    <div className="abanico" ref={box}>
      <svg viewBox={`0 0 ${W} ${H}`} width={W} height={H} role="img" aria-labelledby="abanico-desc">
        <desc id="abanico-desc">{summary}</desc>
        {ticks.map((v) => (
          <g key={v} className="pauta">
            <line x1={pad.l} x2={x1} y1={Y(v)} y2={Y(v)} />
            <text x={pad.l - 8} y={Y(v) + 4} textAnchor="end">{short(v)}</text>
          </g>))}
        {days.map((d) => <text key={d} className="dia" x={X(d)} y={H - pad.b + 18} textAnchor="middle">{d}</text>)}
        <text className="dia" x={(x0 + x1) / 2} y={H - 4} textAnchor="middle">{t('pron.sc.fanAxis')}</text>
        <line className="corte" x1={x0} x2={x0} y1={pad.t} y2={H - pad.b} />
        <polygon className="zona-abanico" points={`${x0},${y0} ${x1},${Y(ends.optimistic)} ${x1},${Y(ends.pessimistic)}`} />
        <circle className="punto-hoy" cx={x0} cy={y0} r={5} />
        <text className="etiqueta-hoy" x={x0 + 4} y={y0 + 20} textAnchor="start">{t('pron.sc.fanToDate').replace('{d}', shortDate(data.cutoff_date))}: {fmt(toDate)}</text>
        {KEYS.map((k) => (
          <g key={k} className={`rama ${k}`}>
            <title>{`${t(`pron.sc.key.${k}`)}: ${fmt(ends[k])} €`}</title>
            <line x1={x0} y1={y0} x2={x1} y2={Y(ends[k])} />
            <circle cx={x1} cy={Y(ends[k])} r={3.5} />
          </g>))}
        {real != null && (
          <g className="cierre-real">
            <title>{`${t('pron.sc.fanReal')}: ${fmt(real)} €`}</title>
            <path d={`M ${x1} ${Y(real) - 7} L ${x1 + 7} ${Y(real)} L ${x1} ${Y(real) + 7} L ${x1 - 7} ${Y(real)} Z`} />
          </g>)}
        {labels.map((l) => (
          <text key={l.k} className={`etiqueta-rama ${l.k}`} x={x1 + 12} y={l.y + 4}>
            {l.k === 'real' ? t('pron.sc.fanReal') : t(`pron.sc.key.${l.k}`)} {narrow ? short(l.v) : fmt(l.v)}
          </text>))}
      </svg>
      <ul className="leyenda-costes">
        <li><span className="muestra hasta-hoy" />{t('pron.sc.fanToDate').replace('{d}', shortDate(data.cutoff_date))}</li>
        {KEYS.map((k) => <li key={k}><span className={`muestra rama-${k}`} />{t(`pron.sc.key.${k}`)}</li>)}
        {real != null && <li><span className="muestra cierre-real" />{t('pron.sc.fanReal')}</li>}
      </ul>
    </div>
  )
}
