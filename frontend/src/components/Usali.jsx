import { useEffect, useRef, useState } from 'react'
import { useI18n } from '../i18n'
import { money } from '../format'
import { monthLabel } from '../costs'
import { useNotice } from '../notice'
import { companyPath } from '../router'
import { supabase } from '../supabase'
import { canWriteIn, pctText as pctPlain, useRpc } from '../retailKit'
import { addDay, toNumber } from '../daily'
import { downloadXlsx, fileName } from '../exportXlsx'
import { LINES, SECTIONS, TERMS, diff, groups, scheduleRows, sheet, tone, valueAt } from '../usali'
import { Confirm, Figure } from './Retail'
import { Broken } from './Today'
import Link from './Link'
import Loading from './Loading'

// v1.11.0 · «INFORME USALI» (ADR 0122): la cuenta de resultados del hotel con las líneas del sector, frente al presupuesto y al año anterior, y el
// anexo de cada línea con un clic. Todo lo calcula SQL (erp.usali_statement y erp.usali_schedule, 0147). Es gestión: no crea asientos.
// Se puede abrir en un mes y en un anexo: hotel_usali/2026-07/food_beverage
// La cifra y su signo no se separan al cambiar de línea
const pctText = (v, language) => pctPlain(v, language).replace(' %', '\u00a0%'), euros = (v, language) => `${money(v, language)}\u00a0€`
const nameOf = (x, language) => (language === 'en' && x.name_en) || x.name
const fill = (text, values) => Object.entries(values).reduce((s, [k, v]) => s.replaceAll(`{${k}}`, v), text)

