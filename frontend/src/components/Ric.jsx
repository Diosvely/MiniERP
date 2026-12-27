import { useEffect, useState } from 'react'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { friendlyError } from '../errors'
import { useNotice } from '../notice'
import { companyPath } from '../router'
import { supabase } from '../supabase'
import { todayIso } from '../workDate'
import { canWriteIn, intText, pctText, useRpc } from '../retailKit'
import { toNumber } from '../daily'
import { EXAMPLE, KINDS, SHORT_DATES, amountOf, followDate, investmentForm, investmentOk, investmentPayload, ricEntries, ricExample, securitiesLeft, splitParts } from '../ric'
import { Confirm, Figure } from './Retail'
import { Light } from './Bookings'
import { Broken } from './Today'
import Link from './Link'
import Loading from './Loading'

// v1.9.0 · «RESERVA PARA INVERSIONES EN CANARIAS» (ADR 0120): una calculadora explicada paso a paso (con el ejemplo o con los datos de la
// empresa), la dotación, el plan de inversión y su seguimiento. Lo de la empresa lo calcula SQL (erp.ric_limit y erp.ric_status, 0145)
const fill = (text, values) => Object.entries(values).reduce((s, [k, v]) => s.replaceAll(`{${k}}`, v), text)

export default function Ric({ company, readOnly }) {
  const { t } = useI18n()
  const notice = useNotice()
  const [round, setRound] = useState(0)
  const [base, setBase] = useState(null)      // ejercicios, dotaciones y bienes de la empresa
  const [mode, setMode] = useState('example')
  const [busy, setBusy] = useState(false)
  const canary = company.tax_territory === 'canary_islands'
  useEffect(() => {
    let alive = true
    Promise.all([
      supabase.from('fiscal_years').select('year, status').eq('company_id', company.id).order('year'),
      supabase.from('ric_allocations').select('id, year, amount, dividend, legal_reserve, legal_auto, late_rate').eq('company_id', company.id).order('year'),
      supabase.from('fixed_assets').select('id, code, name, cost, start_date').eq('company_id', company.id).order('code'),
      company.case_key === 'cardon_azul' ? supabase.rpc('hotel_ric_state', { p_company: company.id }) : { data: null },
    ]).then(([y, a, f, h]) => { if (alive) setBase({ error: a.error, years: y.data ?? [], allocations: a.data ?? [], assets: f.data ?? [], hotel: h.data ?? null }) })
    return () => { alive = false }
  }, [company.id, company.case_key, round])
  if (!base) return <Loading />
  if (base.error && ['42P01', 'PGRST205'].includes(base.error.code)) return <section className="tarjeta ancho"><h2>{t('ric.title')}</h2><p>{t('ric.dbMissing')}</p></section>
  if (base.error) return <Broken title={t('ric.title')} error={base.error.message} company={company} />
  const canWrite = canWriteIn(company, readOnly)
  async function send(fn, args, done, lines) {
    setBusy(true)
    const { data, error } = await supabase.rpc(fn, args)
    setBusy(false)
    if (error) { notice.error(error, { company }); return false }
    notice.success({ title: done, lines: lines ? lines(data) : [] })
    setRound((x) => x + 1)
    return true
  }
  return (
    <>
      <section className="tarjeta ancho">
        <h2>{t('ric.title')}</h2>
        <p>{t('ric.intro')}</p>
        <p className="aviso-suave">{t('ric.advice')}</p>
        {canary && <div className="pestanas no-imprimir" role="tablist" aria-label={t('ric.tabs')}>
          {['example', 'company'].map((k) => <button key={k} type="button" role="tab" aria-selected={mode === k} className={mode === k ? 'activa' : ''} onClick={() => setMode(k)}>{t(`ric.tab.${k}`)}</button>)}
        </div>}
        {mode === 'example' && <Example />}
        {mode === 'company' && canary && <Own key={round} company={company} base={base} canWrite={canWrite} busy={busy} send={send} />}
        {!canary && <p className="ayuda">{t('ric.notCanary')}</p>}
      </section>
      {base.hotel === 'pending' && company.my_role === 'admin' && !readOnly && <HotelCase company={company} busy={busy} send={send} onDone={() => setMode('company')} />}
      {base.allocations.length > 0 && <Follow company={company} base={base} canWrite={canWrite} busy={busy} send={send} round={round} />}
    </>
  )
}

