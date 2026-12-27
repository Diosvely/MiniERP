import { useState } from 'react'
import { useI18n } from '../i18n'
import { money, shortDate } from '../format'
import { companyPath } from '../router'
import { canWriteIn, useRpc } from '../retailKit'
import { qty } from '../daily'
import { READINGS, bars, tightest } from '../capacity'
import { Broken } from './Today'
import Link from './Link'
import Loading from './Loading'

// v1.0.0 · «¿LLEGO CON LA GENTE QUE TENGO?» (ADR 0111): las horas que pide lo que falta del plan frente a las que tiene la
// plantilla, con la norma y con el ritmo real. Debajo, las cuatro salidas con lo que cuesta cada una. Todo lo calcula SQL
// (erp.capacity_balance y erp.capacity_options, 0139). Enseña las dos lecturas y no elige. No crea asientos.
const labelOf = (x, language) => (language === 'en' && x.label_en) || x.label
const signed = (v, language) => `${Number(v) > 0 ? '+' : Number(v) < 0 ? '−' : ''}${money(Math.abs(v), language)} €`

export default function Capacity({ company, readOnly, date }) {
  const { t, language } = useI18n()
  const [open, setOpen] = useState(false)
  const { data, error, loaded } = useRpc('capacity_balance', { p_company: company.id, p_date: date }, [company.id, date])
  if (!loaded) return null
  if (error === 'dbMissing') return <section className="tarjeta ancho"><h2>{t('cap.title')}</h2><p>{t('cap.dbMissing')}</p></section>
  if (error) return <Broken title={t('cap.title')} error={error} company={company} />
  if (!data.ready) return ['people', 'norms'].includes(data.missing) && (
    <section className="tarjeta ancho">
      <h2>{t('cap.title')}</h2>
      <p className="etiqueta-gestion">{t('cap.mark')}</p>
      {(data.need ?? []).map((x) => <p key={x.post}><strong>{t('cap.needHotel').replace('{h}', qty(x.hours, language)).replace('{n}', qty(x.units, language)).replace('{p}', labelOf(x, language))}</strong>{x.real_hours != null && ` ${t('cap.needReal').replace('{r}', qty(x.real_hours, language))}`}</p>)}
      <p>{t(`cap.missing.${data.missing}`)} <Link to={companyPath(company.id, data.missing === 'people' ? 'workforce' : 'norms')}>{t(`cap.go.${data.missing}`)}</Link>{data.engine === 'hotel' && data.missing === 'people' && <> · <Link to={companyPath(company.id, 'seasonal')}>{t('cap.go.seasonal')}</Link></>}</p>
    </section>)
  const h = (v) => qty(v, language), x = data.total, unit = t(`cap.unit.${data.unit}`), short = READINGS.some((k) => Number(x[k]?.missing) > 0)
  return (
    <section className="tarjeta ancho capacidad" id="capacidad">
      <h2>{t('cap.title')}</h2>
      <p className="etiqueta-gestion">{t('cap.mark')}</p>
      <p>{t(data.days_left > 0 ? 'cap.left' : 'cap.noDays').replace('{n}', h(x.left)).replace('{u}', unit).replace('{d}', data.days_left)} {t(x.people === x.total ? 'cap.allPeople' : 'cap.somePeople').replace('{a}', x.people).replace('{b}', x.total)}</p>
      {data.forecast && <p className="ayuda">{t('cap.forecast').replace('{n}', h(data.forecast.nights)).replace('{d}', shortDate(data.forecast.cut))}</p>}
      {data.pool != null && <p className="ayuda">{t(data.pool === 1 ? 'cap.pool1' : 'cap.pool').replace('{n}', data.pool)}</p>}
      {data.absent.map((a) => (
        <p key={`${a.name}-${a.from}`} className="aviso-suave">{t(`cap.absent.${a.reason}`).replace('{n}', a.name).replace('{a}', shortDate(a.from)).replace('{b}', shortDate(a.to))} {t('cap.absentDays').replace('{d}', a.days)}</p>))}
      <Load post={data.posts.length > 1 ? tightest(data.posts) : null} total={x} />
      {data.posts.length > 1 && <Posts posts={data.posts} />}
      <p className="ayuda">{t(x.real ? 'cap.twoReadings' : 'cap.noReal')}</p>
      {short
        ? <button type="button" className="boton-corto no-imprimir" aria-expanded={open} aria-controls="salidas" onClick={() => setOpen(!open)}>{t(open ? 'cap.hideOptions' : 'cap.showOptions')}</button>
        : <p><strong>{t('cap.enough')}</strong></p>}
      {open && short && <Options company={company} date={date} unit={data.unit} />}
      {canWriteIn(company, readOnly) && <p className="ayuda no-imprimir"><Link to={companyPath(company.id, 'workforce')}>{t('cap.go.people')}</Link> · <Link to={companyPath(company.id, 'norms')}>{t('cap.go.norms')}</Link></p>}
    </section>
  )
}

