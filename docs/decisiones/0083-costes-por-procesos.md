# ADR 0083 · Costes por procesos (capa 1)

- **Fecha:** 2026-12-09
- **Versión:** v0.72.0 (migración 0111, pruebas fase 95)
- **Estado:** aceptada (Diosvely, 09-12-2026: aprueba la empresa y el método del diseño v0.72.0). Primera capa del plan
  de costes. La capa 2 (producción en curso, merma anormal y precio medio con existencia inicial) está en el ADR 0084.

## Contexto

El Mini ERP tenía toda la contabilidad financiera, pero no la pregunta que se hace una fábrica cada mes: **¿cuánto nos
cuesta de verdad un frasco, fase a fase?**. Diosvely usó durante 15 años en la industria el método de **costes por
procesos secuenciales con traspaso**: el producto pasa de centro en centro, cada centro le suma su coste y la unidad
cambia por el camino (kg → frascos → cajas). Al cerrar el mes, la analítica le pasa a la financiera solo el asiento de
existencias, y antes comprueba que cuadra con ella.

## Decisión

1. **Sistema dual.** La analítica tiene sus tablas propias (`cost_centers`, `cost_products`, `cost_months`,
   `cost_inputs`, `cost_flows`, `cost_sales`, `cost_valuations`). El PGC 2007 no regula la contabilidad analítica: sus
   grupos 8 y 9 son ingresos y gastos imputados al patrimonio neto, no costes. La analítica solo se une a la financiera
   por dos sitios:
   - el **cuadre con el grupo 6 del mes**: por cuenta, lo que reparte la analítica frente a lo contabilizado; cada
     subcuenta va a la cuenta de la analítica que más se le parece (el prefijo más largo) y lo que no encaja sale como
     «otras cuentas del grupo 6». El mes no se cierra si la diferencia no es 0;
   - el **asiento de variación de existencias de productos terminados** (350 / 712) al cerrar el mes.
2. **Asignación directa siempre que se pueda.** Materiales y mano de obra van a su centro (y los materiales, a su
   producto). La conversión de un centro (mano de obra y otros) se reparte entre productos por la **base del centro**:
   lo que entra (kg brutos, cajas recibidas) o lo que sale (kg de mojo, frascos, cajas), al céntimo (el último producto
   se queda con el redondeo). Lo general de fábrica que no se puede asignar va al centro **Terminado** y se reparte por
   cajas producidas.
3. **Lo no incorporable.** La administración general no es coste de producción: se queda en el centro 90 y va a la PyG
   (NRV 10.ª, en PYMES 12.ª; Resolución del ICAC de 14-04-2015, norma 8.ª.2: la administración general no es coste de
   producción). *v0.73.0 (AF-65): cita comprobada por Control · norma; ya no queda pendiente.*
4. **Merma normal** de la primera fase: su coste lo absorben los kilos buenos. Se enseña en el centro 47 Mermas como
   información (kilos × coste por kg que entra en el centro), sin cargo aparte. La anormal llega en la capa 2.
5. **Valoración del almacén a precio medio ponderado** (NRV 10.ª): (valor inicial + coste del mes) / (cajas iniciales +
   producidas). En el primer mes coincide con el coste del mes. El asiento es la variación entre el valor final y el
   inicial; si un mes la existencia baja, va al revés (712 a 350).
6. **Las reglas viven en SQL** (`erp.cost_month_calc`, `erp.close_cost_month`, `erp.reopen_cost_month`); la web solo
   las llama y dibuja. Cerrar exige cuadre 0, mes en borrador, el anterior cerrado, el ejercicio abierto y **el
   inventario del cierre del ejercicio sin contabilizar** (los dos tocarían la 35). Reabrir anula el asiento con su
   contrario.
7. **Cuentas controladas:** la 35 y la 712, del módulo de existencias y del de costes; nadie más (un asiento manual en
   modo estricto se rechaza). La 712 no estaba controlada hasta ahora.
8. **El caso «Salsas Laurisilva, S. L. (ficticia)»** se carga desde la lista de empresas como los demás casos:
   «completo» deja el mes cerrado; «hasta el cierre», el parte en borrador para cerrarlo en directo.

### Simplificaciones de la capa 1 (dichas en pantalla)

- Sin producción en curso: todo lo que entra en el mes sale terminado.
- Sin existencias de materias primas: lo comprado en el mes se consume en el mes.
- Un mes.
- La mano de obra y la Seguridad Social, juntas en el grupo 64 (en el caso, una nómina simplificada pagada en el mes).
- No se separa la subactividad (norma 4.ª): llega en la capa 3. *(v0.73.0, AF-65)*

## Consecuencias

- El grupo 6 del mes queda explicado entero: o es coste de un producto o es gasto del periodo.
- La PyG de enero del caso da 20.608,25 €: ventas 48.860 − grupo 6 32.275 + variación de existencias 4.023,25. Es lo
  mismo que ventas − coste de lo vendido (25.951,75) − administración (2.300).
- El cargador de casos (`erp.load_case`) reparte: el Taller Atlántico sigue igual; el caso de costes tiene su propio
  cargador (`erp.cost_case_salsas`), que usa los módulos de siempre (facturas, inmovilizado, operaciones societarias).
- Las amortizaciones del caso salen del módulo de inmovilizado (dos máquinas de 10 años), no de un asiento a mano: la
  281 es una cuenta controlada.
- Las capas siguientes (producción en curso y unidades equivalentes, merma anormal, estándar y desviaciones, margen y
  punto muerto, presupuesto, defectuosos, varios meses, materias primas en almacén) se apoyan en estas tablas.

## Cómo explicarlo

Imagina una cadena de cubos: el primer centro llena su cubo con la verdura y el trabajo de limpiarla, y se lo pasa
entero al siguiente, que le echa aceite, vinagre y su propio trabajo, y así hasta la caja. Lo que vale una caja es todo
lo que se echó por el camino, dividido entre las cajas que salen. Antes de dar la cifra por buena, se comprueba que
todo lo que se gastó en el mes (el grupo 6) está en algún cubo o en el montón de «esto no es de la fábrica»
(administración). Y al final del mes solo se le dice a la contabilidad financiera una cosa: cuánto valen las cajas
que quedan en el almacén.

## Alternativas descartadas

- **Usar los grupos 9 y 8 del PGC para la analítica:** desde 2007 son ingresos y gastos imputados al patrimonio neto;
  mezclarlos confundiría lo que se estudia.
- **Repartir todo por un solo criterio (por ejemplo, kg):** esconde que cada centro trabaja en su unidad y es justo lo
  que el método quiere enseñar.
- **FIFO (lo primero que entra es lo primero que sale):** la NRV 10.ª también lo admite (10.ª.1.3); se usa el precio
  medio ponderado, que encaja con el proceso continuo. *(v0.73.0, AF-66)*
