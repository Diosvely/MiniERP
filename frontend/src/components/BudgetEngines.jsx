import { useEffect, useState } from 'react'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { monthLabel } from '../costs'
import { monthNames } from '../reportPeriod'
import { supabase } from '../supabase'
import { useNotice } from '../notice'
import { COMMON, FIELDS, FIXED_KINDS, LISTS, MONTHS, PAYROLL, PER, invalidForm, invalidValue, pygRows, toAssumptions, toForm } from '../budgetEngines'
import { canWriteIn, intText, pctText, useRpc } from '../retailKit'
import { Confirm, Figure } from './Retail'
import BudgetCashChart from './BudgetCashChart'
import ErrorBox from './ErrorBox'
import Loading from './Loading'

// v0.97.0 · PRESUPUESTO GENERAL POR MOTORES (ADR 0108): el presupuesto de un negocio que no es una fábrica. Cuatro pestañas:
// las hipótesis que se escriben, la cuenta de resultados mes a mes, la tesorería (con el mes más bajo marcado) y el balance
// previsto a fin de cada mes. Todo lo calcula SQL (0136); guardar y recalcular piden confirmación. No crea asientos.
const TABS = ['assumptions', 'pyg', 'cash', 'balance']
const lastDay = (y, m) => new Date(Date.UTC(y, m, 0)).toISOString().slice(0, 10)
const nameIn = (x, language) => (language === 'en' && x?.name_en ? x.name_en : x?.name)

export default function BudgetEngines({ company, readOnly, engine, data, year, onYear, onSaved }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const saved = data.model?.year === year && data.engine === engine ? data : null
  const [tab, setTab] = useState(saved ? 'pyg' : 'assumptions')
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  const canWrite = canWriteIn(company, readOnly)
  const m = (v) => money(v, language)

  async function send(fn, args, key) {
    setBusy(true)
    const { data: d, error } = await supabase.rpc(fn, args)
    setBusy(false); setConfirming(false)
    if (error) { notice.error(error, { company }); return false }
    notice.success({ title: t(`bm.${key}`).replace('{y}', d.year), lines: [t('bm.noEntries')] })
    onSaved(d.year); setTab('pyg')
    return true
  }
  const save = (assumptions) => send('save_budget_model', { p: { company_id: company.id, year, engine, assumptions } }, 'saved')
  const low = saved?.cash.lowest
  const need = Number(saved?.cash.max_need ?? 0) > 0

  return (
    <>
      <section className="tarjeta ancho presupuesto-motor">
        <div className="escandallo-cabecera">
          <div>
            <h2>{t('bm.title')} {year}</h2>
            <p className="ayuda">{t(`bm.engineHelp.${engine}`)}</p>
          </div>
          <div className="fila">
            <label>{t('bm.year')}
              <select value={year} onChange={(e) => onYear(Number(e.target.value))}>
                {[...new Set([...data.years.map((x) => x.year), year, Math.max(year, ...data.years.map((x) => x.year)) + 1])].sort().map((y) => (
                  <option key={y} value={y}>{data.years.some((x) => x.year === y) ? y : t('bm.newYear').replace('{y}', y)}</option>))}
              </select>
            </label>
          </div>
        </div>
        <p className="aviso-suave"><strong>{t('bm.label')}</strong> {t('bm.labelHelp')}</p>
        {saved
          ? <div className="comercio-cifras">
              <Figure label={t('bm.kpi.income')} value={`${m(saved.months.reduce((a, x) => a + Number(x.income), 0))} €`} />
              <Figure label={t('bm.kpi.result')} value={`${m(saved.result.before_tax)} €`} help={t('bm.kpi.resultHelp').replace('{a}', m(saved.result.after_tax))} />
              <Figure label={t(need ? 'bm.kpi.need' : 'bm.kpi.lowest')} value={`${m(need ? saved.cash.max_need : low.amount)} €`} tone={need ? 'alerta' : ''}
                help={t(need ? 'bm.kpi.needHelp' : 'bm.kpi.lowestHelp').replace('{m}', monthLabel(year, low.month, language))} />
            </div>
          : <p>{t('bm.none').replace('{y}', year)}</p>}
        <div className="pestanas pestanas-presupuesto no-imprimir" role="tablist" aria-label={t('bm.title')}>
          {TABS.map((k) => (
            <button key={k} type="button" role="tab" aria-selected={tab === k} className={tab === k ? 'activa' : ''} disabled={!saved && k !== 'assumptions'} onClick={() => setTab(k)}>{t(`bm.tab.${k}`)}</button>))}
        </div>
        {saved && tab !== 'assumptions' && canWrite && (confirming
          ? <Confirm busy={busy} label={t('bm.rebuild')} text={t('bm.rebuildConfirm')} onCancel={() => setConfirming(false)} onOk={() => send('budget_build', { p_model: saved.model.id }, 'rebuilt')} />
          : <button type="button" className="secundario boton-corto no-imprimir" onClick={() => setConfirming(true)}>↻ {t('bm.rebuild')}</button>)}
      </section>
      {tab === 'assumptions' && (saved
        ? <Assumptions key={saved.model.updated_at} engine={engine} start={saved.model.assumptions} names={saved.names} year={year} canWrite={canWrite} busy={busy} onSave={save} />
        : <NewModel company={company} engine={engine} year={year} canWrite={canWrite} busy={busy} onSave={save} />)}
      {saved && tab === 'pyg' && <Pyg data={saved} engine={engine} />}
      {saved && tab === 'cash' && <Cash data={saved} year={year} />}
      {saved && tab === 'balance' && <Balance key={saved.model.built_at} company={company} data={saved} year={year} />}
    </>
  )
}

