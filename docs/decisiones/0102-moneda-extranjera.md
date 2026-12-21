# ADR 0102 · Financiera III: moneda extranjera (plan PYMES)

- **Fecha:** 2026-12-20
- **Versión:** v0.91.0 (migración 0130, pruebas fase 114)
- **Estado:** aceptada (diseño v0.91.0 de 20-12-2026; criterios de Control AF-127b, leídos de memoria y por eso
  pendientes de validar; decisiones del planificador por delegación de Diosvely). Última versión de construcción antes
  del caso del hotel.

## Contexto

Hasta ahora todo estaba en euros. Una pyme que exporta o compra fuera de la zona euro factura en otra divisa, y el
temario (NRV 13.ª del plan PYMES (fuente secundaria, pendiente de validar)) enseña tres ideas: la misma factura vale distinto cada día; al cierre, lo que se
debe o se cobra en divisa se pone al día; y lo que ya se pagó (un anticipo, una máquina) no cambia.

## Decisión

1. **El tipo de cambio** se escribe como lo publica el BCE: **«1 € = x divisa»**. Lo **escribe siempre quien
   estudia** (no se descarga de ningún sitio): así aprende de dónde sale y no dependemos de un servicio externo. En el
   caso, los tipos son ficticios y la pantalla lo dice.
2. **Columnas nuevas:**
   - `invoices`: `currency_code` (EUR por defecto), `fx_rate` (tipo del día; 1 en euros), `book_fx_rate` (tipo en
     libros: el inicial, y el del 31-12 después del cierre) y `total_amount_fc` (total en divisa; vacío en euros);
   - `payments`: `currency_code`, `fx_rate` y `amount_fc`; `payments.amount` es lo que entra o sale del banco en euros;
   - `payment_applications`: `amount_fc` (la parte de la factura en divisa) y `fx_difference` (+ 768, − 668).
   Una restricción exige tipo 1 en euros. La divisa, el tipo y el total en divisa de una factura **no cambian** (el
   disparador de siempre lo impide); solo el cierre en divisa toca el tipo en libros.
3. **Registro** (`erp.post_invoice` y `erp.preview_invoice`, a través de `erp.fx_invoice_payload`): cada línea pasa a
   euros con importe / tipo, al céntimo, y desde ahí todo sigue igual: **el IGIC o el IVA se calcula sobre la base en
   euros**. El total en divisa es la base escrita más el impuesto pasado a divisa al mismo tipo. Una exportación fuera
   de la UE usa el código exento de siempre (IGIC_EXP). La línea que descuenta un anticipo va al **tipo histórico del
   anticipo**. Sin retención en divisa.
4. **Cobro o pago en divisa** (`erp.post_payment` deriva a `erp.post_payment_fx`): por cada factura, sale de libros su
   parte **al tipo en libros, en proporción a la divisa** (si se liquida todo lo pendiente, sale todo lo pendiente en
   euros: no quedan céntimos sueltos); entran o salen del banco amount_fc / tipo de hoy; la diferencia va a la **768**
   (positiva) o la **668** (negativa). El banco (572) sigue en euros. Validaciones: un cobro en USD solo se aplica a
   facturas en USD, uno en euros no se aplica a una factura en divisa (ni un vínculo ni un efecto: lo comprueba
   `check_payment_applications`), y no se cobra con fecha anterior a un cierre ya hecho.
5. **Cierre** (`erp.fx_year_end(empresa, fecha, tipos)`, con `erp.fx_year_end_preview` para la pantalla): las partidas
   **monetarias** vivas (clientes y proveedores en divisa) se valoran al tipo del 31-12; un asiento por divisa con una
   línea por factura contra la 768 / 668, y una fila por factura en `invoice_fx_revaluations`. El tipo de cierre pasa
   a ser el **tipo en libros** de la factura y el cobro siguiente se calcula desde ahí. **Sin reversión el 1 de
   enero.** `erp.open_items` suma esas puestas al día, así que las partidas abiertas y la antigüedad de saldos ven el
   valor nuevo. `erp.fx_year_end_undo` lo deshace con el ejercicio abierto y sin cobros posteriores. El asiento no se
   anula suelto desde el diario y no cuenta como manual (puede mover la 430 y la 400, que son controladas).
6. **No monetarias** (anticipo a proveedores 407, inmovilizado, existencias): al tipo histórico; el cierre no las toca.
   El anticipo es la **factura de anticipo** de siempre (407 a 400, sin impuesto: no sujeta) y su pago el mismo día y al
   mismo tipo, sin diferencia: la suma de los dos asientos es el «407 a 572» del diseño, y la 407 sigue solo con
   facturas de anticipo (la regla de las cuentas controladas). Una factura de anticipo sin pagar sí tiene una parte
   monetaria (lo que se debe al proveedor, 400) y esa sí se pone al día.
7. **El asistente de cierre** gana el paso **12 «Diferencias de cambio»** (las comprobaciones, el Impuesto sobre
   Sociedades y el cierre pasan a 13, 14 y 15). En la pantalla del cierre aparece «Tipos de cambio al 31-12»: un campo
   por divisa viva, la vista previa por factura y un diálogo de confirmación.
