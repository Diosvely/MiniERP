# ADR 0096 · Costes XI: presupuesto maestro (flexible, tesorería y circulante previsto)

- **Fecha:** 2026-12-20
- **Versión:** v0.85.0 (migración 0124, pruebas fase 108)
- **Estado:** aceptada (diseño v0.85.0 de 17-12-2026, sexta versión del plan de gestión; criterios de Control AF-115).
  Completa el presupuesto de la capa 5 (ADR 0087) y prepara los datos del pronóstico del cierre de mes (v0.86, AF-82).

## Contexto

El presupuesto de la v0.76.0 dice cuánto se piensa ganar y por qué se ganó otra cosa. Le faltan tres respuestas:

- **¿Con qué comparo?** En marzo se ganaron 843,80 € menos de lo presupuestado, pero se vendieron 10 cajas menos.
  Comparar con un presupuesto de 850 cajas mezcla vender menos con gastar mal.
- **¿Tendré dinero?** Ganar dinero no es tener dinero: en julio se paga el IGIC y el IRPF del trimestre.
- **¿Qué deberé y qué me deberán?** Para el pronóstico del cierre hace falta saber cuándo se cobra y se paga cada euro
  del presupuesto, no solo cuánto.

## Decisión

1. **Presupuesto flexible** (`erp.budget_flexible`, de un mes de costes). Criterio de gestión, sin norma contable
   (AF-115). Precio y coste variable estándar presupuestados × cajas reales; los fijos, los del presupuesto.
   - Estático − flexible = volumen + mezcla. Flexible − real = precio + costes + fijos.
   - El volumen, la mezcla, el precio, los costes y los fijos son los de `erp.budget_vs_actual` (ADR 0087), con el
     signo cambiado: aquí, positivo es «se ganó menos», como en la tabla del diseño. La función devuelve `check` = 0.
2. **Presupuesto de tesorería, desde el presupuesto aprobado.**
   - **Reglas por empresa** (`budget_cash_rules`): plazo en días, día de pago de los trimestrales, tipo (IGIC, o % sobre
     el bruto en la nómina) y los materiales de cada regla de compras. Lo que no se guarda sale de
     `erp.budget_cash_rule_defaults` (los supuestos del caso).
   - **Líneas de caja** (`budget_cash_lines`): cada importe con su **mes de devengo, su cuenta, su fecha de cobro o pago**
     y su tipo (cobro o pago). Las genera `erp.budget_cash_build` al aprobar el presupuesto, al guardar las reglas y al
     cambiar la ficha de costo del año; en borrador no hay líneas. **Son la base de la v0.86.**
   - **Calendario** (`erp.budget_cash_date`, el mismo en `budgetCash.js`): lo de cada mes se supone facturado el día 15
     (a mitad de mes) y se cobra o paga a N días: ventas a 30, compras a 60 (máximo legal, art. 4 de la Ley 3/2004),
     suministros a 30, gestoría y seguro en el mes. El neto de la nómina, a fin de mes (las extras están prorrateadas).
     La Seguridad Social, el último día del mes siguiente (art. 56.1 del RD 1415/2004). IGIC e IRPF, el día 20 del mes
     siguiente al trimestre.
   - **La nómina presupuestada:** la 64 se divide en 640 (bruto) y 642 con la Seguridad Social de la empresa sobre el
     bruto (32,03125 % en el caso: 12.675 = 9.600 + 3.075). Del bruto salen la del trabajador (6,5 %) y el IRPF (8 %).
     Son supuestos de presupuesto, no el cálculo de la nómina real.
   - **IGIC:** repercutido de las ventas y soportado de las compras, suministros y gestoría, cada uno con su tipo. El
     seguro va sin IGIC. La línea del IGIC de cada mes (4750) es repercutido − soportado; se paga con el trimestre.
   - **La amortización no es salida de caja:** no tiene línea; la pantalla la nombra aparte.
