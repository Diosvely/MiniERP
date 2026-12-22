import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money, shortDate, taxLabel } from '../format'
import { useNotice } from '../notice'
import { monthLabel } from '../costs'
import { hoursBill } from '../services'
import { canWriteIn, pctText, usePeriod, useRpc } from '../retailKit'
import { companyPath } from '../router'
import { Confirm, Failure, Figure, PeriodBar } from './Retail'
import Link from './Link'
import Loading from './Loading'

// v0.96.0 · EMPRESAS DE SERVICIOS (ADR 0107): cuatro pantallas para quien vende horas o cobra cuotas. «Partes de horas»: quién
// trabajó, en qué y para quién, y lo hecho sin facturar. «Facturas periódicas»: las cuotas del mes, de una vez. «Suplidos»: lo
// pagado en nombre del cliente. «Rentabilidad por cliente»: ingresos menos lo que cuestan las horas. Todo se calcula en SQL (0135).
const num = (v) => Number(String(v ?? '').replace(',', '.'))
const nameOf = (x, language) => (language === 'en' && x?.name_en ? x.name_en : x?.name)
const lastDay = (year, month) => new Date(Date.UTC(year, month, 0)).toISOString().slice(0, 10)
const hoursText = (v, language) => Number(v ?? 0).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { maximumFractionDigits: 2, useGrouping: 'always' })
const cap = (s) => s.charAt(0).toUpperCase() + s.slice(1)

function useSave(company) {
  const notice = useNotice()
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  async function run(fn, args, done) {
    setBusy(true)
    const { data, error } = await supabase.rpc(fn, args)
    setBusy(false); setConfirming(false)
    if (error) return notice.error(error, { company })
    notice.success(done(data))
  }
  return { confirming, setConfirming, busy, run }
}

function Action({ save, label, text, valid, onOk }) {
  return save.confirming
    ? <Confirm busy={save.busy} label={label} text={text} onCancel={() => save.setConfirming(false)} onOk={onOk} />
    : <button type="button" disabled={!valid || save.busy} onClick={() => save.setConfirming(true)}>{label}</button>
}

// Los clientes y los impuestos de venta de la empresa, para los formularios
function useSalesData(company) {
  const [state, setState] = useState({ customers: [], taxes: [], withholdings: [] })
  useEffect(() => {
    let alive = true
    Promise.all([
      supabase.from('v_partners').select('id, name, partner_type, account_no, blocked').eq('company_id', company.id).in('partner_type', ['customer', 'debtor']).order('name'),
      supabase.from('v_tax_setup').select('tax_code, tax_type, rate_pct, rate_category, description, description_en').eq('company_id', company.id).eq('blocked', false).order('rate_pct', { ascending: false }),
      supabase.from('v_withholding_setup').select('withholding_code, rate_pct, description, description_en').eq('company_id', company.id).eq('blocked', false).order('rate_pct'),
    ]).then(([p, x, w]) => {
      if (!alive) return
      setState({ customers: (p.data ?? []).filter((r) => !r.blocked), withholdings: w.data ?? [],
        taxes: (x.data ?? []).filter((r) => !['reverse_charge', 'reverse_charge_sale', 'intra_eu_acquisition', 'export', 'intra_eu'].includes(r.rate_category)) })
    })
    return () => { alive = false }
  }, [company.id])
  return state
}

const Customer = ({ t, value, onChange, list }) => (
  <label>{t('srv.col.customer')}<select value={value} onChange={onChange}><option value="">—</option>{list.map((x) => <option key={x.id} value={x.id}>{x.account_no} · {x.name}</option>)}</select></label>)
const Tax = ({ t, language, value, onChange, list }) => (
  <label>{t('srv.col.tax')}<select value={value} onChange={onChange}><option value="">—</option>{list.map((x) => <option key={x.tax_code} value={x.tax_code}>{taxLabel(x, t, language)}</option>)}</select></label>)

