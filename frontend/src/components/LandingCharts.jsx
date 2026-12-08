import { useEffect, useRef, useState } from 'react'
import { CircleAlert, CircleCheck } from 'lucide-react'
import { useI18n } from '../i18n'
import { CHARTS, SAMPLE, euros, monthsBelow, total, waterfallBars } from '../landing'

// v0.66.1 · «Lo que vas a ver»: 4 gráficos (v0.67.0: uno cada vez, en pestañas) de MUESTRA (datos ficticios) en SVG, como el resto de la web.
// - Importes en euros con el formato del idioma; el dato exacto sale al pasar el ratón O al llegar con el tabulador,
//   y cada marca lleva su texto para los lectores de pantalla.
// - Se animan una vez al entrar en pantalla; sin animación si el sistema pide «reducir movimiento» (lo resuelve el CSS).
export default function LandingCharts() {
  const { t, language } = useI18n()
  const box = useRef(null)
  const [seen, setSeen] = useState(false)
  useEffect(() => {
    const el = box.current
    if (!el || typeof IntersectionObserver === 'undefined') return setSeen(true)
    const io = new IntersectionObserver(([e]) => { if (e.isIntersecting) { setSeen(true); io.disconnect() } }, { threshold: 0.15 })
    io.observe(el)
    return () => io.disconnect()
  }, [])
  const DRAW = { balance: BalanceChart, waterfall: WaterfallChart, forecast: ForecastChart, checks: ChecksTile }
  const money = (v) => euros(v, language)
  // v0.67.0 · Un gráfico cada vez, con pestañas (patrón de pestañas accesible: flechas izquierda y derecha)
  const [active, setActive] = useState(CHARTS[0])
  const tabs = useRef({})
  const move = (e) => {
    const step = e.key === 'ArrowRight' ? 1 : e.key === 'ArrowLeft' ? -1 : 0
    if (!step) return
    const next = CHARTS[(CHARTS.indexOf(active) + step + CHARTS.length) % CHARTS.length]
    setActive(next); tabs.current[next]?.focus()
  }
  const Chart = DRAW[active]
  return (
    <div ref={box} className={seen ? 'portada-graficos visto' : 'portada-graficos'}>
      <div className="graficos-pestanas" role="tablist" aria-label={t('landingSeeTitle')} onKeyDown={move}>
        {CHARTS.map((k) => (
          <button key={k} type="button" role="tab" id={`grafico-tab-${k}`} aria-selected={active === k}
                  aria-controls="grafico-panel" tabIndex={active === k ? 0 : -1} ref={(el) => { tabs.current[k] = el }}
                  className={active === k ? 'activa' : ''} onClick={() => setActive(k)}>
            {t(`landingChart.${k}.title`)}
          </button>
        ))}
      </div>
      <section id="grafico-panel" role="tabpanel" aria-labelledby={`grafico-tab-${active}`} className="portada-grafico" key={active}>
        <header>
          <h3>{t(`landingChart.${active}.title`)}</h3>
          <p>{t(`landingChart.${active}.text`)}</p>
        </header>
        <Chart t={t} money={money} language={language} />
        <small>{t('landingSample')}</small>
      </section>
    </div>
  )
}

// Globo con el dato: lo abre el ratón o el foco del teclado sobre una marca del gráfico
function useTip() {
  const wrap = useRef(null)
  const [tip, setTip] = useState(null)
  const show = (text) => (e) => {
    const w = wrap.current?.getBoundingClientRect(), r = e.currentTarget.getBoundingClientRect()
    if (!w) return
    setTip({ text, x: r.left + r.width / 2 - w.left, y: r.top - w.top })
  }
  const mark = (text) => ({ tabIndex: 0, role: 'img', 'aria-label': text, onMouseEnter: show(text), onFocus: show(text),
    onMouseLeave: () => setTip(null), onBlur: () => setTip(null) })
  const bubble = tip && <div className="grafico-tip" role="presentation" style={{ left: tip.x, top: tip.y }}>{tip.text}</div>
  return { wrap, mark, bubble }
}

