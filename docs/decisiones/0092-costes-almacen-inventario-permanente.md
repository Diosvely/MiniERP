# ADR 0092 · Costes VII: almacén con inventario permanente (vales, precio medio y FIFO)

- **Fecha:** 2026-12-16
- **Versión:** v0.81.0 (migración 0120, pruebas fase 104)
- **Estado:** aceptada (diseño v0.81.0 de 16-12-2026, segunda versión del plan de gestión). Control no dejó criterios
  propios: sigue la norma citada y Control lo revisa al publicarse. Es la base de los costes por pedidos (0.82).

## Contexto

Hasta la v0.80, el material de cada centro se escribía a mano en el parte del mes. No había almacén: ni saldo de cada
material, ni vales, ni manera de saber a qué precio sale lo que se gasta cuando se compra a precios distintos. Sin vales
no hay hoja de costes de un pedido.

**Norma:** NRV 10.ª del PGC (se admiten el precio medio ponderado y el FIFO; el LIFO no); cuentas 31 y 32
(existencias), 601 y 602 (compras) y 611 y 612 (variación de existencias).

## Decisión

1. **Materiales** (`materials`): código, unidad (kg, l, unidades), cuenta de existencias (310 o 320) y de compras (601 o
   602), emparejadas (31 con 601, 32 con 602).
2. **Método por empresa y año** (`stock_methods`): precio medio ponderado por defecto, o FIFO. **No se cambia en un año
   con movimientos**; un año sin fila sigue con el método anterior. **El método se mantiene en el tiempo** (AF-103,
   v0.82.0): cambiarlo otro año es un cambio de criterio, que se justifica y se explica en la memoria. Al cambiar de año a otro método, el saldo pasa
   entero (a FIFO, como un lote al precio medio; a precio medio, saldo € / saldo en cantidad).
3. **El kárdex** (`stock_moves`), con fecha y en orden: compra (solo desde la factura recibida, con material y cantidad
   en la línea, a su importe sin impuestos), vale a un centro de producción (`order_id` preparado y vacío para la 0.82),
   devolución de un vale y recuento. **Sin stock negativo.** Nada con fecha anterior al último movimiento del material
   ni dentro de un mes de almacén cerrado.
4. **Una sola función valora** (`erp.stock_valuate`), siempre desde el primer movimiento:
   - **precio medio:** se recalcula en cada entrada con cantidades y precios ((cantidad × precio medio + importe que
     entra) / cantidad nueva); las salidas van al precio medio del momento, redondeadas a céntimos; el saldo en € es el
     acumulado (si una salida se lo lleva todo, se lleva el saldo exacto);
   - **FIFO:** cada entrada es un lote (`stock_lots`); las salidas toman del más antiguo y pueden tomar de varios;
   - **devolución:** al coste con el que salió (precio medio: el de esa salida; FIFO: vuelve a sus lotes, del último
     que tomó hacia atrás);
   - **recuento:** lo contado sustituye a lo teórico; si falta, sale como una salida; si sobra, entra al precio medio
     (FIFO: al coste del lote más reciente).
   La comparación de métodos (`erp.stock_compare_methods`) llama a la misma función con el otro método: no guarda nada.
5. **Diferencia de inventario** = (físico − teórico) × coste unitario. **Criterio del ERP (AF-104, v0.82.0):** la
   diferencia del recuento es **gasto del periodo** (o ingreso, si sobra); en contabilidad queda dentro de la 61. Una
   merma propia del proceso de fabricación sí es coste del producto (ADR 0084).
6. **Contabilidad** (método del PGC, inventario permanente extracontable): las compras van a la 601 / 602 como siempre;
   el **cierre de almacén del mes** (`erp.stock_close_month`) contabiliza el saldo final del kárdex contra la variación
   de existencias (31 D / 611 H por el aumento, al revés por la disminución). **Cuadre obligatorio:** compras de la
   contabilidad − variación = consumo de los vales + diferencias de inventario. Los meses se cierran en orden y se
   reabren con contraasiento. La 31 y la 32 pasan a ser cuentas controladas también por el almacén.