// Un año sin presupuesto: se empieza con lo que la empresa ya tiene del año anterior
function NewModel({ company, engine, year, ...rest }) {
  const { data, error, loaded } = useRpc('budget_model_defaults', { p_company: company.id, p_year: year, p_engine: engine }, [company.id, year, engine])
  if (error) return <section className="tarjeta ancho"><ErrorBox error={error} company={company} /></section>
  if (!loaded) return <Loading />
  return <Assumptions key={`${engine}-${year}`} engine={engine} start={data} names={{}} year={year} fresh {...rest} />
}

// ---------------------------------------------------------------------------------------------------------------------
// LAS HIPÓTESIS
function NumberBox({ value, field, label, disabled, onChange }) {
  return <input type="text" inputMode="decimal" className={`corto ${invalidValue(value, field) ? 'invalido' : ''}`} value={value} disabled={disabled} aria-label={label}
    aria-invalid={invalidValue(value, field)} onChange={(e) => onChange(e.target.value)} />
}

function Assumption({ field, value, disabled, onChange }) {
  const { t, language } = useI18n()
  const label = t(`bm.f.${field.key}`), unit = ['pct', 'eur', 'days'].includes(field.unit) ? t(`bm.unit.${field.unit}`) : ''
  const byMonth = Array.isArray(value), names = monthNames(language)
  return (
    <div className={`hipotesis ${byMonth ? 'por-meses' : ''}`}>
      <span className="nombre">{label}</span>
      {byMonth
        ? <div className="doce">{MONTHS.map((n) => (
            <label key={n}>{names[n - 1]}
              <NumberBox value={value[n - 1]} field={field} disabled={disabled} label={`${label}, ${names[n - 1]}`} onChange={(v) => onChange(value.map((x, i) => (i === n - 1 ? v : x)))} />
            </label>))}</div>
        : <span className="valor"><NumberBox value={value} field={field} disabled={disabled} label={label} onChange={onChange} /> {unit}</span>}
      {field.monthly && !disabled && (
        <button type="button" className="enlace" onClick={() => onChange(byMonth ? value[0] : MONTHS.map(() => value))}>{t(byMonth ? 'bm.oneValue' : 'bm.byMonth')}</button>)}
    </div>
  )
}

