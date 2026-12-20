# ADR 0074 · Cartera de efectos II: descuento comercial y factoring

- **Fecha:** 2026-12-04
- **Versión:** v0.64.1
- **Estado:** aceptada (Diosvely, 04-12-2026: diseño v0.64.0, D1 a D8, en dos versiones). Segunda parte de los temas 46 y
  51 del temario de Administración de Empresas. Sigue al ADR 0073.

## Contexto

Con la v0.64.0 un efecto se guarda en cartera, se manda al banco para que lo cobre o sale impagado. Faltaban las dos
formas de tener el dinero antes del vencimiento: **descontar** los efectos en el banco y **ceder** las facturas a una
entidad de factoring. Las dos se pagan con intereses y comisiones, y en las dos importa quién asume el riesgo de que el
cliente no pague.

## Decisión

1. **Remesa al descuento** (`erp.discount_bills`). Los efectos pasan a la 4311 y el banco liquida la remesa: abona el
   líquido y se queda intereses y comisión. Se debe al banco el nominal hasta el vencimiento:
   4311 D / 4310 H y 572 D + 6653 D + 626 D / 5208 H. No se descuenta un efecto vencido. Los intereses se proponen en
   pantalla con nominal × tipo × días / 360 (año comercial), efecto a efecto; manda la liquidación del banco.
2. **Al vencer un efecto descontado:** si el cliente paga, 5208 D / 4311 H, sin dinero (el banco ya lo adelantó). Si no
   paga, 4315 D / 4311 H y el banco nos carga el nominal, 5208 D / 572 H, con la comisión de devolución a la 626 o
   repercutida al cliente (como en el ADR 0073).
3. **Factoring** (`erp.factor_invoices`): se ceden facturas pendientes de un cliente. La entidad adelanta el importe
   menos intereses y comisión.
   - **Sin recurso:** la entidad asume el riesgo, así que el crédito se da de baja (NRV 9.ª, baja de activos
     financieros): 572 D + 6657 D + 626 D / 430 H. La operación termina ahí.
   - **Con recurso:** el riesgo sigue en la empresa, así que el crédito no se da de baja: 432 D / 430 H y lo adelantado es
     una deuda, 572 D + 6657 D + 626 D / 5209 H. Al vencer, si el cliente paga al factor: 5209 D / 432 H. Si no paga, el
     factor devuelve la factura y nos carga lo adelantado: 430 D / 432 H y 5209 D / 572 H (v0.88.0, AF-61; antes, la
     4315: ver abajo).
   - Las facturas quedan cobradas «con factoring» (un cobro, como la aceptación de un efecto); anular la operación las
     devuelve a pendientes.
4. **Subcuentas de la 665:** 6653 para los intereses del descuento y 6657 para los del factoring, en los dos casos con
   «otras entidades de crédito»: son las del cuadro de cuentas del PGC (v0.88.0, AF-59). **Pendiente de validar por
   Diosvely** con el cuadro original (v0.89.0, AF-122: ver abajo).
5. **Riesgo vivo (D8):** `erp.bills_risk` suma lo descontado y lo cedido con recurso que aún no ha vencido o no se ha
   atendido. Sale en la Cartera de efectos y en la Previsión de tesorería: no trae dinero, pero si el cliente no paga,
   el banco lo cargará.
6. **Auditor:** `bills_overdue`, efectos vencidos que siguen en cartera, en el banco, descontados o cedidos.
7. **Cuentas controladas:** 432, 5208 y 5209 se mueven desde la Cartera de efectos (en modo estricto).
8. **SEG-35:** la conciliación bancaria no registra contra la 239/209 ni la 5208/5209: van por su módulo.

## Consecuencias

- Las remesas al descuento se deshacen enteras, como las de cobro, mientras ningún efecto haya vencido. Una operación de
  factoring se anula desde la Cartera de efectos.
- El Balance enseña la 5208 y la 5209 como deudas a corto plazo con entidades de crédito, y la 4311 y la 432 dentro de
  clientes: con recurso, el activo y la deuda conviven hasta el vencimiento.

## Cómo explicarlo

- **Descontar es vender la letra al banco antes de que venza.** El banco te da hoy el dinero menos sus intereses, pero
  si el cliente no paga, te lo vuelve a cobrar. Por eso le debes el nominal (5208) hasta el vencimiento.
- **El riesgo vivo es lo que el banco te puede volver a cargar.** No es dinero que vaya a entrar: ya entró.
- **Factoring sin recurso es vender la factura de verdad:** el riesgo se va con ella y el crédito desaparece del Balance.
  **Con recurso es un préstamo con la factura de garantía:** el crédito se queda y aparece una deuda.
- **Los intereses del descuento se calculan sobre 360 días** (año comercial): nominal × tipo × días / 360.

## Actualización v0.88.0 (ADR 0099, 20-12-2026)

- **AF-61 · el factoring con recurso devuelto va a la 430, no a la 4315.** Una factura cedida no es un efecto
  comercial: cuando el factor la devuelve, la deuda vuelve a ser del cliente (430 D / 432 H, y 5209 D / 572 H por lo que
  nos carga). Si el cobro se vuelve dudoso, pasa después a la 436 con el deterioro de clientes, como cualquier otra
  factura. La comisión repercutida va también a la 430, y el cobro posterior sale de ella (57 D / 430 H). Lo hace la
  migración 0127; la fase 91 cambia solo en esa cifra.
- **AF-59.** Las subcuentas 6653 y 6657 son las del cuadro de cuentas del PGC (4.ª parte): se quita el «pendiente».

## Actualización v0.89.0 (ADR 0100, 20-12-2026) · vuelve el «pendiente»

- **AF-59 (AF-122).** Las subcuentas 6653 y 6657 vuelven a estar **pendientes de validar por Diosvely**: solo hay
  fuente secundaria, y las normas que no se han leído en la fuente original no se dan por validadas (ADR 0099).
- **AF-60 (AF-122).** La comisión de devolución repercutida sin IVA (art. 78.Tres.1.º LIVA) vuelve a estar **pendiente
  de validar por Diosvely**, por el mismo motivo. El cálculo no cambia.
- **AF-61** sigue como está (lo decidió el planificador en la v0.88.0 y no depende de leer una norma).
- **Baja de activos financieros.** La v0.89.0 aplica la misma regla a las inversiones financieras (ADR 0100): solo se dan
  de baja cuando se transfieren sus riesgos (NRV 8.ª del plan PYMES, apartado 4); la venta en firme los transfiere.
