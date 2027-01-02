import { Fragment, Suspense, lazy, useEffect, useState } from 'react'
import { Box } from 'lucide-react'
import { ICON } from '../icons'
import { supabase } from '../supabase'
import { useAiTopic } from '../aiContext'
import { useI18n } from '../i18n'
import { workDate, workYear } from '../workDate'
import { money } from '../format'
import { COMP_RATIOS, COMPARE_WITH, DEFAULT_COMPARE, balancePrevDate, changePct, openingMismatches, prevCutoff, timesBigger } from '../compare'
import ErrorBox from './ErrorBox'
import ReportActions from './ReportActions'
import { downloadXlsx, fileName } from '../exportXlsx'
import DateField from './DateField'
import MonthPicker from './MonthPicker'
import SimulationToggle, { SimulationBanner } from './SimulationToggle'
import { moveToYear, reportBase, routePeriod, simTitle } from '../reportPeriod'
import { accountSubLine, anomalyByAccount, anomalyCounts } from '../anomalies'
import { balanceKeys, bigDeviation, effect, extremes, margins, resultBridge, salesShares, structure } from '../statementStory'
import { waterfall } from '../chart'
import { euros, zoneStatus } from '../dashboards'
import Waterfall from './Waterfall'
import ReportRules from './ReportRules'
import { companyPath } from '../router'
import Link from './Link'
import Sources from './Sources'
import { BALANCE_MODELS, modelFor, modelSource, readModel, saveModel } from '../balanceModels'

// v1.1.0 · las maquetas pesan: solo se descargan al pulsar «Ver en 3D»
const Balance3D = lazy(() => import('./Balance3D'))
const Income3D = lazy(() => import('./Income3D'))   // v1.2.0

