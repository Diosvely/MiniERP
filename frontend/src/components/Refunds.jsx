import { useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { workDate } from '../workDate'
import { cents, linkCandidates, previewEntry } from '../payments'
import DateField from './DateField'
import ErrorBox from './ErrorBox'

// v1.21.5 · DINERO QUE FALTA POR DEVOLVER (ADR 0136): facturas pagadas o cobradas que después se rectificaron.
// Se registra la devolución contra la factura, o se une a ella un asiento que ya se hizo a mano.
export default function Refunds({ company, type, items, payments, cashAccounts, readOnly, onDone }) {
  const { t, language } = useI18n()
  const [open, setOpen] = useState('')             // factura cuyo formulario está abierto
  const [form, setForm] = useState(null)           // { amount, date, cash }
  const [candidates, setCandidates] = useState(null)   // null = registrar · lista = vincular
  const [entry, setEntry] = useState('')
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)
  const m = (v) => money(v, language)
  const vendor = type === 'payment'
  const item = items.find((i) => i.invoice_id === open)
  const amount = cents(form?.amount) / 100
  const left = item ? -Number(item.pending) : 0
  const valid = amount > 0 && cents(amount) <= cents(left)

  function choose(i) {
    setError(''); setCandidates(null); setEntry('')
    if (open === i.invoice_id) return setOpen('')
    setOpen(i.invoice_id)
    setForm({ amount: String(-Number(i.pending)).replace('.', language === 'en' ? '.' : ','), date: workDate(company),
              cash: cashAccounts.find((a) => a.account_no.startsWith('572'))?.account_no ?? cashAccounts[0]?.account_no ?? '' })
  }

  // El dinero devuelto mueve la cuenta del tercero en el lado contrario al de un pago o un cobro
  async function openLink() {
    setError(''); setEntry('')
    const { data, error: e } = await supabase.from('v_general_journal')
      .select('entry_id, fiscal_year, entry_no, posting_date, description, debit, credit, source')
      .eq('company_id', company.id).eq('account_no', item.partner_account_no).order('posting_date', { ascending: false }).limit(200)
    if (e) return setError(e.message)
    const linked = new Set(payments.filter((p) => p.linked && !p.cancel_entry_no && !p.cancelled_on).map((p) => `${p.fiscal_year}/${p.entry_no}`))
    setCandidates(linkCandidates(data ?? [], vendor ? 'collection' : 'payment', linked))
  }

  async function post() {
    setError(''); setBusy(true)
    const { data, error: e } = await supabase.rpc('post_refund', { p: {
      company_id: company.id, partner_id: item.partner_id, payment_date: form.date, cash_account_no: form.cash,
      entry_id: candidates ? entry : null, applications: [{ invoice_id: open, amount }] } }).single()
    setBusy(false)
    if (e) return setError(e.message)
    setOpen(''); setCandidates(null)
    onDone(t(candidates ? 'rfd.linked' : 'rfd.posted').replace('{a}', m(amount)).replace('{n}', data.entry_no))
  }

  return (
    <section className="tarjeta pagos devoluciones">
      <h2>{t(vendor ? 'rfd.titleVendor' : 'rfd.titleCustomer')}</h2>
      <p className="ayuda">{t(vendor ? 'rfd.introVendor' : 'rfd.introCustomer')}</p>
      <ErrorBox error={error} company={company} />
      <ul className="partidas">
        {items.map((i) => (
          <li key={i.invoice_id} className={open === i.invoice_id ? 'marcada' : ''}>
            <div className="partida-info">
              <strong>{i.partner_name}</strong>
              <span>{t('pay.invoice')} {i.external_document_no ?? i.invoice_no} · {shortDate(i.invoice_date)}</span>
            </div>
            <span className="partida-pendiente">{m(-i.pending)}</span>
            {!readOnly && <button type="button" className="secundario" aria-expanded={open === i.invoice_id} onClick={() => choose(i)}>
              {t(open === i.invoice_id ? 'cancel' : vendor ? 'rfd.openVendor' : 'rfd.openCustomer')}
            </button>}
          </li>
        ))}
      </ul>
      {item && !readOnly && (
        <div className="vincular">
          <h3>{t(vendor ? 'rfd.formVendor' : 'rfd.formCustomer').replace('{n}', item.partner_name)}</h3>
          <div className="rejilla-cabecera">
            <label>{t('pay.amount')}
              <input inputMode="decimal" value={form.amount} className={valid ? '' : 'invalido'} onChange={(e) => setForm({ ...form, amount: e.target.value })} />
            </label>
            {!candidates && <>
              <label>{t('date')}<DateField value={form.date} company={company} id="devolucion-fecha" onChange={(d) => setForm((f) => ({ ...f, date: d }))} /></label>
              <label>{t(vendor ? 'rfd.into' : 'rfd.from')}
                <select value={form.cash} onChange={(e) => setForm({ ...form, cash: e.target.value })}>
                  {cashAccounts.map((a) => <option key={a.account_no} value={a.account_no}>{a.account_no} · {a.name}</option>)}
                </select>
              </label>
            </>}
          </div>
          {!valid && <p className="aviso">⚠ {t('rfd.amount').replace('{a}', m(left))}</p>}
          {candidates ? (candidates.length === 0 ? <p>{t('pay.linkNone')}</p> : (
            <ul className="lista-radio">
              {candidates.map((c) => (
                <li key={c.entry_id}>
                  <label className="opcion">
                    <input type="radio" name="vincular-devolucion" checked={entry === c.entry_id} onChange={() => setEntry(c.entry_id)} />
                    {t('entry')} {c.entry_no} · {shortDate(c.date)} · {c.description} · <strong>{m(c.amount)}</strong>
                    {c.linked && <span className="insignia">{t('pay.alreadyLinked')}</span>}
                  </label>
                </li>
              ))}
            </ul>
          )) : valid && form.cash && (
            <div className="vista-asiento" aria-live="polite">
              <strong>{t('pay.preview')}</strong>
              {previewEntry(vendor ? 'collection' : 'payment', item.partner_account_no, form.cash, amount).map((l) => (
                <span key={l.account_no}><span className="codigo">{l.account_no}</span> {l.debit ? `${t('debit')} ${m(l.debit)}` : `${t('credit')} ${m(l.credit)}`}</span>
              ))}
            </div>
          )}
          <div className="fila-botones">
            <button type="button" disabled={!valid || busy || (candidates ? !entry : !form.cash)} onClick={post}>{t(candidates ? 'pay.link' : 'rfd.post').replace('{a}', m(amount))}</button>
            {candidates ? <button type="button" className="secundario" onClick={() => setCandidates(null)}>{t('rfd.back')}</button>
              : <button type="button" className="secundario" onClick={openLink}>{t('pay.linkOpen')}</button>}
          </div>
        </div>
      )}
    </section>
  )
}
