import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money, shortDate, taxLabel } from '../format'
import { useNotice } from '../notice'
import { monthLabel } from '../costs'
import { monthNames } from '../reportPeriod'
import { certification, revision } from '../contracts'
import { canWriteIn, pctText, usePeriod, useRpc } from '../retailKit'
import { Confirm, Failure, Figure, PeriodBar } from './Retail'
import Loading from './Loading'

// v0.95.0 · CONTRATOS LARGOS Y RETENCIONES DE GARANTÍA (ADR 0106): dos pantallas para cualquier empresa que trabaje con
// contratos que duran meses (una obra, una instalación, un proyecto). «Contratos»: el avance, el saldo con el cliente y las
// revisiones del coste. «Retenciones»: lo que se queda el cliente (o se queda la empresa de sus proveedores) hasta que acaba
// la garantía. Todo se calcula en SQL (0134); la pantalla pregunta, confirma y dibuja.
const num = (v) => Number(String(v ?? '').replace(',', '.'))
const nameOf = (x, language) => (language === 'en' && x?.name_en ? x.name_en : x?.name)
const lastDay = (year, month) => new Date(Date.UTC(year, month, 0)).toISOString().slice(0, 10)
const COSTS = ['601', '602', '607', '621', '624', '629', '640', '642']   // clases de coste que puede llevar un contrato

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

function Action({ save, label, text, valid, onOk, secondary }) {
  return save.confirming
    ? <Confirm busy={save.busy} label={label} text={text} onCancel={() => save.setConfirming(false)} onOk={onOk} />
    : <button type="button" className={secondary ? 'secundario' : ''} disabled={!valid || save.busy} onClick={() => save.setConfirming(true)}>{label}</button>
}

// ---------------------------------------------------------------------------------------------------------------------
// CONTRATOS
export function Contracts({ company, readOnly }) {
  const { t, language } = useI18n()
  const period = usePeriod(company)
  const [reload, setReload] = useState(0)
  const [code, setCode] = useState(null)
  const [opened, setOpened] = useState(false)
  const end = useSave(company)
  const { data, error, loaded } = useRpc('contracts_month', { p_company: company.id, p_year: period.year, p_month: period.month },
    [company.id, period.year, period.month, reload])
  // la pantalla se abre en el último mes calculado (y no en enero, cuando quizá no había contratos)
  if (!opened && loaded && period.year && data) {
    setOpened(true)
    if (data.last && data.last.year === period.year) period.setMonth(data.last.month)
  }
  if (error) return <Failure title={t('ctr.title')} error={error} company={company} />
  if (!loaded || !period.year) return <Loading />
  const m = (v) => money(v, language)
  const when = monthLabel(period.year, period.month, language)
  const When = when.charAt(0).toUpperCase() + when.slice(1)
  const list = data?.contracts ?? []
  const tot = data?.totals ?? {}
  const c = list.find((x) => x.code === code) ?? list[0]
  const canWrite = canWriteIn(company, readOnly)
  const refresh = () => setReload((x) => x + 1)
  const pending = !tot.later && (!tot.done || Number(tot.to_post) !== 0) && list.some((x) => x.status === 'open')
  const calc = () => end.run('contract_month_end', { p_company: company.id, p_year: period.year, p_month: period.month }, (r) => {
    refresh()
    return { title: t('ctr.end.saved').replace('{m}', When), lines: [t('ctr.end.savedIncome').replace('{a}', m(r.income)),
      Number(r.provision_move) !== 0 ? t(Number(r.provision_move) > 0 ? 'ctr.end.savedProvision' : 'ctr.end.savedRelease').replace('{a}', m(Math.abs(r.provision_move))) : null,
      r.entries.length ? t('ctr.end.savedEntries').replace('{e}', r.entries.join(', ')) : t('ctr.end.savedNone')].filter(Boolean) }
  })
  return (
    <>
      <section className="tarjeta ancho">
        <h2>{t('ctr.title')}</h2>
        <p className="ayuda">{t('ctr.intro')}</p>
        <PeriodBar period={period} />
        {list.length === 0 && <p>{t(data?.any ? 'ctr.emptyMonth' : 'ctr.none').replace('{m}', when)}</p>}
        {list.length > 1 && (
          <div className="pestanas no-imprimir" role="tablist">
            {list.map((x) => (
              <button key={x.code} type="button" role="tab" aria-selected={x.code === c.code} className={x.code === c.code ? 'activa' : ''} onClick={() => setCode(x.code)}>
                {nameOf(x, language)}
              </button>))}
          </div>)}
        {c && <ContractSheet key={c.code} c={c} when={when} year={period.year} month={period.month} />}
        {list.length > 0 && pending && <p className="aviso-suave">{t('ctr.end.toPost').replace('{m}', when)}</p>}
        {list.length > 0 && !pending && tot.done && <p>{t('ctr.end.done').replace('{m}', When)}</p>}
        {list.length > 0 && canWrite && pending && <Action save={end} label={t('ctr.end.run').replace('{m}', when)} valid={!list.some((x) => x.over)} onOk={calc}
          text={t('ctr.end.confirm').replace('{m}', when).replace('{n}', list.filter((x) => x.status === 'open').length).replace('{a}', m(tot.income_month))} />}
        <p className="nota-fuente">{t('ctr.note')}</p>
      </section>
      {canWrite && c && c.status === 'open' && <Certify key={`c-${c.code}-${period.month}-${reload}`} company={company} c={c} date={lastDay(period.year, period.month)} onDone={refresh} />}
      {canWrite && c && c.status === 'open' && <Revise key={`r-${c.code}-${period.month}-${reload}`} company={company} c={c} year={period.year} month={period.month} onDone={refresh} />}
      {canWrite && c && c.status === 'open' && Number(c.backlog) === 0 && Number(c.balance) === 0 && c.done
        && <Close key={`x-${c.code}`} company={company} c={c} date={lastDay(period.year, period.month)} onDone={refresh} />}
      {canWrite && <NewContract company={company} year={period.year} onDone={refresh} />}
    </>
  )
}

