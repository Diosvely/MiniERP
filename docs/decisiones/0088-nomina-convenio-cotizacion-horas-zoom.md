# ADR 0088 · Nómina I: convenio, cotización completa, horas por centro y zoom en gastos de personal

- **Fecha:** 2026-12-13
- **Versión:** v0.77.0 (migración 0116, pruebas fase 100)
- **Estado:** aceptada (diseño v0.77.0 de 13-12-2026). Primera de la serie de nómina a fondo: 0.78 el IRPF con el
  procedimiento de Hacienda; 0.79 la liquidación, el finiquito y la indemnización. Amplía el ADR 0036 (nóminas, 0049).

## Contexto

La nómina de la 0049 parte de un «salario mensual» escrito a mano y cotiza todo sobre una sola base. Sirve para
aprender el asiento, pero no enseña **cómo se calcula una nómina en España**: el convenio, la antigüedad, los pluses,
la prorrata de las pagas, las horas extra y cada cuota con su base. La visión de Diosvely pide además dos cosas:

- **zoom:** desde los gastos de personal de la PyG hasta el trabajador, el concepto y las horas, cuadrando en cada nivel;
- **pronóstico:** los tipos y el convenio guardados por año, para calcular la nómina de un mes antes de que llegue.

## Decisión

1. **Se amplía lo que hay, no se duplica.** `ss_rates`, `ss_limits`, `employees`, `payroll_runs` y `payslips` siguen
   siendo las tablas de la nómina. Un empleado **sin grupo del convenio** se calcula exactamente como en la 0049 (las
   fases 44 y 45 no cambian ninguna cifra).
2. **Convenio de práctica (ficticio), por empresa y año** (`labor_agreements`, `agreement_groups`,
   `agreement_bonuses`): grupos profesionales con su grupo de cotización y su salario base, antigüedad por trienios,
   pluses (con el dato de si cotizan), número de pagas extra y si se prorratean, y precio de la hora extra. El empleado
   guarda el **código** de su grupo, así que vale para todos los años; cada nómina usa el convenio **de su año**. Sin
   convenio del año, no se calcula. `erp.copy_agreement` prepara el año siguiente. Con nóminas contabilizadas en un
   año, su convenio no se cambia.
3. **Bases** (art. 147 LGSS y Orden PJC/297/2026):
   - **contingencias comunes** = salario base + antigüedad + pluses que cotizan + prorrata de las pagas extra; si queda
     por debajo de la **base mínima de su grupo** (`ss_group_bases`), sube a la mínima y la nómina avisa; por encima
     del tope, se aplica el tope y la **cotización de solidaridad** (ya existía) sobre lo que sobra;
   - **contingencias profesionales** (también desempleo, FOGASA y formación profesional) = comunes + horas extra.
4. **Cuotas**, cada una calculada y **redondeada por separado**: contingencias comunes y **MEI sobre la base de
   comunes**; desempleo, FOGASA, formación y AT/EP sobre la de profesionales; las **horas extra** cotizan además aparte
   (no estructurales 23,60 % + 4,70 %; fuerza mayor 12 % + 2 %, como opción en las horas). El desempleo de un contrato
   temporal es el 6,70 % + 1,60 %.
5. **IRPF:** hasta la v0.78, el % puesto a mano en la ficha (10 % provisional en el caso).
6. **Horas por empleado, mes y centro de coste** (`payroll_hours`). Las horas extra de la nómina salen de aquí. El
   **coste del trabajador** (bruto + Seguridad Social de la empresa) se reparte entre centros **en proporción a sus
   horas** (`erp.payroll_center_split`); el último centro de cada persona absorbe el céntimo, así que la suma por centro
   da siempre la 640 + 642 del mes. Sin horas, su coste sale «sin centro» y el total sigue cuadrando.
7. **Un concepto por línea** (`payslip_lines`): devengos, paga devengada, bases, cuotas del trabajador, IRPF y
   aportación de la empresa. Es lo que permite el recibo explicado y el zoom.
8. **Zoom** (`erp.personnel_drilldown(empresa, desde, hasta)`): partida 6 de la PyG → cuentas 640 / 642 → asientos →
   nóminas → conceptos → horas por centro. Cada nivel trae su **diferencia con el de arriba** (0 = cuadra) y la web
   avisa si no es 0. La partida 6 se toma con el mismo cálculo que la PyG (`erp.fs_amounts`), así que lo que se ve en
   la PyG y en el zoom es la misma cifra. Los asientos hechos a mano (el primer trimestre del caso) cuadran con las
   cuentas, pero no tienen nóminas detrás y el zoom se para ahí.
9. **El asiento no cambia** (ADR 0036): 640 (bruto) y 642 (Seguridad Social de la empresa) contra 476 (las dos
   cuotas), 4751 (IRPF) y 465 (neto).
