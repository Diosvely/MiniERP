import { Fragment, useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { quantity } from '../costs'
import { useNotice } from '../notice'
import { companyPath } from '../router'
import { workDate } from '../workDate'
import { monthEnd } from '../payroll'
import { CAUSES, compareCauses, conceptTags, finiquitoBlocks, finiquitoLegend, lineFormula, qtyPrice, receiptCode, settlementParts, terminationSteps } from '../nomina'
import Link from './Link'
import Empty from './Empty'
import ErrorBox from './ErrorBox'
import Loading from './Loading'

const ICONS = { resignation: '🚪', disciplinary: '⚖️', temporary_end: '📅', objective: '📉', unfair: '❗' }
const N = ({ n, on }) => (on ? <span className="recibo-num" aria-hidden="true">{n}</span> : null)

// v0.79.0 · BAJA Y FINIQUITO (ADR 0090): elegir la causa (cada una explicada), ver el cálculo paso a paso, el recibo de
// saldo y finiquito (normal y explicado, imprimible A4) y el comparador de causas. Todo lo calcula la base de datos
// (erp.termination_calc, erp.termination_compare); contabilizar llama a erp.post_termination tras un diálogo.
export default function PayrollTermination({ company, readOnly }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [employees, setEmployees] = useState(null)
  const [done, setDone] = useState([])            // las bajas contabilizadas
  const [who, setWho] = useState(null)
  const [form, setForm] = useState(() => ({ date: monthEnd(workDate(company)), cause: 'objective', taken: '0', recognized: false, agreed: '' }))
  const [live, setLive] = useState(null)        // { key, data, error } del último cálculo pedido
  const [cmpRes, setCmpRes] = useState(null)
  const [tab, setTab] = useState('calc')
  const [explain, setExplain] = useState(false)
  const [confirm, setConfirm] = useState(null)    // 'post' | 'undo'
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const locale = language === 'en' ? 'en-GB' : 'es-ES'
  const m = (v) => money(v, language)
  const q = (v) => quantity(v, language)
  const d4 = (v) => Number(v).toLocaleString(locale, { minimumFractionDigits: 4, maximumFractionDigits: 4 })
  const p = (v) => `${Number(v).toLocaleString(locale, { minimumFractionDigits: 2, maximumFractionDigits: 2 })} %`
  const fmt = { m, q, p, d: d4 }

  const fetchData = () => Promise.all([
    supabase.from('employees').select('id, code, name, contract_type, hire_date, seniority_date, end_date, agreement_group').eq('company_id', company.id).order('code'),
    supabase.from('terminations').select('id, employee_id, termination_date, cause, vacation_days_taken, recognized, agreed_indemnity, run_id, detail')
      .eq('company_id', company.id).eq('status', 'posted'),
    // El número de asiento sale de la vista (payroll_runs tiene varias claves a journal_entries).
    supabase.from('v_payroll_runs').select('id, entry_no, fiscal_year').eq('company_id', company.id).eq('kind', 'termination'),
  ])
  const apply = ([e, x, r], keep) => {
    const bad = e.error || x.error || r.error
    if (bad) return setError(bad.code === 'PGRST205' || bad.code === '42P01' || bad.code === '42703' ? t('baja.dbMissing') : bad.message)
    const runs = r.data ?? []
    setEmployees(e.data ?? []); setDone((x.data ?? []).map((y) => ({ ...y, entry: runs.find((z) => z.id === y.run_id) ?? null })))
    if (!keep) setWho((x.data ?? [])[0]?.employee_id ?? (e.data ?? []).find((y) => !y.end_date)?.id ?? null)
  }
  const load = (keep) => fetchData().then((r) => apply(r, keep))
  useEffect(() => {
    let alive = true
    fetchData().then((r) => { if (alive) apply(r, false) })
    return () => { alive = false }
  }, [company.id])   // eslint-disable-line react-hooks/exhaustive-deps

  const posted = done.find((x) => x.employee_id === who)
  const emp = (employees ?? []).find((x) => x.id === who)

  // El cálculo: el guardado (si ya está contabilizada) o el de la base de datos con lo que se elige
  const calcKey = JSON.stringify({ who, form })
  useEffect(() => {
    let alive = true
    if (!who || posted || !form.date) return undefined
    supabase.rpc('termination_calc', { p: { employee_id: who, date: form.date, cause: form.cause, vacation_days_taken: Number(String(form.taken).replace(',', '.')) || 0,
      recognized: form.recognized, agreed_indemnity: form.agreed ? String(form.agreed).replace(',', '.') : null } })
      .then(({ data, error: e }) => { if (alive) setLive({ key: calcKey, data: e ? null : data, error: e ? e.message : '' }) })
    return () => { alive = false }
  }, [calcKey, posted])   // eslint-disable-line react-hooks/exhaustive-deps
  const calc = posted ? posted.detail : live?.key === calcKey ? live.data : null
  const calcError = !posted && live?.key === calcKey ? live.error : ''

  // El comparador: la misma persona, la misma fecha, cada causa
  const cmpDate = posted?.termination_date ?? form.date
  const cmpTaken = posted?.vacation_days_taken ?? (Number(String(form.taken).replace(',', '.')) || 0)
  const cmpKey = `${who}|${cmpDate}|${cmpTaken}`
  useEffect(() => {
    let alive = true
    if (tab !== 'compare' || !who || !cmpDate) return undefined
    supabase.rpc('termination_compare', { p_employee: who, p_date: cmpDate, p_taken: cmpTaken })
      .then(({ data, error: e }) => { if (alive) setCmpRes({ key: cmpKey, data: e ? null : data, error: e ? e.message : '' }) })
    return () => { alive = false }
  }, [tab, who, cmpDate, cmpTaken, cmpKey])
  const cmp = cmpRes?.key === cmpKey ? cmpRes : null

  useEffect(() => {
    const off = () => { delete document.body.dataset.imprimir }
    window.addEventListener('afterprint', off)
    return () => { window.removeEventListener('afterprint', off); off() }
  }, [])
  const print = (kind) => { setTab('receipt'); setExplain(kind === 'explicado'); setTimeout(() => { document.body.dataset.imprimir = kind; window.print() }, 50) }

  async function doPost() {
    setConfirm(null); setBusy(true)
    const { data, error: e } = await supabase.rpc('post_termination', { p: { employee_id: who, date: form.date, cause: form.cause,
      vacation_days_taken: Number(String(form.taken).replace(',', '.')) || 0, recognized: form.recognized,
      agreed_indemnity: form.agreed ? String(form.agreed).replace(',', '.') : null } })
    setBusy(false)
    if (e) return notice.error(e, { company })
    notice.success({ title: t('baja.postedTitle').replace('{n}', emp?.name ?? ''),
      lines: [t('baja.postedHelp').replace('{e}', data?.entry_no ?? '').replace('{net}', m(data?.net))] })
    await load(true)
  }
  async function doUndo() {
    setConfirm(null); setBusy(true)
    const { error: e } = await supabase.rpc('cancel_payroll', { p_run: posted.run_id })
    setBusy(false)
    if (e) return notice.error(e, { company })
    notice.success({ title: t('baja.undoneTitle').replace('{n}', emp?.name ?? ''), lines: [t('baja.undoneHelp')] })
    await load(true)
  }

  if (error) return <section className="tarjeta"><h2>{t('baja.title')}</h2><ErrorBox error={error} company={company} /></section>
  if (employees === null) return <Loading />
  if (employees.length === 0) return (
    <section className="tarjeta"><h2>{t('baja.title')}</h2>
      <Empty icon="🚪" text={t('baja.empty')} action={t('baja.emptyAction')} to={companyPath(company.id, 'payroll')} /></section>)

  const c = calc
  const parts = settlementParts(c)
  const steps = terminationSteps(c)
  const cause = posted?.cause ?? form.cause
  const set = (k) => (ev) => setForm((f) => ({ ...f, [k]: ev.target.type === 'checkbox' ? ev.target.checked : ev.target.value }))
  const entry = posted?.entry
  const shortCause = (k) => t(`baja.cause.${k}.title`)
  const ym = (dt) => new Date(`${String(dt).slice(0, 10)}T00:00:00Z`).toLocaleDateString(locale, { month: 'long', timeZone: 'UTC' })
  const prevMonth = (dt) => { const x = new Date(`${String(dt).slice(0, 7)}-01T00:00:00Z`); x.setUTCMonth(x.getUTCMonth() - 1); return ym(x.toISOString()) }

  return (
    <>
      {/* ---------- Quién, cuándo y por qué ---------- */}
      <section className="tarjeta finiquito no-imprimir">
        <h2>{t('baja.title')}</h2>
        <p className="ayuda">{t('baja.intro')}</p>
        <div className="chips-empleados" role="tablist" aria-label={t('baja.who')}>
          {employees.filter((x) => !x.end_date || done.some((y) => y.employee_id === x.id)).map((x) => {
            const gone = done.some((y) => y.employee_id === x.id)
            return (
              <button key={x.id} type="button" role="tab" aria-selected={x.id === who} className={x.id === who ? 'chip-empleado activo' : 'chip-empleado'}
                      onClick={() => setWho(x.id)}>
                <span className="inicial" aria-hidden="true">{String(x.name).slice(0, 1)}</span>
                <span>{x.name}<small>{gone ? `${t('baja.gone')} ${shortDate(x.end_date)}` : t(`baja.contract.${x.contract_type}`)}</small></span>
              </button>)
          })}
        </div>

        {posted ? (
          <div className="fin-hecha">
            <p><span className="insignia cerrado">✓ {t('baja.postedBadge')}</span> {t('baja.postedLine').replace('{n}', emp?.name ?? '').replace('{d}', shortDate(posted.termination_date))
              .replace('{c}', shortCause(posted.cause))}
              {entry && <> · {t('fa.entry')} <Link to={companyPath(company.id, `asiento/${entry.fiscal_year}/${entry.entry_no}`)} className="num-asiento">{entry.entry_no}</Link></>}</p>
            {!readOnly && (confirm === 'undo' ? (
              <div className="anular">
                <p>{t('baja.confirmUndo').replace('{n}', emp?.name ?? '')}</p>
                <div className="fila">
                  <button type="button" className="secundario" onClick={() => setConfirm(null)}>{t('cancel')}</button>
                  <button type="button" disabled={busy} onClick={doUndo}>{t('baja.undo')}</button>
                </div>
              </div>) : <button type="button" className="secundario" onClick={() => setConfirm('undo')}>{t('baja.undo')}</button>)}
          </div>
        ) : (<>
          <div className="rejilla-tres">
            <label>{t('baja.date')}<input type="date" value={form.date} onChange={set('date')} /></label>
            <label>{t('baja.taken')}<input type="number" min="0" step="0.5" value={form.taken} onChange={set('taken')} />
              <small className="ayuda">{t('baja.takenHelp')}</small></label>
          </div>
          <h3>{t('baja.whyTitle')}</h3>
          <div className="opciones-modo causas" role="radiogroup" aria-label={t('baja.whyTitle')}>
            {CAUSES.map((k) => (
              <label key={k.id} className={form.cause === k.id ? 'opcion-modo activa' : 'opcion-modo'}>
                <input type="radio" name="causa" checked={form.cause === k.id} onChange={() => setForm((f) => ({ ...f, cause: k.id }))} />
                <span><strong><span aria-hidden="true">{ICONS[k.id]}</span> {shortCause(k.id)}</strong>
                  <small>{t(`baja.cause.${k.id}.text`)}</small>
                  <i className={`fin-dias ${k.days ? '' : 'cero'}`}>{k.days ? t('baja.daysPerYear').replace('{d}', k.days) + (k.cap ? ` · ${t('baja.capMonths').replace('{m}', k.cap)}` : '') : t('baja.noIndemnity')}</i></span>
              </label>))}
          </div>
          {form.cause === 'unfair' && (
            <div className="rejilla-tres">
              <label className="casilla"><input type="checkbox" checked={form.recognized} onChange={set('recognized')} /> {t('baja.recognized')}</label>
              <label>{t('baja.agreed')}<input type="number" min="0" step="0.01" value={form.agreed} onChange={set('agreed')} placeholder={c ? m(c.indemnity?.legal) : ''} />
                <small className="ayuda">{t('baja.agreedHelp')}</small></label>
            </div>)}
          {form.cause === 'temporary_end' && emp?.contract_type !== 'temporary' && <p className="aviso">⚠ {t('baja.warn.not_temporary')}</p>}
        </>)}
        {calcError && <p className="error" role="alert">{calcError}</p>}

        <div className="pestanas" role="tablist" aria-label={t('baja.title')}>
          {['calc', 'receipt', 'compare'].map((k) => (
            <button key={k} type="button" role="tab" aria-selected={tab === k} className={tab === k ? 'activa' : ''} onClick={() => setTab(k)}>
              {t(`baja.tab.${k}`)}<small>{t(`baja.tabSub.${k}`)}</small></button>))}
        </div>
      </section>

      {/* ---------- 1 · El cálculo, paso a paso ---------- */}
      {tab === 'calc' && c && (
        <section className="tarjeta finiquito-calculo no-imprimir" aria-label={t('baja.tab.calc')}>
          <h2>{t('baja.calcTitle').replace('{n}', c.name).replace('{c}', shortCause(cause).toLowerCase())}</h2>
          {/* Las dos cosas distintas */}
          <div className="fin-dos">
            <div className="fin-caja finiquito">
              <span>{t('baja.whatFiniquito')}</span>
              <strong>{m(parts.finiquito)} €</strong>
              <small>{t('baja.whatFiniquitoText')}</small>
            </div>
            <div className={`fin-caja indemnizacion ${parts.indemnity ? '' : 'vacia'}`}>
              <span>{t('baja.whatIndemnity')}</span>
              <strong>{m(parts.indemnity)} €</strong>
              <small>{parts.indemnity ? t('baja.whatIndemnityText') : t('baja.whatIndemnityNone').replace('{c}', shortCause(cause).toLowerCase())}</small>
            </div>
          </div>
          <div className="fin-barra" aria-hidden="true">
            {parts.parts.filter((x) => x.amount > 0).map((x) => (
              <div key={x.id} className={`tramo fin-${x.id}`} style={{ width: `${x.pct}%` }} title={`${t(`baja.part.${x.id}`)}: ${m(x.amount)} €`}>
                {x.pct > 12 && <span>{m(x.amount)}</span>}
              </div>))}
          </div>
          <ul className="flujo-leyenda">
            {parts.parts.filter((x) => x.amount > 0).map((x) => <li key={x.id}><i className={`muestra fin-${x.id}`} aria-hidden="true" /> {t(`baja.part.${x.id}`)} <strong>{m(x.amount)} €</strong></li>)}
          </ul>

          <ol className="fin-pasos">
            {steps.map((s, i) => (
              <li key={s.id} className={`fin-paso ${s.group}`}>
                <span className="recibo-num" aria-hidden="true">{i + 1}</span>
                <div>
                  <h3>{t(`baja.step.${s.id}`)}</h3>
                  <p className="fin-formula">{stepFormula(s.id, c, { t, m, q, d4, p, ym, prevMonth })}</p>
                  {stepNote(s.id, c, { t, m, ym, prevMonth }) && <p className="ayuda">{stepNote(s.id, c, { t, m, ym, prevMonth })}</p>}
                </div>
                <strong className={s.amount < 0 ? 'resta' : ''}>{s.amount < 0 ? '−' : ''}{m(Math.abs(s.amount))} €</strong>
              </li>))}
          </ol>

          {/* Por qué… (las tres preguntas del §1) */}
          <div className="fin-preguntas">
            <details open={Number(c.indemnity?.exempt) > 0}>
              <summary>{t('baja.faq.exempt.q')}</summary>
              <p>{Number(c.indemnity?.paid) === 0 ? t('baja.faq.exempt.none')
                : Number(c.indemnity?.exempt) > 0 ? t('baja.faq.exempt.yes').replace('{n}', c.name).replace('{m}', m(c.indemnity.exempt)).replace('{c}', shortCause(cause).toLowerCase())
                : t('baja.faq.exempt.no').replace('{m}', m(c.indemnity.taxable))}</p>
            </details>
            <details open={c.irpf_detail?.mode === 'regularized' && Number(c.irpf) === 0 && Number(c.irpf_detail?.retained) > 0}>
              <summary>{t('baja.faq.refund.q')}</summary>
              <p>{t('baja.faq.refund.a').replace('{n}', c.name).replace('{m}', ym(c.date)).replace('{p}', prevMonth(c.date)).replace('{r}', m(c.irpf_detail?.retained ?? 0))}</p>
            </details>
            <details>
              <summary>{t('baja.faq.what.q')}</summary>
              <p>{t('baja.faq.what.a')}</p>
            </details>
          </div>

          {/* El asiento (§2.6) */}
          <h3>{t('baja.entryTitle').replace('{d}', shortDate(c.date))}</h3>
          <div className="tabla-ancha" tabIndex={0} role="region" aria-label={t('baja.entryTitle').replace('{d}', '')}>
            <table className="tabla-asiento-fin">
              <thead><tr><th scope="col">{t('baja.col.account')}</th><th scope="col" className="num">{t('baja.col.debit')}</th><th scope="col" className="num">{t('baja.col.credit')}</th></tr></thead>
              <tbody>
                {[['640', c.entry.a640, 0], ['641', c.entry.a641, 0], ['465', c.entry.a465_debit, 0], ['642', c.entry.a642, 0],
                  ['476', 0, c.entry.a476], ['4751', 0, c.entry.a4751], ['465', 0, c.entry.a465]]
                  .filter(([acc, dd, hh]) => acc === '4751' || Number(dd) !== 0 || Number(hh) !== 0)
                  .map(([acc, dd, hh], i) => (
                    <tr key={i} className={acc === '641' ? 'marcada' : ''}><td><strong>{acc}</strong> {t(`baja.acc.${acc}${Number(dd) ? 'd' : 'h'}`)}</td>
                      <td className="num">{Number(dd) ? m(dd) : ''}</td><td className="num">{Number(hh) || acc === '4751' ? m(hh) : ''}</td></tr>))}
                <tr className="total"><td>{t('adj.total')}</td><td className="num">{m(Number(c.entry.a640) + Number(c.entry.a641) + Number(c.entry.a465_debit) + Number(c.entry.a642))}</td>
                  <td className="num">{m(Number(c.entry.a476) + Number(c.entry.a4751) + Number(c.entry.a465))}</td></tr>
              </tbody>
            </table>
          </div>
          {(c.warnings ?? []).filter((w) => w.code === 'holidays_exceeded').map((w) => <p key={w.code} className="aviso">⚠ {t(`baja.warn.${w.code}`).replace('{d}', q(w.days ?? 0))}</p>)}

          {!posted && !readOnly && (confirm === 'post' ? (
            <div className="anular">
              <p>{t('baja.confirmPost').replace('{n}', c.name).replace('{d}', shortDate(c.date)).replace('{c}', shortCause(cause).toLowerCase())
                .replace('{net}', m(c.net)).replace('{ind}', m(c.indemnity?.paid))}</p>
              <div className="fila">
                <button type="button" className="secundario" onClick={() => setConfirm(null)}>{t('cancel')}</button>
                <button type="button" disabled={busy} onClick={doPost}>{t('baja.post')}</button>
              </div>
            </div>
          ) : (
            <div className="fila">
              <button type="button" disabled={busy || calcError !== '' || (form.cause === 'temporary_end' && emp?.contract_type !== 'temporary')} onClick={() => setConfirm('post')}>
                {t('baja.post')}</button>
              <small className="ayuda">{t('baja.postHelp')}</small>
            </div>))}
        </section>)}

      {/* ---------- 2 · El recibo de saldo y finiquito ---------- */}
      {tab === 'receipt' && c && <Receipt c={c} company={company} t={t} m={m} fmt={fmt} explain={explain} setExplain={setExplain} print={print}
        cause={cause} language={language} posted={posted} entry={entry} />}

      {/* ---------- 3 · El comparador de causas ---------- */}
      {tab === 'compare' && (cmp?.error ? <p className="error" role="alert">{cmp.error}</p> : cmp ? <Compare cmp={cmp.data} t={t} m={m} current={cause} /> : <Loading />)}
    </>
  )
}

// La fórmula de cada paso, con sus números
function stepFormula(id, c, { t, m, q, d4, p, ym }) {
  if (id === 'month') {
    const parts = (c.lines ?? []).filter((l) => l.section === 'earning' && l.concept !== 'holidays').map((l) => m(l.amount))
    return t('baja.f.month').replace('{m}', ym(c.date)).replace('{d}', c.month.days).replace('{parts}', parts.join(' + '))
  }
  if (id === 'holidays') return t('baja.f.holidays').replace('{y}', c.holidays.days_in_year).replace('{a}', q(c.holidays.accrued))
    .replace('{t}', q(c.holidays.taken)).replace('{d}', q(c.holidays.days)).replace('{s}', d4(c.holidays.day_salary))
  if (id === 'extras') return c.extras.prorated ? t('baja.f.extrasProrated') : t('baja.f.extras').replace('{p}', m(c.extras.previous)).replace('{t}', m(c.extras.this_month))
  if (id === 'indemnity') {
    const i = c.indemnity
    if (!Number(i.days_per_year) && !Number(i.paid)) return t('baja.f.noIndemnity')
    let s = t('baja.f.indemnity').replace('{a}', m(c.regulator.annual)).replace('{d}', d4(c.regulator.daily)).replace('{n}', i.days_per_year)
      .replace('{y}', q(c.service.years)).replace('{r}', m(i.raw))
    if (i.cap != null) s += ' · ' + t(i.capped ? 'baja.f.capApplies' : 'baja.f.capNot').replace('{m}', i.cap_months).replace('{c}', m(i.cap))
    if (Number(i.excess)) s += ' · ' + t('baja.f.excess').replace('{p}', m(i.paid)).replace('{e}', m(i.excess))
    return s
  }
  if (id === 'ss') return t('baja.f.ss').replace('{m}', m(c.month.ss_employee)).replace('{c}', m(c.complementary.ss_employee))
    .replace('{b}', m(c.complementary.base))
  if (id === 'irpf') return t('baja.f.irpf').replace('{b}', m(c.irpf_base)).replace('{p}', p(c.irpf_pct))
  if (id === 'net') return t('baja.f.net').replace('{g}', m(c.gross)).replace('{s}', m(c.ss_employee)).replace('{i}', m(c.irpf))
  return ''
}
function stepNote(id, c, { t, m, ym, prevMonth }) {
  if (id === 'holidays') return t('baja.n.holidays')
  if (id === 'indemnity' && Number(c.indemnity.paid)) {
    const base = t(c.indemnity.exempt_cause ? 'baja.n.exempt' : 'baja.n.taxable')
    return `${base} ${Number(c.indemnity.no_contribution) ? t('baja.n.noContribution') : ''}`.trim()
  }
  if (id === 'ss') return t('baja.n.ss').replace('{e}', m(c.complementary.ss_employer))
  if (id === 'irpf' && c.irpf_detail) {
    const x = c.irpf_detail
    if (x.below_limit) return t('baja.n.irpfBelow').replace('{r}', m(x.retrib)).replace('{l}', m(x.exclusion_limit)).replace('{k}', m(x.retained))
      .replace('{p}', prevMonth(c.date)).replace('{m}', ym(c.date))
    return t('baja.n.irpf').replace('{r}', m(x.retrib)).replace('{q}', m(x.quota)).replace('{k}', m(x.retained))
  }
  return ''
}

// El recibo de saldo y finiquito (A4), normal y explicado
function Receipt({ c, company, t, m, fmt, explain, setExplain, print, cause, language, posted, entry }) {
  const b = finiquitoBlocks(c.lines)
  const legend = finiquitoLegend(t)
  const nameOf = (x) => (language === 'en' ? x.name_en || x.name : x.name)
  const label = (l) => (l.name && !['base'].includes(l.section) && l.concept !== 'base_salary' ? nameOf(l) : t(`baja.c.${l.concept}`) !== `baja.c.${l.concept}` ? t(`baja.c.${l.concept}`) : t(`nomi.c.${l.concept}`))
  const row = (l, i, side) => (
    <tr key={`${l.section}-${l.concept}-${i}`} className="recibo-fila">
      <td className="codigo">{l.section === 'indemnity' ? '900' : l.concept === 'holidays' ? '030' : l.concept === 'extra_pending' ? '012' : receiptCode(l)}</td>
      <td className="cuantia">{l.section === 'indemnity' && l.qty != null ? `${fmt.q(l.qty)} × ${l.days_per_year} × ${fmt.d(l.price)}` : qtyPrice(l, fmt) || (l.pct != null ? lineFormula(l, fmt) : '')}</td>
      <td className="concepto-celda"><span className="concepto-texto">{label(l)}{String(l.concept).startsWith('comp_') ? ` · ${t('baja.compShort')}` : ''}</span>
        {conceptTags({ ...l, section: l.section === 'indemnity' ? 'earning' : l.section }).length > 0 &&
          <span className="marcas">{conceptTags({ ...l, section: l.section === 'indemnity' ? 'earning' : l.section }).map((x) => <i key={x} className={`marca ${x}`}>{t(`nomi.tag.${x}`)}</i>)}</span>}
        {explain && t(`baja.h.${l.concept}`) !== `baja.h.${l.concept}` && <small className="ayuda-fila">{t(`baja.h.${l.concept}`)}</small>}</td>
      <td className="num">{side === 'earning' ? m(l.amount) : ''}</td>
      <td className="num">{side === 'deduction' ? m(l.amount) : ''}</td>
    </tr>)
  return (
    <>
      <section className="tarjeta no-imprimir">
        <div className="fila acciones-recibo">
          <button type="button" className={explain ? '' : 'secundario'} aria-pressed={explain} onClick={() => setExplain((x) => !x)}>
            {explain ? t('nomi.rcpt.explainOff') : `💬 ${t('nomi.rcpt.explain')}`}</button>
          <button type="button" className="secundario" onClick={() => print('recibo')}>🖨 {t('nomi.rcpt.print')}</button>
          <button type="button" className="secundario" onClick={() => print('explicado')}>🖨 {t('nomi.rcpt.printExplained')}</button>
          {!posted && <small className="ayuda">{t('baja.draftReceipt')}</small>}
        </div>
      </section>
      <div className={`recibo-con-leyenda ancho ${explain ? 'explicando' : ''}`}>
        <section className="tarjeta recibo-salario recibo-imprimible recibo-finiquito" aria-label={t('baja.receiptTitle')}>
          <h2 className="recibo-titulo">{t('baja.receiptTitle')}{!posted && <small> · {t('baja.draft')}</small>}</h2>
          <header className="recibo-cabecera rc-bloque">
            <N n={1} on={explain} />
            <div><span>{t('nomi.slip.company')}</span><strong>{company.name}</strong></div>
            <div><span>{t('baja.receiptPlace')}</span><strong>{shortDate(c.date)}</strong></div>
            {entry && <div><span>{t('fa.entry')}</span><strong>{entry.entry_no}</strong></div>}
          </header>
          <div className="recibo-trabajador rc-bloque">
            <N n={2} on={explain} />
            <div><span>{t('nomi.slip.employee')}</span><strong>{c.code} · {c.name}</strong></div>
            <div><span>{t('baja.start')}</span><strong>{shortDate(c.service.start)}</strong><small>{t('baja.serviceYears').replace('{y}', fmt.q(c.service.years))}</small></div>
            <div><span>{t('baja.end')}</span><strong>{shortDate(c.date)}</strong></div>
            <div><span>{t('baja.causeLabel')}</span><strong>{t(`baja.cause.${cause}.title`)}</strong></div>
          </div>
          <div className="tabla-ancha rc-bloque" tabIndex={0} role="region" aria-label={t('baja.receiptTitle')}>
            <table className="tabla-recibo">
              <thead><tr>
                <th scope="col">{t('nomi.rcpt.code')}</th><th scope="col">{t('nomi.rcpt.qty')}</th><th scope="col">{t('nomi.rcpt.concept')}</th>
                <th scope="col" className="num">{t('nomi.rcpt.earning')}</th><th scope="col" className="num">{t('nomi.rcpt.deduction')}</th>
              </tr></thead>
              <tbody className="rc-devengos">
                <tr className="recibo-seccion"><th colSpan={5} scope="rowgroup"><N n={3} on={explain} /> I. {t('baja.blockFiniquito')} · {m(b.totalFiniquito)}</th></tr>
                {b.finiquito.map((l, i) => row(l, i, 'earning'))}
              </tbody>
              <tbody className="rc-indemnizacion">
                <tr className="recibo-seccion"><th colSpan={5} scope="rowgroup"><N n={4} on={explain} /> II. {t('baja.blockIndemnity')} · {m(b.totalIndemnity)}</th></tr>
                {b.indemnity.length === 0 ? <tr className="recibo-vacio"><td colSpan={5}>{t('baja.noIndemnityRow')}</td></tr> : b.indemnity.map((l, i) => row(l, i, 'earning'))}
              </tbody>
              <tbody className="rc-deducciones">
                <tr className="recibo-seccion"><th colSpan={5} scope="rowgroup"><N n={5} on={explain} /> III. {t('nomi.slip.deductions')} · {m(b.totalDeductions)}</th></tr>
                {b.deductions.map((l, i) => row(l, i, 'deduction'))}
              </tbody>
            </table>
          </div>
          <div className="recibo-pie rc-bloque">
            <dl>
              <div><dt>{t('nomi.rcpt.ccBase')}</dt><dd>{m(c.month.cc_base)}</dd></div>
              <div><dt>{t('baja.compBase')}</dt><dd>{m(c.complementary.base)}</dd></div>
              <div><dt>{t('nomi.rcpt.irpfBase')}</dt><dd>{m(c.irpf_base)}</dd></div>
            </dl>
            <dl>
              <div><dt>{t('nomi.rcpt.totalEarned')}</dt><dd>{m(c.gross)}</dd></div>
              <div><dt>{t('nomi.rcpt.totalDeduct')}</dt><dd>−{m(b.totalDeductions)}</dd></div>
            </dl>
          </div>
          <p className="recibo-liquido rc-bloque"><N n={6} on={explain} /><span>{t('nomi.rcpt.net')}</span><strong>{m(c.net)} €</strong>
            <small>{t('nomi.slip.netHow').replace('{g}', m(c.gross)).replace('{s}', m(c.ss_employee)).replace('{i}', m(c.irpf))}</small></p>
          <div className="recibo-empresa rc-bloque">
            <h3><N n={7} on={explain} /> {t('nomi.rcpt.employerTitle')} · {m(b.totalEmployer)}</h3>
            <table className="tabla-recibo empresa">
              <tbody>
                {[['month', b.employerMonth], ['comp', b.employerComp]].map(([k, xs]) => (
                  <Fragment key={k}>
                    <tr className="recibo-apartado"><th scope="row" colSpan={3}>{t(`baja.employer.${k}`)}</th>
                      <td className="num"><strong>{m(xs.reduce((a, l) => a + Number(l.amount), 0))}</strong></td></tr>
                    {xs.map((l, i) => <tr key={i} className="recibo-fila"><td className="codigo">{receiptCode({ ...l, concept: String(l.concept).replace(/^comp_/, '') })}</td>
                      <td>{label(l)}</td><td className="num">{lineFormula(l, fmt)}</td><td className="num">{m(l.amount)}</td></tr>)}
                  </Fragment>))}
              </tbody>
            </table>
          </div>
          <div className="recibo-firma rc-bloque">
            <N n={8} on={explain} />
            <p>{t('baja.signatureText').replace('{n}', c.name).replace('{m}', m(c.net))}</p>
            <p className="aviso-representante">{t('baja.representative')}</p>
            <div className="firmas"><span>{t('baja.signCompany')}</span><span>{t('baja.signWorker')}</span></div>
          </div>
        </section>
        <aside className="tarjeta recibo-leyenda" aria-label={t('baja.legendTitle')}>
          <h3>{t('baja.legendTitle')}</h3>
          <p className="ayuda">{t('baja.legendIntro')}</p>
          <ol>{legend.map((x) => <li key={x.id}><span className="recibo-num" aria-hidden="true">{x.n}</span><div><strong>{x.title}</strong><p>{x.text}</p></div></li>)}</ol>
        </aside>
      </div>
    </>)
}

// El comparador de causas: la misma persona con cada tipo de cese
function Compare({ cmp, t, m, current }) {
  const r = compareCauses(cmp)
  return (
    <section className="tarjeta fin-comparador no-imprimir" aria-label={t('baja.tab.compare')}>
      <h2>{t('baja.cmpTitle').replace('{n}', cmp.name)}</h2>
      <p className="ayuda">{t('baja.cmpIntro').replace('{d}', shortDate(cmp.date))}</p>
      <ul className="flujo-leyenda">
        {['finiquito', 'exempt', 'taxable'].map((x) => <li key={x}><i className={`muestra fin-${x}`} aria-hidden="true" /> {t(`baja.part.${x}`)}</li>)}
      </ul>
      <div className="fin-cmp-filas">
        {r.rows.map((x) => (
          <div key={x.cause} className={`fin-cmp-fila ${x.cause === current ? 'actual' : ''}`}>
            <div className="fin-cmp-causa"><strong>{ICONS[x.cause]} {t(`baja.cause.${x.cause}.title`)}</strong>
              <small>{x.daysPerYear ? t('baja.daysPerYear').replace('{d}', x.daysPerYear) : t('baja.noIndemnity')}{x.capped ? ` · ${t('baja.capped')}` : ''}</small>
              {x.hypothetical && <small className="aviso-suave">{t('baja.hypothetical')}</small>}</div>
            <div className="fin-cmp-barra" role="img" aria-label={t('baja.cmpAria').replace('{c}', t(`baja.cause.${x.cause}.title`)).replace('{m}', m(x.settlement))}>
              {x.bars.filter((y) => y.amount > 0).map((y) => <div key={y.id} className={`tramo fin-${y.id}`} style={{ width: `${y.pct}%` }} title={`${t(`baja.part.${y.id}`)}: ${m(y.amount)} €`} />)}
            </div>
            <dl className="fin-cmp-cifras">
              <div><dt>{t('baja.cmp.settlement')}</dt><dd>{m(x.settlement)}</dd></div>
              <div><dt>{t('baja.cmp.net')}</dt><dd><strong>{m(x.net)}</strong></dd></div>
              <div><dt>{t('baja.cmp.taxes')}</dt><dd>{x.indemnity ? (x.taxable ? `${m(x.taxable)} ${t('baja.cmp.taxed')}` : t('baja.cmp.exempt')) : '—'}</dd></div>
              <div><dt>{t('baja.cmp.contributes')}</dt><dd>{x.indemnity ? (x.contributes ? `${m(x.contributes)} ${t('baja.cmp.yes')}` : t('baja.cmp.no')) : '—'}</dd></div>
            </dl>
          </div>))}
      </div>
      <p className="ayuda">{t('baja.cmpNote')}</p>
    </section>)
}
