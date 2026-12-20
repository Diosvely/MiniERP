import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { workDate } from '../workDate'
import { useNotice } from '../notice'
import { downloadXlsx, fileName } from '../exportXlsx'
import { FORECAST_IN, FORECAST_OUT, buildForecast } from '../treasury'
import DateField from './DateField'
import ErrorBox from './ErrorBox'
import ReportActions from './ReportActions'

// v0.62.1 · TESORERÍA II (ADR 0070): la previsión a 13 semanas. Lee lo que ya está en el ERP (partidas abiertas,
// préstamos, impuestos, nóminas) y las partidas manuales, y lo coloca en la semana en la que se cobrará o pagará.
// No contabiliza nada.
const emptyItem = (date) => ({ id: null, item_date: date, sign: 'out', amount: '', description: '', repeat: 'none', repeat_until: '' })

export default function TreasuryForecast({ company, readOnly }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const m = (v) => money(v, language)
  const date = workDate(company)
  const [mode, setMode] = useState('delay')                 // H2: con el retraso real (por defecto) o al vencimiento
  const [rows, setRows] = useState(null)
  const [items, setItems] = useState([])
  const [risk, setRisk] = useState([])                       // v0.64.1 · D8: lo descontado y lo cedido con recurso
  const [error, setError] = useState('')
  const [editing, setEditing] = useState(null)
  const [busy, setBusy] = useState(false)

  // v0.88.0 · leer (sin tocar el estado) y enseñar, por separado: el efecto solo pone en marcha la lectura
  const read = () => Promise.all([
    supabase.rpc('cash_forecast', { p_company: company.id, p_date: date, p_mode: mode }),
    supabase.from('cash_forecast_items').select('id, item_date, amount, description, repeat, repeat_until')
      .eq('company_id', company.id).order('item_date'),
    supabase.rpc('bills_risk', { p_company: company.id }),
  ])
  function show([f, i, k]) {
    if (f.error || i.error) return setError((f.error || i.error).message)
    setRisk(k.data ?? [])
    setRows(f.data ?? [])
    setItems(i.data ?? [])
  }
  const load = () => read().then(show)
  useEffect(() => { load() }, [company.id, mode])   // eslint-disable-line react-hooks/exhaustive-deps

  async function save() {
    const amount = Math.abs(Number(String(editing.amount).replace(',', '.')))
    setBusy(true)
    const { error: e } = await supabase.rpc('save_forecast_item', { p: {
      id: editing.id, company_id: company.id, item_date: editing.item_date, amount: editing.sign === 'in' ? amount : -amount,
      description: editing.description, repeat: editing.repeat, repeat_until: editing.repeat_until || null } })
    setBusy(false)
    if (e) return notice.error(e, { company })
    notice.success({ title: t('fc.itemSaved').replace('{d}', editing.description) })
    setEditing(null)
    load()
  }
  async function remove(it) {
    setBusy(true)
    const { error: e } = await supabase.rpc('delete_forecast_item', { p_item: it.id })
    setBusy(false)
    if (e) return notice.error(e, { company })
    notice.success({ title: t('fc.itemDeleted').replace('{d}', it.description) })
    load()
  }

  if (!rows) return <section className="tarjeta"><ErrorBox error={error} company={company} />{!error && <p className="ayuda">…</p>}</section>
  const fc = buildForecast(rows, date)
  const order = [...FORECAST_IN, ...FORECAST_OUT].filter((k) => fc.lines[k])
  const cell = (v, est) => (v ? <>{m(v)}{est && <sup title={t('fc.estimated')}>*</sup>}</> : '·')

  function exportExcel() {
    const weekCols = fc.weeks.map((w) => ({ header: `${t('fc.week')} ${w.n} · ${shortDate(w.start)}`, key: `w${w.n}`, type: 'money', width: 14 }))
    const row = (label, values) => ({ label, ...Object.fromEntries(values.map((v, i) => [`w${i + 1}`, v])) })
    downloadXlsx({
      title: `${t('fc.title')} · ${company.name}`, subtitle: `${t('fc.from')} ${shortDate(date)} · ${t(`fc.mode.${mode}`)}`,
      sheet: t('fc.sheet'), file: fileName(t('fc.title'), company.name, date),
      columns: [{ header: '', key: 'label', type: 'text', width: 30 }, ...weekCols],
      rows: [row(t('fc.opening'), [fc.opening]), ...order.map((k) => row(t(`fc.line.${k}`), fc.lines[k].values)),
             row(t('fc.inflow'), fc.inflow), row(t('fc.outflow'), fc.outflow), row(t('fc.closing'), fc.closing),
             row(t('fc.available'), fc.available)],
    })
  }

  return (
    <section className="tarjeta">
      <div className="titulo-informe">
        <h2>{t('fc.title')}</h2>
        <ReportActions onExcel={exportExcel} info={`${company.name} · ${t('fc.from')} ${shortDate(date)}`} />
      </div>
      <p className="ayuda">{t('fc.intro')}</p>
      {risk.length > 0 && (
        <p className="aviso">⚠ {risk.map((x) => t(`fc.risk.${x.kind}`).replace('{a}', `${money(x.amount, language)} €`).replace('{n}', x.bills)
          .replace('{d}', shortDate(x.next_due))).join(' · ')} {t('fc.risk.help')}</p>
      )}
      <ErrorBox error={error} company={company} />
      <div className="pestanas-modelo" role="radiogroup" aria-label={t('fc.modeLabel')}>
        {['delay', 'due'].map((x) => (
          <button key={x} type="button" role="radio" aria-checked={mode === x} className={mode === x ? 'activa' : 'secundario'} onClick={() => setMode(x)}>
            {t(`fc.mode.${x}`)}
          </button>
        ))}
      </div>

      {fc.firstShort ? (
        <p className={fc.firstShort.covered ? 'aviso' : 'error'} role="status">
          {fc.firstShort.covered ? '⚠' : '✕'}{' '}
          {t(fc.firstShort.covered ? 'fc.coveredBy' : 'fc.short').replace('{n}', fc.firstShort.n).replace('{d}', shortDate(fc.firstShort.start))
            .replace('{x}', m(Math.abs(fc.firstShort.covered ? fc.firstShort.closing : fc.firstShort.available))).replace('{c}', m(fc.credit))}
        </p>
      ) : <p className="exito" role="status">✓ {t('fc.enough')}</p>}

      <ForecastChart fc={fc} t={t} m={m} />

      <div className="tabla-ancha" tabIndex={0} role="region" aria-label={t('fc.title')}>
        <table className="informe tabla-prevision">
          <thead>
            <tr>
              <th />
              {fc.weeks.map((w) => <th key={w.n} className="num">{t('fc.week')} {w.n}<br /><small>{shortDate(w.start)}</small></th>)}
            </tr>
          </thead>
          <tbody>
            <tr className="total"><th scope="row">{t('fc.opening')}</th><td className="num">{m(fc.opening)}</td>{fc.weeks.slice(1).map((w) => <td key={w.n} />)}</tr>
            {order.map((k) => (
              <tr key={k}>
                <th scope="row">{t(`fc.line.${k}`)}</th>
                {fc.lines[k].values.map((v, i) => (
                  <td key={i} className="num" title={fc.lines[k].items[i].map((r) => [r.doc, r.partner, shortDate(r.flow_date), m(r.amount)].filter(Boolean).join(' · ')).join('\n')}>
                    {cell(v, fc.lines[k].estimated[i])}
                  </td>
                ))}
              </tr>
            ))}
            <tr className="subtotal"><th scope="row">{t('fc.inflow')}</th>{fc.inflow.map((v, i) => <td key={i} className="num">{cell(v)}</td>)}</tr>
            <tr className="subtotal"><th scope="row">{t('fc.outflow')}</th>{fc.outflow.map((v, i) => <td key={i} className="num">{cell(v)}</td>)}</tr>
            <tr className="total">
              <th scope="row">{t('fc.closing')}</th>
              {fc.closing.map((v, i) => <td key={i} className={`num ${v < -0.005 ? 'importe-error' : ''}`}>{m(v)}</td>)}
            </tr>
            <tr>
              <th scope="row">{t('fc.available')}</th>
              {fc.available.map((v, i) => <td key={i} className={`num ${v < -0.005 ? 'importe-error' : ''}`}>{v < -0.005 && '✕ '}{m(v)}</td>)}
            </tr>
          </tbody>
        </table>
      </div>
      <p className="ayuda"><sup>*</sup> {t('fc.estimatedHelp')} · {t('fc.creditLine').replace('{c}', m(fc.credit))}</p>

      {fc.overdue > 0.005 && (
        <details className="vencido-aparte">
          <summary>{t('fc.overdue').replace('{x}', m(fc.overdue))}</summary>
          <p className="ayuda">{t('fc.overdueHelp')}</p>
          <ul className="lista-simple">
            {fc.overdueItems.map((r) => <li key={r.doc_id}>{r.doc} · {r.partner} · {t('fc.dueOn')} {shortDate(r.flow_date)} · <strong>{m(r.amount)}</strong></li>)}
          </ul>
        </details>
      )}

      <h3>{t('fc.items')}</h3>
      <p className="ayuda">{t('fc.itemsHelp')}</p>
      {items.length > 0 && (
        <ul className="lista-simple lista-partidas">
          {items.map((it) => (
            <li key={it.id}>
              {shortDate(it.item_date)} · {it.description} · <strong>{m(it.amount)}</strong>
              {it.repeat !== 'none' && <> · {t(`fc.repeat.${it.repeat}`)}{it.repeat_until && ` ${t('fc.until')} ${shortDate(it.repeat_until)}`}</>}
              {!readOnly && (
                <>
                  {' '}<button type="button" className="enlace" onClick={() => setEditing({ ...it, sign: it.amount >= 0 ? 'in' : 'out', amount: String(Math.abs(it.amount)), repeat_until: it.repeat_until ?? '' })}>{t('fc.edit')}</button>
                  {' '}<button type="button" className="enlace" disabled={busy} onClick={() => remove(it)}>{t('fc.delete')}</button>
                </>
              )}
            </li>
          ))}
        </ul>
      )}
      {!readOnly && !editing && <button type="button" className="secundario" onClick={() => setEditing(emptyItem(date))}>+ {t('fc.addItem')}</button>}
      {editing && (
        <div className="formulario tre-ficha">
          <label>{t('date')}<DateField value={editing.item_date} company={company} id="prevision-fecha" onChange={(d) => setEditing({ ...editing, item_date: d })} /></label>
          <label>{t('fc.kind')}
            <select value={editing.sign} onChange={(e) => setEditing({ ...editing, sign: e.target.value })}>
              <option value="in">{t('fc.in')}</option>
              <option value="out">{t('fc.out')}</option>
            </select>
          </label>
          <label>{t('pay.amount')}<input inputMode="decimal" value={editing.amount} onChange={(e) => setEditing({ ...editing, amount: e.target.value })} /></label>
          <label>{t('description')}<input value={editing.description} onChange={(e) => setEditing({ ...editing, description: e.target.value })} /></label>
          <label>{t('fc.repeatLabel')}
            <select value={editing.repeat} onChange={(e) => setEditing({ ...editing, repeat: e.target.value })}>
              {['none', 'weekly', 'monthly'].map((r) => <option key={r} value={r}>{t(`fc.repeat.${r}`)}</option>)}
            </select>
          </label>
          {editing.repeat !== 'none' && (
            <label>{t('fc.until')}<DateField value={editing.repeat_until} company={company} id="prevision-hasta" onChange={(d) => setEditing({ ...editing, repeat_until: d })} /></label>
          )}
          <div className="botones">
            <button type="button" disabled={busy || !editing.description.trim() || !(Number(String(editing.amount).replace(',', '.')) > 0)} onClick={save}>{t('fc.saveItem')}</button>
            <button type="button" className="secundario" onClick={() => setEditing(null)}>{t('cancel')}</button>
          </div>
        </div>
      )}
    </section>
  )
}

