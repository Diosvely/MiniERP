import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { fetchAll } from '../paging'
import { useI18n } from '../i18n'
import { useNotice } from '../notice'
import { accountName, money, shortDate } from '../format'
import { workDate } from '../workDate'
import { companyPath } from '../router'
import { amountOf, priorLines, taxAccount, taxEffect } from '../restatements'
import Link from './Link'
import ErrorBox from './ErrorBox'

const TOOLS = ['error', 'policy', 'estimate']
// Lo que se corrige es una cuenta del balance; clientes, proveedores, banco y capital tienen su propia pantalla
const CORRECTABLE = /^(1[3-9]|2|3|4[5-9]|5[0-6]|58|59)/

// v0.98.0 · CORREGIR OTRO AÑO (ADR 0109): un error o un cambio de criterio va a reservas; un cambio de estimación, a la PyG
// de aquí en adelante. Tres botones, y cada uno dice en qué se diferencia de los otros dos.
export default function Restatements({ company, readOnly }) {
  const { t, language } = useI18n()
  const [data, setData] = useState(null)
  const [tool, setTool] = useState(null)
  const [error, setError] = useState('')

  const read = () => supabase.rpc('restatements_overview', { p_company: company.id })
  function show({ data: d, error: e }) {
    if (e) return setError(e.code === 'PGRST202' ? t('rst.dbMissing') : e.message)
    setError(''); setData(d)
  }
  const load = () => read().then(show)
  useEffect(() => { load() }, [company.id])   // eslint-disable-line react-hooks/exhaustive-deps

  const done = () => { setTool(null); load() }
  const closedYears = (data?.years ?? []).filter((y) => y.status === 'closed').map((y) => y.year)
  const Form = tool === 'estimate' ? EstimateForm : PriorForm

  return (
    <section className="tarjeta otro-anio" id="corregir-otro-anio">
      <h2>{t('rst.title')}</h2>
      <p className="ayuda">{t('rst.intro')}</p>
      <ErrorBox error={error} company={company} />
      {data && !readOnly && (
        <div className="opciones-modo">
          {TOOLS.map((k) => (
            <button key={k} type="button" className={`opcion-modo boton-opcion ${tool === k ? 'activa' : ''}`} aria-expanded={tool === k}
                    onClick={() => setTool(tool === k ? null : k)}>
              <span><strong>{t(`rst.tool.${k}`)}</strong><small>{t(`rst.toolHelp.${k}`)}</small></span>
            </button>
          ))}
        </div>
      )}
      {tool && <Form key={tool} kind={tool} company={company} closedYears={closedYears} stockMethod={data.stock_method} onDone={done} t={t} language={language} />}
      {data && <History company={company} data={data} readOnly={readOnly} onDone={load} t={t} language={language} />}
    </section>
  )
}

const lineText = (l, t, language) => `${l.account_no} ${Number(l.debit) ? `${t('adj.debitShort')} ${money(l.debit, language)}` : `${t('adj.creditShort')} ${money(l.credit, language)}`}`

function Confirm({ text, label, busy, onYes, onNo, t }) {
  return (
    <div className="anular" role="alertdialog" aria-label={text}>
      <p>{text}</p>
      <div className="fila">
        <button type="button" className="secundario" onClick={onNo}>{t('cancel')}</button>
        <button type="button" disabled={busy} onClick={onYes}>{label}</button>
      </div>
    </div>
  )
}