function Assumptions({ engine, start, names, year, fresh, canWrite, busy, onSave }) {
  const { t, language } = useI18n()
  const [form, setForm] = useState(() => toForm(engine, start, language))
  const [dirty, setDirty] = useState(Boolean(fresh))
  const [confirming, setConfirming] = useState(false)
  const change = (part) => { setForm((x) => ({ ...x, ...part })); setDirty(true) }
  const list = LISTS[engine], bad = invalidForm(engine, form)
  const setRow = (key, i, field, v) => change({ [key]: form[key].map((r, j) => (j === i ? { ...r, [field]: v } : r)) })
  const drop = (key, i) => change({ [key]: form[key].filter((_, j) => j !== i) })
  const rowName = (r) => nameIn(r, language) ?? nameIn(names?.[r.code], language) ?? r.code
  // el IGIC de una compra, la retención y el plazo solo tienen sentido en un gasto con factura
  const hidden = (r, k) => (k === 'tax' || k === 'withholding' || k === 'days') && r.kind !== 'cost'
  return (
    <section className="tarjeta ancho hipotesis-presupuesto">
      <h2>{t('bm.tab.assumptions')}</h2>
      <p className="ayuda">{t(fresh ? 'bm.freshHelp' : 'bm.assumptionsHelp').replaceAll('{y}', year - 1)}</p>
      <h3>{t(`bm.income.${engine}`)}</h3>
      <p className="ayuda">{t(`bm.incomeHelp.${engine}`).replaceAll('{y}', year - 1)}</p>
      <div className="hipotesis-lista">
        {FIELDS[engine].map((x) => <Assumption key={x.key} field={x} value={form.values[x.key]} disabled={!canWrite} onChange={(v) => change({ values: { ...form.values, [x.key]: v } })} />)}
        {form.invoiceDays != null && (
          <div className="hipotesis"><span className="nombre">{t('bm.f.invoice_days')}</span>
            <span className="valor"><input type="text" className="corto" value={form.invoiceDays} disabled={!canWrite} aria-label={t('bm.f.invoice_days')} onChange={(e) => change({ invoiceDays: e.target.value })} /></span></div>)}
      </div>
      {list && (form.list.length > 0 || list.add) && (
        <>
          <h3>{t(`bm.list.${list.key}`)}</h3>
          {form.list.length > 0 && <div className="tabla-ancha">
            <table className="tabla-costes tabla-hipotesis">
              <thead><tr><th>{t('bm.name')}</th>{list.fields.map((x) => <th key={x.key} className="num">{t(`bm.f.${x.key}`)}{x.unit === 'pct' ? ' (%)' : x.unit === 'eur' ? ' (€)' : ''}</th>)}{list.add && canWrite && <th></th>}</tr></thead>
              <tbody>
                {form.list.map((r, i) => (
                  <tr key={i}>
                    <th scope="row">{list.add
                      ? <input type="text" value={r.name ?? ''} disabled={!canWrite} aria-label={t('bm.name')} onChange={(e) => change({ list: form.list.map((x, j) => (j === i ? { ...x, name: e.target.value, name_en: undefined } : x)) })} />
                      : rowName(r)}</th>
                    {list.fields.map((x) => <td key={x.key} className="num"><NumberBox value={r[x.key]} field={x} disabled={!canWrite} label={`${rowName(r)}: ${t(`bm.f.${x.key}`)}`} onChange={(v) => setRow('list', i, x.key, v)} /></td>)}
                    {list.add && canWrite && <td><button type="button" className="enlace" onClick={() => drop('list', i)}>{t('bm.remove')}</button></td>}
                  </tr>))}
              </tbody>
            </table>
          </div>}
          {list.add && canWrite && <button type="button" className="secundario boton-corto" onClick={() => change({ list: [...form.list, { ...Object.fromEntries(list.fields.map((x) => [x.key, ''])),
            code: `N${form.list.reduce((a, r) => Math.max(a, Number(/^N(\d+)$/.exec(r.code)?.[1] ?? 0)), 0) + 1}`, name: '' }] })}>+ {t('bm.addContract')}</button>}
        </>)}
      <h3>{t('bm.fixed')}</h3>
      <p className="ayuda">{t('bm.fixedHelp')}</p>
      <div className="tabla-ancha">
        <table className="tabla-costes tabla-hipotesis">
          <thead><tr><th>{t('bm.name')}</th><th>{t('bm.kindCol')}</th><th className="num">{t('bm.f.amount')} (€)</th><th>{t('bm.perCol')}</th><th className="num">{t('bm.f.growth')} (%)</th><th className="num">{t('bm.f.tax')} (%)</th>
            <th className="num">{t('bm.f.withholding')} (%)</th><th className="num">{t('bm.f.days')}</th>{engine === 'hotel' && <th>{t('bm.below')}</th>}{canWrite && <th></th>}</tr></thead>
          <tbody>
            {form.fixed.map((r, i) => (
              <tr key={i}>
                <th scope="row"><input type="text" value={nameIn(r, language) ?? ''} disabled={!canWrite} aria-label={t('bm.name')}
                  onChange={(e) => change({ fixed: form.fixed.map((x, j) => (j === i ? { ...x, name: e.target.value, name_en: undefined } : x)) })} /></th>
                <td><select value={r.kind} disabled={!canWrite} aria-label={t('bm.kindCol')} onChange={(e) => setRow('fixed', i, 'kind', e.target.value)}>{FIXED_KINDS.map((k) => <option key={k} value={k}>{t(`bm.kind.${k}`)}</option>)}</select></td>
                <td className="num">{Array.isArray(r.amount) ? t('bm.byMonth') : <NumberBox value={r.amount} field={{ key: 'amount', unit: 'eur' }} disabled={!canWrite} label={`${r.name}: ${t('bm.f.amount')}`} onChange={(v) => setRow('fixed', i, 'amount', v)} />}</td>
                <td><select value={r.per} disabled={!canWrite} aria-label={t('bm.perCol')} onChange={(e) => setRow('fixed', i, 'per', e.target.value)}>{PER.map((k) => <option key={k} value={k}>{t(`bm.per.${k}`)}</option>)}</select></td>
                {[['growth', 'pct'], ['tax', 'pct'], ['withholding', 'pct'], ['days', 'days']].map(([k, unit]) => (
                  <td key={k} className="num">{hidden(r, k) ? '—' : <NumberBox value={r[k]} field={{ key: k, unit }} disabled={!canWrite} label={`${r.name}: ${t(`bm.f.${k}`)}`} onChange={(v) => setRow('fixed', i, k, v)} />}</td>))}
                {engine === 'hotel' && <td><input type="checkbox" checked={Boolean(r.below)} disabled={!canWrite} aria-label={`${r.name}: ${t('bm.below')}`} onChange={(e) => setRow('fixed', i, 'below', e.target.checked)} /></td>}
                {canWrite && <td><button type="button" className="enlace" onClick={() => drop('fixed', i)}>{t('bm.remove')}</button></td>}
              </tr>))}
          </tbody>
        </table>
      </div>
      {canWrite && <button type="button" className="secundario boton-corto" onClick={() => change({ fixed: [...form.fixed, { name: '', kind: 'cost', per: 'month', amount: '', growth: '', tax: '', withholding: '', days: '' }] })}>+ {t('bm.addFixed')}</button>}
      <h3>{t('bm.taxes')}</h3>
      <p className="ayuda">{t('bm.taxesHelp')}</p>
      <div className="hipotesis-lista">
        {PAYROLL.map((x) => <Assumption key={x.key} field={x} value={form.payroll[x.key]} disabled={!canWrite} onChange={(v) => change({ payroll: { ...form.payroll, [x.key]: v } })} />)}
        {COMMON.map((x) => <Assumption key={x.key} field={x} value={form.values[x.key]} disabled={!canWrite} onChange={(v) => change({ values: { ...form.values, [x.key]: v } })} />)}
      </div>
      {bad && dirty && <p className="aviso-suave">{t('bm.invalid')}</p>}
      {canWrite && dirty && (confirming
        ? <Confirm busy={busy} label={t('bm.save')} text={t('bm.saveConfirm').replace('{y}', year)} onCancel={() => setConfirming(false)}
            onOk={async () => { await onSave(toAssumptions(engine, form)); setConfirming(false) }} />
        : <div className="fila">
            {!fresh && <button type="button" className="secundario" onClick={() => { setForm(toForm(engine, start, language)); setDirty(false) }}>{t('cancel')}</button>}
            <button type="button" disabled={bad} onClick={() => setConfirming(true)}>{t('bm.save')}</button>
          </div>)}
    </section>
  )
}

