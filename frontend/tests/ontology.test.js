import { describe, expect, it, vi } from 'vitest'
import fs from 'node:fs'
import { fileURLToPath } from 'node:url'
import { createElement } from 'react'
import { renderToStaticMarkup } from 'react-dom/server'
import { GLOSSARY } from '../src/glossary'
import { SOURCES, sourcesFor } from '../src/sources'
import { ALIASES, CHECK_REFS, CONCEPT_SOURCES, NO_NORM, PENDING } from '../src/ontology'
import { aliasValues, keyList, linksValues } from './ontologySql'
import es from '../src/i18n/es'
import Glossary from '../src/components/Glossary'

// Solo los textos en español: sin base de datos ni navegador
vi.mock('../src/i18n', () => ({ useI18n: () => ({ language: 'es', t: (k) => k.split('.').reduce((o, x) => o?.[x], es) ?? k }) }))

const dir = fileURLToPath(new URL('../../database/migrations', import.meta.url))
const read = (f) => fs.readFileSync(`${dir}/${f}`, 'utf8').replace(/\r\n/g, '\n')
// Cada bloque (enlaces, sinónimos, marcas) vale en la última migración que lo escribe: desde la 0156, los enlaces
const files = fs.existsSync(dir) ? fs.readdirSync(dir).filter((f) => f.endsWith('.sql')).sort() : []
const last = (mark) => read(files.filter((f) => read(f).includes(mark)).at(-1))

describe('ontología (v1.21.0, ADR 0131)', () => {
  it('cada concepto tiene su norma o la marca de «sin norma», nunca las dos cosas', () => {
    for (const k of Object.keys(GLOSSARY)) expect((CONCEPT_SOURCES[k]?.length > 0) !== NO_NORM.includes(k), k).toBe(true)
  })
  it('ningún enlace, sinónimo o marca apunta a algo que no existe', () => {
    for (const k of [...Object.keys(CONCEPT_SOURCES), ...NO_NORM, ...PENDING, ...Object.keys(ALIASES)]) expect(GLOSSARY[k], k).toBeDefined()
    for (const [k, list] of Object.entries(CONCEPT_SOURCES)) for (const [source, es, en] of list) {
      expect(SOURCES[source], `${k} → ${source}`).toBeDefined()
      expect(Boolean(es), `${k} → ${source}: artículo en un solo idioma`).toBe(Boolean(en))
    }
  })
  it('ninguna ficha ni comprobación cita la Ley del IVA o la del IGIC sin decir el artículo que toca', () => {
    for (const [k, list] of Object.entries(CONCEPT_SOURCES)) for (const [source, es] of list) {
      if (['liva', 'ley20_1991'].includes(source) && k !== 'fixedAsset') expect(es, `${k} → ${source}`).toBeTruthy()   // la referencia general es la de bienes de inversión
    }
    for (const k of ['tax_quota', 'tax_territory', 'advances_ledger']) expect(Object.keys(CHECK_REFS[k]), k).toEqual(['liva', 'ley20_1991'])
    for (const [k, refs] of Object.entries(CHECK_REFS)) for (const [source, r] of Object.entries(refs)) expect(SOURCES[source] && r.es && r.en, k).toBeTruthy()
  })
  it('las otras palabras van en minúsculas y sin tildes, como compara el buscador', () => {
    for (const a of Object.values(ALIASES).flat()) expect(a).toMatch(/^[a-z0-9 -]+$/)
  })
  it('en Canarias no salen normas del IVA, y fuera no salen las del IGIC', () => {
    const ids = ['liva', 'ley20_1991', 'pgc', 'noexiste']
    expect(sourcesFor(ids, 'canary_islands')).toEqual(['ley20_1991', 'pgc'])
    expect(sourcesFor(ids, 'mainland')).toEqual(['liva', 'pgc'])
    expect(sourcesFor(ids)).toEqual(['liva', 'ley20_1991', 'pgc'])
  })
  it('una fuente del BOE dice cuándo se actualizó el texto, y nunca se comprobó antes de esa fecha', () => {
    for (const [k, s] of Object.entries(SOURCES)) {
      if (s.updated) expect(s.updated <= s.checked, `${k}: el texto oficial cambió después de comprobarlo`).toBe(true)
      else expect(s.issuer !== 'BOE' || k === 'cotizacion2026', k).toBe(true)   // la orden es el diario, no un texto consolidado
    }
  })
  it('el Glosario enseña la norma o la marca', () => {
    const html = renderToStaticMarkup(createElement(Glossary))
    expect(html.match(/class="fuentes"/g)).toHaveLength(Object.keys(CONCEPT_SOURCES).length)
    expect(html.match(/Sin norma:/g)).toHaveLength(NO_NORM.length)
    expect(html.match(/pendiente de validar por Diosvely/g)).toHaveLength(PENDING.length)
  })
  it.skipIf(!files.length)('la base de datos dice lo mismo que src/ontology.js', () => {
    for (const [mark, block] of [['insert into erp.concept_sources', linksValues(CONCEPT_SOURCES)], ['update erp.concepts c set aliases', aliasValues(ALIASES)],
      ['update erp.concepts set no_norm', `no_norm = key in (${keyList(NO_NORM)})`], ['update erp.concepts set pending', `pending = key in (${keyList(PENDING)})`]]) expect(last(mark).includes(block), mark).toBe(true)
  })
  // v1.21.1 (ADR 0132): la página del BOE de la Ley 4/2012 no avisa de que sus arts. 50 a 61 están derogados
  it('ninguna fuente ni concepto cita una norma derogada', () => {
    expect(SOURCES.ley4_2012).toBeUndefined()
    expect(CONCEPT_SOURCES.igic.map(([s]) => s)).toEqual(['ley20_1991', 'dl1_2025'])
  })
  it('dos conceptos distintos no se llaman igual', () => {
    for (const l of ['es', 'en']) { const t = Object.values(GLOSSARY).map((g) => g[l].term); expect(t.filter((x, i) => t.indexOf(x) !== i)).toEqual([]) }
  })
})
