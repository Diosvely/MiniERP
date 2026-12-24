# ADR 0109 · Errores, cambios de criterio y de estimación, hechos posteriores y partes vinculadas

- **Fecha:** 2026-12-22
- **Versión:** v0.98.0 (migración 0137, pruebas fase 121)
- **Estado:** aceptada (diseño v0.98.0 «Financiera IV» de Diosvely). Todos los criterios (AF-145) están **pendientes de validar
  por Diosvely**: se han escrito de memoria, sin contrastar con la norma vigente.

## Contexto

El ERP sabía cerrar un año, pero no qué hacer cuando después aparece un error, cambia una regla, quiebra un cliente o el
socio vende a su propia empresa. Eran cuatro de los huecos que el ADR 0108 dejaba apuntados.

## Decisión

1. **Error de un año cerrado y cambio de criterio:** hacia atrás. Van a **reservas** (113 por defecto, 121 si se prefiere), netos
   de impuesto: 4752 si hay que pagar más, 4709 si hay que recuperar. Nunca a la PyG del año. El año cerrado no se reabre.
   La memoria dice que los datos comparativos se reexpresan y por cuánto.
2. **Lo que era de meses futuros** (un seguro pagado por adelantado) se queda en la 480 y se reparte mes a mes.
3. **Cambio de estimación:** hacia delante. Lo que queda por amortizar se reparte entre los meses que quedan. No lleva asiento:
   cambia la cuota futura.
4. **Hechos posteriores al cierre:** si ya existía el 31-12, asiento con esa fecha; si es nuevo, solo memoria. Hasta que se
   formulan las cuentas, y como mucho tres meses (art. 253 LSC). Después no se añaden ni se quitan.
5. **Partes vinculadas:** el gasto o el ingreso va a **valor de mercado**. La diferencia con el precio va a la 113: reparto al
   socio si la empresa pierde, aportación si gana. El IGIC o el IVA se calcula sobre el precio pactado.
6. **Un año con correcciones o estimaciones posteriores no se reabre** hasta que se deshacen.
7. **Web:** tres botones en «Ajustes de cierre», una pantalla para los hechos posteriores y una casilla en las facturas. Todo se
   confirma y todo se puede deshacer, menos la formulación.

## El caso: Salsas Laurisilva (ficticia)

| Paso | Fecha | Qué pasa | Cómo queda |
|---|---|---|---|
| 56 | 28-12-2026 | Se paga el seguro de 2027 y va entero a gasto (el error) | 625 D 2.400 / 572 H 2.400 |
| 57 | 15-02-2027 | Concurso de **Carretillas Ficticias del Sur SL**: **7.490,00 €** (hasta la v0.98.0, el cliente que más debía) | 694 / 490 con fecha 31-12-2026 |
| 58 | 10-03-2027 | Incendio de 15.000 € | solo memoria |
| 59-60 | 31-03-2027 | Impuesto, cierre de 2026 y formulación | resultado +36.805,60 · patrimonio 96.805,60 |
| 61 | 01-01-2027 | El molino durará 6 años y no 10 | de 400 a 720 al mes (8.640 al año) |
| 62 | 01-01-2027 | Almacén: de **precio medio a FIFO** | **+29,14**: 310 D 29,14 / 113 H 21,85 · 4752 H 7,29 |
| 63 | 05-02-2027 | «Finca El Socio, S.L.» (ficticia): precio 6.000, valor 5.000 | 601 D 5.000 · 113 D 1.000 · 472 D 420 / 400 H 6.420 |
| 64 | 20-04-2027 | Se corrige el seguro | 480 D 2.400 / 113 H 1.800 · 4752 H 600; 200 al mes a la 625 |

**Diferencias con el diseño.** Ninguna cifra se ha ajustado:

- **El cierre de 2026 no se mueve: se añade.** El caso no cerraba 2026 en ningún paso. Lo que se carga primero no cambia.
- **El cambio de criterio va al revés.** El diseño decía de FIFO a precio medio, pero el almacén ya estaba a precio medio. El
  aceite pasa de 1.347,86 a 1.377,00. En el sentido del diseño sería −29,14 (113 D 21,85 · 4709 D 7,29), y también se prueba.