// Balance de situación y Cuenta de Pérdidas y Ganancias (modelo PYMES del PGC)
//   statement: 'balance' | 'pyg' · columnas ejercicio actual y anterior, como en las cuentas anuales
// v0.30.0 · ANÁLISIS HORIZONTAL: variación en importe y en % frente al ejercicio anterior, y el anterior también al
// desplegar una partida. Con fecha de corte (0032): la PyG se compara con el mismo periodo del año anterior y el
// Balance con el cierre del ejercicio anterior (NIC 34). La variación no lleva color: que suba un gasto o un ingreso
// no es "bueno" o "malo" por sí solo; el signo y el % bastan para ver dónde mirar.
// v0.51.0 · «hasta» con la fecha rápida y los botones de mes, y la simulación con los asientos en edición (ADR 0051).
// v0.57.0 · SALDOS AL REVÉS (ADR 0057): el ERP no compensa; en el Balance avisa con una franja, un ⚠ en cada partida
// que contiene alguna cuenta al revés y, al desplegarla, el ⚠ y la nota de la cuenta (erp.fs_line_anomalies).
// v0.61.1 · LA PyG Y EL BALANCE QUE SE EXPLICAN (ADR 0067): en la PyG, el % sobre ventas de los dos años, la variación
// con el color de su efecto en el resultado, ● en las desviaciones grandes, la cascada del cambio del resultado y los
// márgenes; en el Balance, el peso de cada masa, el fondo de maniobra y el endeudamiento, y ✕ en las partidas con un
// saldo imposible. La variación del Balance sigue sin color (decisión D4).
// v0.60.0 · MODELOS (ADR 0062): el Balance en el modelo PYMES (por defecto), abreviado o normal del PGC. Es el mismo
// balance: las mismas cuentas con el mismo saldo, recolocadas en las partidas de cada modelo. La PyG, solo en PYMES.
// v0.60.7 · BALANCE COMPENSADO (ADR 0064): «Comparar con» el ejercicio anterior (por defecto, lo de siempre) o con el
// Balance que saldría compensando las subcuentas de un mismo subgrupo (erp.fs_compensated): sin compensar ·
// compensado · diferencia · %, un aviso con lo que esconde y los ratios de los dos (erp.fs_compensated_ratios). El ERP
// sigue sin compensar: la columna compensada solo enseña cuánto engañaría.
// v0.64.2 · BALANCE DE APERTURA (ADR 0075): «Comparar con» la apertura del ejercicio (solo el asiento de apertura,
// erp.fs_opening): hoy · apertura · variación del año · %, y el cierre del año anterior para ver que la apertura cuadra.
// v1.14.0 · la dirección puede llevar el año o el día y «3d»: balance/2026-06-30/3d (los enlaces del chat, ADR 0126)
export default function FinancialStatements({ company, statement, params }) {
  const { t, language } = useI18n()
  const [years, setYears] = useState([])
  const [from] = useState(() => routePeriod(params))
  const [year, setYear] = useState(() => from.year ?? workYear(company))   // año de la fecha de trabajo
  const [toDate, setToDate] = useState(from.date)
  useAiTopic({ kind: 'screen', year: Number(year), ...(toDate ? { date: toDate } : {}) })
  const [hideZero, setHideZero] = useState(true)
  const [sim, setSim] = useState(false)          // simulación: incluir los asientos en edición
  const [rows, setRows] = useState([])
  const [open, setOpen] = useState({})           // partida → cuentas que la forman (drill-down)
  const [error, setError] = useState('')
  const [anomalies, setAnomalies] = useState([])  // v0.57.0: cuentas con saldo al revés y su partida
  const [chosen, setChosen] = useState(readModel)  // v0.60.0: modelo del Balance (se recuerda en el navegador)
  const model = modelFor(statement, chosen)
  const [compare, setCompare] = useState(DEFAULT_COMPARE)   // v0.65.0 · P-14: 'same' (misma fecha, por defecto), 'prev' (cierre anterior), 'opening' o 'comp'
  const comp = statement === 'balance' && compare === 'comp'
  const opening = statement === 'balance' && compare === 'opening'   // v0.64.2
  const [ratios, setRatios] = useState([])
  const [result7, setResult7] = useState(null)   // v1.21.8 · la partida VII: del ejercicio y de los anteriores sin aplicar (ADR 0139)
  const [in3d, setIn3d] = useState(from.in3d)   // v1.1.0: el mismo informe explicado en 3D (ADR 0112 y 0113)
  const chooseModel = (code) => { setChosen(code); saveModel(code) }

  useEffect(() => {
    supabase.from('fiscal_years').select('year').eq('company_id', company.id).order('year')
      .then(({ data, error }) => {
        if (error) return setError(error.message)
        setYears(data.map((r) => r.year))
        if (data.length && !data.some((r) => r.year === Number(year))) setYear(data[data.length - 1].year)
      })
  }, [company.id])   // eslint-disable-line react-hooks/exhaustive-deps -- solo al cambiar de empresa: elegir otro año no vuelve a pedir la lista

  // v0.88.0 · si cambia lo que se pide, el detalle desplegado se pliega al pintar (estado derivado, sin efecto)
  const asked = [company.id, year, toDate, statement, sim, model, comp, opening, compare].join('/')
  const [askedBefore, setAskedBefore] = useState(asked)
  if (asked !== askedBefore) { setAskedBefore(asked); setOpen({}) }

  useEffect(() => {
    if (opening) {
      supabase.rpc('fs_opening', { p_company: company.id, p_year: Number(year), p_to_date: toDate || null, p_drafts: sim, p_model: model })
        .then(({ data, error }) => (error ? setError(error.message)
          : (setError(''), setRows((data ?? []).map((r) => ({ ...r, amount_prev: r.amount_opening }))))))
    } else if (comp) {
      const args = { p_company: company.id, p_year: Number(year), p_to_date: toDate || null, p_drafts: sim, p_model: model }
      // La columna «anterior» pasa a ser la compensada: así sirven la tabla, la variación y el Excel de siempre
      supabase.rpc('fs_compensated', args)
        .then(({ data, error }) => (error ? setError(error.message)
          : (setError(''), setRows((data ?? []).map((r) => ({ ...r, amount_prev: r.amount_comp }))))))
      supabase.rpc('fs_compensated_ratios', args).then(({ data, error }) => setRatios(error ? [] : data ?? []))
    } else {
      const ask = (y, d) => supabase.rpc('financial_statement', {
        p_company: company.id, p_year: y, p_statement: statement, p_to_date: d, p_drafts: sim, p_model: model,
      })
      const sameDate = statement === 'balance' ? balancePrevDate(compare, toDate) : null
      if (sameDate) {
        // v0.65.0 · P-14: el Balance del año anterior a la misma fecha (no a su cierre)
        Promise.all([ask(Number(year), toDate), ask(Number(year) - 1, sameDate)]).then(([cur, before]) => {
          if (cur.error) return setError(cur.error.message)
          const prev = Object.fromEntries((before.data ?? []).map((r) => [r.code, r.amount]))
          setError(''); setRows(cur.data.map((r) => ({ ...r, amount_prev: prev[r.code] ?? 0 })))
        })
      } else {
        ask(Number(year), toDate || null).then(({ data, error }) => (error ? setError(error.message) : (setError(''), setRows(data))))
      }
    }
    if (statement !== 'balance') return   // solo el Balance lleva el aviso (abajo, «shown»)
    supabase.rpc('result_breakdown', { p_company: company.id, p_year: Number(year), p_to_date: toDate || null, p_drafts: sim })
      .then(({ data }) => setResult7(data ?? null))   // sin la 0163, no se desglosa
    supabase.rpc('fs_line_anomalies', {
      p_company: company.id, p_year: Number(year), p_to: toDate || null, p_drafts: sim, p_model: model,
    })
      .then(({ data, error }) => setAnomalies(error ? [] : data ?? []))   // el aviso no debe impedir ver el Balance
  }, [company.id, year, toDate, statement, sim, model, comp, opening, compare])

  // Las cuentas anuales muestran los negativos entre paréntesis: (1.234,00)
  const m = (v) => (Number(v) < 0 ? `(${money(-v, language)})` : money(v, language))
  const label = (r) => (language === 'en' ? r.label_en : r.label)

  // ¿Hay ejercicio anterior? Si no, no se enseñan sus columnas (estarían a cero y confundirían)
  const hasPrev = comp || opening || years.includes(Number(year) - 1)
  const hasClose = opening && years.includes(Number(year) - 1)   // v0.64.2: la columna del cierre anterior
  const noOpening = opening && rows.length > 0 && !Number(rows[0].opening_entries)
  const mismatches = opening ? openingMismatches(rows) : []
  // Fecha de corte del ejercicio anterior: Balance → su cierre (null); PyG → la misma fecha un año antes
  const prevDate = statement === 'balance' ? balancePrevDate(compare, toDate) : prevCutoff(statement, toDate)
  const shortDate = (d) => new Date(`${d}T00:00:00`).toLocaleDateString(language === 'en' ? 'en-GB' : 'es-ES')

  async function toggle(code) {
    if (open[code]) return setOpen({ ...open, [code]: null })
    const ask = (y, d) => supabase.rpc('fs_line_accounts', {
      p_company: company.id, p_year: y, p_statement: statement, p_code: code, p_to_date: d, p_drafts: sim, p_model: model,
    })
    // Compensado: las cuentas, con su saldo sin compensar (compensar es sumar cuentas: no hay importe por cuenta)
    const [now, before] = await Promise.all([ask(Number(year), toDate || null),
      hasPrev && !comp && !opening ? ask(Number(year) - 1, prevDate) : Promise.resolve({ data: [] })])
    if (now.error || before.error) return setError((now.error || before.error).message)
    // Una fila por subcuenta con los dos importes (puede existir solo en uno de los dos ejercicios)
    const byAccount = new Map()
    for (const a of now.data) byAccount.set(a.account_no, { ...a, amount_prev: comp || opening ? null : 0 })
    for (const a of before.data) {
      const row = byAccount.get(a.account_no)
      if (row) row.amount_prev = a.amount
      else byAccount.set(a.account_no, { ...a, amount: 0, amount_prev: a.amount })
    }
    setOpen({ ...open, [code]: [...byAccount.values()].sort((a, b) => a.account_no.localeCompare(b.account_no)) })
  }

  // Variación: importe y % sobre el valor absoluto del anterior (si el anterior es 0, el % no tiene sentido)
  //   compensado: sin compensar − compensado (lo que la compensación esconde) y su % sobre el compensado
  const diff = (r) => (r.amount_prev == null ? 0 : Number(r.amount) - Number(r.amount_prev))
  const pct = (r) => (r.amount_prev == null ? '' : changePct(r.amount, r.amount_prev, language))
  const colPrev = comp ? t('cmp.comp') : opening ? t('opn.col').replace('{y}', year) : String(Number(year) - 1)
  const colChange = comp ? t('cmp.diff') : opening ? t('opn.change') : t('fsChange')

  // Excel: las partidas visibles con su sangría, los dos ejercicios y la variación (números, no texto)
  const title = simTitle(statement === 'balance' ? t('balanceSheet') : t('incomeStatement'), sim, t('sim.prefix'))
  const modelName = statement === 'balance' ? ` · ${t('fsModel.label')} ${t(`fsModel.${model}`)}${comp ? ` · ${t('cmp.title')}` : ''}${opening ? ` · ${t('opn.title')}` : ''}` : ''
  const filters = `${t('year')} ${year}${toDate ? ` · ${t('fsAt').replace('{d}', shortDate(toDate))}` : ''}${modelName}`
  const exportExcel = () => downloadXlsx({
    title: `${title} · ${company.name ?? ''}`, subtitle: filters, sheet: title,
    file: fileName(title, company.name, year, toDate),
    columns: [
      { header: t('fsLine'), key: 'label', type: 'text', width: 60 },
      { header: comp ? `${year} · ${t('cmp.uncomp')}` : String(year), key: 'amount', type: 'money' },
      ...(pygx ? [{ header: `${t('fsStory.share')} ${year}`, key: 'share', type: 'pct' }] : []),   // v0.61.1
      ...(hasPrev ? [
        { header: colPrev, key: 'amount_prev', type: 'money' },
        ...(hasClose ? [{ header: t('opn.close').replace('{y}', Number(year) - 1), key: 'amount_close_prev', type: 'money' }] : []),
        ...(pygx ? [{ header: `${t('fsStory.share')} ${colPrev}`, key: 'share_prev', type: 'pct' }] : []),
        { header: colChange, key: 'change', type: 'money' },
        { header: '%', key: 'pct', type: 'pct' },
      ] : []),
    ],
    rows: visible.map((r) => ({
      label: `${'   '.repeat(r.level)}${label(r)}`, amount: r.amount, amount_prev: r.amount_prev, change: diff(r), amount_close_prev: r.amount_close_prev,
      pct: Math.abs(Number(r.amount_prev)) < 0.005 ? null : diff(r) / Math.abs(Number(r.amount_prev)),
      share: shares[r.code]?.cur ?? null, share_prev: shares[r.code]?.prev ?? null,
    })),
  })

  const amount = (code) => Number(rows.find((r) => r.code === code)?.amount ?? 0)
  const difference = statement === 'balance' ? amount('ACT') - amount('PNP') : 0
  const shown = statement === 'balance' ? anomalies : []
  const marks = anomalyCounts(rows, shown)
  const byAccount = anomalyByAccount(shown)
  const errors = shown.filter((a) => a.severity === 'error').length
  const visible = rows.filter((r) => !hideZero || r.is_total || Number(r.amount) !== 0 || Number(r.amount_prev) !== 0
    || (opening && Number(r.amount_close_prev) !== 0))
  // v0.61.1: la PyG con su % sobre ventas, el efecto de cada variación y las desviaciones grandes
  const pygx = statement === 'pyg' && hasPrev && !comp
  const shares = pygx ? salesShares(rows) : {}
  const sharePct = (x) => (x == null ? '' : `${x < -0.0005 ? '−' : ''}${Math.abs(x * 100).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { minimumFractionDigits: 1, maximumFractionDigits: 1 })} %`)
  const View3D = statement === 'balance' ? Balance3D : Income3D
  const EFFECT = { up: '▲', down: '▼', same: '' }

  return (
    <section className="tarjeta">
      <div className="titulo-informe">
        <h2>{statement === 'balance' ? t('balanceSheet') : t('incomeStatement')}</h2>
        {rows.length > 0 && <ReportActions onExcel={exportExcel} info={`${sim ? `${t('sim.prefix')} · ` : ''}${company.name} · ${filters}`}>
          <button type="button" title={t(statement === 'balance' ? 'b3d.openHint' : 'p3d.openHint')} onClick={() => setIn3d(true)}><Box {...ICON} /> {t('b3d.open')}</button>
        </ReportActions>}
      </div>
      {in3d && (
        <Suspense fallback={<p className="ayuda" role="status">{t('b3d.loading')}</p>}>
          <View3D company={company} year={year} toDate={toDate} drafts={sim} onClose={() => setIn3d(false)} />
        </Suspense>
      )}
      {statement === 'balance' && (
        <div className="modelo-balance">
          <div className="pestanas-modelo" role="radiogroup" aria-label={t('fsModel.label')}>
            <span>{t('fsModel.label')}</span>
            {BALANCE_MODELS.map(({ code }) => (
              <button key={code} type="button" role="radio" aria-checked={model === code}
                      className={model === code ? 'activa' : 'secundario'} onClick={() => chooseModel(code)}>
                {t(`fsModel.${code}`)}
              </button>
            ))}
          </div>
          <p className="ayuda norma-modelo">{t(`fsModel.norm.${model}`)} <Sources ids={[modelSource(model)]} /></p>
          <div className="pestanas-modelo" role="radiogroup" aria-label={t('cmp.label')}>
            <span>{t('cmp.label')}</span>
            {COMPARE_WITH.map((c) => (
              <button key={c} type="button" role="radio" aria-checked={compare === c}
                      className={compare === c ? 'activa' : 'secundario'} onClick={() => setCompare(c)}>
                {t(`cmp.${c}`)}
              </button>
            ))}
          </div>
        </div>
      )}
      <p className="ayuda">{statement === 'balance' ? t('balanceSheetHelp') : t('incomeStatementHelp')}</p>
      <div className="rejilla-tres">
        <label>{t('year')}
          <select value={year} onChange={(e) => { setYear(e.target.value); setToDate(moveToYear(toDate, e.target.value)) }}>
            {years.map((y) => <option key={y} value={y}>{y}</option>)}
          </select>
        </label>
        <label>{t('toDate')}
          <DateField value={toDate} onChange={setToDate} company={company} label={t('toDate')} clearable monthHint={false}
                     baseDate={reportBase(toDate, year, workDate(company))} />
        </label>
        <div className="opciones-informe">
          <label className="opcion">
            <input type="checkbox" checked={hideZero} onChange={(e) => setHideZero(e.target.checked)} /> {t('hideZeroLines')}
          </label>
          <SimulationToggle value={sim} onChange={setSim} />
        </div>
      </div>
      <MonthPicker year={year} value={toDate} onChange={setToDate} />
      <SimulationBanner company={company} year={year} toDate={toDate} value={sim} />
      <ErrorBox error={error} company={company} />

      {statement === 'balance' && rows.length > 0 && (
        <div className={Math.abs(difference) < 0.005 ? 'cuadre ok' : 'cuadre descuadre'}>
          <span>{t('totalAssets')}: {m(amount('ACT'))}</span>
          <span>{t('totalEquityLiabilities')}: {m(amount('PNP'))}</span>
          <strong>{Math.abs(difference) < 0.005 ? `✓ ${t('balanced')}` : `${t('difference')}: ${m(difference)}`}</strong>
        </div>
      )}

      {comp && rows.length > 0 && <Compensated ratios={ratios} />}
      {opening && noOpening && <p className="aviso" role="note">⚠ {t('opn.none')}</p>}
      {opening && mismatches.length > 0 && (
        <p className="aviso-reves" role="note">⚠ {t('opn.mismatch').replace('{n}', mismatches.length).replace('{y}', Number(year) - 1)}
          {' '}{mismatches.slice(0, 3).map((r) => label(r)).join(' · ')}</p>
      )}
      {opening && rows.length > 0 && !noOpening && mismatches.length === 0 && hasClose && rows[0].prev_closed && (
        <p className="cuadre ok">✓ {t('opn.ok').replace('{y}', Number(year) - 1)}</p>
      )}
      {statement === 'balance' && !comp && !opening && rows.length > 0 && <BalanceStory company={company} rows={rows} year={year} hasPrev={hasPrev} />}

      {shown.length > 0 && (
        <p className="aviso-reves" role="note">
          ⚠ {t(shown.length === 1 ? 'reverse.one' : 'reverse.many').replace('{n}', shown.length)}
          {errors > 0 && <strong> {t('reverse.errors').replace('{n}', errors)}</strong>}
          {' '}{t('reverse.why')}{' '}
          <Link to={companyPath(company.id, 'checks')} className="enlace">{t('reverse.go')}</Link>
        </p>
      )}

      {/* En el móvil la tabla se desplaza en horizontal: con tabindex se puede mover también con el teclado */}
      <div className="tabla-ancha" tabIndex={0} role="region"
           aria-label={statement === 'balance' ? t('balanceSheet') : t('incomeStatement')}>
        <table className="estado">
          <thead>
            <tr>
              <th />
              <th className="num">{year}{toDate && <small>{t('fsAt').replace('{d}', shortDate(toDate))}</small>}
                {comp && <small>{t('cmp.uncomp')}</small>}</th>
              {pygx && <th className="num">{t('fsStory.share')}</th>}
              {hasPrev && <>
                <th className="num">{colPrev}
                  {!comp && !opening && <small>{prevDate ? t('fsAt').replace('{d}', shortDate(prevDate)) : t('fsClosing')}</small>}
                </th>
                {hasClose && <th className="num">{t('opn.close').replace('{y}', Number(year) - 1)}</th>}
                {pygx && <th className="num">{t('fsStory.share')}</th>}
                <th className="num">{colChange}</th>
                <th className="num">%</th>
                {pygx && <th className="num"><span className="oculto">{t('fsStory.big')}</span></th>}
              </>}
            </tr>
          </thead>
          <tbody>
            {visible.map((r) => (
              <Fragment key={r.code}>
                <tr className={`${r.is_total ? 'total-estado' : 'partida'} nivel-${r.level}`}
                    onClick={() => !r.is_total && toggle(r.code)}>
                  <td style={{ paddingLeft: `${8 + r.level * 14}px` }}>
                    {!r.is_total && <span className="desplegar">{open[r.code] ? '▾' : '▸'}</span>} {label(r)}
                    {/* v0.77.0 · zoom en gastos de personal (ADR 0088): de la partida 6 al trabajador y sus horas */}
                    {statement === 'pyg' && r.code === 'P6' && (
                      <Link to={companyPath(company.id, `personnel/${toDate ? toDate.slice(0, 7) : year}`)} className="enlace-zoom"
                            onClick={(e) => e.stopPropagation()}>🔍 {t('nomi.zoom.fromPyg')}</Link>)}
                    {marks[r.code] && (
                      <span className={`marca-reves${marks[r.code].errors ? ' error' : ''}`}
                            title={t('reverse.line').replace('{n}', marks[r.code].n)}>
                        {/* v0.61.1: ✕ si la partida tiene algún saldo imposible; ⚠ si solo hay avisos */}
                        {' '}{marks[r.code].errors ? '✕' : '⚠'} {marks[r.code].n}<span className="oculto"> {t('reverse.line').replace('{n}', marks[r.code].n)}</span>
                      </span>
                    )}
                  </td>
                  <td className={`num${marks[r.code]?.errors && !r.is_total ? ' importe-error' : ''}`}>{m(r.amount)}</td>
                  {pygx && <td className="num anterior">{sharePct(shares[r.code]?.cur)}</td>}
                  {hasPrev && <>
                    <td className="num anterior">{m(r.amount_prev)}</td>
                    {hasClose && <td className={`num anterior${Math.abs(Number(r.amount_prev) - Number(r.amount_close_prev)) >= 0.005 && r.prev_closed ? ' importe-error' : ''}`}>{m(r.amount_close_prev)}</td>}
                    {pygx && <td className="num anterior">{sharePct(shares[r.code]?.prev)}</td>}
                    <td className="num variacion">{Math.abs(diff(r)) < 0.005 ? '' : m(diff(r))}</td>
                    {pygx
                      ? <td className={`num variacion efecto-${effect(r.amount, r.amount_prev) ?? ''}`}>
                          {pct(r) && <>{EFFECT[effect(r.amount, r.amount_prev)]} {pct(r)}</>}
                          {pct(r) && effect(r.amount, r.amount_prev) !== 'same' && (
                            <span className="oculto"> {t(`fsStory.effect.${effect(r.amount, r.amount_prev)}`)}</span>)}
                        </td>
                      : <td className="num variacion">{pct(r)}</td>}
                    {pygx && <td className="num desviacion">{bigDeviation(r.amount, r.amount_prev) && !r.is_total
                      ? <span title={t('fsStory.big')}>●<span className="oculto"> {t('fsStory.big')}</span></span> : ''}</td>}
                  </>}
                </tr>
                {statement === 'balance' && !comp && !opening && r.code === 'PN.A1.VII' && result7 && Number(result7.prior) !== 0 && ['current', 'prior'].map((k) => (
                  <tr key={`${r.code}-${k}`} className="cuenta-partida">
                    <td style={{ paddingLeft: `${28 + r.level * 14}px` }}>{t(`fsResult.${k}`)}</td>
                    <td className="num">{m(result7[k])}</td>
                    {hasPrev && <><td /><td /><td /></>}
                  </tr>
                ))}
                {open[r.code]?.map((a) => (
                  <tr key={`${r.code}-${a.account_no}`} className="cuenta-partida">
                    <td style={{ paddingLeft: `${28 + r.level * 14}px` }}>
                      <span className="codigo">{a.account_no}</span>
                      {language === 'en' ? a.account_name_en || a.account_name : a.account_name}
                      {accountSubLine(a, r.code, rows) && (
                        <small className="sublinea"> → {label(accountSubLine(a, r.code, rows))}</small>
                      )}
                      {byAccount.get(a.account_no) && (
                        <small className={`nota-reves${byAccount.get(a.account_no).severity === 'error' ? ' error' : ''}`}>
                          ⚠ {t(byAccount.get(a.account_no).severity === 'error' ? 'reverse.accountError' : 'reverse.account')}
                          {' '}{language === 'en' ? byAccount.get(a.account_no).note_en || byAccount.get(a.account_no).note : byAccount.get(a.account_no).note}
                        </small>
                      )}
                    </td>
                    <td className="num">{m(a.amount)}</td>
                    {pygx && <td />}
                    {hasPrev && <>
                      <td className="num anterior">{a.amount_prev == null ? '' : m(a.amount_prev)}</td>
                      {hasClose && <td />}
                      {pygx && <td />}
                      <td className="num variacion">{Math.abs(diff(a)) < 0.005 ? '' : m(diff(a))}</td>
                      <td className="num variacion">{pct(a)}</td>
                      {pygx && <td />}
                    </>}
                  </tr>
                ))}
                {open[r.code]?.length === 0 && (
                  <tr key={`${r.code}-vacio`} className="cuenta-partida"><td colSpan={(hasPrev ? 5 : 2) + (pygx ? 3 : 0) + (hasClose ? 1 : 0)} className="ayuda">{t('noAccountsInLine')}</td></tr>
                )}
              </Fragment>
            ))}
          </tbody>
        </table>
      </div>
      {statement === 'balance' && !comp && !opening && result7 && Number(result7.prior) !== 0 && <p className="ayuda">{t('fsResult.help')}</p>}
      {pygx && <p className="ayuda">{t('fsStory.legend')}</p>}
      {hasPrev && <p className="ayuda">{comp ? t('cmp.help') : opening ? t('opn.help') : t(statement === 'balance' ? 'fsCompareBalance' : 'fsComparePyg')}</p>}
      {pygx && rows.length > 0 && <PygStory rows={rows} year={year} />}
      <p className="ayuda">{t('statementsNote')}</p>
      {/* v0.61.2: las reglas con las que se hace el informe (plegadas) */}
      {!comp && !opening && <ReportRules which={statement === 'balance' ? 'balance' : 'pyg'} />}
    </section>
  )
}
// v0.60.7 · Lo que esconde la compensación y los ratios de los dos Balances (erp.fs_compensated_ratios)
function Compensated({ ratios }) {
  const { t, language } = useI18n()
  const get = (code) => ratios.find((r) => r.code === code)
  const hidden = Number(get('HIDDEN')?.amount ?? 0)
  const locale = language === 'en' ? 'en-GB' : 'es-ES'
  const fmt = (code, v) => (v == null ? '—' : code === 'DEBT'
    ? `${(Number(v) * 100).toLocaleString(locale, { minimumFractionDigits: 1, maximumFractionDigits: 1 })} %`
    : Number(v).toLocaleString(locale, { minimumFractionDigits: 2, maximumFractionDigits: 2 }))
  return (
    <>
      <p className={`aviso-compensado${hidden >= 0.005 ? '' : ' ok'}`} role="note">
        {hidden >= 0.005
          ? t('cmp.hidden').replace('{x}', money(hidden, language))
          : t('cmp.nothing')}
      </p>
      <div className="ratios-compensado">
        {COMP_RATIOS.map((code) => {
          const r = get(code)
          const k = timesBigger(r?.amount, r?.amount_comp)
          return (
            <div key={code} className="ratio-compensado">
              <strong>{t(`cmp.ratio.${code}`)}</strong>
              <span className="ratio-sin">{fmt(code, r?.amount)} <small>{t('cmp.uncomp')}</small></span>
              <span className="ratio-con">{fmt(code, r?.amount_comp)} <small>{t('cmp.compShort')}</small></span>
              {k != null && Math.abs(k - 1) >= 0.05 && (
                <small className="ratio-veces">{t(k > 1 ? 'cmp.bigger' : 'cmp.smaller')
                  .replace('{k}', (k > 1 ? k : 1 / k).toLocaleString(locale, { maximumFractionDigits: 1 }))}</small>
              )}
            </div>
          )
        })}
      </div>
    </>
  )
}

