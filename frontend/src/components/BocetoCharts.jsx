import { CalendarDays, ChartPie, Scale, TrendingUp } from 'lucide-react'
import { useI18n } from '../i18n'
import { BOCETO, HEAT, bocetoKpis, bocetoSteps, euros } from '../landing'

// v0.68.0-boceto · Los 4 gráficos de la portada copiada del boceto, en SVG. Datos FICTICIOS (landing.js · BOCETO).
export default function BocetoCharts() {
  const { t, language } = useI18n()
  const c = t('landingB.charts')
  const k = bocetoKpis()
  const pct = (v) => `${v.toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { minimumFractionDigits: 1 })} %`
  const fict = t('landingB.dash.fictitious')
  const R = 2 * Math.PI * 30
  // Balance: anillo patrimonio neto / pasivo y las barras del activo de 6 meses
  const a6max = Math.max(...BOCETO.assets6)
  // Cascada: ventas, costes, gastos y resultado
  const steps = bocetoSteps()
  const wy = (v) => 10 + (1 - v / BOCETO.waterfall[0]) * 90
  // Tesorería: curva suave de 6 meses con el mínimo
  const fx = (i) => 18 + i * 64, fmin = 50000, fmax = 76000
  const fy = (v) => 12 + (1 - (v - fmin) / (fmax - fmin)) * 78
  const curve = BOCETO.forecast.map((v, i) => {
    if (!i) return `M${fx(0)},${fy(v)}`
    const px = fx(i - 1), py = fy(BOCETO.forecast[i - 1]), cx = (px + fx(i)) / 2
    return `C${cx},${py} ${cx},${fy(v)} ${fx(i)},${fy(v)}`
  }).join(' ')
  // Rentabilidad: anillo de 3 productos
  const arcs = BOCETO.products.map((p, i) => ({ len: (R * p) / 100, off: -(R * BOCETO.products.slice(0, i).reduce((s, v) => s + v, 0)) / 100 }))
  return (
    <div className="bc-rejilla">
      <figure className="bc-tarjeta">
        <figcaption><Scale size={16} /> {c.balance}</figcaption>
        <div className="bc-fila">
          <svg viewBox="0 0 80 80" className="bc-anillo" role="img" aria-label={`${c.funding} ${pct(k.equityPct)}, ${c.debt} ${pct(100 - k.equityPct)}`}>
            <circle cx="40" cy="40" r="30" className="bc-fondo" />
            <circle cx="40" cy="40" r="30" className="bc-arco azul" strokeDasharray={`${(R * k.equityPct) / 100} ${R}`} transform="rotate(-90 40 40)" />
            <text x="40" y="44" textAnchor="middle" className="bc-centro">{pct(k.equityPct)}</text>
          </svg>
          <ul className="bc-leyenda">
            <li><i className="azul" /> {c.funding} <b>{pct(k.equityPct)}</b></li>
            <li><i className="ambar" /> {c.debt} <b>{pct(Math.round((100 - k.equityPct) * 10) / 10)}</b></li>
          </ul>
          <svg viewBox="0 0 90 70" className="bc-barras" aria-hidden="true">
            {BOCETO.assets6.map((v, i) => <rect key={i} x={6 + i * 14} y={66 - (v / a6max) * 60} width="9" height={(v / a6max) * 60} rx="1.5" />)}
          </svg>
        </div>
        <small>{fict}</small>
      </figure>

      <figure className="bc-tarjeta">
        <figcaption><TrendingUp size={16} /> {c.waterfall}</figcaption>
        <svg viewBox="0 0 320 128" className="bc-cascada" role="img" aria-label={`${c.steps?.[3]}: ${euros(k.waterfallResult, language)}`}>
          {steps.map((s, i) => {
            const top = wy(Math.max(s.from, s.to)), h = Math.abs(wy(s.from) - wy(s.to))
            return (
              <g key={i}>
                <rect className={`bc-paso p${i}`} x={14 + i * 76} y={top} width="56" height={Math.max(h, 2)} rx="2" />
                <text x={42 + i * 76} y="124" textAnchor="middle" className="bc-eje">{c.steps?.[i]}</text>
              </g>
            )
          })}
          <line x1="8" x2="312" y1="100" y2="100" className="bc-base" />
          <g transform="translate(240,18)"><rect width="66" height="22" rx="5" className="bc-tip" /><text x="33" y="15" textAnchor="middle" className="bc-tip-v">{euros(k.waterfallResult, language)}</text></g>
        </svg>
        <small>{fict}</small>
      </figure>

      <figure className="bc-tarjeta">
        <figcaption><CalendarDays size={16} /> {c.forecast}</figcaption>
        <svg viewBox="0 0 360 112" className="bc-tesoreria" role="img" aria-label={`${c.balanceLabel}: ${euros(k.cash, language)}`}>
          <path d={`${curve} L${fx(5)},92 L${fx(0)},92 Z`} className="bc-area" />
          <line x1="10" x2="350" y1={fy(BOCETO.minimum)} y2={fy(BOCETO.minimum)} className="bc-minimo" />
          <path d={curve} className="bc-curva" />
          {BOCETO.forecast.map((v, i) => <circle key={i} cx={fx(i)} cy={fy(v)} r="2.6" className="bc-punto" />)}
          <line x1={fx(4)} x2={fx(4)} y1="8" y2="92" className="bc-guia" />
          <g transform={`translate(${fx(4) - 44},${fy(k.cash) - 32})`}><rect width="88" height="22" rx="5" className="bc-tip" /><text x="44" y="15" textAnchor="middle" className="bc-tip-v">{c.balanceLabel}: {euros(k.cash, language)}</text></g>
          {(c.months || []).map((m, i) => <text key={m} x={fx(i)} y="108" textAnchor="middle" className="bc-eje">{m}</text>)}
        </svg>
        <small>{fict}</small>
      </figure>

      <figure className="bc-tarjeta">
        <figcaption><ChartPie size={16} /> {c.profit}</figcaption>
        <div className="bc-fila">
          <svg viewBox="0 0 80 80" className="bc-anillo" role="img" aria-label={(c.products || []).map((p, i) => `${p} ${BOCETO.products[i]} %`).join(', ')}>
            {arcs.map((a, i) => <circle key={i} cx="40" cy="40" r="30" className={`bc-arco q${i}`} strokeDasharray={`${a.len} ${R}`} strokeDashoffset={a.off} transform="rotate(-90 40 40)" />)}
          </svg>
          <ul className="bc-leyenda">
            {(c.products || []).map((p, i) => <li key={p}><i className={`q${i}`} /> {p} <b>{BOCETO.products[i]} %</b></li>)}
          </ul>
          <svg viewBox="0 0 96 96" className="bc-calor" aria-hidden="true">
            {HEAT.map((v, i) => <rect key={i} x={(i % 6) * 16} y={Math.floor(i / 6) * 16} width="14.5" height="14.5" className={`h${v}`} />)}
          </svg>
        </div>
        <small>{fict}</small>
      </figure>
    </div>
  )
}
