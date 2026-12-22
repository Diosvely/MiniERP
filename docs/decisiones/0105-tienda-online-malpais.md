# ADR 0105 · Caso 3 de 5: «Malpaís Cosmética» (ficticio): liquidaciones, devoluciones esperadas y lo que deja cada pedido

- **Fecha:** 2026-12-21
- **Versión:** v0.94.0 (migración 0133, pruebas fase 117; fase 116 ajustada por AF-138)
- **Estado:** aceptada (diseño v0.94.0 «Caso 3 de 5: tienda online» de Diosvely). Los criterios contables y fiscales
  del §2 del diseño (AF-140) están **pendientes de validar por Diosvely** (abajo).

## Contexto

En una tienda online vender es fácil; quedarse con el dinero, no. Cobra a través de otros (la pasarela y el marketplace),
que se quedan una parte. Parte de lo vendido vuelve. Y desde Canarias, vender a la Península o a Europa es exportar. El
ERP no sabía anotar una liquidación, ni contar las devoluciones antes de que lleguen, ni decir cuánto deja un pedido.
Como en los casos 1 y 2, son piezas generales: sirven a cualquier empresa que cobre por medio de otra o que acepte
devoluciones.

## Decisión

1. **E1 · Comisión fija por operación.** `erp.post_daily_sales` admite una parte fija por cobro además del porcentaje
   (`card_fee_fixed`, `card_operations`), el envío cobrado y los pedidos de cada línea, y lo que cobra un intermediario.
   Sin esos datos nuevos, la caja diaria funciona igual que antes.
2. **E2 · Liquidaciones** (`erp.payment_intermediaries`, `erp.settlements`). La venta se anota **entera** y queda en la
   **440** del intermediario. Al liquidar: **572** el neto, **623** la comisión y **430** los reembolsos que ya hizo,
   contra la 440. `erp.post_settlement` no guarda una liquidación que no cuadre con lo cobrado y con las devoluciones
   anotadas.
3. **E3 · Devoluciones esperadas** (`erp.return_policies`, `erp.sales_returns`, `erp.return_months`). Cada canal tiene su
   porcentaje, con fecha de inicio. A fin de mes, `erp.returns_month_end` deja la cuenta en su objetivo:
   - ventas: **708 contra 4999**, por `objetivo − (apertura − devuelto en el mes)`;
   - mercancía que volverá y se puede vender: **300 contra 610**, al coste, con la misma regla.

   La devolución real (`erp.post_return`) hace una **rectificativa** (serie R) con el IGIC que llevaba la venta, usa la
   4999 y no vuelve a bajar las ventas. No puede volver más de lo vendido.
4. **E4 · Ficha de tienda online.** Plantilla `online` en `erp.sector_kpis`: pedidos, pedido medio, devolución esperada
   y real, envío por pedido, **lo que deja cada pedido** (total y por canal), comisiones y resultado sobre ventas.
5. **Margen por canal con los departamentos de la v0.93.** Cada canal es un departamento que vende y lo de todos va a
   «Comunes». Es la misma cuenta que cuadra con la PyG; no se crea otra. Si la empresa no tiene «Debajo del GOP», la
   pantalla habla de canales y de contribución en vez de GOP.
6. **El caso `malpais_cosmetica`:** Tenerife, 2026, IGIC, web propia y marketplace. Enero exacto según el §3 del diseño;
   febrero a diciembre por regla; Black Friday en noviembre. Se carga por meses.
7. **Web:** grupo «Tienda online» con «Liquidaciones» y «Devoluciones»; «Caja diaria» con el día de una tienda online;
   la ficha y la pestaña de «Lo que hay detrás». Todo lo que crea pide confirmación. La caja, el recuento y los márgenes
   pasan a un solo grupo, «Caja y margen», porque un área tiene como mucho cuatro.
