import { Suspense, lazy, useEffect, useState } from 'react'
import { Box } from 'lucide-react'
import { ICON } from '../icons'
import SimulationToggle, { SimulationBanner } from './SimulationToggle'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { workYear } from '../workDate'
import { routePeriod } from '../reportPeriod'
import { money } from '../format'
import { AskAnalyst } from './AiPanel'
import { useAiTopic } from '../aiContext'
import ErrorBox from './ErrorBox'
import RatioTrend from './RatioTrend'
import Link from './Link'
import ReportRules from './ReportRules'
import CashCycle from './CashCycle'
import { dashPath, euros } from '../dashboards'
import { inventoriesOf, ratioAlarm, ratioParts, ratioReading, ratioText, ratioZone, worsens } from '../ratioCards'

const Ratios3D = lazy(() => import('./Ratios3D'))   // la maqueta pesa: solo se descarga al pulsar «Ver en 3D»

// Ratios financieros (Modo auditor): liquidez, solvencia, rentabilidad, actividad y flujos de caja
// Cada ratio con su valoración frente a la zona de referencia, el año anterior y, al pulsarlo,
// la fórmula con los importes reales de la empresa y qué significa.
// v0.61.0 (ADR 0066): cada ratio es una tarjeta con la pregunta que responde y la fórmula a la vista (sus dos
// componentes, la operación y el resultado); al pulsar «Más», lo de siempre (qué significa y su evolución).
const GROUPS = ['liquidity', 'solvency', 'profitability', 'activity', 'cash']