// v0.61.1 · ¿Por qué ganamos más o menos que el año pasado? La cascada del cambio del resultado, lo que más empeora y
// lo que más mejora, y los tres márgenes sobre ventas
function PygStory({ rows, year }) {
  const { t, language } = useI18n()
  const b = resultBridge(rows)
  if (!b) return null
  const prevYear = Number(year) - 1
  const bars = waterfall(b.start, b.steps.filter((s) => Math.abs(s.value) >= 0.005))
  const label = (k, short) => (k === 'start' ? String(prevYear) : k === 'end' ? String(year)
    : t(`fsStory.step${short ? 'Short' : ''}.${k}`))
  const d = b.end - b.start
  const e = extremes(b.steps)
  const eur = (v) => `${v > 0.5 ? '+' : ''}${euros(v, language)}`
  const title = Math.abs(d) < 0.005 ? t('fsStory.same').replace('{y}', prevYear)
    : t(d < 0 ? 'fsStory.less' : 'fsStory.more').replace('{x}', euros(Math.abs(d), language).replace(' €', '')).replace('{y}', prevYear)
  const mg = margins(rows)
  const locale = language === 'en' ? 'en-GB' : 'es-ES'
  const pctTxt = (x) => (x == null ? '—' : `${(x * 100).toLocaleString(locale, { minimumFractionDigits: 1, maximumFractionDigits: 1 })} %`)
  const pts = (a, p) => {
    if (a == null || p == null) return ''
    const v = (a - p) * 100
    if (Math.abs(v) < 0.05) return `= ${pctTxt(p)}`
    return `${v > 0 ? '▲' : '▼'} ${Math.abs(v).toLocaleString(locale, { minimumFractionDigits: 1, maximumFractionDigits: 1 })} ${t('fsStory.points')} · ${prevYear}: ${pctTxt(p)}`
  }
  return (
    <div className="historia-pyg">
      <section className="historia-bloque">
        <h3>{title}</h3>
        <p className="ayuda">{t('fsStory.bridgeHelp').replace('{y}', prevYear).replace('{z}', year)}</p>
        <Waterfall bars={bars} label={label}
                   summary={t('fsStory.bridgeSummary').replace('{a}', eur(b.start)).replace('{b}', eur(b.end))} />
        {(e.worst || e.best) && (
          <p>
            {e.worst && <>{t('fsStory.worst')} <strong>{t(`fsStory.step.${e.worst.key}`).toLowerCase()} ({eur(e.worst.value)})</strong></>}
            {e.worst && e.best && '; '}
            {e.best && <>{t(e.worst ? 'fsStory.bestAfter' : 'fsStory.best')} <strong>{t(`fsStory.step.${e.best.key}`).toLowerCase()} ({eur(e.best.value)})</strong></>}.
          </p>
        )}
      </section>
      {mg.cur && (
        <section className="historia-bloque">
          <h3>{t('fsStory.margins')}</h3>
          <div className="margenes">
            {['gross', 'operating', 'net'].map((k) => {
              const a = mg.cur[k], p = mg.prev?.[k]
              const dir = p == null ? '' : a > p + 0.0005 ? 'up' : a < p - 0.0005 ? 'down' : ''
              return (
                <div key={k} className="margen">
                  <span>{t(`fsStory.margin.${k}`)}</span>
                  <strong>{pctTxt(a)}</strong>
                  <small className={`efecto-${dir}`}>{pts(a, p)}</small>
                </div>
              )
            })}
          </div>
        </section>
      )}
    </div>
  )
}

