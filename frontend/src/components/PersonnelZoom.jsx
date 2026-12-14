import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { quantity } from '../costs'
import { workDate } from '../workDate'
import { companyPath } from '../router'
import { barWidth, lineFormula, receiptBlocks, squares, zoomPeriod } from '../nomina'
import Link from './Link'
import Empty from './Empty'
import ErrorBox from './ErrorBox'
import Loading from './Loading'

// El cuadre de un nivel con el de arriba (diferencia 0 = cuadra)
function Check({ diff, what, t, m }) {
  return (
    <p className={`cuadre ${squares(diff) ? 'ok' : 'descuadre'}`} role="status">
      {squares(diff) ? `✓ ${t('nomi.zoom.ok').replace('{w}', what)}` : `⚠ ${t('nomi.zoom.off').replace('{w}', what).replace('{d}', m(diff))}`}
    </p>)
}
// Un nivel del zoom: un panel numerado
function Level({ n, title, children }) {
  return (
    <section className="tarjeta zoom-nivel ancho">
      <h3><span className="zoom-numero" aria-hidden="true">{n}</span> {title}</h3>
      {children}
    </section>)
}

// v0.77.0 · ZOOM EN GASTOS DE PERSONAL (ADR 0088): de la partida 6 de la PyG al trabajador, el concepto y las horas,
// con un panel por nivel que se abre al pulsar el de arriba y el cuadre visible en cada uno (diferencia 0 = cuadra).
// Lo calcula erp.personnel_drilldown (0116): PyG → cuentas 640 / 642 → asiento → nóminas → conceptos → horas por centro.
export default function PersonnelZoom({ company, initial }) {
  const { t, language } = useI18n()
  const [period, setPeriod] = useState(() => initial || workDate(company).slice(0, 7))
  const [data, setData] = useState(null)
  const [error, setError] = useState('')
  const [path, setPath] = useState({})          // { account, entry, employee, concept }
  const m = (v) => money(v, language)
  const q = (v) => quantity(v, language)
  const p = (v) => `${Number(v).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { minimumFractionDigits: 2, maximumFractionDigits: 2 })} %`
  const nameOf = (x, k = 'name') => (language === 'en' ? x[`${k}_en`] || x[k] : x[k])
  const year = String(period).slice(0, 4)
  const range = zoomPeriod(period)
  const whenLabel = /^\d{4}$/.test(String(period)) ? t('nomi.zoom.wholeYear').replace('{y}', period)
    : new Date(`${period}-01T00:00:00Z`).toLocaleDateString(language === 'en' ? 'en-GB' : 'es-ES', { month: 'long', year: 'numeric', timeZone: 'UTC' })

  useEffect(() => {
    if (!range) return
    let alive = true
    supabase.rpc('personnel_drilldown', { p_company: company.id, p_from: range.from, p_to: range.to }).then(({ data: d, error: e }) => {
      if (!alive) return
      if (e) return setError(e.code === 'PGRST202' || e.code === '42883' ? t('nomi.dbMissing') : e.message)
      setError(''); setData({ period, ...d }); setPath({})
    })
    return () => { alive = false }
  }, [company.id, period])   // eslint-disable-line react-hooks/exhaustive-deps

  const picker = (
    <div className="escandallo-cabecera">
      <div>
        <h2>{t('nomi.zoom.title')}</h2>
        <p className="ayuda">{t('nomi.zoom.intro')}</p>
      </div>
      <div className="fila">
        <label>{t('nom.month')}<input type="month" value={/^\d{4}$/.test(period) ? '' : period} onChange={(e) => e.target.value && setPeriod(e.target.value)} /></label>
        <button type="button" className={/^\d{4}$/.test(period) ? 'activa' : 'secundario'} onClick={() => setPeriod(year)}>{t('nomi.zoom.yearButton').replace('{y}', year)}</button>
      </div>
    </div>)

  if (error) return <section className="tarjeta">{picker}<ErrorBox error={error} company={company} /></section>
  if (!data || data.period !== period) return <section className="tarjeta">{picker}<Loading /></section>

  const accounts = data.accounts?.items ?? []
  const entries = data.entries?.items ?? []
  const runs = data.runs ?? []
  const pyg = Number(data.pyg?.amount ?? 0)
  if (pyg === 0 && entries.length === 0) return (
    <section className="tarjeta">{picker}<Empty icon="👥" text={t('nomi.zoom.empty').replace('{p}', whenLabel)} help={t('nomi.zoom.emptyHelp')} /></section>)

  const acc = accounts.find((a) => a.account === path.account)
  const entriesOf = acc ? entries.filter((e) => Number(e.by_account?.[acc.account] ?? 0) !== 0) : []
  const entry = entries.find((e) => e.entry_id === path.entry)
  const run = entry ? runs.find((r) => r.run_id === entry.run_id) : null
  const slip = run?.payslips?.find((s) => s.employee_id === path.employee)
  const blocks = slip ? receiptBlocks(slip.lines ?? []) : null
  const conceptLine = slip?.lines?.find((l, i) => `${l.section}-${l.concept}-${i}` === path.concept)
  const maxAcc = Math.max(...accounts.map((a) => Math.abs(Number(a.amount))), 0)
  const maxSlip = run ? Math.max(...run.payslips.map((s) => Number(s.cost)), 0) : 0
  const go = (level, value) => setPath((x) => {
    const keys = ['account', 'entry', 'employee', 'concept']
    const out = {}
    for (const k of keys.slice(0, keys.indexOf(level))) out[k] = x[k]
    if (value !== undefined) out[level] = value
    return out
  })
  const crumbs = [{ key: 'top', text: t('nomi.zoom.crumbPyg').replace('{p}', whenLabel), on: () => setPath({}) }]
  if (acc) crumbs.push({ key: 'acc', text: acc.account, on: () => go('entry') })
  if (entry) crumbs.push({ key: 'entry', text: t('nomi.zoom.crumbEntry').replace('{n}', entry.entry_no ?? '—'), on: () => go('employee') })
  if (slip) crumbs.push({ key: 'emp', text: slip.name, on: () => go('concept') })
  if (conceptLine) crumbs.push({ key: 'con', text: conceptLabel(conceptLine), on: () => {} })

  function conceptLabel(l) {
    if (l.section === 'earning' && l.concept === 'base_salary') return t('nomi.c.base_salary')
    if (l.name && l.section !== 'base') return nameOf(l)
    const k = `nomi.c.${l.concept}`
    return t(k) === k ? t(`baja.c.${l.concept}`) : t(k)   // conceptos del finiquito (v0.79.0)
  }
  return (
    <>
      <section className="tarjeta zoom-personal ancho">
        {picker}
        <nav className="migas-zoom" aria-label={t('nomi.zoom.crumbsAria')}>
          {crumbs.map((c, i) => (
            <span key={c.key}>
              {i > 0 && <span className="migas-flecha" aria-hidden="true"> → </span>}
              {i < crumbs.length - 1 ? <button type="button" className="enlace" onClick={c.on}>{c.text}</button> : <strong>{c.text}</strong>}
            </span>))}
        </nav>
        <div className="zoom-cifra">
          <span>{t('nomi.zoom.p6')}</span>
          <strong>{m(pyg)} €</strong>
          <small>{t('nomi.zoom.p6Help')}</small>
        </div>
      </section>

      <Level n={1} title={t('nomi.zoom.l1')}>
        <p className="ayuda">{t('nomi.zoom.l1Help')}</p>
        <ul className="barras-zoom">
          {accounts.map((a) => (
            <li key={a.account}>
              <button type="button" className={path.account === a.account ? 'barra-zoom activa' : 'barra-zoom'} onClick={() => go('account', a.account)}
                      aria-pressed={path.account === a.account}>
                <span className="barra-texto"><span className="codigo">{a.account}</span> {nameOf(a)}</span>
                <span className="barra-pista"><span className={`barra-relleno c${a.account}`} style={{ width: `${barWidth(a.amount, maxAcc)}%` }} /></span>
                <span className="barra-importe">{m(a.amount)}</span>
              </button>
            </li>))}
        </ul>
        <Check t={t} m={m} diff={data.accounts.diff} what={t('nomi.zoom.w1')} />
      </Level>

      {acc && (
        <Level n={2} title={t('nomi.zoom.l2').replace('{a}', acc.account)}>
          <ul className="barras-zoom">
            {entriesOf.map((e) => (
              <li key={e.entry_id}>
                <button type="button" className={path.entry === e.entry_id ? 'barra-zoom activa' : 'barra-zoom'} onClick={() => go('entry', e.entry_id)}
                        aria-pressed={path.entry === e.entry_id}>
                  <span className="barra-texto">{shortDate(e.date)} · {e.description}
                    <small>{e.run_id ? t('nomi.zoom.withPayroll') : t('nomi.zoom.noPayroll')}</small></span>
                  <span className="barra-pista"><span className={`barra-relleno c${acc.account}`} style={{ width: `${barWidth(e.by_account[acc.account], acc.amount)}%` }} /></span>
                  <span className="barra-importe">{m(e.by_account[acc.account])}</span>
                </button>
              </li>))}
          </ul>
          <Check t={t} m={m} diff={data.entries.diff} what={t('nomi.zoom.w2')} />
        </Level>)}

      {entry && (
        <Level n={3} title={t('nomi.zoom.l3').replace('{n}', entry.entry_no ?? '—')}>
          <p className="ayuda">
            {Object.entries(entry.by_account).map(([k, v]) => `${k} ${m(v)}`).join(' + ')} = {m(entry.amount)} ·{' '}
            <Link to={companyPath(company.id, `asiento/${entry.year}/${entry.entry_no}`)}>{t('nomi.zoom.openEntry')}</Link>
          </p>
          {!run ? <p className="aviso-suave">{t('nomi.zoom.manualEntry')}</p> : (<>
            <ul className="barras-zoom">
              {run.payslips.map((s) => (
                <li key={s.employee_id}>
                  <button type="button" className={path.employee === s.employee_id ? 'barra-zoom activa' : 'barra-zoom'} onClick={() => go('employee', s.employee_id)}
                          aria-pressed={path.employee === s.employee_id}>
                    <span className="barra-texto">{s.name}<small>{run.kind === 'termination' ? t('nomi.zoom.termination') : t(`nom.contract.${s.contract_type}`)}</small></span>
                    <span className="barra-pista">
                      <span className="barra-relleno c640" style={{ width: `${barWidth(Number(s.gross) - Number(s.indemnity ?? 0), maxSlip)}%` }} title={`640 ${m(Number(s.gross) - Number(s.indemnity ?? 0))}`} />
                      {Number(s.indemnity) > 0 && <span className="barra-relleno c641" style={{ width: `${barWidth(s.indemnity, maxSlip)}%` }} title={`641 ${m(s.indemnity)}`} />}
                      <span className="barra-relleno c642" style={{ width: `${barWidth(s.ss_employer, maxSlip)}%` }} title={`642 ${m(s.ss_employer)}`} />
                    </span>
                    <span className="barra-importe">{m(s.cost)}</span>
                  </button>
                </li>))}
            </ul>
            <p className="leyenda-zoom"><i className="muestra c640" /> {t('nomi.zoom.gross640')}{run.kind === 'termination' && <> · <i className="muestra c641" /> {t('nomi.zoom.ind641')}</>} · <i className="muestra c642" /> {t('nomi.zoom.ss642')}</p>
            <Check t={t} m={m} diff={run.diff} what={t('nomi.zoom.w3')} />
          </>)}
        </Level>)}

      {slip && blocks && (
        <Level n={4} title={t('nomi.zoom.l4').replace('{n}', slip.name)}>
          <div className="recibo-bloques">
            {[['earnings', [...blocks.earnings, ...(slip.lines ?? []).filter((l) => l.section === 'indemnity')], slip.gross, slip.earnings_total], ['employer', blocks.employer, slip.ss_employer, slip.employer_total]].map(([k, list, top, total]) => (
              <div key={k} className="recibo-bloque">
                <h4>{t(`nomi.zoom.block_${k}${k === 'earnings' && Number(slip.indemnity) > 0 ? '641' : ''}`)} <small>{m(total)}</small></h4>
                <ul className="lista-conceptos">
                  {list.map((l) => {
                    const id = `${l.section}-${l.concept}-${slip.lines.indexOf(l)}`
                    return (
                      <li key={id}>
                        <button type="button" className={path.concept === id ? 'concepto-zoom activo' : 'concepto-zoom'} onClick={() => go('concept', id)} aria-pressed={path.concept === id}>
                          <span>{conceptLabel(l)}{lineFormula(l, { m, q, p }) && <small>{lineFormula(l, { m, q, p })}</small>}</span>
                          <strong>{m(l.amount)}</strong>
                        </button>
                      </li>)
                  })}
                </ul>
                <Check t={t} m={m} diff={Number(top) - Number(total)} what={t(`nomi.zoom.w4_${k}`)} />
              </div>))}
          </div>
          <p className="ayuda">{t('nomi.zoom.l4Help')} <Link to={companyPath(company.id, run.kind === 'termination' ? 'payroll_termination' : `payroll_slip/${String(run.period).slice(0, 7)}`)}>{t(run.kind === 'termination' ? 'nomi.zoom.openFiniquito' : 'nomi.zoom.openSlip')}</Link></p>
        </Level>)}

      {slip && (
        <Level n={5} title={t('nomi.zoom.l5').replace('{n}', slip.name)}>
          {conceptLine && <p className="aviso-suave">{t(`nomi.zoom.conceptNote_${conceptLine.concept === 'overtime' ? 'overtime' : 'other'}`)
            .replace('{c}', conceptLabel(conceptLine)).replace('{m}', m(conceptLine.amount))}</p>}
          {(slip.hours ?? []).length === 0 ? <p className="aviso-suave">{t('nomi.zoom.noHours')}</p> : (
            <ul className="barras-zoom">
              {slip.hours.map((h) => (
                <li key={h.center_code} className="barra-zoom fija">
                  <span className="barra-texto"><span className="codigo">{h.center_code}</span> {nameOf(h, 'center')}
                    <small>{t('nomi.zoom.hoursLine').replace('{h}', q(h.normal_hours))}{Number(h.extra_hours) > 0 ? ` + ${t('nomi.zoom.extraLine').replace('{h}', q(h.extra_hours))}` : ''}</small></span>
                  <span className="barra-pista"><span className="barra-relleno centro" style={{ width: `${barWidth(h.amount, slip.cost)}%` }} /></span>
                  <span className="barra-importe">{m(h.amount)}</span>
                </li>))}
            </ul>)}
          <h4>{t('nomi.zoom.allCenters')}</h4>
          <ul className="barras-zoom">
            {run.centers.map((c) => (
              <li key={c.center_code ?? 'none'} className="barra-zoom fija">
                <span className="barra-texto">{c.center_code ? <><span className="codigo">{c.center_code}</span> {nameOf(c, 'center')}</> : t('nomi.zoom.noCenter')}
                  <small>{t('nomi.zoom.hoursLine').replace('{h}', q(c.hours))}</small></span>
                <span className="barra-pista"><span className="barra-relleno centro" style={{ width: `${barWidth(c.amount, Math.max(...run.centers.map((x) => Number(x.amount))))}%` }} /></span>
                <span className="barra-importe">{m(c.amount)}</span>
              </li>))}
          </ul>
          <Check t={t} m={m} diff={run.centers_diff} what={t('nomi.zoom.w5')} />
          <p className="ayuda">{t('nomi.zoom.l5Help')}</p>
        </Level>)}
    </>
  )
}