export default function Ratios({ company, params }) {
  const { t, language } = useI18n()
  const [years, setYears] = useState([])
  const [from] = useState(() => routePeriod(params))   // v1.14.0: ratios/<año>/3d
  const [year, setYear] = useState(() => from.year ?? workYear(company))   // año de la fecha de trabajo
  useAiTopic({ kind: 'analyst', year: Number(year) })   // v0.41.2: el Analista del panel de IA interpreta este ejercicio
  const [rows, setRows] = useState([])
  const [sim, setSim] = useState(false)          // v0.51.0 · simulación: incluir los asientos en edición (ADR 0051)
  const [open, setOpen] = useState({})
  const [in3d, setIn3d] = useState(from.in3d)        // v1.5.0 · explicados con bloques (ADR 0116)
  const [loading, setLoading] = useState(true)   // v0.88.0 · empieza cargando (antes lo ponía el efecto al montar)
  const [error, setError] = useState('')
  // Evolución de todos los ejercicios: se pide la primera vez que se despliega un ratio ({ año: { código: valor } })
  const [history, setHistory] = useState(null)
  // v0.61.0: la pregunta, los componentes y la lectura de cada ratio (erp.ratio_defs, migración 0101)
  const [defs, setDefs] = useState({})

  const en = language === 'en'

  useEffect(() => {
    supabase.from('fiscal_years').select('year').eq('company_id', company.id).order('year')
      .then(({ data, error }) => {
        if (error) return setError(error.message)
        setYears(data.map((r) => r.year))
        if (data.length && !data.some((r) => r.year === Number(year))) setYear(data[data.length - 1].year)
      })
  }, [company.id])   // eslint-disable-line react-hooks/exhaustive-deps -- solo al cambiar de empresa: elegir otro año no vuelve a pedir la lista

  useEffect(() => {
    supabase.from('ratio_defs')
      .select('code, question, question_en, num_label, num_label_en, den_label, den_label_en, op, parts_of, read_high, read_high_en, read_low, read_low_en')
      .then(({ data }) => setDefs(Object.fromEntries((data ?? []).map((d) => [d.code, d]))))
  }, [])

  // v0.88.0 · al pedir otra empresa, otro año u otra simulación, «cargando» se marca al pintar (estado derivado, sin efecto)
  const asked = `${company.id}/${year}/${sim}`
  const [askedBefore, setAskedBefore] = useState(asked)
  if (asked !== askedBefore) { setAskedBefore(asked); setLoading(true) }

  useEffect(() => {
    supabase.rpc('financial_ratios', { p_company: company.id, p_year: Number(year), p_drafts: sim })
      .then(({ data, error }) => {
        setLoading(false)
        if (error) return setError(error.message)
        setError(''); setRows(data)
      })
  }, [company.id, year, sim])

  const fmt = (v, unit) => ratioText(v, unit, language, t('days'))
  const reference = (r) => ratioZone(r, language, t('days'))
  // De dónde sale: importes reales del numerador y del denominador
  function detail(r) {
    if (r.num == null) return ''
    if (r.den == null) return money(r.num, language)
    if (r.unit === 'days') return `${money(r.num / 365, language)} / ${money(r.den, language)} × 365`
    return `${money(r.num, language)} / ${money(r.den, language)}`
  }
  function trend(r) {
    if (r.value == null || r.value_prev == null || Number(r.value) === Number(r.value_prev)) return ''
    return Number(r.value) > Number(r.value_prev) ? '↑' : '↓'
  }
  // Cada fila con su pregunta y sus componentes (ratio_defs), y todas por código (el fondo de maniobra toma los de la
  // liquidez; la prueba ácida, las existencias)
  const cards = rows.map((r) => ({ ...defs[r.code], ...r }))
  const byCode = Object.fromEntries(cards.map((r) => [r.code, r]))

  // Al desplegar un ratio por primera vez se piden los ratios de todos los ejercicios (en paralelo, una vez)
  async function toggleRatio(code) {
    setOpen({ ...open, [code]: !open[code] })
    if (history || years.length < 2) return
    setHistory({})
    const all = await Promise.all(years.map((y) => supabase.rpc('financial_ratios', { p_company: company.id, p_year: y, p_drafts: sim })))
    const h = {}
    all.forEach((res, i) => { h[years[i]] = Object.fromEntries((res.data ?? []).map((r) => [r.code, r.value])) })
    setHistory(h)
  }
  const trendPoints = (code) => (history ? years.filter((y) => history[y]?.[code] != null)
    .map((y) => ({ year: y, value: Number(history[y][code]) })) : [])

  return (
    <>
      <section className="tarjeta">
        <div className="titulo-informe">
          <h2>{t('ratiosTitle')}</h2>
          {rows.length > 0 && !loading && (
            <div className="acciones-informe">
              <button type="button" title={t('r3d.openHint')} onClick={() => setIn3d(true)}><Box {...ICON} /> {t('b3d.open')}</button>
            </div>
          )}
        </div>
        {in3d && !loading && (
          <Suspense fallback={<p className="ayuda" role="status">{t('b3d.loading')}</p>}>
            <Ratios3D company={company} year={year} drafts={sim} data={cards} onClose={() => setIn3d(false)} />
          </Suspense>
        )}
        <p className="ayuda">{t('ratiosIntro')}</p>
        <div className="rejilla-tres">
          <label>{t('year')}
            <select value={year} onChange={(e) => setYear(e.target.value)}>
              {years.map((y) => <option key={y} value={y}>{y}</option>)}
            </select>
          </label>
          {/* la evolución de los ejercicios se vuelve a pedir con la simulación nueva */}
          <SimulationToggle value={sim} onChange={(v) => { setSim(v); setHistory(null) }} />
        </div>
        <SimulationBanner company={company} year={year} value={sim} />
        <p className="leyenda-ratios">
          <span className="ratio-estado ok">✓ {t('ratioStatus.ok')}</span>
          <span className="ratio-estado high">! {t('ratioStatus.low')} / {t('ratioStatus.high').toLowerCase()}</span>
        </p>
        <ErrorBox error={error} company={company} />
        {loading && <p className="ayuda">{t('ratiosLoading')}…</p>}
      </section>

      {GROUPS.map((g) => {
        const list = cards.filter((r) => r.grp === g)
        if (list.length === 0) return null
        return (
          <section key={g} className="tarjeta">
            <h2>{t(`ratioGroup.${g}`)}</h2>
            <p className="ayuda">{t(`ratioGroupHelp.${g}`)}</p>
            <ul className="ratio-tarjetas">
              {list.map((r) => {
                const parts = ratioParts(r, byCode, language)
                const alarm = ratioAlarm(r, byCode)
                const inv = r.code === 'QR' ? inventoriesOf(byCode) : null
                const read = ratioReading(r, language)
                const label = en ? r.label_en : r.label
                return (
                  <li key={r.code} className={`ratio-tarjeta${alarm ? ' alarma' : ''}`}>
                    <div className="rt-cabecera">
                      <h3>{label}</h3>
                      {alarm && <Link to={dashPath(company.id, 'saldos_reves')} className="enlace">{t('ratioCard.seeAlerts')} →</Link>}
                    </div>
                    {(en ? r.question_en : r.question) && <p className="rt-pregunta">{en ? r.question_en : r.question}</p>}
                    {parts && (
                      <div className="rt-formula">
                        <div className="rt-parte">
                          <span>{parts[0].label}</span><strong>{money(parts[0].amount, language)} €</strong>
                          {inv != null && inv < 0 && <small>{money(parts[0].amount + inv, language)} − ({money(inv, language).replace('-', '−')})</small>}
                        </div>
                        <span className="rt-op" aria-hidden="true">{r.op === '−' ? '−' : '÷'}</span>
                        <div className="rt-parte">
                          <span>{parts[1].label}</span><strong>{money(parts[1].amount, language)} €</strong>
                          {r.op === '×365' && <small>{t('ratioCard.days')}</small>}
                        </div>
                      </div>
                    )}
                    {!parts && <p className="rt-formula-texto"><span className="codigo">{en ? r.formula_en : r.formula}</span></p>}
                    <div className={`rt-resultado ${r.status ?? ''}${worsens(r) ? ' empeora' : ''}`}>
                      <span>{label}</span>
                      <strong>
                        {fmt(r.value, r.unit)}{' '}
                        {r.status && <span className={`ratio-estado ${r.status}`} title={t(`ratioStatus.${r.status}`)}>{r.status === 'ok' ? '✓' : '!'}</span>}
                        {worsens(r) && <span className="rt-empeora" title={t('ratioCard.worse').replace('{y}', Number(year) - 1)}> ▼</span>}
                      </strong>
                    </div>
                    {alarm && <p className="rt-alarma">{t('ratioCard.alarm').replace('{c}', fmt(byCode.CR?.value, 'ratio')).replace('{i}', euros(inv, language))}</p>}
                    <p className="ayuda">
                      {reference(r) ? t('ratioCard.zone').replace('{z}', reference(r)) : t('ratioCard.noZone')}
                      {' · '}{t('ratioCard.prev').replace('{y}', Number(year) - 1).replace('{v}', fmt(r.value_prev, r.unit))} {trend(r)}
                      {worsens(r) && <span className="oculto"> · {t('ratioCard.worse').replace('{y}', Number(year) - 1)}</span>}
                    </p>
                    {read && <p className="rt-lectura">{read}</p>}
                    <button type="button" className="enlace rt-mas" aria-expanded={!!open[r.code]} onClick={() => toggleRatio(r.code)}>
                      {open[r.code] ? `▾ ${t('ratioCard.less')}` : `▸ ${t('ratioCard.more')}`}
                    </button>
                    {open[r.code] && (
                      <div className="ratio-detalle">
                        <p><span className="codigo">{en ? r.formula_en : r.formula}</span></p>
                        {r.num != null && r.den != null && <p>= {detail(r)} = <strong>{fmt(r.value, r.unit)}</strong></p>}
                        <p>{en ? r.help_en : r.help}</p>
                        {trendPoints(r.code).length >= 3 && (
                          <RatioTrend points={trendPoints(r.code)} refMin={r.ref_min} refMax={r.ref_max}
                                      fmt={(v) => fmt(v, r.unit)} label={label} />
                        )}
                      </div>
                    )}
                  </li>
                )
              })}
            </ul>
          </section>
        )
      })}

      {rows.length > 0 && <CashCycle company={company} year={year} />}
      {rows.length > 0 && <p className="ayuda">{t('ratiosNote')}</p>}
      {rows.length > 0 && <section className="tarjeta"><ReportRules which="ratios" /></section>}
      {rows.length > 0 && <AskAnalyst />}
    </>
  )
}
