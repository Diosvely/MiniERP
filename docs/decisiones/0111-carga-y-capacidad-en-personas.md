# ADR 0111 · Carga y capacidad en personas

- **Fecha:** 2026-12-24
- **Versión:** v1.0.0 (migración 0139, pruebas fase 123)
- **Estado:** aceptada (diseño v1.0.0 de Diosvely). Todos los criterios (AF-146) están **pendientes de validar por Diosvely**: se han
  escrito de memoria, sin contrastar con la norma vigente.

## Contexto

La v0.99.0 dice a qué ritmo hay que ir para llegar al plan. Faltaba la pregunta siguiente: ¿caben esas horas en la gente que hay? Y
si no caben, ¿qué se hace y cuánto cuesta?

## Decisión

1. **La carga** son las unidades que faltan por las horas de cada una. **La capacidad**, las personas que hay por sus horas al día y
   los días de trabajo que quedan, sin las bajas ni las vacaciones.
2. **Dos lecturas, siempre las dos:** con la norma y con el ritmo real del mes. El programa no elige. Dice lo que cuesta fiarse de
   la que no era.
3. **Una baja cuenta desde el día que se sabe.** El 1 de marzo nadie sabía que faltaría alguien el 15, y las horas cuadraban.
4. **Cada puesto por separado.** Las horas que le sobran a uno no tapan las que le faltan a otro.
5. **Cuatro salidas**, comparadas con no hacer nada: horas extra, un contrato temporal, no hacer nada y un plus.
6. **El plus es salario.** La nómina del mes lo recoge como un concepto más, que cotiza y lleva retención. Es lo único que acaba en
   un asiento. Todo lo demás es gestión.
7. **Del motivo de una ausencia solo se guarda la clase:** baja, vacaciones o permiso. Nunca la enfermedad, que es un dato de salud.
8. **Tipos provisionales.** Los de cotización e IRPF de 2027 no están publicados, y el ADR 0089 dice que no se inventan. El convenio
   de práctica de 2027 dice que se usen los de 2026 hasta entonces, y cada nómina lo avisa. Sin ese dato, no se calcula, como antes.

## Cifras: Salsas Laurisilva, 15-03-2027

Faltan 1.150 cajas de mojo rojo y 520 de verde (1.670) en 11 días. De seis personas hay cinco: 5 × 8 × 11 = **440 horas**.

| | Horas por caja | Hacen falta | Faltan |
|---|---:|---:|---:|
| Con la norma | 0,32 | 534,40 | **94,40** |
| Con el ritmo real (410 h ÷ 1.330 cajas) | 0,3083 | 514,81 | **74,81** |

El 1 de marzo eran 960 y 960.

| Salida | Con la norma | Frente a no hacer nada | Con el ritmo real | Frente a no hacer nada |
|---|---:|---:|---:|---:|
| A. Horas extra | 95 h · 1.881,00 | **+95,50** | 75 h · 1.485,00 | **+143,10** |
| B. Temporal | 1.393,92 + 53,65 + 15 h extra (297,00) = 1.744,57 | **+231,93** | 1.393,92 + 53,65 = 1.447,57 | **+180,53** |
| C. No hacer nada | se pierden 295 cajas: 1.976,50 | | se pierden 243 cajas: 1.628,10 | |

**D. El plus**, del 2 al 12 de marzo: 1.330 cajas en 410 horas son 48,75 por encima de la norma. A 0,50 €, **24,38 €**, o 32,18 € con el
32 % de Seguridad Social.

**Fiarse de la lectura que no es:** hacer 75 horas cuando hacían falta 95 deja 61 cajas sin hacer (408,70 €). Hacer 95 cuando
bastaban 75 cuesta 396,00 € de más.

## Lo que no sale como decía el diseño

Ninguna cifra se ha ajustado.

- **Las horas extra al ritmo real dejan +143,10 €, no +491,50.** El diseño compara las 75 horas del ritmo real con lo que se pierde
  *con la norma* (1.976,50). A ese ritmo se harían 1.427 cajas y no 1.375, así que se pierden 243: 1.628,10 €.