// ---------------------------------------------------------------------------------------------------------------------
// LA CUENTA DE RESULTADOS, MES A MES
function Pyg({ data, engine }) {
  const { t, language } = useI18n()
  const [detail, setDetail] = useState(false)
  const m = (v) => money(v, language), names = monthNames(language)
  const rows = pygRows(data.rows, detail)
  const total = (k) => data.months.reduce((a, x) => a + Number(x[k]), 0)
  const label = (r) => {
    const own = language === 'en' && r.label_en ? r.label_en : r.label
    if (r.section === 'fixed') return own
    const what = t(`bm.row.${r.concept}`)
    return own ? `${what} · ${own}` : what
  }
  const line = (r) => <tr key={r.key}><th scope="row">{label(r)}</th>{r.months.map((v, i) => <td key={i} className="num">{v === 0 ? '—' : m(v)}</td>)}<td className="num"><strong>{m(r.total)}</strong></td></tr>
  const totals = (k, cls) => <tr className={cls}><th scope="row">{t(`bm.sum.${k}`)}</th>{data.months.map((x) => <td key={x.month} className="num">{m(x[k])}</td>)}<td className="num"><strong>{m(total(k))}</strong></td></tr>
  const part = (section, below) => rows.filter((r) => r.section === section && (below == null || r.below === below))
  const hotel = engine === 'hotel', k = data.kpis ?? []
  const nights = k.reduce((a, x) => a + Number(x.nights), 0), available = k.reduce((a, x) => a + Number(x.available), 0), gop = k.reduce((a, x) => a + Number(x.gop), 0)
  const rooms = Number(data.rows.find((r) => r.concept === 'rooms')?.total ?? 0)
  return (
    <section className="tarjeta ancho">
      <h2>{t('bm.pygTitle').replace('{y}', data.model.year)}</h2>
      <p className="ayuda">{t('bm.pygHelp')}</p>
      <label className="casilla casilla-detalle no-imprimir"><input type="checkbox" checked={detail} onChange={(e) => setDetail(e.target.checked)} /> {t('bm.detail')}</label>
      <div className="tabla-ancha">
        <table className="tabla-costes rejilla-presupuesto pyg meses-fijos">
          <thead><tr><th></th>{names.map((n) => <th key={n} className="num">{n}</th>)}<th className="num">{t('bm.yearCol')}</th></tr></thead>
          <tbody>
            {part('income').map(line)}
            {totals('income', 'subtotal')}
            {part('variable').map(line)}
            {totals('margin', 'subtotal')}
            {part('fixed', hotel ? false : null).map(line)}
            {hotel && <tr className="subtotal"><th scope="row">{t('bm.sum.gop')}</th>{k.map((x) => <td key={x.month} className="num">{m(x.gop)}</td>)}<td className="num"><strong>{m(gop)}</strong></td></tr>}
            {hotel && part('fixed', true).map(line)}
            {totals('result', 'total')}
          </tbody>
          {hotel && <tbody>
            <tr><th scope="row">{t('bm.hotel.nights')}</th>{k.map((x) => <td key={x.month} className="num">{intText(x.nights, language)}</td>)}<td className="num"><strong>{intText(nights, language)}</strong></td></tr>
            <tr><th scope="row">{t('bm.hotel.gopPct')}</th>{k.map((x) => <td key={x.month} className="num">{pctText(x.gop_pct, language)}</td>)}<td className="num"><strong>{pctText(gop / total('income') * 100, language)}</strong></td></tr>
            <tr><th scope="row">{t('bm.hotel.revpar')}</th>{k.map((x) => <td key={x.month} className="num">{m(x.revpar)}</td>)}<td className="num"><strong>{m(rooms / available)}</strong></td></tr>
          </tbody>}
        </table>
      </div>
      <p>{t('bm.taxLine').replace('{a}', m(data.result.before_tax)).replace('{t}', m(data.result.tax)).replace('{b}', m(data.result.after_tax))}</p>
      <p className="nota-fuente">{t(hotel ? 'bm.gopNote' : 'bm.pygNote')}</p>
    </section>
  )
}

