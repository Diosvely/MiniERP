import { useState } from 'react'
import { useI18n } from '../i18n'
import { shortDate } from '../format'
import { useNotice } from '../notice'
import { companyPath } from '../router'
import { supabase } from '../supabase'
import { workDate } from '../workDate'
import { canWriteIn, intText, useRpc } from '../retailKit'
import { callOk, inactiveSince, nextStart, yearBar } from '../seasonal'
import { Confirm, Figure } from './Retail'
import { Broken } from './Today'
import Link from './Link'
import Loading from './Loading'

// v1.10.0 · «FIJOS DISCONTINUOS» (ADR 0121): la bolsa por orden de antigüedad, los llamamientos, los periodos de actividad y la antigüedad de
// cada persona. Todo lo calcula SQL (erp.seasonal_screen y erp.call_up_queue, 0146). Llamar o acabar la actividad no crea asientos.
const fill = (text, values) => Object.entries(values).reduce((s, [k, v]) => s.replaceAll(`{${k}}`, v), text)

export default function Seasonal({ company, readOnly, date: initial }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [date, setDate] = useState(() => initial ?? workDate(company))
  const [round, setRound] = useState(0)
  const [busy, setBusy] = useState(false)
  const [calling, setCalling] = useState(Boolean(initial))
  const { data, error, loaded } = useRpc('seasonal_screen', { p_company: company.id, p_date: date }, [company.id, date, round])
  if (!loaded) return <Loading />
  if (error === 'dbMissing') return <section className="tarjeta ancho"><h2>{t('fd.title')}</h2><p>{t('fd.dbMissing')}</p></section>
  if (error) return <Broken title={t('fd.title')} error={error} company={company} />
  const canWrite = canWriteIn(company, readOnly), reload = () => setRound((n) => n + 1)
  const pool = data.people.filter((p) => p.contract_type === 'fixed_discontinuous'), others = data.people.filter((p) => p.contract_type !== 'fixed_discontinuous')
  const active = pool.filter((p) => p.active).length
  async function send(fn, args, title, lines) {
    setBusy(true)
    const { data: r, error: failed } = await supabase.rpc(fn, args)
    setBusy(false)
    if (failed) { notice.error(failed, { company }); return false }
    notice.success({ title, lines: [...(lines ? lines(r) : []), t('fd.noEntries')] })
    reload()
    return true
  }
  return (
    <>
      <section className="tarjeta ancho bolsa">
        <h2>{t('fd.title')}</h2>
        <p className="etiqueta-gestion">{t('fd.mark')}</p>
        <p>{t('fd.intro')}</p>
        <div className="parte-campos no-imprimir"><label>{t('fd.day')}<input type="date" value={date} onChange={(e) => e.target.value && setDate(e.target.value)} /></label></div>
        {pool.length === 0 ? <p>{t('fd.none')} <Link to={companyPath(company.id, 'payroll')}>{t('fd.goStaff')}</Link></p> : <>
          <div className="comercio-cifras">
            <Figure label={t('fd.active')} value={intText(active, language)} help={t('fd.activeHelp')} />
            <Figure label={t('fd.inactive')} value={intText(pool.length - active, language)} help={t('fd.inactiveHelp')} />
          </div>
          <h3>{t('fd.pool')}</h3>
          <p className="ayuda">{t('fd.poolHelp')}</p>
          <ol className="bolsa-lista">{pool.map((p, i) => <Person key={p.employee_id} p={p} rank={i + 1} date={date} canWrite={canWrite} busy={busy} send={send} />)}</ol>
          <p className="ayuda">{t('fd.inactivityNote')}</p>
          {canWrite && !calling && <div className="fila no-imprimir"><button type="button" className="boton-corto" onClick={() => setCalling(true)}>{t('fd.call')}</button></div>}
        </>}
      </section>
      {canWrite && calling && pool.length > 0 && <Call key={`${date}-${round}`} company={company} date={initial ?? nextStart(date)} pool={pool} busy={busy} send={send} onClose={() => setCalling(false)} />}
      <HotelCase company={company} readOnly={readOnly} onDone={reload} />
      {others.length > 0 && <section className="tarjeta ancho">
        <h2>{t('fd.others')}</h2>
        <table className="tabla salida-tabla">
          <thead><tr><th>{t('fd.person')}</th><th>{t('fd.contract')}</th><th className="num">{t('fd.seniority')}</th></tr></thead>
          <tbody>{others.map((p) => <tr key={p.employee_id}><th scope="row">{p.name}</th><td>{t(`nom.contract.${p.contract_type}`)}</td><td className="num"><Span p={p} /></td></tr>)}</tbody>
        </table>
      </section>}
      <section className="tarjeta ancho">
        <h2>{t('fd.lawTitle')}</h2>
        <ul className="lista-simple">{['order', 'seniority', 'pay', 'unemployment'].map((k) => <li key={k}>{t(`fd.law.${k}`)}</li>)}</ul>
        <p className="aviso-suave">{t('fd.pending')}</p>
      </section>
    </>
  )
}