// Un error de otro año o un cambio de criterio: la misma cuenta, contra reservas y neta de impuesto
function PriorForm({ kind, company, closedYears, stockMethod, onDone, t, language }) {
  const notice = useNotice()
  const m = (v) => money(v, language)
  const [accounts, setAccounts] = useState([])
  const [f, setF] = useState({ year: closedYears.at(-1) ?? '', date: workDate(company), description: '', account_no: '', sign: '1', amount: '', rate: '25',
                               reserve: '113', later: false, release_account_no: '', release_start: '', release_months: '12' })
  // El método del almacén tiene su propia cuenta: el ERP valora con los dos métodos
  const [what, setWhat] = useState(kind === 'policy' && stockMethod ? 'stock' : 'other')
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  const set = (k) => (e) => { setF({ ...f, [k]: e.target.type === 'checkbox' ? e.target.checked : e.target.value }); setConfirming(false) }

  useEffect(() => {
    fetchAll(() => supabase.from('gl_accounts').select('id, account_no, name, name_en').eq('company_id', company.id).eq('account_type', 'posting').order('account_no'))
      .then(({ data }) => setAccounts(data ?? []))
  }, [company.id])
  const missing = (no, name) => (accounts.some((a) => a.account_no.startsWith(no)) ? [] : [{ id: no, account_no: no, name }])
  const balance = [...accounts.filter((a) => CORRECTABLE.test(a.account_no)), ...missing('480', t('rst.prepaid')), ...missing('485', t('rst.deferred'))]
  const pl = accounts.filter((a) => a.account_no.startsWith(f.sign === '1' ? '6' : '7'))

  if (closedYears.length === 0) return <p className="aviso">{t('rst.noClosedYear')}</p>
  const gross = Number(f.sign) * Math.abs(amountOf(f.amount))
  const rate = amountOf(f.rate)
  const lines = priorLines(f.account_no, gross, rate, f.reserve)
  const ready = gross !== 0 && f.account_no && f.description.trim() && f.date && f.year && (!f.later || (f.release_account_no && f.release_start && Number(f.release_months) > 0))

  async function post() {
    setBusy(true)
    const { data, error } = await supabase.rpc('prior_period_adjustment', { p: {
      company_id: company.id, kind, affected_year: Number(f.year), date: f.date, description: f.description, account_no: f.account_no, amount: gross,
      tax_rate: rate, reserve: f.reserve,
      ...(f.later ? { release_account_no: f.release_account_no, release_start: f.release_start, release_months: Number(f.release_months) } : {}) } })
    setBusy(false); setConfirming(false)
    if (error) return notice.error(error, { company })
    notice.success(doneNotice(data, t, m))
    onDone()
  }

  return (
    <div className="panel-otro-anio">
      <p className="ayuda">{t(`rst.lead.${kind}`)}</p>
      {kind === 'policy' && stockMethod && (
        <div className="opciones-modo" role="radiogroup" aria-label={t('rst.what')}>
          {['stock', 'other'].map((w) => (
            <label key={w} className={what === w ? 'opcion-modo activa' : 'opcion-modo'}>
              <input type="radio" name="que-criterio" checked={what === w} onChange={() => { setWhat(w); setConfirming(false) }} />
              <span><strong>{t(`rst.whatIs.${w}`)}</strong></span>
            </label>
          ))}
        </div>
      )}
      {what === 'stock' ? <MethodForm company={company} closedYears={closedYears} from={stockMethod} onDone={onDone} t={t} language={language} /> : (<>
        <div className="rejilla-tres">
          <label>{t('rst.year')}
            <select value={f.year} onChange={set('year')}>{closedYears.map((y) => <option key={y} value={y}>{y}</option>)}</select>
          </label>
          <label>{t('rst.date')}<input type="date" value={f.date} onChange={set('date')} /></label>
          <label>{t('rst.amount')}<input inputMode="decimal" value={f.amount} onChange={set('amount')} /></label>
        </div>
        <label>{t(`rst.description.${kind}`)}<input value={f.description} maxLength={200} onChange={set('description')} /></label>
        <div className="opciones-modo" role="radiogroup" aria-label={t('rst.direction')}>
          {['1', '-1'].map((s) => (
            <label key={s} className={f.sign === s ? 'opcion-modo activa' : 'opcion-modo'}>
              <input type="radio" name="sentido" checked={f.sign === s} onChange={() => { setF({ ...f, sign: s, release_account_no: '' }); setConfirming(false) }} />
              <span><strong>{t(s === '1' ? 'rst.up' : 'rst.down').replace('{y}', f.year)}</strong><small>{t(s === '1' ? 'rst.upHelp' : 'rst.downHelp')}</small></span>
            </label>
          ))}
        </div>
        <div className="rejilla-tres">
          <label>{t('rst.account')}
            <select value={f.account_no} onChange={set('account_no')}>
              <option value="">—</option>
              {balance.map((a) => <option key={a.id} value={a.account_no}>{a.account_no} · {accountName(a, language)}</option>)}
            </select>
          </label>
          <label>{t('rst.reserve')}
            <select value={f.reserve} onChange={set('reserve')}>{['113', '121'].map((r) => <option key={r} value={r}>{t(`rst.reserveIs.${r}`)}</option>)}</select>
          </label>
          <label>{t('rst.rate')}<input inputMode="decimal" value={f.rate} onChange={set('rate')} /></label>
        </div>
        <label className="casilla"><input type="checkbox" checked={f.later} onChange={set('later')} /> {t('rst.later')}</label>
        {f.later && (
          <div className="rejilla-tres">
            <label>{t(f.sign === '1' ? 'adj.expenseAccount' : 'adj.incomeAccount')}
              <select value={f.release_account_no} onChange={set('release_account_no')}>
                <option value="">—</option>
                {pl.map((a) => <option key={a.id} value={a.account_no}>{a.account_no} · {accountName(a, language)}</option>)}
              </select>
            </label>
            <label>{t('rst.start')}<input type="date" value={f.release_start} onChange={set('release_start')} /></label>
            <label>{t('rst.months')}<input inputMode="numeric" value={f.release_months} onChange={set('release_months')} /></label>
          </div>
        )}
        {lines.length > 0 && (
          <p className="vista-asiento" role="status">
            <span>{t('adj.previewEntry')} {lines.map((l) => lineText(l, t, language)).join(' · ')}</span>
            <span>{t('rst.plSame')}</span>
            {f.later && Number(f.release_months) > 0 && <span>{t('rst.laterPreview').replace('{m}', m(Math.abs(gross) / Number(f.release_months)))}</span>}
          </p>
        )}
        <p className="ayuda">{t('rst.pending')}</p>
        {!confirming && <button type="button" disabled={!ready} onClick={() => setConfirming(true)}>{t(`rst.post.${kind}`)}</button>}
        {confirming && <Confirm t={t} busy={busy} label={t(`rst.post.${kind}`)} onYes={post} onNo={() => setConfirming(false)}
          text={t('rst.confirm').replace('{n}', m(Math.abs(taxEffect(gross, rate).net))).replace('{r}', f.reserve)
            .replace('{t}', m(Math.abs(taxEffect(gross, rate).tax))).replace('{a}', taxAccount(gross)).replace('{y}', f.year)} />}
      </>)}
    </div>
  )
}

