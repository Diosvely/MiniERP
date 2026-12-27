# ADR 0120 · Reserva para Inversiones en Canarias (RIC) y reserva de reposición de mobiliario

- **Fecha:** 2026-12-26
- **Versión:** v1.9.0 (migración `0145_ric_replacement_reserve.sql`, pruebas `test_fase129` y `frontend/tests/ric.test.js`)
- **Estado:** aceptada (diseño de Diosvely, «Hotel III-b»). Criterios contables y fiscales, pendientes de validar por Diosvely

## Contexto

El hotel acaba 2026 con beneficio. Hay dos preguntas que se confunden: cuánto impuesto puede ahorrar si se compromete a invertir, y cuánto dinero
conviene guardar para renovar las habitaciones. La primera es fiscal y se contabiliza. La segunda es de gestión y no.

## Decisión

1. **El tope de la RIC es el 90 % del beneficio que se queda en la empresa,** después del impuesto, la reserva legal y el dividendo. Y la base del
   impuesto no puede quedar por debajo de cero.
2. **El cálculo es circular:** la RIC baja el impuesto, y con menos impuesto se queda más. SQL lo repite hasta que no se mueve y después busca el mayor
   importe, al céntimo, que cumple con sus propias cifras. Con un tipo único coincide con la división directa.
3. **La RIC no es un gasto.** Entra en la declaración como ajuste negativo permanente. El impuesto se contabiliza ya rebajado (6300 a 4752) y la reserva
   nace al repartir el resultado, en su propia cuenta (1149).
4. **Una dotación por año, antes de contabilizar el impuesto.** Si después cambian los ajustes y ya no cabe, el impuesto no se contabiliza.
5. **Una inversión planificada no cuenta.** Las de tipo A y C cuentan cuando tienen un bien en «Inmovilizado» y están en marcha. El plan no crea asientos.
6. **El seguimiento es una lectura, a la fecha que se elija:** plazo, mitad como mucho en valores, cinco años de mantenimiento, bajas y saldo de la
   reserva. Se puede probar con el plan cumplido, quitando la inversión que se quiera.
7. **La devolución se propone, no se hace sola.** La parte que no cumple vuelve a la base del año en que se incumple y paga el tipo de ese año, más intereses
   de demora (AF-151, corregido en la v1.11.1). Solo se contabiliza si la persona lo confirma.
8. **La reserva de reposición es un porcentaje de los ingresos de cada mes** (70 y 75), al lado de lo gastado y de la amortización. No crea asientos: un
   gasto que no ha pasado no se contabiliza. Apartar el dinero en otro banco es opcional y es solo un traspaso.

## El ejemplo (datos ficticios)

Beneficio de 600.000 €, dividendo de 100.000 €, reserva legal cubierta y tipo del 25 %.

| Qué | Cifra |
|---|---|
| Sin RIC | impuesto 150.000; se quedan 350.000; el 90 % son 315.000 |
| Tope | 315.000 ÷ (1 − 0,90 × 0,25) = 406.451,61 € |
| Con 300.000 € | impuesto 75.000; ahorro 75.000; beneficio neto 525.000 |
| Reparto | 129 a 526 por 100.000, a 1149 por 300.000 y a 113 por 125.000 |
| 50.000 € sin invertir a 31-12-2029 | cuota 12.500 e intereses 1.524,83 (1.096 días al 4,0625 %) |
| Cocina de 70.000 €, baja el 31-12-2030 | valor neto 49.000; se sustituye antes del 30-06-2031 |

## El hotel

| Qué | Cifra |
|---|---|
| Beneficio antes de impuestos de 2026 | 1.099.052,87 € |
| Impuesto sin RIC, al 23 % | 252.782,16 € |
| Reserva legal obligatoria | 93.042,96 € con la dotación elegida |
| Dividendo | 100.000,00 € |
| **Tope** | **731.816,73 €** |
| **Dotación, la mitad** | **365.908,37 €** |
| Impuesto con RIC | 168.623,24 €; se ahorran 84.158,92 € |
| Beneficio neto | 930.429,63 € |
| Reparto | 526, 100.000,00; 112, 93.042,96; 1149, 365.908,37; 113, 371.478,30 |
| Plan, a escala | habitaciones 219.545,02; cocina 85.378,62; placas solares 60.984,73 |
| Reserva de reposición de julio | 416.594,71 × 4 % = 16.663,79 € |
| Reserva de reposición del año | 194.383,40 €; gastado 0,00; amortización 360.000,00 |

**El hotel no usa el 25 % del ejemplo ni tiene cubierta la reserva legal.** Con 4.859.332,70 € de ingresos es una empresa de reducida dimensión, y su tipo de
2026 es el 23 %. En sus libros la reserva legal está a cero, así que hay que dotar el 10 %. Son las cifras del programa, sin ajustar.

