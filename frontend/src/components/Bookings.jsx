import { useState } from 'react'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { monthLabel } from '../costs'
import { useNotice } from '../notice'
import { companyPath } from '../router'
import { supabase } from '../supabase'
import { canWriteIn, intText, pctText, useRpc } from '../retailKit'
import { addDay, qty, toNumber } from '../daily'
import { ICON, SEGMENTS, arrivalBars } from '../bookings'
import { Confirm, Figure } from './Retail'
import { Broken, Label } from './Today'
import Link from './Link'
import Loading from './Loading'

// v1.7.0 · «RESERVAS EN FIRME» (ADR 0118): lo que ya está reservado para un mes que aún no ha empezado, a qué ritmo entra y cuánto
// acabará viniendo. Todo lo calcula SQL (erp.booking_screen, 0143). Es gestión: no crea asientos.
export const Light = ({ light, text }) => <span className={`semaforo ${light}`}><span aria-hidden="true">{ICON[light]}</span> {text}</span>
const nameOf = (x, language) => (language === 'en' && x.name_en) || x.name

export default function Bookings({ company, readOnly, month: asked }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [at, setAt] = useState({ month: /^\d{4}-\d{2}$/.test(asked ?? '') ? `${asked}-01` : null, cut: null })
  const [round, setRound] = useState(0)
  const [form, setForm] = useState(null)   // 'operations' | 'curves' | 'case'
  const [busy, setBusy] = useState(false)
  const { data, error, loaded } = useRpc('booking_screen', { p_company: company.id, p_cut: at.cut, p_month: at.month }, [company.id, at.cut, at.month, round])
  if (error === 'dbMissing') return <section className="tarjeta ancho"><h2>{t('bk.title')}</h2><p>{t('bk.dbMissing')}</p></section>
  if (/^The cut-off date goes before/.test(error)) return (
    <section className="tarjeta ancho">
      <h2>{t('bk.title')}</h2><p>{t('bk.lateCut')}</p>
      <div className="fila"><button type="button" className="boton-corto" onClick={() => setAt({ ...at, cut: null })}>{t('bk.backCut')}</button></div>
    </section>)
  if (error) return <Broken title={t('bk.title')} error={error} company={company} />
  if (!loaded) return <Loading />
  const canWrite = canWriteIn(company, readOnly), [y, m] = data.month.split('-').map(Number), when = monthLabel(y, m, language), n = (v) => intText(v, language)
  const go = (step) => { setForm(null); setAt({ month: `${addDay(data.month, step < 0 ? -1 : 31).slice(0, 7)}-01`, cut: null }) }
  async function send(fn, args, title, lines) {
    setBusy(true)
    const { data: done, error: failed } = await supabase.rpc(fn, args)
    setBusy(false)
    if (failed) return notice.error(failed, { company })
    notice.success({ title, lines: lines(done) })
    setForm(null); setRound((x) => x + 1)
  }
  const total = data.total, empty = Number(total.firm) === 0
  return (
    <>
      <section className="tarjeta ancho">
        <div className="escandallo-cabecera">
          <div><h2>{t('bk.titleMonth').replace('{m}', when)}</h2><p className="ayuda">{t('bk.help')}</p></div>
          <div className="fila dia-elegido no-imprimir">
            <button type="button" className="secundario" aria-label={t('wf.previous')} onClick={() => go(-1)}>‹</button>
            <label>{t('bk.cut')}<input type="date" value={data.cut} max={data.month} onChange={(e) => e.target.value && setAt({ month: data.month, cut: e.target.value })} /></label>
            <button type="button" className="secundario" aria-label={t('wf.next')} onClick={() => go(1)}>›</button>
          </div>
        </div>
        <Label />
        {empty && <p>{t('bk.empty').replace('{d}', shortDate(data.cut)).replace('{m}', when)}</p>}
        {!empty && <>
          <p className="leccion">{t('bk.say').replace('{d}', shortDate(data.cut)).replace('{f}', n(total.firm)).replace('{a}', n(data.available)).replace('{m}', when).replace('{p}', n(total.pace)).replace('{t}', n(total.forecast))}</p>
          <div className="comercio-cifras">
            <Figure label={t('bk.firm')} value={pctText(total.firm_pct, language)} help={t('bk.nights').replace('{n}', n(total.firm))} />
            <Figure label={t('bk.pace')} value={`+${n(total.pace)}`} help={t('bk.paceHelp')} />
            <Figure label={t('bk.forecast')} value={pctText(total.forecast_pct, language)} help={t('bk.nights').replace('{n}', n(total.forecast))} />
            <Figure label={t('bk.adr')} value={`${money(total.adr, language)} €`} help={t('bk.adrHelp')} />
          </div>
          <Filled data={data} />
          {data.allotment && <p>{t(Number(data.allotment.held) > 0 ? 'al.booksHeld' : 'al.booksFree').replace('{h}', n(data.allotment.held)).replace('{r}', n(data.allotment.released)).replace('{l}', n(data.free))} <Link to={companyPath(company.id, `allotments/${data.month.slice(0, 7)}`)}>{t('al.go')}</Link></p>}
          {data.plan != null && <p><Light light={data.light} text={t(`dd.lightOne.${data.light}`)} /> {t('bk.plan').replace('{t}', n(total.forecast)).replace('{p}', n(data.plan)).replace('{r}', pctText(data.ratio, language))}</p>}
        </>}
      </section>
      {data.case === 'pending' && company.my_role === 'admin' && !readOnly && <FrontCase company={company} busy={busy} open={form === 'case'} onOpen={() => setForm('case')} onCancel={() => setForm(null)} onOk={(lines) => send('hotel_front_case', { p_company: company.id }, t('bk.case.done'), lines)} />}
      {!empty && <Arrivals data={data} when={when} />}
      <Segments data={data} canWrite={canWrite} busy={busy} open={form === 'curves'} onOpen={() => setForm('curves')} onCancel={() => setForm(null)} empty={empty}
        onSave={(p) => send('save_booking_curve', { p: { ...p, company_id: company.id } }, t('bk.curve.saved'), () => [t('dd.noEntries')])} />
      {!empty && <Operations company={company} data={data} when={when} canWrite={canWrite} busy={busy} open={form === 'operations'} onOpen={() => setForm('operations')} onCancel={() => setForm(null)}
        onSave={(use) => send('save_operation_forecast', { p: { company_id: company.id, cut: data.cut, month: data.month, use_in_plan: use } }, t('bk.op.saved'), () => [t(use ? 'bk.op.savedPlan' : 'bk.op.savedOnly'), t('dd.noEntries')])}
        onRemove={() => send('delete_operation_forecast', { p_company: company.id, p_month: data.month }, t('bk.op.removed'), () => [t('bk.op.removedHelp')])} />}
      {Number(data.cancelled?.nights) > 0 && <section className="tarjeta ancho"><h2>{t('bk.cancelledTitle')}</h2>
        <p>{t('bk.cancelled').replace('{n}', n(data.cancelled.nights)).replace('{m}', when).replace('{r}', pctText(data.cancelled.rate, language))} <Link to={companyPath(company.id, 'hotel_stays')}>{t('bk.goStays')}</Link></p></section>}
    </>
  )
}