- **Al ritmo real, el temporal sigue ganando.** Aporta 80 horas y faltan 74,81: no hacen falta extras. Cuesta 1.447,57 €, que son
  37,43 € menos que las horas extra. El diseño decía que dejaba de compensar.
- **Para cubrir una baja hay otro contrato: el de sustitución.** No lleva indemnización al terminar (art. 49.1.c ET). Con él, la
  salida B costaría 53,65 € menos. La pantalla lo avisa, y se puede probar con un 0 en «Normas».
- **El plus en la nómina** cotiza a los tipos reales (32,60 % con el 1,95 % de accidentes), no al 32 % redondo del caso.

## Otros casos

**Asesoría Mareta Alta, 15-02-2026.** Un júnior de baja hasta fin de mes. Faltan 139 horas facturables de júnior. Si de cada hora se
pueden facturar 0,75, son 185,33 de trabajo y hay 160: faltan **25,33**. Al ritmo real faltarían 76,60. A los otros puestos les sobran
horas con la norma, pero no hacen el trabajo del júnior.

## El concurso de Salsas Laurisilva (era la v0.98.1)

El paso 57 era el concurso del cliente que más debe, y dejaba 2026 con patrimonio negativo. Ahora es el cliente cuyo saldo se acerca
más a 15.000 €: **Carretillas Ficticias del Sur SL, 7.490,00 €**. 2026 gana 36.805,60 € y el patrimonio es de **96.805,60 €**. El
escenario del cliente grande sigue escrito en el [ADR 0109](0109-errores-estimaciones-hechos-posteriores-vinculadas.md).

## Medidor

Se añade una fila al de la fábrica (el medidor está en el [ADR 0108](0108-presupuesto-general-motores.md)):

| Operación | Antes | Ahora |
|---|---|---|
| Balance de carga y capacidad y coste de las salidas | no | **cubierta** |

## Pendiente de validar por Diosvely

- **Horas extra:** 80 al año (art. 35 ET), sin contar las que se compensan con descanso en cuatro meses; recargo del 125 %; 12 horas
  entre jornadas (art. 34). El programa no propone pasar de 80, pero no impide apuntar horas ya hechas.
- **Temporal:** causa, 6 o 12 meses y 90 días al año (art. 15 ET); 12 días de indemnización por año, prorrateados por días
  naturales; un día de formación.
- **Seguridad Social:** el 32 % es del caso. Con el campo vacío se usan los tipos reales. No se cuenta la cotización adicional de los
  contratos de menos de 30 días.
- **El margen que se pierde** es precio − materiales − energía. No quita la mano de obra, porque el sueldo se paga igual. Si no se
  llega, se queda sin hacer primero lo que va más retrasado: el mojo rojo.
- **La norma de la asesoría**, 0,75 horas facturables por hora, es un supuesto de este ADR. No sale del diseño.
- **La plantilla de 2027:** entran cuatro personas ficticias y la persona temporal de 2026 termina con el año, sin su finiquito en el caso.
- **La nómina de la persona de baja** se calcula entera: el programa aún no tiene la prestación por incapacidad temporal.

## Consecuencias

- En una empresa ya creada, la migración añade la plantilla y las normas. El concurso no se cambia, porque 2026 ya está cerrado: para
  verlo se crea el caso otra vez.
- El reparto por días de las horas de la asesoría dependía del orden en que salían las filas. Ahora es igual en todas las cargas.

## Cómo explicarlo

> «El 15 de marzo me faltan 1.670 cajas y tengo a una persona de baja. No pregunto si vamos bien o mal: pregunto si caben. Me hacen
> falta 534 horas y tengo 440. Las que faltan se pueden pagar como horas extra, con un temporal o con margen perdido, y cada cosa
> tiene un precio. Si me fío del ritmo que llevamos, faltan menos. Decidir cuál de las dos cuentas me creo es mi trabajo, no el del
> programa.»