- **Antes del seguro se cobra una factura** (F-2026-0002, 11.235 €, el 15-12). El banco tenía 1.755,28 € y no llegaba.
- **El deterioro era de siete asientos**, uno por factura. Desde la v1.0.0 es uno.

**El concurso, desde la v1.0.0.** Es el cliente cuyo saldo a 31-12-2026 se acerca más a 15.000 €: Carretillas Ficticias del Sur SL,
con 7.490,00 €. La empresa sigue ganando dinero y el patrimonio es positivo. El 31-12 el deterioro aún no se puede deducir: no
habían pasado seis meses desde el vencimiento ni había concurso declarado. Por eso queda un impuesto a recuperar de 1.572,90 € (474).

**¿Y si quiebra el cliente que más debe?** Era el caso hasta la v0.98.0, y merece la pena mirarlo. Supermercados Ficticios Isleños
SL debe **174.388,60 €**. Con ese deterioro, 2026 pierde 121.575,06 € y el patrimonio neto queda en **−61.575,06 €**:

- Es causa de disolución (art. 363 LSC).
- Con pérdidas, en la realidad no se pagarían los 600 € ni los 7,29 € de impuesto de las correcciones. La pantalla **avisa**. La
  alternativa es repetir la corrección con un 0 %: 113 = 2.400 €.
- Un reparto al socio con patrimonio negativo no se podría aprobar (art. 273 LSC).

La lección: depender de un solo cliente es un riesgo que no se ve en la cuenta de resultados hasta que falla.

## Qué cubre ya el ERP

Para una pyme española normal, la estimación del diseño es un **85-88 % en financiera**. Es una estimación, no una medida. Siguen
fuera, entre otras cosas, la empresa que no va a continuar, el IVA peninsular con casos propios y lo pendiente de validar.

## Cómo explicarlo

**Equivocarse no cambia la PyG de este año.** Si en 2026 se cargó un gasto que era de 2027, 2026 ganó más de lo que dijo. Esa
ganancia es del pasado, y el pasado está en las reservas.

**Error, criterio y estimación no son lo mismo.** El error estaba mal. El criterio estaba bien, pero se elige otra regla. En la
estimación ahora se sabe más. Los dos primeros miran hacia atrás; el tercero, hacia delante.

**Lo que pasa después del 31-12 también cuenta.** El cliente que quiebra en febrero ya estaba mal en diciembre: ajusta. El
incendio de marzo es nuevo: se cuenta, pero no cambia las cifras.

**Con tu socio, a precio de mercado.** Si le pagas 6.000 € por algo que vale 5.000 €, los 1.000 € de más no son un gasto. Son
dinero que se lleva el socio.

## Alternativas descartadas

- **Reabrir 2026 para arreglar el seguro:** las cuentas ya están formuladas.
- **Llevar el error a la 678:** cambiaría el resultado de un año que no tiene la culpa.
- **Recalcular la amortización del molino desde el principio:** eso es tratarlo como un error, y no lo era.

## Pendiente de validar por Diosvely

- La 113 o la 121 para los errores, y la 4752 / 4709 como contrapartida del impuesto.
- El tipo del 25 %: es un dato que se escribe. Por su tamaño, la empresa podría tener otro.
- El IGIC sobre los 6.000 € pactados y no sobre los 5.000 € de valor.
- La 113 también para las aportaciones del socio (la alternativa es la 118).
- El umbral de 250.000 € por persona y año para documentar (art. 18 LIS y su reglamento).
- El exceso pagado al socio no se propone como gasto deducible en el Impuesto sobre Sociedades.

## Lo que queda fuera

- Las cuentas de una empresa que no va a continuar.
- El modelo 232: solo hay un aviso al pasar del umbral.
- Enseñar en pantalla el año anterior reexpresado: la memoria lo explica.
- Con esta versión se acababa lo previsto. Después llegaron la v0.99.0 y la v1.0.0.