// El hotel como una barra: lo reservado, lo que se espera que entre y lo que quedará libre
function Filled({ data }) {
  const { t, language } = useI18n()
  const a = Number(data.available), firm = Number(data.total.firm), more = Math.max(0, Number(data.total.forecast) - firm), free = Math.max(0, a - firm - more)
  if (!(a > 0)) return null
  const top = Math.max(a, firm + more), rows = [['firme', firm], ['falta', more], ['libre', free]]
  return (
    <figure className="reservas-lleno">
      <svg viewBox="0 0 100 10" preserveAspectRatio="none" role="img" aria-label={t('bk.barAria')}>{rows.map(([k, v], i) => <rect key={k} x={100 * rows.slice(0, i).reduce((s, r) => s + r[1], 0) / top} y="0" width={100 * v / top} height="10" className={`reservas-${k}`} />)}</svg>
      <figcaption className="ayuda leyenda-segmentos">{rows.map(([k, v]) => <span key={k}><i className={`muestra reservas-${k}`} /> {t(`bk.bar.${k}`)} {intText(v, language)}</span>)}</figcaption>
    </figure>
  )
}

// Las noches en firme por día de llegada (SVG a mano; los números van fuera para que en el móvil se lean)
function Arrivals({ data, when }) {
  const { t, language } = useI18n()
  const bars = arrivalBars(data.arrivals, data.month), top = Math.max(...bars.map((b) => b.nights)), w = 100 / bars.length
  const seen = SEGMENTS.filter((s) => data.segments.some((x) => x.segment === s && Number(x.firm) > 0))
  return (
    <section className="tarjeta ancho">
      <h2>{t('bk.arrivals')}</h2>
      <p className="ayuda">{t('bk.arrivalsHelp').replace('{m}', when)}</p>
      <figure className="reservas-llegadas">
        <div className="reservas-eje" aria-hidden="true"><span>{intText(top, language)}</span><span>0</span></div>
        <svg viewBox="0 0 100 100" preserveAspectRatio="none" role="img" aria-label={t('bk.arrivalsAria').replace('{m}', when)}>
          {bars.map((b, i) => b.parts.map((p) => <rect key={`${b.day}-${p.segment}`} x={i * w + w * 0.12} y={p.y} width={w * 0.76} height={p.h} className={`segmento-${p.segment}`}><title>{`${shortDate(b.day)} · ${t(`ht.segment.${p.segment}`)}`}</title></rect>))}
        </svg>
        <div className="reservas-dias" aria-hidden="true">{bars.map((b, i) => <span key={b.day}>{i === 0 || (i + 1) % 5 === 0 ? i + 1 : ''}</span>)}</div>
        <figcaption className="ayuda leyenda-segmentos">{seen.map((s) => <span key={s}><i className={`muestra segmento-${s}`} /> {t(`ht.segment.${s}`)}</span>)}</figcaption>
      </figure>
    </section>
  )
}

