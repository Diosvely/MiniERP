# ADR 0121 · Nómina de hostelería y contrato fijo discontinuo

- **Fecha:** 2026-12-26
- **Versión:** v1.10.0 (migración `0146_seasonal_payroll.sql`, pruebas `test_fase130` y `frontend/tests/seasonal.test.js`)
- **Estado:** aceptada (diseño de Diosvely, «Hotel III-c»). Criterios laborales y fiscales, pendientes de validar por Diosvely

## Contexto

Un hotel no necesita la misma gente en noviembre que en mayo. Parte de la plantilla tiene un contrato fijo discontinuo: es indefinido, pero solo se trabaja y
se cobra cuando la empresa llama. El programa solo conocía el indefinido y el temporal, y el hotel llevaba al personal de pisos en un asiento global, sin nombres.

## Decisión

1. **El contrato es indefinido y lo que cambia es la actividad.** Cada temporada es un periodo con aviso, inicio y fin (`activity_periods`). Un periodo no se
   borra: se acaba o se anula.
2. **Se llama por antigüedad.** `erp.call_up` propone a los primeros de la bolsa. Se puede llamar a otra persona, y queda escrito que se saltó el orden.
3. **Sin actividad no hay nómina.** El mes que empieza o acaba a medias se paga en proporción a los días de calendario. Quien no está en activo sale en una
   lista con su aviso, no con un recibo a cero.
4. **Dos cuentas de tiempo.** La antigüedad cuenta desde el primer día, con los meses parados incluidos. La indemnización y las vacaciones cuentan solo lo
   trabajado.
5. **El convenio dice de dónde sale.** «Tabla de laboratorio» o «Oficial», y la oficial exige la referencia del boletín. Al copiarlo a otro año vuelve a ser
   de laboratorio. Se amplían las tablas de convenio que ya había, en vez de crear otras iguales (principio del ADR 0088).
6. **La manutención en especie tiene dos casillas:** si tributa y si cotiza. De inicio no tributa y sí cotiza. Con valor 0 no cambia nada.
7. **La ficha de capacidad compara llamar con las horas extra.** En un puesto con fijos discontinuos, la opción B es llamar a gente de la bolsa y no hacer un
   contrato temporal. Contratar, trasladar y reducir la demanda siguen ahí.

## La nómina de enero (datos ficticios)

Nayra Bencomo (ficticia), camarera de pisos, fija discontinua, con los 30 días en activo.

| Qué | Cálculo | Cifra |
|---|---|---|
| Salario base | tabla de laboratorio | 1.450,00 € |
| Pagas extra prorrateadas | 1.450,00 × 2 ÷ 12 | 241,67 € |
| **Total devengado** | | **1.691,67 €** |
| Contingencias comunes | 4,70 % | 79,51 € |
| Desempleo | 1,55 % | 26,22 € |
| Formación profesional | 0,10 % | 1,69 € |
| MEI | 0,15 % | 2,54 € |
| IRPF | 0 % | 0,00 € |
| **Líquido** | 1.691,67 − 109,96 | **1.581,71 €** |
| Seguridad Social de la empresa | 32,15 % | 543,87 € |
| **Coste para la empresa** | 1.691,67 + 543,87 | **2.235,54 €** |

La misma nómina de una compañera indefinida lleva un 9,37 % de IRPF (158,51 €) y deja 1.423,20 € líquidos. La diferencia es que cobra doce meses y no seis: con
seis meses de sueldo al año no se llega al mínimo.

| Otros casos | Cifra |
|---|---|
| Mayo, sin actividad | sin nómina, y aviso |
| Noviembre desde el día 15 (16 de 30 días) | 773,33 + 128,89 = 902,22 € |
| Antigüedad a 31-12-2026, desde el 01-11-2022 | 4 años y 2 meses |
| Días trabajados | 786 en total, 181 en 2026 |
| Meses que cuentan para la indemnización | 26 |

## Noviembre en la ficha de capacidad

Vista el 15-10-2026: 2.520 habitaciones previstas a 2 por hora son 1.260 horas. Hay seis personas a 160 horas, 960. **Faltan 300.**

| Opción | Coste |
|---|---|
| A. 300 horas extra | 5.231,16 € |
| **B. Llamar a dos fijas discontinuas de la bolsa** | **4.466,01 €** |
| Diferencia | 765,15 € |

La opción B usa el 32 % de Seguridad Social que tiene la ficha de capacidad para todas las opciones. La nómina real sale al 32,15 %.

## Cómo entra en el caso

