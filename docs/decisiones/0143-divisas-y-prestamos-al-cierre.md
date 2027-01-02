# ADR 0143 · Los anticipos en divisa van por tramos, y los préstamos se miran a la fecha del cierre

- **Fecha:** 2027-01-02
- **Versión:** v1.21.12 (migración 0167)
- **Estado:** aceptada. Diosvely aprobó los cinco cambios el 2027-01-02. Cambia la AF-131 del ADR 0103

## Contexto

La auditoría externa 09 revisó la financiación y la moneda extranjera. Lo que se reprodujo:

| Caso | Qué pasaba | Qué debe pasar |
|---|---|---|
| Anticipo de 2.000 USD a 1,07 y factura de 5.000 USD a 1,25 | Coste de 4.000,00 € | 4.269,16 € (1.869,16 + 2.400) |
| Anticipo pagado a 1,00 y facturado a 1,07 | Del banco salían 1.869,16 € | 2.000,00 €, como en el extracto |
| Anticipo facturado y sin pagar, cierre a 1,20 | Una ganancia de 202,49 € | Nada |
| Abono total después del cierre, con 10.000 USD | 0 USD y 757,58 € abiertos | 0 USD y 0 € |
| Dinero que se devuelve en divisa | No se podía registrar | Se registra, con su diferencia |
| Préstamo de 10.000 € al 12 % pagado en 2027 sin ajustar 2026 | 583,01 € de intereses se iban a 2027 y el asistente decía «no aplica» | Gasto de 2026 |
| Una cuota vencida sin pagar | No dejaba terminar el año | Sus intereses se apuntan y se sigue debiendo |

El caso de Salsas, el leasing cuota a cuota y las comisiones dentro del tipo efectivo estaban bien y no cambian.

## Decisión

1. **Una compra o una venta con anticipo se valora por tramos.** Lo anticipado conserva sus euros y el resto va al tipo de la factura (ICAC, consulta 2 del BOICAC 108). La diferencia se reparte entre las líneas en proporción a su importe, impuesto a impuesto.
2. **En un anticipo manda el banco.** La diferencia con la factura ajusta el valor del anticipo (407, 438, 239 o 209). Su impuesto y lo que ya se había descontado son una deuda normal, y su diferencia va a la 668 o la 768.
3. **Un anticipo facturado y sin entregar no se pone al día al cierre.** Aún no ha salido dinero y no hay una deuda que haya cambiado de valor. Si ya se descontó entero en una factura, sí.
4. **Un abono va al tipo de su factura** y devuelve los mismos euros. De libros sale lo que había, y la diferencia va a la 668 o la 768 en un asiento aparte.
5. **Los préstamos se miran a la fecha del cierre**, aunque hoy estén pagados. Antes de una cuota del año siguiente se ajusta el anterior. No hace falta cerrar el ejercicio.
6. **Una cuota vencida sin pagar devenga todos sus intereses** (principio de devengo). Se avisa, pero no bloquea ni obliga a inventar un pago.
7. **El tipo efectivo no tiene tope del 100 %.** Un préstamo con la primera cuota a fin de mes y el inicio en el día 1 vence siempre a fin de mes. Una primera cuota corta reparte su interés entre sus días de verdad.

## Alternativas descartadas

- **Llevar a la 668 o la 768 la diferencia al pagar un anticipo.** El anticipo no es una partida monetaria: se recibirá un bien, no dinero.
- **Cambiar los asientos anteriores.** Lo registrado no se toca. Si un abono antiguo dejó euros con cero divisa, el próximo cierre los limpia y se ve en la vista previa.
- **Bloquear el cierre por una cuota vencida.** Empujaba a registrar un pago que no existió.
- **Hacer el ajuste del año anterior sin preguntar al pagar.** Es un asiento en otro ejercicio: lo decide la persona.

## Consecuencias y límites

- Anular el pago de un anticipo ya descontado pide antes la rectificativa de la factura que lo descontó.
- Una devolución en divisa se registra, no se vincula a un asiento hecho a mano.
- Un anticipo descontado solo en parte y sin pagar se trata entero como no entregado.
- El reparto entre líneas es un criterio de este proyecto: la norma fija el total.
- Fuera: anticipos a más de un año con intereses, sistemas de amortización distintos del francés, renegociaciones e intereses de demora.

## Cómo explicarlo

> «Pagas por adelantado 2.000 dólares y te cuestan 1.869 €. Un mes después llega la factura entera, 5.000 dólares, y el dólar está más barato. ¿Cuánto te ha costado la compra? Los 2.000 dólares ya los pagaste: su precio no cambia. Solo los 3.000 que faltan van al tipo de hoy.
>
> El programa convertía los 5.000 al tipo nuevo, como si el anticipo no hubiera existido.
>
> Con un préstamo pasa algo parecido. Si en junio pagas un año de intereses, medio año es del ejercicio anterior, aunque el dinero saliera después. Para saber qué se debía el 31 de diciembre hay que mirar ese día, no hoy.»