// El saldo final y lo disponible, semana a semana, con la línea del cero (SVG a mano, como los demás gráficos)
function ForecastChart({ fc, t, m }) {
  const W = 720, H = 180, L = 70, R = 10, T = 12, B = 26
  const all = [...fc.closing, ...fc.available, 0, fc.opening]
  const hi = Math.max(...all), lo = Math.min(...all)
  const span = hi - lo || 1
  const x = (i) => L + (i * (W - L - R)) / (fc.weeks.length - 1)
  const y = (v) => T + ((hi - v) * (H - T - B)) / span
  const path = (vals) => vals.map((v, i) => `${i ? 'L' : 'M'}${x(i).toFixed(1)},${y(v).toFixed(1)}`).join(' ')
  return (
    <svg className="grafico-prevision" viewBox={`0 0 ${W} ${H}`} role="img"
         aria-label={`${t('fc.chart')}: ${fc.closing.map((v, i) => `${t('fc.week')} ${i + 1} ${m(v)}`).join(', ')}`}>
      <line x1={L} x2={W - R} y1={y(0)} y2={y(0)} className="cero" />
      <text x={L - 6} y={y(0) + 4} textAnchor="end" className="eje">0</text>
      <text x={L - 6} y={y(hi) + 4} textAnchor="end" className="eje">{m(hi)}</text>
      {lo < 0 && <text x={L - 6} y={y(lo) + 4} textAnchor="end" className="eje">{m(lo)}</text>}
      <path d={path(fc.available)} className="linea-disponible" />
      <path d={path(fc.closing)} className="linea-saldo" />
      {fc.closing.map((v, i) => <circle key={i} cx={x(i)} cy={y(v)} r={3} className={v < -0.005 ? 'punto-negativo' : 'punto-saldo'} />)}
      {fc.weeks.map((w, i) => <text key={w.n} x={x(i)} y={H - 8} textAnchor="middle" className="eje">{w.n}</text>)}
      <text x={W - R} y={T} textAnchor="end" className="leyenda">— {t('fc.closing')} · ┄ {t('fc.available')}</text>
    </svg>
  )
}
