import { useCallback, useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { useNotice } from '../notice'
import { companyPath } from '../router'
import { monthLabel, quantity, unitMoney } from '../costs'
import { listTotals, overheadBars, overheadRate, percent, statusClass } from '../orders'
import ErrorBox from './ErrorBox'
import Link from './Link'
import Loading from './Loading'
import Waterfall from './Waterfall'

// v0.82.0 · COSTES VIII · PEDIDOS (ADR 0093): costes por pedidos. La lista de pedidos con su margen, la hoja de costes
// de cada pedido (imprimible y con «Explicar»), el cierre de los indirectos del mes (subactividad, resto y la cascada)
// y la pantalla «¿Procesos o pedidos?». Todo se calcula en SQL (erp.order_*, 0121); la pantalla solo pregunta y dibuja.
const TABS = ['list', 'sheet', 'close', 'rate', 'compare']
const CONCEPTS = ['labour', 'overhead_fixed', 'overhead_variable', 'admin']
const num = (v) => Number(String(v ?? '').replace(',', '.'))

export default function Orders({ company, readOnly }) {
  const { t } = useI18n()
  const [ov, setOv] = useState(null)
  const [error, setError] = useState('')
  const [tab, setTab] = useState('list')
  const [chosen, setChosen] = useState('')
  const [reload, setReload] = useState(0)
  const canWrite = !readOnly && ['admin', 'accountant'].includes(company.my_role)
  const refresh = useCallback(() => setReload((x) => x + 1), [])

  useEffect(() => {
    let alive = true
    supabase.rpc('orders_overview', { p_company: company.id }).then(({ data, error: e }) => {
      if (!alive) return
      if (e) return setError(e.code === 'PGRST202' || e.code === '42883' ? 'dbMissing' : e.message)
      setOv(data ?? {})
    })
    return () => { alive = false }
  }, [company.id, reload])

  if (error) return <section className="tarjeta ancho"><h2>{t('ord.title')}</h2>{error === 'dbMissing' ? <p>{t('ord.dbMissing')}</p> : <ErrorBox error={error} company={company} />}</section>
  if (!ov) return <Loading />
  const orders = ov.orders ?? []
  const code = chosen || orders[0]?.code || ''
  const open = (c) => { setChosen(c); setTab('sheet') }
  const common = { company, canWrite, ov, refresh }

  return (
    <>
      <section className="tarjeta ancho no-imprimir">
        <h2>{t('ord.title')}</h2>
        <p className="ayuda">{t('ord.intro')}</p>
        <div className="pestanas" role="tablist" aria-label={t('ord.title')}>
          {TABS.map((k) => (
            <button key={k} type="button" role="tab" aria-selected={tab === k} className={tab === k ? 'activa' : ''} onClick={() => setTab(k)}>
              {t(`ord.tab.${k}`)}
            </button>))}
        </div>
      </section>
      {tab === 'list' && <OrderList {...common} onOpen={open} />}
      {tab === 'sheet' && (orders.length ? <Sheet key={`${code}-${reload}`} {...common} code={code} onPick={setChosen} /> : <NoOrders />)}
      {tab === 'close' && <MonthClose key={reload} {...common} />}
      {tab === 'rate' && <Rate {...common} />}
      {tab === 'compare' && <Compare />}
    </>
  )
}

function useRpc(fn, args, deps) {
  const [state, setState] = useState({ data: null, error: '' })
  useEffect(() => {
    let alive = true
    supabase.rpc(fn, args).then(({ data, error }) => { if (alive) setState({ data, error: error?.message ?? '' }) })
    return () => { alive = false }
  }, deps)   // eslint-disable-line react-hooks/exhaustive-deps
  return state
}

function NoOrders() {
  const { t } = useI18n()
  return <section className="tarjeta ancho"><p>{t('ord.empty')}</p><p className="ayuda">{t('ord.emptyHelp')}</p></section>
}

// Botones de confirmar o cancelar (crear algo siempre se confirma)
function Confirm({ text, label, busy, onCancel, onOk }) {
  const { t } = useI18n()
  return (
    <div className="anular">
      <p>{text}</p>
      <div className="fila">
        <button type="button" className="secundario" onClick={onCancel}>{t('cancel')}</button>
        <button type="button" disabled={busy} onClick={onOk}>{label}</button>
      </div>
    </div>
  )
}

// ---------------------------------------------------------------------------------------------------------------------
// La lista de pedidos
function OrderList({ company, canWrite, ov, refresh, onOpen }) {
  const { t, language } = useI18n()
  const m = (v) => money(v, language)
  const orders = ov.orders ?? []
  const tot = listTotals(orders)
  return (
    <>
      <section className="tarjeta ancho">
        <h2>{t('ord.listTitle')}</h2>
        <p className="ayuda">{t('ord.listIntro')}</p>
        {orders.length === 0 ? <><p>{t('ord.empty')}</p><p className="ayuda">{t('ord.emptyHelp')}</p></> : (
          <div className="tabla-ancha">
            <table className="tabla-costes tabla-pedidos">
              <thead><tr><th>{t('ord.col.order')}</th><th>{t('ord.col.customer')}</th><th>{t('ord.col.status')}</th>
                <th className="num">{t('ord.col.cost')}</th><th className="num">{t('ord.col.price')}</th><th className="num">{t('ord.col.margin')}</th><th /></tr></thead>
              <tbody>
                {orders.map((o) => (
                  <tr key={o.code}>
                    <td><span className="codigo">{o.code}</span> {language === 'en' ? o.description_en || o.description : o.description}</td>
                    <td>{o.customer ?? '—'}</td>
                    <td><span className={`insignia estado-pedido ${statusClass(o.status)}`}>{t(`ord.status.${o.status}`)}</span>
                      {o.status === 'open' && <small className="ayuda"> · {t('ord.wipNote')}</small>}</td>
                    <td className="num">{m(o.cost)}{o.labour_pending && ' *'}</td>
                    <td className="num">{o.price != null ? m(o.price) : '—'}</td>
                    <td className="num">{o.margin != null ? <>{m(o.margin)} <small>({percent(o.margin_pct, language)} %)</small></> : '—'}</td>
                    <td><button type="button" className="secundario" onClick={() => onOpen(o.code)}>{t('ord.viewSheet')}</button></td>
                  </tr>))}
                <tr className="total"><td colSpan={3}>{t('ord.total')}</td><td className="num">{m(tot.cost)}</td><td className="num">{m(tot.price)}</td>
                  <td className="num">{m(tot.margin)}</td><td /></tr>
              </tbody>
            </table>
          </div>)}
        {orders.some((o) => o.labour_pending) && <p className="ayuda">* {t('ord.labourPending')}</p>}
        <p className="nota-fuente">ⓘ {t('ord.marginNote')}</p>
        <p className="nota-fuente">ⓘ {t('ord.nrv14')}</p>
      </section>
      {canWrite && <NewOrder company={company} ov={ov} refresh={refresh} />}
    </>
  )
}

function NewOrder({ company, ov, refresh }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [f, setF] = useState({ code: '', description: '', partner: '', price: '', start_date: new Date().toISOString().slice(0, 10) })
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  const set = (k) => (e) => setF((x) => ({ ...x, [k]: e.target.value }))
  const valid = f.code.trim() && f.description.trim() && f.start_date
  async function save() {
    setBusy(true)
    const { error } = await supabase.rpc('save_work_order', { p: { company_id: company.id, ...f, price: f.price === '' ? null : num(f.price) } })
    setBusy(false); setConfirming(false)
    if (error) return notice.error(error, { company })
    notice.success({ title: t('ord.createdTitle').replace('{c}', f.code.toUpperCase()), lines: [t('ord.createdHelp')] })
    setF((x) => ({ ...x, code: '', description: '', price: '' }))
    refresh()
  }
  return (
    <section className="tarjeta ancho">
      <h3>{t('ord.newTitle')}</h3>
      <div className="fila formulario-almacen">
        <label>{t('ord.col.code')}<input value={f.code} maxLength={12} onChange={set('code')} placeholder="P-104" /></label>
        <label className="ancho">{t('ord.col.description')}<input value={f.description} maxLength={120} onChange={set('description')} /></label>
        <label>{t('ord.col.customer')}
          <select value={f.partner} onChange={set('partner')}>
            <option value="">—</option>
            {(ov.customers ?? []).map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
          </select>
        </label>
        <label>{t('ord.col.price')}<input inputMode="decimal" value={f.price} onChange={set('price')} /></label>
        <label>{t('ord.col.start')}<input type="date" value={f.start_date} onChange={set('start_date')} /></label>
      </div>
      <p className="ayuda">{t('ord.paysOnDelivery')}</p>
      {!confirming && <button type="button" disabled={!valid || busy} onClick={() => setConfirming(true)}>{t('ord.create')}</button>}
      {confirming && <Confirm busy={busy} label={t('ord.create')} onCancel={() => setConfirming(false)} onOk={save}
        text={t('ord.confirmCreate').replace('{c}', f.code.toUpperCase()).replace('{d}', f.description)
          .replace('{p}', f.price === '' ? '—' : money(num(f.price), language))} />}
    </section>
  )
}

// ---------------------------------------------------------------------------------------------------------------------
// La hoja de costes del pedido
function N({ n, on }) { return on ? <span className="num-explica" aria-hidden="true">{n}</span> : null }

function Sheet({ company, canWrite, ov, refresh, code, onPick }) {
  const { t, language } = useI18n()
  const { data: h, error } = useRpc('order_sheet_by_code', { p_company: company.id, p_code: code }, [company.id, code])
  const [explain, setExplain] = useState(false)
  useEffect(() => {
    const done = () => { delete document.body.dataset.imprimir }
    window.addEventListener('afterprint', done)
    return () => { window.removeEventListener('afterprint', done); done() }
  }, [])
  if (error) return <section className="tarjeta ancho"><ErrorBox error={error} company={company} /></section>
  if (!h) return <Loading />
  const m = (v) => money(v, language)
  const o = h.order
  const tt = h.totals ?? {}
  const months = h.months ?? []
  const multi = months.length > 1
  const desc = language === 'en' ? o.description_en || o.description : o.description
  const print = () => { document.body.dataset.imprimir = 'hoja'; window.print() }
  const adj = Number(tt.adjustments) || 0

  return (
    <>
      <section className="tarjeta ancho hoja-pedido">
        <div className="escandallo-cabecera">
          <div>
            <h2>{t('ord.sheetTitle').replace('{c}', o.code).replace('{d}', desc)}</h2>
            <p className="ayuda">{company.name} · {o.customer ?? '—'} · {t('ord.col.start')} {shortDate(o.start_date)}
              {o.delivery_date && <> · {t('ord.deliveredOn').replace('{d}', shortDate(o.delivery_date))}</>}</p>
          </div>
          <div className="fila no-imprimir">
            <label>{t('ord.col.order')}
              <select value={code} onChange={(e) => onPick(e.target.value)}>
                {(ov.orders ?? []).map((x) => <option key={x.code} value={x.code}>{x.code} · {language === 'en' ? x.description_en || x.description : x.description}</option>)}
              </select>
            </label>
            <button type="button" className={explain ? '' : 'secundario'} aria-pressed={explain} onClick={() => setExplain((x) => !x)}>
              {explain ? t('ord.explainOff') : `💬 ${t('ord.explain')}`}</button>
            <button type="button" className="secundario" onClick={print}>🖨 {t('ord.print')}</button>
          </div>
        </div>
        <span className={`insignia estado-pedido ${statusClass(o.status)}`}>{t(`ord.status.${o.status}`)}</span>
        <div className={`hoja-con-leyenda ${explain ? 'explicando' : ''}`}>
          <table className="tabla-costes tabla-hoja">
            <thead><tr><th>{t('ord.col.concept')}</th><th className="num">{t('ord.col.qty')}</th><th className="num">{t('ord.col.unitPrice')}</th><th className="num">{t('ord.col.amount')}</th></tr></thead>
            <tbody>
              <tr className="bloque"><th colSpan={4}><N n={1} on={explain} /> {t('ord.sh.material')}</th></tr>
              <tr><td>{t('ord.sh.issues')}</td><td /><td /><td className="num">{m(tt.issues)}</td></tr>
              {Number(tt.returns) > 0 && <tr><td>− {t('ord.sh.returns')}</td><td /><td /><td className="num">−{m(tt.returns)}</td></tr>}
              <tr className="subtotal"><td>= {t('ord.sh.materialNet')}</td><td /><td /><td className="num">{m(tt.material)}</td></tr>
              <tr className="bloque"><th colSpan={4}><N n={2} on={explain} /> {t('ord.sh.labour')}</th></tr>
              {months.map((x) => (
                <tr key={`l${x.year}-${x.month}`}><td>{t('ord.sh.hoursLine')}{multi && ` · ${monthLabel(x.year, x.month, language)}`}</td>
                  <td className="num">{quantity(x.labour_hours, language)} h</td>
                  <td className="num">{x.hour_cost != null ? `${unitMoney(x.hour_cost, language, 2)} €/h` : '—'}</td>
                  <td className="num">{x.labour != null ? m(x.labour) : t('ord.pending')}</td></tr>))}
              <tr className="bloque"><th colSpan={4}><N n={3} on={explain} /> {t('ord.sh.overhead')}</th></tr>
              {months.map((x) => (
                <tr key={`a${x.year}-${x.month}`}><td>{t('ord.sh.machineLine')}{multi && ` · ${monthLabel(x.year, x.month, language)}`}</td>
                  <td className="num">{quantity(x.machine_hours, language)} h</td>
                  <td className="num">{x.rate != null ? `${unitMoney(x.rate, language, 2)} €/h` : '—'}</td>
                  <td className="num">{m(x.applied)}</td></tr>))}
              {adj !== 0 && (
                <tr><td><N n={4} on={explain} /> {t(adj > 0 ? 'ord.sh.adjUnder' : 'ord.sh.adjOver')}</td><td /><td /><td className="num">{m(adj)}</td></tr>)}
              <tr className="total"><td>{t('ord.sh.cost')}</td><td /><td /><td className="num">{m(tt.total)}</td></tr>
              {h.price != null && <tr><td>{t('ord.sh.price')}</td><td /><td /><td className="num">{m(h.price)}</td></tr>}
              {h.margin != null && (
                <tr className="total"><td><N n={5} on={explain} /> {t('ord.sh.margin')}</td><td /><td className="num">{percent(h.margin_pct, language)} %</td><td className="num">{m(h.margin)}</td></tr>)}
            </tbody>
          </table>
          {explain && (
            <ol className="leyenda-hoja">
              <li><N n={1} on />{t('ord.ex.material').replace('{v}', m(tt.issues)).replace('{d}', m(tt.returns)).replace('{n}', m(tt.material))}</li>
              <li><N n={2} on />{t('ord.ex.labour').replace('{h}', quantity(tt.labour_hours, language)).replace('{c}', months[0]?.hour_cost != null ? unitMoney(months[0].hour_cost, language, 2) : '—').replace('{a}', m(tt.labour))}</li>
              <li><N n={3} on />{t('ord.ex.overhead').replace('{h}', quantity(tt.machine_hours, language)).replace('{r}', months[0]?.rate != null ? unitMoney(months[0].rate, language, 2) : '—').replace('{a}', m(tt.applied))}</li>
              {adj !== 0 && <li><N n={4} on />{t('ord.ex.adjustment').replace('{a}', m(adj))}</li>}
              {h.margin != null && <li><N n={5} on />{t('ord.ex.margin')}</li>}
            </ol>)}
        </div>
        {o.status === 'open' && <p className="nota-fuente">ⓘ {t('ord.openNote').replace('{a}', m(tt.total))}</p>}
        <p className="nota-fuente">ⓘ {t('ord.marginNote')}</p>
        <details className="no-imprimir">
          <summary>{t('ord.detail')}</summary>
          <div className="tabla-ancha">
            <table className="tabla-costes">
              <thead><tr><th>{t('stock.col.date')}</th><th>{t('stock.col.move')}</th><th className="num">{t('ord.col.qty')}</th><th className="num">{t('ord.col.amount')}</th></tr></thead>
              <tbody>
                {(h.moves ?? []).map((x, i) => (
                  <tr key={`m${i}`}><td>{shortDate(x.date)}</td>
                    <td>{t(`ord.mv.${x.kind}`).replace('{m}', language === 'en' ? x.material_name_en || x.material_name : x.material_name)}</td>
                    <td className="num">{quantity(x.qty, language)} {t(`stock.unit.${x.unit}`)}</td>
                    <td className="num">{x.kind === 'return' ? '−' : ''}{m(x.amount)}</td></tr>))}
                {(h.hours ?? []).map((x, i) => (
                  <tr key={`h${i}`}><td>{shortDate(x.date)}</td><td>{t('ord.mv.hours')}</td>
                    <td className="num">{quantity(x.labour_hours, language)} h · {quantity(x.machine_hours, language)} h {t('ord.machineShort')}</td><td /></tr>))}
              </tbody>
            </table>
          </div>
        </details>
      </section>
      {canWrite && o.status === 'open' && <Hours company={company} code={o.code} refresh={refresh} />}
      {canWrite && <Status company={company} order={o} refresh={refresh} />}
    </>
  )
}

function Hours({ company, code, refresh }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [f, setF] = useState({ date: new Date().toISOString().slice(0, 10), labour_hours: '', machine_hours: '', note: '' })
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  const set = (k) => (e) => setF((x) => ({ ...x, [k]: e.target.value }))
  const lh = num(f.labour_hours) || 0, mh = num(f.machine_hours) || 0
  async function save() {
    setBusy(true)
    const { error } = await supabase.rpc('post_order_hours', { p: { company_id: company.id, order: code, date: f.date, labour_hours: lh, machine_hours: mh, note: f.note } })
    setBusy(false); setConfirming(false)
    if (error) return notice.error(error, { company })
    notice.success({ title: t('ord.hoursSaved').replace('{c}', code), lines: [t('ord.hoursSavedHelp')] })
    setF((x) => ({ ...x, labour_hours: '', machine_hours: '', note: '' }))
    refresh()
  }
  return (
    <section className="tarjeta ancho no-imprimir">
      <h3>{t('ord.hoursTitle')}</h3>
      <p className="ayuda">{t('ord.hoursIntro')}</p>
      <div className="fila formulario-almacen">
        <label>{t('stock.col.date')}<input type="date" value={f.date} onChange={set('date')} /></label>
        <label>{t('ord.col.labourHours')}<input inputMode="decimal" value={f.labour_hours} onChange={set('labour_hours')} /></label>
        <label>{t('ord.col.machineHours')}<input inputMode="decimal" value={f.machine_hours} onChange={set('machine_hours')} /></label>
        <label className="ancho">{t('stock.note')}<input value={f.note} maxLength={200} onChange={set('note')} /></label>
      </div>
      {!confirming && <button type="button" disabled={lh + mh <= 0 || busy} onClick={() => setConfirming(true)}>{t('ord.saveHours')}</button>}
      {confirming && <Confirm busy={busy} label={t('ord.saveHours')} onCancel={() => setConfirming(false)} onOk={save}
        text={t('ord.confirmHours').replace('{c}', code).replace('{l}', quantity(lh, language)).replace('{m}', quantity(mh, language)).replace('{d}', shortDate(f.date))} />}
    </section>
  )
}

function Status({ company, order, refresh }) {
  const { t } = useI18n()
  const notice = useNotice()
  const [date, setDate] = useState(new Date().toISOString().slice(0, 10))
  const [confirming, setConfirming] = useState(null)
  const [busy, setBusy] = useState(false)
  const next = order.status === 'open' ? ['finished', 'delivered'] : order.status === 'finished' ? ['delivered', 'open'] : ['open']
  async function save(status) {
    setBusy(true)
    const { error } = await supabase.rpc('set_order_status', { p: { company_id: company.id, order: order.code, status, date } })
    setBusy(false); setConfirming(null)
    if (error) return notice.error(error, { company })
    notice.success({ title: t(`ord.statusDone.${status}`).replace('{c}', order.code) })
    refresh()
  }
  return (
    <section className="tarjeta ancho no-imprimir">
      <h3>{t('ord.statusTitle')}</h3>
      <p className="ayuda">{t('ord.statusIntro')}</p>
      <div className="fila formulario-almacen">
        {next[0] !== 'open' && <label>{t('stock.col.date')}<input type="date" value={date} onChange={(e) => setDate(e.target.value)} /></label>}
        {!confirming && next.map((s) => <button key={s} type="button" className={s === 'open' ? 'secundario' : ''} disabled={busy} onClick={() => setConfirming(s)}>{t(`ord.statusAction.${s}`)}</button>)}
      </div>
      {confirming && <Confirm busy={busy} label={t(`ord.statusAction.${confirming}`)} onCancel={() => setConfirming(null)} onOk={() => save(confirming)}
        text={t(`ord.statusConfirm.${confirming}`).replace('{c}', order.code).replace('{d}', shortDate(date))} />}
    </section>
  )
}

// ---------------------------------------------------------------------------------------------------------------------
// El cierre de los indirectos del mes
function MonthClose({ company, canWrite, ov, refresh }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const months = ov.months ?? []
  const last = months.at(-1)
  const [ym, setYm] = useState(last ? `${last.year}-${last.month}` : '')
  const [y, mo] = ym.split('-').map(Number)
  const { data: s, error } = useRpc('order_month', { p_company: company.id, p_year: y || 0, p_month: mo || 1 }, [company.id, ym])
  const [confirming, setConfirming] = useState(null)
  const [busy, setBusy] = useState(false)
  if (!months.length) return <NoOrders />
  if (error) return <section className="tarjeta ancho"><ErrorBox error={error} company={company} /></section>
  if (!s) return <Loading />
  const m = (v) => money(v, language)
  const when = monthLabel(y, mo, language)
  const o = s.overhead ?? {}
  const g = s.management ?? {}
  const ok = s.check?.balanced
  const closed = s.status === 'closed'

  async function run(fn) {
    setBusy(true)
    const { data: r, error: e } = await supabase.rpc(fn, { p_company: company.id, p_year: y, p_month: mo })
    setBusy(false); setConfirming(null)
    if (e) return notice.error(e, { company })
    if (fn === 'order_month_close') {
      notice.success({ title: t('ord.closedTitle').replace('{m}', when),
        lines: [r.entry_no ? t('ord.closedEntry').replace('{n}', r.entry_no) : t('ord.closedNoEntry'),
          t('ord.closedHelp').replace('{i}', m(r.overhead?.idle)).replace('{r}', m(r.overhead?.remainder))] })
    } else {
      notice.success({ title: t('ord.reopenedTitle').replace('{m}', when), lines: [r.entry_no ? t('stock.reopenedEntry').replace('{n}', r.entry_no) : ''].filter(Boolean) })
    }
    refresh()
  }
  const entryLines = []
  const pair = (op, cl, st, va) => {
    if (Number(op)) entryLines.push(`${va} D / ${st} H ${m(op)} · ${t('ord.entryOut')}`)
    if (Number(cl)) entryLines.push(`${st} D / ${va} H ${m(cl)} · ${t('ord.entryIn')}`)
  }
  pair(s.wip_opening, s.wip, '330', '710')
  pair(s.finished_opening, s.finished, '350', '712')
  const destination = o.rule === 'allocate' ? t('ord.rule.allocate') : o.rule === 'cost_of_sales' ? t('ord.rule.cost_of_sales') : '—'

  return (
    <>
      <section className="tarjeta ancho">
        <div className="escandallo-cabecera">
          <div>
            <h2>{t('ord.closeTitle').replace('{m}', when)}</h2>
            <p className="ayuda">{t('ord.closeIntro')}</p>
          </div>
          <div className="fila">
            <label>{t('cost.month')}
              <select value={ym} onChange={(e) => setYm(e.target.value)}>
                {months.map((x) => <option key={`${x.year}-${x.month}`} value={`${x.year}-${x.month}`}>{monthLabel(x.year, x.month, language)}</option>)}
              </select>
            </label>
            <span className={`insignia estado-mes ${closed ? 'closed' : 'draft'}`}>{t(`stock.status.${closed ? 'closed' : 'open'}`)}</span>
          </div>
        </div>
        <table className="tabla-costes tabla-cuadre tabla-indirectos">
          <tbody>
            <tr><td>{t('ord.oh.real')} <small>({t('ord.oh.fixedVar').replace('{f}', m(o.fixed)).replace('{v}', m(o.variable))})</small></td><td className="num">{m(o.real)}</td></tr>
            <tr><td>{t('ord.oh.applied').replace('{h}', quantity(o.actual_hours, language)).replace('{r}', unitMoney(s.rate?.rate ?? 0, language, 2))}</td><td className="num">{m(o.applied)}</td></tr>
            <tr className="subtotal"><td>{t(Number(o.difference) >= 0 ? 'ord.oh.under' : 'ord.oh.over')}</td><td className="num">{m(Math.abs(o.difference))}</td></tr>
            <tr><td>{t('ord.oh.idle').replace('{f}', m(o.fixed)).replace('{a}', quantity(o.actual_hours, language)).replace('{n}', quantity(o.normal_hours, language))}</td>
              <td className="num">{m(o.idle)}</td></tr>
            <tr><td>{t('ord.oh.remainder').replace('{p}', percent(o.remainder_pct ?? 0, language))}</td><td className="num">{m(o.remainder)}</td></tr>
          </tbody>
        </table>
        <p className="leccion">{t('ord.oh.lesson').replace('{i}', m(o.idle)).replace('{r}', m(Math.abs(o.remainder))).replace('{d}', destination)}</p>
        <figure className="cascada-indirectos">
          <Waterfall bars={overheadBars(o)} label={(k, short) => t(`ord.wf.${k}${short ? 'Short' : ''}`)}
            summary={t('ord.wf.summary').replace('{r}', m(o.real)).replace('{i}', m(o.idle)).replace('{e}', m(o.remainder)).replace('{a}', m(o.applied))} />
          <figcaption className="ayuda">{t('ord.wf.caption')}</figcaption>
        </figure>
        <p className="nota-fuente">ⓘ {t('ord.ruleNote')}</p>
      </section>

      <section className="tarjeta ancho">
        <h3>{t('ord.monthOrders')}</h3>
        <div className="tabla-ancha">
          <table className="tabla-costes">
            <thead><tr><th>{t('ord.col.order')}</th><th>{t('ord.col.status')}</th><th className="num">{t('ord.col.previous')}</th><th className="num">{t('ord.sh.material')}</th>
              <th className="num">{t('ord.sh.labour')}</th><th className="num">{t('ord.col.applied')}</th><th className="num">{t('ord.col.adjustment')}</th><th className="num">{t('ord.col.cost')}</th></tr></thead>
            <tbody>
              {(s.orders ?? []).map((x) => (
                <tr key={x.code}><td><span className="codigo">{x.code}</span> {language === 'en' ? x.description_en || x.description : x.description}</td>
                  <td>{t(`ord.state.${x.state}`)}</td><td className="num">{m(x.previous)}</td><td className="num">{m(x.material)}</td>
                  <td className="num">{x.labour != null ? m(x.labour) : t('ord.pending')}</td><td className="num">{m(x.applied)}</td>
                  <td className="num">{Number(x.adjustment) ? m(x.adjustment) : '—'}</td><td className="num">{m(x.cost)}</td></tr>))}
            </tbody>
          </table>
        </div>
        <p className="nota-fuente">ⓘ {t('ord.wipCap').replace('{w}', m(s.wip)).replace('{r}', m(s.wip_real))}</p>
      </section>

      <section className="tarjeta ancho">
        <h3>{t('ord.resultTitle')}</h3>
        <div className="dos-columnas">
          <table className="tabla-costes tabla-cuadre">
            <caption>{t('ord.mg.title')}</caption>
            <tbody>
              <tr><td>{t('ord.mg.sales')}</td><td className="num">{m(g.sales)}</td></tr>
              <tr><td>− {t('ord.mg.cost')}</td><td className="num">{m(g.cost_of_orders)}</td></tr>
              <tr className="subtotal"><td>= {t('ord.mg.margin')}</td><td className="num">{m(g.margin)}</td></tr>
              <tr><td>− {t('ord.mg.remainder')}</td><td className="num">{m(g.remainder)}</td></tr>
              <tr><td>− {t('ord.mg.idle')}</td><td className="num">{m(g.idle)}</td></tr>
              {Number(g.stock_differences) !== 0 && <tr><td>− {t('ord.mg.differences')}</td><td className="num">{m(g.stock_differences)}</td></tr>}
              {Number(g.material_without_order) !== 0 && <tr><td>− {t('ord.mg.noOrder')}</td><td className="num">{m(g.material_without_order)}</td></tr>}
              <tr><td>− {t('ord.mg.admin')}</td><td className="num">{m(g.admin)}</td></tr>
              <tr className="total"><td>= {t('ord.mg.result')}</td><td className="num">{m(g.result)}</td></tr>
            </tbody>
          </table>
          <table className="tabla-costes tabla-cuadre">
            <caption>{t('ord.pg.title')}</caption>
            <tbody>
              <tr><td>{t('ord.pg.before')}</td><td className="num">{m(s.accounting?.before_close)}</td></tr>
              <tr><td>+ {t('ord.pg.wip')}</td><td className="num">{m(s.accounting?.wip_variation)}</td></tr>
              {Number(s.accounting?.finished_variation) !== 0 && <tr><td>+ {t('ord.pg.finished')}</td><td className="num">{m(s.accounting?.finished_variation)}</td></tr>}
              <tr className="total"><td>= {t('ord.pg.result')}</td><td className="num">{m(s.accounting?.result)}</td></tr>
            </tbody>
          </table>
        </div>
        <p className={`cuadre ${Number(g.result) === Number(s.accounting?.result) ? 'ok' : 'descuadre'}`} role="status">
          {Number(g.result) === Number(s.accounting?.result) ? <>✓ {t('ord.sameResult').replace('{a}', m(g.result))}</> : <>✕ {t('ord.diffResult')}</>}</p>
        <h3>{t('ord.entryTitle')}</h3>
        {entryLines.length ? <ul className="asiento-lineas">{entryLines.map((l) => <li key={l}>{l}</li>)}</ul> : <p>{t('ord.noEntry')}</p>}
        <p className="ayuda">{t('ord.entryHelp')}</p>
        <h3>{t('ord.checkTitle')}</h3>
        <table className="tabla-costes tabla-cuadre">
          <tbody>
            <tr><td>{t('ord.ck.group6')}</td><td className="num">{m(s.check?.group6)}</td></tr>
            <tr><td>{t('ord.ck.materials')}</td><td className="num">{m(s.check?.materials)}</td></tr>
            <tr><td>+ {t('ord.ck.costs')}</td><td className="num">{m(s.check?.costs)}</td></tr>
          </tbody>
        </table>
        <p className={`cuadre ${ok ? 'ok' : 'descuadre'}`} role="status">
          {ok ? <>✓ {t('ord.checkOk')}</> : <>✕ {t('ord.checkOff').replace('{a}', m(s.check?.difference))}</>}</p>
        {closed && s.entry && (
          <p className="exito">✓ {t('stock.closedWith')}{' '}
            <Link to={companyPath(company.id, `asiento/${y}/${s.entry.entry_no}`)} className="enlace">{t('cost.entryNo').replace('{n}', s.entry.entry_no)}</Link></p>)}
        <div className="fila">
          {canWrite && !closed && !confirming && (
            <button type="button" disabled={!ok || !s.previous_closed || busy} onClick={() => setConfirming('close')}>🔒 {t('ord.close')}</button>)}
          {canWrite && closed && !confirming && (
            <button type="button" className="secundario" disabled={busy} onClick={() => setConfirming('reopen')}>↩ {t('stock.reopen')}</button>)}
        </div>
        {canWrite && !closed && !s.previous_closed && <p className="ayuda">{t('ord.previousFirst')}</p>}
        {confirming && <Confirm busy={busy} label={t(confirming === 'close' ? 'ord.close' : 'stock.reopen')} onCancel={() => setConfirming(null)}
          onOk={() => run(confirming === 'close' ? 'order_month_close' : 'order_month_reopen')}
          text={t(confirming === 'close' ? 'ord.confirmClose' : 'ord.confirmReopen').replace('{m}', when)} />}
      </section>
      <Costs key={ym} company={company} canWrite={canWrite && !closed} year={y} month={mo} lines={s.costs ?? []} refresh={refresh} />
    </>
  )
}

// Los costes reales del mes (sin el material): se pueden cambiar mientras el mes está abierto
function Costs({ company, canWrite, year, month, lines, refresh }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [rows, setRows] = useState(lines.map((l) => ({ ...l, amount: String(l.amount) })))
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  const m = (v) => money(v, language)
  const change = (i, k) => (e) => setRows((r) => r.map((x, j) => (j === i ? { ...x, [k]: e.target.value } : x)))
  async function save() {
    setBusy(true)
    const { error } = await supabase.rpc('save_order_month_costs', { p: { company_id: company.id, year, month,
      lines: rows.map((r) => ({ ...r, amount: num(r.amount) })) } })
    setBusy(false); setConfirming(false)
    if (error) return notice.error(error, { company })
    notice.success({ title: t('ord.costsSaved') })
    refresh()
  }
  return (
    <section className="tarjeta ancho">
      <h3>{t('ord.costsTitle')}</h3>
      <p className="ayuda">{t('ord.costsIntro')}</p>
      <div className="tabla-ancha">
        <table className="tabla-costes">
          <thead><tr><th>{t('ord.col.concept')}</th><th>{t('stock.col.account')}</th><th>{t('ord.col.description')}</th><th className="num">{t('ord.col.amount')}</th>{canWrite && <th />}</tr></thead>
          <tbody>
            {rows.map((r, i) => canWrite ? (
              <tr key={i}>
                <td><select value={r.concept} onChange={change(i, 'concept')}>{CONCEPTS.map((c) => <option key={c} value={c}>{t(`ord.concept.${c}`)}</option>)}</select></td>
                <td><input value={r.account} size={9} onChange={change(i, 'account')} /></td>
                <td><input value={r.description} onChange={change(i, 'description')} /></td>
                <td className="num"><input inputMode="decimal" size={9} value={r.amount} onChange={change(i, 'amount')} /></td>
                <td><button type="button" className="secundario" aria-label={t('ord.removeLine')} onClick={() => setRows((x) => x.filter((_, j) => j !== i))}>✕</button></td>
              </tr>
            ) : (
              <tr key={i}><td>{t(`ord.concept.${r.concept}`)}</td><td><span className="codigo">{r.account}</span></td><td>{r.description}</td><td className="num">{m(r.amount)}</td></tr>))}
          </tbody>
        </table>
      </div>
      {canWrite && (
        <>
          <div className="fila">
            <button type="button" className="secundario" onClick={() => setRows((x) => [...x, { concept: 'overhead_fixed', account: '6', description: '', amount: '' }])}>+ {t('ord.addLine')}</button>
            {!confirming && <button type="button" disabled={busy} onClick={() => setConfirming(true)}>{t('ord.saveCosts')}</button>}
          </div>
          {confirming && <Confirm busy={busy} label={t('ord.saveCosts')} onCancel={() => setConfirming(false)} onOk={save}
            text={t('ord.confirmCosts').replace('{m}', monthLabel(year, month, language))} />}
        </>)}
    </section>
  )
}

// ---------------------------------------------------------------------------------------------------------------------
// La tasa predeterminada
function Rate({ company, canWrite, ov, refresh }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const rates = ov.rates ?? []
  const lastY = rates.at(-1)?.year ?? new Date().getFullYear()
  const [f, setF] = useState({ year: String(lastY + (rates.length ? 1 : 0)), budget_fixed: '', budget_variable: '', normal_hours: '' })
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  const m = (v) => money(v, language)
  const set = (k) => (e) => setF((x) => ({ ...x, [k]: e.target.value }))
  const preview = overheadRate(num(f.budget_fixed) || 0, num(f.budget_variable) || 0, num(f.normal_hours))
  async function save() {
    setBusy(true)
    const { error } = await supabase.rpc('save_overhead_rate', { p: { company_id: company.id, year: Number(f.year),
      budget_fixed: num(f.budget_fixed), budget_variable: num(f.budget_variable), normal_hours: num(f.normal_hours) } })
    setBusy(false); setConfirming(false)
    if (error) return notice.error(error, { company })
    notice.success({ title: t('ord.rateSaved').replace('{y}', f.year) })
    refresh()
  }
  return (
    <section className="tarjeta ancho">
      <h2>{t('ord.rateTitle')}</h2>
      <p className="ayuda">{t('ord.rateIntro')}</p>
      {rates.length > 0 && (
        <table className="tabla-costes">
          <thead><tr><th>{t('ord.col.year')}</th><th className="num">{t('ord.col.budgetFixed')}</th><th className="num">{t('ord.col.budgetVariable')}</th>
            <th className="num">{t('ord.col.normalHours')}</th><th className="num">{t('ord.col.rate')}</th><th /></tr></thead>
          <tbody>
            {rates.map((r) => (
              <tr key={r.year}><td>{r.year}</td><td className="num">{m(r.budget_fixed)}</td><td className="num">{m(r.budget_variable)}</td>
                <td className="num">{quantity(r.normal_hours, language)} h</td>
                <td className="num"><strong>{unitMoney(r.rate, language, 2)} €/h</strong> <small>({unitMoney(r.rate_fixed, language, 2)} + {unitMoney(r.rate_variable, language, 2)})</small></td>
                <td>{r.locked ? `🔒 ${t('ord.rateLocked')}` : ''}</td></tr>))}
          </tbody>
        </table>)}
      <p className="leccion">{t('ord.rateLesson')}</p>
      {canWrite && (
        <>
          <h3>{t('ord.rateNew')}</h3>
          <div className="fila formulario-almacen">
            <label>{t('ord.col.year')}<input inputMode="numeric" size={5} value={f.year} onChange={set('year')} /></label>
            <label>{t('ord.col.budgetFixed')}<input inputMode="decimal" value={f.budget_fixed} onChange={set('budget_fixed')} /></label>
            <label>{t('ord.col.budgetVariable')}<input inputMode="decimal" value={f.budget_variable} onChange={set('budget_variable')} /></label>
            <label>{t('ord.col.normalHours')}<input inputMode="decimal" value={f.normal_hours} onChange={set('normal_hours')} /></label>
          </div>
          {preview && <p>{t('ord.ratePreview').replace('{r}', unitMoney(preview.rate, language, 2)).replace('{f}', unitMoney(preview.fixed, language, 2)).replace('{v}', unitMoney(preview.variable, language, 2))}</p>}
          {!confirming && <button type="button" disabled={!preview || busy} onClick={() => setConfirming(true)}>{t('ord.saveRate')}</button>}
          {confirming && <Confirm busy={busy} label={t('ord.saveRate')} onCancel={() => setConfirming(false)} onOk={save}
            text={t('ord.confirmRate').replace('{y}', f.year).replace('{r}', unitMoney(preview.rate, language, 2))} />}
        </>)}
    </section>
  )
}

// ---------------------------------------------------------------------------------------------------------------------
// ¿Procesos o pedidos?
const ROWS = ['what', 'example', 'unit', 'how', 'overhead', 'wip', 'screen']
function Compare() {
  const { t } = useI18n()
  return (
    <section className="tarjeta ancho">
      <h2>{t('ord.cmp.title')}</h2>
      <p className="ayuda">{t('ord.cmp.intro')}</p>
      <div className="tabla-ancha">
        <table className="tabla-costes tabla-comparar">
          <thead><tr><th /><th>{t('ord.cmp.process')}</th><th>{t('ord.cmp.job')}</th></tr></thead>
          <tbody>
            {ROWS.map((k) => (
              <tr key={k}><th scope="row">{t(`ord.cmp.row.${k}`)}</th><td>{t(`ord.cmp.p.${k}`)}</td><td>{t(`ord.cmp.j.${k}`)}</td></tr>))}
          </tbody>
        </table>
      </div>
      <p className="leccion">{t('ord.cmp.lesson')}</p>
      <p className="nota-fuente">ⓘ {t('ord.cmp.source')}</p>
    </section>
  )
}