// Dos barras horizontales al 100 %: Activo y PN + pasivo (la ecuación contable). La leyenda destaca una masa.
function BalanceChart({ t, money }) {
  const { wrap, mark, bubble } = useTip()
  const [focus, setFocus] = useState(null)
  const { assets, funding } = SAMPLE.balance
  const sum = total(assets)
  const W = 520, bh = 38
  const name = (k) => t(`landingChart.balance.parts.${k}`)
  const pct = (v) => Math.round((v / sum) * 100)
  const row = (parts, y, label) => {
    let x = 0
    return (
      <g>
        <text className="eje" x="0" y={y - 8}>{label}</text>
        {parts.map(([k, v], i) => {
          const w = (v / sum) * W
          const g = (
            <g key={k} className={`masa masa-${k}${focus && focus !== k ? ' apagada' : ''}`} style={{ '--i': i }}
               {...mark(`${name(k)}: ${money(v)} (${pct(v)} %)`)}>
              <rect x={x + 1} y={y} width={w - 2} height={bh} rx="4" />
              {w > 60 && <text className="dentro" x={x + 10} y={y + bh / 2 + 5}>{pct(v)} %</text>}
            </g>
          )
          x += w
          return g
        })}
      </g>
    )
  }
  return (
    <div className="grafico-cuerpo" ref={wrap}>
      <svg viewBox={`0 0 ${W} 145`} className="mini-grafico">
        {row(assets, 22, t('landingChart.balance.assets'))}
        {row(funding, 100, t('landingChart.balance.funding'))}
      </svg>
      {bubble}
      <p className="grafico-total">{t('landingChart.balance.equation').replace('{v}', money(sum))}</p>
      <ul className="leyenda-masas">
        {[...assets, ...funding].map(([k, v]) => (
          <li key={k}>
            <button type="button" aria-pressed={focus === k} onClick={() => setFocus(focus === k ? null : k)}>
              <i className={`clave masa-${k}`} aria-hidden="true" /> <span>{name(k)}</span> <b>{money(v)}</b>
            </button>
          </li>
        ))}
      </ul>
    </div>
  )
}

// Cascada: ventas, gastos que bajan, EBITDA (subtotal), amortización y resultado de explotación (subtotal).
function WaterfallChart({ t, money, language }) {
  const { wrap, mark, bubble } = useTip()
  const bars = waterfallBars()
  const W = 520, H = 170, top = 22, base = top + H
  const max = bars[0].to
  const y = (v) => top + H - (v / max) * H
  const slot = W / bars.length, bw = slot * 0.6
  const k1000 = (v) => (v / 1000).toLocaleString(language === 'en' ? 'en-GB' : 'es-ES')
  return (
    <div className="grafico-cuerpo" ref={wrap}>
      <svg viewBox={`0 0 ${W} 232`} className="mini-grafico cascada">
        <line className="cero" x1="0" x2={W} y1={base} y2={base} />
        {bars.map((b, i) => {
          const hi = Math.max(b.from, b.to), lo = Math.min(b.from, b.to)
          const x = i * slot + (slot - bw) / 2
          const v = b.to - b.from
          const label = t(`landingChart.waterfall.steps.${b.k}`)
          const words = label.split(' ')
          const join = bars[i - 1] && bars[i - 1].to
          return (
            <g key={b.k} className={`tramo ${b.kind}`} style={{ '--i': i }} {...mark(`${label}: ${money(v)}`)}>
              {i > 0 && b.kind !== 'subtotal' && <line className="conector" x1={x - (slot - bw)} x2={x} y1={y(join)} y2={y(join)} />}
              <rect x={x} y={y(hi)} width={bw} height={Math.max(y(lo) - y(hi), 2)} rx="3" />
              <text className="valor" x={x + bw / 2} y={y(hi) - 6} textAnchor="middle">{v < 0 ? `−${k1000(-v)}` : k1000(v)}</text>
              <text className={b.kind === 'subtotal' ? 'etiqueta fuerte' : 'etiqueta'} x={x + bw / 2} y={base + 18} textAnchor="middle">
                {words.map((w, j) => <tspan key={j} x={x + bw / 2} dy={j ? 13 : 0}>{w}</tspan>)}
              </text>
            </g>
          )
        })}
      </svg>
      {bubble}
      <p className="grafico-nota">{t('landingChartUnits')}</p>
    </div>
  )
}

