# ADR 0066 · Tableros que cuentan una historia: el «Resumen de dirección» y los Ratios

- **Fecha:** 2026-12-02
- **Versión:** v0.61.0
- **Estado:** aceptada (Diosvely, 02-12-2026). Primera versión de la fase 2 (experiencia visual, P-04).

## Contexto

El Mini ERP ya calculaba todo lo que necesita un tablero de dirección: las cifras con el año anterior a la misma fecha
(ADR 0052), los ratios con su zona de referencia (ADR 0018) y los saldos al revés (ADR 0064). Pero lo enseñaba como
listas de cifras con nombres técnicos («Salud financiera», «Ingresos y gastos de cada mes»).

Diosvely diseñó en Power BI un tablero de la empresa de práctica La Brújula con otra forma de contar:

- cada bloque responde a **una pregunta de negocio** («¿Puede pagar y cómo se financia?», «¿Me puedo fiar de la
  contabilidad?»);
- **una frase resumen** arriba dice lo importante antes que los números;
- **la fórmula de cada ratio, a la vista**: sus dos componentes, la operación y el resultado;
- **la zona de referencia dibujada** y las **alarmas enlazadas** con la alerta que las explica.

## Decisión

Llevar esa forma de contar a dos pantallas que ya existen, sin pantallas ni menús nuevos (piloto):

1. **«Resumen de dirección» por preguntas** (migración 0101). Cuatro tipos de bloque nuevos en el catálogo
   (`erp.dash_widgets.kind`):
   - `headline`: la **frase resumen**. Título según cómo se mueven las ventas y el resultado frente al año anterior
     (cuatro casos), una línea que explica el margen y un aviso si hay errores en los saldos al revés;
   - `waterfall`: la **cascada** de la cifra de negocios al resultado. Lo que no está en los pasos sale como «Otras
     partidas», para que cuadre siempre;
   - `zones`: **cada ratio sobre su zona de referencia** (una banda clara y una marca), con su estado y una lectura si
     está fuera;
   - `trust`: **«¿Me puedo fiar?»**: saldos al revés, errores y la alarma de la prueba ácida mayor que la liquidez.
   La tabla «Salud financiera» sale (la sustituye `zones`); las ventas de cada mes se comparan con el mismo mes del
   año anterior (con una sola serie, las barras también llevan el año anterior, en gris).
2. **Métricas nuevas:** `PURCH` (compras, grupo 60), `INVVAR` (variación de existencias, grupo 61), `FINRES` (resultado
   financiero) y `TAXPL` (impuesto sobre beneficios). `erp.dashboard_data` devuelve además el signo de cada métrica,
   la lectura fuera de zona de los ratios y las tarjetas de saldos al revés de los bloques `trust` y `headline`.
3. **Ratios en tarjetas.** `erp.ratio_defs` gana la pregunta que responde cada ratio, el nombre de sus dos
   componentes, la operación (`÷`, `−` o `×365`; vacía en un importe sin componentes, como el EBITDA) y la lectura por
   encima o por debajo de su zona. La pantalla Ratios enseña una tarjeta por ratio: pregunta, componentes, operación,
   resultado con su estado (✓ dentro, ! fuera), zona y año anterior; en rentabilidad, ▼ si empeora. Al pulsar «Más»,
   lo de siempre (qué significa y su evolución).
4. **Estilo:** los colores del tablero de Diosvely como variables CSS (`--tablero-azul`, `-verde`, `-rojo`, `-ambar` y
   `-banda`), en claro y oscuro con `light-dark()`. El estado nunca va solo en el color. La cascada del estado de flujos
   y la del Resumen comparten el mismo dibujo (`Waterfall.jsx`).

## Consecuencias

- Ninguna cifra cambia: las métricas nuevas salen de las mismas reglas que la PyG (compras + variación de existencias
  + deterioro de existencias, 6931-6933 y 7931-7933, = partida 4; corregido en la v0.61.2, AF-44: la frase solo usa las
  compras y la variación, así que un deterioro de existencias no sale en ella) y la fase 69 sigue comprobando que el Resumen cuadra al céntimo con el Balance, la PyG y los Ratios.
- **La frase separa las compras de la variación de existencias**, porque el ERP trabaja con las cuentas. En La Brújula
  (datos ficticios) cambia el diagnóstico: el margen bruto pasa del 55,0 % al 50,4 % por una regularización de
  existencias imposible (−6.000 €), no por las compras, que bajan del 45,0 % al 44,1 % de las ventas.
- Un tablero nuevo puede usar los bloques nuevos solo con el catálogo.
- Pruebas: fase 85 (un diario pequeño con la misma historia: las métricas nuevas, los 8 bloques, la cascada con «Otras
  partidas», las tarjetas de `trust` y `headline` y los 21 ratios con su pregunta) y fase 69 (el Resumen nuevo). Web:
  la frase con las cifras de La Brújula, palabra por palabra; la cascada que cuadra; la escala de las zonas; la alarma;
  y los componentes de cada tipo de ratio.
- La escala de la barra de zonas va de 0 (o del valor, si es negativo) a 1,5 veces el mayor de valor y zona.

## Alternativas descartadas

- **Escribir la frase con IA:** con los mismos datos podría decir cosas distintas, y en un tablero lo que se afirma
  tiene que poder comprobarse. La IA del Mini ERP explica; no decide lo que dice un informe.
- **Pantallas nuevas («Inicio», «Cuadre»):** el Resumen de dirección y Ratios ya existen. La página de cuadre del Power
  BI no hace falta en el ERP, que es el propio control; lo útil de ella (las reglas del informe y una vista de control
  para Power BI) queda para la v0.61.2.
- **La «tesorería neta» (efectivo menos descubiertos) en las cifras clave:** es una cifra que el Balance no tiene. Se
  queda el efectivo (decisión D2 de Diosvely).
- **Una cascada sin «Otras partidas»:** dejaría pasos «sin identificar» y no cuadraría con el resultado.

## Cómo explicarlo

- **Primero la pregunta, después el número.** «Liquidez general 3,75» no dice nada a quien no sabe qué mide; «¿Cubre
  lo que vence a corto? 3,75, por encima de 1,5–2: posible dinero parado» se entiende solo.
- **Una frase con reglas, no con opiniones.** Si las ventas suben y el resultado baja, dice «Vende más, pero gana
  menos», siempre. Y si la variación de existencias se mueve más que las compras, dice que el margen lo explican las
  existencias: es la diferencia entre mirar partidas y mirar cuentas.
- **La cascada siempre cuadra.** Lo que no tiene paso propio se llama «Otras partidas» y lleva a la PyG. En La Brújula
  son −900 € de un ingreso por arrendamiento con saldo deudor: otra pista de un error.
- **La fórmula a la vista enseña a calcular.** Activo corriente menos existencias, dividido entre pasivo corriente: con
  los importes de la empresa, cualquiera puede rehacer el ratio con la calculadora. Y si la prueba ácida sale mayor
  que la liquidez, la tarjeta avisa: solo pasa con existencias negativas.
