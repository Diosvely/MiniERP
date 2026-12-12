import { useEffect, useRef, useState } from 'react'
import { useI18n } from '../i18n'
import { money } from '../format'
import { varianceSign } from '../costs'

// v0.74.0 · DESVIACIONES DEL MES (ADR 0085): barras horizontales desde el 0. Las desfavorables (el real supera al
// estándar) a la derecha, en rojo; las favorables, a la izquierda, en verde. Cada barra con su texto («Precio de
// aceite», «Cantidad de vinagre»…) y su importe. SVG a mano, sin librerías.
//   bars: varianceBars(calc) · label(bar): el texto de cada barra
const ROW = 34, BAR = 18, TOP = 6, LABEL = 210

export default function CostVariances({ bars, label }) {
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
  if (!bars?.length) return <p className="linea-coste">{t('cost.var.noneAll')}</p>
  const m = (v) => money(v, language)
  const narrow = width < 560
  const labelW = narrow ? 0 : LABEL
  const span = width - labelW - 8
  const neg = Math.max(0, ...bars.map((b) => -b.amount))
  const pos = Math.max(0, ...bars.map((b) => b.amount))
  const total = neg + pos || 1
  const zero = labelW + (neg / total) * span * 0.8 + (neg > 0 ? span * 0.1 : 0)
  const scale = (span * 0.8) / total
  const rowH = narrow ? ROW + 16 : ROW
  const H = TOP + bars.length * rowH + 8
  const summary = t('cost.var.chartSummary').replace('{list}',
    bars.map((b) => `${label(b)}: ${m(b.amount)} € (${t(`cost.var.${varianceSign(b.amount)}`)})`).join('; '))

  return (
    <div className="desviaciones-grafico" ref={box}>
      <svg viewBox={`0 0 ${width} ${H}`} width={width} height={H} role="img" aria-label={summary}>
        <line className="cero" x1={zero} x2={zero} y1={0} y2={H} />
        {bars.map((b, i) => {
          const y = TOP + i * rowH + (narrow ? 16 : 0)
          const w = Math.max(Math.abs(b.amount) * scale, 2)
          const x = b.amount >= 0 ? zero : zero - w
          const sign = varianceSign(b.amount)
          const value = `${b.amount > 0 ? '+' : ''}${m(b.amount)} €`
          return (
            <g key={b.key} className={`barra-desviacion ${sign}`}>
              {narrow
                ? <text className="etiqueta" x={0} y={y - 4}>{label(b)}</text>
                : <text className="etiqueta" x={labelW - 10} y={y + BAR / 2 + 4} textAnchor="end">{label(b)}</text>}
              <rect x={x} y={y} width={w} height={BAR} rx={2} />
              <text className="valor" x={b.amount >= 0 ? x + w + 6 : x - 6} y={y + BAR / 2 + 4} textAnchor={b.amount >= 0 ? 'start' : 'end'}>{value}</text>
            </g>)
        })}
      </svg>
      <ul className="leyenda-costes">
        <li><span className="muestra desfavorable" /> {t('cost.var.unfavourableLegend')}</li>
        <li><span className="muestra favorable" /> {t('cost.var.favourableLegend')}</li>
      </ul>
    </div>
  )
}
