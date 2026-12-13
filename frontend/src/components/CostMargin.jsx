import { useMemo, useState } from 'react'
import { useI18n } from '../i18n'
import { money } from '../format'
import { marginBase, monthLabel, nameOf, quantity, simChanged, simMaterials, simulateMargin, unitMoney } from '../costs'
import { useCostMonth } from '../useCostMonth'
import { CostEmpty } from './CostCenters'
import CostBreakEven from './CostBreakEven'
import ErrorBox from './ErrorBox'
import Loading from './Loading'

// v0.75.0 · MARGEN Y PUNTO MUERTO (ADR 0086): «¿qué producto me conviene vender y cuántas cajas hay que vender para no
// perder?». Lo calcula erp.cost_margin (0114): el margen de contribución por producto (precio − coste variable
// estándar), los costes fijos del mes, el punto muerto con la mezcla de ventas, la cuenta de resultados de gestión y
// su conciliación con la PyG contable. El simulador («¿y si…?») recalcula con funciones puras de costs.js; no guarda.
const EMPTY = { prices: {}, sold: {}, materials: {}, fixed: '' }

export default function CostMargin({ company }) {
  const { t, language } = useI18n()
  const { data, error, setMonthId } = useCostMonth(company, { margin: true })
  const [change, setChange] = useState(EMPTY)
  const [material, setMaterial] = useState('')
  const base = useMemo(() => marginBase(data?.margin), [data?.margin])
  const sim = useMemo(() => simulateMargin(base, change), [base, change])
  if (error) return <section className="tarjeta"><h2>{t('cost.mg.title')}</h2>{['dbMissing', 'dbMissing4'].includes(error) ? <p>{t('cost.dbMissing4')}</p> : <ErrorBox error={error} company={company} />}</section>
  if (!data) return <Loading />
  if (!data.month || !data.margin) return <CostEmpty title={t('cost.mg.title')} />

  const g = data.margin
  const { months, month } = data
  const m = (v) => money(v, language)
  const u = (v, d = 4) => unitMoney(v, language, d)
  const pct = (v, d = 2) => `${Number(v).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { minimumFractionDigits: 1, maximumFractionDigits: d })} %`
  const when = monthLabel(month.year, month.month, language)
  const short = new Date(Date.UTC(month.year, month.month - 1, 1)).toLocaleDateString(language === 'en' ? 'en-GB' : 'es-ES', { month: 'long', timeZone: 'UTC' })
  const tot = g.totals ?? {}
  const be = g.break_even
  const mg = g.management ?? {}
  const rc = g.reconciliation ?? {}
  const products = (g.products ?? []).filter((p) => Number(p.sold) > 0 || Number(p.price) > 0)
  const best = [...products].sort((a, b) => Number(b.margin) - Number(a.margin))[0]
  const nameP = Object.fromEntries(products.map((p) => [p.product, nameOf(p, language)]))
  const mats = simMaterials(base)
  const changed = simChanged(change)
  const setIn = (k, p, v) => setChange((c) => ({ ...c, [k]: { ...c[k], [p]: v } }))
  const fixedCenters = (g.centers ?? []).filter((c) => Number(c.fixed) !== 0)

  const header = (
    <div className="escandallo-cabecera">
      <div>
        <h2>{t('cost.mg.title')}</h2>
        <p className="ayuda">{t('cost.mg.question')}</p>
      </div>
      <div className="fila">
        {months.length > 1 && (
          <label>{t('cost.month')}
            <select value={month.id} onChange={(e) => { setChange(EMPTY); setMonthId(e.target.value) }}>
              {months.map((x) => <option key={x.id} value={x.id}>{monthLabel(x.year, x.month, language)}</option>)}
            </select>
          </label>)}
        <span className={`insignia estado-mes ${month.status}`}>{when} · {t(`cost.status.${month.status}`)}</span>
      </div>
    </div>)

  if (!g.has_standard) return <section className="tarjeta">{header}<p>{t('cost.mg.noStandard')}</p></section>

  return (
    <>
      <section className="tarjeta margen-coste">
        {header}
        <p className="ayuda">{t('cost.mg.intro')}</p>
        {!g.previous_closed && <p className="aviso-suave">{t('cost.openingPending')}</p>}
        <div className="margen-tarjetas">
          {products.map((p) => (
            <article key={p.product} className={`margen-producto${best && p.product === best.product ? ' mejor' : ''}`}>
              <h3><span className="codigo">{p.product}</span> {nameOf(p, language)}</h3>
              {best && p.product === best.product && <span className="insignia mejor-margen">{t('cost.mg.best')}</span>}
              <p className="cifra-grande">{u(p.margin, 3)} €<small> / {t('cost.unit.box')}</small></p>
              <p className="ayuda">{t('cost.mg.cardLine').replace('{p}', u(p.price, 2)).replace('{v}', u(p.variable_cost, 4))}</p>
              <dl className="datos-margen">
                <dt>{t('cost.mg.ratio')}</dt><dd>{pct(p.ratio, 1)}</dd>
                <dt>{t('cost.mg.sold')}</dt><dd>{quantity(p.sold, language)}</dd>
                <dt>{t('cost.mg.marginTotal')}</dt><dd><strong>{m(p.margin_total)} €</strong></dd>
              </dl>
              <details className="desglose">
                <summary>{t('cost.mg.breakdown')}</summary>
                <table className="tabla-costes compacta">
                  <thead><tr><th>{t('cost.mg.item')}</th><th className="num">{t('cost.mg.calc')}</th><th className="num">{t('cost.std.amount')}</th></tr></thead>
                  <tbody>
                    {(p.lines ?? []).map((l, i) => (
                      <tr key={i}>
                        <td><span className="codigo">{l.center}</span> {l.kind === 'variable' ? t('cost.mg.variablePart').replace('{c}', l.center) : l.concept}</td>
                        <td className="num"><small>{quantity(l.norm, language)} × {u(l.price, 4)}</small></td>
                        <td className="num">{u(l.amount, 4)}</td>
                      </tr>))}
                    <tr className="total"><td colSpan={2}>{t('cost.mg.variableCost')}</td><td className="num"><strong>{u(p.variable_cost, 4)} €</strong></td></tr>
                  </tbody>
                </table>
              </details>
            </article>))}
        </div>
        <p className="ayuda">{t('cost.mg.cardsHelp')}</p>
      </section>

      <section className="tarjeta punto-muerto">
        <h2>{t('cost.mg.beTitle')}</h2>
        <p className="ayuda">{t('cost.mg.beQuestion')}</p>
        {be ? (
          <>
            <div className="kpis-margen">
              <div><span>{t('cost.mg.fixed')}</span><strong>{m(tot.fixed)} €</strong></div>
              <div><span>{t('cost.mg.average')}</span><strong>{u(tot.average_margin, 4)} €</strong><small>{t('cost.mg.perBoxMix')}</small></div>
              <div className="destacado"><span>{t('cost.mg.beBoxes')}</span><strong>{quantity(be.boxes, language)} {t('cost.unitPl.box')}</strong>
                <small>{t('cost.mg.exact').replace('{x}', quantity(be.exact, language))}</small></div>
              <div><span>{t('cost.mg.beEuros')}</span><strong>{m(be.euros)} €</strong><small>{t('cost.mg.ratioSmall').replace('{r}', pct(tot.ratio))}</small></div>
              <div><span>{t('cost.mg.safety')}</span><strong>{pct(be.safety_pct)}</strong>
                <small>{t('cost.mg.safetySmall').replace('{s}', quantity(tot.boxes, language)).replace('{m}', short)}</small></div>
            </div>
            <CostBreakEven values={{ sales: tot.sales, boxes: tot.boxes, margin: tot.margin, fixed: tot.fixed }} be={be} />
            <div className="tabla-ancha">
              <table className="tabla-costes">
                <thead><tr><th>{t('cost.col.product')}</th><th className="num">{t('cost.mg.mix')}</th><th className="num">{t('cost.mg.beProduct')}</th></tr></thead>
                <tbody>
                  {(be.products ?? []).map((x) => (
                    <tr key={x.product}><td><span className="codigo">{x.product}</span> {nameP[x.product]}</td>
                      <td className="num">{pct(x.mix)}</td><td className="num">{quantity(x.boxes, language)}</td></tr>))}
                  <tr className="total"><td>{t('cost.mg.totalRow')}</td><td className="num">100 %</td><td className="num">{quantity(be.exact, language)}</td></tr>
                </tbody>
              </table>
            </div>
            <details className="desglose">
              <summary>{t('cost.mg.fixedDetail').replace('{a}', m(tot.fixed))}</summary>
              <table className="tabla-costes compacta">
                <tbody>
                  {fixedCenters.map((c) => (
                    <tr key={c.center}><td><span className="codigo">{c.center}</span> {nameOf(c, language)}</td><td className="num">{m(c.fixed)} €</td></tr>))}
                  <tr className="total"><td>{t('cost.mg.fixedTotal')}</td><td className="num"><strong>{m(tot.fixed)} €</strong></td></tr>
                </tbody>
              </table>
              <p className="ayuda">{t('cost.mg.fixedHelp').replace('{s}', m(tot.subactivity))}</p>
            </details>
            <p className="ayuda">{t('cost.mg.beHelp')}</p>
          </>
        ) : <p>{t('cost.mg.noBreakEven')}</p>}
      </section>

      <section className="tarjeta simulador">
        <h2>{t('cost.mg.simTitle')}</h2>
        <p className="ayuda">{t('cost.mg.simIntro')}</p>
        <div className="tabla-ancha">
          <table className="tabla-costes simulador-tabla">
            <thead><tr><th>{t('cost.col.product')}</th><th className="num">{t('cost.mg.simPrice')}</th><th className="num">{t('cost.mg.simSold')}</th>
              <th className="num">{t('cost.mg.variableCost')}</th><th className="num">{t('cost.mg.marginBox')}</th><th className="num">{t('cost.mg.marginTotal')}</th></tr></thead>
            <tbody>
              {sim.products.map((p) => {
                const b = base.products.find((x) => x.product === p.product)
                return (
                  <tr key={p.product}>
                    <td><span className="codigo">{p.product}</span> {nameP[p.product]}</td>
                    <td className="num"><input type="number" step="0.01" min="0" inputMode="decimal" aria-label={t('cost.mg.simPriceOf').replace('{p}', nameP[p.product])}
                      value={change.prices[p.product] ?? ''} placeholder={u(b?.price, 2)} onChange={(e) => setIn('prices', p.product, e.target.value)} /></td>
                    <td className="num"><input type="number" step="1" min="0" inputMode="numeric" aria-label={t('cost.mg.simSoldOf').replace('{p}', nameP[p.product])}
                      value={change.sold[p.product] ?? ''} placeholder={quantity(b?.sold, language)} onChange={(e) => setIn('sold', p.product, e.target.value)} /></td>
                    <td className="num">{u(p.variableCost, 4)}{p.delta !== 0 && <small className="cambio"> ({p.delta > 0 ? '+' : ''}{u(p.delta, 4)})</small>}</td>
                    <td className="num"><strong>{u(p.margin, 4)}</strong></td>
                    <td className="num">{m(p.marginTotal)}</td>
                  </tr>)
              })}
            </tbody>
          </table>
        </div>
        <div className="fila controles-simulador">
          <label>{t('cost.mg.simMaterial')}
            <select value={material} onChange={(e) => setMaterial(e.target.value)}>
              <option value="">{t('cost.mg.simMaterialPick')}</option>
              {mats.map((x) => <option key={x.concept} value={x.concept}>{x.concept} ({u(x.price, 2)} €)</option>)}
            </select>
          </label>
          {material && (
            <label>{t('cost.mg.simMaterialPrice').replace('{c}', material)}
              <input type="number" step="0.01" min="0" inputMode="decimal" value={change.materials[material] ?? ''}
                placeholder={u(mats.find((x) => x.concept === material)?.price, 2)} onChange={(e) => setIn('materials', material, e.target.value)} />
            </label>)}
          <label>{t('cost.mg.simFixed')}
            <input type="number" step="1" min="0" inputMode="decimal" value={change.fixed} placeholder={m(base.fixed)}
              onChange={(e) => setChange((c) => ({ ...c, fixed: e.target.value }))} />
          </label>
          <button type="button" className="secundario" disabled={!changed} onClick={() => { setChange(EMPTY); setMaterial('') }}>
            ↩ {t('cost.mg.simReset').replace('{m}', short)}</button>
        </div>
        <div className="tabla-ancha">
          <table className="tabla-costes comparacion-simulador">
            <thead><tr><th></th><th className="num">{when}</th><th className="num">{t('cost.mg.simColumn')}</th><th className="num">{t('cost.mg.simDiff')}</th></tr></thead>
            <tbody>
              {[
                ['margin', tot.margin, sim.margin, m],
                ['average', tot.average_margin, sim.average, (v) => u(v, 4)],
                ['fixed', tot.fixed, sim.fixed, m],
                ['beBoxes', be?.boxes, sim.breakEven?.boxes, (v) => quantity(v, language)],
                ['beEuros', be?.euros, sim.breakEven?.euros, m],
                ['safety', be?.safety_pct, sim.breakEven ? Math.round(sim.breakEven.safety * 10000) / 100 : null, (v) => pct(v)],
                ['result', mg.result, sim.result, m],
              ].map(([k, a, b, f]) => {
                const d = a != null && b != null ? Math.round((Number(b) - Number(a)) * 10000) / 10000 : null
                // verde si mejora: más margen o resultado, o menos fijos y punto muerto
                const good = d == null || d === 0 ? null : (['fixed', 'beBoxes', 'beEuros'].includes(k) ? d < 0 : d > 0)
                return (
                  <tr key={k} className={k === 'result' ? 'total' : ''}>
                    <td>{t(`cost.mg.sim_${k}`)}</td>
                    <td className="num">{a == null ? '—' : f(a)}</td>
                    <td className="num"><strong>{b == null ? '—' : f(b)}</strong></td>
                    <td className={`num ${good === true ? 'sube' : good === false ? 'baja' : ''}`}>{d == null || d === 0 ? '—' : `${d > 0 ? '+' : ''}${f(d)}`}</td>
                  </tr>)
              })}
            </tbody>
          </table>
        </div>
        {changed && sim.breakEven && (
          <CostBreakEven id="pm-sim" values={{ sales: sim.sales, boxes: sim.boxes, margin: sim.margin, fixed: sim.fixed }}
                         be={{ boxes: sim.breakEven.boxes, euros: sim.breakEven.euros }} />)}
        <p className="ayuda">{t('cost.mg.simHelp')}</p>
      </section>

      <section className="tarjeta cuenta-gestion">
        <h2>{t('cost.mg.accountTitle').replace('{m}', when)}</h2>
        <p className="ayuda">{t('cost.mg.accountQuestion')}</p>
        <div className="tabla-ancha">
          <table className="tabla-costes cuenta">
            <tbody>
              <tr><td>{t('cost.mg.acSales')}</td><td className="num">{m(mg.sales)}</td></tr>
              <tr><td>− {t('cost.mg.acVariable')}</td><td className="num">{m(mg.variable_sold)}</td></tr>
              {Number(mg.selling_variable) !== 0 && <tr><td>− {t('cost.mg.acSelling')}</td><td className="num">{m(mg.selling_variable)}</td></tr>}
              <tr className="subtotal"><td>= {t('cost.mg.acMargin')}</td><td className="num"><strong>{m(mg.margin)}</strong></td></tr>
              <tr><td>− {t('cost.mg.acVariances')}</td><td className="num">{m(mg.variances)}</td></tr>
              <tr><td>− {t('cost.mg.acFixed')}</td><td className="num">{m(mg.fixed)}</td></tr>
              <tr className="total"><td>= {t('cost.mg.acResult')}</td><td className="num"><strong>{m(mg.result)} €</strong></td></tr>
              <tr><td>{t(rc.closed ? 'cost.mg.acLedgerClosed' : 'cost.mg.acLedgerDraft')}</td><td className="num">{m(rc.accounting)}</td></tr>
              <tr className="diferencia"><td><strong>{t('cost.mg.acDifference')}</strong></td><td className="num"><strong>{m(rc.difference)}</strong></td></tr>
            </tbody>
          </table>
        </div>
        <details className="desglose conciliacion">
          <summary>{t('cost.mg.recTitle')}</summary>
          <p className="ayuda">{t('cost.mg.recIntro')}</p>
          <table className="tabla-costes compacta">
            <tbody>
              <tr><td>{t('cost.mg.recInventory')}</td><td className="num">{m(rc.inventory_change)}</td></tr>
              <tr><td>− {t('cost.mg.recWarehouse')}</td><td className="num">{m(rc.warehouse_variable)}</td></tr>
              <tr><td>− {t('cost.mg.recWip')}</td><td className="num">{m(rc.wip_variable)}</td></tr>
              <tr className="total"><td>= {t('cost.mg.recPrior')}</td><td className="num"><strong>{m(rc.fixed_prior)}</strong></td></tr>
            </tbody>
          </table>
          <p className="formula">{t('cost.mg.recIdentity')
            .replaceAll('{s}', m(mg.sales)).replaceAll('{g}', m(Number(mg.sales) - Number(rc.ledger_before_inventory)))
            .replaceAll('{i}', m(rc.inventory_change)).replaceAll('{a}', m(rc.ledger)).replaceAll('{r}', m(mg.result))
            .replaceAll('{w}', m(rc.warehouse_variable)).replaceAll('{p}', m(rc.wip_variable))}
            {' '}{Number(rc.check) === 0 ? '✓' : `· ${t('cost.mg.recOff').replace('{d}', m(rc.check))}`}</p>
          <p className="ayuda">{t('cost.mg.recHelp')}</p>
        </details>
      </section>
    </>
  )
}
