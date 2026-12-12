# ADR 0084 · Costes por procesos (capa 2): producción en curso, merma anormal y precio medio

- **Fecha:** 2026-12-11
- **Versión:** v0.73.0 (migración 0112, pruebas fase 96)
- **Estado:** aceptada (diseño v0.73.0 de 11-12-2026; Diosvely elige la **lectura A** de la merma anormal, AF-70).
  Segunda capa del plan de costes, sobre el ADR 0083.

## Contexto

La capa 1 (v0.72.0) calculaba el coste de un frasco en un mes perfecto: todo lo que entraba salía terminado, la merma
era siempre la normal y el almacén empezaba vacío. En una fábrica de verdad, a fin de mes queda producto a medio hacer,
a veces se pierde más de lo normal y en el almacén quedan cajas del mes anterior a otro coste. El caso Salsas
Laurisilva sigue con **febrero de 2026**, donde pasan las tres cosas.

## Decisión

1. **Merma normal por centro** (`cost_centers.normal_scrap_pct`; el CC 01, un 10 % de lo bruto). La merma del mes
   (`cost_flows.qty_scrap`) que supera la normal es **anormal**:
   - la Resolución del ICAC de 14-04-2015 (norma 6.ª.1) incluye en el coste las mermas «inherentes o necesarias» de la
     fabricación (v0.74.0, AF-72: la anormal no lo es);
   - la NIC 2 (párrafo 16.a) excluye del coste las cantidades anormales de desperdicio;
   - **criterio del ERP (lectura A, AF-70):** la merma hasta el porcentaje normal del centro es coste del producto; lo
     que lo supera es **gasto del periodo** (no se activa), como la subactividad (norma 4.ª).
   Se valora al **coste por unidad buena esperada** del centro: su coste entre lo que habría salido con solo la merma
   normal (en el caso, 2.520 / 360 = 7,00 €/kg; 20 kg = 140 €).
2. **Producción en curso por unidades equivalentes, método de la media** (`cost_flows.wip_qty` y `wip_pct`). En cada
   centro, lo recibido del centro anterior y el material entran al 100 %; la conversión, según el grado de avance. La
   producción en curso inicial sale del mes anterior cerrado (`erp.cost_wip`, que se guarda al cerrar) y se suma a lo
   del mes. Enero terminó en 0, así que en febrero la media y el FIFO dan lo mismo; se usa la media, coherente con el
   almacén. La base de reparto «lo que sale» cuenta también en unidades equivalentes.
3. **Precio medio ponderado con existencia inicial** (NRV 10.ª): coste medio = (valor inicial + coste de lo producido)
   / (cajas iniciales + producidas); **valor final = redondeo a céntimos de cajas finales × valor total / cajas
   totales**. La existencia inicial es la final del mes anterior cerrado.
4. **Enlace con la financiera al cerrar:** 350 / 712 por la variación de productos terminados y **330 / 710** por la de
   la producción en curso, cada uno en su asiento y solo si no es 0. Reabrir anula los dos con su contrario.
5. **Orden de los meses:** no se cierra un mes con uno anterior abierto, ni se reabre con uno posterior cerrado (la
   0111 ya lo comprobaba; la fase 96 lo prueba con enero y febrero).
6. **Cuentas controladas:** la 33 y la 710, del inventario del cierre y de costes, como la 35 y la 712.
7. **Las reglas viven en SQL:** `erp.cost_step` (un centro y un producto), `erp.cost_month_calc` (añade unidades
   equivalentes, `wip`, merma anormal, `warehouse` y `destination`), `erp.close_cost_month` y `erp.reopen_cost_month`.
   La web solo dibuja.
