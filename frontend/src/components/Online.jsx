import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { useNotice } from '../notice'
import { monthLabel } from '../costs'
import { dailyTotal } from '../retail'
import { expectedReturns, gatewayFee, orderSplit, returnGoodsCost, settlementNet } from '../online'
import { canWriteIn, intText, pctText, usePeriod, useRpc } from '../retailKit'
import { Confirm, Failure, Figure, PeriodBar } from './Retail'
import Loading from './Loading'

// v0.94.0 · TIENDA ONLINE (ADR 0105): dos pantallas que sirven a cualquier empresa que cobre a través de otro o que
// acepte devoluciones. «Liquidaciones» (lo que cobró el intermediario, lo que se queda y lo que llega al banco) y
// «Devoluciones» (lo que se espera, lo que vuelve y el ajuste de fin de mes). También, el día de ventas de una tienda
// online para «Caja diaria». Todo se calcula en SQL (0133); la pantalla pregunta, confirma y dibuja.
const num = (v) => Number(String(v ?? '').replace(',', '.'))
const nameOf = (x, language) => (language === 'en' && x?.name_en ? x.name_en : x?.name)
const lastDay = (year, month) => new Date(Date.UTC(year, month, 0)).toISOString().slice(0, 10)
const starts = (widths) => widths.reduce((acc, w) => [...acc, acc[acc.length - 1] + w], [0])

// Guardar con confirmación: lo comparten todos los formularios de este archivo
function useSave(company) {
  const notice = useNotice()
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  async function run(fn, args, done) {
    setBusy(true)
    const { data, error } = await supabase.rpc(fn, args)
    setBusy(false); setConfirming(false)
    if (error) return notice.error(error, { company })
    notice.success(done(data))
  }
  return { confirming, setConfirming, busy, run }
}

function Action({ save, label, text, valid, onOk }) {
  return save.confirming
    ? <Confirm busy={save.busy} label={label} text={text} onCancel={() => save.setConfirming(false)} onOk={onOk} />
    : <button type="button" disabled={!valid || save.busy} onClick={() => save.setConfirming(true)}>{label}</button>
}

// Una barra partida: trozos con su color y la leyenda con los importes
function SplitBar({ parts, total, label, aria }) {
  const { language } = useI18n()
  const W = 600
  const xs = starts(parts.map((p) => (total > 0 ? Math.max(0, p.amount) / total * W : 0)))
  return (
    <figure className="hotel-cien">
      <svg viewBox={`0 0 ${W} 34`} role="img" aria-label={aria}>
        {parts.map((p, i) => <rect key={p.key} x={xs[i]} y="2" width={Math.max(0, xs[i + 1] - xs[i])} height="30" className={`pedido-${p.key}`} />)}
      </svg>
      <figcaption className="ayuda">
        <span className="leyenda-segmentos">
          {parts.map((p) => <span key={p.key}><i className={`muestra pedido-${p.key}`} /> {label(p.key)} {money(p.amount, language)} €</span>)}
        </span>
      </figcaption>
    </figure>
  )
}