export default function Usali({ company, readOnly, month: asked, line: askedLine }) {
  const { t, language } = useI18n()
  const [month, setMonth] = useState(/^\d{4}-\d{2}$/.test(asked ?? '') ? `${asked}-01` : null)
  const [line, setLine] = useState(TERMS[askedLine] ? askedLine : null)
  const [group, setGroup] = useState('month')
  const [round, setRound] = useState(0)
  const { data, error, loaded } = useRpc('usali_statement', { p_company: company.id, p_month: month }, [company.id, month, round])
  if (error === 'dbMissing') return <section className="tarjeta ancho"><h2>{t('us.title')}</h2><p>{t('us.dbMissing')}</p></section>
  if (error) return <Broken title={t('us.title')} error={error} company={company} />
  if (!loaded) return <Loading />
  if (!data.ready) return <section className="tarjeta ancho"><h2>{t('us.title')}</h2><p>{t('us.notReady')} <Link to={companyPath(company.id, 'hotel_departments')} className="enlace">{t('us.goDepartments')}</Link></p></section>
  const [y, m] = data.month.split('-').map(Number), when = monthLabel(y, m, language)
  const go = (n) => setMonth(`${addDay(data.month, n < 0 ? -1 : 31).slice(0, 7)}-01`)
  const planned = data.columns.includes('mb'), canWrite = canWriteIn(company, readOnly), eur = (v) => euros(v, language)
  const unit = (k, v) => (v == null ? '—' : k.unit === 'pct' ? pctText(v, language) : eur(v))
  const row = (code) => data.rows.find((r) => r.code === code), gap = diff(row('gop').values, 'm', 'mb')
  const label = (r) => fill(t(`us.line.${r.code}`), { p: pctText(data.reserve_pct, language) })
  const excel = () => {
    const s = sheet(data.columns, data.rows, (c) => t(`us.excel.${c}`), (r) => `${label(r)}${language === 'es' && TERMS[r.code] && TERMS[r.code] !== label(r) ? ` (${TERMS[r.code]})` : ''}`)
    const k = sheet(data.columns, data.kpis, (c) => t(`us.excel.${c}`), (x) => `${t(`us.kpi.${x.code}`)} (${x.unit === 'pct' ? '%' : '€'})`)
    return downloadXlsx({ title: `${t('us.title')} · ${when}`, subtitle: `${company.name} · ${t('us.mark')}`, sheet: 'USALI', columns: s.columns, rows: [...s.rows, {}, ...k.rows], file: fileName('USALI', company.name, data.month.slice(0, 7)) })
  }
  return (
    <>
      <section className="tarjeta ancho">
        <div className="escandallo-cabecera">
          <div><h2>{t('us.title')}</h2><p className="ayuda">{t('us.help')}</p></div>
          <div className="fila dia-elegido no-imprimir">
            <button type="button" className="secundario" aria-label={t('wf.previous')} onClick={() => go(-1)}>‹</button>
            <strong className="plantilla-mes">{when}</strong>
            <button type="button" className="secundario" aria-label={t('wf.next')} onClick={() => go(1)}>›</button>
            <button type="button" className="secundario boton-corto" onClick={excel}>{t('us.toExcel')}</button>
          </div>
        </div>
        <p className="etiqueta-gestion">{t('us.mark')}</p>
        <p className="leccion">{fill(t(!planned || !gap ? 'us.say' : gap < 0 ? 'us.sayLess' : 'us.sayMore'), { m: when, g: eur(row('gop').values.m), p: pctText(row('gop').pct.m, language), d: eur(Math.abs(gap ?? 0)) })}</p>
        <div className="comercio-cifras usali-indicadores">
          {data.kpis.map((k) => <Figure key={k.code} label={t(`us.kpi.${k.code}`)} value={unit(k, k.values.m)} tone={planned && tone(diff(k.values, 'm', 'mb'), k.better) === 'bad' ? 'mal' : ''}
            help={planned ? fill(t('us.plan'), { v: unit(k, k.values.mb) }) : undefined} />)}
        </div>
        <Columns columns={data.columns} rows={data.rows} group={group} onGroup={setGroup} open={line} caption={fill(t('us.caption'), { m: when })}
          title={(r) => <>{r.kind === 'line' && !['reserve'].includes(r.code)
            ? <button type="button" className="usali-abrir" aria-expanded={line === r.code} onClick={() => setLine(line === r.code ? null : r.code)}>{label(r)}</button>
            : r.code === 'reserve' ? <Link to={companyPath(company.id, 'ffe_reserve')} className="enlace">{label(r)}</Link> : label(r)}
            {language === 'es' && TERMS[r.code] && TERMS[r.code] !== label(r) && <small lang="en">{TERMS[r.code]}</small>}</>} />
        <p className="ayuda">{t('us.open')} {planned && t('us.tones')} {!planned && t('us.noBudget')} {!data.columns.includes('yp') && fill(t('us.noPrevious'), { y: y - 1 })}</p>
        <CheckTable check={data.check} group={group} />
        {(Number(data.moved.m) !== 0 || Number(data.moved.ytd) !== 0) && <p className="nota-fuente">{fill(t('us.moved'), { m: eur(data.moved.m), y: eur(data.moved.ytd) })} <Link to={companyPath(company.id, 'hotel_departments')} className="enlace">{t('us.goDepartments')}</Link></p>}
        {planned && data.budget_purpose === 'daily' && <p className="ayuda">{fill(t('us.budgetDaily'), { y })}</p>}
        <p className="nota-fuente">{t('us.edition')}</p>
      </section>
      {line && <Schedule key={line} company={company} month={data.month} line={line} when={when} round={round} group={group} onGroup={setGroup} onClose={() => setLine(null)} />}
      {canWrite && data.budget_free.length > 0 && <BudgetFree company={company} free={data.budget_free} accounts={data.accounts} onDone={() => setRound((n) => n + 1)} />}
      <Accounts company={company} accounts={data.accounts} canWrite={canWrite} onDone={() => setRound((n) => n + 1)} />
    </>
  )
}

