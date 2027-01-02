# ADR 0103 · Caso 1 de 5: supermercado «Autoservicio Tajinaste Rojo» (ficticio) y el área Comercio

- **Fecha:** 2026-12-21
- **Versión:** v0.92.0 (migración 0131, pruebas fase 115; fase 114 ampliada por AF-131)
- **Nota (v1.21.12):** la regla AF-131, pagar un anticipo en divisa al tipo de su factura, la cambia el ADR 0143
- **Estado:** aceptada (diseño v0.92.0 «Caso 1 de 5: supermercado» de Diosvely). Los criterios contables y fiscales
  están **pendientes de validar por Diosvely** (abajo).

## Contexto

Hasta ahora los casos eran una fábrica (salsas) y talleres. Un comercio funciona de otra forma: no hace una factura por
cada venta, no sigue cada producto con un kárdex y gana poco por venta, pero cobra al momento y paga a 30 o 60 días.
Para enseñarlo hacían falta tres piezas que el ERP no tenía: la **caja del día**, el **recuento por familias** (el
inventario periódico) y una **ficha con los indicadores del sector**. Son piezas comunes: servirán a los otros cuatro
casos de negocio (y a la hostelería).

## Decisión

1. **Caja diaria** (`daily_sales`, `daily_sales_lines`, `erp.post_daily_sales`, `erp.daily_sales_month`). Una caja por
   día y empresa. Un solo asiento: 570 lo contado y 572 la tarjeta neta al debe, 626 la comisión del banco, 678 si
   falta dinero; al haber, una cuenta 70 por familia, una 477 por tipo de IGIC y 778 si sobra. El resumen del día se
   guarda además como documento del libro registro (`invoices.document_kind = 'daily_summary'`, número `T-AAAA-MMDD`),
   para que la liquidación del IGIC cuadre con la contabilidad.
2. **Recuento y mermas** (`goods_families`, `goods_shrinkage`, `goods_counts`, `erp.record_shrinkage`,
   `erp.post_goods_count`, `erp.undo_goods_count`, `erp.goods_margin`). Cada familia tiene su margen objetivo, su IGIC
   y sus días de pago, y sus cuentas 300/600/610/700 (y 609 para los rappels). A fin de mes se escribe lo que queda a
   coste; la variación va a la 610 en un asiento. La merma conocida se anota (no es asiento: ya está dentro de la 610)
   y la desconocida sale por el **método del margen**: coste real − coste teórico − merma conocida. Solo se deshace el
   último recuento; no se cuenta un mes cerrado ni uno anterior a otro ya contado.
3. **Ficha del sector** (`business_facts`, `erp.save_business_facts`, `erp.sector_kpis`): margen bruto, merma (conocida
   y desconocida), días de stock, plazo de pago, plazo de cobro, ciclo de caja, ventas por m², tique medio, margen neto
   y fondo de maniobra. Cada indicador trae sus partes para enseñar la cuenta.
4. **Caso `tajinaste_rojo`** (16 pasos): apertura, enero exacto y febrero a diciembre con la regla del diseño (índices
   1,00·1,00·1,05·1,05·1,00·1,00·1,10·1,15·1,00·1,00·1,05·1,20; rappel de bebidas el 31-03 de 1.246,35 + IGIC 87,24 a la
   609; avería de la cámara el 08-08 de 6.000 en frescos). Se **carga por meses** (`case_loads`, `erp.case_continue`):
   cada llamada de la web tiene un tope de unos segundos y doce meses de cajas diarias no caben en una.
5. **Web:** área nueva **«Comercio»** con «Caja diaria», «Recuento y mermas», «Margen por familia», «Ficha del sector» y
   «Lo que hay detrás». Todo lo que crea pide confirmación en un diálogo. Gráficos en SVG a mano.
6. **Control:** AF-128 (sin nombres comerciales en los comentarios del código y de las migraciones), AF-131 (un anticipo
   en divisa se paga o se cobra al tipo de su factura, con aviso; prueba en la fase 114), AF-133 (aviso en el caso de
   salsas: la importación paga el IGIC en la aduana), AF-129 y AF-132 (notas en los ADR 0100 a 0102).

## Las cifras del caso

Enero sale **exacto** (fase 115, asiento a asiento): ventas 300.000, IGIC 8.340, efectivo 107.919 (contado 107.909:
faltan 10 el 20-01), tarjeta 200.421, comisión 801,60, 12.000 tiques, tique medio 25,70; margen 76.270 (25,42 %),
mermas 3.250 conocida y 1.150 desconocida; resultado 7.458,40.

Meses 2 a 12, tal como salen de la regla (sin ajustar nada):

