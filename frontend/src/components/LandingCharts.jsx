import { useEffect, useRef, useState } from 'react'
import { CircleAlert, CircleCheck } from 'lucide-react'
import { useI18n } from '../i18n'
import { CHARTS, SAMPLE, waterfallResult, weeksBelow } from '../landing'

// v0.66.0 · «Lo que vas a ver»: 4 tarjetas con gráficos de MUESTRA (datos ficticios), dibujados en SVG como el resto de la web.
// Se animan una vez al entrar en pantalla (sin animación si el sistema pide «reducir movimiento»: lo resuelve el CSS).
// Cada marca lleva su <title>: al pasar el ratón se ve el dato.
export default function LandingCharts() {
  const { t } = useI18n()
  const box = useRef(null)
  const [seen, setSeen] = useState(false)
  useEffect(() => {
    const el = box.current
    if (!el || typeof IntersectionObserver === 'undefined') return setSeen(true)
    const io = new IntersectionObserver(([e]) => { if (e.isIntersecting) { setSeen(true); io.disconnect() } }, { threshold: 0.2 })
    io.observe(el)
    return () => io.disconnect()
  }, [])
  const DRAW = { balance: BalanceChart, waterfall: WaterfallChart, forecast: ForecastChart, checks: ChecksTile }
  return (
    <ul ref={box} className={seen ? 'portada-graficos visto' : 'portada-graficos'}>
      {CHARTS.map((k) => {
        const Chart = DRAW[k]
        return (
          <li key={k} className="portada-grafico">
            <div>
              <strong>{t(`landingChart.${k}.title`)}</strong>
              <span>{t(`landingChart.${k}.text`)}</span>
            </div>
            <Chart t={t} />
            <small>{t('landingSample')}</small>
          </li>
        )
      })}
    </ul>
  )
}

// Dos barras apiladas (100 %): Activo y PN + pasivo. Etiquetas fuera de las barras, en el color del texto.
function BalanceChart({ t }) {
  const H = 150, top = 6, bw = 46
  const col = (parts, x, side) => {
    let y = top
    return parts.map(([k, pct], i) => {
      const h = (pct / 100) * H
      const r = { k, pct, y, h, i }
      y += h
      return r
    }).map(({ k, pct, y, h, i }) => (
      <g key={k} className={`masa masa-${k}`} style={{ '--i': i }}>
        <rect x={x} y={y + 1} width={bw} height={Math.max(h - 2, 1)} rx="4"><title>{`${t(`landingChart.balance.parts.${k}`)}: ${pct} %`}</title></rect>
        <text className="valor" x={side === 'l' ? x - 6 : x + bw + 6} y={y + h / 2 + 4} textAnchor={side === 'l' ? 'end' : 'start'}>{pct} %</text>
        <text className="etiqueta" x={side === 'l' ? x - 6 : x + bw + 6} y={y + h / 2 + 17} textAnchor={side === 'l' ? 'end' : 'start'}>
          {t(`landingChart.balance.parts.${k}`)}
        </text>
      </g>
    ))
  }
  return (
    <svg viewBox="0 0 300 180" role="img" aria-label={t('landingChart.balance.title')} className="mini-grafico">
      {col(SAMPLE.balance.assets, 92, 'l')}
      {col(SAMPLE.balance.funding, 162, 'r')}
      <text className="eje" x="115" y="172" textAnchor="middle">{t('landingChart.balance.assets')}</text>
      <text className="eje" x="185" y="172" textAnchor="middle">{t('landingChart.balance.funding')}</text>
    </svg>
  )
}