// ---------- La calculadora ----------
function Example() {
  const { t } = useI18n()
  const [f, setF] = useState(EXAMPLE)
  const set = (k) => (e) => setF({ ...f, [k]: e.target.value })
  const r = ricExample(f)
  return (
    <>
      <p className="ayuda">{t('ric.exampleHelp')}</p>
      <div className="parte-campos ric-campos">
        {['profit', 'dividend', 'legal', 'rate', 'amount'].map((k) => <label key={k}>{t(`ric.f.${k}`)}<input inputMode="decimal" value={f[k]} onChange={set(k)} /></label>)}
      </div>
      <p className="ayuda">{t('ric.f.legalHelp')}</p>
      {r ? <Steps r={r} laps={r.laps} /> : <p className="aviso">{t('ric.badNumber')}</p>}
    </>
  )
}

function Own({ company, base, canWrite, busy, send }) {
  const { t, language } = useI18n()
  const years = base.years.map((y) => y.year)
  const [year, setYear] = useState(base.allocations.at(-1)?.year ?? base.years.find((y) => y.status === 'open')?.year ?? years.at(-1) ?? null)
  const made = base.allocations.find((a) => a.year === year)
  const [f, setF] = useState({ dividend: '0', legal: '', amount: '' })
  const [confirming, setConfirming] = useState(false)
  const used = made ? { dividend: Number(made.dividend), legal: made.legal_auto ? null : Number(made.legal_reserve), amount: Number(made.amount) }
    : { dividend: amountOf(f.dividend), legal: f.legal === '' ? null : amountOf(f.legal), amount: f.amount === '' ? null : amountOf(f.amount) }
  const ok = Object.values(used).every((v) => v === null || v >= 0)
  const args = { p_company: company.id, p_year: year, p_dividend: ok ? used.dividend : 0, p_legal: ok ? used.legal : null, p_amount: ok ? used.amount : null }
  const { data: r, error, loaded } = useRpc('ric_limit', args, Object.values(args))
  const eur = (v) => `${money(v, language)} €`
  const change = (next) => { setConfirming(false); setF({ ...f, ...next }) }
  if (years.length === 0) return <p className="ayuda">{t('ric.noYear')}</p>
  return (
    <>
      <p className="ayuda">{t(made ? 'ric.madeHelp' : 'ric.companyHelp')}</p>
      <div className="parte-campos ric-campos">
        <label>{t('ric.f.year')}<select value={year} onChange={(e) => { setConfirming(false); setYear(Number(e.target.value)) }}>{years.map((y) => <option key={y} value={y}>{y}</option>)}</select></label>
        {!made && <>
          <label>{t('ric.f.dividend')}<input inputMode="decimal" value={f.dividend} onChange={(e) => change({ dividend: e.target.value })} /></label>
          <label>{t('ric.f.legalAuto')}<input inputMode="decimal" value={f.legal} onChange={(e) => change({ legal: e.target.value })} /></label>
          <label>{t('ric.f.amount')}<input inputMode="decimal" value={f.amount} onChange={(e) => change({ amount: e.target.value })} /></label>
        </>}
      </div>
      {!ok && <p className="aviso">{t('ric.badNumber')}</p>}
      {error && <p className="aviso">{friendlyError(error, t, language)?.title}</p>}
      {ok && !error && loaded && r && r.year === year && <>
        <Steps r={r} own />
        {!made && (r.year_status === 'closed' || r.tax_status === 'posted') && <p className="aviso-suave">{t(r.year_status === 'closed' ? 'ric.closed' : 'ric.taxPosted')}</p>}
        {!made && canWrite && r.year_status !== 'closed' && r.tax_status !== 'posted' && Number(r.limit) > 0 && (confirming
          ? <Confirm busy={busy} label={t('ric.allocate')} onCancel={() => setConfirming(false)}
              text={fill(t('ric.allocateConfirm'), { a: eur(used.amount), y: year, t: eur(r.chosen?.tax ?? 0), d: `31/12/${year + 3}` })}
              onOk={() => send('ric_allocate', { p: { company_id: company.id, year, amount: used.amount, dividend: used.dividend, legal_reserve: used.legal } }, fill(t('ric.allocated'), { a: eur(used.amount) }), (x) => [fill(t('ric.allocatedLine'), { t: eur(x.tax), s: eur(x.saving) }), t('ric.allocatedNext')])} />
          : <div className="fila no-imprimir"><button type="button" className="boton-corto" disabled={!(used.amount > 0) || !r.chosen?.ok} onClick={() => setConfirming(true)}>{t('ric.allocate')}</button></div>)}
      </>}
    </>
  )
}

