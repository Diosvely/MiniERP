import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money } from '../format'
import ErrorBox from './ErrorBox'
import Link from './Link'
import { companyPath } from '../router'
import { checklistSummary } from '../adjustments'
import FxYearEnd from './FxYearEnd'

const WIZ_ICON = { done: '✓', pending: '✕', review: '👁', na: '–' }
const WIZ_CLASS = { done: 'ok', pending: 'warning', review: 'info', na: 'na' }

// Cierre del ejercicio en 4 pasos, como un asistente de cierre
//   (en los ERP: cerrar la cuenta de resultados + cerrar el año + arrastre de saldos)
export default function YearClosing({ company, readOnly }) {
  const { t, language } = useI18n()
  const [years, setYears] = useState([])
  const [year, setYear] = useState(null)
  const [data, setData] = useState(null)
  const [history, setHistory] = useState([])
  const [steps, setSteps] = useState([])            // v0.37.0 · asistente de cierre
  const [accept, setAccept] = useState(false)
  const [confirming, setConfirming] = useState(null)   // 'close' | 'reopen'
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [message, setMessage] = useState('')

  const m = (v) => money(v, language)
  const isAdmin = !readOnly && company.my_role === 'admin'

  // v0.88.0 · leer (sin tocar el estado) y enseñar, por separado: los efectos solo ponen en marcha la lectura
  const readYears = () => supabase.from('fiscal_years').select('year, status')
    .eq('company_id', company.id).order('year')
  const loadYears = (keep) => readYears().then((r) => showYears(r, keep))
  function showYears({ data, error }, keep) {
    if (error) return setError(error.message)
    setYears(data)
    // Por defecto, el ejercicio abierto más antiguo: los ejercicios se cierran en orden
    if (!keep) setYear(data.find((y) => y.status === 'open')?.year ?? data[data.length - 1]?.year ?? null)
  }

  // v0.88.0 · leer (sin tocar el estado) y enseñar, por separado: el efecto solo pone en marcha la lectura
  const read = () => Promise.all([
    supabase.rpc('year_closing_preview', { p_company: company.id, p_year: Number(year) }),
    supabase.rpc('closing_checklist', { p_company: company.id, p_year: Number(year) }),
    supabase.from('v_year_closings').select('*').eq('company_id', company.id)
      .order('year', { ascending: false }).order('created_at', { ascending: false }),
  ])
  function show([p, k, h]) {
    if (p.error) { setData(null); setError(p.error.message) } else { setError(''); setData(p.data) }
    if (!h.error) setHistory(h.data)
    setSteps(k.error ? [] : (k.data ?? []))
  }
  const load = () => (year ? read().then(show) : Promise.resolve())

  useEffect(() => { loadYears(false) }, [company.id])   // eslint-disable-line react-hooks/exhaustive-deps -- loadYears solo depende de la empresa
  // Otro ejercicio: se quitan la aceptación de los avisos y la confirmación pendiente al pintar (estado derivado, sin efecto)
  const [yearBefore, setYearBefore] = useState(year)
  if (year !== yearBefore) { setYearBefore(year); setAccept(false); setConfirming(null) }
  useEffect(() => { load() }, [year])   // eslint-disable-line react-hooks/exhaustive-deps -- load lee el ejercicio elegido

  async function run(fn, args, okText) {
    setError(''); setMessage(''); setBusy(true)
    const { error } = await supabase.rpc(fn, args)
    setBusy(false); setConfirming(null)
    if (error) return setError(error.message)
    setMessage(okText)
    await loadYears(true)
    load()
  }

  const close = () => run('close_fiscal_year',
    { p_company: company.id, p_year: Number(year), p_accept_warnings: accept },
    t('yearClosedMsg').replace('{y}', year))
  const reopen = () => run('reopen_fiscal_year',
    { p_company: company.id, p_year: Number(year) },
    t('yearReopenedMsg').replace('{y}', year))

  if (years.length === 0) {
    return <section className="tarjeta"><h2>{t('yearClosingTitle')}</h2><p>{t('noFiscalYears')}</p></section>
  }

  const checks = data?.checks ?? []
  const result = Number(data?.result ?? 0)
  const icon = { error: '✕', warning: '⚠', info: 'ℹ' }
  const linesTable = (lines, swap) => (
    <div className="tabla-scroll">
      <table>
        <thead><tr><th>{t('account')}</th><th className="num">{t('debit')}</th><th className="num">{t('credit')}</th></tr></thead>
        <tbody>
          {lines.map((l) => {
            const [d, c] = swap ? [l.credit, l.debit] : [l.debit, l.credit]
            return (
              <tr key={l.account_no}>
                <td><span className="codigo">{l.account_no}</span> {l.account_name}</td>
                <td className="num">{Number(d) ? m(d) : ''}</td>
                <td className="num">{Number(c) ? m(c) : ''}</td>
              </tr>
            )
          })}
        </tbody>
      </table>
    </div>
  )

  return (
    <>
      <section className="tarjeta">
        <h2>{t('yearClosingTitle')}</h2>
        <p className="ayuda">{t('yearClosingIntro')}</p>
        <p className="ayuda">{t('closingAdjustmentsHint')}{' '}
          <Link to={companyPath(company.id, 'adjustments')} className="enlace">{t('nav.adjustments.label')} →</Link></p>
        <label className="ejercicio-cierre">{t('year')}
          <select value={year ?? ''} onChange={(e) => setYear(e.target.value)}>
            {years.map((y) => (
              <option key={y.year} value={y.year}>{y.year} · {t(`fiscalYearStatus.${y.status}`)}</option>
            ))}
          </select>
        </label>
        <ErrorBox error={error} company={company} />
        {message && <p className="exito">✓ {message}</p>}
      </section>

      {steps.length > 0 && (
        <section className="tarjeta asistente-cierre">
          <h2>{t('wiz.title').replace('{y}', year)}</h2>
          <p className="ayuda">{t('wiz.intro')}</p>
          <p className="resumen-comprobaciones" role="status">
            {['done', 'pending', 'review', 'na'].filter((st) => checklistSummary(steps)[st]).map((st) => (
              <span key={st} className={`insignia-estado ${WIZ_CLASS[st]}`}>{WIZ_ICON[st]} {t(`wiz.count.${st}`).replace('{n}', checklistSummary(steps)[st])}</span>))}
          </p>
          <ol className="pasos-cierre">
            {steps.map((x) => (
              <li key={x.code} className={`paso-cierre ${x.status}`}>
                <span className={`insignia-estado ${WIZ_CLASS[x.status]}`} aria-label={t(`wiz.status.${x.status}`)}>{WIZ_ICON[x.status]}</span>
                <span className="paso-texto">
                  <strong>{t(`wiz.step.${x.code}.title`).replace('{tax}', x.detail?.tax === 'IGIC' ? 'IGIC' : 'IVA')}</strong>
                  <small>{t(x.detail?.open_months ? 'wiz.step.inventory.openMonths' : `wiz.step.${x.code}.${x.status}`).replace('{m}', x.detail?.open_months ?? '')
                    .replace('{n}', x.detail?.pending ?? x.detail?.not_reviewed ?? x.detail?.overdue_6m ?? x.detail?.open ?? '')
                    .replace('{s}', x.detail?.settled ?? '').replace('{tax}', x.detail?.tax === 'IGIC' ? 'IGIC' : 'IVA')
                    .replace('{c}', x.detail?.collected ?? '')}</small>
                </span>
                {x.status !== 'done' && x.status !== 'na' && x.code !== 'close' && x.screen !== 'closing' && (
                  <Link to={companyPath(company.id, x.detail?.open_months ? 'stock' : x.screen)} className="enlace">{t('err.goTo')} {t(`nav.${x.detail?.open_months ? 'stock' : x.screen}.label`).replace('{tax}', x.detail?.tax === 'IGIC' ? 'IGIC' : 'IVA')} →</Link>)}
              </li>))}
          </ol>
        </section>
      )}

      {/* v0.91.0 · paso 12: los tipos de cambio al 31-12, aquí mismo (con vista previa) */}
      {steps.some((x) => x.code === 'fx_differences' && x.status !== 'na') && (
        <FxYearEnd company={company} endDate={`${year}-12-31`} closed={data?.closed} readOnly={readOnly}
                   onDone={load} />
      )}

      {data && (
        <section className="tarjeta cierre">
          <h2>
            {t('fiscalYear')} {data.year}{' '}
            <span className={data.closed ? 'insignia cerrado' : 'insignia'}>{t(`fiscalYearStatus.${data.status}`)}</span>
          </h2>

          {/* Resultado del ejercicio: lo que la regularización lleva a la 129 */}
          <div className={result >= 0 ? 'cuadre ok' : 'cuadre descuadre'}>
            <span>{t('yearResult')} ({data.result_account_no})</span>
            <strong>{result >= 0 ? t('profit') : t('loss')}: {m(Math.abs(result))}</strong>
          </div>

          {data.closed ? (
            <>
              <p className="exito">✓ {t('yearIsClosed')
                .replace('{a}', data.entries?.closing_pl ?? '—')
                .replace('{b}', data.entries?.closing ?? '—')
                .replace('{c}', data.entries?.opening ?? '—')
                .replace('{y}', Number(data.year) + 1)}</p>
              <p className="ayuda">{t('reopenHelp')}</p>
              {isAdmin && data.can_reopen && confirming !== 'reopen' && (
                <button type="button" className="secundario" onClick={() => setConfirming('reopen')}>↩ {t('reopenYear')}</button>
              )}
              {isAdmin && !data.can_reopen && <p className="ayuda">{t('reopenNextFirst').replace('{y}', Number(data.year) + 1)}</p>}
              {confirming === 'reopen' && (
                <div className="anular">
                  <p>{t('confirmReopen').replace('{y}', data.year)}</p>
                  <div className="fila">
                    <button type="button" className="secundario" onClick={() => setConfirming(null)}>{t('cancel')}</button>
                    <button type="button" disabled={busy} onClick={reopen}>{t('reopenYear')}</button>
                  </div>
                </div>
              )}
            </>
          ) : (
            <>
              <ol className="pasos-cierre">
                <li>
                  <h3>{t('closingStep1')}</h3>
                  {checks.filter((c) => c.severity !== 'info').length === 0 && <p className="exito">✓ {t('allChecksOk')}</p>}
                  <ul className="comprobaciones">
                    {checks.map((c) => (
                      <li key={c.code} className={c.severity}>
                        <span className="icono">{icon[c.severity]}</span> {t(`check.${c.code}`).replace('{d}', c.detail)}
                      </li>
                    ))}
                  </ul>
                </li>
                <li>
                  <h3>{t('closingStep2')} · {data.closing_date}</h3>
                  <p className="ayuda">{t('closingPlHelp')}</p>
                  {data.closing_pl_lines.length === 0 ? <p className="ayuda">{t('noLinesToClose')}</p> : (
                    <details>
                      <summary>{t('seeEntryLines').replace('{n}', data.closing_pl_lines.length)}</summary>
                      {linesTable(data.closing_pl_lines)}
                    </details>
                  )}
                </li>
                <li>
                  <h3>{t('closingStep3')} · {data.closing_date}</h3>
                  <p className="ayuda">{t('closingHelp')}</p>
                  {data.closing_lines.length === 0 ? <p className="ayuda">{t('noLinesToClose')}</p> : (
                    <details>
                      <summary>{t('seeEntryLines').replace('{n}', data.closing_lines.length)}</summary>
                      {linesTable(data.closing_lines)}
                    </details>
                  )}
                </li>
                <li>
                  <h3>{t('closingStep4')} · {data.opening_date}</h3>
                  <p className="ayuda">{t('openingHelp').replace('{y}', Number(data.year) + 1)}</p>
                  {data.closing_lines.length > 0 && (
                    <details>
                      <summary>{t('seeEntryLines').replace('{n}', data.closing_lines.length)}</summary>
                      {linesTable(data.closing_lines, true)}
                    </details>
                  )}
                </li>
              </ol>

              {!isAdmin && <p className="ayuda">{t('onlyAdminCloses')}</p>}
              {isAdmin && data.can_close && data.has_warnings && (
                <label className="opcion">
                  <input type="checkbox" checked={accept} onChange={(e) => setAccept(e.target.checked)} /> {t('acceptWarnings')}
                </label>
              )}
              {isAdmin && confirming !== 'close' && (
                <button type="button" disabled={!data.can_close || (data.has_warnings && !accept)}
                        onClick={() => setConfirming('close')}>
                  🔒 {t('closeYear').replace('{y}', data.year)}
                </button>
              )}
              {confirming === 'close' && (
                <div className="anular">
                  <p>{t('confirmClose').replace('{y}', data.year).replace('{y2}', Number(data.year) + 1)}</p>
                  <div className="fila">
                    <button type="button" className="secundario" onClick={() => setConfirming(null)}>{t('cancel')}</button>
                    <button type="button" disabled={busy} onClick={close}>🔒 {t('closeYear').replace('{y}', data.year)}</button>
                  </div>
                </div>
              )}
            </>
          )}
        </section>
      )}

      <section className="tarjeta">
        <h2>{t('closingHistory')}</h2>
        {history.length === 0 && <p>{t('noClosings')}</p>}
        <ul>
          {history.map((h) => (
            <li key={h.id} className={h.status === 'cancelled' ? 'bloqueado' : ''}>
              <strong>{t('fiscalYear')} {h.year}</strong>
              <span>
                {Number(h.result) >= 0 ? t('profit') : t('loss')} {m(Math.abs(h.result))}
                {' · '}{t('entries')} {h.closing_pl_no ?? '—'}, {h.closing_no ?? '—'} · {t('openingShort')} {h.opening_no ?? '—'}
                {h.status === 'cancelled' && ` · ${t('reopened')}`}
              </span>
            </li>
          ))}
        </ul>
      </section>
    </>
  )
}
