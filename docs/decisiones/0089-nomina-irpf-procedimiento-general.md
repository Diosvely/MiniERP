# ADR 0089 · Nómina II: la retención de IRPF con el procedimiento general y el recibo explicado

- **Fecha:** 2026-12-13
- **Versión:** v0.78.0 (migración 0117, pruebas fase 101)
- **Estado:** aceptada (diseño v0.78.0 de 13-12-2026). Segunda de la serie de nómina a fondo (ADR 0088); la 0.79 trae
  la liquidación, el finiquito y la indemnización.

## Contexto

Hasta la v0.77 el tipo de IRPF de cada trabajador se escribía a mano en su ficha (10 % provisional en el caso). En una
empresa real lo calcula el programa de nóminas con el **procedimiento general** del Reglamento del IRPF (arts. 80 a 89,
RD 439/2007) y se **regulariza** cuando cambia algo. Es la parte de la nómina que menos se entiende y la que más
preguntas genera: por qué cada trabajador tiene un tipo distinto, por qué cambia a mitad de año y qué es el modelo 145.

## Decisión

1. **Parámetros por año** (`erp.irpf_params`): límites excluyentes, reducción por rendimientos del trabajo, gastos (2.000),
   mínimos personales y familiares, escala, límite del 43 % (y su umbral de 35.200), tipos mínimos (2 % con contrato de
   menos de un año, 15 % en relaciones especiales) y tipo máximo (47 %). **Sin parámetros del año, no se calcula**:
   2027 trae cambios y no se suponen.
2. **El modelo 145 en la ficha del empleado** (siempre ficticio, sin DNI): situación familiar (1, 2 o 3), descendientes
   (menores de 3 años y si se computan enteros o a medias), ascendientes, discapacidad, contrato de menos de un año y
   relación especial. Con «calcular el IRPF» marcado, el tipo de la ficha deja de usarse.
3. **Acumulados de partida** (`erp.irpf_openings`): lo cobrado, cotizado y retenido antes de que la empresa use el
   cálculo (enero a marzo en el caso). Se proponen con `erp.irpf_opening_suggest` y no se cambian si hay nóminas
   contabilizadas en el año.
4. **Cada concepto dice cómo cuenta** (§3.2 del diseño): salarial o no, si cotiza, si tributa (sujeto, exento, no
   sujeto), si se paga por mes o por día y si es fijo o variable. El salario del peón va por días (30 × 43,333).
5. **El cálculo** (`erp.irpf_calc`, todo en SQL, paso a paso en un JSON que enseña la web):
   retribuciones del año (acumulado + este mes + previsión de los que faltan) − Seguridad Social = rendimiento neto;
   − reducción − 2.000 = base; cuota = escala(base) − escala(mínimo personal y familiar); si la retribución no pasa del
   límite excluyente, 0 %; **la cuota nunca pasa del 43 % de lo que excede ese límite**; tipo = cuota / retribución,
   **truncado a dos decimales** (no redondeado); con los mínimos y el máximo.
6. **Regularización** (art. 87): cada mes se recalcula la cuota del año. Si **no cambia**, se **mantiene el tipo**
   anterior; si cambia, el nuevo tipo = (cuota − retenido hasta ahora) / lo que falta por cobrar.
7. **La nómina guarda** la base de IRPF, la cuota del año y los pasos. El **modelo 111** suma esa base (antes salario +
   pagas cobradas) y cuadra con la 4751.
8. **El recibo** sigue la estructura oficial (Orden de 27-12-1994 y su modificación de 2014): cabecera de empresa (con
   dirección y código de cuenta de cotización ficticios), trabajador, devengos y deducciones con código y cuantía ×
   precio, pie con las bases y los cuatro apartados de la aportación de la empresa. **«Explicar»** numera los bloques y
   enseña una leyenda; cada línea tiene su ayuda. Se imprime en A4 en dos versiones: el recibo y el recibo explicado.
9. **Menú:** el personal sale de Gestión empresarial y es un **área propia, «Personal»**, como Costes o Contabilidad
   (petición de Diosvely: Gestión se alargaba). Tres grupos: Nóminas (nómina, recibo e IRPF), Convenio y horas, y
   Coste de personal.
10. **AT/EP** (AF-84): 1,95 % fábrica y 1,50 % oficina, también por defecto en la ficha. **Bases mínimas** (AF-85):
    confirmadas con la Orden PJC/297/2026, art. 3.

### Validado en la v0.79 (AF-89 y AF-90)
- **Mínimos por ascendientes y discapacidad:** 1.150 / 1.400 / 3.000 / 9.000 (arts. 59 y 60 LIRPF). Están en los
  parámetros; el caso no los usa.
