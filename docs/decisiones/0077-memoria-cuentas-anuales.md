# ADR 0077 · La memoria de las cuentas anuales (modelo PYMES)

- **Fecha:** 2026-12-05
- **Versión:** v0.65.1
- **Estado:** aceptada (Diosvely, 05-12-2026: diseño v0.65.0, decisión H5). Cierra el tema 4 de la ruta del temario
  (temas 13 y 14) con el ADR 0076.

## Contexto

Las cuentas anuales son el Balance, la cuenta de resultados, el estado de cambios en el patrimonio neto y la memoria.
El ERP tenía las tres primeras; la memoria, que explica las cifras, faltaba. Buena parte de ella sale de la
contabilidad; otra parte solo la sabe la empresa.

## Decisión

1. **Una pantalla «Memoria»** en Informes › Estados financieros, por ejercicio, con 14 notas en el orden del modelo
   PYMES: actividad, bases de presentación, aplicación de resultados, normas de registro y valoración, inmovilizado,
   activos financieros, pasivos financieros, fondos propios, situación fiscal, ingresos y gastos, subvenciones,
   operaciones con partes vinculadas, otra información y periodo medio de pago a proveedores. *Pendiente de validar por
   Diosvely: la lista exacta de notas del modelo PYMES del RD 1515/2007.*
2. **Lo que el ERP rellena solo** (`erp.memory_data`): el resultado y su aplicación (la distribución que aprueba la
   junta al año siguiente, si ya está hecha), los movimientos del inmovilizado y de su amortización (saldo inicial de la
   apertura, entradas, salidas y saldo final), activos y pasivos financieros (a largo y a corto), fondos propios,
   situación fiscal, consumos y gastos de personal, subvenciones, la plantilla media (días de alta de los empleados
   ficticios / días del ejercicio) y el **periodo medio de pago a proveedores**: la media de los días de las facturas
   pagadas en el año y de las pendientes al cierre, ponderada por su importe. Es el criterio del ERP (v0.88.0, AF-64): la fórmula oficial cuenta
   los días desde la recepción de la mercancía o el servicio, y en PYMES la Resolución del ICAC usa otra; el ERP usa la
   fecha de la factura y lo dice al pie de la nota.
3. **Lo que escribe el alumno** (`erp.memory_notes` y `erp.save_memory_note`): un texto por nota y ejercicio, con una
   pista de lo que suele llevar. Vacío, se borra. Solo quien puede escribir en la empresa.
4. **Se imprime o se guarda en PDF** desde el navegador: la hoja impresa quita menús y botones.
5. En la cinta, «Cambios en el patrimonio neto» se abrevia como «Patrimonio neto» para que quepan las cinco pantallas.

## Consecuencias

- El borrado de una empresa también borra sus notas (fase 66).
- La memoria normal y la abreviada tienen más notas; si algún día se piden, la tabla de notas admite más claves.

## Cómo explicarlo

- **La memoria cuenta lo que los números no dicen:** cómo se ha valorado cada cosa, qué deudas vencen, cuánta gente
  trabaja en la empresa o cuánto tarda en pagar a sus proveedores.
- **La mitad la escribe la contabilidad sola:** cada movimiento del inmovilizado o de los fondos propios ya está en el
  diario; la memoria lo ordena.
- **La otra mitad solo la sabe la empresa:** a qué se dedica, qué criterios sigue y qué ha pasado después del cierre.

## Actualización v0.88.0 (ADR 0099, 20-12-2026)

- **AF-64 · periodo medio de pago: criterio del ERP.** Se mantiene la media ponderada de los días de las facturas
  pagadas y pendientes, como criterio propio, y se dice al pie de la memoria que en el modelo PYMES la Resolución del
  ICAC usa otra fórmula. Explicar la diferencia enseña más que cambiar la cifra.