// La tabla con sus grupos de columnas. En el móvil se ve un grupo cada vez y se elige con los botones
function Columns({ columns, rows, group, onGroup, title, caption, open, className = '' }) {
  const { t, language } = useI18n()
  const gs = groups(columns)
  const shown = gs.some((g) => g.id === group) ? group : 'month'
  return (
    <>
      <div className="usali-grupos no-imprimir" role="group" aria-label={t('us.choose')}>
        {gs.map((g) => <button key={g.id} type="button" className={shown === g.id ? '' : 'secundario'} aria-pressed={shown === g.id} onClick={() => onGroup(g.id)}>{t(`us.group.${g.id}`)}</button>)}
      </div>
      <div className="tabla-ancha">
        <table className={`tabla-costes usali-tabla ver-${shown} ${className}`}>
          <caption>{caption}</caption>
          <thead>
            <tr className="usali-cabecera"><td />{gs.map((g) => <th key={g.id} scope="colgroup" colSpan={g.cols.length} className={`g-${g.id}`}>{t(`us.group.${g.id}`)}</th>)}</tr>
            <tr><th scope="col">{t('us.col.line')}</th>{gs.flatMap((g) => g.cols.map((c) => <th key={c} scope="col" className={`num g-${g.id}`}>{t(`us.col.${c}`)}</th>))}</tr>
          </thead>
          <tbody>{rows.map((r, i) => (
            <tr key={`${r.section ?? ''}${r.code ?? r.account_no ?? r.name}${i}`} className={`${r.kind === 'total' ? 'subtotal' : ''} ${['gop', 'ebitda', 'ebitda_after', 'result'].includes(r.code) ? 'usali-clave' : ''} ${open && open === r.code ? 'usali-abierta' : ''}`}>
              <th scope="row">{title(r)}</th>
              {gs.flatMap((g) => g.cols.map((c) => {
                const v = valueAt(r, c), d = c === 'dm' || c === 'dy'
                return <td key={c} className={`num g-${g.id} ${d ? `usali-${tone(v, r.better) ?? 'igual'}` : ''}`}>
                  {!v ? '—' : `${d && v > 0 ? '+' : ''}${money(v, language)}`}{!d && Number(v) !== 0 && r.pct?.[c] != null && <small>{pctText(r.pct[c], language)}</small>}</td>
              }))}
            </tr>))}</tbody>
        </table>
      </div>
    </>
  )
}

// Del EBITDA al resultado de la PyG: tiene que dar lo mismo, al céntimo
function CheckTable({ check, group }) {
  const { t, language } = useI18n()
  const c = check[group === 'ytd' ? 'ytd' : 'm'], when = t(`us.group.${group === 'ytd' ? 'ytd' : 'month'}`)
  const text = { a: money(c.ebitda, language), d: money(-c.depreciation, language), i: money(-c.interest, language), x: money(-c.income_tax, language), r: money(c.result, language), p: money(c.pyg, language), g: when.toLowerCase() }
  return <p className={check.m.ok && check.ytd.ok ? 'usali-cuadra' : 'aviso-suave'}>{fill(t('us.check'), text)} {t(check.m.ok && check.ytd.ok ? 'us.checkOk' : 'us.checkBad')}</p>
}