// Las cinco cuentas, una detrás de otra. Sirve igual para el ejemplo (r viene de src/ric.js) y para la empresa (de SQL)
function Steps({ r, laps = [], own = false }) {
  const { t, language } = useI18n()
  const eur = (v) => `${money(v, language)} €`, pct = (v) => String(Number(v)).replace('.', language === 'en' ? '.' : ',')
  const f = r.chosen ?? r.at_limit, w = r.without, extra = Number(w.legal_reserve) + Number(w.offset_losses ?? 0)
  const flat = !own && Number(r.limit) > 0 && r.limited_by === 'profit'
  return (
    <>
      <div className="comercio-cifras">
        <Figure label={t('ric.limit')} value={eur(r.limit)} help={t(`ric.by.${r.limited_by}`)} />
        <Figure label={t(r.chosen ? 'ric.chosen' : 'ric.atLimit')} value={eur(f.amount)} tone={r.chosen && !r.chosen.ok ? 'mal' : ''} help={r.chosen ? t(r.chosen.ok ? 'ric.fits' : 'ric.tooMuch') : t('ric.writeAmount')} />
        <Figure label={t('ric.saving')} value={eur(Number(w.tax) - Number(f.tax))} help={fill(t('ric.savingHelp'), { a: money(w.tax, language), b: money(f.tax, language) })} />
      </div>
      <Split rows={[['without', w], [r.chosen ? 'with' : 'max', f]]} />
      <h3>{t('ric.stepsTitle')}</h3>
      <ol className="ric-pasos">
        <li><strong>{t('ric.s1.t')}</strong><p>{fill(t(own ? 'ric.s1.own' : 'ric.s1.p'), { p: eur(r.profit), r: pct(r.rate), t: eur(w.tax) })}</p></li>
        <li><strong>{t('ric.s2.t')}</strong><p>{fill(t(extra > 0 ? 'ric.s2.legal' : 'ric.s2.p'), { p: eur(r.profit), t: eur(w.tax), l: eur(extra), d: eur(w.dividend), u: eur(w.undistributed), c: eur(w.cap) })}</p></li>
        <li><strong>{t('ric.s3.t')}</strong><p>{t('ric.s3.p')}</p>
          {flat && <>
            <table className="tabla salida-tabla ric-vueltas"><thead><tr><th>{t('ric.lap')}</th><th className="num">{t('ric.lapRic')}</th><th className="num">{t('ric.lapSaving')}</th><th className="num">{t('ric.lapNext')}</th></tr></thead>
              <tbody>{laps.slice(0, 3).map((l, i) => <tr key={i}><th scope="row">{i + 1}</th><td className="num">{money(l.ric, language)}</td><td className="num">{money(l.saving, language)}</td><td className="num">{money(l.next, language)}</td></tr>)}
                {laps.length > 3 && <tr className="total"><th scope="row">{laps.length}</th><td className="num">{money(laps.at(-1).ric, language)}</td><td className="num">{money(laps.at(-1).saving, language)}</td><td className="num">{money(laps.at(-1).next, language)}</td></tr>}</tbody></table>
            <p>{fill(t('ric.s3.formula'), { c: money(r.first, language), r: pct(r.rate), l: eur(r.limit) })}</p>
          </>}
          {own && Number(r.limit) > 0 && <p>{fill(t('ric.s3.own'), { l: eur(r.limit), n: r.rounds })}</p>}
          {Number(r.limit) <= 0 && <p>{t('ric.s3.none')}</p>}</li>
        <li><strong>{t('ric.s4.t')}</strong><p>{t(r.limited_by === 'base' ? 'ric.s4.hit' : 'ric.s4.p')}</p></li>
        <li><strong>{t('ric.s5.t')}</strong><p>{t('ric.s5.p')}</p></li>
      </ol>
      <h3>{t('ric.compare')}</h3>
      <table className="tabla salida-tabla ric-comparar">
        <thead><tr><th /><th className="num">{t('ric.split.without')}</th><th className="num">{t(r.chosen ? 'ric.split.with' : 'ric.split.max')}</th></tr></thead>
        <tbody>
          {[['tax', 'tax'], ['net', 'net'], ['legal_reserve', 'legal'], ['offset_losses', 'offset'], ['dividend', 'dividend'], ['amount', 'ric'], ['voluntary', 'free']].filter(([k]) => Number(w[k] ?? 0) !== 0 || Number(f[k] ?? 0) !== 0)
            .map(([k, label]) => <tr key={k} className={k === 'net' ? 'total' : ''}><th scope="row">{t(`ric.row.${label}`)}</th><td className="num">{money(w[k] ?? 0, language)}</td><td className="num">{money(f[k] ?? 0, language)}</td></tr>)}
        </tbody>
      </table>
      <p className="leccion">{fill(t('ric.lesson'), { s: eur(Number(w.tax) - Number(f.tax)), a: eur(f.amount) })}</p>
      {(!r.chosen || r.chosen.ok) && Number(f.amount) > 0 && <details className="ric-asientos"><summary>{t('ric.entries')}</summary>
        {ricEntries(f).map((e) => <div key={e.key}><h4>{t(`ric.entry.${e.key}`)}</h4><Lines lines={e.lines} /></div>)}
        <p className="ayuda">{t('ric.entriesNote')}</p></details>}
    </>
  )
}

