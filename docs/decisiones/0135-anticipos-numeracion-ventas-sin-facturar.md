# ADR 0135 · Un anticipo se descuenta una vez, y los números no se recortan

- **Fecha:** 2027-01-01
- **Versión:** v1.21.4 (migración 0159)
- **Estado:** aceptada. Diosvely aprobó los cuatro cambios el 2027-01-01

## Contexto

La tercera auditoría externa siguió una venta desde la prestación hasta el cobro. Los asientos salían exactos, con IGIC y con IVA. Al reproducir sus cuatro dudas aparecieron fallos reales:

| Caso | Qué pasaba |
|---|---|
| Un anticipo de 200 en dos líneas de 120 | Se aceptaba: 2,80 € de IGIC de menos y la 438 al revés |
| El mismo anticipo en dos facturas a la vez | Se aceptaban las dos |
| 214 € cobrados el 1 de julio de un servicio del 30 de junio, registrados como anticipo | 14 € de IGIC se iban al tercer trimestre |
| La factura 10.000 del año | Salía como la 1000 y se rechazaba sin explicar por qué |
| Saldo en la 4309 | El aviso no decía de qué apunte ni si ya estaba revertido |

## Decisión

1. **El límite de un anticipo mira toda la factura.** Se suman sus líneas y el anticipo queda reservado hasta que acaba el registro. Una segunda factura espera y vuelve a mirar lo que queda. Vale para ventas y compras.
2. **Una venta no descuenta un anticipo posterior a la operación.** Solo el cobro anterior adelanta el impuesto (Ley 20/1991, art. 18; Ley 37/1992, art. 75). Lo cobrado después paga la factura. El mensaje explica cómo arreglarlo.
3. **Un anticipo sin cobrar se avisa, no se bloquea.** El usuario declara la «Fecha del cobro» al registrarlo. El ERP no puede saber si el dinero entró por otro sitio.
4. **Los números llevan cuatro cifras como mínimo**, sin recortar: facturas, devoluciones, anulaciones y códigos internos. Lo decide una sola función, `erp.seq_no`.
5. **El aviso de la 4309 enseña cada periodificación**, con su importe, si está revertida y los pasos. El borrador de la liquidación también avisa de las ventas sin facturar.
6. **La ficha 4309 dice que tener saldo no basta para anularla.**

## Alternativas descartadas

- **Una restricción en la tabla.** No puede sumar líneas de varias facturas.
- **Impedir el anticipo sin cobrar.** Obligaría a registrar el cobro antes que la factura, y muchas veces llega después.
- **Anular sola la periodificación.** No guarda el cliente: el ERP no sabe si es la misma venta.
- **Una serie de cinco cifras para todos.** Cambiaría los números de siempre sin necesidad.

## Consecuencias y límites

- Lo ya registrado no cambia.
- La regla de la fecha es solo para ventas. En compras manda la fecha de registro.
- Las rectificativas de un anticipo ya descontado quedan para la siguiente auditoría.
- El aviso de la liquidación no distingue un trabajo terminado de uno en curso: lo dice y deja decidir.

## Cómo explicarlo

> «Otra IA auditó cómo mi programa lleva una venta con anticipo. Los asientos estaban bien, pero si descontabas el mismo anticipo en dos líneas, colaba: cada línea se miraba sola y nadie sumaba.
>
> Ahora se mira la factura entera, y el anticipo queda reservado mientras se registra. La prueba que lo comprueba fallaba con el código anterior.»
