# ADR 0100 · Financiera I: instrumentos financieros de activo (plan PYMES)

- **Fecha:** 2026-12-20
- **Versión:** v0.89.0 (migración 0128, pruebas fase 112)
- **Estado:** aceptada (diseño v0.89.0 de 20-12-2026; criterios de Control AF-124; decisiones del planificador por
  delegación de Diosvely del 20-12-2026). Segunda de las cuatro últimas versiones: 0.88 cierre y limpieza, 0.89
  instrumentos financieros, 0.90 inmovilizado completo, leasing y moneda extranjera, 0.91 Power BI y el nombre nuevo.

## Contexto

Era el mayor hueco de contabilidad financiera que quedaba. El ERP ya tenía los pasivos financieros (préstamos con el
tipo de interés efectivo, desde la v0.43.0) y la baja de créditos por descuento y factoring (ADR 0074), pero ninguna inversión:
ni acciones, ni bonos, ni participaciones. El laboratorio enseña el **plan PYMES**, que tras el RD 1/2021 tiene en la
NRV 8.ª **tres categorías** de activos financieros.

## Decisión

1. **Tres cajas** (`financial_assets.category`), elegidas al comprar con su explicación y **sin cambio posterior** (un
   trigger lo impide incluso sin RLS):

   | Categoría | Para qué | Cuenta | Cómo se valora |
   |---|---|---|---|
   | Mantenidos para negociar (`trading`) | vender pronto | 540 (patrimonio) / 541 (deuda) | valor razonable; los cambios, a la 763 o la 663 |
   | Coste amortizado (`amortized_cost`) | deuda que se guarda hasta el vencimiento | 251 (541 si vence en un año) | tipo de interés efectivo |
   | Coste (`cost`) | patrimonio de una sociedad que no cotiza | 250 | coste menos deterioro (296 / 696) |

   Coste amortizado solo admite deuda; coste, solo patrimonio. La cuarta categoría del plan normal (valor razonable con
   cambios en patrimonio neto, cuenta 133) sale solo como nota en la pantalla.
2. **Valor inicial:** coste amortizado y coste, **precio + costes de transacción** (2.1.1 permite llevarlos a la PyG;
   criterio del ERP: sumarlos); negociar, **precio**, y los costes a la 669 (2.2.1).
3. **Tipo de interés efectivo** (`erp.fa_effective_rate`): el que iguala el valor inicial con los cobros (cupón en cada
   aniversario y nominal al vencimiento), por bisección hasta 1e-12. Por eso el bono debe vencer un número **entero de
   años** después de la compra.
4. **Tabla del TIE** (`erp.fa_schedule`): el valor de cada año se calcula sin redondear, **se redondea a céntimos** y el
   interés es la diferencia (valor final − valor inicial + cobro). Así la tabla cierra en 0,00 sin tocar el último año.
   Con el caso: 213,78 / 216,63 / 219,59.
5. **Interés de menos de un año:** valor en libros × ((1 + TIE)^(meses / 12) − 1), con **meses enteros**: criterio del
   ERP, años de 12 meses iguales (del 01-07 al 31-12 es medio año exacto, no 183/365 días). El valor en libros incluye
   el cupón devengado. El cupón devengado y no vencido va a la **546**; el resto, a la propia inversión.
6. **Dividendos** (`erp.fa_post_dividend`): cuando se declara el derecho, con retención del 19 % a la 473. Si salen de
   beneficios **anteriores a la compra**, son devolver parte de lo pagado: se restan de la inversión y **no son
   ingreso** (apartado 3). Si no, a la 760.
7. **Cierre** (`erp.fa_year_end`, con `erp.fa_year_end_preview` para la pantalla), un paso por activo y fecha:
   - coste amortizado: intereses por el TIE (546 + inversión / 761);
   - negociar: la cotización × títulos − valor en libros, a la 763 o la 663 (sin cotización no cierra);
   - coste: valor en libros − importe recuperable, a la 696 contra la 296; la reversión, a la 796 y como mucho lo
     deteriorado (2.3.3). Sin importe recuperable, se da por revisado sin deterioro;
   - coste amortizado con deterioro: si se da el valor actual de los flujos esperados al TIE original, la misma regla
     contra la 297 (no hay deterioro en el caso).
8. **Venta** (`erp.fa_post_sale`): entera; precio − costes − valor en libros, a la 766 o la 666. La baja exige transferir
   los riesgos (apartado 4), la misma regla que el ADR 0074 con el descuento y el factoring: la venta en firme los
   transfiere.
9. **Asistente de cierre:** nuevo paso **11 «activos financieros»** (pendiente si un activo vivo no tiene su paso de
   cierre en el último día del ejercicio). Las comprobaciones pasan al 12, el Impuesto sobre Sociedades al 13 y el
   cierre al 14 (fases 42, 54, 58 y 60 ajustadas solo en el número).
10. **Caso «Salsas Laurisilva»:** de junio a octubre de 2026, la participación (coste, 3.000), el dividendo de 120 de
    beneficios de 2025 (contra la 250), el bono (coste amortizado, 4.800) y las acciones (negociar, 5.000 + 15 de
    comisión). El 31-12 lo hace quien estudia desde el cierre (paso 42 del caso, unido al paso 11 del asistente). Las
    empresas del caso que ya existen lo reciben al ejecutar la migración.