// ---------------------------------------------------------------------------------------------------------------------
// PARTES DE HORAS
export function Timesheets({ company, readOnly }) {
  const { t, language } = useI18n()
  const period = usePeriod(company)
  const [reload, setReload] = useState(0)
  const end = useSave(company)
  const { data, error, loaded } = useRpc('timesheets_month', { p_company: company.id, p_year: period.year, p_month: period.month }, [company.id, period.year, period.month, reload])
  if (error) return <Failure title={t('srv.ts.title')} error={error} company={company} />
  if (!loaded || !period.year) return <Loading />
  const m = (v) => money(v, language)
  const h = (v) => hoursText(v, language)
  const when = monthLabel(period.year, period.month, language)
  const staff = data?.staff ?? []
  const jobs = data?.jobs ?? []
  const bills = data?.bills ?? []
  const last = data?.last_entries ?? []
  const billable = staff.reduce((s, x) => s + Number(x.billable), 0)
  const available = staff.reduce((s, x) => s + Number(x.available), 0)
  const pending = jobs.reduce((s, x) => s + Number(x.pending_standard ?? 0), 0)
  const toPost = Number(data?.to_post ?? 0)
  const canWrite = canWriteIn(company, readOnly)
  const refresh = () => setReload((x) => x + 1)
  const worked = jobs.filter((x) => Number(x.hours) > 0 || Number(x.pending_hours) > 0)
  const calc = () => end.run('wip_month_end', { p_company: company.id, p_year: period.year, p_month: period.month }, (r) => {
    refresh()
    return { title: t('srv.ts.end.saved').replace('{m}', when), lines: [t('srv.ts.end.savedLine').replace('{a}', m(r.wip)),
      r.entries.length ? t('srv.entries').replace('{e}', r.entries.join(', ')) : t('srv.noEntries')] }
  })
  return (
    <>
      <section className="tarjeta ancho">
        <h2>{t('srv.ts.title')}</h2>
        <p className="ayuda">{t('srv.ts.intro')}</p>
        <PeriodBar period={period} />
        {staff.length === 0 && <p>{t('srv.ts.noStaff')}</p>}
        {staff.length > 0 && (
          <div className="comercio-cifras">
            <Figure label={t('srv.ts.billable')} value={h(billable)} help={t('srv.ts.billableHelp').replace('{a}', h(available))} />
            <Figure label={t('srv.ts.utilization')} value={pctText(available > 0 ? billable / available * 100 : null, language)} help={t('srv.ts.utilizationHelp')} />
            <Figure label={t('srv.ts.pending')} value={`${m(pending)} €`} help={t('srv.ts.pendingHelp')} />
          </div>)}
        {staff.length > 0 && <StaffBars staff={staff} />}
        {worked.length > 0 && (
          <div className="tabla-ancha">
            <table className="tabla-costes">
              <caption>{t('srv.ts.byJob').replace('{m}', when)}</caption>
              <thead><tr><th>{t('srv.col.job')}</th><th className="num">{t('srv.col.hours')}</th><th className="num">{t('srv.col.pendingHours')}</th><th className="num">{t('srv.col.standard')}</th></tr></thead>
              <tbody>{worked.map((x) => (
                <tr key={x.id}><td>{nameOf(x, language)}<br /><small className="ayuda">{t(`srv.kind.${x.kind}`)}{x.customer ? ` · ${x.customer}` : ''}</small></td><td className="num">{h(x.hours)}</td>
                  <td className="num">{x.kind === 'hourly' ? h(x.pending_hours) : '—'}</td><td className="num">{x.kind === 'hourly' ? m(x.pending_standard) : '—'}</td></tr>))}</tbody>
            </table>
          </div>)}
        {!data?.later && toPost > 0 && <p className="aviso-suave">{t('srv.ts.end.toPost').replace('{m}', when)}</p>}
        {!data?.later && toPost > 0 && canWrite && <Action save={end} valid onOk={calc} label={t('srv.ts.end.run').replace('{m}', when)}
          text={t('srv.ts.end.confirm').replace('{m}', when).replace('{a}', m(pending))} />}
        {bills.length > 0 && (
          <div className="tabla-ancha">
            <table className="tabla-costes">
              <caption>{t('srv.ts.bills').replace('{m}', when)}</caption>
              <thead><tr><th>{t('srv.col.invoice')}</th><th className="num">{t('srv.col.hours')}</th><th className="num">{t('srv.col.standard')}</th><th className="num">{t('srv.col.billed')}</th><th className="num">{t('srv.col.realization')}</th></tr></thead>
              <tbody>{bills.map((b) => (
                <tr key={b.invoice_no}><td>{b.invoice_no}<br /><small className="ayuda">{(language === 'en' && b.job_en) || b.job}</small></td><td className="num">{h(b.hours)}</td><td className="num">{m(b.standard)}</td><td className="num">{m(b.amount)}</td>
                  <td className={`num ${Number(b.realization) < 100 ? 'desfavorable' : 'favorable'}`}>{pctText(b.realization, language)}</td></tr>))}</tbody>
            </table>
          </div>)}
        {last.length > 0 && <LastEntries company={company} rows={last} total={data.entries} canWrite={canWrite} onDone={refresh} />}
        <p className="nota-fuente">{t('srv.ts.note')}</p>
      </section>
      {canWrite && staff.length > 0 && jobs.length > 0 && <NewTimesheet key={`t-${period.year}-${period.month}`} company={company} staff={staff} jobs={jobs.filter((x) => x.status === 'open')} date={lastDay(period.year, period.month)} onDone={refresh} />}
      {canWrite && jobs.some((x) => Number(x.pending_hours) > 0) && <BillHours key={`b-${period.month}-${reload}`} company={company} jobs={jobs.filter((x) => Number(x.pending_hours) > 0)} date={lastDay(period.year, period.month)} onDone={refresh} />}
      {canWrite && <NewJob company={company} onDone={refresh} />}
      {canWrite && <TeamSetup company={company} grades={data?.grades ?? []} year={period.year} onDone={refresh} />}
    </>
  )
}

// Las horas de cada persona: lo facturable, de lo que tiene disponible
function StaffBars({ staff }) {
  const { t, language } = useI18n()
  return (
    <div className="horas-equipo">
      <h3>{t('srv.ts.byPerson')}</h3>
      {staff.map((x) => {
        const label = t('srv.ts.personLine').replace('{b}', hoursText(x.billable, language)).replace('{a}', hoursText(x.available, language)).replace('{p}', pctText(x.utilization, language))
        return (
          <div key={x.id} className="horas-persona">
            <span className="quien">{x.name}<small className="ayuda">{(language === 'en' && x.grade_name_en) || x.grade_name}</small></span>
            <div className="pista" role="img" aria-label={`${x.name}: ${label}`}><div className="hecho" style={{ width: `${Math.min(100, Number(x.utilization))}%` }} /></div>
            <span className="cuanto">{label}</span>
          </div>)
      })}
    </div>
  )
}

function LastEntries({ company, rows, total, canWrite, onDone }) {
  const { t, language } = useI18n()
  const save = useSave(company)
  const [id, setId] = useState(null)
  const x = rows.find((r) => r.id === id)
  const onOk = () => save.run('delete_timesheet', { p: { company_id: company.id, id } }, () => {
    setId(null); onDone()
    return { title: t('srv.ts.del.saved'), lines: [t('srv.ts.del.savedLine')] }
  })
  return (
    <details className="detalle-horas">
      <summary>{t('srv.ts.last').replace('{n}', rows.length).replace('{t}', total)}</summary>
      <div className="tabla-ancha">
        <table className="tabla-costes">
          <thead><tr><th>{t('srv.col.date')}</th><th>{t('srv.col.person')}</th><th>{t('srv.col.job')}</th><th className="num">{t('srv.col.hours')}</th>{canWrite && <th />}</tr></thead>
          <tbody>{rows.map((r) => (
            <tr key={r.id}><td>{shortDate(r.date)}</td><td>{r.person}</td><td>{(language === 'en' && r.job_en) || r.job || t('srv.ts.internal')}{r.customer && <><br /><small className="ayuda">{r.customer}</small></>}{!r.billable && r.job && <><br /><small className="ayuda">{t('srv.ts.notBillable')}</small></>}</td>
              <td className="num">{hoursText(r.hours, language)}</td>
              {canWrite && <td>{r.billed ? <small className="ayuda">{t('srv.ts.billed')}</small>
                : <button type="button" className="enlace" disabled={save.busy} onClick={() => { setId(r.id); save.setConfirming(true) }}>{t('srv.ts.del.do')}</button>}</td>}</tr>))}</tbody>
        </table>
      </div>
      {save.confirming && x && <Confirm busy={save.busy} label={t('srv.ts.del.do')} text={t('srv.ts.del.confirm').replace('{h}', hoursText(x.hours, language)).replace('{n}', x.person).replace('{d}', shortDate(x.date))}
        onCancel={() => { save.setConfirming(false); setId(null) }} onOk={onOk} />}
    </details>
  )
}