3. **`erp.budget_cash(presupuesto, desde, hasta)`:** los meses con cobros y pagos por fila, el saldo del mes y la
   tesorería final, desde la tesorería de partida (`budgets.cash_opening_date` y `cash_opening`). Los meses con
   impuestos llevan cuáles y de qué trimestre. **Una tesorería negativa sale como necesidad de financiación**, nunca como
   una 57 negativa.
4. **`erp.budget_working_capital(presupuesto, fecha)`:** lo devengado hasta la fecha (meses enteros) que aún no se ha
   cobrado o pagado: clientes, proveedores, acreedores, personal, Hacienda (IGIC e IRPF), Seguridad Social, y la
   tesorería (o la necesidad de financiación, en el pasivo). **No son cuentas anuales** y las existencias se suponen
   constantes.
5. **Lo que no incluye**, y se dice en pantalla: los pagos fraccionados del Impuesto sobre Sociedades (AF-54) y los
   préstamos (el caso no tiene; si los hubiera, la cuota del principal es pago y no gasto).
6. **El caso «Salsas Laurisilva»:** las reglas del §3.2 (verdura y aceite al 0 %, AF-67; envases y condimentos al 7 %;
   ventas al 7 %, parámetro mientras AF-68 siga pendiente) y 20.000 € de tesorería a 1 de julio de 2026. Las empresas
   del caso que ya existen lo reciben al ejecutar la migración; los demás presupuestos aprobados, sus líneas con las
   reglas por defecto.
7. **Control (AF-114):** en las tarjetas «Cerrar una línea» y «Hacer o comprar», y en el ADR 0095: «Se supone un mes con
   horas para las 300 cajas. Con las 160 h de junio y todo el rojo y el picón solo caben 243 (tarjeta 3).»

## Consecuencias

- Migración **0124**: `budget_cash_rules` y `budget_cash_lines` (RLS de lectura, sin escritura directa), dos columnas en
  `budgets`, `erp.budget_flexible`, `erp.budget_cash`, `erp.budget_working_capital`, `erp.save_budget_cash_rules`,
  `erp.save_budget_cash_opening` y una nueva versión de `erp.set_budget_status` y del presupuesto del caso. Todas con
  `security definer` y `search_path` fijo; las internas, sin permiso para `authenticated`.
- Web: la pantalla «Presupuesto» tiene cuatro pestañas: «Presupuesto», «Flexible» (tabla y puente estático → flexible
  → real), «Tesorería» (tabla, barras de cobros y pagos con la línea de la tesorería en SVG a mano, los meses de
  impuestos marcados, la tesorería de partida y las reglas editables) y «Circulante previsto».
- Fase 108. Las fases 95 a 107 no cambian.
- Pendientes: AF-68 (IGIC de las salsas), AF-53 (plazo del IGIC del 4.º trimestre, aquí el día 20 de enero) y AF-91
  (cerrado en la v0.88.0 con su duda escrita en el ADR 0089).

## Cómo explicarlo

**¿Con qué comparo?** En marzo se planeó ganar 22.525,50 € vendiendo 850 cajas. Se vendieron 840. Si rehago el
presupuesto con 840 cajas (el flexible), debí ganar **21.896,70 €**. Ya tengo dos preguntas separadas:
- por vender menos y otra mezcla dejé de ganar **628,80 €** (433,54 de volumen y 195,26 de mezcla);
- por gastar más, **215 €** (el aceite y el vinagre).

628,80 + 215 = 843,80: la misma diferencia de «Presupuesto frente a real», ahora en dos pasos.

**Ganar dinero no es tener dinero.** Julio y agosto ganan lo mismo. Pero en julio entran **12.048,09 € menos** en el
banco: se pagan el IGIC (9.744,09) y el IRPF (2.304) del segundo trimestre. Lo que se vende en junio se cobra en julio;
lo que se compra en mayo se paga en julio (a 60 días). La amortización (900 € al mes) es gasto pero no sale del banco.

**¿Cuánto dinero tendré el 30 de septiembre?** 90.276,50 €. Y además me deberán los clientes 56.817 € (las ventas de
septiembre) y yo deberé 31.272,06 a proveedores, 1.061,44 de suministros, 12.048,09 a Hacienda y 3.699 a la Seguridad
Social. En octubre saldrán esos 12.048,09 de Hacienda: el pronóstico de la v0.86 lo verá venir.

