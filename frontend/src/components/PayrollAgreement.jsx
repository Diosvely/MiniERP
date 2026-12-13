import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money } from '../format'
import { workYear } from '../workDate'
import { useNotice } from '../notice'
import { barWidth } from '../nomina'
import ErrorBox from './ErrorBox'
import Loading from './Loading'

const dec = (v) => String(v ?? '').replace(',', '.')
const blank = (year) => ({ year, name: `Convenio de práctica ${year} (ficticio)`, seniority_amount: '0', seniority_years: '3', extra_payments: '2',
  extra_prorated: true, extra_with_seniority: true, overtime_price: '0', groups: [], bonuses: [] })

// v0.77.0 · EL CONVENIO (ADR 0088): las tablas del convenio de práctica (ficticio) de cada año: grupos profesionales
// con su grupo de cotización y salario base, antigüedad por trienios, pluses (cotizan o no), pagas extra y hora extra.
// Guardado por año para poder calcular la nómina de un mes antes de que llegue: «Copiar a {año siguiente}».
// Con nóminas contabilizadas en el año, no se cambia (la base de datos lo impide y aquí se avisa).
export default function PayrollAgreement({ company, readOnly }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [list, setList] = useState(null)        // convenios guardados (con grupos y pluses)
  const [mins, setMins] = useState([])          // bases mínimas por grupo
  const [staff, setStaff] = useState([])
  const [year, setYear] = useState(null)
  const [form, setForm] = useState(null)
  const [locked, setLocked] = useState(false)
  const [confirming, setConfirming] = useState(null)   // 'save' | 'copy'
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const m = (v) => money(v, language)
  const nameOf = (x) => (language === 'en' ? x.name_en || x.name : x.name)

  async function load(want) {
    const [a, b, e, r] = await Promise.all([
      supabase.from('labor_agreements').select('*, agreement_groups(*), agreement_bonuses(*)').eq('company_id', company.id).order('year'),
      supabase.from('ss_group_bases').select('*').order('ss_group'),
      supabase.from('employees').select('id, name, agreement_group').eq('company_id', company.id),
      supabase.from('payroll_runs').select('period').eq('company_id', company.id).eq('status', 'posted'),
    ])
    const bad = a.error || b.error || e.error || r.error
    if (bad) return setError(bad.code === 'PGRST205' || bad.code === '42P01' ? t('nomi.dbMissing') : bad.message)
    const rows = a.data ?? []
    setList(rows); setMins(b.data ?? []); setStaff(e.data ?? [])
    const y = want ?? (rows.some((x) => x.year === workYear(company)) ? workYear(company) : rows[rows.length - 1]?.year ?? workYear(company))
    setYear(y)
    const cur = rows.find((x) => x.year === y)
    setForm(cur ? {
      ...cur, seniority_amount: String(cur.seniority_amount), seniority_years: String(cur.seniority_years), extra_payments: String(cur.extra_payments),
      overtime_price: String(cur.overtime_price),
      groups: [...cur.agreement_groups].sort((g, h) => g.sort - h.sort).map((g) => ({ ...g, ss_group: String(g.ss_group), base_salary: String(g.base_salary) })),
      bonuses: [...cur.agreement_bonuses].sort((g, h) => g.sort - h.sort).map((g) => ({ ...g, amount: String(g.amount) })),
    } : blank(y))
    setLocked((r.data ?? []).some((x) => String(x.period).startsWith(String(y))))
  }
  useEffect(() => { Promise.resolve().then(() => load()) }, [company.id])   // eslint-disable-line react-hooks/exhaustive-deps

  if (error && !form) return <section className="tarjeta"><h2>{t('nomi.agr.title')}</h2><ErrorBox error={error} company={company} /></section>
  if (!list || !form) return <Loading />

  const editable = !readOnly && !locked
  const years = [...new Set([...list.map((x) => x.year), year])].sort()
  const saved = list.some((x) => x.year === year)
  const minOf = (g) => mins.find((x) => x.year === year && x.ss_group === Number(g))
  const maxSalary = Math.max(...form.groups.map((g) => Number(dec(g.base_salary)) || 0), 0)
  const setG = (i, k, v) => setForm((f) => ({ ...f, groups: f.groups.map((g, j) => (j === i ? { ...g, [k]: v } : g)) }))
  const setB = (i, k, v) => setForm((f) => ({ ...f, bonuses: f.bonuses.map((g, j) => (j === i ? { ...g, [k]: v } : g)) }))
  const valid = form.groups.length > 0 && form.groups.every((g) => g.code && g.name && Number(dec(g.base_salary)) > 0 && Number(g.ss_group) >= 1 && Number(g.ss_group) <= 11)

  async function save() {
    setBusy(true); setError('')
    const { error: e } = await supabase.rpc('save_agreement', { p: {
      company_id: company.id, year, name: form.name, seniority_amount: dec(form.seniority_amount), seniority_years: Number(form.seniority_years),
      extra_payments: Number(form.extra_payments), extra_prorated: form.extra_prorated, extra_with_seniority: form.extra_with_seniority,
      overtime_price: dec(form.overtime_price),
      groups: form.groups.map((g) => ({ code: g.code, name: g.name, name_en: g.name_en, ss_group: Number(g.ss_group), base_salary: dec(g.base_salary),
        salary_unit: g.salary_unit ?? 'month' })),
      // v0.78.0 · atributos de cada concepto (ADR 0089): salarial o no, cotiza, tributa, por qué unidad y si es variable
      bonuses: form.bonuses.map((g) => ({ code: g.code, name: g.name, name_en: g.name_en, amount: dec(g.amount), contributes: g.contributes,
        salary_kind: g.salary_kind ?? 'salary', tax: g.tax ?? 'taxable', unit: g.unit ?? 'month', variable: Boolean(g.variable) })) } })
    setBusy(false); setConfirming(null)
    if (e) return notice.error(e, { company })
    notice.success({ title: t('nomi.agr.savedTitle').replace('{y}', year), lines: [t('nomi.agr.savedHelp')] })
    load(year)
  }
  async function copy() {
    setBusy(true)
    const { error: e } = await supabase.rpc('copy_agreement', { p_company: company.id, p_from: year, p_to: year + 1 })
    setBusy(false); setConfirming(null)
    if (e) return notice.error(e, { company })
    notice.success({ title: t('nomi.agr.copiedTitle').replace('{y}', year + 1), lines: [t('nomi.agr.copiedHelp').replace('{y}', year + 1)] })
    load(year + 1)
  }

  return (
    <>
      <section className="tarjeta convenio">
        <div className="escandallo-cabecera">
          <div>
            <h2>{t('nomi.agr.title')}</h2>
            <p className="ayuda">{t('nomi.agr.intro')}</p>
          </div>
          <div className="pestanas-anio" role="tablist" aria-label={t('nomi.agr.year')}>
            {years.map((y) => <button key={y} type="button" role="tab" aria-selected={y === year} className={y === year ? 'activa' : 'secundario'} onClick={() => load(y)}>{y}</button>)}
          </div>
        </div>
        {!saved && <p className="aviso-suave">{t('nomi.agr.none').replace('{y}', year)}</p>}
        {locked && <p className="aviso-suave">🔒 {t('nomi.agr.locked').replace('{y}', year)}</p>}
        <p className="ayuda">{t('nomi.agr.fictitious')}</p>

        <h3>{t('nomi.agr.groups')}</h3>
        <div className="tabla-ancha" tabIndex={0} role="region" aria-label={t('nomi.agr.groups')}>
          <table className="tabla-convenio">
            <thead><tr>
              <th scope="col">{t('nomi.agr.group')}</th><th scope="col" className="num">{t('nomi.agr.ssGroup')}</th>
              <th scope="col" className="num">{t('nomi.agr.salary')}</th><th scope="col" className="grafico-col" aria-hidden="true" />
              <th scope="col" className="num">{t('nomi.agr.minBase')}</th><th scope="col" className="num">{t('nomi.agr.staff')}</th>
              {editable && <th scope="col" />}
            </tr></thead>
            <tbody>{form.groups.map((g, i) => {
              const min = minOf(g.ss_group)
              const people = staff.filter((s) => s.agreement_group === g.code)
              return (
                <tr key={i}>
                  <td>{editable
                    ? <><input aria-label={t('nomi.agr.groupName')} value={g.name} maxLength={80} onChange={(e) => setG(i, 'name', e.target.value)} />
                        <input aria-label={t('nomi.agr.code')} className="codigo-corto" value={g.code} maxLength={12} onChange={(e) => setG(i, 'code', e.target.value.toUpperCase())} /></>
                    : <><strong>{nameOf(g)}</strong> <span className="codigo">{g.code}</span></>}
                    {editable ? <label className="opcion por-dias" title={t('nomi.agrx.perDayHelp')}><input type="checkbox" checked={g.salary_unit === 'day'}
                      onChange={(e) => setG(i, 'salary_unit', e.target.checked ? 'day' : 'month')} /> {t('nomi.agrx.perDay')}</label>
                      : g.salary_unit === 'day' && <span className="insignia" title={t('nomi.agrx.perDayHelp')}>{t('nomi.agrx.perDay')} · 30 × {(Number(g.base_salary) / 30).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { minimumFractionDigits: 3, maximumFractionDigits: 3 })}</span>}</td>
                  <td className="num">{editable
                    ? <select aria-label={t('nomi.agr.ssGroup')} value={g.ss_group} onChange={(e) => setG(i, 'ss_group', e.target.value)}>
                        {Array.from({ length: 11 }, (_, k) => k + 1).map((n) => <option key={n} value={n}>{n}</option>)}</select>
                    : <span className="insignia">{g.ss_group}</span>}</td>
                  <td className="num">{editable
                    ? <input inputMode="decimal" aria-label={t('nomi.agr.salary')} value={g.base_salary} onChange={(e) => setG(i, 'base_salary', e.target.value)} />
                    : <strong>{m(g.base_salary)}</strong>}</td>
                  <td className="grafico-col" aria-hidden="true"><span className="barra-pista"><span className="barra-relleno c640" style={{ width: `${barWidth(dec(g.base_salary), maxSalary)}%` }} /></span></td>
                  <td className="num">{min ? m(min.min_base) : '—'}</td>
                  <td className="num" title={people.map((s) => s.name).join(', ')}>{people.length ? people.map((s) => s.name).join(', ') : '—'}</td>
                  {editable && <td><button type="button" className="secundario" aria-label={t('nomi.agr.remove')} onClick={() => setForm((f) => ({ ...f, groups: f.groups.filter((_, j) => j !== i) }))}>✕</button></td>}
                </tr>)
            })}</tbody>
          </table>
        </div>
        {editable && <button type="button" className="secundario" onClick={() => setForm((f) => ({ ...f, groups: [...f.groups, { code: '', name: '', ss_group: '10', base_salary: '' }] }))}>+ {t('nomi.agr.addGroup')}</button>}
        <p className="ayuda">{t('nomi.agr.minHelp')}</p>

        <h3>{t('nomi.agr.rules')}</h3>
        <div className="reglas-convenio">
          <div className="regla">
            <span className="regla-icono" aria-hidden="true">⏳</span>
            <div><strong>{t('nomi.agr.seniority')}</strong>
              {editable ? <label>{t('nomi.agr.perTrienio')}<input inputMode="decimal" value={form.seniority_amount} onChange={(e) => setForm({ ...form, seniority_amount: e.target.value })} /></label>
                : <p>{t('nomi.agr.seniorityText').replace('{m}', m(form.seniority_amount)).replace('{y}', form.seniority_years)}</p>}</div>
          </div>
          <div className="regla">
            <span className="regla-icono" aria-hidden="true">🎁</span>
            <div><strong>{t('nomi.agr.extras')}</strong>
              {editable ? (<>
                <label>{t('nom.extras')}<select value={form.extra_payments} onChange={(e) => setForm({ ...form, extra_payments: e.target.value })}>
                  {[0, 1, 2, 3, 4].map((n) => <option key={n} value={n}>{n}</option>)}</select></label>
                <label className="opcion"><input type="checkbox" checked={form.extra_prorated} onChange={(e) => setForm({ ...form, extra_prorated: e.target.checked })} /> {t('nomi.agr.prorated')}</label>
              </>) : <p>{t(form.extra_prorated ? 'nomi.agr.extrasTextP' : 'nomi.agr.extrasTextN').replace('{n}', form.extra_payments)}</p>}</div>
          </div>
          <div className="regla">
            <span className="regla-icono" aria-hidden="true">⏱</span>
            <div><strong>{t('nomi.agr.overtime')}</strong>
              {editable ? <label>{t('nomi.agr.perHour')}<input inputMode="decimal" value={form.overtime_price} onChange={(e) => setForm({ ...form, overtime_price: e.target.value })} /></label>
                : <p>{t('nomi.agr.overtimeText').replace('{m}', m(form.overtime_price))}</p>}</div>
          </div>
        </div>

        <h3>{t('nomi.agr.bonuses')}</h3>
        {form.bonuses.length === 0 && !editable ? <p className="ayuda">{t('nomi.agr.noBonuses')}</p> : (
          <ul className="pluses">
            {form.bonuses.map((b, i) => (
              <li key={i} className="plus">
                {editable ? (<>
                  <input aria-label={t('nomi.agr.bonusName')} value={b.name} onChange={(e) => setB(i, 'name', e.target.value)} />
                  <input aria-label={t('nomi.agr.code')} className="codigo-corto" value={b.code} onChange={(e) => setB(i, 'code', e.target.value.toUpperCase())} />
                  <input inputMode="decimal" aria-label={t('nomi.agr.amount')} value={b.amount} onChange={(e) => setB(i, 'amount', e.target.value)} />
                  <label className="opcion"><input type="checkbox" checked={b.contributes} onChange={(e) => setB(i, 'contributes', e.target.checked)} /> {t('nomi.agr.contributes')}</label>
                  <select aria-label={t('nomi.agrx.kind')} value={b.salary_kind ?? 'salary'} onChange={(e) => setB(i, 'salary_kind', e.target.value)}>
                    {['salary', 'non_salary'].map((k) => <option key={k} value={k}>{t(`nomi.agrx.${k}`)}</option>)}</select>
                  <select aria-label={t('nomi.agrx.tax')} value={b.tax ?? 'taxable'} onChange={(e) => setB(i, 'tax', e.target.value)}>
                    {['taxable', 'exempt', 'not_subject'].map((k) => <option key={k} value={k}>{t(`nomi.agrx.${k}`)}</option>)}</select>
                  <select aria-label={t('nomi.agrx.unit')} value={b.unit ?? 'month'} onChange={(e) => setB(i, 'unit', e.target.value)}>
                    {['month', 'day', 'hour', 'unit'].map((k) => <option key={k} value={k}>{t(`nomi.agrx.unitOpt.${k}`)}</option>)}</select>
                  <label className="opcion"><input type="checkbox" checked={Boolean(b.variable)} onChange={(e) => setB(i, 'variable', e.target.checked)} /> {t('nomi.agrx.variable')}</label>
                  <button type="button" className="secundario" aria-label={t('nomi.agr.remove')} onClick={() => setForm((f) => ({ ...f, bonuses: f.bonuses.filter((_, j) => j !== i) }))}>✕</button>
                </>) : (<>
                  <strong>{nameOf(b)}</strong> <span>{m(b.amount)} € / {t('nomi.agr.month')}</span>
                  <span className="marcas">
                    <i className={`marca ${b.salary_kind ?? 'salary'}`}>{t(`nomi.tag.${b.salary_kind ?? 'salary'}`)}</i>
                    <i className={`marca ${b.contributes ? 'contrib' : 'no_contrib'}`}>{t(b.contributes ? 'nomi.tag.contrib' : 'nomi.tag.no_contrib')}</i>
                    <i className={`marca ${b.tax ?? 'taxable'}`}>{t(`nomi.tag.${b.tax ?? 'taxable'}`)}</i>
                    {b.variable && <i className="marca variable">{t('nomi.tag.variable')}</i>}
                  </span>
                </>)}
              </li>))}
          </ul>)}
        {editable && <button type="button" className="secundario" onClick={() => setForm((f) => ({ ...f, bonuses: [...f.bonuses, { code: '', name: '', amount: '', contributes: true, salary_kind: 'salary', tax: 'taxable', unit: 'month', variable: false }] }))}>+ {t('nomi.agr.addBonus')}</button>}

        <ErrorBox error={error} company={company} />
        {!readOnly && (confirming ? (
          <div className="anular">
            <p>{confirming === 'save' ? t('nomi.agr.confirmSave').replace('{y}', year).replace('{g}', form.groups.length)
              : t('nomi.agr.confirmCopy').replace('{a}', year).replace('{b}', year + 1)}</p>
            <div className="fila">
              <button type="button" className="secundario" onClick={() => setConfirming(null)}>{t('cancel')}</button>
              <button type="button" disabled={busy} onClick={confirming === 'save' ? save : copy}>{t(confirming === 'save' ? 'nomi.agr.save' : 'nomi.agr.copy').replace('{y}', year + 1)}</button>
            </div>
          </div>
        ) : (
          <div className="fila">
            {editable && <button type="button" disabled={busy || !valid} onClick={() => setConfirming('save')}>{t('nomi.agr.save')}</button>}
            {saved && !list.some((x) => x.year === year + 1) && <button type="button" className="secundario" disabled={busy} onClick={() => setConfirming('copy')}>{t('nomi.agr.copy').replace('{y}', year + 1)}</button>}
          </div>))}
      </section>
    </>
  )
}