function NewTimesheet({ company, staff, jobs, date, onDone }) {
  const { t, language } = useI18n()
  const save = useSave(company)
  const { customers } = useSalesData(company)
  const [f, setF] = useState({ staff: '', job: '', partner: '', date, hours: '', billable: true, note: '' })
  const set = (k) => (e) => setF((x) => ({ ...x, [k]: e.target.value }))
  const s = staff.find((x) => x.id === f.staff)
  const j = jobs.find((x) => x.id === f.job)
  const needsCustomer = j && !j.partner_id
  const valid = s && f.date && num(f.hours) > 0 && num(f.hours) <= 24 && (!needsCustomer || f.partner)
  const billable = Boolean(j) && f.billable
  const onOk = () => save.run('save_timesheet', { p: { company_id: company.id, staff_id: f.staff, job_id: f.job || null, partner_id: needsCustomer ? f.partner : null, date: f.date, hours: num(f.hours), billable, note: f.note } }, (r) => {
    setF((x) => ({ ...x, hours: '', note: '' })); onDone()
    return { title: t('srv.ts.new.saved').replace('{h}', hoursText(r.hours, language)).replace('{n}', r.person),
      lines: [r.billable ? t('srv.ts.new.savedLine').replace('{a}', money(r.standard, language)) : t('srv.ts.new.savedInternal'), t('srv.ts.new.savedDay').replace('{h}', hoursText(r.day_hours, language))] }
  })
  return (
    <section className="tarjeta ancho">
      <h3>{t('srv.ts.new.title')}</h3>
      <p className="ayuda">{t('srv.ts.new.help')}</p>
      <div className="fila formulario-almacen">
        <label>{t('srv.col.person')}<select value={f.staff} onChange={set('staff')}><option value="">—</option>{staff.map((x) => <option key={x.id} value={x.id}>{x.name}</option>)}</select></label>
        <label>{t('srv.col.date')}<input type="date" value={f.date} onChange={set('date')} /></label>
        <label>{t('srv.col.job')}<select value={f.job} onChange={set('job')}><option value="">{t('srv.ts.internal')}</option>{jobs.map((x) => <option key={x.id} value={x.id}>{nameOf(x, language)}</option>)}</select></label>
        {needsCustomer && <Customer t={t} value={f.partner} onChange={set('partner')} list={customers} />}
        <label>{t('srv.col.hours')}<input inputMode="decimal" value={f.hours} onChange={set('hours')} /></label>
        <label>{t('srv.col.note')}<input value={f.note} onChange={set('note')} /></label>
      </div>
      {j && <label className="casilla"><input type="checkbox" checked={f.billable} onChange={(e) => setF((x) => ({ ...x, billable: e.target.checked }))} /> {t('srv.ts.new.billable')}</label>}
      {valid && <p>{billable ? t('srv.ts.new.preview').replace('{a}', money(num(f.hours) * Number(s.rate), language)).replace('{r}', money(s.rate, language)) : t('srv.ts.new.previewInternal')}</p>}
      <Action save={save} label={t('srv.ts.new.save')} valid={valid} onOk={onOk}
        text={t('srv.ts.new.confirm').replace('{h}', hoursText(num(f.hours) || 0, language)).replace('{n}', s?.name ?? '').replace('{j}', j ? nameOf(j, language) : t('srv.ts.internal')).replace('{d}', shortDate(f.date))} />
    </section>
  )
}

// Facturar las horas pendientes: qué sale de la 4309, qué va al ingreso y qué realización queda
function BillHours({ company, jobs, date, onDone }) {
  const { t, language } = useI18n()
  const save = useSave(company)
  const { taxes, withholdings } = useSalesData(company)
  const [f, setF] = useState({ job: jobs[0].id, date, amount: '', tax: '', withholding: '' })
  const set = (k) => (e) => setF((x) => ({ ...x, [k]: e.target.value }))
  const m = (v) => money(v, language)
  const j = jobs.find((x) => x.id === f.job) ?? jobs[0]
  const tax = f.tax || j.tax_code || ''
  const x = hoursBill(f.amount, j.posted, j.pending_standard)
  const valid = f.date && x.base > 0 && tax
  const onOk = () => save.run('bill_hours', { p: { job_id: j.id, date: f.date, amount: x.base, tax_code: tax, withholding_code: f.withholding || null } }, (r) => {
    onDone()
    return { title: t('srv.bill.saved').replace('{i}', r.invoice_no), lines: [t('srv.bill.savedLine').replace('{e}', r.entry_no).replace('{a}', m(r.to_collect)), t('srv.bill.savedReal').replace('{p}', pctText(r.realization, language))] }
  })
  return (
    <section className="tarjeta ancho">
      <h3>{t('srv.bill.title')}</h3>
      <p className="ayuda">{t('srv.bill.help')}</p>
      <div className="fila formulario-almacen">
        <label>{t('srv.col.job')}<select value={j.id} onChange={set('job')}>{jobs.map((y) => <option key={y.id} value={y.id}>{nameOf(y, language)}</option>)}</select></label>
        <label>{t('srv.col.date')}<input type="date" value={f.date} onChange={set('date')} /></label>
        <label>{t('srv.col.amount')}<input inputMode="decimal" value={f.amount} placeholder={m(j.pending_standard)} onChange={set('amount')} /></label>
        <Tax t={t} language={language} value={tax} onChange={set('tax')} list={taxes} />
        {withholdings.length > 0 && <label>{t('srv.col.withholding')}<select value={f.withholding} onChange={set('withholding')}><option value="">{t('noWithholding')}</option>
          {withholdings.map((w) => <option key={w.withholding_code} value={w.withholding_code}>{(language === 'en' && w.description_en) || w.description}</option>)}</select></label>}
      </div>
      <p>{t('srv.bill.hours').replace('{h}', hoursText(j.pending_hours, language)).replace('{a}', m(j.pending_standard))}</p>
      {x.base > 0 && <p className={x.gap < 0 ? 'aviso-suave' : ''}>{t(x.gap < 0 ? 'srv.bill.less' : x.gap > 0 ? 'srv.bill.more' : 'srv.bill.same').replace('{a}', m(Math.abs(x.gap))).replace('{p}', pctText(x.realization, language))}
        {x.wip > 0 && ` ${t(x.income < 0 ? 'srv.bill.wipLess' : 'srv.bill.wipMore').replace('{w}', m(x.wip)).replace('{a}', m(Math.abs(x.income)))}`}</p>}
      <Action save={save} label={t('srv.bill.save')} valid={valid} onOk={onOk}
        text={t('srv.bill.confirm').replace('{h}', hoursText(j.pending_hours, language)).replace('{n}', nameOf(j, language)).replace('{a}', m(x.base)).replace('{d}', shortDate(f.date))} />
    </section>
  )
}

