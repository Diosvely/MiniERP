# ADR 0093 · Costes VIII: costes por pedidos en una imprenta (hoja de costes, tasa predeterminada y aplicados de más o de menos)

- **Fecha:** 2026-12-17
- **Versión:** v0.82.0 (migración 0121, pruebas fase 105)
- **Estado:** aceptada (diseño v0.82.0 de 17-12-2026, tercera versión del plan de gestión). Criterios de Control
  (AF-106): Resolución del ICAC de 14 de abril de 2015 (BOE-A-2015-4394), normas 2.ª, 4.ª, 7.ª y 8.ª (AF-107,
  corregido en la v0.83.0).

## Contexto

Las salsas se fabrican **por procesos**: todo igual, en serie, y el coste se reparte entre las unidades del mes (ADR
0083 a 0091). Una imprenta trabaja **por pedidos**: cada encargo es distinto y hay que saber cuánto costó cada uno y
cuánto se ganó con él. Era el gran hueco de temario. La base ya estaba: el almacén de la v0.81 (ADR 0092) dejó
preparado el pedido de cada vale.

**Norma:** Resolución del ICAC de 14-04-2015, normas 2.ª (coste de producción; 2.ª.4: las existencias nunca por encima
del coste), 4.ª (costes indirectos: imputación con base en la capacidad normal, 4.ª.2.b la subactividad a gasto, 4.ª.5
la tasa) y 7.ª y 8.ª (costes de comercialización y de administración, que no forman parte del coste de producción).
NRV 14.ª del PGC para el ingreso.

## Decisión

1. **Hoja de costes del pedido** (`erp.order_sheet`):
   - material: vales al pedido, menos devoluciones, valorados con el kárdex de la v0.81;
   - mano de obra directa: horas del pedido × coste de la hora del mes (MO directa real / horas directas del mes);
   - costes indirectos aplicados: horas de máquina del pedido × **tasa predeterminada**;
   - sin costes comerciales ni de administración (normas 7.ª y 8.ª): **el margen por pedido es analítico**.
2. **Tasa predeterminada anual** (`overhead_rates`) = indirectos de fabricación presupuestados del año / horas de máquina
   a **capacidad normal**, guardada en parte fija y variable. Se fija antes de empezar el año y **no cambia si ya hay
   horas en ese año** (normas 2.ª.1 y 4.ª.5).
3. **Costes reales del mes** (`order_month_costs`): mano de obra directa, indirectos fijos, indirectos variables y
   administración (fuera del coste), cada uno con su cuenta del grupo 6. **Cuadre obligatorio** para cerrar: grupo 6
   del mes = material del kárdex (vales − devoluciones + diferencias) + esos costes.
4. **Cierre del mes** (`erp.order_month_close`), con indirectos reales frente a aplicados:
   - **subactividad** = indirectos fijos reales × (1 − actividad real / normal), si la real es menor: gasto del periodo
     (norma 4.ª.2.b). Actividad = horas de máquina; normal = capacidad normal del año / 12;
   - **resto** = reales − subactividad − aplicados;
   - **criterio del ERP:** si el resto es como mucho el **5 % de lo aplicado**, va al coste de ventas del mes; si es
     mayor, se reparte entre los pedidos del mes (vendidos, terminados en almacén y en curso) en proporción a lo
     aplicado, con redondeo acumulado (la suma es exactamente el resto);
   - **la producción en curso nunca queda por encima del coste real** (norma 2.ª.4): si se aplicó de más, la parte de
     los pedidos en curso se les quita siempre, aunque sea poco importante; el resto va al coste de ventas. Si se
     aplicó de menos y es poco, el curso queda algo por debajo del real (prudente) y no se toca. El cierre lo comprueba
     antes de grabar.
5. **Existencias al cierre:** pedido sin terminar → **330 D / 710 H** por su coste acumulado; terminado y sin entregar →
   350 D / 712 H. Un solo asiento por mes, que primero **saca las existencias del mes anterior** (710 D / 330 H) y luego
   mete las nuevas: al terminar el pedido el mes siguiente, el asiento de la 330 se revierte. Los meses se cierran en
   orden y se reabren con contraasiento.
6. **Ingreso (NRV 14.ª):** en el caso, el contrato dice que el cliente **solo paga a la entrega**, sin derecho de cobro
   por lo hecho antes: el ingreso se reconoce al entregar y el pedido sin terminar es producción en curso. Un pedido con
   derecho de cobro por grado de avance **se rechaza al grabarlo** (fuera de esta versión) y la pantalla lo dice.
