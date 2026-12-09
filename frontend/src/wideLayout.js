// PANTALLA ANCHA (v0.41.1; v0.71.0, ADR 0082): en el PC (≥ 1320 px) las tarjetas pequeñas seguidas se colocan lado a lado.
// La regla vive aquí y no en el CSS porque el CSS no sabe preguntar «¿la siguiente también es pequeña?» ni «¿cuánto
// mide?» (:has() no se puede anidar).
//
// v0.71.0 · Antes se emparejaban a ciegas y un formulario corto quedaba junto a una lista larga con un hueco blanco
// debajo (Cobros y pagos, Facturas, Terceros…). Ahora se mira la altura de las dos, medidas a todo el ancho:
//   · parecidas (la alta mide como mucho 1,6 veces la baja)    → «mitad» y «mitad»: dos columnas iguales
//   · la PRIMERA mucho más baja (formulario + lista)            → «panel» y «junto-panel»: la primera en una columna
//     estrecha que se queda fija al bajar y la segunda con el resto del ancho
//   · la SEGUNDA mucho más baja                                 → ninguna: las dos a todo el ancho, una debajo de otra
// Una tarjeta con la clase «ancho» (Ratios, por ejemplo) nunca se empareja.

// Lo que hace ancha a una tarjeta: una tabla, un gráfico, los indicadores, las líneas de un asiento o los pasos del cierre
export const WIDE_CONTENT = 'table, svg, .kpis, .lineas, .pasos-cierre, .linea, .inicio-empresa, .ratio-tarjetas'
export const SIMILAR = 1.6

// halves: [true, true, false, true, true, true] → cuáles van a media anchura: [true, true, false, true, true, false]
// De izquierda a derecha y por parejas: una pequeña sin pareja se queda a todo el ancho.
export function pairHalves(halves) {
  const out = halves.map(() => false)
  for (let i = 0; i < halves.length - 1; i++) {
    if (halves[i] && halves[i + 1]) { out[i] = true; out[i + 1] = true; i++ }
  }
  return out
}

// Con las alturas: la colocación de cada hijo ('mitad' | 'panel' | 'junto-panel' | null)
export function layoutPairs(halves, heights) {
  const pairs = pairHalves(halves)
  const out = halves.map(() => null)
  for (let i = 0; i < pairs.length - 1; i++) {
    if (!pairs[i]) continue
    const a = heights[i] || 0, b = heights[i + 1] || 0
    const low = Math.max(1, Math.min(a, b))
    if (Math.max(a, b) / low <= SIMILAR) { out[i] = 'mitad'; out[i + 1] = 'mitad' }
    else if (a < b) { out[i] = 'panel'; out[i + 1] = 'junto-panel' }
    i++
  }
  return out
}

const KINDS = ['mitad', 'panel', 'junto-panel']

// Marca los hijos de la zona de contenido con su colocación. Se miden a todo el ancho (sin clases) para que el
// resultado no dependa de la colocación anterior.
export function markHalves(container) {
  if (!container) return
  const kids = [...container.children]
  const halves = kids.map((el) => el.classList.contains('tarjeta') && !el.classList.contains('ancho') && !el.querySelector(WIDE_CONTENT))
  kids.forEach((el) => el.classList.remove(...KINDS))
  const heights = kids.map((el, i) => (halves[i] ? el.getBoundingClientRect().height : 0))
  layoutPairs(halves, heights).forEach((kind, i) => { if (kind) kids[i].classList.add(kind) })
}
