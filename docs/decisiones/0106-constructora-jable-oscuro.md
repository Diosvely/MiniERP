# ADR 0106 · Caso 4 de 5: «Construcciones Jable Oscuro» (ficticio): avance, retenciones y margen por obra

- **Fecha:** 2026-12-22
- **Versión:** v0.95.0 (migración 0134, pruebas fase 118)
- **Estado:** aceptada (diseño v0.95.0 «Caso 4 de 5: constructora» de Diosvely). Los criterios contables y fiscales del
  §2 del diseño (AF-141) están **pendientes de validar por Diosvely** (abajo).

## Contexto

Una constructora vende obras que duran meses o años. Lo que factura (la certificación) casi nunca coincide con lo que ha
hecho, y el cliente se guarda un trozo de cada factura hasta que acaba la garantía. Una sola obra mala puede comerse el
año. El ERP no sabía ganar según se avanza, ni seguir una retención de garantía, ni anotar una pérdida prevista. Como en
los otros casos, son piezas generales: sirven a cualquier empresa con contratos largos (una instalación, un proyecto).

## Decisión

1. **K1 · Contratos** (`erp.contracts`, `erp.contract_revisions`, `erp.contract_months`). Se llaman contratos, no obras,
   porque sirven a más negocios. Cada uno es un **departamento** de la v0.93 con **una subcuenta de gasto propia** por
   clase de coste: el coste de un contrato es el de sus subcuentas, sin apuntarlo dos veces.
   - **Avance** = coste incurrido ÷ coste previsto. **Ingreso acumulado** = precio × avance. El ingreso del mes es la
     diferencia con el mes anterior, así que una revisión se corrige sola y no arrastra céntimos.
   - `erp.contract_month_end` anota el ingreso (**705**) y deja el saldo con el cliente en la **4309** (hecho y sin
     certificar) o en la **4999** (certificado de más).
   - La certificación (`erp.contract_certify`) es una factura normal que reduce ese saldo. No es ingreso.
   - **Pérdida prevista:** provisión = pérdida total − la que ya está en los resultados. Se dota en la **6954** contra la
     **4994** y se revierte por la **79544**.
   - Los meses se calculan en orden. Una revisión del coste vale desde su mes: los anteriores no se tocan.
2. **K2 · Retenciones de garantía** (`erp.retentions`, `erp.retention_moves`). La factura lleva el porcentaje y la fecha
   en que acaba la garantía. Lo retenido va a su propia subcuenta de la **430** o de la **400**, otra si vence a más de un
   año, y no cuenta como pendiente de la factura. El impuesto se devenga con la certificación entera. No se descuenta el
   valor del dinero en el tiempo.
3. **K2 · Venta con inversión del sujeto pasivo.** Código `IGIC_ISP_V`, al 0 % y solo para clientes empresa con NIF. No
   sale en la configuración de cada empresa: se activa al crear un contrato que la use.
4. **K3 · Ficha de constructora.** Plantilla `construction` en `erp.sector_kpis`: cartera, falta por gastar, margen
   previsto y real, saldos con los clientes y retenciones, en total y por contrato.
5. **El caso `jable_oscuro`:** Gran Canaria, 2026, IGIC, dos obras. Exacto según el §3 del diseño, cargado por meses.
6. **Web:** en «Facturación», grupo «Contratos» con «Contratos» y «Retenciones de garantía»; la retención en el formulario
   de facturas; la ficha y la pestaña de «Lo que hay detrás». Todo lo que crea pide confirmación.
7. **Arreglo.** `erp.create_partner` calculaba mal la subcuenta siguiente si el grupo tenía subcuentas que no son de
   terceros, como las de retenciones. Tiene su prueba en la fase 118.

## Cifras

