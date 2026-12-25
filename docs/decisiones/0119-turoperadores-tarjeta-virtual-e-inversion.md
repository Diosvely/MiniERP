# ADR 0119 · Turoperadores: cupos y cuenta del cliente; tarjeta virtual, y comisiones con inversión del sujeto pasivo

- **Fecha:** 2026-12-25
- **Versión:** v1.8.0 (migración `0144_hotel_allotments_virtual_card.sql`, pruebas `test_fase128` y `frontend/tests/allotments.test.js`)
- **Estado:** aceptada (diseño de Diosvely, «Hotel III-a»). Criterios contables y fiscales, pendientes de validar por Diosvely

## Contexto

El turoperador llena casi la mitad del hotel, pero de él solo se veían las noches y una factura al mes. Faltaba el contrato que le guarda
habitaciones, cuánto debe y desde cuándo, y qué pasa si paga de menos. La agencia online tenía además una sola forma de cobro, y su comisión
llevaba IGIC canario aunque la agencia es de fuera.

## Decisión

1. **Un contrato de cupo guarda habitaciones cada noche, sin garantía.** El hotel cobra solo las noches vendidas. El contrato no crea asientos.
2. **Lo no vendido se libera a los días pactados** (14 en el caso). Hasta esa fecha no está libre; desde ella, sí. «Reservas en firme» resta lo que
   sigue guardado.
3. **Un cliente no puede tener dos contratos en las mismas fechas:** sus noches se contarían dos veces.
4. **La factura del mes junta las estancias que acaban en él.** Una reserva que cruza el mes se factura cuando termina. La misma función emite las
   facturas periódicas del cliente (ADR 0107), así que sirve también a la asesoría.
5. **La cuenta del cliente es una lectura, no otra contabilidad.** Reutiliza las partidas abiertas y la antigüedad de «Cobros y pagos». Un cobro
   parcial deja la factura abierta por el resto.
6. **Periodo medio de cobro = pendiente ÷ facturado en el mes y los dos anteriores × los días de esos meses.** Los dos importes llevan IGIC.
7. **«Reclamar» solo escribe el texto.** Se revisa y se copia. El programa no envía nada.
8. **Tarjeta virtual: se factura el neto a la agencia.** Ella cobró al cliente y paga al hotel lo que queda tras su comisión. El banco abona el cobro
   menos la suya, que va a la 626. No hay 623. Convive con las reservas que se pagan en el hotel.
9. **La comisión de la agencia de fuera de Canarias lleva `IGIC7_ISP`.** Su factura llega sin impuesto y el hotel apunta la misma cuota en la 477 y en la
   472. El resultado no cambia y el modelo 420 la enseña en las dos columnas.
10. **En las empresas de los usuarios solo se propone.** Al registrar una compra a un proveedor de fuera de Canarias, el formulario rellena el tipo y
    explica por qué. Se puede cambiar, y a un proveedor canario no se le propone nada.

## Las cifras del caso (datos ficticios)

| Qué | Cifra |
|---|---|
| Cupo de julio | 45 × 31 = 1.395 noches; 1.196 vendidas y 199 liberadas; uso del 85,73 % |
| El 15 de junio | 199 guardadas; libres de verdad 3.100 − 2.004 − 199 = 897 |
| Factura de junio | 182.880,00 + 12.801,60 = 195.681,60 €; vence y se cobra el 29-08 |
| Factura de julio | 215.280,00 + 15.069,60 = 230.349,60 €; vence el 29-09 y ese día llegan 200.000,00 € |
| Factura de agosto | 223.200,00 + 15.624,00 = 238.824,00 €; vence el 30-10 |
| Vencido el 30-09 | 30.349,60 €, de 1 a 30 días |
| Saldo tras el cobro del 29-09 | 269.173,60 € |
| Saldo al acabar el 30-09 | 473.137,00 €; sin vencer, 442.787,40 € |
| Periodo medio de cobro al 30-09 | 473.137,00 ÷ 673.137,00 × 92 = 64,7 días |
| Estancia en prepago | 1.066,00 + 74,62 = 1.140,62 €; banco 17,11 €; entran 1.123,51 € |
| Comisión de julio | 10.506,60 €; 735,46 € a la 472 y 735,46 € a la 477 |

**El saldo del diseño al 30-09 era de 269.173,60 €.** Es la cuenta sin la factura de septiembre, de 203.963,40 €, que se emite ese mismo día 30. No se ha
ajustado: el programa da 473.137,00 € y la prueba comprueba las dos lecturas.

