# ADR 0136 · Lo gastado no se rectifica dos veces, y el dinero devuelto se registra

- **Fecha:** 2027-01-01
- **Versión:** v1.21.5 (migración 0160)
- **Estado:** aceptada. Diosvely aprobó los cuatro cambios el 2027-01-01

## Contexto

La auditoría externa 03B siguió una compra con anticipo hasta el pago. El ciclo cuadraba al céntimo, con IGIC y con IVA. Al reproducir sus dudas aparecieron estos fallos:

| Caso | Qué pasaba |
|---|---|
| Rectificar 50 de un anticipo de 200 ya descontado | Se aceptaba: la 407 al revés y el anticipo en −50 |
| Dos pagos de 700 a la vez sobre una deuda de 1.070 | Entraban los dos: 1.400 pagados |
| El proveedor devuelve 107 después de una rectificativa | No se podía registrar. A mano, la factura seguía en −107 y la previsión lo contaba dos veces |
| Factura de una compra ya apuntada en la 4009 | Nadie avisaba de que el gasto saldría dos veces |

## Decisión

1. **La rectificativa de un anticipo solo toca lo que queda sin descontar.** Si ha bajado el precio, se rectifica la factura final: la cuota es la misma y la diferencia va a la compra o a la venta.
2. **La rectificativa de la factura final puede devolver su anticipo.** Así el límite anterior no impide corregir un anticipo mal hecho, que es obligatorio (RD 1619/2012, art. 15.1).
3. **Lo aplicado a una factura se comprueba otra vez al escribirlo**, con la factura reservada. Está en la tabla y no en cada función: vale para pagos, divisa, vínculos, efectos, factoring, tarjetas e incobrables.
4. **El dinero devuelto es un pago o un cobro con importe negativo**, aplicado a la factura rectificada. El ERP hace el asiento o une el que ya se hizo a mano. Mientras falte, la factura no dice «Pagada», dice «Falta que te devuelvan» o «Falta devolver».
5. **Dos avisos que no bloquean:** compras apuntadas en la 4009 al registrar una factura, y rectificativa mayor que lo que le queda a su factura.

## Alternativas descartadas

- **Dejar el anticipo en cero como mínimo.** Escondería la diferencia en vez de explicarla.
- **Reservar la factura en cada función de pago.** El próximo camino nuevo se olvidaría de hacerlo.
- **Un documento nuevo para las devoluciones.** El extracto, la previsión, la antigüedad y el flujo de efectivo ya leen los pagos: con el signo basta.
- **Revertir sola la periodificación.** No guarda el proveedor: el ERP no sabe si es la misma compra.

## Consecuencias y límites

- Lo ya registrado no cambia. Hay una consulta de solo lectura para buscar saldos anteriores al revés.
- Compensar un saldo a favor con otra factura se hace con dos registros del mismo día: la devolución y el pago.
- Las devoluciones son en euros. En una factura en divisa aún no se pueden registrar.
- El impuesto de una rectificativa recibida va al periodo en que se registra. Es lo correcto en devoluciones y descuentos. La ley prevé otros periodos para algunas causas (Ley 20/1991, art. 44; Ley 37/1992, art. 114) y el ERP no pregunta la causa.

## Cómo explicarlo

> «Dos personas pagaban la misma factura a la vez y el programa lo aceptaba: las dos veían la deuda entera antes de que la otra acabara.
>
> Ahora la factura queda reservada y el saldo se vuelve a mirar al guardar. Lo puse en la tabla, no en la pantalla de pagos, para que valga también para las formas de pagar que añada después.»