function Schedule({ company, month, line, when, round, group, onGroup, onClose }) {
  const { t, language } = useI18n()
  const ref = useRef(null)
  const { data, error, loaded } = useRpc('usali_schedule', { p_company: company.id, p_month: month, p_line: line }, [company.id, month, line, round])
  useEffect(() => { if (loaded) ref.current?.scrollIntoView({ block: 'start', behavior: window.matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' }) }, [loaded])
  const title = fill(t('us.annex'), { l: t(`us.line.${line}`) })
  if (error) return <Broken title={title} error={error} company={company} />
  if (!loaded) return <Loading />
  const rows = scheduleRows(data), cogs = data.sections.find((s) => s.code === 'cogs')
  const label = (r) => (r.kind === 'total' ? t(r.code === 'result' ? (data.base === 'department' ? 'us.resultOf' : 'us.netOf') : `us.section.${r.code}`) : /^[a-z_]+$/.test(r.name) ? t(`us.concept.${r.name}`) : nameOf(r, language))
  const points = cogs && line === 'food_beverage' ? diff(cogs.pct, 'm', 'mb') : null
  const excel = () => {
    const s = sheet(data.columns, rows, (c) => t(`us.excel.${c}`), (r) => `${r.account_no ? `${r.account_no} ` : ''}${label(r)}`)
    return downloadXlsx({ title: `${title} · ${when}`, subtitle: `${company.name} · ${t('us.mark')}`, sheet: 'USALI', columns: s.columns, rows: s.rows, file: fileName('USALI', t(`us.line.${line}`), company.name, month.slice(0, 7)) })
  }
  return (
    <section className="tarjeta ancho usali-anexo" ref={ref}>
      <div className="escandallo-cabecera">
        <div><h2>{title}</h2><p className="ayuda">{language === 'es' && <span lang="en">{TERMS[line]} · </span>}{when}</p></div>
        <div className="fila no-imprimir"><button type="button" className="secundario boton-corto" onClick={excel}>{t('us.toExcel')}</button><button type="button" className="secundario boton-corto" onClick={onClose}>{t('us.close')}</button></div>
      </div>
      {points ? <p className="leccion">{fill(t(points > 0 ? 'us.cogsOver' : 'us.cogsUnder'), { d: money(Math.abs(points), language), r: pctText(cogs.pct.m, language), b: pctText(cogs.pct.mb, language) })}
        {data.recipes && <> <Link to={companyPath(company.id, `recipes/${month.slice(0, 7)}`)} className="enlace">{t('us.goRecipes')}</Link></>}</p> : null}
      {data.sections.length === 0 ? <p>{t('us.empty')}</p> : <Columns columns={data.columns} rows={rows} group={group} onGroup={onGroup} caption={t(data.base === 'department' ? 'us.baseOwn' : 'us.baseTotal')} className="usali-detalle"
        title={(r) => <>{r.account_no && <span className="codigo">{r.account_no}</span>}{label(r)}</>} />}
      {line === 'food_beverage' && data.families < 2 && <p className="ayuda">{t('us.oneFamily')}</p>}
      {line === 'management_fees' && <p className="ayuda">{t('us.feesHelp')}</p>}
    </section>
  )
}

// Mover una cuenta a otra línea o a otro tipo de gasto. Queda guardado y se puede deshacer
function Accounts({ company, accounts, canWrite, onDone }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [f, setF] = useState({ account: '', line: '', section: '' })
  const [confirming, setConfirming] = useState(null)
  const [busy, setBusy] = useState(false)
  const chosen = accounts.find((a) => a.account_no === f.account), manual = accounts.filter((a) => a.manual), income = f.account.startsWith('7')
  const place = (a) => `${t(`us.line.${a.line}`)}${a.section === 'revenue' ? '' : ` · ${t(`us.section.${a.section}`)}`}`
  async function save(p) {
    setBusy(true)
    const { data, error } = await supabase.rpc('save_usali_account', { p: { company_id: company.id, ...p } })
    setBusy(false); setConfirming(null)
    if (error) return notice.error(error, { company })
    notice.success({ title: fill(t(data.manual ? 'us.move.done' : 'us.move.undone'), { a: data.account_no }), lines: [t('dd.noEntries')] })
    setF({ account: '', line: '', section: '' }); onDone()
  }
  const pick = (k) => (e) => { setConfirming(null); setF((x) => (k === 'account' ? { account: e.target.value, line: '', section: '' } : { ...x, [k]: e.target.value })) }
  return (
    <details className="tarjeta ancho usali-cuentas no-imprimir">
      <summary>{t('us.move.title')}</summary>
      <p className="ayuda">{t('us.move.help')}</p>
      {manual.length > 0 && <ul>{manual.map((a) => <li key={a.account_no}><span className="codigo">{a.account_no}</span> {nameOf(a, language)}: {place(a)} {canWrite && <button type="button" className="secundario boton-corto" disabled={busy} onClick={() => setConfirming({ account_no: a.account_no, undo: true })}>{t('us.move.undo')}</button>}</li>)}</ul>}
      {canWrite && <>
        <div className="fila formulario-almacen">
          <label>{t('us.move.account')}<select value={f.account} onChange={pick('account')}><option value="">—</option>{accounts.map((a) => <option key={a.account_no} value={a.account_no}>{a.account_no} · {nameOf(a, language)}</option>)}</select></label>
          <label>{t('us.move.line')}<select value={f.line} disabled={!chosen} onChange={pick('line')}><option value="">{t('us.move.same')}</option>{LINES.map((l) => <option key={l} value={l}>{t(`us.line.${l}`)}</option>)}</select></label>
          {!income && <label>{t('us.move.section')}<select value={f.section} disabled={!chosen} onChange={pick('section')}><option value="">{t('us.move.auto')}</option>{SECTIONS.map((s) => <option key={s} value={s}>{t(`us.section.${s}`)}</option>)}</select></label>}
        </div>
        {chosen && <p>{fill(t('us.move.now'), { p: place(chosen) })}</p>}
        {!confirming && <button type="button" disabled={!chosen || !(f.line || f.section)} onClick={() => setConfirming({ account_no: f.account, line: f.line, section: f.section })}>{t('us.move.go')}</button>}
        {confirming && <Confirm busy={busy} label={t(confirming.undo ? 'us.move.undo' : 'us.move.go')} onCancel={() => setConfirming(null)} onOk={() => save(confirming)}
          text={fill(t(confirming.undo ? 'us.move.confirmUndo' : 'us.move.confirm'), { a: confirming.account_no })} />}
      </>}
    </details>
  )
}

// Las líneas del presupuesto que no se sabe de qué departamento son: se elige su cuenta o sus cuentas
function BudgetFree({ company, free, accounts, onDone }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [concept, setConcept] = useState(free[0].concept)
  const [parts, setParts] = useState([{ account_no: '', weight: '1' }])
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  const now = free.find((x) => x.concept === concept) ?? free[0]
  const ok = parts.every((p) => p.account_no && toNumber(p.weight) > 0)
  const set = (i, k) => (e) => { setConfirming(false); setParts((l) => l.map((p, j) => (j === i ? { ...p, [k]: e.target.value } : p))) }
  const text = (x) => (/^[a-z_]+$/.test(x.concept) ? t(`us.concept.${x.concept}`) : (language === 'en' && x.name_en) || x.concept)
  async function save() {
    setBusy(true)
    const { error } = await supabase.rpc('save_usali_budget', { p: { company_id: company.id, concept: now.concept, parts: parts.map((p) => ({ account_no: p.account_no, weight: toNumber(p.weight) })) } })
    setBusy(false); setConfirming(false)
    if (error) return notice.error(error, { company })
    notice.success({ title: fill(t('us.free.done'), { c: text(now) }), lines: [t('dd.noEntries')] })
    setParts([{ account_no: '', weight: '1' }]); onDone()
  }
  return (
    <section className="tarjeta ancho no-imprimir">
      <h3>{t('us.free.title')}</h3>
      <p className="ayuda">{t('us.free.help')}</p>
      <div className="fila formulario-almacen"><label>{t('us.free.concept')}<select value={now.concept} onChange={(e) => { setConfirming(false); setConcept(e.target.value) }}>{free.map((x) => <option key={x.concept} value={x.concept}>{text(x)} · {money(Math.abs(x.amount), language)} €</option>)}</select></label></div>
      {parts.map((p, i) => <div key={i} className="fila formulario-almacen">
        <label>{t('us.move.account')}<select value={p.account_no} onChange={set(i, 'account_no')}><option value="">—</option>{accounts.map((a) => <option key={a.account_no} value={a.account_no}>{a.account_no} · {nameOf(a, language)}</option>)}</select></label>
        {parts.length > 1 && <label>{t('us.free.weight')}<input inputMode="decimal" value={p.weight} onChange={set(i, 'weight')} /></label>}
      </div>)}
      <p><button type="button" className="secundario boton-corto" onClick={() => setParts((l) => [...l, { account_no: '', weight: '1' }])}>{t('us.free.add')}</button></p>
      {confirming ? <Confirm busy={busy} label={t('us.free.go')} onCancel={() => setConfirming(false)} onOk={save} text={fill(t('us.free.confirm'), { c: text(now) })} />
        : <button type="button" disabled={!ok} onClick={() => setConfirming(true)}>{t('us.free.go')}</button>}
    </section>
  )
}
