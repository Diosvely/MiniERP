import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { useNotice } from '../notice'
import { monthLabel } from '../costs'
import { bundleSplit, stayNights } from '../hotel'
import { cancelDate } from '../bookings'
import { prepaidCompare } from '../allotments'
import { canWriteIn, pctText, usePeriod, useRpc } from '../retailKit'
import { Confirm, Failure, Figure, PeriodBar } from './Retail'
import { CancelStay } from './Bookings'
import { ChargeCard, PrepaidCase } from './VirtualCard'
import Loading from './Loading'

// v0.93.0 · HOTEL (ADR 0104): tres pantallas que sirven a cualquier empresa que venda noches, paquetes o que quiera su
// cuenta de resultados por áreas. «Estancias» (depósito, devengo de fin de mes, salida y no-show), «Paquetes» (el reparto
// por precios independientes) y «Cuenta por departamentos» (hasta el GOP, cuadrada con la PyG). Todo se calcula en SQL
// (0132); la pantalla pregunta, confirma y dibuja.
const num = (v) => Number(String(v ?? '').replace(',', '.'))
const SEGMENTS = ['tour_operator', 'direct', 'online_agency', 'other']
const nameOf = (x, language) => (language === 'en' && x?.name_en ? x.name_en : x?.name)
// Dónde empieza cada tramo de una barra apilada
const starts = (widths) => widths.reduce((acc, w) => [...acc, acc[acc.length - 1] + w], [0])
const intText = (v, language) => Number(v ?? 0).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES')