// ---------------------------------------------------------------------------------------------------------------------
// LIQUIDACIONES
export function OnlineSettlements({ company, readOnly }) {
  const { t, language } = useI18n()
  const period = usePeriod(company)
  const [reload, setReload] = useState(0)
  const { data, error, loaded } = useRpc('settlements_month', { p_company: company.id, p_year: period.year, p_month: period.month },
    [company.id, period.year, period.month, reload])
  if (error) return <Failure title={t('ol.set.title')} error={error} company={company} />
  if (!loaded || !period.year) return <Loading />
  const m = (v) => money(v, language)
  const when = monthLabel(period.year, period.month, language)
  const tot = data?.totals ?? {}
  const list = data?.settlements ?? []
  const inter = data?.intermediaries ?? []
  const refresh = () => setReload((x) => x + 1)
  const canWrite = canWriteIn(company, readOnly)
  return (
    <>
      <section className="tarjeta ancho">
        <h2>{t('ol.set.title')}</h2>
        <p className="ayuda">{t('ol.set.intro')}</p>
        <PeriodBar period={period} />
        {inter.length === 0 && <p>{t('ol.set.none')}</p>}
        {inter.length > 0 && list.length === 0 && <p>{t('ol.set.empty').replace('{m}', when)}</p>}
        {inter.length > 0 && (
          <div className="comercio-cifras">
            {inter.map((i) => (
              <Figure key={i.code} label={t('ol.set.collected').replace('{n}', i.name)} value={`${m(i.collected)} €`}
                      help={t('ol.set.pending').replace('{a}', m(i.pending))} tone={Number(i.pending) > 0 ? 'mal' : ''} />))}
            {list.length > 0 && <Figure label={t('ol.set.commission')} value={`${m(tot.commission)} €`} help={t('ol.set.commissionHelp')} />}
            {list.length > 0 && <Figure label={t('ol.set.refunds')} value={`${m(tot.refunds)} €`} help={t('ol.set.refundsHelp')} />}
            {list.length > 0 && <Figure label={t('ol.set.net')} value={`${m(tot.net)} €`} help={t('ol.set.netHelp').replace('{n}', tot.count)} />}
          </div>)}
        {list.length > 0 && (
          <>
            <SplitBar total={Number(tot.gross)} aria={t('ol.set.barAria')} label={(k) => t(`ol.set.bar.${k}`)}
              parts={[{ key: 'fees', amount: Number(tot.commission) }, { key: 'returns', amount: Number(tot.refunds) }, { key: 'left', amount: Number(tot.net) }]} />
            <p className="leccion">{t('ol.set.lesson')}</p>
            {list.map((s) => (
              <article key={`${s.code}-${s.date}-${s.entry_no}`} className="hotel-paquete liquidacion">
                <h3>{t('ol.set.of').replace('{n}', s.name).replace('{d}', shortDate(s.date))}</h3>
                <p>{t('ol.set.sum').replace('{g}', m(s.gross)).replace('{c}', m(s.commission)).replace('{r}', m(s.refunds)).replace('{n}', m(s.net))}</p>
                <div className="tabla-ancha">
                  <table className="tabla-costes">
                    <caption>{t('ol.set.entry').replace('{n}', s.entry_no)}</caption>
                    <thead><tr><th>{t('ol.col.account')}</th><th className="num">{t('ol.col.debit')}</th><th className="num">{t('ol.col.credit')}</th></tr></thead>
                    <tbody>{(s.lines ?? []).map((l) => (
                      <tr key={l.account_no}><td><span className="codigo">{l.account_no}</span> {nameOf(l, language)}<br /><small className="ayuda">{l.description}</small></td>
                        <td className="num">{Number(l.debit) ? m(l.debit) : ''}</td><td className="num">{Number(l.credit) ? m(l.credit) : ''}</td></tr>))}</tbody>
                  </table>
                </div>
              </article>))}
          </>)}
        <p className="nota-fuente">{t('ol.set.note')}</p>
      </section>
      {canWrite && inter.length > 0 && <NewSettlement key={`${period.year}-${period.month}-${reload}`} company={company} inter={inter} date={lastDay(period.year, period.month)} onDone={refresh} />}
      {canWrite && <NewIntermediary company={company} onDone={refresh} />}
    </>
  )
}

function NewSettlement({ company, inter, date, onDone }) {
  const { t, language } = useI18n()
  const save = useSave(company)
  const [f, setF] = useState({ code: inter[0].code, date, gross: '', commission: '', refunds: '', net: '', bank: '57200001' })
  const i = inter.find((x) => x.code === f.code) ?? inter[0]
  const set = (k) => (e) => setF((x) => ({ ...x, [k]: e.target.value }))
  const m = (v) => money(v, language)
  const gross = f.gross === '' ? Number(i.pending) : num(f.gross)
  const refunds = f.refunds === '' ? Number(i.pending_refunds) : num(f.refunds)
  const net = settlementNet(gross, f.commission, refunds)
  const matches = f.net !== '' && num(f.net) === net
  const valid = f.date && gross > 0 && f.commission !== '' && num(f.commission) >= 0 && matches && net >= 0 && /^57/.test(f.bank)
  const onOk = () => save.run('post_settlement', { p: { company_id: company.id, intermediary: f.code, date: f.date, gross,
    commission: num(f.commission), refunds, net: num(f.net), bank_account_no: f.bank } }, (r) => {
    onDone()
    return { title: t('ol.set.saved').replace('{n}', i.name), lines: [
      t('ol.set.savedEntry').replace('{e}', r.entry_no).replace('{a}', m(r.net)),
      Number(r.pending) > 0 ? t('ol.set.pending').replace('{a}', m(r.pending)) : t('ol.set.savedAll')] }
  })
  return (
    <section className="tarjeta ancho">
      <h3>{t('ol.set.newTitle')}</h3>
      <p className="ayuda">{t('ol.set.newHelp')}</p>
      <div className="fila formulario-almacen">
        <label>{t('ol.col.intermediary')}<select value={f.code} onChange={set('code')}>{inter.map((x) => <option key={x.code} value={x.code}>{x.name}</option>)}</select></label>
        <label>{t('ol.col.date')}<input type="date" value={f.date} onChange={set('date')} /></label>
        <label>{t('ol.col.gross')}<input inputMode="decimal" value={f.gross} placeholder={m(i.pending)} onChange={set('gross')} /></label>
        <label>{t('ol.col.commission')}<input inputMode="decimal" value={f.commission} onChange={set('commission')} /></label>
        <label>{t('ol.col.refunds')}<input inputMode="decimal" value={f.refunds} placeholder={m(i.pending_refunds)} onChange={set('refunds')} /></label>
        <label>{t('ol.col.net')}<input inputMode="decimal" value={f.net} onChange={set('net')} /></label>
        <label>{t('ol.col.bank')}<input inputMode="numeric" value={f.bank} onChange={set('bank')} /></label>
      </div>
      {gross > 0 && <p>{t('ol.set.sum').replace('{g}', m(gross)).replace('{c}', m(num(f.commission) || 0)).replace('{r}', m(refunds)).replace('{n}', m(net))}</p>}
      {f.net !== '' && !matches && <p className="aviso-suave">{t('ol.set.mismatch').replace('{a}', m(num(f.net) || 0)).replace('{n}', m(net))}</p>}
      <Action save={save} label={t('ol.set.save')} valid={valid} onOk={onOk}
        text={t('ol.set.confirm').replace('{n}', i.name).replace('{d}', shortDate(f.date)).replace('{a}', m(net)).replace('{c}', m(num(f.commission) || 0))} />
    </section>
  )
}

