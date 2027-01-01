import { useState } from 'react'
import { useI18n } from '../i18n'
import { GLOSSARY } from '../glossary'
import { ALIASES, CONCEPT_SOURCES, NO_NORM, PENDING } from '../ontology'
import Sources from './Sources'
import { BookOpen } from 'lucide-react'
import { ICON } from '../icons'

const norm = (s) => String(s ?? '').normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase()

// PÁGINA GLOSARIO (#/glosario): todos los términos, con buscador, en el idioma elegido, con sus cuentas del PGC
// y su nombre en dos ERP de referencia (el buscador también encuentra por cuenta: «472»).
// v1.21.0: cada término enseña la norma en la que se apoya (o dice que no tiene) y también se encuentra por otras palabras.
// Se abre desde la cabecera o desde cualquier globo ⓘ, con sesión o sin ella.
export default function Glossary() {
  const { t, language } = useI18n()
  const [q, setQ] = useState('')
  const entries = Object.entries(GLOSSARY)
    .map(([id, g]) => ({ id, ...g, ...(g[language] ?? g.es) }))
    .sort((a, b) => a.term.localeCompare(b.term, language))
  const query = norm(q).trim()
  const shown = query ? entries.filter((e) => norm(`${e.term} ${e.def} ${e.bc} ${e.sap} ${(e.pgc ?? []).join(' ')} ${(ALIASES[e.id] ?? []).join(' ')}`).includes(query)) : entries

  return (
    <section className="tarjeta glosario">
      <div className="fila-glosario">
        <button type="button" className="secundario" onClick={() => window.history.back()}>← {t('glossaryBack')}</button>
        <h2><BookOpen {...ICON} /> {t('glossary')}</h2>
      </div>
      <p className="ayuda">{t('glossaryIntro')}</p>
      <label htmlFor="buscar-glosario" className="oculto">{t('search')}</label>
      <input id="buscar-glosario" type="search" placeholder={t('glossarySearch')} value={q} onChange={(e) => setQ(e.target.value)} />
      <p className="ayuda">{t('glossaryCount').replace('{n}', shown.length).replace('{m}', entries.length)}</p>
      <dl>
        {shown.map((e) => (
          <div key={e.id} className="glosario-termino">
            <dt>{e.term}</dt>
            <dd>
              {e.def}
              {e.ex && <span className="globo-ejemplo">{e.ex}</span>}
              <span className="globo-erp">{e.pgc?.length ? `PGC: ${e.pgc.join(', ')} · ` : ''}Business Central: {e.bc} · SAP: {e.sap}</span>
              <Norm id={e.id} term={e.term} />
            </dd>
          </div>
        ))}
      </dl>
    </section>
  )
}

// La norma de un término: su botón 📘 Fuentes, con el artículo, o la marca de «sin norma»
function Norm({ id, term }) {
  const { t } = useI18n()
  const links = CONCEPT_SOURCES[id] ?? []
  const refs = Object.fromEntries(links.filter(([, es]) => es).map(([source, es, en]) => [source, { es, en }]))
  return (
    <span className="glosario-norma">
      {links.length > 0 && <Sources ids={links.map(([source]) => source)} refs={refs} about={term} />}
      {NO_NORM.includes(id) && <small>{t('glossaryNoNorm')}</small>}
      {PENDING.includes(id) && <small>{t('glossaryPending')}</small>}
    </span>
  )
}