**La devolución de las placas solares sale a 12.196,95 €:** 60.984,73 € al 20 %, el tipo de reducida dimensión de 2029, que es cuando se incumple. Hasta la v1.11.0
se calculaba con el 23 % de 2026 (14.026,48 €). Con el 25 % del ejemplo no hay diferencia, porque ese tipo no cambia.

## Cómo entra en el caso

- **La reserva del 4 %** llega con la carga y, con la migración, a los hoteles ya creados.
- **La RIC es un paso aparte, con su botón.** Contabiliza el impuesto, cierra 2026, reparte el resultado el 30-06-2027 y deja el plan. Con 2026 cerrado ya no
  se pueden añadir los pasos de «Reservas en firme» ni el de la estancia en prepago. La pantalla lo avisa antes.

## Lo que se descartó

- **Contabilizar la reserva de reposición como provisión:** no hay obligación con nadie; sería un gasto inventado.
- **Dotar la RIC al cargar el caso:** cerraría el año y cambiaría las cifras ya explicadas de las versiones anteriores.
- **Contabilizar solo la devolución:** es una decisión con dinero y puede haber una sustitución en marcha.

## Supuestos y límites

**Es un ejercicio con datos ficticios. Antes de dotar una RIC de verdad, un hotel tiene que consultar a un asesor fiscal** (AF-152).

Contrastado con las fuentes: el 90 % y la base no negativa, el plazo de tres años, el mantenimiento de cinco, los seis meses para sustituir, la mitad como
mucho en valores, la reserva separada e indisponible, y la devolución con intereses de demora. Fuentes: artículo 27 de la
[Ley 19/1994](https://www.iberley.es/legislacion/articulo-27-ley-modificacion-regimen-economico-fiscal-canarias) y manual del impuesto de la Agencia Tributaria
([requisitos](https://sede.agenciatributaria.gob.es/Sede/ayuda/manuales-videos-folletos/manuales-practicos/manual-sociedades-2023/capitulo-12-regimen-fiscal-canarias/reserva-inversiones-canarias/requisitos-ric.html) y
[modelo 200](https://sede.agenciatributaria.gob.es/Sede/ayuda/manuales-videos-folletos/manuales-practicos/manual-sociedades-2024/capitulo-12-regimen-fiscal-canarias/reserva-inversiones-canarias/cumplimentacion-modelo-200/cumpl-cuadro-reg-especial-ric-200.html)).

Pendiente de validar por Diosvely:

- **La cuenta 1149.** El plan contable no da un número a la RIC. Solo se ha confirmado que tiene que ir separada y con su nombre.
- **El plazo de cuatro años.** La Ley 19/1994 tiene una disposición transitoria que lo amplía, pero no se ha podido leer entera. Parece referirse a años
  anteriores. Aquí se usan tres.
- **Si renovar muebles es del tipo A o del C.** El caso pone A, con elementos nuevos.
- **Las cuentas de la devolución:** 633 para la cuota y 669 para los intereses. La 6300 se queda para el impuesto del año.
- **El régimen del año en que se incumple.** Si ese año aún no tiene su impuesto contabilizado, se supone el mismo régimen que en la dotación.
- **Los intereses** se cuentan desde el 25 de julio siguiente al año de la dotación hasta el 25 de julio siguiente al del incumplimiento, con un solo tipo:
  el 4,0625 % de 2026. En la realidad cambia cada año y es un parámetro.
- **La reserva legal del hotel** (10 %) y el dividendo de 100.000 €, iguales a los del ejemplo.
- Lo que compensa pérdidas de otros años no cuenta como beneficio que se queda.
- **El 4 % de reposición** es una costumbre del sector, sin norma detrás. La base son las cuentas 70 y 75.

Fuera de esta versión: la Zona Especial Canaria, la deducción por inversiones en Canarias, la bonificación por producción, las inversiones anticipadas y la
nómina de hostelería (v1.10.0).

## Cómo explicarlo

«El hotel ha ganado dinero. Si me comprometo a invertir una parte en Canarias, Hacienda me perdona el impuesto de esa parte. No puedo comprometerlo todo: como
mucho, el 90 % de lo que se queda en la empresa. Lo raro es que, al pagar menos impuesto, se queda más, y entonces el 90 % sube; por eso la cuenta da vueltas
hasta que se para. Con 600.000 € de beneficio el máximo son 406.451,61 €. Si pongo 300.000 €, me ahorro 75.000 €. A cambio tengo tres años para invertirlos y
cinco para no vender lo que compre. Si no cumplo, devuelvo el ahorro con intereses. La otra reserva, la del 4 %, no tiene que ver con Hacienda: es apuntarme
cuánto dinero debería ir guardando para cuando haya que cambiar las camas.»