function Lines({ lines }) {
  const { t, language } = useI18n()
  return (
    <table className="tabla salida-tabla ric-lineas"><thead><tr><th>{t('ric.account')}</th><th className="num">{t('ric.debit')}</th><th className="num">{t('ric.credit')}</th></tr></thead>
      <tbody>{lines.map((l, i) => <tr key={i}><th scope="row"><span className="codigo">{l.account}</span>{t(`ric.acc.${l.account}`)}</th><td className="num">{Number(l.debit) ? money(l.debit, language) : ''}</td><td className="num">{Number(l.credit) ? money(l.credit, language) : ''}</td></tr>)}</tbody></table>
  )
}

// A dónde va el beneficio: una barra sin la reserva y otra con ella (SVG a mano)
function Split({ rows }) {
  const { t, language } = useI18n()
  const parts = rows.map(([key, f]) => ({ key, parts: splitParts(f) })), keys = ['tax', 'dividend', 'legal', 'ric', 'free'].filter((k) => parts.some((r) => r.parts.some((p) => p.key === k)))
  if (keys.length === 0) return null
  return (
    <figure className="ric-reparto">
      {parts.map((r) => {
        const total = r.parts.reduce((a, p) => a + p.value, 0) || 1
        const at = r.parts.map((p, i) => r.parts.slice(0, i).reduce((a, x) => a + x.value, 0))
        return (
          <div key={r.key}><p>{t(`ric.split.${r.key}`)}</p>
            <svg viewBox="0 0 100 10" preserveAspectRatio="none" role="img" aria-label={`${t(`ric.split.${r.key}`)}: ${r.parts.map((p) => `${t(`ric.part.${p.key}`)} ${money(p.value, language)} €`).join(', ')}`}>
              {r.parts.map((p, i) => <rect key={p.key} x={100 * at[i] / total + (i ? 0.25 : 0)} width={Math.max(0, 100 * p.value / total - (i ? 0.25 : 0))} height="10" className={`ric-${p.key}`}><title>{`${t(`ric.part.${p.key}`)}: ${money(p.value, language)} €`}</title></rect>)}
            </svg></div>)
      })}
      <figcaption className="ayuda leyenda-segmentos">{keys.map((k) => <span key={k}><i className={`muestra ric-${k}`} /> {t(`ric.part.${k}`)}</span>)}</figcaption>
    </figure>
  )
}

// El caso del hotel: dotar la mitad de lo máximo. Va aparte porque cierra 2026
function HotelCase({ company, busy, send, onDone }) {
  const { t, language } = useI18n()
  const [open, setOpen] = useState(false)
  return (
    <section className="tarjeta ancho no-imprimir">
      <h2>{t('ric.case.title')}</h2>
      <p>{t('ric.case.help')}</p>
      {open ? <Confirm busy={busy} label={t('ric.case.add')} text={t('ric.case.confirm')} onCancel={() => setOpen(false)}
        onOk={async () => { if (await send('hotel_ric_case', { p_company: company.id }, t('ric.case.done'), (x) => [fill(t('ric.allocated'), { a: `${money(x.amount, language)} €` }), fill(t('ric.allocatedLine'), { t: `${money(x.tax, language)} €`, s: `${money(x.saving, language)} €` })])) onDone(); else setOpen(false) }} />
        : <div className="fila"><button type="button" className="boton-corto" onClick={() => setOpen(true)}>{t('ric.case.add')}</button></div>}
    </section>
  )
}

