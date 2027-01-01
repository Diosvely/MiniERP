// ONTOLOGÍA → SQL: las filas de la migración 0155, desde src/ontology.js. ontology.test.js comprueba que coinciden.
// Para regenerarlas, desde la carpeta frontend:
//   node -e "import('./tests/ontologySql.js').then(async m => console.log(m.linksValues((await import('./src/ontology.js')).CONCEPT_SOURCES)))"
const q = (v) => (v == null ? 'null' : `'${String(v).replace(/'/g, "''")}'`)

// Un enlace: (concept, sort, source, ref, ref_en)
export const linksValues = (links) => Object.entries(links)
  .flatMap(([concept, list]) => list.map(([source, ref, refEn], i) => `(${[q(concept), i + 1, q(source), q(ref), q(refEn)].join(', ')})`)).join(',\n')

// Otras palabras: (concept, aliases)
export const aliasValues = (aliases) => Object.entries(aliases).map(([k, list]) => `(${q(k)}, ${q(`{${list.map((a) => `"${a}"`).join(',')}}`)}::text[])`).join(',\n')

export const keyList = (keys) => keys.map(q).join(', ')