function NewIntermediary({ company, onDone }) {
  const { t } = useI18n()
  const save = useSave(company)
  const [f, setF] = useState({ code: '', name: '', kind: 'marketplace', pct: '' })
  const set = (k) => (e) => setF((x) => ({ ...x, [k]: e.target.value }))
  const valid = /^[0-9A-Za-z]{1,8}$/.test(f.code.trim()) && f.name.trim() && num(f.pct || 0) >= 0 && num(f.pct || 0) < 100
  const onOk = () => save.run('save_intermediary', { p: { company_id: company.id, code: f.code, name: f.name, kind: f.kind, commission_pct: num(f.pct || 0) } }, (r) => {
    setF({ code: '', name: '', kind: 'marketplace', pct: '' }); onDone()
    return { title: t('ol.int.saved').replace('{n}', f.name), lines: [t('ol.int.savedLine').replace('{a}', r.account_no)] }
  })
  return (
    <section className="tarjeta ancho">
      <h3>{t('ol.int.title')}</h3>
      <p className="ayuda">{t('ol.int.help')}</p>
      <div className="fila formulario-almacen">
        <label>{t('ol.col.code')}<input value={f.code} maxLength="8" onChange={set('code')} /></label>
        <label>{t('ol.col.name')}<input value={f.name} onChange={set('name')} /></label>
        <label>{t('ol.col.kind')}<select value={f.kind} onChange={set('kind')}>{['marketplace', 'delivery', 'other'].map((k) => <option key={k} value={k}>{t(`ol.int.kind.${k}`)}</option>)}</select></label>
        <label>{t('ol.col.commissionPct')}<input inputMode="decimal" value={f.pct} onChange={set('pct')} /></label>
      </div>
      <Action save={save} label={t('ol.int.save')} valid={valid} onOk={onOk} text={t('ol.int.confirm').replace('{n}', f.name).replace('{p}', f.pct || 0)} />
    </section>
  )
}

