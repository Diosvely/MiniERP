# ADR 0107 · Caso 5 de 5: «Asesores Mareta Alta» (ficticio): horas, igualas, suplidos y rentabilidad por cliente

- **Fecha:** 2026-12-22
- **Versión:** v0.96.0 (migración 0135, pruebas fase 119)
- **Estado:** aceptada (diseño v0.96.0 «Caso 5 de 5: asesoría» de Diosvely). Los criterios contables y fiscales del §2 del
  diseño (AF-143) están **pendientes de validar por Diosvely** (abajo).

## Contexto

Una asesoría vende horas de personas. No tiene almacén: una hora que no trabaja para un cliente se pierde. Cobra sobre todo
cuotas fijas (las igualas), adelanta dinero de sus clientes (los suplidos) y muchas veces no sabe qué cliente le deja algo.
El ERP no sabía apuntar horas, facturar todos los meses lo mismo ni separar un suplido. Como en los otros casos, son piezas
generales: sirven a cualquier empresa que venda tiempo.

## Decisión

1. **P1 · Partes de horas** (`erp.rate_cards`, `erp.service_staff`, `erp.service_jobs`, `erp.timesheets`). Cada puesto tiene
   su coste al mes, sus horas y su tarifa desde una fecha. Cada trabajo tiene **su propia cuenta 705**: así su ingreso cuadra
   con la contabilidad sin apuntarlo dos veces.
   - `erp.wip_month_end` anota a fin de mes lo hecho y sin facturar de los trabajos por horas: **4309** contra **705**, a
     **tarifa estándar**.
   - `erp.bill_hours` factura. Da de baja la 4309 de esas horas y la diferencia con lo cobrado, para arriba o para abajo,
     va a la 705.
   - Los **contratos de la v0.95.0** admiten medir el avance en **horas** en vez de en costes. Avance = horas hechas ÷ horas
     previstas.
2. **P2 · Facturas periódicas** (`erp.recurring_invoices`, `erp.recurring_runs`, `erp.run_recurring`). Se emiten todas las
   del mes de una vez. Cada una guarda qué meses ya tiene hechos: repetir el mes no duplica nada.
3. **P3 · Suplidos** (`erp.outlays`, `erp.outlay_bills`, `erp.post_outlay`). El pago va a la **440** contra el banco. En la
   factura es una línea aparte, fuera de la base, sin IGIC ni retención, que baja esa 440. Solo se puede pedir lo pagado por
   ese cliente. Si la factura está a nombre de la asesoría, no se admite como suplido.
4. **P4 · Ficha de asesoría** (plantilla `advisory` en `erp.sector_kpis` y `erp.service_profitability`).
   - Coste por hora = coste de la persona ÷ sus horas + gastos de estructura ÷ horas de todo el equipo.
   - Margen de un cliente = sus ingresos − sus horas × coste por hora.
   - Capacidad ociosa = gastos del mes − coste de las horas facturables. Con ella, el margen de los trabajos **cuadra con el
     resultado** de la cuenta de pérdidas y ganancias.
   - Utilización = horas facturables ÷ disponibles. Realización = ingresos ÷ valor a tarifa.
   Es un informe de gestión: no hace ningún asiento.
5. **AF-142, opción B · Inversión del sujeto pasivo en un contrato.** El contrato pregunta dos cosas: si el cliente es una
   empresa o profesional que promueve o contrata la obra, y si la obra es de edificación o urbanización. Solo con dos síes la
   venta usa `IGIC_ISP_V`. Con un no, el programa rechaza ese código.
6. **Sin retención del 15 % en las facturas de este caso.** El diseño la ponía, pero la empresa es una S. L. La retención
   de profesionales se aplica cuando factura una **persona física**, y el ERP ya la rechaza en las compras a una sociedad
   desde la v0.31.0. El caso va sin ella: **lo decidió Diosvely** (22-12-2026). Las cuentas con retención están abajo, para
   comparar; es un solo dato en `erp.advisory_case_data`.
7. **El caso `mareta_alta`:** Tenerife, IGIC. Seis personas, 60 pymes y 20 autónomos con iguala. Enero y febrero según el §3
   del diseño; de marzo a diciembre, con su regla. Se carga por meses. Un 2025 mínimo deja las dos cuotas del cliente que
   entra en concurso.
8. **Web:** en «Facturación», «Facturas periódicas», «Suplidos» y el grupo «Horas y clientes» con «Partes de horas» y
   «Rentabilidad por cliente». Los suplidos, en el formulario de facturas. La ficha y la pestaña de «Lo que hay detrás».
   Todo lo que crea pide confirmación.

## Cifras

**Enero de 2026**