- **El equipo de pisos es un paso aparte, con su botón.** Crea ocho personas, sus temporadas y las doce nóminas de 2026. Lo que ya estaba en el asiento global
  de Habitaciones se descuenta, así que **ninguna cuenta cambia de saldo en ningún día**: Habitaciones sigue en 55.000 € al mes, como en la v0.93.
- **Las camareras con nombre no suman esos 55.000 €.** De noviembre a abril son seis y cuestan 13.413,24 € al mes; de mayo a octubre son dos y cuestan
  4.471,08 €. El resto sigue como importe global: recepción, gobernanta y demás personal del departamento.
- **El modelo 111** pasa a contar a estas personas: el primer trimestre, seis perceptores, 30.450,06 € y 951,06 € retenidos.
- **Un hotel con 2026 ya cerrado no admite el paso.** Hay que añadirlo antes que la RIC, o crear el caso de nuevo.
- **En el caso ya cargado no se puede llamar para noviembre de 2026:** esa nómina está contabilizada. El llamamiento se practica con fechas de 2027.

## Lo que se descartó

- **Tratarlo como un temporal que se repite:** perdería la antigüedad, que es justo lo que protege este contrato.
- **Recibos a cero en los meses sin actividad:** no hay salario ni cotización de la que informar.
- **Escribir importes del convenio sin leerlos en el boletín.** Todo el caso usa la tabla de laboratorio, y la pantalla lo dice.

## Supuestos y límites

Contrastado con las fuentes:

- El contrato, el llamamiento por el orden que marque el convenio y la antigüedad con toda la relación laboral: artículo 16 del
  [Estatuto de los Trabajadores](https://www.boe.es/buscar/act.php?id=BOE-A-2015-11430) (apartados 1, 3 y 6).
- La indemnización cuenta solo los periodos trabajados: sentencias del Tribunal Supremo 730/2020, 442/2025 y la de 23-09-2025.
- El desempleo del fijo discontinuo cotiza como el del indefinido, al 7,05 %: artículo 33 de la Orden PJC/297/2026
  ([BOE-A-2026-7296](https://www.boe.es/buscar/doc.php?id=BOE-A-2026-7296)).
- El recargo por contratos cortos es para los temporales de menos de 30 días: artículo 151 de la Ley General de la Seguridad Social y artículo 28 de esa orden.

Pendiente de validar por Diosvely, de esta versión:

- **La tabla y los pluses del convenio** de hostelería de la provincia de Santa Cruz de Tenerife 2025-2028 (BOP n.º 154, de 22-12-2025). No se ha usado ningún
  importe suyo.
- **El orden del llamamiento.** La ley deja el criterio al convenio (artículo 16.3). Aquí se usa la antigüedad.
- **La cotización del fijo discontinuo:** meses incompletos por días de calendario y grupo 9 para la camarera de pisos.
- **El tipo de accidentes de trabajo:** 1,50 %, el de los hoteles. Falta comprobar si al personal de limpieza le toca otro.
- **El 0 % de IRPF del fijo discontinuo** (AF-153): sale porque con seis meses de sueldo al año no se llega al mínimo. Falta comprobar la retención mínima que
  pueda tocar según el contrato y lo que cobre de otros pagadores, como el desempleo.
- **La manutención en especie:** que no tribute (comedor de empresa, artículo 42 de la Ley del IRPF, con su límite diario) y sí cotice (artículo 147 de la Ley
  General de la Seguridad Social).
- **El 23 % del impuesto de sociedades** del hotel, de la v1.9.0.
- **160 horas al mes por persona** en la ficha de capacidad.

De versiones anteriores siguen pendientes: AF-24, AF-36, AF-39, AF-52, AF-53, H-75, H-76, AF-59, AF-60, AF-69, AF-129, AF-137, AF-138 y de la AF-140 a la AF-151.

Fuera de esta versión: los importes reales del convenio, los pluses, el cálculo de la prestación por desempleo y las nóminas con nombre de otros
departamentos.

## Cómo explicarlo

«Nayra es fija, pero el hotel solo la necesita de noviembre a abril. Eso es un contrato fijo discontinuo: no se le hace un contrato nuevo cada invierno, se la
llama. Y se llama por orden: primero, quien lleva más tiempo. En enero cobra 1.691,67 € brutos y se lleva 1.581,71 €; al hotel le cuesta 2.235,54 €. En mayo no
trabaja y no hay nómina. Lleva cuatro años y dos meses en la empresa, porque los veranos también cuentan, pero si un día hay que indemnizarla se cuentan solo los
meses trabajados. Y en noviembre, cuando faltan 300 horas, el programa compara: con horas extra son 5.231,16 €; llamando a dos personas de la bolsa, 4.466,01 €.
Llamar sale 765,15 € más barato, y además nadie se queda haciendo horas de más.»
