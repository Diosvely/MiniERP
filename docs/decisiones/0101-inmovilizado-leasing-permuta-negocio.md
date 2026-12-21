# ADR 0101 · Financiera II: inmovilizado completo y leasing (plan PYMES)

- **Fecha:** 2026-12-20
- **Versión:** v0.90.0 (migración 0129, pruebas fase 113)
- **Estado:** aceptada (diseño v0.90.0 de 20-12-2026; criterios de Control AF-127a, leídos de memoria y por eso
  pendientes de validar; Diosvely decidió el 20-12-2026 ampliar el leasing que ya existía). Tercera de las cuatro
  últimas versiones: 0.88 cierre y limpieza, 0.89 instrumentos financieros, 0.90 inmovilizado completo y leasing, 0.91
  el nombre nuevo.

## Contexto

El inmovilizado ya tenía ficha, amortización lineal, deterioro y venta (ADR 0041 a 0046), y Financiación tenía un
arrendamiento financiero desde la v0.43.0 (migraciones 0062 y 0063): el bien entraba en el Inmovilizado y cada cuota
era una factura de la entidad. Faltaban tres cosas del temario: **decidir** si un leasing es financiero u operativo,
la **permuta** (cambiar una máquina por otra) y la **compra de un negocio** con su fondo de comercio.

## Decisión

1. **Leasing: se amplía el que ya existe** (decisión de Diosvely). No hay un módulo aparte:
   - `erp.lease_classify`: **tres preguntas**. ¿El bien pasa a ser tuyo? ¿La opción de compra es casi segura? ¿El plazo
     cubre la mayor parte de la vida útil? Basta un «sí» para que sea **financiero**. Con tres «no» es **operativo**:
     `loan_create` no da de alta nada y explica que la cuota es un gasto (621) que se registra como factura.
   - **Al tipo del contrato** (`loans.rate_basis = 'contract'`): interés = lo pendiente × tipo del contrato ÷ 12,
     redondeado al céntimo; la última cuota ajusta el redondeo para que la deuda quede justo en la opción de compra.
     Solo se admite si el valor actual de los pagos y el valor razonable coinciden salvo el redondeo de la cuota (como
     mucho 1 céntimo por cuota). Con 672,02 al 5 % el valor actual es 30.000,17: al tipo implícito (el de siempre,
     `'implicit'`) la cuota 1 da 125,01 de interés; al del contrato, **125,00**, la cifra del diseño.
   - **Vida para amortizar:** si la propiedad pasa o la opción es casi segura, la del bien (96 meses en el caso); si no,
     la menor entre el plazo y la vida (criterio del ERP).
   - Lo demás ya estaba: alta 218 / 524 / 174 con la ficha del bien, cuota como factura de la entidad con su IGIC (472
     y 410) y su pago, reclasificación 174 → 524 al cierre. El paso 9 «Financiación» del asistente de cierre ya incluye
     el leasing: **no se añade otro paso**.
2. **Permuta** (`erp.asset_exchange`, con `erp.asset_exchange_preview` para la pantalla):
   - el bien entregado se amortiza hasta el **día anterior** a la permuta (asiento propio);
   - **comercial:** el recibido vale el valor razonable del entregado + lo pagado; la diferencia con el valor en libros
     va a la 771 o la 671;
   - **no comercial:** el recibido vale el valor en libros del entregado + lo pagado, sin resultado, con el valor
     razonable del recibido como **tope**; lo que pase del tope va a la 671 (criterio del ERP);
   - el impuesto son **dos operaciones**: factura emitida por la entrega (base, el valor razonable del entregado; el
     concesionario como deudor, 440) y factura recibida por la compra (base, valor razonable + dinero; el concesionario
     como acreedor, 410). Así el IGIC entra en el libro registro y en el modelo 420;
   - la pantalla enseña **los dos resultados** antes de preguntar «¿cambian de verdad los flujos del bien?»;
   - una permuta no se deshace desde la ficha (tiene dos facturas): `cancel_disposal` lo rechaza.
3. **Compra de un negocio** (`erp.business_combination`): cada activo a su valor razonable; lo pagado de más, al
   **fondo de comercio (204)**, que se amortiza en **10 años** (680 / 2804) con su ficha; el precio queda a pagar en la
   523. Si el precio es menor que los activos, error («eso no es fondo de comercio»). Sin IGIC (transmisión de una rama
   de actividad). El **deterioro del 204 no se revierte nunca**: `reverse_asset_impairment` lo rechaza.
4. **Tabla `asset_operations`:** guarda cada permuta y compra con sus fichas, facturas y asientos, para listarlas
   («Operaciones hechas») y para que el modo estricto trate sus asientos como automáticos. Lectura con RLS; se escribe
   solo desde las funciones (`security definer`, `search_path` fijo).
