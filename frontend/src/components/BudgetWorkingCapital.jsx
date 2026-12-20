import { useEffect, useState } from 'react'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { supabase } from '../supabase'
import { useBudgets } from '../useBudgets'
import ErrorBox from './ErrorBox'
import Loading from './Loading'

// v0.85.0 · CIRCULANTE PREVISTO (ADR 0096): «¿cuánto dinero tendré el 30 de septiembre?». Lo calcula
// erp.budget_working_capital (0124): lo devengado hasta la fecha que aún no se ha cobrado o pagado (clientes,
// proveedores, acreedores, Hacienda y Seguridad Social) y la tesorería. No son cuentas anuales (sin inmovilizado ni
// patrimonio neto; existencias constantes). Una tesorería negativa sale como necesidad de financiación, en el pasivo.
const lastDay = (y, m) => new Date(Date.UTC(y, m, 0)).toISOString().slice(0, 10)

export default function BudgetWorkingCapital({ company }) {
  const { t, language } = useI18n()
  const { budgets, error: bError } = useBudgets(company)
  const [budgetId, setBudgetId] = useState(null)
  const [date, setDate] = useState(null)
  const [data, setData] = useState(null)
  const [error, setError] = useState('')
  const budget = budgets?.find((b) => b.id === budgetId) ?? budgets?.[0]

  useEffect(() => {
    if (!budget) return
    let alive = true
    supabase.rpc('budget_working_capital', { p_budget: budget.id, p_date: date }).then(({ data: d, error: e }) => {
      if (!alive) return
      if (e) return setError(e.code === 'PGRST202' || e.code === '42883' ? 'dbMissing11' : e.message)
      setError(''); setData(d)
    })
    return () => { alive = false }
  }, [budget, date])

  const err = bError || error
  if (err) return <section className="tarjeta"><h2>{t('cost.mb.wc.title')}</h2>{err === 'dbMissing11' ? <p>{t('cost.mb.dbMissing')}</p> : <ErrorBox error={err} company={company} />}</section>
  if (!budgets) return <Loading />
  if (!budget) return <section className="tarjeta"><h2>{t('cost.mb.wc.title')}</h2><p>{t('cost.mb.noBudget')}</p></section>
  if (!data) return <Loading />

  const m = (v) => money(v, language)
  const startMonth = budget.cash_opening_date ? Number(budget.cash_opening_date.slice(5, 7)) : 1
  const options = []
  for (let n = startMonth; n <= 12; n++) options.push(lastDay(budget.year, n))
  const value = data.date
  const A = data.assets, P = data.liabilities
  const need = Number(P.financing_need) > 0
  const assets = [['customers', A.customers], ['cash', A.cash]]
  const liabilities = [['suppliers', P.suppliers], ['creditors', P.creditors], ['staff', P.staff], ['tax_igic', P.tax_igic],
    ['tax_irpf', P.tax_irpf], ['social_security', P.social_security], ['financing_need', P.financing_need]]
    .filter(([k, v]) => Number(v) !== 0 || ['suppliers', 'tax_igic', 'tax_irpf', 'social_security'].includes(k))
  const q = t(`cost.mb.q${data.tax_quarter}`)
  const label = (k) => t(`cost.mb.wc.${k}`).replace('{q}', q)
  const hacienda = Number(P.tax_igic) + Number(P.tax_irpf)
  const rows = Math.max(assets.length, liabilities.length)

  return (
    <section className="tarjeta circulante-previsto">
      <div className="escandallo-cabecera">
        <div>
          <h2>{t('cost.mb.wc.title')}</h2>
          <p className="ayuda">{t('cost.mb.wc.question').replace('{d}', shortDate(value))}</p>
        </div>
        <div className="fila">
          {budgets.length > 1 && (
            <label>{t('cost.bu.year')}
              <select value={budget.id} onChange={(e) => { setBudgetId(e.target.value); setDate(null) }}>
                {budgets.map((b) => <option key={b.id} value={b.id}>{b.year}</option>)}
              </select>
            </label>)}
          <label>{t('cost.mb.wc.date')}
            <select value={value} onChange={(e) => setDate(e.target.value)}>
              {options.map((d) => <option key={d} value={d}>{shortDate(d)}</option>)}
            </select>
          </label>
        </div>
      </div>
      {data.status !== 'approved' && <p className="aviso-suave">{t('cost.mb.cash.draft')}</p>}
      {data.opening.missing && <p className="aviso-suave">{t('cost.mb.cash.noOpening')}</p>}
      <p className="ayuda">{t('cost.mb.wc.intro')}</p>
      <div className="kpis-margen kpis-tres">
        <div className={need ? 'unfavourable' : ''}><span>{need ? t('cost.mb.wc.kpiNeed') : t('cost.mb.wc.kpiCash')}</span>
          <strong>{m(need ? P.financing_need : A.cash)} €</strong></div>
        <div><span>{t('cost.mb.wc.kpiCustomers')}</span><strong>{m(A.customers)} €</strong></div>
        <div className="destacado"><span>{t('cost.mb.wc.kpiTax')}</span><strong>{m(hacienda)} €</strong>
          <small>{t('cost.mb.wc.kpiTaxHelp')}</small></div>
      </div>
      <div className="tabla-ancha">
        <table className="tabla-costes circulante-tabla">
          <thead><tr><th>{t('cost.mb.wc.assets')}</th><th className="num"></th><th>{t('cost.mb.wc.liabilities')}</th><th className="num"></th></tr></thead>
          <tbody>
            {Array.from({ length: rows }, (_, i) => (
              <tr key={i}>
                <td>{assets[i] ? label(assets[i][0]) : ''}</td>
                <td className="num">{assets[i] ? m(assets[i][1]) : ''}</td>
                <td className={liabilities[i]?.[0] === 'financing_need' ? 'necesidad' : ''}>{liabilities[i] ? label(liabilities[i][0]) : ''}</td>
                <td className="num">{liabilities[i] ? m(liabilities[i][1]) : ''}</td>
              </tr>))}
            <tr className="total"><td>{t('cost.mb.wc.totalAssets')}</td><td className="num">{m(data.total_assets)}</td>
              <td>{t('cost.mb.wc.totalLiabilities')}</td><td className="num">{m(data.total_liabilities)}</td></tr>
          </tbody>
        </table>
      </div>
      <p className="formula">{t('cost.mb.wc.coming').replace('{v}', m(hacienda)).replace('{q}', q)}</p>
      <ul className="lista-ayuda">
        <li>{t('cost.mb.wc.notAccounts')}</li>
        <li>{t('cost.mb.wc.stock')}</li>
        <li>{t('cost.mb.cash.needHelp')}</li>
      </ul>
    </section>
  )
}
