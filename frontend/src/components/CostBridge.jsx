import { useEffect, useRef, useState } from 'react'
import { useI18n } from '../i18n'
import { money } from '../format'
import { bridgeSteps } from '../budget'
import { niceCeil } from '../costs'

// v0.76.0 · LA CASCADA DEL PRESUPUESTO FRENTE A REAL (ADR 0087): del resultado presupuestado al real, causa a causa
// (precio → volumen → mezcla → costes → fijos). Cada paso flota entre el acumulado anterior y el nuevo: verde si sube
// el resultado (favorable, +), rojo si lo baja (desfavorable, −); cada barra lleva su texto (nunca solo el color).
// Las barras de los extremos arrancan en el corte del eje: si empezaran en 0, las causas (cientos de euros frente a
// decenas de miles) no se verían. SVG a mano, en horizontal para que quepa en el móvil.
const ROW = 40, PAD = { t: 8, b: 26 }

export default function CostBridge({ budget, actual, partition, id = 'cascada' }) {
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
  const { steps, check } = bridgeSteps(budget, partition, actual)
  const narrow = width < 560
  const L = narrow ? 104 : 170, VAL = narrow ? 86 : 110
  const W = width, H = PAD.t + steps.length * ROW + PAD.b
  // el eje: del corte (por debajo del menor acumulado) al mayor, con aire para los textos
  const ends = steps.flatMap((s) => (s.kind === 'total' ? [s.to] : [s.from, s.to]))
  const min = Math.min(...ends), max = Math.max(...ends)
  const span = Math.max(max - min, 1)
  const step = niceCeil(span / 2)
  const lo = Math.max(0, Math.floor((min - span * 0.6) / step) * step)
  const hi = max + span * 0.05
  const X = (v) => L + ((v - lo) / (hi - lo)) * (W - L - VAL)
  const fmt = (v) => money(v, language)
  const signed = (v) => (v > 0 ? `+${fmt(v)}` : v < 0 ? `−${fmt(-v)}` : fmt(0))
  const label = (s) => t(`cost.bva.step_${s.key}`)
  const summary = t('cost.bva.chartSummary').replace('{b}', fmt(budget)).replace('{a}', fmt(actual))
    + ' ' + steps.filter((s) => s.kind !== 'total').map((s) => `${label(s)}: ${signed(s.value)}`).join(' · ')

  return (
    <div className="cascada-grafico" ref={box}>
      <svg viewBox={`0 0 ${W} ${H}`} width={W} height={H} role="img" aria-labelledby={`${id}-desc`}>
        <desc id={`${id}-desc`}>{summary}</desc>
        {steps.map((s, i) => {
          const y = PAD.t + i * ROW
          const a = s.kind === 'total' ? lo : Math.min(s.from, s.to), b = s.kind === 'total' ? s.to : Math.max(s.from, s.to)
          const x1 = X(a), w = Math.max(X(b) - x1, s.kind === 'zero' ? 2 : 1)
          const next = steps[i + 1]
          return (
            <g key={s.key} className={`paso-cascada ${s.kind === 'total' ? 'total' : s.kind}`}>
              <text className="etiqueta" x={L - 8} y={y + ROW / 2 + 4} textAnchor="end">{label(s)}</text>
              <rect x={x1} y={y + 8} width={w} height={ROW - 16} rx={3} />
              <text className="valor" x={x1 + w + 6} y={y + ROW / 2 + 4}>
                {s.kind === 'total' ? fmt(s.value) : s.kind === 'zero' ? `${fmt(0)} ·  ${t('cost.bva.noEffect')}` : signed(s.value)}
              </text>
              {next && <line className="conector" x1={X(s.to)} x2={X(s.to)} y1={y + ROW - 8} y2={y + ROW + 8} />}
            </g>)
        })}
        <text className="corte" x={L} y={H - 8}>{t('cost.bva.axisCut').replace('{v}', fmt(lo))}</text>
      </svg>
      <ul className="leyenda-costes">
        <li><span className="muestra total-cascada" />{t('cost.bva.legendTotal')}</li>
        <li><span className="muestra favorable" />{t('cost.bva.legendUp')}</li>
        <li><span className="muestra desfavorable" />{t('cost.bva.legendDown')}</li>
      </ul>
      {check !== 0 && <p className="aviso-suave">{t('cost.bva.chartOff').replace('{d}', fmt(check))}</p>}
    </div>
  )
}