7. **Contabilidad dual, como Salsas:** el coste vive en las tablas de pedidos y cuadra con el grupo 6; el cierre solo
   contabiliza la 33 / 710 (y la 35 / 712). Los materiales salen del almacén (601 − 611).
8. **Reglas de uso:** un pedido terminado o entregado no admite vales ni horas; nada se apunta en un mes de pedidos
   cerrado; para apuntar horas hace falta la tasa del año; para cerrar hace falta el almacén activo.

## Consecuencias

- Caso nuevo **«Imprenta Tabaiba Azul, S. L. (ficticia)»** (mayo de 2026, diez pasos guiados): tasa 20 €/h (15 + 5);
  P-101 7.050 y P-102 3.600 (márgenes 2.450 y 1.200); P-103 8.550 en curso; subactividad 610; resto 140 (1,9 %) al
  coste de ventas; resultado de gestión = PyG contable = 1.400. Todas las cifras del diseño salen exactas (fase 105).
- Salsas no se toca: las fases 95 a 104 siguen igual (la 104 gana las pruebas de AF-102 y AF-105).
- La mano de obra del caso se carga como coste del mes (asiento 640 a 572), sin recibos de nómina.
- Si el almacén tiene saldo y su mes no está cerrado, el cuadre con el grupo 6 no sale (falta la 611): la pantalla
  pide cerrar antes el almacén.

## Qué no entra

- **El ingreso por grado de avance** (NRV 14.ª con derecho de cobro por lo hecho): sin producción en curso, con el
  ingreso según el avance. Se dice en pantalla y se rechaza al grabar.
- Los presupuestos a clientes (ofertas) y su comparación con el coste real del pedido.
- La nómina de la imprenta con recibos.

## Cómo explicarlo

**¿Procesos o pedidos?** Si todo lo que fabricas es igual (miles de frascos de mojo), el coste del mes se divide entre
las unidades: coste por procesos. Si cada encargo es distinto (catálogos para una editorial, carteles para un evento),
cada pedido lleva su propia ficha: coste por pedidos.

**La hoja de costes del pedido de catálogos.** Material: 2.100 € de vales menos 100 € de tinta que volvió = 2.000.
Mano de obra: 150 horas × 15 €/h = 2.250. Gastos generales: 140 horas de máquina × 20 €/h = 2.800. Total, 7.050 €. Se
vendió por 9.500: el pedido dejó 2.450 € (25,8 %).

**¿Por qué una tasa fijada a principio de año?** Porque el gasto real del mes (la luz, el renting, el encargado) no se
sabe hasta el cierre, y un presupuesto a un cliente no puede esperar. Se presupuestan 96.000 € de gastos generales para
4.800 horas de máquina: 20 € por hora.

**Aplicados de más o de menos.** En mayo los gastos generales reales fueron 7.950 y se aplicaron 7.200. ¿Dónde están
los 750 que faltan? Se trabajó menos de lo normal (360 horas de 400): 610 € de la máquina parada no son coste de ningún
pedido, son **subactividad** y van a gasto. Quedan 140 €, el 1,9 % de lo aplicado: como no llega al 5 %, van al coste
de ventas. Si hubiera sido más del 5 %, se habría repartido entre los pedidos.

**El pedido sin terminar.** El 31 de mayo los folletos siguen en la máquina: 8.550 € de coste que todavía no se han
vendido. No van a la cuenta de resultados, van al balance como producción en curso: 330 al Debe y 710 al Haber. En
junio, al entregarlos, el asiento se revierte y su coste pasa a la cuenta de resultados con la venta.

**Dos caminos, el mismo resultado.** Cuenta de gestión: ventas 14.300 − coste de los pedidos vendidos 10.650 − resto
140 − subactividad 610 − administración 1.500 = 1.400. PyG contable: ventas 14.300 + 710 8.550 − gastos 21.450 = 1.400.

## Alternativas descartadas

- **Aplicar los indirectos con los reales del mes** (sin tasa): exacto a posteriori, pero un presupuesto no puede
  esperar al cierre, y cada mes con poca actividad encarecería los pedidos (la subactividad acabaría en el producto,
  contra la norma 4.ª).
- **Repartir siempre el resto entre los pedidos:** más fiel, pero para diferencias pequeñas no compensa; la regla del
  5 % es el criterio del ERP y se dice en pantalla.
- **Un asiento por pedido** en la 330: más líneas sin enseñar nada nuevo; basta el total del curso a fin de mes.
- **Guardar la hoja de costes calculada:** se calcula siempre desde los vales, las horas y los cierres, como el kárdex
  (ADR 0092): no puede contar algo distinto de lo que hay.