// «4 años y 2 meses»
function Span({ p }) {
  const { t } = useI18n()
  const one = (n, k) => (n > 0 ? t(`fd.span.${k}${n === 1 ? '1' : ''}`).replace('{n}', n) : null)
  const parts = [one(p.years, 'y'), one(p.months, 'm'), one(p.days, 'd')].filter(Boolean)
  return parts.length > 1 ? `${parts.slice(0, -1).join(', ')} ${t('fd.span.and')} ${parts[parts.length - 1]}` : parts[0] ?? t('fd.span.none')
}

function Person({ p, rank, date, canWrite, busy, send }) {
  const { t, language } = useI18n()
  const [ask, setAsk] = useState(null)     // { kind: 'end', date } | { kind: 'cancel', id }
  const year = Number(date.slice(0, 4)), since = inactiveSince(p.periods, date)
  const state = p.active ? (p.current?.end_date ? fill(t('fd.until'), { d: shortDate(p.current.end_date) }) : t('fd.open'))
    : p.next ? fill(t('fd.calledFor'), { d: shortDate(p.next.start_date) }) : since ? fill(t('fd.since'), { d: shortDate(since) }) : t('fd.neverCalled')
  const close = () => setAsk(null)
  const run = async (fn, args, title) => { if (await send(fn, args, title)) close() }
  return (
    <li className={`bolsa-persona ${p.active ? 'activa' : ''}`}>
      <header><span className="bolsa-orden" aria-label={fill(t('fd.rank'), { n: rank })}>{rank}</span>
        <h4>{p.name}</h4><span className={`insignia ${p.active ? 'cotiza' : 'cerrado'}`}>{t(p.active ? 'fd.isActive' : 'fd.isInactive')}</span></header>
      <p className="bolsa-estado">{state}</p>
      <dl className="hoy-datos">
        <div><dt>{t('fd.seniority')}</dt><dd><Span p={p} /></dd></div>
        <div><dt>{t('fd.worked')}</dt><dd>{intText(p.worked_days, language)}</dd></div>
        <div><dt>{fill(t('fd.workedYear'), { y: year })}</dt><dd>{intText(p.year_days, language)}</dd></div>
      </dl>
      <YearBar periods={p.periods} year={year} date={date} name={p.name} />
      <details>
        <summary>{t('fd.periods')}</summary>
        <table className="tabla salida-tabla bolsa-periodos">
          <thead><tr><th>{t('fd.period')}</th><th>{t('fd.notice')}</th><th>{t('fd.status')}</th></tr></thead>
          <tbody>{p.periods.map((x) => (
            <tr key={x.id} className={x.status === 'cancelled' ? 'anulada' : ''}>
              <td>{shortDate(x.start_date)} – {x.end_date ? shortDate(x.end_date) : t('fd.noEnd')}{x.out_of_order && x.status !== 'cancelled' && <><br /><small className="mal">{t('fd.outOfOrder')}</small></>}</td>
              <td>{shortDate(x.notice_date)}</td>
              <td>{t(`fd.st.${x.status}`)}{canWrite && x.cancellable && <><br /><button type="button" className="enlace no-imprimir" onClick={() => setAsk({ kind: 'cancel', id: x.id, from: x.start_date })}>{t('fd.cancel')}</button></>}</td>
            </tr>))}</tbody>
        </table>
      </details>
      {canWrite && p.current?.status === 'called' && !ask && <div className="fila no-imprimir"><button type="button" className="secundario boton-corto" onClick={() => setAsk({ kind: 'end', date: p.current.end_date ?? date })}>{t('fd.end')}</button></div>}
      {ask?.kind === 'end' && <>
        <div className="parte-campos"><label>{t('fd.lastDay')}<input type="date" value={ask.date} min={p.current?.start_date} onChange={(e) => e.target.value && setAsk({ ...ask, date: e.target.value })} /></label></div>
        <Confirm busy={busy} label={t('fd.end')} text={fill(t('fd.endConfirm'), { n: p.name, d: shortDate(ask.date) })} onCancel={close} onOk={() => run('end_activity', { p_employee: p.employee_id, p_date: ask.date }, fill(t('fd.ended'), { n: p.name }))} /></>}
      {ask?.kind === 'cancel' && <Confirm busy={busy} label={t('fd.cancel')} text={fill(t('fd.cancelConfirm'), { n: p.name, d: shortDate(ask.from) })} onCancel={close} onOk={() => run('cancel_call_up', { p_activity: ask.id }, t('fd.cancelled'))} />}
    </li>
  )
}

