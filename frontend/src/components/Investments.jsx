import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { useNotice } from '../notice'
import { money, shortDate } from '../format'
import { companyPath } from '../router'
import { workDate } from '../workDate'
import { CATEGORIES, accountFor, emptyPurchase, inBox, initialValue, purchaseEntry, purchasePayload, purchaseReady, ratePct } from '../investments'
import Link from './Link'
import Sources from './Sources'
import ErrorBox from './ErrorBox'
import Loading from './Loading'

// v0.89.0 · FINANCIERA I · INVERSIONES FINANCIERAS (ADR 0100). Las tres cajas del plan PYMES (NRV 8.ª): mantenidos para
// negociar (valor razonable, cambios a la PyG), coste amortizado (tipo de interés efectivo) y coste (menos deterioro).
// La base de datos contabiliza todo (0128): la compra, el dividendo (el de beneficios anteriores a la compra reduce la
// inversión), el cierre (intereses, valor razonable y deterioro) y la venta. La pantalla enseña las cajas, la ficha de
// cada activo con su tabla del TIE y pide confirmación antes de cada asiento.
const read = (company) => supabase.rpc('fa_overview', { p_company: company.id })
const readYearEnd = (company, date) => supabase.rpc('fa_year_end_preview', { p_company: company.id, p_date: date })
// Los importes como los escribe la gente (10,80) y como los lee SQL (10.80); vacío = sin dato
const dec = (v) => (String(v ?? '').trim() === '' ? undefined : String(v).trim().replace(',', '.'))

