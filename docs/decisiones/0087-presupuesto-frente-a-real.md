# ADR 0087 · Costes V: el presupuesto anual y el presupuesto frente a real

- **Fecha:** 2026-12-13
- **Versión:** v0.76.0 (migración 0115, pruebas fase 99)
- **Estado:** aceptada (diseño v0.76.0 de 13-12-2026; puntos de Control AF-77 a AF-79 sobre la v0.75.0, aprobados por
  Diosvely el 13-12-2026). Quinta capa del plan de costes, sobre los ADR 0083 a 0086.

## Contexto

Las capas 1 a 4 dicen cuánto cuesta una caja, cuánto debería costar, qué producto conviene vender y cuántas cajas hay
que vender para no perder. Falta comparar el mes con lo que se planeó: **¿por qué ganamos 843,80 € menos de lo
presupuestado en marzo?** La visión de Diosvely es el zoom en cada partida y el **pronóstico del cierre**, que será «el
presupuesto corregido cada día con lo real». Por eso el presupuesto tiene que guardarse con el mismo detalle que lo
real: por mes, producto y cuenta.

## Decisión

1. **Presupuesto anual por empresa** (`erp.budgets`, borrador o aprobado, uno por año), guardado **por mes**:
   - `erp.budget_sales`: mes × producto, con las cajas y el precio previstos;
   - `erp.budget_fixed`: mes × cuenta de gasto fija, en la fábrica o en administración y venta (la misma 64 está en
     los dos sitios, por eso el ámbito forma parte de la clave).
   Se aprueba una vez al año, como la ficha. **Aprobado, no se edita**: las funciones lo rechazan y un disparador lo
   impide también fuera de ellas; hay que volverlo a borrador (`erp.set_budget_status`). Solo el borrado de la empresa
   quita sus líneas.
2. **PyG presupuestada** (`erp.budget_pyg`, de un mes o del año): ventas = cajas × precio; coste variable = cajas ×
   coste variable estándar de la ficha (el de la v0.75.0); margen de contribución; fijos; resultado. El coste variable
   no se escribe: sale de la ficha, así que el presupuesto y lo real usan el mismo estándar.
3. **Presupuesto frente a real** (`erp.budget_vs_actual`), con lo real tomado de la cuenta de gestión de la v0.75.0
   (`erp.cost_margin`). La diferencia de resultado se reparte (favorable +, desfavorable −):
   - **precio de venta** = Σ (precio real − precio presupuestado) × cajas reales;
   - **volumen** = (cajas reales − cajas presupuestadas) × margen medio presupuestado por caja;
   - **mezcla** = Σ (cajas reales del producto − cajas reales × peso presupuestado) × margen presupuestado por caja;
   - **costes** = − las desviaciones de los costes variables (las de la v0.74.0) − los costes variables de venta reales
     (el presupuesto no los tiene: si un día hay portes variables, caen aquí y la suma sigue cuadrando);
   - **fijos** = fijos presupuestados − fijos reales (con el signo del diseño: más fijos de lo previsto, desfavorable).
4. **La suma cuadra con diferencia 0.** Volumen y mezcla se redondean a céntimos; la mezcla total es lo que falta del
   margen y **el último producto absorbe el céntimo** si hace falta. La función lo devuelve (`mix_rounding`) y la
   pantalla lo dice con palabras. La comprobación (`check`) se calcula aparte: total − (real − presupuesto) = 0.
5. **Acumulado del año** hasta el mes elegido: la suma de los repartos de los **meses cerrados** (los abiertos no
   entran). Sumar los repartos mes a mes (y no recalcular la mezcla con los totales del año) hace que cada mes cuente
   lo mismo en el mes y en el acumulado.
6. **Un producto vendido que no estaba en el presupuesto:** su precio presupuestado es el real (sin efecto precio) y
   sus cajas previstas, 0: todo su margen sale como mezcla.
7. **El caso «Salsas Laurisilva»** carga el presupuesto 2026 del diseño, aprobado, en los dos modos: R 400 cajas a
   60 €, V 300 a 62 €, P 150 a 70 € y 14.325 € de fijos al mes (fábrica 64 10.675 · 681 900 · 625 450; administración
   64 2.000 · 623 300). Resultado 22.525,50 € al mes y 270.306 € al año. Las empresas del caso que ya existen lo
   reciben al ejecutar la migración.
