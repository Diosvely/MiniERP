import { Fragment, useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money } from '../format'
import { workYear } from '../workDate'
import { horizontalRows, pivotYears } from '../horizontal'
import { BALANCE_MODELS, readModel, saveModel } from '../balanceModels'
import { downloadXlsx, fileName } from '../exportXlsx'
import ErrorBox from './ErrorBox'
import ReportActions from './ReportActions'

// v0.65.0 · ANÁLISIS HORIZONTAL Y VERTICAL (ADR 0076, H1): el Balance o la PyG de hasta 5 ejercicios. En horizontal,
// debajo de cada importe va su número índice (primer año = 100); en vertical, su peso sobre el total del activo o
// sobre la cifra de negocios. Al final, la variación del último año frente al anterior.
export default function HorizontalAnalysis({ company }) {
  const { t, language } = useI18n()
  const [years, setYears] = useState([])
  const [last, setLast] = useState(() => workYear(company))
  const [statement, setStatement] = useState('balance')
  const [view, setView] = useState('horizontal')
  const [model, setModel] = useState(readModel)
  const [data, setData] = useState({ years: [], lines: [] })
  const [hideZero, setHideZero] = useState(true)
  const [error, setError] = useState('')
  const m = (v) => (Number(v) < 0 ? `(${money(-v, language)})` : money(v, language))
  const pct = (v) => (v == null ? '—' : `${v.toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { minimumFractionDigits: 1, maximumFractionDigits: 1 })}${view === 'vertical' ? ' %' : ''}`)
  const label = (r) => (language === 'en' ? r.label_en : r.label)
  const mdl = statement === 'balance' ? model : 'pymes'

  useEffect(() => {
    supabase.from('fiscal_years').select('year').eq('company_id', company.id).order('year')
      .then(({ data: d, error: e }) => {
        if (e) return setError(e.message)
        setYears(d.map((r) => r.year))
        if (d.length && !d.some((r) => r.year === Number(last))) setLast(d[d.length - 1].year)
      })
  }, [company.id])   // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    supabase.rpc('fs_multi_year', { p_company: company.id, p_statement: statement, p_last_year: Number(last), p_years: 5, p_model: mdl })
      .then(({ data: d, error: e }) => { setError(e ? e.message : ''); setData(pivotYears(e ? [] : d)) })
  }, [company.id, statement, last, mdl])

  const rows = horizontalRows(data, statement)
  const visible = rows.filter((r) => !hideZero || r.is_total || data.years.some((y) => Math.abs(r.amounts[y] ?? 0) >= 0.005))
  const sub = (r, y) => (view === 'vertical' ? r.vertical[y] : r.index[y])
  const title = statement === 'balance' ? t('balanceSheet') : t('incomeStatement')
  const exportExcel = () => downloadXlsx({
    title: `${t('hz.title')} · ${title} · ${company.name ?? ''}`, subtitle: data.years.join(' · '), sheet: t('hz.title'),
    file: fileName(t('hz.title'), company.name, last),
    columns: [
      { header: t('fsLine'), key: 'label', type: 'text', width: 60 },
      ...data.years.flatMap((y) => [
        { header: String(y), key: `a${y}`, type: 'money' },
        { header: `${view === 'vertical' ? '%' : t('hz.index')} ${y}`, key: `s${y}`, type: 'number' },
      ]),
      { header: t('hz.change'), key: 'change', type: 'money' },
      { header: '%', key: 'changePct', type: 'number' },
    ],
    rows: visible.map((r) => ({
      label: `${'   '.repeat(r.level)}${label(r)}`, change: r.change, changePct: r.changePct,
      ...Object.fromEntries(data.years.flatMap((y) => [[`a${y}`, r.amounts[y] ?? 0], [`s${y}`, sub(r, y)]])),
    })),
  })

  return (
    <section className="tarjeta">
      <div className="titulo-informe">
        <h2>{t('hz.title')}</h2>
        {rows.length > 0 && <ReportActions onExcel={exportExcel} info={`${company.name} · ${title} · ${data.years.join(' · ')}`} />}
      </div>
      <p className="ayuda">{t('hz.intro')}</p>
      <div className="modelo-balance">
        <div className="pestanas-modelo" role="radiogroup" aria-label={t('hz.statement')}>
          {['balance', 'pyg'].map((s) => (
            <button key={s} type="button" role="radio" aria-checked={statement === s} className={statement === s ? 'activa' : 'secundario'}
                    onClick={() => setStatement(s)}>{s === 'balance' ? t('balanceSheet') : t('incomeStatement')}</button>
          ))}
        </div>
        <div className="pestanas-modelo" role="radiogroup" aria-label={t('hz.view')}>
          {['horizontal', 'vertical'].map((v) => (
            <button key={v} type="button" role="radio" aria-checked={view === v} className={view === v ? 'activa' : 'secundario'}
                    onClick={() => setView(v)}>{t(`hz.${v}`)}</button>
          ))}
        </div>
        {statement === 'balance' && (
          <div className="pestanas-modelo" role="radiogroup" aria-label={t('fsModel.label')}>
            <span>{t('fsModel.label')}</span>
            {BALANCE_MODELS.map(({ code }) => (
              <button key={code} type="button" role="radio" aria-checked={model === code} className={model === code ? 'activa' : 'secundario'}
                      onClick={() => { setModel(code); saveModel(code) }}>{t(`fsModel.${code}`)}</button>
            ))}
          </div>
        )}
      </div>
      <div className="rejilla-tres">
        <label>{t('hz.lastYear')}
          <select value={last} onChange={(e) => setLast(e.target.value)}>
            {years.map((y) => <option key={y} value={y}>{y}</option>)}
          </select>
        </label>
        <div className="opciones-informe">
          <label className="opcion"><input type="checkbox" checked={hideZero} onChange={(e) => setHideZero(e.target.checked)} /> {t('hideZeroLines')}</label>
        </div>
      </div>
      <ErrorBox error={error} company={company} />
      {data.years.length === 1 && <p className="aviso">{t('hz.oneYear')}</p>}
      <div className="tabla-ancha" tabIndex={0} role="region" aria-label={t('hz.title')}>
        <table className="estado">
          <thead>
            <tr>
              <th />
              {data.years.map((y) => <th key={y} className="num">{y}<small>{view === 'vertical' ? t('hz.share') : t('hz.index')}</small></th>)}
              {data.years.length > 1 && <><th className="num">{t('hz.change')}<small>{data.years.slice(-2).join(' → ')}</small></th><th className="num">%</th></>}
            </tr>
          </thead>
          <tbody>
            {visible.map((r) => (
              <Fragment key={r.code}>
                <tr className={`${r.is_total ? 'total-estado' : 'partida'} nivel-${r.level}`}>
                  <td style={{ paddingLeft: `${8 + r.level * 14}px` }}>{label(r)}</td>
                  {data.years.map((y) => (
                    <td key={y} className="num">{m(r.amounts[y] ?? 0)}<small className="sub-celda">{pct(sub(r, y))}</small></td>
                  ))}
                  {data.years.length > 1 && <>
                    <td className="num variacion">{r.change == null || Math.abs(r.change) < 0.005 ? '' : m(r.change)}</td>
                    <td className="num variacion">{r.changePct == null ? '' : `${r.changePct > 0 ? '+' : ''}${pct(r.changePct).replace(' %', '')} %`}</td>
                  </>}
                </tr>
              </Fragment>
            ))}
          </tbody>
        </table>
      </div>
      <p className="ayuda">{t(view === 'vertical' ? `hz.verticalHelp.${statement}` : 'hz.horizontalHelp')}</p>
    </section>
  )
}
