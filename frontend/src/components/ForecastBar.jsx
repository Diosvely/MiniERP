import { useEffect, useRef, useState } from 'react'
import { useI18n } from '../i18n'
import { money } from '../format'
import { KINDS, barScale, stackSegments } from '../forecast'

// v0.86.0 · EL RESULTADO PREVISTO FRENTE AL PRESUPUESTO (ADR 0097). Dos barras horizontales sobre el mismo eje en euros:
// arriba la previsión, apilada en lo real (azul), lo comprometido (verde) y lo estimado (ámbar con rayas); debajo, el
// presupuesto del mes (gris). Cada tramo lleva su texto si cabe y su título al pasar por encima; la leyenda dice qué es
// cada color con palabras. Un tramo negativo (lo comprometido del resultado puede serlo: queda nómina por pagar y
// ventas por facturar) se dibuja hacia atrás con borde discontinuo. SVG a mano (sin librerías).
const PAD = { t: 8, r: 18, b: 30, l: 104 }

export default function ForecastBar({ result, id = 'barra-prevision' }) {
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
  const pad = { ...PAD, l: narrow ? 86 : PAD.l }
  const W = width, rowH = narrow ? 34 : 40, H = pad.t + rowH * 2 + 20 + pad.b
  const segs = stackSegments(result)
  const budget = result.budget == null ? null : Number(result.budget)
  const { lo, hi, ticks } = barScale(segs, budget ?? 0)
  const X = (v) => pad.l + ((v - lo) / (hi - lo)) * (W - pad.l - pad.r)
  const fmt = (v) => money(v, language)
  const short = (v) => (Math.abs(v) >= 1000 ? `${Math.round(v / 1000)}k` : String(Math.round(v)))
  const y1 = pad.t, y2 = pad.t + rowH + 20
  const total = Number(result.total)
  const summary = `${t('pron.bar.forecast')}: ${fmt(total)} € (${KINDS.map((k, i) => `${t(`pron.kind.${k}`)} ${fmt(segs[i].value)}`).join(', ')}) · ${t('pron.bar.budget')}: ${budget == null ? '—' : `${fmt(budget)} €`}`

  return (
    <div className="barra-prevision" ref={box}>
      <svg viewBox={`0 0 ${W} ${H}`} width={W} height={H} role="img" aria-labelledby={`${id}-desc`}>
        <desc id={`${id}-desc`}>{summary}</desc>
        <defs>
          <pattern id={`${id}-rayas`} width="6" height="6" patternUnits="userSpaceOnUse" patternTransform="rotate(45)">
            <rect width="6" height="6" className="fondo-estimado" />
            <line x1="0" y1="0" x2="0" y2="6" className="raya-estimado" strokeWidth="2.5" />
          </pattern>
        </defs>
        {ticks.map((v) => (
          <g key={v} className="pauta">
            <line x1={X(v)} x2={X(v)} y1={pad.t - 4} y2={H - pad.b + 4} className={v === 0 ? 'cero' : ''} />
            <text x={X(v)} y={H - pad.b + 18} textAnchor="middle">{short(v)}</text>
          </g>))}
        <text className="etiqueta-barra" x={pad.l - 10} y={y1 + rowH / 2 + 4} textAnchor="end">{t('pron.bar.forecast')}</text>
        {segs.map((s) => {
          const a = X(Math.min(s.from, s.to)), b = X(Math.max(s.from, s.to)), w = Math.max(b - a, 0)
          if (s.value === 0) return null
          return (
            <g key={s.kind} className={`tramo-prevision ${s.kind}${s.value < 0 ? ' negativo' : ''}`}>
              <title>{`${t(`pron.kind.${s.kind}`)}: ${fmt(s.value)} €`}</title>
              <rect x={a} y={y1} width={w} height={rowH} rx={3} fill={s.kind === 'estimated' ? `url(#${id}-rayas)` : undefined} />
              {w > (narrow ? 44 : 64) && (
                <text x={a + w / 2} y={y1 + rowH / 2 + 4} textAnchor="middle">{narrow ? short(s.value) : `${t(`pron.kindShort.${s.kind}`)} ${short(s.value)}`}</text>)}
            </g>)
        })}
        <line className="fin-prevision" x1={X(total)} x2={X(total)} y1={y1 - 3} y2={y1 + rowH + 3} />
        <text className="total-prevision" x={X(total) + 6} y={y1 + rowH / 2 + 4} textAnchor="start">{fmt(total)}</text>
        <text className="etiqueta-barra" x={pad.l - 10} y={y2 + rowH / 2 + 4} textAnchor="end">{t('pron.bar.budget')}</text>
        {budget != null && (
          <g className="tramo-presupuesto">
            <title>{`${t('pron.bar.budget')}: ${fmt(budget)} €`}</title>
            <rect x={X(Math.min(0, budget))} y={y2} width={Math.abs(X(budget) - X(0))} height={rowH} rx={3} />
            <text x={X(budget) - 6} y={y2 + rowH / 2 + 4} textAnchor="end">{fmt(budget)}</text>
          </g>)}
        {budget != null && <line className="guia-presupuesto" x1={X(budget)} x2={X(budget)} y1={y1 - 3} y2={y2 + rowH} />}
      </svg>
      <ul className="leyenda-costes">
        {KINDS.map((k) => <li key={k}><span className={`muestra ${k}`} />{t(`pron.kind.${k}`)}</li>)}
        <li><span className="muestra presupuesto" />{t('pron.bar.budget')}</li>
      </ul>
    </div>
  )
}
