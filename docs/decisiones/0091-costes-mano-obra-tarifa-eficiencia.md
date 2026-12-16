# ADR 0091 · Costes VI: la mano de obra de la nómina real, en tarifa y eficiencia

- **Fecha:** 2026-12-16
- **Versión:** v0.80.0 (migración 0119, pruebas fase 103)
- **Estado:** aceptada (diseño v0.80.0 de 16-12-2026, primera versión del plan de gestión 0.80 a 0.88; criterios de
  Control AF-98, AF-99 y AF-100). Amplía el ADR 0085 (ficha de costo, desviaciones y subactividad) y une los costes
  con la nómina (ADR 0088 a 0090).

## Contexto

Hasta la v0.79, la mano de obra de un mes de costes se escribía a mano en el parte, en un solo importe por centro. La
desviación de conversión decía «este centro ha costado X más que su tasa», pero no por qué. En la mano de obra hay dos
preguntas distintas: **¿la hora costó más de lo previsto?** (tarifa) y **¿se usaron más horas de las que tocaban?**
(eficiencia). Para responderlas hacen falta las horas reales y el coste real de cada centro, y eso ya lo tiene la
nómina desde la v0.77 (horas por centro y `payroll_center_split`). Marzo tiene costes pero no nómina, y abril tiene
nómina y horas pero no costes (AF-100): esta versión carga abril en costes.

## Decisión

1. **La ficha anual, ampliada (AF-98).** Por centro de fábrica, `cost_standard_rates.labour_hours` (horas estándar por
   unidad de la base del centro) y `labour_rate` (€/h estándar). Es la parte de mano de obra de los fijos que ya forman
   la tasa: horas × €/h × capacidad normal no puede pasar de los fijos del centro. **Las tasas y el estándar por caja
   no cambian.** El centro 05 (general de fábrica) no tiene horas: solo desviación frente a su presupuesto.
2. **Una sola fuente de mano de obra: la nómina.** En un mes con nómina contabilizada (la del mes o una liquidación),
   la mano de obra del parte no se suma: la pone `erp.payroll_center_cost`, repartida por las horas de cada centro.
   Todos los cálculos de costes (`cost_subactivity`, `cost_allocations`, `cost_month_calc`, `cost_margin`,
   `budget_month_variance` y `create_budget`) leen `erp.cost_month_inputs`, que da los costes del parte y, si hay
   nómina, la mano de obra de la nómina en lugar de la del parte. La pantalla avisa si el parte trae mano de obra
   escrita a mano que se ignora.
3. **Qué entra en el €/h real (AF-99).** El bruto con la prorrata de pagas y la Seguridad Social de la empresa. **No
   entran** la indemnización (641) ni, en un finiquito, las vacaciones no disfrutadas con su Seguridad Social (la
   liquidación complementaria): van, aparte, a lo no incorporable, y el cuadre con la financiera sigue a 0. El centro
   90 (oficina) queda fuera del coste del producto. El zoom de gastos de personal (`payroll_center_split`) lo sigue
   enseñando todo.
   **Simplificación del ERP (AF-99, lectura A, confirmada en el diseño v0.81.0):** las vacaciones pagadas en un
   finiquito (y su Seguridad Social) quedan fuera del coste de la hora y del coste del producto, igual que la
   indemnización. Se podría defender que entren, porque pagan trabajo ya hecho (lectura B), pero cambia muy poco y
   complicaría el €/h de un solo mes. Si Diosvely decide la lectura B, se cambia aquí.
4. **Las fórmulas, por centro** (`erp.labour_variance`):
   - €/h real = mano de obra real / horas reales;
   - horas estándar del trabajo = horas estándar por unidad × actividad real;
   - **tarifa** = mano de obra real − €/h estándar × horas reales;
   - **eficiencia** = (horas reales − horas estándar del trabajo) × €/h estándar;
   - tarifa + eficiencia = mano de obra real − su estándar;
   - **subactividad de la MO** = mano de obra real × (1 − actividad / capacidad normal): ya va a la PyG, así que se
     enseña aparte y se resta una sola vez;
   - **efecto en el coste del producto** = tarifa + eficiencia − subactividad de la MO.
5. **Horas pagadas (AF-100).** Las horas de la nómina son las pagadas e incluyen vacaciones y ausencias. Si el estándar
   está en horas trabajadas, esa diferencia sale como ineficiencia. La pantalla lo dice.
6. **Solo análisis, sin asiento.** La valoración sigue a coste real menos la subactividad (ADR 0085, punto 7).
7. **El puente (§2.7).** Por centro, desviación de conversión = efecto de la mano de obra + desviación de los demás
   costes del centro (los no de mano de obra − su subactividad − su parte de la tasa estándar). `labour_variance`
   calcula las dos partes por separado y devuelve la diferencia (`check`), que la fase 103 exige a 0.