// v0.61.1 · ¿Cómo se invierte y cómo se financia? El peso de cada masa (a la fecha y al cierre anterior), el fondo de
// maniobra y el endeudamiento (las fórmulas y la zona de Ratios)
function BalanceStory({ company, rows, year, hasPrev }) {
  const { t, language } = useI18n()
  const now = structure(rows), before = hasPrev ? structure(rows, 'amount_prev') : null
  if (!now) return null
  const k = balanceKeys(rows)
  const locale = language === 'en' ? 'en-GB' : 'es-ES'
  const p0 = (x) => `${Math.round(x * 100).toLocaleString(locale)} %`
  const debtSt = zoneStatus(k.debt, 0.4, 0.6)
  return (
    <div className="historia-balance">
      <section className="historia-bloque">
        <h3>{t('fsStory.structure')}</h3>
        <div className="masas-fila"><span>{t('fsStory.assets')} · {year}</span><MassBar p0={p0} parts={now.assets} kind="activo" /></div>
        {before && <div className="masas-fila anterior"><span>{t('fsStory.assets')} · {t('fsStory.prevClose')}</span><MassBar p0={p0} parts={before.assets} kind="activo" /></div>}
        <div className="masas-fila"><span>{t('fsStory.funding')} · {year}</span><MassBar p0={p0} parts={now.funding} kind="financiacion" /></div>
        {before && <div className="masas-fila anterior"><span>{t('fsStory.funding')} · {t('fsStory.prevClose')}</span><MassBar p0={p0} parts={before.funding} kind="financiacion" /></div>}
        <p className="leyenda-masas">
          {['ANC', 'AC', 'PN', 'PNC', 'PC'].map((x) => <span key={x}><i className={`muestra-masa masa-${x}`} aria-hidden="true" /> {t(`fsStory.mass.${x}`)}</span>)}
        </p>
      </section>
      <section className="historia-bloque claves-balance">
        <div className="margen">
          <span>{t('fsStory.wc')}</span>
          <strong>{money(k.wc, language)} €</strong>
          <small>{t('fsStory.wcHelp')}</small>
        </div>
        <div className="margen">
          <span>{t('fsStory.debt')}</span>
          <strong>{k.debt == null ? '—' : k.debt.toLocaleString(locale, { minimumFractionDigits: 2, maximumFractionDigits: 2 })}
            {debtSt && <span className={`ratio-estado ${debtSt}`}> {debtSt === 'ok' ? '✓' : '!'}</span>}</strong>
          <small>{t('fsStory.debtHelp')} <Link to={companyPath(company.id, 'ratios')} className="enlace">{t('dash.link.ratios')}</Link></small>
        </div>
      </section>
    </div>
  )
}

// Una barra con el peso de cada masa (el % escrito dentro si cabe; el nombre, en la leyenda y para el lector)
function MassBar({ parts, kind, p0 }) {
  const { t } = useI18n()
  return (
    <div className={`barra-masas ${kind}`} role="img"
         aria-label={parts.map((x) => `${t(`fsStory.mass.${x.key}`)} ${p0(x.share)}`).join(' · ')}>
      {parts.map((x) => Math.abs(x.share) >= 0.005 && (
        <span key={x.key} className={`masa masa-${x.key}`} style={{ flexGrow: Math.max(x.share, 0) }}
              title={`${t(`fsStory.mass.${x.key}`)} ${p0(x.share)}`}>{x.share >= 0.08 ? p0(x.share) : ''}</span>
      ))}
    </div>
  )
}
