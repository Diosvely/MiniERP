import { useState } from 'react'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { useNotice } from '../notice'
import { companyPath } from '../router'
import { supabase } from '../supabase'
import { canWriteIn, intText, useRpc } from '../retailKit'
import { addDay } from '../daily'
import { closeForm, closeOk, closePayload } from '../bookings'
import { Confirm } from './Retail'
import { Broken } from './Today'
import { FrontCase, Light } from './Bookings'
import Link from './Link'
import Loading from './Loading'

// v1.7.0 · «CIERRE DEL DÍA» (ADR 0118): tres cuadres antes de irse a casa. Las estancias, la caja y lo que entra en el banco. Los calcula
// SQL (erp.daily_close, 0143). Lo del banco no crea asientos; volver a contar la caja sí, solo por la diferencia.
export default function DailyClose({ company, readOnly, date: asked }) {
  const { t } = useI18n()
  const notice = useNotice()
  const [date, setDate] = useState(/^\d{4}-\d{2}-\d{2}$/.test(asked ?? '') ? asked : null)
  const [round, setRound] = useState(0)
  const [form, setForm] = useState(null)
  const [busy, setBusy] = useState(false)
  const { data, error, loaded } = useRpc('daily_close', { p_company: company.id, p_date: date }, [company.id, date, round])
  if (error === 'dbMissing') return <section className="tarjeta ancho"><h2>{t('cd.title')}</h2><p>{t('bk.dbMissing')}</p></section>
  if (error) return <Broken title={t('cd.title')} error={error} company={company} />
  if (!loaded) return <Loading />
  const canWrite = canWriteIn(company, readOnly), day = shortDate(data.date)
  const go = (d) => { setForm(null); setDate(d) }
  async function send(fn, args, title, lines) {
    setBusy(true)
    const { data: done, error: failed } = await supabase.rpc(fn, args)
    setBusy(false)
    if (failed) return notice.error(failed, { company })
    notice.success({ title, lines: lines(done) })
    setForm(null); setRound((n) => n + 1)
  }
  return (
    <>
      <section className="tarjeta ancho">
        <div className="escandallo-cabecera">
          <div><h2>{t('cd.titleDate').replace('{d}', day)}</h2><p className="ayuda">{t('cd.help')}</p></div>
          <div className="fila dia-elegido no-imprimir">
            <button type="button" className="secundario" aria-label={t('dd.previous')} onClick={() => go(addDay(data.date, -1))}>‹</button>
            <label>{t('dd.date')}<input type="date" value={data.date} onChange={(e) => e.target.value && go(e.target.value)} /></label>
            <button type="button" className="secundario" aria-label={t('dd.next')} onClick={() => go(addDay(data.date, 1))}>›</button>
          </div>
        </div>
        <p><Light light={data.light} text={t(`cd.light.${data.light}`)} /></p>
        <div className="hoy-tarjetas">
          <Nights x={data.stays} />
          <Till x={data.till} />
          <Bank x={data.bank} day={day} />
        </div>
        {data.note && <p className="aviso-suave">{t('cd.note')}: {data.note}</p>}
        {canWrite && !form && <div className="fila no-imprimir"><button type="button" className="boton-corto" onClick={() => setForm({ ...closeForm(data), step: 'write' })}>{t(data.saved ? 'cd.change' : 'cd.close')}</button></div>}
      </section>
      {form && form.step !== 'case' && <CloseForm data={data} form={form} setForm={setForm} busy={busy} day={day} onSave={() => send('save_daily_close', { p: closePayload(company.id, data.date, form) }, t('cd.saved').replace('{d}', day),
        (r) => [r.entry_no ? t('cd.savedEntry').replace('{e}', r.entry_no) : t('dd.noEntries')])} />}
      {data.case === 'pending' && company.my_role === 'admin' && !readOnly && <FrontCase busy={busy} open={form?.step === 'case'} onOpen={() => setForm({ step: 'case' })} onCancel={() => setForm(null)} onOk={(lines) => send('hotel_front_case', { p_company: company.id }, t('bk.case.done'), lines)} />}
      <p className="no-imprimir"><Link to={companyPath(company.id, 'retail_cash')}>{t('cd.goTill')}</Link></p>
    </>
  )
}

function Check({ title, x, say, rows, children }) {
  const { t } = useI18n()
  return (
    <article className={`hoy-tarjeta ${x.light}`}>
      <header><h3>{title}</h3><Light light={x.light} text={t(`cd.lightOne.${x.light}`)} /></header>
      <p>{say}</p>
      {rows.length > 0 && <table className="tabla salida-tabla"><tbody>{rows.map(([k, v, cls]) => <tr key={k} className={cls ?? ''}><th scope="row">{k}</th><td className={`num ${cls === 'total' && x.light === 'red' ? 'mal' : ''}`}>{v}</td></tr>)}</tbody></table>}
      {children}
    </article>
  )
}

