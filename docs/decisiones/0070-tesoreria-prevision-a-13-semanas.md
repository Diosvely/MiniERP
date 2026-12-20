# ADR 0070 · Tesorería II: la previsión a 13 semanas

- **Fecha:** 2026-12-03
- **Versión:** v0.62.1
- **Estado:** aceptada (Diosvely, 03-12-2026: diseño v0.62.1, H1 a H6, y G1 revisado). Segunda de las tres versiones
  de Tesorería; la siguiente, v0.62.2, es la conciliación bancaria con extractos ficticios.

## Contexto

Con la v0.62.0 el Mini ERP sabe cuánto dinero hay en cada caja, banco y póliza, y cuánto se debe y se cobra (partidas
abiertas). Le faltaba juntar las dos cosas en el tiempo: **¿me llega el dinero las próximas semanas, y qué semana me
falta?** La previsión a 13 semanas (un trimestre, semana a semana) es la herramienta clásica del controller para eso.

Además, Diosvely revisó G1: en modo guiado, la caja en negativo debe **avisar, no bloquear**. La v0.62.0 la bloqueaba en
los dos modos por una regla de la v0.13.0.

## Decisión

1. **`erp.cash_forecast(empresa, fecha, modo)`** coloca en su semana (de lunes a domingo, 13 desde la de la fecha: H5)
   lo que ya está en el ERP. **No contabiliza nada.**

   | Fila | De dónde sale | Cuándo |
   |---|---|---|
   | Saldo inicial | Fichas de caja y banco abiertas | La fecha |
   | Crédito | Descubiertos y lo que queda de las pólizas | — |
   | Cobros | Partidas abiertas de ventas | Vencimiento, o vencimiento + retraso real del cliente (H2, por defecto) |
   | Vencido sin cobrar | Ventas ya vencidas | **Aparte, no se suma** (H1) |
   | Pagos | Partidas abiertas de compras | Vencimiento; lo vencido, ya |
   | Préstamos | `loan_schedule` | Su fecha (el leasing, sin el IVA de la factura de la cuota) |
   | IVA/IGIC y retenciones | 4750 y 4751 | 1-20 del mes siguiente al trimestre; el 4.º, hasta el 30-01 |
   | IVA/IGIC del trimestre | 477 − 472, «estimado» (H6) | El plazo del trimestre; a devolver no cuenta |
   | Seguridad Social | 476 | Fin del mes siguiente al devengo |
   | Nóminas | 465 (ya) y la última nómina repetida cada mes, «estimado» (H3) | Fin de mes |
   | Impuesto sobre Sociedades | 4752 | 25 de julio (art. 124 LIS, ejercicio natural) |
   | Partidas manuales | `erp.cash_forecast_items`, con repetición semanal o mensual (H4) | Su fecha |

2. **El retraso real** (`erp.partner_payment_delay`): la media de días entre el vencimiento y el cobro de las facturas
   del tercero, ponderada por importe, con los cobros vigentes del módulo.
3. **La pantalla:** Tesorería → «Previsión»: la tabla de 13 semanas, el gráfico del saldo y lo disponible, la alarma de
   la primera semana que no llega (y si el crédito la cubre), lo vencido aparte, las partidas manuales y Excel.
4. **G1 revisado:** la regla «la caja no puede quedar al revés» (`block_inverse_balance`) solo bloquea en **modo
   estricto** (control antes). En **modo guiado** (control después) se contabiliza y sale en «Saldos al revés».
   `erp.cash_check` dice si se bloqueará, y la pantalla avisa de una cosa o de la otra.

## Consecuencias

- Ninguna cifra contable cambia; la previsión solo lee.
- En modo guiado, una caja ya puede quedar en negativo: es lo que el usuario ve después en «Saldos al revés».
- Los plazos de los modelos son los del calendario general; el del 420 (IGIC) en la ATC, **pendiente de validar por
  Diosvely** (A3).
- Pruebas: fase 88 (nueva: G1 en los dos modos; cobro con el retraso real y al vencimiento; vencido aparte; cuotas de
  un préstamo; nómina pendiente y repetida; Seguridad Social; IRPF e IGIC el 30-01; alquiler manual; crédito; otro
  usuario sin acceso), fases 8 y 87 (G1 ajustado) y 80 (la guardiana con las partidas). Web: `treasury.test.js`.

## Alternativas descartadas

- **Previsión mensual:** un mes esconde la semana del IVA o de la nómina; la semana es la unidad en la que falta el
  dinero.
- **Sumar lo vencido sin cobrar:** contaría como seguro un cobro que ya ha fallado una vez (prudencia).
- **Generar traspasos o asientos desde la previsión:** la previsión propone; el traspaso se hace en su pestaña.
- **Bloquear la caja en los dos modos** (la v0.62.0): contradice el modo guiado, que es control después.

## Cómo explicarlo

- **Rentable no es lo mismo que líquido.** Una empresa puede ganar dinero y quedarse sin caja la semana del IVA: la
  previsión enseña esa semana antes de que llegue.
- **Los clientes no pagan el día que vence.** Con el vencimiento todo cuadra; con lo que de verdad tardan, puede aparecer
  el agujero. Por eso el interruptor.
- **Prudencia:** lo que ya no te han pagado no se cuenta; lo que debes, siempre.
- **Estimado no es seguro.** La nómina repetida y el IVA del trimestre llevan un asterisco: son lo más probable, no un
  documento.
- **Guiado deja hacer y avisa; estricto no deja.** Una caja en negativo es un error que en guiado se corrige después.

## Actualización v0.88.0 (ADR 0099, 20-12-2026)

- **AF-54 · límite: sin pagos fraccionados del IS.** La previsión no incluye los pagos fraccionados del Impuesto sobre
  Sociedades (modelo 202, en abril, octubre y diciembre). Se dice en la introducción de la pantalla en lugar de inventar
  una estimación: quien tenga que pagarlos los añade como partida manual.
