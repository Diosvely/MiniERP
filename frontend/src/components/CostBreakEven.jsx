import { useEffect, useRef, useState } from 'react'
import { useI18n } from '../i18n'
import { money } from '../format'
import { breakEvenChart, quantity } from '../costs'

// v0.75.0 · EL GRÁFICO DEL PUNTO MUERTO (ADR 0086): los ingresos y los costes totales según las cajas vendidas, con la
// mezcla de ventas del mes. Los costes arrancan en los fijos y suben con el coste variable de cada caja; los ingresos,
// desde 0. Donde se cruzan, el punto muerto: a la izquierda se pierde y a la derecha se gana. SVG a mano.
//   values: { sales, boxes, margin, fixed } · be: { exact, boxes, euros } (de erp.cost_margin o del simulador)
const H = 280, PAD = { l: 64, r: 16, t: 16, b: 44 }

export default function CostBreakEven({ values, be, id = 'pm' }) {
  const { t, language } = useI18n()
  const box = useRef(null)
  const [width, setWidth] = useState(720)
  useEffect(() => {
    const el = box.current
    if (!el || typeof ResizeObserver === 'undefined') return
    const ro = new ResizeObserver(([e]) => setWidth(Math.max(300, Math.round(e.contentRect.width))))
    ro.observe(el)
    return () => ro.disconnect()
  }, [])
  const g = breakEvenChart(values ?? {})
  if (!g) return null
  const W = width
  const pw = W - PAD.l - PAD.r, ph = H - PAD.t - PAD.b
  const X = (q) => PAD.l + (q / g.xMax) * pw
  const Y = (v) => PAD.t + ph - (v / g.yMax) * ph
  const m0 = (v) => money(v, language).replace(/,00$/, '').replace(/\.00$/, '')
  const k = (v) => (v >= 1000 ? `${(v / 1000).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { maximumFractionDigits: 1 })} k` : m0(v))
  const bx = g.breakEven
  const by = bx != null ? g.revenue(bx) : null
  const summary = t('cost.mg.chartSummary').replace('{f}', money(g.fixed, language))
    .replace('{b}', be ? quantity(be.boxes, language) : '—').replace('{e}', be ? money(be.euros, language) : '—')
    .replace('{s}', quantity(g.sold, language))
  // Las zonas de pérdida (antes del cruce) y de beneficio (después)
  const loss = bx != null ? `${X(0)},${Y(g.cost(0))} ${X(bx)},${Y(by)} ${X(0)},${Y(0)}` : ''
  const gain = bx != null ? `${X(bx)},${Y(by)} ${X(g.xMax)},${Y(g.revenue(g.xMax))} ${X(g.xMax)},${Y(g.cost(g.xMax))}` : ''
  // La etiqueta del cruce: a la derecha si cabe; si no, a la izquierda; en pantallas estrechas, arriba a la izquierda
  const LABEL = 230
  const side = bx == null ? null : X(bx) + 12 + LABEL <= W ? 'right' : X(bx) - 12 - LABEL >= 0 ? 'left' : 'top'
  const lx = side === 'right' ? X(bx) + 12 : side === 'left' ? X(bx) - 12 : PAD.l + 6
  const ly = side === 'top' ? PAD.t + 44 : Y(by) - 12

  return (
    <div className="punto-muerto-grafico" ref={box}>
      <svg viewBox={`0 0 ${W} ${H}`} width={W} height={H} role="img" aria-labelledby={`${id}-desc`}>
        <desc id={`${id}-desc`}>{summary}</desc>
        {g.yTicks.map((v) => (
          <g key={`y${v}`} className="eje">
            <line x1={PAD.l} x2={W - PAD.r} y1={Y(v)} y2={Y(v)} className="rejilla" />
            <text x={PAD.l - 8} y={Y(v) + 4} textAnchor="end">{k(v)}</text>
          </g>))}
        {g.xTicks.map((q) => (
          <text key={`x${q}`} className="eje" x={X(q)} y={H - PAD.b + 18} textAnchor="middle">{quantity(Math.round(q), language)}</text>))}
        <text className="eje titulo-eje" x={PAD.l + pw / 2} y={H - 6} textAnchor="middle">{t('cost.mg.axisBoxes')}</text>
        {loss && <polygon points={loss} className="zona-perdida" />}
        {gain && <polygon points={gain} className="zona-beneficio" />}
        <line className="linea-fijos" x1={X(0)} x2={X(g.xMax)} y1={Y(g.fixed)} y2={Y(g.fixed)} />
        <line className="linea-costes" x1={X(0)} x2={X(g.xMax)} y1={Y(g.cost(0))} y2={Y(g.cost(g.xMax))} />
        <line className="linea-ingresos" x1={X(0)} x2={X(g.xMax)} y1={Y(0)} y2={Y(g.revenue(g.xMax))} />
        <line className="linea-vendidas" x1={X(g.sold)} x2={X(g.sold)} y1={PAD.t} y2={PAD.t + ph} />
        <text className="etiqueta-vendidas" x={X(g.sold) - 6} y={PAD.t + 12} textAnchor="end">
          {t('cost.mg.soldMark').replace('{n}', quantity(g.sold, language))}</text>
        {bx != null && (
          <g className="cruce">
            <line x1={X(bx)} x2={X(bx)} y1={Y(by)} y2={PAD.t + ph} className="guia" />
            <circle cx={X(bx)} cy={Y(by)} r={6} />
            <text x={lx} y={ly} textAnchor={side === 'left' ? 'end' : 'start'}>
              {t('cost.mg.crossLabel').replace('{b}', quantity(be?.boxes ?? Math.ceil(bx), language)).replace('{e}', m0(be?.euros ?? by))}
            </text>
          </g>)}
      </svg>
      <ul className="leyenda-costes leyenda-punto-muerto">
        <li><span className="muestra ingresos" />{t('cost.mg.legendRevenue')}</li>
        <li><span className="muestra costes" />{t('cost.mg.legendCost')}</li>
        <li><span className="muestra fijos" />{t('cost.mg.legendFixed')}</li>
        <li><span className="muestra perdida" />{t('cost.mg.legendLoss')}</li>
        <li><span className="muestra beneficio" />{t('cost.mg.legendGain')}</li>
      </ul>
    </div>
  )
}