5. **Caso «Salsas Laurisilva»** (pasos 43 a 49): carretilla de gasoil 01-06 (9.000, 60 meses), leasing de la
   furgoneta 01-07 con sus 6 cuotas de julio a diciembre, compra de «Salsas del Barranco (ficticia)» 01-10 (15.000:
   maquinaria 11.000 y fondo de comercio 4.000) y permuta comercial de la carretilla 01-11 (valor razonable 7.000 + 6.000
   → eléctrica de 13.000, pérdida 1.250). El 31-12 lo hace quien estudia desde el cierre. Las máquinas nuevas no se
   asignan a centros de coste. Las empresas del caso que ya existen lo reciben al ejecutar la migración.
6. **Pantalla «Inmovilizado»:** tres botones (Leasing, Permuta, Comprar un negocio), cada uno con su explicación, su
   cálculo antes de contabilizar y su diálogo de confirmación. El leasing enseña la tabla completa de cuotas.
7. **Control:** AF-125 (opción A, solo texto en el ADR 0100 y en la pantalla de inversiones) y AF-126 (fuera los
   nombres comerciales del i18n y del glosario, con el concepto «los ERP profesionales»; los nombres de formatos de
   importación no se tocan).

## Cómo explicarlo

**Una furgoneta que no es tuya puede estar en tu balance.** Si firmas un leasing de 4 años con una opción de compra de
1.000 € por una furgoneta que valdrá mucho más, está claro que te la vas a quedar. Aunque el papel diga «alquiler», en
la práctica es una compra a plazos: la furgoneta entra en tu inmovilizado por 30.000 y, enfrente, la deuda con la
entidad. Cada cuota tiene una parte de interés (gasto) y otra que devuelve la deuda. Y se amortiza en sus 8 años de
vida, no en los 4 del contrato, porque te la quedas.

**Cambiar la carretilla vieja por una nueva.** Entregas una carretilla que vale 7.000 (en libros, 8.250) y pagas
6.000. Si el cambio es de verdad (de gasoil a eléctrica: otros costes), la nueva vale 7.000 + 6.000 = 13.000 y has
perdido 1.250 con la vieja. Si fuese un cambio «de lo mismo por lo mismo», no hay resultado: la nueva hereda los 8.250
de libros + 6.000.

**Pagar de más por un negocio.** Compras un obrador por 15.000, pero sus máquinas valen 11.000. Los 4.000 de más pagan
la clientela, la marca y el equipo: es el fondo de comercio. Se amortiza en 10 años y, si un día vale menos, se baja.
Pero esa bajada no se recupera nunca, aunque el negocio mejore.

## Alternativas descartadas

- **Un módulo de leasing nuevo en Inmovilizado:** duplicaría el de Financiación (cuotas, reclasificación, cierre).
  Diosvely eligió ampliar el que había.
- **Solo el tipo implícito:** con la cuota redondeada (672,02) da un céntimo distinto en la cuota 1; el contrato fija el
  interés con su tipo nominal, y así lo explica cualquier manual.
- **La permuta en un solo asiento contra la 523:** el IGIC no entraría en el libro registro ni en el modelo 420 (la
  auditoría de impuestos lo detecta). Con dos facturas, la suma de los asientos es la misma del diseño.
- **La cuota del leasing en un solo asiento contra el banco:** se pierde la factura de la entidad con su IGIC.

## Pendiente de validar por Diosvely

- **Las cuentas** (174, 524, 662, 204, 280, 2804, 680, 290, 690, 213, 218, 281x, 671, 771, 523, 472, 477, 410 y 440) y
  su uso, con el cuadro del PGC PYMES: Control las citó de memoria (AF-127a).
- Las **tres preguntas** como resumen de la NRV 8.ª del plan PYMES, y que con un «sí» baste.
- La vida para amortizar cuando no hay opción casi segura (la menor entre plazo y vida).
- El **tope** de la permuta no comercial y que lo que pase vaya a la 671.
- El IGIC de la permuta como dos operaciones con bases distintas, y la compra de un negocio sin IGIC (rama de
  actividad).
- La amortización del fondo de comercio en 10 años en el plan PYMES.

## Lo que queda

- La reserva indisponible del fondo de comercio (art. 273.4 LSC) no se construye.
- Una permuta no se deshace desde la ficha.
- La moneda extranjera sale de esta versión.

## Nota de Control (v0.92.0)

- **AF-129 · numeración de las normas.** Las normas de registro y valoración del plan PYMES se citan aquí con el número
  (NRV 8.ª, 11.ª…) que da una **fuente secundaria** (manuales y resúmenes del RD 1515/2007). **Pendiente de validar por
  Diosvely** con el texto del BOE: si el número no coincide, se corrige el número y no cambia el cálculo.
- **AF-132 · fondo de comercio.** El plan PYMES no tiene una norma propia de fondo de comercio: lo trata dentro del
  inmovilizado intangible. La amortización en **10 años** no sale del plan, sino del **Código de Comercio (art. 39.4)**:
  se amortiza en su vida útil y, si no se puede estimar con fiabilidad, se presume de diez años. Fuente principal a
  comprobar: Código de Comercio, art. 39.4 (redacción de la Ley 22/2015). Pendiente de validar por Diosvely.
