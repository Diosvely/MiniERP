import { useState } from 'react'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { monthLabel } from '../costs'
import { useNotice } from '../notice'
import { supabase } from '../supabase'
import { canWriteIn, useRpc } from '../retailKit'
import { addDay, qty, toNumber } from '../daily'
import { PARAMS, inverse, paramForm, readParams } from '../capacity'
import { Confirm } from './Retail'
import { Broken, Label } from './Today'
import Loading from './Loading'

// v1.0.0 · «PLANTILLA» y «NORMAS» (ADR 0111): quién trabaja en cada puesto, qué días no está y cuánto se hace en una hora. De aquí
// sale «¿Llego con la gente que tengo?», en Hoy. Del motivo de una ausencia solo se guarda la clase: nunca un diagnóstico.
const REASONS = ['sick', 'holiday', 'leave']
const comma = (v) => (v == null ? '' : String(Number(v)).replace('.', ','))
const monthEnd = (first) => addDay(`${addDay(first, 31).slice(0, 7)}-01`, -1)

function useSetup(company) {
  const [round, setRound] = useState(0)
  const [month, setMonth] = useState(null)
  const state = useRpc('capacity_setup', { p_company: company.id, p_month: month }, [company.id, month, round])
  return { ...state, setMonth, reload: () => setRound((n) => n + 1) }
}

// Guardar con su confirmación y su aviso
function useSend(company, reload) {
  const { t } = useI18n()
  const notice = useNotice()
  const [busy, setBusy] = useState(false)
  async function send(fn, args, title, done) {
    setBusy(true)
    const { error } = await supabase.rpc(fn, args)
    setBusy(false)
    if (error) return notice.error(error, { company })
    notice.success({ title, lines: [t('wf.noEntries')] })
    done?.(); reload()
  }
  return [busy, send]
}

const usable = (data) => ['factory', 'services', 'hotel'].includes(data.engine)   // v1.10.0 · el hotel también (ADR 0121)
const postName = (data, code, language) => { const p = data.posts[code]; return p ? (language === 'en' && p.name_en) || p.name : code }

function Post({ data, value, onChange, disabled }) {
  const { t, language } = useI18n()
  const codes = Object.keys(data.posts)
  if (data.engine === 'services') return <label>{t('wf.post')}<select value={value} disabled={disabled} onChange={(e) => onChange(e.target.value)}><option value="">{t('wf.choose')}</option>{codes.map((c) => <option key={c} value={c}>{postName(data, c, language)}</option>)}</select></label>
  const known = [...new Set([...data.people.map((p) => p.post), ...data.norms.map((n) => n.post)])]
  return <label>{t('wf.post')}<input value={value} maxLength={60} list="puestos" disabled={disabled} onChange={(e) => onChange(e.target.value)} /><datalist id="puestos">{known.map((k) => <option key={k} value={k} />)}</datalist></label>
}

