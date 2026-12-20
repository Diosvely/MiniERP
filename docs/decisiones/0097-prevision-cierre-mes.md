# ADR 0097 · Pronóstico I: previsión de gestión del cierre de mes (real + comprometido + estimado)

- **Fecha:** 2026-12-20
- **Versión:** v0.86.0 (migración 0125, pruebas fase 109)
- **Estado:** aceptada (diseño v0.86.0 de 20-12-2026; criterios de Control AF-82). Usa la nómina calculada (ADR 0088 y
  0089), la ficha estándar (ADR 0085), el presupuesto (ADR 0087 y 0096) y el finiquito (ADR 0090). AF-116 se decide aquí
  y se anota en el ADR 0096.

## Contexto

El presupuesto dice cuánto se piensa ganar y la cuenta de gestión dice cuánto se ganó, pero solo cuando el mes ya ha
cerrado. A mitad de mes no hay nada que diga **«si hoy es día 15, ¿cómo terminará el mes?»**. Para contestarlo hacen
falta tres cosas distintas, y mezclarlas engaña: lo que **ya pasó**, lo que **ya se sabe** aunque no haya pasado y lo que
**se supone**.

## Decisión

1. **Una previsión de gestión, no una PyG** (`erp.forecast_month(empresa, fecha de corte)`). Tiene la estructura de la
   cuenta de gestión de la v0.75: ventas, coste variable estándar, costes variables de venta, margen, fijos y
   extraordinarios. La pantalla dice que no son cuentas anuales. **No crea asientos.**
2. **Real hasta la fecha de corte, por devengo (AF-82):**
   - las ventas facturadas del mes hasta la fecha de corte, por producto (la línea de la factura emitida guarda ahora el
     **producto** y sus cajas en `quantity`), con su coste variable estándar (el de la ficha del año);
   - los **fijos devengados** = fijos del mes × días transcurridos / días del mes, aunque no haya factura. El total se
     redondea una vez; cada fijo lleva lo suyo y el primero (la nómina) absorbe el céntimo del redondeo.
3. **Comprometido** (lo que ya se sabe del resto del mes):
   - **pedidos de clientes confirmados** (`customer_orders`) con entrega después del corte y dentro del mes, a su precio
     y con su coste variable estándar. Un pedido con entrega hasta el corte se supone ya facturado. No se borran: se
     cancelan;
   - **la nómina del mes en borrador** (`erp.payroll_preview`): toda la plantilla del mes calculada con el convenio y
     las horas del mes (las de `payroll_hours`), sin recibos ni asiento. Quien se va en el mes cuenta su mes normal;
   - la **amortización** del mes, del cuadro del inmovilizado;
   - los **contratos fijos** (`fixed_contracts`: seguro, gestoría…), un importe al mes;
   - la parte de esos fijos aún no devengada;
   - los **finiquitos** del mes: solo lo que añaden a un mes normal (vacaciones no disfrutadas, su Seguridad Social e
     indemnización). Real si su fecha ya pasó; si no, comprometido.
4. **Estimado** (las ventas que aún no se conocen), por producto: **ritmo diario real × días que quedan − lo
   confirmado**, en cajas enteras hacia abajo y nunca negativo, al precio medio facturado del mes (o al de la ficha del
   producto) y a coste variable estándar. **Las desviaciones de coste no se estiman**: la pantalla lo dice.
5. **Costes variables de venta (AF-82):** lo contabilizado hasta el corte en cuentas 62 que la empresa trata como
   variables de administración y venta (por defecto, la 624) es real; el resto se estima en proporción a las ventas
   que faltan. En el caso no hay ninguno.
6. **Cada importe dice de cuál de los tres tipos es** (real, comprometido o estimado), con color y con texto, y se
   puede abrir para ver de dónde sale (`erp.forecast_zoom`: facturas, pedidos, ritmo, nómina en borrador, cuadro de
   amortización, contratos o finiquito).
7. **Frente al presupuesto:** previsión − presupuesto del mes, separada en margen (precio, volumen con el margen medio
   presupuestado por caja, mezcla y costes de venta), fijos y extraordinarios.
8. **La foto** (`erp.save_forecast` → `forecast_runs` y `forecast_lines`): la previsión tal como está, con su fecha de
   corte y cada línea con concepto, cuenta, importe y tipo. Una foto nueva no cambia las anteriores. La v0.87 las
   comparará con el cierre real. La pantalla propone la fecha de corte del caso o la de la última foto
   (`forecast_settings`).
9. **El caso «Salsas Laurisilva» (15-05-2026):** facturas del 1 al 15 de mayo (R 210 · V 135 · P 45), pedidos
   confirmados (R 120 · V 90 · P 40), las horas de mayo (las de abril), seguro 450 y gestoría 300. Las empresas del caso
   ya creadas lo reciben al ejecutar la migración.
10. **AF-116** (verdura a 30 días; ver la actualización del ADR 0096).

## Cómo explicarlo

**Hoy es 15 de mayo: ¿cómo cerraré el mes?** Ganaré unos **15.970,59 €**, frente a los 22.525,50 del presupuesto.

**¿Qué parte es segura?** Cada euro tiene su color. Lo **real** ya pasó: 24.120 € facturados y la mitad larga de los
fijos (15 de 31 días). Lo **comprometido** ya se sabe: los pedidos confirmados (15.580 €), la nómina de mayo calculada
(14.019,41) y el finiquito de Luis. Lo **estimado** es el ritmo: si sigo vendiendo como hasta hoy, venderé 104 cajas más
de mojo rojo, 54 de verde y 8 de picón. Solo 10.148 € de las ventas (el 20,4 %) son estimación.

**Lo vi venir.** El día 15 ya sé que mayo quedará **6.554,91 € por debajo** del presupuesto, y por qué:

- venderé 806 cajas, no 850, y con otra mezcla: 2.253,57 € menos de margen;
- la nómina real cuesta 1.344,41 € más que la presupuestada;
- el finiquito de Luis: 2.956,93 €.

**¿Por qué los fijos «reales» si no hay factura?** Porque el seguro, la amortización o la nómina se devengan día a
día. A día 15 ya he consumido 15/31 del mes, la factura llegue cuando llegue.

**¿Por qué no es una PyG?** Porque mezcla lo que pasó con lo que se espera. Sirve para decidir, no para presentar
cuentas. Por eso no crea asientos.

## Alternativas descartadas

- **Estimar todo por ritmo** (también lo que ya está confirmado): se contaría dos veces lo que el cliente ya ha pedido
  y no se vería cuánto es seguro.
- **Prorratear solo lo facturado:** los fijos sin factura (amortización, Seguridad Social, pagas) desaparecerían hasta
  fin de mes y el día 15 se vería un beneficio que no existe (AF-82).
- **Contabilizar la nómina en borrador:** un pronóstico no puede dejar huella en el diario.
- **Guardar solo el resultado de cada foto:** la v0.87 tiene que comparar línea a línea y tipo a tipo.
- **Leer el seguro y la gestoría del mes anterior:** un gasto puntual se tomaría por fijo. Un contrato dice lo que se
  sabe.

## Pendiente de validar por Diosvely

- Los contratos fijos como tabla propia (`fixed_contracts`), sin pantalla para editarlos todavía (el caso los trae).
- Los pedidos confirmados solo se crean por función (`erp.save_customer_order`); la pantalla para darlos de alta, más
  adelante.
- El estimado se valora al precio medio facturado del mes; los costes variables de venta que faltan, en proporción a
  las ventas.