// ---------------------------------------------------------------------------------------------------------------------
// ESTANCIAS
export function HotelStays({ company, readOnly }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const period = usePeriod(company)
  const [reload, setReload] = useState(0)
  const [confirming, setConfirming] = useState(null)
  const [cancelling, setCancelling] = useState(null)   // v1.7.0
  const [charging, setCharging] = useState(null)   // v1.8.0 · la estancia que se cobra con tarjeta virtual
  const [all, setAll] = useState(false)
  const [busy, setBusy] = useState(false)
  const { data, error, loaded } = useRpc('stay_nights', { p_company: company.id, p_year: period.year, p_month: period.month },
    [company.id, period.year, period.month, reload])
  if (error) return <Failure title={t('ht.stays.title')} error={error} company={company} />
  if (!loaded || !period.year) return <Loading />
  const m = (v) => money(v, language)
  const when = monthLabel(period.year, period.month, language)
  const stays = data?.stays ?? []
  // v1.7.0 · Un mes tiene decenas de reservas: se ven las primeras y las que aún tienen algo pendiente; el resto, al pedirlo
  const shown = all ? stays : stays.filter((s, i) => i < 12 || s.collect_model === 'virtual_card' || ['reserved', 'in_house'].includes(s.status))
  const canWrite = canWriteIn(company, readOnly)
  const occ = Number(data?.available) > 0 ? Number(data.occupied) / Number(data.available) * 100 : null
  async function run(kind, s) {
    setBusy(true)
    const r = kind === 'checkout' ? await supabase.rpc('stay_checkout', { p: { stay_id: s.id } })
      : kind === 'noshow' ? await supabase.rpc('stay_no_show', { p_stay: s.id })
        : await supabase.rpc('stay_month_end', { p_company: company.id, p_year: period.year, p_month: period.month })
    setBusy(false); setConfirming(null)
    if (r.error) return notice.error(r.error, { company })
    if (kind === 'checkout') notice.success({ title: t('ht.stays.invoiced').replace('{c}', s.code), lines: [
      t('ht.stays.invoicedLine').replace('{n}', r.data.invoice_no).replace('{a}', m(r.data.total)),
      Number(r.data.deposit) > 0 ? t('ht.stays.invoicedDeposit').replace('{a}', m(r.data.deposit)) : t('ht.stays.invoicedNoDeposit')] })
    else if (kind === 'noshow') notice.success({ title: t('ht.stays.noShowDone').replace('{c}', s.code),
      lines: [Number(r.data.retained) > 0 ? t('ht.stays.noShowRetained').replace('{a}', m(r.data.retained)) : t('ht.stays.noShowNone')] })
    else notice.success({ title: t('ht.stays.accrued').replace('{m}', when),
      lines: [Number(r.data.stays) > 0 ? t('ht.stays.accruedLine').replace('{n}', r.data.stays).replace('{a}', m(r.data.amount)) : t('ht.stays.accruedNone')] })
    setReload((x) => x + 1)
  }
  return (
    <>
      <section className="tarjeta ancho">
        <h2>{t('ht.stays.title')}</h2>
        <p className="ayuda">{t('ht.stays.intro')}</p>
        <PeriodBar period={period} />
        <div className="comercio-cifras">
          <Figure label={t('ht.stays.occupancy')} value={pctText(occ == null ? null : Math.round(occ * 100) / 100, language)}
                  help={t('ht.stays.occupancyHelp').replace('{o}', intText(data?.occupied, language)).replace('{a}', data?.available ? intText(data.available, language) : '—')} />
          {(data?.by_segment ?? []).map((x) => (
            <Figure key={x.segment} label={t(`ht.segment.${x.segment}`)} value={t('ht.stays.nightsValue').replace('{n}', intText(x.nights, language))}
                    help={t('ht.stays.segmentHelp').replace('{a}', m(x.amount))} />))}
          <Figure label={t('ht.stays.deposits')} value={`${m(data?.deposits_balance)} €`} help={t('ht.stays.depositsHelp')} />
          <Figure label={t('ht.stays.accrual')} value={`${m(data?.accrued_balance)} €`} help={t('ht.stays.accrualHelp')} />
          <Figure label={t('ht.stays.noShows')} value={String(data?.no_shows?.count ?? 0)}
                  help={t('ht.stays.noShowsHelp').replace('{a}', m(data?.no_shows?.retained))} />
          {Number(data?.cancelled?.count) > 0 && <Figure label={t('ht.stays.cancelled')} value={t('ht.stays.nightsValue').replace('{n}', intText(data.cancelled.nights, language))}
                  help={t('ht.stays.cancelledHelp').replace('{r}', m(data.cancelled.refunded)).replace('{k}', m(data.cancelled.retained))} />}
        </div>
        {Number(data?.available) > 0 && <OccupancyBar segments={data.by_segment ?? []} available={Number(data.available)} />}
        <p className="leccion">{t('ht.stays.lesson')}</p>
        {stays.length === 0 && <p>{t('ht.stays.empty').replace('{m}', when)}</p>}
        {stays.length > 0 && (
          <div className="tabla-ancha">
            <table className="tabla-costes hotel-estancias">
              <caption>{t('ht.stays.tableCaption').replace('{m}', when)}</caption>
              <thead><tr><th>{t('ht.col.code')}</th><th>{t('ht.col.segment')}</th><th>{t('ht.col.board')}</th><th>{t('ht.col.booked')}</th><th>{t('ht.col.in')}</th><th>{t('ht.col.out')}</th>
                <th className="num">{t('ht.col.rooms')}</th><th className="num">{t('ht.col.nightsMonth')}</th><th className="num">{t('ht.col.price')}</th>
                <th className="num">{t('ht.col.amount')}</th><th className="num">{t('ht.col.deposit')}</th><th>{t('ht.col.status')}</th>
                <th className="num">{t('ht.col.accrued')}</th>{canWrite && <th />}</tr></thead>
              <tbody>
                {shown.map((s) => (
                  <tr key={s.id} className={s.status === 'no_show' || s.accrued ? 'resaltada' : ''}>
                    <td><span className="codigo">{s.code}</span></td>
                    <td>{t(`ht.segment.${s.segment}`)}</td>
                    <td title={s.bundle}>{language === 'en' && s.bundle_name_en ? s.bundle_name_en : s.bundle_name}</td>
                    <td>{s.booked_on ? shortDate(s.booked_on) : '—'}</td><td>{shortDate(s.check_in)}</td><td>{shortDate(s.check_out)}</td>
                    <td className="num">{s.rooms}</td>
                    <td className="num">{s.nights_month} <small>/ {s.nights}</small></td>
                    <td className="num">{m(s.price)}{s.collect_model === 'virtual_card' && <small> · {t('vc.net')}</small>}</td><td className="num">{m(s.amount)}</td>
                    <td className="num">{Number(s.deposit) ? m(s.deposit) : '—'}</td>
                    <td>{t(`ht.status.${s.status}`)}{s.cancellation ? <small> · {t(`ht.cancellation.${s.cancellation}`).replace('{d}', shortDate(s.cancelled_on))}</small> : null}{s.invoice_no ? <small> · {s.invoice_no}</small> : null}</td>
                    <td className="num">{s.accrued ? `${m(s.accrued)}${s.accrual_reversed ? ' ↺' : ''}` : '—'}</td>
                    {canWrite && (
                      <td><div className="acciones-linea">
                        {s.collect_model === 'virtual_card' && !['cancelled', 'no_show'].includes(s.status) && <button type="button" className="secundario" onClick={() => setCharging(s)}>{t(s.status === 'invoiced' ? 'vc.see' : 'vc.go')}</button>}
                        {s.collect_model !== 'virtual_card' && ['reserved', 'in_house'].includes(s.status) && <button type="button" className="secundario" onClick={() => setConfirming({ kind: 'checkout', s })}>{t('ht.stays.checkout')}</button>}
                        {s.status === 'reserved' && <button type="button" className="secundario" onClick={() => setConfirming({ kind: 'noshow', s })}>{t('ht.stays.noShow')}</button>}
                        {s.status === 'reserved' && <button type="button" className="secundario" onClick={() => setCancelling(s)}>{t('bk.cancel.go')}</button>}
                      </div></td>)}
                  </tr>))}
              </tbody>
            </table>
          </div>)}
        {(shown.length < stays.length || all) && <div className="fila no-imprimir"><button type="button" className="secundario boton-corto" onClick={() => setAll(!all)}>{t(all ? 'ht.stays.showLess' : 'ht.stays.showAll').replace('{n}', stays.length)}</button></div>}
        <p className="nota-fuente">{t('ht.stays.note')}</p>
        {canWrite && !confirming && <button type="button" className="secundario" onClick={() => setConfirming({ kind: 'monthEnd' })}>{t('ht.stays.monthEnd')}</button>}
        {confirming && (
          <Confirm busy={busy} onCancel={() => setConfirming(null)} onOk={() => run(confirming.kind, confirming.s)}
            label={t(confirming.kind === 'checkout' ? 'ht.stays.checkout' : confirming.kind === 'noshow' ? 'ht.stays.noShow' : 'ht.stays.monthEnd')}
            text={confirming.kind === 'checkout' ? t('ht.stays.confirmCheckout').replace('{c}', confirming.s.code).replace('{a}', m(confirming.s.amount)).replace('{d}', m(confirming.s.deposit))
              : confirming.kind === 'noshow' ? t('ht.stays.confirmNoShow').replace('{c}', confirming.s.code).replace('{a}', m(confirming.s.deposit))
                : t('ht.stays.confirmMonthEnd').replace('{m}', when)} />)}
      </section>
      {charging && <ChargeCard key={charging.id} company={company} stay={charging} onClose={() => setCharging(null)} onDone={() => { setCharging(null); setReload((x) => x + 1) }} />}
      {company.my_role === 'admin' && !readOnly && <PrepaidCase company={company} onDone={() => setReload((x) => x + 1)} />}
      {(data?.upcoming ?? []).length > 0 && <Upcoming company={company} rows={data.upcoming} canWrite={canWrite} chosen={cancelling} onChoose={setCancelling} onDone={() => { setCancelling(null); setReload((x) => x + 1) }} />}
      {canWrite && <NewStay company={company} onDone={() => setReload((x) => x + 1)} />}
    </>
  )
}

