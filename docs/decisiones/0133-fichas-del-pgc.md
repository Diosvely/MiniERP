# ADR 0133 · Las fichas del PGC dicen lo que dice la norma, antes de examinar a Lopi

- **Fecha:** 2027-01-01
- **Versión:** v1.21.2 (migración 0157)
- **Estado:** aceptada. Diosvely decidió el 2027-01-01 tener primero las bases bien y examinar a Lopi después, desde cero. Las 72 fichas siguen pendientes de que las valide

## Contexto

Una segunda auditoría externa revisó las 70 fichas del plan contable, que es lo que Lopi lee cuando le preguntan por una cuenta. Señaló 12 puntos. Contrastados con el texto oficial, 8 estaban confirmados y 4 eran ciertos en parte. También planteó un riesgo en la migración 0156, y al probarlo resultó real.

## Decisión

1. **Las fichas corregidas siguen la norma:**

   | Cuentas | Antes | Ahora | Norma |
   |---|---|---|---|
   | 430, 438, 407, 477 | El IGIC nace con la factura | Nace con la entrega o el servicio, o al cobrar un anticipo | Ley 20/1991, art. 18 |
   | 400, 410, 173, 523 | La 400 es solo para existencias | También los servicios del proceso productivo | PGC, quinta parte |
   | 600, 601, 62x, 700, 705 | Al recibir o emitir la factura | Al recibir la compra o al entregar la venta | PGC, quinta parte y norma 14.ª |
   | 4751 | Va siempre al Haber | Su saldo es acreedor hasta que se ingresa | PGC, quinta parte |
   | 626 | Las comisiones bancarias están exentas | Muchas lo están; la gestión de cobro, no | Decreto Legislativo 1/2025, art. 18 |
   | 6300, 4752 | Sin deducciones | Restan; los pagos a cuenta, no | PGC, norma 13.ª |
   | 624 | Depende de quién factura | Depende de para qué es el transporte | PGC, norma 10.ª |
   | 520, 523 | Menos de un año | Un año o menos | PGC, quinta parte |
   | 681 | Desde que entra en funcionamiento | Desde que está en condiciones de funcionar | Resolución del ICAC de 1-3-2013, 3.6 |
   | 112 | Sin la excepción de la SL | Al menos el 20 % del beneficio con menos de 3.000 € de capital | LSC, art. 4.1 |
   | 211, 4700, 4750 y los ejemplos de la 606 y la 436 | Incompletos | Completos | PGC |

2. **La 4109 y la 4309 tienen ficha propia.** Usaban la de la 410 y la 430, que dicen lo contrario: en ellas aún no hay factura.
3. **La respuesta dice de qué ficha sale.** Si la 4304 usa la de la 430, la fuente lo cuenta.
4. **Una provisión solo reutiliza cuentas de su mismo tipo.** Se mira el nombre oficial o las provisiones que ya la usan, no solo el número. Si está ocupada, se crea la siguiente.
5. **El examen de Lopi empieza de cero.** El guion guarda las respuestas con otro nombre (`erp-lopi-bateria-4`), así que las de antes no se mezclan.

## Alternativas descartadas

- **Acabar antes el examen con las fichas antiguas.** Sería examinar textos que ya se sabe que están mal.
- **Impedir la provisión cuando la cuenta está ocupada.** Obligaría al usuario a arreglar el plan de cuentas para seguir. Crear la siguiente no toca nada suyo.

## Consecuencias y límites

- **El ERP liquida el IVA y el IGIC por la fecha contable de la factura, no por la de la operación.** Un servicio terminado el 30 de junio y facturado el 3 de julio sale en el tercer trimestre, y es del segundo. Las fichas 477 y 4309 lo avisan. Cambiarlo necesita su propio diseño.
- Una cuenta de provisiones creada a mano con otro nombre y sin ninguna provisión no se reutiliza: se crea otra al lado.
- Lo ya contabilizado no se toca.
- Las instrucciones y las herramientas de Lopi no cambian, solo lo que lee.

## Cómo explicarlo

> «El asistente contestaba leyendo unas fichas que escribí yo. Otra IA las auditó, y comprobé cada punto en el BOE: una decía que el impuesto nace con la factura, y la ley dice que nace con la entrega.
>
> Un examen con esas fichas habría dado buena nota a un asistente que repite bien un error. Por eso paré el examen, corregí la fuente y empecé de cero.»
