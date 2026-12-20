# ADR 0095 · Costes X: decisiones a corto plazo (simuladores)

- **Fecha:** 2026-12-17
- **Versión:** v0.84.0 (migración 0123, pruebas fase 107)
- **Estado:** aceptada (diseño v0.84.0 de 17-12-2026, quinta versión del plan de gestión). Criterios de Control
  (AF-113): criterio de gestión, sin norma contable propia; sin asientos. En alimentos, art. 12 ter de la Ley 12/2013
  (cada comprador de la cadena paga al anterior al menos su coste de producción).

## Contexto

Las versiones de costes anteriores **miden**: cuánto cuesta una caja, un pedido, una actividad. Pero la pregunta de
gestión es otra: **¿qué hago?** ¿Acepto este pedido? ¿Por cuánto, como poco? ¿Qué produzco si faltan horas? ¿Cierro
una línea? ¿Lo fabrico o lo compro? Con el coste completo se decide mal, porque mezcla costes que cambian con la
decisión con otros que se pagan igual.

## Decisión

1. **Tres costes antes de decidir:** **diferencial** (cambia con la decisión), **de oportunidad** (el margen al que se
   renuncia; 0 si sobra capacidad) y **hundido** (ya gastado: no cuenta). Tampoco cuentan los fijos que no se evitan.
2. **Cinco funciones de solo lectura** (`stable`, `security definer`, `search_path` fijo, `can_read` de la empresa):
   `erp.decide_special_order`, `erp.decide_min_price`, `erp.decide_scarce_resource`, `erp.decide_drop_line` y
   `erp.decide_make_or_buy`. Reciben la empresa y unos **parámetros en jsonb**; lo que no llega sale de
   `erp.decide_case` (los cinco casos del §3: imprenta para el pedido especial y el precio mínimo, salsas para el resto).
3. **Todas devuelven lo mismo:** las líneas en **tres columnas** (`differential`, `opportunity`, `excluded` con su
   motivo: sueldo fijo, fijo que no se evita, hundido, fijos comunes que se quedan…), los totales, el resultado y la
   **recomendación** como código (la frase vive en `es.js` y `en.js`). Signo: positivo a favor de la decisión, negativo
   en contra; lo que «no cuenta» se enseña entre paréntesis y no suma.
4. **Lo que entra:** materiales, costes variables y solo los fijos que de verdad se evitan. No se usa el coste completo
   ni el ABC entero; el coste completo solo se enseña como «lo que parecía».
5. **Precio mínimo** = coste diferencial + coste de oportunidad (horas de máquina que faltan × margen por hora de lo que
   se deja). Vale **solo a corto plazo y con capacidad libre**: la pantalla lo dice.
6. **Recurso escaso:** se ordena por **margen por hora del recurso escaso** y se asignan **cajas enteras** hasta
   agotarlo, sin pasar la demanda máxima. Al lado, el plan por margen por caja (AF-78). En la tabla: lo que se gana con
   las cajas de más (diferencial) y el margen de las cajas de menos (oportunidad). Horas por caja = kg de verdura del
   centro 01 × 0,16 h/kg (ficha 2026; el verde lleva 1,333333 kg).
7. **Alimentos (AF-113):** en las salsas no se simula vender por debajo del coste; el precio mínimo solo está en la
   imprenta. Las tarjetas de las salsas llevan el aviso del art. 12 ter de la Ley 12/2013.
8. **Solo análisis:** no crean asientos ni cambian el caso. Los parámetros se cambian en pantalla y el botón «volver al
   caso» trae los del caso.
9. **Pantalla «Decisiones»** en Costes › Presupuesto y control (el área ya tiene 4 grupos, el máximo): cinco tarjetas
   con su simulador, la tabla de tres columnas, la barra de ganar o perder (HTML y CSS, sin librerías), la frase-gancho
   con las cifras de la simulación y la recomendación en una frase.

## Consecuencias

