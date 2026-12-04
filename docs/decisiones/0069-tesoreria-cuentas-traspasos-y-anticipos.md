# ADR 0069 · Tesorería I: fichas de tesorería, traspasos y anticipos

- **Fecha:** 2026-12-03
- **Versión:** v0.62.0
- **Estado:** aceptada (Diosvely, 03-12-2026: diseño v0.62.0 y G1 a G4). Primera de tres versiones de Tesorería
  (v0.62.1: previsión a 13 semanas; v0.62.2: conciliación bancaria con extractos ficticios). Cierra H-007 y H-011.

## Contexto

El Mini ERP registraba cobros y pagos contra la factura (v0.32.0), pero la tesorería era solo un grupo de cuentas:

- una cuenta 572 no sabía de qué banco era, si tenía descubierto autorizado o si seguía abierta;
- mover dinero de la caja al banco era un asiento manual, sin pantalla ni anulación propia;
- un anticipo de un cliente o a un proveedor no tenía factura: o se cobraba como si fuera la venta, o se apuntaba a mano
  en la 438 o la 407 sin IVA/IGIC (H-007);
- al anular un pago vinculado, su rastro desaparecía: la factura volvía a pendiente, pero no quedaba cuándo ni por qué
  (H-011).

## Decisión

1. **Ficha de cada cuenta de tesorería** (`erp.cash_accounts`): tipo (caja 570-571, cuenta en banco 572-575 — corriente o de ahorro —, póliza de
   crédito 5201), banco, IBAN (siempre inventado, ADR 0010), límite y si está abierta. Se crea sola para cada subcuenta
   57 de movimiento (G4) y se edita solo con `erp.save_cash_account`, que comprueba el prefijo de cada tipo. Una ficha
   cerrada no admite cobros, pagos ni traspasos.
2. **Saldo y aviso** (`erp.cash_balance`, `erp.cash_check`): el saldo del ejercicio a una fecha y lo que quedaría tras
   un pago o un traspaso. La pantalla avisa si un banco bajaría de su límite (G2: se puede registrar).
3. **La caja nunca en negativo (G1).** El diseño pedía avisar en el modo guiado y bloquear en el estricto. Al construirlo
   apareció una regla que ya existía desde la v0.13: la 570 tiene `block_inverse_balance` y un apunte que la deja en
   saldo acreedor no se contabiliza **en ningún modo**. Se mantiene: G1 queda **más estricto que lo aprobado**, sin
   código nuevo. La pantalla lo dice antes de registrar.
4. **Traspasos** (`erp.cash_transfers`, `erp.post_cash_transfer`, `erp.cancel_cash_transfer`): un asiento 57x a 57x sin
   tercero, entre dos fichas abiertas y distintas; se anula con un contraasiento y queda en la lista.
5. **Anticipos con su factura (H-007, G3):** la casilla «Es un anticipo» en la factura; va a la 438 (de clientes) o la
   407 (a proveedores) con su IVA/IGIC y se cobra o paga como cualquier factura. En la factura final, «Descontar
   anticipo» añade una línea a la misma subcuenta, con el mismo impuesto y en negativo; `erp.check_advance_line` impide
   descontar de más, de otro tercero o con otro impuesto. Comprobación del auditor nueva: `advances_ledger` (la 438 y la
   407 frente a lo pendiente de descontar).
6. **Historial de los pagos anulados (H-011):** un pago anulado guarda fecha, usuario y motivo; sus aplicaciones guardan
   cuándo se deshicieron. Las partidas abiertas, el estado de flujos y el auditor lo leen a cada fecha: un informe de
   antes de la anulación sigue viendo la factura pagada.

## Consecuencias

- Ninguna cifra de los informes cambia para las empresas que ya existen; las fichas se crean al migrar.
- Cobros y pagos ya no ofrece las cuentas cerradas y avisa antes de pagar.
- Pruebas: fase 87 (nueva: fichas, caja bloqueada en los dos modos, límite, traspaso y su anulación, anticipo con IGIC
  de 3.000 € descontado en la final, sin doble descuento y con el mismo impuesto, auditor en verde, historial de H-011 y
  otro usuario sin acceso), fase 29 (H-011), fase 31 (la comprobación nueva) y fase 80 (el guardián de permisos con el
  traspaso). Web: `treasury.test.js`.

## Alternativas descartadas

- **Un módulo de bancos aparte del plan de cuentas:** la ficha cuelga de la subcuenta 57; el mayor sigue siendo la
  verdad y no hay un segundo saldo que cuadrar.
- **El anticipo como cobro sin factura:** es lo que hacían muchos usuarios, y es un error fiscal: el anticipo devenga
  IVA/IGIC cuando se cobra (art. 75.Dos LIVA; art. 18.Dos Ley 20/1991 para el IGIC).
- **Borrar el pago anulado:** era lo de antes; la auditoría necesita saber qué pasó y cuándo.
- **Relajar la regla de la 570 para el modo guiado:** una caja con saldo acreedor no existe; avisar no basta.

## Cómo explicarlo

- **El banco tiene ficha, como en cualquier ERP.** La cuenta 572 dice cuánto hay; la ficha dice de qué banco es, cuánto
  descubierto tienes y si sigue abierta. «Disponible» suma las dos cosas.
- **Pasar dinero de la caja al banco no es un cobro.** No hay tercero ni factura: es un traspaso, 572 al debe y 570 al
  haber. Si te equivocas, se anula con su contraasiento.
- **Un anticipo es una factura.** Si un cliente paga 3.000 € antes de la entrega, se factura con su IGIC a la 438. En
  la factura final se descuentan esos 3.000 €, y la 438 vuelve a cero. Sin factura de anticipo, el impuesto se declara
  tarde.
- **Anular no es borrar.** Un pago anulado sigue en la lista con su fecha y su motivo, y un informe a una fecha anterior
  lo ve como era entonces.
- **La caja no puede deber.** Si un pago dejara la caja en negativo, no se registra: falta un cobro o sobra un pago.