// La hoja de un contrato: avance, saldo con el cliente, pérdida prevista y la historia mes a mes
function ContractSheet({ c, when, year, month }) {
  const { t, language } = useI18n()
  const m = (v) => money(v, language)
  const names = monthNames(language)
  const balance = Number(c.balance)
  const loss = c.expected_margin != null && Number(c.expected_margin) < 0
  const revised = (c.revisions ?? []).length > 1
  const months = (c.months ?? []).filter((x) => x.year === year && x.month <= month)
  const inResults = Number(c.cost) - Number(c.income)
  const hours = c.measure === 'hours'   // v0.96.0 · el avance se mide en horas: sin margen en euros (lo da «Rentabilidad por cliente»)
  const spent = (v) => (hours ? t('ctr.hours').replace('{h}', m(v).replace(/[.,]00$/, '')) : `${m(v)} €`)
  return (
    <>
      <p>{t('ctr.sheet.line').replace('{c}', c.customer).replace('{p}', m(c.price)).replace('{a}', shortDate(c.start_date)).replace('{b}', shortDate(c.end_date))}
        {c.status === 'closed' && <span className="insignia">{t('ctr.closedOn').replace('{d}', shortDate(c.closed_on))}</span>}</p>
      <ProgressBar pct={Number(c.progress)} label={t(hours ? 'ctr.sheet.progressHours' : 'ctr.sheet.progress').replace('{p}', pctText(c.progress, language)).replace('{c}', hours ? spent(c.cost) : m(c.cost)).replace('{e}', hours ? spent(c.estimated) : m(c.estimated))} />
      {c.over && <p className="aviso-suave">{t(hours ? 'ctr.sheet.overHours' : 'ctr.sheet.over')}</p>}
      <div className="comercio-cifras">
        <Figure label={t('ctr.fig.incomeMonth').replace('{m}', when)} value={`${m(c.income_month)} €`} help={t('ctr.fig.incomeMonthHelp').replace('{a}', m(c.income))} />
        <Figure label={t(balance >= 0 ? 'ctr.fig.toCertify' : 'ctr.fig.over')} value={`${m(Math.abs(balance))} €`} help={t(balance >= 0 ? 'ctr.fig.toCertifyHelp' : 'ctr.fig.overHelp')} tone={balance < 0 ? 'mal' : ''} />
        {!hours && <Figure label={t('ctr.fig.margin')} value={`${m(c.expected_margin)} €`} help={t('ctr.fig.marginHelp').replace('{p}', pctText(c.expected_margin_pct, language))} tone={loss ? 'mal' : ''} />}
        {!hours && <Figure label={t('ctr.fig.actual')} value={`${m(c.actual_margin)} €`} help={t('ctr.fig.actualHelp')} tone={Number(c.actual_margin) < 0 ? 'mal' : ''} />}
        <Figure label={t(hours ? 'ctr.fig.toFinishHours' : 'ctr.fig.toFinish')} value={spent(c.cost_to_finish)} help={t('ctr.fig.toFinishHelp').replace('{a}', m(c.backlog))} />
        {Number(c.retention_pct) > 0 && <Figure label={t('ctr.fig.retained')} value={`${m(c.retained)} €`} help={t('ctr.fig.retainedHelp').replace('{p}', pctText(c.retention_pct, language))} />}
      </div>
      {revised && (
        <div className="tabla-ancha">
          <table className="tabla-costes contrato-revisiones">
            <caption>{t('ctr.rev.table')}</caption>
            <thead><tr><th>{t('ctr.col.from')}</th><th className="num">{t('ctr.col.price')}</th><th className="num">{t(hours ? 'ctr.col.estimatedHours' : 'ctr.col.estimated')}</th>{!hours && <th className="num">{t('ctr.col.margin')}</th>}</tr></thead>
            <tbody>{c.revisions.map((r, i) => (
              <tr key={r.date}><td>{shortDate(r.date)}{i === 0 && <span className="insignia">{t('ctr.rev.first')}</span>}</td><td className="num">{m(c.price)}</td><td className="num">{m(r.cost)}</td>
                {!hours && <td className={`num ${Number(r.margin) < 0 ? 'desfavorable' : ''}`}>{m(r.margin)}</td>}</tr>))}</tbody>
          </table>
        </div>)}
      {loss && (
        <div className="contrato-perdida">
          <h3>{t('ctr.loss.title')}</h3>
          <dl className="cuenta-vertical">
            <div><dt>{t('ctr.loss.total')}</dt><dd>{m(-Number(c.expected_margin))} €</dd></div>
            <div><dt>{t('ctr.loss.inResults')}</dt><dd>− {m(inResults)} €</dd></div>
            <div className="total"><dt>{t('ctr.loss.provision').replace('{m}', when)}</dt><dd>{m(c.provision)} €</dd></div>
          </dl>
          <p>{t(Number(c.provision_move) > 0 ? 'ctr.loss.up' : Number(c.provision_move) < 0 ? 'ctr.loss.down' : 'ctr.loss.same').replace('{a}', m(Math.abs(Number(c.provision_move))))}</p>
          <p className="leccion">{t('ctr.loss.lesson')}</p>
        </div>)}
      {months.length > 0 && (
        <>
          <h3>{t('ctr.bal.title')}</h3>
          <BalanceChart months={months} names={names} />
          <p className="leccion">{t('ctr.bal.lesson')}</p>
          <div className="tabla-ancha">
            <table className="tabla-costes">
              <caption>{t('ctr.bal.table')}</caption>
              <thead><tr><th>{t('ctr.col.month')}</th><th className="num">{t(hours ? 'ctr.col.costHours' : 'ctr.col.cost')}</th><th className="num">{t('ctr.col.incomeMonth')}</th><th className="num">{t('ctr.col.income')}</th>
                <th className="num">{t('ctr.col.certified')}</th><th className="num">{t('ctr.col.balance')}</th>{revised && <th className="num">{t('ctr.col.provision')}</th>}</tr></thead>
              <tbody>{months.map((x) => (
                <tr key={x.month}><td>{names[x.month - 1]}</td><td className="num">{m(x.cost)}</td><td className="num">{m(x.income_month)}</td><td className="num">{m(x.income)}</td><td className="num">{m(x.certified)}</td>
                  <td className={`num ${Number(x.balance) < 0 ? 'desfavorable' : 'favorable'}`}>{m(x.balance)}</td>{revised && <td className="num">{Number(x.provision) ? m(x.provision) : '—'}</td>}</tr>))}</tbody>
            </table>
          </div>
        </>)}
      {(c.accounts ?? []).length > 0 && <p className="ayuda">{t('ctr.sheet.accounts').replace('{a}', c.accounts.join('; '))}</p>}
    </>
  )
}

