# ADR 0141 · Cada bien con su línea de factura, y el impuesto no deducible del leasing es gasto

- **Fecha:** 2027-01-02
- **Versión:** v1.21.10 (migración 0165)
- **Estado:** aceptada. Diosvely aprobó los cuatro cambios el 2027-01-02

## Contexto

La auditoría externa 07 revisó el inmovilizado. Lo que se reprodujo:

| Caso | Qué pasaba | Qué debe pasar |
|---|---|---|
| Cuota de leasing, 900 de principal, IVA 21 %, prorrata 60 % | La deuda bajaba 984 € | 900 €, y 84 € de gasto |
| Máquina de 12.000 € con un abono de 1.200 € antes de usarla | 160 € al mes y 1.200 € sin amortizar | 180 € al mes |
| Factura con dos bienes y abono de uno | Bajaba el que se dio de alta primero | Baja el suyo |
| Venta conjunta de dos bienes | El primero se llevaba todo el precio | Cada uno, su línea |
| Anticipo del 100 % | La factura final se rechazaba por sumar cero | Se registra |

Al contrastarla aparecieron tres errores más:

- **La comprobación de financiación daba «correcto»** con la deuda mal: se comparaba con sus propios asientos.
- **El tope para revertir un deterioro** usaba la vida útil nueva desde el primer día.
- **Se podía abonar la venta de un bien ya dado de baja**, y su coste volvía al balance sin el bien.

## Decisión

1. **El impuesto no deducible de una cuota va a la 631.** Se devenga después del alta, así que es gasto del año. No sube el coste del bien ni baja la deuda (ICAC, BOICAC 143, consulta 4, que mantiene el criterio de la Resolución de 21 de enero de 1992). El ICAC no dice la cuenta: la 631 es una elección de este proyecto. La consulta habla del IVA, y al IGIC se aplica por analogía: la NRV 12.ª los trata igual.
2. **Lo abonado hasta el día de la puesta en uso forma parte del coste inicial** (NRV 2.ª). Después, el cambio no es retroactivo.
3. **El tope de una reversión es el valor que tendría el bien sin el deterioro**, con sus cambios de vida útil y de coste (NRV 2.ª, apartado 2.2).
4. **Cada ficha guarda su línea de compra y su línea de venta.** Una rectificativa dice qué línea o qué bien corrige. Si hay duda, se pregunta y no se adivina.
5. **La venta y la baja van en el mismo ejercicio.** Si el bien se entregó en diciembre y se factura en enero, la factura lleva la fecha de la operación.
6. **Una factura puede sumar cero si descuenta un anticipo.** Entonces el asiento no lleva al tercero, porque no se le debe nada.
7. **La comprobación de financiación compara con el cuadro del préstamo.**

## Alternativas descartadas

- **Llevar el impuesto a la 662.** Haría parecer más caro el préstamo de lo que es.
- **Llevarlo a la 634.** Esa cuenta recoge ajustes por regularizar, y aquí no se regulariza nada.
- **Repartir un abono entre todos los bienes de la factura.** Cuadraría, pero sería inventar.
- **Prohibir una ficha con más coste que su factura.** El transporte y el montaje suelen venir en otra, y son coste del bien.
- **Tomar la fecha de la factura como la de la venta.** Puede ser de después de la entrega.

## Consecuencias y límites

- Lo registrado no cambia. Una cuota de leasing antigua sigue como estaba, el auditor la enseña, y al deshacerla vuelve a las mismas cuentas.
- La próxima amortización de un bien con un abono temprano recoge la diferencia de golpe. Si es importante y viene de un año cerrado, es un error de otro ejercicio (NRV 22.ª).
- Las fichas antiguas reciben su línea solo cuando no hay duda.
- Los gastos de la venta no entran en el resultado de la baja, aunque la Resolución del ICAC de 1 de marzo de 2013 pide el importe neto de ellos.

## Cómo explicarlo

> «Compras una furgoneta por leasing y solo recuperas el 60 % del IVA. Lo que no recuperas es un gasto. El programa lo restaba de lo que debes al banco, así que al pagar la última cuota parecía que el banco te debía dinero a ti.
>
> Cada asiento cuadraba. Y nuestra propia comprobación decía que todo estaba bien, porque se miraba en el espejo: comparaba el módulo con lo que el módulo había apuntado. Ahora compara con el contrato.
>
> La otra mitad del arreglo es más sencilla: si una factura trae dos máquinas y te abonan una, el programa te pregunta cuál. Antes lo adivinaba.»
