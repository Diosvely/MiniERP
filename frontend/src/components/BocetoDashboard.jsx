import { CalendarDays, ChartColumnIncreasing, ChevronDown, FileText, HeartPulse, House, Landmark, Percent, Receipt,
  Scale, Search, Settings, Sun, TrendingDown, TrendingUp, Wallet } from 'lucide-react'
import { useI18n } from '../i18n'
import { BOCETO, bocetoKpis, euros } from '../landing'

// v0.68.0-boceto · El panel inclinado de la portada, copiado del boceto y hecho con código (SVG y CSS, sin capturas).
// Datos FICTICIOS (landing.js · BOCETO); las cifras de arriba salen de las de los meses.
const MENU_ICONS = [House, FileText, Receipt, Percent, Landmark, ChartColumnIncreasing, Settings]

export default function BocetoDashboard({ compact = false }) {
  const { t, language } = useI18n()
  const k = bocetoKpis()
  const d = t('landingB.dash')
  const num = (v) => v.toLocaleString(language === 'en' ? 'en-GB' : 'es-ES')
  // Gráfico de líneas: 12 meses, eje de 0 a 50.000 €
  const W = 420, H = 150, max = 50000
  const x = (i) => 34 + i * ((W - 44) / 11)
  const y = (v) => 10 + (1 - v / max) * (H - 30)
  const result = BOCETO.income.map((v, i) => v - BOCETO.expense[i])
  const line = (vals) => vals.map((v, i) => `${i ? 'L' : 'M'}${x(i).toFixed(1)},${y(v).toFixed(1)}`).join(' ')
  const months = Array.from({ length: 12 }, (_, i) => new Date(2026, i, 1).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { month: 'short' }).replace('.', ''))
  const nov = 10
  const ring = 2 * Math.PI * 34
  return (
    <figure className={compact ? 'bd-panel compacto' : 'bd-panel'} role="img" aria-label={d.alt}>
      <div className="bd-marco" aria-hidden="true">
        <aside className="bd-lateral">
          <p className="bd-marca"><span className="bd-logo"><i /><i /><i /></span> MiniERP</p>
          {(d.menu || []).map((m, i) => {
            const Icon = MENU_ICONS[i]
            return <span key={m} className={i === 0 ? 'activa' : ''}><Icon size={13} /> {m}{i > 0 && i < 6 && <ChevronDown size={11} className="bd-flecha" />}</span>
          })}
        </aside>
        <div className="bd-cuerpo">
          <div className="bd-barra">
            <span className="bd-anio"><CalendarDays size={12} /> {d.year} <ChevronDown size={11} /></span>
            <span className="bd-buscar"><Search size={12} /> {d.search}</span>
            <Sun size={14} />
            <span className="bd-avatar">DP</span>
          </div>
          <div className="bd-titulo">
            <ChartColumnIncreasing size={20} />
            <div><strong>{d.title}</strong><small>{d.sub}</small></div>
          </div>
          <div className="bd-kpis">
            <div className="bd-kpi"><span className="bd-ico azul"><ChartColumnIncreasing size={15} /></span>
              <div><small>{d.kpis?.income}</small><strong>{euros(k.income, language)}</strong><em className="sube"><TrendingUp size={10} /> +{num(BOCETO.deltas.income)} %</em></div></div>
            <div className="bd-kpi"><span className="bd-ico azul"><Wallet size={15} /></span>
              <div><small>{d.kpis?.result}</small><strong>{euros(k.result, language)}</strong><em className="sube"><TrendingUp size={10} /> +{num(BOCETO.deltas.result)} %</em></div></div>
            <div className="bd-kpi"><span className="bd-ico verde"><Scale size={15} /></span>
              <div><small>{d.kpis?.liquidity}</small><strong>{num(k.liquidity)}x</strong><em className="etiqueta-ok">{d.healthy}</em></div></div>
            <div className="bd-kpi"><span className="bd-ico ambar"><Landmark size={15} /></span>
              <div><small>{d.kpis?.cash}</small><strong>{euros(k.cash, language)}</strong><em className="baja"><TrendingDown size={10} /> {num(BOCETO.deltas.cash)} %</em></div></div>
          </div>
          <div className="bd-fila">
            <div className="bd-grafico">
              <p><ChartColumnIncreasing size={13} /> <b>{d.chart}</b>
                <span className="bd-leyenda"><i className="l-ing" /> {d.income} <i className="l-gas" /> {d.expense} <i className="l-res" /> {d.result}</span></p>
              <svg viewBox={`0 0 ${W} ${H}`}>
                {[0, 10000, 20000, 30000, 40000, 50000].map((v) => (
                  <g key={v}><line className="bd-rejilla" x1="34" x2={W - 8} y1={y(v)} y2={y(v)} />
                    <text className="bd-eje" x="30" y={y(v) + 3} textAnchor="end">{v ? `${v / 1000}k` : '0'}</text></g>
                ))}
                <path className="bd-area" d={`${line(BOCETO.income)} L${x(11)},${y(0)} L${x(0)},${y(0)} Z`} />
                <path className="bd-linea ing" d={line(BOCETO.income)} />
                <path className="bd-linea gas" d={line(BOCETO.expense)} />
                <path className="bd-linea res" d={line(result)} />
                {BOCETO.income.map((v, i) => <circle key={i} className="bd-punto" cx={x(i)} cy={y(v)} r="2.2" />)}
                <line className="bd-guia" x1={x(nov)} x2={x(nov)} y1="8" y2={H - 20} />
                <g transform={`translate(${x(nov) - 78},${y(BOCETO.income[nov]) + 6})`}>
                  <rect className="bd-tip" width="74" height="30" rx="5" />
                  <text x="7" y="12" className="bd-tip-t">{d.tip}</text>
                  <text x="7" y="24" className="bd-tip-v">{d.tipLabel}: {euros(result[nov], language)}</text>
                </g>
                {months.map((m, i) => <text key={m} className="bd-eje" x={x(i)} y={H - 4} textAnchor="middle">{m}</text>)}
              </svg>
            </div>
            <div className="bd-salud">
              <p><HeartPulse size={13} /> <b>{d.health}</b></p>
              <svg viewBox="0 0 90 90">
                <circle cx="45" cy="45" r="34" className="bd-anillo-fondo" />
                <circle cx="45" cy="45" r="34" className="bd-anillo" strokeDasharray={`${(ring * k.health) / 100} ${ring}`} transform="rotate(-90 45 45)" />
                <text x="45" y="47" textAnchor="middle" className="bd-anillo-v">{k.health}%</text>
                <text x="45" y="59" textAnchor="middle" className="bd-anillo-t">{d.excellent}</text>
              </svg>
              <small>{d.fictitious}</small>
            </div>
          </div>
        </div>
      </div>
    </figure>
  )
}
