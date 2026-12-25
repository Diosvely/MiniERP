import { useState } from 'react'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { useNotice } from '../notice'
import { supabase } from '../supabase'
import { intText, useRpc } from '../retailKit'
import { toNumber } from '../daily'
import { Confirm } from './Retail'
import { Broken } from './Today'

// v1.8.0 · «COBRAR CON TARJETA VIRTUAL» (ADR 0119): la agencia ya cobró al cliente y paga al hotel el precio neto con una tarjeta. Al lado,
// la misma estancia si el cliente pagara en el hotel. Las cuentas son de SQL (erp.virtual_card_preview y erp.charge_virtual_card, 0144)
const ROWS = ['revenue', 'commission', 'fee', 'result', 'tax', 'invoice', 'bank']

export function ChargeCard({ company, stay, onDone, onClose }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [fee, setFee] = useState('1,5')
  const [date, setDate] = useState(stay.check_out)
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  const pct = toNumber(fee), ok = pct >= 0 && pct < 100
  const { data: x, error, loaded } = useRpc('virtual_card_preview', { p_stay: stay.id, p_fee_pct: ok ? pct : 0 }, [stay.id, ok ? pct : 0])
  const eur = (v) => `${money(v, language)} €`
  async function run() {
    setBusy(true)
    const { data, error: failed } = await supabase.rpc('charge_virtual_card', { p_stay: stay.id, p_date: date, p_fee_pct: pct })
    setBusy(false); setConfirming(false)
    if (failed) return notice.error(failed, { company })
    notice.success({ title: t('vc.done').replace('{c}', stay.code), lines: [t('vc.doneInvoice').replace('{n}', data.invoice_no).replace('{a}', eur(data.total)), t('vc.doneBank').replace('{b}', eur(data.bank)).replace('{f}', eur(data.fee)).replace('{e}', data.entry_no)] })
    onDone()
  }
  if (error) return <Broken title={t('vc.title').replace('{c}', stay.code)} error={error} company={company} />
  if (!loaded) return null
  const sign = (k, v) => (['commission', 'fee'].includes(k) && Number(v) > 0 ? `−${money(v, language)}` : money(v, language))
  return (
    <section className="tarjeta ancho tarjeta-virtual">
      <h2>{t('vc.title').replace('{c}', stay.code)}</h2>
      <p>{t('vc.say').replace('{p}', x.partner).replace('{n}', intText(x.nights, language)).replace('{r}', money(x.price, language)).replace('{q}', String(Number(x.commission_pct)).replace('.', language === 'en' ? '.' : ',')).replace('{t}', money(x.net_price, language))}</p>
      {!x.charged && <div className="parte-campos cupo-campos">
        <label>{t('vc.date')}<input type="date" value={date} min={stay.check_out} onChange={(e) => { if (e.target.value) { setConfirming(false); setDate(e.target.value) } }} /></label>
        <label>{t('vc.feePct')}<input inputMode="decimal" value={fee} aria-invalid={!ok} onChange={(e) => { setConfirming(false); setFee(e.target.value) }} /></label>
      </div>}
      <h3>{t('vc.compare')}</h3>
      <table className="tabla salida-tabla tarjeta-comparar">
        <thead><tr><th /><th className="num">{t('vc.card')}</th><th className="num">{t('vc.hotel')}</th></tr></thead>
        <tbody>{ROWS.map((k) => (
          <tr key={k} className={['result', 'bank'].includes(k) ? 'total' : ''}><th scope="row">{t(`vc.row.${k}`)}</th><td className="num">{sign(k, x.virtual_card[k])}</td><td className="num">{sign(k, x.hotel[k])}</td></tr>))}</tbody>
      </table>
      <p className="leccion">{t('vc.lesson').replace('{d}', eur(Math.abs(Number(x.hotel.result) - Number(x.virtual_card.result))))}</p>
      <p className="nota-fuente">{t('vc.note')}</p>
      {x.charged && <p><strong>{t('vc.charged')}</strong></p>}
      {confirming
        ? <Confirm busy={busy} label={t('vc.go')} onCancel={() => setConfirming(false)} onOk={run}
            text={t('vc.confirm').replace('{a}', eur(x.virtual_card.invoice)).replace('{p}', x.partner).replace('{d}', shortDate(date)).replace('{b}', eur(x.virtual_card.bank)).replace('{f}', eur(x.virtual_card.fee))} />
        : <div className="fila"><button type="button" className="secundario" onClick={onClose}>{t('close')}</button>{!x.charged && <button type="button" disabled={!ok} onClick={() => setConfirming(true)}>{t('vc.go')}</button>}</div>}
    </section>
  )
}

// El caso del hotel: una estancia en prepago ya cobrada. Va aparte porque crea asientos y vuelve a liquidar el IGIC
export function PrepaidCase({ company, onDone }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [open, setOpen] = useState(false)
  const [busy, setBusy] = useState(false)
  const { data } = useRpc('hotel_prepaid_state', { p_company: company.id }, [company.id])
  if (data !== 'pending') return null
  async function run() {
    setBusy(true)
    const { data: r, error } = await supabase.rpc('hotel_prepaid_case', { p_company: company.id })
    setBusy(false); setOpen(false)
    if (error) return notice.error(error, { company })
    notice.success({ title: t('vc.case.done'), lines: [t('vc.doneInvoice').replace('{n}', r.invoice_no).replace('{a}', `${money(r.total, language)} €`), t('vc.case.doneTax')] })
    onDone()
  }
  return (
    <section className="tarjeta ancho no-imprimir">
      <h2>{t('vc.case.title')}</h2>
      <p>{t('vc.case.help')}</p>
      {open ? <Confirm busy={busy} label={t('vc.case.add')} text={t('vc.case.confirm')} onCancel={() => setOpen(false)} onOk={run} />
        : <div className="fila"><button type="button" className="secundario boton-corto" onClick={() => setOpen(true)}>{t('vc.case.add')}</button></div>}
    </section>
  )
}
