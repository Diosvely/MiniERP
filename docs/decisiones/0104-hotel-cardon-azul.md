# ADR 0104 · Caso 2 de 5: «Hotel Cardón Azul» (ficticio): estancias, paquetes y cuenta por departamentos

- **Fecha:** 2026-12-21
- **Versión:** v0.93.0 (migración 0132, pruebas fase 116; fase 115 ampliada por AF-134; fase 80 con los parámetros nuevos)
- **Nota (v1.21.12):** el préstamo del caso devuelve el principal entero al vencimiento, y el texto de sus intereses ya lo dice (ADR 0143)
- **Estado:** aceptada (diseño v0.93.0 «Caso 2 de 5: Hotel Cardón Azul» de Diosvely). Los criterios contables y fiscales
  del §2 del diseño están **pendientes de validar por Diosvely** (abajo).

## Contexto

Un hotel no vende cosas: vende noches, y una noche vacía no se vende mañana. Cobra antes de que el cliente duerma
(depósito), gana noche a noche, factura a la salida o a fin de mes (turoperador) y vende paquetes con un solo precio
(todo incluido, media pensión). Su cuenta de resultados se lee por departamentos hasta el GOP. El ERP no tenía ninguna
de esas piezas. Como en el caso 1, son piezas generales: sirven a cualquier empresa que venda noches, paquetes o que
quiera su cuenta por áreas.

## Decisión

1. **H1 · Estancias** (`erp.stays`, `erp.stay_accruals`):
   - `erp.save_stay` guarda la reserva (canal, paquete, cliente, entrada, salida, habitaciones, precio por habitación y
     noche) y, si hay **depósito**, lo contabiliza: **572 a 438**.
   - `erp.stay_month_end`: a fin de mes, lo dormido y no facturado va a la **4309** contra la **705** (un asiento por
     estancia, repartido por su paquete). Se da la vuelta al facturar.
   - `erp.stay_checkout`: la factura de salida, **una línea por parte del paquete**; aplica el depósito (**438 a 430**,
     como un cobro para que la factura quede saldada en lo que cubre) y cobra el resto si se pide.
   - `erp.stay_no_show`: el cliente no viene y se retiene el depósito (**438 a 759**, sin impuesto).
   - `erp.stay_nights`: las noches del mes por canal, la ocupación, los depósitos y lo devengado.
2. **H2 · Paquetes** (`erp.bundles`, `erp.bundle_parts`): cada parte con su cuenta de ingresos y su **precio suelto**.
   `erp.bundle_split` reparte un importe en proporción a los precios sueltos, con **un solo redondeo**: la última
   diferencia va a la parte más grande, así la suma es siempre el total.
3. **H3 · Departamentos** (`erp.departments`, `erp.account_departments`): cada subcuenta de los grupos 6 y 7 va a un
   departamento (que vende, no distribuido o debajo del GOP). `erp.setup_hotel_departments` crea los siete de un hotel.
   `erp.post_internal_consumption` saca de la cocina, al coste, las **comidas de personal (649)** por departamento y las
   **invitaciones (627)**. `erp.departmental_pl` da la cuenta por departamentos con el **GOP**, y comprueba que el
   resultado es **el mismo que el de la PyG** (`balanced`).
4. **H4 · Ficha del hotel:** `business_facts` gana `rooms`, `available_nights`, `occupied_nights` y la plantilla
   `hotel`; `erp.sector_kpis` llama a `erp.hotel_kpis` (ocupación, ADR, RevPAR, GOPPAR, margen GOP, coste de comida y
   bebida, coste de personal y comisiones), cada uno con sus piezas.
5. **El caso `cardon_azul`**: 100 habitaciones, Tenerife Sur, 2026, IGIC. Enero exacto según el §3.1 del diseño;
   febrero a diciembre por la regla del §3.2 (julio con el coste de comida y bebida al 36 %). Se carga por meses
   (`case_loads`, `erp.case_continue`), como el supermercado. 17 pasos.
6. **Web:** en el área «Comercio y hostelería», grupo nuevo «Hotel» con «Estancias», «Paquetes» y «Cuenta por
   departamentos»; la «Ficha del sector» con la plantilla de hotel (y las habitaciones en sus datos); «Lo que hay detrás»
   con una pestaña de hotel (cinco ideas y la barra de los 100 €). Todo lo que crea pide confirmación.