// v1.7.0 · Las reservas que aún no han llegado, sea cual sea el mes: desde su fila se anulan (ADR 0118)
function Upcoming({ company, rows, canWrite, chosen, onChoose, onDone }) {
  const { t, language } = useI18n()
  return (
    <section className="tarjeta ancho">
      <h3>{t('ht.upcoming.title')}</h3>
      <p className="ayuda">{t('ht.upcoming.help')}</p>
      <ul className="reservas-pendientes">{rows.map((s) => (
        <li key={s.id}>
          <div className="reservas-fila">
            <div><strong>{s.code}</strong> · {s.partner} · {t(`ht.segment.${s.segment}`)}<br />
              <span className="ayuda">{t('ht.upcoming.line').replace('{i}', shortDate(s.check_in)).replace('{o}', shortDate(s.check_out)).replace('{n}', intText(s.nights, language)).replace('{b}', s.booked_on ? shortDate(s.booked_on) : '—').replace('{d}', money(s.deposit, language))}</span></div>
            {canWrite && chosen?.id !== s.id && <button type="button" className="secundario boton-corto" onClick={() => onChoose(s)}>{t('bk.cancel.go')}</button>}
          </div>
          {canWrite && chosen?.id === s.id && <CancelStay company={company} stay={s} today={cancelDate(s, new Date().toISOString().slice(0, 10))} onDone={onDone} onClose={() => onChoose(null)} />}
        </li>))}</ul>
    </section>
  )
}

// La ocupación del mes en una barra: cada segmento, su parte de las noches disponibles (SVG a mano)
function OccupancyBar({ segments, available }) {
  const { t, language } = useI18n()
  const W = 600
  const parts = SEGMENTS.map((s) => ({ s, n: Number(segments.find((x) => x.segment === s)?.nights ?? 0) })).filter((p) => p.n > 0)
  const free = Math.max(0, available - parts.reduce((a, p) => a + p.n, 0))
  const xs = starts(parts.map((p) => p.n / available * W))
  return (
    <figure className="hotel-ocupacion">
      <svg viewBox={`0 0 ${W} 64`} role="img" aria-label={t('ht.stays.barAria')}>
        {parts.map((p, i) => <rect key={p.s} x={xs[i]} y="8" width={xs[i + 1] - xs[i]} height="28" className={`segmento-${p.s}`} />)}
        <rect x={xs[parts.length]} y="8" width={free / available * W} height="28" className="segmento-libre" />
      </svg>
      <figcaption className="ayuda leyenda-segmentos">
        {parts.map((p) => <span key={p.s}><i className={`muestra segmento-${p.s}`} /> {t(`ht.segment.${p.s}`)} {intText(p.n, language)}</span>)}
        <span><i className="muestra segmento-libre" /> {t('ht.stays.free')} {intText(free, language)}</span>
      </figcaption>
    </figure>
  )
}