| Trabajo | Ingresos | Horas | Coste de las horas | Margen | Realización |
|---|---:|---:|---:|---:|---:|
| Igualas de pymes (60) | 18.000 | 360 | 8.865 | 9.135 | 101,69 % |
| Igualas de autónomos (20) | 1.800 | 20 | 420 | 1.380 | 225,00 % |
| Revisión por horas | 9.900 | 170 | 4.805 | 5.095 | 100,00 % |
| Constitución (precio cerrado) | 1.500 | 30 | 700 | 800 | 107,14 % |
| **Total** | **31.200** | **580** | **14.790** | **16.410** | **104,70 %** |
| Capacidad ociosa (380 horas) | | | | −11.210 | |
| **Resultado** | | | | **5.200** | |

Utilización 60,42 %. Ingreso por hora facturable 53,79 €. Las igualas son el 63,46 % del ingreso. Facturado 20.800 €, IGIC
1.456 €, suplidos 600 €. La 4309 acaba en 10.400 €.

**Mes a mes** (sin impuesto sobre sociedades)

| Mes | Ingresos | Margen de los trabajos | Capacidad ociosa | Deterioro | Resultado |
|---|---:|---:|---:|---:|---:|
| Enero | 31.200 | 16.410 | −11.210 | | 5.200 |
| Febrero | 20.400 | 10.415 | −16.015 | −963 | −6.563 |
| Marzo y abril, cada mes | 26.450 | 13.775 | −13.325 | | 450 |
| Mayo y junio, cada mes | 29.650 | 15.715 | −12.065 | | 3.650 |
| De julio a diciembre, cada mes | 26.450 | 13.775 | −13.325 | | 450 |
| **Año** | **322.500** | | | **−963** | **9.537** |

En febrero la revisión por horas se cobra a 9.000 € y no a 9.900: los 900 de menos bajan el ingreso (realización del
90,91 %). La 4309 vuelve a cero.

**Con la retención del 15 %**, el cliente en concurso debería 828 € en vez de 963 (tres cuotas de 276 en vez de 321).
Febrero sería −6.428 € y el año, 9.672 €. Enero no cambia.

Ninguna cifra del diseño se ha ajustado. Las que cambian son solo las que dependen de esa retención.

**La lección.** Cada trabajo deja más de la mitad de lo que ingresa. Pero las horas que nadie factura se llevan el 68 % de
ese margen. En la revisión ya cobrada, con el descuento, el margen baja del 51 % al 49 %.

## Medidor (§4 del diseño)

| N.º | Operación | Antes | Después |
|---:|---|---|---|
| 1 | Igualas mensuales | con apaño | **cubierta** (P2) |
| 2 | Retención del 15 % o del 7 % en una venta | cubierta | cubierta |
| 3 | Servicios con IGIC | cubierta | cubierta |
| 4 | Factura a un particular, sin retención | cubierta | cubierta |
| 5 | Suplidos | no | **cubierta** (P3) |
| 6 | Partes de horas | no | **cubierta** (P1) |
| 7 | Trabajos en curso | no | **cubierta** (P1) |
| 8 | Precio cerrado, según las horas | con apaño | **cubierta** (P1) |
| 9 | Factura por horas con descuento | con apaño | **cubierta** (P1) |
| 10 | Cliente que no paga | cubierta | cubierta |
| 11 | Nómina, alquiler y amortización | cubierta | cubierta |
| 12 | Coste por hora | no | **cubierta** (P4) |
| 13 | Rentabilidad por cliente y capacidad ociosa | no | **cubierta** (P4) |
| 14 | Utilización y realización | no | **cubierta** (P4) |
| 15 | Presupuesto | con apaño | con apaño (**cubierta** desde la v0.97.0, ADR 0108) |
| 16 | Cierre e impuesto sobre sociedades | cubierta | cubierta |

| Parte | Antes | Después |
|---|---:|---:|
| Financiera | 6 / 11 (55 %) | 11 / 11 (100 %) |
| Gestión | 0 / 5 (0 %) | 4 / 5 (80 %) |
| **Total** | **6 / 16 (38 %)** | **15 / 16 (94 %)** |

## Medidor de los cinco casos (§4b del diseño)

Sumado con lo que dejó escrito cada caso en su ADR (0103 a 0107), no con la previsión.

| Caso | Total antes | Total después | Financiera antes → después | Gestión antes → después |
|---|---:|---:|---:|---:|
| Supermercado (0103) | 9 / 17 | 16 / 17 | 9 → 13 de 13 | 0 → 3 de 4 |
| Hotel (0104) | 8 / 18 | 17 / 18 | 8 → 12 de 12 | 0 → 5 de 6 |
| Tienda online (0105) | 9 / 15 | 14 / 15 | 8 → 12 de 12 | 1 → 2 de 3 |
| Constructora (0106) | 7 / 17 | 16 / 17 | 6 → 13 de 13 | 1 → 3 de 4 |
| Asesoría (0107) | 6 / 16 | 15 / 16 | 6 → 11 de 11 | 0 → 4 de 5 |
| **Los cinco** | **39 / 83 (47 %)** | **78 / 83 (94 %)** | **37 → 61 de 61 (61 % → 100 %)** | **2 → 17 de 22 (9 % → 77 %)** |

