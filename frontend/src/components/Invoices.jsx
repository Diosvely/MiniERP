import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { companyPath } from '../router'
import Link from './Link'
import InvoiceForm from './InvoiceForm'
import Empty from './Empty'
import ErrorBox from './ErrorBox'
import InvoiceFx from './InvoiceFx'
import { fcText, rateText } from '../fx'

// Facturas recibidas y emitidas: formulario de registro + libro registro
export default function Invoices({ company, readOnly }) {
  const { t, language } = useI18n()
  const [invoiceType, setInvoiceType] = useState('purchase')
  const [invoices, setInvoices] = useState([])
  const [open, setOpen] = useState({})   // estado de cobro / pago de cada factura (partidas abiertas, 0035)
  const [fx, setFx] = useState({})       // v0.91.0 · las facturas en divisa: divisa, tipo inicial y en libros, pendiente
  const [fxOpen, setFxOpen] = useState(null)   // la ficha de divisa abierta
  const [related, setRelated] = useState({})   // v0.98.0 · las facturas con parte vinculada: valor razonable y diferencia
  const [error, setError] = useState('')

  // v0.88.0 · leer (sin tocar el estado) y enseñar, por separado: el efecto solo pone en marcha la lectura
  const read = () => supabase.from('v_invoices').select('*')
    .eq('company_id', company.id).eq('invoice_type', invoiceType)
    .order('posting_date', { ascending: false }).order('invoice_no', { ascending: false })
  async function show({ data, error }) {
    if (error) setError(error.message)
    else {
      setError('')
      // v1.21.4: dentro del mismo día, por número (como texto, la 10000 iría antes que la 9999)
      setInvoices([...data].sort((a, b) => b.posting_date.localeCompare(a.posting_date) || b.invoice_no.localeCompare(a.invoice_no, 'es', { numeric: true })))
    }
    // Si la 0035 aún no está en Supabase, la lista se ve igual, solo que sin el estado
    const o = await supabase.rpc('open_items', { p_company: company.id })
    if (!o.error) setOpen(Object.fromEntries((o.data ?? []).map((x) => [x.invoice_id, x])))
    // v0.91.0 · si la 0130 aún no está en Supabase, la lista se ve igual, solo que sin la divisa
    const f = await supabase.from('invoices').select('id, currency_code, fx_rate, book_fx_rate, total_amount_fc')
      .eq('company_id', company.id).eq('invoice_type', invoiceType).neq('currency_code', 'EUR')
    if (!f.error) setFx(Object.fromEntries((f.data ?? []).map((x) => [x.id, x])))
    // v0.98.0 · si la 0137 aún no está en Supabase, igual
    const r = await supabase.from('related_party_operations').select('invoice_id, fair_value, difference').eq('company_id', company.id)
    if (!r.error) setRelated(Object.fromEntries((r.data ?? []).map((x) => [x.invoice_id, x])))
  }
  const load = () => read().then(show)

  useEffect(() => { load() }, [company.id, invoiceType])   // eslint-disable-line react-hooks/exhaustive-deps -- load solo depende de la empresa y del tipo de factura

  return (
    <>
      <nav className="pestanas">
        {['purchase', 'sale'].map((ty) => (
          <button key={ty} type="button" className={invoiceType === ty ? 'activa' : ''} onClick={() => setInvoiceType(ty)}>
            {t(`invoiceTypePlural.${ty}`)}
          </button>
        ))}
      </nav>

      {!readOnly && <InvoiceForm company={company} invoiceType={invoiceType} invoices={invoices} onPosted={load} />}

      <section className="tarjeta">
        <h2>{t(`invoiceRegister.${invoiceType}`)} ({invoices.length})</h2>
        <ErrorBox error={error} company={company} />
        {invoices.length === 0 && (
          <Empty icon="🧾" text={t('noInvoices')} help={readOnly ? null : t('emptyInvoicesHelp')} />
        )}
        <ul>
          {invoices.map((i) => (
            <li key={i.id}>
              <strong>
                <span className="codigo">{i.invoice_no}</span>
                {i.external_document_no && `${i.external_document_no} · `}{i.partner_name}
                {i.document_kind === 'credit_memo' && <span className="insignia">{t('kind.credit_memo')}</span>}
              </strong>
              <span>
                {i.invoice_date}{i.operation_date && i.operation_date !== i.invoice_date && ` · ${t('opd.line').replace('{d}', shortDate(i.operation_date))}`} · {t('taxBase')} {money(i.total_base, language)} · {t('taxAmount')} {money(i.total_tax, language)}
                {' · '}<strong>{money(i.total_amount, language)}</strong>
                {i.reverse_charge_sale && ` · ${t('ret.inv.reverseShort')}`}
                {Number(i.withholding_amount) !== 0 && ` · ${t('withholding')} ${money(i.withholding_amount, language)} · ${invoiceType === 'purchase' ? t('amountToPay') : t('amountToCollect')} ${money(i.amount_due, language)}`}
                {Number(i.retention_amount) > 0 && ` · ${t('ret.inv.line').replace('{a}', money(i.retention_amount, language)).replace('{d}', shortDate(i.retention_due_date))}`}
                {Number(i.outlay_amount) > 0 && ` · ${t('srv.inv.line').replace('{a}', money(i.outlay_amount, language)).replace('{b}', money(i.amount_due, language))}`}
                {related[i.id] && ` · ${t('rel.line').replace('{f}', money(related[i.id].fair_value, language)).replace('{d}', money(Math.abs(related[i.id].difference), language))}`}
                {i.contract_code && ` · ${t('ret.inv.contract')} ${i.contract_code}`}
                {' · '}{t('entry')} <Link to={companyPath(company.id, `asiento/${i.fiscal_year}/${i.entry_no}`)} className="num-asiento">{i.entry_no}</Link>
                {i.document_kind === 'credit_memo' && ` · ${t('corrects')} ${i.corrected_reference ?? i.corrected_invoice_no ?? '—'}`}
                {i.correction_cause && ` · ${t(`txe.causes.${i.correction_cause}`)} · ${t('txe.receivedLine').replace('{d}', shortDate(i.received_on ?? i.invoice_date))}`}
              </span>
              {open[i.id] && <InvoiceStatus item={open[i.id]} type={invoiceType} company={company} t={t} language={language} />}
              {fx[i.id] && (
                <span className="divisa-linea">
                  <span className="insignia divisa">{fx[i.id].currency_code}</span>{' '}
                  {t('fx.badge').replace('{a}', fcText(fx[i.id].total_amount_fc, fx[i.id].currency_code, language)).replace('{r}', rateText(fx[i.id].fx_rate, language))}
                  {Number(fx[i.id].book_fx_rate) !== Number(fx[i.id].fx_rate) && ` · ${t('fx.bookRate').replace('{r}', rateText(fx[i.id].book_fx_rate, language))}`}
                  {' · '}<button type="button" className="enlace pequeno" aria-expanded={fxOpen === i.id}
                                 onClick={() => setFxOpen(fxOpen === i.id ? null : i.id)}>{t(fxOpen === i.id ? 'fx.hideHistory' : 'fx.history')}</button>
                </span>
              )}
              {fxOpen === i.id && fx[i.id] && <InvoiceFx invoice={{ ...i, ...fx[i.id] }} company={company} />}
            </li>
          ))}
        </ul>
      </section>
    </>
  )
}

// Estado de la factura: cobrada / pagada, parcial o pendiente (con vencimiento); enlace a Cobros y pagos
function InvoiceStatus({ item, type, company, t, language }) {
  const paid = item.status === 'paid'
  const credit = item.status === 'credit'   // v1.21.5: rectificada después de pagarla, falta que devuelvan el dinero
  const label = t(`invStatus.${item.status}.${type}`)
  return (
    <span className={`estado-factura ${item.status}`}>
      <span className="insignia">{label}</span>
      {!paid && <> {t(credit ? 'rfd.left' : 'pay.pending')}: <strong>{money(Math.abs(item.pending), language)}</strong>{!credit && <> · {t('invStatus.due')} {shortDate(item.due_date)}</>}
        {item.days_overdue > 0 && <span className="vencida"> · {t('pay.overdue').replace('{d}', item.days_overdue)}</span>}
        {' · '}<Link to={companyPath(company.id, 'payments')} className="enlace">{t(credit ? 'rfd.go' : type === 'purchase' ? 'invStatus.toPay' : 'invStatus.toCollect')} →</Link></>}
    </span>
  )
}
