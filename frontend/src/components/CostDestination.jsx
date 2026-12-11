import { useEffect, useRef, useState } from 'react'
import { useI18n } from '../i18n'
import { money } from '../format'

// v0.73.0 · «DÓNDE HA IDO EL COSTE DEL MES» (ADR 0084): una barra horizontal al 100 % con el coste de fábrica repartido
// entre productos terminados, producción en curso (se queda en la 330) y merma anormal (a la PyG). La administración no
// es coste de fábrica: va aparte, en una línea. SVG a mano, sin librerías.
//   d: destinationParts(calc)
const H = 74, BAR = 30, PAD = { l: 0, r: 0, t: 8 }

export default function CostDestination({ d }) {
  const { t, language } = useI18n()
  const box = useRef(null)
  const [width, setWidth] = useState(720)
  useEffect(() => {
    const el = box.current
    if (!el || typeof ResizeObserver === 'undefined') return
    const ro = new ResizeObserver(([e]) => setWidth(Math.max(280, Math.round(e.contentRect.width))))
    ro.observe(el)
    return () => ro.disconnect()
  }, [])
  if (!d) return null
  const W = width
  const span = W - PAD.l - PAD.r
  const m = (v) => money(v, language)
  const pct = (s) => `${(s * 100).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { maximumFractionDigits: 1 })} %`
  const summary = t('cost.dest.summary').replace('{t}', m(d.total))
    .replace('{parts}', d.parts.map((p) => `${t(`cost.dest.${p.key}`)} ${m(p.value)} € (${pct(p.share)})`).join('; '))
    .replace('{o}', m(d.outside))

  return (
    <div className="destino-coste" ref={box}>
      <svg viewBox={`0 0 ${W} ${H}`} width={W} height={H} role="img" aria-label={summary}>
        {d.parts.filter((p) => p.value > 0).map((p) => {
          const x = PAD.l + p.from * span
          const w = Math.max(p.share * span, 4)
          const label = w > 120 ? `${m(p.value)} €` : ''
          return (
            <g key={p.key} className={`tramo-destino ${p.key}`}>
              <rect x={x} y={PAD.t} width={w} height={BAR} rx={2} />
              {label && <text x={x + 8} y={PAD.t + BAR / 2 + 4}>{label}</text>}
            </g>)
        })}
        <text className="total-destino" x={PAD.l} y={PAD.t + BAR + 22}>
          {t('cost.dest.total').replace('{a}', m(d.total))}
        </text>
      </svg>
      <ul className="leyenda-costes leyenda-destino">
        {d.parts.map((p) => (
          <li key={p.key}><span className={`muestra ${p.key}`} />
            <span>{t(`cost.dest.${p.key}`)} <strong>{m(p.value)} €</strong> · {pct(p.share)}</span></li>))}
      </ul>
      <p className="linea-coste no-incorporable">{t('cost.dest.outside').replace('{a}', m(d.outside))}</p>
    </div>
  )
}