7. **Control:** AF-134 (el 347 no recoge los resúmenes diarios de tiques; prueba en la fase 115), AF-135 (el aviso de
   la familia de mercancía cita el art. 17.3 de la Ley 7/1996), AF-136 (en pantalla: «un asiento por día, no uno por
   tique; el tique es una factura simplificada») y AF-132 (el ADR 0102 dice «NRV 13.ª del plan PYMES (fuente
   secundaria, pendiente de validar)»). Solo textos, salvo AF-134.

## Cifras

**Enero (exacto, §3.1):** 2.635 noches ocupadas de 3.100 (ocupación 85,00 %). Ingresos 431.850,00 €: alojamiento
292.394,02 y restauración 139.455,98. Habitaciones 215.150,02, alimentos y bebidas 22.395,19, no distribuidos −70.988,00.
**GOP 166.557,21 € (38,57 %)**. Resultado 115.809,21 € = PyG. ADR 110,97 · RevPAR 94,32 · GOPPAR 53,73 · coste de comida
y bebida 30,00 % · personal 36,36 % · comisiones 3,72 %. Depósitos (438) al 31-01: 25.000 €. No-show (759): 252 €.
Comisión de la agencia: 10.881 €. Invitaciones (627): 500 €.

**Julio:** 2.542 noches (turoperador 1.196, directo 897, agencia 449). Alimentos y bebidas 134.510,96 € de ventas, con el
coste al 36 %: la cocina se pasa del objetivo y sale una merma desconocida de 8.070,66 €; resultado del departamento
10.863,01 €.

**Cada mes** (sin impuesto sobre sociedades ni cierre):

| Mes | Noches | GOP | Resultado |
|---|---:|---:|---:|
| Enero | 2.635 | 166.557,21 | 115.809,21 |
| Febrero | 2.464 | 142.851,16 | 91.851,16 |
| Marzo | 2.666 | 171.008,64 | 120.008,64 |
| Abril | 2.400 | 133.197,60 | 82.197,60 |
| Mayo | 2.170 | 100.110,72 | 49.110,72 |
| Junio | 2.160 | 98.920,72 | 47.920,72 |
| Julio | 2.542 | 145.182,16 | 94.182,16 |
| Agosto | 2.635 | 166.557,21 | 115.557,21 |
| Septiembre | 2.250 | 111.792,99 | 60.792,99 |
| Octubre | 2.480 | 144.399,87 | 93.399,87 |
| Noviembre | 2.520 | 150.361,00 | 99.361,00 |
| Diciembre | 2.728 | 179.861,59 | 128.861,59 |
| **Año** | **29.650** | **1.710.800,87** | **1.099.052,87** |

Todos los meses cuadran con la PyG. Al 31-12: 438 con 25.000 € (depósitos de enero de 2027) y 4309 a cero.

**Una cifra que no sale exacta (no se ajusta):** el IGIC repercutido contabilizado en enero es **30.200,24 €**, y el 7 %
de los ingresos del mes es 30.229,50 €. La diferencia (−29,26 €) tiene dos partes: −29,40 € de la estancia que cruza el
mes (DIR-2601-3, sus noches de enero se devengan en la 4309 sin impuesto y se facturan el 03-02) y +0,14 € del redondeo
día a día de la caja del bar. El IGIC se devenga con la factura, no con la noche: es el comportamiento esperado.

## Medidor (§4 del diseño)

| Parte | Antes | Después |
|---|---:|---:|
| Financiera | 8 / 12 | 12 / 12 |
| Gestión | 0 / 6 | 5 / 6 |
| **Total** | **8 / 18 (44 %)** | **17 / 18 (94 %)** |

## Cómo explicarlo

**Cobrar no es ganar.** Si un cliente paga 500 € en noviembre por dormir en enero, en noviembre el hotel no ha ganado
nada: le debe al cliente esas noches. Por eso el depósito va a la 438, que es una deuda. Cuando el cliente duerme, se
gana.

**Lo dormido, aunque no esté facturado.** El turoperador recibe la factura a fin de mes, y un cliente que entra el 29
sale el 3. Las noches de enero son de enero: a fin de mes se anotan en la 4309 (lo que se ha ganado y aún no se ha
facturado). Cuando sale la factura, ese asiento se da la vuelta para no contarlo dos veces.