// Saldo de cada mes: real (continua) hasta hoy, previsto (discontinua) después, el mínimo y la marca de «hoy».
function ForecastChart({ t, money, language }) {
  const { wrap, mark, bubble } = useTip()
  const { firstMonth, today, balances, minimum } = SAMPLE.forecast
  const W = 520, H = 150, top = 26, left = 40, right = 10, max = 60000
  const x = (i) => left + (i / (balances.length - 1)) * (W - left - right)
  const y = (v) => top + H - (v / max) * H
  const month = (i) => new Date(2026, firstMonth + i, 1)
    .toLocaleString(language === 'en' ? 'en-GB' : 'es-ES', { month: 'short' }).replace('.', '')
  const path = (from, to) => balances.slice(from, to + 1)
    .map((v, j) => `${j ? 'L' : 'M'}${x(from + j).toFixed(1)},${y(v).toFixed(1)}`).join(' ')
  const area = `${path(0, today)} L${x(today)},${y(0)} L${x(0)},${y(0)} Z`
  return (
    <div className="grafico-cuerpo" ref={wrap}>
      <p className="grafico-total">{t('landingChart.forecast.now')}: <b>{money(balances[today])}</b></p>
      <svg viewBox={`0 0 ${W} 200`} className="mini-grafico">
        {[0, 20000, 40000, 60000].map((v) => (
          <g key={v}>
            <line className="rejilla" x1={left} x2={W - right} y1={y(v)} y2={y(v)} />
            <text className="etiqueta" x={left - 6} y={y(v) + 4} textAnchor="end">{v ? `${v / 1000}k` : '0'}</text>
          </g>
        ))}
        <rect className="futuro" x={x(today)} y={top} width={W - right - x(today)} height={H} />
        <path className="area" d={area} />
        <line className="minimo" x1={left} x2={W - right} y1={y(minimum)} y2={y(minimum)} />
        <line className="hoy" x1={x(today)} x2={x(today)} y1={top - 8} y2={top + H} />
        <text className="etiqueta fuerte" x={x(today)} y={top - 12} textAnchor="middle">{t('landingChart.forecast.today')}</text>
        <path className="linea" d={path(0, today)} pathLength="1" />
        <path className="linea prevista" d={path(today, balances.length - 1)} />
        {balances.map((v, i) => (
          <g key={i} {...mark(`${month(i)}: ${money(v)}`)}>
            <circle className={i > today && v < minimum ? 'punto bajo' : i > today ? 'punto previsto' : 'punto'}
                    cx={x(i)} cy={y(v)} r={i > today && v < minimum ? 5 : 3.5} />
            <text className="etiqueta" x={x(i)} y={top + H + 18} textAnchor="middle">{month(i)}</text>
          </g>
        ))}
      </svg>
      {bubble}
      <p className="leyenda-mini">
        <span><i className="clave linea" aria-hidden="true" /> {t('landingChart.forecast.real')}</span>
        <span><i className="clave prevista" aria-hidden="true" /> {t('landingChart.forecast.planned')}</span>
        <span><i className="clave minimo" aria-hidden="true" /> {t('landingChart.forecast.minimum')} ({money(minimum)})</span>
      </p>
      <p className="aviso-mini"><CircleAlert size={15} aria-hidden="true" /> {t('landingChart.forecast.below').replace('{n}', monthsBelow())}</p>
    </div>
  )
}

// No es un gráfico: el anillo con las superadas y las comprobaciones con icono y texto (el color nunca va solo).
function ChecksTile({ t }) {
  const { total: n, ok, items } = SAMPLE.checks
  const r = 52, c = 2 * Math.PI * r
  const passed = t('landingChart.checks.passed').replace('{ok}', ok).replace('{n}', n)
  return (
    <div className="mini-checks">
      <svg viewBox="0 0 130 130" role="img" aria-label={passed}>
        <circle className="anillo-fondo" cx="65" cy="65" r={r} />
        <circle className="anillo" cx="65" cy="65" r={r} strokeDasharray={`${(ok / n) * c} ${c}`} transform="rotate(-90 65 65)" />
        <text x="65" y="72" textAnchor="middle" className="anillo-cifra">{ok}/{n}</text>
      </svg>
      <div>
        <p className="grafico-total">{passed}</p>
        <ul>
          {items.map((k, i) => {
            const warn = i === items.length - 1
            return (
              <li key={k} className={warn ? 'aviso-mini' : 'ok-mini'}>
                {warn ? <CircleAlert size={16} aria-hidden="true" /> : <CircleCheck size={16} aria-hidden="true" />}
                <span>{t(`landingChart.checks.items.${k}`)}</span>
              </li>
            )
          })}
        </ul>
      </div>
    </div>
  )
}
