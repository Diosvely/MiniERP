import { useI18n } from '../i18n'
import { money } from '../format'
import { nameOf, quantity, unitMoney, varianceBars, varianceSign, varianceTable } from '../costs'
import CostVariances from './CostVariances'

// v0.74.0 · Pestaña «Desviaciones» del escandallo (ADR 0085): el mes frente a la ficha de costo del año. Un gráfico con
// las desviaciones desfavorables y favorables, una tabla por producto y otra por centro, y la subactividad de cada
// centro (norma 4.ª.2.b), que no entra en el coste y va a la PyG. Todo lo calcula erp.cost_month_calc.
export default function CostVarianceView({ calc, centers, products }) {
  const { t, language } = useI18n()
  const m = (v) => money(v, language)
  const names = Object.fromEntries(centers.map((c) => [c.code, nameOf(c, language)]))
  const pnames = Object.fromEntries(products.map((p) => [p.code, nameOf(p, language)]))
  const standard = calc.variances?.standard ?? []
  if (!standard.length) return <p className="linea-coste">{t('cost.var.noStandard')}</p>
  const bars = varianceBars(calc)
  const lower = (s) => (s ?? '').toLocaleLowerCase(language === 'en' ? 'en-GB' : 'es-ES')
  const label = (b) => b.type === 'conversion'
    ? t('cost.var.barConversion').replace('{c}', b.center).replace('{n}', names[b.center] ?? '')
    : t(`cost.var.bar.${b.type}`).replace('{c}', lower(b.concept))
  const byProduct = varianceTable(calc, 'product')
  const byCenter = varianceTable(calc, 'center')
  const total = Number(calc.variances?.total) || 0
  const subs = calc.subactivity ?? []
  const subTotal = Number(calc.totals?.subactivity) || 0
  const cell = (v) => <td className={`num ${v > 0 ? 'desfavorable' : v < 0 ? 'favorable' : ''}`}>{m(v)}</td>
  const cols = (
    <>
      <th className="num">{t('cost.var.col.price')}</th><th className="num">{t('cost.var.col.quantity')}</th>
      <th className="num">{t('cost.var.col.conversion')}</th><th className="num">{t('cost.var.col.total')}</th>
      <th className="num">{t('cost.var.col.yield')}</th>
    </>)
  const row = (r) => (<>{cell(r.price)}{cell(r.quantity)}{cell(r.conversion)}<td className="num"><strong>{m(r.total)}</strong></td>
    <td className="num">{r.yield ? m(r.yield) : '—'}</td></>)

  return (
    <>
      <p className="ayuda">{t('cost.var.intro')}</p>
      <ul className="cifras-coste">
        <li className={total !== 0 ? 'principal' : ''}><span>{t('cost.var.total')}</span><strong>{m(total)} €</strong>
          <small>{t(`cost.var.${varianceSign(total)}`)}</small></li>
        {standard.map((s) => (
          <li key={s.product}><span><span className="codigo">{s.product}</span> {pnames[s.product]}</span>
            <strong>{s.per_box_difference != null ? `${Number(s.per_box_difference) > 0 ? '+' : ''}${unitMoney(s.per_box_difference, language, 4)} €` : '—'}</strong>
            <small>{t('cost.var.perBoxHint').replace('{r}', unitMoney(s.real_per_box, language, 4)).replace('{s}', unitMoney(s.std_per_box, language, 4))}</small></li>))}
        <li><span>{t('cost.var.subactivity')}</span><strong>{m(subTotal)} €</strong><small>{t('cost.toPL')}</small></li>
      </ul>

      <h3>{t('cost.var.chartTitle')}</h3>
      <CostVariances bars={bars} label={label} />

      <h3>{t('cost.var.byProduct')}</h3>
      <div className="tabla-ancha">
        <table className="tabla-costes">
          <thead><tr><th>{t('cost.col.product')}</th>{cols}
            <th className="num">{t('cost.var.col.real')}</th><th className="num">{t('cost.var.col.std')}</th></tr></thead>
          <tbody>
            {byProduct.rows.map((r) => {
              const s = standard.find((x) => x.product === r.key) ?? {}
              return (
                <tr key={r.key}><td><span className="codigo">{r.key}</span> {pnames[r.key]}</td>{row(r)}
                  <td className="num">{m(s.real)}</td>
                  <td className="num">{Number(s.opening_wip) > 0
                    ? <>{m(Number(s.std_work) + Number(s.opening_wip))} <small className="nota-celda">{t('cost.var.withWip').replace('{w}', m(s.opening_wip))}</small></>
                    : m(s.std_work)}</td></tr>)
            })}
            <tr className="total"><td>{t('cost.var.totalRow')}</td>{row(byProduct.total)}<td colSpan={2} /></tr>
          </tbody>
        </table>
      </div>

      <h3>{t('cost.var.byCenter')}</h3>
      <div className="tabla-ancha">
        <table className="tabla-costes">
          <thead><tr><th>{t('cost.col.center')}</th>{cols}</tr></thead>
          <tbody>
            {byCenter.rows.map((r) => <tr key={r.key}><td><span className="codigo">{r.key}</span> {names[r.key]}</td>{row(r)}</tr>)}
            <tr className="total"><td>{t('cost.var.totalRow')}</td>{row(byCenter.total)}</tr>
          </tbody>
        </table>
      </div>
      <p className="ayuda">{t('cost.var.formulas')}</p>

      <h3>{t('cost.sub.title')}</h3>
      <div className="tabla-ancha">
        <table className="tabla-costes">
          <thead><tr><th>{t('cost.col.center')}</th><th className="num">{t('cost.sub.capacity')}</th><th className="num">{t('cost.sub.activity')}</th>
            <th className="num">{t('cost.sub.fixed')}</th><th className="num">{t('cost.sub.amount')}</th>
            <th className="num">{t('cost.sub.absorbed')}</th><th className="num">{t('cost.sub.rate')}</th></tr></thead>
          <tbody>
            {subs.map((s) => {
              const u = t(`cost.unitPl.${s.unit}`)
              return (
                <tr key={s.center}><td><span className="codigo">{s.center}</span> {names[s.center]}</td>
                  <td className="num">{s.capacity != null ? `${quantity(s.capacity, language)} ${u}` : '—'}</td>
                  <td className="num">{quantity(s.activity, language)} {u}{s.pct != null && <small className="nota-celda"> · {quantity(s.pct, language)} %</small>}</td>
                  <td className="num">{m(s.fixed)}</td>
                  <td className={`num ${Number(s.subactivity) > 0 ? 'desfavorable' : ''}`}>{m(s.subactivity)}</td>
                  <td className="num">{m(s.absorbed)}</td>
                  <td className="num">{s.rate != null ? `${unitMoney(s.rate, language, 4)} €` : '—'}</td></tr>)
            })}
            <tr className="total"><td>{t('cost.sub.total')}</td><td colSpan={3} /><td className="num"><strong>{m(subTotal)}</strong></td><td colSpan={2} className="nota-celda">{t('cost.toPL')}</td></tr>
          </tbody>
        </table>
      </div>
      <p className="linea-coste subactividad">{t('cost.sub.help')}</p>
    </>
  )
}