// El aviso de «hecho», con lo que conviene saber (en un año con pérdidas, ese impuesto no se paga)
function doneNotice(d, t, m) {
  const lines = [t('rst.doneLine').replace('{c}', d.code).replace('{n}', m(Math.abs(d.net))).replace('{e}', d.entry_no ?? '—')]
  for (const w of d.warnings ?? []) lines.push(`⚠ ${t(`rst.warn.${w.code}`).replace('{y}', w.year).replace('{m}', m(w.tax))}`)
  return { title: t(`rst.done.${d.kind}`), lines }
}

// El método del almacén: la base de datos lo valora con los dos y enseña la diferencia
function MethodForm({ company, closedYears, from, onDone, t, language }) {
  const notice = useNotice()
  const m = (v) => money(v, language)
  const date = `${Math.max(...closedYears) + 1}-01-01`
  const to = from === 'fifo' ? 'average' : 'fifo'
  const [v, setV] = useState(null)
  const [error, setError] = useState('')
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  useEffect(() => {
    supabase.rpc('inventory_method_preview', { p_company: company.id, p_date: date, p_method: to })
      .then(({ data, error: e }) => { if (e) setError(e.message); else setV(data) })
  }, [company.id, date, to])

  async function post() {
    setBusy(true)
    const { data, error: e } = await supabase.rpc('inventory_method_change', { p_company: company.id, p_date: date, p_method: to })
    setBusy(false); setConfirming(false)
    if (e) return notice.error(e, { company })
    notice.success(doneNotice(data, t, m))
    onDone()
  }
  const name = (k) => t(`stock.method.${k}`)
  if (error) return <ErrorBox error={error} company={company} />
  if (!v) return <p className="ayuda">{t('loadingData')}…</p>
  return (
    <>
      <p>{t('rst.method.lead').replace('{a}', name(from)).replace('{b}', name(to)).replace('{d}', shortDate(date))}</p>
      <div className="tabla-ancha" tabIndex={0} role="region" aria-label={t('rst.whatIs.stock')}>
        <table>
          <thead><tr><th scope="col">{t('rst.method.material')}</th><th scope="col" className="num">{name(from)}</th><th scope="col" className="num">{name(to)}</th>
            <th scope="col" className="num">{t('rst.method.difference')}</th></tr></thead>
          <tbody>{v.materials.map((x) => (
            <tr key={x.code}><td>{(language === 'en' && x.name_en) || x.name}</td><td className="num">{m(x.old_value)}</td><td className="num">{m(x.new_value)}</td>
              <td className="num">{m(x.difference)}</td></tr>))}</tbody>
        </table>
      </div>
      <p className="vista-asiento" role="status"><span>{t('rst.method.net').replace('{g}', m(v.gross)).replace('{t}', m(v.tax)).replace('{n}', m(v.net))}</span><span>{t('rst.plSame')}</span></p>
      {!confirming && <button type="button" onClick={() => setConfirming(true)}>{t('rst.post.policy')}</button>}
      {confirming && <Confirm t={t} busy={busy} label={t('rst.post.policy')} onYes={post} onNo={() => setConfirming(false)}
        text={t('rst.method.confirm').replace('{b}', name(to)).replace('{n}', m(v.net))} />}
    </>
  )
}

