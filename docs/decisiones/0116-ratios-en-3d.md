# ADR 0116 · Los ratios en 3D

- **Fecha:** 2026-12-25
- **Versión:** v1.5.0 (sin migración, pruebas `frontend/tests/ratios3d.test.js`)
- **Estado:** aceptada (diseño aprobado por Diosvely con la versión de prueba)

## Contexto

Con el Balance, la cuenta de resultados, el flujo de efectivo y los tres juntos ya en 3D (ADR 0112 a 0115), Diosvely pidió seguir con los
ratios. La pantalla enseña 21, cada uno con su fórmula. Lo que cuesta no es dividir: es saber qué pregunta contesta cada uno.

## Decisión

1. **Cinco preguntas, no 21 fórmulas.** Un muro con una ficha por ratio, en los cinco grupos de la pantalla: ¿puede pagar?, ¿de quién es?,
   ¿gana lo suficiente?, ¿cuánto tarda? y ¿se vuelve dinero?
2. **Un ratio es comparar dos bloques.** Cada pregunta tiene su maqueta: cuántas veces cabe un bloque en otro, cuánto llena un vaso o
   cuántos días mide un carril.
3. **El color es el de la zona de referencia:** verde dentro, ámbar fuera y gris sin zona. Un paso explica que ámbar no es malo: dice dónde
   mirar.
4. **Ninguna cifra nueva.** Las maquetas usan los componentes que ya devuelve `erp.financial_ratios`. Solo el «¿Y si…?» vuelve a dividir,
   con las fórmulas de `erp.ratio_parts`; una prueba compara los 21 con los que da el ERP.
5. **La ficha de cada ratio** enseña su pregunta, la cuenta con las cifras de la empresa, su zona y el año anterior.
6. **«¿Y si…?» con ocho operaciones,** sin impuestos y sin guardar nada. Se adelantan las fichas cuyo valor escrito cambia.
7. **Lo que no se puede calcular se dice.** Sin ventas, sin beneficio o con patrimonio negativo, el ratio queda «Sin datos». Los pasos que
   no tienen nada que contar no salen.

## Lo que se descartó

- **Un paso por ratio:** 21 pasos no se ven enteros y se pierde lo importante, que son las preguntas.
- **Dibujar los importes a una sola escala:** un supermercado vende seis veces lo que tiene. Cada maqueta tiene su escala; la rotación,
  si hace falta, la suya.

## Límites

- Los del ADR 0112: hace falta WebGL y, con «reducir movimiento», no hay animaciones.
- La pantalla de Ratios sigue siendo solo del modo Auditor.
- Los periodos medios usan saldos de cierre. Más de 365 días de pago quiere decir que se debe a proveedores más de lo comprado en el año; la
  vista lo explica y, si el carril no cabe, lo corta. El plazo máximo de pago es de 60 días (art. 4 de la Ley 3/2004).
- En el móvil el muro no cabe entero: se desliza de una pregunta a otra.

## Cómo explicarlo

«Un ratio es comparar dos cosas. Si tengo 160 y este año vencen 38, la deuda cabe cuatro veces en lo que tengo: eso es la liquidez. Los
demás hacen lo mismo con otros bloques. Por eso no hace falta aprenderse 21 fórmulas, sino cinco preguntas.»