| Mes | IGIC repercutido | Comisión tarjeta | Margen bruto | Resultado |
|---|---:|---:|---:|---:|
| Febrero | 8.340,09 | 801,64 | 25,42 % | 7.468,36 |
| Marzo | 8.757,20 | 841,65 | 25,82 % | 12.488,20 |
| Abril | 8.757,00 | 841,80 | 25,42 % | 11.241,70 |
| Mayo | 8.339,94 | 801,66 | 25,42 % | 7.468,34 |
| Junio | 8.340,00 | 801,60 | 25,42 % | 7.468,40 |
| Julio | 9.173,85 | 881,95 | 25,42 % | 15.015,05 |
| Agosto | 9.591,09 | 921,94 | 23,68 % (frescos 20,75 %) | 12.788,56 |
| Septiembre | 8.340,00 | 801,60 | 25,42 % | 7.468,40 |
| Octubre | 8.339,94 | 801,66 | 25,42 % | 7.468,34 |
| Noviembre | 8.757,00 | 841,80 | 25,42 % | 11.241,70 |
| Diciembre | 10.008,00 | 962,10 | 25,42 % | 22.561,90 |

- **Año:** IGIC repercutido 105.084,11 · comisiones 10.101,00 · **resultado antes de impuestos 130.137,35 €** (el caso no
  calcula el Impuesto sobre Sociedades ni cierra el ejercicio: lo hace quien estudia).
- Los céntimos de febrero, mayo y octubre (8.340,09; 8.339,94) salen de redondear cada día por tipo de IGIC: no se han
  ajustado.
- Al 31-12: caja 4.316,76 · banco 236.781,26 · existencias 123.500.

## Medidor de cobertura (§4 del diseño)

| | Antes | Después |
|---|---:|---:|
| Total | 9/17 (53 %) | 16/17 (94 %) |
| Financiera | 9/13 | 13/13 |
| Gestión | 0/4 | 3/4 |

Queda con apaño el **presupuesto de comercio**: se puede hacer con el presupuesto de costes (por familias como
productos), pero no tiene pantalla propia. **Desde la v0.97.0 está cubierto** (ADR 0108).

## Cómo explicarlo

**Una caja al día.** En el súper nadie hace una factura por cada barra de pan. Al cerrar, la caja dice cuánto se vendió
de cada familia y cuánto IGIC lleva. Eso es un asiento: el efectivo a la caja, la tarjeta al banco (menos lo que se
queda el banco) y las ventas a sus cuentas. Si al contar falta dinero, es un gasto (678).

**Se cuenta a fin de mes.** No se sabe cada día cuántos yogures quedan. A fin de mes se cuenta lo que hay en cada
familia y se valora a coste. Lo que había al empezar + lo que compraste − lo que queda = lo que te ha costado lo vendido.

**El margen descubre la merma.** Si en frutería vendes 100 y tu margen es del 28 %, la fruta te debía costar 72. Si te
costó 79, faltan 7: una parte la sabes (lo que tiraste porque se estropeó) y el resto no (robos, errores de precio,
mermas sin anotar). En agosto se rompió la cámara: 6.000 € de frescos a la basura, y el margen de frescos cae al 20,75 %.

**Gana poco, pero cobra antes de pagar.** De cada 100 € vendidos quedan 2,49 € de beneficio en enero. Pero cobra en el
momento y paga a 30 o 60 días: los proveedores financian la tienda. Por eso el fondo de maniobra es negativo y no pasa
nada.

## Alternativas descartadas

- **Una factura por tique:** miles de facturas al mes que nadie mira; el libro registro admite el resumen diario.
- **Reutilizar el almacén con kárdex (v0.81):** un súper no valora cada producto; el inventario periódico por familias
  es lo que se enseña en comercio.
- **Reutilizar `post_inventory` (un recuento al año):** el comercio cuenta cada mes.
- **La merma conocida como asiento propio:** se contaría dos veces; ya está dentro de la variación (610).
- **El rappel como menos merma:** el rappel va a la 609 y se resta del coste real, separado de la merma.
- **Cargar el caso de una vez:** tarda unos 3 s en local, por encima del tope de Supabase con carga; por meses, cada
  llamada tarda menos de medio segundo.

## Pendiente de validar por Diosvely

- El **resumen diario como documento del libro registro** (tique simplificado agrupado) y el IGIC por tipo
  redondeado al día.
- La **comisión de la tarjeta a la 626** (servicios bancarios) y el **descuadre a 678 / 778**.
- El **método del margen** para la merma desconocida y que la merma conocida no sea asiento.
- El **rappel a la 609** con factura rectificativa del proveedor y su IGIC.
- Los **tipos de IGIC** del caso: 0 % frescos y pan, 3 % alimentación y luz, 7 % bebidas y droguería.
- El **alquiler con retención del 19 %** (115) y la nómina resumida (111 por la 4751).
- Las **fórmulas de los indicadores**: días de stock con existencias medias del mes, plazo de pago ponderado por compras,
  ciclo de caja y fondo de maniobra desde el balance.
- Decisiones mías para el caso: modo guiado; proveedores de la apertura pagados con asientos; amortización con un
  asiento mensual (sin ficha de inmovilizado); el recuento de diciembre se deja a quien estudia en «hasta el cierre»; el
  IGIC del 4.º trimestre y la Seguridad Social de diciembre quedan pendientes de pago al 31-12.

## Lo que queda

- Presupuesto propio de comercio (por familias y meses).
- Los otros cuatro casos de negocio reutilizan estas piezas.
- El Impuesto sobre Sociedades y el cierre del ejercicio del caso, desde el asistente de cierre.
