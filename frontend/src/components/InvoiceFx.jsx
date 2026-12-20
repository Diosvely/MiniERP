import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { companyPath } from '../router'
import { fcText, rateText } from '../fx'
import Link from './Link'
import ErrorBox from './ErrorBox'

// v0.91.0 · La ficha de una factura en divisa (ADR 0102): su divisa, el tipo inicial, el tipo en libros y las
// diferencias que ha tenido (cada cobro o pago, y cada cierre). La historia la da erp.invoice_fx_history.
export default function InvoiceFx({ invoice, company }) {
  const { t, language } = useI18n()
  const [rows, setRows] = useState([])
  const [error, setError] = useState('')
  const c = invoice.currency_code

  // v0.88.0 · leer (sin tocar el estado) y enseñar, por separado
  const read = () => supabase.rpc('invoice_fx_history', { p_invoice: invoice.id })
  function show({ data, error }) {
    if (error) return setError(error.message)
    setError(''); setRows(data ?? [])
  }
  useEffect(() => { read().then(show) }, [invoice.id])   // eslint-disable-line react-hooks/exhaustive-deps -- read solo depende de la factura

  const diff = (d) => {
    const v = Number(d)
    if (!v) return <span className="ayuda">{t('fx.noDiff')}</span>
    return <span className={v > 0 ? 'positivo' : 'negativo'}>{v > 0 ? '+' : '−'}{money(Math.abs(v), language)} · {t(v > 0 ? 'fx.gain' : 'fx.loss')}</span>
  }

  return (
    <div className="ficha-divisa">
      <h3>{t('fx.historyTitle').replace('{c}', c)}</h3>
      <p className="ayuda">{t('fx.historyIntro')}</p>
      <dl className="datos-divisa">
        <div><dt>{t('fx.currency')}</dt><dd>{c}</dd></div>
        <div><dt>{t('fx.initialRate')}</dt><dd>1 € = {rateText(invoice.fx_rate, language)} {c}</dd></div>
        <div><dt>{t('fx.bookRateLabel')}</dt><dd>1 € = {rateText(invoice.book_fx_rate, language)} {c}</dd></div>
      </dl>
      <ErrorBox error={error} company={company} />
      <div className="tabla-scroll">
        <table>
          <thead>
            <tr>
              <th>{t('fx.col.date')}</th><th>{t('fx.col.what')}</th><th className="num">{t('fx.col.rate')}</th>
              <th className="num">{t('fx.col.fc')}</th><th className="num">{t('fx.col.eur')}</th><th>{t('fx.col.diff')}</th><th>{t('fx.col.entry')}</th>
            </tr>
          </thead>
          <tbody>
            {rows.map((r, k) => (
              <tr key={k}>
                <td>{shortDate(r.event_date)}</td>
                <td>{t(`fx.kind.${r.kind}`)}</td>
                <td className="num">{rateText(r.rate, language)}</td>
                <td className="num">{fcText(r.amount_fc, c, language)}</td>
                <td className="num">{money(r.amount_eur, language)}</td>
                <td>{r.kind === 'invoice' ? '' : diff(r.difference)}</td>
                <td>{r.entry_no && <Link to={companyPath(company.id, `asiento/${String(r.event_date).slice(0, 4)}/${r.entry_no}`)} className="num-asiento">{r.entry_no}</Link>}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </div>
  )
}