10. **Web:** «Convenio», «Horas por centro», «La nómina, explicada» (recibo con el formato del recibo de salario y una
    barra del coste al neto) y «Zoom en gastos de personal» (también desde la partida 6 de la PyG), en Gestión ›
    Personas. Diosvely pidió una experiencia lo más sencilla y gráfica posible: barras clicables, migas de pan, un
    número grande por nivel y el cuadre en verde.

### Criterios de Control (AF-83)
- **Solo empleados ficticios**, sin DNI ni IBAN.
- **Pagas extra:** se devengan cada mes (art. 31 ET). Si **no** se prorratean, cada mes se reconoce su parte en la 640
  contra la 465 y en el mes de paga se cobra lo devengado (ya era así en la 0049 y se mantiene con convenio).
- **Tipos:** los de la orden oficial de cada año. Los de 2027 **no se suponen**: sin tipos del año, no se calcula.
- **Horas por centro:** son para costes. Se pueden relacionar con el **registro de jornada** (art. 34.9 ET) solo para
  explicarlo: el ERP no sirve para cumplir esa obligación.

### Pendiente de validar por Diosvely
- El **3,00 % de AT/EP** de fábrica (tarifa de primas, actividad de condimentos y salsas). Oficina, 1,00 %.
- Las **bases mínimas por grupo de 2026**: 1.989,30 (grupo 1), 1.649,70 (2), 1.435,20 (3) y 1.424,40 (4 a 11; en 8 a
  11, 47,48 €/día × 30). Tomadas de una tabla de bases y tipos de 2026 publicada por una mutua, a contrastar con la Orden
  PJC/297/2026. Las bases del caso están lejos de los límites: ninguna cifra depende de ellas.

## Consecuencias

- Abril de 2026 del caso «Salsas Laurisilva» tiene seis nóminas contabilizadas, con convenio y horas; marzo no se toca
  (las fases 95 a 99 no cambian). Las empresas del caso creadas antes de la 0116 no reciben abril (hace falta el admin
  para cargarlo): para verlo, se crea la empresa del caso otra vez.
- Las horas de abril quedan listas para el pronóstico, pero abril **no** se calcula en el módulo de costes.
- La fase 44 cuenta 11 tipos de 2026 en lugar de 9 (los dos de horas extra); sus cifras no cambian.
- Quedan para más adelante: IRPF calculado (0.78), finiquito (0.79), incapacidad temporal, atrasos, jornada parcial y
  simulaciones.

## Cómo explicarlo

**Una nómina, paso a paso (Marta, oficial 1.ª de fábrica, abril de 2026):**
- **Lo que gana (devengos):** salario base 1.400 + plus de transporte 60 + la parte de las dos pagas extra que le toca
  cada mes, 233,33 (1.400 × 2 / 12) + 6 horas extra a 15 € = 90. **Bruto: 1.783,33 €.**
- **Sobre qué cotiza (bases):** contingencias comunes 1.693,33 (todo menos las horas extra) y profesionales 1.783,33
  (con ellas).
- **Lo que paga ella:** 115,78 € de Seguridad Social (comunes 79,59 · desempleo 27,64 · formación 1,78 · MEI 2,54 ·
  horas extra 4,23) y 178,33 € de IRPF. **Neto: 1.489,22 €.**
- **Lo que paga la empresa además:** 599,42 € de Seguridad Social (comunes 399,63 · desempleo 98,08 · FOGASA 3,57 ·
  formación 10,70 · MEI 12,70 · accidentes 53,50 · horas extra 21,24). **Le cuesta 2.382,75 €.**

**Cuánto cuesta un trabajador:** de cada 100 € que paga la empresa por Marta, ella se lleva 62,50; 7,48 van a Hacienda
(IRPF) y 30,02 a la Seguridad Social (4,86 de su parte y 25,16 de la de la empresa).

**Por qué Sara cuesta más que Luis con el mismo sueldo:** su contrato es temporal y el desempleo sube al 6,70 % (empresa)
y al 1,60 % (ella): 18,92 € más al mes.

**De la PyG al trabajador:** los gastos de personal de abril son 14.102,65 €. Un clic: 640 (10.565,00) y 642
(3.537,65). Otro: el asiento de la nómina del 30-04. Otro: las seis nóminas (Marta 2.382,75). Otro: sus conceptos
(las horas extra, 90 €). Otro: sus horas, 160 + 6 en Molienda y mezcla. Y toda la plantilla por centro: 01 3.170,29 ·
02 3.445,82 · 03 1.732,44 · 04 577,48 · 05 2.824,47 · 90 2.352,15 = 14.102,65. En cada nivel, «diferencia 0».

**La mezcla de ventas se lee en conjunto (AF-81, ADR 0087):** en marzo el rojo sale +1.036,54 € porque se vendieron
más cajas de las que le tocaban, pero vender rojo en lugar de picón resta margen. Lo que cuenta es el total, −195,26 €.
