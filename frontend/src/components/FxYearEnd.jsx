import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { useNotice } from '../notice'
import { money, shortDate } from '../format'
import { fcText, parseRate, rateText } from '../fx'
import ErrorBox from './ErrorBox'

// v0.91.0 · Paso 12 del asistente de cierre: «Tipos de cambio al 31-12» (ADR 0102). Quien estudia escribe el tipo de
// cierre de cada divisa viva, ve la vista previa de las diferencias (erp.fx_year_end_preview) y confirma
// (erp.fx_year_end). Solo los cobros y pagos pendientes (partidas monetarias); el anticipo, no.
export default function FxYearEnd({ company, endDate, closed, readOnly, onDone }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [rows, setRows] = useState([])
  const [rates, setRates] = useState({})        // { USD: '1,08' }
  const [confirming, setConfirming] = useState(null)   // 'post' | 'undo'
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const m = (v) => money(v, language)

  const parsed = Object.fromEntries(Object.entries(rates).map(([c, v]) => [c, parseRate(v)]).filter(([, v]) => v))
  const key = JSON.stringify(parsed)
  // v0.88.0 · leer (sin tocar el estado) y enseñar, por separado
  const read = () => supabase.rpc('fx_year_end_preview', { p_company: company.id, p_date: endDate, p_rates: parsed })
  function show({ data, error }) {
    if (error) { setRows([]); return setError(error.code === 'PGRST202' ? '' : error.message) }
    setError(''); setRows(data ?? [])
  }
  const load = () => read().then(show)
  useEffect(() => { load() }, [company.id, endDate, key])   // eslint-disable-line react-hooks/exhaustive-deps -- load lee la empresa, la fecha y los tipos

  const currencies = [...new Set(rows.map((r) => r.currency_code))]
  const done = rows.length > 0 && rows.every((r) => r.done)
  const ready = !done && currencies.length > 0 && currencies.every((c) => parsed[c])
  const gain = rows.reduce((s, r) => s + (Number(r.difference) > 0 ? Number(r.difference) : 0), 0)
  const loss = rows.reduce((s, r) => s + (Number(r.difference) < 0 ? -Number(r.difference) : 0), 0)

  async function post() {
    setBusy(true); setError('')
    const { data, error } = await supabase.rpc('fx_year_end', { p_company: company.id, p_date: endDate, p_rates: parsed })
    setBusy(false); setConfirming(null)
    if (error) return notice.error(error, { company })
    notice.success({ title: t('fx.ye.done'), lines: [t('fx.ye.doneHelp').replace('{g}', m(data.gain ?? 0)).replace('{l}', m(data.loss ?? 0))
      .replace('{n}', (data.currencies ?? []).map((c) => c.entry_no).filter(Boolean).join(', ') || '—')] })
    load(); onDone?.()
  }
  async function undo() {
    setBusy(true); setError('')
    const { error } = await supabase.rpc('fx_year_end_undo', { p_company: company.id, p_date: endDate })
    setBusy(false); setConfirming(null)
    if (error) return notice.error(error, { company })
    notice.success({ title: t('fx.ye.undone'), lines: [] })
    load(); onDone?.()
  }

  const confirmBox = (text, action, label) => (
    <div className="anular" role="alertdialog" aria-label={text}>
      <p>{text}</p>
      <div className="fila">
        <button type="button" className="secundario" onClick={() => setConfirming(null)}>{t('cancel')}</button>
        <button type="button" disabled={busy} onClick={action}>{label}</button>
      </div>
    </div>
  )

  return (
    <section className="tarjeta cierre-divisa" id="tipos-de-cambio">
      <h2>{t('fx.ye.title')}</h2>
      <p className="ayuda">{t('fx.ye.intro')}</p>
      <div className="monetaria">
        <strong>{t('fx.ye.monetaryTitle')}</strong>
        <ul>
          <li>{t('fx.ye.monetary')}</li>
          <li>{t('fx.ye.nonMonetary')}</li>
        </ul>
        <p className="ayuda">{t('fx.ye.example')}</p>
      </div>
      <ErrorBox error={error} company={company} />
      {rows.length === 0 ? <p className="ayuda">{t('fx.ye.noItems').replace('{d}', shortDate(endDate))}</p> : (
        <>
          {!done && (
            <div className="rejilla-cabecera">
              {currencies.map((c) => (
                <label key={c}>{t('fx.ye.rateFor').replaceAll('{c}', c)}
                  <input inputMode="decimal" placeholder={t('fx.ratePlaceholder')} value={rates[c] ?? ''} disabled={readOnly || closed}
                         className={rates[c] && !parsed[c] ? 'invalido' : ''} onChange={(e) => setRates({ ...rates, [c]: e.target.value })} />
                </label>
              ))}
            </div>
          )}
          {!done && <p className="ayuda">{t('fx.rateHelp').replaceAll('{c}', currencies.join(', '))}</p>}
          <h3>{done ? t('fx.ye.posted') : t('fx.ye.previewTitle')}</h3>
          <div className="tabla-scroll">
            <table className="vista-previa">
              <thead>
                <tr>
                  <th>{t('fx.ye.col.invoice')}</th><th>{t('fx.ye.col.partner')}</th><th className="num">{t('fx.ye.col.pending')}</th>
                  <th className="num">{t('fx.ye.col.bookRate')}</th><th className="num">{t('fx.ye.col.book')}</th>
                  <th className="num">{t('fx.ye.col.newRate')}</th><th className="num">{t('fx.ye.col.newEur')}</th><th className="num">{t('fx.ye.col.diff')}</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((r) => {
                  const d = Number(r.difference)
                  return (
                    <tr key={r.invoice_id}>
                      <td><span className="codigo">{r.external_document_no ?? r.invoice_no}</span></td>
                      <td>{r.partner_name}</td>
                      <td className="num">{fcText(r.pending_fc, r.currency_code, language)}</td>
                      <td className="num">{rateText(r.book_rate, language)}</td>
                      <td className="num">{m(r.book_eur)}</td>
                      <td className="num">{r.new_rate ? rateText(r.new_rate, language) : '—'}</td>
                      <td className="num">{r.new_eur != null ? m(r.new_eur) : '—'}</td>
                      <td className={`num ${d > 0 ? 'positivo' : d < 0 ? 'negativo' : ''}`}>
                        {r.difference == null ? '—' : `${d > 0 ? '+' : d < 0 ? '−' : ''}${m(Math.abs(d))}${d ? ` (${d > 0 ? '768' : '668'})` : ''}`}
                      </td>
                    </tr>
                  )
                })}
              </tbody>
            </table>
          </div>
          {(ready || done) && <p className="resumen-divisa"><strong>{t('fx.ye.totals').replace('{g}', m(gain)).replace('{l}', m(loss))}</strong></p>}
          {company.case_key && <p className="ayuda">{t('fx.ye.fictitious')}</p>}
          {!readOnly && !closed && !done && (confirming === 'post'
            ? confirmBox(t('fx.ye.confirm'), post, t('fx.ye.post').replace('{d}', shortDate(endDate)))
            : <button type="button" disabled={!ready || busy} onClick={() => setConfirming('post')}>{t('fx.ye.post').replace('{d}', shortDate(endDate))}</button>)}
          {!readOnly && !closed && done && (confirming === 'undo'
            ? confirmBox(t('fx.ye.undoConfirm'), undo, t('fx.ye.undo'))
            : <button type="button" className="secundario" disabled={busy} onClick={() => setConfirming('undo')}>{t('fx.ye.undo')}</button>)}
        </>
      )}
    </section>
  )
}