function ProgressBar({ pct, label }) {
  return (
    <figure className="contrato-avance">
      <div className="pista" role="img" aria-label={label}><div className="hecho" style={{ width: `${Math.min(100, Math.max(0, pct || 0))}%` }} /></div>
      <figcaption>{label}</figcaption>
    </figure>
  )
}

// El saldo con el cliente, mes a mes: hacia arriba, obra hecha y sin certificar; hacia abajo, certificado de más
function BalanceChart({ months, names }) {
  const { t, language } = useI18n()
  const W = 640; const H = 254; const mid = 124; const reach = 84
  const max = Math.max(1, ...months.map((x) => Math.abs(Number(x.balance))))
  const step = W / Math.max(months.length, 6); const w = Math.min(46, step * 0.6)
  const short = (v) => Math.round(Math.abs(v)).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { useGrouping: 'always' })
  return (
    <figure className="contrato-saldo">
      <svg viewBox={`0 0 ${W} ${H}`} role="img" aria-label={t('ctr.bal.aria')}>
        {months.map((x, i) => {
          const v = Number(x.balance); const h = Math.abs(v) / max * reach; const cx = step * i + step / 2; const up = v >= 0
          return (
            <g key={x.month}>
              <title>{`${names[x.month - 1]}: ${money(x.balance, language)} €`}</title>
              {h > 0 && <rect x={cx - w / 2} y={up ? mid - h : mid} width={w} height={h} rx="3" className={up ? 'pendiente' : 'de-mas'} />}
              <text x={cx} y={up ? mid - h - 8 : mid + h + 18} textAnchor="middle" className="valor">{short(v)}</text>
              <text x={cx} y={H - 4} textAnchor="middle" className="etiqueta">{names[x.month - 1].slice(0, 3)}</text>
            </g>)
        })}
        <line x1="0" x2={W} y1={mid} y2={mid} className="eje" />
      </svg>
      <figcaption className="ayuda"><span className="leyenda-segmentos">
        <span><i className="muestra saldo-pendiente" /> {t('ctr.bal.up')}</span><span><i className="muestra saldo-de-mas" /> {t('ctr.bal.down')}</span></span></figcaption>
    </figure>
  )
}

