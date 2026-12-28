import { Fragment, Suspense, lazy, useEffect, useState } from 'react'
import { Box } from 'lucide-react'
import { ICON } from '../icons'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { workYear } from '../workDate'
import { money } from '../format'
import { AskAnalyst } from './AiPanel'
import { useAiTopic } from '../aiContext'
import ErrorBox from './ErrorBox'
import ReportActions from './ReportActions'
import { downloadXlsx, fileName } from '../exportXlsx'
import SimulationToggle, { SimulationBanner } from './SimulationToggle'
import { routePeriod, simTitle } from '../reportPeriod'
import CashWaterfall from './CashWaterfall'

const CashFlow3D = lazy(() => import('./CashFlow3D'))   // v1.3.0 · la maqueta pesa: solo se descarga al pulsar «Ver en 3D» (ADR 0114)

// Estado de flujos de efectivo por los dos métodos (como el estado de flujos de un ERP)
//   indirecto: el modelo normal del PGC (parte del resultado) · directo: cobros y pagos por su contrapartida (NIC 7)
// Abajo, el cuadre del auditor: efectivo inicial + flujos = efectivo final, y directo = indirecto
export default function CashFlow({ company, params }) {
  const { t, language } = useI18n()
  const [years, setYears] = useState([])
  const [from] = useState(() => routePeriod(params))   // v1.14.0: cashflow/<año>/3d
  const [year, setYear] = useState(() => from.year ?? workYear(company))   // año de la fecha de trabajo
  useAiTopic({ kind: 'analyst', year: Number(year) })   // v0.41.2: el Analista del panel de IA interpreta este ejercicio
  const [method, setMethod] = useState('indirect')
  const [hideZero, setHideZero] = useState(true)
  const [sim, setSim] = useState(false)          // v0.51.0 · simulación: incluir los asientos en edición (ADR 0051)
  const [rows, setRows] = useState([])
  const [check, setCheck] = useState(null)
  const [open, setOpen] = useState({})           // línea → cuentas que la forman (drill-down)
  const [loading, setLoading] = useState(true)   // v0.88.0 · empieza cargando (antes lo ponía el efecto al montar)
  const [error, setError] = useState('')
  const [in3d, setIn3d] = useState(from.in3d)

  useEffect(() => {
    supabase.from('fiscal_years').select('year').eq('company_id', company.id).order('year')
      .then(({ data, error }) => {
        if (error) return setError(error.message)
        setYears(data.map((r) => r.year))
        if (data.length && !data.some((r) => r.year === Number(year))) setYear(data[data.length - 1].year)
      })
  }, [company.id])   // eslint-disable-line react-hooks/exhaustive-deps -- solo al cambiar de empresa: elegir otro año no vuelve a pedir la lista

  // v0.88.0 · al cambiar lo que se pide, se pliega el detalle y se marca «cargando» al pintar (estado derivado)
  //   el cuadre no depende del método: solo se borra si cambian la empresa, el año o la simulación
  const checked = `${company.id}/${year}/${sim}`
  const asked = `${checked}/${method}`
  const [before, setBefore] = useState({ asked, checked })
  if (asked !== before.asked) {
    setBefore({ asked, checked }); setOpen({}); setLoading(true)
    if (checked !== before.checked) setCheck(null)
  }

  useEffect(() => {
    supabase.rpc('cash_flow_statement', { p_company: company.id, p_year: Number(year), p_method: method, p_drafts: sim })
      .then(({ data, error }) => {
        setLoading(false)
        if (error) return setError(error.message)
        setError(''); setRows(data)
      })
  }, [company.id, year, method, sim])

  // El cuadre no depende del método: solo cambia con el año
  useEffect(() => {
    supabase.rpc('cash_flow_check', { p_company: company.id, p_year: Number(year), p_drafts: sim })
      .then(({ data, error }) => (error ? setError(error.message) : setCheck(data)))
  }, [company.id, year, sim])

  // Como en las cuentas anuales: las salidas de dinero entre paréntesis
  const m = (v) => (Number(v) < 0 ? `(${money(-v, language)})` : money(v, language))
  const label = (r) => (language === 'en' ? r.label_en : r.label)

  async function toggle(code) {
    if (open[code]) return setOpen({ ...open, [code]: null })
    const { data, error } = await supabase.rpc('cf_line_accounts', {
      p_company: company.id, p_year: Number(year), p_method: method, p_code: code, p_drafts: sim,
    })
    if (error) return setError(error.message)
    setOpen({ ...open, [code]: data })
  }

  const visible = rows.filter((r) => !hideZero || r.is_total || Number(r.amount) !== 0 || Number(r.amount_prev) !== 0)
  const methodName = t(`cashFlowMethod.${method}`)
  const exportExcel = () => downloadXlsx({
    title: `${simTitle(t('cashFlowTitle'), sim, t('sim.prefix'))} · ${company.name ?? ''}`, subtitle: `${t('year')} ${year} · ${methodName}`, sheet: t('cashFlowTitle'),
    file: fileName(simTitle(t('cashFlowTitle'), sim, t('sim.prefix')), methodName, company.name, year),
    columns: [{ header: t('fsLine'), key: 'label', type: 'text', width: 70 },
      { header: String(year), key: 'amount', type: 'money' }, { header: String(Number(year) - 1), key: 'prev', type: 'money' }],
    rows: visible.map((r) => ({ label: `${'   '.repeat(r.level)}${label(r)}`, amount: r.amount, prev: r.amount_prev })),
  })
  const activities = ['A', 'B', 'C']
  const same = (a, b) => Math.abs(Number(a) - Number(b)) < 0.005

  return (
    <>
      <section className="tarjeta">
        <div className="titulo-informe">
          <h2>{t('cashFlowTitle')}</h2>
          {rows.length > 0 && <ReportActions onExcel={exportExcel} info={`${sim ? `${t('sim.prefix')} · ` : ''}${company.name} · ${t('year')} ${year} · ${methodName}`}>
            <button type="button" title={t('c3d.openHint')} onClick={() => setIn3d(true)}><Box {...ICON} /> {t('b3d.open')}</button>
          </ReportActions>}
        </div>
        {in3d && (
          <Suspense fallback={<p className="ayuda" role="status">{t('b3d.loading')}</p>}>
            <CashFlow3D company={company} year={year} drafts={sim} method={method} onClose={() => setIn3d(false)} />
          </Suspense>
        )}
        <p className="ayuda">{method === 'indirect' ? t('cashFlowIndirectHelp') : t('cashFlowDirectHelp')}</p>

        <div className="pestanas">
          {['indirect', 'direct'].map((x) => (
            <button key={x} type="button" className={method === x ? 'activa' : ''} onClick={() => setMethod(x)}>
              {t(`cashFlowMethod.${x}`)}
            </button>
          ))}
        </div>

        <div className="rejilla-tres">
          <label>{t('year')}
            <select value={year} onChange={(e) => setYear(e.target.value)}>
              {years.map((y) => <option key={y} value={y}>{y}</option>)}
            </select>
          </label>
          <div className="opciones-informe">
            <label className="opcion">
              <input type="checkbox" checked={hideZero} onChange={(e) => setHideZero(e.target.checked)} /> {t('hideZeroLines')}
            </label>
            <SimulationToggle value={sim} onChange={setSim} />
          </div>
        </div>
        <SimulationBanner company={company} year={year} value={sim} />
        <ErrorBox error={error} company={company} />

        {check && (
          <div className={check.balanced ? 'cuadre ok' : 'cuadre descuadre'}>
            <span>{t('cashOpening')}: {m(check.cash_opening)}</span>
            <span>+ {t('cashFlows')}: {m(check.cash_change)}</span>
            <span>= {t('cashClosing')}: {m(check.cash_closing)}</span>
            <strong>{check.balanced ? `✓ ${t('cashFlowBalanced')}` : `⚠ ${t('cashFlowUnbalanced')}`}</strong>
          </div>
        )}
        {check && (
          <figure className="figura-cascada">
            <figcaption>{t('cfw.title')}</figcaption>
            <CashWaterfall check={check} method={method} />
          </figure>
        )}

        {/* en el móvil la tabla se desplaza: con tabindex también con el teclado */}
        <div className="tabla-ancha" tabIndex={0} role="region" aria-label={t('cashFlowTitle')}>
          <table className="estado">
            <thead>
              <tr><th /><th className="num">{year}</th><th className="num">{Number(year) - 1}</th></tr>
            </thead>
            <tbody>
              {visible.map((r) => (
                <Fragment key={r.code}>
                  <tr className={`${r.is_total ? 'total-estado' : 'partida'} nivel-${r.level}`}
                      onClick={() => !r.is_total && toggle(r.code)}>
                    <td style={{ paddingLeft: `${8 + r.level * 14}px` }}>
                      {!r.is_total && <span className="desplegar">{open[r.code] ? '▾' : '▸'}</span>} {label(r)}
                    </td>
                    <td className="num">{m(r.amount)}</td>
                    <td className="num anterior">{m(r.amount_prev)}</td>
                  </tr>
                  {open[r.code]?.map((a) => (
                    <tr key={`${r.code}-${a.account_no}`} className="cuenta-partida">
                      <td style={{ paddingLeft: `${28 + r.level * 14}px` }}>
                        <span className="codigo">{a.account_no}</span>
                        {language === 'en' ? a.account_name_en || a.account_name : a.account_name}
                      </td>
                      <td className="num">{m(a.amount)}</td><td />
                    </tr>
                  ))}
                  {open[r.code]?.length === 0 && (
                    <tr key={`${r.code}-vacio`} className="cuenta-partida"><td colSpan={3} className="ayuda">{t('noAccountsInLine')}</td></tr>
                  )}
                </Fragment>
              ))}
            </tbody>
          </table>
        </div>
        {loading && <p className="ayuda">{t('cashFlowLoading')}…</p>}
        <p className="ayuda">{t('cashFlowNote')}</p>
      </section>

      {check && (
        <section className="tarjeta">
          <h2>{t('cashFlowCompare')}</h2>
          <p className="ayuda">{t('cashFlowCompareHelp')}</p>
          <div className="tabla-ancha" tabIndex={0} role="region" aria-label={t('cashFlowCompare')}>
            <table className="informe">
              <thead>
                <tr>
                  <th>{t('cashFlowActivity')}</th>
                  <th className="num">{t('cashFlowMethod.indirect')}</th>
                  <th className="num">{t('cashFlowMethod.direct')}</th>
                  <th className="num">{t('difference')}</th>
                </tr>
              </thead>
              <tbody>
                {activities.map((a) => {
                  const diff = Number(check.indirect[a]) - Number(check.direct[a])
                  return (
                    <tr key={a}>
                      <td>{t(`cashFlowActivityName.${a}`)}</td>
                      <td className="num">{m(check.indirect[a])}</td>
                      <td className="num">{m(check.direct[a])}</td>
                      <td className={`num ${same(diff, 0) ? '' : 'reduce'}`}>{same(diff, 0) ? '—' : m(diff)}</td>
                    </tr>
                  )
                })}
                <tr className="total">
                  <td><strong>{t('cashFlowTotal')}</strong></td>
                  <td className="num"><strong>{m(check.indirect.total)}</strong></td>
                  <td className="num"><strong>{m(check.direct.total)}</strong></td>
                  <td className="num"><strong>{same(check.indirect.total, check.direct.total) ? '✓' : m(check.indirect.total - check.direct.total)}</strong></td>
                </tr>
              </tbody>
            </table>
          </div>

          {check.cross_count === 0 ? (
            <p className="exito">✓ {t('cashFlowNoCross')}</p>
          ) : (
            <>
              <h3>{t('cashFlowCrossTitle').replace('{n}', check.cross_count)}</h3>
              <p className="ayuda">{t('cashFlowCrossHelp')}</p>
              <div className="tabla-ancha" tabIndex={0} role="region" aria-label={t('cashFlowCrossTitle').replace('{n}', check.cross_count)}>
                <table className="informe">
                  <thead>
                    <tr>
                      <th>{t('entry')}</th><th>{t('date')}</th><th>{t('description')}</th>
                      {activities.map((a) => <th key={a} className="num">{a}</th>)}
                    </tr>
                  </thead>
                  <tbody>
                    {check.cross_entries.map((c) => (
                      <tr key={c.entry_no}>
                        <td>{c.entry_no}</td>
                        <td>{c.date}</td>
                        <td>{c.description}</td>
                        {activities.map((a) => <td key={a} className="num">{c.activities[a] != null ? m(c.activities[a]) : ''}</td>)}
                      </tr>
                    ))}
                    <tr className="total">
                      <td colSpan={3}><strong>{t('cashFlowCrossExplains')}</strong></td>
                      {activities.map((a) => <td key={a} className="num"><strong>{m(check.cross_total[a])}</strong></td>)}
                    </tr>
                  </tbody>
                </table>
              </div>
              {check.cross_count > check.cross_entries.length && (
                <p className="ayuda">{t('cashFlowCrossMore').replace('{n}', check.cross_count - check.cross_entries.length)}</p>
              )}
            </>
          )}
        </section>
      )}
      {check && <AskAnalyst />}
    </>
  )
}
