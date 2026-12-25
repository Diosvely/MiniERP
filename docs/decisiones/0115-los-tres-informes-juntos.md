# ADR 0115 · Los tres informes juntos

- **Fecha:** 2026-12-25
- **Versión:** v1.4.0 (sin migración, pruebas `frontend/tests/together.test.js`)
- **Estado:** aceptada (diseño aprobado por Diosvely con la versión de prueba)

## Contexto

El Balance, la cuenta de resultados y el flujo de efectivo ya se explican en 3D por separado (ADR 0112, 0113 y 0114). Faltaba lo que más
cuesta ver: que hablan de la misma empresa y se tocan en dos sitios, el dinero y el resultado. Diosvely pidió juntarlos y preguntó en qué
parte del ERP irían.

## Decisión

1. **Una pantalla propia, «Los tres informes»,** la primera de Informes y visible en modo Básico. No pertenece a ninguno de los tres, así
   que no es un botón dentro de uno de ellos.
2. **Tres tarjetas y dos uniones.** Cada tarjeta lleva la pregunta que contesta el informe, su cifra y un enlace para abrirlo. Debajo, las
   dos uniones con sus números.
3. **«Ver en 3D» pone los tres en una mesa:** el dinero a la izquierda, el Balance en el centro y los resultados a la derecha, a la misma
   escala. Dos puentes los unen con el Balance: el dinero que queda y el resultado del año.
4. **El Balance explica la diferencia.** Lo que separa el resultado del dinero son los demás bloques del Balance: los de la derecha suman
   y los de la izquierda restan.
5. **«¿Y si…?» con ocho operaciones,** para ver qué informes mueve cada una. Sin impuestos y sin guardar nada.
6. **Un atajo** «Ver los tres juntos» en el último paso del 3D de cada informe.
7. **Ninguna cifra nueva.** Lee `erp.financial_statement` (balance y cuenta de resultados) y `erp.cash_flow_check`, del ejercicio entero.
8. **Si el Balance lleva resultados de otros años,** se suman aparte como «De otros años». Pasa cuando un resultado anterior aún no se ha
   repartido ni llevado a reservas.

## Lo que se descartó

- **Ponerla dentro de «Estados financieros»**, la primera propuesta: el grupo ya tiene cinco pantallas, el máximo del menú
  (`tests/areas.test.js`). Va en un grupo propio, justo encima.
- **Encoger la columna de ingresos y gastos para que quepa:** en una empresa que vende mucho dejaría el Balance sin leerse. Se dibuja
  cortada, con una muesca, y su ficha lo dice.

## Límites

- Los del ADR 0112: hace falta WebGL y, con «reducir movimiento», no hay animaciones.
- Siempre es el ejercicio entero: no se puede elegir otra fecha, porque los tres informes tienen que hablar del mismo periodo.

## Cómo explicarlo

«El flujo de efectivo cuenta qué ha pasado con el dinero; la cuenta de resultados, si se ha ganado. El Balance es la foto del último día y
los une: en un lado está el dinero que queda y en el otro lo que se ha ganado. Si las dos cifras no coinciden, el motivo está en los demás
bloques del Balance.»