// Certificar: la factura del mes, con su impuesto y su retención
function Certify({ company, c, date, onDone }) {
  const { t, language } = useI18n()
  const save = useSave(company)
  const [rate, setRate] = useState(null)
  const [f, setF] = useState({ date, amount: c.certification_amount ?? '' })
  useEffect(() => {
    let alive = true
    supabase.from('tax_codes').select('rate_pct, rate_category').eq('code', c.tax_code).maybeSingle().then(({ data }) => { if (alive) setRate(data) })
    return () => { alive = false }
  }, [c.tax_code])
  const m = (v) => money(v, language)
  const x = certification(f.amount, rate?.rate_pct, c.retention_pct)
  const left = Number(c.price) - Number(c.certified)
  const valid = f.date && x.base > 0 && rate
  const reverse = rate?.rate_category === 'reverse_charge_sale'
  const onOk = () => save.run('contract_certify', { p: { contract_id: c.id, date: f.date, amount: x.base } }, (r) => {
    onDone()
    return { title: t('ctr.cert.saved').replace('{i}', r.invoice_no), lines: [t('ctr.cert.savedLine').replace('{e}', r.entry_no).replace('{a}', m(r.to_collect)).replace('{r}', m(r.retention)), t('ctr.cert.savedNext')] }
  })
  return (
    <section className="tarjeta ancho">
      <h3>{t('ctr.cert.title').replace('{n}', nameOf(c, language))}</h3>
      <p className="ayuda">{t('ctr.cert.help').replace('{a}', m(left))}</p>
      <div className="fila formulario-almacen">
        <label>{t('ctr.col.date')}<input type="date" value={f.date} onChange={(e) => setF((y) => ({ ...y, date: e.target.value }))} /></label>
        <label>{t('ctr.col.amount')}<input inputMode="decimal" value={f.amount} onChange={(e) => setF((y) => ({ ...y, amount: e.target.value }))} /></label>
      </div>
      {x.base > 0 && rate && <p>{t(reverse ? 'ctr.cert.previewReverse' : 'ctr.cert.preview').replace('{b}', m(x.base)).replace('{t}', m(x.tax)).replace('{r}', m(x.retention)).replace('{a}', m(x.toCollect))}</p>}
      <Action save={save} label={t('ctr.cert.save')} valid={valid} onOk={onOk}
        text={t('ctr.cert.confirm').replace('{n}', nameOf(c, language)).replace('{b}', m(x.base)).replace('{d}', shortDate(f.date)).replace('{r}', m(x.retention))} />
    </section>
  )
}

// Revisar el coste previsto: qué pasa con el margen antes de guardarlo
function Revise({ company, c, year, month, onDone }) {
  const { t, language } = useI18n()
  const save = useSave(company)
  // si el mes de la pantalla ya está calculado, la revisión va al siguiente
  const [f, setF] = useState({ date: c.done ? new Date(Date.UTC(year, month, 1)).toISOString().slice(0, 10) : lastDay(year, month), cost: '' })
  const m = (v) => money(v, language)
  const hours = c.measure === 'hours'
  const r = revision(c.price, c.cost, f.cost)
  const valid = f.date && num(f.cost) > 0 && num(f.cost) !== Number(c.estimated)
  const onOk = () => save.run('contract_revise', { p_contract: c.id, p_cost: num(f.cost), p_date: f.date }, (d) => {
    onDone()
    return { title: t('ctr.rev.saved').replace('{n}', nameOf(c, language)), lines: [t(hours ? 'ctr.rev.savedHours' : 'ctr.rev.savedLine').replace('{a}', m(d.before)).replace('{b}', m(d.after)),
      Number(d.loss) > 0 ? t('ctr.rev.savedLoss').replace('{a}', m(d.loss)) : t('ctr.rev.savedNext')] }
  })
  return (
    <section className="tarjeta ancho">
      <h3>{t(hours ? 'ctr.rev.titleHours' : 'ctr.rev.title')}</h3>
      <p className="ayuda">{t(hours ? 'ctr.rev.helpHours' : 'ctr.rev.help')}</p>
      <div className="fila formulario-almacen">
        <label>{t('ctr.col.from')}<input type="date" value={f.date} onChange={(e) => setF((y) => ({ ...y, date: e.target.value }))} /></label>
        <label>{t(hours ? 'ctr.rev.hours' : 'ctr.rev.cost')}<input inputMode="decimal" value={f.cost} placeholder={m(c.estimated)} onChange={(e) => setF((y) => ({ ...y, cost: e.target.value }))} /></label>
      </div>
      {valid && !hours && <p className={r.margin < 0 ? 'aviso-suave' : ''}>{t(r.margin < 0 ? 'ctr.rev.previewLoss' : 'ctr.rev.preview').replace('{a}', m(Math.abs(r.margin))).replace('{p}', m(r.provision))}</p>}
      <Action save={save} label={t('ctr.rev.save')} valid={valid} onOk={onOk}
        text={t(hours ? 'ctr.rev.confirmHours' : 'ctr.rev.confirm').replace('{n}', nameOf(c, language)).replace('{a}', m(c.estimated)).replace('{b}', m(num(f.cost) || 0)).replace('{d}', shortDate(f.date))} />
    </section>
  )
}

