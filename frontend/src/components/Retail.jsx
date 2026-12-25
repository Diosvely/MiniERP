import { useCallback, useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { useNotice } from '../notice'
import { companyPath } from '../router'
import { monthLabel } from '../costs'
import { monthNames } from '../reportPeriod'
import { cashDifference, cashSplit, cardFee, dailyTotal, marginGap } from '../retail'
import { canWriteIn, intText, pctText, usePeriod, useRpc } from '../retailKit'
import ErrorBox from './ErrorBox'
import { HotelBehindBar } from './Hotel'
import { ConstructionBehindBars, ContractCards } from './Contracts'
import { ChannelCards, NewOnlineDay, OnlineBehindBars } from './Online'
import { AdvisoryBehindBars, JobCards } from './Services'
import Link from './Link'
import Loading from './Loading'

// v0.92.0 · COMERCIO (ADR 0103): cinco pantallas que sirven a cualquier tienda u hostelería. «Caja diaria» (un asiento
// resumen por día), «Recuento y mermas» (inventario periódico por familia), «Margen por familia» (el método del margen),
// «Ficha del sector» (los indicadores) y «Lo que hay detrás» (cómo funciona el negocio). Todo se calcula en SQL
// (erp.post_daily_sales, erp.goods_margin, erp.sector_kpis, 0131); la pantalla pregunta, confirma y dibuja.
const num = (v) => Number(String(v ?? '').replace(',', '.'))
const REASONS = ['expired', 'breakage', 'breakdown', 'other']

export function PeriodBar({ period }) {
  const { t, language } = useI18n()
  const names = monthNames(language)
  return (
    <div className="fila comercio-periodo no-imprimir">
      {period.years.length > 1 && (
        <label>{t('rt.year')}
          <select value={period.year ?? ''} onChange={(e) => period.setYear(Number(e.target.value))}>
            {period.years.map((y) => <option key={y} value={y}>{y}</option>)}
          </select>
        </label>)}
      <div className="barra-meses" role="group" aria-label={t('rt.month')}>
        {names.map((n, i) => (
          <button key={n} type="button" aria-pressed={period.month === i + 1} className={period.month === i + 1 ? 'activa' : ''}
                  onClick={() => period.setMonth(i + 1)}>{n}</button>))}
      </div>
    </div>
  )
}

export function Confirm({ text, label, busy, onCancel, onOk }) {
  const { t } = useI18n()
  return (
    <div className="anular">
      <p>{text}</p>
      <div className="fila">
        <button type="button" className="secundario" onClick={onCancel}>{t('cancel')}</button>
        <button type="button" disabled={busy} onClick={onOk}>{label}</button>
      </div>
    </div>
  )
}

export function Failure({ title, error, company }) {
  const { t } = useI18n()
  return <section className="tarjeta ancho"><h2>{title}</h2>{error === 'dbMissing' ? <p>{t('rt.dbMissing')}</p> : <ErrorBox error={error} company={company} />}</section>
}

function NoFamilies({ company }) {
  const { t } = useI18n()
  return (
    <section className="tarjeta ancho">
      <p>{t('rt.noFamilies')}</p>
      <p><Link to={companyPath(company.id, 'retail_count')} className="enlace">{t('rt.goFamilies')} →</Link></p>
    </section>
  )
}

const familyName = (f, language) => (language === 'en' && f.name_en ? f.name_en : f.name)

// ---------------------------------------------------------------------------------------------------------------------
// CAJA DIARIA
export function RetailCash({ company, readOnly }) {
  const { t, language } = useI18n()
  const period = usePeriod(company)
  const [reload, setReload] = useState(0)
  const [asked, setAsked] = useState(null)   // tienda online: lo que marque la persona; si no, según haya intermediarios
  const { data, error, loaded } = useRpc('daily_sales_month', { p_company: company.id, p_year: period.year, p_month: period.month },
    [company.id, period.year, period.month, reload])
  if (error) return <Failure title={t('rt.cash.title')} error={error} company={company} />
  if (!loaded || !period.year) return <Loading />
  const m = (v) => money(v, language)
  const tot = data?.totals ?? {}
  const days = data?.days ?? []
  const families = data?.families ?? []
  const inter = data?.intermediaries ?? []
  const online = asked ?? inter.length > 0
  const others = Number(tot.intermediary) > 0
  const shipped = (data?.by_family ?? []).some((f) => Number(f.shipping) > 0 || Number(f.orders) > 0)
  const count = (v) => intText(v, language)
  const when = monthLabel(period.year, period.month, language)
  return (
    <>
      <section className="tarjeta ancho">
        <h2>{t('rt.cash.title')}</h2>
        <p className="ayuda">{t('rt.cash.intro')}</p>
        <PeriodBar period={period} />
        {families.length === 0 && <NoFamilies company={company} />}
        {days.length === 0 && families.length > 0 && <p>{t('rt.cash.empty').replace('{m}', when)}</p>}
        {days.length > 0 && (
          <>
            <div className="comercio-cifras">
              <Figure label={t('rt.cash.sales')} value={`${m(tot.base)} €`} help={t('rt.cash.salesHelp').replace('{n}', tot.days)} />
              <Figure label={t('rt.cash.tax')} value={`${m(tot.tax)} €`} help={t('rt.cash.taxHelp')} />
              {!(others && Number(tot.cash) === 0) && <Figure label={t('rt.cash.cash')} value={`${m(tot.cash_counted)} €`} help={t('rt.cash.cashHelp').replace('{a}', m(tot.cash))} />}
              <Figure label={t('rt.cash.cardNet')} value={`${m(tot.card_net)} €`} help={t('rt.cash.cardHelp').replace('{a}', m(tot.card)).replace('{f}', m(tot.card_fee))} />
              {others && <Figure label={t('ol.day.others')} value={`${m(tot.intermediary)} €`} help={t('ol.day.othersHelp')} />}
              <Figure label={t('rt.cash.diff')} value={`${m(Number(tot.surplus) - Number(tot.shortage))} €`}
                      help={Number(tot.shortage) > 0 || Number(tot.surplus) > 0 ? t('rt.cash.diffHelp').replace('{s}', m(tot.shortage)).replace('{o}', m(tot.surplus)) : t('rt.cash.diffNone')}
                      tone={Number(tot.shortage) > 0 ? 'mal' : ''} />
              <Figure label={t('rt.cash.ticket')} value={`${m(tot.avg_ticket)} €`} help={t('rt.cash.ticketHelp').replace('{n}', Number(tot.tickets).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES'))} />
            </div>
            <p className="leccion">{t('rt.cash.entryLesson')}{others && ` ${t('ol.day.entryLesson')}`}</p>
            <div className="dos-columnas">
              <div className="tabla-ancha">
                <table className="tabla-costes">
                  <caption>{t('rt.cash.byFamily')}</caption>
                  <thead><tr><th>{t('rt.col.family')}</th><th className="num">{t('rt.col.salesNet')}</th>
                    {shipped && <th className="num">{t('ol.col.shipping')}</th>}{shipped && <th className="num">{t('ol.col.orders')}</th>}</tr></thead>
                  <tbody>{(data.by_family ?? []).map((f) => <tr key={f.code}><td><span className="codigo">{f.code}</span> {familyName(f, language)}</td><td className="num">{m(f.base)}</td>
                    {shipped && <td className="num">{Number(f.shipping) ? m(f.shipping) : '—'}</td>}{shipped && <td className="num">{count(f.orders)}</td>}</tr>)}</tbody>
                  <tfoot><tr className="total"><td>{t('rt.col.total')}</td><td className="num" colSpan={shipped ? 2 : 1}>{m(tot.base)}</td>{shipped && <td className="num">{count(tot.tickets)}</td>}</tr></tfoot>
                </table>
              </div>
              <div className="tabla-ancha">
                <table className="tabla-costes">
                  <caption>{t('rt.cash.byTax')}</caption>
                  <thead><tr><th>{t('rt.col.rate')}</th><th className="num">{t('rt.col.base')}</th><th className="num">{t('rt.col.tax')}</th></tr></thead>
                  <tbody>{(data.by_tax ?? []).map((x) => <tr key={x.tax_code}><td>{/_EXP$/.test(x.tax_code) ? t('ol.day.outside') : `IGIC ${pctText(x.rate, language)}`}</td><td className="num">{m(x.base)}</td><td className="num">{m(x.tax)}</td></tr>)}</tbody>
                </table>
              </div>
            </div>
            <div className="tabla-ancha">
              <table className="tabla-costes comercio-dias">
                <caption>{t('rt.cash.days').replace('{m}', when)}</caption>
                <thead><tr><th>{t('rt.col.date')}</th><th className="num">{t('rt.col.tickets')}</th><th className="num">{t('rt.col.total')}</th>
                  <th className="num">{t('rt.col.cash')}</th><th className="num">{t('rt.col.counted')}</th><th className="num">{t('rt.col.diff')}</th>
                  <th className="num">{t('rt.col.cardNet')}</th><th className="num">{t('rt.col.fee')}</th>{others && <th className="num">{t('ol.day.others')}</th>}<th className="num">{t('rt.col.entry')}</th></tr></thead>
                <tbody>
                  {days.map((d) => (
                    <tr key={d.date} className={Number(d.cash_difference) !== 0 ? 'resaltada' : ''}>
                      <td>{shortDate(d.date)}</td><td className="num">{d.tickets}</td><td className="num">{m(d.total)}</td>
                      <td className="num">{m(d.cash)}</td><td className="num">{m(d.cash_counted)}</td>
                      <td className={`num${Number(d.cash_difference) < 0 ? ' negativo' : ''}`}>{Number(d.cash_difference) === 0 ? '—' : m(d.cash_difference)}</td>
                      <td className="num">{m(d.card_net)}</td><td className="num">{m(d.card_fee)}</td>{others && <td className="num">{m(d.intermediary)}</td>}<td className="num">{d.entry_no}</td>
                    </tr>))}
                </tbody>
                <tfoot><tr className="total"><td>{t('rt.col.total')}</td><td className="num">{Number(tot.tickets).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES')}</td><td className="num">{m(tot.total)}</td>
                  <td className="num">{m(tot.cash)}</td><td className="num">{m(tot.cash_counted)}</td><td className="num">{m(Number(tot.surplus) - Number(tot.shortage))}</td>
                  <td className="num">{m(tot.card_net)}</td><td className="num">{m(tot.card_fee)}</td>{others && <td className="num">{m(tot.intermediary)}</td>}<td /></tr></tfoot>
              </table>
            </div>
          </>)}
      </section>
      {canWriteIn(company, readOnly) && families.length > 0 && (
        <>
          <label className="hotel-anual no-imprimir"><input type="checkbox" checked={online} onChange={(e) => setAsked(e.target.checked)} /> {t('ol.day.toggle')}</label>
          {online
            ? <NewOnlineDay key={`${period.year}-${period.month}`} company={company} families={families} inter={inter} year={period.year} month={period.month} onDone={() => setReload((x) => x + 1)} />
            : <NewDay company={company} families={families} year={period.year} month={period.month} onDone={() => setReload((x) => x + 1)} />}
        </>)}
    </>
  )
}

export function Figure({ label, value, help, tone = '' }) {
  return (
    <article className={`comercio-cifra ${tone}`}>
      <h3>{label}</h3>
      <p className="cifra-grande">{value}</p>
      {help && <p className="ayuda">{help}</p>}
    </article>
  )
}

function NewDay({ company, families, year, month, onDone }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [rates, setRates] = useState({})
  const first = `${year}-${String(month).padStart(2, '0')}-01`
  const [f, setF] = useState({ date: first, tickets: '', bases: {}, cash: '', fee: '0.4', counted: '' })
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  useEffect(() => {
    let alive = true
    supabase.from('tax_codes').select('code, rate_pct').then(({ data }) => {
      if (alive) setRates(Object.fromEntries((data ?? []).map((x) => [x.code, Number(x.rate_pct)])))
    })
    return () => { alive = false }
  }, [])
  const lines = families.map((x) => ({ family: x.code, base: f.bases[x.code] ?? '', tax_code: x.tax_code }))
  const calc = dailyTotal(lines, rates)
  const cash = f.cash === '' ? cashSplit(calc.total, 35).cash : num(f.cash)
  const card = Math.round((calc.total - cash) * 100) / 100
  const fee = cardFee(card, f.fee)
  const counted = f.counted === '' ? cash : num(f.counted)
  const diff = cashDifference(counted, cash)
  const m = (v) => money(v, language)
  const valid = f.date && num(f.tickets) > 0 && calc.total > 0 && card >= 0 && cash >= 0
  const set = (k) => (e) => setF((x) => ({ ...x, [k]: e.target.value }))
  async function save() {
    setBusy(true)
    const { data, error } = await supabase.rpc('post_daily_sales', { p: {
      company_id: company.id, date: f.date, tickets: num(f.tickets), card_fee_pct: num(f.fee),
      lines: lines.filter((l) => l.base !== '').map((l) => ({ family: l.family, base: num(l.base) })),
      cash, card, cash_counted: counted } })
    setBusy(false); setConfirming(false)
    if (error) return notice.error(error, { company })
    notice.success({ title: t('rt.cash.posted').replace('{d}', shortDate(f.date)), lines: [
      t('rt.cash.postedEntry').replace('{n}', data.entry_no).replace('{a}', m(data.total)),
      Number(data.cash_difference) !== 0 ? t(Number(data.cash_difference) < 0 ? 'rt.cash.postedShort' : 'rt.cash.postedOver').replace('{a}', m(Math.abs(data.cash_difference))) : t('rt.cash.postedOk'),
    ] })
    setF((x) => ({ ...x, tickets: '', bases: {}, cash: '', counted: '' }))
    onDone()
  }
  return (
    <section className="tarjeta ancho">
      <h3>{t('rt.cash.newTitle')}</h3>
      <p className="ayuda">{t('rt.cash.newHelp')}</p>
      <div className="fila formulario-almacen">
        <label>{t('rt.col.date')}<input type="date" value={f.date} onChange={set('date')} /></label>
        <label>{t('rt.col.tickets')}<input inputMode="numeric" value={f.tickets} onChange={set('tickets')} /></label>
        {families.map((x) => (
          <label key={x.code}>{familyName(x, language)} <small>({x.tax_code})</small>
            <input inputMode="decimal" value={f.bases[x.code] ?? ''} onChange={(e) => setF((y) => ({ ...y, bases: { ...y.bases, [x.code]: e.target.value } }))} />
          </label>))}
      </div>
      <p>{t('rt.cash.totalLine').replace('{b}', m(calc.base)).replace('{t}', m(calc.tax)).replace('{a}', m(calc.total))}</p>
      <div className="fila formulario-almacen">
        <label>{t('rt.col.cash')}<input inputMode="decimal" value={f.cash} placeholder={m(cash)} onChange={set('cash')} /></label>
        <label>{t('rt.col.card')}<input value={m(card)} readOnly /></label>
        <label>{t('rt.col.feePct')}<input inputMode="decimal" value={f.fee} onChange={set('fee')} /></label>
        <label>{t('rt.col.counted')}<input inputMode="decimal" value={f.counted} placeholder={m(cash)} onChange={set('counted')} /></label>
      </div>
      <p className="ayuda">{t('rt.cash.preview').replace('{c}', m(counted)).replace('{n}', m(card - fee)).replace('{f}', m(fee))
        + (diff === 0 ? '' : ' ' + t(diff < 0 ? 'rt.cash.previewShort' : 'rt.cash.previewOver').replace('{a}', m(Math.abs(diff))))}</p>
      {!confirming && <button type="button" disabled={!valid || busy} onClick={() => setConfirming(true)}>{t('rt.cash.post')}</button>}
      {confirming && <Confirm busy={busy} label={t('rt.cash.post')} onCancel={() => setConfirming(false)} onOk={save}
        text={t('rt.cash.confirm').replace('{d}', shortDate(f.date)).replace('{a}', m(calc.total)).replace('{n}', f.tickets)} />}
    </section>
  )
}

// ---------------------------------------------------------------------------------------------------------------------
// RECUENTO Y MERMAS
export function RetailCount({ company, readOnly }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const period = usePeriod(company)
  const [reload, setReload] = useState(0)
  const refresh = useCallback(() => setReload((x) => x + 1), [])
  const { data, error, loaded } = useRpc('goods_margin', { p_company: company.id, p_year: period.year, p_month: period.month },
    [company.id, period.year, period.month, reload])
  const [finals, setFinals] = useState({})
  const [confirming, setConfirming] = useState('')
  const [busy, setBusy] = useState(false)
  if (error) return <Failure title={t('rt.count.title')} error={error} company={company} />
  if (!loaded || !period.year) return <Loading />
  const m = (v) => money(v, language)
  const fams = data?.families ?? []
  const canWrite = canWriteIn(company, readOnly)
  const when = monthLabel(period.year, period.month, language)
  const isLast = data?.last_count && data.last_count.year === period.year && data.last_count.month === period.month
  const value = (c) => finals[`${period.year}-${period.month}-${c}`] ?? ''
  const complete = fams.length > 0 && fams.every((x) => value(x.code) !== '')
  const variation = fams.reduce((s, x) => s + num(x.initial) - num(value(x.code)), 0)
  async function count() {
    setBusy(true)
    const { data: r, error: e } = await supabase.rpc('post_goods_count', { p_company: company.id, p_year: period.year, p_month: period.month,
      p_counts: fams.map((x) => ({ family: x.code, final_value: num(value(x.code)) })) })
    setBusy(false); setConfirming('')
    if (e) return notice.error(e, { company })
    notice.success({ title: t('rt.count.posted').replace('{m}', when), lines: [
      r.entry_no ? t('rt.count.postedEntry').replace('{n}', r.entry_no).replace('{a}', m(r.variation)) : t('rt.count.postedNone'),
      t('rt.count.postedNext')] })
    refresh()
  }
  async function undo() {
    setBusy(true)
    const { error: e } = await supabase.rpc('undo_goods_count', { p_company: company.id, p_year: period.year, p_month: period.month })
    setBusy(false); setConfirming('')
    if (e) return notice.error(e, { company })
    notice.success({ title: t('rt.count.undone').replace('{m}', when) })
    refresh()
  }
  return (
    <>
      <section className="tarjeta ancho">
        <h2>{t('rt.count.title')}</h2>
        <p className="ayuda">{t('rt.count.intro')}</p>
        <PeriodBar period={period} />
        {fams.length === 0 && <p>{t('rt.noFamilies')}</p>}
        {fams.length > 0 && (
          <>
            <p><span className={`insignia ${data.counted ? 'cerrado' : ''}`}>{data.counted ? t('rt.count.counted').replace('{d}', shortDate(data.count_date)) : t('rt.count.notCounted')}</span></p>
            <div className="tabla-ancha">
              <table className="tabla-costes">
                <thead><tr><th>{t('rt.col.family')}</th><th className="num">{t('rt.col.target')}</th><th className="num">{t('rt.col.payDays')}</th>
                  <th className="num">{t('rt.col.initial')}</th><th className="num">{t('rt.col.purchases')}</th><th className="num">{t('rt.col.known')}</th><th className="num">{t('rt.col.final')}</th></tr></thead>
                <tbody>
                  {fams.map((x) => (
                    <tr key={x.code}>
                      <td><span className="codigo">{x.code}</span> {familyName(x, language)}</td>
                      <td className="num">{pctText(x.target_margin, language)}</td>
                      <td className="num">{x.payment_days}</td>
                      <td className="num">{m(x.initial)}</td><td className="num">{m(x.purchases)}</td><td className="num">{m(x.known_shrink)}</td>
                      <td className="num">{data.counted ? m(x.final)
                        : canWrite && data.month_open ? <input className="num" inputMode="decimal" aria-label={t('rt.col.final') + ' ' + x.code} value={value(x.code)}
                            onChange={(e) => setFinals((f) => ({ ...f, [`${period.year}-${period.month}-${x.code}`]: e.target.value }))} /> : '—'}</td>
                    </tr>))}
                </tbody>
              </table>
            </div>
            {!data.counted && canWrite && data.month_open && (
              <>
                <p className="ayuda">{t('rt.count.how')}</p>
                {complete && <p>{t('rt.count.variationPreview').replace('{a}', m(variation))}</p>}
                {confirming !== 'count' && <button type="button" disabled={!complete || busy} onClick={() => setConfirming('count')}>{t('rt.count.post')}</button>}
                {confirming === 'count' && <Confirm busy={busy} label={t('rt.count.post')} onCancel={() => setConfirming('')} onOk={count}
                  text={t('rt.count.confirm').replace('{m}', when).replace('{a}', m(variation))} />}
              </>)}
            {!data.month_open && !data.counted && <p className="aviso-suave">{t('rt.count.monthClosed')}</p>}
            {data.counted && isLast && canWrite && (
              <>
                {confirming !== 'undo' && <button type="button" className="secundario" onClick={() => setConfirming('undo')}>{t('rt.count.undo')}</button>}
                {confirming === 'undo' && <Confirm busy={busy} label={t('rt.count.undo')} onCancel={() => setConfirming('')} onOk={undo}
                  text={t('rt.count.confirmUndo').replace('{m}', when)} />}
              </>)}
          </>)}
      </section>
      {fams.length > 0 && (
        <section className="tarjeta ancho">
          <h3>{t('rt.shrink.title').replace('{m}', when)}</h3>
          <p className="ayuda">{t('rt.shrink.intro')}</p>
          {(data.shrinkage ?? []).length === 0 ? <p>{t('rt.shrink.none')}</p> : (
            <div className="tabla-ancha">
              <table className="tabla-costes">
                <thead><tr><th>{t('rt.col.date')}</th><th>{t('rt.col.family')}</th><th>{t('rt.col.reason')}</th><th className="num">{t('rt.col.amount')}</th></tr></thead>
                <tbody>{data.shrinkage.map((s, i) => (
                  <tr key={i}><td>{shortDate(s.date)}</td><td>{familyName(s, language)}</td><td>{t(`rt.reason.${s.reason}`)}{s.note ? ` · ${s.note}` : ''}</td><td className="num">{m(s.amount)}</td></tr>))}</tbody>
              </table>
            </div>)}
          {canWrite && !data.counted && data.month_open && <NewShrink company={company} families={fams} year={period.year} month={period.month} onDone={refresh} />}
        </section>)}
      {canWrite && <NewFamily company={company} onDone={refresh} empty={fams.length === 0} />}
    </>
  )
}

function NewShrink({ company, families, year, month, onDone }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [f, setF] = useState({ family: families[0]?.code ?? '', date: `${year}-${String(month).padStart(2, '0')}-15`, amount: '', reason: 'expired', note: '' })
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  const set = (k) => (e) => setF((x) => ({ ...x, [k]: e.target.value }))
  const valid = f.family && f.date && num(f.amount) > 0
  async function save() {
    setBusy(true)
    const { error } = await supabase.rpc('record_shrinkage', { p: { company_id: company.id, ...f, amount: num(f.amount) } })
    setBusy(false); setConfirming(false)
    if (error) return notice.error(error, { company })
    notice.success({ title: t('rt.shrink.saved'), lines: [t('rt.shrink.savedHelp')] })
    setF((x) => ({ ...x, amount: '', note: '' }))
    onDone()
  }
  const fam = families.find((x) => x.code === f.family)
  return (
    <div className="bloque">
      <h4>{t('rt.shrink.newTitle')}</h4>
      <div className="fila formulario-almacen">
        <label>{t('rt.col.family')}<select value={f.family} onChange={set('family')}>{families.map((x) => <option key={x.code} value={x.code}>{familyName(x, language)}</option>)}</select></label>
        <label>{t('rt.col.date')}<input type="date" value={f.date} onChange={set('date')} /></label>
        <label>{t('rt.col.amountCost')}<input inputMode="decimal" value={f.amount} onChange={set('amount')} /></label>
        <label>{t('rt.col.reason')}<select value={f.reason} onChange={set('reason')}>{REASONS.map((r) => <option key={r} value={r}>{t(`rt.reason.${r}`)}</option>)}</select></label>
        <label className="ancho">{t('rt.col.note')}<input value={f.note} maxLength={200} onChange={set('note')} /></label>
      </div>
      {!confirming && <button type="button" disabled={!valid || busy} onClick={() => setConfirming(true)}>{t('rt.shrink.save')}</button>}
      {confirming && <Confirm busy={busy} label={t('rt.shrink.save')} onCancel={() => setConfirming(false)} onOk={save}
        text={t('rt.shrink.confirm').replace('{a}', money(num(f.amount), language)).replace('{f}', fam ? familyName(fam, language) : f.family).replace('{r}', t(`rt.reason.${f.reason}`))} />}
    </div>
  )
}

function NewFamily({ company, onDone, empty }) {
  const { t } = useI18n()
  const notice = useNotice()
  const [f, setF] = useState({ code: '', name: '', target_margin: '', tax_code: 'IGIC7', payment_days: '60' })
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  const set = (k) => (e) => setF((x) => ({ ...x, [k]: e.target.value }))
  const valid = f.code.trim() && f.name.trim() && f.target_margin !== ''
  async function save() {
    setBusy(true)
    const { error } = await supabase.rpc('save_goods_family', { p: { company_id: company.id, ...f, code: f.code.toUpperCase(),
      target_margin: num(f.target_margin), payment_days: num(f.payment_days) } })
    setBusy(false); setConfirming(false)
    if (error) return notice.error(error, { company })
    notice.success({ title: t('rt.family.saved').replace('{c}', f.code.toUpperCase()), lines: [t('rt.family.savedHelp')] })
    setF({ code: '', name: '', target_margin: '', tax_code: f.tax_code, payment_days: f.payment_days })
    onDone()
  }
  return (
    <details className="tarjeta ancho" open={empty}>
      <summary>{t('rt.family.title')}</summary>
      <p className="ayuda">{t('rt.family.help')}</p>
      <div className="fila formulario-almacen">
        <label>{t('rt.col.code')}<input value={f.code} maxLength={8} onChange={set('code')} placeholder="FRE" /></label>
        <label className="ancho">{t('rt.col.name')}<input value={f.name} maxLength={60} onChange={set('name')} /></label>
        <label>{t('rt.col.target')}<input inputMode="decimal" value={f.target_margin} onChange={set('target_margin')} placeholder="28" /></label>
        <label>{t('rt.col.rate')}<input value={f.tax_code} onChange={set('tax_code')} /></label>
        <label>{t('rt.col.payDays')}<input inputMode="numeric" value={f.payment_days} onChange={set('payment_days')} /></label>
      </div>
      {!confirming && <button type="button" disabled={!valid || busy} onClick={() => setConfirming(true)}>{t('rt.family.save')}</button>}
      {confirming && <Confirm busy={busy} label={t('rt.family.save')} onCancel={() => setConfirming(false)} onOk={save}
        text={t('rt.family.confirm').replace('{c}', f.code.toUpperCase()).replace('{n}', f.name).replace('{m}', f.target_margin).replace('{d}', f.payment_days)} />}
    </details>
  )
}

// ---------------------------------------------------------------------------------------------------------------------
// MARGEN POR FAMILIA
export function RetailMargin({ company }) {
  const { t, language } = useI18n()
  const period = usePeriod(company)
  const { data, error, loaded } = useRpc('goods_margin', { p_company: company.id, p_year: period.year, p_month: period.month },
    [company.id, period.year, period.month])
  if (error) return <Failure title={t('rt.margin.title')} error={error} company={company} />
  if (!loaded || !period.year) return <Loading />
  const m = (v) => (v == null ? '—' : money(v, language))
  const fams = data?.families ?? []
  const tot = data?.totals ?? {}
  const when = monthLabel(period.year, period.month, language)
  const gaps = fams.map((f) => ({ f, g: marginGap(f) })).filter((x) => x.g && x.g.target - x.g.real >= 1)
  return (
    <section className="tarjeta ancho">
      <h2>{t('rt.margin.title')}</h2>
      <p className="ayuda">{t('rt.margin.intro')}</p>
      <PeriodBar period={period} />
      {fams.length === 0 && <NoFamilies company={company} />}
      {fams.length > 0 && !data.counted && <p className="aviso-suave">{t('rt.margin.notCounted').replace('{m}', when)}</p>}
      {fams.length > 0 && (
        <>
          {data.counted && <MarginBars families={fams} />}
          {gaps.length > 0 && (
            <div className="leccion">
              <p><strong>{t('rt.margin.whyTitle')}</strong></p>
              <ul>{gaps.map(({ f, g }) => (
                <li key={f.code}>{t('rt.margin.why').replace('{f}', familyName(f, language)).replace('{r}', pctText(g.real, language))
                  .replace('{o}', pctText(g.target, language)).replace('{k}', pctText(g.known, language)).replace('{u}', pctText(g.unknown, language))}</li>))}
              </ul>
            </div>)}
          <div className="tabla-ancha">
            <table className="tabla-costes comercio-margen">
              <caption>{when}</caption>
              <thead><tr><th>{t('rt.col.family')}</th><th className="num">{t('rt.col.salesNet')}</th><th className="num">{t('rt.col.theoretical')}</th>
                <th className="num">{t('rt.col.realCost')}</th><th className="num">{t('rt.col.margin')}</th><th className="num">{t('rt.col.marginPct')}</th>
                <th className="num">{t('rt.col.target')}</th><th className="num">{t('rt.col.known')}</th><th className="num">{t('rt.col.unknown')}</th>
                <th className="num">{t('rt.col.rebates')}</th></tr></thead>
              <tbody>{fams.map((f) => (
                <tr key={f.code} className={f.margin_pct != null && Number(f.target_margin) - Number(f.margin_pct) >= 1 ? 'resaltada' : ''}>
                  <td><span className="codigo">{f.code}</span> {familyName(f, language)}</td>
                  <td className="num">{m(f.sales)}</td><td className="num">{m(f.theoretical_cost)}</td><td className="num">{m(f.real_cost)}</td>
                  <td className="num">{data.counted ? m(f.margin) : '—'}</td><td className="num">{pctText(f.margin_pct, language)}</td>
                  <td className="num">{pctText(f.target_margin, language)}</td><td className="num">{m(f.known_shrink)}</td>
                  <td className="num">{m(f.unknown_shrink)}</td><td className="num">{Number(f.rebates) ? m(f.rebates) : '—'}</td>
                </tr>))}</tbody>
              <tfoot><tr className="total"><td>{t('rt.col.total')}</td><td className="num">{m(tot.sales)}</td><td className="num">{m(tot.theoretical_cost)}</td>
                <td className="num">{m(tot.real_cost)}</td><td className="num">{m(tot.margin)}</td><td className="num">{pctText(tot.margin_pct, language)}</td>
                <td className="num">{pctText(tot.target_margin_pct, language)}</td><td className="num">{m(tot.known_shrink)}</td>
                <td className="num">{m(tot.unknown_shrink)}</td><td className="num">{Number(tot.rebates) ? m(tot.rebates) : '—'}</td></tr></tfoot>
            </table>
          </div>
          <p className="nota-fuente">{t('rt.margin.formula')}</p>
        </>)}
    </section>
  )
}

// Barras: margen real frente al objetivo, por familia (SVG a mano)
function MarginBars({ families }) {
  const { t, language } = useI18n()
  const max = Math.max(50, ...families.map((f) => Number(f.target_margin)), ...families.map((f) => Number(f.margin_pct ?? 0)))
  const W = 420; const row = 34; const left = 100; const H = families.length * row + 30
  const x = (v) => left + (Math.max(0, Number(v)) / max) * (W - left - 70)
  return (
    <figure className="comercio-barras">
      <svg viewBox={`0 0 ${W} ${H}`} role="img" aria-label={t('rt.margin.chart')}>
        {families.map((f, i) => {
          const y = 10 + i * row
          const low = f.margin_pct != null && Number(f.target_margin) - Number(f.margin_pct) >= 1
          return (
            <g key={f.code}>
              <text x={left - 8} y={y + 15} textAnchor="end" className="etiqueta">{familyName(f, language)}</text>
              <rect x={left} y={y + 4} width={Math.max(1, x(f.margin_pct ?? 0) - left)} height={16} rx="3" className={low ? 'barra-mal' : 'barra-real'} />
              <line x1={x(f.target_margin)} x2={x(f.target_margin)} y1={y} y2={y + 24} className="marca-objetivo" />
              <text x={x(Math.max(Number(f.margin_pct ?? 0), Number(f.target_margin))) + 6} y={y + 16} className="valor">{pctText(f.margin_pct, language)}</text>
            </g>)
        })}
      </svg>
      <figcaption className="ayuda">{t('rt.margin.legend')}</figcaption>
    </figure>
  )
}

// ---------------------------------------------------------------------------------------------------------------------
// FICHA DEL SECTOR
const UNIT = { pct: (v, l) => pctText(v, l), days: (v, l) => (v == null ? '—' : `${Number(v).toLocaleString(l === 'en' ? 'en-GB' : 'es-ES', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`),
  eur: (v, l) => (v == null ? '—' : `${money(v, l)} €`), count: intText }

// v1.6.0 · a dónde lleva cada indicador del hotel (ADR 0117)
const KPI_LINK = { full_room_cost: ['accept_order', 'rt.sector.goAccept'], guest_cost: ['recipes', 'rt.sector.goRecipes'], rooms_hour: ['norms', 'rt.sector.goNorms'],
  cancel_rate: ['hotel_stays', 'bk.goStays'], books_occupancy: ['bookings', 'bk.go'], forecast_occupancy: ['bookings', 'bk.go'],   // v1.7.0 (ADR 0118)
  allotment_use: ['allotments', 'al.go'], released_nights: ['allotments', 'al.go'], operator_dso: ['statement', 'ps.go'], operator_overdue: ['statement', 'ps.go'], prepaid_share: ['hotel_stays', 'bk.goStays'] }   // v1.8.0 (ADR 0119)
// Los enlaces que abren en el mismo mes que la ficha
const BY_MONTH = ['recipes', 'bookings', 'allotments']
const kpiPath = ([screen], y, m) => (BY_MONTH.includes(screen) ? `${screen}/${y}-${String(m).padStart(2, '0')}` : screen === 'statement' ? `statement/todos/${new Date(Date.UTC(y, m, 0)).toISOString().slice(0, 10)}` : screen)

export function RetailSector({ company, readOnly }) {
  const { t, language } = useI18n()
  const period = usePeriod(company)
  const [reload, setReload] = useState(0)
  const { data, error, loaded } = useRpc('sector_kpis', { p_company: company.id, p_year: period.year, p_month: period.month },
    [company.id, period.year, period.month, reload])
  if (error) return <Failure title={t('rt.sector.title')} error={error} company={company} />
  if (!loaded || !period.year) return <Loading />
  const when = monthLabel(period.year, period.month, language)
  const facts = data?.facts ?? {}
  const kpis = data?.kpis ?? []
  const hotel = data?.template === 'hotel'
  const online = data?.template === 'online'
  const construction = data?.template === 'construction'   // v0.95.0 · la ficha sale de los contratos (ADR 0106)
  const advisory = data?.template === 'advisory'   // v0.96.0 · la ficha sale de los partes de horas (ADR 0107)
  const fill = (s, parts) => Object.entries(parts ?? {}).reduce((acc, [k, v]) => acc.replaceAll(`{${k}}`,
    v == null ? '—' : /^\d{4}-\d{2}-\d{2}$/.test(v) ? shortDate(v) : Number.isNaN(Number(v)) ? v : money(v, language).replace(/[.,]00$/, '')), s)
  return (
    <>
      <section className="tarjeta ancho">
        <h2>{t('rt.sector.title')}</h2>
        <p className="ayuda">{t('rt.sector.intro').replace('{t}', t(`rt.template.${data?.template ?? 'retail'}`))}</p>
        <PeriodBar period={period} />
        {online && <p>{t('ol.sheet.facts').replace('{m}', when.charAt(0).toUpperCase() + when.slice(1)).replace('{n}', UNIT.count(facts.orders, language))
          .replace('{p}', money(facts.product, language)).replace('{s}', money(facts.shipping, language))}</p>}
        {construction && <p>{Number(facts.n) > 0
          ? t('ctr.facts').replace('{m}', when.charAt(0).toUpperCase() + when.slice(1)).replace('{n}', facts.n).replace('{p}', money(facts.price, language)).replace('{i}', money(facts.income, language)).replace('{r}', money(facts.result, language))
          : t('ctr.factsEmpty').replace('{m}', when)}</p>}
        {advisory && <p>{t('srv.facts').replace('{m}', when.charAt(0).toUpperCase() + when.slice(1)).replace('{i}', money(facts.income, language)).replace('{g}', money(facts.margin, language))
          .replace('{o}', money(facts.idle, language)).replace('{r}', money(facts.result, language))}</p>}
        {advisory && facts.missing_cost && <p className="aviso-suave">{t('srv.pro.missing').replace('{m}', when)}</p>}
        {hotel && <p>{t('rt.sector.factsHotel').replace('{m}', when.charAt(0).toUpperCase() + when.slice(1)).replace('{r}', facts.rooms ?? '—')
            .replace('{a}', Number(facts.available ?? 0).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES'))
            .replace('{o}', Number(facts.occupied ?? 0).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES'))}</p>}
        {!hotel && !online && !construction && !advisory && <p>{t('rt.sector.facts').replace('{m}', when.charAt(0).toUpperCase() + when.slice(1)).replace('{s}', facts.surface_m2 ?? '—').replace('{d}', facts.open_days ?? 0)
            .replace('{n}', Number(facts.tickets ?? 0).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES'))}</p>}
        {!construction && !data?.counted && <p className="aviso-suave">{t('rt.sector.notCounted')}</p>}
        {online && (facts.channels ?? []).length > 0 && <ChannelCards channels={facts.channels} />}
        {construction && (facts.contracts ?? []).length > 0 && <ContractCards contracts={facts.contracts} />}
        {advisory && (facts.jobs ?? []).length > 0 && <JobCards jobs={facts.jobs} />}
        <div className="comercio-indicadores">
          {kpis.map((k) => {
            const bad = k.code === 'working_capital' && Number(k.value) < 0
            return (
              <article key={k.code} className={`comercio-indicador${bad ? ' negativo-bueno' : ''}`}>
                <h3>{t(`rt.kpi.${k.code}.label`)}</h3>
                <p className="cifra-grande">{UNIT[k.unit](k.value, language)}{k.unit === 'days' && k.value != null ? <small> {t('rt.days')}</small> : null}</p>
                <p className="ayuda">{fill(t(`rt.kpi.${k.code}.formula`), k.parts)}</p>
                <p>{t(bad ? 'rt.kpi.working_capital.negative' : `rt.kpi.${k.code}.help`)}</p>
                {KPI_LINK[k.code] && <p className="no-imprimir"><Link to={companyPath(company.id, kpiPath(KPI_LINK[k.code], period.year, period.month))}>{t(KPI_LINK[k.code][1])}</Link></p>}
              </article>)
          })}
        </div>
      </section>
      {canWriteIn(company, readOnly) && !online && !construction && !advisory && <Facts company={company} year={period.year} surface={facts.surface_m2} rooms={facts.rooms}
        template={data?.template ?? 'retail'} onDone={() => setReload((x) => x + 1)} />}
      {hotel && canWriteIn(company, readOnly) && <CleaningHours key={`${period.year}-${period.month}`} company={company} year={period.year} month={period.month} when={when} hours={facts.housekeeping_hours} onDone={() => setReload((x) => x + 1)} />}
    </>
  )
}

// v1.6.0 · Las horas del equipo de pisos en el mes: con ellas sale cuántas habitaciones se limpian por hora
function CleaningHours({ company, year, month, when, hours, onDone }) {
  const { t } = useI18n()
  const notice = useNotice()
  const [value, setValue] = useState('')
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  async function save() {
    setBusy(true)
    const { error } = await supabase.rpc('save_housekeeping_hours', { p: { company_id: company.id, year, month, hours: num(value) } })
    setBusy(false); setConfirming(false)
    if (error) return notice.error(error, { company })
    notice.success({ title: t('rt.sector.hoursSaved'), lines: [t('dd.noEntries')] })
    setValue('')
    onDone()
  }
  return (
    <section className="tarjeta ancho">
      <h3>{t('rt.sector.hoursTitle').replace('{m}', when)}</h3>
      <p className="ayuda">{t('rt.sector.hoursHelp')}</p>
      <div className="fila formulario-almacen">
        <label>{t('rt.sector.hours')}<input inputMode="decimal" value={value} placeholder={hours == null ? '' : String(Number(hours))} onChange={(e) => setValue(e.target.value)} /></label>
      </div>
      {confirming ? <Confirm busy={busy} label={t('rt.sector.save')} text={t('rt.sector.hoursConfirm').replace('{h}', value).replace('{m}', when)} onCancel={() => setConfirming(false)} onOk={save} />
        : <button type="button" disabled={!(num(value) > 0)} onClick={() => setConfirming(true)}>{t('rt.sector.save')}</button>}
    </section>
  )
}

function Facts({ company, year, surface, rooms, template, onDone }) {
  const { t } = useI18n()
  const notice = useNotice()
  const [f, setF] = useState({ value: '' })
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  const hotel = template === 'hotel'
  const valid = hotel ? Number.isInteger(num(f.value)) && num(f.value) > 0 : num(f.value) > 0
  const key = hotel ? 'rooms' : 'surface'
  async function save() {
    setBusy(true)
    const { error } = await supabase.rpc('save_business_facts', { p: hotel
      ? { company_id: company.id, year, template: 'hotel', rooms: num(f.value) }
      : { company_id: company.id, year, surface_m2: num(f.value) } })
    setBusy(false); setConfirming(false)
    if (error) return notice.error(error, { company })
    notice.success({ title: t('rt.sector.saved'), lines: [t(`rt.sector.savedHelp${hotel ? 'Hotel' : ''}`).replace('{s}', f.value).replace('{y}', year)] })
    setF({ value: '' })
    onDone()
  }
  return (
    <section className="tarjeta ancho">
      <h3>{t(`rt.sector.factsTitle${hotel ? 'Hotel' : ''}`)}</h3>
      <div className="fila formulario-almacen">
        <label>{t(`rt.sector.${key}`)}<input inputMode={hotel ? 'numeric' : 'decimal'} value={f.value} placeholder={(hotel ? rooms : surface) ?? ''}
          onChange={(e) => setF({ value: e.target.value })} /></label>
      </div>
      {!confirming && <button type="button" disabled={!valid || busy} onClick={() => setConfirming(true)}>{t('rt.sector.save')}</button>}
      {confirming && <Confirm busy={busy} label={t('rt.sector.save')} onCancel={() => setConfirming(false)} onOk={save}
        text={t(`rt.sector.confirm${hotel ? 'Hotel' : ''}`).replace('{s}', f.value).replace('{y}', year)} />}
    </section>
  )
}

// ---------------------------------------------------------------------------------------------------------------------
// LO QUE HAY DETRÁS
const BEHIND = {
  retail: { ns: 'rt.behind', caseKey: 'tajinaste_rojo' },
  hotel: { ns: 'ht.behind', caseKey: 'cardon_azul' },
  online: { ns: 'ol.behind', caseKey: 'malpais_cosmetica' },
  construction: { ns: 'ctr.behind', caseKey: 'jable_oscuro' },
  advisory: { ns: 'srv.behind', caseKey: 'mareta_alta' },
}

export function RetailBehind({ company }) {
  const { t } = useI18n()
  const [tab, setTab] = useState(Object.keys(BEHIND).find((k) => BEHIND[k].caseKey === company.case_key) ?? 'retail')
  const points = [1, 2, 3, 4, 5]
  const { ns, caseKey } = BEHIND[tab]
  return (
    <section className="tarjeta ancho comercio-detras">
      <h2>{t('rt.behind.title')}</h2>
      <div className="pestanas no-imprimir" role="tablist">
        {Object.keys(BEHIND).map((k) => (
          <button key={k} type="button" role="tab" aria-selected={tab === k} className={tab === k ? 'activa' : ''} onClick={() => setTab(k)}>
            {t(`rt.behind.tab.${k}`)}
          </button>))}
      </div>
      <p className="ayuda">{t(`${ns}.intro`)}</p>
      <ol className="comercio-puntos">
        {points.map((n) => (
          <li key={n}><h3>{t(`${ns}.p${n}.title`)}</h3><p>{t(`${ns}.p${n}.text`)}</p></li>))}
      </ol>
      {tab === 'hotel' && <HotelBehindBar />}
      {tab === 'online' && <OnlineBehindBars />}
      {tab === 'construction' && <ConstructionBehindBars />}
      {tab === 'advisory' && <AdvisoryBehindBars />}
      {tab === 'retail' && <CycleLine />}
      <p className="nota-fuente">{t(`${ns}.note`)}</p>
      {company.case_key === caseKey && <p><Link to={companyPath(company.id, 'case')} className="enlace">{t('rt.behind.toCase')} →</Link></p>}
    </section>
  )
}

// El ciclo del dinero en una línea: compra (día 0), venta y cobro (día 17), pago (día 48)
function CycleLine() {
  const { t } = useI18n()
  const W = 600; const x = (d) => 30 + (d / 50) * (W - 60)
  return (
    <figure className="comercio-ciclo">
      <svg viewBox={`0 0 ${W} 120`} role="img" aria-label={t('rt.behind.cycleAria')}>
        <line x1={x(0)} x2={x(50)} y1="60" y2="60" className="eje" />
        <rect x={x(17)} y="52" width={x(48) - x(17)} height="16" rx="3" className="tramo-financiado" />
        {[[0, 'buy'], [17, 'sell'], [48, 'pay']].map(([d, k]) => (
          <g key={k}>
            <circle cx={x(d)} cy="60" r="6" className="hito" />
            <text x={x(d)} y="40" textAnchor="middle" className="etiqueta">{t(`rt.behind.cycle.${k}`)}</text>
            <text x={x(d)} y="92" textAnchor="middle" className="valor">{t('rt.behind.cycle.day').replace('{d}', d)}</text>
          </g>))}
        <text x={(x(17) + x(48)) / 2} y="112" textAnchor="middle" className="valor">{t('rt.behind.cycle.financed')}</text>
      </svg>
    </figure>
  )
}
