# ADR 0140 · La retención se declara cuando nace, y el 347 suma por persona

- **Fecha:** 2027-01-02
- **Versión:** v1.21.9 (migración 0164)
- **Estado:** aceptada. Diosvely aprobó los cuatro cambios el 2027-01-02

## Contexto

La auditoría externa 06 revisó las retenciones, el 347 y el 415. Lo que se reprodujo:

| Caso | Qué pasaba |
|---|---|
| Profesional facturado en marzo y pagado en abril | Sus 150 € salían en el primer trimestre |
| Persona que alquila, igual | Sus 190 € salían en el primer trimestre |
| Nómina de marzo pagada en abril | Salía en el primer trimestre |
| Cuenta del 115 con otro nombre | Lopi decía modelo 111 |
| Servicio de 4.000 € a una empresa de fuera de la UE | No salía en el 347 |

Al contrastarla aparecieron dos errores más:

- **Lopi daba por vencida la retención de una factura sin pagar.**
- **El 347 sumaba por ficha.** La misma empresa como proveedor y como acreedor podía pasar del límite sin salir.

## Decisión

1. **La retención de una persona nace al pagarle** (Reglamento del IRPF, art. 78.1), en proporción a lo pagado. El último pago se lleva el resto, así que no se pierde un céntimo. La nómina, igual.
2. **La de una sociedad que alquila nace cuando la renta es exigible, o al pagarla si es antes** (Reglamento del Impuesto sobre Sociedades, art. 65.1). Se toma la fecha de la factura.
3. **La 4751 y los asientos no cambian.** La cuenta recoge lo retenido, y la pantalla separa lo que toca declarar de lo que espera al pago.
4. **Un pagaré es un pago cuando se atiende** (Código Civil, art. 1170). Un pago anulado no cuenta.
5. **Una sola función, `withholding_events`, dice cuándo nace cada retención.** La usan el resumen trimestral, el anual, Lopi y la tesorería.
6. **El 347 agrupa por NIF** (Reglamento 1065/2007, art. 33.1). Incluye los servicios de fuera, y deja fuera la mercancía que va o viene de otro territorio (art. 33.2, letras g y h).
7. **Las fichas sin NIF van aparte.** Pueden reunir a varios clientes, y entonces no son una persona.
8. **Una retención metida con un asiento se avisa y no se declara.** El ERP no sabe a quién se retuvo.

## Alternativas descartadas

- **Abonar la 4751 al pagar.** Obligaría a cambiar todos los asientos, y al profesional ya se le debe el neto desde la factura.
- **Pedir una fecha de exigibilidad en cada alquiler.** Para una sociedad vale la fecha de la factura.
- **Dejar los 90 € del Taller.** Era una cifra calculada con el mismo supuesto equivocado.
- **Preparar el 415 con los datos del 347.** Tiene sus propias exclusiones. Merece su versión.

## Consecuencias y límites

- Un trimestre ya presentado puede salir distinto. Hay una consulta de solo lectura para encontrar los documentos que cambian.
- Si la ficha de quien alquila no dice si es persona o sociedad, se trata como sociedad y se avisa.
- Solo hay retenciones por trimestres. Las empresas de más de 6.010.121,04 € de volumen de operaciones declaran cada mes.
- El resumen anual no lleva las claves del 190, el NIF de los empleados ni los datos de los locales.
- Los plazos del cuarto trimestre en la previsión de tesorería siguen pendientes de revisar.
- Un 347 que no muestra a nadie no demuestra que no haya que presentarlo.

## Cómo explicarlo

> «Una abogada te factura 1.000 € en marzo. Le retienes 150 y se los debes a Hacienda, pero no desde marzo: desde el día en que le pagas a ella. Si le pagas en abril, van en el modelo de julio.
>
> El programa miraba la fecha de la factura. Y el asistente, al ver los 150 € en la cuenta, decía que se había pasado el plazo. La contabilidad estaba bien. Lo que estaba mal era la pregunta: no es “cuánto he retenido”, sino “cuánto toca declarar hoy”.
>
> Una de nuestras pruebas, calculada a mano, decía lo mismo que el programa. Las dos se equivocaban por la misma razón.»
