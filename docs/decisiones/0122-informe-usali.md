# ADR 0122 · Informe USALI del hotel

- **Fecha:** 2026-12-26
- **Versión:** v1.11.0 (migración `0147_usali_statement.sql`, pruebas `test_fase131` y `frontend/tests/usali.test.js`)
- **Estado:** aceptada (diseño de Diosvely). La edición de USALI y los nombres exactos de las líneas, pendientes de validar por Diosvely

## Contexto

El hotel ya tenía su «Cuenta por departamentos» (ADR 0104), que llega al GOP. Pero un director de hotel, un banco o un inversor esperan el formato del sector: USALI,
el sistema uniforme de cuentas de la industria hotelera. Con las mismas líneas en todas partes, dos hoteles se pueden comparar. Faltaban ese orden, el EBITDA, el anexo
de cada departamento y ponerlo al lado del presupuesto.

## Decisión

1. **Es otra forma de leer el diario, no otra contabilidad.** `erp.usali_statement` y `erp.usali_schedule` solo leen. No crean asientos ni guardan cifras.
2. **La línea la da el departamento** (`departments.usali_line`). Lo que está por debajo del GOP se clasifica por su cuenta.
3. **La amortización, los intereses y el impuesto sobre beneficios van siempre debajo del EBITDA,** aunque alguien los asigne a un departamento.
4. **El no-show sube a Ingresos varios.** También las anulaciones que se cobran. «Cuenta por departamentos» se queda como estaba, con ellos debajo del GOP, y la
   pantalla explica la diferencia.
5. **La reserva de reposición sale debajo del EBITDA,** con el porcentaje de la v1.9.0. Se calcula y no se contabiliza.
6. **El anexo tiene cuatro bloques:** ingresos, coste de ventas, personal y otros gastos. Su resultado es la línea del resumen.
7. **Una cuenta se puede cambiar de sitio a mano** (`account_usali_overrides`), y volver a su sitio.
8. **El informe se comprueba solo.** EBITDA menos amortizaciones, intereses e impuesto tiene que dar el resultado de la PyG, que se calcula por otro camino.
9. **Los nombres van en español,** con el término en inglés debajo, en pequeño.

## Dos cosas que el diseño no decía

- **Las cuentas 60 y 61 son coste de ventas solo donde se vende algo:** Alimentos y bebidas y Otros departamentos. Los amenities de las habitaciones (602) se
  regalan, no se venden, y van a otros gastos. Con la regla «60x es coste de ventas» el anexo de Habitaciones no daba los 19.048,60 € del propio diseño.
- **El presupuesto no tenía departamentos.** El personal, por ejemplo, era una sola línea de 157.000 € al mes. La tabla `usali_budget_accounts` dice a qué cuentas va
  cada línea y con qué peso. El caso ya la trae rellena; en otro hotel, la pantalla enseña las líneas sin repartir.

## Las cifras del hotel (datos ficticios)

Julio de 2026, con el caso recién cargado:

| Línea | Diseño | Programa | Presupuesto |
|---|---|---|---|
| Ingresos totales | 416.594,71 € | 416.594,71 € | 416.594,71 € |
| Habitaciones | 205.307,15 € | 205.307,15 € | 205.307,15 € |
| Alimentos y bebidas | 10.863,01 € | 10.863,01 € | 18.933,67 € |
| Gastos no distribuidos | −70.988,00 € | −70.988,00 € | −70.988,00 € |
| **GOP** | 145.182,16 € (34,85 %) | **145.182,16 € (34,85 %)** | 153.252,82 € (36,79 %) |
| Alquileres, impuestos del inmueble y seguros | −3.000,00 € | −3.000,00 € | −3.000,00 € |
| **EBITDA** | 142.182,16 € | **142.182,16 €** | 150.252,82 € |
| Reserva de reposición, 4 % | −16.663,79 € | −16.663,79 € | −16.663,79 € |
| **EBITDA después de la reserva** | 125.518,37 € | **125.518,37 €** | 133.589,03 € |
| Resultado, como en la PyG | 94.182,16 € | 94.182,16 € | 102.252,82 € |

Todas las cifras de julio del diseño salen exactas. La diferencia con el presupuesto, 8.070,66 €, está entera en la comida y la bebida: cuestan el 36 % de lo que se
vende y el presupuesto decía el 30 %.

