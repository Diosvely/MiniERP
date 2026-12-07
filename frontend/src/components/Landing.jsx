import { useState } from 'react'
import { supabase } from '../supabase'
import { useI18n } from '../i18n'
import { useNotice } from '../notice'
import ErrorBox from './ErrorBox'
import Turnstile, { CAPTCHA_KEY } from './Turnstile'
import {
  BarChart3, Bot, BriefcaseBusiness, Calculator, CircleCheck, CirclePlay, Code2, Eye, LayoutDashboard,
  MailCheck, SearchCheck, Upload,
} from 'lucide-react'
import { ICON } from '../icons'
import { FEATURES, LINKEDIN, REPO, YOUTUBE } from '../landing'
import LandingCharts from './LandingCharts'
import InvoiceTrip from './InvoiceTrip'
import { useTheme } from '../useTheme'

const MIN_PASSWORD = 8   // el mismo mínimo que "Cambiar contraseña"
const FEATURE_ICONS = { accounting: Calculator, reports: BarChart3, dashboards: LayoutDashboard, ai: Bot,
  trace: SearchCheck, import: Upload }

// PANTALLA DE ENTRADA (sin sesión). v0.66.2: sin etiqueta sobre el título, una frase corta y la acción principal en la
// primera pantalla; la captura real de la app (sin ventana dibujada); la firma «El recorrido de una factura»; un solo acento.
// v0.66.1: portada clara como el boceto; el título es el h1; a la derecha, la vista de
// la app hecha con código (ProductPreview) y, debajo del título, el acceso. v0.66.0: el acceso (entrar, crear cuenta, invitado y CAPTCHA) va arriba, junto al título,
// como en las aplicaciones; debajo, las áreas, «Lo que vas a ver» (4 gráficos de muestra), cómo se aprende, la banda y el pie.
// v0.59.3: portada con la demo arriba y una captura de la aplicación (empresa sintética, datos
// ficticios), las 6 funciones, «Cómo se aprende aquí» junto al acceso (v0.60.9, H-19), una banda final y el pie con los enlaces del autor.
// La lógica de entrar, crear cuenta, invitado y CAPTCHA es la de v0.26.0 / v0.28.0; solo cambia que el alta y el error
// del invitado se confirman en el cuadro de diálogo (v0.59.1).
export default function Landing() {
  const { t, language } = useI18n()
  const notice = useNotice()
  const [tab, setTab] = useState('signin')       // 'signin' | 'signup'
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [show, setShow] = useState(false)        // mostrar la contraseña
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [sent, setSent] = useState(false)        // cuenta creada: falta confirmar el correo
  // CAPTCHA (Turnstile): un token por intento. Sin clave configurada no se pide.
  const [token, setToken] = useState(null)
  const [round, setRound] = useState(0)          // al cambiar, el widget pide un token nuevo
  const waiting = Boolean(CAPTCHA_KEY) && !token
  const captcha = CAPTCHA_KEY ? { captchaToken: token } : undefined
  const used = () => setRound((r) => r + 1)
  const fromLink = new URLSearchParams(window.location.search).has('demo')   // llegó con ?demo

  const reset = (next) => { setTab(next); setError(''); setSent(false); setShow(false) }

  // Invitado: sesión anónima de Supabase, solo puede ver las empresas demo
  async function guest() {
    setError(''); setBusy(true)
    const { error } = await supabase.auth.signInAnonymously({ options: captcha })
    setBusy(false); used()
    if (error) notice.error(error, { before: t('landingGuestFailed') })
  }

  async function submit(e) {
    e.preventDefault()
    setError('')
    if (tab === 'signup' && password.length < MIN_PASSWORD) return setError(t('passwordShort'))
    setBusy(true)
    if (tab === 'signin') {
      const { error } = await supabase.auth.signInWithPassword({ email, password, options: captcha })
      setBusy(false); used()
      if (error) setError(error.message)
      return
    }
    const { data, error } = await supabase.auth.signUp({ email, password, options: captcha })
    setBusy(false); used()
    if (error) return notice.error(error, { before: t('landingSignUpFailed') })
    // Con la confirmación por correo activada, Supabase no abre sesión hasta que se pulsa el enlace
    if (!data.session) {
      setSent(true); setPassword('')
      notice.success({ title: t('landingAccountCreated'),
        lines: [t('landingCheckEmail').replace('{e}', email), t('landingCheckEmailHelp')] })
    }
  }

  const long = password.length >= MIN_PASSWORD
  const demoButton = (autoFocus, label = 'viewDemo') => (
    <button type="button" className={fromLink ? 'boton-demo resaltado' : 'boton-demo'} autoFocus={autoFocus && fromLink}
            disabled={busy || waiting} onClick={guest}><Eye {...ICON} /> {t(label)}</button>
  )

  const theme = useTheme()   // v0.66.2 · la captura sigue al tema elegido con el botón
  const title = t('landingTitle'), accent = t('landingTitleAccent')
  const cut = title.indexOf(accent)

  return (
    <div className="entrada">
      {/* ---------- Portada (v0.66.0): el acceso arriba, como en las aplicaciones; lo demás, debajo ---------- */}
      <section className="portada-hero" aria-labelledby="portada-titulo">
        <div className="portada-texto">
          <h1 id="portada-titulo">
            {cut < 0 ? title : <>{title.slice(0, cut)}<span className="acento">{accent}</span>{title.slice(cut + accent.length)}</>}
          </h1>
          <p className="entrada-sub">{t('landingLead')} <span className="portada-hechos">{t('landingFacts')}</span></p>
          <div className="portada-acciones">
            {demoButton(true, 'landingExplore')}
            <a className="enlace-video" href={YOUTUBE} target="_blank" rel="noopener noreferrer"><CirclePlay {...ICON} /> {t('landingVideo')}</a>
          </div>
        </div>

        <section id="acceso" className="tarjeta entrada-acceso" aria-labelledby="acceso-titulo">
          <h2 id="acceso-titulo">{t('landingAccessTitle')}</h2>
          <p className="ayuda">{t('landingAccessHelp')}</p>
          <div className="pestanas-acceso" role="tablist" aria-label={t('login')}>
            {['signin', 'signup'].map((k) => (
              <button key={k} type="button" role="tab" id={`tab-${k}`} aria-selected={tab === k} aria-controls="panel-acceso"
                      className={tab === k ? 'activa' : ''} onClick={() => reset(k)}>
                {t(k === 'signin' ? 'landingSignIn' : 'landingSignUp')}
              </button>
            ))}
          </div>

          {sent ? (
            <div id="panel-acceso" role="tabpanel" aria-labelledby="tab-signup" className="enviado">
              <p className="exito"><MailCheck {...ICON} /> {t('landingCheckEmail').replace('{e}', email)}</p>
              <p className="ayuda">{t('landingCheckEmailHelp')}</p>
              <button type="button" className="secundario" onClick={() => reset('signin')}>{t('landingSignIn')}</button>
            </div>
          ) : (
            <form id="panel-acceso" role="tabpanel" aria-labelledby={`tab-${tab}`} onSubmit={submit}>
              <label htmlFor="acceso-email">{t('email')}</label>
              <input id="acceso-email" type="email" autoComplete="email" required value={email}
                     onChange={(e) => setEmail(e.target.value)} />

              <label htmlFor="acceso-password">{t('landingPassword')}</label>
              <div className="campo-password">
                <input id="acceso-password" type={show ? 'text' : 'password'} required value={password}
                       autoComplete={tab === 'signin' ? 'current-password' : 'new-password'}
                       aria-describedby={tab === 'signup' ? 'requisitos-password' : undefined}
                       onChange={(e) => setPassword(e.target.value)} />
                <button type="button" className="secundario" aria-pressed={show} onClick={() => setShow(!show)}>
                  {show ? t('landingHide') : t('landingShow')}
                </button>
              </div>
              {tab === 'signup' && (
                <p id="requisitos-password" className={long ? 'requisito ok' : 'requisito'}>
                  {long ? '✓' : '○'} {t('landingPasswordRule').replace('{n}', MIN_PASSWORD)}
                </p>
              )}

              <button type="submit" disabled={busy || waiting}>
                {busy ? `${t('loadingData')}…` : t(tab === 'signin' ? 'signIn' : 'landingCreate')}
              </button>
              <ErrorBox error={error} />
            </form>
          )}
          {/* CAPTCHA de Cloudflare: un solo widget para entrar, crear cuenta y el invitado */}
          <Turnstile onToken={setToken} resetKey={round} language={language} />
          {waiting && <p className="ayuda captcha-espera" role="status">{t('captchaWaiting')}</p>}
        </section>
        {/* v0.66.2 · el producto real: captura de la app (empresa sintética), sin marco de navegador dibujado */}
        <figure className="portada-captura">
          <img src={theme === 'dark' ? '/portada-tablero-dark.webp' : '/portada-tablero-light.webp'} width="1626" height="729"
               alt={t('landingShotAlt')} fetchPriority="high" />
          <figcaption>{t('landingShotCaption')}</figcaption>
        </figure>
      </section>

      {/* ---------- La firma (v0.66.2): el recorrido de una factura ---------- */}
      <section id="recorrido" className="portada-seccion" aria-labelledby="recorrido-titulo">
        <h2 id="recorrido-titulo">{t('landingTrip.title')}</h2>
        <p className="entrada-sub">{t('landingTrip.text')}</p>
        <InvoiceTrip />
      </section>

      {/* ---------- Funciones ---------- */}
      <section id="funciones" className="portada-seccion" aria-labelledby="funciones-titulo">
        <h2 id="funciones-titulo">{t('landingFeaturesTitle')}</h2>
        <ul className="portada-funciones">
          {FEATURES.map((k) => {
            const Icon = FEATURE_ICONS[k]
            return (
              <li key={k}>
                <strong><Icon size={18} strokeWidth={1.75} aria-hidden="true" /> {t(`landingFeature.${k}.title`)}</strong>
                <span>{t(`landingFeatureShort.${k}`)}</span>
              </li>
            )
          })}
        </ul>
      </section>

      {/* ---------- Lo que vas a ver (v0.66.0) ---------- */}
      <section id="graficos" className="portada-seccion" aria-labelledby="graficos-titulo">
        <div className="portada-intro">
          <div>
            <h2 id="graficos-titulo">{t('landingSeeTitle')}</h2>
            <p className="entrada-sub">{t('landingSeeSub')}</p>
          </div>
          <div>
            <ul className="portada-lista">
              {(t('landingSeeList') || []).map((x) => <li key={x}><CircleCheck size={18} aria-hidden="true" /> {x}</li>)}
            </ul>
          </div>
        </div>
        <LandingCharts />
      </section>

      {/* ---------- Banda final ---------- */}
      <section className="portada-banda" aria-labelledby="banda-titulo">
        <div>
          <h2 id="banda-titulo">{t('landingBandTitle')}</h2>
          <p>{t('landingDemoHelp')}</p>
        </div>
        {demoButton(false)}
      </section>

      {/* ---------- Pie ---------- */}
      <footer className="entrada-pie">
        <p className="portada-marca">MiniERP <span>{t('landingTagline')}</span></p>
        <p>{t('landingAbout')}</p>
        <nav className="pie-enlaces" aria-label={t('landingLinks')}>
          <a href={REPO} target="_blank" rel="noopener noreferrer"><Code2 {...ICON} /> GitHub</a>
          <a href={LINKEDIN} target="_blank" rel="noopener noreferrer"><BriefcaseBusiness {...ICON} /> LinkedIn</a>
          <a href={YOUTUBE} target="_blank" rel="noopener noreferrer"><CirclePlay {...ICON} /> YouTube</a>
        </nav>
        <p>Diosvely Pérez Arteaga</p>
      </footer>
    </div>
  )
}