| | Nave (A) | Vivienda (B) | Total |
|---|---:|---:|---:|
| Precio | 1.200.000 | 300.000 | 1.500.000 |
| Coste previsto | 1.000.000 | 270.000, y 320.000 desde septiembre | 1.320.000 |
| Coste en 2026 | 600.000 | 260.000 | 860.000 |
| Avance | 60 % | 81,25 % | |
| Ingreso en 2026 | 720.000 | 243.750 | 963.750 |
| Provisión a 31-12 | | 3.750 | 3.750 |
| **Margen** | **+120.000** | **−20.000** | **100.000** |
| Estructura | | | 96.500 |
| **Resultado** (sin impuesto sobre sociedades) | | | **3.500** |

Cartera 536.250 €; retenciones por cobrar 47.250 € y por pagar 12.000 €.

**Mes a mes** (saldo: + hecho sin certificar, − certificado de más):

| Mes | Ingreso A | Saldo A | Ingreso B | Saldo B | Provisión B |
|---|---:|---:|---:|---:|---:|
| Marzo | 48.000 | −22.000 | | | |
| Abril | 72.000 | −20.000 | | | |
| Mayo | 84.000 | −6.000 | | | |
| Junio | 84.000 | 8.000 | 33.333,33 | −1.666,67 | |
| Julio | 72.000 | 10.000 | 44.444,45 | 7.777,78 | |
| Agosto | 36.000 | −24.000 | 33.333,33 | 6.111,11 | |
| Septiembre | 84.000 | −10.000 | 20.138,89 | −8.750,00 | 11.250 |
| Octubre | 84.000 | 4.000 | 37.500,00 | −6.250,00 | 8.750 |
| Noviembre | 84.000 | 18.000 | 37.500,00 | −3.750,00 | 6.250 |
| Diciembre | 72.000 | 20.000 | 37.500,00 | −1.250,00 | 3.750 |

Ninguna cifra del diseño se ha ajustado.

**La lección.** La vivienda es solo el 20 % de lo contratado. Aun así se lleva el 17 % del margen de la nave y deja el año
casi en cero.

## Medidor (§4 del diseño)

| N.º | Operación | Antes | Después |
|---:|---|---|---|
| 1 | Contrato con precio y coste previsto | no | **cubierta** (K1) |
| 2 | Costes por obra | cubierta | cubierta |
| 3 | Ingreso por grado de avance | no | **cubierta** (K1) |
| 4 | Certificación | cubierta | cubierta |
| 5 | Pendiente de certificar y certificado de más | no | **cubierta** (K1) |
| 6 | Retención de garantía por cobrar | con apaño | **cubierta** (K2) |
| 7 | Retención al subcontratista | con apaño | **cubierta** (K2) |
| 8 | Venta con inversión del sujeto pasivo | no | **cubierta** (K2) |
| 9 | IGIC de la obra de un particular | cubierta | cubierta |
| 10 | Obra con pérdidas: provisión y reversión | no | **cubierta** (K1) |
| 11 | Aval | cubierta | cubierta |
| 12 | Subcontratas | cubierta | cubierta |
| 13 | Nómina y amortización | cubierta | cubierta |
| 14 | Margen por obra y coste a terminar | no | **cubierta** (K3) |
| 15 | Cartera e indicadores | no | **cubierta** (K3) |
| 16 | Presupuesto | con apaño | con apaño (**cubierta** desde la v0.97.0, ADR 0108) |
| 17 | Cierre e impuesto sobre sociedades | cubierta | cubierta |

| Parte | Antes | Después |
|---|---:|---:|
| Financiera | 6 / 13 (46 %) | 13 / 13 (100 %) |
| Gestión | 1 / 4 (25 %) | 3 / 4 (75 %) |
| **Total** | **7 / 17 (41 %)** | **16 / 17 (94 %)** |

## Cómo explicarlo

**Se gana según se avanza.** Una obra de 1.200.000 € va a costar 1.000.000. Si llevas gastados 600.000, has hecho el 60 %
y has ganado el 60 % del precio: 720.000 €. Da igual cuánto hayas facturado.

**Facturar no es hacer.** En marzo la nave factura 70.000 € y solo ha hecho 48.000. Los 22.000 de más no son ingreso: es
trabajo que le debes al cliente. En diciembre pasa lo contrario: hay 20.000 € hechos que aún no se han facturado.