// La carga de cada lectura frente a la capacidad: lo que se cubre, lo que falta y la raya de lo que hay. Con varios puestos se
// dibuja el que va más justo: sumarlos taparía lo que le falta a uno con lo que le sobra a otro
function Load({ post, total: all }) {
  const { t, language } = useI18n()
  const total = post ?? all, b = bars(total), h = (v) => `${qty(v, language)} h`
  return (
    <div className="capacidad-lecturas">
      <p className="capacidad-hay">{post ? t('cap.haveIn').replace('{p}', labelOf(post, language)) : t('cap.have')} <strong>{h(total.capacity)}</strong></p>
      {b.readings.map((r) => {
        const text = r.missing > 0 ? t('cap.short').replace('{h}', h(r.missing)) : t('cap.reaches')
        return (
          <div key={r.key} className="capacidad-lectura">
            <div className="capacidad-linea"><span>{t(`cap.reading.${r.key}`)}: {t('cap.need').replace('{h}', h(r.hours))}</span> <strong className={r.missing > 0 ? 'mal' : ''}>{text}</strong></div>
            <div className="capacidad-barra" role="img" aria-label={`${t(`cap.reading.${r.key}`)}: ${t('cap.need').replace('{h}', h(r.hours))} ${t('cap.have')} ${h(total.capacity)}. ${text}`}>
              <span className="cubierto" style={{ width: `${r.covered}%` }} /><span className="falta" style={{ left: `${r.covered}%`, width: `${r.gap}%` }} /><span className="tope" style={{ left: `${b.capacity}%` }} />
            </div>
          </div>)
      })}
      <p className="capacidad-leyenda ayuda"><span className="clave cubierto" /> {t('cap.legend.covered')} <span className="clave falta" /> {t('cap.legend.gap')} <span className="clave tope" /> {t('cap.legend.have')}</p>
    </div>
  )
}

function Posts({ posts }) {
  const { t, language } = useI18n()
  const h = (v) => (v == null ? '—' : qty(v, language))
  return (
    <div className="tabla-ancha">
      <table className="tabla capacidad-puestos">
        <thead><tr><th>{t('cap.col.post')}</th><th className="num no-movil">{t('cap.col.people')}</th><th className="num">{t('cap.col.have')}</th><th className="num">{t('cap.col.missingNorm')}</th><th className="num">{t('cap.col.missingReal')}</th></tr></thead>
        <tbody>{posts.map((p) => (
          <tr key={p.post}><th scope="row">{labelOf(p, language)}</th><td className="num no-movil">{p.people === p.total ? p.total : t('cap.of').replace('{a}', p.people).replace('{b}', p.total)}</td><td className="num">{h(p.capacity)}</td>
            {READINGS.map((k) => <td key={k} className={`num ${Number(p[k]?.missing) > 0 ? 'mal' : ''}`}>{h(p[k]?.missing)}</td>)}</tr>))}</tbody>
      </table>
      <p className="ayuda">{t('cap.postsHelp')}</p>
    </div>
  )
}