// El año de una persona: en color, los días de actividad. La raya, el día que se mira
function YearBar({ periods, year, date, name }) {
  const { t, language } = useI18n()
  const bars = yearBar(periods, year), day = yearBar([{ start_date: date, end_date: date }], year)[0]
  const months = Array.from({ length: 12 }, (_, i) => new Date(Date.UTC(year, i, 1)).toLocaleDateString(language === 'en' ? 'en-GB' : 'es-ES', { month: 'narrow', timeZone: 'UTC' }))
  const text = bars.length ? bars.map((b) => `${shortDate(b.from)} – ${shortDate(b.to)}`).join(' · ') : t('fd.noActivity')
  return (
    <div className="temporada" role="img" aria-label={`${name}, ${year}: ${text}`}>
      <div className="temporada-barra">{bars.map((b) => <span key={b.id ?? b.from} style={{ left: `${b.left}%`, width: `${b.width}%` }} />)}{day && <i style={{ left: `${day.left}%` }} />}</div>
      <div className="temporada-meses" aria-hidden="true">{months.map((m, i) => <span key={i}>{m}</span>)}</div>
    </div>
  )
}

// NUEVO LLAMAMIENTO: a las primeras de la bolsa o a una persona. Antes de confirmar se ve a quién le toca
function Call({ company, date, pool, busy, send, onClose }) {
  const { t } = useI18n()
  const [f, setF] = useState({ start: date, end: '', notice: date < workDate(company) ? date : workDate(company), number: '1', who: '' })
  const [confirming, setConfirming] = useState(false)
  const set = (k) => (e) => { setConfirming(false); setF({ ...f, [k]: e.target.value }) }
  const ok = callOk(f)
  const { data, error } = useRpc('call_up_queue', { p_company: company.id, p_date: f.start || date, p_end: f.end || null, p_group: null }, [company.id, f.start, f.end])
  const queue = data ?? [], n = Number(f.number) || 0
  const picked = f.who ? queue.filter((q) => q.employee_id === f.who) : queue.slice(0, n)
  const skipped = f.who && picked[0] ? queue.filter((q) => q.rank < picked[0].rank && q.agreement_group === picked[0].agreement_group) : []
  const names = picked.map((q) => q.name).join(', '), enough = picked.length > 0 && (f.who || queue.length >= n)
  const run = async () => {
    if (await send('call_up', { p_company: company.id, p_employee: f.who || null, p_date: f.start, p_number: n, p_end: f.end || null, p_notice: f.notice, p_group: null },
      t('fd.called'), (r) => [fill(t('fd.calledPeople'), { l: r.people.map((x) => x.name).join(', '), d: shortDate(r.start) })])) onClose()
  }
  return (
    <section className="tarjeta ancho">
      <h2>{t('fd.callTitle')}</h2>
      <p className="ayuda">{t('fd.callHelp')}</p>
      <div className="parte-campos llamada-campos">
        <label>{t('fd.f.start')}<input type="date" value={f.start} onChange={set('start')} /></label>
        <label>{t('fd.f.end')}<input type="date" value={f.end} min={f.start} onChange={set('end')} /><small>{t('fd.f.endHelp')}</small></label>
        <label>{t('fd.f.notice')}<input type="date" value={f.notice} max={f.start} aria-invalid={f.notice > f.start} onChange={set('notice')} /><small>{t('fd.f.noticeHelp')}</small></label>
        <label>{t('fd.f.who')}<select value={f.who} onChange={set('who')}><option value="">{t('fd.f.byOrder')}</option>{pool.map((p) => <option key={p.employee_id} value={p.employee_id}>{p.name}</option>)}</select></label>
        {!f.who && <label>{t('fd.f.number')}<input type="number" inputMode="numeric" min="1" max={Math.max(queue.length, 1)} value={f.number} onChange={set('number')} /></label>}
      </div>
      {error ? <p className="aviso">{error}</p> : f.who && !picked.length ? <p className="aviso-suave">{t('fd.busy')}</p> : !f.who && queue.length < n ? <p className="aviso-suave">{fill(t('fd.notEnough'), { n: queue.length })}</p>
        : names && <p><strong>{fill(t('fd.turn'), { l: names })}</strong></p>}
      {skipped.length > 0 && <p className="aviso">{fill(t('fd.skip'), { l: skipped.map((q) => q.name).join(', ') })}</p>}
      {confirming ? <Confirm busy={busy} label={t('fd.call')} text={fill(t(f.end ? 'fd.callConfirm' : 'fd.callConfirmOpen'), { l: names, a: shortDate(f.start), b: f.end ? shortDate(f.end) : '', c: shortDate(f.notice) })} onCancel={() => setConfirming(false)} onOk={run} />
        : <div className="fila"><button type="button" className="secundario" onClick={onClose}>{t('close')}</button><button type="button" disabled={!ok || !enough} onClick={() => setConfirming(true)}>{t('fd.call')}</button></div>}
    </section>
  )
}

