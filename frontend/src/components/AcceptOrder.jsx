import { useEffect, useRef, useState } from 'react'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { monthLabel } from '../costs'
import { useNotice } from '../notice'
import { companyPath } from '../router'
import { supabase } from '../supabase'
import { canWriteIn, pctText, useRpc } from '../retailKit'
import { qty, toNumber } from '../daily'
import { ORDER_FIELDS, fine, orderForm, orderParams } from '../recipes'
import { Confirm } from './Retail'
import { Broken, Label } from './Today'
import ErrorBox from './ErrorBox'
import Link from './Link'
import Loading from './Loading'

// v1.6.0 · «¿ACEPTO ESTE PEDIDO O RESERVA?» (ADR 0117): lo que deja un pedido especial, menos lo que se pierde si quita el sitio a
// otro cliente. El coste completo se enseña al lado y no decide. Sirve para un hotel (habitaciones y noches), una fábrica, un
// obrador o unas horas de trabajo. Todo lo calcula SQL (erp.accept_order, 0142). No crea asientos.
const nameOf = (x, language) => (language === 'en' && x.name_en) || x.name
const VERDICT = { accept: ['green', '●'], reject: ['red', '▲'], indifferent: ['amber', '◆'] }
const same = (a, b) => JSON.stringify(a) === JSON.stringify(b)

export default function AcceptOrder({ company, readOnly }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [round, setRound] = useState(0)
  const [open, setOpen] = useState(null)        // { id, name, date, params } · id nulo: una petición nueva
  const [ask, setAsk] = useState(null)          // { id, action }
  const [busy, setBusy] = useState(false)
  const { data, error, loaded } = useRpc('order_requests_list', { p_company: company.id }, [company.id, round])
  if (error === 'dbMissing') return <section className="tarjeta ancho"><h2>{t('acp.title')}</h2><p>{t('esc.dbMissing')}</p></section>
  if (error) return <Broken title={t('acp.title')} error={error} company={company} />
  if (!loaded) return <Loading />
  const canWrite = canWriteIn(company, readOnly), requests = data.requests
  const current = open ?? (requests[0] ? { id: requests[0].id, name: requests[0].name, date: requests[0].request_date, params: requests[0].params }
    : { id: null, name: data.example ? t('acp.exampleName') : '', date: '', params: data.example ?? null })
  const saved = requests.find((q) => q.id === current.id)
  async function send(fn, args, title, lines) {
    setBusy(true)
    const { data: done, error: failed } = await supabase.rpc(fn, args)
    setBusy(false); setAsk(null)
    if (failed) return notice.error(failed, { company })
    notice.success({ title, lines: lines ?? [t('dd.noEntries')] })
    if (fn === 'save_order_request') setOpen({ id: done.id, name: args.p.name, date: args.p.request_date, params: args.p.params })
    if (fn === 'delete_order_request') setOpen(null)
    setRound((n) => n + 1)
  }
  const act = { accept: 'accepted', reject: 'rejected', reopen: 'pending' }
  return (
    <>
      <section className="tarjeta ancho">
        <h2>{t('acp.title')}</h2>
        <p className="ayuda">{t('acp.help')}</p>
        <Label />
        {requests.length === 0 ? <p>{t('acp.none')}</p> : (
          <div className="hoy-tarjetas">{requests.map((q) => {
            const r = q.result
            return (
              <article key={q.id} className={`hoy-tarjeta${q.id === current.id ? ' peticion-abierta' : ''}`}>
                <header><h3>{nameOf(q, language)}</h3><Verdict r={r} /></header>
                <p className="ayuda">{shortDate(q.request_date)} · {t(`acp.status.${q.status}`)}</p>
                <dl className="hoy-datos"><div><dt>{t('acp.leaves')}</dt><dd>{money(r.net, language)} €</dd></div><div><dt>{t('acp.units')}</dt><dd>{qty(r.units, language)}</dd></div></dl>
                <div className="fila no-imprimir">
                  {q.id !== current.id && <button type="button" className="secundario boton-corto" onClick={() => setOpen({ id: q.id, name: q.name, date: q.request_date, params: q.params })}>{t('acp.see')}</button>}
                  {canWrite && (q.status === 'pending' ? ['accept', 'reject'] : ['reopen']).map((a) => <button key={a} type="button" className="secundario boton-corto" onClick={() => setAsk({ id: q.id, action: a })}>{t(`acp.do.${a}`)}</button>)}
                  {canWrite && <button type="button" className="enlace" onClick={() => setAsk({ id: q.id, action: 'remove' })}>{t('wf.remove')}</button>}
                </div>
                {ask?.id === q.id && <Confirm busy={busy} label={t(ask.action === 'remove' ? 'wf.remove' : `acp.do.${ask.action}`)} text={t(`acp.ask.${ask.action}`).replace('{n}', nameOf(q, language))} onCancel={() => setAsk(null)}
                  onOk={() => (ask.action === 'remove' ? send('delete_order_request', { p_request: q.id }, t('acp.removed')) : send('decide_order_request', { p_request: q.id, p_status: act[ask.action] }, t(`acp.done.${ask.action}`)))} />}
              </article>)
          })}</div>)}
        {(requests.length > 0 || open || data.example) && <div className="fila no-imprimir"><button type="button" className="boton-corto" onClick={() => setOpen({ id: null, key: Date.now(), name: '', date: '', params: null })}>{t('acp.new')}</button></div>}
      </section>
      <Calculator key={`${current.id ?? current.key ?? 'nueva'}-${saved?.status}`} company={company} data={data} current={current} saved={saved} canWrite={canWrite} busy={busy}
        onSave={(p) => send('save_order_request', { p }, t('acp.saved'))} />
    </>
  )
}