// ---------------------------------------------------------------------------------------------------------------------
// LA TESORERÍA
const IN = ['customers', 'retentions', 'outlays']
const OUT = ['suppliers', 'services', 'refunds', 'retentions', 'outlays', 'payroll_net', 'social_security', 'igic', 'irpf', 'corporate_tax', 'customers']
function Cash({ data, year }) {
  const { t, language } = useI18n()
  const m = (v) => money(v, language), names = monthNames(language)
  const { months, lowest, max_need: need, first_need: first } = data.cash
  const monthName = (_, n) => names[n - 1]
  const taxText = (x) => (x.taxes ?? []).map((tx) => t(`cost.mb.cash.tax_${tx.kind}`).replace('{q}', t(`cost.mb.q${tx.quarter}`))).join(' · ')
  const mark = (x) => `num ${x.lowest ? 'mes-minimo' : ''}`
  const flow = (side, keys) => keys.filter((k) => months.some((x) => Number(x[side]?.[k] ?? 0) !== 0)).map((k) => (
    <tr key={`${side}-${k}`}><th scope="row">{t(`bm.cash.${side}.${k}`)}</th>{months.map((x) => <td key={x.month} className={mark(x)}>{Number(x[side]?.[k] ?? 0) === 0 ? '—' : m(x[side][k])}</td>)}</tr>))
  const short = Number(need) > 0
  return (
    <section className="tarjeta ancho">
      <h2>{t('bm.cashTitle').replace('{y}', year)}</h2>
      <p className="ayuda">{t('bm.cashHelp')}</p>
      <p className={short ? 'necesidad' : 'formula'}>{t(short ? 'bm.cashNeed' : 'bm.cashEnough').replace('{f}', monthLabel(year, first ?? 1, language)).replace('{m}', monthLabel(year, lowest.month, language)).replace('{a}', m(short ? need : lowest.amount))}</p>
      <div className="tabla-ancha">
        <table className="tabla-costes rejilla-presupuesto pyg meses-fijos">
          <thead><tr><th></th>{months.map((x) => <th key={x.month} className={mark(x)}>{names[x.month - 1]}{x.lowest && <small className="bloque">▼ {t('bm.lowestTag')}</small>}</th>)}</tr></thead>
          <tbody>
            <tr><th scope="row">{t('bm.cash.opening')}</th>{months.map((x) => <td key={x.month} className={mark(x)}>{m(x.opening)}</td>)}</tr>
            {flow('in', IN)}
            <tr className="subtotal"><th scope="row">{t('bm.cash.collections')}</th>{months.map((x) => <td key={x.month} className={mark(x)}>{m(x.collections)}</td>)}</tr>
            {flow('out', OUT)}
            <tr className="subtotal"><th scope="row">{t('bm.cash.payments')}</th>{months.map((x) => <td key={x.month} className={mark(x)}>{m(x.payments)}</td>)}</tr>
            <tr className="total"><th scope="row">{t('bm.cash.final')}</th>{months.map((x) => <td key={x.month} className={mark(x)}>{Number(x.financing_need) > 0
              ? <span className="necesidad">{m(x.financing_need)}<small className="bloque">{t('cost.mb.cash.need')}</small></span> : m(x.cash)}</td>)}</tr>
          </tbody>
        </table>
      </div>
      <BudgetCashChart months={months} monthName={monthName} taxText={taxText} id="grafico-tesoreria-motor" />
      <ul className="lista-ayuda">
        <li><strong>{t('bm.noInstallments')}</strong></li>
        <li>{t('bm.cashNotes.profit')}</li>
        <li>{t('bm.cashNotes.interest')}</li>
        <li>{t('bm.cashNotes.opening').replace('{y}', year - 1)}</li>
      </ul>
    </section>
  )
}

