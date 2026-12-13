import { useI18n } from '../i18n'
import { money } from '../format'
import { monthLabel, nameOf, quantity, unitMoney } from '../costs'
import { effectSign } from '../budget'
import { useCostMonth } from '../useCostMonth'
import { CostEmpty } from './CostCenters'
import CostBridge from './CostBridge'
import ErrorBox from './ErrorBox'
import Loading from './Loading'

// v0.76.0 · PRESUPUESTO FRENTE A REAL (ADR 0087): «¿por qué ganamos menos de lo presupuestado?». Lo calcula
// erp.budget_vs_actual (0115): la cuenta de gestión del mes (la de la v0.75.0) frente a la PyG presupuestada, y la
// diferencia repartida en precio, volumen, mezcla, costes y fijos (la suma cuadra con diferencia 0). Debajo, la cascada
// y el acumulado del año (solo los meses cerrados).
export default function CostBudgetVsActual({ company }) {
  const { t, language } = useI18n()
  const { data, error, setMonthId } = useCostMonth(company, { budget: true })
  if (error) return <section className="tarjeta"><h2>{t('cost.bva.title')}</h2>{['dbMissing', 'dbMissing5'].includes(error) ? <p>{t('cost.dbMissing5')}</p> : <ErrorBox error={error} company={company} />}</section>
  if (!data) return <Loading />
  if (!data.month || !data.budget) return <CostEmpty title={t('cost.bva.title')} />

  const r = data.budget
  const { months, month } = data
  const m = (v) => money(v, language)
  const u = (v, d = 4) => unitMoney(v, language, d)
  const signed = (v) => (Number(v) > 0 ? `+${m(v)}` : Number(v) < 0 ? `−${m(-Number(v))}` : m(0))
  const when = monthLabel(month.year, month.month, language)
  const monthName = (n) => new Date(Date.UTC(month.year, n - 1, 1)).toLocaleDateString(language === 'en' ? 'en-GB' : 'es-ES', { month: 'long', timeZone: 'UTC' })
  const sign = (v) => effectSign(v)
  const tag = (v) => sign(v) === 'none' ? '' : t(`cost.bva.${sign(v)}`)

  const header = (
    <div className="escandallo-cabecera">
      <div>
        <h2>{t('cost.bva.title')}</h2>
        <p className="ayuda">{t('cost.bva.question')}</p>
      </div>
      <div className="fila">
        {months.length > 1 && (
          <label>{t('cost.month')}
            <select value={month.id} onChange={(e) => setMonthId(e.target.value)}>
              {months.map((x) => <option key={x.id} value={x.id}>{monthLabel(x.year, x.month, language)}</option>)}
            </select>
          </label>)}
        <span className={`insignia estado-mes ${month.status}`}>{when} · {t(`cost.status.${month.status}`)}</span>
      </div>
    </div>)

  if (!r.has_budget) return <section className="tarjeta">{header}<p>{t('cost.bva.noBudget').replace('{y}', month.year)}</p></section>

  const b = r.budget, a = r.actual, p = r.partition
  const products = r.products ?? []
  const byCode = Object.fromEntries(products.map((x) => [x.product, x]))
  const diffBoxes = Number(a.boxes) - Number(b.boxes)
  const rounding = products.find((x) => Number(x.mix_rounding ?? 0) !== 0)
  const rows = [
    ['boxes', b.boxes, a.boxes, (v) => quantity(v, language), false],
    ['sales', b.sales, a.sales, m, false],
    ['margin', b.margin, a.margin, m, false],
    ['variances', null, -Number(a.variances), m, false],
    ['fixed', b.fixed, a.fixed, m, true],
    ['result', b.result, a.result, m, false],
  ]
  const causes = [
    ['price', p.price, t('cost.bva.priceHow')],
    ['volume', p.volume, t('cost.bva.volumeHow').replace('{d}', `${diffBoxes < 0 ? '−' : diffBoxes > 0 ? '+' : ''}${quantity(Math.abs(diffBoxes), language)}`).replace('{a}', u(b.average_margin, 4))
      .replace('{m}', m(b.margin)).replace('{b}', quantity(b.boxes, language))],
    ['mix', p.mix, products.map((x) => `${x.product} ${signed(x.mix)}`).join(' · ')],
    ['costs', p.costs, t('cost.bva.costsHow').replace('{m}', m(a.variance_materials)).replace('{c}', m(a.variance_conversion)).replace('{v}', m(a.selling_variable ?? 0))],
    ['fixed', p.fixed, t('cost.bva.fixedHow')],
  ]
  const ytd = r.ytd ?? {}
  const ytdMonths = (ytd.months ?? []).map(monthName)
  const yp = ytd.partition ?? {}

  return (
    <>
      <section className="tarjeta frente-real">
        {header}
        {r.budget_info?.status !== 'approved' && <p className="aviso-suave">{t('cost.bva.draftBudget')}</p>}
        {!r.previous_closed && <p className="aviso-suave">{t('cost.openingPending')}</p>}
        <div className="kpis-margen">
          <div><span>{t('cost.bva.kpiBudget')}</span><strong>{m(b.result)} €</strong></div>
          <div><span>{t('cost.bva.kpiActual')}</span><strong>{m(a.result)} €</strong></div>
          <div className={`destacado ${sign(p.difference)}`}><span>{t('cost.bva.kpiDiff')}</span><strong>{signed(p.difference)} €</strong>
            <small>{tag(p.difference)}</small></div>
        </div>
        <div className="tabla-ancha">
          <table className="tabla-costes frente-tabla">
            <thead><tr><th>{t('cost.bva.concept')}</th><th className="num">{t('cost.bva.colBudget')}</th><th className="num">{t('cost.bva.colActual')}</th><th className="num">{t('cost.bva.colDiff')}</th></tr></thead>
            <tbody>
              {rows.map(([k, bv, av, f, cost]) => {
                const d = bv == null ? Number(av) : Number(av) - Number(bv)
                const eff = k === 'boxes' ? d : cost ? -d : d
                return (
                  <tr key={k} className={k === 'result' ? 'total' : ''}>
                    <td>{t(`cost.bva.row_${k}`)}</td>
                    <td className="num">{bv == null ? '—' : f(bv)}</td>
                    <td className="num">{f(av)}</td>
                    <td className={`num ${sign(eff)}`}>{d === 0 ? '0' : k === 'boxes' ? `${d > 0 ? '+' : '−'}${quantity(Math.abs(d), language)}` : signed(d)}</td>
                  </tr>)
              })}
            </tbody>
          </table>
        </div>
        <p className="ayuda">{t('cost.bva.tableHelp')}</p>
      </section>

      <section className="tarjeta explicacion-diferencia">
        <h2>{t('cost.bva.whyTitle').replace('{d}', m(Math.abs(Number(p.difference)))).replace('{w}', t(Number(p.difference) < 0 ? 'cost.bva.less' : 'cost.bva.more')).replace('{m}', monthName(month.month))}</h2>
        <div className="tabla-ancha">
          <table className="tabla-costes causas">
            <thead><tr><th>{t('cost.bva.cause')}</th><th className="como">{t('cost.bva.how')}</th><th className="num">{t('cost.bva.amount')}</th></tr></thead>
            <tbody>
              {causes.map(([k, v, how]) => (
                <tr key={k}>
                  <td><strong>{t(`cost.bva.step_${k}`)}</strong><small className="ayuda solo-movil">{how}</small></td>
                  <td className="ayuda como">{how}</td>
                  <td className={`num ${sign(v)}`}><strong>{signed(v)}</strong>{sign(v) !== 'none' && <small className="etiqueta-efecto"> {tag(v)}</small>}</td>
                </tr>))}
              <tr className="total">
                <td colSpan={2}>{t('cost.bva.total')}</td>
                <td className="num"><strong>{signed(p.total)}</strong> {Number(p.check) === 0 ? '✓' : `· ${t('cost.bva.off').replace('{d}', m(p.check))}`}</td>
              </tr>
            </tbody>
          </table>
        </div>
        <p className="formula">{t('cost.bva.identity').replace('{t}', signed(p.total)).replace('{a}', m(a.result)).replace('{b}', m(b.result))}</p>
        <CostBridge budget={Number(b.result)} actual={Number(a.result)} partition={p} />
        <details className="desglose">
          <summary>{t('cost.bva.mixTitle')}</summary>
          <p className="ayuda">{t('cost.bva.mixIntro').replace('{n}', quantity(a.boxes, language))}</p>
          <div className="tabla-ancha">
            <table className="tabla-costes compacta">
              <thead><tr><th>{t('cost.col.product')}</th><th className="num">{t('cost.bva.weight')}</th><th className="num">{t('cost.bva.expected')}</th>
                <th className="num">{t('cost.bva.sold')}</th><th className="num">{t('cost.bva.marginBox')}</th><th className="num">{t('cost.bva.effect')}</th></tr></thead>
              <tbody>
                {products.map((x) => (
                  <tr key={x.product}>
                    <td><span className="codigo">{x.product}</span> {nameOf(x, language)}</td>
                    <td className="num">{x.weight == null ? '—' : `${quantity(Number(x.weight).toFixed(2), language)} %`}</td>
                    <td className="num">{x.expected_boxes == null ? '—' : quantity(x.expected_boxes, language)}</td>
                    <td className="num">{quantity(x.actual_boxes, language)}</td>
                    <td className="num">{u(x.budget_margin_box, 4)}</td>
                    <td className={`num ${sign(x.mix)}`}>{signed(x.mix)}</td>
                  </tr>))}
                <tr className="total"><td colSpan={5}>{t('cost.bva.mixTotal')}</td><td className="num"><strong>{signed(p.mix)}</strong></td></tr>
              </tbody>
            </table>
          </div>
          {rounding
            ? <p className="aviso-suave">{t('cost.bva.rounding').replace('{p}', nameOf(byCode[rounding.product], language)).replace('{c}', signed(rounding.mix_rounding))}</p>
            : <p className="ayuda">{t('cost.bva.noRounding')}</p>}
          <p className="ayuda">{t('cost.bva.mixRead').replace('{t}', signed(p.mix))}</p>
        </details>
        <details className="desglose">
          <summary>{t('cost.bva.fixedTitle')}</summary>
          <div className="tabla-ancha">
            <table className="tabla-costes compacta">
              <thead><tr><th>{t('cost.beh.account')}</th><th className="num">{t('cost.bva.colBudget')}</th><th className="num">{t('cost.bva.colActual')}</th><th className="num">{t('cost.bva.effect')}</th></tr></thead>
              <tbody>
                {(r.fixed_lines ?? []).map((f) => (
                  <tr key={`${f.scope}|${f.account}`}>
                    <td><span className="codigo">{f.account}</span> {language === 'en' ? f.label_en || f.label : f.label} <small className="ayuda">· {t(`cost.beh.scope.${f.scope}`)}</small></td>
                    <td className="num">{m(f.budget)}</td><td className="num">{m(f.actual)}</td>
                    <td className={`num ${sign(f.effect)}`}>{signed(f.effect)}</td>
                  </tr>))}
              </tbody>
            </table>
          </div>
        </details>
        <p className="ayuda">{t('cost.bva.help')}</p>
      </section>

      <section className="tarjeta acumulado-presupuesto">
        <h2>{t('cost.bva.ytdTitle').replace('{m}', monthName(month.month)).replace('{y}', month.year)}</h2>
        {ytdMonths.length === 0 ? <p>{t('cost.bva.ytdNone')}</p> : (
          <>
            <p className="ayuda">{t('cost.bva.ytdIntro').replace('{l}', ytdMonths.join(', '))}</p>
            <div className="tabla-ancha">
              <table className="tabla-costes compacta">
                <thead><tr><th></th><th className="num">{t('cost.bva.colBudget')}</th><th className="num">{t('cost.bva.colActual')}</th><th className="num">{t('cost.bva.colDiff')}</th></tr></thead>
                <tbody>
                  <tr><td>{t('cost.bva.row_boxes')}</td><td className="num">{quantity(ytd.budget.boxes, language)}</td><td className="num">{quantity(ytd.actual.boxes, language)}</td>
                    <td className="num">{quantity(Number(ytd.actual.boxes) - Number(ytd.budget.boxes), language)}</td></tr>
                  <tr className="total"><td>{t('cost.bva.row_result')}</td><td className="num">{m(ytd.budget.result)}</td><td className="num">{m(ytd.actual.result)}</td>
                    <td className={`num ${sign(yp.difference)}`}><strong>{signed(yp.difference)}</strong></td></tr>
                  {['price', 'volume', 'mix', 'costs', 'fixed'].map((k) => (
                    <tr key={k}><td>{t(`cost.bva.step_${k}`)}</td><td></td><td></td><td className={`num ${sign(yp[k])}`}>{signed(yp[k])}</td></tr>))}
                  <tr className="total"><td>{t('cost.bva.total')}</td><td></td><td></td>
                    <td className="num"><strong>{signed(yp.total)}</strong> {Number(yp.check) === 0 ? '✓' : `· ${t('cost.bva.off').replace('{d}', m(yp.check))}`}</td></tr>
                </tbody>
              </table>
            </div>
          </>)}
        <p className="ayuda">{t('cost.bva.ytdHelp')}</p>
      </section>
    </>
  )
}