function NewJob({ company, onDone }) {
  const { t, language } = useI18n()
  const save = useSave(company)
  const { customers, taxes } = useSalesData(company)
  const empty = { code: '', name: '', kind: 'retainer', partner: '', tax: '' }
  const [f, setF] = useState(empty)
  const set = (k) => (e) => setF((x) => ({ ...x, [k]: e.target.value }))
  const valid = /^[0-9A-Za-z]{1,8}$/.test(f.code.trim()) && f.name.trim() && f.tax && (f.kind !== 'hourly' || f.partner)
  const onOk = () => save.run('save_service_job', { p: { company_id: company.id, code: f.code, name: f.name, kind: f.kind, partner_id: f.partner || null, tax_code: f.tax } }, (r) => {
    setF(empty); onDone()
    return { title: t('srv.job.saved').replace('{n}', f.name), lines: [t('srv.job.savedLine').replace('{a}', r.account_no)] }
  })
  return (
    <section className="tarjeta ancho">
      <h3>{t('srv.job.title')}</h3>
      <p className="ayuda">{t('srv.job.help')} <Link to={companyPath(company.id, 'contracts')} className="enlace">{t('srv.job.toContracts')} →</Link></p>
      <div className="fila formulario-almacen">
        <label>{t('srv.col.code')}<input value={f.code} maxLength="8" onChange={set('code')} /></label>
        <label>{t('srv.col.name')}<input value={f.name} onChange={set('name')} /></label>
        <label>{t('srv.col.kind')}<select value={f.kind} onChange={set('kind')}>{['retainer', 'hourly', 'other'].map((k) => <option key={k} value={k}>{t(`srv.kind.${k}`)}</option>)}</select></label>
        <Customer t={t} value={f.partner} onChange={set('partner')} list={customers} />
        <Tax t={t} language={language} value={f.tax} onChange={set('tax')} list={taxes} />
      </div>
      <p className="ayuda">{t(`srv.job.kindHelp.${f.kind}`)}</p>
      <Action save={save} label={t('srv.job.save')} valid={valid} onOk={onOk} text={t('srv.job.confirm').replace('{n}', f.name).replace('{k}', t(`srv.kind.${f.kind}`))} />
    </section>
  )
}

// El equipo: puestos (coste y tarifa) y personas
function TeamSetup({ company, grades, year, onDone }) {
  const { t, language } = useI18n()
  const rate = useSave(company); const person = useSave(company)
  const emptyRate = { code: '', name: '', from: `${year}-01-01`, cost: '', hours: '160', rate: '' }
  const emptyPerson = { code: '', name: '', grade: '', from: `${year}-01-01` }
  const [g, setG] = useState(emptyRate)
  const [p, setP] = useState(emptyPerson)
  const sg = (k) => (e) => setG((x) => ({ ...x, [k]: e.target.value }))
  const sp = (k) => (e) => setP((x) => ({ ...x, [k]: e.target.value }))
  const m = (v) => money(v, language)
  const code = (v) => /^[0-9A-Za-z]{1,8}$/.test(v.trim())
  const validG = code(g.code) && g.name.trim() && g.from && g.cost !== '' && num(g.cost) >= 0 && num(g.hours) > 0 && num(g.rate) > 0
  const validP = code(p.code) && p.name.trim() && p.grade && p.from
  const saveG = () => rate.run('save_rate_card', { p: { company_id: company.id, code: g.code, name: g.name, valid_from: g.from, monthly_cost: num(g.cost), monthly_hours: num(g.hours), standard_rate: num(g.rate) } }, () => {
    setG(emptyRate); onDone()
    return { title: t('srv.team.rateSaved').replace('{n}', g.name), lines: [t('srv.team.rateSavedLine').replace('{a}', m(num(g.rate))).replace('{d}', shortDate(g.from))] }
  })
  const saveP = () => person.run('save_service_staff', { p: { company_id: company.id, code: p.code, name: p.name, grade: p.grade, start_date: p.from } }, () => {
    setP(emptyPerson); onDone()
    return { title: t('srv.team.personSaved').replace('{n}', p.name), lines: [t('srv.team.personSavedLine')] }
  })
  return (
    <section className="tarjeta ancho">
      <h3>{t('srv.team.title')}</h3>
      <p className="ayuda">{t('srv.team.help')}</p>
      {grades.length > 0 && (
        <div className="tabla-ancha">
          <table className="tabla-costes">
            <thead><tr><th>{t('srv.col.grade')}</th><th className="num">{t('srv.col.monthlyCost')}</th><th className="num">{t('srv.col.monthlyHours')}</th><th className="num">{t('srv.col.rate')}</th></tr></thead>
            <tbody>{grades.map((x) => <tr key={x.code}><td>{nameOf(x, language)}</td><td className="num">{m(x.monthly_cost)}</td><td className="num">{hoursText(x.monthly_hours, language)}</td><td className="num">{m(x.standard_rate)}</td></tr>)}</tbody>
          </table>
        </div>)}
      <h4>{t('srv.team.rateTitle')}</h4>
      <div className="fila formulario-almacen">
        <label>{t('srv.col.code')}<input value={g.code} maxLength="8" onChange={sg('code')} /></label>
        <label>{t('srv.col.grade')}<input value={g.name} onChange={sg('name')} /></label>
        <label>{t('srv.col.from')}<input type="date" value={g.from} onChange={sg('from')} /></label>
        <label>{t('srv.col.monthlyCost')}<input inputMode="decimal" value={g.cost} onChange={sg('cost')} /></label>
        <label>{t('srv.col.monthlyHours')}<input inputMode="decimal" value={g.hours} onChange={sg('hours')} /></label>
        <label>{t('srv.col.rate')}<input inputMode="decimal" value={g.rate} onChange={sg('rate')} /></label>
      </div>
      <Action save={rate} label={t('srv.team.rateSave')} valid={validG} onOk={saveG} text={t('srv.team.rateConfirm').replace('{n}', g.name).replace('{a}', m(num(g.rate) || 0)).replace('{d}', shortDate(g.from))} />
      <h4>{t('srv.team.personTitle')}</h4>
      <div className="fila formulario-almacen">
        <label>{t('srv.col.code')}<input value={p.code} maxLength="8" onChange={sp('code')} /></label>
        <label>{t('srv.col.name')}<input value={p.name} onChange={sp('name')} /></label>
        <label>{t('srv.col.grade')}<select value={p.grade} onChange={sp('grade')}><option value="">—</option>{grades.map((x) => <option key={x.code} value={x.code}>{nameOf(x, language)}</option>)}</select></label>
        <label>{t('srv.col.from')}<input type="date" value={p.from} onChange={sp('from')} /></label>
      </div>
      <Action save={person} label={t('srv.team.personSave')} valid={validP} onOk={saveP} text={t('srv.team.personConfirm').replace('{n}', p.name)} />
    </section>
  )
}