export default function Investments({ company, readOnly }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const today = workDate(company)
  const [assets, setAssets] = useState(null)
  const [selected, setSelected] = useState(null)
  const [yeDate, setYeDate] = useState(`${today.slice(0, 4)}-12-31`)
  const [ye, setYe] = useState(null)
  const [values, setValues] = useState({})            // cierre: asset_id → { unit_price | recoverable }
  const [form, setForm] = useState(() => emptyPurchase(today))
  const [op, setOp] = useState({ date: today, amount: '', pre: false, unit_price: '', price: '', costs: '' })
  const [confirming, setConfirming] = useState(null)  // 'buy' | 'dividend' | 'sale' | 'yearEnd'
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [refresh, setRefresh] = useState(0)
  const m = (v) => money(v, language)
  const canWrite = !readOnly

  useEffect(() => {
    let alive = true
    read(company).then(({ data, error: e }) => {
      if (!alive) return
      if (e) return setError(e.code === 'PGRST202' || e.code === '42883' ? t('ifin.dbMissing') : e.message)
      setAssets(data?.assets ?? [])
    })
    return () => { alive = false }
  }, [company.id, refresh])   // eslint-disable-line react-hooks/exhaustive-deps -- company y t no cambian la lectura

  useEffect(() => {
    let alive = true
    readYearEnd(company, yeDate).then(({ data, error: e }) => { if (alive) setYe(e ? null : data) })
    return () => { alive = false }
  }, [company.id, yeDate, refresh])   // eslint-disable-line react-hooks/exhaustive-deps -- company solo aporta su id

  async function run(fn, args, ok) {
    setBusy(true); setError('')
    const res = await supabase.rpc(fn, args)
    setBusy(false); setConfirming(null)
    if (res.error) return notice.error(res.error, { company })
    ok(res.data); setRefresh((x) => x + 1)
  }
  const a = (assets ?? []).find((x) => x.id === selected)
  const buy = () => run('fa_post_purchase', { p: purchasePayload(form, company.id) }, (id) => {
    notice.success({ title: t('ifin.bought'), lines: [t('ifin.boughtHelp').replace('{c}', form.code.trim()).replace('{k}', t(`ifin.cat.${form.category}.name`))] })
    setSelected(id); setForm(emptyPurchase(today))
  })
  const dividend = () => run('fa_post_dividend', { p: { asset_id: a.id, date: op.date, amount: dec(op.amount), pre_acquisition: op.pre, cash_account_no: '57200001' } },
    (n) => notice.success({ title: t('ifin.dividendDone'), lines: [t('ifin.entryNo').replace('{n}', n), t(op.pre ? 'ifin.dividendPre' : 'ifin.dividendIncome')] }))
  const sale = () => run('fa_post_sale', { p: { asset_id: a.id, date: op.date, unit_price: a.quantity ? dec(op.unit_price) : undefined, price: a.quantity ? undefined : dec(op.price), costs: dec(op.costs), cash_account_no: '57200001' } },
    (n) => notice.success({ title: t('ifin.saleDone'), lines: [t('ifin.entryNo').replace('{n}', n)] }))
  const yearEnd = () => run('fa_year_end', { p: { company_id: company.id, date: yeDate,
    values: Object.entries(values).map(([id, v]) => ({ asset_id: id, unit_price: dec(v.unit_price), recoverable: dec(v.recoverable) })) } }, (d) => {
    notice.success({ title: t('ifin.yearEndDone'), lines: d.steps.map((s) => `${s.code} · ${t(`ifin.step.${s.step}`)}: ${m(s.amount)}`) })
    setValues({})
  })

  const confirmBox = (key, text, action, label) => (
    <div className="anular" role="alertdialog" aria-label={text}>
      <p>{text}</p>
      <div className="fila">
        <button type="button" className="secundario" onClick={() => setConfirming(null)}>{t('cancel')}</button>
        <button type="button" disabled={busy} onClick={action}>{label}</button>
      </div>
    </div>
  )
  const entryTable = (lines, caption) => (
    <div className="tabla-ancha" tabIndex={0} role="region" aria-label={caption}>
      <table className="informe">
        <caption>{caption}</caption>
        <thead><tr><th scope="col">{t('account')}</th><th scope="col" className="num">{t('debit')}</th><th scope="col" className="num">{t('credit')}</th></tr></thead>
        <tbody>{lines.map((l) => (
          <tr key={l.account}><td><span className="codigo">{l.account}</span> {t(`ifin.account.${l.account}`)}</td>
            <td className="num">{l.debit ? m(l.debit) : ''}</td><td className="num">{l.credit ? m(l.credit) : ''}</td></tr>))}</tbody>
      </table>
    </div>
  )
  const setF = (k, v) => { setConfirming(null); setForm({ ...form, [k]: v }) }
  const pct = (v) => Number(v).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { minimumFractionDigits: 4, maximumFractionDigits: 4 })

  if (error && !assets) return <section className="tarjeta"><h2>{t('ifin.title')}</h2><ErrorBox error={error} company={company} /></section>
  if (!assets) return <section className="tarjeta"><h2>{t('ifin.title')}</h2><Loading /></section>

  return (
    <>
      <section className="tarjeta ancho">
        <div className="titulo-modelo"><h2>{t('ifin.title')}</h2><Sources ids={['pgc']} /></div>
        <p className="ayuda">{t('ifin.intro')}</p>
        <div className="cajas-inversion">
          {CATEGORIES.map((c) => {
            const list = inBox(assets, c.id).filter((x) => x.status === 'active')
            return (
              <article key={c.id} className={`caja-inversion caja-${c.id}`}>
                <h3>{t(`ifin.cat.${c.id}.name`)}</h3>
                <p className="caja-como">{t(`ifin.cat.${c.id}.how`)}</p>
                <p className="ayuda">{t(`ifin.cat.${c.id}.example`)}</p>
                <p className="caja-cuentas"><small>{t(`ifin.cat.${c.id}.accounts`)}</small></p>
                {list.length === 0 ? <p className="ayuda">{t('ifin.boxEmpty')}</p> : (
                  <ul className="caja-lista">
                    {list.map((x) => (
                      <li key={x.id}>
                        <button type="button" className={`secundario ${x.id === selected ? 'seleccionado' : ''}`} aria-pressed={x.id === selected}
                          onClick={() => { setConfirming(null); setSelected(x.id === selected ? null : x.id) }}>
                          <span className="codigo">{x.code}</span> <span className="caja-nombre">{x.name}</span>
                          <strong className="num">{m(x.state.carrying)}</strong>
                        </button>
                      </li>))}
                  </ul>
                )}
                {list.length > 0 && <p className="caja-total">{t('ifin.boxTotal')} <strong>{m(list.reduce((s, x) => s + Number(x.state.carrying), 0))}</strong></p>}
              </article>
            )
          })}
        </div>
        <p className="nota-fuente">ⓘ {t('ifin.normalPlanNote')}</p>
        <p className="ayuda">{t('ifin.fictitious')}</p>
      </section>

      {a && <AssetCard a={a} company={company} canWrite={canWrite} m={m} pct={pct} op={op} setOp={(v) => { setConfirming(null); setOp(v) }}
        confirming={confirming} setConfirming={setConfirming} busy={busy} confirmBox={confirmBox} dividend={dividend} sale={sale} />}

      <section className="tarjeta ancho">
        <h3>{t('ifin.yearEndTitle')}</h3>
        <p className="ayuda">{t('ifin.yearEndHelp')}</p>
        <div className="rejilla-tres">
          <label>{t('ifin.f.yearEndDate')}<input type="date" value={yeDate} onChange={(e) => { setConfirming(null); setYeDate(e.target.value) }} /></label>
        </div>
        {ye && ye.assets.length === 0 && <p className="ayuda">{t('ifin.yearEndNone')}</p>}
        {ye && ye.assets.length > 0 && (
          <div className="tabla-ancha" tabIndex={0} role="region" aria-label={t('ifin.yearEndTitle')}>
            <table className="informe tabla-cierre-inv">
              <thead><tr><th scope="col">{t('ifin.col.asset')}</th><th scope="col">{t('ifin.col.step')}</th>
                <th scope="col" className="num">{t('ifin.col.carrying')}</th><th scope="col">{t('ifin.col.input')}</th><th scope="col" className="num">{t('ifin.col.effect')}</th></tr></thead>
              <tbody>{ye.assets.map((x) => <YearEndRow key={x.asset_id} x={x} m={m} t={t} value={values[x.asset_id] ?? {}} disabled={!canWrite}
                onChange={(v) => { setConfirming(null); setValues({ ...values, [x.asset_id]: v }) }} />)}</tbody>
            </table>
          </div>
        )}
        {canWrite && ye && ye.pending > 0 && (confirming !== 'yearEnd'
          ? <button type="button" disabled={busy || ye.assets.some((x) => !x.done && x.needs === 'fair_value' && !(Number(dec(values[x.asset_id]?.unit_price)) > 0))}
              onClick={() => setConfirming('yearEnd')}>{t('ifin.yearEnd')}</button>
          : confirmBox('yearEnd', t('ifin.confirmYearEnd').replace('{d}', shortDate(yeDate)), yearEnd, t('ifin.yearEnd')))}
        {ye && ye.assets.length > 0 && ye.pending === 0 && <p className="ayuda">✓ {t('ifin.yearEndUpToDate')}</p>}
        <p className="ayuda">{t('ifin.closingHelp')} <Link className="enlace" to={companyPath(company.id, 'closing')}>{t('nav.closing.label')} →</Link></p>
      </section>

      {canWrite && (
        <section className="tarjeta ancho">
          <h3>{t('ifin.newTitle')}</h3>
          <fieldset className="elige-caja">
            <legend>{t('ifin.f.category')}</legend>
            {CATEGORIES.map((c) => (
              <label key={c.id} className="opcion">
                <input type="radio" name="fa-cat" checked={form.category === c.id}
                  onChange={() => setForm({ ...form, category: c.id, instrument: c.instruments.includes(form.instrument) ? form.instrument : c.instruments[0] })} />
                {' '}<strong>{t(`ifin.cat.${c.id}.name`)}</strong> · {t(`ifin.cat.${c.id}.when`)}
              </label>))}
          </fieldset>
          <p className="aviso-modo">📌 {t('ifin.categoryLocked')}</p>
          <div className="rejilla-tres">
            <label>{t('ifin.f.instrument')}
              <select value={form.instrument} onChange={(e) => setF('instrument', e.target.value)}>
                {CATEGORIES.find((c) => c.id === form.category).instruments.map((i) => <option key={i} value={i}>{t(`ifin.instrument.${i}`)}</option>)}
              </select>
            </label>
            <label>{t('ifin.f.code')}<input maxLength={20} value={form.code} onChange={(e) => setF('code', e.target.value)} /></label>
            <label>{t('ifin.f.name')}<input maxLength={120} value={form.name} placeholder={t('ifin.f.namePh')} onChange={(e) => setF('name', e.target.value)} /></label>
            <label>{t('ifin.f.date')}<input type="date" value={form.purchase_date} onChange={(e) => setF('purchase_date', e.target.value)} /></label>
            {form.category === 'trading' && <label>{t('ifin.f.quantity')}<input inputMode="decimal" value={form.quantity} onChange={(e) => setF('quantity', e.target.value)} /></label>}
            {form.category === 'trading' && <label>{t('ifin.f.unitPrice')}<input inputMode="decimal" value={form.unit_price} onChange={(e) => setF('unit_price', e.target.value)} /></label>}
            {form.category !== 'trading' && <label>{t('ifin.f.price')}<input inputMode="decimal" value={form.price} onChange={(e) => setF('price', e.target.value)} /></label>}
            <label>{t('ifin.f.costs')}<input inputMode="decimal" value={form.costs} onChange={(e) => setF('costs', e.target.value)} /></label>
            {form.category === 'amortized_cost' && <label>{t('ifin.f.nominal')}<input inputMode="decimal" value={form.nominal} onChange={(e) => setF('nominal', e.target.value)} /></label>}
            {form.category === 'amortized_cost' && <label>{t('ifin.f.coupon')}<input inputMode="decimal" value={form.coupon_rate} onChange={(e) => setF('coupon_rate', e.target.value)} /></label>}
            {form.category === 'amortized_cost' && <label>{t('ifin.f.maturity')}<input type="date" value={form.maturity_date} onChange={(e) => setF('maturity_date', e.target.value)} /></label>}
          </div>
          <p className="ayuda">{t(`ifin.costsHelp.${form.category === 'trading' ? 'trading' : 'other'}`)}</p>
          {accountFor(form.category, form.instrument, form.purchase_date, form.maturity_date) && purchaseEntry(form).length > 0 && (
            <>
              <p className="ayuda">{t('ifin.initialValue').replace('{m}', m(initialValue(form)))}</p>
              {entryTable(purchaseEntry(form), t('ifin.entry.purchase'))}
            </>
          )}
          {confirming !== 'buy'
            ? <button type="button" disabled={busy || !purchaseReady(form)} onClick={() => setConfirming('buy')}>{t('ifin.buy')}</button>
            : confirmBox('buy', t('ifin.confirmBuy').replace('{k}', t(`ifin.cat.${form.category}.name`)).replace('{d}', shortDate(form.purchase_date)), buy, t('ifin.buy'))}
        </section>
      )}
    </>
  )
}