// ---------------------------------------------------------------------------------------------------------------------
// DEVOLUCIONES
export function OnlineReturns({ company, readOnly }) {
  const { t, language } = useI18n()
  const period = usePeriod(company)
  const [reload, setReload] = useState(0)
  const end = useSave(company)
  const { data, error, loaded } = useRpc('returns_month', { p_company: company.id, p_year: period.year, p_month: period.month },
    [company.id, period.year, period.month, reload])
  if (error) return <Failure title={t('ol.ret.title')} error={error} company={company} />
  if (!loaded || !period.year) return <Loading />
  const m = (v) => money(v, language)
  const when = monthLabel(period.year, period.month, language)
  const tot = data?.totals ?? {}
  const channels = data?.channels ?? []
  const returns = data?.returns ?? []
  const families = data?.families ?? []
  const canWrite = canWriteIn(company, readOnly)
  const refresh = () => setReload((x) => x + 1)
  const pending = Number(tot.to_post) !== 0
  const close = () => end.run('returns_month_end', { p_company: company.id, p_year: period.year, p_month: period.month }, (r) => {
    refresh()
    return { title: t('ol.ret.closed').replace('{m}', when), lines: [r.entry_no
      ? t('ol.ret.closedEntry').replace('{e}', r.entry_no).replace('{a}', m(r.adjustment)).replace('{r}', m(r.right_adjustment)) : t('ol.ret.closedNone')] }
  })
  return (
    <>
      <section className="tarjeta ancho">
        <h2>{t('ol.ret.title')}</h2>
        <p className="ayuda">{t('ol.ret.intro')}</p>
        <PeriodBar period={period} />
        {channels.length === 0 && <p>{t('ol.ret.none')}</p>}
        {channels.length > 0 && (
          <>
            <div className="comercio-cifras">
              <Figure label={t('ol.ret.actual')} value={`${m(tot.actual)} €`} help={t('ol.ret.actualHelp').replace('{a}', m(tot.opening))} />
              <Figure label={t('ol.ret.expected')} value={`${m(tot.expected)} €`} help={t('ol.ret.expectedHelp').replace('{s}', m(tot.sales))} />
              <Figure label={t('ol.ret.adjustment')} value={`${m(tot.adjustment)} €`} help={t('ol.ret.adjustmentHelp')} />
              <Figure label={t('ol.ret.right')} value={`${m(tot.right_target)} €`} help={t('ol.ret.rightHelp')} />
            </div>
            <p className="leccion">{t('ol.ret.lesson')}</p>
            <Movement channels={channels} total={tot} caption={t('ol.ret.liabilityTable').replace('{m}', when)}
              rows={[['opening', 'opening', 1], ['used', 'actual', -1], ['adjust', 'adjustment', 1], ['target', 'expected', 1]]} />
            <Movement channels={channels} total={tot} caption={t('ol.ret.rightTable').replace('{m}', when)}
              rows={[['rightOpening', 'right_opening', 1], ['rightUsed', 'right_used', -1], ['adjust', 'right_adjustment', 1], ['target', 'right_target', 1]]} />
            {channels.map((c) => <p key={c.code} className="ayuda">{t('ol.ret.how').replace('{n}', nameOf(c, language)).replace('{p}', pctText(c.return_rate, language))
              .replace('{s}', m(c.sales)).replace('{e}', m(c.expected)).replace('{c}', pctText(c.cost_pct, language)).replace('{v}', pctText(c.resale_pct, language)).replace('{r}', m(c.right_target))}</p>)}
            {pending && <p className="aviso-suave">{t('ol.ret.toPost').replace('{m}', when)}</p>}
            {!pending && data.done && <p>{t('ol.ret.done').replace('{m}', when)}</p>}
            {canWrite && pending && <Action save={end} label={t('ol.ret.close')} valid onOk={close}
              text={t('ol.ret.closeConfirm').replace('{m}', when).replace('{a}', m(tot.adjustment)).replace('{r}', m(tot.right_adjustment))} />}
          </>)}
        {returns.length > 0 && (
          <div className="tabla-ancha">
            <table className="tabla-costes">
              <caption>{t('ol.ret.list').replace('{m}', when)}</caption>
              <thead><tr><th>{t('ol.col.date')}</th><th>{t('ol.col.channel')}</th><th>{t('ol.col.invoice')}</th><th className="num">{t('ol.col.base')}</th><th className="num">{t('ol.col.tax')}</th>
                <th className="num">{t('ol.col.total')}</th><th className="num">{t('ol.col.goods')}</th><th className="num">{t('ol.col.parcels')}</th><th>{t('ol.col.refundedBy')}</th><th className="num">{t('ol.col.entry')}</th></tr></thead>
              <tbody>{returns.map((r) => (
                <tr key={r.invoice_no}><td>{shortDate(r.date)}</td><td>{nameOf(r, language)}</td><td className="codigo">{r.invoice_no}</td><td className="num">{m(r.base)}</td><td className="num">{Number(r.tax) ? m(r.tax) : '—'}</td>
                  <td className="num">{m(r.total)}</td><td className="num">{m(r.goods_cost)}</td><td className="num">{r.parcels ?? '—'}</td><td>{r.refunded_by ?? t('ol.ret.ownBank')}</td><td className="num">{r.entry_no}</td></tr>))}</tbody>
            </table>
          </div>)}
        <p className="nota-fuente">{t('ol.ret.note')}</p>
      </section>
      {canWrite && channels.length > 0 && <NewReturn key={`${period.year}-${period.month}`} company={company} channels={channels} families={families}
        inter={data?.intermediaries ?? []} date={lastDay(period.year, period.month)} onDone={refresh} />}
      {canWrite && families.length > 0 && <Policies company={company} families={families} policies={data?.policies ?? []} year={period.year} month={period.month} onDone={refresh} />}
    </>
  )
}

