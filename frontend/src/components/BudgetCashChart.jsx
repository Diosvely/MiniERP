import { useEffect, useRef, useState } from 'react'
import { useI18n } from '../i18n'
import { money } from '../format'
import { cashScale } from '../budgetCash'

// v0.85.0 · COBROS Y PAGOS DE CADA MES, CON LA LÍNEA DE LA TESORERÍA (ADR 0096). Un solo eje en euros: dos barras por
// mes (cobros en azul, pagos en ámbar) y la tesorería final como línea con puntos. Los meses con impuestos llevan su
// texto encima («IGIC 2.º T · IRPF 2.º T»), nunca solo el color. Por debajo de 0, la tesorería es una necesidad de
// financiación (la línea baja del eje y el punto lo dice). Cada mes tiene su título al pasar por encima; la tabla de
// arriba es la vista en tabla. El mes con menos dinero (lowest, v0.97.0) lleva siempre su cifra y un punto más grande. SVG a mano (sin librerías).
const PAD = { t: 34, r: 16, b: 34, l: 64 }

export default function BudgetCashChart({ months, monthName, taxText, id = 'grafico-tesoreria' }) {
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
  const narrow = width < 560
  const W = width, H = narrow ? 260 : 300
  const { lo, hi, ticks } = cashScale(months)
  const Y = (v) => PAD.t + (1 - (v - lo) / (hi - lo)) * (H - PAD.t - PAD.b)
  const band = (W - PAD.l - PAD.r) / Math.max(months.length, 1)
  const bar = Math.min(28, Math.max(6, band * 0.28))
  const gap = 2
  const cx = (i) => PAD.l + band * i + band / 2
  const fmt = (v) => money(v, language)
  const short = (v) => (Math.abs(v) >= 1000 ? `${Math.round(v / 1000)}k` : String(Math.round(v)))
  const pts = months.map((x, i) => [cx(i), Y(Number(x.final))])
  const summary = months.map((x) => `${monthName(x.year, x.month)}: ${t('cost.mb.cash.legendIn')} ${fmt(x.collections)}, ${t('cost.mb.cash.legendOut')} ${fmt(x.payments)}, ${t('cost.mb.cash.legendCash')} ${fmt(x.final)}`).join(' · ')

  return (
    <div className="grafico-tesoreria" ref={box}>
      <svg viewBox={`0 0 ${W} ${H}`} width={W} height={H} role="img" aria-labelledby={`${id}-desc`}>
        <desc id={`${id}-desc`}>{summary}</desc>
        {ticks.map((v) => (
          <g key={v} className="pauta">
            <line x1={PAD.l} x2={W - PAD.r} y1={Y(v)} y2={Y(v)} className={v === 0 ? 'cero' : ''} />
            <text x={PAD.l - 8} y={Y(v) + 4} textAnchor="end">{short(v)}</text>
          </g>))}
        {months.map((x, i) => {
          const c = cx(i), y0 = Y(0)
          const yi = Y(Number(x.collections)), yo = Y(Number(x.payments))
          const tax = (x.taxes ?? []).length > 0
          return (
            <g key={`${x.year}-${x.month}`} className={`mes-tesoreria ${tax ? 'con-impuestos' : ''}`}>
              <title>{`${monthName(x.year, x.month)} · ${t('cost.mb.cash.legendIn')}: ${fmt(x.collections)} € · ${t('cost.mb.cash.legendOut')}: ${fmt(x.payments)} € · ${t('cost.mb.cash.legendCash')}: ${fmt(x.final)} €${tax ? ` · ${taxText(x)}` : ''}`}</title>
              <rect className="zona" x={c - band / 2} y={PAD.t} width={band} height={H - PAD.t - PAD.b} />
              {tax && <rect className="fondo-impuestos" x={c - band / 2 + 2} y={PAD.t} width={band - 4} height={H - PAD.t - PAD.b} rx={4} />}
              <path className="cobro" d={`M${c - gap / 2 - bar},${y0} V${yi + 4} q0,-4 4,-4 h${bar - 8} q4,0 4,4 V${y0} Z`} />
              <path className="pago" d={`M${c + gap / 2},${y0} V${yo + 4} q0,-4 4,-4 h${bar - 8} q4,0 4,4 V${y0} Z`} />
              {tax && <text className="texto-impuestos" x={c} y={PAD.t - 18} textAnchor="middle">{narrow ? t(months.length > 6 ? 'cost.mb.cash.taxTiny' : 'cost.mb.cash.taxShort') : taxText(x)}</text>}
              <text className="mes" style={narrow && months.length > 6 ? { fontSize: 10 } : undefined} x={c} y={H - PAD.b + 18} textAnchor="middle">{monthName(x.year, x.month, narrow ? 'short' : 'long')}</text>
            </g>)
        })}
        <polyline className="linea-tesoreria" points={pts.map((p) => p.join(',')).join(' ')} />
        {pts.map(([x, y], i) => (
          <g key={i} className={`punto-tesoreria ${Number(months[i].final) < 0 ? 'necesidad' : ''} ${months[i].lowest ? 'minimo' : ''}`}>
            <circle cx={x} cy={y} r={months[i].lowest ? 7 : 5} />
            {(i === pts.length - 1 || Number(months[i].final) < 0 || months[i].lowest) && (
              <text x={x} y={y - 10} textAnchor="middle">{Number(months[i].final) < 0 ? `−${short(-Number(months[i].final))}` : short(Number(months[i].final))}</text>)}
          </g>))}
      </svg>
      <ul className="leyenda-costes">
        <li><span className="muestra cobro" />{t('cost.mb.cash.legendIn')}</li>
        <li><span className="muestra pago" />{t('cost.mb.cash.legendOut')}</li>
        <li><span className="muestra linea" />{t('cost.mb.cash.legendCash')}</li>
        <li><span className="muestra impuestos" />{t('cost.mb.cash.legendTax')}</li>
      </ul>
    </div>
  )
}
