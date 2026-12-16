import { useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money } from '../format'
import { useNotice } from '../notice'
import { companyPath, navigate } from '../router'
import { balanceState, inputsByCenter, monthLabel, nameOf, quantity, unitMoney } from '../costs'
import { useCostMonth } from '../useCostMonth'
import { CostEmpty } from './CostCenters'
import ErrorBox from './ErrorBox'
import Link from './Link'
import Loading from './Loading'

// v0.72.0 · PARTE DEL MES (ADR 0083): los costes de cada centro (materiales y conversión), los flujos (lo que entra,
// sale y se pierde), las ventas y el CUADRE con la financiera (todo el grupo 6 del mes es coste de producción o no
// incorporable). Cerrar el mes valora el almacén a precio medio ponderado y contabiliza 35 / 712; reabrir lo anula.
// v0.73.0 (ADR 0084): en cada centro, la merma (la anormal en rojo, con su importe) y la producción en curso (cantidad y
// avance); el almacén con la existencia inicial del mes anterior; al cerrar, también 33 / 710.
export default function CostMonth({ company, readOnly }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const { data, error, setMonthId, refresh } = useCostMonth(company, { withInputs: true })
  const [confirming, setConfirming] = useState(null)   // 'close' | 'reopen'
  const [busy, setBusy] = useState(false)
  const canWrite = !readOnly && ['admin', 'accountant'].includes(company.my_role)
  if (error) return <section className="tarjeta"><h2>{t('cost.monthTitle')}</h2>{error === 'dbMissing' ? <p>{t('cost.dbMissing')}</p> : <ErrorBox error={error} company={company} />}</section>
  if (!data) return <Loading />
  if (!data.month || !data.calc) return <CostEmpty title={t('cost.monthTitle')} />

  const { calc, centers, products, months, month, inputs, flows } = data
  const m = (v) => money(v, language)
  const when = monthLabel(month.year, month.month, language)
  const bal = balanceState(calc)
  const tot = calc.totals ?? {}
  const prod = Object.fromEntries(products.map((p) => [p.id, p]))
  const byCenter = inputsByCenter(inputs, centers)
  const accountName = (r) => (language === 'en' ? r.name_en || r.name : r.name) ?? (r.account === '6' ? t('cost.otherGroup6') : '')
  const entry = calc.month?.close_entry
  const wipEntry = calc.month?.wip_entry
  const stepOf = (c, p) => (calc.steps ?? []).find((s) => s.center === c && s.product === p)
  const stock = (calc.valuations ?? []).length > 0 ? calc.valuations : (calc.warehouse ?? [])
  const flowCenters = centers.filter((c) => ['production', 'finished'].includes(c.kind))

  async function run(fn) {
    setBusy(true)
    const { data: r, error: e } = await supabase.rpc(fn, { p_month: month.id })
    setBusy(false); setConfirming(null)
    if (e) return notice.error(e, { company })
    setMonthId(month.id)   // se queda en el mes que se acaba de cerrar o reabrir
    refresh()
    if (fn === 'close_cost_month') {
      notice.success({ title: t('cost.closedTitle').replace('{m}', when),
        lines: [r.entry_no ? t('cost.closedEntry').replace('{n}', r.entry_no).replace('{a}', m(r.amount)) : t('cost.closedNoEntry'),
                r.wip_entry_no ? t('cost.closedWipEntry').replace('{n}', r.wip_entry_no).replace('{a}', m(r.wip_amount)) : '',
                t('cost.closedHelp')].filter(Boolean),
        action: { label: t('cost.seeSheet'), onClick: () => navigate(companyPath(company.id, 'cost_sheet')) } })
    } else {
      notice.success({ title: t('cost.reopenedTitle').replace('{m}', when),
        lines: [r.entry_no ? t('cost.reopenedEntry').replace('{n}', r.entry_no) : '',
                r.wip_entry_no ? t('cost.reopenedEntry').replace('{n}', r.wip_entry_no) : '', t('cost.reopenedHelp')].filter(Boolean) })
    }
  }

  return (
    <>
      <section className="tarjeta">
        <div className="escandallo-cabecera">
          <div>
            <h2>{t('cost.monthTitle')} · {when}</h2>
            <p className="ayuda">{t('cost.monthIntro')}</p>
          </div>
          <div className="fila">
            {months.length > 1 && (
              <label>{t('cost.month')}
                <select value={month.id} onChange={(e) => setMonthId(e.target.value)}>
                  {months.map((x) => <option key={x.id} value={x.id}>{monthLabel(x.year, x.month, language)}</option>)}
                </select>
              </label>)}
            <span className={`insignia estado-mes ${month.status}`}>{t(`cost.status.${month.status}`)}</span>
          </div>
        </div>
        <dl className="cifras-comprobacion totales-costes">
          <div><dt>{t('cost.tot.materials')}</dt><dd>{m(tot.materials)} €</dd></div>
          <div><dt>{t('cost.tot.conversion')}</dt><dd>{m(tot.conversion)} €</dd></div>
          <div><dt>{t('cost.tot.overhead')}</dt><dd>{m(tot.overhead)} €</dd></div>
          <div className="destacado"><dt>{t('cost.tot.production')}</dt><dd>{m(tot.production)} €</dd></div>
          <div><dt>{t('cost.tot.outside')}</dt><dd>{m(tot.outside)} €</dd></div>
        </dl>
      </section>

      <section className="tarjeta">
        <h2>{t('cost.balanceTitle')}</h2>
        <p className="ayuda">{t('cost.balanceIntro')}</p>
        <div className="tabla-ancha">
          <table className="tabla-costes">
            <thead><tr><th>{t('cost.col.account')}</th><th className="num">{t('cost.col.analytic')}</th>
              <th className="num">{t('cost.col.financial')}</th><th className="num">{t('cost.col.difference')}</th></tr></thead>
            <tbody>
              {bal.rows.map((r) => (
                <tr key={r.account} className={Number(r.difference) !== 0 ? 'fila-descuadre' : ''}>
                  <td><span className="codigo">{r.account}</span> {accountName(r)}</td>
                  <td className="num">{m(r.analytic)}</td>
                  <td className="num">{m(r.financial)}</td>
                  <td className="num">{Number(r.difference) !== 0 ? <strong className="aviso">{m(r.difference)}</strong> : m(0)}</td>
                </tr>))}
              <tr className="total"><td>{t('cost.group6')}</td><td className="num">{m(tot.analytic)}</td>
                <td className="num">{m(tot.financial)}</td><td className="num">{m(tot.difference)}</td></tr>
            </tbody>
          </table>
        </div>
        <p className={`cuadre ${bal.ok ? 'ok' : 'descuadre'}`} role="status">
          {bal.ok
            ? <>✓ {t('cost.balanceOk').replace('{a}', m(tot.financial)).replace('{p}', m(tot.production)).replace('{o}', m(tot.outside))}</>
            : <>✕ {t('cost.balanceOff').replace('{list}', bal.off.map((r) => `${r.account} (${m(r.difference)} €)`).join(', '))}</>}
        </p>

        {month.status === 'closed' && entry && (
          <p className="exito">✓ {t('cost.closedWith')}{' '}
            <Link to={companyPath(company.id, `asiento/${month.year}/${entry.entry_no}`)} className="enlace">{t('cost.entryNo').replace('{n}', entry.entry_no)}</Link>
            {' · '}{t('cost.closedWithHelp')}
            {wipEntry && <>{' '}{t('cost.closedWithAnd')}{' '}
              <Link to={companyPath(company.id, `asiento/${month.year}/${wipEntry.entry_no}`)} className="enlace">{t('cost.entryNo').replace('{n}', wipEntry.entry_no)}</Link>
              {' · '}{t('cost.closedWithWipHelp')}</>}</p>)}

        <div className="fila">
          {canWrite && month.status === 'draft' && confirming !== 'close' && (
            <button type="button" disabled={!bal.ok || busy} onClick={() => setConfirming('close')}>🔒 {t('cost.close')}</button>)}
          {canWrite && month.status === 'closed' && confirming !== 'reopen' && (
            <button type="button" className="secundario" disabled={busy} onClick={() => setConfirming('reopen')}>↩ {t('cost.reopen')}</button>)}
        </div>
        {confirming && (
          <div className="anular">
            <p>{t(confirming === 'close' ? 'cost.confirmClose' : 'cost.confirmReopen').replace('{m}', when)}</p>
            <div className="fila">
              <button type="button" className="secundario" onClick={() => setConfirming(null)}>{t('cancel')}</button>
              <button type="button" disabled={busy} onClick={() => run(confirming === 'close' ? 'close_cost_month' : 'reopen_cost_month')}>
                {confirming === 'close' ? `🔒 ${t('cost.close')}` : `↩ ${t('cost.reopen')}`}
              </button>
            </div>
          </div>)}
        {canWrite && month.status === 'draft' && !bal.ok && <p className="ayuda">{t('cost.fixFirst')}</p>}
      </section>

      <section className="tarjeta">
        <h2>{t('cost.inputsTitle')}</h2>
        <p className="ayuda">{t('cost.inputsIntro')}</p>
        {calc.payroll?.source === 'payroll' && (   /* v0.80.0 · la mano de obra sale de la nómina (ADR 0091) */
          <p className="nota-fuente">ⓘ {t('cost.lab.fromPayroll').replace('{list}', (calc.payroll.centers ?? [])
            .map((c) => `${c.center} ${money(c.amount, language)} € (${quantity(c.hours, language)} h)`).join(' · '))}
            {Number(calc.payroll.ignored) > 0 && ` ${t('cost.lab.ignored').replace('{a}', money(calc.payroll.ignored, language))}`}</p>)}
        <div className="tabla-ancha">
          <table className="tabla-costes parte-costes">
            <thead><tr><th>{t('cost.col.concept')}</th><th>{t('cost.col.product')}</th><th>{t('cost.col.account')}</th>
              <th className="num">{t('cost.col.qty')}</th><th className="num">{t('cost.col.amount')}</th></tr></thead>
            {byCenter.map(({ center: c, rows, materials, conversion, total }) => (
              <tbody key={c.id}>
                <tr className="centro-cabecera">
                  <th colSpan={4} scope="rowgroup"><span className="codigo">{c.code}</span> {nameOf(c, language)}
                    <small> · {c.kind === 'production' && <>{t('cost.col.materials')} {m(materials)} · </>}{t(c.kind === 'finished' ? 'cost.legend.overhead' : c.kind === 'outside' ? 'cost.tot.outside' : 'cost.col.conversion')} {m(conversion)}</small></th>
                  <th className="num">{m(total)}</th>
                </tr>
                {rows.map((i) => (
                  <tr key={i.id}>
                    <td>{i.description} <small className="nota-celda">{t(`cost.concept.${i.concept}`)}</small></td>
                    <td>{i.product_id ? prod[i.product_id]?.code : <small className="nota-celda">{t('cost.byBase')}</small>}</td>
                    <td className="codigo">{i.account}</td>
                    <td className="num">{i.quantity != null ? `${quantity(i.quantity, language)} ${t(`cost.unitPl.${i.unit ?? 'unit'}`)}` : ''}</td>
                    <td className="num">{m(i.amount)}</td>
                  </tr>))}
              </tbody>))}
            <tfoot><tr className="total"><td colSpan={4}>{t('cost.group6')}</td><td className="num">{m(tot.analytic)}</td></tr></tfoot>
          </table>
        </div>
      </section>

      <section className="tarjeta">
        <h2>{t('cost.flowsTitle')}</h2>
        <p className="ayuda">{t('cost.flowsIntro')}</p>
        <div className="tabla-ancha">
          <table className="tabla-costes">
            <thead><tr><th>{t('cost.col.center')}</th><th>{t('cost.col.product')}</th><th className="num">{t('cost.col.in')}</th>
              <th className="num">{t('cost.col.out')}</th><th className="num">{t('cost.col.scrap')}</th>
              <th className="num">{t('cost.col.wip')}</th></tr></thead>
            <tbody>
              {flowCenters.flatMap((c, ci) =>
                products.map((p, k) => {
                  const f = flows.find((x) => x.center_id === c.id && x.product_id === p.id)
                  if (!f) return null
                  const st = stepOf(c.code, p.code) ?? {}
                  const abn = Number(st.abnormal_scrap) || 0
                  const u = t(`cost.unitPl.${c.out_unit}`)
                  const uIn = t(`cost.unitPl.${flowCenters[ci - 1]?.out_unit ?? c.out_unit}`)
                  return (
                    <tr key={`${c.id}-${p.id}`} className={k === 0 ? 'primera-centro' : ''}>
                      <td>{k === 0 && <><span className="codigo">{c.code}</span> {nameOf(c, language)}</>}</td>
                      <td>{p.code} · {nameOf(p, language)}</td>
                      <td className="num">{quantity(f.qty_in, language)} {uIn}</td>
                      <td className="num">{quantity(f.qty_out, language)} {u}</td>
                      <td className="num">{Number(f.qty_scrap) > 0 && <>
                        {quantity(f.qty_scrap, language)} {uIn}
                        {abn > 0 && <span className="merma-anormal-celda"><br />{t('cost.abnormalCell').replace('{q}', quantity(abn, language))
                          .replace('{u}', uIn).replace('{a}', m(st.abnormal_cost))}</span>}</>}</td>
                      <td className="num">{Number(f.wip_qty) > 0 && <span className="en-curso-celda">
                        {t('cost.wipCell').replace('{q}', quantity(f.wip_qty, language)).replace('{u}', u).replace('{p}', quantity(f.wip_pct, language))}
                        <br /><small>{t('cost.wipCellEq').replace('{e}', quantity(st.eq_conv, language)).replace('{u}', u).replace('{a}', m(st.wip_value))}</small></span>}</td>
                    </tr>)
                }))}
            </tbody>
          </table>
        </div>
        <p className="ayuda">{t('cost.eqHelp')}</p>
        <p className="ayuda">{t('cost.scrapHelp')}</p>
      </section>

      <section className="tarjeta">
        <h2>{t('cost.stockTitle')}</h2>
        {calc.month?.previous_closed === false && <p className="aviso-temporal">{t('cost.openingPending')}</p>}
        <div className="tabla-ancha">
          <table className="tabla-costes">
            <thead><tr><th>{t('cost.col.product')}</th><th className="num">{t('cost.col.opening')}</th><th className="num">{t('cost.col.produced')}</th><th className="num">{t('cost.col.sold')}</th>
              <th className="num">{t('cost.col.closing')}</th><th className="num">{t('cost.col.unitCost')}</th><th className="num">{t('cost.col.closingValue')}</th></tr></thead>
            <tbody>
              {(calc.products ?? []).map((p) => {
                const v = stock.find((x) => x.product === p.product)
                const left = Number(p.boxes) - Number(p.sold ?? 0)
                return (
                  <tr key={p.product}>
                    <td>{p.product} · {nameOf(p, language)}</td>
                    <td className="num">{v ? <>{quantity(v.opening_boxes, language)}<br /><small className="nota-celda">{m(v.opening_value)} €</small></> : '—'}</td>
                    <td className="num">{quantity(p.boxes, language)}<br /><small className="nota-celda">{m(p.cost)} €</small></td>
                    <td className="num">{quantity(p.sold ?? 0, language)}</td>
                    <td className="num">{quantity(v ? v.closing_boxes : left, language)}</td>
                    <td className="num">{v ? `${unitMoney(v.unit_cost, language, 5)} €` : '—'}</td>
                    <td className="num">{v ? `${m(v.closing_value)} €` : '—'}</td>
                  </tr>)
              })}
              {stock.length > 0 && (
                <tr className="total"><td colSpan={6}>{t('cost.stockTotal')}</td>
                  <td className="num">{m(stock.reduce((s, v) => s + Number(v.closing_value), 0))} €</td></tr>)}
            </tbody>
          </table>
        </div>
        <p className="ayuda">{month.status === 'closed' ? t('cost.stockHelpClosed') : t('cost.stockHelpDraft')}</p>
      </section>
    </>
  )
}
