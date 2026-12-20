# ADR 0098 · Pronóstico II: ¿acertó la previsión? Acierto y escenarios

- **Fecha:** 2026-12-20
- **Versión:** v0.87.0 (migración 0126, pruebas fase 110)
- **Estado:** aceptada (diseño v0.87.0 de 20-12-2026; criterios de Control AF-117 y AF-119). Parte de la previsión y
  la foto del ADR 0097. AF-118 se decide aquí y se anota en el ADR 0096. AF-120 (la tesorería del mes) queda para una
  versión corta posterior.

## Contexto

La v0.86 prevé el cierre del mes y guarda la previsión como una foto. Pero prever no basta: hay que **medir si se
acertó** y aprender de dónde vienen los fallos. Y una sola cifra engaña: hace falta ver qué pasa si el mes va mejor o
peor.

## Decisión

1. **El cierre real del mes en formato de gestión** (`erp.management_close(empresa, mes)`): ventas reales (facturas con
   producto) − coste variable estándar de lo vendido − costes variables de venta contabilizados − fijos reales −
   extraordinarios reales. Es la misma estructura que la previsión, para comparar lo comparable.
   - **Fijos reales:** la nómina contabilizada del mes (la mensual más los finiquitos del mes, sin lo que el finiquito
     añade), la amortización del cuadro del inmovilizado y los contratos fijos del mes.
   - **Extraordinarios reales:** lo que los finiquitos del mes añaden a un mes normal (vacaciones, su Seguridad Social,
     indemnización), como en la previsión.
   - Las **desviaciones de coste** del mes van aparte (no se estimaron). Si el mes no tiene cálculo de costes, se dice.
2. **El mes está cerrado** cuando ha terminado y su nómina mensual está contabilizada (`erp.forecast_month_state`:
   `open`, `payroll` o `closed`). Solo se mide una foto de un mes cerrado; si no, un mensaje claro dice por qué.
3. **AF-117 · el acierto de una foto** (`erp.forecast_accuracy_calc(foto)`): se leen las líneas guardadas en
   `forecast_lines`, **sin recalcular** la previsión, y se comparan con el cierre real por partida, por tipo y por
   producto. **Error = previsión − real** (positivo = la previsión fue optimista en el resultado), error absoluto y
   error % sobre el resultado real.
4. **El reparto del error por tipo**, con el cierre real repartido igual que la foto:
   - **real:** lo facturado hasta la fecha de corte. Debería tener error 0;
   - **comprometido:** lo que pasó con los pedidos confirmados que ya existían al guardar la foto (las cajas entregadas
     en el mes después del corte, hasta lo pedido) y la nómina contabilizada;
   - **estimado:** las ventas que no se conocían a la fecha de corte (lo facturado después del corte menos lo
     comprometido);
   - **fijos y extraordinarios:** los reales × días transcurridos / días del mes son lo real; el resto, comprometido.
     En el resultado se enseñan juntos («fijos y finiquito»). Los cuatro errores suman el error del resultado.
5. **El historial** (`forecast_accuracy`, `erp.measure_forecast`): cada medición se guarda con su detalle. Medir no
   cambia la foto. Si la última medición de esa foto da lo mismo, no se repite: medir dos veces da lo mismo.
6. **AF-119 · los escenarios** (`erp.forecast_scenarios(empresa, fecha de corte, {pace_pct, price_pct})`):
   - **optimista y pesimista** = la previsión base con el ritmo de ventas estimado × (1 ± %) (por defecto ±10 %) y, si
     se quiere, el precio medio de lo estimado × (1 ± %) (por defecto 0);
   - **lo real y lo comprometido no cambian**; tampoco los fijos ni los extraordinarios. Los costes variables de venta
     que faltan siguen en proporción a las ventas que faltan;
   - el estimado por producto sigue en **cajas enteras hacia abajo y nunca negativo**;
   - no son fotos ni crean asientos, **salvo que el alumno guarde uno** como foto (`erp.save_forecast` con
     `scenario`): entonces se puede medir como cualquier otra.
