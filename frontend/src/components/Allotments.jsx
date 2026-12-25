import { useEffect, useState } from 'react'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { monthLabel } from '../costs'
import { useNotice } from '../notice'
import { companyPath } from '../router'
import { supabase } from '../supabase'
import { canWriteIn, intText, pctText, useRpc } from '../retailKit'
import { addDay, toNumber } from '../daily'
import { contractForm, contractNights, contractOk, contractPayload } from '../allotments'
import { Confirm, Figure } from './Retail'
import { Broken, Label } from './Today'
import Link from './Link'
import Loading from './Loading'

// v1.8.0 · «CONTRATOS DE CUPO» (ADR 0119): las habitaciones que el hotel guarda cada noche a un cliente, cuántas vende y cuántas vuelven
// al hotel. Todo lo calcula SQL (erp.allotment_screen, 0144). Un contrato no crea asientos: los crea la factura del mes.
const nameOf = (x, language) => (language === 'en' && x.name_en) || x.name

export default function Allotments({ company, readOnly, month: asked }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [at, setAt] = useState({ month: /^\d{4}-\d{2}$/.test(asked ?? '') ? `${asked}-01` : null, date: null })
  const [round, setRound] = useState(0)
  const [form, setForm] = useState(null)       // el contrato que se escribe
  const [removing, setRemoving] = useState(null)
  const [busy, setBusy] = useState(false)
  const { data, error, loaded } = useRpc('allotment_screen', { p_company: company.id, p_date: at.date, p_month: at.month }, [company.id, at.date, at.month, round])
  if (error) return <Broken title={t('al.title')} error={error} company={company} />
  if (!loaded) return <Loading />
  const canWrite = canWriteIn(company, readOnly), [y, m] = data.month.split('-').map(Number), when = monthLabel(y, m, language), n = (v) => intText(v, language)
  const go = (step) => { setForm(null); setRemoving(null); setAt({ month: `${addDay(data.month, step < 0 ? -1 : 31).slice(0, 7)}-01`, date: null }) }
  const total = data.total, any = data.contracts.length > 0
  async function send(fn, args, title, lines, month) {
    setBusy(true)
    const { data: done, error: failed } = await supabase.rpc(fn, args)
    setBusy(false)
    if (failed) return notice.error(failed, { company })
    notice.success({ title: title(done), lines: lines(done) })
    setForm(null); setRemoving(null)
    if (month) setAt({ month, date: null })
    setRound((x) => x + 1)
  }
  return (
    <>
      <section className="tarjeta ancho">
        <div className="escandallo-cabecera">
          <div><h2>{t('al.titleMonth').replace('{m}', when)}</h2><p className="ayuda">{t('al.help')}</p></div>
          <div className="fila dia-elegido no-imprimir">
            <button type="button" className="secundario" aria-label={t('wf.previous')} onClick={() => go(-1)}>‹</button>
            <label>{t('al.date')}<input type="date" value={data.date} onChange={(e) => e.target.value && setAt({ month: data.month, date: e.target.value })} /></label>
            <button type="button" className="secundario" aria-label={t('wf.next')} onClick={() => go(1)}>›</button>
          </div>
        </div>
        <Label />
        {!any && <p>{t('al.empty').replace('{m}', when)}</p>}
        {any && <>
          <p className="leccion">{t('al.say').replace('{m}', when).replace('{a}', n(total.allotted)).replace('{s}', n(total.sold)).replace('{r}', n(total.released)) + (Number(total.held) > 0 ? ` ${t('al.sayHeld').replace('{h}', n(total.held))}` : '')}</p>
          <div className="comercio-cifras">
            <Figure label={t('al.use')} value={pctText(total.use_pct, language)} help={t('al.useHelp').replace('{s}', n(total.sold)).replace('{a}', n(total.allotted))} />
            <Figure label={t('al.released')} value={n(total.released)} help={t('al.releasedHelp')} />
            <Figure label={t('al.held')} value={n(total.held)} help={t('al.heldHelp')} />
          </div>
          <Nights days={data.days} when={when} />
          <p className="ayuda"><Link to={companyPath(company.id, `bookings/${data.month.slice(0, 7)}`)}>{t('bk.go')}</Link></p>
        </>}
      </section>
      {data.contracts.map((c) => (
        <section key={c.id} className="tarjeta ancho">
          <h2><span className="codigo">{c.code}</span> {c.partner}</h2>
          <p>{t('al.terms').replace('{r}', n(c.rooms)).replace('{f}', shortDate(c.start_date)).replace('{t}', shortDate(c.end_date))}</p>
          <table className="tabla salida-tabla cupo-tabla"><tbody>
            {c.lines.map((l) => <tr key={l.bundle}><th scope="row">{t('al.price').replace('{b}', nameOf(l, language))}</th><td className="num">{money(l.price, language)} €</td></tr>)}
            <tr><th scope="row">{t('al.releaseDays')}</th><td className="num">{t('al.days').replace('{n}', c.release_days)}</td></tr>
            <tr><th scope="row">{t('al.window')}</th><td className="num">{shortDate(c.first_release)} – {shortDate(c.last_release)}</td></tr>
            {data.contracts.length > 1 && <tr><th scope="row">{t('al.use')}</th><td className="num">{pctText(c.use_pct, language)}</td></tr>}
            {Number(c.extra) > 0 && <tr><th scope="row">{t('al.extra')}</th><td className="num">{n(c.extra)}</td></tr>}
          </tbody></table>
          {c.note && <p className="ayuda">{c.note}</p>}
          <p>{t('al.noGuarantee')}</p>
          <p className="no-imprimir"><Link to={companyPath(company.id, `statement/${c.partner_id}`)}>{t('al.goStatement')}</Link></p>
          {canWrite && form?.id !== c.id && removing !== c.id && <div className="fila no-imprimir">
            <button type="button" className="secundario boton-corto" onClick={() => { setRemoving(null); setForm(contractForm(c)) }}>{t('al.change')}</button>
            <button type="button" className="enlace" onClick={() => { setForm(null); setRemoving(c.id) }}>{t('al.remove')}</button></div>}
          {removing === c.id && <Confirm busy={busy} label={t('al.remove')} text={t('al.removeConfirm').replace('{c}', c.code)} onCancel={() => setRemoving(null)}
            onOk={() => send('delete_allotment_contract', { p_contract: c.id }, () => t('al.removed').replace('{c}', c.code), () => [t('dd.noEntries')])} />}
        </section>))}
      {canWrite && !form && <section className="tarjeta ancho no-imprimir"><h2>{t('al.newTitle')}</h2><p className="ayuda">{t('al.newHelp')}</p>
        <div className="fila"><button type="button" className="boton-corto" onClick={() => { setRemoving(null); setForm(contractForm(null)) }}>{t('al.new')}</button></div></section>}
      {canWrite && form && <Contract key={form.id ?? 'nuevo'} company={company} initial={form} busy={busy} onCancel={() => setForm(null)}
        onSave={(f) => send('save_allotment_contract', { p: contractPayload(company.id, f) }, (r) => t('al.saved').replace('{c}', r.code), (r) => [t('al.savedLine').replace('{n}', n(r.nights)), t('dd.noEntries')], `${f.from.slice(0, 7)}-01`)} />}
      {data.all.length > 0 && <section className="tarjeta ancho">
        <h2>{t('al.all')}</h2>
        <ul className="cupo-lista">{data.all.map((c) => (
          <li key={c.id}><button type="button" className="enlace" onClick={() => setAt({ month: `${c.start_date.slice(0, 7)}-01`, date: null })}>{c.code}</button> · {c.partner} · {shortDate(c.start_date)} – {shortDate(c.end_date)} · {t('al.perNight').replace('{n}', n(c.rooms))}</li>))}</ul>
        <p className="nota-fuente">{t('al.note')}</p>
      </section>}
    </>
  )
}