function NewStay({ company, onDone }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [bundles, setBundles] = useState([])
  const [partners, setPartners] = useState([])
  const [f, setF] = useState({ code: '', segment: 'direct', bundle: '', partner: '', in: '', out: '', rooms: '1', price: '', deposit: '', depositDate: '', booked: '', model: 'hotel', commission: '18' })
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  useEffect(() => {
    let alive = true
    supabase.rpc('bundles_list', { p_company: company.id }).then(({ data }) => { if (alive) setBundles(data ?? []) })
    supabase.from('business_partners').select('id, name, partner_type').eq('company_id', company.id).in('partner_type', ['customer', 'both'])
      .order('name').then(({ data }) => { if (alive) setPartners(data ?? []) })
    return () => { alive = false }
  }, [company.id])
  const m = (v) => money(v, language)
  const set = (k) => (e) => setF((x) => ({ ...x, [k]: e.target.value }))
  const bundle = bundles.find((b) => b.code === f.bundle)
  const nights = stayNights(f.in, f.out) * (Number(f.rooms) || 0)
  // v1.8.0 · con tarjeta virtual se escribe lo que paga el cliente; el hotel gana el neto
  const card = f.model === 'virtual_card'
  const price = card ? prepaidCompare(1, num(f.price) || 0, num(f.commission) || 0, 0, 0).netPrice : num(f.price)
  const amount = Math.round(nights * price * 100) / 100
  const split = bundle ? bundleSplit((bundle.parts ?? []).map((p) => p.price), amount) : null
  const valid = f.bundle && f.partner && f.in && f.out && stayNights(f.in, f.out) > 0 && Number(f.rooms) > 0 && num(f.price) > 0
    && (card ? f.commission !== '' && num(f.commission) >= 0 && num(f.commission) < 100 : !(num(f.deposit) > 0) || f.depositDate)
  async function save() {
    setBusy(true)
    const { data, error } = await supabase.rpc('save_stay', { p: { company_id: company.id, code: f.code || null, segment: f.segment,
      bundle: f.bundle, partner_id: f.partner, check_in: f.in, check_out: f.out, rooms: Number(f.rooms), price: num(f.price),
      ...(card ? { collect_model: 'virtual_card', commission_pct: num(f.commission) } : { deposit: num(f.deposit) || 0, deposit_date: num(f.deposit) > 0 ? f.depositDate : null }), booked_on: f.booked || null } })
    setBusy(false); setConfirming(false)
    if (error) return notice.error(error, { company })
    notice.success({ title: t('ht.new.saved').replace('{c}', data.code), lines: [
      t('ht.new.savedLine').replace('{n}', data.nights).replace('{a}', m(data.amount)),
      card ? t('vc.savedStay') : data.entry_no ? t('ht.new.savedDeposit').replace('{a}', m(data.deposit)).replace('{c}', m(data.deposit_collected)).replace('{e}', data.entry_no) : t('ht.new.savedNoDeposit')] })
    setF((x) => ({ ...x, code: '', in: '', out: '', deposit: '', depositDate: '' }))
    onDone()
  }
  return (
    <section className="tarjeta ancho">
      <h3>{t('ht.new.title')}</h3>
      <p className="ayuda">{t('ht.new.help')}</p>
      {bundles.length === 0 && <p className="aviso-suave">{t('ht.new.noBundles')}</p>}
      <div className="fila formulario-almacen">
        <label>{t('ht.col.code')}<input value={f.code} placeholder="E-0001" onChange={set('code')} /></label>
        <label>{t('ht.col.segment')}<select value={f.segment} onChange={set('segment')}>{SEGMENTS.map((s) => <option key={s} value={s}>{t(`ht.segment.${s}`)}</option>)}</select></label>
        <label>{t('ht.col.board')}<select value={f.bundle} onChange={set('bundle')}><option value="">—</option>{bundles.map((b) => <option key={b.code} value={b.code}>{b.code} · {nameOf(b, language)}</option>)}</select></label>
        <label>{t('ht.col.customer')}<select value={f.partner} onChange={set('partner')}><option value="">—</option>{partners.map((p) => <option key={p.id} value={p.id}>{p.name}</option>)}</select></label>
        <label>{t('ht.col.bookedOn')}<input type="date" value={f.booked} max={f.in || undefined} onChange={set('booked')} /></label>
        <label>{t('ht.col.in')}<input type="date" value={f.in} onChange={set('in')} /></label>
        <label>{t('ht.col.out')}<input type="date" value={f.out} onChange={set('out')} /></label>
        <label>{t('ht.col.rooms')}<input inputMode="numeric" value={f.rooms} onChange={set('rooms')} /></label>
        <label>{t('vc.model')}<select value={f.model} onChange={set('model')}><option value="hotel">{t('vc.models.hotel')}</option><option value="virtual_card">{t('vc.models.virtual_card')}</option></select></label>
        <label>{t(card ? 'vc.publicPrice' : 'ht.col.priceNight')}<input inputMode="decimal" value={f.price} onChange={set('price')} /></label>
        {card && <label>{t('vc.commissionPct')}<input inputMode="decimal" value={f.commission} onChange={set('commission')} /></label>}
        {!card && <label>{t('ht.col.deposit')}<input inputMode="decimal" value={f.deposit} onChange={set('deposit')} /></label>}
        {!card && num(f.deposit) > 0 && <label>{t('ht.col.depositDate')}<input type="date" value={f.depositDate} onChange={set('depositDate')} /></label>}
      </div>
      {f.in && f.out && stayNights(f.in, f.out) === 0 && <p className="aviso-suave">{t('ht.new.badDates')}</p>}
      {card && num(f.price) > 0 && <p className="ayuda">{t('vc.netHelp').replace('{a}', m(price))}</p>}
      {nights > 0 && num(f.price) > 0 && (
        <p>{t('ht.new.preview').replace('{n}', nights).replace('{a}', m(amount))
          + (split && bundle ? ' ' + bundle.parts.map((p, i) => `${nameOf(p, language)} ${m(split[i])} €`).join(' · ') : '')}</p>)}
      {!confirming && <button type="button" disabled={!valid || busy} onClick={() => setConfirming(true)}>{t('ht.new.save')}</button>}
      {confirming && <Confirm busy={busy} label={t('ht.new.save')} onCancel={() => setConfirming(false)} onOk={save}
        text={t('ht.new.confirm').replace('{n}', nights).replace('{a}', m(amount)).replace('{i}', shortDate(f.in)).replace('{o}', shortDate(f.out))
          + (!card && num(f.deposit) > 0 ? ' ' + t('ht.new.confirmDeposit').replace('{a}', m(num(f.deposit))) : '')} />}
    </section>
  )
}

// ---------------------------------------------------------------------------------------------------------------------
// PAQUETES
export function HotelBundles({ company, readOnly }) {
  const { t, language } = useI18n()
  const [reload, setReload] = useState(0)
  const { data, error, loaded } = useRpc('bundles_list', { p_company: company.id }, [company.id, reload])
  if (error) return <Failure title={t('ht.bundles.title')} error={error} company={company} />
  if (!loaded) return <Loading />
  const bundles = data ?? []
  return (
    <>
      <section className="tarjeta ancho">
        <h2>{t('ht.bundles.title')}</h2>
        <p className="ayuda">{t('ht.bundles.intro')}</p>
        <p className="leccion">{t('ht.bundles.lesson')}</p>
        {bundles.length === 0 && <p>{t('ht.bundles.empty')}</p>}
        <div className="hotel-paquetes">
          {bundles.map((b) => <BundleCard key={b.code} b={b} language={language} />)}
        </div>
        <p className="nota-fuente">{t('ht.bundles.note')}</p>
      </section>
      {canWriteIn(company, readOnly) && <NewBundle company={company} onDone={() => setReload((x) => x + 1)} />}
    </>
  )
}