// LAS CUATRO SALIDAS, cada una con sus dos lecturas y su aviso legal
function Options({ company, date, unit }) {
  const { t, language } = useI18n()
  const { data, error, loaded } = useRpc('capacity_options', { p_company: company.id, p_date: date }, [company.id, date])
  if (!loaded) return <Loading />
  if (error) return <Broken title={t('cap.optionsTitle')} error={error} company={company} />
  const eur = (v) => `${money(v, language)} €`, h = (v) => `${qty(v, language)} h`, n = (v) => (unit === 'box' ? `${qty(v, language)} ${t('cap.unit.box')}` : unit === 'night' ? `${qty(v, language)} ${t('cap.rooms')}` : h(v))
  const keys = READINGS.filter((k) => data.readings[k]), of = (id) => keys.map((k) => data.readings[k].options[id])
  const row = (id, key, fn, cls) => <tr key={key} className={cls ?? ''}><th scope="row">{t(`cap.row.${key}`)}</th>{of(id).map((o, i) => <td key={keys[i]} className="num">{fn(o) ?? '—'}</td>)}</tr>
  const table = (id, rows) => (
    <table className="tabla salida-tabla">
      <thead><tr><th>{t('cap.col.what')}</th>{keys.map((k) => <th key={k} className="num">{t(`cap.reading.${k}`)}</th>)}</tr></thead>
      <tbody>{rows}</tbody>
    </table>)
  const result = (id) => row(id, 'result', (o) => o.result != null && <span className={Number(o.result) < 0 ? 'mal' : 'bien'}>{signed(o.result, language)}</span>, 'total')
  const left = (id) => of(id).some((o) => Number(o.lost?.units) > 0) && row(id, 'stillLost', (o) => o.lost && n(o.lost.units))
  const A = of('A'), B = of('B'), callUp = B.find((o) => o.kind === 'call_up'), best = keys.map((k) => [k, data.readings[k].best]).filter(([, b]) => b), p = data.params, m = data.mistake, b = data.bonus.to_date
  const tight = [...new Map(A.flatMap((o) => o.people).filter((x) => x.warning).map((x) => [x.name, x])).values()]
  return (
    <div id="salidas" className="salidas">
      <h3>{t('cap.optionsTitle')}</h3>
      <p className="ayuda">{t('cap.optionsHelp')}</p>
      {best.map(([k, id]) => <p key={k} className="salida-mejor"><strong>{t('cap.best').replace('{r}', t(`cap.reading.${k}`)).replace('{o}', t(`cap.option.${id === 'B' ? 'call_up' : id}`))}</strong>{id === 'B' && ` ${t('cap.bestLess').replace('{m}', eur(data.readings[k].options.B.less_than_overtime))}`}</p>)}
      <div className="salidas-fichas">
        <Option id="A" law={t('cap.law.A').replace('{cap}', qty(p.overtime_cap, language)).replace('{rest}', qty(p.rest_hours, language))}>
          {table('A', [row('A', 'overtime', (o) => h(o.hours)), row('A', 'cost', (o) => eur(o.cost)), row('A', 'saved', (o) => eur(o.saved)), left('A'), result('A')])}
          <People options={A} keys={keys} />
          {A.map((o, i) => !o.fits && <p key={keys[i]} className="aviso">{t('cap.notFits').replace('{r}', t(`cap.reading.${keys[i]}`)).replace('{a}', h(o.covered)).replace('{b}', h(o.hours))}</p>)}
          {tight.map((x) => <p key={x.name} className="aviso-suave">{t(`cap.warn.${x.warning}`).replace('{n}', x.name).replace('{a}', h(x.after)).replace('{cap}', qty(p.overtime_cap, language))}</p>)}
        </Option>
        {callUp ? <CallUp options={B} table={table} row={row} result={result} left={left} company={company} date={date} />
        : <Option id="B" law={t('cap.law.B')}>
          {B.some((o) => o.possible) ? <>
            {table('B', [row('B', 'productive', (o) => o.possible && h(o.productive_hours)), row('B', 'pay', (o) => o.possible && eur(o.pay)), row('B', 'severance', (o) => o.possible && eur(o.severance)), row('B', 'moreOvertime', (o) => o.possible && h(o.overtime.hours)),
              row('B', 'cost', (o) => o.possible && eur(o.cost)), row('B', 'saved', (o) => o.possible && eur(o.saved)), left('B'), result('B')])}
            <p className="ayuda">{t('cap.tempText').replace('{d}', B.find((o) => o.possible).days).replace('{p}', labelOf({ label: B.find((o) => o.possible).post, label_en: B.find((o) => o.possible).post_en }, language)).replace('{f}', p.training_days)}</p>
          </> : <p>{t(`cap.noTemp.${B[0].why}`)}</p>}
        </Option>}
        <Option id="C" law={t('cap.law.C')}>
          {table('C', [row('C', 'lost', (o) => n(o.lost.units)), row('C', 'margin', (o) => eur(o.lost.amount))])}
          <p className="ayuda">{t(`cap.lostText.${unit}`)} {of('C')[0].lost.items.map((i) => t('cap.lostItem').replace('{n}', n(i.units)).replace('{l}', labelOf(i, language)).replace('{m}', eur(i.margin))).join(' ')}</p>
        </Option>
        {unit === 'box' && <Option id="D" law={t('cap.law.D')}>
          <p>{t('cap.bonusText')}</p>
          {Number(data.bonus.per_unit) > 0 && b ? <dl className="hoy-datos">{[['over', n(b.over)], ['perUnit', eur(b.per_unit)], ['bonus', eur(b.amount)], ['withSs', eur(b.with_ss)]].map(([k, v]) => <div key={k}><dt>{t(`cap.row.${k}`)}</dt><dd>{v}</dd></div>)}</dl> : <p className="ayuda">{t('cap.noBonus')}</p>}
        </Option>}
      </div>
      {m && <div className="aviso-suave salidas-error"><strong>{t('cap.mistakeTitle')}</strong>
        <p>{t('cap.mistakeShort').replace('{a}', h(m.low_hours)).replace('{b}', h(m.high_hours)).replace('{n}', n(m.short.units)).replace('{m}', eur(m.short.amount))} {t('cap.mistakeOver').replace('{a}', h(m.high_hours)).replace('{b}', h(m.low_hours)).replace('{m}', eur(m.over.amount))}</p></div>}
      <p className="ayuda">{t('cap.params').replace('{o}', qty(p.overtime_pct, language)).replace('{s}', p.ss_pct == null ? t('cap.ssRates') : `${qty(p.ss_pct, language)} %`)} {t('cap.pending')}</p>
    </div>
  )
}

