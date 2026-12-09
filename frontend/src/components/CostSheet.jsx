import { useState } from 'react'
import { useI18n } from '../i18n'
import { money } from '../format'
import { buildupBars, chartScale, monthLabel, nameOf, productSteps, quantity, unitMoney } from '../costs'
import { useCostMonth } from '../useCostMonth'
import { CostEmpty } from './CostCenters'
import CostBuildup from './CostBuildup'
import ErrorBox from './ErrorBox'
import Loading from './Loading'

// v0.72.0 · ESCANDALLO DEL MES (ADR 0083): «¿cuánto nos cuesta de verdad un frasco, fase a fase?». Por producto: el
// coste acumulado de centro en centro (gráfico y tabla), el coste por caja y por frasco, la merma y lo no incorporable.
export default function CostSheet({ company }) {
  const { t, language } = useI18n()
  const { data, error, setMonthId } = useCostMonth(company)
  const [picked, setPicked] = useState(null)
  if (error) return <section className="tarjeta"><h2>{t('cost.sheetTitle')}</h2>{error === 'dbMissing' ? <p>{t('cost.dbMissing')}</p> : <ErrorBox error={error} company={company} />}</section>
  if (!data) return <Loading />
  if (!data.month || !data.calc) return <CostEmpty title={t('cost.sheetTitle')} />

  const { calc, centers, months, month } = data
  const m = (v) => money(v, language)
  const products = calc.products ?? []
  const product = products.find((p) => p.product === picked) ?? products[0]
  if (!product) return <CostEmpty title={t('cost.sheetTitle')} />
  const steps = productSteps(calc, product.product)
  const bars = buildupBars(steps)
  const scale = chartScale(Math.max(0, ...bars.map((b) => b.top)))   // la escala de cada producto: se ve crecer la barra
  const names = Object.fromEntries(centers.map((c) => [c.code, nameOf(c, language)]))
  const units = { kg: t('cost.unitPl.kg'), jar: t('cost.unitPl.jar'), box: t('cost.unitPl.box') }
  const scrap = (calc.scrap ?? []).filter((s) => s.product === product.product)
  const pname = nameOf(product, language)
  const when = monthLabel(month.year, month.month, language)
  const summary = t('cost.chartSummary').replace('{p}', pname).replace('{steps}',
    bars.map((b) => `${b.center} ${names[b.center]}: ${m(b.top)} €`).join('; '))

  return (
    <>
      <section className="tarjeta escandallo">
        <div className="escandallo-cabecera">
          <div>
            <h2>{t('cost.sheetTitle')}</h2>
            <p className="ayuda">{t('cost.sheetQuestion')}</p>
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
        </div>

        <div className="selector-producto" role="tablist" aria-label={t('cost.col.product')}>
          {products.map((p) => (
            <button key={p.product} type="button" role="tab" aria-selected={p.product === product.product}
                    className={p.product === product.product ? 'activo' : ''} onClick={() => setPicked(p.product)}>
              <span className="codigo">{p.product}</span> {nameOf(p, language)}
              <small>{unitMoney(p.per_box, language)} € / {t('cost.unit.box')}</small>
            </button>))}
        </div>

        <ul className="cifras-coste">
          <li className="principal"><span>{t('cost.perBox')}</span><strong>{unitMoney(product.per_box, language)} €</strong>
            <small>{m(product.cost)} € / {quantity(product.boxes, language)} {t('cost.unitPl.box')}</small></li>
          <li><span>{t('cost.perJar')}</span><strong>{unitMoney(product.per_jar, language, 5)} €</strong>
            <small>{t('cost.jarsPerBox').replace('{n}', product.jars_per_box)}</small></li>
          {product.sale_price != null && (
            <li><span>{t('cost.salePrice')}</span><strong>{m(product.sale_price)} €</strong>
              <small>{t('cost.marginHint').replace('{m}', unitMoney(Number(product.sale_price) - Number(product.per_box), language))}</small></li>)}
        </ul>

        <h3>{t('cost.chartTitle').replace('{p}', pname)}</h3>
        <CostBuildup bars={bars} scale={scale} names={names} units={units} summary={summary} />
      </section>

      <section className="tarjeta">
        <h2>{t('cost.tableTitle').replace('{p}', pname)}</h2>
        <div className="tabla-ancha">
          <table className="tabla-costes escandallo-tabla">
            <thead><tr><th>{t('cost.col.center')}</th><th className="num">{t('cost.col.received')}</th>
              <th className="num">{t('cost.col.materials')}</th><th className="num">{t('cost.col.conversion')}</th>
              <th className="num">{t('cost.col.accumulated')}</th><th className="num">{t('cost.col.out')}</th>
              <th className="num">{t('cost.col.unitCost')}</th></tr></thead>
            <tbody>
              {steps.map((s) => (
                <tr key={s.center}>
                  <td><span className="codigo">{s.center}</span> {names[s.center]}</td>
                  <td className="num">{m(s.received)}</td>
                  <td className="num">{m(s.materials)}</td>
                  <td className="num">{m(s.conversion)}{s.kind === 'finished' && <small className="nota-celda"> {t('cost.overheadShort')}</small>}</td>
                  <td className="num"><strong>{m(s.accumulated)}</strong></td>
                  <td className="num">{quantity(s.qty_out, language)} {t(`cost.unitPl.${s.unit}`)}</td>
                  <td className="num">{unitMoney(s.unit_cost, language, 5)} €</td>
                </tr>))}
              <tr className="total">
                <td>{t('cost.perBox')}</td>
                <td className="num" colSpan={6}>{m(product.cost)} € / {quantity(product.boxes, language)} {t('cost.unitPl.box')} = {unitMoney(product.per_box, language)} €
                  {' · '}{t('cost.perJar')}: {unitMoney(product.per_jar, language, 5)} €</td>
              </tr>
            </tbody>
          </table>
        </div>

        {scrap.map((s) => (
          <p key={s.center} className="linea-coste">
            <strong>{t('cost.scrapTitle')}</strong>{' '}
            {t('cost.scrapLine').replace('{q}', quantity(s.qty, language)).replace('{c}', s.center).replace('{n}', names[s.center] ?? '')
              .replace('{u}', unitMoney(s.unit_cost, language)).replace('{a}', m(s.cost))}
          </p>))}
        <p className="linea-coste no-incorporable">
          {t('cost.outsideLine').replace('{a}', m(calc.totals?.outside ?? 0))}
        </p>
        <p className="ayuda">{t('cost.simplifications')}</p>
      </section>
    </>
  )
}
