import { useEffect, useRef, useState } from 'react'
import { useI18n } from '../i18n'
import { money } from '../format'
import { niceCeil } from '../costs'

// v0.85.0 · EL PUENTE ESTÁTICO → FLEXIBLE → REAL (ADR 0096). Tres totales (azul) y dos pasos que flotan entre ellos:
// lo que se deja de ganar por vender otras cajas (volumen y mezcla) y por gastar distinto (costes, precio y fijos).
// Verde si sube el resultado, rojo si lo baja; cada barra lleva su importe (nunca solo el color). El eje empieza en un
// corte, como la cascada de «Presupuesto frente a real»: si empezara en 0, los pasos no se verían. SVG a mano.
const ROW = 40, PAD = { t: 8, b: 26 }

export default function FlexBridge({ s, f, a, id = 'puente-flexible' }) {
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
  const steps = [
    { key: 'static', kind: 'total', from: 0, to: s, value: s },
    { key: 'volumeMix', kind: f - s > 0 ? 'up' : f - s < 0 ? 'down' : 'zero', from: s, to: f, value: f - s },
    { key: 'flexible', kind: 'total', from: 0, to: f, value: f },
    { key: 'costs', kind: a - f > 0 ? 'up' : a - f < 0 ? 'down' : 'zero', from: f, to: a, value: a - f },
    { key: 'actual', kind: 'total', from: 0, to: a, value: a },
  ]
  const narrow = width < 560
  const L = narrow ? 112 : 190, VAL = narrow ? 86 : 110
  const W = width, H = PAD.t + steps.length * ROW + PAD.b
  const ends = [s, f, a]
  const min = Math.min(...ends), max = Math.max(...ends)
  const span = Math.max(max - min, 1)
  const step = niceCeil(span / 2)
  const lo = Math.max(0, Math.floor((min - span * 0.8) / step) * step)
  const hi = max + span * 0.05
  const X = (v) => L + ((v - lo) / (hi - lo)) * (W - L - VAL)
  const fmt = (v) => money(v, language)
  const signed = (v) => (v > 0 ? `+${fmt(v)}` : v < 0 ? `−${fmt(-v)}` : fmt(0))
  const label = (k) => t(`cost.mb.fx.step_${k}`)
  const summary = steps.map((x) => `${label(x.key)}: ${x.kind === 'total' ? fmt(x.value) : signed(x.value)}`).join(' · ')

  return (
    <div className="cascada-grafico" ref={box}>
      <svg viewBox={`0 0 ${W} ${H}`} width={W} height={H} role="img" aria-labelledby={`${id}-desc`}>
        <desc id={`${id}-desc`}>{summary}</desc>
        {steps.map((x, i) => {
          const y = PAD.t + i * ROW
          const p = x.kind === 'total' ? lo : Math.min(x.from, x.to), q = x.kind === 'total' ? x.to : Math.max(x.from, x.to)
          const x1 = X(p), w = Math.max(X(q) - x1, x.kind === 'zero' ? 2 : 1)
          return (
            <g key={x.key} className={`paso-cascada ${x.kind}`}>
              <title>{`${label(x.key)}: ${x.kind === 'total' ? fmt(x.value) : signed(x.value)} €`}</title>
              <text className="etiqueta" x={L - 8} y={y + ROW / 2 + 4} textAnchor="end">{label(x.key)}</text>
              <rect x={x1} y={y + 8} width={w} height={ROW - 16} rx={3} />
              <text className="valor" x={x1 + w + 6} y={y + ROW / 2 + 4}>{x.kind === 'total' ? fmt(x.value) : signed(x.value)}</text>
              {i < steps.length - 1 && <line className="conector" x1={X(x.to)} x2={X(x.to)} y1={y + ROW - 8} y2={y + ROW + 8} />}
            </g>)
        })}
        <text className="corte" x={L} y={H - 8}>{t('cost.bva.axisCut').replace('{v}', fmt(lo))}</text>
      </svg>
      <ul className="leyenda-costes">
        <li><span className="muestra total-cascada" />{t('cost.mb.fx.legendTotal')}</li>
        <li><span className="muestra favorable" />{t('cost.bva.legendUp')}</li>
        <li><span className="muestra desfavorable" />{t('cost.bva.legendDown')}</li>
      </ul>
    </div>
  )
}
