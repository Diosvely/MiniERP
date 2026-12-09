# ADR 0082 · Pantalla ancha: colocación según la altura de las tarjetas

- **Fecha:** 2026-12-09
- **Versión:** v0.71.0
- **Estado:** aceptada (Diosvely, 09-12-2026: «Mezcla por tipo de pantalla», tras ver capturas de las 40 pantallas a
  1366 y 1920 px y dos maquetas). Sustituye a la regla de parejas y al tope de 1.600 px de la v0.41.1. Solo web.

## Contexto

Desde la v0.41.1, en pantallas de 1320 px o más, dos tarjetas seguidas sin tabla se ponían lado a lado a medias, y el
conjunto tenía un tope de 1.600 px. En el portátil y en un monitor de 1920 px eso dejaba huecos:

- un formulario corto junto a una lista larga (Cobros y pagos, Facturas, Terceros, Configurar impuestos, Nóminas) dejaba
  un hueco blanco bajo el formulario;
- en Ratios, la cabecera (ejercicio y leyenda) iba junto al grupo Liquidez y debajo quedaba vacío;
- con 1920 px, el tope de 1.600 px dejaba unos 160 px vacíos a cada lado;
- el Inicio de la empresa usaba la clase `inicio`, la misma que «Mis empresas» (v0.69.0), y heredaba su tope de
  1.120 px y su columna única;
- las tablas de concepto + importe se estiraban y el importe quedaba lejos de su concepto.

Se probaron dos maquetas: **A** (todo apilado a todo el ancho) y **B** (panel estrecho y fijo a la izquierda). A estira
los formularios largos en 1920 px; B deja estrechas las tablas anchas.

## Decisión

1. **Colocación según la altura**, medida a todo el ancho (`src/wideLayout.js`, `layoutPairs`):
   - dos tarjetas pequeñas de altura parecida (la alta ≤ 1,6 veces la baja) → `mitad` + `mitad` (6 + 6 de 12 columnas);
   - la primera mucho más baja (formulario + lista) → `panel` + `junto-panel` (4 + 8; 3 + 9 desde 1700 px). El panel se
     queda fijo al bajar (`position: sticky`);
   - la segunda mucho más baja → las dos a todo el ancho;
   - una tarjeta con la clase `ancho`, o con tabla, gráfico, indicadores o ratios, nunca se empareja.
2. **Sin tope de ancho** en la empresa; los párrafos siguen a ~90 caracteres y las tablas de 3 columnas o menos a 760 px
   (900 px todas las de la Memoria).
3. **Ratios** a todo el ancho por grupo: 2 por fila desde 700 px de contenido y 4 desde 1300 px.
4. **El Inicio de la empresa tiene su clase propia** (`inicio-empresa`): indicadores en una fila de 5; ruta y accesos
   rápidos (2 × 2) a la izquierda; últimos movimientos a la derecha.
5. El móvil (< 900 px) no cambia: una columna.

## Consecuencias

- Una pantalla nueva sigue la regla sin retoques: si pone un formulario antes de una lista, sale el panel fijo.
- La colocación se recalcula cuando la pantalla carga datos y al cambiar el tamaño de la ventana.
- El panel fijo tiene su propio desplazamiento si es más alto que la ventana.

## Cómo explicarlo

Como en una mesa de trabajo: si tienes una ficha pequeña y un listado largo, no los pones uno al lado del otro a partes
iguales; la ficha va a un lado, estrecha y siempre a mano, y el listado ocupa el resto de la mesa. Si son dos fichas
del mismo tamaño, van juntas a la par. Y lo que es para leer (los ratios, los informes) se extiende a lo ancho.

## Alternativas descartadas

- **A para todo** (apilado): formularios de 1.600 px de ancho, campos estirados y más scroll.
- **B para todo** (panel fijo): las tablas anchas (Sumas y saldos, Balance) se quedan con ~650 px en el portátil.