// ---------------------------------------------------------------------------------------------------------------------
// FACTURAS PERIÓDICAS
export function Recurring({ company, readOnly }) {
  const { t, language } = useI18n()
  const period = usePeriod(company)
  const [reload, setReload] = useState(0)
  const go = useSave(company)
  const { data, error, loaded } = useRpc('recurring_month', { p_company: company.id, p_year: period.year, p_month: period.month }, [company.id, period.year, period.month, reload])
  if (error) return <Failure title={t('srv.rec.title')} error={error} company={company} />
  if (!loaded || !period.year) return <Loading />
  const m = (v) => money(v, language)
  const when = monthLabel(period.year, period.month, language)
  const rows = data?.rows ?? []
  const tot = data?.totals ?? {}
  const left = Number(tot.count ?? 0) - Number(tot.done ?? 0)
  const canWrite = canWriteIn(company, readOnly)
  const refresh = () => setReload((x) => x + 1)
  const groups = Object.values(rows.reduce((acc, r) => {
    const k = `${(language === 'en' && r.job_en) || r.job || r.description}/${r.amount}`
    acc[k] ??= { k, name: (language === 'en' && r.job_en) || r.job || r.description, amount: Number(r.amount), n: 0, done: 0 }
    acc[k].n += 1; acc[k].done += r.invoice_no ? 1 : 0
    return acc
  }, {}))
  const run = () => go.run('run_recurring', { p_company: company.id, p_year: period.year, p_month: period.month }, (r) => {
    refresh()
    return { title: t('srv.rec.run.saved').replace('{n}', r.invoices).replace('{m}', when), lines: [t('srv.rec.run.savedLine').replace('{b}', m(r.base)).replace('{t}', m(r.tax)).replace('{a}', m(r.to_collect)),
      r.first && r.first !== r.last ? t('srv.rec.run.savedNos').replace('{a}', r.first).replace('{b}', r.last) : null, r.already > 0 ? t('srv.rec.run.savedAlready').replace('{n}', r.already) : null].filter(Boolean) }
  })
  return (
    <>
      <section className="tarjeta ancho">
        <h2>{t('srv.rec.title')}</h2>
        <p className="ayuda">{t('srv.rec.intro')}</p>
        <PeriodBar period={period} />
        {rows.length === 0 && <p>{t(data?.any ? 'srv.rec.emptyMonth' : 'srv.rec.none').replace('{m}', when)}</p>}
        {rows.length > 0 && (
          <>
            <div className="comercio-cifras">
              <Figure label={t('srv.rec.count').replace('{m}', when)} value={tot.count} help={t('srv.rec.countHelp').replace('{n}', tot.done)} />
              <Figure label={t('srv.rec.amount')} value={`${m(tot.amount)} €`} help={t('srv.rec.amountHelp')} />
              <Figure label={t('srv.rec.pending')} value={`${m(tot.pending)} €`} help={t(left > 0 ? 'srv.rec.pendingHelp' : 'srv.rec.pendingNone')} />
            </div>
            <div className="tabla-ancha">
              <table className="tabla-costes">
                <caption>{t('srv.rec.groups')}</caption>
                <thead><tr><th>{t('srv.col.what')}</th><th className="num">{t('srv.col.each')}</th><th className="num">{t('srv.col.customers')}</th><th className="num">{t('srv.col.total')}</th></tr></thead>
                <tbody>{groups.map((g) => <tr key={g.k}><td>{g.name}</td><td className="num">{m(g.amount)}</td><td className="num">{g.n}</td><td className="num"><strong>{m(g.amount * g.n)}</strong></td></tr>)}</tbody>
              </table>
            </div>
            {left > 0 && canWrite && <Action save={go} label={t('srv.rec.run.do').replace('{m}', when)} valid onOk={run}
              text={t('srv.rec.run.confirm').replace('{n}', left).replace('{m}', when).replace('{a}', m(tot.pending))} />}
            {left === 0 && <p>{t('srv.rec.run.done').replace('{m}', cap(when))}</p>}
            <details className="detalle-horas">
              <summary>{t('srv.rec.detail').replace('{n}', rows.length)}</summary>
              <div className="tabla-ancha">
                <table className="tabla-costes">
                  <thead><tr><th>{t('srv.col.customer')}</th><th>{t('srv.col.date')}</th><th className="num">{t('srv.col.amount')}</th><th>{t('srv.col.invoice')}</th></tr></thead>
                  <tbody>{rows.map((r) => <tr key={r.id}><td>{r.customer}<br /><small className="ayuda">{r.description}</small></td><td>{shortDate(r.date)}</td><td className="num">{m(r.amount)}</td><td>{r.invoice_no ?? t('srv.rec.notYet')}</td></tr>)}</tbody>
                </table>
              </div>
            </details>
          </>)}
        <p className="leccion">{t('srv.rec.lesson')}</p>
        <p className="nota-fuente">{t('srv.rec.note')}</p>
      </section>
      {canWrite && <NewRecurring company={company} jobs={data?.jobs ?? []} year={period.year} month={period.month} onDone={refresh} />}
    </>
  )
}

