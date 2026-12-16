import { useEffect, useState } from 'react'
import { useI18n } from '../i18n'
import { supabase } from '../supabase'
import { money } from '../format'
import { nameOf, quantity, standardRows, unitMoney } from '../costs'
import { CostEmpty } from './CostCenters'
import ErrorBox from './ErrorBox'
import Loading from './Loading'

// v0.74.0 · FICHA DE COSTO (ADR 0085): el estándar por caja de cada producto, fijado una vez al año. Por centro y
// concepto: la norma de consumo óptima × el precio estándar = el importe; la conversión de cada centro, a su tasa
// estándar calculada a la capacidad normal (fijos / capacidad + variable por unidad). Lo calcula
// erp.cost_standard_sheet; la pantalla solo lo ordena.
export default function CostStandard({ company }) {
  const { t, language } = useI18n()
  const [year, setYear] = useState(null)
  const [years, setYears] = useState(null)
  const [sheet, setSheet] = useState(null)
  const [error, setError] = useState('')
  const [picked, setPicked] = useState(null)

  useEffect(() => {
    let alive = true
    supabase.from('cost_standard_rates').select('year').eq('company_id', company.id).then(({ data, error: e }) => {
      if (!alive) return
      if (e) return setError(e.code === '42P01' || e.code === 'PGRST205' ? 'dbMissing' : e.message)
      const ys = [...new Set((data ?? []).map((r) => r.year))].sort((a, b) => b - a)
      setYears(ys)
      setYear((y) => y ?? ys[ys.length - 1] ?? null)
    })
    return () => { alive = false }
  }, [company.id])
  useEffect(() => {
    if (!year) return
    let alive = true
    supabase.rpc('cost_standard_sheet', { p_company: company.id, p_year: year }).then(({ data, error: e }) => {
      if (!alive) return
      if (e) return setError(e.message)
      setError('')
      setSheet(data)
    })
    return () => { alive = false }
  }, [company.id, year])

  if (error) return <section className="tarjeta"><h2>{t('cost.std.title')}</h2>{error === 'dbMissing' ? <p>{t('cost.dbMissing3')}</p> : <ErrorBox error={error} company={company} />}</section>
  if (!years) return <Loading />
  if (!years.length) return <CostEmpty title={t('cost.std.title')} />
  if (!sheet) return <Loading />

  const m = (v) => money(v, language)
  const u4 = (v) => unitMoney(v, language, 4)
  const products = sheet.products ?? []
  const product = products.find((p) => p.product === picked) ?? products[0]
  const rates = sheet.rates ?? []
  // Las filas de la tabla del diseño: por centro, sus materiales juntos y su conversión
  const keys = []
  for (const l of sheet.lines ?? []) {
    const k = `${l.center}|${l.kind}`
    if (!keys.includes(k)) keys.push(k)
  }
  const cellFor = (p, k) => {
    const [center, kind] = k.split('|')
    const ls = (sheet.lines ?? []).filter((l) => l.product === p.product && l.center === center && l.kind === kind)
    if (!ls.length) return null
    const amount = ls.reduce((s, l) => s + Number(l.amount), 0)
    const detail = ls.length === 1 ? `${quantity(ls[0].norm, language)} × ${u4(ls[0].price)}` : null
    return { amount, detail }
  }
  const rateOf = Object.fromEntries(rates.map((r) => [r.center, r]))
  const rowLabel = (k) => {
    const [center, kind] = k.split('|')
    if (kind === 'conversion') {
      const r = rateOf[center]
      return t('cost.std.rowConversion').replace('{c}', center).replace('{u}', t(`cost.unitPl.${r?.unit ?? 'unit'}`))
        .replace('{r}', u4(r?.rate))
    }
    const concepts = [...new Set((sheet.lines ?? []).filter((l) => l.center === center && l.kind === 'material').map((l) => l.concept))]
    return `${center} · ${concepts.join(', ').toLocaleLowerCase(language === 'en' ? 'en-GB' : 'es-ES')}`
  }
  const rows = standardRows(sheet, product?.product)

  return (
    <>
      <section className="tarjeta">
        <div className="escandallo-cabecera">
          <div>
            <h2>{t('cost.std.title')} {sheet.year}</h2>
            <p className="ayuda">{t('cost.std.question')}</p>
          </div>
          {years.length > 1 && (
            <label>{t('cost.std.year')}
              <select value={year} onChange={(e) => setYear(Number(e.target.value))}>
                {years.map((y) => <option key={y} value={y}>{y}</option>)}
              </select>
            </label>)}
        </div>
        <p className="ayuda">{t('cost.std.intro')}</p>
        <div className="tabla-ancha">
          <table className="tabla-costes ficha-tabla">
            <thead><tr><th>{t('cost.std.concept')}</th>
              {products.map((p) => <th key={p.product} className="num"><span className="codigo">{p.product}</span> {nameOf(p, language)}</th>)}</tr></thead>
            <tbody>
              {keys.map((k) => (
                <tr key={k}><td>{rowLabel(k)}</td>
                  {products.map((p) => {
                    const c = cellFor(p, k)
                    return <td key={p.product} className="num">{c ? <>{c.detail && <small className="nota-celda">{c.detail} = </small>}{u4(c.amount)}</> : '—'}</td>
                  })}</tr>))}
              <tr className="total"><td>{t('cost.std.perBox')}</td>
                {products.map((p) => <td key={p.product} className="num"><strong>{u4(p.per_box)} €</strong></td>)}</tr>
            </tbody>
          </table>
        </div>
        <p className="ayuda">{t('cost.std.help')}</p>
      </section>

      <section className="tarjeta">
        <h2>{t('cost.std.ratesTitle')}</h2>
        <p className="ayuda">{t('cost.std.ratesIntro')}</p>
        <div className="tabla-ancha">
          <table className="tabla-costes ficha-tasas">
            <thead><tr><th>{t('cost.col.center')}</th><th className="num">{t('cost.sub.capacity')}</th><th className="num">{t('cost.std.fixed')}</th>
              <th className="num">{t('cost.std.fixedRate')}</th><th className="num">{t('cost.std.variable')}</th><th className="num">{t('cost.std.rate')}</th>
              <th className="num">{t('cost.std.labourHours')}</th><th className="num">{t('cost.std.labourRate')}</th><th className="num">{t('cost.std.labourStd')}</th></tr></thead>
            <tbody>
              {rates.map((r) => {
                const u = t(`cost.unit.${r.unit}`)
                return (
                  <tr key={r.center}><td><span className="codigo">{r.center}</span> {nameOf(r, language)}</td>
                    <td className="num">{quantity(r.capacity, language)} {t(`cost.unitPl.${r.unit}`)}</td>
                    <td className="num">{m(r.fixed_cost)}</td>
                    <td className="num">{u4(r.fixed_rate)} € / {u}</td>
                    <td className="num">{Number(r.variable_rate) ? `${u4(r.variable_rate)} € / ${u}` : '—'}</td>
                    <td className="num"><strong>{u4(r.rate)} € / {u}</strong></td>
                    <td className="num">{r.labour_hours != null ? `${quantity(r.labour_hours, language)} h / ${u}` : '—'}</td>
                    <td className="num">{r.labour_rate != null ? `${unitMoney(r.labour_rate, language, 2)} € / h` : '—'}</td>
                    <td className="num">{r.labour_std != null
                      ? <>{m(r.labour_std)} <small className="nota-celda">{t('cost.std.labourStdHint').replace('{h}', quantity(r.hours_at_capacity, language))}</small></>
                      : <small className="nota-celda">{t('cost.std.noLabour')}</small>}</td></tr>)
              })}
            </tbody>
          </table>
        </div>
        <p className="ayuda">{t('cost.std.labourHelp')}</p>
      </section>

      {product && (
        <section className="tarjeta">
          <h2>{t('cost.std.detailTitle').replace('{p}', nameOf(product, language))}</h2>
          <div className="selector-producto" role="tablist" aria-label={t('cost.col.product')}>
            {products.map((p) => (
              <button key={p.product} type="button" role="tab" aria-selected={p.product === product.product}
                      className={p.product === product.product ? 'activo' : ''} onClick={() => setPicked(p.product)}>
                <span className="codigo">{p.product}</span> {nameOf(p, language)}
                <small>{u4(p.per_box)} € / {t('cost.unit.box')}</small>
              </button>))}
          </div>
          <div className="tabla-ancha">
            <table className="tabla-costes">
              <thead><tr><th>{t('cost.col.center')}</th><th>{t('cost.col.concept')}</th><th className="num">{t('cost.std.norm')}</th>
                <th className="num">{t('cost.std.price')}</th><th className="num">{t('cost.std.amount')}</th></tr></thead>
              <tbody>
                {rows.map((r) => (
                  <tr key={`${r.center}-${r.kind}-${r.concept}`}><td><span className="codigo">{r.center}</span></td>
                    <td>{r.kind === 'conversion' ? t('cost.std.conversion') : r.concept}</td>
                    <td className="num">{quantity(r.norm, language)} {t(`cost.${r.norm === 1 ? 'unit' : 'unitPl'}.${r.unit ?? 'unit'}`)}</td>
                    <td className="num">{u4(r.price)} €</td>
                    <td className="num">{u4(r.amount)} €</td></tr>))}
                <tr className="total"><td colSpan={4}>{t('cost.std.perBox')}</td><td className="num"><strong>{u4(product.per_box)} €</strong></td></tr>
              </tbody>
            </table>
          </div>
        </section>)}
    </>
  )
}
