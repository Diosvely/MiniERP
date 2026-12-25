# ADR 0112 · El Balance en 3D

- **Fecha:** 2026-12-25
- **Versión:** v1.1.0 (sin migración, pruebas `frontend/tests/balance3d.test.js`)
- **Estado:** aceptada (diseño aprobado por Diosvely con la versión de prueba)

## Contexto

El Balance es correcto, pero quien empieza no siempre lo entiende: ve una lista de partidas y no por qué los dos lados suman lo
mismo. Diosvely pidió que el informe siga como está y que un botón lo enseñe en 3D, explicado, con los datos de la empresa.

## Decisión

1. **El informe normal no cambia.** «Ver en 3D» abre una vista a pantalla completa, a la misma fecha y con la misma opción de
   simulación.
2. **Ninguna cifra nueva.** La vista llama a `erp.financial_statement`, siempre en el modelo PYMES: los otros dos solo
   recolocan las mismas cuentas. En la web solo se decide qué se dibuja; las reglas contables siguen en SQL.
3. **La altura de un bloque son sus euros.** Abajo va lo corriente de los dos lados, frente a frente, para ver el fondo de maniobra.
4. **Lo negativo es un hueco, no un bloque.** Una pérdida se quita de lo de los socios y se dibuja encima, en rojo. Si el
   patrimonio neto es negativo, el hueco va en el activo: es lo que falta para pagar todas las deudas.
5. **Nombres llanos, con el oficial al lado.** «Dinero en banco y caja», y en su ficha, «VI. Efectivo y otros activos líquidos
   equivalentes».
6. **Las frases dependen de las cifras** y no juzgan de más: un fondo de maniobra negativo puede ser normal en un negocio que cobra
   al momento y paga más tarde, y así se dice.
7. **«¿Y si…?» no guarda nada.** Son operaciones de ejemplo, sin impuestos, sobre una copia en memoria.
8. **Una librería nueva: Three.js** (licencia MIT). Es la excepción a «los gráficos son SVG a mano»: la perspectiva, las sombras y
   el giro no se pueden hacer así con un código razonable. Va en un archivo aparte (unos 150 KB comprimidos) que solo se descarga
   al pulsar el botón. No carga nada de fuera, así que la política de seguridad de la web (CSP) no cambia.

## Lo que se descartó

- **Un vídeo o una imagen fija:** no llevaría las cifras de cada empresa.
- **Sustituir el informe:** el 3D explica; para trabajar hace falta la tabla.
- **Empezar por todos los informes:** primero el Balance. Si funciona, irán la cuenta de resultados, los flujos de efectivo y los ratios.

## Límites

- Hace falta un navegador con gráficos 3D (WebGL). Sin ellos, los pasos y las frases se leen igual, sin la maqueta.
- Con «reducir movimiento» activado en el sistema, no hay animaciones.
- Las partidas de menos del 2,5 % se rotulan juntas si hay varias en la misma masa; al tocarlas sale cada una con su importe.

## Cómo explicarlo

«El balance dice lo mismo dos veces. A la izquierda, lo que la empresa tiene; a la derecha, quién lo ha puesto: los socios o alguien
a quien se le debe. Por eso las dos torres miden igual. Si la empresa pierde dinero, el hueco lo ponen los socios. Y si debe más de lo
que tiene, el hueco aparece al otro lado: es lo que falta para pagar.»
