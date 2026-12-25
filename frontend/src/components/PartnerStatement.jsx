import { useEffect, useState } from 'react'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { monthLabel } from '../costs'
import { useNotice } from '../notice'
import { companyPath, navigate } from '../router'
import { supabase } from '../supabase'
import { canWriteIn, intText, useRpc } from '../retailKit'
import { AGING_BUCKETS } from '../payments'
import { firstDebtor, overdueItems } from '../allotments'
import { Confirm, Figure } from './Retail'
import { Broken } from './Today'
import Link from './Link'
import Loading from './Loading'

// v1.8.0 · «CUENTA DEL CLIENTE» (ADR 0119): qué se le ha facturado, qué ha pagado, qué debe y desde cuándo. Sirve a cualquier empresa.
// Lo calcula SQL (erp.partner_statement, 0144). «Reclamar» solo escribe el texto: el ERP no envía nada.
const today = () => new Date().toISOString().slice(0, 10)

export default function PartnerStatement({ company, readOnly, partner, date: asked }) {
  const { t } = useI18n()
  const [customers, setCustomers] = useState(null)
  const [date, setDate] = useState(/^\d{4}-\d{2}-\d{2}$/.test(asked ?? '') ? asked : today())
  const list = useRpc('aging', { p_company: company.id, p_type: 'sale', p_date: date }, [company.id, date])
  useEffect(() => {
    let alive = true
    supabase.from('business_partners').select('id, name').eq('company_id', company.id).eq('partner_type', 'customer').order('name').then(({ data }) => { if (alive) setCustomers(data ?? []) })
    return () => { alive = false }
  }, [company.id])
  if (list.error) return <Broken title={t('ps.title')} error={list.error} company={company} />
  if (!list.loaded || !customers) return <Loading />
  if (!customers.length) return <section className="tarjeta ancho"><h2>{t('ps.title')}</h2><p>{t('ps.none')}</p><p><Link to={companyPath(company.id, 'partners')}>{t('actionAddPartner')} →</Link></p></section>
  const id = customers.find((c) => c.id === partner)?.id ?? customers.find((c) => c.id === firstDebtor(list.data ?? []))?.id ?? customers[0].id
  const head = (
    <div className="escandallo-cabecera">
      <div><h2>{t('ps.title')}</h2><p className="ayuda">{t('ps.help')}</p></div>
      <div className="fila dia-elegido no-imprimir">
        <label>{t('ht.col.customer')}<select value={id} onChange={(e) => navigate(companyPath(company.id, `statement/${e.target.value}/${date}`))}>{customers.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}</select></label>
        <label>{t('ps.date')}<input type="date" value={date} onChange={(e) => e.target.value && setDate(e.target.value)} /></label>
      </div>
    </div>)
  return <Account key={id} company={company} readOnly={readOnly} id={id} date={date} head={head} />
}

