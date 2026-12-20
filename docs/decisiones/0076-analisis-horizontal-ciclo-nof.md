# ADR 0076 · Análisis horizontal y vertical, periodo medio de maduración y NOF

- **Fecha:** 2026-12-05
- **Versión:** v0.65.0
- **Estado:** aceptada (Diosvely, 05-12-2026: diseño v0.65.0, H1 a H4, y P-14). Primera parte del tema 4 de la ruta del
  temario de Administración de Empresas (temas 13 y 14); la memoria va en la v0.65.1.

## Contexto

El ERP ya comparaba cada estado con el año anterior y calculaba 21 ratios, pero no veía la evolución de varios años, ni
cuánto tarda el dinero en dar la vuelta, ni cuánto dinero necesita el día a día. Además, el Balance de un mes se
comparaba siempre con el cierre del año anterior (criterio de los estados intermedios), y Diosvely quería verlo frente a
la misma fecha del año anterior.

## Decisión

1. **P-14 · El Balance, frente a la misma fecha del año anterior por defecto.** «Comparar con» ofrece: misma fecha del
   año anterior (por defecto), cierre anterior, apertura y compensado. La cabecera dice siempre la fecha comparada. Con
   «Todo» el año, misma fecha y cierre coinciden. La PyG ya se comparaba con el mismo periodo.
2. **H1 · Análisis horizontal y vertical** (Informes › Análisis, `erp.fs_multi_year`): el Balance (tres modelos) o la PyG
   de hasta 5 ejercicios, con el mismo cálculo de siempre año a año. En horizontal, el número índice (primer año = 100) y
   la variación del último año; en vertical, el % sobre el total del activo o sobre la cifra de negocios. A Excel.
3. **H2 · Periodo medio de maduración** (`erp.cash_cycle`): saldos medios ((apertura + a la fecha) / 2) y los días del
   periodo. Almacenamiento (mercaderías, o materias primas si la empresa fabrica), fabricación (en curso / coste de
   producción), venta (terminados / coste de ventas), cobro (clientes / ventas) y pago (proveedores / compras).
   Económico = almacenamiento + fabricación + venta + cobro; financiero = económico − pago. Sin apertura, los saldos a la
   fecha. El coste de producción se aproxima sin contabilidad analítica (consumo de materias primas + trabajos de otras
   empresas + servicios + personal + amortizaciones), y el cobro se mide sobre las ventas sin IVA, como el ratio de
   periodo medio de cobro (fórmulas de manual, aprobadas en la v0.88.0, AF-62).
4. **H3 · NOF** = existencias + clientes y deudores comerciales + anticipos a proveedores + Hacienda deudora −
   (proveedores + acreedores + anticipos de clientes + remuneraciones + Hacienda y Seguridad Social acreedoras), sin
   tesorería. Se compara con el fondo de maniobra: FM − NOF.
5. **H4 · Dónde se ven:** en Ratios, el bloque «El ciclo del dinero»: la línea de tiempo con los días de cada fase y el
   pago, los dos periodos, las NOF, el fondo de maniobra y si este las cubre.

## Consecuencias

- Los ratios de siempre (periodos de cobro, pago y existencias con saldos de cierre) no cambian: el ciclo del dinero usa
  saldos medios, como piden los manuales para el periodo medio de maduración.
- La memoria (H5) queda para la v0.65.1.

## Cómo explicarlo

- **Horizontal es la película; vertical, la radiografía.** Uno dice cuánto ha crecido cada partida; el otro, cuánto pesa.
- **El número índice quita el ruido de los euros:** un 126 dice «un 26 % más que el primer año», sea la partida grande o
  pequeña.
- **El periodo medio de maduración** son los días que tarda un euro en volver a la caja. Lo que pagas más tarde a tus
  proveedores te lo financian ellos; el resto lo tienes que poner tú.
- **Las NOF son el dinero que el día a día tiene inmovilizado.** Si el fondo de maniobra no las cubre, la diferencia se
  está pagando con deuda a corto.

## Actualización v0.88.0 (ADR 0099, 20-12-2026)

- **AF-62 · las fórmulas del ciclo del dinero, aprobadas.** Son las de los manuales de análisis de estados financieros
  y ya se avisan en la pantalla (aproximación sin contabilidad analítica). Se quita el «pendiente».