**Si la tesorería sale negativa** no es «dinero en negativo»: es dinero que hay que pedir prestado. Se enseña como
necesidad de financiación, una deuda.

**Lo que no incluye:** los pagos fraccionados del Impuesto sobre Sociedades y los préstamos.

## Alternativas descartadas

- **Guardar solo los totales de cada mes de tesorería:** la v0.86 tiene que comparar cuenta a cuenta y fecha a fecha
  con lo real y lo comprometido.
- **Fechas a partir del último día del mes:** el 31 de enero + 60 días cae el 1 de abril y marzo se quedaría sin pagos.
  A mitad de mes cada plazo cae siempre en el mes que toca.
- **Una 57 negativa:** confunde un saldo con una deuda. La necesidad de financiación es pasivo.
- **Calcular la nómina presupuestada empleado a empleado:** sería la nómina real; el presupuesto usa porcentajes.

## Actualización v0.86.0 · AF-116: la verdura, a 30 días (decidido por Diosvely el 20-12-2026)

- **La cita corregida:** el plazo de pago de los productos agroalimentarios no sale del art. 4 de la Ley 3/2004, sino
  del **art. 9.1.d y 14 bis.1.a de la Ley 12/2013** (cadena alimentaria), que remiten a la **disposición adicional
  primera de la Ley 15/2010**: como mucho **30 días desde la entrega** para los productos frescos y perecederos y **60**
  para el resto. Perecedero: art. 5.k de la Ley 12/2013.
- **La verdura es fresca y perecedera:** nueva regla `purchases_fresh` (pimiento rojo, pimiento verde y cilantro,
  pimienta picona), a 30 días e IGIC 0 %. El aceite sigue en `purchases_food` a 60; los envases, a 60.
- **Efecto:** la tesorería de cada mes no cambia (cada mes se paga una compra de verdura). A 30-09-2026 se deben a
  proveedores **27.272,06** (verdura de septiembre 4.000 + resto de agosto y septiembre 23.272,06), no 31.272,06; el total
  del pasivo previsto pasa de 48.080,59 a 44.080,59. La tesorería sigue en 90.276,50. Fase 108 ajustada en esas cifras.

## Actualización v0.87.0 · AF-118: la pimienta picona, a 60 días con el aceite (decidido por Diosvely el 20-12-2026)

- **El problema:** la regla de 30 días (`purchases_fresh`) incluía la **pimienta picona** del mojo picón. En Canarias el
  picón se hace con pimienta picona **seca**, que conserva sus cualidades más de 30 días: no es perecedera (art. 5.k de
  la Ley 12/2013), así que se paga como mucho a **60 días** (art. 9.1.d de la Ley 12/2013).
- **Decisión:** la pimienta picona pasa a `purchases_food`, con el aceite, a 60 días. El pimiento rojo, el verde y el
  cilantro siguen a 30.
- **Efecto:** la tesorería de cada mes no cambia (sigue en 90.276,50 a 30-09). En el circulante a 30-09-2026 se debe
  también la pimienta de agosto (150 cajas × 1 kg × 6 € = 900): proveedores **28.172,06** (antes 27.272,06) y pasivo
  previsto 44.980,59 (antes 44.080,59). En julio, la verdura a 30 días es 3.100 y el aceite con la pimienta, 6.750. Fase
  108 ajustada en esas cifras. Las empresas del caso ya creadas lo reciben al ejecutar la migración 0126.

## Actualización v0.88.0 (ADR 0099, 20-12-2026)

- **AF-54 · límite.** El presupuesto de tesorería tampoco incluye los pagos fraccionados del Impuesto sobre Sociedades
  (modelo 202): se dice como límite, sin inventar una estimación.
- **AF-68.** El IGIC de las salsas sigue como parámetro al 7 %: el anexo de la Ley 4/2012 sin comprobar no cambia ni
  los costes ni la PyG.