function Segments({ data, canWrite, busy, open, onOpen, onCancel, onSave, empty }) {
  const { t, language } = useI18n()
  const n = (v) => intText(v, language), done = !data.open
  const [pct, setPct] = useState({})
  const [confirming, setConfirming] = useState(false)
  const valueOf = (x) => pct[x.segment] ?? (x.pct == null ? '' : String(Number(x.pct)))
  const ok = data.segments.length > 0 && data.segments.every((x) => toNumber(valueOf(x)) > 0 && toNumber(valueOf(x)) <= 100)
  const days = data.segments[0]?.curve_days ?? data.days_before
  if (empty && !data.segments.length) return null
  return (
    <section className="tarjeta ancho">
      <h2>{t('bk.bySegment')}</h2>
      <p>{t('bk.formula')}</p>
      <table className="tabla salida-tabla reservas-canales">
        <thead><tr><th>{t('ht.col.segment')}</th><th className="num">{t('bk.col.firm')}</th><th className="num no-movil">{t('bk.col.pace')}</th><th className="num">{t('bk.col.pct')}</th><th className="num">{t('bk.col.forecast')}</th>{done && <th className="num">{t('bk.col.final')}</th>}</tr></thead>
        <tbody>{data.segments.map((x) => (
          <tr key={x.segment}><th scope="row">{t(`ht.segment.${x.segment}`)}</th><td className="num">{n(x.firm)}</td><td className="num no-movil">{n(x.pace)}</td><td className="num">{x.pct == null ? '—' : `${qty(x.pct, language)} %`}</td><td className="num">{n(x.forecast)}</td>{done && <td className="num">{n(x.final)}</td>}</tr>))}
          <tr className="total"><th scope="row">{t('rt.col.total')}</th><td className="num">{n(data.total.firm)}</td><td className="num no-movil">{n(data.total.pace)}</td><td /><td className="num">{n(data.total.forecast)}</td>{done && <td className="num">{n(data.total.final)}</td>}</tr></tbody>
      </table>
      <p className="nota-fuente">{t(data.no_curve.length ? 'bk.noCurve' : 'bk.source').replace('{d}', days).replace('{b}', data.days_before)}</p>
      {canWrite && !open && <div className="fila no-imprimir"><button type="button" className="secundario boton-corto" onClick={() => { setPct({}); setConfirming(false); onOpen() }}>{t('bk.curve.change')}</button></div>}
      {open && <>
        <div className="parte-campos">{data.segments.map((x) => (
          <label key={x.segment}>{t(`ht.segment.${x.segment}`)}, %<input inputMode="decimal" value={valueOf(x)} aria-invalid={!(toNumber(valueOf(x)) > 0 && toNumber(valueOf(x)) <= 100)} onChange={(e) => setPct({ ...pct, [x.segment]: e.target.value })} /></label>))}</div>
        <p className="ayuda">{t('bk.curve.help').replace('{d}', days)}</p>
        {confirming
          ? <Confirm busy={busy} label={t('wf.save')} text={t('bk.curve.confirm').replace('{d}', days)} onCancel={() => setConfirming(false)} onOk={() => onSave({ days_before: days, segments: data.segments.map((x) => ({ segment: x.segment, pct: toNumber(valueOf(x)) })) })} />
          : <div className="fila"><button type="button" className="boton-corto" disabled={!ok} onClick={() => setConfirming(true)}>{t('wf.save')}</button><button type="button" className="secundario boton-corto" onClick={onCancel}>{t('cancel')}</button></div>}
      </>}
    </section>
  )
}

