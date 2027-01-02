# ADR 0142 · Los abonos del proveedor entran en el almacén, y el mes cuadra cuenta por cuenta

- **Fecha:** 2027-01-02
- **Versión:** v1.21.11 (migración 0166)
- **Estado:** aceptada. Diosvely aprobó los cinco cambios el 2027-01-02

## Contexto

La auditoría externa 08 revisó las existencias. Lo que se reprodujo:

| Caso | Qué pasaba | Qué debe pasar |
|---|---|---|
| Compra de 1.000 € y abono de 200 € en la 608 | El mes se cerraba con 1.000 € en la 310 | 800 € |
| El mismo abono en la 601 | El mes no se podía cerrar | Se cierra con 800 € |
| Error de +30 € en la 602 y −30 € en la 601 | El total cuadraba y se cerraba | Avisa de las dos cuentas |
| Compra de 3 kg por 10 €, un vale de 3 kg y tres devoluciones de 1 kg | Quedaban 9,99 € | 10 € |
| Año con el almacén de diciembre abierto | Se cerraba, con 600 € de material como gasto | No se cierra |
| Deterioro de materias primas con el almacén activo | Imposible | Se registra |

Al construirla apareció un error más: **el formulario de facturas no pedía el material ni la cantidad**. Solo los casos podían meter compras en el kárdex.

## Decisión

1. **Un abono con cantidad es una devolución y sin ella, una rebaja.** Los dos bajan el valor de las existencias y, por lo que ya se ha gastado, el consumo (Resolución del ICAC de 14 de abril de 2015, norma undécima, apartados 5 y 7).
2. **Cuánto sigue en el almacén lo dice el método.** Con FIFO, los lotes. Con precio medio no se sabe de qué compra sale cada vale, así que cada salida toma la misma parte de todas. Ese reparto es un criterio de este proyecto.
3. **Un rappel sin factura concreta** se reparte entre las compras a ese proveedor de los doce meses anteriores. También es un criterio del proyecto.
4. **Lo que vuelve de un vale después de una rebaja vuelve ya rebajado.** Si no, la rebaja contaría dos veces.
5. **Las salidas reparten el valor que queda**, no un precio redondeado. Así no se pierden céntimos.
6. **El mes cuadra por cuenta de compras.** La 6081 y la 6091 cuentan con la 601, y la 6082 y la 6092 con la 602.
7. **Un mes de almacén abierto impide cerrar el ejercicio** si sus existencias cambian o no cuadra. Un mes sin movimiento no molesta.
8. **Una materia prima se deteriora solo si el producto en el que entra se va a vender por debajo de su coste** (PGC, NRV 10.ª, apartado 2). El ERP no puede saberlo, así que lo pregunta.

## Alternativas descartadas

- **Llevar toda la rebaja al consumo del mes.** Es más fácil, pero deja el almacén más caro de lo que costó.
- **Rehacer los vales ya registrados con el precio rebajado.** Cambiaría meses cerrados. El abono es un hecho de su fecha.
- **Aplicar el redondeo nuevo a todo el histórico.** Movería céntimos en meses cerrados. Cada movimiento guarda la regla con la que nació.
- **Aceptar la 6080 para materias primas.** Es la cuenta de las devoluciones de mercaderías.
- **Un aviso, y no un bloqueo, al cerrar el año.** El resultado saldría mal por todo el valor del almacén.

## Consecuencias y límites

- Ningún asiento ni movimiento registrado cambia. Una empresa con compras de la 601 sin material ve ahora que su mes no cuadra.
- El caso de Salsas ya cargado conserva sus dos compras sin material. Al cargarlo de nuevo, entran en el almacén.
- El transporte facturado aparte sigue como gasto (ADR 0092).
- El kárdex empieza en cero. Si la 31 o la 32 tenían saldo, el ERP avisa pero no lo carga.

## Cómo explicarlo

> «Compras cien kilos de harina por 1.000 € y gastas cuarenta. Luego el proveedor te rebaja 100 €. ¿Dónde va esa rebaja? Sesenta euros abaratan la harina que te queda y cuarenta abaratan el pan que ya hiciste.
>
> El programa no hacía ninguna de las dos cosas. Dejaba la harina al precio viejo y encima decía que el mes cuadraba, porque solo miraba el total.
>
> Ahora mira cada cuenta por separado. Dos errores que se compensan dan un total perfecto, y por eso el total no basta.»
