import { useCallback, useEffect, useState } from 'react'
import { useI18n } from '../i18n'
import { supabase } from '../supabase'
import { useNotice } from '../notice'
import { behaviourGroups } from '../costs'
import ErrorBox from './ErrorBox'
import Loading from './Loading'

// v0.75.0 · FIJO O VARIABLE, POR CUENTA (ADR 0086): la clasificación de cada cuenta de gasto de la empresa, en la
// fábrica y en administración y venta. Trae una regla por defecto (AF-77) que se puede cambiar cuenta a cuenta; es la
// base del margen de contribución, del punto muerto y, más adelante, del pronóstico. Al guardar, los meses en borrador
// se vuelven a marcar (los cerrados no cambian). Lo hace erp.save_expense_behaviour; la lista, erp.expense_behaviour_list.
// v0.76.0 (AF-79): al cambiar una cuenta de fábrica, aviso: la parte variable de la ficha de costo no cambia sola.
export default function CostBehaviour({ company, readOnly }) {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [rows, setRows] = useState(null)
  const [error, setError] = useState('')
  const [edits, setEdits] = useState({})   // «scope|prefix» → 'fixed' | 'variable' | 'default'
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  const [reload, setReload] = useState(0)
  const [adding, setAdding] = useState({ scope: 'admin', prefix: '', behavior: 'variable' })
  const canWrite = !readOnly && ['admin', 'accountant'].includes(company.my_role)

  useEffect(() => {
    let alive = true
    supabase.rpc('expense_behaviour_list', { p_company: company.id }).then(({ data, error: e }) => {
      if (!alive) return
      if (e) return setError(e.code === 'PGRST202' || e.code === '42883' ? 'dbMissing4' : e.message)
      setError(''); setRows(data?.rows ?? [])
    })
    return () => { alive = false }
  }, [company.id, reload])
  const refresh = useCallback(() => setReload((n) => n + 1), [])

  if (error) return <section className="tarjeta"><h2>{t('cost.beh.title')}</h2>{error === 'dbMissing4' ? <p>{t('cost.dbMissing4')}</p> : <ErrorBox error={error} company={company} />}</section>
  if (!rows) return <Loading />

  const key = (r) => `${r.scope}|${r.prefix}`
  const pending = Object.entries(edits).map(([k, behavior]) => { const [scope, prefix] = k.split('|'); return { scope, prefix, behavior } })
  const valid = /^6[0-9]{0,7}$/.test(adding.prefix.trim())
  const groups = behaviourGroups(rows)
  const label = (r) => (language === 'en' ? r.label_en || r.label : r.label) ?? ''
  const current = (r) => {
    const e = edits[key(r)]
    if (!e) return r.behavior
    return e === 'default' ? r.default : e
  }

  async function save() {
    setBusy(true)
    const { data, error: e } = await supabase.rpc('save_expense_behaviour', { p: { company_id: company.id, rows: pending } })
    setBusy(false); setConfirming(false)
    if (e) return notice.error(e, { company })
    setEdits({}); refresh()
    notice.success({ title: t('cost.beh.savedTitle'),
      lines: [t('cost.beh.savedRows').replace('{n}', data?.rows ?? 0), t('cost.beh.savedRemarked').replace('{n}', data?.remarked ?? 0), t('cost.beh.savedHelp'),
        ...(data?.standard_warning ? [t('cost.beh.factoryWarning')] : [])] })
  }

  return (
    <section className="tarjeta clasificacion-gasto">
      <h2>{t('cost.beh.title')}</h2>
      <p className="ayuda">{t('cost.beh.intro')}</p>
      {['factory', 'admin'].map((scope) => (
        <div key={scope}>
          <h3>{t(`cost.beh.scope.${scope}`)}</h3>
          <div className="tabla-ancha">
            <table className="tabla-costes">
              <thead><tr><th>{t('cost.beh.account')}</th><th>{t('cost.beh.what')}</th><th>{t('cost.beh.behavior')}</th><th>{t('cost.beh.rule')}</th></tr></thead>
              <tbody>
                {(groups[scope] ?? []).map((r) => {
                  const v = current(r)
                  const changed = edits[key(r)] ? edits[key(r)] !== 'default' && edits[key(r)] !== r.default : r.changed
                  return (
                    <tr key={key(r)} className={changed ? 'cambiada' : ''}>
                      <td className="codigo">{r.prefix}{r.in_use && <> <span className="insignia en-uso">{t('cost.beh.inUse')}</span></>}</td>
                      <td>{label(r)}</td>
                      <td>
                        {canWrite ? (
                          <select aria-label={t('cost.beh.behaviorOf').replace('{c}', r.prefix)} value={v}
                                  onChange={(e) => setEdits((x) => ({ ...x, [key(r)]: e.target.value === r.default ? 'default' : e.target.value }))}>
                            <option value="fixed">{t('cost.beh.fixed')}</option>
                            <option value="variable">{t('cost.beh.variable')}</option>
                          </select>) : <span className={`insignia comportamiento ${v}`}>{t(`cost.beh.${v}`)}</span>}
                      </td>
                      <td className="ayuda">{changed ? t('cost.beh.changed').replace('{d}', t(`cost.beh.${r.default}`)) : t('cost.beh.byDefault')}</td>
                    </tr>)
                })}
              </tbody>
            </table>
          </div>
        </div>))}
      {canWrite && (
        <div className="fila anadir-cuenta">
          <label>{t('cost.beh.addScope')}
            <select value={adding.scope} onChange={(e) => setAdding((a) => ({ ...a, scope: e.target.value }))}>
              <option value="factory">{t('cost.beh.scope.factory')}</option><option value="admin">{t('cost.beh.scope.admin')}</option>
            </select></label>
          <label>{t('cost.beh.addAccount')}
            <input value={adding.prefix} inputMode="numeric" maxLength={8} placeholder="62300002" onChange={(e) => setAdding((a) => ({ ...a, prefix: e.target.value }))} /></label>
          <label>{t('cost.beh.behavior')}
            <select value={adding.behavior} onChange={(e) => setAdding((a) => ({ ...a, behavior: e.target.value }))}>
              <option value="fixed">{t('cost.beh.fixed')}</option><option value="variable">{t('cost.beh.variable')}</option>
            </select></label>
          <button type="button" className="secundario" disabled={!valid} onClick={() => {
            const k = `${adding.scope}|${adding.prefix.trim()}`
            setEdits((x) => ({ ...x, [k]: adding.behavior }))
            if (!rows.some((r) => key(r) === k)) setRows((rs) => [...rs, { scope: adding.scope, prefix: adding.prefix.trim(), behavior: adding.behavior, default: null, label: '', changed: true }])
            setAdding((a) => ({ ...a, prefix: '' }))
          }}>+ {t('cost.beh.add')}</button>
        </div>)}
      {canWrite && pending.length > 0 && !confirming && (
        <div className="fila">
          <button type="button" className="secundario" onClick={() => { setEdits({}); refresh() }}>{t('cancel')}</button>
          <button type="button" onClick={() => setConfirming(true)}>{t('cost.beh.save').replace('{n}', pending.length)}</button>
        </div>)}
      {confirming && (
        <div className="anular">
          <p>{t('cost.beh.confirm').replace('{n}', pending.length)}</p>
          {pending.some((r) => r.scope === 'factory') && <p className="aviso-suave">⚠ {t('cost.beh.factoryWarning')}</p>}
          <div className="fila">
            <button type="button" className="secundario" onClick={() => setConfirming(false)}>{t('cancel')}</button>
            <button type="button" disabled={busy} onClick={save}>{t('cost.beh.saveNow')}</button>
          </div>
        </div>)}
      <p className="ayuda">{t('cost.beh.help')}</p>
    </section>
  )
}