// De la previsión a la operación: lo que hay que comprar y las horas que hacen falta
function Operations({ company, data, when, canWrite, busy, open, onOpen, onCancel, onSave, onRemove }) {
  const { t, language } = useI18n()
  const [use, setUse] = useState(Boolean(data.saved?.use_in_plan))
  const [removing, setRemoving] = useState(false)
  const o = data.operations, h = o.housekeeping, eur = (v) => `${money(v, language)} €`, q = (v) => qty(v, language), n = (v) => intText(v, language)
  return (
    <section className="tarjeta ancho">
      <h2>{t('bk.op.title')}</h2>
      <p className="ayuda">{t('bk.op.help').replace('{n}', n(o.nights)).replace('{m}', when)}</p>
      <div className="comercio-cifras">
        {o.kitchen.map((k) => <Figure key={k.code} label={t('bk.op.kitchen').replace('{n}', nameOf(k, language))} value={eur(k.purchases)} help={t('bk.op.kitchenHelp').replace('{u}', q(k.units)).replace('{c}', eur(k.cost))} />)}
        {h && <Figure label={t('bk.op.rooms')} value={`${q(h.hours)} h`} help={t('bk.op.roomsHelp').replace('{n}', n(o.nights)).replace('{r}', q(h.norm))} />}
        {h?.real_hours != null && <Figure label={t('bk.op.real')} value={`${q(h.real_hours)} h`} help={t('bk.op.realHelp').replace('{r}', q(h.real_rate))} tone={Number(h.diff) < 0 ? 'mal' : ''} />}
      </div>
      {h?.real_hours != null && Number(h.diff) < 0 && <p className="aviso-suave">{t('bk.op.over').replace('{d}', q(Math.abs(h.diff)))}</p>}
      {!o.kitchen.length && <p className="ayuda">{t('bk.op.noRecipe')} <Link to={companyPath(company.id, 'recipes')}>{t('rt.sector.goRecipes')}</Link></p>}
      {!h && <p className="ayuda">{t('bk.op.noNorm')} <Link to={companyPath(company.id, 'norms')}>{t('rt.sector.goNorms')}</Link></p>}
      {data.saved && <p><strong>{t(data.saved.use_in_plan ? 'bk.op.nowPlan' : 'bk.op.nowOnly').replace('{n}', n(data.saved.nights)).replace('{d}', shortDate(data.saved.cut))}</strong> <Link to={companyPath(company.id, 'today')}>{t('bk.op.goToday')}</Link></p>}
      {canWrite && !open && !removing && <div className="fila no-imprimir"><button type="button" className="boton-corto" onClick={onOpen}>{t('bk.op.send')}</button>
        {data.saved && <button type="button" className="enlace" onClick={() => setRemoving(true)}>{t('bk.op.remove')}</button>}</div>}
      {removing && <Confirm busy={busy} label={t('bk.op.remove')} text={t('bk.op.removeConfirm')} onCancel={() => setRemoving(false)} onOk={onRemove} />}
      {open && <div className="reservas-operacion">
        {data.plan != null && <label className="casilla"><input type="checkbox" checked={use} onChange={(e) => setUse(e.target.checked)} /> <span>{t('bk.op.use')}</span></label>}
        <Confirm busy={busy} label={t('bk.op.send')} text={t(use ? 'bk.op.confirmPlan' : 'bk.op.confirm').replace('{n}', n(o.nights)).replace('{m}', when)} onCancel={onCancel} onOk={() => onSave(use)} /></div>}
    </section>
  )
}