- **Más de dos descendientes** (art. 83.3 RIRPF): con tres o más, la base de la retención baja **600 €** más. Se
  calcula desde la v0.79 y la fase 101 lo prueba.
- **Tipo mínimo también al regularizar** (art. 86.2 RIRPF): si la regularización da un tipo menor que el 2 % (contrato
  de menos de un año) o el 15 % (relación especial), se aplica el mínimo. Probado en la fase 101.
- El **plus de transporte** pasa a ser **extrasalarial** en la v0.79 (ADR 0090): sigue cotizando y tributando, pero no
  entra en el salario regulador de la indemnización. Las cifras de abril no cambian.

### Lo que no se modela
- Mayores de 65 años (mínimo del contribuyente mayor), pensión compensatoria al cónyuge y anualidades por alimentos a
  los hijos (arts. 82.2 y 85.1 RIRPF), la reducción por préstamo de vivienda anterior a 2013 (art. 86.1 RIRPF), la
  residencia en Ceuta, Melilla o La Palma, y los gastos adicionales por discapacidad.

### Pendiente de validar por Diosvely
- **Previsión:** las horas extra no se prevén (solo cuentan cuando se cobran); los pluses variables se prevén por su
  importe del convenio.
- **Cuota anterior** cuando se parte de acumulados: la de los acumulados elevada al año (media mensual × 12).
- Las empresas sintéticas de práctica mantienen AT/EP 1,00 % para que sus huellas publicadas no cambien.

## Consecuencias

- La nómina de abril del caso cambia: IRPF 855,18 (antes 1.056,50), Seguridad Social de la empresa 3.454,41 (antes
  3.537,65), neto 9.022,43 y coste 14.019,41. La fase 100 se actualiza solo en esas cifras.
- Las empresas del caso creadas antes de la 0117 no cambian: para verlo, se crea la empresa del caso otra vez.
- Un empleado con «calcular el IRPF» sin marcar sigue con su tipo manual (las fases 44 y 45 no cambian sus cifras).

## Cómo explicarlo

**Por qué el tipo se trunca:** 1.632,30 / 21.440,04 = 7,6133… % → **7,61 %**. Hacienda corta en el segundo decimal,
no redondea: Pedro sale 8,1761… y se queda en **8,17 %**, no 8,18 %.

**El 43 % hasta 35.200 €:** quien cobra poco tiene un límite. Luis gana 18.920,04 € al año y su límite excluyente es
15.876 €. La escala le daría 1.525,75 €, pero la cuota no puede pasar del 43 % de lo que supera el límite:
(18.920,04 − 15.876) × 43 % = **1.308,94 €**. Así su tipo es 6,91 % en lugar de 8,06 %. En el caso también manda para
Marta y Jorge, no solo para Luis y Sara (cuatro de los seis).

**Por qué Marta cambia en abril:** de enero a marzo retuvo el 9,40 % (477,51 €). En abril se prevé el año otra vez
(20.409,96 €, con sus horas extra) y la cuota sube de 1.910,90 a 1.949,60. Lo que falta por retener se reparte entre lo
que falta por cobrar: (1.949,60 − 477,51) / 15.329,97 = 9,6027 % → **9,60 %**. Jorge, en cambio, no cambia de cuota y
**se queda en 9,11 %**, aunque la fórmula daría 9,12.

**Por qué los parámetros van por año:** la escala, los mínimos y los límites cambian con cada ley de presupuestos (2027
trae cambios). Si el año no tiene parámetros, el ERP no calcula: avisa. Es lo mismo que con los tipos de cotización.

**El recibo explicado:** ① empresa · ② trabajador · ③ lo que gana · ④ lo que le quitan · ⑤ las bases · ⑥ lo que cobra ·
⑦ lo que paga la empresa además · ⑧ lo que cuesta. Cada línea con un «?» que dice qué es y cómo se calcula.

## Actualización v0.88.0 (ADR 0099, 20-12-2026)

- **AF-91 · contrato de menos de un año que no llega al mínimo para retener: 0 %.** Si las retribuciones del año no
  pasan del límite excluyente (art. 81 RIRPF), no se retiene, aunque el contrato sea corto: el tipo mínimo del 2 % del
  art. 86.2 RIRPF solo rige cuando hay que retener. El algoritmo de la AEAT mira primero esa exención.
  *Pendiente de validar por Diosvely con el simulador de retenciones de la AEAT* (la duda se deja escrita aquí).