8. **Web:** selector de divisa y tipo en facturas (con la ayuda «1 € = x divisa, escríbelo tú») y en cobros y pagos
   (que se ponen en la divisa de las facturas elegidas, con lo que entra, lo que sale de libros y la diferencia antes
   de contabilizar); la ficha de la factura enseña su divisa, el tipo inicial, el tipo en libros y cada diferencia
   (`erp.invoice_fx_history`); y una explicación de monetaria y no monetaria con el anticipo como ejemplo.
9. **Caso «Salsas Laurisilva»** (pasos 50 a 55), con empresas «(ficticio)» de nombres genéricos en inglés:
   exportación de 10.000 USD a 1,10 (15-09), cobro de 6.000 a 1,05 (15-10), compra de 5.000 a 1,06 (15-11), anticipo
   de 2.000 a 1,07 (01-12) y pago de los 5.000 a 1,04 (20-12). El 31-12 (4.000 USD a 1,08) lo hace quien estudia desde
   el cierre. Resultado: 768 = 327,08, 668 = 90,71 y banco −962,56 (queda en 1.755,28, sin pasar a negativo).
10. **Todo lo que está en euros sigue igual:** tipo 1, ninguna diferencia, y las fases 1 a 113 dan las mismas cifras.
    Funciones nuevas con `security definer` y `search_path` fijo; la tabla nueva con RLS de lectura.

## Cómo explicarlo

**La misma factura vale distinto cada día.** Vendes salsas en Estados Unidos por 10.000 dólares. Ese día un euro vale
1,10 dólares: apuntas 9.090,91 €. Un mes después el cliente te paga 6.000 dólares, pero ahora el euro está más barato
(1,05): esos dólares son 5.714,29 €. En libros valían 5.454,55. Has ganado 259,74 € sin vender nada más: es un
ingreso financiero (768). Si el euro se hubiera encarecido, habrías perdido (668).

**Al cierre, lo que te deben se pone al día.** El 31 de diciembre todavía te deben 4.000 dólares. En libros están a
1,10 (3.636,36), pero hoy valen 3.703,70. Se apuntan los 67,34 de diferencia para que el balance diga lo que vale de
verdad esa deuda. Desde ese día, la factura está «a 1,08».

**Lo que ya pagaste no cambia.** Adelantaste 2.000 dólares a un proveedor. Ese dinero ya salió: no lo vas a cobrar ni
pagar en dólares. Por eso se queda en 1.869,16 € aunque el dólar suba o baje. Igual que una máquina o el almacén.

## Alternativas descartadas

- **Descargar el tipo del BCE automáticamente:** la base de datos no tiene acceso a internet y quien estudia debe
  aprender a buscarlo.
- **Una cuenta bancaria en divisa:** lo habitual en una pyme pequeña es que el banco convierta en el momento, y la
  cuenta en divisa añadiría otra puesta al día al cierre.
- **Revertir la puesta al día el 1 de enero:** es otro criterio posible, pero poner al día el tipo en libros y calcular
  el cobro siguiente desde ahí es más fácil de explicar (pendiente de validar).
- **El anticipo como un pago suelto 407 a 572:** la 407 dejaría de moverse solo con facturas de anticipo (la regla de
  las cuentas controladas) y el anticipo no tendría factura cuando llegue la final.
- **Guardar el tipo en libros solo en la tabla de puestas al día:** el diseño pide verlo en la factura; se guarda en las
  dos y el disparador impide tocarlo a mano.

## Pendiente de validar por Diosvely

- **Las cuentas** (768, 668, 430, 400, 407, 572) y su uso, con el cuadro del PGC PYMES (AF-127b).
- El **redondeo** (importe / tipo al céntimo) y la baja **en proporción a la divisa**.
- **Sin reversión** el 1 de enero.
- **El IGIC sobre la base en euros, al tipo del devengo**, y la exportación de bienes fuera de la UE **exenta**.
- La compra a un proveedor de fuera de la UE como **no sujeta** en el caso (la importación y sus impuestos en aduana no
  entran en esta versión).
- Que una factura de anticipo sin pagar se ponga al día por su parte monetaria (400).

## Lo que queda

- La cuenta bancaria en divisa, los préstamos en divisa, la importación con aduana y sus impuestos, y la cobertura del
  riesgo de cambio.
- Las rectificativas con diferencia de cambio (una rectificativa en divisa va al tipo de su fecha), la retención en
  divisa y vincular asientos manuales o efectos a facturas en divisa.

## Nota de Control (v0.92.0)

- **AF-129 · numeración de las normas.** Las normas de registro y valoración del plan PYMES se citan aquí con el número
  (NRV 8.ª, 11.ª…) que da una **fuente secundaria** (manuales y resúmenes del RD 1515/2007). **Pendiente de validar por
  Diosvely** con el texto del BOE: si el número no coincide, se corrige el número y no cambia el cálculo.
- **AF-132 (v0.93.0) · número de la norma.** La moneda extranjera es la **NRV 13.ª del plan PYMES** (la 11.ª es la del
  PGC normal). Se corrige el número en el contexto. Sigue siendo una **fuente secundaria, pendiente de validar**.