// El segundo paso del caso del hotel: sí crea asientos, así que se pide aparte
export function FrontCase({ busy, open, onOpen, onCancel, onOk }) {
  const { t } = useI18n()
  return (
    <section className="tarjeta ancho no-imprimir">
      <h2>{t('bk.case.title')}</h2>
      <p>{t('bk.case.help')}</p>
      {open ? <Confirm busy={busy} label={t('bk.case.add')} text={t('bk.case.confirm')} onCancel={onCancel} onOk={() => onOk((r) => [t('bk.case.doneCancel').replace('{n}', r.cancelled), t(r.till ? 'bk.case.doneTill' : 'bk.case.noTill')])} />
        : <div className="fila"><button type="button" className="secundario boton-corto" onClick={onOpen}>{t('bk.case.add')}</button></div>}
    </section>
  )
}

// Anular: antes de confirmar se enseña qué pasa con el depósito ese día (erp.stay_cancel_preview)
export function CancelStay({ company, stay, today, onDone, onClose }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [date, setDate] = useState(today)
  const [busy, setBusy] = useState(false)
  const { data: x, error, loaded } = useRpc('stay_cancel_preview', { p_stay: stay.id, p_date: date }, [stay.id, date])
  const eur = (v) => `${money(v, language)} €`
  const say = (r) => t(`bk.cancel.${r.cancellation}`).replace('{d}', r.days_left).replace('{l}', r.refund_days).replace('{b}', eur(r.deposit)).replace('{t}', eur(r.tax)).replace('{r}', eur(r.refund))
  async function run() {
    setBusy(true)
    const { data, error: failed } = await supabase.rpc('stay_cancel', { p_stay: stay.id, p_date: date })
    setBusy(false)
    if (failed) return notice.error(failed, { company })
    notice.success({ title: t('bk.cancel.done').replace('{c}', stay.code), lines: [say(data), data.entry_no ? t('bk.cancel.entry').replace('{e}', data.entry_no) : t('dd.noEntries')] })
    onDone()
  }
  const rows = x && x.cancellation !== 'free' ? [['deposit', x.deposit, '438'], ['tax', x.tax, '477'], ...(x.cancellation === 'retained' ? [['kept', x.retained, '759']] : []), ['refund', x.refund, '572']] : []
  return (
    <div className="anular reservas-anular">
      <h3>{t('bk.cancel.title').replace('{c}', stay.code)}</h3>
      <label>{t('bk.cancel.date')}<input type="date" value={date} max={stay.check_in} onChange={(e) => e.target.value && setDate(e.target.value)} /></label>
      {error && <Broken title={t('bk.cancel.cannot')} error={error} company={company} />}
      {loaded && !error && x && <>
        <p><strong>{say(x)}</strong></p>
        {rows.length > 0 && <table className="tabla salida-tabla"><tbody>{rows.filter((r) => Number(r[1]) > 0).map(([k, v, account]) => (
          <tr key={k}><th scope="row">{t(`bk.cancel.row.${k}`)} <span className="codigo">{account}</span></th><td className="num">{eur(v)}</td></tr>))}</tbody></table>}
        {x.cancellation === 'retained' && <p className="ayuda">{t('bk.cancel.why')}</p>}
      </>}
      <div className="fila">
        <button type="button" className="secundario" onClick={onClose}>{t('bk.cancel.keep')}</button>
        <button type="button" disabled={busy || !loaded || Boolean(error)} onClick={run}>{t('bk.cancel.go')}</button>
      </div>
    </div>
  )
}