function BundleCard({ b, language }) {
  const { t } = useI18n()
  const [amount, setAmount] = useState('')
  const m = (v) => money(v, language)
  const prices = (b.parts ?? []).map((p) => Number(p.price))
  const sum = prices.reduce((s, x) => s + x, 0)
  const night = b.example_night ?? sum
  const value = amount === '' ? (b.example_stay ?? night) : num(amount)
  const one = bundleSplit(prices, night)
  const big = bundleSplit(prices, value)
  return (
    <article className="hotel-paquete">
      <h3><span className="codigo">{b.code}</span> {nameOf(b, language)}</h3>
      <div className="tabla-ancha">
        <table className="tabla-costes">
          <thead><tr><th>{t('ht.col.part')}</th><th>{t('ht.col.account')}</th><th className="num">{t('ht.col.standalone')}</th>
            <th className="num">{t('ht.col.share')}</th><th className="num">{t('ht.col.oneNight').replace('{a}', m(night))}</th>
            <th className="num">{t('ht.col.ofAmount').replace('{a}', m(value))}</th></tr></thead>
          <tbody>
            {(b.parts ?? []).map((p, i) => (
              <tr key={p.sort}>
                <td>{nameOf(p, language)}</td><td><span className="codigo">{p.account_no}</span></td>
                <td className="num">{m(p.price)}</td>
                <td className="num">{sum > 0 ? `${Number(p.price).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES')}/${sum.toLocaleString(language === 'en' ? 'en-GB' : 'es-ES')}` : '—'}</td>
                <td className="num">{one ? m(one[i]) : '—'}</td><td className="num">{big ? m(big[i]) : '—'}</td>
              </tr>))}
          </tbody>
          <tfoot><tr className="total"><td>{t('ht.col.total')}</td><td /><td className="num">{m(sum)}</td><td /><td className="num">{m(night)}</td><td className="num">{m(value)}</td></tr></tfoot>
        </table>
      </div>
      {prices.length > 1 && one && <SplitBar parts={b.parts} amounts={one} language={language} />}
      <label className="hotel-probar">{t('ht.bundles.try')}
        <input inputMode="decimal" value={amount} placeholder={m(value)} onChange={(e) => setAmount(e.target.value)} />
      </label>
      <p className="ayuda">{t('ht.bundles.stays').replace('{n}', b.stays)}</p>
    </article>
  )
}

// El reparto de una noche en una barra (SVG a mano)
function SplitBar({ parts, amounts, language }) {
  const { t } = useI18n()
  const total = amounts.reduce((s, x) => s + x, 0)
  const W = 420
  const xs = starts(amounts.map((a) => (total > 0 ? a / total * W : 0)))
  return (
    <figure className="hotel-reparto">
      <svg viewBox={`0 0 ${W} 30`} role="img" aria-label={t('ht.bundles.barAria')}>
        {amounts.map((a, i) => <rect key={parts[i].sort} x={xs[i]} y="2" width={xs[i + 1] - xs[i]} height="26" className={`parte-${i % 3}`} />)}
      </svg>
      <figcaption className="ayuda leyenda-segmentos">
        {amounts.map((a, i) => <span key={parts[i].sort}><i className={`muestra parte-${i % 3}`} /> {nameOf(parts[i], language)} {money(a, language)} €</span>)}
      </figcaption>
    </figure>
  )
}

function NewBundle({ company, onDone }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const empty = { name: '', account_no: '', price: '' }
  const [f, setF] = useState({ code: '', name: '', parts: [{ ...empty }, { ...empty }] })
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  const parts = f.parts.filter((p) => p.name || p.account_no || p.price)
  const sum = parts.reduce((s, p) => s + (num(p.price) || 0), 0)
  const valid = f.code && f.name && parts.length > 0 && parts.every((p) => p.name && /^7/.test(p.account_no) && p.price !== '' && num(p.price) >= 0) && sum > 0
  const setPart = (i, k) => (e) => setF((x) => ({ ...x, parts: x.parts.map((p, j) => (j === i ? { ...p, [k]: e.target.value } : p)) }))
  async function save() {
    setBusy(true)
    const { data, error } = await supabase.rpc('save_bundle', { p: { company_id: company.id, code: f.code, name: f.name,
      parts: parts.map((p) => ({ name: p.name, account_no: p.account_no, price: num(p.price) })) } })
    setBusy(false); setConfirming(false)
    if (error) return notice.error(error, { company })
    notice.success({ title: t('ht.bundles.saved').replace('{c}', data.code), lines: [t('ht.bundles.savedLine').replace('{n}', data.parts)] })
    setF({ code: '', name: '', parts: [{ ...empty }, { ...empty }] })
    onDone()
  }
  return (
    <section className="tarjeta ancho">
      <h3>{t('ht.bundles.newTitle')}</h3>
      <p className="ayuda">{t('ht.bundles.newHelp')}</p>
      <div className="fila formulario-almacen">
        <label>{t('ht.col.code')}<input value={f.code} onChange={(e) => setF((x) => ({ ...x, code: e.target.value.toUpperCase() }))} /></label>
        <label>{t('ht.col.name')}<input value={f.name} onChange={(e) => setF((x) => ({ ...x, name: e.target.value }))} /></label>
      </div>
      {f.parts.map((p, i) => (
        <div key={i} className="fila formulario-almacen">
          <label>{t('ht.col.part')} {i + 1}<input value={p.name} onChange={setPart(i, 'name')} /></label>
          <label>{t('ht.col.account')}<input inputMode="numeric" value={p.account_no} placeholder="705…" onChange={setPart(i, 'account_no')} /></label>
          <label>{t('ht.col.standalone')}<input inputMode="decimal" value={p.price} onChange={setPart(i, 'price')} /></label>
        </div>))}
      {f.parts.length < 4 && <p><button type="button" className="secundario" onClick={() => setF((x) => ({ ...x, parts: [...x.parts, { ...empty }] }))}>{t('ht.bundles.addPart')}</button></p>}
      {parts.length > 0 && sum === 0 && <p className="aviso-suave">{t('ht.bundles.zero')}</p>}
      {!confirming && <button type="button" disabled={!valid || busy} onClick={() => setConfirming(true)}>{t('ht.bundles.save')}</button>}
      {confirming && <Confirm busy={busy} label={t('ht.bundles.save')} onCancel={() => setConfirming(false)} onOk={save}
        text={t('ht.bundles.confirm').replace('{c}', f.code).replace('{n}', f.name).replace('{p}', parts.map((p) => `${p.name} ${money(num(p.price), language)}`).join(' + '))} />}
    </section>
  )
}

