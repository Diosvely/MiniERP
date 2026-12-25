# ADR 0118 · Reservas en firme, previsión de ocupación, anulaciones y cierre del día

- **Fecha:** 2026-12-25
- **Versión:** v1.7.0 (migración `0143_hotel_bookings_daily_close.sql`, pruebas `test_fase127` y `frontend/tests/bookings.test.js`)
- **Estado:** aceptada (diseño de Diosvely, «Hotel II-b»)

## Contexto

Hasta ahora el hotel solo miraba atrás: noches dormidas, ingresos y costes. Pero el mes que viene ya está vendido en parte. Con eso se compra la
comida y se ponen los turnos de pisos. Faltaban además las reservas que se anulan y la comprobación de cada noche.

## Decisión

1. **Cada reserva guarda cuándo se hizo y, si se anula, cuándo.** Está «en firme» en una fecha si se hizo antes de ese día y no se había anulado.
   Así se puede mirar cualquier fecha pasada tal como se veía entonces.
2. **El ritmo son las noches reservadas en los 7 días anteriores.**
3. **Previsión = noches en firme ÷ la proporción que suele estar reservada a esas alturas.** Turoperador 100 %, directo 70 % y agencia 40 %, a
   16 días del mes. Son parámetros de la empresa: se cambian en la pantalla, que dice de dónde salen. Sin proporción, la previsión es lo ya
   reservado.
4. **La fecha de corte va antes de la primera llegada del mes.** Después ya no es una previsión, y la pantalla lo dice.
5. **La previsión llega a la operación solo si se confirma.** El balance de capacidad (ADR 0111) usa las noches previstas. El plan diario (ADR 0110)
   las usa si se marca la casilla: ingresos y costes que dependen de las noches se ajustan; los fijos, no. Se puede quitar.
6. **Tres anulaciones distintas,** con condiciones de la empresa (7 días y 30 % de depósito en el caso):
   - Con más de 7 días, el depósito se devuelve y se rectifica el IGIC de su factura de anticipo.
   - Con 7 días o menos, el depósito se queda en la 759 sin IGIC, como en el no-show (ADR 0104). El IGIC del anticipo se rectifica y se devuelve.
   - Sin depósito no hay asiento. Solo cuenta en la tasa de anulación.
7. **Antes de anular se ve la cuenta.** Desde el día de la llegada ya no es una anulación: es un no-show.
8. **El cierre del día son tres comprobaciones:** noches dormidas frente a contabilidad; efectivo y tarjeta frente a lo vendido, con la diferencia a la
   678 o a la 778; y tarjeta del día anterior, menos comisión, frente a lo que entra en el banco. Manda el peor resultado.
9. **El cierre usa la caja diaria que ya existe** (ADR 0103). Si se vuelve a contar, un asiento corrige la diferencia.
10. **Ninguna previsión crea asientos.** Solo los crean una anulación con depósito y un cambio en la caja.

Sirve a cualquier empresa que venda noches. El cierre sirve también a un comercio. Solo está probado en el hotel y en el supermercado.

## Las cifras del caso (julio de 2026, datos ficticios)

| Qué | Cifra |
|---|---|
| En firme el 15 de junio | 2.004 noches de 3.100: 64,65 %. Turoperador 1.196, directo 628, agencia 180 |
| Ritmo de 7 días | 105 noches: directo 60, agencia 45 |
| Previsión | 1.196 + 897 + 450 = 2.543 noches: 82,03 %. Al final fueron 2.542 |
| Precio medio en firme | 108,04 € |
| Con la mitad de ritmo | 2.445 noches, el 96,18 % del presupuesto: ámbar |
| Cocina | 2.392 personas y días × 15,00 € = 35.880,00 € |
| Pisos | 1.271,50 horas previstas y 1.344 trabajadas: 1,89 habitaciones por hora |
| Anuladas con tiempo | 3 reservas: 1.008,00 € de depósito y 70,56 € de IGIC, devueltos |
| Anuladas tarde | 2 reservas: 672,00 € a la 759 y 47,04 € de IGIC, devueltos |
| Tasa de anulación | 70 ÷ (2.542 + 70) = 2,68 % |
| Cierre del 15 de julio | estancias 83 = 83; caja −50,00 €; banco 1.250,00 − 5,00 = 1.245,00 € |

Las estancias que llegaron en julio, por canal:

| Canal | Estancia media | Antelación media |
|---|---|---|
| Turoperador | 6,20 noches | 119,8 días |
| Directo | 5,13 noches | 41,7 días |
| Agencia online | 3,59 noches | 16,3 días |
| Total | 5,16 noches | 65,9 días |

Se cuentan habitaciones: una reserva de 10 habitaciones son 10 estancias.

## Cómo entra en el caso

- **Las reservas de un mes entero se han partido** en estancias de duración normal. Las noches, los precios, las facturas y los asientos no cambian.
  Los hoteles ya creados lo reciben con la migración.
- **Las siete anulaciones y los cierres del 14 y del 15 de julio son un paso aparte,** con su botón y su confirmación. Crean asientos y cambian el
  resultado de julio en +672 − 50 − 5 €. Las cifras de las versiones anteriores siguen igual mientras no se dé ese paso.
- **El bar reparte sus ventas de julio de otra forma entre los días,** con el mismo total del mes y la misma suma hasta el día 14. Un hotel creado antes
  conserva sus días, así que en él no se añaden los cierres: hay que crear el caso de nuevo.

## Lo que se descartó

- **Calcular la proporción con los meses del caso:** con un solo año no hay con qué comparar. Es el siguiente paso.
- **Prever sumando el ritmo de los últimos días:** una semana buena movería todo el mes.
- **Meter las anulaciones en la carga del caso:** cambiaría cifras que ya están explicadas y probadas.
- **Repartir la diferencia de la caja entre las ventas:** taparía el error.

## Supuestos y límites

Pendiente de validar por Diosvely:

- Retener el depósito es una indemnización y no lleva IGIC (AF-137, como en el no-show). Por eso el IGIC del anticipo se rectifica y se devuelve al
  cliente.
- Las proporciones 100, 70 y 40 % y las condiciones de 7 días y 30 % son del caso, no una norma.
- Cada noche prevista cuenta como una habitación por limpiar, sin separar salidas y estancias.
- Las 2.392 personas y días de la cocina salen de las noches del turoperador, a dos personas por habitación.
- Una anulación no puede llevar fecha de un trimestre de IGIC ya liquidado. En el caso cargado entero, solo caben las de 2027.

Fuera de esta versión: precios que cambian con la demanda, exceso de reservas y proporciones sacadas del histórico.

## Cómo explicarlo

«El 15 de junio no sé cómo acabará julio, pero sé mucho: hay 2.004 noches reservadas. El turoperador ya lo ha mandado todo; la agencia reserva tarde
y a estas alturas suele llevar el 40 %. Divido cada canal entre su parte y me salen 2.543 noches. Con eso pido la comida y pongo los turnos antes de que
empiece el mes. Si alguien anula con tiempo, le devuelvo su dinero. Si anula tarde, me quedo el depósito, pero no es una venta: es una compensación. Y
cada noche hago tres preguntas: ¿están todas las noches?, ¿cuadra la caja?, ¿ha llegado lo de ayer al banco?»
