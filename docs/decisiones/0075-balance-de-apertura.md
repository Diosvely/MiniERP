# ADR 0075 · El Balance de apertura

- **Fecha:** 2026-12-05
- **Versión:** v0.64.2
- **Estado:** aceptada (Diosvely, 05-12-2026: P-13, decisiones B1 a B3).

## Contexto

El Balance a 1 de enero no es el Balance de apertura: suma todo lo apuntado ese día. Diosvely quería ver la foto con la
que **empieza** el ejercicio, solo con el asiento de apertura, al lado de la de hoy y del cierre del año anterior. Es
también la base del análisis horizontal del temario (tema 14).

## Decisión

1. **Una vista más del Balance, no una pantalla nueva (B2).** En Informes › Balance, «Comparar con» suma la opción
   **Apertura**: hoy (o a una fecha) · apertura · cierre del año anterior · variación del año · %. Vale en los tres
   modelos (PYMES, abreviado y normal) y en el Excel.
2. **La apertura sale del mismo cálculo del Balance.** `erp.fs_opening` pide el Balance del ejercicio con un ajuste de la
   sesión (`erp.fs_opening`) que deja solo los asientos de apertura (`erp.fs_classified_at`) y lo apaga al terminar. Así
   no hay un segundo cálculo que pueda descuadrar con el primero.
3. **La apertura tiene que cuadrar con el cierre anterior.** Si el año anterior está cerrado y alguna partida no coincide
   (por ejemplo, en un diario importado o si se tocó un año cerrado), la pantalla avisa y marca la cifra. Si no hay
   asiento de apertura, lo dice en lugar de inventar cifras.
4. **El primer año (B1).** Sin cierre anterior, la apertura se hace a mano: el formulario de asientos ofrece «Asiento de
   apertura» el primer día del primer ejercicio, y `erp.set_entry_opening` lo marca si es un borrador, de ese día, sin
   cuentas de los grupos 6 y 7, y si no hay ya otro. Desde el segundo año, la apertura sale del cierre.
5. **La variación del año (B3)** es hoy menos la apertura, en importe y en %.

## Consecuencias

- El Balance de siempre no cambia: el ajuste solo vive mientras se calcula la apertura (fase 92).
- Al desplegar una partida en la vista de apertura se ven sus cuentas de hoy; las de la apertura, en el diario.

## Cómo explicarlo

- **El Balance de apertura es la foto del 1 de enero antes de que pase nada:** lo que la empresa tiene, debe y aportaron
  sus socios al empezar el año.
- **Tiene que ser igual que el cierre del año anterior:** el 31 de diciembre y el 1 de enero son la misma empresa. Si no
  coinciden, alguien ha tocado algo.
- **La variación del año dice qué ha cambiado desde entonces:** cuánto ha crecido la caja, la deuda o el patrimonio.