function Close({ company, c, date, onDone }) {
  const { t, language } = useI18n()
  const save = useSave(company)
  const onOk = () => save.run('contract_close', { p_contract: c.id, p_date: date }, () => {
    onDone()
    return { title: t('ctr.close.saved').replace('{n}', nameOf(c, language)), lines: [t('ctr.close.savedLine')] }
  })
  return (
    <section className="tarjeta ancho">
      <h3>{t('ctr.close.title')}</h3>
      <p className="ayuda">{t('ctr.close.help')}</p>
      <Action save={save} label={t('ctr.close.save')} valid onOk={onOk} text={t('ctr.close.confirm').replace('{n}', nameOf(c, language)).replace('{d}', shortDate(date))} />
    </section>
  )
}

function NewContract({ company, year, onDone }) {
  const { t, language } = useI18n()
  const save = useSave(company)
  const empty = { code: '', name: '', partner: '', price: '', cost: '', start: `${year}-01-01`, end: `${year}-12-31`, tax: '', retention: '', warranty: '12', monthly: '', costs: ['601', '607'],
    measure: 'cost', promoter: '', building: '' }
  const [f, setF] = useState(empty)
  const [partners, setPartners] = useState([])
  const [taxes, setTaxes] = useState([])
  useEffect(() => {
    let alive = true
    const type = company.tax_territory === 'canary_islands' ? 'IGIC' : 'VAT'
    Promise.all([
      supabase.from('v_partners').select('id, name, partner_type, account_no, blocked').eq('company_id', company.id).in('partner_type', ['customer', 'debtor']).order('name'),
      supabase.from('v_tax_setup').select('tax_code').eq('company_id', company.id).eq('blocked', false),
      supabase.from('tax_codes').select('code, tax_type, rate_pct, rate_category, exemption_key').eq('tax_type', type).order('rate_pct', { ascending: false }),
    ]).then(([p, s, x]) => {
      if (!alive) return
      const own = new Set((s.data ?? []).map((r) => r.tax_code))
      setPartners((p.data ?? []).filter((r) => !r.blocked))
      // la venta con inversión del sujeto pasivo no se elige: sale de las dos preguntas (v0.96.0, AF-142)
      setTaxes((x.data ?? []).filter((r) => own.has(r.code) && !['reverse_charge', 'reverse_charge_sale', 'intra_eu_acquisition', 'export', 'intra_eu'].includes(r.rate_category)))
    })
    return () => { alive = false }
  }, [company.id, company.tax_territory])
  const m = (v) => money(v, language)
  const set = (k) => (e) => setF((x) => ({ ...x, [k]: e.target.value }))
  const toggle = (k) => setF((x) => ({ ...x, costs: x.costs.includes(k) ? x.costs.filter((y) => y !== k) : [...x.costs, k] }))
  const canary = company.tax_territory === 'canary_islands'
  const hours = f.measure === 'hours'
  const reverse = canary && f.promoter === 'yes' && f.building === 'yes'
  const valid = /^[0-9A-Za-z]{1,8}$/.test(f.code.trim()) && f.name.trim() && f.partner && num(f.price) > 0 && num(f.cost) > 0 && f.start && f.end >= f.start && (f.tax || reverse)
    && (!canary || (f.promoter && f.building))
    && num(f.retention || 0) >= 0 && num(f.retention || 0) < 100 && num(f.warranty) >= 0
  const margin = num(f.price) - num(f.cost)
  const onOk = () => save.run('save_contract', { p: { company_id: company.id, code: f.code, name: f.name, partner_id: f.partner, price: num(f.price), measure: f.measure, [hours ? 'estimated_hours' : 'estimated_cost']: num(f.cost), start_date: f.start,
    end_date: f.end, tax_code: reverse ? null : f.tax, customer_promoter: f.promoter === 'yes', building_work: f.building === 'yes', retention_pct: num(f.retention || 0), warranty_months: num(f.warranty), certification_amount: f.monthly === '' ? null : num(f.monthly), cost_accounts: hours ? [] : f.costs } }, () => {
    setF(empty); onDone()
    return { title: t('ctr.new.saved').replace('{n}', f.name), lines: [t(hours ? 'ctr.new.savedHours' : 'ctr.new.savedLine'), t('ctr.new.savedNext')] }
  })
  return (
    <section className="tarjeta ancho">
      <h3>{t('ctr.new.title')}</h3>
      <p className="ayuda">{t('ctr.new.help')}</p>
      <div className="fila formulario-almacen">
        <label>{t('ctr.col.code')}<input value={f.code} maxLength="8" onChange={set('code')} /></label>
        <label>{t('ctr.col.name')}<input value={f.name} onChange={set('name')} /></label>
        <label>{t('ctr.col.customer')}<select value={f.partner} onChange={set('partner')}><option value="">—</option>{partners.map((x) => <option key={x.id} value={x.id}>{x.account_no} · {x.name}</option>)}</select></label>
        <label>{t('ctr.col.price')}<input inputMode="decimal" value={f.price} onChange={set('price')} /></label>
        <label>{t('ctr.new.measure')}<select value={f.measure} onChange={set('measure')}><option value="cost">{t('ctr.new.byCost')}</option><option value="hours">{t('ctr.new.byHours')}</option></select></label>
        <label>{t(hours ? 'ctr.col.estimatedHours' : 'ctr.col.estimated')}<input inputMode="decimal" value={f.cost} onChange={set('cost')} /></label>
        <label>{t('ctr.col.start')}<input type="date" value={f.start} onChange={set('start')} /></label>
        <label>{t('ctr.col.end')}<input type="date" value={f.end} onChange={set('end')} /></label>
        {!reverse && <label>{t('ctr.col.tax')}<select value={f.tax} onChange={set('tax')}><option value="">—</option>{taxes.map((x) => <option key={x.code} value={x.code}>{taxLabel(x, t, language)}</option>)}</select></label>}
        <label>{t('ctr.col.retention')}<input inputMode="decimal" value={f.retention} placeholder="0" onChange={set('retention')} /></label>
        <label>{t('ctr.col.warranty')}<input inputMode="numeric" value={f.warranty} onChange={set('warranty')} /></label>
        <label>{t('ctr.col.monthly')}<input inputMode="decimal" value={f.monthly} onChange={set('monthly')} /></label>
      </div>
      {canary && (
        <fieldset className="contrato-preguntas">
          <legend>{t('ctr.isp.title')}</legend>
          {['promoter', 'building'].map((k) => (
            <label key={k}>{t(`ctr.isp.${k}`)}<select value={f[k]} onChange={set(k)}><option value="">—</option><option value="yes">{t('ctr.isp.yes')}</option><option value="no">{t('ctr.isp.no')}</option></select></label>))}
          {f.promoter && f.building && <p className="ayuda">{t(reverse ? 'ctr.isp.reverse' : 'ctr.isp.normal')}</p>}
        </fieldset>)}
      {!hours && <fieldset className="contrato-costes">
        <legend>{t('ctr.new.costs')}</legend>
        {COSTS.map((k) => <label key={k} className="casilla"><input type="checkbox" checked={f.costs.includes(k)} onChange={() => toggle(k)} /> {t(`ctr.cost.${k}`)}</label>)}
      </fieldset>}
      {!hours && num(f.price) > 0 && num(f.cost) > 0 && <p className={margin < 0 ? 'aviso-suave' : ''}>{t(margin < 0 ? 'ctr.new.loss' : 'ctr.new.margin').replace('{a}', m(Math.abs(margin))).replace('{p}', pctText(margin / num(f.price) * 100, language))}</p>}
      <Action save={save} label={t('ctr.new.save')} valid={valid} onOk={onOk}
        text={t(hours ? 'ctr.new.confirmHours' : 'ctr.new.confirm').replace('{n}', f.name).replace('{p}', m(num(f.price) || 0)).replace('{c}', m(num(f.cost) || 0))} />
    </section>
  )
}

