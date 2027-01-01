# ADR 0131 · Cada concepto, con su norma

- **Fecha:** 2027-01-01
- **Versión:** v1.21.0 (migración 0155; `frontend/src/ontology.js`)
- **Estado:** aceptada (diseño aprobado por Diosvely el 2027-01-01). Los textos de los 12 conceptos nuevos están pendientes de validar por Diosvely

## Contexto

El ERP ya tenía las piezas de una ontología: conceptos, operaciones, comprobaciones y fuentes oficiales. Pero 44 de los 70 conceptos y 20 de las 25 comprobaciones no llegaban a ninguna norma. Si Lopi recorriera ese camino hoy, casi siempre acabaría en un callejón.

## Decisión

1. **Una tabla de enlaces, `erp.concept_sources`:** concepto, fuente y artículo. Un mismo texto legal sirve a muchos conceptos, cada uno con su artículo, y por eso el artículo va en el enlace y no en la fuente.
2. **Lo que no tiene norma, lo dice.** 26 conceptos y 6 comprobaciones llevan la marca `no_norm`. Una prueba exige que todo tenga norma o marca, y nunca las dos cosas.
3. **Cada fuente sabe si es del IVA o del IGIC.** `erp.concept_norms(concepto, empresa)` solo da las del territorio de la empresa.
4. **Dos fechas por ley:** cuándo la comprobó el ERP y cuándo se actualizó el texto oficial. Si la segunda es posterior, la prueba falla.
5. **Otras palabras** (`aliases`) en conceptos y operaciones, para encontrar «abogado» aunque el término sea «retención».
6. **Lopi no cambia.** Ninguna de sus consultas lee estas tablas, y una prueba lo vigila. Cambiarlo ahora obligaría a repetir desde cero su examen, que está a medias.

## Cómo se ha comprobado cada norma

Los artículos se han leído el 01-01-2027 en el texto consolidado del BOE. Seis leyes se habían actualizado en noviembre de 2026, después de la última comprobación del ERP. En los artículos que se usan había cambiado esto:

| Artículo | Qué cambia | ¿Afecta al ERP? |
|---|---|---|
| Ley del IVA, art. 91 | Desde el 1-12-2026 incluye los pisos turísticos en el tipo reducido, y retoca obras en viviendas y vivienda protegida | No: ningún caso del ERP vende eso con IVA, y el tipo de cada factura lo elige el usuario |
| Ley del IRPF, art. 101.11 | Pagos fraccionados de los autónomos desde 2027 | No: el ERP no los calcula |
| Reglamento del IRPF, art. 85.3 | Desde el 1-1-2027, rebaja la retención de los sueldos de menos de 23.171,89 € | En 2026, no. Para 2027 faltan los parámetros (AF-87) y, sin ellos, el ERP no calcula |
| Reglamento del IRPF, arts. 93 y 94 | Retención en planes de ahorro | No se usan |

Las citas del PGC son del general (RD 1514/2007). El de PYMES numera distinto: los impuestos sobre beneficios son su norma 15.ª y las provisiones, la 17.ª.

## Alternativas descartadas

- **Poner la norma dentro del texto de cada concepto.** No se puede enlazar ni comprobar, y envejece sin que nadie lo note.
- **Una base de datos de grafos.** Con 82 conceptos y 84 enlaces, una tabla basta y no añade nada que mantener.
- **Hacerlo a la vez que Lopi.** Si su nota cambiara, no se sabría si es por los datos o por el asistente.

## Consecuencias y límites

- En 24 conceptos, alguna fuente no lleva artículo propio: viene de sus operaciones y comprobaciones, y se enseña la referencia general de la fuente.
- Un enlace dice dónde se regula algo, no que el ERP lo cumpla entero.
- La fecha del texto oficial se pone a mano al volver a comprobar. El ERP no consulta el BOE.

## Cómo explicarlo

> «Una ontología es un mapa: qué significa cada cosa y con qué se conecta. En mi ERP, cada concepto llega hasta la ley que lo regula, con su artículo y su enlace. Y si algo no tiene ley detrás, porque es una técnica de gestión, lo dice.
>
> Lo hice antes de que el asistente de IA lo usara. Primero el mapa completo y comprobado; después, quien lo recorre.»
