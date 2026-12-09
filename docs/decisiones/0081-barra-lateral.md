# ADR 0081 · Barra lateral plegable, con una sola área abierta

- **Fecha:** 2026-12-09
- **Versión:** v0.70.0
- **Estado:** aceptada (Diosvely, 09-12-2026: «opción A, barra lateral plegable», tras comparar capturas del acordeón
  de la v0.62, las pestañas de la v0.63 y dos maquetas). Sustituye a la parte de navegación del ADR 0072. Solo web.

## Contexto

En la v0.63.0 (ADR 0072) el menú lateral en acordeón se cambió por pestañas arriba y una cinta debajo. El acordeón
fallaba por **lo que llevaba dentro** (Contabilidad tenía 10 pantallas con subtítulo y mezcladas), no por estar a la
izquierda. La reordenación por áreas lo arregló, pero las pestañas trajeron otros problemas:

- dos filas de menú siempre (unos 170 px) antes de llegar al contenido;
- las 9 áreas no caben: a 1.440 px, en el Inicio, «Configuración» sale cortada; en el móvil solo se ven dos y media y
  nada avisa de que hay más a la derecha;
- en el móvil la cinta se apila y ocupa casi toda la primera pantalla;
- el nombre del grupo va debajo de los botones, grupos de un solo botón repiten el nombre («Cobros y pagos › Cobros y
  pagos») y los accesos ↗ duplican pantallas.

Los programas de gestión que se revisaron (sin nombrarlos, regla del proyecto) han ido hacia una lista vertical de
áreas a la izquierda, plegable, con un buscador «ir a» y un botón para crear desde cualquier sitio; en el móvil, un
cajón lateral y una barra abajo.

## Decisión

1. **Barra lateral a la izquierda** (248 px) con las áreas de trabajo en lista; **solo se despliega una**, la de la
   pantalla abierta. Pulsar otra área la despliega sin cambiar de pantalla. Aprender y Configuración, abajo.
2. **Se pliega a una columna de iconos** (68 px) con «Plegar menú»; se recuerda en este navegador
   (`erp-menu-plegado`). Plegada, pulsar un área abre su primera pantalla.
3. **Arriba de la barra:** la empresa (al pulsarla se vuelve a la lista para cambiar de empresa), **«Ir a una
   pantalla…»** (también con Ctrl K / ⌘ K) y **«+ Nuevo»** (Asiento, Factura, Cliente o proveedor, Cobro o pago; solo
   si se puede escribir).
4. **Abajo de la barra:** Básico / Auditor y «Plegar menú».
5. **Sin accesos ↗:** el Balance y la PyG solo están en Informes. **El título de un grupo solo sale si tiene más de un
   botón**, y va encima.
6. **Móvil (< 900 px):** una línea arriba (☰, empresa con Área › Pantalla, lupa) y una **barra abajo**: Inicio ·
   Diario · **+** · Informes · Menú. «Menú» abre la misma barra lateral en un cajón.
7. Se mantienen las áreas y la regla de tamaño de `areas.js` (4 grupos × 5 botones), las rutas, los permisos, el modo
   Básico que no esconde nada y el panel de la IA.
8. «Ir a…» es un `<dialog>` modal: no crea nada, así que no compite con los avisos de `useNotice` (ADR 0080).

## Consecuencias

- Sale `AreaNav.jsx`; entran `SideNav.jsx`, `GoTo.jsx` y `src/sidebar.js`. Lo que decide qué sale (títulos de grupo,
  «Ir a…», «+ Nuevo», barra del móvil) está en `src/areas.js` y lo prueba `src/areas.test.js`.
- La cabecera de la empresa (volver, nombre, modo) pasa a la barra; arriba queda el logo, como en el Inicio.
- Abierta, la barra quita 248 px a las tablas; plegada, 68 px.

## Alternativas descartadas

- **Pestañas retocadas** (cabecera en una fila y cinta en una línea): menos cambio, pero la línea se vuelve a llenar
  al crecer el ERP y en el móvil las pantallas quedan escondidas a la derecha.
- **Volver al acordeón de la v0.41:** subtítulos y bloques mezclados; era lo que fallaba.
- **Solo añadir el buscador y el botón Nuevo:** no arregla el móvil ni las áreas que no caben.

## Cómo explicarlo

- **Como el índice de un libro:** a la izquierda, los capítulos (áreas); solo se abre el capítulo en el que estás.
- **Si molesta, se pliega:** quedan los iconos y la tabla gana casi todo el ancho.
- **Si sabes adónde vas, escríbelo:** Ctrl K y «diario», «IVA» o «balance».
- **En el móvil, lo de cada día abajo** (Inicio, Diario, Nuevo, Informes) y todo lo demás en «Menú».