// ---------------------------------------------------------------------------------------------------------------------
// RETENCIONES DE GARANTÍA
export function Retentions({ company, readOnly }) {
  const { t, language } = useI18n()
  const period = usePeriod(company)
  const [reload, setReload] = useState(0)
  const [date, setDate] = useState('')
  const move = useSave(company)
  const at = date || (period.year ? `${period.year}-12-31` : null)
  const { data, error, loaded } = useRpc('retentions_list', { p_company: company.id, p_date: at }, [company.id, at, reload])
  if (error) return <Failure title={t('ret.title')} error={error} company={company} />
  if (!loaded || !at) return <Loading />
  const m = (v) => money(v, language)
  const rows = data?.rows ?? []
  const moves = data?.moves ?? []
  const canWrite = canWriteIn(company, readOnly)
  const refresh = () => setReload((x) => x + 1)
  const toShort = () => move.run('retentions_reclass', { p_company: company.id, p_date: at }, (r) => {
    refresh()
    return { title: t('ret.reclass.saved'), lines: [t('ret.reclass.savedLine').replace('{e}', r.entry_no ?? '—').replace('{a}', m(r.amount))] }
  })
  return (
    <>
      <section className="tarjeta ancho">
        <h2>{t('ret.title')}</h2>
        <p className="ayuda">{t('ret.intro')}</p>
        <div className="fila formulario-almacen"><label>{t('ret.at')}<input type="date" value={at} onChange={(e) => setDate(e.target.value)} /></label></div>
        <div className="comercio-cifras">
          <Figure label={t('ret.receivable')} value={`${m(data?.receivable)} €`} help={t('ret.receivableHelp')} />
          <Figure label={t('ret.payable')} value={`${m(data?.payable)} €`} help={t('ret.payableHelp')} />
        </div>
        {rows.length === 0 && <p>{t('ret.none')}</p>}
        {rows.length > 0 && (
          <>
            <div className="tabla-ancha">
              <table className="tabla-costes">
                <caption>{t('ret.table').replace('{d}', shortDate(at))}</caption>
                <thead><tr><th>{t('ret.col.who')}</th><th>{t('ret.col.contract')}</th><th>{t('ret.col.due')}</th><th className="num">{t('ret.col.retained')}</th><th className="num">{t('ret.col.released')}</th>
                  <th className="num">{t('ret.col.pending')}</th><th className="num">{t('ret.col.long')}</th></tr></thead>
                <tbody>{rows.map((r) => (
                  <tr key={`${r.side}-${r.partner_id}-${r.contract_id}`}><td>{r.partner}<br /><small className="ayuda">{t(`ret.side.${r.side}`)}</small></td><td>{(language === 'en' && r.contract_en) || r.contract || '—'}</td><td>{shortDate(r.due_date)}</td>
                    <td className="num">{m(r.retained)}</td><td className="num">{Number(r.released) ? m(r.released) : '—'}</td><td className="num"><strong>{m(r.pending)}</strong></td><td className="num">{Number(r.long_term) ? m(r.long_term) : '—'}</td></tr>))}</tbody>
              </table>
            </div>
            <p className="leccion">{t('ret.lesson')}</p>
          </>)}
        {Number(data?.to_reclass) > 0 && <p className="aviso-suave">{t('ret.reclass.hint').replace('{a}', m(data.to_reclass)).replace('{d}', shortDate(at))}</p>}
        {Number(data?.to_reclass) > 0 && canWrite && <Action save={move} label={t('ret.reclass.save')} valid onOk={toShort} text={t('ret.reclass.confirm').replace('{a}', m(data.to_reclass)).replace('{d}', shortDate(at))} />}
        {moves.length > 0 && (
          <div className="tabla-ancha">
            <table className="tabla-costes">
              <caption>{t('ret.moves')}</caption>
              <thead><tr><th>{t('ctr.col.date')}</th><th>{t('ret.col.what')}</th><th className="num">{t('ret.col.amount')}</th><th className="num">{t('ret.col.entry')}</th></tr></thead>
              <tbody>{moves.map((x) => <tr key={x.entry_no}><td>{shortDate(x.date)}</td><td>{x.kind === 'reclass' ? t('ret.move.reclass') : `${t(`ret.move.${x.side}`)} · ${x.partner}`}</td><td className="num">{m(x.amount)}</td><td className="num">{x.entry_no}</td></tr>)}</tbody>
            </table>
          </div>)}
        <p className="nota-fuente">{t('ret.note')}</p>
      </section>
      {canWrite && rows.some((r) => Number(r.pending) > 0) && <Release key={`${at}-${reload}`} company={company} rows={rows.filter((r) => Number(r.pending) > 0)} at={at} onDone={refresh} />}
    </>
  )
}

