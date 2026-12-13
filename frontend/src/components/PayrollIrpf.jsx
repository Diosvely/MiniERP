import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money } from '../format'
import { workDate } from '../workDate'
import { companyPath } from '../router'
import { monthEnd } from '../payroll'
import { barWidth, irpfSteps, retribParts } from '../nomina'
import Empty from './Empty'
import ErrorBox from './ErrorBox'
import Loading from './Loading'

// Un peldaño de la escalera: el signo, el nombre con su frase, una barra a escala y el importe
function Step({ s, max, t, m }) {
  return (
    <li className={`irpf-peldano ${s.sign === '=' ? 'resultado' : ''}`}>
      <span className="irpf-signo" aria-hidden="true">{s.sign}</span>
      <div className="irpf-peldano-texto">
        <strong>{t(`nomi.irpf.step.${s.id}`)}</strong>
        <small>{t(`nomi.irpf.stepHelp.${s.id}`)}</small>
      </div>
      <span className="barra-pista" aria-hidden="true"><span className={`barra-relleno irpf-${s.id}`} style={{ width: `${barWidth(s.amount, max)}%` }} /></span>
      <span className="irpf-importe">{s.sign === '−' ? '−' : ''}{m(s.amount)} €</span>
    </li>)
}

// v0.78.0 · IRPF DEL TRABAJADOR (ADR 0089): cómo calcula la empresa el % de IRPF de cada nómina con el procedimiento
// general de Hacienda, paso a paso y con barras: lo que ganarás en el año → base → escala y mínimo → límite del 43 % →
// cuota → tipo truncado. Y por qué cambia de un mes a otro (la regularización). Lo calcula erp.irpf_calc (0117).
export default function PayrollIrpf({ company, initial }) {
  const { t, language } = useI18n()
  const [month, setMonth] = useState(null)
  const [employees, setEmployees] = useState(null)
  const [calcs, setCalcs] = useState({})       // { [employee_id]: irpf_calc }
  const [who, setWho] = useState(null)
  const [error, setError] = useState('')
  const locale = language === 'en' ? 'en-GB' : 'es-ES'
  const m = (v) => money(v, language)
  const p = (v, d = 2) => `${Number(v).toLocaleString(locale, { minimumFractionDigits: d, maximumFractionDigits: d })} %`
  const monthName = (ym) => new Date(`${ym}-01T00:00:00Z`).toLocaleDateString(locale, { month: 'long', year: 'numeric', timeZone: 'UTC' })

  useEffect(() => {
    Promise.all([
      supabase.from('employees').select('id, code, name, irpf_auto, irpf_pct, hire_date, end_date').eq('company_id', company.id).order('code'),
      supabase.from('payroll_runs').select('period').eq('company_id', company.id).eq('status', 'posted').order('period', { ascending: false }).limit(1),
    ]).then(([e, r]) => {
      const bad = e.error || r.error
      if (bad) return setError(bad.code === '42703' || bad.code === 'PGRST204' ? t('nomi.dbMissing') : bad.message)
      setEmployees(e.data ?? [])
      setMonth(initial || String(r.data?.[0]?.period ?? workDate(company)).slice(0, 7))
    })
  }, [company.id])   // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    if (!month || !employees) return
    let alive = true
    const period = monthEnd(month)
    const active = employees.filter((e) => e.irpf_auto && e.hire_date <= period && (!e.end_date || e.end_date >= `${month}-01`))
    Promise.all(active.map((e) => supabase.rpc('irpf_calc', { p_employee: e.id, p_period: period }))).then((rs) => {
      if (!alive) return
      const bad = rs.find((x) => x.error)
      if (bad) {
        setCalcs({})
        const msg = bad.error.message ?? ''
        return setError(msg.includes('IRPF parameters') ? t('nomi.irpf.noParams').replace('{y}', month.slice(0, 4))
          : bad.error.code === 'PGRST202' ? t('nomi.dbMissing') : msg)
      }
      setError('')
      const out = Object.fromEntries(active.map((e, i) => [e.id, rs[i].data]))
      setCalcs(out)
      setWho((w) => (out[w] ? w : (active.find((e) => e.name === 'Marta') ?? active[0])?.id ?? null))
    })
    return () => { alive = false }
  }, [month, employees])   // eslint-disable-line react-hooks/exhaustive-deps

  if (!employees && !error) return <Loading />
  const auto = (employees ?? []).filter((e) => e.irpf_auto)
  const header = (
    <section className="tarjeta ancho">
      <div className="escandallo-cabecera">
        <div>
          <h2>{t('nomi.irpf.title')}</h2>
          <p className="ayuda">{t('nomi.irpf.intro')}</p>
        </div>
        <label className="campo-fecha">{t('nomi.irpf.month')}
          <input type="month" value={month ?? ''} onChange={(e) => e.target.value && setMonth(e.target.value)} /></label>
      </div>
      <ErrorBox error={error} company={company} />
      {auto.length > 0 && (
        <div className="chips-empleados" role="tablist" aria-label={t('nomi.irpf.who')}>
          {auto.map((e) => (
            <button key={e.id} type="button" role="tab" aria-selected={e.id === who} disabled={!calcs[e.id]}
                    className={e.id === who ? 'chip-empleado activo' : 'chip-empleado'} onClick={() => setWho(e.id)}>
              <span className="inicial" aria-hidden="true">{String(e.name).slice(0, 1)}</span>
              <span>{e.name}<small>{calcs[e.id] ? p(calcs[e.id].pct) : '—'}</small></span>
            </button>))}
        </div>)}
    </section>)
  if (auto.length === 0) return (<>{header}<section className="tarjeta">
    <Empty icon="🧮" text={t('nomi.irpf.empty')} help={t('nomi.irpf.emptyHelp')} action={t('nomi.irpf.emptyAction')} to={companyPath(company.id, 'payroll')} /></section></>)

  const c = calcs[who]
  if (!c) return header
  const emp = auto.find((e) => e.id === who)
  const steps = irpfSteps(c)
  const parts = retribParts(c)
  const maxQ = Math.max(Number(c.quota_scale), Number(c.limit43 ?? 0), 1)
  const changed = c.mode === 'regularized' && c.previous && Number(c.previous.pct) !== Number(c.pct)
  const mins = c.min ?? {}

  return (
    <>
      {header}
      <section className="tarjeta ancho irpf-titular" aria-live="polite">
        <p className="irpf-grande">
          <span>{t('nomi.irpf.headline').replace('{n}', emp?.name ?? '').replace('{m}', monthName(month))}</span>
          <strong>{p(c.pct)}</strong>
          {changed && <small className="irpf-antes">{t('nomi.irpf.changed').replace('{p}', p(c.previous.pct))} → {p(c.pct)}</small>}
        </p>
        <p className="ayuda">{t('nomi.irpf.headlineIrpf').replace('{i}', m(c.irpf)).replace('{b}', m(c.month_base))}</p>
      </section>

      <section className="tarjeta ancho irpf-pasos">
        <h3>1 · {t('nomi.irpf.how')}</h3>
        <p className="ayuda">{t('nomi.irpf.howHelp')}</p>
        <h4>{t('nomi.irpf.retribTitle')} · {m(c.retrib)} €</h4>
        <div className="irpf-apilada" role="img" aria-label={parts.map((x) => `${t(`nomi.irpf.part.${x.id}`).replace('{n}', '')} ${m(x.amount)} €`).join(' · ')}>
          {parts.map((x) => <span key={x.id} className={`trozo ${x.id}`} style={{ width: `${x.pct}%` }}>{x.pct > 12 && m(x.amount)}</span>)}
        </div>
        <ul className="flujo-leyenda">
          {parts.map((x) => (
            <li key={x.id}><i className={`muestra ${x.id}`} aria-hidden="true" /> {t(`nomi.irpf.part.${x.id}`).replace('{n}', x.id === 'accumulated' ? c.accumulated.months : c.forecast.months)} <strong>{m(x.amount)} €</strong></li>))}
        </ul>
        <p className="ayuda">{t('nomi.irpf.retribHelp')}</p>
        <ol className="irpf-escalera">{steps.map((s) => <Step key={s.id} s={s} max={c.retrib} t={t} m={m} />)}</ol>
      </section>

      <section className="tarjeta ancho irpf-pasos">
        <h3>2 · {t('nomi.irpf.scaleTitle')}</h3>
        <p className="ayuda">{t('nomi.irpf.scaleHelp')}</p>
        <div className="irpf-minimo">
          <strong>{t('nomi.irpf.min.title').replace('{m}', m(mins.total))}</strong>
          <ul className="chips-minimo">
            {['personal', 'descendants', 'under3', 'ascendants', 'disability'].filter((k) => Number(mins[k]) > 0).map((k) => (
              <li key={k}>{t(`nomi.irpf.min.${k}`)} <strong>{m(mins[k])} €</strong></li>))}
          </ul>
        </div>
        <ol className="irpf-escalera">
          <li className="irpf-peldano"><span className="irpf-signo" aria-hidden="true" /><div className="irpf-peldano-texto"><strong>{t('nomi.irpf.scaleBase')}</strong><small>{m(c.base)} €</small></div>
            <span className="barra-pista" aria-hidden="true"><span className="barra-relleno irpf-base" style={{ width: `${barWidth(c.scale_base, c.scale_base)}%` }} /></span>
            <span className="irpf-importe">{m(c.scale_base)} €</span></li>
          <li className="irpf-peldano"><span className="irpf-signo" aria-hidden="true">−</span><div className="irpf-peldano-texto"><strong>{t('nomi.irpf.scaleMin')}</strong><small>{m(mins.total)} €</small></div>
            <span className="barra-pista" aria-hidden="true"><span className="barra-relleno irpf-ss" style={{ width: `${barWidth(c.scale_min, c.scale_base)}%` }} /></span>
            <span className="irpf-importe">−{m(c.scale_min)} €</span></li>
          <li className="irpf-peldano resultado"><span className="irpf-signo" aria-hidden="true">=</span><div className="irpf-peldano-texto"><strong>{t('nomi.irpf.quotaScale')}</strong></div>
            <span className="barra-pista" aria-hidden="true"><span className="barra-relleno irpf-quota" style={{ width: `${barWidth(c.quota_scale, c.scale_base)}%` }} /></span>
            <span className="irpf-importe">{m(c.quota_scale)} €</span></li>
        </ol>
      </section>

      <section className="tarjeta ancho irpf-pasos">
        <h3>3 · {t('nomi.irpf.limitTitle')}</h3>
        {c.below_limit ? <p className="aviso-suave">{t('nomi.irpf.below').replace('{e}', m(c.exclusion_limit))}</p> : (<>
          <p className="ayuda">{t('nomi.irpf.limitHelp').replace('{e}', m(c.exclusion_limit))}</p>
          {c.limit43 != null ? (
            <div className="irpf-comparar">
              <div className={c.limit43_applies ? 'tachada' : 'gana'}><span>{t('nomi.irpf.quotaScale')}</span>
                <span className="barra-pista"><span className="barra-relleno irpf-quota" style={{ width: `${barWidth(c.quota_scale, maxQ)}%` }} /></span><strong>{m(c.quota_scale)} €</strong></div>
              <div className={c.limit43_applies ? 'gana' : 'tachada'}><span>43 %</span>
                <span className="barra-pista"><span className="barra-relleno irpf-limite" style={{ width: `${barWidth(c.limit43, maxQ)}%` }} /></span><strong>{m(c.limit43)} €</strong></div>
            </div>) : null}
          <p className="cuadre ok">{c.limit43 == null ? t('nomi.irpf.limitNone')
            : c.limit43_applies ? t('nomi.irpf.limitApplies').replace('{l}', m(c.limit43)).replace('{q}', m(c.quota_scale))
              : t('nomi.irpf.limitNo').replace('{q}', m(c.quota_scale)).replace('{l}', m(c.limit43))}</p>
        </>)}
        <div className="irpf-tipo">
          <div><span>{t('nomi.irpf.quota')}</span><strong>{m(c.quota)} €</strong></div>
          <div><span>{t('nomi.irpf.pctTitle')}</span>
            <strong>{p(c.general_pct)}</strong>
            {c.raw_pct != null && <small>{t('nomi.irpf.pctFormula').replace('{q}', m(c.quota)).replace('{r}', m(c.retrib)).replace('{x}', p(c.raw_pct, 4).replace(' %', ''))}</small>}
            {c.raw_pct != null && <small>{t('nomi.irpf.truncated').replace('{p}', p(c.general_pct))}</small>}
          </div>
        </div>
        {c.special_relation ? <p className="ayuda">{t('nomi.irpf.specialPct').replace('{p}', p(c.min_pct))}</p>
          : c.short_contract && <p className="ayuda">{t('nomi.irpf.minPct').replace('{p}', p(c.min_pct))}</p>}
      </section>

      <section className={`tarjeta ancho irpf-regulariza ${c.mode}`}>
        <h3>4 · {t('nomi.irpf.regTitle')}</h3>
        {c.mode === 'general' && <p>{t('nomi.irpf.general')}</p>}
        {c.mode === 'kept' && <p className="cuadre ok">✓ {t('nomi.irpf.kept').replace('{q}', m(c.quota)).replace('{p}', p(c.pct))}</p>}
        {c.mode === 'regularized' && (<>
          <p>{t('nomi.irpf.regText')}</p>
          <div className="irpf-antes-ahora">
            <div><span>{t('nomi.irpf.regFrom')}</span><strong>{p(c.previous?.pct ?? 0)}</strong><small>{t('nomi.irpf.quota')} {m(c.previous?.quota ?? 0)} €</small></div>
            <span className="flecha" aria-hidden="true">→</span>
            <div className="ahora"><span>{t('nomi.irpf.regTo')}</span><strong>{p(c.pct)}</strong><small>{t('nomi.irpf.quota')} {m(c.quota)} €</small></div>
          </div>
          <p className="formula-regulariza">{t('nomi.irpf.regFormula').replace('{q}', m(c.quota)).replace('{r}', m(c.retained)).replace('{l}', m(c.left))
            .replace('{x}', p(c.reg_raw_pct ?? 0, 4).replace(' %', ''))} → <strong>{p(c.pct)}</strong></p>
          {Number(c.reg_raw_pct) < 0 && <p className="aviso-suave">{t('nomi.irpf.regNegative')}</p>}
        </>)}
      </section>

      <section className="tarjeta ancho">
        <h3>{t('nomi.irpf.tableTitle')}</h3>
        <p className="ayuda">{t('nomi.irpf.tableHelp').replace('{m}', monthName(month))}</p>
        <div className="tabla-ancha" tabIndex={0} role="region" aria-label={t('nomi.irpf.tableTitle')}>
          <table className="tabla-irpf">
            <thead><tr>
              {['name', 'retrib', 'ss', 'net', 'red', 'base', 'quota', 'pct', 'mode'].map((k) => <th key={k} scope="col" className={k === 'name' || k === 'mode' ? '' : 'num'}>{t(`nomi.irpf.col.${k}`)}</th>)}
            </tr></thead>
            <tbody>{auto.filter((e) => calcs[e.id]).map((e) => {
              const x = calcs[e.id]
              return (
                <tr key={e.id} className={e.id === who ? 'marcada' : ''} onClick={() => setWho(e.id)}>
                  <td>{e.name}</td><td className="num">{m(x.retrib)}</td><td className="num">{m(x.ss)}</td><td className="num">{m(x.net_income)}</td>
                  <td className="num">{m(x.reduction)}</td><td className="num">{m(x.base)}</td>
                  <td className="num">{m(x.quota)}{x.limit43_applies && <><br /><small>{t('nomi.irpf.limitTag')}</small></>}</td>
                  <td className="num"><strong>{p(x.pct)}</strong></td>
                  <td><span className={`insignia modo-${x.mode}`}>{t(`nomi.irpf.mode.${x.mode}`)}</span></td>
                </tr>)
            })}</tbody>
          </table>
        </div>
        <p className="ayuda">{t('nomi.irpf.source').replace('{r}', c.legal_reference ?? '')}</p>
      </section>
    </>
  )
}
