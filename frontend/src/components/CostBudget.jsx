import { useCallback, useEffect, useMemo, useState } from 'react'
import { useI18n } from '../i18n'
import { money } from '../format'
import { supabase } from '../supabase'
import { useNotice } from '../notice'
import { nameOf, quantity, unitMoney } from '../costs'
import { MONTHS, budgetGrid, budgetPayload, copyMonthToAll, invalidCell, setFixed, setSale } from '../budget'
import ErrorBox from './ErrorBox'
import Loading from './Loading'
import BudgetFlexible from './BudgetFlexible'
import BudgetCash from './BudgetCash'
import BudgetWorkingCapital from './BudgetWorkingCapital'
import BudgetEngines from './BudgetEngines'
import { ENGINES } from '../budgetEngines'
import { useRpc } from '../retailKit'

// v0.85.0 · PRESUPUESTO MAESTRO (ADR 0096): cuatro pestañas. «Presupuesto» (la rejilla de la v0.76.0), «Flexible»
// (¿con qué comparo?), «Tesorería» (ganar dinero no es tener dinero) y «Circulante previsto» (lo que se deberá y nos
// deberán a una fecha).
const TABS = ['plan', 'flexible', 'cash', 'working']

// v0.97.0 · PRESUPUESTO GENERAL (ADR 0108): la misma pantalla para cualquier negocio. Arriba se elige el motor, que es la forma
// de estimar ingresos y costes variables. «Fábrica» son las cuatro pestañas de siempre; los demás, BudgetEngines. Si la ficha del
// sector dice qué negocio es, solo se ofrece su motor (y el de fábrica si tiene presupuesto por cajas).
export default function CostBudget({ company, readOnly }) {
  const { t } = useI18n()
  const [year, setYear] = useState(null)
  const [picked, setPicked] = useState(null)
  const [reload, setReload] = useState(0)
  const { data, error, loaded } = useRpc('budget_model_get', { p_company: company.id, p_year: year }, [company.id, year, reload])
  if (error === 'dbMissing') return <><p className="aviso-suave">{t('bm.dbMissing')}</p><FactoryBudget company={company} readOnly={readOnly} /></>
  if (error) return <section className="tarjeta"><h2>{t('cost.bu.title')}</h2><ErrorBox error={error} company={company} /></section>
  if (!loaded || (year && data.model && data.model.year !== year)) return <Loading />
  const engine = picked ?? data.engine ?? (data.has_boxes ? 'factory' : null)
  const options = data.expected ? ENGINES.filter((k) => k === data.expected || k === data.engine || (k === 'factory' && data.has_boxes)) : ENGINES
  const shown = year ?? data.model?.year ?? data.suggested_year
  return (
    <>
      {(options.length > 1 || !engine) && (
        <section className="tarjeta ancho motor-presupuesto no-imprimir">
          <label>{t('bm.engine')}
            <select value={engine ?? ''} onChange={(e) => setPicked(e.target.value)}>
              {!engine && <option value="">{t('bm.choose')}</option>}
              {options.map((k) => <option key={k} value={k}>{t(`bm.engines.${k}`)}</option>)}
            </select>
          </label>
          <p className="ayuda">{t(engine ? 'bm.engineNote' : 'bm.engineChoose')}</p>
        </section>)}
      {engine === 'factory' && <FactoryBudget company={company} readOnly={readOnly} />}
      {engine && engine !== 'factory' && (
        <BudgetEngines key={`${engine}-${shown}-${data.model?.id ?? 'nuevo'}`} company={company} readOnly={readOnly} engine={engine} data={data} year={shown}
          onYear={(y) => { setPicked(engine); setYear(y) }} onSaved={(y) => { setYear(y); setPicked(null); setReload((n) => n + 1) }} />)}
    </>
  )
}

function FactoryBudget({ company, readOnly }) {
  const { t } = useI18n()
  const [tab, setTab] = useState('plan')
  return (
    <>
      <div className="pestanas pestanas-presupuesto" role="tablist" aria-label={t('cost.bu.title')}>
        {TABS.map((k) => (
          <button key={k} type="button" role="tab" aria-selected={tab === k} className={tab === k ? 'activa' : ''} onClick={() => setTab(k)}>
            {t(`cost.mb.tab_${k}`)}
          </button>))}
      </div>
      {tab === 'plan' && <BudgetPlan company={company} readOnly={readOnly} />}
      {tab === 'flexible' && <BudgetFlexible company={company} />}
      {tab === 'cash' && <BudgetCash company={company} readOnly={readOnly} />}
      {tab === 'working' && <BudgetWorkingCapital company={company} />}
    </>
  )
}