function Verdict({ r }) {
  const { t } = useI18n()
  const [tone, icon] = VERDICT[r.recommendation]
  return <span className={`semaforo ${tone}`}><span aria-hidden="true">{icon}</span> {t(`acp.verdict.${r.recommendation}`)}</span>
}

// Los datos de la petición y su cuenta, que se rehace al cambiar cualquiera
function Calculator({ company, data, current, saved, canWrite, busy, onSave }) {
  const { t, language } = useI18n()
  // una petición guardada en un hotel puede ser un encargo suelto (unidades): se enseña con los campos con los que se guardó
  const kind = current.params ? (current.params.rooms != null ? 'hotel' : 'order') : data.kind
  const [f, setF] = useState(() => orderForm(kind, current.params))
  const [head, setHead] = useState({ name: current.name, date: current.date })
  const [confirming, setConfirming] = useState(false)
  const [state, setState] = useState({ result: saved?.result ?? null, error: '' })
  const seq = useRef(0)
  const params = orderParams(kind, f), key = JSON.stringify(params), decided = saved && saved.status !== 'pending'
  useEffect(() => {
    const p = JSON.parse(key), my = ++seq.current
    if (!p || decided) return undefined
    const timer = setTimeout(() => supabase.rpc('accept_order', { p: { ...p, company_id: company.id } }).then(({ data: result, error }) => {
      if (my === seq.current) setState(error ? { result: null, error: error.message } : { result, error: '' })
    }), 250)
    return () => clearTimeout(timer)
  }, [key, decided, company.id])
  const field = (k, group) => (
    <label key={k}>{t(`acp.f.${kind}.${k}`)}
      <input type={k === 'check_in' ? 'date' : undefined} inputMode={k === 'check_in' ? undefined : 'decimal'} value={f[k]} disabled={decided} aria-invalid={k !== 'check_in' && !(toNumber(f[k]) >= 0)} onChange={(e) => setF({ ...f, [k]: e.target.value })}
        placeholder={k === 'expected_pct' && state.result?.month ? qty(state.result.month.pct, language) : ''} />
      {group === 'other' && <small>{t(`acp.h.${k}`)}</small>}</label>)
  const cost = (i, v) => setF({ ...f, costs: f.costs.map((c, n) => (n === i ? { ...c, ...v } : c)) })
  const r = params || decided ? state.result : null
  const changed = !saved || !same(params, orderParams(kind, orderForm(kind, saved.params))) || head.name !== saved.name || head.date !== saved.request_date
  return (
    <>
      <section className="tarjeta ancho">
        <h2>{current.id ? nameOf(saved ?? current, language) : t('acp.newTitle')}</h2>
        {decided && <p className="aviso-suave">{t('acp.decided')}</p>}
        <div className="parte-campos">{ORDER_FIELDS[kind].ask.map((k) => field(k, 'ask'))}</div>
        <h3>{t(`acp.variable.${kind}`)}</h3>
        <p className="ayuda">{t(`acp.variableHelp.${kind}`)}</p>
        <div className="parte-campos">
          {f.costs.map((c, i) => (c.key
            ? <label key={c.key}>{t(`acp.cost.${c.key}`)}<input inputMode="decimal" value={c.amount} disabled={decided} aria-invalid={!(toNumber(c.amount) >= 0)} onChange={(e) => cost(i, { amount: e.target.value })} /></label>
            : <div key={`c${i}`} className="peticion-coste"><label>{t('acp.costName')}<input value={c.name ?? ''} maxLength={60} disabled={decided} onChange={(e) => cost(i, { name: e.target.value })} /></label><label>€<input inputMode="decimal" value={c.amount} disabled={decided} aria-invalid={!(toNumber(c.amount) >= 0)} onChange={(e) => cost(i, { amount: e.target.value })} /></label></div>))}
          {data.recipes.length > 0 && <label>{t('acp.recipe')}<select value={f.recipe} disabled={decided} onChange={(e) => setF({ ...f, recipe: e.target.value })}><option value="">{t('acp.noRecipe')}</option>{data.recipes.map((x) => <option key={x.code} value={x.code}>{nameOf(x, language)}</option>)}</select></label>}
        </div>
        {!decided && f.costs.length < 12 && <div className="fila no-imprimir"><button type="button" className="secundario boton-corto" onClick={() => setF({ ...f, costs: [...f.costs, { name: '', amount: '' }] })}>{t('acp.addCost')}</button></div>}
        <h3>{t(`acp.place.${kind}`)}</h3>
        <div className="parte-campos">{ORDER_FIELDS[kind].other.map((k) => field(k, 'other'))}</div>
        {kind === 'hotel' && !decided && <div className="fila no-imprimir"><button type="button" className="secundario boton-corto" onClick={() => setF({ ...f, expected_pct: f.expected_pct === '99' ? '' : '99' })}>{t(f.expected_pct === '99' ? 'acp.monthPct' : 'acp.try99')}</button></div>}
      </section>
      <section className="tarjeta ancho" aria-live="polite">
        <h2>{t('acp.answer')}</h2>
        {state.error ? <ErrorBox error={state.error} company={company} /> : !r ? <p>{t('acp.fill')}</p> : <Answer r={r} kind={kind} company={company} />}
        {canWrite && !decided && r && changed && <>
          <h3>{t('acp.saveTitle')}</h3>
          <div className="parte-campos">
            <label>{t('acp.name')}<input value={head.name} maxLength={100} onChange={(e) => setHead({ ...head, name: e.target.value })} /></label>
            <label>{t('acp.date')}<input type="date" value={head.date} onChange={(e) => setHead({ ...head, date: e.target.value })} /></label>
          </div>
          {confirming ? <Confirm busy={busy} label={t('wf.save')} text={t('acp.saveConfirm')} onCancel={() => setConfirming(false)}
              onOk={() => { setConfirming(false); onSave({ company_id: company.id, request_id: current.id, name: head.name.trim(), name_en: saved && head.name === saved.name ? saved.name_en : null, request_date: head.date, params }) }} />
            : <div className="fila"><button type="button" className="boton-corto" disabled={!head.name.trim() || !head.date} onClick={() => setConfirming(true)}>{t('wf.save')}</button></div>}
        </>}
      </section>
    </>
  )
}

