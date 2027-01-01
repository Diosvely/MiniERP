# ADR 0134 · Una factura emitida se contabiliza en la fecha de la operación

- **Fecha:** 2027-01-01
- **Versión:** v1.21.3 (migración 0158)
- **Estado:** aceptada. Diosvely aprobó el diseño el 2027-01-01

## Contexto

El IVA y el IGIC nacen al entregar el bien o terminar el servicio, no al facturar. Si el cliente paga antes, nacen al cobrar ese anticipo. Lo dicen el art. 18 de la Ley 20/1991 y el art. 75 de la Ley 37/1992.

El ERP solo conocía la fecha de la factura y la de registro, que no podía ser anterior. Un servicio de 1.000 € terminado el 30 de junio y facturado el 3 de julio llevaba sus 70 € de IGIC al tercer trimestre, y son del segundo. Era el límite conocido de la [ADR 0133](0133-fichas-del-pgc.md).

## Decisión

1. **Las facturas emitidas llevan «Fecha de la operación».** Por defecto es la de la factura. En los anticipos se llama «Fecha del cobro».
2. **La venta se contabiliza en esa fecha.** La liquidación, el libro registro y los modelos ya usan la fecha contable, así que el impuesto cae en su trimestre sin tocar su cálculo.
3. **El número sigue la fecha de la factura.** Un servicio de diciembre facturado en enero lleva número del año nuevo, y su venta y su impuesto son del anterior.
4. **Tres avisos que no bloquean**, cuando la operación es anterior a la factura:
   - la factura es tardía: a un empresario se le factura antes del día 16 del mes siguiente (RD 1619/2012, art. 11);
   - ese trimestre ya está liquidado. Al registrar, el bloqueo que ya existía la rechaza si lleva impuesto;
   - la 4309 tenía ventas sin facturar al acabar ese mes. Si es la misma venta, el ingreso saldría dos veces.
5. **Las cajas vendidas de un mes** (previsión y cierre de gestión) se cuentan en la misma fecha que su ingreso.

## Alternativas descartadas

- **Guardar la fecha solo para el impuesto y dejar el asiento en la de la factura.** El ingreso también es del periodo en que se presta el servicio, y el libro registro dejaría de cuadrar con la contabilidad.
- **Bloquear la factura tardía.** Emitirla tarde es un incumplimiento, pero no emitirla es peor.
- **Anular sola la periodificación de la 4309.** El ERP no sabe si es la misma venta: pregunta a quien la registró.

## Consecuencias y límites

- Las facturas ya registradas no cambian y se quedan sin fecha de la operación.
- **Las recibidas siguen igual:** se contabilizan al registrarlas. Lo que falta al cierre va a la 4009 o la 4109.
- Las rectificativas no llevan este dato: van en su fecha de registro.
- Las facturas que crean los casos (hotel, obra, asesoría, tienda) siguen en la fecha de la factura. Sus cifras no cambian.
- El ERP no calcula recargos ni prepara la corrección de una declaración ya presentada.
- El plazo del día 16 vale para clientes empresarios. A un particular se le factura al hacer la operación, y el ERP no los distingue.

## Cómo explicarlo

> «Terminé un trabajo el 30 de junio y lo facturé el 3 de julio. Mi programa metía el impuesto en el tercer trimestre, y la ley dice que es del segundo, porque nace cuando acabas el trabajo.
>
> Añadí la fecha de la operación. La venta y el impuesto van a ese día, y el número de la factura sigue el orden de emisión. Ninguna cifra de las facturas anteriores ha cambiado.»
