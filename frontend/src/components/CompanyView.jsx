import { Fragment, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react'
import { markHalves } from '../wideLayout'
import { groupForSection, nextIndex, toggleGroup } from '../menuAccordion'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import Accounts from './Accounts'
import JournalEntryForm from './JournalEntryForm'
import GeneralJournal from './GeneralJournal'
import Partners from './Partners'
import Taxes from './Taxes'
import Invoices from './Invoices'
import TaxSettlement from './TaxSettlement'
import Reports from './Reports'
import Checks from './Checks'
import Assets from './Assets'
import Adjustments from './Adjustments'
import Payroll from './Payroll'
import TaxForms from './TaxForms'
import FinancialStatements from './FinancialStatements'
import YearClosing from './YearClosing'
import CorporateTax from './CorporateTax'
import Equity from './Equity'
import Financing from './Financing'
import Grants from './Grants'
import EquityStatement from './EquityStatement'
import CaseStudy from './CaseStudy'
import MonthBar from './MonthBar'
import TempBadge from './TempBadge'
import SyntheticInfo from './SyntheticInfo'
import TopBar from './TopBar'
import Dashboard from './Dashboard'
import Entries from './Entries'
import Withholdings from './Withholdings'
import Payments from './Payments'
import Treasury from './Treasury'
import ProRata from './ProRata'
import CashFlow from './CashFlow'
import Ratios from './Ratios'
import AiPanel from './AiPanel'
import { AiProvider } from './AiContext'
import CompanyAccess from './CompanyAccess'
import EntryDetail from './EntryDetail'
import DeleteCompany from './DeleteCompany'
import Home from './Home'
import Term from './Term'
import { SECTION_TERM } from '../glossary'
import { companyPath, navigate, useHashRoute } from '../router'
import ErrorBox from './ErrorBox'
import Loading from './Loading'
import { computeWorkDate } from '../workDate'

// PANTALLAS de la empresa. Dos menús sobre las mismas pantallas (como los "perfiles" de Business Central):
//   · Modo BÁSICO (por defecto): lista corta, solo lo del día a día, en lenguaje sencillo.
//   · Modo AUDITOR: todo, agrupado por áreas: Contabilidad · Facturas · Impuestos · Informes · Datos maestros.
// Cada entrada lleva un nombre sencillo y, debajo, el término técnico (nav.<id>.label / nav.<id>.sub en el i18n).
//   basic: true      → sale en el menú Básico
//   basic: 'hidden'  → no sale en el menú Básico, pero es del modo Básico (se llega desde Inicio; sin aviso)
//   write: true      → solo si se puede escribir (no en demos ni para el rol viewer)
const SCREENS = [
  { id: 'home', group: '', basic: true },
  { id: 'tableros', group: '', basic: 'hidden', menu: false },   // v0.52.0 · desde la barra superior (#/…/tableros/<código>)
  { id: 'entries', group: 'menuAccounting', basic: true },   // v0.47.0 · la pantalla principal: una fila por asiento
  { id: 'entry', group: 'menuAccounting', basic: true, write: true, menu: false },   // v0.47.0 · se abre desde «Asientos» (+ Nuevo)
  { id: 'journal', group: 'menuAccounting', basic: true },
  { id: 'corporate_tax', group: 'menuAccounting' },   // v0.41.0 · antes del cierre
  { id: 'closing', group: 'menuAccounting' },
  { id: 'equity', group: 'menuAccounting' },   // v0.42.0 · el reparto, después del cierre
  { id: 'financing', group: 'menuAccounting' },   // v0.43.0 · préstamos y leasing
  { id: 'grants', group: 'menuAccounting' },   // v0.44.0 · subvenciones
  { id: 'assets', group: 'menuAccounting', basic: 'hidden' },
  { id: 'adjustments', group: 'menuAccounting' },
  { id: 'payroll', group: 'menuAccounting' },   // v0.38.0
  { id: 'invoices', group: 'menuInvoices', basic: true },
  { id: 'payments', group: 'menuInvoices', basic: true },
  { id: 'treasury', group: 'menuInvoices' },
  { id: 'settlement', group: 'menuTaxes', basic: true },
  { id: 'forms', group: 'menuTaxes' },   // v0.39.0
  { id: 'withholdings', group: 'menuTaxes' },
  { id: 'prorata', group: 'menuTaxes' },
  { id: 'taxes', group: 'menuTaxes', basic: 'hidden' },
  { id: 'case', group: 'menuReports', basic: true, caseOnly: true },   // v0.46.0 · solo en la empresa de un caso completo
  { id: 'balance', group: 'menuReports', basic: true },
  { id: 'pyg', group: 'menuReports', basic: true },
  { id: 'cashflow', group: 'menuReports' },
  { id: 'ecpn', group: 'menuReports' },   // v0.44.0 · estado de cambios en el patrimonio neto
  { id: 'ratios', group: 'menuReports' },
  { id: 'reports', group: 'menuReports' },
  { id: 'checks', group: 'menuReports' },
  { id: 'accounts', group: 'menuMasterData' },
  { id: 'partners', group: 'menuMasterData', basic: true },
  { id: 'access', group: 'menuMasterData', owner: true },
  // Ficha de un asiento: no sale en ningún menú, se llega desde el libro mayor (#/…/asiento/<año>/<nº>)
  { id: 'asiento', group: 'menuAccounting', basic: 'hidden', menu: false },
]
// v0.47.0 · Nuevo asiento no está en el menú: mientras se usa, se marca «Asientos», desde donde se abre
const menuActive = (section, id) => section === id || (section === 'entry' && id === 'entries')

// Orden del menú Básico (9 entradas como máximo, 10 en la empresa de un caso): de lo que más se usa a lo que menos
const BASIC_ORDER = ['home', 'case', 'entries', 'invoices', 'payments', 'settlement', 'balance', 'pyg', 'partners']   // v0.47.0: «Asientos» en lugar del Libro diario

// Modo elegido: se guarda en este navegador (si no deja guardar, siempre empieza en Básico)
const savedMode = () => { try { return localStorage.getItem('erp-modo') === 'auditor' ? 'auditor' : 'basic' } catch { return 'basic' } }
const saveMode = (m) => { try { localStorage.setItem('erp-modo', m) } catch { /* sin almacenamiento */ } }

//   readOnly   → empresa demo de otro usuario (o rol viewer): solo consultar
//   canPublish → el propietario de la app o el titular de los datos (Miembro) publican/despublican la demo
//   isOwner    → el propietario de la app: ve el apartado Accesos (quién entra y con qué rol)
export default function CompanyView({ company: base, readOnly, canPublish, isOwner, onChanged, onBack }) {
  const { t } = useI18n()

  // FECHA DE TRABAJO (Work Date de BC): hoy si la empresa está al día; si es histórica o importada, la de su
  // último asiento. Se calcula una vez al abrir la empresa y las pantallas la leen de company.work_date.
  const [work, setWork] = useState(null)
  const [workMonth, setWorkMonth] = useState(null)   // v0.47.0 · contabilidad mes a mes: el mes abierto (erp.work_month)
  const [monthKey, setMonthKey] = useState(0)        // se vuelve a leer al cerrar o reabrir un mes
  // v0.41.1 · pantalla ancha: empareja las tarjetas pequeñas (y vuelve a mirarlo cuando la pantalla carga sus datos)
  const contentRef = useRef(null)
  useLayoutEffect(() => {
    const el = contentRef.current
    if (!el) return
    markHalves(el)
    const obs = new MutationObserver(() => markHalves(el))
    obs.observe(el, { childList: true, subtree: true })
    return () => obs.disconnect()
  }, [])

  useEffect(() => {
    let alive = true
    Promise.all([
      supabase.from('fiscal_years').select('starting_date, ending_date, status').eq('company_id', base.id),
      supabase.from('journal_entries').select('posting_date').eq('company_id', base.id).eq('status', 'posted')
        .order('posting_date', { ascending: false }).limit(1),
      base.monthly ? supabase.rpc('work_month', { p_company: base.id }) : Promise.resolve({ data: null }),
    ]).then(([y, e, w]) => {
      if (!alive) return
      // Mes a mes: la fecha de trabajo es la del mes abierto (la del último asiento del mes o el día 1)
      const wm = base.monthly && w.data?.year ? w.data : null
      setWorkMonth(wm)
      setWork(wm?.work_date ?? computeWorkDate({ years: y.data ?? [], lastPosted: e.data?.[0]?.posting_date ?? null }))
    })
    return () => { alive = false }
  }, [base.id, base.monthly, monthKey])
  const company = useMemo(() => ({ ...base, work_date: work ?? undefined, work_month: workMonth ?? undefined }), [base, work, workMonth])
  const [mode, setModeState] = useState(savedMode)
  const setMode = (m) => { setModeState(m); saveMode(m) }

  // Pantallas a las que tiene acceso (en los dos modos): el modo solo cambia el menú, no los permisos
  const screens = SCREENS.filter((s) => !(s.write && readOnly) && !(s.owner && !(isOwner && company.my_role === 'admin'))
    && !(s.caseOnly && !company.case_key))
  const allowed = screens.map((s) => s.id)
  const byId = Object.fromEntries(screens.map((s) => [s.id, s]))
  const menu = mode === 'basic'
    ? [['', BASIC_ORDER.filter((id) => byId[id])]]
    : [...new Set(screens.map((s) => s.group))].map((g) => [g, screens.filter((s) => s.group === g && s.menu !== false).map((s) => s.id)])

  // Textos del menú: el de la liquidación dice IVA (303) o IGIC (420) según el territorio
  const tax = company.tax_territory === 'canary_islands' ? { tax: 'IGIC', form: '420' } : { tax: 'IVA', form: '303' }
  const label = (id) => t(`nav.${id}.label`).replace('{tax}', tax.tax).replace('{form}', tax.form)
  const sub = (id) => t(`nav.${id}.sub`).replace('{tax}', tax.tax).replace('{form}', tax.form)

  // La pantalla sale de la dirección (#/empresa/<id>/<pantalla>): el botón atrás, recargar y compartir el enlace funcionan.
  // Si no viene o no está permitida (p. ej. "entry" en una demo), se abre el Inicio.
  const route = useHashRoute()
  const fromRoute = route[0] === 'empresa' && route[1] === company.id ? route[2] : null
  const section = allowed.includes(fromRoute) ? fromRoute : 'home'
  // Lo que va detrás de la pantalla: asiento/<año>/<nº> · reports/mayor/<cuenta>/<año>
  const params = section === fromRoute ? route.slice(3) : []
  useEffect(() => {
    if (fromRoute !== section) navigate(companyPath(company.id, section), { replace: true })
  }, [fromRoute, section, company.id])
  // Pantalla del modo Auditor abierta en modo Básico (por un enlace o desde el Inicio): se muestra con un aviso
  const advanced = mode === 'basic' && !byId[section]?.basic

  const [menuOpen, setMenuOpen] = useState(false)
  const [refreshKey, setRefreshKey] = useState(0)
  const [error, setError] = useState('')
  const [draft, setDraft] = useState(null)   // asiento propuesto por el Tutor de asientos

  function go(id) {
    setMenuOpen(false)
    navigate(companyPath(company.id, id))
    window.scrollTo?.({ top: 0 })
  }

  // Publicar como demo: se pide la mención y que acepte que los datos serán públicos. Despublicar es directo.
  const [publishing, setPublishing] = useState(null)   // { credit, accepted } mientras se rellena
  async function setDemo(demo, credit) {
    setError('')
    const { error } = await supabase.rpc('set_company_demo', { p_company: company.id, p_demo: demo, p_credit: credit ?? null })
    if (error) return setError(error.message)
    setPublishing(null)
    onChanged({ ...company, is_demo: demo, data_credit: credit?.trim() || company.data_credit })
  }

  // Borrar la empresa: solo su admin, y nunca mientras sea una demo publicada (primero se despublica)
  const [deleting, setDeleting] = useState(false)
  const canDelete = company.my_role === 'admin'

  const group = mode === 'auditor' ? byId[section]?.group : ''

  // v0.41.1 · Menú en acordeón: una sola área abierta (la de la pantalla actual al entrar en ella)
  const [openGroup, setOpenGroup] = useState(byId[section]?.group || 'menuAccounting')
  const sectionGroup = byId[section]?.group
  useEffect(() => { setOpenGroup((g) => groupForSection(sectionGroup, g)) }, [sectionGroup])   // eslint-disable-line react-hooks/set-state-in-effect
  // Flechas ↑ ↓ (e Inicio / Fin) para moverse por los botones del menú
  function menuKeys(e) {
    if (!['ArrowDown', 'ArrowUp', 'Home', 'End'].includes(e.key)) return
    const buttons = [...e.currentTarget.querySelectorAll('button:not([disabled])')]
    const i = nextIndex(buttons.indexOf(document.activeElement), buttons.length, e.key)
    if (i >= 0) { e.preventDefault(); buttons[i].focus() }
  }

  // v0.41.2 · «Pasar al asiento» desde el Tutor del panel: lleva la propuesta a Nuevo asiento (estés donde estés)
  function draftFromTutor(d) {
    setDraft(d)
    if (section !== 'entry') go('entry')
  }

  return (
    <AiProvider company={company}>
    <div className="empresa-layout">
      <div className="empresa-cabecera">
        <button className="secundario" onClick={onBack}>← {t('back')}</button>
        <div>
          <strong>
            {company.name} {company.is_demo && <span className="insignia">{t('demoBadge')}</span>}
          </strong>
          <span>{t(`territory.${company.tax_territory}`)}</span>
          {company.data_credit && <span className="mencion">📊 {company.data_credit}</span>}
        </div>
        {company.monthly && workMonth && (
          <MonthBar company={company} readOnly={readOnly} onChanged={() => { setWork(null); setMonthKey((k) => k + 1); setRefreshKey((k) => k + 1) }} />)}
        <div className="modo" role="group" aria-label={t('modeLabel')}>
          {['basic', 'auditor'].map((m) => (
            <button key={m} type="button" className={mode === m ? 'activo' : ''} aria-pressed={mode === m}
                    title={t(`modeHelp.${m}`)} onClick={() => setMode(m)}>
              {t(`mode.${m}`)}
            </button>
          ))}
        </div>
      </div>
      {/* v0.49.0 · Empresa temporal de un registrado: cuándo se borra */}
      {company.temporary && <TempBadge company={company} />}
      {/* v0.59.0 · Empresa sintética: su semilla y «Copiar datos para informar de un error» */}
      {company.synthetic_seed && (
        <SyntheticInfo company={company} onDone={() => { onChanged({ id: company.id, synthetic_left: 0 }); setRefreshKey((k) => k + 1) }} />)}
      {/* v0.52.0 · Barra superior: de momento, «Tableros» (el menú lateral sigue igual) */}
      <TopBar company={company} active={section === 'tableros' ? (params[0] ?? 'resumen') : null} />

      {/* Móvil: botón de menú con la ruta actual (Área › Pantalla) */}
      <button type="button" className="boton-menu" aria-expanded={menuOpen} onClick={() => setMenuOpen(!menuOpen)}>
        <span>☰</span> {group && <>{t(group)} › </>}<strong>{label(section)}</strong>
      </button>

      <aside className={menuOpen ? 'menu-empresa abierto' : 'menu-empresa'} onKeyDown={menuKeys}>
        {menu.map(([g, ids]) => (
          <div key={g || 'basico'} className={g ? `menu-grupo acordeon${openGroup === g ? ' abierto' : ''}` : 'menu-grupo'}>
            {g && (
              <h3>
                <button type="button" className="titulo-grupo" aria-expanded={openGroup === g} aria-controls={`menu-${g}`}
                        onClick={() => setOpenGroup(toggleGroup(openGroup, g))}>
                  <span aria-hidden="true">{openGroup === g ? '▾' : '▸'}</span> {t(g)}
                  {openGroup !== g && ids.includes(section) && <span className="punto-actual" aria-hidden="true">●</span>}
                </button>
              </h3>
            )}
            {(!g || openGroup === g) && <div id={g ? `menu-${g}` : undefined} className="menu-botones">{ids.map((id) => (
              <button key={id} type="button" className={menuActive(section, id) ? 'activa' : ''}
                      aria-current={menuActive(section, id) ? 'page' : undefined} onClick={() => go(id)}>
                {label(id)}
                {sub(id) && <small>{sub(id)}</small>}
              </button>
            ))}</div>}
          </div>
        ))}
        {(canPublish || canDelete) && (
          <div className={`menu-grupo acordeon${openGroup === 'menuCompany' ? ' abierto' : ''}`}>
            <h3>
              <button type="button" className="titulo-grupo" aria-expanded={openGroup === 'menuCompany'} aria-controls="menu-menuCompany"
                      onClick={() => setOpenGroup(toggleGroup(openGroup, 'menuCompany'))}>
                <span aria-hidden="true">{openGroup === 'menuCompany' ? '▾' : '▸'}</span> {t('menuCompany')}
              </button>
            </h3>
            {openGroup === 'menuCompany' && <div id="menu-menuCompany" className="menu-botones">
        {canPublish && (
          <div className="menu-grupo">
            <button type="button" className="secundario"
                    onClick={() => (company.is_demo ? setDemo(false) : setPublishing({ credit: company.data_credit ?? '', accepted: false }))}>
              {company.is_demo ? t('unpublishDemo') : t('publishDemo')}
            </button>
          </div>
        )}
        {canDelete && (
          <div className="menu-grupo">
            <button type="button" className="secundario peligro" disabled={company.is_demo}
                    title={company.is_demo ? t('deleteCompanyDemoHint') : undefined}
                    onClick={() => { setDeleting(true); setMenuOpen(false); window.scrollTo?.({ top: 0 }) }}>
              {t('deleteCompanyMenu')}
            </button>
            {company.is_demo && <small className="ayuda">{t('deleteCompanyDemoHint')}</small>}
          </div>
        )}
            </div>}
          </div>
        )}
      </aside>

      <section className="empresa-contenido" ref={contentRef}>
        {readOnly && <p className="solo-lectura">👁 {t('readOnly')}</p>}
        <ErrorBox error={error} company={company} />
        {company.is_data_owner && <p className="titular">🤝 {t('dataOwnerBanner')}</p>}
        {deleting && !company.is_demo && (
          <DeleteCompany company={company} onCancel={() => setDeleting(false)} onDeleted={onBack} />
        )}
        {publishing && (
          <section className="tarjeta publicar-demo">
            <h2>{t('publishTitle')}</h2>
            <p className="ayuda">{t('publishIntro')}</p>
            <label>{t('publishCredit')}
              <input maxLength={200} value={publishing.credit} placeholder={t('publishCreditPlaceholder')}
                     onChange={(e) => setPublishing({ ...publishing, credit: e.target.value })} />
            </label>
            <label className="opcion">
              <input type="checkbox" checked={publishing.accepted}
                     onChange={(e) => setPublishing({ ...publishing, accepted: e.target.checked })} />
              {t('publishAccept')}
            </label>
            <div className="fila">
              <button type="button" className="secundario" onClick={() => setPublishing(null)}>{t('cancel')}</button>
              <button type="button" disabled={!publishing.accepted} onClick={() => setDemo(true, publishing.credit)}>{t('publishDemo')}</button>
            </div>
          </section>
        )}
        {section !== 'home' && (
          <p className="ruta">
            {group && <>{t(group)} › </>}
            {SECTION_TERM[section] ? <Term id={SECTION_TERM[section]}>{label(section)}</Term> : label(section)}
          </p>
        )}
        {advanced && (
          <p className="aviso-modo">
            🔍 {t('modeAdvancedScreen')}
            <button type="button" className="enlace" onClick={() => setMode('auditor')}>{t('modeSwitchAuditor')}</button>
          </p>
        )}

        {work === null ? <Loading /> : (<Fragment key={`mes-${monthKey}`}>{/* v0.47.0 · al cerrar o reabrir un mes, las pantallas empiezan con la fecha nueva */}
        {section === 'tableros' && <Dashboard key={params[0] ?? 'resumen'} company={company} code={params[0] ?? 'resumen'} />}
        {section === 'home' && <Home company={company} readOnly={readOnly} mode={mode} onAuditor={() => setMode('auditor')} />}
        {section === 'entry' && !readOnly && (
          <JournalEntryForm key={params[0] ?? 'nuevo'} company={company} draft={draft} editId={params[0]} onPosted={() => setRefreshKey((k) => k + 1)} />
        )}
        {section === 'entries' && <Entries company={company} readOnly={readOnly} refreshKey={refreshKey} />}
        {section === 'journal' && <GeneralJournal company={company} readOnly={readOnly} refreshKey={refreshKey} />}
        {section === 'corporate_tax' && <CorporateTax company={company} readOnly={readOnly} />}
        {section === 'closing' && <YearClosing company={company} readOnly={readOnly} />}
        {section === 'equity' && <Equity company={company} readOnly={readOnly} />}
        {section === 'financing' && <Financing company={company} readOnly={readOnly} />}
        {section === 'grants' && <Grants company={company} readOnly={readOnly} />}
        {section === 'ecpn' && <EquityStatement company={company} />}
        {section === 'case' && <CaseStudy company={company} />}
        {section === 'invoices' && <Invoices company={company} readOnly={readOnly} />}
        {section === 'payments' && <Payments company={company} readOnly={readOnly} />}
        {section === 'treasury' && <Treasury company={company} readOnly={readOnly} />}
        {section === 'assets' && <Assets company={company} readOnly={readOnly} />}
        {section === 'adjustments' && <Adjustments company={company} readOnly={readOnly} />}
        {section === 'payroll' && <Payroll company={company} readOnly={readOnly} />}
        {section === 'settlement' && <TaxSettlement company={company} readOnly={readOnly} />}
        {section === 'forms' && <TaxForms company={company} />}
        {section === 'prorata' && <ProRata company={company} readOnly={readOnly} />}
        {section === 'withholdings' && <Withholdings company={company} />}
        {section === 'taxes' && <Taxes company={company} readOnly={readOnly} onChanged={onChanged} />}
        {section === 'balance' && <FinancialStatements company={company} statement="balance" />}
        {section === 'pyg' && <FinancialStatements company={company} statement="pyg" />}
        {section === 'cashflow' && <CashFlow company={company} />}
        {section === 'ratios' && <Ratios company={company} />}
        {section === 'reports' && <Reports company={company} params={params} />}
        {section === 'checks' && <Checks company={company} readOnly={readOnly} onChanged={onChanged} />}
        {section === 'asiento' && <EntryDetail key={params.join('/')} company={company} year={params[0]} entryNo={params[1]} />}
        {section === 'accounts' && <Accounts company={company} readOnly={readOnly} />}
        {section === 'partners' && <Partners company={company} readOnly={readOnly} />}
        {section === 'access' && isOwner && <CompanyAccess company={company} />}
        </Fragment>)}
      </section>
      <AiPanel company={company} canWrite={!readOnly} onDraft={draftFromTutor} />
    </div>
    </AiProvider>
  )
}