7. **El caso «Salsas Laurisilva»:** la foto del 15 de mayo se guarda **antes** de conocer el resto del mes. Después, las
   ventas del 16 al 31 de mayo (los pedidos confirmados, entregados completos, y R 110 · V 45 · P 5 cajas que no se
   conocían) y la nómina de mayo contabilizada (igual que el borrador). Las empresas del caso ya creadas lo reciben al
   ejecutar la migración.
8. **Pantalla «Previsión»** con tres pestañas: «Previsión» (la de la v0.86), «¿Acertó?» y «Escenarios» (con un abanico
   en SVG a mano y el cierre real marcado si el mes ya cerró). «Previsión de gestión, no PyG» y «datos ficticios».
9. **AF-118** (la pimienta picona a 60 días; ver la actualización del ADR 0096).

## Cómo explicarlo

**¿Acerté?** El 15 de mayo previ **15.970,59 €**. Mayo cerró en **15.693,66 €**. Me equivoqué en **276,93 €**, un
**1,76 %**: el pronóstico fue algo optimista.

**¿De dónde viene el error?** De lo **estimado**, al 100 %:

- lo real (lo facturado hasta el día 15) acertó al céntimo, como debe;
- lo comprometido también: los pedidos confirmados se entregaron completos, la nómina contabilizada fue la del borrador
  y el finiquito de Luis, el previsto;
- lo estimado no: supuse 104 cajas más de mojo rojo, 54 de verde y 8 de picón. Se vendieron 110, 45 y 5. Vendí más
  rojo, pero menos verde y picón, que dejan más por caja.

**Lección:** cuanto más comprometido y menos estimado, mejor pronóstico. El día 15 ya era seguro el 80 % de las ventas.

**¿Y si el mes va mejor o peor?** Con el ritmo un 10 % más alto, ganaría **17.683,34 €**; un 10 % más bajo,
**14.124,52 €**. El cierre real cayó entre el pesimista y la base. Lo real y lo comprometido no se mueven: el abanico
solo abre lo que no se sabe.

**¿Por qué no recalculo la foto?** Porque entonces mediría lo que sé hoy, no lo que sabía el día 15. La foto se compara
tal como se guardó.

## Alternativas descartadas

- **Recalcular la previsión del día 15 con los datos de hoy:** facturas o pedidos dados de alta después cambiarían la
  «previsión» y el acierto saldría mejor de lo que fue (AF-117).
- **Comparar con la PyG contable del mes:** lleva la variación de existencias y las desviaciones de coste, que la
  previsión no estima. Se compararían cosas distintas.
- **Escenarios que mueven también lo comprometido:** un pedido confirmado o la nómina no dependen del ritmo de ventas.
- **Guardar cada escenario como foto automáticamente:** llenaría el historial de supuestos que nadie pidió medir.

## Pendiente de validar por Diosvely

- «Mes cerrado» = el mes ha terminado y su nómina mensual está contabilizada (no hay otro cierre mensual en la app).
- Los fijos reales toman la amortización del cuadro y los contratos fijos de su tabla: en el caso no hay facturas de
  seguro ni de gestoría en mayo.
- Lo comprometido real son los pedidos que ya existían al guardar la foto (por su fecha de alta), hasta las cajas
  facturadas después del corte.
- El precio medio de los escenarios se mueve simétrico (+ en el optimista, − en el pesimista), como el ritmo.
- El caso contabiliza la nómina de mayo: las pruebas de las fases 100 a 103 y 109 cuentan ahora también mayo (ajustes
  anotados en cada prueba).

## Lo que queda

- **La previsión de tesorería del mes (AF-120):** versión corta posterior. Reutilizará las líneas de caja y las reglas
  de la v0.85, separará devengo y caja y avisará de los límites (AF-53 y AF-54).
- Varias fotos en el mes y la curva de cómo mejora el acierto según se acerca el cierre: cabe en la misma tabla.
- Siguen pendientes AF-68, AF-53 y AF-91.
