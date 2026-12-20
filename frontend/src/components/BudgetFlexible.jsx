import { useI18n } from '../i18n'
import { money } from '../format'
import { monthLabel, nameOf, quantity, unitMoney } from '../costs'
import { useCostMonth } from '../useCostMonth'
import { CostEmpty } from './CostCenters'
import FlexBridge from './FlexBridge'
import ErrorBox from './ErrorBox'
import Loading from './Loading'

// v0.85.0 · PRESUPUESTO FLEXIBLE (ADR 0096): «presupuesto estático o flexible: ¿con qué comparo?». Lo calcula
// erp.budget_flexible (0124): el presupuesto (estático), el mismo con las cajas que de verdad se vendieron (flexible:
// precio y coste variable estándar presupuestados × cajas reales; los fijos no cambian) y lo real. El puente:
// estático − flexible = volumen + mezcla; flexible − real = costes, precio y fijos. Cuadra con «Presupuesto frente a
// real». Criterio de gestión, sin norma contable (AF-115).
export default function BudgetFlexible({ company }) {
  const { t, language } = useI18n()
  const { data, error, setMonthId } = useCostMonth(company, { flexible: true })
  if (error) return <section className="tarjeta"><h2>{t('cost.mb.fx.title')}</h2>{['dbMissing', 'dbMissing5', 'dbMissing11'].includes(error) ? <p>{t('cost.mb.dbMissing')}</p> : <ErrorBox error={error} company={company} />}</section>
  if (!data) return <Loading />
  if (!data.month || !data.budget) return <CostEmpty title={t('cost.mb.fx.title')} />

  const r = data.budget
  const { months, month } = data
  const m = (v) => money(v, language)
  const q = (v) => quantity(v, language)
  const monthName = new Date(Date.UTC(month.year, month.month - 1, 1)).toLocaleDateString(language === 'en' ? 'en-GB' : 'es-ES', { month: 'long', timeZone: 'UTC' })

  const header = (
    <div className="escandallo-cabecera">
      <div>
        <h2>{t('cost.mb.fx.title')}</h2>
        <p className="ayuda">{t('cost.mb.fx.question')}</p>
      </div>
      <div className="fila">
        {months.length > 1 && (
          <label>{t('cost.month')}
            <select value={month.id} onChange={(e) => setMonthId(e.target.value)}>
              {months.map((x) => <option key={x.id} value={x.id}>{monthLabel(x.year, x.month, language)}</option>)}
            </select>
          </label>)}
        <span className={`insignia estado-mes ${month.status}`}>{monthLabel(month.year, month.month, language)} · {t(`cost.status.${month.status}`)}</span>
      </div>
    </div>)

  if (!r.has_budget) return <section className="tarjeta">{header}<p>{t('cost.bva.noBudget').replace('{y}', month.year)}</p></section>

  const s = r.static, f = r.flexible, a = r.actual, br = r.bridge
  const lost = (v) => (Number(v) === 0 ? m(0) : m(v))
  // Filas de la tabla del §3.1: [clave, estático, flexible, real, estático − flexible, flexible − real]
  const rows = [
    ['sales', s.sales, f.sales, a.sales, null, Number(br.price) !== 0 ? br.price : null],
    ['variable', s.variable, f.variable, a.variable, null, null],
    ['margin', s.margin, f.margin, a.margin, br.static_flexible, null],
    ['variances', null, null, a.variances, null, br.costs],
    ['fixed', s.fixed, f.fixed, a.fixed, null, br.fixed],
    ['result', s.result, f.result, a.result, br.static_flexible, br.flexible_actual],
  ]

  return (
    <>
      <section className="tarjeta presupuesto-flexible">
        {header}
        {r.budget_info?.status !== 'approved' && <p className="aviso-suave">{t('cost.bva.draftBudget')}</p>}
        <p className="ayuda">{t('cost.mb.fx.intro')}</p>
        <div className="kpis-margen kpis-tres">
          <div><span>{t('cost.mb.fx.kpiStatic').replace('{n}', q(s.boxes))}</span><strong>{m(s.result)} €</strong></div>
          <div className="destacado"><span>{t('cost.mb.fx.kpiFlexible').replace('{n}', q(f.boxes))}</span><strong>{m(f.result)} €</strong>
            <small>{t('cost.mb.fx.kpiFlexibleHelp')}</small></div>
          <div><span>{t('cost.mb.fx.kpiActual')}</span><strong>{m(a.result)} €</strong></div>
        </div>
        <div className="tabla-ancha">
          <table className="tabla-costes flexible-tabla">
            <thead>
              <tr><th>{t('cost.bva.concept')}</th>
                <th className="num">{t('cost.mb.fx.colStatic')}<small className="ayuda"> ({q(s.boxes)} {t('cost.mb.fx.boxes')})</small></th>
                <th className="num destacada">{t('cost.mb.fx.colFlexible')}<small className="ayuda"> ({q(f.boxes)} {t('cost.mb.fx.real')})</small></th>
                <th className="num">{t('cost.bva.colActual')}</th>
                <th className="num">{t('cost.mb.fx.colSF')}</th>
                <th className="num">{t('cost.mb.fx.colFA')}</th></tr>
            </thead>
            <tbody>
              {rows.map(([k, sv, fv, av, sf, fa]) => (
                <tr key={k} className={k === 'result' ? 'total' : k === 'margin' ? 'subtotal' : ''}>
                  <td>{t(`cost.mb.fx.row_${k}`)}</td>
                  <td className="num">{sv == null ? '—' : m(sv)}</td>
                  <td className="num destacada">{fv == null ? '—' : m(fv)}</td>
                  <td className="num">{m(av)}</td>
                  <td className="num">{sf == null ? '' : <><strong>{lost(sf)}</strong>{k === 'margin' && <small className="ayuda bloque">
                    {t('cost.mb.fx.volumeMix').replace('{v}', m(br.volume)).replace('{x}', m(br.mix))}</small>}</>}</td>
                  <td className="num">{fa == null ? '' : <strong>{lost(fa)}</strong>}</td>
                </tr>))}
            </tbody>
          </table>
        </div>
        <p className="formula">{t('cost.mb.fx.check').replace('{a}', m(br.static_flexible)).replace('{b}', m(br.flexible_actual)).replace('{t}', m(br.total))}
          {' '}{Number(br.check) === 0 ? `✓ ${t('cost.mb.fx.checkOk')}` : `· ${t('cost.bva.off').replace('{d}', m(br.check))}`}</p>
        <p className="ayuda">{t('cost.mb.fx.tableHelp')}</p>
      </section>

      <section className="tarjeta">
        <h2>{t('cost.mb.fx.bridgeTitle')}</h2>
        <FlexBridge s={Number(s.result)} f={Number(f.result)} a={Number(a.result)} />
        <div className="preguntas-flexible">
          <div>
            <h3>{t('cost.mb.fx.q1').replace('{m}', monthName)}</h3>
            <p>{t('cost.mb.fx.a1').replace('{f}', m(f.result)).replace('{n}', q(f.boxes))}</p>
          </div>
          <div>
            <h3>{t('cost.mb.fx.q2')}</h3>
            <p>{t('cost.mb.fx.a2').replace('{sf}', m(br.static_flexible)).replace('{v}', m(br.volume)).replace('{x}', m(br.mix)).replace('{fa}', m(br.flexible_actual))}</p>
          </div>
        </div>
        <details className="desglose">
          <summary>{t('cost.mb.fx.byProduct')}</summary>
          <div className="tabla-ancha">
            <table className="tabla-costes compacta">
              <thead><tr><th>{t('cost.col.product')}</th><th className="num">{t('cost.mb.fx.budgetBoxes')}</th><th className="num">{t('cost.mb.fx.actualBoxes')}</th>
                <th className="num">{t('cost.mb.fx.price')}</th><th className="num">{t('cost.mb.fx.vc')}</th>
                <th className="num">{t('cost.mb.fx.row_sales')}</th><th className="num">{t('cost.mb.fx.row_variable')}</th></tr></thead>
              <tbody>
                {(r.products ?? []).map((x) => (
                  <tr key={x.product}>
                    <td><span className="codigo">{x.product}</span> {nameOf(x, language)}</td>
                    <td className="num">{q(x.budget_boxes)}</td><td className="num">{q(x.actual_boxes)}</td>
                    <td className="num">{unitMoney(x.budget_price, language, 2)}</td><td className="num">{unitMoney(x.variable_cost, language, 4)}</td>
                    <td className="num">{m(x.sales)}</td><td className="num">{m(x.variable)}</td>
                  </tr>))}
              </tbody>
            </table>
          </div>
          <p className="ayuda">{t('cost.mb.fx.byProductHelp')}</p>
        </details>
        <p className="ayuda">{t('cost.mb.fx.help')}</p>
      </section>
    </>
  )
}