// ---------------------------------------------------------------------------------------------------------------------
// CUENTA POR DEPARTAMENTOS
export function HotelDepartments({ company, readOnly }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const period = usePeriod(company)
  const [whole, setWhole] = useState(false)
  const [reload, setReload] = useState(0)
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  const { data, error, loaded } = useRpc('departmental_pl', { p_company: company.id, p_year: period.year, p_month: whole ? null : period.month },
    [company.id, period.year, period.month, whole, reload])
  if (error) return <Failure title={t('ht.dep.title')} error={error} company={company} />
  if (!loaded || !period.year) return <Loading />
  const m = (v) => money(v, language)
  const depts = data?.departments ?? []
  const tot = data?.totals ?? {}
  const canWrite = canWriteIn(company, readOnly)
  const when = whole ? String(period.year) : monthLabel(period.year, period.month, language)
  const byKind = (k) => depts.filter((d) => d.kind === k)
  // sin departamento «debajo del GOP» no es un hotel: son canales de venta y gastos comunes
  const shop = depts.length > 0 && byKind('below_gop').length === 0
  const ns = shop ? 'ol.dep' : 'ht.dep'
  async function setup() {
    setBusy(true)
    const { data: r, error: e } = await supabase.rpc('setup_hotel_departments', { p_company: company.id })
    setBusy(false); setConfirming(false)
    if (e) return notice.error(e, { company })
    notice.success({ title: t('ht.dep.setupDone'), lines: [t('ht.dep.setupLine').replace('{n}', r.departments)] })
    setReload((x) => x + 1)
  }
  return (
    <>
      <section className="tarjeta ancho">
        <h2>{t('ht.dep.title')}</h2>
        <p className="ayuda">{t(`${ns}.intro`)}</p>
        <PeriodBar period={period} />
        <label className="hotel-anual no-imprimir"><input type="checkbox" checked={whole} onChange={(e) => setWhole(e.target.checked)} /> {t('ht.dep.wholeYear')}</label>
        {depts.length === 0 && (
          <>
            <p>{t('ht.dep.none')}</p>
            {canWrite && !confirming && <button type="button" onClick={() => setConfirming(true)}>{t('ht.dep.setup')}</button>}
            {confirming && <Confirm busy={busy} label={t('ht.dep.setup')} onCancel={() => setConfirming(false)} onOk={setup} text={t('ht.dep.setupConfirm')} />}
          </>)}
        {depts.length > 0 && (
          <>
            <div className="comercio-cifras">
              <Figure label={t('ht.dep.revenue')} value={`${m(tot.operating_revenue)} €`} help={t(`${ns}.revenueHelp`)} />
              {shop && <Figure label={t('ol.dep.contribution')} value={`${m(tot.operating_result)} €`} help={t('ol.dep.contributionHelp')} />}
              {!shop && <Figure label="GOP" value={`${m(tot.gop)} €`} help={t('ht.dep.gopHelp').replace('{p}', pctText(tot.gop_pct, language))} />}
              <Figure label={t('ht.dep.result')} value={`${m(tot.result)} €`}
                      help={tot.balanced ? t('ht.dep.balanced') : t('ht.dep.notBalanced').replace('{a}', m(tot.pyg))} tone={tot.balanced ? '' : 'mal'} />
            </div>
            <GopBars depts={depts} totals={tot} language={language} shop={shop} />
            <div className="tabla-ancha">
              <table className="tabla-costes hotel-cuenta">
                <caption>{t('ht.dep.caption').replace('{m}', when)}</caption>
                <thead><tr><th>{t('ht.dep.col.line')}</th><th className="num">{t('ht.dep.col.revenue')}</th><th className="num">{t('ht.dep.col.costs')}</th><th className="num">{t('ht.dep.col.result')}</th></tr></thead>
                <tbody>
                  <tr className="hotel-seccion"><td colSpan="4">{t(`${ns}.kind.operating`)}</td></tr>
                  {byKind('operating').map((d) => <DeptRow key={d.code} d={d} />)}
                  <tr className="subtotal"><td>{t(`${ns}.operatingResult`)}</td><td className="num">{m(tot.operating_revenue)}</td><td /><td className="num">{m(tot.operating_result)}</td></tr>
                  <tr className="hotel-seccion"><td colSpan="4">{t(`${ns}.kind.undistributed`)}</td></tr>
                  {byKind('undistributed').map((d) => <DeptRow key={d.code} d={d} />)}
                  {!shop && <tr className="total hotel-gop"><td>{t('ht.dep.gopLine').replace('{p}', pctText(tot.gop_pct, language))}</td><td /><td /><td className="num">{m(tot.gop)}</td></tr>}
                  {!shop && <tr className="hotel-seccion"><td colSpan="4">{t('ht.dep.kind.below_gop')}</td></tr>}
                  {byKind('below_gop').map((d) => <DeptRow key={d.code} d={d} />)}
                  {Number(data?.unassigned?.result) !== 0 && <DeptRow d={{ code: '—', name: t('ht.dep.unassigned'), ...data.unassigned }} />}
                  <tr className="total"><td>{t('ht.dep.resultLine')}</td><td /><td /><td className="num">{m(tot.result)}</td></tr>
                </tbody>
              </table>
            </div>
            <p className={tot.balanced ? 'leccion' : 'aviso-suave'}>{tot.balanced ? t('ht.dep.check').replace('{a}', m(tot.pyg)) : t('ht.dep.notBalanced').replace('{a}', m(tot.pyg))}</p>
            <p className="nota-fuente">{t(`${ns}.note`)}</p>
          </>)}
      </section>
      {canWrite && depts.length > 0 && <Assign company={company} accounts={data?.accounts ?? []} depts={depts} onDone={() => setReload((x) => x + 1)} />}
      {canWrite && depts.length > 0 && !shop && <Consumption company={company} depts={depts} year={period.year} month={period.month} onDone={() => setReload((x) => x + 1)} />}
    </>
  )
}

