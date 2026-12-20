# ADR 0073 · Cartera de efectos I: letras y pagarés

- **Fecha:** 2026-12-04
- **Versión:** v0.64.0
- **Estado:** aceptada (Diosvely, 04-12-2026: diseño v0.64.0, D1 a D8). Primera parte de los temas 46 y 51 del temario
  de Administración de Empresas; el descuento comercial y el factoring van en la v0.64.1.

## Contexto

Un cliente no siempre paga con una transferencia: puede aceptar una letra de cambio o entregar un pagaré. Ese documento
se guarda hasta el vencimiento, se manda al banco para que lo cobre o se descuenta. Si al vencimiento no se paga, queda
impagado. El Mini ERP cobraba y pagaba facturas, pero no tenía efectos, y el PGC les dedica sus propias cuentas (431,
441, 401, 411).

## Decisión

1. **Un efecto nace siempre de facturas pendientes (D1).** `erp.create_bill` acepta una letra o un pagaré (D2) por una o
   varias facturas del mismo tercero, con las mismas reglas que un cobro (`erp.check_payment_applications`). La
   aceptación es un cobro o un pago sin dinero: queda en `erp.payments` (sin cuenta 57) y la factura sale cobrada o
   pagada «con efecto». El asiento cambia la deuda de cuenta: 4310 D / 430 H (cliente) o 400 D / 401 H (proveedor).
2. **Una subcuenta por estado (D4),** con el tercero en cada apunte: 4310 en cartera, 4312 en gestión de cobro, 4315
   impagado (4410, 4412 y 4415 para deudores); 401 y 411 para los efectos a pagar.
3. **Remesas al cobro (D3).** `erp.remit_bills` junta efectos en cartera para un banco (572) en un solo asiento: 4312 D /
   4310 H. Son de práctica: no se genera ningún fichero bancario (ADR 0010). Se deshacen enteras, y solo si ningún
   efecto se ha movido después.
4. **Cobro y pago** (`erp.settle_bill`): en cartera, 57 D / 4310 H en la caja o el banco que se elija; en gestión, el
   banco de la remesa abona el neto y cobra su comisión: 572 D + 626 D / 4312 H. A pagar: 401 D / 57 H.
5. **Impagado (D5)** (`erp.bill_unpaid`), desde el vencimiento: 4315 D / 4310 o 4312 H. La comisión de devolución, si el
   efecto estaba en el banco, va a la 626 o, si se repercute al cliente, se suma a su deuda (4315 D / 572 H), sin IVA (v0.88.0, AF-60: ver abajo).
   `erp.recover_bill` cobra después el impagado (57 D / 4315 H). Si no se cobra, el deterioro de créditos de Ajustes de
   cierre (D6); no se construye nada nuevo.
6. **Historia y deshacer.** `erp.bill_events` guarda cada paso con su asiento. `erp.undo_bill_step` deshace el último
   con su contraasiento; si el efecto está en cartera, anula la aceptación y la factura vuelve a estar pendiente. Los
   asientos de los efectos no se anulan desde el diario (`erp.tg_entry_bill_reverse`) ni la aceptación desde Cobros y
   pagos.
7. **Pantalla (D7):** Tesorería › Efectos › «Cartera de efectos» (cifras por estado, efectos a cobrar y a pagar, sus
   acciones y su historia) y «Remesas».
8. **Previsión (D8):** los efectos vivos entran en su vencimiento; los impagados, como cobros vencidos. El retraso
   medio del cliente no cuenta la aceptación como un cobro.
9. **Cuentas controladas:** 431, 441, 401 y 411 se mueven desde la Cartera de efectos en modo estricto.

## Consecuencias

- La deuda del cliente se ve en dos sitios: lo que debe por facturas (430) y lo que debe por efectos (431). El Balance
  las suma en «Clientes por ventas y prestaciones de servicios».
- Quedan para la v0.64.1: la remesa al descuento (4311 y 5208, intereses a la 665), el factoring con y sin recurso (432,
  5209), un aviso del auditor y el riesgo vivo de lo descontado en la previsión. Subcuentas de la 665: 6653 y 6657 (v0.88.0, AF-59: ver abajo).

## Cómo explicarlo

- **Una letra es una factura con fecha de cobro firmada.** Mientras la tengo en el cajón está en cartera; si se la doy
  al banco para que la cobre, está en gestión de cobro; si se la vendo al banco para tener el dinero hoy, está
  descontada y le debo al banco hasta que el cliente pague (v0.64.1).
- **Aceptar la letra no trae dinero:** solo cambia la deuda de cuenta, de la 430 a la 4310. Por eso la factura sale
  cobrada, pero la caja no se mueve.
- **El impagado vuelve a mí:** la deuda pasa a la 4315 y, si el banco me cobra la devolución, decido si se la paso al
  cliente.
- **Practicamos con remesas inventadas:** el método es el mismo que con las de verdad, sin ficheros bancarios.

## Actualización v0.88.0 (ADR 0099, 20-12-2026)

- **AF-60 · la comisión de devolución repercutida no lleva IVA.** Lo que se cobra al cliente por los gastos de su
  impagado es una indemnización, no una operación sujeta (art. 78.Tres.1.º LIVA): se suma a su deuda sin cuota. En el
  IGIC no está comprobado todavía: queda pendiente de validar por Diosvely.
- **AF-59 · las subcuentas de la 665.** 6653 «Intereses por descuento de efectos en otras entidades de crédito» y 6657
  «Intereses por operaciones de factoring con otras entidades de crédito» son las del cuadro de cuentas del PGC
  (4.ª parte). Se quita el «pendiente».

## Actualización v0.89.0 (ADR 0100, 20-12-2026) · vuelve el «pendiente»

Control (AF-122) avisó de que la v0.88.0 quitó estos «pendiente» sin leer la norma en su fuente original. El criterio
desde el 20-12-2026 (ADR 0099): las normas que no se han leído en la fuente original no se dan por validadas.

- **AF-59 · subcuentas 6653 y 6657:** **pendiente de validar por Diosvely** con el cuadro de cuentas del PGC (solo hay
  fuente secundaria). El cálculo no cambia.
- **AF-60 · comisión de devolución repercutida sin IVA (art. 78.Tres.1.º LIVA):** **pendiente de validar por Diosvely**
  con el texto de la ley (solo hay fuente secundaria); en el IGIC, igual. El cálculo no cambia.
