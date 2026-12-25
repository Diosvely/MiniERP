# ADR 0114 · El flujo de efectivo en 3D

- **Fecha:** 2026-12-25
- **Versión:** v1.3.0 (sin migración, pruebas `frontend/tests/cash3d.test.js`)
- **Estado:** aceptada (diseño aprobado por Diosvely con la versión de prueba)

## Contexto

Tras el Balance (ADR 0112) y la cuenta de resultados (ADR 0113), Diosvely pidió seguir con el flujo de efectivo y preguntó cómo se
enseñarían el método directo y el indirecto. Es el informe que más cuesta: responde a por qué una empresa gana y no tiene dinero, y tiene
dos maneras de contarlo que solo se diferencian en las actividades de explotación.

## Decisión

1. **Un depósito con tres tuberías.** El nivel es el dinero de banco y caja. Las tuberías son explotación («negocio»), inversión y
   financiación. El depósito es el mismo para los dos métodos, porque el total es el mismo.
2. **Dos escaleras para el negocio.** El directo va de lo cobrado a los clientes a lo que queda después de pagar. El indirecto va del
   resultado antes de impuestos al dinero, quitando lo que no es dinero y lo pendiente de cobrar o pagar.
3. **Un botón «Directo / Indirecto / Los dos métodos».** En «Los dos métodos» las escaleras se miran, a la misma escala, y sus finales
   quedan juntos para comparar la altura.
4. **Si no coinciden, se explica.** Un asiento que no mueve dinero (un leasing, un cambio de criterio del almacén) puede cambiar una
   actividad en el indirecto y no en el directo. La vista enseña las dos cifras, el asiento que detecta el ERP y que el total es el mismo.
5. **Ninguna cifra nueva.** Lee `erp.cash_flow_statement` con los dos métodos y `erp.cash_flow_check`, con el ejercicio y la simulación
   de la pantalla. Las tuberías llevan las cifras del método elegido en ella.
6. **«¿Y si…?» con seis operaciones:** cobrar tarde, comprar una máquina, pedir y devolver un préstamo, pagar más tarde y cobrar un
   servicio al momento. Solo la última cambia también el beneficio. Sin impuestos y sin guardar nada.
7. **La escalera, en una pieza común** (`scene3d/stairs.js`) con la de la cuenta de resultados.

## Lo que se descartó

- **El directo como grifos que se abren sobre el depósito**, la primera idea: no se podía comparar con la escalera del indirecto.
- **Enseñar un solo método, el de la pantalla:** lo que ayuda a entenderlos es verlos llegar al mismo sitio.

## Límites

- Los del ADR 0112: hace falta WebGL y, con «reducir movimiento», no hay animaciones.
- En el móvil, «Los dos métodos» enseña el centro, donde acaban las escaleras. Cada una se ve entera en su paso.

## Cómo explicarlo

«Imagina un depósito con tres tuberías: el negocio, las inversiones y los socios y bancos. El método directo mira el extracto del banco: qué
ha entrado y qué ha salido. El indirecto empieza en el beneficio y busca por qué no es dinero. Son dos caminos al mismo sitio.»