// Vida útil o valor residual de un inmovilizado: cambia la cuota futura; lo ya amortizado no se toca
function EstimateForm({ company, onDone, t, language }) {
  const notice = useNotice()
  const m = (v) => money(v, language)
  const [assets, setAssets] = useState([])
  const [f, setF] = useState({ asset_id: '', date: `${workDate(company).slice(0, 4)}-01-01`, years: '', residual: '', reason: '' })
  const [v, setV] = useState(null)
  const [error, setError] = useState('')
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  const set = (k) => (e) => { setF({ ...f, [k]: e.target.value }); setConfirming(false); setV(null); setError('') }
  useEffect(() => {
    supabase.from('fixed_assets').select('id, code, name, useful_life_months, residual_value').eq('company_id', company.id).eq('status', 'active').order('code')
      .then(({ data }) => setAssets(data ?? []))
  }, [company.id])

  const months = f.years ? Math.round(amountOf(f.years) * 12) : null
  const p = { asset_id: f.asset_id, date: f.date, ...(months ? { new_life_months: months } : {}), ...(f.residual !== '' ? { new_residual: amountOf(f.residual) } : {}) }
  const key = f.asset_id && f.date && (months || f.residual !== '') ? JSON.stringify(p) : ''
  useEffect(() => {
    if (!key) return
    let alive = true
    const timer = setTimeout(() => supabase.rpc('estimate_change_preview', { p: JSON.parse(key) })
      .then(({ data, error: e }) => { if (alive) { setError(e?.message ?? ''); setV(e ? null : data) } }), 350)
    return () => { alive = false; clearTimeout(timer) }
  }, [key])

  async function post() {
    setBusy(true)
    const { data, error: e } = await supabase.rpc('estimate_change', { p: { ...p, reason: f.reason } })
    setBusy(false); setConfirming(false)
    if (e) return notice.error(e, { company })
    notice.success({ title: t('rst.done.estimate'), lines: [t('rst.est.doneLine').replace('{a}', data.name).replace('{o}', m(data.old_monthly)).replace('{n}', m(data.new_monthly))] })
    onDone()
  }
  const asset = assets.find((a) => a.id === f.asset_id)
  const yearsText = (n) => (Number(n) / 12).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { maximumFractionDigits: 1 })
  return (
    <div className="panel-otro-anio">
      <p className="ayuda">{t('rst.lead.estimate')}</p>
      <div className="rejilla-tres">
        <label>{t('rst.est.asset')}
          <select value={f.asset_id} onChange={set('asset_id')}><option value="">—</option>{assets.map((a) => <option key={a.id} value={a.id}>{a.code} · {a.name}</option>)}</select>
        </label>
        <label>{t('rst.est.date')}<input type="date" value={f.date} onChange={set('date')} /></label>
        <label>{t('rst.est.life')}<input inputMode="decimal" value={f.years} placeholder={asset ? yearsText(asset.useful_life_months) : ''} onChange={set('years')} /></label>
        <label>{t('rst.est.residual')}<input inputMode="decimal" value={f.residual} placeholder={asset ? String(asset.residual_value) : ''} onChange={set('residual')} /></label>
      </div>
      <label>{t('rst.est.reason')}<input value={f.reason} maxLength={200} onChange={set('reason')} /></label>
      <ErrorBox error={error} company={company} />
      {v && (
        <p className="vista-asiento" role="status">
          <span>{t('rst.est.left').replace('{n}', m(v.net_value)).replace('{q}', yearsText(v.months_left))}</span>
          <span>{t('rst.est.quota').replace('{o}', m(v.old_monthly)).replace('{n}', m(v.new_monthly)).replace('{y}', m(v.new_yearly))}</span>
          <span>{t('rst.est.past')}</span>
        </p>
      )}
      {!confirming && <button type="button" disabled={!v || !f.reason.trim()} onClick={() => setConfirming(true)}>{t('rst.post.estimate')}</button>}
      {confirming && v && <Confirm t={t} busy={busy} label={t('rst.post.estimate')} onYes={post} onNo={() => setConfirming(false)}
        text={t('rst.est.confirm').replace('{a}', v.name).replace('{o}', m(v.old_monthly)).replace('{n}', m(v.new_monthly)).replace('{d}', shortDate(v.date))} />}
    </div>
  )
}