// Cómo se mueve una cuenta en el mes: lo que había − lo usado + el ajuste = lo que queda
function Movement({ channels, total, caption, rows }) {
  const { t, language } = useI18n()
  const cell = (x, k, sign) => { const v = Number(x[k]) * sign; return v ? money(v, language) : '—' }
  return (
    <div className="tabla-ancha">
      <table className="tabla-costes">
        <caption>{caption}</caption>
        <thead><tr><th /><th className="num">{t('ol.col.total')}</th>{channels.map((c) => <th key={c.code} className="num">{nameOf(c, language)}</th>)}</tr></thead>
        <tbody>{rows.map(([label, k, sign]) => (
          <tr key={label} className={label === 'target' ? 'total' : ''}><td>{t(`ol.ret.row.${label}`)}</td><td className="num">{cell(total, k, sign)}</td>
            {channels.map((c) => <td key={c.code} className="num">{cell(c, k, sign)}</td>)}</tr>))}</tbody>
      </table>
    </div>
  )
}

// El código de exportación de la empresa (mismo impuesto que sus familias) y los tipos, para los formularios
function useRates(families) {
  const [codes, setCodes] = useState([])
  useEffect(() => {
    let alive = true
    supabase.from('tax_codes').select('code, rate_pct, tax_type, rate_category').then(({ data }) => { if (alive) setCodes(data ?? []) })
    return () => { alive = false }
  }, [])
  const own = codes.find((c) => c.code === families[0]?.tax_code)
  return { rates: Object.fromEntries(codes.map((c) => [c.code, Number(c.rate_pct)])),
    exportCode: codes.find((c) => c.rate_category === 'export' && c.tax_type === own?.tax_type)?.code ?? '' }
}

function NewReturn({ company, channels, families, inter, date, onDone }) {
  const { t, language } = useI18n()
  const save = useSave(company)
  const { rates, exportCode } = useRates(families)
  const [f, setF] = useState({ family: channels[0].code, date, taxed: '', exported: '', goods: '', parcels: '', inter: '', bank: '57200001' })
  const set = (k) => (e) => setF((x) => ({ ...x, [k]: e.target.value }))
  const m = (v) => money(v, language)
  const c = channels.find((x) => x.code === f.family) ?? channels[0]
  const code = families.find((x) => x.code === f.family)?.tax_code
  const lines = [{ tax_code: code, base: num(f.taxed) || 0 }, { tax_code: exportCode, base: num(f.exported) || 0 }].filter((l) => l.base > 0 && l.tax_code)
  const calc = dailyTotal(lines, rates)
  const goods = f.goods === '' ? returnGoodsCost(calc.base, c.cost_pct, c.resale_pct) : num(f.goods)
  const valid = f.date && calc.base > 0 && goods >= 0 && goods <= calc.base && (f.inter || /^57/.test(f.bank))
  const who = inter.find((x) => x.code === f.inter)
  const onOk = () => save.run('post_return', { p: { company_id: company.id, family: f.family, date: f.date, lines, goods_cost: f.goods === '' ? null : goods,
    parcels: f.parcels === '' ? null : num(f.parcels), intermediary: f.inter || null, bank_account_no: f.inter ? null : f.bank } }, (r) => {
    setF((x) => ({ ...x, taxed: '', exported: '', goods: '', parcels: '' })); onDone()
    return { title: t('ol.ret.saved').replace('{i}', r.invoice_no), lines: [
      t('ol.ret.savedEntry').replace('{e}', r.entry_no).replace('{a}', m(r.total)),
      Number(r.goods_cost) > 0 ? t('ol.ret.savedGoods').replace('{a}', m(r.goods_cost)) : t('ol.ret.savedNoGoods')] }
  })
  return (
    <section className="tarjeta ancho">
      <h3>{t('ol.ret.newTitle')}</h3>
      <p className="ayuda">{t('ol.ret.newHelp')}</p>
      <div className="fila formulario-almacen">
        <label>{t('ol.col.channel')}<select value={f.family} onChange={set('family')}>{channels.map((x) => <option key={x.code} value={x.code}>{nameOf(x, language)}</option>)}</select></label>
        <label>{t('ol.col.date')}<input type="date" value={f.date} onChange={set('date')} /></label>
        <label>{t('ol.col.taxed')} <small>({code})</small><input inputMode="decimal" value={f.taxed} onChange={set('taxed')} /></label>
        {exportCode && exportCode !== code && <label>{t('ol.col.exported')} <small>({exportCode})</small><input inputMode="decimal" value={f.exported} onChange={set('exported')} /></label>}
        <label>{t('ol.col.goods')}<input inputMode="decimal" value={f.goods} placeholder={m(goods)} onChange={set('goods')} /></label>
        <label>{t('ol.col.parcels')}<input inputMode="numeric" value={f.parcels} onChange={set('parcels')} /></label>
        <label>{t('ol.col.refundedBy')}<select value={f.inter} onChange={set('inter')}><option value="">{t('ol.ret.ownBank')}</option>{inter.map((x) => <option key={x.code} value={x.code}>{x.name}</option>)}</select></label>
        {!f.inter && <label>{t('ol.col.bank')}<input inputMode="numeric" value={f.bank} onChange={set('bank')} /></label>}
      </div>
      {calc.base > 0 && <p>{t('ol.ret.preview').replace('{b}', m(calc.base)).replace('{t}', m(calc.tax)).replace('{a}', m(calc.total)).replace('{g}', m(goods))}</p>}
      <Action save={save} label={t('ol.ret.save')} valid={valid} onOk={onOk}
        text={t(who ? 'ol.ret.confirmOther' : 'ol.ret.confirm').replace('{a}', m(calc.total)).replace('{n}', nameOf(c, language)).replace('{d}', shortDate(f.date)).replace('{w}', who?.name ?? '')} />
    </section>
  )
}