function NewRecurring({ company, jobs, year, month, onDone }) {
  const { t, language } = useI18n()
  const save = useSave(company)
  const { customers, taxes, withholdings } = useSalesData(company)
  const [accounts, setAccounts] = useState([])
  useEffect(() => {
    let alive = true
    supabase.from('gl_accounts').select('account_no, name').eq('company_id', company.id).eq('account_type', 'posting').like('account_no', '7%').order('account_no').then(({ data }) => { if (alive) setAccounts(data ?? []) })
    return () => { alive = false }
  }, [company.id])
  const empty = { partner: '', what: '', description: '', amount: '', tax: '', withholding: '', day: '1', start: `${year}-${String(month).padStart(2, '0')}-01`, end: '' }
  const [f, setF] = useState(empty)
  const set = (k) => (e) => setF((x) => ({ ...x, [k]: e.target.value }))
  const m = (v) => money(v, language)
  const job = jobs.find((x) => `job:${x.id}` === f.what)
  const tax = f.tax || job?.tax_code || ''
  const valid = f.partner && f.what && f.description.trim() && num(f.amount) > 0 && tax && num(f.day) >= 1 && num(f.day) <= 31 && f.start && (!f.end || f.end >= f.start)
  const onOk = () => save.run('save_recurring', { p: { company_id: company.id, partner_id: f.partner, job_id: job?.id ?? null, account_no: job ? null : f.what, description: f.description, amount: num(f.amount), tax_code: tax,
    withholding_code: f.withholding || null, day: num(f.day), start_date: f.start, end_date: f.end || null } }, () => {
    setF(empty); onDone()
    return { title: t('srv.rec.new.saved').replace('{n}', f.description), lines: [t('srv.rec.new.savedLine')] }
  })
  return (
    <section className="tarjeta ancho">
      <h3>{t('srv.rec.new.title')}</h3>
      <p className="ayuda">{t('srv.rec.new.help')}</p>
      <div className="fila formulario-almacen">
        <Customer t={t} value={f.partner} onChange={set('partner')} list={customers} />
        <label>{t('srv.rec.new.what')}<select value={f.what} onChange={set('what')}><option value="">—</option>
          {jobs.filter((x) => !x.partner_id || x.partner_id === f.partner).map((x) => <option key={x.id} value={`job:${x.id}`}>{nameOf(x, language)}</option>)}
          {accounts.map((a) => <option key={a.account_no} value={a.account_no}>{a.account_no} · {a.name}</option>)}</select></label>
        <label>{t('srv.rec.new.description')}<input value={f.description} onChange={set('description')} /></label>
        <label>{t('srv.rec.new.amount')}<input inputMode="decimal" value={f.amount} onChange={set('amount')} /></label>
        <Tax t={t} language={language} value={tax} onChange={set('tax')} list={taxes} />
        {withholdings.length > 0 && <label>{t('srv.col.withholding')}<select value={f.withholding} onChange={set('withholding')}><option value="">{t('noWithholding')}</option>
          {withholdings.map((w) => <option key={w.withholding_code} value={w.withholding_code}>{(language === 'en' && w.description_en) || w.description}</option>)}</select></label>}
        <label>{t('srv.rec.new.day')}<input inputMode="numeric" value={f.day} onChange={set('day')} /></label>
        <label>{t('srv.col.from')}<input type="date" value={f.start} onChange={set('start')} /></label>
        <label>{t('srv.rec.new.end')}<input type="date" value={f.end} onChange={set('end')} /></label>
      </div>
      <Action save={save} label={t('srv.rec.new.save')} valid={valid} onOk={onOk}
        text={t('srv.rec.new.confirm').replace('{n}', customers.find((x) => x.id === f.partner)?.name ?? '').replace('{a}', m(num(f.amount) || 0)).replace('{d}', shortDate(f.start))} />
    </section>
  )
}

// ---------------------------------------------------------------------------------------------------------------------
// SUPLIDOS
export function Outlays({ company, readOnly }) {
  const { t, language } = useI18n()
  const [reload, setReload] = useState(0)
  const { data, error, loaded } = useRpc('outlays_list', { p_company: company.id }, [company.id, reload])
  if (error) return <Failure title={t('srv.out.title')} error={error} company={company} />
  if (!loaded) return <Loading />
  const m = (v) => money(v, language)
  const rows = data?.rows ?? []
  return (
    <>
      <section className="tarjeta ancho">
        <h2>{t('srv.out.title')}</h2>
        <p className="ayuda">{t('srv.out.intro')}</p>
        <div className="comercio-cifras">
          <Figure label={t('srv.out.pending')} value={`${m(data?.pending)} €`} help={t('srv.out.pendingHelp')} />
          <Figure label={t('srv.out.all')} value={`${m(rows.reduce((s, r) => s + Number(r.amount), 0))} €`} help={t('srv.out.allHelp').replace('{n}', rows.length)} />
        </div>
        {rows.length === 0 && <p>{t('srv.out.none')}</p>}
        {rows.length > 0 && (
          <div className="tabla-ancha">
            <table className="tabla-costes">
              <caption>{t('srv.out.table')}</caption>
              <thead><tr><th>{t('srv.col.date')}</th><th>{t('srv.col.what')}</th><th className="num">{t('srv.col.paid')}</th><th className="num">{t('srv.col.pending')}</th><th>{t('srv.col.invoice')}</th></tr></thead>
              <tbody>{rows.map((r) => (
                <tr key={r.id}><td>{shortDate(r.date)}</td><td>{r.description}<br /><small className="ayuda">{r.customer}{r.document_no ? ` · ${r.document_no}` : ''}</small></td><td className="num">{m(r.amount)}</td>
                  <td className="num">{Number(r.pending) ? m(r.pending) : '—'}</td><td>{r.invoices ?? t('srv.rec.notYet')}</td></tr>))}</tbody>
            </table>
          </div>)}
        {Number(data?.pending) > 0 && <p>{t('srv.out.toInvoice')} <Link to={companyPath(company.id, 'invoices')} className="enlace">{t('srv.out.goInvoice')} →</Link></p>}
        <p className="leccion">{t('srv.out.lesson')}</p>
        <p className="nota-fuente">{t('srv.out.note')}</p>
      </section>
      {canWriteIn(company, readOnly) && <NewOutlay company={company} onDone={() => setReload((x) => x + 1)} />}
    </>
  )
}

