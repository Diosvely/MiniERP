# ADR 0132 · Base sólida: la norma manda sobre el código y sobre la prueba

- **Fecha:** 2027-01-01
- **Versión:** v1.21.1 (migración 0156)
- **Estado:** aceptada (alcance aprobado por Diosvely el 2027-01-01). Los textos de los 12 conceptos de la v1.21.0 siguen pendientes de validar por Diosvely

## Contexto

Una auditoría externa del Glosario señaló 36 puntos. Se contrastaron uno a uno con el código, ejecutando los casos, y con el texto oficial. Tres eran serios:

- **Las provisiones a corto plazo usaban la cuenta siguiente a la suya.** Un litigio iba a la 5293, que en el PGC es la del desmantelamiento del inmovilizado. Su exceso iba a la 7953, que no existe. El cuadro de cuentas del propio ERP estaba bien: se contradecía solo.
- **El IGIC citaba una norma derogada.**
- **La reserva legal citaba el apartado equivocado.**

## Decisión

1. **Las cuentas son las del cuadro del PGC** (RD 1514/2007 y RD 1515/2007, cuarta parte; coinciden):

   | | Largo plazo | Corto plazo | Exceso |
   |---|---|---|---|
   | Impuestos | 141 | 5291 | 7951 |
   | Otras responsabilidades | 142 | 5292 | 7952 |
   | Operaciones comerciales | | 4999 | 7954 |

2. **Lo ya contabilizado no se toca.** Una provisión viva de antes conserva su saldo en la cuenta donde está. Si sobra dinero al pagarla, el exceso va a la cuenta correcta. Si la empresa ya tenía una 5292 «para impuestos», esa cuenta se queda como está y las responsabilidades nuevas van a la subcuenta siguiente.
3. **Los tipos del IGIC citan el Decreto Legislativo 1/2025,** arts. 32 a 41. Deroga los arts. 50 a 52 y 54 a 61 de la Ley 4/2012 desde el 21-10-2025. Los tipos del ERP ya eran los vigentes.
4. **El Glosario dice su límite.** Cuando el ERP hace solo una parte de lo que permite la norma (prorrata general, provisiones sin descontar, comisiones siempre repartidas), la ficha lo dice.
5. **Lo que el ERP no puede saber, lo avisa en pantalla.** Si habrá ganancias futuras, si un deudor es público o vinculado, qué dicen los estatutos o qué deducciones tiene la empresa.
6. **Las pruebas parten de la norma.** La fase 138 compara las cuentas del módulo con los nombres del cuadro oficial, no con lo que hace el código.

## Alternativas descartadas

- **Renumerar las provisiones antiguas.** Cambiaría asientos contabilizados sin que nadie lo pida.
- **Dejar de registrar el impuesto diferido si no es probable aprovecharlo.** Es lo que pide la NRV 13.ª, pero cambia una función que también lee Lopi y obligaría a reiniciar su examen. De momento, aviso; el cálculo se revisará en la v1.22.0.
- **Convertir cada ficha en un tratado.** Una definición corta con su límite enseña mejor.

## Consecuencias y límites

- Lopi no cambia: ninguna de sus consultas lee el Glosario, las fuentes ni las provisiones. Su examen sigue valiendo.
- **El ERP mezcla dos planes:** el modelo de balance por defecto es el de PYMES, pero las subvenciones usan los grupos 8 y 9, que solo existen en el plan general. El resultado en la 130 es el mismo; la ficha lo dice.
- Queda sin resolver cuándo una empresa canaria presenta el modelo 347, el 415 o los dos.
- Las líneas del informe USALI están pendientes de cotejar con el manual (ADR 0122).

## Cómo explicarlo

> «Pedí a otra IA que auditara mi ERP y luego comprobé cada hallazgo contra el BOE. El más serio era una cuenta mal numerada en las provisiones. Mi prueba automática pasaba, porque la había escrito con el mismo error que el programa.
>
> Lo arreglé y cambié el método: ahora la prueba toma las cuentas del cuadro oficial. Comprobar que el programa hace lo que hace no basta; hay que comprobar que hace lo que dice la norma.»