function Policies({ company, families, policies, year, month, onDone }) {
  const { t, language } = useI18n()
  const save = useSave(company)
  const [f, setF] = useState({ family: families[0].code, rate: '', cost: '', resale: '', from: '' })
  const set = (k) => (e) => setF((x) => ({ ...x, [k]: e.target.value }))
  const from = f.from || `${year}-${String(month).padStart(2, '0')}-01`
  const fam = families.find((x) => x.code === f.family) ?? families[0]
  const cost = f.cost === '' ? Number(fam.cost_pct) : num(f.cost)
  const pct = (v) => v >= 0 && v <= 100
  const valid = f.rate !== '' && pct(num(f.rate)) && f.resale !== '' && pct(num(f.resale)) && pct(cost)
  const onOk = () => save.run('save_return_policy', { p: { company_id: company.id, family: f.family, valid_from: from, return_rate: num(f.rate), cost_pct: cost, resale_pct: num(f.resale) } }, () => {
    setF((x) => ({ ...x, rate: '', cost: '', resale: '' })); onDone()
    return { title: t('ol.pol.saved').replace('{n}', nameOf(fam, language)), lines: [t('ol.pol.savedLine')] }
  })
  return (
    <section className="tarjeta ancho">
      <h3>{t('ol.pol.title')}</h3>
      <p className="ayuda">{t('ol.pol.help')}</p>
      {policies.length > 0 && (
        <div className="tabla-ancha">
          <table className="tabla-costes">
            <thead><tr><th>{t('ol.col.channel')}</th><th>{t('ol.col.from')}</th><th className="num">{t('ol.col.rate')}</th><th className="num">{t('ol.col.cost')}</th><th className="num">{t('ol.col.resale')}</th></tr></thead>
            <tbody>{policies.map((p) => (
              <tr key={`${p.family}-${p.valid_from}`}><td>{nameOf(p, language)}</td><td>{shortDate(p.valid_from)}</td><td className="num">{pctText(p.return_rate, language)}</td>
                <td className="num">{pctText(p.cost_pct, language)}</td><td className="num">{pctText(p.resale_pct, language)}</td></tr>))}</tbody>
          </table>
        </div>)}
      <div className="fila formulario-almacen">
        <label>{t('ol.col.channel')}<select value={f.family} onChange={set('family')}>{families.map((x) => <option key={x.code} value={x.code}>{nameOf(x, language)}</option>)}</select></label>
        <label>{t('ol.col.from')}<input type="date" value={from} onChange={set('from')} /></label>
        <label>{t('ol.col.rate')} (%)<input inputMode="decimal" value={f.rate} onChange={set('rate')} /></label>
        <label>{t('ol.col.cost')} (%)<input inputMode="decimal" value={f.cost} placeholder={String(fam.cost_pct ?? '')} onChange={set('cost')} /></label>
        <label>{t('ol.col.resale')} (%)<input inputMode="decimal" value={f.resale} onChange={set('resale')} /></label>
      </div>
      {valid && <p className="ayuda">{t('ol.pol.preview').replace('{e}', money(expectedReturns(1000, f.rate), language)).replace('{r}', money(returnGoodsCost(expectedReturns(1000, f.rate), cost, f.resale), language))}</p>}
      <Action save={save} label={t('ol.pol.save')} valid={valid} onOk={onOk}
        text={t('ol.pol.confirm').replace('{p}', f.rate).replace('{n}', nameOf(fam, language)).replace('{d}', shortDate(from))} />
    </section>
  )
}