7. **Enlace con costes:** si la empresa tiene el almacén activo ese mes, el material de cada centro sale de los vales
   (vales − devoluciones, repartidos por la base del centro) y lo escrito a mano en el parte no cuenta; las
   diferencias de inventario van a lo no incorporable. En el cuadre con el grupo 6, la 611 / 612 se suma a su 601 /
   602. **Enero a abril no cambian:** el almacén del caso empieza en mayo, y mayo no se calcula en costes.

## Consecuencias

- El caso «Salsas Laurisilva» tiene mayo en el almacén con todas las cifras del diseño exactas (fase 104).
- Con el almacén activo, **toda** compra a la 601 / 602 del mes tiene que ser de un material del almacén, o el cuadre
  no sale. Es lo que se quiere enseñar: el almacén lo explica todo.
- Si una empresa lleva almacén, el inventario del cierre del ejercicio ya no hace falta para la 31 / 32: el cierre de
  almacén de diciembre deja el saldo. **AF-105 (v0.82.0):** `post_inventory` rechaza la 31 / 32 con el almacén activo
  (y no las pide), y el paso 8 del asistente de cierre lo explica. **Activar el almacén solo con la 31 / 32 a cero:
  su saldo anterior no se carga en el kárdex.**
- **AF-102 (v0.82.0):** el impuesto no recuperable (prorrata o recargo de equivalencia) forma parte del precio de
  compra (NRV 10.ª) y entra en el kárdex: importe de la entrada = base + cuota y recargo no deducibles, repartidos por
  base entre las líneas de su tipo (redondeo acumulado). **Transportes, seguros y descuentos en factura aparte no
  entran aún en el precio del kárdex (simplificación).**
- Una rectificativa de compra con material todavía no mueve el almacén (se rechaza: se registra sin material).

## Cómo explicarlo

**El kárdex es la ficha del almacén.** Cada compra suma, cada vale resta y cada fila deja el saldo. Por eso se llama
inventario permanente: se sabe cuánto hay cada día sin contar.

**Precio medio o FIFO: ¿cuánto me costó lo que gasté?** En mayo se compra aceite a 5,00 y luego a 5,40.
- Con **precio medio**, el segundo vale sale a 5,285714 €/kg: la mezcla de lo que había (200 kg a 5,00) y lo nuevo
  (500 kg a 5,40).
- Con **FIFO**, sale primero lo más viejo: 200 kg a 5,00 y 250 a 5,40.
- El consumo sale **29,71 € más caro** con precio medio y el almacén final **29,14 € más barato**. La suma es la misma:
  **5.700 €, lo que se compró. El método no cambia el gasto total: lo reparte entre lo que se consume y lo que queda.**

**El recuento: el almacén dice 260 kg, pero en la estantería hay 255.** Los 5 kg que faltan (26,43 €) no se pueden
cargar a los mojos: no se usaron para hacerlos. Son un gasto del periodo.

**Inventario permanente frente a la contabilidad.** El kárdex sabe el saldo cada día; la contabilidad lo recoge a fin
de mes con un solo asiento: 310 al Debe y 611 al Haber, 1.347,86. Y cuadra: compras 5.700 − variación 1.347,86 =
4.352,14, que es el consumo de los vales (4.325,71) más la diferencia (26,43).

## Alternativas descartadas

- **Inventario permanente contable** (cada vale con su asiento 61 / 31): el PGC español usa el método de compras y
  variación; un asiento por vale llenaría el diario sin enseñar nada nuevo.
- **Guardar la valoración incrementalmente** (sin volver a valorar desde el principio): más rápido, pero dos caminos
  (el guardado y el de la comparación) que podrían contar cosas distintas. Con volúmenes de práctica, valorar de nuevo
  es inmediato.
- **Permitir movimientos con fecha anterior** revalorando todo lo posterior: posible con la misma función, pero
  cambiaría vales ya usados en costes. Se deja para cuando haga falta.
- **Diferencia de inventario como coste del producto:** la merma normal ya va en el coste (ADR 0084); la diferencia del
  recuento no se sabe a qué producto pertenece.