// v0.76.0 · PRESUPUESTO (ADR 0087): «cómo hacer un presupuesto anual a partir del coste estándar». Ventas previstas
// (cajas y precio por mes y producto) × la ficha de costo = la PyG de cada mes del año. Se guarda por mes, producto y
// cuenta (no un total anual) porque será la base del pronóstico del cierre. Se aprueba una vez al año, como la ficha;
// aprobado, no se edita sin volverlo a borrador. Lee erp.budget_get; guarda erp.save_budget; aprueba
// erp.set_budget_status; crea erp.create_budget. La PyG la calcula SQL (erp.budget_pyg).
function BudgetPlan({ company, readOnly }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [year, setYear] = useState(null)
  const [data, setData] = useState(null)
  const [error, setError] = useState('')
  const [grid, setGrid] = useState(null)
  const [dirty, setDirty] = useState(false)
  const [from, setFrom] = useState(1)
  const [confirming, setConfirming] = useState(null)   // 'save' | 'approved' | 'draft' | 'create'
  const [busy, setBusy] = useState(false)
  const [reload, setReload] = useState(0)
  const canWrite = !readOnly && ['admin', 'accountant'].includes(company.my_role)

  useEffect(() => {
    let alive = true
    supabase.rpc('budget_get', { p_company: company.id, p_year: year }).then(({ data: d, error: e }) => {
      if (!alive) return
      if (e) return setError(e.code === 'PGRST202' || e.code === '42883' || e.code === 'PGRST205' ? 'dbMissing5' : e.message)
      setError(''); setData(d); setGrid(d?.budget ? budgetGrid(d) : null); setDirty(false)
    })
    return () => { alive = false }
  }, [company.id, year, reload])
  const refresh = useCallback(() => setReload((n) => n + 1), [])
  const short = useMemo(() => MONTHS.map((n) => new Date(Date.UTC(2026, n - 1, 1))
    .toLocaleDateString(language === 'en' ? 'en-GB' : 'es-ES', { month: 'short', timeZone: 'UTC' }).replace('.', '')), [language])
  const long = (n) => new Date(Date.UTC(2026, n - 1, 1)).toLocaleDateString(language === 'en' ? 'en-GB' : 'es-ES', { month: 'long', timeZone: 'UTC' })

  if (error) return <section className="tarjeta"><h2>{t('cost.bu.title')}</h2>{error === 'dbMissing5' ? <p>{t('cost.dbMissing5')}</p> : <ErrorBox error={error} company={company} />}</section>
  if (!data) return <Loading />

  const m = (v) => money(v, language)
  const u = (v, d = 4) => unitMoney(v, language, d)
  const bud = data.budget
  const approved = bud?.status === 'approved'
  const editable = canWrite && bud && !approved
  const products = data.products ?? []

  async function run(kind) {
    setBusy(true)
    let res
    if (kind === 'create') res = await supabase.rpc('create_budget', { p: { company_id: company.id, year: data.suggested_year } })
    else if (kind === 'save') res = await supabase.rpc('save_budget', { p: { budget_id: bud.id, ...budgetPayload(grid) } })
    else res = await supabase.rpc('set_budget_status', { p: { budget_id: bud.id, status: kind } })
    setBusy(false); setConfirming(null)
    if (res.error) return notice.error(res.error, { company })
    refresh()
    const y = bud?.year ?? data.suggested_year
    notice.success({ title: t(`cost.bu.done_${kind}`).replace('{y}', y), lines: [t(`cost.bu.doneHelp_${kind}`)] })
  }

  const header = (
    <div className="escandallo-cabecera">
      <div>
        <h2>{t('cost.bu.title')}{bud ? ` ${bud.year}` : ''}</h2>
        <p className="ayuda">{t('cost.bu.question')}</p>
      </div>
      <div className="fila">
        {(data.years ?? []).length > 1 && (
          <label>{t('cost.bu.year')}
            <select value={bud?.year ?? ''} onChange={(e) => setYear(Number(e.target.value))}>
              {data.years.map((x) => <option key={x.id} value={x.year}>{x.year}</option>)}
            </select>
          </label>)}
        {bud && <span className={`insignia estado-presupuesto ${bud.status}`}>{t(`cost.bu.status.${bud.status}`)}</span>}
      </div>
    </div>)

  const confirmBox = confirming && (
    <div className="anular">
      <p>{t(`cost.bu.confirm_${confirming}`).replace('{y}', bud?.year ?? data.suggested_year)}</p>
      <div className="fila">
        <button type="button" className="secundario" onClick={() => setConfirming(null)}>{t('cancel')}</button>
        <button type="button" disabled={busy} onClick={() => run(confirming)}>{t(`cost.bu.do_${confirming}`)}</button>
      </div>
    </div>)

  if (!bud) return (
    <section className="tarjeta">
      {header}
      <p>{t('cost.bu.none').replace('{y}', data.suggested_year)}</p>
      {canWrite && !confirming && <button type="button" onClick={() => setConfirming('create')}>+ {t('cost.bu.create').replace('{y}', data.suggested_year)}</button>}
      {confirmBox}
      <p className="ayuda">{t('cost.bu.createHelp')}</p>
    </section>)

  const change = (fn) => { setGrid(fn); setDirty(true) }
  const cell = (value, onChange, label, step = '1') => editable
    ? <input type="number" min="0" step={step} inputMode="decimal" aria-label={label} className={invalidCell(value) ? 'invalido' : ''}
        value={value} onChange={(e) => onChange(e.target.value)} />
    : <span>{step === '1' ? quantity(value, language) : u(value, 2)}</span>
  const bad = grid && (Object.values(grid.sales).some((ms) => MONTHS.some((n) => invalidCell(ms[n].boxes) || invalidCell(ms[n].price)))
    || Object.values(grid.fixed).some((ms) => MONTHS.some((n) => invalidCell(ms[n]))))
  const sumBoxes = (p) => MONTHS.reduce((a, n) => a + (Number(grid.sales[p]?.[n]?.boxes) || 0), 0)
  const sumFixed = (k) => MONTHS.reduce((a, n) => a + (Number(grid.fixed[k]?.[n]) || 0), 0)
  const pyg = data.months ?? []
  const yt = data.year_total ?? {}
  const label = (r) => (language === 'en' ? r.label_en || r.label : r.label) ?? ''

  return (
    <>
      <section className="tarjeta presupuesto">
        {header}
        <p className="ayuda">{t('cost.bu.intro')}</p>
        {approved && <p className="aviso-suave">{t('cost.bu.approvedNote')}</p>}
        {editable && (
          <div className="fila copiar-mes">
            <label>{t('cost.bu.copyFrom')}
              <select value={from} onChange={(e) => setFrom(Number(e.target.value))}>
                {MONTHS.map((n) => <option key={n} value={n}>{long(n)}</option>)}
              </select>
            </label>
            <button type="button" className="secundario" onClick={() => change((g) => copyMonthToAll(g, from))}>
              ⇉ {t('cost.bu.copy').replace('{m}', long(from))}</button>
          </div>)}

        <h3>{t('cost.bu.salesTitle')}</h3>
        <div className="tabla-ancha">
          <table className="tabla-costes rejilla-presupuesto">
            <thead><tr><th>{t('cost.col.product')}</th><th></th>{MONTHS.map((n) => <th key={n} className="num">{short[n - 1]}</th>)}<th className="num">{t('cost.bu.yearCol')}</th></tr></thead>
            <tbody>
              {products.map((p) => (
                ['boxes', 'price'].map((f) => (
                  <tr key={`${p.product}-${f}`} className={f === 'boxes' ? 'primera' : ''}>
                    {f === 'boxes' && <th rowSpan={2} scope="row"><span className="codigo">{p.product}</span> {nameOf(p, language)}
                      <small className="ayuda"> · {t('cost.bu.vcBox').replace('{v}', u(p.variable_cost, 4))}</small></th>}
                    <td className="ayuda">{t(`cost.bu.${f}`)}</td>
                    {MONTHS.map((n) => (
                      <td key={n} className="num">{cell(grid.sales[p.product]?.[n]?.[f] ?? '0',
                        (v) => change((g) => setSale(g, p.product, n, f, v)),
                        t(`cost.bu.${f}Of`).replace('{p}', nameOf(p, language)).replace('{m}', long(n)), f === 'boxes' ? '1' : '0.01')}</td>))}
                    <td className="num"><strong>{f === 'boxes' ? quantity(sumBoxes(p.product), language) : ''}</strong></td>
                  </tr>))))}
            </tbody>
          </table>
        </div>

        <h3>{t('cost.bu.fixedTitle')}</h3>
        <div className="tabla-ancha">
          <table className="tabla-costes rejilla-presupuesto">
            <thead><tr><th>{t('cost.beh.account')}</th>{MONTHS.map((n) => <th key={n} className="num">{short[n - 1]}</th>)}<th className="num">{t('cost.bu.yearCol')}</th></tr></thead>
            <tbody>
              {grid.fixedRows.map((r) => (
                <tr key={r.key}>
                  <th scope="row"><span className="codigo">{r.account}</span> {label(r)} <small className="ayuda">· {t(`cost.beh.scope.${r.scope}`)}</small></th>
                  {MONTHS.map((n) => (
                    <td key={n} className="num">{cell(grid.fixed[r.key]?.[n] ?? '0', (v) => change((g) => setFixed(g, r.key, n, v)),
                      t('cost.bu.fixedOf').replace('{c}', r.account).replace('{m}', long(n)), '0.01')}</td>))}
                  <td className="num"><strong>{m(sumFixed(r.key))}</strong></td>
                </tr>))}
            </tbody>
          </table>
        </div>
        <p className="ayuda">{t('cost.bu.fixedHelp')}</p>

        {canWrite && !confirming && (
          <div className="fila acciones-presupuesto">
            {editable && dirty && <button type="button" className="secundario" onClick={refresh}>{t('cancel')}</button>}
            {editable && dirty && <button type="button" disabled={bad} onClick={() => setConfirming('save')}>{t('cost.bu.save')}</button>}
            {editable && !dirty && <button type="button" onClick={() => setConfirming('approved')}>✓ {t('cost.bu.approve')}</button>}
            {approved && <button type="button" className="secundario" onClick={() => setConfirming('draft')}>↩ {t('cost.bu.toDraft')}</button>}
          </div>)}
        {bad && <p className="aviso-suave">{t('cost.bu.invalid')}</p>}
        {confirmBox}
      </section>

      <section className="tarjeta pyg-presupuesto">
        <h2>{t('cost.bu.pygTitle').replace('{y}', bud.year)}</h2>
        <p className="ayuda">{t('cost.bu.pygIntro')}</p>
        {dirty && <p className="aviso-suave">{t('cost.bu.pygDirty')}</p>}
        <div className="tabla-ancha">
          <table className="tabla-costes rejilla-presupuesto pyg">
            <thead><tr><th></th>{MONTHS.map((n) => <th key={n} className="num">{short[n - 1]}</th>)}<th className="num">{t('cost.bu.yearCol')}</th></tr></thead>
            <tbody>
              {[['boxes', '', (v) => quantity(v, language)], ['sales', '', m], ['variable', '− ', m], ['margin', '= ', m], ['fixed', '− ', m], ['result', '= ', m]].map(([k, pre, f]) => (
                <tr key={k} className={k === 'result' ? 'total' : k === 'margin' ? 'subtotal' : ''}>
                  <th scope="row">{pre}{t(`cost.bu.pyg_${k}`)}</th>
                  {pyg.map((x) => <td key={x.month} className="num">{f(x[k])}</td>)}
                  <td className="num"><strong>{f(yt[k])}</strong></td>
                </tr>))}
            </tbody>
          </table>
        </div>
        <details className="desglose">
          <summary>{t('cost.bu.byProduct').replace('{y}', bud.year)}</summary>
          <table className="tabla-costes compacta">
            <thead><tr><th>{t('cost.col.product')}</th><th className="num">{t('cost.bu.boxes')}</th><th className="num">{t('cost.bu.pyg_sales')}</th>
              <th className="num">{t('cost.bu.pyg_variable')}</th><th className="num">{t('cost.bu.pyg_margin')}</th></tr></thead>
            <tbody>
              {(yt.products ?? []).map((p) => (
                <tr key={p.product}><td><span className="codigo">{p.product}</span> {nameOf(p, language)}</td>
                  <td className="num">{quantity(p.boxes, language)}</td><td className="num">{m(p.sales)}</td>
                  <td className="num">{m(p.variable)}</td><td className="num">{m(p.margin)}</td></tr>))}
            </tbody>
          </table>
        </details>
        <p className="ayuda">{t('cost.bu.pygHelp')}</p>
      </section>
    </>
  )
}
