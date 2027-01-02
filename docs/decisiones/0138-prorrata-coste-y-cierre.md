# ADR 0138 · Lo que no se deduce es coste de cada compra, y el año no se cierra sin la prorrata al día

- **Fecha:** 2027-01-02
- **Versión:** v1.21.7 (migración 0162)
- **Estado:** aceptada. Diosvely aprobó los cuatro cambios el 2027-01-02

## Contexto

La auditoría externa 04B revisó la prorrata y la inversión del sujeto pasivo. Los asientos de la inversión del sujeto pasivo eran correctos. Lo demás se reprodujo:

| Caso, con prorrata del 60 % | Qué pasaba |
|---|---|
| Factura de 600 de mercancía y 400 de servicio | Todo el IVA no deducible iba a la primera línea: 684 y 400, o 600 y 484 |
| La misma factura, en el almacén | El almacén sí repartía bien: dos costes distintos |
| Cuarto trimestre sin regularizar | Se liquidaba sin avisar |
| Compras y ventas después de regularizar | Se liquidaba con 21 a favor cuando eran 105 en contra |
| Año sin ventas | Prorrata definitiva del 100 % |
| Base deducible de 1.000 en los modelos | Salían 600 |

Al contrastarla aparecieron otros tres efectos del mismo reparto: el minorista en recargo de equivalencia, el anticipo a un proveedor, que dejaba un saldo en la 407 para siempre, y el coste propuesto para un activo.

## Decisión

1. **El impuesto no deducible se reparte entre las cuentas de la compra**, en proporción a la base (PGC, NRV 12.ª). Usa el redondeo acumulado que ya usaba el almacén, así que los dos dan el mismo coste.
2. **Al descontar un anticipo, su impuesto no deducible pasa al coste de lo comprado.** Sale lo que entró, aunque la prorrata del año haya cambiado. El último descuento se lleva lo que quede.
3. **El cuarto trimestre no se liquida** si la prorrata está sin regularizar o si el ajuste guardado ya no coincide con las facturas (Ley 37/1992, art. 105.Cuatro; Ley 20/1991, art. 38.3).
4. **Sin ventas se mantiene la provisional.** No hay con qué calcular otra.
5. **Los bienes de inversión se ajustan en la 6342 y la 6392.** Lo demás sigue en la 6341 y la 6391.
6. **Las bases van enteras en los modelos.** Solo la cuota lleva la prorrata.
7. **Lopi recibe la cuota soportada, la deducible y la que no lo es.** Sin prorrata, recibe lo mismo que antes.

## Alternativas descartadas

- **Avisar en vez de bloquear el cuarto trimestre.** La ley pide la regularización en esa liquidación, y hacerla es un botón.
- **Regularizar sola al liquidar.** Escondería el asiento que hay que aprender.
- **Poner un 0 % en un año sin ventas.** Es tan inventado como el 100 %.
- **Cambiar lo ya contabilizado.** Una consulta de solo lectura dice qué facturas tienen el coste mal repartido.

## Consecuencias y límites

- Las facturas ya registradas no cambian. Si un anticipo antiguo se descontó antes de esta versión, su resto sigue en la 407 y se corrige con un asiento.
- La cuota de un leasing con impuesto no deducible sigue como antes, toda en la primera cuenta. Necesita su propio estudio.
- En un año sin operaciones por interrupción, el art. 105.Cinco usa los tres últimos años con actividad. El ERP no lo hace.
- No se calculan la prorrata especial, los sectores diferenciados ni la regularización de los bienes de inversión en los años siguientes. La pantalla lo dice.
- Las instrucciones del 425 no dicen expresamente que la base vaya entera. Se aplica por coherencia con el 420 y falta confirmarlo.

## Cómo explicarlo

> «Una academia compra libros por 600 € y un servicio por 400 €. Solo puede deducir el 60 % del IVA, así que 84 € son más coste. El programa los cargaba enteros a la primera línea. La factura cuadraba, pero el coste cambiaba según el orden en que la escribías.
>
> Lo curioso es que el almacén sí lo repartía bien. Ahora los dos usan la misma cuenta: 50,40 € a los libros y 33,60 € al servicio. Y una prueba registra la factura en los dos órdenes y exige el mismo resultado.»
