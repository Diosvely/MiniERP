# ADR 0067 · La PyG y el Balance que se explican

- **Fecha:** 2026-12-02
- **Versión:** v0.61.1
- **Estado:** aceptada (Diosvely, 02-12-2026: E1 a E4 del diseño). Segunda parte de la experiencia visual (fase 2).

## Contexto

La v0.61.0 (ADR 0066) llevó al «Resumen de dirección» y a Ratios la forma de contar del tablero de Power BI de
Diosvely. Quedaban sus páginas de la PyG y del Balance, y dos decisiones del diseño anterior: la cifra del descubierto
junto al efectivo (D2) y el color de la variación según su efecto (D4).

En la v0.30.0 se decidió que **la variación no lleva color**: que suba un gasto o un ingreso no es bueno ni malo por sí
solo. Para el Balance sigue valiendo. Para la PyG no: en una cuenta de resultados el efecto de cada variación en el
resultado es objetivo, no una opinión.

## Decisión

1. **PyG** (solo con año anterior y sin compensar):
   - **% sobre ventas** de cada partida, en los dos periodos;
   - **la variación, con el color de su efecto en el resultado** (D4): la PyG va en Haber − Debe, así que una diferencia
     positiva siempre mejora el resultado (▲ verde) y una negativa siempre lo empeora (▼ rojo), sea un ingreso que sube
     o un gasto que baja;
   - **● desviación grande:** al menos 1.000 € **y** el 10 % (E1, los umbrales del tablero de Diosvely; fijos y escritos
     en la leyenda);
   - **la cascada del cambio del resultado**, del resultado del año anterior al de este, en ocho pasos (E2): cifra de
     negocios, aprovisionamientos, personal, otros gastos de explotación, amortización, otras partidas de explotación
     (lo que falta hasta el resultado de explotación), resultado financiero e impuesto (lo que falta hasta el resultado
     del ejercicio). Cuadra siempre; debajo, lo que más empeora y lo que más mejora;
   - **tres márgenes** sobre ventas (E4): bruto, de explotación y neto, con la diferencia en puntos.
2. **Balance** (sin compensar):
   - **«¿Cómo se invierte y cómo se financia?»:** el peso de cada masa a la fecha y, debajo, al cierre anterior (E3);
   - **fondo de maniobra y endeudamiento**, con la zona de Ratios;
   - **✕ en las partidas con un saldo imposible** (el importe en rojo); con solo avisos, el ⚠ de siempre;
   - el sello «cuadrado» ya existía y se queda; **la variación sigue sin color**.
3. **Resumen de dirección:** bajo la tesorería, «Descubiertos en el pasivo» (D2), la suma de los bancos (572 a 575) con
   saldo acreedor de las tarjetas de saldos al revés. La caja negativa no cuenta: es un error y ya resta en el efectivo.
4. **Solo web:** todo sale de lo que ya devuelven `erp.financial_statement`, `erp.fs_line_anomalies` y
   `erp.dashboard_data`. Sin migración.

## Consecuencias

- Ninguna cifra cambia. La PyG y el Balance siguen saliendo de las mismas funciones; lo nuevo son cálculos sobre sus
  filas (`frontend/src/statementStory.js`), probados con las cifras de La Brújula (empresa ficticia).
- El Excel de la PyG gana las dos columnas de % sobre ventas.
- La cascada del cambio usa el mismo dibujo que la del estado de flujos y la del Resumen (`Waterfall.jsx`).
- Pruebas: `frontend/tests/statementStory.test.js` (el % sobre ventas, el efecto de cada variación, la desviación justo
  en los umbrales, la cascada de 5.850 a 5.050, los extremos, los márgenes, las masas, el fondo de maniobra, el
  endeudamiento y los descubiertos).

## Alternativas descartadas

- **Color por efecto también en el Balance:** que suba una deuda puede ser bueno (financia una inversión) o malo; sin
  contexto, el color opinaría.
- **Umbrales de desviación configurables:** más pantallas para un caso de estudio; si hace falta, más adelante.
- **Una barra por partida en la cascada:** con quince partidas no se lee; las pequeñas van juntas en «otras de
  explotación».
- **Una «tesorería neta» (efectivo menos descubiertos):** es una cifra que el Balance no tiene; se enseñan las dos por
  separado.

## Cómo explicarlo

- **En la PyG, el color dice qué le pasa al resultado.** Los gastos van en negativo: si «otros gastos» pasa de
  −9.800 a −8.350, la diferencia es positiva y el resultado mejora, aunque sea un gasto. Por eso sale en verde.
- **Una desviación grande lo es en euros y en %.** 6.450 € más de ventas es mucho dinero, pero solo un 6,4 %: no se marca.
  7.900 € más de aprovisionamientos son un 17,4 %: se marca y hay que mirarlo.
- **La cascada responde a «¿por qué ganamos 800 € menos?».** Empieza en el resultado del año pasado, suma lo que mejoró,
  resta lo que empeoró y llega al de este año. Si no cuadrara, faltaría una partida.
- **El peso de las masas cuenta la historia del Balance.** En La Brújula, el 59 % es patrimonio neto: la empresa es
  sólida. Los problemas no son de solvencia, sino de registro, y por eso las existencias llevan ✕.