export function Workforce({ company, readOnly }) {
  const { t, language } = useI18n()
  const { data, error, loaded, setMonth, reload } = useSetup(company)
  const [busy, send] = useSend(company, reload)
  const [form, setForm] = useState(null)       // { kind: 'person' | 'absence', … }
  const [confirming, setConfirming] = useState(null)
  if (!loaded) return <Loading />
  if (error === 'dbMissing') return <section className="tarjeta ancho"><h2>{t('wf.title')}</h2><p>{t('cap.dbMissing')}</p></section>
  if (error) return <Broken title={t('wf.title')} error={error} company={company} />
  if (!usable(data)) return <section className="tarjeta ancho"><h2>{t('wf.title')}</h2><p>{t('wf.otherBusiness')}</p></section>
  const canWrite = canWriteIn(company, readOnly), [y, m] = data.month.split('-').map(Number)
  const open = (f) => { setConfirming(null); setForm(f) }, close = () => { setConfirming(null); setForm(null) }
  const go = (n) => { close(); setMonth(n < 0 ? `${addDay(data.month, -1).slice(0, 7)}-01` : addDay(monthEnd(data.month), 1)) }
  const person = form?.kind === 'person' ? form : null, absence = form?.kind === 'absence' ? form : null
  const monthOk = !person?.month?.trim() || (toNumber(person.month) > 0 && toNumber(person.month) <= 250)
  const personOk = person && monthOk && (person.id || person.who) && person.post.trim() && toNumber(person.hours) > 0 && toNumber(person.hours) <= 12 && toNumber(person.wage) >= 0
  const absenceOk = absence && absence.person && absence.from && absence.to >= absence.from
  const nameOf = (id) => data.people.find((p) => p.id === id)?.name ?? ''
  function savePerson() {
    const [kind, id] = person.id ? [person.employee_id ? 'employee' : 'staff', person.employee_id ?? person.staff_id] : person.who.split(':')
    send('save_workforce_person', { p: { company_id: company.id, [`${kind}_id`]: id, post: person.post, hours_day: toNumber(person.hours), hour_wage: toNumber(person.wage), month_hours: person.month?.trim() ? toNumber(person.month) : null, start_date: person.start || null, end_date: person.end || null } }, t('wf.personSaved'), close)
  }
  return (
    <>
      <section className="tarjeta ancho plantilla">
        <h2>{t('wf.title')}</h2>
        <p className="ayuda">{t('wf.help')}</p>
        <Label />
        <div className="fila dia-elegido no-imprimir">
          <button type="button" className="secundario" aria-label={t('wf.previous')} onClick={() => go(-1)}>‹</button>
          <strong className="plantilla-mes">{monthLabel(y, m, language)}</strong>
          <button type="button" className="secundario" aria-label={t('wf.next')} onClick={() => go(1)}>›</button>
        </div>
        {data.people.length === 0 ? <p>{t('wf.nobody')}</p> : (
          <div className="plantilla-fichas">{data.people.map((p) => (
            <article key={p.id} className="plantilla-ficha">
              <header><h3>{p.name}</h3><span>{postName(data, p.post, language)}{p.fixed_discontinuous && ` · ${t('nom.contract.fixed_discontinuous')}`}</span></header>
              <dl className="hoy-datos">
                <div><dt>{t('wf.hoursDay')}</dt><dd>{qty(p.hours_day, language)}</dd></div><div><dt>{t('wf.wage')}</dt><dd>{money(p.hour_wage, language)} €</dd></div>
                {p.month_hours == null ? <div><dt>{t('wf.daysMonth')}</dt><dd>{p.days ?? 0}</dd></div> : <div><dt>{t('wf.thisMonth')}</dt><dd>{qty(p.capacity ?? 0, language)} h</dd></div>}
                {p.employee_id && <div><dt>{t('wf.overtime')}</dt><dd>{t('wf.overtimeOf').replace('{a}', qty(p.overtime ?? 0, language)).replace('{b}', qty(data.settings.overtime_cap, language))}</dd></div>}
              </dl>
              {p.absences.map((a) => (
                <p key={a.from} className="aviso-suave">{t(`wf.reason.${a.reason}`)}: {t('wf.fromTo').replace('{a}', shortDate(a.from)).replace('{b}', shortDate(a.to))}
                  {canWrite && <> <button type="button" className="enlace no-imprimir" onClick={() => open({ kind: 'back', person: p.id, from: a.from, to: a.to })}>{t('wf.removeAbsence')}</button></>}</p>))}
              {form?.kind === 'back' && form.person === p.id && <Confirm busy={busy} label={t('wf.removeAbsence')} text={t('wf.backConfirm').replace('{n}', p.name).replace('{a}', shortDate(form.from)).replace('{b}', shortDate(form.to))} onCancel={close}
                onOk={() => send('save_availability', { p: { company_id: company.id, person_id: p.id, from: form.from, to: form.to } }, t('wf.absenceRemoved'), close)} />}
              {form?.kind === 'remove' && form.person === p.id && <Confirm busy={busy} label={t('wf.remove')} text={t('wf.removeConfirm').replace('{n}', p.name)} onCancel={close} onOk={() => send('delete_workforce_person', { p_person: p.id }, t('wf.removed'), close)} />}
              {canWrite && <div className="fila no-imprimir">
                <button type="button" className="secundario boton-corto" onClick={() => open({ kind: 'absence', person: p.id, from: data.month, to: data.month, reason: 'sick' })}>{t('wf.addAbsence')}</button>
                <button type="button" className="enlace" onClick={() => open({ kind: 'person', id: p.id, employee_id: p.employee_id, staff_id: p.staff_id, name: p.name, post: p.post, hours: comma(p.hours_day), wage: comma(p.hour_wage), month: comma(p.month_hours), start: p.start_date ?? '', end: p.end_date ?? '' })}>{t('wf.edit')}</button>
                <button type="button" className="enlace" onClick={() => open({ kind: 'remove', person: p.id })}>{t('wf.remove')}</button>
              </div>}
            </article>))}</div>)}
        {canWrite && !person && data.candidates.length > 0 && <div className="fila no-imprimir"><button type="button" className="boton-corto" onClick={() => open({ kind: 'person', who: '', post: data.engine === 'services' ? '' : data.people[0]?.post ?? '', hours: '8', wage: '', month: data.engine === 'hotel' ? '160' : '', start: '', end: '' })}>{t('wf.addPerson')}</button></div>}
      </section>
      {person && (
        <section className="tarjeta ancho">
          <h2>{person.id ? t('wf.editTitle').replace('{n}', person.name) : t('wf.addPerson')}</h2>
          <div className="parte-campos">
            {!person.id && <label>{t('wf.person')}<select value={person.who} onChange={(e) => { const c = data.candidates.find((x) => `${x.kind}:${x.id}` === e.target.value); setForm({ ...person, who: e.target.value, post: c?.post ?? person.post }) }}><option value="">{t('wf.choose')}</option>{data.candidates.map((c) => <option key={c.id} value={`${c.kind}:${c.id}`}>{c.name}</option>)}</select></label>}
            <Post data={data} value={person.post} onChange={(post) => setForm({ ...person, post })} />
            <label>{t('wf.hoursDay')}<input inputMode="decimal" value={person.hours} aria-invalid={!(toNumber(person.hours) > 0 && toNumber(person.hours) <= 12)} onChange={(e) => setForm({ ...person, hours: e.target.value })} /></label>
            <label>{t('wf.wage')}<input inputMode="decimal" value={person.wage} aria-invalid={!(toNumber(person.wage) >= 0)} onChange={(e) => setForm({ ...person, wage: e.target.value })} /></label>
            <label>{t('wf.monthHours')}<input inputMode="decimal" value={person.month} aria-invalid={!monthOk} onChange={(e) => setForm({ ...person, month: e.target.value })} /><small>{t('wf.monthHoursHelp')}</small></label>
            <label>{t('wf.start')}<input type="date" value={person.start} onChange={(e) => setForm({ ...person, start: e.target.value })} /></label>
            <label>{t('wf.end')}<input type="date" value={person.end} onChange={(e) => setForm({ ...person, end: e.target.value })} /></label>
          </div>
          <p className="ayuda">{t('wf.wageHelp')}</p>
          {confirming ? <Confirm busy={busy} label={t('wf.save')} text={t('wf.personConfirm')} onCancel={() => setConfirming(null)} onOk={savePerson} />
            : <div className="fila"><button type="button" className="boton-corto" disabled={!personOk} onClick={() => setConfirming(true)}>{t('wf.save')}</button><button type="button" className="secundario boton-corto" onClick={close}>{t('cancel')}</button></div>}
        </section>)}
      {absence && (
        <section className="tarjeta ancho">
          <h2>{t('wf.absenceTitle').replace('{n}', nameOf(absence.person))}</h2>
          <div className="parte-campos">
            <label>{t('wf.reasonLabel')}<select value={absence.reason} onChange={(e) => setForm({ ...absence, reason: e.target.value })}>{REASONS.map((r) => <option key={r} value={r}>{t(`wf.reason.${r}`)}</option>)}</select></label>
            <label>{t('wf.from')}<input type="date" value={absence.from} onChange={(e) => setForm({ ...absence, from: e.target.value, to: e.target.value > absence.to ? e.target.value : absence.to })} /></label>
            <label>{t('wf.to')}<input type="date" value={absence.to} aria-invalid={!absenceOk} onChange={(e) => setForm({ ...absence, to: e.target.value })} /></label>
          </div>
          <p className="ayuda">{t('wf.absenceHelp')}</p>
          {confirming ? <Confirm busy={busy} label={t('wf.save')} text={t('wf.absenceConfirm').replace('{n}', nameOf(absence.person)).replace('{a}', shortDate(absence.from)).replace('{b}', shortDate(absence.to))} onCancel={() => setConfirming(null)}
              onOk={() => send('save_availability', { p: { company_id: company.id, person_id: absence.person, from: absence.from, to: absence.to, reason: absence.reason } }, t('wf.absenceSaved'), close)} />
            : <div className="fila"><button type="button" className="boton-corto" disabled={!absenceOk} onClick={() => setConfirming(true)}>{t('wf.save')}</button><button type="button" className="secundario boton-corto" onClick={close}>{t('cancel')}</button></div>}
        </section>)}
    </>
  )
}

