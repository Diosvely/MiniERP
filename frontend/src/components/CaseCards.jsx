import { useState } from 'react'
import { BookOpen, BriefcaseBusiness, Cog, FlaskConical, HardHat, Hotel, Package, Printer, ShoppingBasket } from 'lucide-react'
import { useI18n } from '../i18n'
import { ICON } from '../icons'
import { MODES, casePhoto, splitTitle } from '../cases'

// v1.15.0 · Casos completos como tarjetas verticales: foto, nombre, texto corto con «Leer más» y los dos modos de carga.
// Un caso sin foto (uno nuevo en la base de datos) enseña el icono de su sector.
const SECTOR = { taller_atlantico: Cog, salsas_laurisilva: FlaskConical, imprenta_tabaiba: Printer, tajinaste_rojo: ShoppingBasket,
  cardon_azul: Hotel, malpais_cosmetica: Package, jable_oscuro: HardHat, mareta_alta: BriefcaseBusiness }

export default function CaseCards({ cases, loadingCase, loadingProgress, onLoad }) {
  const { t, language } = useI18n()
  const [open, setOpen] = useState(null)   // el caso con el texto entero: uno a la vez
  return (
    <section className="tarjeta casos-panel">
      <h2 id="panel-titulo">{t('cs.cardTitle')}</h2>
      <p className="ayuda">{t('cs.cardHelp')}</p>
      <ul className="casos-modos">
        {MODES.map((md) => <li key={md} id={`caso-modo-${md}`}><strong>{t(`cs.load.${md}`)}:</strong> {t(`cs.loadHelp.${md}`)}</li>)}
      </ul>
      <ul className="casos-rejilla">
        {cases.map((c) => (
          <CaseCard key={c.key} item={c} open={open === c.key} onToggle={() => setOpen(open === c.key ? null : c.key)}
                    title={language === 'en' ? c.title_en : c.title} text={language === 'en' ? c.description_en : c.description}
                    loadingCase={loadingCase} loadingProgress={loadingProgress} onLoad={onLoad} />))}
      </ul>
    </section>
  )
}

function CaseCard({ item, title, text, open, onToggle, loadingCase, loadingProgress, onLoad }) {
  const { t } = useI18n()
  const [noPhoto, setNoPhoto] = useState(false)
  const { name, subtitle } = splitTitle(title)
  const photo = casePhoto(item.key)
  const Icon = SECTOR[item.key] ?? BookOpen
  return (
    <li className={`caso${open ? ' abierto' : ''}`}>
      <div className="caso-foto">
        {photo && !noPhoto
          ? <img src={photo} alt="" width="720" height="480" loading="lazy" onError={() => setNoPhoto(true)} />
          : <Icon {...ICON} size={52} strokeWidth={1.5} />}
      </div>
      <div className="caso-cuerpo">
        <h3>{name}</h3>
        {subtitle && <p className="caso-lema">{subtitle}</p>}
        <p id={`caso-texto-${item.key}`} className="caso-texto">{text}</p>
        <button type="button" className="enlace caso-mas" aria-expanded={open} aria-controls={`caso-texto-${item.key}`}
                aria-label={`${t(open ? 'cs.readLess' : 'cs.readMore')}: ${name}`} onClick={onToggle}>{t(open ? 'cs.readLess' : 'cs.readMore')}</button>
        <div className="caso-botones">
          {MODES.map((md) => (
            <button key={md} type="button" className={md === 'full' ? '' : 'secundario'} disabled={Boolean(loadingCase)}
                    aria-describedby={`caso-modo-${md}`} onClick={() => onLoad(item.key, md)}>
              {loadingCase === `${item.key}/${md}` ? (loadingProgress || `${t('cs.loading')}…`) : t(`cs.load.${md}`)}
            </button>))}
        </div>
      </div>
    </li>
  )
}