Las cinco que faltan son la misma, una por caso: el **presupuesto** de un negocio que no es una fábrica.
**Desde la v0.97.0 están cubiertas: 83 de 83** (ADR 0108).

El medidor cuenta operaciones, no dice que el criterio esté validado. Lo pendiente de validar está en cada ADR.

## Cómo explicarlo

**Una asesoría vende tiempo.** Tiene 960 horas al mes. En enero trabaja 580 para clientes. Las otras 380 también se pagan,
pero nadie las compra.

**Hecho no es facturado.** En enero hay 170 horas de una revisión sin factura. Valen 9.900 € a tarifa. Ese trabajo ya está
hecho, así que ya es ingreso de enero. En febrero se cobra a 9.000: los 900 de menos se restan en febrero.

**El suplido no es tuyo.** Pagas 600 € de notaría y registro por tu cliente. Se los pides en la factura, pero sin IGIC y sin
sumarlos a tus ventas. Es dinero que va y vuelve.

**Una sociedad no lleva retención.** Si factura un asesor autónomo a una empresa, esta le guarda un 15 % y lo ingresa en
Hacienda a su nombre. Si factura una S. L., cobra la factura entera.

**Lo que cuesta un cliente son sus horas.** Una iguala de pyme son 300 € y se come 6 horas, que cuestan 147,75. Deja 152,25.
Si un mes pide el doble de horas, casi no deja nada, y la cuota no cambia.

**Ganar en cada cliente no basta.** En enero los trabajos dejan 16.410 €. Las horas sin cliente cuestan 11.210. Quedan 5.200.

## Alternativas descartadas

- **Trabajo en curso al coste, como existencias:** el diseño lo lleva a ingreso, porque el servicio ya se ha prestado.
- **Repartir la capacidad ociosa entre los clientes:** parecería que un cliente pierde dinero cuando el problema es otro.
- **Una tabla de coste por hora escrita a mano:** se calcula con los gastos reales del mes, y así cuadra con el resultado.
- **Preguntar solo el tipo de cliente para la inversión del sujeto pasivo:** la norma pide las dos condiciones.

## Pendiente de validar por Diosvely

- **Criterios del §2 del diseño (AF-143):** la iguala como ingreso del mes; el trabajo en curso en la 4309 a tarifa
  estándar; el avance medido en horas; el descuento contra la 705.
- **La fuente de la retención** (punto 6; la decisión ya está tomada). Son los art. 75 y 95 del Reglamento del IRPF (RD 439/2007). Se ha visto en una
  fuente secundaria y en lo que el ERP ya hacía, sin abrir el texto oficial.
- **Suplidos:** art. 22 de la Ley 20/1991, visto en la consulta vinculante 1907 de la Agencia Tributaria Canaria
  (<https://www3.gobiernodecanarias.org/tributos/atc/documents/65729/2517902/Consulta_DIN18_1907.pdf/2ef333bd-9323-e123-c312-3f7d47c58b92>).
  Pide encargo expreso del cliente, el importe exacto justificado y su anotación aparte. El programa comprueba lo segundo y
  lo tercero; el encargo no lo puede saber. La 440 es criterio del diseño.
- **Inversión del sujeto pasivo:** art. 19.1.2.º h) de la Ley 20/1991, visto en la consulta 2027
  (<https://www3.gobiernodecanarias.org/tributos/atc/documents/65729/2517902/Consulta_URB20_2027.pdf/618603dd-a2a5-af77-3447-4b3d90e6d15e>).
- **La cuenta 436.** El diseño dice que el cliente dudoso pasa a la 436. El ERP no lo hace: el ADR 0034 decidió no
  reclasificar. La deuda sigue en la 430 y se compensa con la 490 contra la 694.
- **Deterioro:** con el cliente en concurso, la LIS (art. 13.1) no exige esperar seis meses. El programa avisa igual de los
  seis meses, porque no sabe que hay concurso. Tampoco se ha hecho la recuperación del IGIC de esas cuotas.
- **Decisiones mías para el caso:** la campaña de renta son 40 declaraciones en mayo y otras 40 en junio, a particulares, con
  60 horas de júnior cada mes; una sola subcuenta 440 para todos los suplidos; un contrato por horas no calcula pérdida
  prevista ni margen en euros (eso está en «Rentabilidad por cliente»); una rectificativa no lleva suplidos.
- El archivo `plan-casos-sectoriales.md` que cita el diseño no está en el repositorio: se ha trabajado con el encargo.

## Lo que queda

- El presupuesto de un negocio que no es una fábrica: es la fila que falta en los cinco casos.
- Subida de precio de una cuota con aviso, y cuotas trimestrales o anuales.
