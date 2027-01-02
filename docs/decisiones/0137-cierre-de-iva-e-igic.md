# ADR 0137 · La devolución es del saldo del año, y lo registrado manda

- **Fecha:** 2027-01-02
- **Versión:** v1.21.6 (migración 0161)
- **Estado:** aceptada. Diosvely aprobó los cinco cambios el 2027-01-02

## Contexto

La auditoría externa 04A revisó el cierre anual del IVA y del IGIC. Todos sus puntos se reprodujeron:

| Caso | Qué pasaba |
|---|---|
| 210 a favor del 3T, 105 del 4T, y devolución pedida | Se pedían 105, y los 210 se podían volver a compensar en enero |
| 4T sin actividad, o positivo y menor que el saldo | No se ofrecía la devolución |
| 100 a favor de hace más de cuatro años | Se compensaban |
| Reabrir un 4T con devolución pedida | El resumen decía «A compensar» |
| +10 en la 472 y +10 en la 477, a mano | Neto cero: se liquidaba sin avisar y no quedaba guardado |
| Abono recibido el 30/09 y registrado el 03/10 | Bajaba lo deducido del 4T sin decir que le toca el 3T |

Al contrastarla aparecieron además casillas mal calculadas en los modelos 390, 420 y 425.

## Decisión

1. **La devolución pide todo el saldo a favor a 31 de diciembre** (Ley 37/1992, art. 115.Uno; Ley 20/1991, art. 45.Uno). El saldo anterior queda usado. En el asiento, la 4700 solo se mueve por lo del trimestre, porque lo anterior ya estaba en ella.
2. **Una liquidación registrada enseña lo que se guardó**, no lo que se calcularía hoy.
3. **Cuatro años para compensar** (arts. 99.Cinco y 33.5), gastando primero lo más antiguo. Lo que se pasa de plazo se avisa y sigue en la 4700: puede haber otra vía para recuperarlo.
4. **Cada lado de la diferencia se acepta y se guarda**, aunque el neto dé cero.
5. **Casillas según sus instrucciones.** 420: la 43 lleva todo lo pendiente, así que la 45 arrastra, y la 118 del 425 la copia. 390: en la 85 solo lo aplicado, y en la 662 lo de trimestres anteriores al último que nadie usó.
6. **La rectificativa recibida guarda la causa y el día en que llegó** (arts. 114.Dos y 44.Dos). El ERP dice qué trimestre le toca y avisa si se registra en otro. No la mueve.

## Alternativas descartadas

- **Llevar lo pedido a otra subcuenta.** Separaría mejor, pero obligaría a tocar empresas ya creadas. Las liquidaciones ya dicen qué parte se pidió.
- **Cancelar solo lo caducado.** Es una pérdida que decide una persona, no un cálculo.
- **Mover la rectificativa al trimestre que le toca.** Ese trimestre puede estar presentado: haría falta una declaración rectificativa.
- **Bloquear si hay diferencias opuestas.** Es un control interno, no una obligación legal.

## Consecuencias y límites

- Las liquidaciones ya registradas no cambian. Hay una consulta de solo lectura que encuentra las devoluciones incompletas.
- El ERP no sabe cuándo se presentó cada modelo. Cuenta los cuatro años de trimestre a trimestre, como si todos se presentaran en plazo.
- El ERP no registra si Hacienda acepta la devolución. Mientras la 4700 no baje, dice «aún sin cobrar».
- La comprobación «Modelos trimestrales frente a las liquidaciones» mira el neto. Los desvíos opuestos los enseñan las comprobaciones de la 472 y de la 477.
- Las instrucciones publicadas del 420 y del 425 no dicen de qué año son. Falta confirmar sus casillas en el programa de ayuda de la Agencia Tributaria Canaria.

## Cómo explicarlo

> «Una empresa tenía 210 € de IVA a favor de septiembre y 105 € de diciembre. Al pedir la devolución, el programa pedía solo 105 € y guardaba los 210 € para usarlos otra vez. La contabilidad cuadraba, y por eso nadie lo veía.
>
> La ley dice que se pide el saldo a 31 de diciembre, no el del trimestre, y que lo pedido ya no se compensa. Ahora pide 315 €, y una prueba lo comprueba con la venta de enero, que es donde salía el error.»
