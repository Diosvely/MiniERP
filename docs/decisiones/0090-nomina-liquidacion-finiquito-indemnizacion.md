# ADR 0090 · Nómina III: liquidación, finiquito e indemnización

- **Fecha:** 2026-12-13
- **Versión:** v0.79.0 (migración 0118, pruebas fase 102)
- **Estado:** aceptada (diseño v0.79.0 de 13-12-2026). Tercera y última de la serie de nómina a fondo (ADR 0088 y
  0089). Amplía el ADR 0036 (nóminas). **Actualizada en la v0.80.0** (migración 0119, ADR 0091) con las correcciones
  de Control AF-94, AF-95 y AF-97: las cifras de Luis no cambian.

## Contexto

Hasta la v0.78 un empleado solo podía cobrar nóminas de mes. Cuando alguien se va de la empresa hay que hacer su
**liquidación**: el salario de los días del último mes, las pagas extra que falten, las vacaciones no disfrutadas y,
según la causa, una **indemnización**. El documento que lo recoge y firma el trabajador es el **recibo de saldo y
finiquito**. Es de lo que más se pregunta (¿qué es el finiquito y qué la indemnización?, ¿cuánto me toca si me voy?) y
el ERP no lo enseñaba.

## Decisión

1. **Una baja es una liquidación con su asiento** (`erp.terminations`): empleado, fecha de cese, causa, días de
   vacaciones disfrutados y, en despido improcedente, si la empresa lo reconoce y la cantidad pactada. Solo una baja
   contabilizada por empleado. Al contabilizarla, el empleado queda **de baja** (`end_date`) y deja de entrar en las
   nóminas de los meses siguientes.
2. **Cinco causas** con su indemnización legal: baja voluntaria (0), despido disciplinario procedente (0), fin de
   contrato temporal (12 días por año, art. 49.1.c ET), despido objetivo (20 días por año, tope 12 mensualidades,
   art. 53 ET) y despido improcedente (33 días por año, tope 24 mensualidades, art. 56 ET; con la regla de 45 días
   para el tiempo anterior al 12-02-2012, DT 11.ª ET). **v0.80.0 · AF-95:** con antigüedad anterior al 12-02-2012,
   el tope es de **720 días de salario** (no 24 mensualidades), salvo que el tramo anterior dé más días: entonces
   manda ese tramo, con un máximo de 42 mensualidades (DT 11.ª ET). Desde el 12-02-2012, 24 mensualidades.
   **v0.80.0 · AF-96:** la cantidad pactada solo existe en el despido improcedente y en el objetivo; con otra causa
   se ignora.
3. **El cálculo** (`erp.termination_calc`, todo en SQL, cada paso visible en la web):
   - **salario del mes** hasta el día del cese (días / 30);
   - **pagas pendientes** si no están prorrateadas (lo devengado y no cobrado);
   - **vacaciones**: 30 días al año × días trabajados del año / 365 − los disfrutados, al salario de un día
     (salario base + antigüedad / 30);
   - **salario regulador** = salario anual con pagas y pluses salariales fijos (sin los extrasalariales ni las horas
     extra) / 365, y **antigüedad** en años con los meses incompletos como completos;
   - **indemnización** = salario de un día × días por año × años, con su tope;
   - **Seguridad Social**: el mes cotiza como siempre; las vacaciones no disfrutadas cotizan en una **liquidación
     complementaria** (art. 147.1 LGSS) con los mismos tipos. La indemnización legal **no cotiza**;
   - **IRPF**: se recalcula la cuota del año con la fecha de cese (§4): al cesar, el año se cierra en la fecha de baja,
     sin prever los meses que faltan (art. 87.2.3.º y 87.3 RIRPF). La indemnización legal está **exenta** hasta
     180.000 € (art. 7.e LIRPF); lo que la pase tributa con la **reducción del 30 %** si la antigüedad pasa de dos
     años (art. 18.2 LIRPF). **v0.80.0 · AF-94:** en el **despido objetivo**, la exención llega hasta lo que
     correspondería por **improcedente** (33 días, con sus topes y el máximo de 180.000 €), no solo hasta los 20 días:
     un objetivo pactado por encima de la legal puede quedar exento en todo o en parte. La cotización no cambia: solo
     se excluye la legal de 20 días.
4. **El asiento** (`erp.post_termination`): 640 (salario, pagas y vacaciones), **641 Indemnizaciones**, 642 (cuota de
   la empresa con la complementaria) a 476, 4751 y 465. Se guarda como una nómina de tipo «finiquito»: así el pago,
   el modelo 111, el control de la 465 y la 476 y el zoom de gastos de personal lo ven sin cambiar nada más.
5. **Deshacer** una baja usa la anulación de nóminas: contrapartida, el empleado vuelve a estar de alta. No se puede si
   ya hay una nómina de mes posterior.
6. **El zoom de gastos de personal** baja también a la **641**: la barra de la indemnización, su línea en el recibo y
   el enlace a «Baja y finiquito».
7. **La web («Baja y finiquito», área Personal)**: la causa en tarjetas con su explicación, el cálculo paso a paso
   (finiquito e indemnización por separado), el asiento y un diálogo antes de contabilizar; el **recibo de saldo y
   finiquito** en A4, normal y explicado, con el aviso del **art. 49.2 ET** (puede firmarlo con un representante); y
   el **comparador de causas**, que calcula cuatro (el despido disciplinario procedente da lo mismo que la baja
   voluntaria) sin contabilizar nada.