8. **AF-138, opción A (cambia el ADR 0104).** El depósito del hotel es un **anticipo**: lleva su factura y su IGIC al
   cobrarlo, como dice el ADR 0069. La factura de salida descuenta el depósito y su IGIC.
   - Cambia **cuándo** se declara el IGIC, no cuánto. En enero, el repercutido del hotel pasa de 30.200,24 a
     **30.567,88 €**: +1.750,00 de los depósitos cobrados y −1.382,36 de los que venían del año anterior.
   - No cambian la 438 (25.000 €), el GOP ni el resultado.
   - Las estancias que ya existían siguen con su asiento antiguo. Un caso del hotel creado antes se ve igual hasta que se
     vuelve a crear.
   - No se ha leído el artículo del IGIC en su fuente oficial: pendiente de validar.

## Cifras

**Enero (exacto, §3):** 3.000 pedidos, 120.000,00 € de producto y 8.400,00 € de envío; IGIC 2.240,00 €. Devoluciones
esperadas 11.200,00 €; ajuste de ventas 12.200,00 €; derecho a recuperar 3.360,00 € (ajuste 3.660,00 €). Pasarela
1.761,12 €; marketplace: 40.560,00 cobrados, 6.000,00 de comisión y 4.000,00 de reembolsos, 30.560,00 al banco en dos
liquidaciones de 15.280,00. Resultado 11.248,88 €.

**Contribución por canal, mes a mes** (sin impuesto sobre sociedades ni cierre):

| Mes | Web propia | Por pedido | Marketplace | Por pedido | Resultado |
|---|---:|---:|---:|---:|---:|
| Enero | 22.288,88 | 11,14 | 4.260,00 | 4,26 | 11.248,88 |
| Febrero a octubre (cada mes) | 22.618,88 | 11,31 | 4.360,00 | 4,36 | 11.678,88 |
| Noviembre | 39.112,96 | 9,78 | 8.520,00 | 2,84 | 32.332,96 |
| Diciembre | 21.178,88 | 10,59 | 40,00 | 0,04 | 5.918,88 |
| **Año** | **286.150,64** | | **52.060,00** | | **154.610,64** |

Todos los meses cuadran con la PyG. Ninguna cifra del diseño se ha ajustado.

**Lo que enseña diciembre.** El marketplace deja solo 40,00 € en diciembre. En noviembre se vendió el triple y se esperó
un 20 % de vuelta, así que en diciembre vuelven 600 paquetes, y traerlos cuesta 9 € cada uno. Ese transporte se anota
cuando ocurre: el pasivo de noviembre recoge el dinero que se devolverá, pero **no el porte de vuelta**. Por eso noviembre
sale algo mejor de lo que fue. No se ha tocado: si hay que provisionar el porte, es una decisión de Diosvely.

## Medidor (§4 del diseño)

| N.º | Operación | Antes | Después |
|---:|---|---|---|
| 1 | Ventas en Canarias con IGIC | cubierta | cubierta |
| 2 | Exportación a Península y UE | cubierta | cubierta |
| 3 | Envío cobrado, en la base | cubierta | cubierta |
| 4 | Pasarela con % y parte fija | con apaño | **cubierta** (E1) |
| 5 | Liquidación del marketplace | no | **cubierta** (E2) |
| 6 | Devoluciones esperadas | no | **cubierta** (E3) |
| 7 | Devolución real | con apaño | **cubierta** (E3) |
| 8 | Compras y recuento | cubierta | cubierta |
| 9 | Envíos y aduanas | cubierta | cubierta |
| 10 | Publicidad y programa | cubierta | cubierta |
| 11 | Margen por canal | cubierta | cubierta |
| 12 | Contribución por pedido e indicadores | no | **cubierta** (E4) |
| 13 | Presupuesto | con apaño | con apaño (**cubierta** desde la v0.97.0, ADR 0108) |
| 14 | Cierre e impuesto sobre sociedades | cubierta | cubierta |
| 15 | Nómina | cubierta | cubierta |

