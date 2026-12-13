import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { quantity } from '../costs'
import { companyPath } from '../router'
import { costFlow, lineFormula, receiptBlocks } from '../nomina'
import Link from './Link'
import Empty from './Empty'
import ErrorBox from './ErrorBox'
import Loading from './Loading'

// Una línea del recibo: el concepto, su cálculo («1.693,33 × 23,60 %»), qué es y el importe
function Line({ l, sign = '', label, help, fmt, m }) {
  return (
    <li className="recibo-linea">
      <div className="recibo-concepto">
        <strong>{label(l)}</strong>
        {lineFormula(l, fmt) && <span className="formula-linea">{lineFormula(l, fmt)}</span>}
        {help(l) && <small>{help(l)}</small>}
      </div>
      <span className="recibo-importe">{sign}{m(l.amount)}</span>
    </li>)
}

// v0.77.0 · LA NÓMINA (ADR 0088): el recibo de salario de un empleado en un mes contabilizado, con el formato oficial
// (devengos, deducciones, bases y aportación de la empresa) y cada línea explicada. Arriba, una barra que enseña de un
// vistazo adónde va el coste de la empresa: neto, IRPF, Seguridad Social del trabajador y de la empresa.
// Las cifras son las que guardó erp.run_payroll (0116); aquí no se calcula nada.
export default function PayrollSlip({ company, initial }) {
  const { t, language } = useI18n()
  const [runs, setRuns] = useState(null)
  const [runId, setRunId] = useState(null)
  const [slips, setSlips] = useState([])
  const [lines, setLines] = useState([])
  const [who, setWho] = useState(null)
  const [error, setError] = useState('')
  const m = (v) => money(v, language)
  const q = (v) => quantity(v, language)
  const p = (v) => `${Number(v).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { minimumFractionDigits: 2, maximumFractionDigits: 2 })} %`
  const nameOf = (x) => (language === 'en' ? x.name_en || x.name : x.name)
  const monthName = (d) => new Date(`${String(d).slice(0, 10)}T00:00:00Z`).toLocaleDateString(language === 'en' ? 'en-GB' : 'es-ES', { month: 'long', year: 'numeric', timeZone: 'UTC' })

  useEffect(() => {
    supabase.from('v_payroll_runs').select('id, period, status, entry_no, fiscal_year').eq('company_id', company.id).eq('status', 'posted')
      .order('period', { ascending: false }).then(({ data, error: e }) => {
        if (e) return setError(e.code === 'PGRST205' || e.code === '42P01' ? t('nom.dbMissing') : e.message)
        setRuns(data ?? [])
        const want = initial ? (data ?? []).find((r) => String(r.period).startsWith(initial)) : null
        setRunId((want ?? (data ?? [])[0])?.id ?? null)
      })
  }, [company.id])   // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    if (!runId) return
    Promise.all([
      supabase.from('payslips').select('*, employees(code, name, contract_type, agreement_group, seniority_date, at_ep_pct)').eq('run_id', runId),
      supabase.from('payslip_lines').select('*').eq('run_id', runId).order('line_no'),
    ]).then(([s, l]) => {
      const bad = s.error || l.error
      if (bad) return setError(bad.code === 'PGRST205' || bad.code === '42P01' ? t('nomi.dbMissing') : bad.message)
      const list = (s.data ?? []).sort((a, b) => String(a.employees?.code).localeCompare(String(b.employees?.code)))
      setSlips(list); setLines(l.data ?? [])
      setWho((w) => (list.some((x) => x.employee_id === w) ? w : (list.find((x) => x.employees?.name === 'Marta') ?? list[0])?.employee_id ?? null))
    })
  }, [runId])   // eslint-disable-line react-hooks/exhaustive-deps

  if (error) return <section className="tarjeta"><h2>{t('nomi.slip.title')}</h2><ErrorBox error={error} company={company} /></section>
  if (runs === null) return <Loading />
  if (runs.length === 0) return (
    <section className="tarjeta"><h2>{t('nomi.slip.title')}</h2>
      <Empty icon="🧾" text={t('nomi.slip.empty')} help={t('nomi.slip.emptyHelp')} action={t('nomi.slip.emptyAction')} to={companyPath(company.id, 'payroll')} /></section>)

  const run = runs.find((r) => r.id === runId)
  const slip = slips.find((s) => s.employee_id === who)
  const mine = lines.filter((l) => l.employee_id === who)
  const b = receiptBlocks(mine)
  const legacy = slip && mine.length === 0
  const flow = slip ? costFlow({ net: slip.net, irpf: slip.irpf, ssEmployee: slip.ss_employee, ssEmployer: slip.ss_employer }) : null
  const fmt = { m, q, p }
  const label = (l) => {
    if (l.section === 'earning' && l.concept === 'base_salary') return t('nomi.c.base_salary')
    if (l.name && !['base'].includes(l.section)) return nameOf(l)
    return t(`nomi.c.${l.concept}`)
  }
  const help = (l) => {
    const k = l.section === 'employee' || l.section === 'employer' ? `nomi.h.ss_${l.concept}` : `nomi.h.${l.concept}`
    const s = t(k)
    if (s === k) return l.section === 'earning' && l.name ? t(l.concept === 'base_salary' ? 'nomi.h.base_salary' : 'nomi.h.bonus') : ''
    return s.replace('{g}', l.name ? nameOf(l) : '')
  }
  const e = slip?.employees ?? {}

  return (
    <>
      <section className="tarjeta nomina-recibo ancho">
        <div className="escandallo-cabecera">
          <div>
            <h2>{t('nomi.slip.title')}</h2>
            <p className="ayuda">{t('nomi.slip.intro')}</p>
          </div>
          {runs.length > 1 && (
            <label>{t('nom.month')}
              <select value={runId ?? ''} onChange={(ev) => setRunId(ev.target.value)}>
                {runs.map((r) => <option key={r.id} value={r.id}>{monthName(r.period)}</option>)}
              </select>
            </label>)}
        </div>

        <div className="chips-empleados" role="tablist" aria-label={t('nomi.slip.who')}>
          {slips.map((s) => (
            <button key={s.employee_id} type="button" role="tab" aria-selected={s.employee_id === who}
                    className={s.employee_id === who ? 'chip-empleado activo' : 'chip-empleado'} onClick={() => setWho(s.employee_id)}>
              <span className="inicial" aria-hidden="true">{String(s.employees?.name ?? '?').slice(0, 1)}</span>
              <span>{s.employees?.name}<small>{m(s.net)} €</small></span>
            </button>))}
        </div>

        {slip && flow && (
          <div className="flujo-coste" aria-label={t('nomi.slip.flowAria').replace('{c}', m(flow.total)).replace('{n}', m(slip.net))}>
            <p className="flujo-titulo">{t('nomi.slip.flowTitle').replace('{n}', e.name ?? '').replace('{net}', m(slip.net)).replace('{c}', m(flow.total))}</p>
            <div className="flujo-llave" style={{ width: `${100 - flow.parts[3].pct}%` }}><span>{t('nomi.slip.gross')} {m(flow.gross)} €</span></div>
            <div className="flujo-barra">
              {flow.parts.map((x) => (
                <div key={x.id} className={`tramo ${x.id}`} style={{ width: `${x.pct}%` }} title={`${t(`nomi.flow.${x.id}`)}: ${m(x.amount)} €`}>
                  {x.pct > 9 && <span>{m(x.amount)}</span>}
                </div>))}
            </div>
            <ul className="flujo-leyenda">
              {flow.parts.map((x) => (
                <li key={x.id}><i className={`muestra ${x.id}`} aria-hidden="true" /> {t(`nomi.flow.${x.id}`)} <strong>{m(x.amount)} €</strong>
                  <small> · {Math.round(x.pct)} %</small></li>))}
            </ul>
            <p className="ayuda">{t('nomi.slip.flowHelp')}</p>
          </div>)}
      </section>

      {slip && (
        <section className="tarjeta recibo-salario ancho" aria-label={t('nomi.slip.receiptAria').replace('{n}', e.name ?? '')}>
          <header className="recibo-cabecera">
            <div><span>{t('nomi.slip.company')}</span><strong>{company.name}</strong></div>
            <div><span>{t('nomi.slip.employee')}</span><strong>{e.code} · {e.name}</strong>
              <small>{t(`nom.contract.${e.contract_type}`)}{e.seniority_date ? ` · ${t('nomi.slip.senior')} ${shortDate(e.seniority_date)}` : ''}</small></div>
            <div><span>{t('nomi.slip.period')}</span><strong>{run ? monthName(run.period) : ''}</strong>
              {run && <small>{t('fa.entry')} <Link to={companyPath(company.id, `asiento/${run.fiscal_year}/${run.entry_no}`)}>{run.entry_no}</Link></small>}</div>
          </header>
          {legacy ? <p className="aviso-suave">{t('nomi.slip.legacy')}</p> : (<>
            <div className="recibo-bloques">
              <div className="recibo-bloque devengos">
                <h3>I. {t('nomi.slip.earnings')}</h3>
                <ul>{b.earnings.map((l) => <Line label={label} help={help} fmt={fmt} m={m} key={l.line_no} l={l} />)}</ul>
                <p className="recibo-total"><span>{t('nomi.slip.totalEarnings')}</span><strong>{m(b.gross)}</strong></p>
                {b.extraPaid.map((l) => <ul key={l.line_no}><Line label={label} help={help} fmt={fmt} m={m} l={l} /></ul>)}
              </div>
              <div className="recibo-bloque deducciones">
                <h3>II. {t('nomi.slip.deductions')}</h3>
                <ul>{b.deductions.map((l) => <Line label={label} help={help} fmt={fmt} m={m} key={l.line_no} l={l} sign="−" />)}</ul>
                <p className="recibo-total"><span>{t('nomi.slip.totalDeductions')}</span><strong>−{m(Number(slip.ss_employee) + Number(slip.irpf))}</strong></p>
              </div>
            </div>
            <p className="recibo-liquido"><span>{t('nomi.slip.net')}</span><strong>{m(slip.net)} €</strong>
              <small>{t('nomi.slip.netHow').replace('{g}', m(b.gross)).replace('{s}', m(slip.ss_employee)).replace('{i}', m(slip.irpf))}</small></p>
            <div className="recibo-bloques">
              <div className="recibo-bloque bases">
                <h3>{t('nomi.slip.bases')}</h3>
                <ul>{b.bases.map((l) => <Line label={label} help={help} fmt={fmt} m={m} key={l.line_no} l={l} />)}</ul>
                {(slip.warnings ?? []).map((w) => <p key={w.code} className="aviso">⚠ {t(`nomi.warn.${w.code}`).replace('{m}', m(w.min_base ?? w.max_base))}</p>)}
              </div>
              <div className="recibo-bloque empresa">
                <h3>{t('nomi.slip.employer')}</h3>
                <ul>{b.employer.map((l) => <Line label={label} help={help} fmt={fmt} m={m} key={l.line_no} l={l} />)}</ul>
                <p className="recibo-total"><span>{t('nomi.slip.totalEmployer')}</span><strong>{m(b.ssEmployer)}</strong></p>
              </div>
            </div>
            <p className="recibo-coste">{t('nomi.slip.cost').replace('{g}', m(b.gross)).replace('{s}', m(b.ssEmployer)).replace('{c}', m(b.cost))}</p>
            <p className="ayuda">{t('nomi.slip.fictitious')}</p>
          </>)}
        </section>)}
    </>
  )
}
