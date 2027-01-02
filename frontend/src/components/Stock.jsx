import { useCallback, useEffect, useMemo, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { useNotice } from '../notice'
import { companyPath } from '../router'
import { monthLabel, nameOf, quantity, unitMoney } from '../costs'
import { balanceSteps, lotsText, monthsFrom, stepPath, withTotal } from '../stock'
import ErrorBox from './ErrorBox'
import Link from './Link'
import Loading from './Loading'

// v0.81.0 · COSTES VII · ALMACÉN (ADR 0092): inventario permanente extracontable. El kárdex de cada material (con el
// saldo del mes en un gráfico pequeño), los vales y las devoluciones a un centro de coste, el recuento, el cierre de
// almacén del mes (asiento 31 / 611 con el cuadre visible) y la comparación de métodos (precio medio frente a FIFO).
// Todo se calcula en SQL (erp.stock_*, 0120); la pantalla solo pregunta y dibuja.
const TABS = ['kardex', 'vouchers', 'count', 'close', 'compare', 'materials']
const today = () => new Date().toISOString().slice(0, 10)

export default function Stock({ company, readOnly }) {
  const { t, language } = useI18n()
  const [ov, setOv] = useState(null)
  const [error, setError] = useState('')
  const [tab, setTab] = useState('kardex')
  const [chosenMaterial, setMaterial] = useState('')
  const [chosenYm, setYm] = useState(null)       // { year, month }
  const [reload, setReload] = useState(0)
  const canWrite = !readOnly && ['admin', 'accountant'].includes(company.my_role)
  const refresh = useCallback(() => setReload((x) => x + 1), [])

  useEffect(() => {
    let alive = true
    supabase.rpc('stock_overview', { p_company: company.id }).then(({ data, error: e }) => {
      if (!alive) return
      if (e) return setError(e.code === 'PGRST202' || e.code === '42883' ? 'dbMissing' : e.message)
      setOv(data ?? {})
    })
    return () => { alive = false }
  }, [company.id, reload])

  const months = useMemo(() => monthsFrom(ov?.settings?.start_date, ov?.last_move), [ov])

  if (error) return <section className="tarjeta ancho"><h2>{t('stock.title')}</h2>{error === 'dbMissing' ? <p>{t('stock.dbMissing')}</p> : <ErrorBox error={error} company={company} />}</section>
  if (!ov) return <Loading />
  if (!ov.settings) return <StockStart company={company} canWrite={canWrite} onDone={refresh} />

  // Por defecto: el primer material y el mes del último movimiento (o el primero del almacén)
  const material = chosenMaterial || ov.materials?.[0]?.code || ''
  const d0 = String(ov.last_move ?? ov.settings.start_date)
  const ym = chosenYm ?? { year: Number(d0.slice(0, 4)), month: Number(d0.slice(5, 7)) }
  const mat = (ov.materials ?? []).find((x) => x.code === material)
  const year = ym.year
  const method = ((ov.methods ?? []).filter((x) => x.year <= year).at(-1)?.method) ?? 'average'
  const common = { company, canWrite, material, mat, ov, year, month: ym.month, refresh, method }

  return (
    <>
      <section className="tarjeta ancho">
        <div className="escandallo-cabecera">
          <div>
            <h2>{t('stock.title')} · {monthLabel(ym.year, ym.month, language)}</h2>
            <p className="ayuda">{t('stock.intro')}</p>
            <p className="ayuda">{t('stock.settings').replace('{d}', shortDate(ov.settings.start_date)).replace('{m}', t(`stock.method.${method}`))}</p>
          </div>
          <div className="fila">
            {(ov.materials ?? []).length > 0 && (
              <label>{t('stock.material')}
                <select value={material} onChange={(e) => setMaterial(e.target.value)}>
                  {ov.materials.map((x) => <option key={x.code} value={x.code}>{nameOf(x, language)}</option>)}
                </select>
              </label>)}
            <label>{t('cost.month')}
              <select value={`${ym.year}-${ym.month}`} onChange={(e) => { const [y, m] = e.target.value.split('-'); setYm({ year: Number(y), month: Number(m) }) }}>
                {months.map((x) => <option key={`${x.year}-${x.month}`} value={`${x.year}-${x.month}`}>{monthLabel(x.year, x.month, language)}</option>)}
              </select>
            </label>
          </div>
        </div>
        {(ov.previous_balance ?? []).length > 0 && <p className="aviso" role="status">⚠ {previousText(ov.previous_balance, t, language, ov.settings.start_date)}</p>}
        <div className="pestanas" role="tablist" aria-label={t('stock.title')}>
          {TABS.map((k) => (
            <button key={k} type="button" role="tab" aria-selected={tab === k} className={tab === k ? 'activa' : ''} onClick={() => setTab(k)}>
              {t(`stock.tab.${k}`)}
            </button>))}
        </div>
      </section>
      {tab === 'materials' && <Materials {...common} />}
      {tab !== 'materials' && !mat && <section className="tarjeta ancho"><p>{t('stock.noMaterials')}</p></section>}
      {mat && tab === 'kardex' && <Kardex key={`${material}-${year}-${ym.month}-${ov.last_move}`} {...common} />}
      {mat && tab === 'vouchers' && <Vouchers key={`${material}-${ov.last_move}`} {...common} />}
      {mat && tab === 'count' && <Count key={`${material}-${ov.last_move}`} {...common} />}
      {tab === 'close' && <Close key={`${year}-${ym.month}-${reload}`} {...common} />}
      {mat && tab === 'compare' && <Compare key={`${material}-${year}-${ym.month}-${ov.last_move}`} {...common} />}
    </>
  )
}

// v1.21.11 · la 31 y la 32 ya tenían saldo antes del almacén: el kárdex empieza en cero y no lo conoce
const previousText = (rows, t, language, start) => t('stock.previousBalance').replace('{d}', shortDate(start))
  .replace('{list}', rows.map((x) => `${x.account}: ${money(x.balance, language)} €`).join(' · '))

function useRpc(fn, args, deps) {
  const [state, setState] = useState({ data: null, error: '' })
  useEffect(() => {
    let alive = true
    supabase.rpc(fn, args).then(({ data, error }) => { if (alive) setState({ data, error: error?.message ?? '' }) })
    return () => { alive = false }
  }, deps)   // eslint-disable-line react-hooks/exhaustive-deps
  return state
}

// Activar el almacén (si la empresa aún no lo lleva)
function StockStart({ company, canWrite, onDone }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [start, setStart] = useState(today().slice(0, 8) + '01')
  const [method, setMethod] = useState('average')
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  async function save() {
    setBusy(true)
    const { data, error } = await supabase.rpc('save_stock_settings', { p: { company_id: company.id, start_date: start, method, year: Number(start.slice(0, 4)) } })
    setBusy(false); setConfirming(false)
    if (error) return notice.error(error, { company })
    notice.success({ title: t('stock.startedTitle'), lines: [t('stock.startedHelp'), ...((data?.previous_balance ?? []).length ? [previousText(data.previous_balance, t, language, start)] : [])] })
    onDone()
  }
  return (
    <section className="tarjeta ancho">
      <h2>{t('stock.title')}</h2>
      <p className="ayuda">{t('stock.intro')}</p>
      <p>{t('stock.notActive')}</p>
      {canWrite && (
        <>
          <div className="fila">
            <label>{t('stock.startDate')}<input type="date" value={start} onChange={(e) => setStart(e.target.value)} /></label>
            <label>{t('stock.methodLabel')}
              <select value={method} onChange={(e) => setMethod(e.target.value)}>
                <option value="average">{t('stock.method.average')}</option>
                <option value="fifo">{t('stock.method.fifo')}</option>
              </select>
            </label>
          </div>
          <p className="ayuda">{t('stock.methodHelp')}</p>
          {!confirming && <button type="button" onClick={() => setConfirming(true)}>{t('stock.start')}</button>}
          {confirming && (
            <div className="anular">
              <p>{t('stock.confirmStart').replace('{d}', shortDate(start)).replace('{m}', t(`stock.method.${method}`))}</p>
              <div className="fila">
                <button type="button" className="secundario" onClick={() => setConfirming(false)}>{t('cancel')}</button>
                <button type="button" disabled={busy} onClick={save}>{t('stock.start')}</button>
              </div>
            </div>)}
        </>)}
    </section>
  )
}

const KIND_ICON = { purchase: '＋', issue: '−', return: '↩', count: '⚖', method_change: '⇄', vendor_return: '↪', price: '％' }

// El nombre de un movimiento: «Compra», «Vale al centro 02», «Devolución del centro 02», «Recuento: 255 kg (−5 kg)»
function moveLabel(x, t, language, unit) {
  if (x.kind === 'issue' && x.order) return t('stock.issueOrder').replace('{o}', x.order).replace('{c}', x.center)   // v0.82.0
  if (x.kind === 'issue') return t('stock.mv.issue').replace('{c}', x.center)
  if (x.kind === 'return') return t('stock.mv.return').replace('{c}', x.center)
  if (x.kind === 'method_change') return t('stock.mv.method_change').replace('{m}', t(`stock.method.${x.method}`))   // v0.98.0
  if (x.kind === 'vendor_return' || x.kind === 'price') {   // v1.21.11 · abonos del proveedor (ADR 0142)
    return t(`stock.mv.${x.kind}`).replace('{i}', x.credit_of_ext ?? x.invoice_ext ?? '')
  }
  if (x.kind === 'count') {
    return t('stock.mv.count').replace('{q}', quantity(x.qty_input, language)).replace('{u}', unit)
      .replace('{d}', `${Number(x.qty) > 0 ? '+' : ''}${quantity(x.qty, language)}`)
  }
  return x.invoice_ext ? t('stock.mv.purchaseInv').replace('{i}', x.invoice_ext) : t('stock.mv.purchase')
}

function Kardex({ company, material, mat, year, month, method }) {
  const { t, language } = useI18n()
  const { data, error } = useRpc('stock_kardex', { p_company: company.id, p_material: material, p_year: year, p_month: month }, [company.id, material, year, month])
  if (error) return <section className="tarjeta ancho"><ErrorBox error={error} company={company} /></section>
  if (!data) return <Loading />
  const m = (v) => money(v, language)
  const tot = data.totals ?? {}
  const last = new Date(year, month, 0).getDate()
  const pts = balanceSteps(data.moves, tot.opening_qty, last)
  const W = 640
  const H = 110
  const sp = stepPath(pts, last, W, H, 8)
  const unit = t(`stock.unit.${mat.unit}`)
  const fifo = data.method === 'fifo'
  return (
    <section className="tarjeta ancho">
      <h2>{t('stock.kardexTitle').replace('{m}', nameOf(mat, language))}</h2>
      <p className="ayuda">{t('stock.kardexIntro')}</p>
      <figure className="grafico-saldo" aria-label={t('stock.chartLabel').replace('{u}', unit)}>
        <div className="grafico-saldo-caja">
          <svg viewBox={`0 0 ${W} ${H}`} role="img" preserveAspectRatio="none">
            <title>{t('stock.chartLabel').replace('{u}', unit)}</title>
            <line x1={8} x2={W - 8} y1={H - 8} y2={H - 8} className="eje" />
            <path d={sp.d} className="linea-saldo" fill="none" />
          </svg>
          {/* las etiquetas, en HTML: el SVG se estira a lo ancho y deformaría el texto */}
          {pts.slice(1, -1).map((p, i) => (
            <span key={i} className="etiqueta-saldo" style={{ left: `${(sp.x(p.day) / W) * 100}%`, top: `${(sp.y(p.qty) / H) * 100}%` }}>
              {quantity(p.qty, language)}</span>))}
          {[1, 10, 20, last].map((d) => <span key={d} className="eje-dia" style={{ left: `${(sp.x(d) / W) * 100}%` }}>{d}</span>)}
        </div>
        <figcaption className="ayuda">{t('stock.chartHelp').replace('{u}', unit).replace('{q}', quantity(tot.closing_qty, language))}</figcaption>
      </figure>
      <div className="tabla-ancha">
        <table className="tabla-costes tabla-kardex">
          <thead><tr>
            <th>{t('stock.col.date')}</th><th>{t('stock.col.move')}</th><th className="num">{unit}</th>
            <th className="num">{t('stock.col.price')}</th><th className="num">{t('stock.col.amount')}</th>
            <th className="num">{t('stock.col.balanceQty').replace('{u}', unit)}</th><th className="num">{t('stock.col.balanceValue')}</th>
            <th className="num">{fifo ? t('stock.col.lots') : t('stock.col.avg')}</th>
          </tr></thead>
          <tbody>
            <tr className="fila-inicial"><td colSpan={5}>{t('stock.opening')}</td>
              <td className="num">{quantity(tot.opening_qty, language)}</td><td className="num">{m(tot.opening_value)}</td><td /></tr>
            {(data.moves ?? []).map((x) => (
              <tr key={x.id ?? x.date} className={`mov-${x.kind}`}>
                <td>{shortDate(x.date)}</td>
                <td><span aria-hidden="true">{KIND_ICON[x.kind]} </span>{moveLabel({ method: data.method, ...x }, t, language, unit)}{x.note ? <small className="ayuda"> · {x.note}</small> : null}
                  {Number(x.spent ?? 0) !== 0 && <small className="ayuda"> · {t('stock.spentPart').replace('{a}', m(x.spent))}</small>}</td>
                <td className="num">{Number(x.qty) > 0 ? '+' : ''}{quantity(x.qty, language)}</td>
                <td className="num">{x.unit_cost != null ? unitMoney(x.unit_cost, language, 6) : ''}</td>
                <td className="num">{m(x.amount)}</td>
                <td className="num">{quantity(x.balance_qty, language)}</td>
                <td className="num">{m(x.balance_value)}</td>
                <td className="num">{fifo ? lotsText(x.lots, (q) => quantity(q, language), (c) => unitMoney(c, language, 6)) : unitMoney(x.avg_cost, language, 6)}</td>
              </tr>))}
          </tbody>
        </table>
      </div>
      <dl className="cifras-comprobacion totales-costes">
        <div><dt>{t('stock.tot.purchases')}</dt><dd>{m(tot.purchases)} €</dd></div>
        <div><dt>{t('stock.tot.consumption')}</dt><dd>{m(tot.consumption)} €</dd></div>
        {Number(tot.spent ?? 0) !== 0 && <div><dt>{t('stock.tot.spent')}</dt><dd>{m(-tot.spent)} €</dd></div>}
        <div><dt>{t('stock.tot.differences')}</dt><dd>{m(tot.differences)} €</dd></div>
        <div className="destacado"><dt>{t('stock.tot.closing')}</dt><dd>{m(tot.closing_value)} €</dd></div>
      </dl>
      <p className="nota-fuente">ⓘ {t(`stock.lesson.${method}`)}</p>
      <p className="nota-fuente">ⓘ {t('stock.permanent')}</p>
    </section>
  )
}

// Vales (salida a un centro) y devoluciones (vuelven al coste con el que salieron), con diálogo de confirmación
function Vouchers({ company, canWrite, material, mat, ov, refresh }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const last = String(ov.last_move ?? ov.settings.start_date)
  const [kind, setKind] = useState('issue')
  const [date, setDate] = useState(last)
  const [qty, setQty] = useState('')
  const [center, setCenter] = useState(ov.centers?.[0]?.code ?? '')
  const [ret, setRet] = useState('')
  const [order, setOrder] = useState('')   // v0.82.0 · el pedido del vale (costes por pedidos)
  const [note, setNote] = useState('')
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  const y = Number(date.slice(0, 4))
  const mo = Number(date.slice(5, 7))
  const { data: k } = useRpc('stock_kardex', { p_company: company.id, p_material: material, p_year: y, p_month: mo }, [company.id, material, y, mo])
  const issues = (k?.moves ?? []).filter((x) => x.kind === 'issue' && Number(x.returnable) > 0)
  const unit = t(`stock.unit.${mat.unit}`)
  const q = Number(String(qty).replace(',', '.'))
  const over = kind === 'issue' && q > Number(mat.balance_qty)
  const valid = q > 0 && date && (kind === 'issue' ? center : ret)

  async function save() {
    setBusy(true)
    const p = { company_id: company.id, material, kind, date, qty: q, note }
    if (kind === 'issue') { p.center = center; if (order) p.order = order } else p.return_of = ret
    const { data, error } = await supabase.rpc('stock_post_move', { p })
    setBusy(false); setConfirming(false)
    if (error) return notice.error(error, { company })
    notice.success({ title: t(kind === 'issue' ? 'stock.issuedTitle' : 'stock.returnedTitle'),
      lines: [t('stock.movedLine').replace('{q}', quantity(q, language)).replace('{u}', unit).replace('{a}', money(data.amount, language))
        .replace('{p}', unitMoney(data.unit_cost, language, 6)),
        t('stock.balanceLine').replace('{q}', quantity(data.balance_qty, language)).replace('{u}', unit).replace('{a}', money(data.balance_value, language))] })
    setQty(''); setNote(''); setRet('')
    refresh()
  }

  return (
    <section className="tarjeta ancho">
      <h2>{t('stock.vouchersTitle')}</h2>
      <p className="ayuda">{t('stock.vouchersIntro')}</p>
      <p>{t('stock.available').replace('{q}', quantity(mat.balance_qty, language)).replace('{u}', unit).replace('{m}', nameOf(mat, language))}</p>
      {!canWrite ? <p className="ayuda">{t('stock.readOnly')}</p> : (
        <>
          <div className="pestanas" role="radiogroup" aria-label={t('stock.vouchersTitle')}>
            {['issue', 'return'].map((x) => (
              <button key={x} type="button" role="radio" aria-checked={kind === x} className={kind === x ? 'activa' : ''} onClick={() => setKind(x)}>{t(`stock.kind.${x}`)}</button>))}
          </div>
          <div className="fila formulario-almacen">
            <label>{t('stock.col.date')}<input type="date" value={date} min={last} onChange={(e) => setDate(e.target.value)} /></label>
            <label>{t('stock.qty').replace('{u}', unit)}<input inputMode="decimal" value={qty} onChange={(e) => setQty(e.target.value)} /></label>
            {kind === 'issue' ? (
              <label>{t('stock.center')}
                <select value={center} onChange={(e) => setCenter(e.target.value)}>
                  {(ov.centers ?? []).map((c) => <option key={c.code} value={c.code}>{c.code} · {nameOf(c, language)}</option>)}
                </select>
              </label>
            ) : (
              <label>{t('stock.returnOf')}
                <select value={ret} onChange={(e) => setRet(e.target.value)}>
                  <option value="">—</option>
                  {issues.map((x) => <option key={x.id} value={x.id}>{t('stock.issueOption').replace('{d}', shortDate(x.date)).replace('{c}', x.center)
                    .replace('{q}', quantity(x.qty_input, language)).replace('{r}', quantity(x.returnable, language)).replace(/\{u\}/g, unit)}</option>)}
                </select>
              </label>)}
            {kind === 'issue' && (ov.orders ?? []).length > 0 && (
              <label>{t('stock.order')}
                <select value={order} onChange={(e) => { setOrder(e.target.value); const o = ov.orders.find((x) => x.code === e.target.value); if (o?.center) setCenter(o.center) }}>
                  <option value="">{t('stock.noOrder')}</option>
                  {ov.orders.map((o) => <option key={o.code} value={o.code}>{o.code} · {nameOf({ name: o.description, name_en: o.description_en }, language)}</option>)}
                </select>
              </label>)}
            <label className="ancho">{t('stock.note')}<input value={note} maxLength={200} onChange={(e) => setNote(e.target.value)} /></label>
          </div>
          {kind === 'issue' && (ov.orders ?? []).length > 0 && <p className="ayuda">{t('stock.orderHelp')}</p>}
          {over && <p className="aviso">⚠ {t('stock.overWarn').replace('{q}', quantity(mat.balance_qty, language)).replace('{u}', unit)}</p>}
          {kind === 'return' && <p className="ayuda">{t('stock.returnHelp')}</p>}
          {!confirming && <button type="button" disabled={!valid || busy} onClick={() => setConfirming(true)}>{t(kind === 'issue' ? 'stock.postIssue' : 'stock.postReturn')}</button>}
          {confirming && (
            <div className="anular">
              <p>{t(kind === 'issue' ? 'stock.confirmIssue' : 'stock.confirmReturn').replace('{q}', quantity(q, language)).replace('{u}', unit)
                .replace('{m}', nameOf(mat, language)).replace('{c}', center).replace('{d}', shortDate(date))}</p>
              <div className="fila">
                <button type="button" className="secundario" onClick={() => setConfirming(false)}>{t('cancel')}</button>
                <button type="button" disabled={busy} onClick={save}>{t(kind === 'issue' ? 'stock.postIssue' : 'stock.postReturn')}</button>
              </div>
            </div>)}
        </>)}
    </section>
  )
}

// Recuento: lo contado sustituye a lo teórico; la diferencia es un gasto del periodo (o un ingreso, si sobra)
function Count({ company, canWrite, material, mat, ov, refresh }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const last = String(ov.last_move ?? ov.settings.start_date)
  const [date, setDate] = useState(last)
  const [counted, setCounted] = useState('')
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  const unit = t(`stock.unit.${mat.unit}`)
  const c = Number(String(counted).replace(',', '.'))
  const theo = Number(mat.balance_qty)
  const diff = counted === '' ? null : Math.round((c - theo) * 1000) / 1000
  const est = diff == null || mat.avg_cost == null ? null : Math.round(Math.abs(diff) * Number(mat.avg_cost) * 100) / 100

  async function save() {
    setBusy(true)
    const { data, error } = await supabase.rpc('stock_count', { p: { company_id: company.id, material, date, counted: c } })
    setBusy(false); setConfirming(false)
    if (error) return notice.error(error, { company })
    notice.success({ title: t('stock.countedTitle'),
      lines: [t('stock.countedLine').replace('{t}', quantity(data.theoretical, language)).replace('{c}', quantity(data.counted, language)).replace(/\{u\}/g, unit),
        Number(data.difference) === 0 ? t('stock.countedOk') : t(Number(data.expense) > 0 ? 'stock.countedLoss' : 'stock.countedGain')
          .replace('{a}', money(Math.abs(data.expense), language))] })
    setCounted('')
    refresh()
  }

  return (
    <section className="tarjeta ancho">
      <h2>{t('stock.countTitle')}</h2>
      <p className="ayuda">{t('stock.countIntro').replace('{q}', quantity(theo, language)).replace(/\{u\}/g, unit)}</p>
      <dl className="cifras-comprobacion totales-costes">
        <div><dt>{t('stock.theoretical')}</dt><dd>{quantity(theo, language)} {unit}</dd></div>
        <div><dt>{t('stock.counted')}</dt><dd>{counted === '' ? '—' : `${quantity(c, language)} ${unit}`}</dd></div>
        <div className="destacado"><dt>{t('stock.difference')}</dt><dd>{diff == null ? '—' : `${diff > 0 ? '+' : ''}${quantity(diff, language)} ${unit}`}</dd></div>
        <div><dt>{t('stock.diffValue')}</dt><dd>{est == null ? '—' : `${money(est, language)} €`}</dd></div>
      </dl>
      <p className="nota-fuente">ⓘ {t('stock.countRule')}</p>
      {canWrite && (
        <>
          <div className="fila formulario-almacen">
            <label>{t('stock.col.date')}<input type="date" value={date} min={last} onChange={(e) => setDate(e.target.value)} /></label>
            <label>{t('stock.countedQty').replace('{u}', unit)}<input inputMode="decimal" value={counted} onChange={(e) => setCounted(e.target.value)} /></label>
          </div>
          {!confirming && <button type="button" disabled={counted === '' || !(c >= 0) || busy} onClick={() => setConfirming(true)}>{t('stock.postCount')}</button>}
          {confirming && (
            <div className="anular">
              <p>{t('stock.confirmCount').replace('{c}', quantity(c, language)).replace('{t}', quantity(theo, language)).replace(/\{u\}/g, unit).replace('{d}', shortDate(date))}</p>
              <div className="fila">
                <button type="button" className="secundario" onClick={() => setConfirming(false)}>{t('cancel')}</button>
                <button type="button" disabled={busy} onClick={save}>{t('stock.postCount')}</button>
              </div>
            </div>)}
        </>)}
    </section>
  )
}

// El cierre de almacén del mes: el saldo del kárdex contra la variación de existencias, con el cuadre
function Close({ company, canWrite, year, month, refresh }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const { data: s, error } = useRpc('stock_month', { p_company: company.id, p_year: year, p_month: month }, [company.id, year, month])
  const [confirming, setConfirming] = useState(null)
  const [busy, setBusy] = useState(false)
  if (error) return <section className="tarjeta ancho"><ErrorBox error={error} company={company} /></section>
  if (!s) return <Loading />
  const m = (v) => money(v, language)
  const when = monthLabel(year, month, language)
  const ok = s.check?.balanced

  async function run(fn) {
    setBusy(true)
    const { data: r, error: e } = await supabase.rpc(fn, { p_company: company.id, p_year: year, p_month: month })
    setBusy(false); setConfirming(null)
    if (e) return notice.error(e, { company })
    if (fn === 'stock_close_month') {
      notice.success({ title: t('stock.closedTitle').replace('{m}', when),
        lines: [r.entry_no ? t('stock.closedEntry').replace('{n}', r.entry_no).replace('{a}', m(Math.abs(r.variation))) : t('stock.closedNoEntry'), t('stock.closedHelp')] })
    } else {
      notice.success({ title: t('stock.reopenedTitle').replace('{m}', when), lines: [r.entry_no ? t('stock.reopenedEntry').replace('{n}', r.entry_no) : ''].filter(Boolean) })
    }
    refresh()
  }

  return (
    <section className="tarjeta ancho">
      <div className="escandallo-cabecera">
        <div>
          <h2>{t('stock.closeTitle').replace('{m}', when)}</h2>
          <p className="ayuda">{t('stock.closeIntro')}</p>
        </div>
        <span className={`insignia estado-mes ${s.status === 'closed' ? 'closed' : 'draft'}`}>{t(`stock.status.${s.status}`)}</span>
      </div>
      {!s.active ? <p>{t('stock.beforeStart').replace('{d}', shortDate(s.start_date))}</p> : (
        <>
          <div className="tabla-ancha">
            <table className="tabla-costes">
              <thead><tr><th>{t('stock.col.account')}</th><th className="num">{t('stock.col.opening')}</th>
                <th className="num">{t('stock.col.closing')}</th><th className="num">{t('stock.col.variation')}</th><th>{t('stock.col.entry')}</th></tr></thead>
              <tbody>
                {(s.accounts ?? []).map((a) => (
                  <tr key={a.stock_account}>
                    <td><span className="codigo">{a.stock_account}</span> {t(`stock.acc.${a.stock_account.slice(0, 2)}`)}</td>
                    <td className="num">{m(a.opening)}</td><td className="num">{m(a.closing)}</td><td className="num">{m(a.variation)}</td>
                    <td>{Number(a.variation) === 0 ? '—' : Number(a.variation) > 0
                      ? `${a.stock_account} D / ${a.variation_account} H ${m(a.variation)}`
                      : `${a.variation_account} D / ${a.stock_account} H ${m(-a.variation)}`}</td>
                  </tr>))}
              </tbody>
            </table>
          </div>
          <h3>{t('stock.checkTitle')}</h3>
          <table className="tabla-costes tabla-cuadre">
            <tbody>
              <tr><td>{t('stock.ck.purchases')}</td><td className="num">{m(s.purchases_financial)}</td></tr>
              <tr><td>− {t('stock.ck.variation')}</td><td className="num">{m(s.variation)}</td></tr>
              <tr className="total"><td>= {t('stock.ck.consumed')}</td><td className="num">{m(s.check?.left)}</td></tr>
              <tr><td>{t('stock.ck.vouchers')}</td><td className="num">{m(s.consumption)}</td></tr>
              <tr><td>+ {t('stock.ck.differences')}</td><td className="num">{m(s.differences)}</td></tr>
              {Number(s.spent_credits ?? 0) !== 0 && <tr><td>− {t('stock.ck.spent')}</td><td className="num">{m(s.spent_credits)}</td></tr>}
              <tr className="total"><td>= {t('stock.ck.kardex')}</td><td className="num">{m(s.check?.right)}</td></tr>
            </tbody>
          </table>
          {((s.purchases_check ?? []).length > 1 || (s.purchases_check ?? []).some((x) => Number(x.difference) !== 0)) && (
            <div className="tabla-ancha">
              <p className="ayuda">{t('stock.byAccount')}</p>
              <table className="tabla-costes">
                <thead><tr><th>{t('stock.col.account')}</th><th className="num">{t('stock.col.financial')}</th><th className="num">{t('stock.col.inKardex')}</th><th className="num">{t('stock.col.difference')}</th></tr></thead>
                <tbody>{s.purchases_check.map((x) => (
                  <tr key={x.account}><td><span className="codigo">{x.account}</span></td><td className="num">{m(x.financial)}</td><td className="num">{m(x.kardex)}</td>
                    <td className="num">{m(x.difference)} {Number(x.difference) === 0 ? '✓' : '✕'}</td></tr>))}</tbody>
              </table>
            </div>)}
          <p className={`cuadre ${ok ? 'ok' : 'descuadre'}`} role="status">
            {ok ? <>✓ {t('stock.checkOk').replace('{a}', m(s.check?.left))}</> : <>✕ {Number(s.check?.difference) === 0 ? t('stock.checkOffAccounts') : t('stock.checkOff').replace('{a}', m(s.check?.difference))}</>}
          </p>
          {(s.centers ?? []).length > 0 && (
            <p className="nota-fuente">ⓘ {t('stock.toCosts').replace('{list}', s.centers.map((c) => `${c.center} ${m(c.amount)} €`).join(' · '))}</p>)}
          <p className="nota-fuente">ⓘ {t('stock.diffRule')}</p>
          {s.status === 'closed' && s.entry && (
            <p className="exito">✓ {t('stock.closedWith')}{' '}
              <Link to={companyPath(company.id, `asiento/${year}/${s.entry.entry_no}`)} className="enlace">{t('cost.entryNo').replace('{n}', s.entry.entry_no)}</Link></p>)}
          <div className="fila">
            {canWrite && s.status !== 'closed' && confirming !== 'close' && (
              <button type="button" disabled={!ok || !s.previous_closed || busy} onClick={() => setConfirming('close')}>🔒 {t('stock.close')}</button>)}
            {canWrite && s.status === 'closed' && confirming !== 'reopen' && (
              <button type="button" className="secundario" disabled={busy} onClick={() => setConfirming('reopen')}>↩ {t('stock.reopen')}</button>)}
          </div>
          {canWrite && s.status !== 'closed' && !s.previous_closed && <p className="ayuda">{t('stock.previousFirst')}</p>}
          {confirming && (
            <div className="anular">
              <p>{t(confirming === 'close' ? 'stock.confirmClose' : 'stock.confirmReopen').replace('{m}', when)}</p>
              <div className="fila">
                <button type="button" className="secundario" onClick={() => setConfirming(null)}>{t('cancel')}</button>
                <button type="button" disabled={busy} onClick={() => run(confirming === 'close' ? 'stock_close_month' : 'stock_reopen_month')}>
                  {confirming === 'close' ? `🔒 ${t('stock.close')}` : `↩ ${t('stock.reopen')}`}
                </button>
              </div>
            </div>)}
        </>)}
    </section>
  )
}

// Precio medio o FIFO: el mismo mes con los dos métodos (no guarda nada)
function Compare({ company, material, mat, year, month, method }) {
  const { t, language } = useI18n()
  const { data, error } = useRpc('stock_compare_methods', { p_company: company.id, p_material: material, p_year: year, p_month: month }, [company.id, material, year, month])
  if (error) return <section className="tarjeta ancho"><ErrorBox error={error} company={company} /></section>
  if (!data) return <Loading />
  const m = (v) => money(v, language)
  const a = withTotal(data.average)
  const f = withTotal(data.fifo)
  const unit = t(`stock.unit.${mat.unit}`)
  const row = (key, va, vf) => (
    <tr key={key} className={key === 'total' ? 'total' : ''}>
      <td>{t(`stock.cmp.${key}`)}</td><td className="num">{m(va)}</td><td className="num">{m(vf)}</td>
      <td className="num">{m(Number(va) - Number(vf))}{key === 'total' && Number(va) === Number(vf) ? ' ✓' : ''}</td>
    </tr>)
  const open = (x) => (x.state ?? []).filter((l) => Number(l.qty) > 0)
  return (
    <>
      <section className="tarjeta ancho">
        <h2>{t('stock.compareTitle')}</h2>
        <p className="ayuda">{t('stock.compareIntro').replace('{m}', nameOf(mat, language)).replace('{x}', t(`stock.method.${method}`))}</p>
        <div className="tabla-ancha">
          <table className="tabla-costes">
            <thead><tr><th /><th className="num">{t('stock.method.average')}{method === 'average' ? ' ★' : ''}</th>
              <th className="num">{t('stock.method.fifo')}{method === 'fifo' ? ' ★' : ''}</th><th className="num">{t('stock.col.difference')}</th></tr></thead>
            <tbody>
              {Number(a.opening_value) + Number(f.opening_value) !== 0 && row('opening', a.opening_value, f.opening_value)}
              {row('consumption', a.consumption, f.consumption)}
              {Number(a.spent ?? 0) + Number(f.spent ?? 0) !== 0 && row('spent', -a.spent, -f.spent)}
              {row('differences', a.differences, f.differences)}
              {row('closing', a.closing_value, f.closing_value)}
              {row('total', a.total, f.total)}
            </tbody>
          </table>
        </div>
        <p className="leccion">💡 {t('stock.lessonCompare').replace('{c}', m(Math.abs(data.difference?.consumption)))
          .replace('{s}', m(Math.abs(data.difference?.closing_value))).replace('{p}', m(a.total))
          .replace('{more}', t(Number(data.difference?.consumption) >= 0 ? 'stock.dearer' : 'stock.cheaper'))
          .replace('{less}', t(Number(data.difference?.closing_value) <= 0 ? 'stock.cheaper' : 'stock.dearer'))}</p>
        <p className="ayuda">{t('stock.compareNote')}</p>
      </section>
      <section className="tarjeta ancho">
        <h2>{t('stock.fifoTitle')}</h2>
        <div className="tabla-ancha">
          <table className="tabla-costes">
            <thead><tr><th>{t('stock.col.date')}</th><th>{t('stock.col.move')}</th><th>{t('stock.col.from')}</th>
              <th className="num">{t('stock.col.amount')}</th><th>{t('stock.col.left')}</th></tr></thead>
            <tbody>
              {(data.moves_fifo ?? []).map((x) => (
                <tr key={x.id}>
                  <td>{shortDate(x.date)}</td>
                  <td>{moveLabel({ method: data.method, ...x }, t, language, unit)} · {quantity(Math.abs(x.qty), language)} {unit}</td>
                  <td>{x.kind === 'purchase' ? t('stock.newLot') : x.kind === 'return' ? t('stock.backTo').replace('{l}', lotsText(x.lots, (q) => quantity(q, language), (c) => unitMoney(c, language, 6)))
                    : lotsText(x.lots, (q) => quantity(q, language), (c) => unitMoney(c, language, 6)) || '—'}</td>
                  <td className="num">{m(x.amount)}</td>
                  <td>{lotsText(open(x), (q) => quantity(q, language), (c) => unitMoney(c, language, 6))}</td>
                </tr>))}
            </tbody>
          </table>
        </div>
      </section>
    </>
  )
}

// Los materiales del almacén (con su saldo) y el alta de uno nuevo
function Materials({ company, canWrite, ov, refresh }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [form, setForm] = useState({ code: '', name: '', unit: 'kg', group: '31' })
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  const m = (v) => money(v, language)
  const valid = /^[0-9A-Za-z]{1,10}$/.test(form.code) && form.name.trim()
  async function save() {
    setBusy(true)
    const { error } = await supabase.rpc('save_material', { p: { company_id: company.id, code: form.code, name: form.name, unit: form.unit,
      stock_account: `${form.group}0`, purchase_account: form.group === '31' ? '601' : '602' } })
    setBusy(false); setConfirming(false)
    if (error) return notice.error(error, { company })
    notice.success({ title: t('stock.materialSaved').replace('{m}', form.name), lines: [t('stock.materialSavedHelp')] })
    setForm({ code: '', name: '', unit: 'kg', group: '31' })
    refresh()
  }
  return (
    <section className="tarjeta ancho">
      <h2>{t('stock.materialsTitle')}</h2>
      <p className="ayuda">{t('stock.materialsIntro')}</p>
      <div className="tabla-ancha">
        <table className="tabla-costes">
          <thead><tr><th>{t('stock.col.code')}</th><th>{t('stock.col.material')}</th><th>{t('stock.col.unit')}</th>
            <th>{t('stock.col.accounts')}</th><th className="num">{t('stock.col.stockQty')}</th><th className="num">{t('stock.col.balanceValue')}</th>
            <th className="num">{t('stock.col.avg')}</th></tr></thead>
          <tbody>
            {(ov.materials ?? []).map((x) => (
              <tr key={x.code}>
                <td className="codigo">{x.code}</td><td>{nameOf(x, language)}</td><td>{t(`stock.unit.${x.unit}`)}</td>
                <td>{x.stock_account} · {x.purchase_account}</td>
                <td className="num">{quantity(x.balance_qty, language)}</td><td className="num">{m(x.balance_value)}</td>
                <td className="num">{x.avg_cost != null ? unitMoney(x.avg_cost, language, 6) : '—'}</td>
              </tr>))}
          </tbody>
        </table>
      </div>
      <p className="nota-fuente">ⓘ {t('stock.purchasesFromInvoices')}</p>
      {canWrite && (
        <>
          <h3>{t('stock.newMaterial')}</h3>
          <div className="fila formulario-almacen">
            <label>{t('stock.col.code')}<input value={form.code} maxLength={10} onChange={(e) => setForm({ ...form, code: e.target.value.toUpperCase() })} /></label>
            <label className="ancho">{t('stock.col.material')}<input value={form.name} maxLength={80} onChange={(e) => setForm({ ...form, name: e.target.value })} /></label>
            <label>{t('stock.col.unit')}
              <select value={form.unit} onChange={(e) => setForm({ ...form, unit: e.target.value })}>
                {['kg', 'l', 'unit'].map((u) => <option key={u} value={u}>{t(`stock.unit.${u}`)}</option>)}
              </select>
            </label>
            <label>{t('stock.col.accounts')}
              <select value={form.group} onChange={(e) => setForm({ ...form, group: e.target.value })}>
                <option value="31">310 · 601 · {t('stock.acc.31')}</option>
                <option value="32">320 · 602 · {t('stock.acc.32')}</option>
              </select>
            </label>
          </div>
          {!confirming && <button type="button" disabled={!valid || busy} onClick={() => setConfirming(true)}>{t('stock.saveMaterial')}</button>}
          {confirming && (
            <div className="anular">
              <p>{t('stock.confirmMaterial').replace('{c}', form.code).replace('{m}', form.name)}</p>
              <div className="fila">
                <button type="button" className="secundario" onClick={() => setConfirming(false)}>{t('cancel')}</button>
                <button type="button" disabled={busy} onClick={save}>{t('stock.saveMaterial')}</button>
              </div>
            </div>)}
        </>)}
    </section>
  )
}
