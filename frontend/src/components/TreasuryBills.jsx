import { Fragment, useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { workDate } from '../workDate'
import { useNotice } from '../notice'
import { fetchAll } from '../paging'
import { buildApplications, partnersWithPending } from '../payments'
import { acceptPreview, billActions, billTotals, isOverdue, remitSelection, remittable } from '../bills'
import DateField from './DateField'
import ErrorBox from './ErrorBox'
import Empty from './Empty'

// v0.64.0 · CARTERA DE EFECTOS I (ADR 0073): letras de cambio y pagarés. Un efecto nace de facturas pendientes (la
// factura queda cobrada «con efecto» y la deuda pasa a la 4310 o a la 401); los efectos a cobrar se remesan al banco
// para que los cobre (4312), se cobran con su comisión (626) o salen impagados (4315). Remesas de PRÁCTICA: ningún
// fichero de un banco real (ADR 0010). Datos ficticios.
const later = (a, b) => (a > b ? a : b)
const num = (v) => Number(String(v ?? '').replace(',', '.')) || 0

function useBillsData(company) {
  const [data, setData] = useState({ bills: [], events: [], remittances: [], items: [], cash: [] })
  const [error, setError] = useState('')
  async function load() {
    const [b, ev, r, o, c] = await Promise.all([
      supabase.from('bills').select('id, direction, instrument, bill_no, partner_id, issue_date, due_date, amount, status, expenses, remittance_id, business_partners(name)')
        .eq('company_id', company.id).order('due_date').order('bill_no'),
      supabase.from('bill_events').select('bill_id, seq, event, event_date, from_status, to_status, fee, charged, undone_on, entry_id').eq('company_id', company.id).order('seq'),
      supabase.from('bill_remittances').select('id, remit_date, cancelled_on, description, entry_id, gl_accounts(account_no, name)')
        .eq('company_id', company.id).order('remit_date', { ascending: false }),
      supabase.rpc('open_items', { p_company: company.id }),
      fetchAll(() => supabase.from('gl_accounts').select('account_no, name, blocked, cash_accounts(active)')
        .eq('company_id', company.id).eq('account_type', 'posting').like('account_no', '57%').order('account_no')),
    ])
    const failed = b.error || ev.error || r.error || o.error || c.error
    if (failed) return setError(failed.message)
    setError('')
    setData({ bills: b.data ?? [], events: ev.data ?? [], remittances: r.data ?? [], items: o.data ?? [],
              cash: (c.data ?? []).filter((a) => !a.blocked && [a.cash_accounts].flat()[0]?.active !== false) })
  }
  useEffect(() => { load() }, [company.id])   // eslint-disable-line react-hooks/exhaustive-deps
  return { ...data, error, setError, load }
}

export default function TreasuryBills({ company, readOnly, view }) {
  return view === 'remittances'
    ? <Remittances company={company} readOnly={readOnly} />
    : <Portfolio company={company} readOnly={readOnly} />
}

function Portfolio({ company, readOnly }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const m = (v) => `${money(v, language)} €`
  const today = workDate(company)
  const { bills, events, items, cash, error, load } = useBillsData(company)
  const [direction, setDirection] = useState('receivable')
  const [form, setForm] = useState(null)       // { instrument, bill_no, partner, issue, due, selected }
  const [act, setAct] = useState(null)         // { bill, kind, date, cash, fee, charge, reason }
  const [open, setOpen] = useState(null)       // el efecto con su historia abierta
  const [busy, setBusy] = useState(false)

  const totals = billTotals(bills)
  const list = bills.filter((b) => b.direction === direction)
  const invoiceType = direction === 'receivable' ? 'sale' : 'purchase'
  const partners = partnersWithPending(items, invoiceType)
  const partner = partners.find((p) => p.partner_id === form?.partner)
  const partnerItems = items.filter((i) => i.partner_id === form?.partner && i.invoice_type === invoiceType && Number(i.pending) > 0)
  const { apps, total, errors } = buildApplications(form?.selected ?? {}, partnerItems)
  const preview = partner ? acceptPreview(direction, partner.account_no, total) : []
  const cashNo = cash.find((a) => a.account_no.startsWith('572'))?.account_no ?? cash[0]?.account_no ?? ''

  function newBill() {
    const due = new Date(`${today}T00:00:00Z`); due.setUTCDate(due.getUTCDate() + 60)
    setForm({ instrument: 'bill', bill_no: '', partner: '', issue: today, due: due.toISOString().slice(0, 10), selected: {} })
  }
  const toggle = (i) => setForm((f) => {
    const s = { ...f.selected }
    if (i.invoice_id in s) delete s[i.invoice_id]
    else s[i.invoice_id] = String(i.pending).replace('.', language === 'en' ? '.' : ',')
    return { ...f, selected: s }
  })

  async function create() {
    setBusy(true)
    const { data, error: e } = await supabase.rpc('create_bill', { p: {
      company_id: company.id, direction, instrument: form.instrument, bill_no: form.bill_no, partner_id: form.partner,
      issue_date: form.issue, due_date: form.due, applications: apps } }).single()
    setBusy(false)
    if (e) return notice.error(e, { company })
    notice.success({ title: t('bil.created').replace('{b}', `${t(`bil.instrument.${form.instrument}`)} ${form.bill_no}`).replace('{a}', m(total)),
                     lines: [t('tre.entryNo').replace('{n}', data.entry_no), t(`bil.createdHelp.${direction}`)] })
    setForm(null)
    load()
  }

  function start(bill, kind) {
    const due = kind === 'collect' || kind === 'pay' || kind === 'unpaid'
    setAct({ bill, kind, date: due ? later(today, bill.due_date) : today, cash: cashNo, fee: '', charge: false, reason: '' })
  }
  async function run() {
    const b = act.bill
    const calls = {
      collect: ['settle_bill', { p_bill: b.id, p_date: act.date, p_cash_account_no: act.cash || null, p_fee: num(act.fee) }],
      pay: ['settle_bill', { p_bill: b.id, p_date: act.date, p_cash_account_no: act.cash || null, p_fee: num(act.fee) }],
      unpaid: ['bill_unpaid', { p_bill: b.id, p_date: act.date, p_fee: num(act.fee), p_charge: act.charge }],
      recover: ['recover_bill', { p_bill: b.id, p_date: act.date, p_cash_account_no: act.cash }],
      undo: ['undo_bill_step', { p_bill: b.id, p_date: act.date, p_reason: act.reason || null }],
    }
    const [fn, args] = calls[act.kind]
    setBusy(true)
    const { data, error: e } = await supabase.rpc(fn, args)
    setBusy(false)
    if (e) return notice.error(e, { company })
    notice.success({ title: t(`bil.done.${act.kind}`).replace('{b}', `${t(`bil.instrument.${b.instrument}`)} ${b.bill_no}`),
                     lines: [t('tre.entryNo').replace('{n}', data)] })
    setAct(null)
    load()
  }

  const needsCash = act && (act.kind === 'recover' || ((act.kind === 'collect' || act.kind === 'pay') && act.bill.status === 'portfolio'))
  const feeAllowed = act && (act.kind === 'pay' || (act.kind === 'collect' && act.bill.status === 'collection') || (act.kind === 'unpaid' && act.bill.status === 'collection'))

  return (
    <section className="tarjeta">
      <h2>{t('bil.title')}</h2>
      <p className="ayuda">{t('bil.intro')}</p>
      <ErrorBox error={error} company={company} />

      <ul className="cifras-efectos">
        {['portfolio', 'collection', 'unpaid', 'payable'].map((k) => (
          <li key={k}><span>{t(`bil.total.${k}`)}</span><strong>{m(totals[k])}</strong></li>
        ))}
      </ul>

      <div className="fila-formulario">
        <div className="selector-segmentos" role="group" aria-label={t('bil.direction.label')}>
          {['receivable', 'payable'].map((d) => (
            <button key={d} type="button" className={direction === d ? 'activo' : ''} aria-pressed={direction === d}
                    onClick={() => { setDirection(d); setForm(null); setAct(null) }}>{t(`bil.direction.${d}`)}</button>
          ))}
        </div>
        {!readOnly && !form && <button type="button" onClick={newBill}>+ {t('bil.new')}</button>}
      </div>

      {form && (
        <div className="formulario tre-ficha">
          <h4>{t(`bil.newOf.${direction}`)}</h4>
          <label>{t('bil.instrument.label')}
            <select value={form.instrument} onChange={(e) => setForm({ ...form, instrument: e.target.value })}>
              {['bill', 'promissory'].map((i) => <option key={i} value={i}>{t(`bil.instrument.${i}`)}</option>)}
            </select>
          </label>
          <label>{t('bil.number')}<input value={form.bill_no} onChange={(e) => setForm({ ...form, bill_no: e.target.value })} placeholder="L-1" /></label>
          <label>{t(`bil.partner.${direction}`)}
            <select value={form.partner} onChange={(e) => setForm({ ...form, partner: e.target.value, selected: {} })}>
              <option value="">—</option>
              {partners.map((p) => <option key={p.partner_id} value={p.partner_id}>{p.name} · {m(p.pending)}</option>)}
            </select>
          </label>
          <label>{t('bil.issue')}<DateField value={form.issue} company={company} id="efecto-emision" onChange={(d) => setForm({ ...form, issue: d })} /></label>
          <label>{t('bil.due')}<DateField value={form.due} company={company} id="efecto-vto" onChange={(d) => setForm({ ...form, due: d })} /></label>
          {partners.length === 0 && <p className="aviso ancho-completo">{t(`bil.noPending.${direction}`)}</p>}
          {partnerItems.length > 0 && (
            <div className="ancho-completo tabla-ancha" tabIndex={0} role="region" aria-label={t('bil.invoices')}>
              <table className="informe">
                <thead><tr><th className="col-estado" /><th>{t('bil.invoice')}</th><th className="col-fecha">{t('bil.due')}</th><th className="num">{t('bil.pending')}</th><th className="num">{t('bil.applied')}</th></tr></thead>
                <tbody>
                  {partnerItems.map((i) => (
                    <tr key={i.invoice_id}>
                      <td><input type="checkbox" aria-label={i.external_document_no ?? i.invoice_no} checked={i.invoice_id in form.selected} onChange={() => toggle(i)} /></td>
                      <td>{i.external_document_no ?? i.invoice_no}</td>
                      <td>{shortDate(i.due_date)}</td>
                      <td className="num">{m(i.pending)}</td>
                      <td className="num">{i.invoice_id in form.selected && (
                        <input inputMode="decimal" className="importe" aria-label={t('bil.applied')} value={form.selected[i.invoice_id]}
                               onChange={(e) => setForm({ ...form, selected: { ...form.selected, [i.invoice_id]: e.target.value } })} />)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
          {errors.length > 0 && <p className="aviso ancho-completo">{t('bil.badAmounts')}</p>}
          {preview.length > 0 && total > 0 && (
            <p className="ayuda ancho-completo">
              <strong>{t('bil.entry')}</strong>{' '}
              {preview.map((l) => `${l.account_no}${l.account_no.length < 8 ? '…' : ''} ${l.debit ? `D ${m(l.debit)}` : `H ${m(l.credit)}`}`).join(' / ')}
              {' · '}{t(`bil.entryHelp.${direction}`)}
            </p>
          )}
          <div className="botones">
            <button type="button" disabled={busy || !form.bill_no.trim() || !form.partner || apps.length === 0 || errors.length > 0} onClick={create}>
              {t('bil.accept')} {total > 0 && `(${m(total)})`}
            </button>
            <button type="button" className="secundario" onClick={() => setForm(null)}>{t('cancel')}</button>
          </div>
        </div>
      )}

      {list.length === 0 ? <Empty text={t(`bil.none.${direction}`)} /> : (
        <div className="tabla-ancha" tabIndex={0} role="region" aria-label={t('bil.title')}>
          <table className="informe tabla-efectos">
            <thead><tr>
              <th>{t('bil.number')}</th><th>{t(`bil.partner.${direction}`)}</th><th className="col-fecha">{t('bil.issue')}</th>
              <th className="col-fecha">{t('bil.due')}</th><th className="num">{t('pay.amount')}</th><th>{t('bil.status.label')}</th><th />
            </tr></thead>
            <tbody>
              {list.map((b) => (
                <Fragment key={b.id}>
                  <tr className={b.status === 'cancelled' ? 'anulada' : ''}>
                    <td>
                      <button type="button" className="enlace" aria-expanded={open === b.id} onClick={() => setOpen(open === b.id ? null : b.id)}>
                        {t(`bil.instrument.${b.instrument}`)} {b.bill_no}
                      </button>
                    </td>
                    <td>{b.business_partners?.name}</td>
                    <td>{shortDate(b.issue_date)}</td>
                    <td>{shortDate(b.due_date)}{isOverdue(b, today) && <span className="aviso"> · {t('bil.overdue')}</span>}</td>
                    <td className="num">{m(Number(b.amount) + Number(b.expenses))}</td>
                    <td><span className={`chip-efecto ${b.status}`}>{t(`bil.status.${b.direction === 'payable' && b.status === 'portfolio' ? 'toPay' : b.status}`)}</span></td>
                    <td><div className="acciones-linea">
                      {!readOnly && billActions(b).map((k, i) => (
                        <Fragment key={k}>{i > 0 && ' · '}
                          <button type="button" className="enlace" onClick={() => start(b, k)}>{t(`bil.action.${k === 'undo' && b.status === 'portfolio' ? 'cancel' : k}`)}</button>
                        </Fragment>
                      ))}
                      {b.status === 'collection' && <small> · {t('bil.inRemittance')}</small>}
                    </div></td>
                  </tr>
                  {open === b.id && (
                    <tr className="detalle"><td colSpan={7}>
                      <ol className="historia-efecto">
                        {events.filter((e) => e.bill_id === b.id).map((e) => (
                          <li key={e.seq} className={e.undone_on ? 'deshecho' : ''}>
                            {shortDate(e.event_date)} · {t(`bil.event.${e.event}`)}
                            {Number(e.fee) > 0 && ` · ${t('bil.fee')} ${m(e.fee)}${e.charged ? ` (${t('bil.charged')})` : ''}`}
                            {e.undone_on && ` · ${t('bil.undone')} ${shortDate(e.undone_on)}`}
                          </li>
                        ))}
                      </ol>
                    </td></tr>
                  )}
                  {act?.bill.id === b.id && (
                    <tr className="detalle"><td colSpan={7}>
                      <div className="formulario tre-ficha">
                        <h4>{t(`bil.action.${act.kind === 'undo' && b.status === 'portfolio' ? 'cancel' : act.kind}`)} · {t(`bil.instrument.${b.instrument}`)} {b.bill_no}</h4>
                        <label>{t('date')}<DateField value={act.date} company={company} id="efecto-fecha" onChange={(d) => setAct({ ...act, date: d })} /></label>
                        {needsCash && (
                          <label>{t('bil.cash')}
                            <select value={act.cash} onChange={(e) => setAct({ ...act, cash: e.target.value })}>
                              {cash.map((a) => <option key={a.account_no} value={a.account_no}>{a.account_no} · {a.name}</option>)}
                            </select>
                          </label>
                        )}
                        {feeAllowed && <label>{t(act.kind === 'unpaid' ? 'bil.returnFee' : 'bil.fee')}<input inputMode="decimal" value={act.fee} placeholder="0" onChange={(e) => setAct({ ...act, fee: e.target.value })} /></label>}
                        {act.kind === 'unpaid' && feeAllowed && (
                          <label className="casilla"><input type="checkbox" checked={act.charge} onChange={(e) => setAct({ ...act, charge: e.target.checked })} /> {t('bil.charge')}</label>
                        )}
                        {act.kind === 'undo' && <label>{t('bil.reason')}<input value={act.reason} onChange={(e) => setAct({ ...act, reason: e.target.value })} /></label>}
                        <p className="ayuda ancho-completo">{t(`bil.help.${act.kind}`)}{act.kind === 'unpaid' && ` ${t('bil.help.unpaidNext')}`}</p>
                        <div className="botones">
                          <button type="button" disabled={busy || !act.date || (needsCash && !act.cash)} onClick={run}>{t('bil.confirm')}</button>
                          <button type="button" className="secundario" onClick={() => setAct(null)}>{t('cancel')}</button>
                        </div>
                      </div>
                    </td></tr>
                  )}
                </Fragment>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </section>
  )
}

function Remittances({ company, readOnly }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const m = (v) => `${money(v, language)} €`
  const today = workDate(company)
  const { bills, events, remittances, cash, error, load } = useBillsData(company)
  const banks = cash.filter((a) => a.account_no.startsWith('572'))
  const [form, setForm] = useState(null)        // { bank, date, ids }
  const [busy, setBusy] = useState(false)
  const candidates = remittable(bills)
  const sel = remitSelection(bills, form?.ids ?? [])

  async function remit() {
    setBusy(true)
    const { data, error: e } = await supabase.rpc('remit_bills', { p_company: company.id, p_bank_account_no: form.bank, p_date: form.date, p_bills: form.ids }).single()
    setBusy(false)
    if (e) return notice.error(e, { company })
    notice.success({ title: t('bil.remitted').replace('{n}', sel.n).replace('{a}', m(sel.total)),
                     lines: [t('tre.entryNo').replace('{n}', data.entry_no), t('bil.remittedHelp')] })
    setForm(null)
    load()
  }
  async function undo(r) {
    setBusy(true)
    const { data, error: e } = await supabase.rpc('undo_remittance', { p_remittance: r.id, p_date: null, p_reason: null })
    setBusy(false)
    if (e) return notice.error(e, { company })
    notice.success({ title: t('bil.remittanceUndone'), lines: [t('tre.entryNo').replace('{n}', data)] })
    load()
  }
  // Los efectos de cada remesa: los que la remesaron (aunque luego se deshiciera)
  const billsOf = (r) => events.filter((e) => e.event === 'remit' && e.entry_id === r.entry_id).map((e) => bills.find((b) => b.id === e.bill_id)).filter(Boolean)

  return (
    <section className="tarjeta">
      <h2>{t('bil.remTitle')}</h2>
      <p className="ayuda">{t('bil.remIntro')}</p>
      <ErrorBox error={error} company={company} />
      {!readOnly && !form && (
        <div className="fila-formulario">
          <button type="button" disabled={candidates.length === 0 || banks.length === 0}
                  onClick={() => setForm({ bank: banks[0]?.account_no ?? '', date: today, ids: [] })}>+ {t('bil.newRemittance')}</button>
          {candidates.length === 0 && <span className="ayuda">{t('bil.noCandidates')}</span>}
          {banks.length === 0 && <span className="aviso">⚠ {t('rec.noBanks')}</span>}
        </div>
      )}
      {form && (
        <div className="formulario tre-ficha">
          <h4>{t('bil.newRemittance')}</h4>
          <label>{t('rec.bank')}
            <select value={form.bank} onChange={(e) => setForm({ ...form, bank: e.target.value })}>
              {banks.map((b) => <option key={b.account_no} value={b.account_no}>{b.account_no} · {b.name}</option>)}
            </select>
          </label>
          <label>{t('date')}<DateField value={form.date} company={company} id="remesa-fecha" onChange={(d) => setForm({ ...form, date: d })} /></label>
          <div className="ancho-completo tabla-ancha" tabIndex={0} role="region" aria-label={t('bil.title')}>
            <table className="informe">
              <thead><tr><th className="col-estado" /><th>{t('bil.number')}</th><th>{t('bil.partner.receivable')}</th><th className="col-fecha">{t('bil.due')}</th><th className="num">{t('pay.amount')}</th></tr></thead>
              <tbody>
                {candidates.map((b) => (
                  <tr key={b.id}>
                    <td><input type="checkbox" aria-label={b.bill_no} checked={form.ids.includes(b.id)}
                               onChange={() => setForm({ ...form, ids: form.ids.includes(b.id) ? form.ids.filter((x) => x !== b.id) : [...form.ids, b.id] })} /></td>
                    <td>{t(`bil.instrument.${b.instrument}`)} {b.bill_no}</td>
                    <td>{b.business_partners?.name}</td>
                    <td>{shortDate(b.due_date)}</td>
                    <td className="num">{m(b.amount)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          <p className="ayuda ancho-completo"><strong>{t('bil.entry')}</strong> 4312… D {m(sel.total)} / 4310… H {m(sel.total)} · {t('bil.remEntryHelp')}</p>
          <div className="botones">
            <button type="button" disabled={busy || sel.n === 0 || !form.bank} onClick={remit}>{t('bil.remit')} {sel.n > 0 && `(${sel.n} · ${m(sel.total)})`}</button>
            <button type="button" className="secundario" onClick={() => setForm(null)}>{t('cancel')}</button>
          </div>
        </div>
      )}
      {remittances.length === 0 ? <Empty text={t('bil.noRemittances')} /> : (
        <div className="tabla-ancha" tabIndex={0} role="region" aria-label={t('bil.remTitle')}>
          <table className="informe">
            <thead><tr><th className="col-fecha">{t('date')}</th><th>{t('rec.bank')}</th><th>{t('bil.bills')}</th><th className="num">{t('pay.amount')}</th><th>{t('bil.status.label')}</th><th /></tr></thead>
            <tbody>
              {remittances.map((r) => {
                const list = billsOf(r)
                const live = !r.cancelled_on
                const canUndo = live && list.every((b) => b.status === 'collection')
                return (
                  <tr key={r.id} className={live ? '' : 'anulada'}>
                    <td>{shortDate(r.remit_date)}</td>
                    <td>{r.gl_accounts?.account_no} · {r.gl_accounts?.name}</td>
                    <td>{list.map((b) => b.bill_no).join(', ')}</td>
                    <td className="num">{m(list.reduce((s, b) => s + Number(b.amount), 0))}</td>
                    <td>{live ? t('bil.remLive') : `${t('bil.undone')} ${shortDate(r.cancelled_on)}`}</td>
                    <td>{!readOnly && canUndo && <button type="button" className="enlace" disabled={busy} onClick={() => undo(r)}>{t('bil.undoRemittance')}</button>}</td>
                  </tr>
                )
              })}
            </tbody>
          </table>
        </div>
      )}
    </section>
  )
}