8. **La web.** En el Escandallo, la pestaña **«Mano de obra»**: las cifras del mes, el aviso de horas pagadas, un
   gráfico de dos barras (tarifa y eficiencia) por centro en SVG a mano con su frase, la tabla del §3.5, el puente del
   §3.6 y lo que queda fuera del €/h. En la **Ficha de costo**, las horas y el €/h estándar de cada centro y su mano
   de obra a capacidad normal. En el **Parte del mes**, un aviso de que la mano de obra sale de la nómina.
9. **El caso «Salsas Laurisilva»:** abril en costes con los datos del §3 (compras, suministros, gestoría, seguro,
   amortización y el parte sin mano de obra), en borrador, en los dos modos. Pasos 26 a 29.

## Consecuencias

- Abril sale con las cifras del diseño **cuando marzo está cerrado**: con marzo en borrador, la producción en curso
  inicial de abril aún es la de febrero (los meses se cierran en orden, ADR 0084) y la pantalla lo avisa. En el modo
  «completo», marzo sigue en borrador, como dice el diseño.
- El coste de producción por producto sale a 1 o 2 céntimos del diseño (R 13.488,92 · V 10.652,80 · P 3.596,10 frente
  a 13.488,91 · 10.652,82 · 3.596,09): el programa redondea en cada centro, porque cada centro pasa céntimos al
  siguiente, y el diseño redondea al final. El total (27.737,82), la subactividad, la desviación total (989,82) y toda
  la mano de obra salen exactos. No se ha ajustado nada.
- Fases tocadas solo en recuentos: la 97 (abril en borrador; 27 pasos hechos en «completo»), la 98 (la gestoría se
  vuelve a marcar en marzo y en abril) y la 99 (un presupuesto nuevo copia los fijos de abril, con la nómina:
  15.669,41). La 102 suma las pruebas de AF-94, AF-95 y AF-96 (las cifras de Luis no cambian).
- Las empresas del caso que ya existen reciben las horas estándar, pero no abril en costes (necesita sus facturas y
  asientos): para verlo, se crea la empresa del caso otra vez.
- Correcciones de Control sobre la v0.79 (ADR 0090 actualizado): AF-94 (exención del despido objetivo hasta la del
  improcedente), AF-95 (720 días antes del 12-02-2012) y AF-96 (lo pactado solo en improcedente u objetivo), con sus
  pruebas en la fase 102; AF-97 y AF-92, textos. AF-91 sigue pendiente de Diosvely.

## Cómo explicarlo

**La mano de obra se puede desviar por dos motivos que no tienen nada que ver.** Uno es el precio de la hora: si la
hora cuesta más de lo previsto (subidas de sueldo, horas extra, alguien más caro en el puesto), es la **tarifa**. El
otro es cuántas horas se usan: si para hacer el trabajo del mes se necesitan más horas de las que dice la ficha, es la
**eficiencia**. Se arreglan con cosas distintas, por eso se separan.

**Abril en Salsas Laurisilva:**
- Los materiales salen **perfectos**: desviación 0.
- La mano de obra **en total casi cuadra**: −71,15 €, favorable.
- **Pero por centros, la plantilla está mal repartida.** En el 01 (recepción) se pagaron 240 horas y tocaban 160: 80
  horas de más × 12,50 € = **1.000 € de ineficiencia**. En el 04 (etiquetado) se trabajó con 40 horas y tocaban 80:
  **800 € favorables**. Lo uno tapa lo otro en el total.
- **Lección:** o el estándar del 04 no es realista, o allí falta gente y sobra en el 01. **Un estándar también hay que
  revisarlo.**

**La cuenta del centro 01:** la hora costó 3.145,47 / 240 = 13,106 €, frente a 12,50 €. Tarifa = 3.145,47 − 12,50 ×
240 = 145,47 € desfavorable. Eficiencia = (240 − 160) × 12,50 = 1.000 € desfavorable. Juntas, 1.145,47 €: lo mismo
que la desviación de conversión del centro, porque el resto de sus costes (el agua) va justo como la tasa.

**El sueldo del jefe:** en el centro 05 los generales salen 1.060,97 € por encima del estándar. No es eficiencia (el
jefe de planta no tiene horas estándar): es que su nómina real es más alta que lo que puso la ficha.

**Por qué se resta la subactividad:** el centro 02 trabajó al 96 % de su capacidad. El 4 % de su mano de obra
(136,75 €) es coste de la fábrica parada y ya va a la PyG. Si no se restara, se contaría dos veces.

**Por qué la indemnización no entra en el €/h:** si en mayo se despide a Luis, sus 2.243,84 € de indemnización no
hacen más cara la hora de trabajo de mayo. Van a la PyG como no incorporables, y el €/h de Luis queda en 13,07 €.

## Alternativas descartadas

- **Copiar la nómina al parte** como líneas de mano de obra: dos fuentes que se pueden desincronizar (si se anula la
  nómina, el parte seguiría con la cifra vieja).
- **Partir la eficiencia por producto:** necesita saber qué horas fueron a cada pedido; se hará con los pedidos (0.82).
- **Un asiento de la desviación de mano de obra:** la valoración sigue a coste real (ADR 0085); el estándar sirve para
  analizar.