function Release({ company, rows, at, onDone }) {
  const { t, language } = useI18n()
  const save = useSave(company)
  const [f, setF] = useState({ i: '0', date: at, amount: '', bank: '57200001' })
  const set = (k) => (e) => setF((x) => ({ ...x, [k]: e.target.value }))
  const m = (v) => money(v, language)
  const r = rows[Number(f.i)] ?? rows[0]
  const amount = f.amount === '' ? Number(r.pending) : num(f.amount)
  const early = f.date && f.date < r.due_date
  const valid = f.date && amount > 0 && amount <= Number(r.pending) && /^57/.test(f.bank)
  const onOk = () => save.run('release_retention', { p: { company_id: company.id, side: r.side, partner_id: r.partner_id, contract_id: r.contract_id, date: f.date, amount, bank_account_no: f.bank } }, (d) => {
    onDone()
    return { title: t(`ret.release.saved.${r.side}`), lines: [t('ret.release.savedLine').replace('{e}', d.entry_no).replace('{a}', m(d.amount)).replace('{b}', m(d.left))] }
  })
  return (
    <section className="tarjeta ancho">
      <h3>{t('ret.release.title')}</h3>
      <p className="ayuda">{t('ret.release.help')}</p>
      <div className="fila formulario-almacen">
        <label>{t('ret.col.who')}<select value={f.i} onChange={set('i')}>{rows.map((x, i) => <option key={`${x.side}-${x.partner_id}-${x.contract_id}`} value={i}>{x.partner}{x.contract ? ` · ${(language === 'en' && x.contract_en) || x.contract}` : ''}</option>)}</select></label>
        <label>{t('ctr.col.date')}<input type="date" value={f.date} onChange={set('date')} /></label>
        <label>{t('ret.col.amount')}<input inputMode="decimal" value={f.amount} placeholder={m(r.pending)} onChange={set('amount')} /></label>
        <label>{t('ret.bank')}<input inputMode="numeric" value={f.bank} onChange={set('bank')} /></label>
      </div>
      {early && <p className="aviso-suave">{t('ret.release.early').replace('{d}', shortDate(r.due_date))}</p>}
      {amount > Number(r.pending) && <p className="aviso-suave">{t('ret.release.tooMuch').replace('{a}', m(r.pending))}</p>}
      <Action save={save} label={t(`ret.release.save.${r.side}`)} valid={valid} onOk={onOk}
        text={t(`ret.release.confirm.${r.side}`).replace('{a}', m(amount)).replace('{n}', r.partner).replace('{d}', shortDate(f.date))} />
    </section>
  )
}

