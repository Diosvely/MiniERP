# ADR 0085 · Costes III: la ficha de costo, las desviaciones y la subactividad

- **Fecha:** 2026-12-12
- **Versión:** v0.74.0 (migración 0113, pruebas fase 97)
- **Estado:** aceptada (diseño v0.74.0 de 12-12-2026, método de Diosvely; norma revisada por Control, AF-73). Tercera
  capa del plan de costes, sobre los ADR 0083 y 0084.

## Contexto

Las capas 1 y 2 dicen cuánto **ha costado** una caja. Una fábrica también quiere saber cuánto **debería haber costado**
y por qué no coincide. Diosvely lo hacía con una **ficha de costo por producto**, fijada una vez al año: la norma de
consumo óptima × el precio o la tasa estándar = el importe; cada mes, las desviaciones por precio y por cantidad,
resumidas por centro y por producto. Además, cuando la fábrica trabaja por debajo de lo normal, los costes fijos no
bajan: la Resolución del ICAC de 14-04-2015 (norma 4.ª.2.b) dice que esa parte no es coste del producto. El caso Salsas
Laurisilva sigue con **marzo de 2026**: sube el aceite (5,00 → 5,20 €/kg) y se fabrican 800 cajas.

## Decisión

1. **Capacidad normal por centro** (`cost_centers.normal_capacity`), en la unidad base del centro (kg brutos, kg
   equivalentes, frascos, cajas).
2. **Cada coste de conversión, fijo o variable** (`cost_inputs.behavior`). Si el parte no lo dice: la mano de obra, la
   amortización (68) y el seguro (625) son fijos; el resto (agua, energía, otros), variable.
3. **La ficha de costo anual** (`cost_standard_rates` y `cost_standards`):
   - por centro y año, los costes fijos de un mes tipo y el coste variable por unidad: **tasa estándar = fijos /
     capacidad normal + variable** (01: 2,20 €/kg · 02: 1,52 €/kg · 03: 0,30 €/frasco · 04: 2,20 €/caja · 05: 2,50
     €/caja);
   - por producto y centro, la **norma por caja** de cada material con su precio estándar y la de la base del centro,
     que se valora a la tasa. Estándar por caja: R 32,485 · V 34,1767 · P 35,01 €.
   - Se fija una vez al año (normas = recetas de enero; precios = los de enero). `erp.save_cost_standards` la guarda y
     `erp.cost_standard_sheet` la enseña.
4. **Subactividad** (norma 4.ª.2.b): costes fijos reales del centro × (1 − actividad real / capacidad normal), **solo si
   la actividad es menor**; si es igual o mayor, no hay ajuste (la norma no activa la sobreactividad). Se resta de la
   conversión que se reparte: **no entra en el coste y se queda en la PyG** (ya está en el grupo 6; el cierre no la
   lleva a existencias). Marzo: 100 + 198 + 116 + 100 + 125 = **639 €**.
5. **La actividad real y la base de reparto son el trabajo hecho en el mes** (`erp.cost_activity`): lo terminado + lo
   que queda en curso según su avance − lo que ya traía hecho la producción en curso inicial. En el CC 02 de marzo:
   2.300 kg nuevos + 50 que faltaban de los 100 kg de febrero = 2.350. Con la inicial en 0 (enero y febrero) es lo
   mismo que en la capa 2, así que las fases 95 y 96 no cambian de cifras.
6. **Desviaciones** en `erp.cost_month_calc` (`variances`), por centro, producto y tipo; el estándar se calcula sobre
   el trabajo del mes, medido en la unidad de cada centro y pasado a cajas con la norma de su base:
   - materiales, **precio**: (precio real − estándar) × cantidad real;
   - materiales, **cantidad**: (cantidad real − norma × trabajo del mes) × precio estándar;
   - conversión, **presupuesto**: conversión que entra en el coste (real − subactividad) − tasa estándar × actividad;
   - **rendimiento**: la merma anormal de la capa 2, que se enseña aparte porque ya va a la PyG.
   La producción en curso inicial entra con el coste real con que se cerró el mes anterior. Comprobación por producto:
   real + en curso final + merma anormal = en curso inicial + estándar del trabajo del mes + desviaciones.
