# ADR 0127 · Un tablero con menú y flujo de caja, dibujado con fórmulas

- **Fecha:** 2026-12-28
- **Versión:** v1.17.0 (`powerbi/brujula-fabric.pbip`, pruebas en `powerbi/pruebas/`, guía en `docs/fabric/GUIA-TABLERO.md`)
- **Estado:** aceptada (Diosvely aprobó el diseño el 2026-12-28)

## Contexto

El informe de la v1.13.1 (ADR 0125) comprueba bien las cifras, pero le falta el flujo de caja. Diosvely pidió otra versión con la caja y con el diseño de Brújula 8, un tablero suyo que lee de un Excel.

## Decisión

| | Decisión |
|---|---|
| D1 | **Un informe aparte.** El primero se queda como está; Brújula 8 tampoco se toca |
| D2 | Las tarjetas y los gráficos son **dibujos SVG que escriben las fórmulas**, enseñados por el objeto visual «HTML Content». Es una dependencia nueva, y la única |
| D3 | Los filtros, los botones y las tablas son los de Power BI: se puede filtrar, ordenar y abrir una partida para ver sus cuentas |
| D4 | **Cobros y pagos salen de los apuntes** de caja y bancos (cuentas 57), con el neto de cada asiento. El estado de flujos de efectivo sale con las hojas que ya decidió el Mini ERP |
| D5 | El simulador mueve ventas y costes por separado y deja lo demás quieto. Se dice en pantalla: es una cuenta, no una previsión |

## Cómo funciona

- **Un traspaso no es un cobro.** Pasar dinero de un banco a otro mueve el debe y el haber, pero en la empresa hay lo mismo. Por eso se suma por asiento y se cuenta solo lo que entra o sale de verdad. Los asientos de
  apertura y de cierre no cuentan.
- **Dos periodos en la misma página.** El Mini ERP calcula el estado de flujos del ejercicio entero; el dinero, los cobros y los pagos van mes a mes. Cada tarjeta dice cuál es el suyo.
- **La frase de cada página la decide una regla,** no una IA: gana o pierde, y la caja sube o baja.
- **Cuadre** compara también los flujos, los cobros, los pagos y los 21 ratios. Los ratios en días y los de caja solo se calculan a 31 de diciembre, como en el Mini ERP.
- **Los dibujos no piden nada fuera:** ni imágenes, ni tipos de letra, ni programas. Lo vigila una prueba.

## Alternativas descartadas

- **Solo gráficos de Power BI.** No permiten la cascada ni las tarjetas de este diseño sin añadir varios objetos visuales más.
- **Rehacer el primer informe.** Se perdería una versión que ya cuadra y sirve para comparar.
- **Flujos de efectivo por meses.** El Mini ERP los calcula por ejercicio. Repartirlos aquí sería inventar una regla nueva en Power BI.
- **Comparar con el año anterior.** El hotel solo tiene 2026. Se compara con el mes anterior.

## Consecuencias y límites

- Si la organización no permite el objeto visual, las tablas se ven y los dibujos no. En un informe publicado en la web o incrustado **hay que comprobarlo antes de contar con ello**.
- Según su documentación, la edición certificada por Microsoft es «HTML Content Secure»; la normal no lo está. Este informe pide el mismo objeto visual que Brújula 8. **Cuál de las dos ediciones es: pendiente de validar por Diosvely.**
- Las cifras se repitieron fuera de Power BI con tres empresas de práctica y todos los fines de mes: 3.945, sin diferencias. **Que Power BI lo abra y cuadre con los datos reales lo comprueba Diosvely.**
- No hay presupuesto ni contabilidad de gestión en esta entrega.

## Cómo explicarlo

> «El hotel gana 1.099.053 € y en el banco entran 1.336.999 €. ¿Por qué no es lo mismo? Porque ganar no es cobrar.
>
> La amortización resta en el resultado, pero no sale del banco: suma 480.000. Los clientes deben 470.722 € más que en enero: eso está vendido y sin cobrar, así que resta. Y lo que todavía no se ha pagado suma 228.668.
> Lo ves en cinco barras, y la última es el dinero de verdad.
>
> En marzo el banco estaba en su punto más bajo: 277.161 €. Una empresa puede cerrar un buen año y haberlo pasado mal en marzo. Eso no lo dice la cuenta de resultados.»

Fuentes: [Ediciones de HTML Content](https://html-content.com/docs/visual-editions) · [Proyectos de Power BI](https://learn.microsoft.com/en-us/power-bi/developer/projects/projects-overview)