// v1.10.0 · B, en un puesto con fijos discontinuos: llamar a quien toca de la bolsa, por antigüedad (ADR 0121)
function CallUp({ options, table, row, result, left, company, date }) {
  const { t, language } = useI18n()
  const eur = (v) => `${money(v, language)} €`, h = (v) => `${qty(v, language)} h`, some = options.find((o) => o.possible)
  if (!some) return <Option id="call_up" law={t('cap.law.call_up')}><p>{t(`cap.noCall.${options[0].why}`)}</p></Option>
  const most = options.reduce((a, o) => ((o.number ?? 0) > (a.number ?? 0) ? o : a))
  return (
    <Option id="call_up" law={t('cap.law.call_up')}>
      {table('B', [row('B', 'called', (o) => o.possible && o.number), row('B', 'productive', (o) => o.possible && h(o.productive_hours)), row('B', 'monthPay', (o) => o.possible && eur(o.gross)), row('B', 'pay', (o) => o.possible && eur(o.pay)),
        options.some((o) => Number(o.overtime?.hours) > 0) && row('B', 'moreOvertime', (o) => o.possible && h(o.overtime.hours)), row('B', 'cost', (o) => o.possible && eur(o.cost)), row('B', 'saved', (o) => o.possible && eur(o.saved)), left('B'), result('B')])}
      <p>{t('cap.callTurn').replace('{l}', most.people.map((x) => x.name).join(', '))}</p>
      <p className="no-imprimir"><Link to={companyPath(company.id, `seasonal/${date}`)}>{t('cap.goCall')}</Link></p>
    </Option>
  )
}

function Option({ id, law, children }) {
  const { t } = useI18n()
  return <article className="salida"><h4>{t(`cap.option.${id}`)}</h4>{children}<p className="salida-ley">{law}</p></article>
}

// Quién haría las horas extra, y cuántas llevaría en el año
function People({ options, keys }) {
  const { t, language } = useI18n()
  const names = [...new Set(options.flatMap((o) => o.people.map((x) => x.name)))]
  if (!names.length) return null
  const cell = (o, name) => { const x = o.people.find((y) => y.name === name); return x ? t('cap.each').replace('{a}', qty(x.hours, language)).replace('{b}', qty(x.after, language)) : '—' }
  return (
    <details className="salida-personas"><summary>{t('cap.who')}</summary>
      <table className="tabla salida-tabla">
        <thead><tr><th>{t('cap.col.person')}</th>{keys.map((k) => <th key={k} className="num">{t(`cap.reading.${k}`)}</th>)}</tr></thead>
        <tbody>{names.map((name) => <tr key={name}><th scope="row">{name}</th>{options.map((o, i) => <td key={keys[i]} className="num">{cell(o, name)}</td>)}</tr>)}</tbody>
      </table>
    </details>
  )
}