// La respuesta: el veredicto, la cuenta en cuatro líneas y, aparte, el coste completo
function Answer({ r, kind, company }) {
  const { t, language } = useI18n()
  const eur = (v) => `${money(v, language)} €`, each = (v) => `${fine(v, language)} €`, n = (v) => qty(v, language), unit = t(`acp.unitOne.${kind}`)
  const minus = (v) => (Number(v) === 0 ? eur(0) : `−${eur(v)}`), free = r.free == null ? null : Math.max(Number(r.free), 0)
  const rows = [
    ['income', t('acp.row.incomeCalc').replace('{u}', n(r.units)).replace('{p}', each(r.price)), eur(r.income)],
    ['variable', t('acp.row.incomeCalc').replace('{u}', n(r.units)).replace('{p}', each(r.variable_cost)), minus(Number(r.income) - Number(r.margin))],
    ['margin', t('acp.row.marginCalc').replace('{m}', each(r.unit_margin)).replace('{u}', unit), eur(r.margin), 'total'],
    ['displaced', r.displaces ? t('acp.row.incomeCalc').replace('{u}', n(r.displaced)).replace('{p}', each(r.displaced_margin)) : t('acp.row.nobody'), minus(r.displaced_cost)],
    ['net', '', eur(r.net), 'total'],
  ]
  return (
    <div className="respuesta-pedido">
      <p className={`respuesta-veredicto ${VERDICT[r.recommendation][0]}`}><span aria-hidden="true">{VERDICT[r.recommendation][1]}</span> <strong>{t(`acp.say.${r.recommendation}`).replace('{n}', eur(Math.abs(r.net)))}</strong></p>
      <p>{r.free == null ? t('acp.unknownFree') : t(r.displaces ? `acp.noRoom.${kind}` : `acp.room.${kind}`).replace('{f}', n(free)).replace('{u}', n(r.needed)).replace('{d}', n(r.displaced)).replace('{p}', each(r.displaced_margin))}</p>
      <table className="tabla salida-tabla"><tbody>{rows.map(([k, how, v, cls]) => (
        <tr key={k} className={cls ?? ''}><th scope="row">{t(`acp.row.${k}`)}{how && <small> {how}</small>}</th><td className={`num ${k === 'net' ? (Number(r.net) < 0 ? 'mal' : 'bien') : ''}`}>{v}</td></tr>))}</tbody></table>
      <p className="ayuda">{t('acp.minPrice').replace('{p}', each(r.min_price)).replace('{u}', unit)} {r.month && t('acp.monthFact').replace('{m}', monthLabel(...r.month.month.split('-').map(Number).slice(0, 2), language)).replace('{p}', pctText(r.month.pct, language)).replace('{f}', n(r.month.free))}</p>
      {r.full_cost != null && <div className="aviso-suave"><strong>{t('acp.fullTitle').replace('{c}', eur(r.full_cost)).replace('{u}', unit)}</strong>
        <p>{r.full_cost_parts && `${t('acp.fullParts').replace('{a}', eur(r.full_cost_parts.cpor)).replace('{b}', eur(r.full_cost_parts.undistributed))} `}{t(Number(r.full_cost_gap) < 0 ? 'acp.fullBelow' : 'acp.fullAbove').replace('{g}', eur(Math.abs(r.full_cost_gap)))} {t('acp.fullWhy')}</p></div>}
      {kind === 'hotel' && <p className="ayuda no-imprimir">{t('acp.datesNote')} <Link to={companyPath(company.id, 'hotel_stays')}>{t('acp.goStays')}</Link></p>}
    </div>
  )
}
