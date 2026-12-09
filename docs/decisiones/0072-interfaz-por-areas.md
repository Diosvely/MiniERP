# ADR 0072 · Una interfaz por áreas: pestañas arriba y cinta

- **Fecha:** 2026-12-04
- **Versión:** v0.63.0
- **Estado:** sustituida en la navegación por el ADR 0081 (v0.70.0, barra lateral); siguen vigentes las áreas, la regla de tamaño y el modo Básico. Antes: aceptada (Diosvely, 04-12-2026: opción B del boceto, «áreas arriba con cinta»; L1 y L8). Solo web, sin
  migración. Primera parte del rediseño; la v0.63.1 traerá el Inicio nuevo, el buscador «Ir a…» y el botón «Nuevo».

## Contexto

El menú lateral en acordeón agrupaba las pantallas en cinco bloques. Contabilidad ya desplegaba diez entradas y
mezclaba asientos, cierre, nóminas, préstamos y subvenciones. Con lo que falta del temario de Administración de
Empresas (cartera de efectos, inversiones, auditoría…), cada bloque iba a crecer hacia abajo sin límite. Además, el
menú ocupaba 220 px de ancho que las tablas contables necesitan.

## Decisión

1. **Las áreas, en pestañas arriba:** Inicio · Contabilidad · Facturación · Tesorería · Impuestos · Gestión
   empresarial · Informes · Aprender · Configuración.
2. **Debajo, una cinta** con las pantallas del área abierta, en **grupos con nombre** (Contabilidad: Registrar ·
   Consultar · Cierre). Solo se ve un área a la vez, así que el menú no crece aunque crezca el ERP.
3. **Regla de tamaño:** como mucho 4 grupos por área y 5 botones por grupo; si un área se pasa, se parte. Una prueba
   lo vigila (`frontend/src/areas.test.js`), y también que cada pantalla esté en una sola área.
4. **Un sitio para cada pantalla** (L1): Balance y PyG viven en Informes; Cierre los enlaza como **acceso directo**
   (↗), sin cambiar de área.
5. **Tesorería:** sus tres pestañas pasan a la cinta (Cuentas y traspasos · Previsión a 13 semanas · Conciliación
   bancaria) y a la dirección (`#/empresa/<id>/treasury/forecast`), así se puede enlazar cada una.
6. **Los tableros y las auditorías** (la antigua barra superior) pasan a la cinta de Informes (Análisis y Auditoría).
7. **Aprender:** el caso completo y los enlaces a los supuestos prácticos y al PGC de estudio.
8. **Configuración:** Accesos y las acciones de la empresa (publicar como demo, borrar).
9. **El modo Básico no esconde nada:** en Básico salen todas las áreas y todas las pantallas; las del modo Auditor,
   atenuadas y con la etiqueta «Auditor», y al pulsarlas se cambia a Auditor y se abre la pantalla. Los tableros salen
   en los dos modos. (Con el menú en acordeón, esconder pantallas se notaba poco; con pestañas desaparecía un área
   entera, Gestión empresarial, y parecía que faltaban Nóminas o Amortizaciones.) Se mantienen las rutas de todas las pantallas, la ruta Área › Pantalla, el panel de la IA y los permisos.
10. **El lema** sigue siendo «Aprende · Analiza · Aporta» (L8).

## Consecuencias

- Las tablas ganan el ancho del antiguo menú lateral.
- En el móvil, las pestañas se deslizan de lado y la cinta se apila.
- Salen `menuAccordion.js` y su prueba; `SCREENS` pasa a `frontend/src/screens.js` y las áreas a `frontend/src/areas.js`.

## Alternativas descartadas

- **Menú lateral solo con las áreas** (opción A del boceto): ordena, pero sigue quitando ancho y, al abrir un área,
  vuelve a crecer hacia abajo.
- **Una cinta de comandos completa, con iconos grandes por acción:** pensada para editar documentos; en un ERP las
  entradas son pantallas, y con texto se leen mejor.
- **Una página de inicio por área con tarjetas:** un clic más para todo; queda como idea si un área crece mucho.

## Cómo explicarlo

- **Como en una hoja de cálculo:** arriba eliges el área (la pestaña) y debajo tienes sus herramientas, en grupos.
- **Ves un área a la vez:** por eso el menú no se vuelve una locura cuando el ERP crece.
- **Cada pantalla vive en un solo sitio;** si hace falta en otro, se pone un acceso directo con ↗.
- **Básico o Auditor:** el mismo ERP con menos o con todo, sin cambiar los permisos.
