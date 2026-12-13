import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money } from '../format'
import { quantity } from '../costs'
import { workDate } from '../workDate'
import { companyPath } from '../router'
import { useNotice } from '../notice'
import { monthEnd, activeIn } from '../payroll'
import { barWidth, hoursGrid, hoursRows, hoursTotals, squares } from '../nomina'
import Link from './Link'
import Empty from './Empty'
import ErrorBox from './ErrorBox'
import Loading from './Loading'

// v0.77.0 · HORAS POR CENTRO (ADR 0088): una rejilla empleado × centro de coste con las horas normales y extra del mes.
// Las horas extra van a la nómina (erp.payslip_calc las lee de aquí) y todas sirven para repartir el coste de cada
// trabajador (bruto + Seguridad Social de la empresa) entre centros. Con la nómina del mes contabilizada, la rejilla
// queda de solo lectura y debajo sale el coste por centro, que suma lo mismo que la 640 + 642 de la nómina.
export default function PayrollHours({ company, readOnly }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [month, setMonth] = useState(() => workDate(company).slice(0, 7))
  const [employees, setEmployees] = useState(null)
  const [centers, setCenters] = useState([])
  const [grid, setGrid] = useState({})
  const [posted, setPosted] = useState(false)
  const [zoom, setZoom] = useState(null)
  const [dirty, setDirty] = useState(false)
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const m = (v) => money(v, language)
  const q = (v) => quantity(v, language)
  const period = monthEnd(month)
  const nameOf = (x) => (language === 'en' ? x.name_en || x.name : x.name)

  async function load() {
    const [e, c, h, r] = await Promise.all([
      supabase.from('employees').select('id, code, name, hire_date, end_date, agreement_group').eq('company_id', company.id).order('code'),
      supabase.from('cost_centers').select('id, code, name, name_en, kind, sort').eq('company_id', company.id).neq('kind', 'scrap').order('sort'),
      supabase.from('payroll_hours').select('*').eq('company_id', company.id).eq('period', period),
      supabase.from('payroll_runs').select('id').eq('company_id', company.id).eq('period', period).eq('status', 'posted'),
    ])
    const bad = e.error || c.error || h.error || r.error
    if (bad) return setError(bad.code === 'PGRST205' || bad.code === '42P01' ? t('nomi.dbMissing') : bad.message)
    setEmployees(e.data ?? []); setCenters(c.data ?? []); setGrid(hoursGrid(h.data ?? [], c.data ?? [])); setDirty(false)
    const isPosted = (r.data ?? []).length > 0
    setPosted(isPosted)
    if (isPosted) {
      const [y, mm] = month.split('-')
      const d = await supabase.rpc('personnel_drilldown', { p_company: company.id, p_from: `${y}-${mm}-01`, p_to: period })
      setZoom(d.error ? null : d.data?.runs?.find((x) => String(x.period) === period) ?? null)
    } else setZoom(null)
  }
  useEffect(() => { Promise.resolve().then(() => load()) }, [company.id, month])   // eslint-disable-line react-hooks/exhaustive-deps

  if (error) return <section className="tarjeta"><h2>{t('nomi.hours.title')}</h2><ErrorBox error={error} company={company} /></section>
  if (employees === null) return <Loading />

  const active = employees.filter((e) => activeIn(e, month))
  const totals = hoursTotals(grid, active, centers)
  const editable = !readOnly && !posted
  const set = (emp, code, k, v) => {
    setDirty(true)
    setGrid((g) => ({ ...g, [emp]: { ...(g[emp] ?? {}), [code]: { normal: '', extra: '', kind: 'ordinary', ...(g[emp]?.[code] ?? {}), [k]: v } } }))
  }
  async function save() {
    setBusy(true)
    const { data, error: e } = await supabase.rpc('save_payroll_hours', { p: { company_id: company.id, period, rows: hoursRows(grid) } })
    setBusy(false); setConfirming(false)
    if (e) return notice.error(e, { company })
    notice.success({ title: t('nomi.hours.savedTitle'), lines: [t('nomi.hours.savedRows').replace('{n}', data ?? 0), t('nomi.hours.savedHelp')] })
    load()
  }
  const maxCenter = zoom ? Math.max(...zoom.centers.map((c) => Number(c.amount)), 0) : 0

  return (
    <>
      <section className="tarjeta horas-centro ancho">
        <div className="escandallo-cabecera">
          <div>
            <h2>{t('nomi.hours.title')}</h2>
            <p className="ayuda">{t('nomi.hours.intro')}</p>
          </div>
          <label>{t('nom.month')}<input type="month" value={month} onChange={(e) => e.target.value && setMonth(e.target.value)} /></label>
        </div>
        {posted && <p className="aviso-suave">🔒 {t('nomi.hours.locked')}</p>}
        {active.length === 0 ? <Empty icon="👥" text={t('nomi.hours.noEmployees')} action={t('nomi.slip.emptyAction')} to={companyPath(company.id, 'payroll')} />
          : centers.length === 0 ? <Empty icon="🏭" text={t('nomi.hours.noCenters')} action={t('nomi.hours.noCentersAction')} to={companyPath(company.id, 'cost_centers')} /> : (<>
          <div className="tabla-ancha" tabIndex={0} role="region" aria-label={t('nomi.hours.title')}>
            <table className="rejilla-horas">
              <thead><tr>
                <th scope="col">{t('nom.col.employee')}</th>
                {centers.map((c) => <th key={c.code} scope="col" className="num" title={nameOf(c)}><span className="codigo">{c.code}</span><small>{nameOf(c)}</small></th>)}
                <th scope="col" className="num">{t('nomi.hours.total')}</th>
              </tr></thead>
              <tbody>
                {active.map((e) => (
                  <tr key={e.id}>
                    <th scope="row">{e.name}<small>{e.code}</small></th>
                    {centers.map((c) => {
                      const cell = grid[e.id]?.[c.code] ?? { normal: '', extra: '' }
                      const has = Number(cell.normal) > 0 || Number(cell.extra) > 0
                      return (
                        <td key={c.code} className={has ? 'num con-horas' : 'num'}>
                          {editable ? (<>
                            <input inputMode="decimal" aria-label={t('nomi.hours.normalAria').replace('{e}', e.name).replace('{c}', c.code)} value={cell.normal}
                                   placeholder="0" onChange={(ev) => set(e.id, c.code, 'normal', ev.target.value)} />
                            <input inputMode="decimal" className="extra" aria-label={t('nomi.hours.extraAria').replace('{e}', e.name).replace('{c}', c.code)} value={cell.extra}
                                   placeholder={t('nomi.hours.extraPh')} onChange={(ev) => set(e.id, c.code, 'extra', ev.target.value)} />
                          </>) : has ? (<>
                            <strong>{q(cell.normal || 0)} h</strong>
                            {Number(cell.extra) > 0 && <span className="horas-extra">+{q(cell.extra)} h {t('nomi.hours.extraShort')}</span>}
                          </>) : <span className="vacio-celda">·</span>}
                        </td>)
                    })}
                    <td className="num"><strong>{q(totals.byEmployee[e.id]?.normal ?? 0)} h</strong>
                      {(totals.byEmployee[e.id]?.extra ?? 0) > 0 && <span className="horas-extra">+{q(totals.byEmployee[e.id].extra)} h</span>}</td>
                  </tr>))}
                <tr className="total">
                  <th scope="row">{t('nomi.hours.total')}</th>
                  {centers.map((c) => <td key={c.code} className="num">{totals.byCenter[c.code] ? `${q(totals.byCenter[c.code])} h` : '—'}</td>)}
                  <td className="num"><strong>{q(totals.total)} h</strong></td>
                </tr>
              </tbody>
            </table>
          </div>
          <p className="ayuda">{t('nomi.hours.help')}</p>
          {editable && (confirming ? (
            <div className="anular">
              <p>{t('nomi.hours.confirm').replace('{n}', hoursRows(grid).length).replace('{h}', q(totals.total))}</p>
              <div className="fila">
                <button type="button" className="secundario" onClick={() => setConfirming(false)}>{t('cancel')}</button>
                <button type="button" disabled={busy} onClick={save}>{t('nomi.hours.save')}</button>
              </div>
            </div>
          ) : <button type="button" disabled={busy || !dirty} onClick={() => setConfirming(true)}>{t('nomi.hours.save')}</button>)}
        </>)}
      </section>

      {zoom && (
        <section className="tarjeta ancho">
          <h2>{t('nomi.hours.costTitle')}</h2>
          <p className="ayuda">{t('nomi.hours.costIntro')}</p>
          <ul className="barras-zoom">
            {zoom.centers.map((c) => (
              <li key={c.center_code ?? 'none'} className="barra-zoom fija">
                <span className="barra-texto">{c.center_code ? <><span className="codigo">{c.center_code}</span> {language === 'en' ? c.center_en || c.center : c.center}</> : t('nomi.zoom.noCenter')}
                  <small>{q(c.hours)} h</small></span>
                <span className="barra-pista"><span className="barra-relleno centro" style={{ width: `${barWidth(c.amount, maxCenter)}%` }} /></span>
                <span className="barra-importe">{m(c.amount)}</span>
              </li>))}
          </ul>
          <p className={`cuadre ${squares(zoom.centers_diff) ? 'ok' : 'descuadre'}`} role="status">
            {squares(zoom.centers_diff) ? '✓ ' : '⚠ '}{t('nomi.hours.costCheck').replace('{c}', m(zoom.centers_total)).replace('{t}', m(zoom.total))}
          </p>
          <Link to={companyPath(company.id, `personnel/${month}`)} className="boton secundario">{t('nomi.hours.toZoom')}</Link>
        </section>)}
    </>
  )
}