7. **La valoración sigue a coste real** (capas 1 y 2) menos la subactividad. El estándar sirve para analizar, no para
   valorar.
8. **El caso:** la ficha 2026, las capacidades y **marzo en borrador** en los dos modos (se cierra después de febrero).
   Las empresas del caso que ya existían reciben las capacidades, el fijo / variable y la ficha (no marzo, que necesita
   sus facturas).

## Consecuencias

- Marzo: coste por caja R 32,755 · V 34,3133 · P 35,31; desviaciones de precio del aceite 210 (108 / 72 / 30) y de
  cantidad del vinagre del verde 5; conversión 0. Incurrido 26.941 + en curso inicial 625 = terminado 26.927 +
  subactividad 639. Al cerrar: 712 / 350 por 1.299,49 y 710 / 330 por 625; almacén 3.365,20; PyG 21.034,51.
- Enero y febrero no tienen subactividad (su actividad no baja de la capacidad normal; el CC 04 y el 05 de febrero, justo
  en ella). Como trabajan por encima, la conversión de presupuesto sale favorable en algunos centros: es la
  sobreabsorción, que la norma no activa y aquí solo se enseña.
- Marzo se calcula con febrero cerrado: de él salen la producción en curso y el almacén iniciales. Con febrero abierto,
  la pantalla avisa, como en la capa 2.
- La web: pantalla **«Ficha de costo»**, pestaña **«Desviaciones»** en el escandallo (gráfico de barras y tablas por
  centro y por producto, más la subactividad de cada centro) y la subactividad como un tramo más de «Dónde ha ido el
  coste del mes».
- En la fase 96 cambian tres líneas de recuentos (meses en borrador, pasos hechos y facturas al 0 %), porque el caso
  trae marzo; ninguna cifra.

## Cómo explicarlo

**La ficha de costo:** es la receta con precios. Para una caja de mojo rojo hacen falta 1,25 kg de pimiento a 3 €,
1,35 kg de aceite a 5 €… y el trabajo de cada centro a su tarifa. Sumado, 32,485 €. Se escribe en enero y no se toca en
todo el año: así, cada mes se puede comparar con la misma vara.

**Las desviaciones:** en marzo el mojo rojo costó 32,755 €, 0,27 € más que su ficha. ¿Por qué? Se usaron los mismos
kilos de aceite que dice la receta, pero el aceite costó 5,20 € en vez de 5,00: es una desviación **de precio**
(540 kg × 0,20 = 108 €). En el verde, además, se echaron 85 kg de vinagre donde la receta pedía 80: eso es una
desviación **de cantidad** (5 kg × 1 € = 5 €). La de precio la explica quien compra; la de cantidad, quien fabrica.

**La subactividad:** el envasado cuesta 2.900 € fijos al mes, se fabrique lo que se fabrique, y está pensado para
10.000 frascos. En marzo solo se llenaron 9.600: el 4 % de la máquina estuvo parada. Esos 116 € no los paga el frasco
(si no, cada frasco saldría más caro solo porque se fabricó menos): van a la PyG como el coste de la fábrica parada.
Lo dice la Resolución del ICAC de 14-04-2015, norma 4.ª.2.b: los costes fijos se imputan según la proporción entre la
actividad real y la capacidad normal. Si un mes se fabrica más de lo normal, no se hace nada.

## Alternativas descartadas

- **Valorar el almacén a coste estándar:** el diseño lo deja para analizar. La Resolución del ICAC de 14-04-2015
  (norma 2.ª.4) permite valorar a coste estándar si no difiere del coste de producción; el Mini ERP valora a coste real
  por criterio didáctico, y así las capas 1 y 2 no cambian. (AF-74, v0.75.0: corregido; antes decía que la NRV 10.ª
  pedía coste real.)
- **Revisar el estándar a mitad de año:** fuera de alcance; la ficha se fija una vez al año.
- **Partir la desviación de mano de obra en tarifa y eficiencia:** necesita horas; se deja para cuando un vídeo lo pida.
- **Repartir por lo que sale (la media de la capa 2, con la producción en curso inicial dentro de la base):** daría
  1,49 €/kg en el CC 02 en marzo y escondería la subactividad tras una tasa más baja; el trabajo del mes da la tasa
  estándar exacta (1,52 €/kg) y es la misma medida que la actividad.