// ---------------------------------------------------------------------------------------------------------------------
// EL BALANCE PREVISTO
function Balance({ company, data, year }) {
  const { t, language } = useI18n()
  const [month, setMonth] = useState(12)
  const [state, setState] = useState({ balance: data.balance, error: '' })
  useEffect(() => {
    let alive = true
    supabase.rpc('budget_balance', { p_model: data.model.id, p_date: lastDay(year, month) }).then(({ data: d, error }) => {
      if (alive) setState((s) => (error ? { ...s, error: error.message } : { balance: d, error: '' }))
    })
    return () => { alive = false }
  }, [data.model.id, year, month])
  const m = (v) => money(v, language), names = monthNames(language), b = state.balance
  const sum = (rows, k) => rows.reduce((a, x) => a + Number(x[k]), 0)
  const table = (title, rows, extra) => (
    <table className="tabla-costes balance-previsto">
      <thead><tr><th>{title}</th><th className="num">{shortDate(`${year - 1}-12-31`)}</th><th className="num">{shortDate(b.date)}</th></tr></thead>
      <tbody>
        {rows.map((x) => <tr key={x.item} className={x.item === 'financing_need' ? 'necesidad' : ''}><td>{t(`bm.item.${x.item}`)}</td><td className="num">{m(x.opening)}</td><td className="num">{m(x.amount)}</td></tr>)}
        {extra}
      </tbody>
    </table>)
  const checks = ['opening', 'balance', 'result'].map((k) => ({ k, ok: Number(b.checks[k]) === 0, v: b.checks[k] }))
  return (
    <section className="tarjeta ancho">
      <h2>{t('bm.balanceTitle').replace('{d}', shortDate(b.date))}</h2>
      <p className="aviso-suave"><strong>{t('bm.label')}</strong> {t('bm.balanceHelp').replace('{y}', year - 1)}</p>
      <label className="al-mes no-imprimir">{t('bm.atMonth')}
        <select value={month} onChange={(e) => setMonth(Number(e.target.value))}>{names.map((n, i) => <option key={n} value={i + 1}>{n}</option>)}</select>
      </label>
      {state.error && <ErrorBox error={state.error} company={company} />}
      <div className="balance-dos">
        {table(t('bm.assets'), b.assets, <tr className="total"><td>{t('bm.totalAssets')}</td><td className="num">{m(sum(b.assets, 'opening'))}</td><td className="num">{m(b.total_assets)}</td></tr>)}
        {table(t('bm.equityAndLiabilities'), b.liabilities, <>
          <tr className="subtotal"><td>{t('bm.totalLiabilities')}</td><td className="num">{m(sum(b.liabilities, 'opening'))}</td><td className="num">{m(b.total_liabilities)}</td></tr>
          <tr><td>{t('bm.equityOpening')}</td><td className="num">{m(b.equity.opening)}</td><td className="num">{m(b.equity.opening)}</td></tr>
          <tr><td>{t('bm.equityResult').replace('{y}', year)}</td><td className="num">—</td><td className="num">{m(b.equity.result)}</td></tr>
          <tr className="total"><td>{t('bm.totalEquityAndLiabilities')}</td><td className="num">{m(sum(b.liabilities, 'opening') + Number(b.equity.opening))}</td><td className="num">{m(Number(b.total_liabilities) + Number(b.equity.total))}</td></tr>
        </>)}
      </div>
      <h3>{t('bm.checksTitle')}</h3>
      <ul className="comprobaciones-balance">
        {checks.map(({ k, ok, v }) => <li key={k} className={ok ? 'bien' : 'necesidad'}>{ok ? '✓' : '✗'} {t(`bm.check.${k}`)}{!ok && ` (${m(v)} €)`}</li>)}
      </ul>
      <p className="nota-fuente">{t('bm.balanceNote')} {t('bm.noInstallments')}</p>
    </section>
  )
}