function DeptRow({ d }) {
  const { language } = useI18n()
  const m = (v) => money(v, language)
  return (
    <>
      <tr className="hotel-depto">
        <td><span className="codigo">{d.code}</span> {nameOf(d, language)}</td>
        <td className="num">{Number(d.revenue) ? m(d.revenue) : '—'}</td><td className="num">{Number(d.costs) ? m(d.costs) : '—'}</td>
        <td className={`num${Number(d.result) < 0 ? ' negativo' : ''}`}>{m(d.result)}</td>
      </tr>
      {(d.lines ?? []).map((l) => (
        <tr key={l.account_no} className="hotel-linea">
          <td><span className="codigo">{l.account_no}</span> {nameOf(l, language)}</td>
          <td className="num">{Number(l.revenue) ? m(l.revenue) : ''}</td><td className="num">{Number(l.cost) ? m(l.cost) : ''}</td><td />
        </tr>))}
    </>
  )
}

// Del resultado de cada departamento al GOP y al resultado, en barras (SVG a mano)
function GopBars({ depts, totals, language, shop }) {
  const { t } = useI18n()
  const rows = [
    ...depts.filter((d) => d.kind === 'operating').map((d) => ({ k: d.code, label: nameOf(d, language), v: Number(d.result), c: 'barra-real' })),
    { k: 'und', label: t(`${shop ? 'ol' : 'ht'}.dep.kind.undistributed`), v: Number(totals.undistributed), c: 'barra-mal' },
    ...(shop ? [] : [{ k: 'gop', label: 'GOP', v: Number(totals.gop), c: 'barra-gop' }, { k: 'below', label: t('ht.dep.kind.below_gop'), v: Number(totals.below_gop), c: 'barra-mal' }]),
    { k: 'res', label: t('ht.dep.resultLine'), v: Number(totals.result), c: 'barra-gop' },
  ]
  const max = Math.max(1, ...rows.map((r) => Math.abs(r.v)))
  const W = 600; const row = 30; const left = 190; const mid = left + (W - left - 90) * (rows.some((r) => r.v < 0) ? 0.3 : 0)
  const scale = (W - 90 - mid) / max
  return (
    <figure className="comercio-barras hotel-barras">
      <svg viewBox={`0 0 ${W} ${rows.length * row + 10}`} role="img" aria-label={t('ht.dep.chartAria')}>
        <line x1={mid} x2={mid} y1="0" y2={rows.length * row + 4} className="eje" />
        {rows.map((r, i) => {
          const y = 6 + i * row; const w = Math.abs(r.v) * scale
          return (
            <g key={r.k}>
              <text x={left - 10} y={y + 15} textAnchor="end" className="etiqueta">{r.label}</text>
              <rect x={r.v < 0 ? mid - w : mid} y={y + 3} width={Math.max(1, w)} height="16" rx="3" className={r.c} />
              <text x={r.v < 0 ? mid + 6 : mid + w + 6} y={y + 16} className="valor">{money(r.v, language)}</text>
            </g>)
        })}
      </svg>
    </figure>
  )
}