| Año 2026 | Programa | Presupuesto |
|---|---|---|
| Ingresos totales | 4.859.584,70 € | 4.859.332,71 € |
| **GOP** | **1.711.052,87 €** | 1.718.871,54 € |
| **EBITDA** | **1.675.052,87 €** | 1.682.871,54 € |
| **EBITDA después de la reserva** | **1.480.669,47 €** | 1.488.498,22 € |
| Resultado | 1.099.052,87 € | 830.153,65 € |

- El GOP del año en «Cuenta por departamentos» es de 1.710.800,87 €. La diferencia son 252,00 €, justo el no-show.
- El resultado del presupuesto es menor porque ya resta el impuesto de diciembre (276.717,89 €). El real no lo lleva hasta que se cierra el año.

**Si se añaden los otros pasos del caso, julio cambia.** Con las anulaciones, el cierre del día y el prepago, el GOP de julio es de 146.898,05 € (35,12 %) y el EBITDA, de
143.848,05 €. Son 672,00 € de anulaciones cobradas y 1.066,00 € de una estancia de prepago, menos 22,11 € de comisiones del banco. Debajo del GOP hay además 50,00 €
que faltaron en la caja. Al dotar la RIC aparece el impuesto, 168.859,55 €. En todos los casos cuadra con la PyG al céntimo.

## Los indicadores

La ocupación, el ADR, el RevPAR, el CPOR y el coste de comida son los de la «Ficha del sector». Dos no siempre coinciden:

- **GOPPAR y TRevPAR** suben un poco en los meses con no-show o anulaciones cobradas, porque aquí esos ingresos cuentan.
- **El personal sobre ingresos** incluye las comidas de personal (649): 39,47 % en julio. La ficha solo cuenta sueldos y Seguridad Social: 37,69 %.

## La edición de USALI

El manual es de pago y **no se ha leído**. Lo que sigue sale de fuentes secundarias:

- La 12.ª edición se aplica desde el 1 de enero de 2026 ([Hospitality Net](https://www.hospitalitynet.org/news/4125006/spotlight-on-the-usali-12th-revised-edition),
  [Withum](https://www.withum.com/resources/usali-12th-edition-aligning-hotel-accounting-with-modern-hospitality/)).
- Cambia «Utilities» por «Energy, Water, and Waste», con los residuos dentro. Aquí se mantiene el nombre del diseño, «Utilities», y la pantalla lo avisa.
- Añade una parte para hoteles de todo incluido, y pasa el minibar a Otros departamentos.

Pendiente de validar por Diosvely, con el manual oficial:

- **Los nombres exactos** de las líneas y de los bloques, y cuál de las dos ediciones se quiere seguir.
- **El modelo de todo incluido.** El hotel reparte el paquete por precio suelto (v0.93) y no usa el modelo específico.
- **El no-show y las anulaciones** como ingresos varios. Las fuentes leídas no lo dicen.
- **La reserva de reposición y el EBITDA:** si van en el resumen principal o en el del propietario.
- **Las comidas de personal** como gasto de personal, y **los amenities y las comisiones de agencias** como otros gastos de Habitaciones.
- **El resultado excepcional (67 y 77)** entre los gastos no operativos.

Una sola familia de compras, «Cocina y bar»: por eso comida y bebida salen en una línea. No se han repartido con un porcentaje inventado.

## Lo que se descartó

- **Cambiar «Cuenta por departamentos» para que diera el mismo GOP:** cambiaría cifras ya explicadas. Quedan las dos, con la diferencia a la vista.
- **Guardar una tabla con el informe:** se quedaría vieja con el siguiente asiento.
- **Un presupuesto nuevo solo para USALI:** habría dos presupuestos del mismo año.

Fuera de esta versión: el informe para otras empresas (una tienda online, una constructora). El motor lee líneas y bloques, así que se podría ampliar.

## Cómo explicarlo

«Todos los hoteles del mundo ganan dinero de una forma parecida, así que el sector se puso de acuerdo en contarlo igual. Primero, lo que deja cada departamento: en
julio, las habitaciones dejan 205.307,15 € y el restaurante, 10.863,01 €. Después se restan los gastos que son de todos: administración, comercial, mantenimiento y
energía. Lo que queda es el GOP, 145.182,16 €, y mide si el hotel se lleva bien. Al quitar los seguros y los impuestos del edificio sale el EBITDA. Y del EBITDA
conviene guardar un 4 % para renovar las habitaciones, porque los colchones no duran siempre. El presupuesto esperaba 8.070,66 € más, y el anexo dice dónde están: en
la cocina, que gastó el 36 % de lo que vendió y no el 30 %. Es la misma contabilidad de siempre. Lo sé porque, si a ese EBITDA le quito la amortización y los intereses,
sale el resultado de la PyG, al céntimo.»