8. **Control sobre la v0.75.0:**
   - **AF-77:** la regla fijo / variable fuera de fábrica queda aprobada; se quita el «pendiente de validar» del ADR 0086.
   - **AF-78:** «el que más conviene vender» es el de más margen por caja solo si nada limita la producción; con un
     recurso escaso manda el margen por unidad de ese recurso. En la ayuda del margen y en el ADR 0086.
   - **AF-79:** el alquiler de la nave (621) pasa a **fijo** por defecto en la fábrica (los meses en borrador que ya lo
     tuvieran se vuelven a marcar). Reclasificar una cuenta de fábrica no cambia la parte variable de la ficha, así que
     `erp.save_expense_behaviour` devuelve un aviso (`standard_warning`) y la pantalla lo enseña al confirmar y al
     guardar, y en la ayuda.

## Consecuencias

- Migración **0115**: `budgets`, `budget_sales`, `budget_fixed` (RLS de lectura, sin escritura directa),
  `erp.create_budget`, `erp.save_budget`, `erp.set_budget_status`, `erp.budget_pyg`, `erp.budget_get`,
  `erp.budget_vs_actual`, y nuevas versiones de `expense_behaviour_defaults`, `save_expense_behaviour` y del cargador
  del caso. Todas con `security definer` y `search_path` fijo.
- La web, en el área Costes, un grupo nuevo «Presupuesto y control» (el de procesos ya tiene 5 pantallas, el máximo):
  **«Presupuesto»** (rejilla de 12 meses, copiar un mes a todos, aprobar, PyG presupuestada) y **«Presupuesto frente
  a real»** (tabla, explicación de la diferencia, cascada en SVG a mano, detalle de la mezcla y de los fijos, y el
  acumulado). Funciones puras en `budget.js` con Vitest.
- Fase 99. Las fases 95 a 98 no cambian ninguna cifra.
- Es la base del pronóstico del cierre (la serie siguiente): las mismas tablas, corregidas cada día con lo real.

## Cómo explicarlo

**El presupuesto:** en enero la fábrica decide cuánto piensa vender cada mes: 400 cajas de rojo a 60 €, 300 de verde a
62 € y 150 de picón a 70 €. La ficha de costo dice cuánto cuesta hacer cada caja de más (18,045 €, 19,57 € y 21,07 €).
Con eso, cada mes deja 36.850,50 € de margen; menos 14.325 € de fijos, se planea ganar 22.525,50 € al mes y 270.306 € al
año.

**¿Por qué ganamos 843,80 € menos en marzo?** Cada euro tiene su causa:
- **Volumen (−433,54 €):** se vendieron 840 cajas, 10 menos de las previstas. Cada caja dejaba de media 43,35 €.
- **Mezcla (−195,26 €):** de las 840, el picón tenía que ser el 17,6 % (148 cajas) y fueron 120. El picón es el que
  más deja por caja (48,93 €): vender rojo en su lugar cuesta dinero aunque el total de cajas fuera el mismo.
  La mezcla se lee en conjunto (AF-81, v0.77.0): el rojo sale +1.036,54 € porque se vendieron más cajas de las que le
  tocaban, pero vender rojo en lugar de picón resta margen. Lo que cuenta es el total, −195,26 €.
- **Costes (−215 €):** el aceite subió (210 €) y se gastó algo más de vinagre (5 €): las desviaciones de la ficha.
- **Precio y fijos (0 €):** se vendió al precio previsto y los fijos fueron los presupuestados.

Total: −433,54 − 195,26 − 215 = −843,80 €, justo lo que va de 22.525,50 a 21.681,70. Nada se ajusta a mano.

## Alternativas descartadas

- **Guardar el presupuesto como un total anual:** no serviría para el pronóstico, que corrige mes a mes y cuenta a
  cuenta.
- **Calcular el volumen y la mezcla con márgenes reales:** mezclaría el efecto precio con el de la mezcla.
- **Recalcular la mezcla del acumulado con los totales del año:** daría otra cifra que la suma de los meses y el
  acumulado no cuadraría con lo que se ve mes a mes.
- **Varios escenarios, presupuesto de tesorería, nómina profunda y el pronóstico:** fuera de alcance (diseño §6).
