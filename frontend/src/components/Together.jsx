import { Suspense, lazy, useEffect, useState } from 'react'
import { Box, Landmark, Scale, TrendingUp } from 'lucide-react'
import { ICON } from '../icons'
import { supabase } from '../supabase'
import { useAiTopic } from '../aiContext'
import { useI18n } from '../i18n'
import { workYear } from '../workDate'
import { companyPath } from '../router'
import { fill } from '../balance3d'
import { buildTable, figuresOf, isEmpty } from '../together'
import { loadTogether } from '../togetherData'
import { useAmounts } from '../report3d'
import { downloadXlsx, fileName } from '../exportXlsx'
import { simTitle } from '../reportPeriod'
import ErrorBox from './ErrorBox'
import Link from './Link'
import ReportActions from './ReportActions'
import SimulationToggle, { SimulationBanner } from './SimulationToggle'

const Together3D = lazy(() => import('./Together3D'))   // la maqueta pesa: solo se descarga al pulsar «Ver en 3D»

// v1.4.0 · LOS TRES INFORMES (ADR 0115): qué pregunta contesta cada uno y las dos cifras que comparten, el dinero y el resultado.
//   Ruta: #/…/together/<año>/3d[/sim]: abre la maqueta (el botón «Ver los tres juntos» de los otros informes)
export default function Together({ company, params = [] }) {
  const { t } = useI18n()
  const [years, setYears] = useState([])
  const [year, setYear] = useState(() => (/^\d{4}$/.test(params[0]) ? Number(params[0]) : workYear(company)))
  const [sim, setSim] = useState(params[2] === 'sim')   // incluir los asientos en edición (ADR 0051)
  const [in3d, setIn3d] = useState(params[1] === '3d')
  const [data, setData] = useState(null)
  const [error, setError] = useState('')
  const { signed } = useAmounts()
  useAiTopic({ kind: 'screen', year: Number(year) })

  useEffect(() => {
    supabase.from('fiscal_years').select('year').eq('company_id', company.id).order('year').then(({ data: list, error: e }) => {
      if (e) return setError(e.message)
      setYears(list.map((r) => r.year))
      if (list.length && !list.some((r) => r.year === Number(year))) setYear(list.at(-1).year)
    })
  }, [company.id])   // eslint-disable-line react-hooks/exhaustive-deps -- solo al cambiar de empresa: elegir otro año no vuelve a pedir la lista

  // Al cambiar lo que se pide, lo anterior deja de verse (estado derivado)
  const asked = `${company.id}/${year}/${sim}`
  const [before, setBefore] = useState(asked)
  if (asked !== before) { setBefore(asked); setData(null); setError('') }
  useEffect(() => {
    let alive = true
    loadTogether({ company, year, drafts: sim }).then((d) => { if (alive) setData(d) }, (e) => { if (alive) setError(e.message) })
    return () => { alive = false }
  }, [company, year, sim])

  const g = data && figuresOf(data), table = g && buildTable(g), empty = g && isEmpty(g)
  const to = (section) => companyPath(company.id, section)
  const cards = table && !empty ? [
    { id: 'cashflow', icon: Landmark, main: g.tank, rows: [['opening', g.opening], ['change', g.tank - g.opening]] },
    { id: 'balance', icon: Scale, main: table.assets, rows: [['owes', g.loan + g.pay], ['owns', g.res + g.prior + g.own]] },
    { id: 'pyg', icon: TrendingUp, main: g.res, rows: [['income', g.income], ['costs', -g.costs]] },
  ] : []
  const exportExcel = () => downloadXlsx({
    title: `${simTitle(t('tog.title'), sim, t('sim.prefix'))} · ${company.name}`, subtitle: `${t('year')} ${year}`, sheet: t('tog.title'),
    file: fileName(simTitle(t('tog.title'), sim, t('sim.prefix')), company.name, year),
    columns: [{ header: t('tog.report'), key: 'report', type: 'text', width: 28 }, { header: t('tog.figure'), key: 'figure', type: 'text', width: 40 }, { header: String(year), key: 'amount', type: 'money' }],
    rows: cards.flatMap((c) => [[`main.${c.id}`, c.main], ...c.rows.map(([k, v]) => [`row.${k}`, v])].map(([k, v]) => ({ report: t(`nav.${c.id}.label`), figure: t(`tog.${k}`), amount: v }))),
  })

  return (
    <section className="tarjeta">
      <div className="titulo-informe">
        <h2>{t('tog.title')}</h2>
        {cards.length > 0 && <ReportActions onExcel={exportExcel} info={`${sim ? `${t('sim.prefix')} · ` : ''}${company.name} · ${t('year')} ${year}`}>
          <button type="button" title={t('t3d.openHint')} onClick={() => setIn3d(true)}><Box {...ICON} /> {t('b3d.open')}</button>
        </ReportActions>}
      </div>
      {in3d && data && (
        <Suspense fallback={<p className="ayuda" role="status">{t('b3d.loading')}</p>}>
          <Together3D company={company} year={year} drafts={sim} data={data} onClose={() => setIn3d(false)} />
        </Suspense>
      )}
      <p className="ayuda">{t('tog.help')}</p>
      <div className="rejilla-tres">
        <label>{t('year')}
          <select value={year} onChange={(e) => setYear(Number(e.target.value))}>
            {years.map((y) => <option key={y} value={y}>{y}</option>)}
          </select>
        </label>
        <div className="opciones-informe"><SimulationToggle value={sim} onChange={setSim} /></div>
      </div>
      <SimulationBanner company={company} year={year} value={sim} />
      <ErrorBox error={error} company={company} />
      {!data && !error && <p className="ayuda" role="status">{t('loadingData')}…</p>}
      {empty && <p className="ayuda">{t('tog.empty')}</p>}

      {cards.length > 0 && <>
        <ul className="tres-informes">
          {cards.map(({ id, icon: Icon, main, rows }) => (
            <li key={id}>
              <Link to={to(id)} className="kpi">
                <span className="kpi-titulo"><Icon {...ICON} size={16} /> {t(`nav.${id}.label`)}</span>
                <strong className="pregunta">{t(`tog.ask.${id}`)}</strong>
                <span className="kpi-detalle">{t(`tog.main.${id}`)}</span>
                <span className={`kpi-valor${main < 0 ? ' negativo' : ''}`}>{signed(main)}</span>
                {rows.map(([k, v]) => <span key={k} className="fila"><span>{t(`tog.row.${k}`)}</span><b>{signed(v)}</b></span>)}
                <span className="kpi-pie">{t('tog.open')} →</span>
              </Link>
            </li>
          ))}
        </ul>
        <h3>{t('tog.links')}</h3>
        <Union id="money" good={!table.cashGap} sides={[['cashflow', 'moneyA', g.tank], ['balance', 'moneyB', g.cash]]} note={t(table.cashGap ? 'tog.moneyGap' : 'tog.money')} signed={signed} />
        <Union id="result" good sides={[['pyg', 'resultA', g.res], ...(g.prior ? [['balance', 'resultPrior', g.prior, '+']] : []), ['balance', 'resultB', g.res + g.prior]]}
               note={g.prior ? fill(t('tog.resultPrior'), { y: signed(g.prior) }) : t('tog.result')} signed={signed} />
      </>}
    </section>
  )
}

// Una unión: la misma cifra en dos informes
function Union({ id, good, sides, note, signed }) {
  const { t } = useI18n()
  return (
    <div className={`union cuadre ${good ? 'ok' : 'descuadre'}`}>
      <strong className="union-titulo">{good ? '✓' : '⚠'} {t(`tog.union.${id}`)}</strong>
      <div className="union-cifras">
        {sides.map(([report, name, v, sign], i) => (
          <span key={name} className="union-lado">
            {i > 0 && <i aria-hidden="true">{sign ?? (good ? '=' : '≠')}</i>}
            <span><small>{t(`nav.${report}.label`)}</small>{t(`tog.side.${name}`)} <b>{signed(v)}</b></span>
          </span>
        ))}
      </div>
      <p>{note}</p>
    </div>
  )
}