// La ficha de un activo: datos, valor en libros por cuentas, la tabla del TIE (bonos), los pasos y sus acciones
function AssetCard({ a, company, canWrite, m, pct, op, setOp, confirming, setConfirming, busy, confirmBox, dividend, sale }) {
  const { t } = useI18n()
  const st = a.state
  const half = a.category === 'amortized_cost' ? a.events.find((e) => e.kind === 'interest') : null
  return (
    <section className="tarjeta ancho ficha-inversion">
      <h3><span className="codigo">{a.code}</span> {a.name}</h3>
      <p className="ayuda"><strong>{t(`ifin.cat.${a.category}.name`)}</strong> · {t(`ifin.instrument.${a.instrument}`)} · {t('ifin.accountWord')} {a.account_no}
        {a.status === 'sold' && <span className="etiqueta etiqueta-texto"> {t('ifin.sold').replace('{d}', shortDate(a.sold_date))}</span>}</p>
      <dl className="datos-inversion">
        <div><dt>{t('ifin.d.purchase')}</dt><dd>{shortDate(a.purchase_date)}</dd></div>
        {a.quantity && <div><dt>{t('ifin.d.quantity')}</dt><dd>{Number(a.quantity)}</dd></div>}
        <div><dt>{t('ifin.d.price')}</dt><dd>{m(a.price)}</dd></div>
        <div><dt>{t('ifin.d.costs')}</dt><dd>{m(a.costs)}{a.category === 'trading' && Number(a.costs) > 0 ? ` · ${t('ifin.d.costsToPl')}` : ''}</dd></div>
        <div><dt>{t('ifin.d.initial')}</dt><dd>{m(a.initial_value)}</dd></div>
        {a.nominal && <div><dt>{t('ifin.d.nominal')}</dt><dd>{m(a.nominal)} · {t('ifin.d.couponRate').replace('{p}', Number(a.coupon_rate))}</dd></div>}
        {a.maturity_date && <div><dt>{t('ifin.d.maturity')}</dt><dd>{shortDate(a.maturity_date)}</dd></div>}
        {a.effective_rate != null && <div><dt>{t('ifin.d.rate')}</dt><dd><strong>{pct(ratePct(a.effective_rate))} %</strong></dd></div>}
      </dl>

      <h4>{t('ifin.bookTitle')}</h4>
      <div className="tabla-ancha" tabIndex={0} role="region" aria-label={t('ifin.bookTitle')}>
        <table className="informe">
          <tbody>
            <tr><td>{t('ifin.book.gross').replace('{a}', a.account_no.slice(0, 3))}</td><td className="num">{m(st.gross)}</td></tr>
            {Number(st.accrued) !== 0 && <tr><td>{t('ifin.book.accrued')}</td><td className="num">{m(st.accrued)}</td></tr>}
            {Number(st.impairment) !== 0 && <tr><td>{t('ifin.book.impairment')}</td><td className="num">−{m(st.impairment)}</td></tr>}
            <tr className="total"><td>{t('ifin.book.carrying')}</td><td className="num">{m(st.carrying)}</td></tr>
          </tbody>
        </table>
      </div>

      {a.schedule && (
        <>
          <h4>{t('ifin.scheduleTitle')}</h4>
          <p className="ayuda">{t('ifin.scheduleHelp').replace('{p}', pct(ratePct(a.effective_rate))).replace('{c}', Number(a.coupon_rate))}</p>
          <div className="tabla-ancha" tabIndex={0} role="region" aria-label={t('ifin.scheduleTitle')}>
            <table className="informe tabla-tie">
              <thead><tr><th scope="col">{t('ifin.s.year')}</th><th scope="col" className="num">{t('ifin.s.opening')}</th><th scope="col" className="num">{t('ifin.s.interest')}</th>
                <th scope="col" className="num">{t('ifin.s.cash')}</th><th scope="col" className="num">{t('ifin.s.closing')}</th></tr></thead>
              <tbody>{a.schedule.map((r) => (
                <tr key={r.year}><td>{r.year} <small>({shortDate(r.start_date)} – {shortDate(r.end_date)})</small></td>
                  <td className="num">{m(r.opening)}</td><td className="num">{m(r.interest)}</td><td className="num">{m(r.cash)}</td><td className="num">{m(r.closing)}</td></tr>))}
                <tr className="total"><td>{t('ifin.s.total')}</td><td /><td className="num">{m(a.schedule.reduce((s, r) => s + Number(r.interest), 0))}</td>
                  <td className="num">{m(a.schedule.reduce((s, r) => s + Number(r.cash), 0))}</td><td /></tr>
              </tbody>
            </table>
          </div>
          <p className="ayuda">{half
            ? t('ifin.halfYearDone').replace('{m}', m(half.amount)).replace('{c}', m(half.accrued_change)).replace('{i}', m(half.gross_change)).replace('{n}', half.detail?.months ?? '')
            : t('ifin.whyMore')}</p>
        </>
      )}

      <h4>{t('ifin.eventsTitle')}</h4>
      <div className="tabla-ancha" tabIndex={0} role="region" aria-label={t('ifin.eventsTitle')}>
        <table className="informe">
          <thead><tr><th scope="col">{t('ifin.e.date')}</th><th scope="col">{t('ifin.e.kind')}</th><th scope="col" className="num">{t('ifin.e.amount')}</th>
            <th scope="col" className="num">{t('ifin.e.book')}</th><th scope="col" className="num">{t('ifin.e.pnl')}</th><th scope="col">{t('ifin.e.entry')}</th></tr></thead>
          <tbody>{a.events.map((e, i) => (
            <tr key={`${e.kind}${e.date}${i}`}>
              <td>{shortDate(e.date)}</td>
              <td>{t(`ifin.ev.${e.kind}`)}{e.kind === 'dividend' && e.detail?.pre_acquisition && <small className="articulo"><br />{t('ifin.ev.preAcquisition')}</small>}</td>
              <td className="num">{m(e.amount)}</td>
              <td className="num">{m(Number(e.gross_change) + Number(e.accrued_change) - Number(e.impairment_change))}</td>
              <td className="num">{Number(e.pnl) ? m(e.pnl) : '—'}</td>
              <td>{e.entry_no ? <Link className="enlace" to={companyPath(company.id, `asiento/${e.year}/${e.entry_no}`)}>{e.entry_no}</Link> : '—'}</td>
            </tr>))}</tbody>
        </table>
      </div>

      {canWrite && a.status === 'active' && (
        <div className="acciones-inversion">
          <div className="rejilla-tres">
            <label>{t('ifin.f.opDate')}<input type="date" value={op.date} onChange={(e) => setOp({ ...op, date: e.target.value })} /></label>
          </div>
          {a.instrument === 'equity' && (
            <fieldset className="grupo-accion">
              <legend>{t('ifin.dividendTitle')}</legend>
              <div className="rejilla-tres">
                <label>{t('ifin.f.dividend')}<input inputMode="decimal" value={op.amount} onChange={(e) => setOp({ ...op, amount: e.target.value })} /></label>
              </div>
              <label className="opcion"><input type="checkbox" checked={op.pre} onChange={(e) => setOp({ ...op, pre: e.target.checked })} /> {t('ifin.f.pre')}</label>
              <p className="ayuda">{t(op.pre ? 'ifin.dividendPreHelp' : 'ifin.dividendHelp')}</p>
              <p className="nota-fuente">ⓘ {t('ifin.dividendExemptNote')}</p>
              {confirming !== 'dividend'
                ? <button type="button" className="secundario" disabled={busy || !(Number(String(op.amount).replace(',', '.')) > 0)} onClick={() => setConfirming('dividend')}>{t('ifin.dividend')}</button>
                : confirmBox('dividend', t('ifin.confirmDividend').replace('{m}', m(Number(String(op.amount).replace(',', '.')))).replace('{d}', shortDate(op.date)), dividend, t('ifin.dividend'))}
            </fieldset>
          )}
          <fieldset className="grupo-accion">
            <legend>{t('ifin.saleTitle')}</legend>
            <div className="rejilla-tres">
              {a.quantity
                ? <label>{t('ifin.f.unitPrice')}<input inputMode="decimal" value={op.unit_price} onChange={(e) => setOp({ ...op, unit_price: e.target.value })} /></label>
                : <label>{t('ifin.f.price')}<input inputMode="decimal" value={op.price} onChange={(e) => setOp({ ...op, price: e.target.value })} /></label>}
              <label>{t('ifin.f.costs')}<input inputMode="decimal" value={op.costs} onChange={(e) => setOp({ ...op, costs: e.target.value })} /></label>
            </div>
            <p className="ayuda">{t('ifin.saleHelp')}</p>
            {confirming !== 'sale'
              ? <button type="button" className="secundario" disabled={busy || !(Number(String(a.quantity ? op.unit_price : op.price).replace(',', '.')) > 0)} onClick={() => setConfirming('sale')}>{t('ifin.sell')}</button>
              : confirmBox('sale', t('ifin.confirmSale').replace('{c}', a.code).replace('{d}', shortDate(op.date)), sale, t('ifin.sell'))}
          </fieldset>
        </div>
      )}
    </section>
  )
}