// El cupo noche a noche (SVG a mano): lo vendido, lo que ha vuelto al hotel y lo que se sigue guardando
function Nights({ days, when }) {
  const { t, language } = useI18n()
  const top = Math.max(...days.map((d) => Number(d.rooms))), w = 100 / days.length, KINDS = ['sold', 'released', 'held']
  return (
    <figure className="reservas-llegadas">
      <div className="reservas-eje" aria-hidden="true"><span>{intText(top, language)}</span><span>0</span></div>
      <svg viewBox="0 0 100 100" preserveAspectRatio="none" role="img" aria-label={t('al.barAria').replace('{m}', when)}>
        {days.map((d, i) => KINDS.map((k, j) => {
          const under = KINDS.slice(0, j).reduce((a, x) => a + Number(d[x]), 0), v = Number(d[k])
          return v > 0 && <rect key={`${d.day}-${k}`} x={i * w + w * 0.12} width={w * 0.76} y={100 - 100 * (under + v) / top} height={100 * v / top} className={`cupo-${k}`}><title>{`${shortDate(d.day)} · ${t(`al.bar.${k}`)}: ${v}`}</title></rect>
        }))}
      </svg>
      <div className="reservas-dias" aria-hidden="true">{days.map((d, i) => <span key={d.day}>{i === 0 || Number(d.day.slice(8)) % 5 === 0 ? Number(d.day.slice(8)) : ''}</span>)}</div>
      <figcaption className="ayuda leyenda-segmentos">{KINDS.map((k) => <span key={k}><i className={`muestra cupo-${k}`} /> {t(`al.bar.${k}`)}</span>)}</figcaption>
    </figure>
  )
}