function NewOutlay({ company, onDone }) {
  const { t, language } = useI18n()
  const save = useSave(company)
  const { customers } = useSalesData(company)
  const empty = { partner: '', date: '', amount: '', description: '', doc: '', named: '' }
  const [f, setF] = useState(empty)
  const set = (k) => (e) => setF((x) => ({ ...x, [k]: e.target.value }))
  const m = (v) => money(v, language)
  const valid = f.partner && f.date && num(f.amount) > 0 && f.description.trim() && f.named === 'yes'
  const onOk = () => save.run('post_outlay', { p: { company_id: company.id, partner_id: f.partner, date: f.date, amount: num(f.amount), description: f.description, document_no: f.doc, client_named: true } }, (r) => {
    setF(empty); onDone()
    return { title: t('srv.out.new.saved'), lines: [t('srv.out.new.savedLine').replace('{e}', r.entry_no).replace('{a}', m(r.amount)), t('srv.out.new.savedNext')] }
  })
  return (
    <section className="tarjeta ancho">
      <h3>{t('srv.out.new.title')}</h3>
      <div className="fila formulario-almacen">
        <Customer t={t} value={f.partner} onChange={set('partner')} list={customers} />
        <label>{t('srv.out.new.named')}<select value={f.named} onChange={set('named')}><option value="">—</option><option value="yes">{t('srv.out.new.namedYes')}</option><option value="no">{t('srv.out.new.namedNo')}</option></select></label>
        <label>{t('srv.col.date')}<input type="date" value={f.date} onChange={set('date')} /></label>
        <label>{t('srv.col.paid')}<input inputMode="decimal" value={f.amount} onChange={set('amount')} /></label>
        <label>{t('srv.out.new.description')}<input value={f.description} onChange={set('description')} /></label>
        <label>{t('srv.out.new.doc')}<input value={f.doc} onChange={set('doc')} /></label>
      </div>
      {f.named === 'no' && <p className="aviso-suave">{t('srv.out.new.notOutlay')}</p>}
      <Action save={save} label={t('srv.out.new.save')} valid={valid} onOk={onOk}
        text={t('srv.out.new.confirm').replace('{a}', m(num(f.amount) || 0)).replace('{n}', customers.find((x) => x.id === f.partner)?.name ?? '').replace('{d}', shortDate(f.date))} />
    </section>
  )
}

// ---------------------------------------------------------------------------------------------------------------------
// RENTABILIDAD POR CLIENTE
const TOP = 10
export function ServiceMargin({ company }) {
  const { t, language } = useI18n()
  const period = usePeriod(company)
  const [all, setAll] = useState(false)
  const { data, error, loaded } = useRpc('service_profitability', { p_company: company.id, p_year: period.year, p_month: period.month }, [company.id, period.year, period.month])
  if (error) return <Failure title={t('srv.pro.title')} error={error} company={company} />
  if (!loaded || !period.year) return <Loading />
  const m = (v) => money(v, language)
  const h = (v) => hoursText(v, language)
  const p = (v) => pctText(v, language)
  const tot = data?.totals ?? {}
  const jobs = data?.jobs ?? []
  const clients = data?.clients ?? []
  const grades = data?.grades ?? []
  const when = monthLabel(period.year, period.month, language)
  const shown = all ? clients : clients.slice(0, TOP)
  return (
    <section className="tarjeta ancho">
      <h2>{t('srv.pro.title')}</h2>
      <p className="ayuda">{t('srv.pro.intro')}</p>
      <PeriodBar period={period} />
      {clients.length === 0 && <p>{t('srv.pro.empty').replace('{m}', when)}</p>}
      {tot.missing_cost && clients.length > 0 && <p className="aviso-suave">{t('srv.pro.missing').replace('{m}', when)}</p>}
      {clients.length > 0 && (
        <>
          <MarginBars rows={[['jobs', tot.margin], ['idle', -Number(tot.idle)], ...(Number(tot.others) ? [['others', tot.others]] : []), ['left', tot.result]]} label={t('srv.pro.aria').replace('{m}', when)} />
          <p className="leccion">{t(Number(tot.idle) > 0 ? 'srv.pro.lesson' : 'srv.pro.lessonFull').replace('{p}', p(tot.idle_share)).replace('{b}', h(tot.billable)).replace('{a}', h(tot.available))}</p>
          <div className="tabla-ancha">
            <table className="tabla-costes">
              <caption>{t('srv.pro.byJob').replace('{m}', when)}</caption>
              <thead><tr><th>{t('srv.col.job')}</th><th className="num">{t('srv.col.margin')}</th><th className="num">{t('srv.col.marginPct')}</th><th className="num">{t('srv.col.income')}</th><th className="num">{t('srv.col.hoursCost')}</th><th className="num">{t('srv.col.hours')}</th><th className="num">{t('srv.col.realization')}</th></tr></thead>
              <tbody>{jobs.map((x) => <MarginRow key={x.code} x={x} name={nameOf(x, language)} help={x.customers > 1 ? t('srv.pro.customers').replace('{n}', x.customers) : null} />)}
                <tr className="total"><td>{t('srv.pro.sum')}</td><td className="num">{m(tot.margin)}</td><td className="num">{p(tot.margin_pct)}</td><td className="num">{m(tot.income)}</td><td className="num">{m(tot.cost)}</td><td className="num">{h(tot.billable)}</td><td className="num">{p(tot.realization)}</td></tr></tbody>
            </table>
          </div>
          <div className="tabla-ancha">
            <table className="tabla-costes">
              <caption>{t('srv.pro.byClient').replace('{m}', when)}</caption>
              <thead><tr><th>{t('srv.col.customer')}</th><th className="num">{t('srv.col.margin')}</th><th className="num">{t('srv.col.marginPct')}</th><th className="num">{t('srv.col.income')}</th><th className="num">{t('srv.col.hoursCost')}</th><th className="num">{t('srv.col.hours')}</th><th className="num">{t('srv.col.realization')}</th></tr></thead>
              <tbody>{shown.map((x) => <MarginRow key={x.partner_id ?? 'none'} x={x} name={x.customer ?? t('srv.pro.noCustomer')} help={(language === 'en' && x.jobs_en) || x.jobs} />)}</tbody>
            </table>
          </div>
          {clients.length > TOP && <p><button type="button" className="secundario" onClick={() => setAll(!all)}>{t(all ? 'srv.pro.less' : 'srv.pro.all').replace('{n}', all ? TOP : clients.length)}</button></p>}
          <div className="tabla-ancha">
            <table className="tabla-costes">
              <caption>{t('srv.pro.hourCost')}</caption>
              <thead><tr><th>{t('srv.col.grade')}</th><th className="num">{t('srv.col.salaryHour')}</th><th className="num">{t('srv.col.overheadHour')}</th><th className="num">{t('srv.col.costHour')}</th><th className="num">{t('srv.col.rate')}</th><th className="num">{t('srv.col.utilization')}</th></tr></thead>
              <tbody>{grades.map((x) => <tr key={x.code}><td>{nameOf(x, language)}</td><td className="num">{m(x.direct_hour)}</td><td className="num">{m(x.overhead_hour)}</td><td className="num"><strong>{m(x.cost_hour)}</strong></td><td className="num">{m(x.rate)}</td><td className="num">{p(x.utilization)}</td></tr>)}</tbody>
            </table>
          </div>
        </>)}
      <p className="nota-fuente">{t('srv.pro.note')}</p>
    </section>
  )
}