**Las doce comisiones de 2026 suman 122.452,20 € y su IGIC con inversión, 8.571,65 €:**

| Mes | IGIC | Mes | IGIC | Mes | IGIC |
|---|---|---|---|---|---|
| Enero | 761,67 | Mayo | 627,35 | Septiembre | 650,29 |
| Febrero | 712,53 | Junio | 624,08 | Octubre | 717,44 |
| Marzo | 769,86 | Julio | 735,46 | Noviembre | 728,91 |
| Abril | 694,51 | Agosto | 761,67 | Diciembre | 787,88 |

Antes ese dinero se pagaba a la agencia y luego se deducía. Ahora se paga a Hacienda con el modelo 420, y la deducción es la misma.

La misma estancia, de las dos formas:

| | Tarjeta virtual | Paga en el hotel |
|---|---|---|
| Ingreso | 1.066,00 | 1.300,00 |
| Comisión de la agencia (623) | 0,00 | −234,00 |
| Comisión del banco (626) | −17,11 | 0,00 |
| Lo que gana el hotel | 1.048,89 | 1.066,00 |
| Entra en el banco | 1.123,51 | 1.157,00 |

## Cómo entra en el caso

- **El contrato de julio** llega también a los hoteles ya cargados, con la migración.
- **El cobro parcial y las comisiones con inversión** solo están en los hoteles creados desde esta versión. En los anteriores habría que rehacer
  asientos ya contabilizados y cuatro liquidaciones: para verlos, hay que crear el caso de nuevo.
- **Los 30.349,60 € que faltan llegan el 15 de octubre,** tras reclamarlos. El año termina sin nada vencido, como antes.
- **La estancia en prepago es un paso aparte,** con su botón. Suma 1.048,89 € al resultado de julio y obliga a liquidar otra vez el IGIC desde el tercer
  trimestre, con 74,62 € más. Sin ese paso, las cifras de las versiones anteriores siguen igual.
- **El presupuesto de 2027 empieza con 2.234,23 € más en el banco:** es el IGIC de las comisiones del cuarto trimestre, que se paga en enero. Al final
  de 2027 el dinero es el mismo.

## Lo que se descartó

- **Reservar el cupo como noches en firme:** inflaría la ocupación con habitaciones que nadie ha comprado.
- **Facturar el cupo entero:** sin garantía no hay venta.
- **Registrar el prepago por el precio del cliente, con la comisión a la 623:** quien contrata y paga al hotel es la agencia, por el neto.
- **Cambiar solo el impuesto de las compras ya registradas:** la decisión es de cada empresa.

## Supuestos y límites

Pendiente de validar por Diosvely:

- La agencia actúa en nombre propio en el prepago, y por eso se le factura el neto. Si solo intermediara, la factura iría al cliente por el precio entero.
- El servicio de la agencia se entiende prestado en Canarias, donde está el hotel, y la agencia no está establecida allí. Artículos 17 y 19 de la Ley
  20/1991, del IGIC: no se ha podido abrir el texto vigente en el BOE al escribir este ADR y hay que comprobar el apartado exacto.
- La inversión se propone pensando en servicios. En la mercancía que pasa por la aduana, el IGIC es el de importación.
- La agencia del caso conserva su NIF ficticio, que empieza por B38, aunque su territorio sea la Península.
- El neto por noche se redondea al céntimo antes de multiplicar por las noches.
- La comisión del banco no lleva IGIC.
- La factura de la estancia en prepago lleva fecha de julio y un número posterior a las de diciembre, porque se añade cuando el año ya está cargado.

Fuera de esta versión: cupos con garantía de pago, descuentos por reserva anticipada y ofertas; la RIC y la reserva para mobiliario (v1.9.0); la nómina de
hostelería (v1.10.0).

## Cómo explicarlo

«Al turoperador le guardo 45 habitaciones cada noche. Si dos semanas antes no las ha vendido, vuelven a ser mías. A fin de mes le facturo las que ha usado
y me paga a los 60 días. En septiembre me pagó de menos: miro su cuenta, veo que faltan 30.349,60 € y desde cuándo, y se lo reclamo. Con la agencia hay
dos formas. O el cliente me paga a mí y la agencia me cobra una comisión, o el cliente paga a la agencia y ella me paga el neto con una tarjeta. Gano casi lo
mismo; cambian el tamaño de la venta y a quién facturo. Y como la agencia es de fuera, su factura viene sin IGIC: lo apunto yo a pagar y a deducir. Suma
cero, pero hay que declararlo.»