function Contract({ company, initial, busy, onCancel, onSave }) {
  const { t, language } = useI18n()
  const [f, setF] = useState(initial)
  const [confirming, setConfirming] = useState(false)
  const [bundles, setBundles] = useState([])
  const [partners, setPartners] = useState([])
  useEffect(() => {
    let alive = true
    supabase.rpc('bundles_list', { p_company: company.id }).then(({ data }) => { if (alive) setBundles(data ?? []) })
    supabase.from('business_partners').select('id, name').eq('company_id', company.id).eq('partner_type', 'customer').order('name').then(({ data }) => { if (alive) setPartners(data ?? []) })
    return () => { alive = false }
  }, [company.id])
  const change = (next) => { setConfirming(false); setF({ ...f, ...next }) }
  const set = (k) => (e) => change({ [k]: e.target.value })
  const setLine = (i, k) => (e) => change({ lines: f.lines.map((l, j) => (j === i ? { ...l, [k]: e.target.value } : l)) })
  const nights = contractNights(f), who = partners.find((p) => p.id === f.partner)?.name ?? ''
  return (
    <section className="tarjeta ancho">
      <h2>{t(f.id ? 'al.changeTitle' : 'al.newTitle').replace('{c}', initial.code)}</h2>
      {bundles.length === 0 && <p className="aviso-suave">{t('ht.new.noBundles')}</p>}
      <div className="parte-campos cupo-campos">
        <label>{t('ht.col.code')}<input value={f.code} maxLength={20} placeholder="C-001" onChange={set('code')} /></label>
        <label>{t('ht.col.customer')}<select value={f.partner} onChange={set('partner')}><option value="">—</option>{partners.map((p) => <option key={p.id} value={p.id}>{p.name}</option>)}</select></label>
        <label>{t('al.form.from')}<input type="date" value={f.from} onChange={set('from')} /></label>
        <label>{t('al.form.to')}<input type="date" value={f.to} min={f.from || undefined} onChange={set('to')} /></label>
        <label>{t('al.form.rooms')}<input inputMode="numeric" value={f.rooms} onChange={set('rooms')} /></label>
        <label>{t('al.form.release')}<input inputMode="numeric" value={f.release} onChange={set('release')} /></label>
        <label>{t('cd.note')}<input value={f.note} maxLength={200} onChange={set('note')} /></label>
      </div>
      <p className="ayuda">{t('al.form.releaseHelp')}</p>
      {f.lines.map((l, i) => (
        <div key={i} className="parte-campos cupo-campos">
          <label>{t('ht.col.board')}<select value={l.bundle} onChange={setLine(i, 'bundle')}><option value="">—</option>{bundles.map((b) => <option key={b.code} value={b.code}>{b.code} · {nameOf(b, language)}</option>)}</select></label>
          <label>{t('al.form.price')}<input inputMode="decimal" value={l.price} onChange={setLine(i, 'price')} /></label>
        </div>))}
      {f.lines.length < bundles.length && <p><button type="button" className="enlace" onClick={() => change({ lines: [...f.lines, { bundle: '', price: '' }] })}>{t('al.form.more')}</button></p>}
      {confirming
        ? <Confirm busy={busy} label={t('wf.save')} onCancel={() => setConfirming(false)} onOk={() => onSave(f)}
            text={t('al.form.confirm').replace('{r}', intText(toNumber(f.rooms), language)).replace('{w}', who).replace('{f}', shortDate(f.from)).replace('{t}', shortDate(f.to)).replace('{n}', intText(nights, language)).replace('{d}', f.release)} />
        : <div className="fila"><button type="button" className="boton-corto" disabled={!contractOk(f)} onClick={() => setConfirming(true)}>{t('wf.save')}</button><button type="button" className="secundario boton-corto" onClick={onCancel}>{t('cancel')}</button></div>}
    </section>
  )
}