**La pérdida se anota entera.** En septiembre se descubre que la vivienda costará 320.000 € y se vende por 300.000. Se van
a perder 20.000. Hasta ese mes, el avance ya ha llevado 8.750 € de pérdida a las cuentas; los 11.250 que faltan se
provisionan. Después, cada mes la obra pierde un poco más y la provisión baja lo mismo: el resultado ya no cambia.

**La retención es dinero ganado que no llega.** A final de año los clientes guardan 47.250 €. Ya se ganaron y ya pagaron
su impuesto, pero no entrarán hasta 2028.

## Alternativas descartadas

- **Ingresar lo que se factura:** el margen dependería del ritmo de las facturas y la pérdida se vería al final.
- **Esperar a acabar la obra:** un año entero sin ingresos y otro con todos.
- **Llevar la obra en curso a existencias:** el diseño lleva los costes a gasto al producirse.
- **Una analítica nueva por obra:** los departamentos de la v0.93 ya la dan y cuadran con la PyG.
- **Las cuentas 694 y 794 del diseño para la provisión:** en el plan son de créditos comerciales. Los contratos onerosos
  tienen las suyas: 4994, 6954 y 79544 (fuente secundaria:
  <https://www.supercontable.com/informacion/contabilidad/Cuenta_4994_Provisiones_por_contratos_onerosos..html>).
  Lo decidió Diosvely.

## Pendiente de validar por Diosvely

- **Criterios del §2 del diseño (AF-141):** el avance medido con costes; la 4999 para lo certificado de más (la 438 es la
  alternativa); los costes a gasto; el IGIC del 7 % para la obra de un particular (puede haber un tipo reducido para
  vivienda, sin comprobar); el aval como comisión en la 626 y nota en la memoria. Falta confirmar que las reglas de
  ingresos del plan general valgan igual para una empresa que use el plan PYMES.
- **Retenciones a largo plazo sin descontar.** La consulta 2 del BOICAC 26 (1996), leída en una fuente secundaria
  (<https://www.supercontable.com/informacion/Contabilidad/Consulta_BOICAC.Retenciones_por_clientes.html>), dice que si
  vencen a más de un año el ingreso se registra **sin los intereses implícitos**, que se reparten hasta el cobro. Es
  anterior al plan de 2007. El diseño elige no descontar y así está hecho: hay que decidir si se mantiene.
- **Inversión del sujeto pasivo en obra:** art. 19.1.2.º h) de la Ley 20/1991, visto a través de la consulta vinculante
  1691 de 5-11-2014 (<https://www3.gobiernodecanarias.org/tributos/atc/documents/65729/2517902/Consulta_INFRA__2_.pdf/f6b9178d-175e-96ca-f467-4bc460459ee1>).
  La casilla del modelo para estas ventas no se ha comprobado: sale como información, sin número.
- **Impuesto sobre sociedades:** la provisión por contratos onerosos podría no ser deducible (LIS, art. 14.3). El ajuste no
  se hace solo.
- **Decisiones mías para el caso:** la nave gasta 40 % en subcontratas, 30 % en materiales y 30 % en personal; la vivienda,
  mitad materiales y mitad personal; garantía de 12 meses desde el fin de cada obra; proveedores a 30 días; revisión con
  fecha 15-09-2026; certificaciones el último día del mes; maquinaria de apertura 240.000 € con 48.000 amortizados, banco
  260.000, capital 150.000 y reservas 302.000; retención sobre la base, sin impuesto.
- El archivo `plan-casos-sectoriales.md` que cita el diseño no está en el repositorio: se ha trabajado con el encargo.

## Lo que queda

- Cambios de precio de un contrato (modificados) y contratos empezados antes de usar el ERP.
- La venta con inversión del sujeto pasivo del IVA (Península): solo está la del IGIC.
- Presupuesto propio de la constructora (fila 16), tras el caso 5.
- El caso 5.