export function Norms({ company, readOnly }) {
  const { t, language } = useI18n()
  const { data, error, loaded, reload } = useSetup(company)
  const [busy, send] = useSend(company, reload)
  const [form, setForm] = useState(null)       // { id?, post, product, units }
  const [confirming, setConfirming] = useState(null)
  if (!loaded) return <Loading />
  if (error === 'dbMissing') return <section className="tarjeta ancho"><h2>{t('wf.norms.title')}</h2><p>{t('cap.dbMissing')}</p></section>
  if (error) return <Broken title={t('wf.norms.title')} error={error} company={company} />
  const hotel = data.engine === 'hotel'   // v1.6.0 · en un hotel, las habitaciones que se limpian en una hora (ADR 0117)
  if (!usable(data)) return <section className="tarjeta ancho"><h2>{t('wf.norms.title')}</h2><p>{t('wf.otherBusiness')}</p></section>
  const canWrite = canWriteIn(company, readOnly), factory = data.engine === 'factory', four = (v) => Number(v).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { maximumFractionDigits: 4 })
  const product = (n) => (n.product_id ? (language === 'en' && n.product_en) || n.product : t('wf.norms.all')), close = () => { setForm(null); setConfirming(null) }
  const units = form && toNumber(form.units), ok = form && form.post.trim() && units > 0
  return (
    <>
      <section className="tarjeta ancho">
        <h2>{t('wf.norms.title')}</h2>
        <p className="ayuda">{t(factory ? 'wf.norms.help' : hotel ? 'wf.norms.helpHotel' : 'wf.norms.helpServices')}</p>
        <Label />
        {data.norms.length === 0 ? <p>{t('wf.norms.none')}</p> : (
          <div className="tabla-ancha"><table className="tabla capacidad-puestos">
            <thead><tr><th>{t('wf.post')}</th>{factory && <th>{t('wf.norms.product')}</th>}<th className="num">{t(factory ? 'wf.norms.perHour' : hotel ? 'wf.norms.roomsHour' : 'wf.norms.billable')}</th><th className="num no-movil">{t(factory ? 'wf.norms.perUnit' : hotel ? 'wf.norms.perRoom' : 'wf.norms.perBillable')}</th>{canWrite && <th className="no-imprimir" aria-label={t('wf.norms.actions')} />}</tr></thead>
            <tbody>{data.norms.map((n) => (
              <tr key={n.id}><th scope="row">{postName(data, n.post, language)}</th>{factory && <td>{product(n)}</td>}<td className="num">{four(n.units_per_hour)}</td><td className="num no-movil">{four(inverse(Number(n.units_per_hour)))} h</td>
                {canWrite && <td className="no-imprimir"><button type="button" className="enlace" onClick={() => { setConfirming(null); setForm({ id: n.id, post: n.post, product: n.product_id ?? '', units: comma(n.units_per_hour) }) }}>{t('wf.edit')}</button> <button type="button" className="enlace" onClick={() => { setForm(null); setConfirming(n) }}>{t('wf.remove')}</button></td>}</tr>))}</tbody>
          </table></div>)}
        {confirming?.id && !form && <Confirm busy={busy} label={t('wf.remove')} text={t(hotel ? 'wf.norms.removeConfirmHotel' : 'wf.norms.removeConfirm').replace('{p}', postName(data, confirming.post, language)).replace('{l}', product(confirming))} onCancel={close} onOk={() => send('delete_productivity_norm', { p_norm: confirming.id }, t('wf.norms.removed'), close)} />}
        {canWrite && !form && !confirming && <div className="fila no-imprimir"><button type="button" className="boton-corto" onClick={() => setForm({ post: data.people[0]?.post ?? '', product: '', units: '' })}>{t('wf.norms.add')}</button></div>}
        {form && <div className="calendario-dia">
          <h3>{t(form.id ? 'wf.norms.edit' : 'wf.norms.add')}</h3>
          <div className="parte-campos">
            <Post data={data} value={form.post} disabled={!!form.id} onChange={(post) => setForm({ ...form, post })} />
            {factory && <label>{t('wf.norms.product')}<select value={form.product} disabled={!!form.id} onChange={(e) => setForm({ ...form, product: e.target.value })}><option value="">{t('wf.norms.all')}</option>{data.products.map((p) => <option key={p.id} value={p.id}>{(language === 'en' && p.name_en) || p.name}</option>)}</select></label>}
            <label>{t(factory ? 'wf.norms.perHour' : hotel ? 'wf.norms.roomsHour' : 'wf.norms.billable')}<input inputMode="decimal" value={form.units} aria-invalid={form.units !== '' && !(units > 0)} onChange={(e) => setForm({ ...form, units: e.target.value })} />{units > 0 && <small>{t(hotel ? 'wf.norms.equalsHotel' : 'wf.norms.equals').replace('{h}', four(inverse(units)))}</small>}</label>
          </div>
          {confirming ? <Confirm busy={busy} label={t('wf.save')} text={t(hotel ? 'wf.norms.confirmHotel' : 'wf.norms.confirm')} onCancel={() => setConfirming(null)} onOk={() => send('save_productivity_norm', { p: { company_id: company.id, post: form.post, product_id: form.product || null, units_per_hour: units } }, t('wf.norms.saved'), close)} />
            : <div className="fila"><button type="button" className="boton-corto" disabled={!ok} onClick={() => setConfirming(true)}>{t('wf.save')}</button><button type="button" className="secundario boton-corto" onClick={close}>{t('cancel')}</button></div>}
        </div>}
      </section>
      {(!hotel || data.people.length > 0) && <Params key={JSON.stringify(data.settings)} settings={data.settings} factory={factory} canWrite={canWrite} busy={busy} onSave={(values) => send('save_capacity_settings', { p: { company_id: company.id, ...values } }, t('wf.params.saved'))} />}
    </>
  )
}

