import { useCallback, useEffect, useState } from 'react'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { supabase } from '../supabase'
import { useNotice } from '../notice'
import { CASH_ROWS, cashDate, invalidRule, rateKind, rulesPayload, usesRate } from '../budgetCash'
import { useBudgets } from '../useBudgets'
import BudgetCashChart from './BudgetCashChart'
import ErrorBox from './ErrorBox'
import Loading from './Loading'

// v0.85.0 · PRESUPUESTO DE TESORERÍA (ADR 0096): «ganar dinero no es tener dinero». Lo calcula erp.budget_cash (0124)
// desde las líneas de caja del presupuesto aprobado: cada importe con su mes de devengo, su cuenta y su fecha de cobro
// o pago. Los meses con impuestos llevan su texto; la tesorería negativa sale como necesidad de financiación. Debajo,
// la tesorería de partida y las reglas de cobro y pago, editables (erp.save_budget_cash_opening y
// erp.save_budget_cash_rules), con un diálogo de confirmación.
const SPANS = [3, 6, 12]

export default function BudgetCash({ company, readOnly }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [reload, setReload] = useState(0)
  const { budgets, error: bError } = useBudgets(company, reload)
  const [budgetId, setBudgetId] = useState(null)
  const [from, setFrom] = useState(null)   // 'AAAA-MM-01' o null (desde la tesorería de partida)
  const [span, setSpan] = useState(3)
  const [data, setData] = useState(null)
  const [error, setError] = useState('')
  const [rules, setRules] = useState(null)
  const [opening, setOpening] = useState(null)   // { date, amount } que se edita
  const [confirming, setConfirming] = useState(null)   // 'rules' | 'opening'
  const [busy, setBusy] = useState(false)
  const canWrite = !readOnly && ['admin', 'accountant'].includes(company.my_role)
  const budget = budgets?.find((b) => b.id === budgetId) ?? budgets?.[0]

  useEffect(() => {
    if (!budget) return
    let alive = true
    const start = from ?? budget.cash_opening_date ?? `${budget.year}-01-01`
    const [y, m] = start.slice(0, 7).split('-').map(Number)
    const end = new Date(Date.UTC(y, m - 1 + span, 0)).toISOString().slice(0, 10)
    supabase.rpc('budget_cash', { p_budget: budget.id, p_from: start, p_to: end }).then(({ data: d, error: e }) => {
      if (!alive) return
      if (e) return setError(e.code === 'PGRST202' || e.code === '42883' ? 'dbMissing11' : e.message)
      setError(''); setData(d); setRules(d.rules.map((r) => ({ ...r, days: r.days ?? '', pay_day: r.pay_day ?? '', rate: String(Number(r.rate)) })))
      setOpening({ date: d.opening.date ?? `${d.year}-01-01`, amount: d.opening.amount == null ? '0' : String(Number(d.opening.amount)) })
    })
    return () => { alive = false }
  }, [budget, from, span, reload])
  const refresh = useCallback(() => setReload((n) => n + 1), [])

  const err = bError || error
  if (err) return <section className="tarjeta"><h2>{t('cost.mb.cash.title')}</h2>{err === 'dbMissing11' ? <p>{t('cost.mb.dbMissing')}</p> : <ErrorBox error={err} company={company} />}</section>
  if (!budgets) return <Loading />
  if (!budget) return <section className="tarjeta"><h2>{t('cost.mb.cash.title')}</h2><p>{t('cost.mb.noBudget')}</p></section>
  if (!data) return <Loading />

  const m = (v) => money(v, language)
  const monthName = (y, n, style = 'long') => new Date(Date.UTC(y, n - 1, 1)).toLocaleDateString(language === 'en' ? 'en-GB' : 'es-ES', { month: style, timeZone: 'UTC' })
  const months = data.months ?? []
  const approved = data.status === 'approved'
  const qLabel = (q) => t(`cost.mb.q${q}`)
  const taxText = (x) => (x.taxes ?? []).map((tx) => t(`cost.mb.cash.tax_${tx.kind}`).replace('{q}', qLabel(tx.quarter))).join(' · ')
  const rowsShown = CASH_ROWS.filter((k) => months.some((x) => Number(x.rows?.[k] ?? 0) !== 0))
  const july = months.find((x) => (x.taxes ?? []).length > 0)
  const calm = months.find((x) => (x.taxes ?? []).length === 0)
  const minFinal = months.reduce((lo, x) => Math.min(lo, Number(x.final)), Infinity)
  const openingMonth = data.opening.date ? Number(data.opening.date.slice(5, 7)) : 1
  const fromOptions = []
  for (let k = 0; k < 12; k++) {
    const y = data.year + Math.floor((openingMonth - 1 + k) / 12), n = ((openingMonth - 1 + k) % 12) + 1
    fromOptions.push({ value: `${y}-${String(n).padStart(2, '0')}-01`, label: `${monthName(y, n)} ${y}` })
  }
  const fromValue = from ?? fromOptions[0].value
  const badRules = rules?.some(invalidRule)
  const badOpening = !opening || !opening.date || opening.amount === '' || !Number.isFinite(Number(opening.amount))

  async function save(kind) {
    setBusy(true)
    const res = kind === 'rules'
      ? await supabase.rpc('save_budget_cash_rules', { p: { company_id: company.id, rules: rulesPayload(rules) } })
      : await supabase.rpc('save_budget_cash_opening', { p: { budget_id: budget.id, date: opening.date, amount: Number(opening.amount) } })
    setBusy(false); setConfirming(null)
    if (res.error) return notice.error(res.error, { company })
    if (kind === 'opening') setFrom(null)
    refresh()
    notice.success({ title: t(`cost.mb.cash.done_${kind}`), lines: [t(`cost.mb.cash.doneHelp_${kind}`)] })
  }
  const setRule = (concept, field, value) => setRules((rs) => rs.map((r) => (r.concept === concept ? { ...r, [field]: value } : r)))
  const toggleMaterial = (concept, name) => setRules((rs) => rs.map((r) => {
    if (r.concept !== concept) return r
    const has = (r.materials ?? []).includes(name)
    return { ...r, materials: has ? r.materials.filter((x) => x !== name) : [...(r.materials ?? []), name] }
  }))
  const example = (r) => {
    const d = cashDate(data.year, 7, r)
    return d ? t('cost.mb.cash.example').replace('{d}', shortDate(d)) : ''
  }
  const otherMaterials = (data.materials ?? []).filter((x) => !rules.some((r) => (r.materials ?? []).includes(x)))

  const confirmBox = confirming && (
    <div className="anular">
      <p>{t(`cost.mb.cash.confirm_${confirming}`)}</p>
      <div className="fila">
        <button type="button" className="secundario" onClick={() => setConfirming(null)}>{t('cancel')}</button>
        <button type="button" disabled={busy} onClick={() => save(confirming)}>{t('cost.mb.cash.doSave')}</button>
      </div>
    </div>)

  return (
    <>
      <section className="tarjeta tesoreria-presupuesto">
        <div className="escandallo-cabecera">
          <div>
            <h2>{t('cost.mb.cash.title')} {data.year}</h2>
            <p className="ayuda">{t('cost.mb.cash.question')}</p>
          </div>
          <div className="fila">
            {budgets.length > 1 && (
              <label>{t('cost.bu.year')}
                <select value={budget.id} onChange={(e) => { setBudgetId(e.target.value); setFrom(null) }}>
                  {budgets.map((b) => <option key={b.id} value={b.id}>{b.year}</option>)}
                </select>
              </label>)}
            <label>{t('cost.mb.cash.from')}
              <select value={fromValue} onChange={(e) => setFrom(e.target.value)}>
                {fromOptions.map((o) => <option key={o.value} value={o.value}>{o.label}</option>)}
              </select>
            </label>
            <label>{t('cost.mb.cash.span')}
              <select value={span} onChange={(e) => setSpan(Number(e.target.value))}>
                {SPANS.map((n) => <option key={n} value={n}>{t('cost.mb.cash.months').replace('{n}', n)}</option>)}
              </select>
            </label>
          </div>
        </div>
        {!approved && <p className="aviso-suave">{t('cost.mb.cash.draft')}</p>}
        {data.opening.missing && <p className="aviso-suave">{t('cost.mb.cash.noOpening')}</p>}
        <p className="ayuda">{t('cost.mb.cash.intro')}</p>

        {approved && months.length > 0 && (
          <>
            <div className="kpis-margen kpis-tres">
              <div><span>{t('cost.mb.cash.kpiOpening').replace('{d}', shortDate(data.from))}</span><strong>{m(data.opening_balance)} €</strong></div>
              <div><span>{t('cost.mb.cash.kpiBalance')}</span><strong>{m(data.totals.balance)} €</strong></div>
              <div className={`destacado ${Number(data.totals.final) < 0 ? 'unfavourable' : ''}`}>
                <span>{Number(data.totals.final) < 0 ? t('cost.mb.cash.kpiNeed').replace('{d}', shortDate(data.to)) : t('cost.mb.cash.kpiFinal').replace('{d}', shortDate(data.to))}</span>
                <strong>{m(Math.abs(Number(data.totals.final)))} €</strong>
                {minFinal < 0 && Number(data.totals.final) >= 0 && <small>{t('cost.mb.cash.kpiNeedSome')}</small>}</div>
            </div>
            <div className="tabla-ancha">
              <table className="tabla-costes tesoreria-tabla">
                <thead>
                  <tr><th></th>{months.map((x) => (
                    <th key={`${x.year}-${x.month}`} className={`num ${(x.taxes ?? []).length ? 'mes-impuestos' : ''}`}>
                      {monthName(x.year, x.month)}{(x.taxes ?? []).length > 0 && <small className="marca-impuestos">{t('cost.mb.cash.taxMonth')}</small>}</th>))}</tr>
                </thead>
                <tbody>
                  <tr className="cobros"><th scope="row">{t('cost.mb.cash.row_customers')}</th>
                    {months.map((x) => <td key={x.month + '-' + x.year} className="num">{m(x.rows?.customers ?? 0)}</td>)}</tr>
                  {rowsShown.map((k) => (
                    <tr key={k} className={['igic', 'irpf'].includes(k) ? 'fila-impuesto' : ''}><th scope="row">{t(`cost.mb.cash.row_${k}`)}</th>
                      {months.map((x) => {
                        const tx = (x.taxes ?? []).find((y) => y.kind === k)
                        const v = Number(x.rows?.[k] ?? 0)
                        return <td key={x.month + '-' + x.year} className="num">{v === 0 ? '—' : <>{tx ? <strong>{m(v)}</strong> : m(v)}{tx && <small className="ayuda bloque">{qLabel(tx.quarter)}</small>}</>}</td>
                      })}</tr>))}
                  <tr className="subtotal"><th scope="row">{t('cost.mb.cash.row_payments')}</th>{months.map((x) => <td key={x.month + '-' + x.year} className="num"><strong>{m(x.payments)}</strong></td>)}</tr>
                  <tr><th scope="row">{t('cost.mb.cash.row_balance')}</th>{months.map((x) => <td key={x.month + '-' + x.year} className="num">{m(x.balance)}</td>)}</tr>
                  <tr className="total"><th scope="row">{t('cost.mb.cash.row_final')}</th>
                    {months.map((x) => <td key={x.month + '-' + x.year} className="num">{Number(x.financing_need) > 0
                      ? <span className="necesidad"><strong>{m(x.financing_need)}</strong><small className="bloque">{t('cost.mb.cash.need')}</small></span>
                      : <strong>{m(x.cash)}</strong>}</td>)}</tr>
                </tbody>
              </table>
            </div>
            <BudgetCashChart months={months} monthName={monthName} taxText={taxText} />
            {july && calm && (
              <p className="formula">{t('cost.mb.cash.lesson').replace('{a}', monthName(july.year, july.month)).replace('{b}', monthName(calm.year, calm.month))
                .replace('{d}', m(Number(calm.balance) - Number(july.balance))).replace('{t}', taxText(july))}</p>)}
            <ul className="lista-ayuda">
              <li>{t('cost.mb.cash.depreciation').replace('{v}', m((data.non_cash?.depreciation ?? [])[0]?.amount ?? 0))}</li>
              <li>{t('cost.mb.cash.notIncluded')}</li>
              <li>{t('cost.mb.cash.needHelp')}</li>
            </ul>
          </>)}
      </section>

      <section className="tarjeta reglas-tesoreria">
        <h2>{t('cost.mb.cash.rulesTitle')}</h2>
        <p className="ayuda">{t('cost.mb.cash.rulesIntro')}</p>
        <div className="fila partida-tesoreria">
          <label>{t('cost.mb.cash.openingDate')}
            <input type="date" value={opening.date} disabled={!canWrite} onChange={(e) => setOpening((o) => ({ ...o, date: e.target.value }))} />
          </label>
          <label>{t('cost.mb.cash.openingAmount')}
            <input type="number" step="0.01" inputMode="decimal" value={opening.amount} disabled={!canWrite}
              onChange={(e) => setOpening((o) => ({ ...o, amount: e.target.value }))} />
          </label>
          {canWrite && !confirming && <button type="button" className="secundario" disabled={badOpening} onClick={() => setConfirming('opening')}>{t('cost.mb.cash.saveOpening')}</button>}
        </div>
        <p className="ayuda">{t('cost.mb.cash.openingHelp')}</p>
        <div className="tabla-ancha">
          <table className="tabla-costes reglas-tabla">
            <thead><tr><th>{t('cost.mb.cash.concept')}</th><th>{t('cost.mb.cash.when')}</th><th className="num">{t('cost.mb.cash.rate')}</th><th>{t('cost.mb.cash.exampleCol')}</th></tr></thead>
            <tbody>
              {rules.map((r) => (
                <tr key={r.concept} className={invalidRule(r) ? 'invalida' : ''}>
                  <td><strong>{t(`cost.mb.rule.${r.concept}`)}</strong> <span className="codigo">{r.concept === 'services' ? '62x' : r.account}</span>
                    {['purchases_food', 'purchases_packaging'].includes(r.concept) && (
                      <div className="materiales-regla">
                        {(data.materials ?? []).filter((x) => (r.materials ?? []).includes(x) || otherMaterials.includes(x)).map((x) => (
                          <label key={x} className="casilla">
                            <input type="checkbox" checked={(r.materials ?? []).includes(x)} disabled={!canWrite} onChange={() => toggleMaterial(r.concept, x)} /> {x}
                          </label>))}
                      </div>)}
                    {r.concept === 'purchases_other' && <small className="ayuda bloque">{otherMaterials.length ? otherMaterials.join(', ') : t('cost.mb.cash.noneLeft')}</small>}
                  </td>
                  <td>
                    {r.pay_rule === 'days' && (
                      <label className="en-linea">{t('cost.mb.cash.at')}
                        <input type="number" min="0" max="365" step="1" className="corto" value={r.days} disabled={!canWrite}
                          aria-label={t('cost.mb.cash.daysOf').replace('{c}', t(`cost.mb.rule.${r.concept}`))} onChange={(e) => setRule(r.concept, 'days', e.target.value)} /> {t('cost.mb.cash.days')}
                      </label>)}
                    {r.pay_rule === 'quarter' && (
                      <label className="en-linea">{t('cost.mb.cash.quarterDay')}
                        <input type="number" min="1" max="31" step="1" className="corto" value={r.pay_day} disabled={!canWrite}
                          aria-label={t('cost.mb.cash.dayOf').replace('{c}', t(`cost.mb.rule.${r.concept}`))} onChange={(e) => setRule(r.concept, 'pay_day', e.target.value)} />
                        {t('cost.mb.cash.quarterAfter')}
                      </label>)}
                    {['month_end', 'next_month'].includes(r.pay_rule) && <span>{t(`cost.mb.cash.rule_${r.pay_rule}`)}</span>}
                    <small className="ayuda bloque">{t(`cost.mb.ruleNote.${r.concept}`)}</small>
                  </td>
                  <td className="num">{usesRate(r.concept)
                    ? <label className="en-linea"><input type="number" min="0" max="100" step="0.01" className="corto" value={r.rate} disabled={!canWrite}
                        aria-label={t('cost.mb.cash.rateOf').replace('{c}', t(`cost.mb.rule.${r.concept}`))} onChange={(e) => setRule(r.concept, 'rate', e.target.value)} /> %
                        <small className="ayuda bloque">{t(`cost.mb.cash.rate_${rateKind(r.concept)}`)}</small></label>
                    : '—'}</td>
                  <td className="ayuda">{example(r)}</td>
                </tr>))}
            </tbody>
          </table>
        </div>
        {badRules && <p className="aviso-suave">{t('cost.mb.cash.invalid')}</p>}
        {canWrite && !confirming && <div className="fila"><button type="button" disabled={badRules} onClick={() => setConfirming('rules')}>{t('cost.mb.cash.saveRules')}</button></div>}
        {confirmBox}
        <p className="ayuda">{t('cost.mb.cash.rulesHelp')}</p>
      </section>
    </>
  )
}