function Assign({ company, accounts, depts, onDone }) {
  const { t } = useI18n()
  const notice = useNotice()
  const [f, setF] = useState({ account: '', dept: '' })
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  const free = accounts.filter((a) => !a.department)
  async function save() {
    setBusy(true)
    const { data, error } = await supabase.rpc('assign_account_department', { p: { company_id: company.id, account_no: f.account, department: f.dept } })
    setBusy(false); setConfirming(false)
    if (error) return notice.error(error, { company })
    notice.success({ title: t('ht.dep.assigned').replace('{a}', data.account_no).replace('{d}', data.department ?? '—') })
    setF({ account: '', dept: '' })
    onDone()
  }
  return (
    <section className="tarjeta ancho">
      <h3>{t('ht.dep.assignTitle')}</h3>
      <p className="ayuda">{free.length ? t('ht.dep.assignHelp').replace('{n}', free.length) : t('ht.dep.assignAll')}</p>
      <div className="fila formulario-almacen">
        <label>{t('ht.col.account')}<select value={f.account} onChange={(e) => setF((x) => ({ ...x, account: e.target.value }))}>
          <option value="">—</option>
          {accounts.map((a) => <option key={a.account_no} value={a.account_no}>{a.account_no} · {a.name}{a.department ? ` (${a.department})` : ''}</option>)}
        </select></label>
        <label>{t('ht.col.department')}<select value={f.dept} onChange={(e) => setF((x) => ({ ...x, dept: e.target.value }))}>
          <option value="">—</option>{depts.map((d) => <option key={d.code} value={d.code}>{d.code} · {d.name}</option>)}
        </select></label>
      </div>
      {!confirming && <button type="button" disabled={!f.account || !f.dept || busy} onClick={() => setConfirming(true)}>{t('ht.dep.assign')}</button>}
      {confirming && <Confirm busy={busy} label={t('ht.dep.assign')} onCancel={() => setConfirming(false)} onOk={save}
        text={t('ht.dep.assignConfirm').replace('{a}', f.account).replace('{d}', f.dept)} />}
    </section>
  )
}

function Consumption({ company, depts, year, month, onDone }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const last = new Date(Date.UTC(year, month, 0)).toISOString().slice(0, 10)
  const [f, setF] = useState({ date: '', source: '60000001', meals: {}, invitations: '', invDept: 'COM' })
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  const date = f.date || last
  const lines = [
    ...depts.filter((d) => d.kind !== 'below_gop' && num(f.meals[d.code]) > 0).map((d) => ({ department: d.code, kind: 'staff_meals', amount: num(f.meals[d.code]) })),
    ...(num(f.invitations) > 0 ? [{ department: f.invDept, kind: 'invitations', amount: num(f.invitations) }] : []),
  ]
  const total = Math.round(lines.reduce((s, l) => s + l.amount, 0) * 100) / 100
  async function save() {
    setBusy(true)
    const { data, error } = await supabase.rpc('post_internal_consumption', { p: { company_id: company.id, date, source_account_no: f.source, lines } })
    setBusy(false); setConfirming(false)
    if (error) return notice.error(error, { company })
    notice.success({ title: t('ht.cons.saved'), lines: [t('ht.cons.savedLine').replace('{n}', data.entry_no).replace('{a}', money(data.total, language))] })
    setF((x) => ({ ...x, meals: {}, invitations: '' }))
    onDone()
  }
  return (
    <section className="tarjeta ancho">
      <h3>{t('ht.cons.title')}</h3>
      <p className="ayuda">{t('ht.cons.help')}</p>
      <div className="fila formulario-almacen">
        <label>{t('ht.col.date')}<input type="date" value={date} onChange={(e) => setF((x) => ({ ...x, date: e.target.value }))} /></label>
        <label>{t('ht.cons.source')}<input inputMode="numeric" value={f.source} onChange={(e) => setF((x) => ({ ...x, source: e.target.value }))} /></label>
      </div>
      <div className="fila formulario-almacen">
        {depts.filter((d) => d.kind !== 'below_gop').map((d) => (
          <label key={d.code}>{t('ht.cons.meals')} · {nameOf(d, language)}
            <input inputMode="decimal" value={f.meals[d.code] ?? ''} onChange={(e) => setF((x) => ({ ...x, meals: { ...x.meals, [d.code]: e.target.value } }))} />
          </label>))}
        <label>{t('ht.cons.invitations')}<input inputMode="decimal" value={f.invitations} onChange={(e) => setF((x) => ({ ...x, invitations: e.target.value }))} /></label>
      </div>
      {total > 0 && <p>{t('ht.cons.preview').replace('{a}', money(total, language)).replace('{s}', f.source)}</p>}
      {!confirming && <button type="button" disabled={!(total > 0) || !/^60/.test(f.source) || busy} onClick={() => setConfirming(true)}>{t('ht.cons.save')}</button>}
      {confirming && <Confirm busy={busy} label={t('ht.cons.save')} onCancel={() => setConfirming(false)} onOk={save}
        text={t('ht.cons.confirm').replace('{a}', money(total, language)).replace('{d}', shortDate(date))} />}
    </section>
  )
}

// Para «Lo que hay detrás» del hotel: de cada 100 € de ingresos de enero del caso, adónde va cada parte
export function HotelBehindBar() {
  const { t } = useI18n()
  const parts = [['staff', 36], ['food', 10], ['dept', 6], ['undistributed', 9], ['gop', 39]]
  const W = 600
  const xs = starts(parts.map(([, v]) => v / 100 * W))
  return (
    <figure className="hotel-cien">
      <svg viewBox={`0 0 ${W} 34`} role="img" aria-label={t('ht.behind.barAria')}>
        {parts.map(([k, v], i) => (
          <g key={k}>
            <rect x={xs[i]} y="2" width={xs[i + 1] - xs[i]} height="30" className={`cien-${k}`} />
            <text x={(xs[i] + xs[i + 1]) / 2} y="22" textAnchor="middle" className="valor-claro">{v}</text>
          </g>))}
      </svg>
      <figcaption className="ayuda">
        <span className="leyenda-segmentos">
          {parts.map(([k, v]) => <span key={k}><i className={`muestra cien-${k}`} /> {t(`ht.behind.bar.${k}`)} {v}</span>)}
        </span>
        {t('ht.behind.barNote')}
      </figcaption>
    </figure>
  )
}
