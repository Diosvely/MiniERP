# ADR 0094 · Costes IX: costes ABC (por actividades) en la imprenta, solo analítico

- **Fecha:** 2026-12-17
- **Versión:** v0.83.0 (migración 0122, pruebas fase 106)
- **Estado:** aceptada (diseño v0.83.0 de 17-12-2026, cuarta versión del plan de gestión). Criterios de Control
  (AF-110): el ABC no tiene norma propia; se apoya en la Resolución del ICAC de 14 de abril de 2015 (BOE-A-2015-4394),
  norma 4.ª (criterios de reparto definidos y uniformes, subactividad a gasto). Comercial y administración quedan fuera
  (normas 7.ª y 8.ª).

## Contexto

La v0.82 (ADR 0093) aplica los gastos generales de la imprenta con una sola tasa: 20 € por hora de máquina. Es la
forma de la contabilidad, pero esconde una pregunta de gestión: **¿qué pedido creías rentable y no lo es?** Preparar
planchas o gestionar un pedido cuesta lo mismo si el trabajo es largo o corto, y eso las horas de máquina no lo ven.
El ABC (costes por actividades) reparte los mismos 7.950 € de otra forma, sin cambiar la contabilidad.

## Decisión

1. **Actividades del mes** (`abc_activities`): código, nombre, **coste del mes** (el reparto de los indirectos reales
   entre actividades, **a mano**), **inductor** (lo que hace que la actividad cueste) y **cantidad normal** del
   inductor al mes. **Consumo** de cada pedido (`abc_driver_usage`).
2. **Coste por inductor** = coste de la actividad / cantidad normal. **Asignado** = coste por inductor × consumo real
   del pedido, con redondeo acumulado en orden de código (la suma es exacta).
3. **Capacidad no usada** = coste por inductor × (normal − real), por actividad: **gasto del periodo**, no va a los
   pedidos. Si la real supera la normal, el coste por inductor se calcula sobre la real y no queda capacidad sin usar.
   La norma 4.ª pide llevar a gasto la subactividad de los costes fijos; aquí, para simplificar, se aplica a todo el
   coste de la actividad (AF-111, v0.84.0).
4. **Cuadre:** Σ asignado + Σ no usada = coste de las actividades. Si las actividades no suman los indirectos reales
   del mes de pedidos, `erp.abc_month` lo avisa (`warning = not_real_overhead`) y la pantalla lo dice; no se bloquea:
   es análisis.
5. **Comparación** con el reparto tradicional, leída de `erp.order_month` (0121; la misma cifra que `order_sheet` para
   el mes): indirectos, coste y margen de cada pedido con los dos métodos y quién estaba **sobrecosteado** (el método
   tradicional le cargaba de más) o **subcosteado** (de menos). Coste ABC = coste tradicional − aplicados (y su parte
   del resto) + asignado ABC.
6. **Conciliación** (§2.7): vendidos + terminados + curso + no usada (ABC) = vendidos + terminados + curso +
   subactividad + resto al coste de ventas (tradicional) = material + mano de obra + indirectos reales.
7. **Solo analítico:** no crea asientos. La contabilidad y la 330 / 710 siguen con la tasa por hora de máquina;
   cambiarlo sería un cambio de criterio (NRV 22.ª). El ABC del mes se puede cambiar aunque el mes de pedidos esté
   cerrado.
8. **AF-108 (Control sobre la v0.82):** con el almacén activo, el paso 8 del asistente de cierre (inventario) no cuenta
   la 31 / 32, que deja el cierre mensual del almacén y `post_inventory` rechaza (AF-105). Sin otras existencias, el paso
   queda «revisar» (hay compras de aprovisionamientos) o «no aplica». Prueba en la fase 104.

## Consecuencias

- Caso «imprenta_tabaiba»: cuatro actividades en mayo (planchas 2.000 / 20 preparaciones, imprimir 4.000 / 400 h,
  acabado 1.200 / 120 h, gestión 750 / 5 pedidos) y los consumos del §3.2; un paso guiado nuevo (11, sin asiento). Las
  empresas del caso que ya existían reciben los datos al ejecutar la migración.
- Cifras (fase 106, todas exactas): coste por inductor 100 / 10 / 10 / 150; asignado 2.450 / 1.450 / 2.750 (6.650);
  capacidad no usada 1.300; cuadre 7.950. Pedidos con ABC 6.700 / 3.850 / 8.100; márgenes 2.800 (29,5 %) y 950
  (19,8 %). Conciliación 19.950 con los dos métodos. La 330 sigue en 8.550.
- **El resultado contable no cambia (1.400).** Si la producción en curso se valorara con ABC (8.100 en vez de 8.550),
  el resultado analítico del mes sería 950: los 450 de diferencia son los indirectos que el ABC deja de cargar a los
  folletos. Por eso el ABC aquí es solo análisis.
- Las fases 95 a 105 no cambian sus cifras (la 104 gana la prueba de AF-108).

## Qué no entra

- ABC en las salsas (exigiría inventar lotes y cambios de producción).
- La jerarquía de actividades (unidad, lote, producto, empresa) y la gestión basada en actividades (ABM).
- Llevar el ABC a la contabilidad.

## Cómo explicarlo

**El mismo gasto, repartido distinto.** La imprenta gastó 7.950 € en gastos generales en mayo. Con una tasa de 20 € por
hora de máquina, cada pedido paga según las horas que pasa en la máquina. Con ABC, primero se mira **en qué se fue el
dinero**: 2.000 en preparar planchas, 4.000 en imprimir, 1.200 en acabado y 750 en gestionar los pedidos.

**Cada actividad, su inductor.** Preparar planchas no depende de las horas: cuesta 100 € cada preparación (2.000 / 20
preparaciones normales al mes). Imprimir sí va por horas: 10 € la hora. Gestionar un pedido cuesta 150 € por pedido,
sea grande o pequeño.

**¿Qué pedido creías rentable y no lo es?** Los carteles pasaron solo 60 horas en la máquina, así que con la tasa
pagaban 1.200 € de gastos generales y dejaban un 25 % de margen. Pero el cliente cambió el diseño varias veces: 6
preparaciones de planchas, tantas como los folletos, que son mucho más grandes. Con ABC pagan 1.450 y el margen baja al
19,8 %. **Decisión:** cobrar aparte cada preparación de planchas.

**La capacidad no usada.** En mayo se hicieron 16 preparaciones de 20 posibles, 360 horas de 400, 100 de acabado de 120
y 3 pedidos de 5. Lo que nadie usó (1.300 €) no es coste de ningún pedido: va a gasto del mes. Con la tasa solo se
veían 610 € de máquina parada; el ABC dice **dónde** sobra capacidad.

**Todo cuadra.** Con los dos métodos, lo vendido, lo que sigue en la máquina y lo que va a gasto suman 19.950 €. La
contabilidad no cambia: sigue con la tasa.

**Para ir más allá** (no entra): las actividades se pueden ordenar por niveles (las que se repiten con cada unidad, con
cada lote, con cada producto o para toda la empresa) y usar el ABC para gestionar (ABM): quitar actividades que no
aportan valor.

## Alternativas descartadas

- **Llevar el ABC a la 330:** cambiaría el criterio de valoración a mitad de año; la norma pide criterios uniformes.
- **Repartir los indirectos entre actividades con una regla automática:** el reparto depende de cómo trabaja cada
  taller; a mano se ve y se explica, y el aviso cuida que sume los reales.
- **Calcular el coste por inductor sobre la cantidad real:** la capacidad sin usar acabaría encareciendo los pedidos
  (contra la norma 4.ª); solo se usa la real cuando supera la normal.