11. **Pantalla «Inversiones financieras»** (Tesorería › Inversiones): las tres cajas con su explicación, la ficha de cada
    activo con su valor en libros por cuentas, su tabla del TIE y sus pasos, compra, dividendo, cierre y venta con
    diálogo de confirmación.
12. **Correcciones de Control sobre la v0.88 (AF-122, AF-123):** vuelve el «pendiente de validar» de AF-59 y AF-60 en
    los ADR 0073 y 0074; AF-62 se queda; el ADR 0099 recoge la frase de delegación. Fuera los nombres comerciales que
    comparan en el README y en la ayuda del inmovilizado.

## Cómo explicarlo

**Tres cajas para tus inversiones.** Lo que decide cómo se valora una inversión no es lo que es, sino para qué la
compras:

- **Para vender pronto** (acciones que cotizan): lo que importa es cuánto valen hoy. Al cierre se ponen a su cotización
  y la diferencia va a la PyG. En el caso, 500 acciones compradas a 10,00 cotizan a 10,80: +400 de beneficio, aunque
  no se hayan vendido.
- **Para guardar hasta el vencimiento** (un bono): lo que importa es el interés que te da. Si lo compras por debajo de
  su nominal, te da más que su cupón, porque al final te devuelven el nominal entero. El bono del caso tiene un cupón
  del 3 %, pero cuesta 4.800 y te devolverán 5.000: su tipo de interés efectivo es el **4,4538 %**. Cada año el bono
  «crece» un poco hasta valer 5.000 el día que vence.
- **Una participación que no cotiza:** no hay un precio de mercado fiable, así que se queda a lo que costó. Solo se
  baja si vale menos (deterioro). En el caso vale 2.600 y está a 2.880: se deteriora 280.

**Un dividendo que no es ingreso.** Si compras una participación y la sociedad reparte enseguida beneficios de antes de
tu compra, ese dinero ya estaba en el precio que pagaste. Te están devolviendo parte de lo que pusiste: baja la
inversión, no es un ingreso.

**Medio año es medio año.** Para el interés del 1 de julio al 31 de diciembre, el ERP cuenta 6 meses de 12: (1 + TIE)
elevado a 0,5. Contando días (183/365) saldría otra cifra; el laboratorio usa meses enteros para que la cuenta se pueda
hacer a mano.

## Alternativas descartadas

- **Llevar a la PyG los costes de transacción del coste amortizado y del coste:** el plan PYMES lo permite, pero
  sumarlos enseña mejor por qué el TIE sale distinto del cupón.
- **Redondear el interés de cada año y ajustar el último:** el último año se llevaría los céntimos de todos. Redondear
  el valor de cada año y sacar el interés por diferencia cierra en 0 sin ajustes.
- **Contar días reales (actual/365):** más exacto en los mercados, pero no se puede comprobar a mano con la tabla.
- **Incluir la cuarta categoría (valor razonable con cambios en patrimonio neto):** es del plan normal; el laboratorio
  sigue el plan PYMES.
- **Dejar cambiar la categoría:** la NRV 8.ª lo restringe mucho; para enseñar, más claro que no se pueda.

## Pendiente de validar por Diosvely

- **Las cuentas** (250, 251, 540, 541, 546, 473, 760, 761, 763, 663, 666, 766, 669, 696, 796, 296 y 297), con el cuadro
  de cuentas del PGC PYMES (AF-124: Control las citó de memoria). En particular la **296** y la **696**: no estaban en el
  cuadro que carga el ERP ni la 296 en el PGC de estudio (fase 65 la deja como excepción con este motivo); el Balance y
  la PyG ya las colocaban (0016 y 0089).
- Que la categoría «coste» sea la de una participación del 5 % que no cotiza, y que el dividendo de beneficios
  anteriores a la compra se reste de la inversión (NRV 8.ª, apartado 3), leído en la fuente original.
- **Dividendo con exención (AF-125, opción A, v0.90.0):** una participación de al menos el 5 % con más de un año en
  cartera puede estar exenta y sin retención (pendiente de validar). El caso retiene porque se compró en junio: al
  cobrar el dividendo no lleva un año. La pantalla de inversiones lo dice en una nota; el ERP no calcula la exención.

## Lo que queda

- El **cobro del cupón** (30-06) no está en esta versión: el devengo se para en la fecha del cupón y lo dice. Tampoco la
  reclasificación a corto de un bono que vence en menos de un año, ni la venta parcial.
- Los préstamos del módulo de financiación (pasivos con TIE) usan su propio criterio; si difiere, se revisa en otra
  versión. La moneda extranjera va en la v0.90.

## Nota de Control (v0.92.0)

- **AF-129 · numeración de las normas.** Las normas de registro y valoración del plan PYMES se citan aquí con el número
  (NRV 8.ª, 11.ª…) que da una **fuente secundaria** (manuales y resúmenes del RD 1515/2007). **Pendiente de validar por
  Diosvely** con el texto del BOE: si el número no coincide, se corrige el número y no cambia el cálculo.