// Con qué números se comparan las salidas
function Params({ settings, factory, canWrite, busy, onSave }) {
  const { t } = useI18n()
  const [f, setF] = useState(() => paramForm(settings))
  const [confirming, setConfirming] = useState(false)
  const { values, bad } = readParams(f)
  return (
    <section className="tarjeta ancho">
      <h2>{t('wf.params.title')}</h2>
      <p className="ayuda">{t('wf.params.help')}</p>
      <div className="parte-campos parametros-capacidad">{PARAMS.filter((k) => factory || k !== 'bonus_per_unit').map((k) => (
        <label key={k}>{t(`wf.params.${k}`)}<input inputMode="decimal" value={f[k]} disabled={!canWrite} aria-invalid={bad.includes(k)} onChange={(e) => setF({ ...f, [k]: e.target.value })} /><small>{t(`wf.params.h.${k}`)}</small></label>))}</div>
      {bad.length > 0 && <p className="aviso">{t('wf.params.bad').replace('{l}', bad.map((k) => t(`wf.params.${k}`)).join(' · '))}</p>}
      {canWrite && (confirming
        ? <Confirm busy={busy} label={t('wf.save')} text={t('wf.params.confirm')} onCancel={() => setConfirming(false)} onOk={() => { setConfirming(false); onSave(values) }} />
        : <div className="fila"><button type="button" className="boton-corto" disabled={bad.length > 0} onClick={() => setConfirming(true)}>{t('wf.params.save')}</button></div>)}
    </section>
  )
}