// ---------------------------------------------------------------------------------------------------------------------
// EL DÍA DE UNA TIENDA ONLINE, para «Caja diaria»: pedidos, envío, ventas fuera de Canarias, la pasarela y el intermediario
export function NewOnlineDay({ company, families, inter, year, month, onDone }) {
  const { t, language } = useI18n()
  const save = useSave(company)
  const { rates, exportCode } = useRates(families)
  const blank = () => families.map((x) => ({ family: x.code, exported: false, orders: '', base: '', shipping: '' }))
  const [lines, setLines] = useState(blank)
  const [f, setF] = useState({ date: `${year}-${String(month).padStart(2, '0')}-01`, pct: '1.4', fixed: '0.25', operations: '', others: {} })
  const set = (k) => (e) => setF((x) => ({ ...x, [k]: e.target.value }))
  const setLine = (i, k, v) => setLines((ls) => ls.map((l, j) => (j === i ? { ...l, [k]: v } : l)))
  const m = (v) => money(v, language)
  const taxOf = (l) => (l.exported ? exportCode : families.find((x) => x.code === l.family)?.tax_code)
  const used = lines.filter((l) => num(l.base) > 0)
  const calc = dailyTotal(used.map((l) => ({ base: num(l.base) + (num(l.shipping) || 0), tax_code: taxOf(l) })), rates)
  const orders = used.reduce((s, l) => s + (num(l.orders) || 0), 0)
  const others = inter.map((i) => ({ code: i.code, amount: num(f.others[i.code]) || 0 })).filter((x) => x.amount > 0)
  const card = Math.round((calc.total - others.reduce((s, x) => s + x.amount, 0)) * 100) / 100
  const operations = f.operations === '' ? (others.length ? null : orders) : num(f.operations)
  const fee = gatewayFee(card, f.pct, f.fixed, operations ?? 0)
  const valid = f.date && calc.total > 0 && orders > 0 && card >= 0 && operations != null && operations <= orders && fee <= card
  const onOk = () => save.run('post_daily_sales', { p: { company_id: company.id, date: f.date, tickets: orders, card_fee_pct: num(f.pct) || 0, card_fee_fixed: num(f.fixed) || 0,
    card_operations: operations, cash: 0, cash_counted: 0, card, intermediaries: others,
    lines: used.map((l) => ({ family: l.family, tax_code: taxOf(l), base: num(l.base), shipping: num(l.shipping) || 0, orders: num(l.orders) || 0 })) } }, (r) => {
    setLines(blank()); setF((x) => ({ ...x, operations: '', others: {} })); onDone()
    return { title: t('ol.day.posted').replace('{d}', shortDate(f.date)), lines: [t('rt.cash.postedEntry').replace('{n}', r.entry_no).replace('{a}', m(r.total))] }
  })
  return (
    <section className="tarjeta ancho">
      <h3>{t('ol.day.title')}</h3>
      <p className="ayuda">{t('ol.day.help')}</p>
      <div className="fila formulario-almacen">
        <label>{t('ol.col.date')}<input type="date" value={f.date} onChange={set('date')} /></label>
      </div>
      {lines.map((l, i) => (
        <div key={i} className="fila formulario-almacen">
          <label>{t('ol.col.channel')}<select value={l.family} onChange={(e) => setLine(i, 'family', e.target.value)}>{families.map((x) => <option key={x.code} value={x.code}>{nameOf(x, language)}</option>)}</select></label>
          <label>{t('ol.col.dest')}<select value={l.exported ? 'out' : 'in'} onChange={(e) => setLine(i, 'exported', e.target.value === 'out')}>
            <option value="in">{t('ol.day.inside')}</option>{exportCode && <option value="out">{t('ol.day.outside')}</option>}</select></label>
          <label>{t('ol.col.orders')}<input inputMode="numeric" value={l.orders} onChange={(e) => setLine(i, 'orders', e.target.value)} /></label>
          <label>{t('ol.col.product')}<input inputMode="decimal" value={l.base} onChange={(e) => setLine(i, 'base', e.target.value)} /></label>
          <label>{t('ol.col.shipping')}<input inputMode="decimal" value={l.shipping} onChange={(e) => setLine(i, 'shipping', e.target.value)} /></label>
        </div>))}
      <p><button type="button" className="secundario" onClick={() => setLines((ls) => [...ls, { family: families[0].code, exported: true, orders: '', base: '', shipping: '' }])}>{t('ol.day.addLine')}</button></p>
      <p>{t('rt.cash.totalLine').replace('{b}', m(calc.base)).replace('{t}', m(calc.tax)).replace('{a}', m(calc.total))}</p>
      <div className="fila formulario-almacen">
        {inter.map((i) => <label key={i.code}>{t('ol.day.collectedBy').replace('{n}', i.name)}<input inputMode="decimal" value={f.others[i.code] ?? ''}
          onChange={(e) => setF((x) => ({ ...x, others: { ...x.others, [i.code]: e.target.value } }))} /></label>)}
        <label>{t('ol.day.gateway')}<input value={m(card)} readOnly /></label>
        <label>{t('ol.day.operations')}<input inputMode="numeric" value={f.operations} placeholder={operations == null ? '' : String(operations)} onChange={set('operations')} /></label>
        <label>{t('rt.col.feePct')}<input inputMode="decimal" value={f.pct} onChange={set('pct')} /></label>
        <label>{t('ol.day.fixed')}<input inputMode="decimal" value={f.fixed} onChange={set('fixed')} /></label>
      </div>
      {calc.total > 0 && <p className="ayuda">{t('ol.day.preview').replace('{n}', m(card - fee)).replace('{f}', m(fee)).replace('{o}', m(calc.total - card))}</p>}
      <Action save={save} label={t('ol.day.post')} valid={valid} onOk={onOk}
        text={t('ol.day.confirm').replace('{d}', shortDate(f.date)).replace('{a}', m(calc.total)).replace('{n}', orders)} />
    </section>
  )
}