8. **Fuera** (§6 del diseño): despido colectivo, ERTE, salarios de tramitación, readmisión, afiliación a la Seguridad
   Social, certificado de empresa e incapacidad temporal. Y (v0.80.0, AF-97): el salario regulador no suma los
   variables ni las horas extra habituales, y la liquidación complementaria no aplica la base máxima de cotización.

### Control (AF-89 y AF-90)
- **AF-89:** el tipo mínimo del 2 % (contrato de menos de un año) o el 15 % (relación especial) se aplica también al
  regularizar (art. 86.2 RIRPF). Prueba en la fase 101.
- **AF-90:** con más de dos descendientes la base de la retención baja 600 € (art. 83.3 RIRPF), con prueba en la fase
  101; ADR 0089 con lo que no se modela y sin «pendiente» en los mínimos; ADR 0088 con la tarifa AT/EP que cita la
  DA 61.ª de la LGSS (RDL 3/2026).
- **AF-91** no se toca: lo decide Diosvely.

### Regularización del IRPF al cese (confirmada por Control, AF-97)
- Al cesar, el año se cierra en la fecha de baja (art. 87.2.3.º y 87.3 RIRPF): se suman lo cobrado y lo que se cobra
  en la liquidación, sin prever los meses que faltan, y se calcula la cuota del año. Si no pasa del límite excluyente,
  la cuota es 0 y el IRPF del finiquito es 0. Lo ya retenido en enero a abril **no se devuelve** en la nómina: se
  recupera en la declaración de la renta. Si la cuota sale positiva, el tipo nuevo es (cuota − retenido) / lo que se
  cobra ahora, con los mínimos del AF-89.

### Pendiente de validar por Diosvely
- **Plus de transporte extrasalarial:** el diseño lo deja fuera del salario regulador (por eso sale 18.200 €). En el
  caso pasa de salarial a extrasalarial; sigue cotizando y tributando, y la nómina de abril no cambia.
- **Antigüedad de Luis:** alta el 01-03-2024 (antes 07-01-2025), como pide el diseño. Sin trienios en ningún caso:
  abril no cambia.
- **Baja a mitad de mes:** el salario del mes se prorratea por días / 30 y la Seguridad Social del mes, igual.
- **Exceso de indemnización:** la parte que pasa de la legal cotiza en la complementaria. Para el tipo de IRPF se usa
  la reducción del 30 %; la retención se aplica sobre todo el importe sujeto.
- **Vacaciones:** máximo 30 días al año, por días del año / 365; si se disfrutaron más de las devengadas, el exceso no
  se descuenta (se queda en 0).
- **Pacto por debajo de la legal** en despido improcedente reconocido: se rechaza (la legal es un mínimo).
- **Fin de contrato temporal** en un contrato indefinido: solo como simulación en el comparador; no se contabiliza.
- **El pago** del finiquito usa el pago de nóminas: la descripción del asiento de banco dice «nómina».

## Consecuencias

- El caso «Salsas Laurisilva» añade la liquidación de Luis en mayo; las cifras de las fases 95 a 101 no cambian.
  Se tocan solo recuentos: la fase 97 tiene un paso más del caso (24), la fase 100 cuenta las nóminas de mes, y el
  modelo 111 del 2.º trimestre de la fase 101 suma ahora la base del finiquito de Luis (10.565,00 + 2.114,44).
- Una nómina de mes no se puede ejecutar dos veces, pero el finiquito es otra nómina del mismo mes: el índice único
  solo mira las de tipo «mes».
- Las empresas del caso creadas antes de la 0118 no tienen la baja de Luis: para verla, se crea la empresa otra vez.

## Cómo explicarlo

**Finiquito e indemnización no son lo mismo.** El finiquito es lo que la empresa **ya te debe** por haber trabajado:
los días del último mes, las pagas que falten y las vacaciones que no disfrutaste. Se cobra siempre, también si te
vas tú. La indemnización es una **compensación por perder el trabajo**, y solo hay en algunas causas.

**Luis (despido objetivo el 31-05-2026, alta el 01-03-2024):**
- Mayo: 1.576,67 € (salario, pagas prorrateadas y pluses).
- Vacaciones: 30 × 151 / 365 = 12,41 días × 1.300 / 30 = **537,77 €**.
- Indemnización: 18.200 / 365 = 49,8630 € al día × 20 días × 2,25 años = **2.243,84 €** (el tope de 12 mensualidades,
  18.200 €, no se alcanza). No cotiza ni tributa.
- Devengado 4.358,28 €; Seguridad Social del trabajador 137,46 €; IRPF 0 → **líquido 4.220,82 €**.

**Por qué el IRPF de Luis es 0:** en 2026 cobra 8.421,12 €, por debajo de su límite excluyente (15.876 €). La cuota
del año es 0, así que no se retiene nada. Los 435,80 € retenidos de enero a abril no se devuelven en el finiquito:
Luis los recupera en su declaración de la renta.

**El asiento:** 640 2.114,44 · 641 2.243,84 · 642 689,32 a 476 826,78 · 4751 0 · 465 4.220,82. Suma 5.047,60 en cada
lado. La 641 deja ver en la cuenta de resultados cuánto cuesta despedir, aparte del sueldo.

**¿Cuánto me toca según la causa?** Para Luis: baja voluntaria o despido procedente, 0 €; fin de temporal,
1.346,30 € (esta sí tributa: no es indemnización por despido); objetivo, 2.243,84 €; improcedente, 3.702,33 €.
El finiquito (2.114,44 € de mayo y vacaciones) es el mismo en todas.
