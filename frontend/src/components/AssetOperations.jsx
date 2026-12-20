import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { useNotice } from '../notice'
import { money, shortDate } from '../format'
import { companyPath } from '../router'
import { workDate } from '../workDate'
import { LEASE_QUESTIONS, classifyLease, exchangeResults, goodwillOf } from '../leasing'
import { friendlyError } from '../errors'
import Link from './Link'
import Sources from './Sources'

// v0.90.0 · FINANCIERA II · OPERACIONES DEL INMOVILIZADO (ADR 0101): tres botones en «Inmovilizado».
//   · Leasing: las 3 preguntas dicen si es financiero u operativo; si es financiero, el alta (la de Financiación, al tipo
//     del contrato o al implícito) con su tabla de cuotas completa.
//   · Permuta: la pregunta «¿cambian de verdad los flujos?» y los dos resultados (comercial y no comercial) antes de
//     confirmar. La base de datos hace las dos facturas de IGIC, la baja y el alta (erp.asset_exchange).
//   · Comprar un negocio: los activos a su valor razonable y la diferencia al fondo de comercio (204).
// Todo se confirma en un diálogo. La base de datos calcula y contabiliza; aquí solo se enseña.
const dec = (v) => (String(v ?? '').trim() === '' ? undefined : String(v).trim().replace(',', '.'))
const n = (v) => Number(dec(v) ?? NaN)
const months = (years) => Math.round((Number(dec(years)) || 0) * 12)

const emptyLease = (date) => ({ answers: {}, description: '', lender: '', asset_name: '', asset_account_no: '', fair_value: '', instalment: '',
  periods: '', purchase_option: '', rate: '', rate_basis: 'contract', start_date: date, life_years: '' })
const emptyExchange = (date) => ({ asset_id: '', date, fair_value_given: '', cash_paid: '', fair_value_received: '', tax_code: '', commercial: null,
  new_name: '', new_asset_account_no: '', life_years: '', creditor_id: '', debtor_id: '', external_document_no: '' })
const emptyBusiness = (date) => ({ seller: '', date, price: '', assets: [{ name: '', asset_account_no: '', fair_value: '', life_years: '' }], goodwill_years: '10' })