// Lo ya hecho: cada corrección con su asiento, lo que queda por repartir y cómo deshacerla
function History({ company, data, readOnly, onDone, t, language }) {
  const notice = useNotice()
  const m = (v) => money(v, language)
  const [ask, setAsk] = useState(null)   // { id, what: 'undo' | 'release' | 'undoEstimate' }
  const [date, setDate] = useState(() => workDate(company))
  const [busy, setBusy] = useState(false)
  async function run(fn, args, title) {
    setBusy(true)
    const { data: d, error } = await supabase.rpc(fn, args)
    setBusy(false); setAsk(null)
    if (error) return notice.error(error, { company })
    notice.success({ title, lines: fn === 'prior_period_release' ? [t('rst.released').replace('{n}', d.months).replace('{m}', m(d.amount)).replace('{e}', d.release_entry_no)] : [] })
    onDone()
  }
  if (data.adjustments.length + data.estimates.length === 0) return null
  return (
    <>
      <h3>{t('rst.history')}</h3>
      <ul className="lista-activos correcciones">
        {data.adjustments.map((a) => (
          <li key={a.id}>
            <strong>{a.code} · {a.description}</strong>
            <span>{t(`rst.kind.${a.kind}`)} · {t('rst.ofYear').replace('{y}', a.affected_year)} · {shortDate(a.date)}
              {a.entry_no && <> · {t('fa.entry')} <Link to={companyPath(company.id, `asiento/${a.entry_year}/${a.entry_no}`)} className="num-asiento">{a.entry_no}</Link></>}
              {a.status === 'cancelled' && <> · <span className="insignia cerrado">{t('adj.status.cancelled')}</span></>}</span>
            <ul className="lineas-correccion">{a.lines.map((l) => (
              <li key={l.account_no}><span><span className="codigo">{l.account_no}</span> {l.name}</span>
                <span className="num">{Number(l.debit) ? `${m(l.debit)} ${t('adj.debitShort')}` : `${m(l.credit)} ${t('adj.creditShort')}`}</span></li>))}</ul>
            {a.status === 'active' && a.release && (
              <span>{t('rst.progress').replace('{d}', a.release.done_months).replace('{n}', a.release.months).replace('{m}', m(a.release.done)).replace('{p}', m(a.release.pending)).replace('{a}', a.release.account_no)}</span>)}
            {a.status === 'active' && a.warnings.map((w) => <span key={w.code} className="aviso">⚠ {t(`rst.warn.${w.code}`).replace('{y}', w.year).replace('{m}', m(w.tax))}</span>)}
            {!readOnly && a.status === 'active' && ask?.id !== a.id && (
              <span className="acciones">
                {a.release && Number(a.release.pending) > 0 && <button type="button" className="secundario" onClick={() => setAsk({ id: a.id, what: 'release' })}>{t('rst.release')}</button>}
                <button type="button" className="secundario" onClick={() => setAsk({ id: a.id, what: 'undo' })}>↶ {t('adj.undo')}</button>
              </span>)}
            {ask?.id === a.id && ask.what === 'release' && (
              <div className="anular" role="alertdialog" aria-label={t('rst.release')}>
                <label>{t('rst.releaseUntil')}<input type="date" value={date} onChange={(e) => setDate(e.target.value)} /></label>
                <div className="fila">
                  <button type="button" className="secundario" onClick={() => setAsk(null)}>{t('cancel')}</button>
                  <button type="button" disabled={busy || !date} onClick={() => run('prior_period_release', { p_correction: a.id, p_date: date }, t('rst.releasedTitle'))}>{t('rst.release')}</button>
                </div>
              </div>)}
            {ask?.id === a.id && ask.what === 'undo' && <Confirm t={t} busy={busy} label={t('adj.undo')} text={t('rst.undoConfirm').replace('{c}', a.code)}
              onNo={() => setAsk(null)} onYes={() => run('undo_prior_period_adjustment', { p_correction: a.id }, t('rst.undone'))} />}
          </li>
        ))}
        {data.estimates.map((c) => (
          <li key={c.id}>
            <strong>{c.asset} · {c.name} · {t('rst.kind.estimate')}</strong>
            <span>{shortDate(c.date)} · {c.reason}</span>
            <span>{t('rst.est.quotaShort').replace('{o}', m(c.old_monthly)).replace('{n}', m(c.new_monthly))}</span>
            {!readOnly && ask?.id !== c.id && <span className="acciones"><button type="button" className="secundario" onClick={() => setAsk({ id: c.id, what: 'undo' })}>↶ {t('adj.undo')}</button></span>}
            {ask?.id === c.id && <Confirm t={t} busy={busy} label={t('adj.undo')} text={t('rst.undoConfirm').replace('{c}', c.name)}
              onNo={() => setAsk(null)} onYes={() => run('undo_estimate_change', { p_change: c.id }, t('rst.undone'))} />}
          </li>
        ))}
      </ul>
    </>
  )
}