// ---------- El plan de inversión y su seguimiento ----------
function Follow({ company, base, canWrite, busy, send, round }) {
  const { t, language } = useI18n()
  const [id, setId] = useState(null)
  const made = base.allocations.find((a) => a.id === id) ?? base.allocations.at(-1)
  const [date, setDate] = useState(() => followDate(made.year, todayIso()))
  const [plan, setPlan] = useState(false)
  const [skip, setSkip] = useState([])
  const [rate, setRate] = useState(null)
  const [form, setForm] = useState(null)
  const [step, setStep] = useState(null)      // qué se está confirmando
  const late = rate === null ? null : toNumber(rate), okRate = late === null || (late >= 0 && late <= 100)
  const { data, error, loaded } = useRpc('ric_status', { p_company: company.id, p_date: date, p_plan: plan, p_skip: skip, p_late_rate: okRate ? late : null }, [company.id, date, plan, skip.join(), okRate ? late : null, round])
  if (error) return <Broken title={t('ric.follow.title')} error={error} company={company} />
  if (!loaded) return <Loading />
  const s = data.allocations.find((a) => a.id === made.id)
  const eur = (v) => `${money(v, language)} €`, close = () => { setStep(null); setForm(null) }
  const pick = (d) => { close(); setDate(d) }
  const run = async (...args) => { if (await send(...args)) close() }
  const list = s?.investments ?? [], nextYear = made.year + 1
  return (
    <>
      <section className="tarjeta ancho">
        <div className="escandallo-cabecera">
          <div><h2>{fill(t('ric.follow.title2'), { y: made.year })}</h2><p className="ayuda">{t('ric.follow.help')}</p></div>
          {s && <Light light={s.light} text={t(`ric.light.${s.light}`)} />}
        </div>
        {base.allocations.length > 1 && <div className="pestanas no-imprimir" role="tablist">{base.allocations.map((a) => <button key={a.id} type="button" role="tab" aria-selected={a.id === made.id} className={a.id === made.id ? 'activa' : ''} onClick={() => { setId(a.id); setSkip([]); pick(followDate(a.year, todayIso())) }}>{a.year}</button>)}</div>}
        <div className="fila dia-elegido no-imprimir ric-fechas">
          <label>{t('ric.follow.date')}<input type="date" value={date} min={`${made.year}-12-31`} onChange={(e) => e.target.value && pick(e.target.value)} /></label>
          {SHORT_DATES(made.year).map((d) => <button key={d} type="button" className="secundario" aria-pressed={date === d} onClick={() => pick(d)}>{shortDate(d)}</button>)}
        </div>
        <label className="casilla ric-casilla"><input type="checkbox" checked={plan} onChange={(e) => { close(); setPlan(e.target.checked) }} /> <span>{t('ric.follow.plan')}</span></label>
        {!s && <p>{t('ric.follow.early')}</p>}
        {s && <>
          <p className="leccion">{fill(t(`ric.follow.say.${s.light}${s.light === 'green' && Number(s.pending) > 0 ? 'Open' : ''}`), { d: shortDate(date), p: eur(s.pending), e: shortDate(s.deadline), k: s.keep_until ? shortDate(s.keep_until) : '—' })}</p>
          <div className="ric-barra" role="img" aria-label={fill(t('ric.follow.bar'), { i: eur(s.invested), a: eur(s.amount) })}><span style={{ width: `${Math.min(100, Number(s.invested_pct))}%` }} /></div>
          <ul className="ric-controles">
            <Check light={Number(s.pending) === 0 ? 'green' : s.days_left > 365 ? 'green' : s.days_left > 0 ? 'amber' : 'red'} title={t('ric.check.term')} value={fill(t('ric.check.termValue'), { p: pctText(s.invested_pct, language) })}
              text={Number(s.pending) === 0 ? fill(t('ric.check.termDone'), { a: eur(s.amount) }) : fill(t(s.days_left > 0 ? 'ric.check.termLeft' : 'ric.check.termOver'), { p: eur(s.pending), n: intText(s.days_left, language), e: shortDate(s.deadline) })} />
            <Check light="green" title={t('ric.check.d')} value={eur(s.securities)} text={fill(t('ric.check.dText'), { m: eur(s.securities_limit) })} />
            <Check light={list.some((i) => i.net_value !== null && !i.replaced_by) ? (s.alerts.some((a) => a.code === 'not_replaced') ? 'red' : 'amber') : 'green'} title={t('ric.check.keep')} value={s.keep_until ? shortDate(s.keep_until) : '—'}
              text={s.keep_until ? fill(t('ric.check.keepText'), { k: shortDate(s.keep_until) }) : t('ric.check.keepNone')} />
            <Check light={s.alerts.some((a) => a.code === 'reserve_used') ? 'red' : 'green'} title={t('ric.check.reserve')} value={s.distributed ? eur(data.reserve_balance) : '—'} text={t(s.distributed ? 'ric.check.reserveText' : 'ric.check.reserveNone')} />
          </ul>
          {s.alerts.map((a, i) => <p key={i} className="aviso-suave">{fill(t(`ric.alert.${a.code}`), { w: a.what ?? '', d: shortDate(a.date), a: eur(a.amount) })}</p>)}
          {Number(s.regularized) > 0 && <p>{fill(t('ric.follow.regularized'), { a: eur(s.regularized) })}</p>}
        </>}
      </section>

      {s?.regularize && <section className="tarjeta ancho">
        <h2>{t('ric.reg.title')}</h2>
        <p>{fill(t('ric.reg.say'), { a: eur(s.regularize.amount), y: s.regularize.breach_date.slice(0, 4), q: eur(s.regularize.quota), i: eur(s.regularize.interest), t: eur(s.regularize.total) })}</p>
        <table className="tabla salida-tabla ric-comparar"><tbody>
          <tr><th scope="row">{t('ric.reg.amount')}</th><td className="num">{money(s.regularize.amount, language)}</td></tr>
          <tr><th scope="row">{fill(t('ric.reg.quota'), { y: s.regularize.breach_date.slice(0, 4) })}</th><td className="num">{money(s.regularize.quota, language)}</td></tr>
          <tr><th scope="row">{fill(t('ric.reg.interest'), { n: intText(s.regularize.days, language), f: shortDate(s.regularize.from), t: shortDate(s.regularize.to) })}</th><td className="num">{money(s.regularize.interest, language)}</td></tr>
          <tr className="total"><th scope="row">{t('ric.reg.total')}</th><td className="num">{money(s.regularize.total, language)}</td></tr>
        </tbody></table>
        <div className="parte-campos ric-campos no-imprimir"><label>{t('ric.reg.rate')}<input inputMode="decimal" value={rate ?? String(Number(made.late_rate)).replace('.', ',')} aria-invalid={!okRate} onChange={(e) => { setStep(null); setRate(e.target.value) }} /></label></div>
        <details className="ric-asientos"><summary>{t('ric.reg.entry')}</summary><Lines lines={s.regularize.lines} /></details>
        <p className="ayuda">{t('ric.reg.note')}</p>
        {plan && <p className="aviso-suave">{t('ric.reg.onlyPlan')}</p>}
        {!plan && canWrite && (step === 'regularize'
          ? <Confirm busy={busy} label={t('ric.reg.post')} text={fill(t('ric.reg.confirm'), { t: eur(s.regularize.total), d: shortDate(date) })} onCancel={() => setStep(null)}
              onOk={() => run('ric_regularize', { p_allocation: made.id, p_date: date, p_late_rate: late }, t('ric.reg.done'), (x) => [fill(t('ric.reg.doneLine'), { n: x.entry_no, t: eur(x.total) })])} />
          : <div className="fila no-imprimir"><button type="button" className="secundario boton-corto" disabled={!okRate} onClick={() => setStep('regularize')}>{t('ric.reg.post')}</button></div>)}
      </section>}

      <section className="tarjeta ancho">
        <h2>{t('ric.plan.title')}</h2>
        <p className="ayuda">{t('ric.plan.help')}</p>
        {s && list.length === 0 && <p>{t('ric.plan.none')}</p>}
        <ul className="ric-inversiones">{list.map((i) => {
          const guess = !i.in_service_date
          return (
            <li key={i.id}>
              <div className="ric-inversion"><div><strong>{i.description}</strong><small>{t(`ric.kind.${i.kind}.t`)}{i.asset_code ? ` · ${i.asset_code} ${i.asset_name}` : ''}</small></div><strong className="num">{eur(i.amount)}</strong></div>
              <p className="ayuda">{fill(t(`ric.state.${i.state}`), { d: shortDate(i.in_service_date ?? i.planned_date) })} {['done', 'as_planned', 'replacement'].includes(i.state) && i.disposed_on === null && fill(t(i.kept ? 'ric.plan.kept' : 'ric.plan.keep'), { k: shortDate(i.keep_until) })}
                {i.disposed_on && fill(t(i.replaced_by ? 'ric.plan.replaced' : 'ric.plan.disposed'), { d: shortDate(i.disposed_on), v: eur(i.net_value), w: i.replaced_by ?? '', b: shortDate(i.replace_by) })}</p>
              <div className="fila no-imprimir">
                {guess && plan && <label className="casilla ric-casilla"><input type="checkbox" checked={!skip.includes(i.id)} onChange={(e) => { setStep(null); setSkip(e.target.checked ? skip.filter((x) => x !== i.id) : [...skip, i.id]) }} /> <span>{t('ric.plan.count')}</span></label>}
                {canWrite && step !== i.id && <><button type="button" className="enlace" onClick={() => { setStep(null); setForm(investmentForm(i)) }}>{t('ric.plan.change')}</button><button type="button" className="enlace" onClick={() => { setForm(null); setStep(i.id) }}>{t('ric.plan.remove')}</button></>}
              </div>
              {step === i.id && <Confirm busy={busy} label={t('ric.plan.remove')} text={fill(t('ric.plan.removeConfirm'), { w: i.description })} onCancel={() => setStep(null)} onOk={() => run('delete_ric_investment', { p_investment: i.id }, t('ric.plan.removed'), () => [t('dd.noEntries')])} />}
            </li>)
        })}</ul>
        {canWrite && s && !form && <div className="fila no-imprimir"><button type="button" className="boton-corto" onClick={() => { setStep(null); setForm(investmentForm(null)) }}>{t('ric.plan.new')}</button></div>}
        {canWrite && s && form && <Investment key={form.id ?? 'nueva'} initial={form} made={made} list={list} assets={base.assets} company={company} busy={busy} onCancel={() => setForm(null)}
          onSave={(f) => run('save_ric_investment', { p: investmentPayload(made.id, f) }, t('ric.plan.saved'), (x) => [t(x.done ? 'ric.plan.savedDone' : 'ric.plan.savedPlan').replace('{k}', shortDate(x.keep_until)), t('dd.noEntries')])} />}
      </section>

      {s && canWrite && !s.distributed && <section className="tarjeta ancho no-imprimir">
        <h2>{t('ric.share.title')}</h2>
        <p>{fill(t(s.closed ? 'ric.share.ready' : 'ric.share.wait'), { y: made.year, n: nextYear })}</p>
        {!s.closed && <p><Link to={companyPath(company.id, 'closing')}>{t('ric.share.goClosing')}</Link></p>}
        {step === 'share' && <Confirm busy={busy} label={t('ric.share.go')} text={fill(t('ric.share.confirm'), { y: made.year, a: eur(s.amount), v: eur(s.dividend), d: shortDate(`${nextYear}-06-30`) })} onCancel={() => setStep(null)}
          onOk={() => run('ric_distribute', { p_allocation: made.id, p_date: `${nextYear}-06-30` }, t('ric.share.done'), () => [fill(t('ric.share.doneLine'), { a: eur(s.amount) })])} />}
        {step === 'cancel' && <Confirm busy={busy} label={t('ric.undo')} text={fill(t('ric.undoConfirm'), { y: made.year })} onCancel={() => setStep(null)} onOk={() => run('ric_cancel', { p_allocation: made.id }, t('ric.undone'))} />}
        {!['share', 'cancel'].includes(step) && <div className="fila">
          {s.closed && <button type="button" className="boton-corto" onClick={() => setStep('share')}>{t('ric.share.go')}</button>}
          {!s.closed && <button type="button" className="secundario boton-corto" onClick={() => setStep('cancel')}>{t('ric.undo')}</button>}</div>}
      </section>}
      <p className="nota-fuente">{t('ric.sources')}</p>
    </>
  )
}