**Un precio, varias cosas.** El todo incluido cuesta 180 € la noche. ¿Cuánto es habitación y cuánto comida? Se mira lo
que costaría cada cosa suelta (130 € la habitación, 100 € la comida y bebida) y se reparte igual: la habitación se
lleva 130 de cada 230. Así cada departamento ve lo que vende de verdad.

**Cada área, su cuenta.** Habitaciones y restauración venden. Administración, comercial, mantenimiento y energía no
venden, pero hacen falta: se restan después. Lo que queda es el **GOP**, el beneficio de explotar el hotel, antes de
amortizaciones, intereses e impuestos. Debajo quedan esos y, en este laboratorio, el no-show.

**De cada 100 € de enero:** 36 van al personal, 10 a la comida y la bebida, 6 a otros gastos de los departamentos, 9 a
los no distribuidos y quedan 39 de GOP.

## Alternativas descartadas

- **Facturar cada noche:** miles de facturas que nadie pide; se factura a la salida y lo dormido se devenga a fin de mes.
- **Repartir el paquete a mano en cada factura:** cada factura daría un reparto distinto. La regla está en una función.
- **Departamentos como centros de coste (Costes, v0.72):** los centros reparten costes de fabricación; aquí basta con
  saber de qué área es cada subcuenta, y la cuenta por departamentos tiene que cuadrar con la PyG.
- **Cargar el caso de una vez:** como el supermercado, por meses para no pasar el tope de cada llamada.

## Pendiente de validar por Diosvely

- **Contradice una decisión anterior.** _Resuelto en la v0.94.0 (AF-138, opción A, ADR 0105): el depósito lleva su
  factura de anticipo y su IGIC al cobrarlo; el IGIC de enero pasa a 30.567,88 €. Lo que sigue es como estaba en la
  v0.93.0._ El ADR 0069 (v0.62.0) dice que un anticipo de cliente lleva su factura de
  anticipo con IVA o IGIC. Aquí el **depósito va a la 438 sin IGIC** y el impuesto sale entero en la factura de salida.
  Lo he hecho así porque el diseño lleva la 438 a 25.000 € al 31-01, sin impuesto. Si el criterio debe ser el del
  ADR 0069, cambia el asiento del depósito y el IGIC de cada mes.
- Criterios del §2 del diseño: devengo por noche con la 4309 (ingresos por prestación de servicios, NRV 16.ª del plan
  PYMES según fuente secundaria, pendiente de validar: AF-137); no-show a la 759 sin impuesto (indemnización); reparto
  del paquete por precios sueltos; comidas de personal a la 649 y las invitaciones a la 627 al coste; comisión de la
  agencia a la 623 con IGIC 7 %; GOP antes de amortizaciones, intereses e impuestos.
- **Simplificación en pantalla:** el no-show va **debajo del GOP** (departamento «Debajo del GOP»).
- Decisiones mías para el caso:
  - la aplicación del depósito se registra como un cobro (`payments` con la cuenta 438) para que las partidas abiertas
    cierren;
  - las estancias del caso son **bloques de habitaciones** (un bloque de todo el mes y otro de una habitación con las
    noches que sobran); la factura de salida se admite desde la última noche;
  - el **bar** es una caja diaria (100 % tarjeta, sin comisión, 60 tiques) y la **cocina** una familia de mercancía con
    margen objetivo del 70 % y ventas a la 705 (por eso `erp.save_goods_family` admite ahora la 705); el exceso de coste
    de julio sale como merma desconocida;
  - los **amenities** son variables (1 € por noche ocupada), aunque el diseño hablaba de fijos iguales cada mes;
  - el consumo interno abona la 600; Seguridad Social de la empresa 24 % del coste de personal, IRPF 15 % y Seguridad
    Social del trabajador 6,35 %;
  - tipos de IGIC: seguros exentos, energía y cocina 3 %, comisión de la agencia 7 %;
  - la factura del turoperador se fecha el último día del mes;
  - noches disponibles = habitaciones × días del mes;
  - en «hasta el cierre», el consumo interno de diciembre y la liquidación del IGIC del 4.º trimestre quedan para quien
    estudia.

## Lo que queda

- Los casos 3 a 5 de negocio.
- Del plan de hotel (Hotel I a VI): economato y escandallos, personal por temporadas y presupuesto por habitaciones
  ocupadas.