8. **El caso:** la verdura y el aceite se compran con **IGIC 0 %** (Ley 4/2012 de Canarias, art. 52; AF-67), también
   en enero: cambian el IGIC soportado y el pago al proveedor, no el coste ni la PyG. Febrero: pimiento verde a 4,30
   €/kg, un lote podrido (merma del 15 %) y 100 kg de mojo verde en reposo al 50 %. En «hasta el cierre», enero y
   febrero quedan en borrador; en «completo», los dos cerrados.
   **El tipo del IGIC de las ventas de mojo (7 %) queda pendiente de validar por Diosvely (AF-68).**

### Simplificaciones que siguen

- Una producción en curso y una merma anormal en el mismo centro y producto se calculan juntas (las dos cuentan en las
  unidades equivalentes), pero el caso no lo enseña.
- Sin existencias de materias primas; mano de obra y Seguridad Social juntas en el grupo 64.
- Quedan para la capa 3: el coste estándar, las desviaciones y la subactividad (norma 4.ª). *Hecho en la v0.74.0 (ADR 0085).* Capa 4: margen y punto
  muerto. Capa 5: presupuesto. Defectuosos y rechazos, más adelante.

## Consecuencias

- Las cifras de enero no cambian (fase 95). Febrero: 32,175 / 34,10 / 34,75 € por caja; coste de fábrica 29.110 € =
  terminado 28.345 + en curso 625 + merma anormal 140; cuadre con el grupo 6 de 31.410 €; almacén final 4.664,69 €;
  PyG de febrero 22.236,44 € (= ventas 52.380 − coste de lo vendido 27.703,56 − merma anormal 140 − administración
  2.300).
- El escandallo enseña qué sale de cada centro y qué se queda; un gráfico nuevo, «Dónde ha ido el coste del mes».
- La fase 95 cambia en dos líneas: el modo «completo» del caso ya trae dos meses (se mira enero).

## Cómo explicarlo

**Unidades equivalentes:** si a fin de mes tienes 100 kg de mojo a medio hacer, ya llevan toda la verdura, el aceite y
las especias, pero solo la mitad del trabajo. Para el material cuentan como 100 kg; para el trabajo, como 50. Así el
coste del mes se reparte entre lo terminado y lo que queda en el tanque, y lo que queda vale 625 €, no 0.

**Merma normal y anormal:** pelar pimientos siempre tira un 10 %: eso lo paga el frasco, porque sin esa pérdida no hay
mojo. Pero si un lote se pudre y se tira un 15 %, ese 5 % de más no es culpa del producto: es un accidente del mes y va
a la PyG (140 €). El pimiento sube el verde **0,40 €/caja** (de 4,00 a 4,30 €/kg) y la receta de febrero (menos sal y
especias por kg) lo baja 0,15 €: neto, **0,25 €** por caja. Y aun así no paga la merma del lote podrido. *(v0.74.0,
AF-71)*

**Precio medio ponderado:** en el almacén quedaban 20 cajas de enero a 33,85 € y llegan 250 de febrero a 34,10 €. No
se sabe de qué lote es cada caja vendida, así que todas valen la media: 9.202 € / 270 cajas = 34,08 €.

**El orden de los meses:** febrero empieza con lo que dejó enero. Si enero no está cerrado, febrero no sabe con qué
empieza; y si febrero está cerrado, reabrir enero le cambiaría el punto de partida.

## Alternativas descartadas

- **Meter la merma anormal en el coste del producto (lectura B):** la NIC 2 excluye lo anormal y el criterio es el
  mismo que la subactividad. Diosvely eligió la lectura A. *v0.74.0 (AF-72): la norma 6.ª.1 de la Resolución del ICAC
  no habla de mermas sin distinguir: incluye en el coste las mermas «inherentes o necesarias» de la fabricación, así
  que la lectura A tiene apoyo en la norma española, además de en la NIC 2.*
- **FIFO para la producción en curso:** con la inicial en 0 da lo mismo este mes; la media es coherente con el almacén.
- **Un solo asiento con 35 y 33:** dos asientos separan lo que se estudia (productos terminados frente a en curso) y
  cada uno se ve nacer al cerrar.
