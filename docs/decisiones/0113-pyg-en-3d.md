# ADR 0113 · La cuenta de resultados en 3D

- **Fecha:** 2026-12-25
- **Versión:** v1.2.0 (sin migración, pruebas `frontend/tests/pyg3d.test.js`)
- **Estado:** aceptada (diseño aprobado por Diosvely con la versión de prueba)

## Contexto

El Balance ya se puede ver en 3D (ADR 0112) y Diosvely pidió seguir con la cuenta de resultados. Quien empieza ve una lista de
ingresos y gastos, pero no siempre entiende por qué una empresa que vende mucho puede ganar poco.

## Decisión

1. **Una escalera, no dos torres.** La cuenta de resultados es un recorrido: la torre de las ventas avanza y en cada parada le quitan
   (rojo) o le ponen (verde) un trozo. Lo que llega al final es el resultado.
2. **Las paradas son las de la cascada del informe** (ADR 0067): ventas, aprovisionamientos, personal, otros gastos, amortización, otras
   de explotación, resultado financiero e impuesto. Las que no tienen importe no salen.
3. **Bajo cero se ve.** Si los gastos superan a los ingresos, una plancha de cristal marca el cero y lo que falta cuelga por debajo.
4. **Ninguna cifra nueva.** Lee `erp.financial_statement` en el modelo PYMES, al mismo periodo y con la misma simulación que la pantalla.
   Solo llevan el nombre de un subtotal del informe los niveles que lo son; el resto se llama «Va quedando».
5. **Las frases dependen de las cifras.** Si hay beneficio y no hay impuesto sobre beneficios contabilizado, avisa de que el resultado
   bajará cuando se registre.
6. **«¿Y si…?» con tres mandos:** el precio (mismas unidades), el gasto que más pesa entre género y personal, y un gasto nuevo. El
   impuesto mantiene la proporción que tiene hoy sobre el resultado antes de impuestos y, con pérdidas, es cero: es una simplificación
   para aprender, no el cálculo del impuesto. No guarda nada.
7. **Lo común, en un solo sitio.** La ventana, los pasos, la cámara y las luces del Balance pasan a piezas compartidas
   (`components/Scene3D.jsx`, `scene3d/stage.js`). Three.js se descarga una vez para los dos informes.

## Lo que se descartó

- **Una parada por cada partida del modelo:** son 18 y casi todas suelen ir vacías. Las menos frecuentes van juntas y la ficha las detalla.
- **Comparar con el año anterior:** ya lo hace la cascada del informe. Aquí se explica un periodo.

## Límites

- Los del ADR 0112: hace falta WebGL y, con «reducir movimiento», no hay animaciones.
- En el móvil, al ver la escalera entera solo se rotulan las ventas, la parada que más pesa y el resultado. Las demás se explican al
  tocarlas en los pasos anteriores.

## Cómo explicarlo

«Imagina que las ventas son una torre. En cada parada alguien se lleva un trozo: los proveedores, el equipo, el alquiler, el desgaste de
las máquinas, el banco y Hacienda. Lo que llega al final es lo que gana la empresa. Si la torre se acaba antes, pierde dinero.»