// El caso del hotel: el departamento de pisos pasa a personas. Va aparte porque crea nóminas; se hace de tres en tres meses
function HotelCase({ company, readOnly, onDone }) {
  const { t } = useI18n()
  const notice = useNotice()
  const [open, setOpen] = useState(false)
  const [left, setLeft] = useState(null)    // meses que quedan mientras se añade
  const [round, setRound] = useState(0)
  const { data: state } = useRpc('hotel_payroll_state', { p_company: company.id }, [company.id, round])
  if (!['pending', 'running'].includes(state) || company.my_role !== 'admin' || readOnly) return null
  async function run() {
    setLeft(12); setOpen(false)
    let next = state
    while (next !== 'done') {
      const { data, error } = await supabase.rpc('hotel_payroll_case', { p_company: company.id, p_months: 3 })
      if (error) { notice.error(error, { company }); break }
      next = data.state; setLeft(data.left)
    }
    setLeft(null); setRound((n) => n + 1)
    if (next === 'done') notice.success({ title: t('fd.case.done'), lines: [t('fd.case.doneHelp')] })
    onDone()
  }
  return (
    <section className="tarjeta ancho no-imprimir">
      <h2>{t('fd.case.title')}</h2>
      <p>{t('fd.case.help')}</p>
      {left != null ? <p role="status">{fill(t('fd.case.left'), { n: left })}</p>
        : open ? <Confirm label={t('fd.case.add')} text={t('fd.case.confirm')} onCancel={() => setOpen(false)} onOk={run} />
          : <div className="fila"><button type="button" className="secundario boton-corto" onClick={() => setOpen(true)}>{t(state === 'running' ? 'fd.case.resume' : 'fd.case.add')}</button></div>}
    </section>
  )
}