| Parte | Antes | Después |
|---|---:|---:|
| Financiera | 8 / 12 (67 %) | 12 / 12 (100 %) |
| Gestión | 1 / 3 (33 %) | 2 / 3 (67 %) |
| **Total** | **9 / 15 (60 %)** | **14 / 15 (93 %)** |

## Cómo explicarlo

**La venta se anota entera.** El marketplace cobra 100 €, se queda 15 y te ingresa 85. No has vendido 85: has vendido 100
y vender allí te ha costado 15. Si anotas solo lo que llega al banco, parece que vendes menos y que vender no cuesta nada.

**Las devoluciones se cuentan antes de que lleguen.** Si de cada 100 € vuelven 8, esos 8 no son tuyos: se los debes al
cliente aunque aún no los haya pedido. Por eso a fin de mes se restan de las ventas y quedan como deuda (4999). A cambio,
la mercancía que volverá sí es tuya: es un activo (300). Cuando el paquete llega, se usa esa deuda y las ventas ya no
bajan otra vez.

**Lo que manda es lo que deja un pedido.** En enero, un pedido de 44,20 € en la web deja 11,14 €. Uno de 40,00 € en el
marketplace deja 4,26 €. Los dos venden lo mismo; no ganan lo mismo.

**El Black Friday llena la caja.** En noviembre se venden 7.000 pedidos en vez de 3.000. Cada uno deja menos: 9,78 € en la
web y 2,84 € en el marketplace. El resultado sube por la cantidad, y parte de la factura llega en diciembre.

## Alternativas descartadas

- **Anotar el neto del marketplace como venta:** esconde la comisión y las devoluciones, y el IGIC no cuadra.
- **Bajar las ventas cuando llega el paquete:** noviembre parecería mejor y diciembre, peor de lo que fueron.
- **Una cuenta de resultados nueva por canal:** los departamentos de la v0.93 ya la dan y cuadran con la PyG.
- **La 438 para las devoluciones esperadas:** el diseño elige la 4999; la 438 son anticipos de clientes.

## Pendiente de validar por Diosvely

- **Criterios del §2 del diseño (AF-140):** IGIC del 7 % para la cosmética (es un parámetro; el AIEM queda fuera);
  exportación exenta con prueba de salida; comisión de la pasarela exenta a la 626; comisión del marketplace a la 623
  **sin IGIC** (falta decidir si lleva IGIC o inversión del sujeto pasivo); envío cobrado con el tipo de lo vendido; 4999
  o 438; subcuenta 300 para el derecho a recuperar; contracargo tratado como devolución.
- **Norma de las devoluciones:** el diseño cita el RD 1/2021 (y la Resolución del ICAC de 10-02-2021). Son reglas del plan
  general; falta confirmar que valgan igual para una empresa que use el plan PYMES.
- **Ventanillas del IVA (solo nota, sin función):** la ventanilla única de la UE no se usa vendiendo desde Canarias; para
  envíos de hasta 150 € existe la ventanilla de importación.
- **AF-138:** el artículo del IGIC sobre anticipos no se ha leído en su fuente. Y cuando el cliente del hotel no viene,
  el IGIC de su depósito queda declarado: falta decidir si se rectifica.
- **Decisiones mías para el caso:** devoluciones los días 10 y 25; liquidaciones el 15 y a fin de mes; el 25 % de lo que
  vuelve de la web es de Canarias y lo del marketplace, todo de fuera; transporte exterior, portes de vuelta y aduanas
  sin IGIC, y el local al 7 %; compras a un proveedor, al 7 % y a 30 días; banco de apertura 140.700 €; Seguridad Social
  de la empresa 24 % del coste de personal e IRPF 15 %.
- El archivo `plan-casos-sectoriales.md` que cita el diseño no está en el repositorio: se ha trabajado con el encargo.

## Lo que queda

- Presupuesto propio de la tienda online (fila 13), tras el caso 5.
- Los casos 4 y 5.