// ---------------------------------------------------------------------------------------------------------------------
// FICHA DE CONSTRUCTORA: una tarjeta por contrato (la enseña «Ficha del sector»)
export function ContractCards({ contracts }) {
  const { t, language } = useI18n()
  const m = (v) => money(v, language)
  return (
    <div className="hotel-paquetes">
      {contracts.map((c) => {
        const balance = Number(c.balance)
        return (
          <article key={c.code} className="hotel-paquete">
            <h3>{nameOf(c, language)}</h3>
            <ProgressBar pct={Number(c.progress)} label={t('ctr.card.progress').replace('{p}', pctText(c.progress, language))} />
            <dl className="cuenta-vertical">
              <div><dt>{t('ctr.card.expected')}</dt><dd className={Number(c.expected_margin) < 0 ? 'desfavorable' : ''}>{pctText(c.expected_margin_pct, language)}</dd></div>
              <div><dt>{t('ctr.card.actual')}</dt><dd className={Number(c.actual_margin) < 0 ? 'desfavorable' : ''}>{m(c.actual_margin)} €</dd></div>
              <div><dt>{t('ctr.card.toFinish')}</dt><dd>{m(c.cost_to_finish)} €</dd></div>
              <div><dt>{t('ctr.card.backlog')}</dt><dd>{m(c.backlog)} €</dd></div>
              <div><dt>{t(balance >= 0 ? 'ctr.fig.toCertify' : 'ctr.fig.over')}</dt><dd>{m(Math.abs(balance))} €</dd></div>
              <div><dt>{t('ctr.fig.retained')}</dt><dd>{m(c.retained)} €</dd></div>
            </dl>
          </article>)
      })}
    </div>
  )
}

// LO QUE HAY DETRÁS: adónde fue el margen del año en el caso (diseño §3: 120.000 − 20.000 − 96.500 = 3.500)
export function ConstructionBehindBars() {
  const { t, language } = useI18n()
  const rows = [['good', 120000], ['bad', -20000], ['overhead', -96500], ['left', 3500]]
  const W = 600; const x0 = 180; const scale = (W - x0 - 90) / 120000
  return (
    <figure className="contrato-margen">
      <svg viewBox={`0 0 ${W} 132`} role="img" aria-label={t('ctr.behind.aria')}>
        {rows.map(([k, v], i) => {
          const start = [0, 100000, 3500, 0][i]; const y = 6 + i * 32; const w = Math.max(2, Math.abs(v) * scale)
          return (
            <g key={k}>
              <text x="0" y={y + 15} className="etiqueta">{t(`ctr.behind.bar.${k}`)}</text>
              <rect x={x0 + start * scale} y={y} width={w} height="20" rx="3" className={v < 0 ? 'resta' : k === 'left' ? 'queda' : 'suma'} />
              <text x={x0 + start * scale + w + 6} y={y + 15} className="valor">{v < 0 ? '−' : ''}{money(Math.abs(v), language).replace(/[.,]00$/, '')}</text>
            </g>)
        })}
      </svg>
      <figcaption className="ayuda">{t('ctr.behind.caption')}</figcaption>
    </figure>
  )
}