function MarginRow({ x, name, help }) {
  const { language } = useI18n()
  const m = (v) => money(v, language)
  return (
    <tr><td>{name}{help && <><br /><small className="ayuda">{help}</small></>}</td><td className={`num ${Number(x.margin) < 0 ? 'desfavorable' : ''}`}><strong>{m(x.margin)}</strong></td><td className="num">{pctText(x.margin_pct, language)}</td>
      <td className="num">{m(x.income)}</td><td className="num">{m(x.cost)}</td><td className="num">{hoursText(x.hours, language)}</td><td className="num">{pctText(x.realization, language)}</td></tr>
  )
}

// Del margen de los trabajos al resultado: lo que se llevan las horas que nadie factura
function MarginBars({ rows, label, caption }) {
  const { t, language } = useI18n()
  const W = 600; const x0 = 190
  const steps = rows.map(([k, value], i) => {
    const v = Number(value); const before = k === 'left' ? 0 : rows.slice(0, i).reduce((s, r) => s + Number(r[1]), 0)
    return { k, v, from: Math.min(before, before + v), to: Math.max(before, before + v) }
  })
  const min = Math.min(0, ...steps.map((s) => s.from)); const max = Math.max(1, ...steps.map((s) => s.to))
  const scale = (W - x0 - 90) / (max - min); const at = (v) => x0 + (v - min) * scale
  return (
    <figure className="contrato-margen">
      <svg viewBox={`0 0 ${W} ${rows.length * 32 + 4}`} role="img" aria-label={label}>
        {min < 0 && <line x1={at(0)} x2={at(0)} y1="0" y2={rows.length * 32} className="cero" />}
        {steps.map((s, i) => (
          <g key={s.k}>
            <text x="0" y={i * 32 + 21} className="etiqueta">{t(`srv.pro.bar.${s.k}`)}</text>
            <rect x={at(s.from)} y={i * 32 + 6} width={Math.max(2, (s.to - s.from) * scale)} height="20" rx="3" className={s.v < 0 ? 'resta' : s.k === 'left' ? 'queda' : 'suma'} />
            <text x={at(s.to) + 6} y={i * 32 + 21} className="valor">{s.v < 0 ? '−' : ''}{money(Math.abs(s.v), language).replace(/[.,]00$/, '')}</text>
          </g>))}
      </svg>
      {caption && <figcaption className="ayuda">{caption}</figcaption>}
    </figure>
  )
}

// FICHA DE ASESORÍA: una tarjeta por trabajo (la enseña «Ficha del sector»)
export function JobCards({ jobs }) {
  const { t, language } = useI18n()
  const m = (v) => money(v, language)
  return (
    <div className="hotel-paquetes">
      {jobs.map((x) => (
        <article key={x.code} className="hotel-paquete">
          <h3>{nameOf(x, language)}</h3>
          <dl className="cuenta-vertical">
            <div><dt>{t('srv.col.income')}</dt><dd>{m(x.income)} €</dd></div>
            <div><dt>{t('srv.card.cost').replace('{h}', hoursText(x.hours, language))}</dt><dd>− {m(x.cost)} €</dd></div>
            <div className="total"><dt>{t('srv.col.margin')}</dt><dd className={Number(x.margin) < 0 ? 'desfavorable' : ''}>{m(x.margin)} €</dd></div>
            <div><dt>{t('srv.col.marginPct')}</dt><dd>{pctText(x.margin_pct, language)}</dd></div>
            <div><dt>{t('srv.col.realization')}</dt><dd>{pctText(x.realization ?? x.billed?.realization, language)}</dd></div>
          </dl>
        </article>))}
    </div>
  )
}

// LO QUE HAY DETRÁS: enero del caso (diseño §3.3: 16.410 − 11.210 = 5.200)
export function AdvisoryBehindBars() {
  const { t } = useI18n()
  return <MarginBars rows={[['jobs', 16410], ['idle', -11210], ['left', 5200]]} label={t('srv.behind.aria')} caption={t('srv.behind.caption')} />
}