// Una fila del cierre: lo que pide (valor razonable o importe recuperable) y su efecto
function YearEndRow({ x, m, t, value, onChange, disabled }) {
  const carrying = Number(x.state.carrying)
  const gross = Number(x.state.gross)
  const n = (v) => Number(String(v ?? '').replace(',', '.'))
  let effect = null
  if (x.done) effect = <span className="insignia-estado estado-ok">✓ {t('ifin.done')}</span>
  else if (x.step === 'interest') effect = x.interest?.error ? <span className="aviso">⚠ {x.interest.error}</span>
    : <>{m(x.interest?.interest)}<br /><small>{t('ifin.interestSplit').replace('{c}', m(x.interest?.coupon)).replace('{i}', m(x.interest?.to_investment))}</small></>
  else if (x.step === 'fair_value' && n(value.unit_price) > 0) effect = m(Math.round(n(value.unit_price) * Number(x.quantity) * 100) / 100 - gross)
  else if (x.step === 'impairment' && String(value.recoverable ?? '') !== '') effect = n(value.recoverable) < carrying ? `−${m(carrying - n(value.recoverable))}` : t('ifin.noImpairment')
  return (
    <tr>
      <td><span className="codigo">{x.code}</span> <small>{t(`ifin.cat.${x.category}.name`)}</small></td>
      <td data-label={t('ifin.col.step')}>{t(`ifin.step.${x.step}`)}</td>
      <td className="num" data-label={t('ifin.col.carrying')}>{m(carrying)}</td>
      <td data-label={t('ifin.col.input')}>
        {!x.done && x.step === 'fair_value' && <label className="campo-mini">{t('ifin.f.unitPriceAt')}<input inputMode="decimal" disabled={disabled} value={value.unit_price ?? ''} onChange={(e) => onChange({ unit_price: e.target.value })} /></label>}
        {!x.done && x.step === 'impairment' && <label className="campo-mini">{t('ifin.f.recoverable')}<input inputMode="decimal" disabled={disabled} value={value.recoverable ?? ''} onChange={(e) => onChange({ recoverable: e.target.value })} /></label>}
        {!x.done && x.step === 'interest' && <small>{t('ifin.interestFormula').replace('{n}', x.interest?.months ?? '')}</small>}
      </td>
      <td className="num" data-label={t('ifin.col.effect')}>{effect}</td>
    </tr>
  )
}
