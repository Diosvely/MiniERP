import { useEffect, useRef, useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import CompanyView from './CompanyView'
import JournalImport from './JournalImport'
import ChangePassword from './ChangePassword'
import Link from './Link'
import { companyPath, navigate, useHashRoute } from '../router'
import Empty from './Empty'
import ErrorBox from './ErrorBox'
import WebUsage from './WebUsage'
import { MODES } from '../cases'
import DateField from './DateField'
import { defaultStart } from '../monthly'
import { todayIso } from '../workDate'
import { TEMP_CHANGED, idleText, importCard, shortDateTime } from '../temporary'
import SyntheticCompany from './SyntheticCompany'
import { useNotice } from '../notice'
import { ArrowRight, Building2, ChartColumn, ChevronRight, Dices, FileUp, KeyRound, ListChecks, LogOut, Share2, X } from 'lucide-react'
import { ICON } from '../icons'
import { companyInitials, homeActions } from '../inicio'

const emptyForm = () => ({ name: '', vat_registration_no: '', industry: 'services', tax_territory: 'canary_islands', control_mode: 'strict',
  start_date: defaultStart(todayIso()), monthly: true })   // v0.47.0 · fecha de inicio y mes a mes

// Lista de empresas: las mías + las de demostración (solo lectura) + alta de empresa
export default function Companies({ session }) {
  const { t, language } = useI18n()
  const notice = useNotice()   // v0.59.1 · confirmación de lo que se crea (éxito o error), en un cuadro de diálogo
  const [companies, setCompanies] = useState([])
  const [profile, setProfile] = useState(null)   // { app_role, max_companies, companies_created }
  const [form, setForm] = useState(emptyForm)
  const [error, setError] = useState('')
  const [loaded, setLoaded] = useState(false)     // ya ha llegado la lista
  const [copied, setCopied] = useState(false)     // enlace de la demo copiado
  const [importing, setImporting] = useState(false) // importar el diario de otro ERP
  const [changingPassword, setChangingPassword] = useState(false)
  const [cases, setCases] = useState([])          // v0.46.0 · casos completos para cargar en una empresa nueva
  const [loadingCase, setLoadingCase] = useState(null)   // 'caso/modo' mientras se carga
  const [loadingProgress, setLoadingProgress] = useState('')   // v0.92.0 · «quedan N meses» en los casos que se cargan por meses
  const [temp, setTemp] = useState(null)   // v0.49.0 · erp.temp_status: ¿importo en permanente o en temporal?
  const [panel, setPanel] = useState(null)   // v0.69.0 · la acción abierta en el panel (create, synthetic, case…)
  const [synProfiles, setSynProfiles] = useState(null)   // v0.69.0 · perfiles de la empresa sintética (sin la 0086, la acción no sale)

  // v_my_companies devuelve también mi rol en cada empresa (null = demo ajena → solo lectura)
  // v0.88.0 · leer (sin tocar el estado) y enseñar, por separado: el efecto solo pone en marcha la lectura
  const read = () => supabase.from('v_my_companies').select('*').order('name')
  async function show({ data, error }) {
    if (error) return setError(error.message)
    setCompanies(data)
    setLoaded(true)
    const { data: p } = await supabase.rpc('my_profile').single()
    setProfile(p)
    const { data: cs } = await supabase.from('cases').select('key, sort, title, title_en, description, description_en').order('sort')
    setCases(cs ?? [])
    const { data: ts, error: te } = await supabase.rpc('temp_status')
    setTemp(te ? null : ts)   // sin la migración 0072, como antes
    const { data: sp, error: se } = await supabase.rpc('synthetic_profiles')
    setSynProfiles(se ? [] : sp ?? [])
    return data
  }
  const load = () => read().then(show)

  // La empresa abierta sale de la dirección: #/empresa/<id>/<pantalla>
  const route = useHashRoute()
  const openId = route[0] === 'empresa' ? route[1] : null
  const selected = openId ? companies.find((c) => c.id === openId) : null

  // Al terminar una importación se abre la empresa nueva
  async function imported(companyId) {
    setImporting(false)
    setPanel(null)
    window.dispatchEvent(new Event(TEMP_CHANGED))   // v0.49.0 · el latido empieza a contar con la temporal nueva
    const list = await load()
    navigate(companyPath(companyId))
    notice.success({ title: t('notice.journalImported'), lines: [list?.find((c) => c.id === companyId)?.name] })
  }

  // v0.59.0 · Empresa sintética creada (si es temporal, el latido empieza a contar). v0.59.1 · Se confirma con un diálogo
  // y queda en «Mis empresas»; «Abrir la empresa» la abre.
  async function synthesized(r) {
    window.dispatchEvent(new Event(TEMP_CHANGED))
    await load()
    notice.success({ title: t('notice.syntheticCreated'),
      lines: [r.name, t('notice.entries').replace('{n}', r.entries), t('notice.fingerprint').replace('{f}', r.fingerprint)],
      action: { label: t('notice.open'), onClick: () => navigate(companyPath(r.company_id)) } })
  }
  // Si una tanda falla: la empresa ya existe (se ve en la lista) y se continúa desde su cabecera
  async function synthesisFailed(error, made) {
    if (made) { window.dispatchEvent(new Event(TEMP_CHANGED)); await load() }
    notice.error(error, made ? { before: t('notice.syntheticPartial').replace('{name}', made.name) } : {})
  }

  // Cambios hechos dentro de la empresa (publicar demo, impuestos…): se actualiza su fila de la lista
  const changed = (c) => setCompanies((list) => list.map((x) => (x.id === c.id ? { ...x, ...c } : x)))

  useEffect(() => { load() }, [])   // eslint-disable-line react-hooks/exhaustive-deps -- una vez al entrar: después, cada acción vuelve a llamar a load

  async function create(e) {
    e.preventDefault()
    setError('')
    // 1) Alta de la empresa (la base de datos copia el PGC, te hace admin y controla el límite)
    const { start_date: start, monthly, ...fields } = form
    const { data, error } = await supabase
      .from('companies')
      .insert({ ...fields, created_by: session.user.id })
      .select('id')
      .single()
    if (error) return notice.error(error)

    // 2) v0.47.0 · Inicio de la contabilidad: el ejercicio de la fecha de inicio con sus 12 periodos y, mes a mes,
    //    los meses anteriores cerrados. Sin la migración 0069, el ejercicio del año en curso, como antes.
    const { error: e2 } = await supabase.rpc('start_accounting', { p_company: data.id, p_start: start, p_monthly: monthly })
    if (e2?.code === 'PGRST202') {
      const { error: e3 } = await supabase.rpc('create_fiscal_year', { p_company: data.id, p_year: new Date().getFullYear() })
      if (e3) return notice.error(e3)
    } else if (e2) return notice.error(e2)

    const name = form.name
    setForm(emptyForm())
    setPanel(null)
    await load()
    notice.success({ title: t('notice.companyCreated'), lines: [name],
      action: { label: t('notice.open'), onClick: () => navigate(companyPath(data.id)) } })
  }

  const change = (field) => (e) => setForm({ ...form, [field]: e.target.value })

  // v0.46.0 · Cargar un caso completo: la base de datos crea la empresa (con el límite de siempre) y hace cada operación
  // con su módulo; al terminar se abre su pantalla «Caso»
  async function loadCase(key, mode) {
    setError('')
    setLoadingCase(`${key}/${mode}`)
    const { data, error } = await supabase.rpc('create_case_company', { p_case: key, p_mode: mode })
    if (error) { setLoadingCase(null); return notice.error(error) }
    // v0.92.0 · Un caso largo (el supermercado: doce meses de cajas diarias) se carga por meses, porque cada llamada a la
    // base de datos tiene un tope de unos segundos. La primera trae la apertura y enero; el resto, de tres en tres
    // (v0.96.0: la asesoría, de dos en dos, porque cada mes lleva unas 85 facturas con su cobro)
    let left = Number(data.left ?? 0)
    let entries = Number(data.entries ?? 0)
    while (left > 0) {
      setLoadingProgress(t(key === 'salsas_laurisilva' ? 'cs.loadingSteps' : 'cs.loadingMonths').replace('{n}', left))   // v0.98.0: aquí, por tandas
      const r = await supabase.rpc('case_continue', { p_company: data.company_id, p_months: key === 'mareta_alta' ? 2 : key === 'salsas_laurisilva' ? 1 : 3 })
      if (r.error) { setLoadingCase(null); setLoadingProgress(''); return notice.error(r.error) }
      left = Number(r.data.left)
      entries = Number(r.data.entries ?? entries)
    }
    // v0.99.0 · el plan diario del caso (ADR 0110). Si fallara, el caso ya está cargado: «Hoy» ofrece prepararlo con un botón
    await supabase.rpc('flash_case_setup', { p_company: data.company_id })
    setLoadingCase(null)
    setLoadingProgress('')
    setPanel(null)
    await load()
    navigate(companyPath(data.company_id, 'case'))
    notice.success({ title: t('notice.caseLoaded'), lines: [data.name, t('notice.entries').replace('{n}', entries)] })
  }

  const mine = companies.filter((c) => c.my_role)
  const demos = companies.filter((c) => c.is_demo && !c.my_role)
  const isOwner = profile?.app_role === 'owner'
  const isGuest = Boolean(session.user.is_anonymous)
  const demoLink = `${window.location.origin}/?demo`
  const canCreate = profile && (profile.max_companies === null || profile.companies_created < profile.max_companies)
  const imp = importCard(temp, canCreate)   // v0.49.0 · un registrado importa en una empresa temporal

  // Si hay una empresa abierta, mostramos su pantalla en lugar de la lista.
  // key: al cambiar de empresa (o de permiso) la pantalla empieza de cero (sin asiento a medias del Tutor, etc.)
  if (selected) {
    const readOnly = !selected.my_role || selected.my_role === 'viewer'
    return (
      <CompanyView
        key={`${selected.id}-${readOnly}`}
        company={selected}
        readOnly={readOnly}
        canPublish={((isOwner && selected.my_role === 'admin') || selected.is_data_owner) && !selected.synthetic_seed}
        isOwner={isOwner}
        onChanged={changed}
        onBack={() => { navigate('/'); load() }}
      />
    )
  }

  // Enlace a una empresa que no existe o que no puedes ver (o la lista aún está llegando)
  if (openId) {
    return loaded
      ? (
        <section className="tarjeta">
          <p className="aviso">⚠ {t('companyNotFound')}</p>
          <Link to="/" className="enlace">← {t('back')}</Link>
        </section>
      )
      : <p className="ayuda">{t('loadingData')}…</p>
  }

  // v0.69.0 · Cada empresa, como una tarjeta: sus iniciales, el nombre, sus insignias y sus datos
  const item = (c) => (
    <li key={c.id}>
      <Link to={companyPath(c.id)} className="in-empresa">
        <span className={`in-iniciales${c.is_demo ? ' demo' : ''}`} aria-hidden="true">{companyInitials(c.name)}</span>
        <span className="in-empresa-texto">
          <strong>{c.name}</strong>
          <span className="in-insignias">
            {c.is_demo && <span className="insignia">{t('demoBadge')}</span>}
            {c.temporary && <span className="insignia insignia-temporal">⏳ {t('tmp.badge')}</span>}
            {c.synthetic_seed && <span className="insignia insignia-sintetica">🎲 {c.synthetic_seed}</span>}
            {c.synthetic_left > 0 && <span className="insignia insignia-temporal">⏳ {t('syn.unfinished')}</span>}
          </span>
          <small>
            {c.vat_registration_no} · {t(`industry.${c.industry}`)} · {t(`territory.${c.tax_territory}`)}
            {c.data_credit && <> · 📊 {c.data_credit}</>}
          </small>
        </span>
        <ChevronRight {...ICON} className="icono-svg in-flecha" />
      </Link>
    </li>
  )

  // v0.66.0 · Recién registrado (aún sin empresas propias): la acción «Crear una empresa» sale destacada
  const firstTime = loaded && !isGuest && mine.length === 0 && Boolean(canCreate)
  const createForm = (
        <form id="alta-empresa" onSubmit={create} className="tarjeta">
          <h2 id="panel-titulo">{t('newCompany')}</h2>
          <label htmlFor="alta-nombre">{t('companyName')}</label>
          <input id="alta-nombre" value={form.name} onChange={change('name')} required />
          <label htmlFor="alta-nif">{t('vatNo')}</label>
          <input id="alta-nif" placeholder={t('vatNoExample')} value={form.vat_registration_no} onChange={change('vat_registration_no')} />
          <label htmlFor="alta-sector">{t('fieldIndustry')}</label>
          <select id="alta-sector" value={form.industry} onChange={change('industry')}>
            {['services', 'retail', 'manufacturing', 'ecommerce'].map((i) => (
              <option key={i} value={i}>{t(`industry.${i}`)}</option>
            ))}
          </select>
          <label htmlFor="alta-territorio">{t('fieldTerritory')}</label>
          <select id="alta-territorio" value={form.tax_territory} onChange={change('tax_territory')}>
            {['canary_islands', 'mainland'].map((tt) => (
              <option key={tt} value={tt}>{t(`territory.${tt}`)}</option>
            ))}
          </select>
          {/* Cuentas controladas (v0.33.0): estricto (control antes) o guiado (control después). Se cambia en Comprobaciones. */}
          <label htmlFor="alta-control">{t('controlModeLabel')}</label>
          <select id="alta-control" value={form.control_mode} onChange={change('control_mode')} aria-describedby="alta-control-ayuda">
            {['strict', 'guided'].map((cm) => <option key={cm} value={cm}>{t(`controlMode.${cm}.label`)}</option>)}
          </select>
          <p id="alta-control-ayuda" className="ayuda">{t(`controlMode.${form.control_mode}.help`)}</p>
          {/* v0.47.0 · Fecha de inicio y contabilidad mes a mes */}
          <label htmlFor="alta-inicio">{t('mm.startDate')}</label>
          <DateField id="alta-inicio" value={form.start_date} company={null} required onChange={(d) => setForm((f) => ({ ...f, start_date: d }))} />
          <label className="opcion">
            <input type="checkbox" checked={form.monthly} aria-describedby="alta-mensual-ayuda"
                   onChange={(e) => setForm((f) => ({ ...f, monthly: e.target.checked }))} /> {t('mm.monthly')}
          </label>
          <p id="alta-mensual-ayuda" className="ayuda">{t(form.monthly ? 'mm.monthlyHelp' : 'mm.freeHelp')}</p>
          <button type="submit">{t('createCompany')}</button>
        </form>
  )

  // v0.69.0 · Las acciones del Inicio: cada una abre su formulario en un panel solo al pulsarla
  const ICONS = { create: Building2, synthetic: Dices, case: ListChecks, import: FileUp, share: Share2, usage: ChartColumn }
  const actions = homeActions({ isGuest, isOwner, canCreate, hasProfile: Boolean(profile), importShow: imp.show,
    synthetic: synProfiles?.length > 0, cases: cases.length > 0 }).map((a) => ({ ...a, Icon: ICONS[a.key], off: a.limit ? t('escritorio.limit') : null }))

  const panelBody = {
    create: canCreate ? createForm : profile && <p className="ayuda">{t('companyLimit').replace('{n}', profile.max_companies)}</p>,
    synthetic: <SyntheticCompany card={imp} temp={temp} profiles={synProfiles} onCreated={(r) => { setPanel(null); synthesized(r) }}
                                 onFailed={(e, m) => { setPanel(null); synthesisFailed(e, m) }} />,
    case: (
      <section className="tarjeta">
        <h2 id="panel-titulo">{t('cs.cardTitle')}</h2>
        <p className="ayuda">{t('cs.cardHelp')}</p>
        {cases.map((c) => (
          <div key={c.key} className="caso-cargar">
            <strong>{language === 'en' ? c.title_en : c.title}</strong>
            <p className="ayuda">{language === 'en' ? c.description_en : c.description}</p>
            <div className="fila-botones">
              {MODES.map((md) => (
                <button key={md} type="button" className={md === 'full' ? '' : 'secundario'} disabled={Boolean(loadingCase)}
                        aria-describedby={`caso-${c.key}-${md}`} onClick={() => loadCase(c.key, md)}>
                  {loadingCase === `${c.key}/${md}` ? (loadingProgress || `${t('cs.loading')}…`) : t(`cs.load.${md}`)}
                </button>))}
            </div>
            {MODES.map((md) => <p key={md} id={`caso-${c.key}-${md}`} className="ayuda">{t(`cs.load.${md}`)}: {t(`cs.loadHelp.${md}`)}</p>)}
          </div>))}
      </section>
    ),
    import: importing
      ? <JournalImport onDone={imported} onCancel={() => { setImporting(false); load() }} temporary={imp.temporary ? temp : null} />
      : (
        <section className="tarjeta">
          <h2 id="panel-titulo">{t(imp.temporary ? 'tmp.importTitle' : 'importJournalTitle')}</h2>
          <p className="ayuda">{imp.temporary
            ? t('tmp.importHelp').replace('{idle}', idleText(temp.idle_minutes)).replace('{hours}', temp.max_hours)
              .replace('{lines}', Number(temp.max_lines_per_import).toLocaleString(language)).replace('{ai}', temp.ai_daily_limit)
            : t('importJournalCard')}</p>
          {imp.blocked === 'hasTemp' && (
            <p className="aviso">⏳ {t('tmp.hasTemp').replace('{name}', temp.company.name)
              .replace('{date}', shortDateTime(temp.company.expires_at, language)).replace('{idle}', idleText(temp.idle_minutes))}{' '}
              <Link to={companyPath(temp.company.id)} className="enlace">{t('tmp.open')} →</Link></p>)}
          {imp.blocked === 'full' && <p className="aviso" role="status">⏳ {t('tmp.full')}</p>}
          {!imp.blocked && <button type="button" onClick={() => setImporting(true)}>📥 {t('importJournalButton')}</button>}
        </section>
      ),
    share: (
      <section className="tarjeta">
        <h2 id="panel-titulo">{t('shareDemo')}</h2>
        <p className="ayuda">{t('shareDemoHelp')}</p>
        <div className="fila">
          <input readOnly value={demoLink} aria-label={t('shareDemo')} onFocus={(e) => e.target.select()} />
          <button type="button" className="secundario"
                  onClick={() => navigator.clipboard?.writeText(demoLink).then(() => setCopied(true))}>
            {copied ? '✓' : t('copy')}
          </button>
        </div>
      </section>
    ),
    usage: <WebUsage />,
  }

  return (
    <div className="inicio">
      <section className="in-hero" aria-labelledby="in-titulo">
        <div className="in-saludo">
          <p className="in-usuario">{isGuest ? `👁 ${t('guestUser')}` : session.user.email}</p>
          <h2 id="in-titulo">{isGuest ? t('demoCompanies') : t('escritorio.hello')}
            {!isGuest && <span className="bo-degradado">{t('escritorio.question')}</span>}</h2>
          <p className="in-intro">{isGuest ? t('guestBanner') : firstTime ? t('escritorio.firstIntro') : t('escritorio.intro')}</p>
        </div>
        <div className="in-cuenta">
          {!isGuest && (
            <button type="button" className="in-pildora" aria-expanded={changingPassword} onClick={() => setChangingPassword(!changingPassword)}>
              <KeyRound {...ICON} /> {t('changePassword')}</button>
          )}
          <button type="button" className="in-pildora" onClick={() => supabase.auth.signOut()}>
            <LogOut {...ICON} /> {isGuest ? t('signUpToCreate') : t('signOut')}
          </button>
        </div>
      </section>
      {changingPassword && <ChangePassword onDone={() => setChangingPassword(false)} />}

      {actions.length > 0 && (
        <ul className="in-acciones" aria-label={t('escritorio.actions')}>
          {actions.map(({ key, Icon, color, off, owner }) => (
            <li key={key}>
              <button type="button" data-accion={key} className={`in-accion${firstTime && key === 'create' ? ' destacada' : ''}`}
                      aria-haspopup="dialog" onClick={() => { setError(''); setPanel(key) }}>
                <span className={`in-ico ${color}`}><Icon {...ICON} /></span>
                <span className="in-accion-texto">
                  <strong>{t(`escritorio.${key}.title`)}</strong>
                  <span>{off ?? t(`escritorio.${key}.text`)}</span>
                </span>
                {firstTime && key === 'create' && <span className="in-chapa">{t('escritorio.start')}</span>}
                {owner && <span className="in-chapa suave">{t('escritorio.owner')}</span>}
                <ArrowRight {...ICON} className="icono-svg in-flecha" />
              </button>
            </li>))}
        </ul>
      )}

      {!isGuest && mine.length > 0 && (
        <section className="in-bloque" aria-labelledby="in-mias">
          <h2 id="in-mias">{t('escritorio.mine')} <span className="in-cuenta-n">{mine.length}</span></h2>
          <ul className="in-empresas">{mine.map(item)}</ul>
        </section>
      )}
      {!isGuest && loaded && mine.length === 0 && !firstTime && <Empty icon="🏢" text={t('noCompanies')} help={t('emptyCompaniesHelp')} />}

      {demos.length > 0 && (
        <section className="in-bloque" aria-labelledby="in-demos">
          <h2 id="in-demos">{t('escritorio.demos')} <span className="in-cuenta-n">{demos.length}</span></h2>
          <p className="ayuda">{t('escritorio.demosHelp')}</p>
          <ul className="in-empresas">{demos.map(item)}</ul>
        </section>
      )}

      {panel && <Panel label={t('escritorio.close')} onClose={() => { setPanel(null); setImporting(false) }}>{panelBody[panel]}</Panel>}

      <ErrorBox error={error} />
    </div>
  )
}

// v0.69.0 · Panel modal propio (no <dialog>): así los avisos de useNotice, que van por encima, siguen viéndose.
// Escape o el fondo lo cierran; el foco entra en el primer campo y vuelve al botón al cerrar.
function Panel({ label, onClose, children }) {
  const box = useRef(null)
  useEffect(() => {
    const before = document.activeElement
    box.current?.querySelector('input:not([readonly]), select, textarea, button:not(.in-cerrar)')?.focus()
    const keys = (e) => { if (e.key === 'Escape') onClose() }
    window.addEventListener('keydown', keys)
    return () => { window.removeEventListener('keydown', keys); before?.focus?.() }
  }, [])   // eslint-disable-line react-hooks/exhaustive-deps
  return (
    <div className="in-fondo" onMouseDown={(e) => { if (e.target === e.currentTarget) onClose() }}>
      <div ref={box} className="in-panel" role="dialog" aria-modal="true" aria-labelledby="panel-titulo">
        <button type="button" className="in-cerrar" aria-label={label} onClick={onClose}><X {...ICON} /></button>
        {children}
      </div>
    </div>
  )
}
