# ADR 0086 · Costes IV: el margen de contribución, el punto muerto y la clasificación fijo / variable

- **Fecha:** 2026-12-13
- **Versión:** v0.75.0 (migración 0114, pruebas fase 98)
- **Estado:** aceptada (diseño v0.75.0 de 13-12-2026; puntos de Control AF-74 a AF-77 sobre la v0.74.0). Cuarta capa
  del plan de costes, sobre los ADR 0083, 0084 y 0085. La regla por defecto fuera de fábrica (AF-77) es un criterio de
  gestión, sin norma oficial: **aprobada por Diosvely el 13-12-2026** (Control, AF-77). v0.76.0 (ADR 0087): AF-78 y
  AF-79.

## Contexto

Las capas 1 a 3 dicen cuánto cuesta una caja (real y estándar) y por qué. Falta la pregunta del gerente: **qué producto
conviene vender** y **cuántas cajas hay que vender para no perder**. La visión de Diosvely va más lejos: ir de cada
partida hasta su origen y, más adelante, **pronosticar el cierre** (el día 15, cómo acabará el mes). Para eso toda la PyG
tiene que estar clasificada en fija y variable, y hace falta un simulador: es la semilla del pronóstico. El caso sigue
con **marzo de 2026** de la v0.74.0, sin datos nuevos.

## Decisión

1. **Clasificación fijo / variable por cuenta y empresa** (`erp.expense_behaviour`), con una regla por defecto
   (`erp.expense_behaviour_defaults`) que se cambia cuenta a cuenta; gana el prefijo más largo:
   - **fábrica:** materiales (60) y suministros (628: agua, energía), variables; mano de obra (64), amortización (68) y
     seguros (625), fijos; lo demás, variable (como en la capa 3); desde la v0.76.0 (AF-79), también el alquiler de la
     nave (621), fijo;
   - **administración y venta:** fijo, salvo lo que depende de las ventas: los portes (624), variables. La gestoría
     (623) queda fija. Las comisiones de agentes también van a la 623 (PGC): para que salgan variables, se marca su
     subcuenta.
   El parte del mes toma esta clasificación para cada coste que no diga si es fijo o variable. Al cambiarla
   (`erp.save_expense_behaviour`), **los meses en borrador se vuelven a marcar**; los cerrados no cambian.
2. **Coste variable unitario estándar** = materiales de la ficha + la parte variable de la tasa de cada centro (norma
   de la base × coste variable por unidad). R 18,045 · V 19,57 · P 21,07 €.
3. **Margen de contribución** por caja = precio − coste variable estándar (R 41,955 · V 42,43 · P 48,93); el total, ×
   cajas vendidas (36.221,70 €). Si hay costes variables de venta (administración marcada como variable), se restan del
   margen total.
4. **Costes fijos del mes** = fijos reales de fábrica + administración (14.325 €). La subactividad ya está dentro: no
   se reparte entre productos ni se cuenta dos veces (AF-76).
5. **Punto muerto** = fijos / margen medio por caja con la mezcla del mes: 332,20 → **333 cajas** (hacia arriba),
   **20.644,12 €** (fijos / ratio de margen) y por producto 166,10 / 118,64 / 47,46. **Margen de seguridad** 60,45 %.
6. **Cuenta de resultados de gestión:** ventas − coste variable estándar de lo vendido = margen; − desviaciones de los
   costes variables (materiales: real − estándar del trabajo del mes; conversión variable: real − coste variable por
   unidad × actividad) − costes fijos = resultado de gestión (21.681,70 €). Las desviaciones de los fijos no se restan
   aparte: los fijos van enteros. En marzo coinciden con las de la v0.74.0 (215 €).
7. **Conciliación con la PyG contable** (−647,19 €): el almacén baja 1.924,49 € a coste completo; 782,30 € es coste
   variable estándar de las cajas que salen y 495,00 € el de lo que traía la producción en curso (lo producido a
   estándar − el trabajo del mes a estándar); el resto, 647,19 €, son fijos y diferencias de enero y febrero. Se calcula
   y se comprueba contra el libro (`check` = 0), antes y después de cerrar el mes. Nunca se ajusta a mano.
