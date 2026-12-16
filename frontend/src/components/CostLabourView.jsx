import { useEffect, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { money } from '../format'
import { labourBars, labourStory, nameOf, quantity, unitMoney, varianceSign } from '../costs'
import ErrorBox from './ErrorBox'
import Loading from './Loading'

// v0.80.0 · Pestaña «Mano de obra» del escandallo (ADR 0091): «¿por qué la mano de obra se desvía? ¿Es el precio de la
// hora o son las horas?». La tabla de tarifa y eficiencia por centro, un gráfico de dos barras por centro (SVG a mano)
// con su texto, el puente con la desviación de conversión y el aviso de las horas pagadas. Todo lo calcula
// erp.labour_variance; la pantalla solo lo ordena y lo dibuja.
const W = 300, ROW = 30, BAR = 16, LABEL = 76, VALUE = 74   // etiqueta | barras | importe (columnas fijas: no se pisan)

function TwoBars({ r, max, t, m }) {
  const span = W - LABEL - VALUE - 6
  const zero = LABEL + span / 2
  const scale = (span / 2) / max
  const items = [{ k: 'rate', v: r.rate }, { k: 'efficiency', v: r.efficiency }]
  const summary = items.map((x) => `${t(`cost.lab.bar.${x.k}`)}: ${m(x.v)} € (${t(`cost.var.${varianceSign(x.v)}`)})`).join('; ')
  return (
    <svg viewBox={`0 0 ${W} ${ROW * 2 + 6}`} width="100%" role="img" aria-label={`${r.center}: ${summary}`} className="mano-obra-barras">
      <line className="cero" x1={zero} x2={zero} y1={0} y2={ROW * 2 + 6} />
      {items.map((x, i) => {
        const y = 4 + i * ROW
        const w = Math.max(Math.abs(x.v) * scale, x.v ? 2 : 0)
        const left = x.v >= 0 ? zero : zero - w
        return (
          <g key={x.k} className={`barra-desviacion ${varianceSign(x.v)}`}>
            <text className="etiqueta" x={0} y={y + BAR / 2 + 4}>{t(`cost.lab.bar.${x.k}`)}</text>
            <rect x={left} y={y} width={w} height={BAR} rx={2} />
            <text className="valor" x={W} y={y + BAR / 2 + 4} textAnchor="end">
              {x.v > 0 ? '+' : ''}{m(x.v)} €</text>
          </g>)
      })}
    </svg>)
}

export default function CostLabourView({ month, centers, company }) {
  const { t, language } = useI18n()
  const [res, setRes] = useState(null)   // { key, data, error }
  useEffect(() => {
    let alive = true
    supabase.rpc('labour_variance', { p_month: month.id }).then(({ data, error }) => {
      if (!alive) return
      setRes({ key: month.id, data, error: error ? (error.code === 'PGRST202' || error.code === '42883' ? 'dbMissing' : error.message) : '' })
    })
    return () => { alive = false }
  }, [month.id])
  if (!res || res.key !== month.id) return <Loading />
  if (res.error === 'dbMissing') return <p>{t('cost.lab.dbMissing')}</p>
  if (res.error) return <ErrorBox error={res.error} company={company} />
  const lv = res.data
  const m = (v) => money(v, language)
  const h = (v) => quantity(v, language)
  const names = Object.fromEntries(centers.map((c) => [c.code, nameOf(c, language)]))
  const cell = (v) => <td className={`num ${v > 0 ? 'desfavorable' : v < 0 ? 'favorable' : ''}`}>{v == null ? '—' : m(v)}</td>
  const sign = (v) => (v > 0 ? t('cost.lab.d') : v < 0 ? t('cost.lab.f') : '')
  const tot = lv.totals ?? {}
  const pay = lv.payroll ?? {}
  const rows = (lv.centers ?? []).filter((c) => c.analysed)
  const { rows: bars, max } = labourBars(lv)

  if (lv.source !== 'payroll' || !rows.length) return (
    <>
      <p className="ayuda">{t('cost.lab.intro')}</p>
      <p className="linea-coste">{t(lv.source !== 'payroll' ? 'cost.lab.noPayroll' : 'cost.lab.noStandard')}</p>
    </>)

  const effect = Number(tot.effect) || 0
  return (
    <>
      <p className="ayuda">{t('cost.lab.intro')}</p>
      <ul className="cifras-coste">
        <li className="principal"><span>{t('cost.lab.effect')}</span><strong>{m(effect)} €</strong><small>{t(`cost.var.${varianceSign(effect)}`)}</small></li>
        <li><span>{t('cost.lab.rate')}</span><strong>{m(tot.rate_variance)} €</strong><small>{t('cost.lab.rateHint')}</small></li>
        <li><span>{t('cost.lab.efficiency')}</span><strong>{m(tot.efficiency_variance)} €</strong>
          <small>{t('cost.lab.hoursHint').replace('{h}', h(tot.actual_hours)).replace('{s}', h(tot.std_hours))}</small></li>
        <li><span>{t('cost.lab.subactivity')}</span><strong>{m(tot.labour_subactivity)} €</strong><small>{t('cost.lab.subHint')}</small></li>
      </ul>

      <p className="aviso horas-pagadas">ⓘ {t('cost.lab.paidHours')}</p>

      <h3>{t('cost.lab.chartTitle')}</h3>
      <div className="mano-obra-centros">
        {bars.map((r) => {
          const s = labourStory(r)
          return (
            <figure key={r.center} className="mano-obra-centro">
              <figcaption><span className="codigo">{r.center}</span> {names[r.center]}</figcaption>
              <TwoBars r={r} max={max} t={t} m={m} />
              <p className="ayuda">
                {t(`cost.lab.story.${s.hourKey}`).replace('{r}', unitMoney(r.actualRate, language, 3)).replace('{s}', unitMoney(r.stdRate, language, 2))}{' '}
                {t(`cost.lab.story.${s.hoursKey}`).replace('{h}', h(r.hours)).replace('{s}', h(r.stdHours)).replace('{d}', h(s.diff))}
              </p>
            </figure>)
        })}
      </div>
      <ul className="leyenda-costes">
        <li><span className="muestra desfavorable" /> {t('cost.lab.legendD')}</li>
        <li><span className="muestra favorable" /> {t('cost.lab.legendF')}</li>
      </ul>

      <h3>{t('cost.lab.tableTitle')}</h3>
      <div className="tabla-ancha">
        <table className="tabla-costes">
          <thead><tr><th>{t('cost.col.center')}</th><th className="num">{t('cost.lab.col.hours')}</th><th className="num">{t('cost.lab.col.rateh')}</th>
            <th className="num">{t('cost.lab.col.rate')}</th><th className="num">{t('cost.lab.col.efficiency')}</th>
            <th className="num">{t('cost.lab.col.sub')}</th><th className="num">{t('cost.lab.col.effect')}</th></tr></thead>
          <tbody>
            {rows.map((c) => (
              <tr key={c.center}><td><span className="codigo">{c.center}</span> {names[c.center]}</td>
                <td className="num">{h(c.actual_hours)} / {h(c.std_hours)}</td>
                <td className="num">{unitMoney(c.actual_rate, language, 3)} / {unitMoney(c.std_rate, language, 2)}</td>
                {cell(Number(c.rate_variance))}{cell(Number(c.efficiency_variance))}
                <td className="num">{Number(c.labour_subactivity) ? `−${m(c.labour_subactivity)}` : m(0)}</td>
                <td className={`num ${Number(c.effect) > 0 ? 'desfavorable' : Number(c.effect) < 0 ? 'favorable' : ''}`}><strong>{m(c.effect)} {sign(Number(c.effect))}</strong></td></tr>))}
            <tr className="total"><td>{t('cost.var.totalRow')}</td><td className="num">{h(tot.actual_hours)} / {h(tot.std_hours)}</td><td />
              {cell(Number(tot.rate_variance))}{cell(Number(tot.efficiency_variance))}
              <td className="num">−{m(tot.labour_subactivity)}</td>
              <td className="num"><strong>{m(effect)} {sign(effect)}</strong></td></tr>
          </tbody>
        </table>
      </div>
      <p className="ayuda">{t('cost.lab.formulas')}</p>

      <h3>{t('cost.lab.bridgeTitle')}</h3>
      <p className="ayuda">{t('cost.lab.bridgeIntro')}</p>
      <div className="tabla-ancha">
        <table className="tabla-costes">
          <thead><tr><th>{t('cost.col.center')}</th><th className="num">{t('cost.lab.col.conversion')}</th>
            <th className="num">{t('cost.lab.col.labour')}</th><th className="num">{t('cost.lab.col.other')}</th></tr></thead>
          <tbody>
            {(lv.centers ?? []).map((c) => (
              <tr key={c.center}><td><span className="codigo">{c.center}</span> {names[c.center]}</td>
                {cell(c.conversion_variance == null ? null : Number(c.conversion_variance))}
                <td className="num">{c.analysed ? m(c.effect) : '—'}</td>
                {cell(c.other_variance == null ? null : Number(c.other_variance))}</tr>))}
            <tr className="total"><td>{t('cost.var.totalRow')}</td><td className="num"><strong>{m(tot.conversion_variance)}</strong></td>
              <td className="num">{m(tot.effect)}</td><td className="num">{m(tot.other_variance)}</td></tr>
          </tbody>
        </table>
      </div>
      {(lv.centers ?? []).filter((c) => !c.analysed && Number(c.other_variance)).map((c) => (
        <p key={c.center} className="linea-coste">{t('cost.lab.general').replace('{c}', c.center).replace('{n}', names[c.center] ?? '')
          .replace('{a}', m(c.other_variance))}</p>))}

      {(Number(pay.indemnity) > 0 || Number(pay.holidays) > 0) && (
        <p className="linea-coste no-incorporable">{t('cost.lab.outside').replace('{i}', m(pay.indemnity)).replace('{v}', m(pay.holidays))}</p>)}
      {Number(pay.ignored) > 0 && <p className="aviso">⚠ {t('cost.lab.ignored').replace('{a}', m(pay.ignored))}</p>}
      <p className="ayuda">{t('cost.lab.onlyAnalysis')}</p>
    </>
  )
}