function Account({ company, readOnly, id, date, head }) {
  const { t, language } = useI18n()
  const [round, setRound] = useState(0)
  const [all, setAll] = useState(false)
  const { data, error, loaded } = useRpc('partner_statement', { p_company: company.id, p_partner: id, p_date: date }, [company.id, id, date, round])
  if (error) return <Broken title={t('ps.title')} error={error} company={company} />
  if (!loaded) return <Loading />
  const eur = (v) => `${money(v, language)} €`, late = overdueItems(data.open), c = data.collection, drift = Math.round(100 * (data.account_balance - data.balance)) / 100
  const lines = all ? data.lines : data.lines.slice(-8)
  return (
    <>
      <section className="tarjeta ancho">
        {head}
        <p className="leccion">{t(late.length ? 'ps.sayLate' : Number(data.balance) > 0 ? 'ps.sayFine' : 'ps.sayZero').replace('{p}', data.partner).replace('{d}', shortDate(date)).replace('{b}', eur(data.balance)).replace('{o}', eur(data.overdue))}</p>
        <div className="comercio-cifras">
          <Figure label={t('ps.balance')} value={eur(data.balance)} help={t('ps.balanceHelp')} />
          <Figure label={t('ps.overdue')} value={eur(data.overdue)} help={t(!late.length ? 'ps.overdueNone' : Number(late[0].days_overdue) === 1 ? 'ps.overdueOne' : 'ps.overdueHelp').replace('{n}', late[0]?.days_overdue)} tone={late.length ? 'mal' : ''} />
          {c && <Figure label={t('ps.dso')} value={c.dso == null ? '—' : t('ps.days').replace('{n}', Number(c.dso).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES'))} help={t('ps.dsoHelp').replace('{n}', data.payment_days)} />}
        </div>
        {drift !== 0 && <p className="aviso-suave">{t('ps.drift').replace('{a}', eur(data.account_balance))}</p>}
      </section>
      <section className="tarjeta ancho">
        <h2>{t('ps.aging')}</h2>
        <p className="ayuda">{t('ps.agingHelp')}</p>
        <Aging aging={data.aging} />
        {data.open.length > 0 && <div className="tabla-ancha"><table className="tabla salida-tabla cuenta-facturas">
          <thead><tr><th>{t('ps.col.invoice')}</th><th>{t('ps.col.due')}</th><th className="num no-movil">{t('ps.col.amount')}</th><th className="num no-movil">{t('ps.col.paid')}</th><th className="num">{t('ps.col.pending')}</th></tr></thead>
          <tbody>{data.open.map((i) => (
            <tr key={i.invoice_no}><th scope="row">{i.invoice_no}{Number(i.paid) > 0 && <small> · {t('ps.partial')}</small>}</th>
              <td>{shortDate(i.due_date)}{Number(i.days_overdue) > 0 && <small className="cuenta-tarde"> {t(Number(i.days_overdue) === 1 ? 'ps.lateOne' : 'ps.late').replace('{n}', i.days_overdue)}</small>}</td>
              <td className="num no-movil">{money(i.amount, language)}</td><td className="num no-movil">{Number(i.paid) ? money(i.paid, language) : '—'}</td><td className="num">{money(i.pending, language)}</td></tr>))}</tbody>
        </table></div>}
        {late.length > 0 && <Claim company={company} data={data} items={late} />}
        {canWriteIn(company, readOnly) && data.open.length > 0 && <p className="no-imprimir"><Link to={companyPath(company.id, 'payments')}>{t('ps.goPayments')}</Link></p>}
      </section>
      <section className="tarjeta ancho">
        <h2>{t('ps.lines')}</h2>
        {data.lines.length === 0 ? <p>{t('ps.empty')}</p> : <>
          <div className="tabla-ancha"><table className="tabla salida-tabla cuenta-extracto">
            <thead><tr><th>{t('ht.col.date')}</th><th>{t('ps.col.what')}</th><th className="num no-movil">{t('ps.col.charge')}</th><th className="num no-movil">{t('ps.col.payment')}</th><th className="num solo-movil">{t('ps.col.move')}</th><th className="num">{t('ps.col.balance')}</th></tr></thead>
            <tbody>{lines.map((l, i) => (
              <tr key={`${l.date}-${l.kind}-${l.ref}-${i}`}><td>{shortDate(l.date)}</td><td>{t(`ps.kind.${l.kind}`)} <span className="codigo">{l.ref}</span></td>
                <td className="num no-movil">{Number(l.charge) ? money(l.charge, language) : ''}</td><td className="num no-movil">{Number(l.payment) ? money(l.payment, language) : ''}</td>
                <td className="num solo-movil">{Number(l.charge) ? money(l.charge, language) : `−${money(l.payment, language)}`}</td><td className="num">{money(l.balance, language)}</td></tr>))}</tbody>
          </table></div>
          {data.lines.length > 8 && <div className="fila no-imprimir"><button type="button" className="secundario boton-corto" onClick={() => setAll(!all)}>{t(all ? 'ps.less' : 'ps.all').replace('{n}', data.lines.length)}</button></div>}
        </>}
        <p className="nota-fuente">{t('ps.note')}</p>
      </section>
      {canWriteIn(company, readOnly) && <MonthInvoice company={company} id={id} date={date} onDone={() => setRound((x) => x + 1)} />}
    </>
  )
}

// La antigüedad en una barra: sin vencer y los cuatro tramos de retraso
function Aging({ aging }) {
  const { t, language } = useI18n()
  const rows = AGING_BUCKETS.map((k) => [k, Math.max(0, Number(aging[k]))]), top = rows.reduce((a, r) => a + r[1], 0)
  if (!(top > 0)) return <p>{t('ps.nothing')}</p>
  return (
    <figure className="reservas-lleno">
      <svg viewBox="0 0 100 10" preserveAspectRatio="none" role="img" aria-label={t('ps.agingAria')}>{rows.map(([k, v], i) => <rect key={k} x={100 * rows.slice(0, i).reduce((a, r) => a + r[1], 0) / top} y="0" width={100 * v / top} height="10" className={`tramo-${k}`} />)}</svg>
      <figcaption className="ayuda leyenda-segmentos">{rows.map(([k]) => <span key={k}><i className={`muestra tramo-${k}`} /> {t(`ps.bucket.${k}`)} {money(aging[k], language)} €</span>)}</figcaption>
    </figure>
  )
}

function Claim({ company, data, items }) {
  const { t, language } = useI18n()
  const [open, setOpen] = useState(false)
  const [text, setText] = useState('')
  const [copied, setCopied] = useState(false)
  const eur = (v) => `${money(v, language)} €`
  const write = () => {
    setText([t('ps.claim.hello').replace('{p}', data.partner), t(items.length === 1 ? 'ps.claim.one' : 'ps.claim.many').replace('{d}', shortDate(data.date)),
      items.map((i) => t(Number(i.paid) > 0 ? 'ps.claim.linePartial' : 'ps.claim.line').replace('{n}', i.invoice_no).replace('{f}', shortDate(i.invoice_date)).replace('{v}', shortDate(i.due_date)).replace('{x}', t(Number(i.days_overdue) === 1 ? 'ps.claim.day' : 'ps.claim.days').replace('{n}', i.days_overdue)).replace('{a}', eur(i.amount)).replace('{c}', eur(i.paid)).replace('{q}', eur(i.pending))).join('\n'),
      t('ps.claim.total').replace('{q}', eur(data.overdue)), t('ps.claim.ask'), t('ps.claim.bye').replace('{e}', company.name)].join('\n\n'))
    setCopied(false); setOpen(true)
  }
  if (!open) return <div className="fila no-imprimir"><button type="button" className="boton-corto" onClick={write}>{t('ps.claim.go')}</button></div>
  return (
    <div className="anular cuenta-reclamar no-imprimir">
      <h3>{t('ps.claim.title')}</h3>
      <p className="ayuda">{t('ps.claim.help')}</p>
      <textarea rows={13} aria-label={t('ps.claim.title')} value={text} onChange={(e) => { setText(e.target.value); setCopied(false) }} />
      <div className="fila"><button type="button" className="secundario" onClick={() => setOpen(false)}>{t('close')}</button>
        <button type="button" onClick={() => navigator.clipboard?.writeText(text).then(() => setCopied(true))}>{t(copied ? 'ps.claim.copied' : 'ps.claim.copy')}</button></div>
    </div>
  )
}

// La factura del mes: las noches del mes y las facturas periódicas del cliente que aún no se han emitido
function MonthInvoice({ company, id, date, onDone }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [month, setMonth] = useState(date.slice(0, 7))
  const [round, setRound] = useState(0)
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  const { data: x, error, loaded } = useRpc('monthly_settlement_preview', { p_company: company.id, p_partner: id, p_month: `${month}-01` }, [company.id, id, month, round])
  const eur = (v) => `${money(v, language)} €`, when = monthLabel(Number(month.slice(0, 4)), Number(month.slice(5)), language), n = (v) => intText(v, language)
  async function run() {
    setBusy(true)
    const { data, error: failed } = await supabase.rpc('monthly_settlement', { p_company: company.id, p_partner: id, p_month: `${month}-01` })
    setBusy(false); setConfirming(false)
    if (failed) return notice.error(failed, { company })
    notice.success({ title: t('ps.month.done').replace('{m}', when), lines: data.invoices.map((i) => t('ps.month.doneLine').replace('{n}', i.invoice_no).replace('{a}', eur(i.total)).replace('{d}', shortDate(i.due_date))) })
    setRound((r) => r + 1); onDone()
  }
  return (
    <section className="tarjeta ancho no-imprimir">
      <h2>{t('ps.month.title')}</h2>
      <p className="ayuda">{t('ps.month.help')}</p>
      <div className="fila"><label>{t('ps.month.month')}<input type="month" value={month} onChange={(e) => { if (/^\d{4}-\d{2}$/.test(e.target.value)) { setConfirming(false); setMonth(e.target.value) } }} /></label></div>
      {error && <Broken title={t('ps.month.title')} error={error} company={company} />}
      {loaded && !error && x && <>
        {x.nothing && <p>{t('ps.month.nothing').replace('{m}', when)}{x.issued.length > 0 && ` ${t('ps.month.issued').replace('{l}', x.issued.map((i) => i.invoice_no).join(', '))}`}</p>}
        {!x.nothing && <table className="tabla salida-tabla cupo-tabla"><tbody>
          {Number(x.stays.stays) > 0 && <tr><th scope="row">{t('ps.month.nights').replace('{n}', n(x.stays.nights))}</th><td className="num">{eur(x.stays.base)}</td></tr>}
          {x.recurring.map((r, i) => <tr key={i}><th scope="row">{r.description}</th><td className="num">{eur(r.amount)}</td></tr>)}
          <tr><th scope="row">{t('taxAmount')}</th><td className="num">{eur(x.tax)}</td></tr>
          <tr className="total"><th scope="row">{t('ps.month.total').replace('{d}', shortDate(x.due_date))}</th><td className="num">{eur(x.total)}</td></tr></tbody></table>}
        {Number(x.later.nights) > 0 && <p className="ayuda">{t('ps.month.later').replace('{n}', n(x.later.nights))}</p>}
        {Number(x.stays.off_contract) > 0 && <p className="aviso-suave">{t('ps.month.offContract').replace('{n}', n(x.stays.off_contract))}</p>}
        {!x.nothing && !confirming && <div className="fila"><button type="button" className="boton-corto" onClick={() => setConfirming(true)}>{t('ps.month.go')}</button></div>}
        {confirming && <Confirm busy={busy} label={t('ps.month.go')} text={t('ps.month.confirm').replace('{m}', when).replace('{p}', x.partner).replace('{a}', eur(x.total)).replace('{d}', shortDate(x.date))} onCancel={() => setConfirming(false)} onOk={run} />}
      </>}
    </section>
  )
}