// ---------------------------------------------------------------------------------------------------------------------
// FICHA: lo que deja un pedido en cada canal
export function ChannelCards({ channels }) {
  const { t, language } = useI18n()
  const max = Math.max(0.01, ...channels.map((c) => Math.abs(Number(c.per_order ?? 0))))
  const W = 420; const row = 34; const left = 110
  return (
    <figure className="comercio-barras">
      <svg viewBox={`0 0 ${W} ${channels.length * row + 6}`} role="img" aria-label={t('ol.sheet.chart')}>
        {channels.map((c, i) => (
          <g key={c.code}>
            <text x={left - 8} y={i * row + 21} textAnchor="end" className="etiqueta">{nameOf(c, language)}</text>
            <rect x={left} y={i * row + 8} width={Math.max(1, Math.abs(Number(c.per_order ?? 0)) / max * (W - left - 80))} height="18" rx="3" className={Number(c.per_order) < 0 ? 'barra-mal' : 'barra-real'} />
            <text x={left + Math.max(1, Math.abs(Number(c.per_order ?? 0)) / max * (W - left - 80)) + 6} y={i * row + 21} className="valor">{c.per_order == null ? '—' : `${money(c.per_order, language)} €`}</text>
          </g>))}
      </svg>
      <figcaption className="ayuda">{t('ol.sheet.chart')}. {channels.map((c) => t('ol.sheet.channel').replace('{n}', nameOf(c, language))
        .replace('{c}', money(c.contribution, language)).replace('{o}', intText(c.orders, language))).join(' ')}</figcaption>
    </figure>
  )
}

// Para «Lo que hay detrás»: adónde va lo que paga el cliente en un pedido medio de enero del caso, por canal
const JANUARY = {
  web: { orders: 2000, revenue: 88400, parts: [{ key: 'returns', amount: 7000 }, { key: 'goods', amount: 29900 }, { key: 'delivery', amount: 18450 }, { key: 'fees', amount: 1761.12 }, { key: 'ads', amount: 9000 }] },
  marketplace: { orders: 1000, revenue: 40000, parts: [{ key: 'returns', amount: 5200 }, { key: 'goods', amount: 14440 }, { key: 'delivery', amount: 10100 }, { key: 'fees', amount: 6000 }] },
}
export function OnlineBehindBars() {
  const { t, language } = useI18n()
  return Object.entries(JANUARY).map(([k, v]) => {
    const o = orderSplit(v.revenue, v.parts, v.orders)
    return (
      <div key={k}>
        <h3>{t(`ol.behind.${k}`).replace('{a}', money(o.price, language))}</h3>
        <SplitBar parts={o.parts} total={o.price} aria={t(`ol.behind.${k}`).replace('{a}', money(o.price, language))} label={(x) => t(`ol.behind.bar.${x}`)} />
      </div>)
  })
}