- Las cinco decisiones del diseño salen exactas sin ajustar ninguna cifra: 1.050 (y 225 con el coste completo), 750,
  98,79 (35.271,09 frente a 35.172,30), −10.329 y 729 a favor de fabricar.
- Los datos del caso son constantes en `erp.decide_case`, con su origen anotado (v0.75, ficha 2026, v0.79, v0.82). Si
  el caso cambia, hay que cambiarlos ahí. No se leen de las tablas del caso porque cualquier empresa puede abrir los
  simuladores y porque los márgenes de la v0.75 salen de varias funciones con meses distintos.
- `src/decisions.js` repite las reglas como funciones puras para las pruebas (Vitest) y para explicarlas; la pantalla
  solo usa SQL.

## Qué no entra

- Decisiones a largo plazo (inversiones, VAN, TIR).
- Varios recursos escasos a la vez (programación lineal): la pantalla lo menciona como límite.

## Cómo explicarlo

**Lo que cuenta es lo que cambia.** La imprenta recibe una oferta: 2.000 calendarios por 1.800 €. Con el coste
completo (material 600, mano de obra 375 y 30 horas de máquina a 20 €/h) cuesta 1.575: parece que solo gana 225 €.
Pero los operarios ya están en plantilla (los 375 se pagan igual) y los 15 €/h de fijos de la tasa tampoco cambian.
Lo único que cambia es el material (600) y la luz y la tinta de la máquina (30 h × 5 € = 150). Coste relevante: 750.
**Gana 1.050 €.**

**El precio mínimo.** Si sobran horas de máquina, el pedido no quita nada a nadie: el mínimo es 750 €. Si no sobran,
hay que dejar parte de otro pedido y su margen también es un coste: el mínimo sube. A la larga, los fijos también hay
que pagarlos.

**El hundido no cuenta.** Las planchas de un diseño que el cliente anuló costaron 200 €. Ya están pagadas: decidas lo
que decidas, no vuelven.

**Cuando falta un recurso.** En junio el centro 01 solo tiene 160 horas. El picón deja más por caja (48,93 €) y también
por hora (305,81 €). Pero el verde deja más por caja que el rojo (42,43 frente a 41,955) y menos por hora (198,89
frente a 209,78), porque necesita más verdura. Si faltan horas, lo que manda es **lo que deja cada hora**: produciendo
rojo antes que verde se ganan 98,79 € más con las mismas horas.

**Cerrar no siempre ahorra.** El mojo verde aporta 12.729 € de margen. Al cerrarlo solo se ahorran 2.400 € de fijos
propios; la planta, el jefe y la amortización se quedan. Cerrar costaría 10.329 €.

**Hacer o comprar.** Un proveedor ofrece el verde hecho a 30 € la caja (9.000 €). Comprándolo se evitan 5.871 € de
costes variables y 2.400 de fijos propios (8.271). Comprar cuesta 729 € más. Si las horas que quedan libres sirvieran
para vender más rojo, ese margen contaría a favor de comprar.

**Ojo con la capacidad (AF-114, v0.85.0).** En «Cerrar una línea» y en «Hacer o comprar» se supone un mes con horas
para las 300 cajas. Con las 160 h de junio y todo el rojo y el picón solo caben 243 (tarjeta 3).

**En alimentos, cuidado con el precio.** La Ley de la cadena alimentaria pide pagar al menos el coste de producción a
quien te vende. Por eso en las salsas no se simula vender por debajo del coste.

## Alternativas descartadas

- **Leer los datos de las tablas del caso:** ataría el simulador a una empresa concreta y a meses concretos; los
  parámetros en pantalla ya permiten probar otros datos.
- **Repartir el recurso escaso en fracciones de caja:** las cajas se fabrican enteras; con fracciones el plan por hora
  no coincidiría con el del diseño (243 cajas de verde, 159,84 horas).
- **Un gráfico con librería:** la barra de ganar o perder es HTML y CSS; no hace falta otra dependencia.