const signed = (v, language) => `${Number(v) > 0 ? '+' : Number(v) < 0 ? '−' : ''}${money(Math.abs(v), language)} €`

function Nights({ x }) {
  const { t, language } = useI18n()
  const n = (v) => intText(v, language), eur = (v) => `${money(v, language)} €`
  if (x.light === 'none') return <Check title={t('cd.stays.title')} x={x} say={t('cd.stays.none')} rows={[]} />
  return <Check title={t('cd.stays.title')} x={x} say={t(x.light === 'green' ? 'cd.stays.ok' : 'cd.stays.pending').replace('{n}', n(x.difference))}
    rows={[[t('cd.stays.slept'), n(x.nights)], [t('cd.stays.posted'), n(x.posted)], [t('cd.stays.amount'), eur(x.amount)], [t('cd.stays.postedAmount'), eur(x.posted_amount)], [t('cd.difference'), n(x.difference), 'total']]} />
}

function Till({ x }) {
  const { t, language } = useI18n()
  const eur = (v) => `${money(v, language)} €`, d = Number(x.difference)
  if (x.light === 'none') return <Check title={t('cd.till.title')} x={x} say={t('cd.till.none')} rows={[]} />
  return <Check title={t('cd.till.title')} x={x} say={t(d < 0 ? 'cd.till.short' : d > 0 ? 'cd.till.over' : 'cd.till.ok').replace('{d}', eur(Math.abs(d)))}
    rows={[[t('cd.till.sales'), eur(x.base)], [t('cd.till.tax'), eur(x.tax)], [t('cd.till.total'), eur(x.total), 'subtotal'], [t('cd.till.counted'), eur(x.counted)], [t('cd.till.card'), eur(x.card)], ...(Number(x.intermediary) ? [[t('cd.till.intermediary'), eur(x.intermediary)]] : []), [t('cd.difference'), signed(d, language), 'total']]} />
}

function Bank({ x, day }) {
  const { t, language } = useI18n()
  const eur = (v) => (v == null ? '—' : `${money(v, language)} €`), d = Number(x.difference), prev = x.date ? shortDate(x.date) : ''
  if (x.reason === 'no_card') return <Check title={t('cd.bank.title')} x={x} say={t('cd.bank.none')} rows={[]} />
  return <Check title={t('cd.bank.title')} x={x} say={t(x.received == null ? 'cd.bank.missing' : d === 0 ? 'cd.bank.ok' : d < 0 ? 'cd.bank.short' : 'cd.bank.over').replace('{d}', eur(Math.abs(d))).replace('{e}', eur(x.expected))}
    rows={[[t('cd.bank.card').replace('{p}', prev), eur(x.card)], [t('cd.bank.fee'), `−${eur(x.fee)}`], [t('cd.bank.expected'), eur(x.expected), 'subtotal'], [t('cd.bank.received').replace('{h}', day), eur(x.received)], ...(x.received == null ? [] : [[t('cd.difference'), signed(d, language), 'total']])]} />
}

function CloseForm({ data, form, setForm, busy, day, onSave }) {
  const { t, language } = useI18n()
  const put = (k) => (e) => setForm({ ...form, [k]: e.target.value, step: 'write' })
  const till = data.till.light !== 'none', bank = data.bank.reason !== 'no_card'
  const recount = ['counted', 'card', 'feePct'].some((k) => form[k] !== '')
  const eur = (v) => money(v, language)
  return (
    <section className="tarjeta ancho">
      <h2>{t('cd.form.title').replace('{d}', day)}</h2>
      <p className="ayuda">{t('cd.form.help')}</p>
      <div className="parte-campos">
        {bank && <label>{t('cd.form.bank')}<input inputMode="decimal" value={form.bank} placeholder={eur(data.bank.expected)} onChange={put('bank')} /></label>}
        {till && <label>{t('cd.form.counted')}<input inputMode="decimal" value={form.counted} placeholder={eur(data.till.counted)} onChange={put('counted')} /></label>}
        {till && <label>{t('cd.form.card')}<input inputMode="decimal" value={form.card} placeholder={eur(data.till.card)} onChange={put('card')} /></label>}
        {till && <label>{t('cd.form.feePct')}<input inputMode="decimal" value={form.feePct} onChange={put('feePct')} /></label>}
        <label>{t('cd.note')}<input value={form.note} maxLength={200} onChange={put('note')} /></label>
      </div>
      {form.step === 'confirm'
        ? <Confirm busy={busy} label={t('wf.save')} text={t(recount ? 'cd.form.confirmTill' : 'cd.form.confirm').replace('{d}', day)} onCancel={() => setForm({ ...form, step: 'write' })} onOk={onSave} />
        : <div className="fila"><button type="button" className="boton-corto" disabled={!closeOk(form)} onClick={() => setForm({ ...form, step: 'confirm' })}>{t('wf.save')}</button><button type="button" className="secundario boton-corto" onClick={() => setForm(null)}>{t('cancel')}</button></div>}
    </section>
  )
}