// Cascada: ventas, gastos que bajan y el resultado.
function WaterfallChart({ t }) {
  const steps = SAMPLE.waterfall
  const result = waterfallResult(steps)
  const W = 300, H = 150, top = 14, max = steps[0][1]
  const bars = []
  let acc = 0
  steps.forEach(([k, v]) => { bars.push({ k, from: acc, to: acc + v, kind: v > 0 ? 'total' : 'down' }); acc += v })
  bars.push({ k: 'result', from: 0, to: result, kind: 'up' })
  const slot = W / bars.length, bw = slot * 0.62
  const y = (v) => top + H - (v / max) * H
  return (
    <svg viewBox={`0 0 ${W} 180`} role="img" aria-label={t('landingChart.waterfall.title')} className="mini-grafico cascada">
      <line className="cero" x1="0" x2={W} y1={y(0)} y2={y(0)} />
      {bars.map((b, i) => {
        const hi = Math.max(b.from, b.to), lo = Math.min(b.from, b.to)
        const x = i * slot + (slot - bw) / 2
        const v = b.to - b.from
        return (
          <g key={b.k} className={`tramo ${b.kind}`} style={{ '--i': i }}>
            <rect x={x} y={y(hi)} width={bw} height={Math.max(y(lo) - y(hi), 1)} rx="3">
              <title>{`${t(`landingChart.waterfall.steps.${b.k}`)}: ${v > 0 ? '' : '−'}${Math.abs(v)}`}</title>
            </rect>
            <text className="valor" x={x + bw / 2} y={y(hi) - 4} textAnchor="middle">{v < 0 ? `−${-v}` : v}</text>
            <text className="etiqueta" x={x + bw / 2} y="176" textAnchor="middle">{t(`landingChart.waterfall.steps.${b.k}`)}</text>
          </g>
        )
      })}
    </svg>
  )
}

// Línea del saldo previsto (13 semanas) y el saldo mínimo discontinuo. Dos series: leyenda debajo.
function ForecastChart({ t }) {
  const { weeks, minimum } = SAMPLE.forecast
  const W = 300, H = 130, top = 10, max = 25
  const x = (i) => 8 + (i / (weeks.length - 1)) * (W - 16)
  const y = (v) => top + H - (v / max) * H
  const d = weeks.map((v, i) => `${i ? 'L' : 'M'}${x(i).toFixed(1)},${y(v).toFixed(1)}`).join(' ')
  const area = `${d} L${x(weeks.length - 1)},${y(0)} L${x(0)},${y(0)} Z`
  return (
    <div className="mini-prevision">
      <svg viewBox={`0 0 ${W} 150`} role="img" aria-label={t('landingChart.forecast.title')} className="mini-grafico">
        <path className="area" d={area} />
        <line className="minimo" x1="0" x2={W} y1={y(minimum)} y2={y(minimum)} />
        <path className="linea" d={d} pathLength="1" />
        {weeks.map((v, i) => (
          <circle key={i} className={v < minimum ? 'punto bajo' : 'punto'} cx={x(i)} cy={y(v)} r={v < minimum ? 4.5 : 3}>
            <title>{`S${i + 1}: ${v}`}</title>
          </circle>
        ))}
      </svg>
      <p className="leyenda-mini">
        <span><i className="clave linea" /> {t('landingChart.forecast.balance')}</span>
        <span><i className="clave minimo" /> {t('landingChart.forecast.minimum')} ({minimum})</span>
        <span className="aviso-mini"><CircleAlert size={14} aria-hidden="true" /> {t('landingChart.forecast.below').replace('{n}', weeksBelow())}</span>
      </p>
    </div>
  )
}

// No es un gráfico: un anillo con las superadas y tres comprobaciones con icono y texto (el color nunca va solo).
function ChecksTile({ t }) {
  const { total, ok, items } = SAMPLE.checks
  const r = 44, c = 2 * Math.PI * r
  return (
    <div className="mini-checks">
      <svg viewBox="0 0 110 110" role="img" aria-label={t('landingChart.checks.passed').replace('{ok}', ok).replace('{n}', total)}>
        <circle className="anillo-fondo" cx="55" cy="55" r={r} />
        <circle className="anillo" cx="55" cy="55" r={r} strokeDasharray={`${(ok / total) * c} ${c}`} transform="rotate(-90 55 55)" />
        <text x="55" y="58" textAnchor="middle" className="anillo-cifra">{ok}/{total}</text>
      </svg>
      <ul>
        {items.map((k, i) => (
          <li key={k} className={i === items.length - 1 ? 'aviso-mini' : 'ok-mini'}>
            {i === items.length - 1 ? <CircleAlert size={16} aria-hidden="true" /> : <CircleCheck size={16} aria-hidden="true" />}
            {t(`landingChart.checks.items.${k}`)}
          </li>
        ))}
      </ul>
    </div>
  )
}