export default function AssetOperations({ company, readOnly, assets, accounts, onDone }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const today = workDate(company)
  const [open, setOpen] = useState(null)              // 'leasing' | 'exchange' | 'business'
  const [lease, setLease] = useState(() => emptyLease(today))
  const [calc, setCalc] = useState(null)
  const [ex, setEx] = useState(() => emptyExchange(today))
  const [preview, setPreview] = useState(null)
  const [biz, setBiz] = useState(() => emptyBusiness(today))
  const [partners, setPartners] = useState([])
  const [taxes, setTaxes] = useState([])
  const [ops, setOps] = useState([])
  const [confirming, setConfirming] = useState(null)
  const [busy, setBusy] = useState(false)
  const [refresh, setRefresh] = useState(0)
  const m = (v) => money(v, language)
  const en = language === 'en'
  const pct = (v) => `${Number(v ?? 0).toLocaleString(en ? 'en-GB' : 'es-ES', { maximumFractionDigits: 4 })} %`

  useEffect(() => {
    let alive = true
    Promise.all([
      supabase.from('v_partners').select('id, name, partner_type, blocked').eq('company_id', company.id).order('name'),
      supabase.from('v_tax_setup').select('tax_code, tax_type, rate_pct, rate_category, description, description_en, blocked').eq('company_id', company.id),
      supabase.rpc('asset_operations_list', { p_company: company.id }),
    ]).then(([p, x, o]) => {
      if (!alive) return
      setPartners((p.data ?? []).filter((r) => !r.blocked))
      setTaxes((x.data ?? []).filter((r) => !r.blocked && Number(r.rate_pct) > 0))
      setOps(o.data ?? [])
    })
    return () => { alive = false }
  }, [company.id, refresh])

  // Leasing: la clasificación (al momento) y el cuadro (lo calcula la base de datos)
  const cls = classifyLease(lease.answers, n(lease.periods), months(lease.life_years))
  const leaseReady = cls.kind === 'finance' && n(lease.fair_value) > 0 && n(lease.instalment) > 0 && n(lease.periods) > 0 && lease.start_date
  const leasePayload = () => ({ company_id: company.id, kind: 'leasing', description: lease.description.trim(), lender: lease.lender.trim(), lender_type: 'bank',
    fair_value: dec(lease.fair_value), instalment: dec(lease.instalment), periods: n(lease.periods), frequency: 12, purchase_option: dec(lease.purchase_option) ?? 0,
    ...(dec(lease.rate) ? { rate: dec(lease.rate) } : {}), rate_basis: lease.rate_basis, start_date: lease.start_date,
    asset_account_no: lease.asset_account_no || undefined, asset_name: lease.asset_name.trim() || undefined,
    useful_life_months: months(lease.life_years) || cls.depreciationMonths || undefined,
    classification: { ...lease.answers, term_months: n(lease.periods), life_months: months(lease.life_years) || undefined } })
  useEffect(() => {
    if (open !== 'leasing' || !leaseReady) return undefined
    let alive = true
    const id = setTimeout(() => {
      supabase.rpc('loan_calc', { p: leasePayload() }).then(({ data, error }) => { if (alive) setCalc(error ? { error: error.message } : data) })
    }, 300)
    return () => { alive = false; clearTimeout(id) }
  }, [open, leaseReady, lease])   // eslint-disable-line react-hooks/exhaustive-deps -- leasePayload sale de lease

  // Permuta: la vista previa de los dos resultados (la base de datos) y, mientras llega, el cálculo de la pantalla
  const given = assets.find((a) => a.id === ex.asset_id)
  const rate = Number(taxes.find((x) => x.tax_code === ex.tax_code)?.rate_pct ?? 0)
  const local = given ? exchangeResults({ cost: Number(given.cost), accumulated: Number(given.accumulated), impairment: Number(given.impairment ?? 0),
    fairValueGiven: ex.fair_value_given, cashPaid: ex.cash_paid, fairValueReceived: ex.fair_value_received, taxRate: rate }) : null
  const exReady = given && ex.date && ex.tax_code && n(ex.fair_value_given) >= 0 && dec(ex.fair_value_given) !== undefined
  useEffect(() => {
    if (open !== 'exchange' || !exReady) return undefined
    let alive = true
    const id = setTimeout(() => {
      supabase.rpc('asset_exchange_preview', { p: { asset_id: ex.asset_id, date: ex.date, fair_value_given: dec(ex.fair_value_given),
        cash_paid: dec(ex.cash_paid) ?? 0, fair_value_received: dec(ex.fair_value_received), tax_code: ex.tax_code } })
        .then(({ data, error }) => { if (alive) setPreview(error ? { error: error.message } : data) })
    }, 300)
    return () => { alive = false; clearTimeout(id) }
  }, [open, exReady, ex.asset_id, ex.date, ex.fair_value_given, ex.cash_paid, ex.fair_value_received, ex.tax_code])
  const exCanSave = exReady && preview && !preview.error && typeof ex.commercial === 'boolean' && ex.new_name.trim() && ex.new_asset_account_no
    && months(ex.life_years) > 0 && ex.creditor_id && ex.debtor_id

  // Compra de un negocio
  const gw = goodwillOf(biz.price, biz.assets)
  const bizCanSave = biz.seller.trim() && biz.date && gw && gw.valid && biz.assets.every((a) => a.name.trim() && a.asset_account_no && n(a.fair_value) > 0 && months(a.life_years) > 0)

  async function run(fn, args, ok) {
    setBusy(true)
    const res = await supabase.rpc(fn, args)
    setBusy(false); setConfirming(null)
    if (res.error) return notice.error(res.error, { company })
    ok(res.data); setRefresh((x) => x + 1); onDone?.()
  }
  const createLease = () => run('loan_create', { p: leasePayload() }, (d) => {
    notice.success({ title: t('aop.lease.done'), lines: [t('aop.lease.doneHelp').replace('{c}', d.code).replace('{n}', d.entry_no).replace('{a}', d.asset_code ?? '—')] })
    setLease(emptyLease(today)); setCalc(null); setOpen(null)
  })
  const createExchange = () => run('asset_exchange', { p: { asset_id: ex.asset_id, date: ex.date, commercial: ex.commercial,
    fair_value_given: dec(ex.fair_value_given), cash_paid: dec(ex.cash_paid) ?? 0, fair_value_received: dec(ex.fair_value_received), tax_code: ex.tax_code,
    new_name: ex.new_name.trim(), new_asset_account_no: ex.new_asset_account_no, useful_life_months: months(ex.life_years),
    creditor_id: ex.creditor_id, debtor_id: ex.debtor_id, external_document_no: ex.external_document_no.trim() || undefined } }, (d) => {
    notice.success({ title: t('aop.ex.done'), lines: [t('aop.ex.doneHelp').replace('{a}', d.new_asset_code).replace('{m}', m(d.received_cost))
      .replace('{s}', d.sale_invoice_no).replace('{p}', d.purchase_invoice_no).replace('{n}', d.entry_no)] })
    setEx(emptyExchange(today)); setPreview(null); setOpen(null)
  })
  const createBusiness = () => run('business_combination', { p: { company_id: company.id, date: biz.date, seller: biz.seller.trim(), price: dec(biz.price),
    goodwill_life_months: months(biz.goodwill_years) || 120,
    assets: biz.assets.map((a) => ({ name: a.name.trim(), asset_account_no: a.asset_account_no, fair_value: dec(a.fair_value), useful_life_months: months(a.life_years) })) } }, (d) => {
    notice.success({ title: t('aop.biz.done'), lines: [t('aop.biz.doneHelp').replace('{n}', d.entry_no).replace('{g}', m(d.goodwill)).replace('{c}', d.goodwill_code ?? '—')] })
    setBiz(emptyBusiness(today)); setOpen(null)
  })

  const confirmBox = (text, action, label) => (
    <div className="anular" role="alertdialog" aria-label={text}>
      <p>{text}</p>
      <div className="fila">
        <button type="button" className="secundario" onClick={() => setConfirming(null)}>{t('cancel')}</button>
        <button type="button" disabled={busy} onClick={action}>{label}</button>
      </div>
    </div>
  )
  const yesNo = (name, value, onChange, legend, help) => (
    <fieldset key={name} className="grupo-accion pregunta-sino">
      <legend>{legend}</legend>
      {help && <p className="ayuda">{help}</p>}
      <div className="fila">
        {[true, false].map((v) => (
          <label key={String(v)} className={value === v ? 'opcion-modo activa' : 'opcion-modo'}>
            <input type="radio" name={name} checked={value === v} onChange={() => onChange(v)} />
            <span><strong>{t(v ? 'aop.yes' : 'aop.no')}</strong></span>
          </label>
        ))}
      </div>
    </fieldset>
  )
  const assetAccounts = accounts.filter((a) => /^2[0-2]/.test(a.account_no) && !/^2(10|20)/.test(a.account_no))
  const accountSelect = (value, onChange, exclude, label) => (
    <label>{label}
      <select value={value} onChange={(e) => onChange(e.target.value)}>
        <option value="">—</option>
        {assetAccounts.filter((a) => a.account_no !== exclude && !a.account_no.startsWith('204')).map((a) => (
          <option key={a.id} value={a.account_no}>{a.account_no} · {en ? a.name_en || a.name : a.name}</option>))}
      </select>
    </label>
  )
  const toggle = (k) => { setConfirming(null); setOpen(open === k ? null : k) }
  const setL = (k, v) => { setConfirming(null); setLease({ ...lease, [k]: v }) }
  const setE = (k, v) => { setConfirming(null); setEx({ ...ex, [k]: v }) }
  const setB = (k, v) => { setConfirming(null); setBiz({ ...biz, [k]: v }) }
  const setRow = (i, k, v) => { setConfirming(null); setBiz({ ...biz, assets: biz.assets.map((a, j) => (j === i ? { ...a, [k]: v } : a)) }) }
  const pv = preview && !preview.error ? preview : null
  const res = pv ? { netBookValue: Number(pv.net_book_value), commercial: { cost: Number(pv.commercial.cost), result: Number(pv.commercial.result) },
    nonCommercial: { cost: Number(pv.non_commercial.cost), capped: pv.non_commercial.capped, loss: Number(pv.non_commercial.loss) },
    tax: { output: Number(pv.tax.output), input: Number(pv.tax.input) } } : local
  const resultText = (v) => (v < 0 ? t('aop.ex.loss').replace('{m}', m(-v)) : v > 0 ? t('aop.ex.gain').replace('{m}', m(v)) : t('aop.ex.noResult'))
  const creditors = partners.filter((p) => ['creditor', 'vendor'].includes(p.partner_type))
  const debtors = partners.filter((p) => ['debtor', 'customer'].includes(p.partner_type))
  const active = assets.filter((a) => a.status === 'active')

  return (
    <section className="tarjeta operaciones-inmovilizado">
      <div className="titulo-modelo"><h2>{t('aop.title')}</h2><Sources ids={['pgc']} /></div>
      <p className="ayuda">{t('aop.intro')}</p>
      {!readOnly && (
        <div className="fila botones-operacion" role="group" aria-label={t('aop.title')}>
          {['leasing', 'exchange', 'business'].map((k) => (
            <button key={k} type="button" className={open === k ? '' : 'secundario'} aria-expanded={open === k} onClick={() => toggle(k)}>
              {t(`aop.button.${k}`)}</button>))}
        </div>
      )}

      {open === 'leasing' && (
        <div className="panel-operacion">
          <h3>{t('aop.lease.title')}</h3>
          <p className="ayuda">{t('aop.lease.intro')}</p>
          <div className="preguntas-leasing">
            {LEASE_QUESTIONS.map((q, i) => yesNo(`lq-${q}`, lease.answers[q], (v) => setL('answers', { ...lease.answers, [q]: v }),
              `${i + 1}. ${t(`aop.lease.q.${q}`)}`, t(`aop.lease.qHelp.${q}`)))}
          </div>
          {cls.kind && (
            <p className={cls.kind === 'finance' ? 'vista-asiento' : 'aviso'} role="status">
              <strong>{t(`aop.lease.kind.${cls.kind}`)}</strong>{' '}
              {cls.kind === 'finance'
                ? t('aop.lease.why.finance').replace('{q}', cls.yes.map((q) => t(`aop.lease.short.${q}`)).join(', '))
                : t('aop.lease.why.operating')}
            </p>
          )}
          {cls.kind === 'finance' && (
            <>
              <div className="rejilla-tres">
                <label>{t('aop.lease.f.description')}<input value={lease.description} placeholder={t('aop.lease.f.descPh')} onChange={(e) => setL('description', e.target.value)} /></label>
                <label>{t('aop.lease.f.lender')}<input value={lease.lender} onChange={(e) => setL('lender', e.target.value)} /></label>
                <label>{t('aop.lease.f.assetName')}<input value={lease.asset_name} onChange={(e) => setL('asset_name', e.target.value)} /></label>
                {accountSelect(lease.asset_account_no, (v) => setL('asset_account_no', v), null, t('aop.lease.f.account'))}
                <label>{t('aop.lease.f.fairValue')}<input inputMode="decimal" value={lease.fair_value} onChange={(e) => setL('fair_value', e.target.value)} /></label>
                <label>{t('aop.lease.f.instalment')}<input inputMode="decimal" value={lease.instalment} onChange={(e) => setL('instalment', e.target.value)} /></label>
                <label>{t('aop.lease.f.periods')}<input inputMode="numeric" value={lease.periods} onChange={(e) => setL('periods', e.target.value.replace(/\D/g, ''))} /></label>
                <label>{t('aop.lease.f.option')}<input inputMode="decimal" value={lease.purchase_option} placeholder="0" onChange={(e) => setL('purchase_option', e.target.value)} /></label>
                <label>{t('aop.lease.f.rate')}<input inputMode="decimal" value={lease.rate} onChange={(e) => setL('rate', e.target.value)} /></label>
                <label>{t('aop.lease.f.start')}<input type="date" value={lease.start_date} onChange={(e) => setL('start_date', e.target.value)} /></label>
                <label>{t('aop.lease.f.life')}<input inputMode="decimal" value={lease.life_years} onChange={(e) => setL('life_years', e.target.value)} /></label>
              </div>
              <div className="opciones-modo" role="radiogroup" aria-label={t('aop.lease.basis.title')}>
                {['contract', 'implicit'].map((b) => (
                  <label key={b} className={lease.rate_basis === b ? 'opcion-modo activa' : 'opcion-modo'}>
                    <input type="radio" name="rate_basis" checked={lease.rate_basis === b} onChange={() => setL('rate_basis', b)} />
                    <span><strong>{t(`aop.lease.basis.${b}`)}</strong><small>{t(`aop.lease.basisHelp.${b}`)}</small></span>
                  </label>))}
              </div>
              {cls.depreciationMonths && (
                <p className="ayuda">{t(lease.answers.option_certain || lease.answers.transfers_ownership ? 'aop.lease.lifeOwn' : 'aop.lease.lifeTerm')
                  .replace('{m}', cls.depreciationMonths)}</p>)}
              {calc?.error && <p className="aviso" role="alert">⚠ {friendlyError(calc.error, t, language)?.title}</p>}
              {calc && !calc.error && (
                <>
                  <dl className="datos-inversion">
                    <div><dt>{t('aop.lease.c.pv')}</dt><dd>{calc.present_value != null ? m(calc.present_value) : '—'}</dd></div>
                    <div><dt>{t('aop.lease.c.value')}</dt><dd><strong>{m(calc.net_amount)}</strong></dd></div>
                    <div><dt>{t('aop.lease.c.rate')}</dt><dd>{pct(Number(calc.effective_rate) * 100)} {t('aop.lease.c.perMonth')}</dd></div>
                    <div><dt>{t('aop.lease.c.short')}</dt><dd>{m(calc.short_part)}</dd></div>
                    <div><dt>{t('aop.lease.c.long')}</dt><dd>{m(Number(calc.net_amount) - Number(calc.short_part))}</dd></div>
                    <div><dt>{t('aop.lease.c.interest')}</dt><dd>{m(calc.total_interest)}</dd></div>
                  </dl>
                  <div className="tabla-ancha tabla-cuotas" tabIndex={0} role="region" aria-label={t('aop.lease.table')}>
                    <table className="informe">
                      <caption>{t('aop.lease.table')}</caption>
                      <thead><tr><th scope="col">{t('fin.s.n')}</th><th scope="col">{t('fin.s.due')}</th><th scope="col" className="num">{t('fin.s.payment')}</th>
                        <th scope="col" className="num">{t('fin.s.interest')}</th><th scope="col" className="num">{t('fin.s.reduction')}</th><th scope="col" className="num">{t('fin.s.balance')}</th></tr></thead>
                      <tbody>{(calc.schedule ?? []).map((r) => (
                        <tr key={r.n} className={r.n === calc.periods ? 'seleccionado' : ''}>
                          <td>{r.n}</td><td>{shortDate(r.due_date)}</td><td className="num">{m(r.payment)}</td><td className="num">{m(r.interest)}</td>
                          <td className="num">{m(r.reduction)}</td><td className="num">{m(r.balance)}</td></tr>))}</tbody>
                    </table>
                  </div>
                  {Number(calc.purchase_option) > 0 && <p className="ayuda">{t('aop.lease.lastHelp').replace('{o}', m(calc.purchase_option))}</p>}
                  {confirming === 'leasing'
                    ? confirmBox(t('aop.lease.confirm').replace('{m}', m(calc.net_amount)).replace('{s}', m(calc.short_part))
                        .replace('{l}', m(Number(calc.net_amount) - Number(calc.short_part))), createLease, t('aop.lease.create'))
                    : <button type="button" disabled={busy || !lease.description.trim() || months(lease.life_years) <= 0} onClick={() => setConfirming('leasing')}>{t('aop.lease.create')}</button>}
                </>
              )}
            </>
          )}
        </div>
      )}

      {open === 'exchange' && (
        <div className="panel-operacion">
          <h3>{t('aop.ex.title')}</h3>
          <p className="ayuda">{t('aop.ex.intro')}</p>
          <div className="rejilla-tres">
            <label>{t('aop.ex.f.asset')}
              <select value={ex.asset_id} onChange={(e) => setE('asset_id', e.target.value)}>
                <option value="">—</option>
                {active.map((a) => <option key={a.id} value={a.id}>{a.code} · {a.name} · {m(a.net_book_value)}</option>)}
              </select>
            </label>
            <label>{t('aop.ex.f.date')}<input type="date" value={ex.date} onChange={(e) => setE('date', e.target.value)} /></label>
            <label>{t('aop.ex.f.tax')}
              <select value={ex.tax_code} onChange={(e) => setE('tax_code', e.target.value)}>
                <option value="">—</option>
                {taxes.map((x) => <option key={x.tax_code} value={x.tax_code}>{x.tax_code} · {pct(x.rate_pct)}</option>)}
              </select>
            </label>
            <label>{t('aop.ex.f.fvGiven')}<input inputMode="decimal" value={ex.fair_value_given} onChange={(e) => setE('fair_value_given', e.target.value)} /></label>
            <label>{t('aop.ex.f.cash')}<input inputMode="decimal" value={ex.cash_paid} placeholder="0" onChange={(e) => setE('cash_paid', e.target.value)} /></label>
            <label>{t('aop.ex.f.fvReceived')}<input inputMode="decimal" value={ex.fair_value_received} placeholder={t('aop.optional')} onChange={(e) => setE('fair_value_received', e.target.value)} /></label>
          </div>
          {preview?.error && <p className="aviso" role="alert">⚠ {friendlyError(preview.error, t, language)?.title}</p>}
          {res && (
            <>
              <p className="ayuda">{t('aop.ex.nbv').replace('{v}', m(res.netBookValue)).replace('{d}', pv ? shortDate(pv.depreciated_to) : '—')
                .replace('{c}', pv ? m(pv.catch_up) : '—')}</p>
              <div className="cajas-inversion resultados-permuta">
                {['commercial', 'nonCommercial'].map((k) => {
                  const r = res[k]; const chosen = ex.commercial === (k === 'commercial')
                  return (
                    <article key={k} className={`caja-inversion caja-permuta-${k}${chosen ? ' elegida' : ''}`} aria-current={chosen ? 'true' : undefined}>
                      <h3>{t(`aop.ex.${k}.name`)}</h3>
                      <p className="caja-como">{t(`aop.ex.${k}.how`)}</p>
                      <p>{t('aop.ex.received')} <strong>{m(r.cost)}</strong></p>
                      <p>{k === 'commercial' ? resultText(r.result) : r.capped ? t('aop.ex.capped').replace('{m}', m(-r.loss)) : t('aop.ex.noResult')}</p>
                      <p className="caja-cuentas"><small>{t(`aop.ex.${k}.accounts`)}</small></p>
                    </article>
                  )
                })}
              </div>
              <p className="ayuda">{t('aop.ex.taxes').replace('{o}', m(res.tax.output)).replace('{i}', m(res.tax.input))}</p>
            </>
          )}
          {yesNo('ex-commercial', ex.commercial, (v) => setE('commercial', v), t('aop.ex.question'), t('aop.ex.questionHelp'))}
          <div className="rejilla-tres">
            <label>{t('aop.ex.f.newName')}<input value={ex.new_name} onChange={(e) => setE('new_name', e.target.value)} /></label>
            {accountSelect(ex.new_asset_account_no, (v) => setE('new_asset_account_no', v), given?.asset_account_no, t('aop.ex.f.newAccount'))}
            <label>{t('aop.ex.f.life')}<input inputMode="decimal" value={ex.life_years} onChange={(e) => setE('life_years', e.target.value)} /></label>
            <label>{t('aop.ex.f.creditor')}
              <select value={ex.creditor_id} onChange={(e) => setE('creditor_id', e.target.value)}>
                <option value="">—</option>{creditors.map((p) => <option key={p.id} value={p.id}>{p.name}</option>)}
              </select>
            </label>
            <label>{t('aop.ex.f.debtor')}
              <select value={ex.debtor_id} onChange={(e) => setE('debtor_id', e.target.value)}>
                <option value="">—</option>{debtors.map((p) => <option key={p.id} value={p.id}>{p.name}</option>)}
              </select>
            </label>
            <label>{t('aop.ex.f.invoiceNo')}<input value={ex.external_document_no} onChange={(e) => setE('external_document_no', e.target.value)} /></label>
          </div>
          <p className="ayuda">{t('aop.ex.partnersHelp')} <Link to={companyPath(company.id, 'partners')} className="enlace">{t('aop.goPartners')} →</Link></p>
          {confirming === 'exchange'
            ? confirmBox(t(ex.commercial ? 'aop.ex.confirmCommercial' : 'aop.ex.confirmNonCommercial')
                .replace('{m}', m(ex.commercial ? res.commercial.cost : res.nonCommercial.cost))
                .replace('{r}', ex.commercial ? resultText(res.commercial.result) : t('aop.ex.noResult')), createExchange, t('aop.ex.create'))
            : <button type="button" disabled={busy || !exCanSave} onClick={() => setConfirming('exchange')}>{t('aop.ex.create')}</button>}
        </div>
      )}

      {open === 'business' && (
        <div className="panel-operacion">
          <h3>{t('aop.biz.title')}</h3>
          <p className="ayuda">{t('aop.biz.intro')}</p>
          <div className="rejilla-tres">
            <label>{t('aop.biz.f.seller')}<input value={biz.seller} placeholder={t('aop.biz.f.sellerPh')} onChange={(e) => setB('seller', e.target.value)} /></label>
            <label>{t('aop.biz.f.date')}<input type="date" value={biz.date} onChange={(e) => setB('date', e.target.value)} /></label>
            <label>{t('aop.biz.f.price')}<input inputMode="decimal" value={biz.price} onChange={(e) => setB('price', e.target.value)} /></label>
          </div>
          <h4>{t('aop.biz.assets')}</h4>
          {biz.assets.map((a, i) => (
            <div key={i} className="rejilla-tres fila-activo-negocio">
              <label>{t('aop.biz.f.name')}<input value={a.name} onChange={(e) => setRow(i, 'name', e.target.value)} /></label>
              {accountSelect(a.asset_account_no, (v) => setRow(i, 'asset_account_no', v), null, t('aop.biz.f.account'))}
              <label>{t('aop.biz.f.fairValue')}<input inputMode="decimal" value={a.fair_value} onChange={(e) => setRow(i, 'fair_value', e.target.value)} /></label>
              <label>{t('aop.biz.f.life')}<input inputMode="decimal" value={a.life_years} onChange={(e) => setRow(i, 'life_years', e.target.value)} /></label>
              {biz.assets.length > 1 && <button type="button" className="secundario" onClick={() => setB('assets', biz.assets.filter((_, j) => j !== i))}>{t('aop.biz.remove')}</button>}
            </div>
          ))}
          <button type="button" className="secundario" onClick={() => setB('assets', [...biz.assets, { name: '', asset_account_no: '', fair_value: '', life_years: '' }])}>+ {t('aop.biz.add')}</button>
          {gw && (
            <p className={gw.valid ? 'vista-asiento' : 'aviso'} role="status">
              {gw.valid
                ? t('aop.biz.goodwill').replace('{p}', m(gw.price)).replace('{a}', m(gw.assets)).replace('{g}', m(gw.goodwill))
                    .replace('{y}', biz.goodwill_years || '10').replace('{q}', m(gw.goodwill / ((Number(biz.goodwill_years) || 10) * 12)))
                : t('aop.biz.negative').replace('{p}', m(gw.price)).replace('{a}', m(gw.assets))}
            </p>
          )}
          <p className="ayuda">{t('aop.biz.noReversal')}</p>
          {confirming === 'business'
            ? confirmBox(t('aop.biz.confirm').replace('{a}', m(gw.assets)).replace('{g}', m(gw.goodwill)).replace('{p}', m(gw.price)), createBusiness, t('aop.biz.create'))
            : <button type="button" disabled={busy || !bizCanSave} onClick={() => setConfirming('business')}>{t('aop.biz.create')}</button>}
        </div>
      )}

      {ops.length > 0 && (
        <>
          <h3>{t('aop.list')}</h3>
          <ul className="sucesos-activo">
            {ops.map((o) => (
              <li key={o.id}>{shortDate(o.date)} · {t(`aop.kind.${o.kind}`)} · {o.description}
                {o.kind === 'exchange' && <> · {o.given_code} → {o.received_code} · {m(o.data.received_cost)} · {resultText(Number(o.data.result))}</>}
                {o.kind === 'business_combination' && <> · {t('aop.biz.goodwillShort')} {m(o.data.goodwill)}{o.goodwill_code ? ` (${o.goodwill_code})` : ''}</>}
                {(o.entries ?? []).length > 0 && <> · {t('aop.entries')} {(o.entries ?? []).map((e, i) => (
                  <span key={`${e.year}-${e.entry_no}`}>{i > 0 && ', '}<Link to={companyPath(company.id, `asiento/${e.year}/${e.entry_no}`)} className="num-asiento">{e.entry_no}</Link></span>))}</>}
              </li>))}
          </ul>
        </>
      )}
      <p className="ayuda">{t('aop.leasingIn')} <Link to={companyPath(company.id, 'financing')} className="enlace">{t('aop.goFinancing')} →</Link></p>
    </section>
  )
}
