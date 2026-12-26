import { Fragment, useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { quantity } from '../costs'
import { companyPath } from '../router'
import { conceptTags, costFlow, employerParts, lineFormula, qtyPrice, receiptBlocks, receiptCode, receiptFooter, receiptLegend } from '../nomina'
import Link from './Link'
import Empty from './Empty'
import ErrorBox from './ErrorBox'
import Loading from './Loading'

// El número de un bloque del recibo (solo se ve con «Explicar» y en el recibo explicado)
const N = ({ n, on }) => (on ? <span className="recibo-num" aria-hidden="true">{n}</span> : null)

// Una línea del recibo: código, cuantía × precio, concepto con sus marcas y su ayuda, y el importe en su columna
function Row({ l, ctx, side }) {
  const { t, label, help, fmt, m, open, toggle, explain } = ctx
  const key = `${l.section}-${l.line_no}`
  const shown = explain || open === key
  const tags = conceptTags(l)
  const h = help(l)
  return (
    <>
      <tr className="recibo-fila">
        <td className="codigo">{receiptCode(l)}</td>
        <td className="cuantia">{qtyPrice(l, fmt) || (l.pct != null ? lineFormula(l, fmt) : '')}</td>
        <td className="concepto-celda">
          <span className="concepto-texto">{label(l)}</span>
          {tags.length > 0 && <span className="marcas" title={t('nomi.tagHelp')}>{tags.map((x) => <i key={x} className={`marca ${x}`}>{t(`nomi.tag.${x}`)}</i>)}</span>}
          {h && <button type="button" className="ayuda-linea" aria-expanded={shown} aria-label={t('nomi.rcpt.helpAria').replace('{c}', label(l))} onClick={() => toggle(key)}>?</button>}
        </td>
        <td className="num">{side === 'earning' ? m(l.amount) : ''}</td>
        <td className="num">{side === 'deduction' ? m(l.amount) : ''}</td>
      </tr>
      {h && shown && <tr className="recibo-ayuda"><td /><td colSpan={4}>{h}</td></tr>}
    </>)
}

// v0.77.0 · LA NÓMINA, EXPLICADA (ADR 0088) · v0.78.0 (ADR 0089): el recibo con la estructura del recibo de salarios
// oficial (cabecera de la empresa, trabajador, líneas con código y cuantía × precio, pie con las bases y el líquido, y la
// aportación de la empresa en sus cuatro apartados), el botón «Explicar» (bloques numerados y una leyenda al lado), la
// ayuda de cada línea y la impresión A4 en dos versiones: «recibo» y «recibo explicado» (con la leyenda en otra hoja).
// Las cifras son las que guardó erp.run_payroll; aquí no se calcula nada.
export default function PayrollSlip({ company, initial }) {
  const { t, language } = useI18n()
  const [runs, setRuns] = useState(null)
  const [runId, setRunId] = useState(null)
  const [slips, setSlips] = useState([])
  const [lines, setLines] = useState([])
  const [groups, setGroups] = useState([])
  const [header, setHeader] = useState({})
  const [who, setWho] = useState(null)
  const [explain, setExplain] = useState(false)
  const [open, setOpen] = useState(null)
  const [error, setError] = useState('')
  const locale = language === 'en' ? 'en-GB' : 'es-ES'
  const m = (v) => money(v, language)
  const q = (v) => quantity(v, language)
  const d = (v) => Number(v).toLocaleString(locale, { minimumFractionDigits: 3, maximumFractionDigits: 3 })
  const p = (v) => `${Number(v).toLocaleString(locale, { minimumFractionDigits: 2, maximumFractionDigits: 2 })} %`
  const nameOf = (x) => (language === 'en' ? x.name_en || x.name : x.name)
  const monthName = (dt) => new Date(`${String(dt).slice(0, 10)}T00:00:00Z`).toLocaleDateString(locale, { month: 'long', year: 'numeric', timeZone: 'UTC' })

  useEffect(() => {
    supabase.from('v_payroll_runs').select('*').eq('company_id', company.id).eq('status', 'posted')
      .order('period', { ascending: false }).then(({ data, error: e }) => {
        if (e) return setError(e.code === 'PGRST205' || e.code === '42P01' ? t('nom.dbMissing') : e.message)
        // v0.79.0 · las liquidaciones (finiquitos) tienen su propio recibo en «Baja y finiquito»
        const list = (data ?? []).filter((r) => r.kind !== 'termination')
        setRuns(list)
        const want = initial ? list.find((r) => String(r.period).startsWith(initial)) : null
        setRunId((want ?? list[0])?.id ?? null)
      })
  }, [company.id])   // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    if (!runId) return
    const run = (runs ?? []).find((r) => r.id === runId)
    Promise.all([
      supabase.from('payslips').select('*, employees(code, name, contract_type, agreement_group, seniority_date, at_ep_pct)').eq('run_id', runId),
      supabase.from('payslip_lines').select('*').eq('run_id', runId).order('line_no'),
      supabase.from('labor_agreements').select('year, agreement_groups(code, name, name_en, ss_group)').eq('company_id', company.id)
        .eq('year', Number(String(run?.period ?? '').slice(0, 4))),
      // la cabecera del recibo (domicilio y código de cuenta de cotización): la empresa que llega no los trae
      supabase.from('companies').select('payroll_address, payroll_ccc').eq('id', company.id),
    ]).then(([s, l, g, h]) => {
      setHeader(h.error ? {} : h.data?.[0] ?? {})
      const bad = s.error || l.error
      if (bad) return setError(bad.code === 'PGRST205' || bad.code === '42P01' ? t('nomi.dbMissing') : bad.message)
      const list = (s.data ?? []).sort((a, b) => String(a.employees?.code).localeCompare(String(b.employees?.code)))
      setSlips(list); setLines(l.data ?? []); setGroups(g.error ? [] : g.data?.[0]?.agreement_groups ?? [])
      setWho((w) => (list.some((x) => x.employee_id === w) ? w : (list.find((x) => x.employees?.name === 'Marta') ?? list[0])?.employee_id ?? null))
    })
  }, [runId])   // eslint-disable-line react-hooks/exhaustive-deps

  // Imprimir: el CSS de impresión deja solo el recibo (y, en el explicado, la leyenda en una segunda hoja)
  useEffect(() => {
    const done = () => { delete document.body.dataset.imprimir }
    window.addEventListener('afterprint', done)
    return () => { window.removeEventListener('afterprint', done); done() }
  }, [])
  const print = (kind) => { document.body.dataset.imprimir = kind; window.print() }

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
  const fmt = { m, q, p, d }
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
  const ctx = { t, label, help, fmt, m, open, explain, toggle: (k) => setOpen((o) => (o === k ? null : k)) }
  const e = slip?.employees ?? {}
  const grp = groups.find((g) => g.code === e.agreement_group)
  const foot = slip ? receiptFooter(slip, mine) : null
  const parts = employerParts(mine)
  const legend = receiptLegend(t)
  const inKind = mine.find((l) => l.section === 'in_kind')   // v1.10.0 · la manutención en especie: no es dinero, solo mueve las bases
  const [y, mo] = String(run?.period ?? '').slice(0, 7).split('-')

  return (
    <>
      <section className="tarjeta nomina-recibo ancho no-imprimir">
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
                  {x.inside && !x.hidden && <span>{m(x.amount)}</span>}
                </div>))}
            </div>
            {flow.parts.some((x) => !x.inside && !x.hidden) && (
              <div className={`flujo-fuera filas-${flow.parts.some((x) => !x.inside && !x.hidden && x.row === 1) ? 2 : 1}`} aria-hidden="true">
                {flow.parts.filter((x) => !x.inside && !x.hidden).map((x) => (
                  <span key={x.id} className={`flujo-etiqueta fila-${x.row} al-${x.align} ${x.id}`} style={{ left: `${x.center}%` }}>
                    <i className={`muestra ${x.id}`} />{m(x.amount)}</span>))}
              </div>)}
            <ul className="flujo-leyenda">
              {flow.parts.map((x) => (
                <li key={x.id}><i className={`muestra ${x.id}`} aria-hidden="true" /> {t(`nomi.flow.${x.id}`)} <strong>{m(x.amount)} €</strong>
                  <small> · {Math.round(x.pct)} %</small></li>))}
            </ul>
            <p className="ayuda">{t('nomi.slip.flowHelp')}</p>
          </div>)}

        {slip && !legacy && (
          <div className="fila acciones-recibo">
            <button type="button" className={explain ? '' : 'secundario'} aria-pressed={explain} onClick={() => setExplain((x) => !x)}>
              {explain ? t('nomi.rcpt.explainOff') : `💬 ${t('nomi.rcpt.explain')}`}</button>
            <button type="button" className="secundario" onClick={() => print('recibo')}>🖨 {t('nomi.rcpt.print')}</button>
            <button type="button" className="secundario" onClick={() => print('explicado')}>🖨 {t('nomi.rcpt.printExplained')}</button>
            <small className="ayuda">{t('nomi.rcpt.printHelp')}</small>
          </div>)}
      </section>

      {slip && (
        <div className={`recibo-con-leyenda ancho ${explain ? 'explicando' : ''}`}>
          <section className="tarjeta recibo-salario recibo-imprimible" aria-label={t('nomi.slip.receiptAria').replace('{n}', e.name ?? '')}>
            {legacy ? <p className="aviso-suave">{t('nomi.slip.legacy')}</p> : (<>
              {/* 1 · Empresa */}
              <header className="recibo-cabecera rc-bloque">
                <N n={1} on={explain} />
                <div><span>{t('nomi.slip.company')}</span><strong>{company.name}</strong></div>
                <div><span>{t('nomi.rcpt.address')}</span><strong>{header.payroll_address ?? t('nomi.rcpt.noHeader')}</strong></div>
                <div><span>{t('nomi.rcpt.ccc')}</span><strong>{header.payroll_ccc ?? t('nomi.rcpt.noHeader')}</strong></div>
              </header>
              {/* 2 · Trabajador y periodo */}
              <div className="recibo-trabajador rc-bloque">
                <N n={2} on={explain} />
                <div><span>{t('nomi.slip.employee')}</span><strong>{e.code} · {e.name}</strong></div>
                <div><span>{t('nomi.rcpt.category')}</span><strong>{grp ? nameOf(grp) : '—'}</strong></div>
                <div><span>{t('nomi.rcpt.ssGroup')}</span><strong>{grp?.ss_group ?? '—'}</strong></div>
                <div><span>{t('nomi.rcpt.contract')}</span><strong>{t(`nomi.rcpt.contractCode.${e.contract_type}`)}</strong></div>
                <div><span>{t('nomi.rcpt.seniority')}</span><strong>{e.seniority_date ? shortDate(e.seniority_date) : '—'}</strong></div>
                <div><span>{t('nomi.rcpt.period')}</span><strong>01/{mo}/{y} – {String(run?.period ?? '').slice(8, 10)}/{mo}/{y}</strong>
                  <small>{t('nomi.rcpt.days').replace('{d}', 30)}{run && <> · {t('fa.entry')} <Link to={companyPath(company.id, `asiento/${run.fiscal_year}/${run.entry_no}`)}>{run.entry_no}</Link></>}</small></div>
              </div>
              {/* 3 y 4 · Líneas: devengos y deducciones */}
              <div className="tabla-ancha rc-bloque" tabIndex={0} role="region" aria-label={t('nomi.rcpt.concept')}>
                <table className="tabla-recibo">
                  <thead><tr>
                    <th scope="col">{t('nomi.rcpt.code')}</th><th scope="col">{t('nomi.rcpt.qty')}</th><th scope="col">{t('nomi.rcpt.concept')}</th>
                    <th scope="col" className="num">{t('nomi.rcpt.earning')}</th><th scope="col" className="num">{t('nomi.rcpt.deduction')}</th>
                  </tr></thead>
                  <tbody className="rc-devengos">
                    <tr className="recibo-seccion"><th colSpan={5} scope="rowgroup"><N n={3} on={explain} /> I. {t('nomi.slip.earnings')}</th></tr>
                    {b.earnings.map((l) => <Row key={l.line_no} l={l} ctx={ctx} side="earning" />)}
                    {b.extraPaid.map((l) => <Row key={l.line_no} l={l} ctx={ctx} side="earning" />)}
                  </tbody>
                  <tbody className="rc-deducciones">
                    <tr className="recibo-seccion"><th colSpan={5} scope="rowgroup"><N n={4} on={explain} /> II. {t('nomi.slip.deductions')}</th></tr>
                    {b.deductions.map((l) => <Row key={l.line_no} l={l} ctx={ctx} side="deduction" />)}
                  </tbody>
                </table>
              </div>
              {/* 5 · Pie: bases y totales */}
              <div className="recibo-pie rc-bloque">
                <N n={5} on={explain} />
                <dl>
                  <div><dt>{t('nomi.rcpt.remuneration')}</dt><dd>{m(foot.remuneration)}</dd></div>
                  <div><dt>{t('nomi.rcpt.prorata')}</dt><dd>{m(foot.prorata)}</dd></div>
                  <div className="destacada"><dt>{t('nomi.rcpt.ccBase')}</dt><dd>{m(foot.ccBase)}</dd></div>
                  <div><dt>{t('nomi.rcpt.cpBase')}</dt><dd>{m(foot.cpBase)}</dd></div>
                  <div><dt>{t('nomi.rcpt.irpfBase')}</dt><dd>{m(foot.irpfBase)}</dd></div>
                </dl>
                {inKind && <p className="recibo-especie"><strong>{t('nomi.kind.meals')}: {m(inKind.amount)}</strong> {t(Number(inKind.amount) === 0 ? 'nomi.kind.zero' : 'nomi.kind.note')} {t(inKind.contributes ? 'nomi.kind.contrib' : 'nomi.kind.noContrib')} {t(inKind.tax === 'taxable' ? 'nomi.kind.taxed' : 'nomi.kind.noTax')}</p>}
                <dl>
                  <div><dt>{t('nomi.rcpt.totalEarned')}</dt><dd>{m(foot.gross)}</dd></div>
                  <div><dt>{t('nomi.rcpt.totalDeduct')}</dt><dd>−{m(foot.deductions)}</dd></div>
                </dl>
              </div>
              {/* 6 · Líquido */}
              <p className="recibo-liquido rc-bloque"><N n={6} on={explain} /><span>{t('nomi.rcpt.net')}</span><strong>{m(slip.net)} €</strong>
                <small>{t('nomi.slip.netHow').replace('{g}', m(b.gross)).replace('{s}', m(slip.ss_employee)).replace('{i}', m(slip.irpf))}</small></p>
              {/* 7 · Aportación de la empresa (cuatro apartados, siempre visibles) */}
              <div className="recibo-empresa rc-bloque">
                <h3><N n={7} on={explain} /> {t('nomi.rcpt.employerTitle')}</h3>
                <table className="tabla-recibo empresa">
                  <tbody>{parts.map((x) => (
                    <Fragment key={x.id}>
                      <tr className="recibo-apartado"><th scope="row" colSpan={2}>{t(`nomi.rcpt.part.${x.id}`)}</th>
                        <td className="num">{x.base != null ? <small>{t('nomi.rcpt.base')} {m(x.base)}</small> : ''}</td><td className="num"><strong>{m(x.total)}</strong></td></tr>
                      {x.items.length === 0 ? <tr className="recibo-vacio"><td colSpan={4}>{t('nomi.rcpt.partEmpty')}</td></tr>
                        : x.items.map((l) => (
                          <tr key={l.line_no} className="recibo-fila"><td className="codigo">{receiptCode(l)}</td><td>{label(l)}{(explain || open === `employer-${l.line_no}`) && <small className="ayuda-fila">{help(l)}</small>}</td>
                            <td className="num">{lineFormula(l, fmt)}</td><td className="num">{m(l.amount)}</td></tr>))}
                    </Fragment>))}</tbody>
                </table>
              </div>
              {/* 8 · Coste para la empresa */}
              <p className="recibo-coste rc-bloque"><N n={8} on={explain} />{t('nomi.slip.cost').replace('{g}', m(b.gross)).replace('{s}', m(b.ssEmployer)).replace('{c}', m(b.cost))}</p>
              {(slip.warnings ?? []).map((w) => <p key={w.code} className="aviso">⚠ {t(`nomi.warn.${w.code}`).replace('{m}', m(w.min_base ?? w.max_base)).replace('{y}', w.year).replace('{d}', w.days).replace('{t}', w.of)}</p>)}
              <p className="ayuda">{t('nomi.rcpt.date')}</p>
            </>)}
          </section>

          {!legacy && (
            <aside className="tarjeta recibo-leyenda" aria-label={t('nomi.rcpt.legendTitle')}>
              <h3>{t('nomi.rcpt.legendTitle')}</h3>
              <p className="ayuda">{t('nomi.rcpt.legendIntro')}</p>
              <ol>{legend.map((x) => <li key={x.id}><span className="recibo-num" aria-hidden="true">{x.n}</span><div><strong>{x.title}</strong><p>{x.text}</p></div></li>)}</ol>
              <p className="ayuda">{e.name}: {t('nomi.rcpt.net')} {m(slip.net)} € · {t('nomi.rcpt.cost')} {m(b.cost)} €</p>
            </aside>)}
        </div>)}
    </>
  )
}