8. **Simulador** (solo pantalla, no se guarda): precio y cajas de cada producto, precio de un material en el estándar y
   costes fijos. Funciones puras en `costs.js` con Vitest (picón a 75 € → 327 cajas; aceite a 5,50 € → rojo +0,675).
9. **AF-75 (corrección):** la subactividad se resta de la conversión **en proporción a donde está cada coste fijo del
   centro** (común o directo a un producto); el céntimo del redondeo, a los comunes. Antes se restaba solo de los
   comunes y un centro sin comunes no cuadraba. En el caso todos los fijos son comunes: las fases 95 a 97 no cambian.
10. **AF-74:** dos textos del ADR 0085 («porque se **fabricó** menos» y la norma 2.ª.4 de la Resolución del ICAC de
    14-04-2015 en lugar de «la NRV 10.ª pide coste real»).

## Consecuencias

- Migración **0114**: `expense_behaviour`, `expense_behaviour_defaults`, `expense_behaviour_list`,
  `save_expense_behaviour`, `cost_variable_lines`, `cost_margin` y nuevas versiones de `save_cost_month` y
  `cost_allocations`. Los costes de administración en meses en borrador que tenían la regla de la capa 3 pasan a la
  nueva (la gestoría, de variable a fija).
- La web: pantalla **«Margen y punto muerto»** (tarjetas por producto con su desglose, punto muerto con gráfico SVG a
  mano, simulador y cuenta de gestión con la conciliación desplegable) y la tabla **«Fijo o variable, por cuenta»** en
  «Centros y productos».
- Fase 98; `tests/costs4.test.js`.

## Cómo explicarlo

**El margen de contribución:** una caja de mojo picón se vende a 70 €. Hacer una caja más cuesta 21,07 € (el pimiento,
el aceite, los frascos y la luz y el agua de las máquinas). Los otros 48,93 € contribuyen a pagar lo que la fábrica
cuesta igual se venda o no: los sueldos, las máquinas, el seguro. Por eso el picón es el que más conviene vender: deja
casi 7 € más por caja que el rojo. **Pero solo si nada limita la producción** (AF-78): si hay un recurso escaso (horas
de máquina, aceite), manda el margen por unidad de ese recurso. Si el aceite no llegara para todo, el picón, que gasta
1,50 kg por caja frente a 1,35 del rojo, deja 32,62 € por kilo de aceite y el rojo 31,08 €: seguiría ganando, pero por
menos.

**Si se reclasifica una cuenta de fábrica** (AF-79): la parte variable de la ficha de costo no cambia sola. Si, por
ejemplo, el agua pasara a fija y la ficha siguiera teniéndola en la tasa variable, el margen la restaría por caja y el
punto muerto la volvería a contar en los fijos: dos veces. Al revés, ninguna. Por eso la pantalla lo avisa y hay que
revisar la ficha del año.

**El punto muerto:** cada mes hay que pagar 14.325 € de fijos. Con la mezcla de marzo, cada caja deja de media 43,12 €.
14.325 / 43,12 = 332,2: a partir de la caja 333 se gana dinero. Marzo vendió 840, así que las ventas podrían caer un
60 % antes de perder.

**Por qué la PyG de gestión y la contable no coinciden:** la contable guarda en el almacén una parte de los sueldos y
de las máquinas de cada caja. En marzo se vendieron más cajas de las que se hicieron, así que salieron del almacén
cajas de enero y febrero con sus fijos dentro: 647,19 € más de coste en marzo. La de gestión carga cada mes sus fijos,
ni más ni menos.

## Alternativas descartadas

- **Repartir los fijos entre los productos (coste completo) para decidir qué vender:** escondería que el picón deja
  más; los fijos se pagan igual.
- **Guardar las simulaciones:** fuera de alcance; el pronóstico (con compromisos) será una serie posterior.
- **Clasificar solo los centros de fábrica:** el punto muerto saldría mal si la gestoría fuera variable (AF-77).