function Check({ light, title, value, text }) {
  const { t } = useI18n()
  return <li><div className="ric-control"><strong>{title}</strong><Light light={light} text={t(`ric.light.${light}`)} /></div><p className="cifra-grande">{value}</p><p className="ayuda">{text}</p></li>
}

function Investment({ initial, made, list, assets, company, busy, onCancel, onSave }) {
  const { t, language } = useI18n()
  const [f, setF] = useState(initial)
  const [confirming, setConfirming] = useState(false)
  const change = (next) => { setConfirming(false); setF({ ...f, ...next }) }
  const set = (k) => (e) => change({ [k]: e.target.value })
  const needsAsset = ['A', 'C'].includes(f.kind), left = securitiesLeft(made.amount, list, f.id)
  const able = assets.filter((a) => a.start_date > `${made.year}-12-31`), old = list.filter((i) => i.disposed_on && i.id !== f.id)
  const chosen = able.find((a) => a.id === f.asset), over = f.kind === 'D' && !f.replaces && amountOf(f.amount) > left
  return (
    <div className="ric-formulario">
      <h3>{t(f.id ? 'ric.plan.change' : 'ric.plan.new')}</h3>
      <div className="parte-campos ric-campos">
        <label>{t('ric.form.what')}<input value={f.description} maxLength={120} onChange={set('description')} /></label>
        <label>{t('ric.form.kind')}<select value={f.kind} onChange={set('kind')}>{KINDS.map((k) => <option key={k} value={k}>{k} · {t(`ric.kind.${k}.t`)}</option>)}</select></label>
        <label>{t('ric.form.amount')}<input inputMode="decimal" value={f.amount} onChange={set('amount')} /></label>
        <label>{t('ric.form.date')}<input type="date" value={f.date} min={`${made.year + 1}-01-01`} onChange={set('date')} /></label>
      </div>
      <p className="ayuda">{t(`ric.kind.${f.kind}.p`)}{f.kind === 'D' && ` ${fill(t('ric.form.left'), { m: `${money(left, language)} €` })}`}</p>
      <label className="casilla ric-casilla"><input type="checkbox" checked={f.done} onChange={(e) => change({ done: e.target.checked, asset: '', in_service: '' })} /> <span>{t('ric.form.done')}</span></label>
      {f.done && <div className="parte-campos ric-campos">
        <label>{t(needsAsset ? 'ric.form.asset' : 'ric.form.assetOptional')}<select value={f.asset} onChange={set('asset')}><option value="">—</option>{able.map((a) => <option key={a.id} value={a.id}>{a.code} · {a.name}</option>)}</select></label>
        {!needsAsset && !f.asset && <label>{t('ric.form.used')}<input type="date" value={f.in_service} min={`${made.year + 1}-01-01`} onChange={set('in_service')} /></label>}
        {old.length > 0 && <label>{t('ric.form.replaces')}<select value={f.replaces} onChange={set('replaces')}><option value="">{t('ric.form.nothing')}</option>{old.map((i) => <option key={i.id} value={i.id}>{i.description}</option>)}</select></label>}
      </div>}
      {f.done && needsAsset && able.length === 0 && <p className="aviso-suave">{t('ric.form.noAssets')} <Link to={companyPath(company.id, 'assets')}>{t('ric.form.goAssets')}</Link></p>}
      {chosen && <p className="ayuda">{fill(t('ric.form.assetHelp'), { d: shortDate(chosen.start_date), c: `${money(chosen.cost, language)} €` })}</p>}
      {over && <p className="aviso">{t('ric.form.over')}</p>}
      {confirming
        ? <Confirm busy={busy} label={t('wf.save')} onCancel={() => setConfirming(false)} onOk={() => onSave(f)} text={fill(t('ric.form.confirm'), { w: f.description.trim(), a: `${money(amountOf(f.amount), language)} €` })} />
        : <div className="fila"><button type="button" className="boton-corto" disabled={!investmentOk(f) || over} onClick={() => setConfirming(true)}>{t('wf.save')}</button><button type="button" className="secundario boton-corto" onClick={onCancel}>{t('cancel')}</button></div>}
    </div>
  )
}
