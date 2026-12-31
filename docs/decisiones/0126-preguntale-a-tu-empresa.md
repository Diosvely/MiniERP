# ADR 0126 · «Pregúntale a tu empresa»: la IA explica, el ERP calcula

- **Fecha:** 2026-12-28
- **Versión:** v1.14.0 (migración `0151_ask_your_company.sql`, fase 133, `frontend/functions/api/chat.js`)
- **Estado:** aceptada (diseño de Diosvely del 2026-12-28). Ampliada por la [ADR 0128](0128-el-chat-lee-los-departamentos.md). La D4 cambia con la [ADR 0129](0129-elegir-el-modelo-de-lopi.md): el modelo se elige de una lista

El número 0125 es del informe de Power BI sobre Fabric (v1.13.1).

## Contexto

El Tutor propone asientos y el Analista comenta un ejercicio. Faltaba lo más natural: preguntar con palabras propias y que la respuesta salga de las cuentas de la empresa. El riesgo es conocido: un modelo
de lenguaje escribe muy bien cifras que no existen.

**La IA explica, el ERP calcula, el usuario decide.**

## Decisión

| | Decisión |
|---|---|
| D1 | Una pestaña nueva, «Pregunta», la primera del panel de IA. El Tutor y el Analista no cambian |
| D2 | El modelo no ve la contabilidad: **pide** lo que necesita con herramientas de solo lectura. Una sola puerta, `erp.chat_tool`, que es `stable`: PostgreSQL rechaza cualquier escritura desde ella |
| D3 | Todo con la sesión de quien pregunta (`erp.can_read` y `erp.ai_allowed`). Sin claves secretas |
| D4 | Modelo `@cf/openai/gpt-oss-120b` (variable `CHAT_MODEL`), con el proveedor en un archivo aparte |
| D5 | Una pregunta gasta una consulta de la cuota diaria, use las herramientas que use. Si el modelo falla, se devuelve |
| D6 | Como mucho cuatro vueltas de herramientas. Después contesta con lo que tenga y dice qué le ha faltado |
| D7 | La conversación no se guarda: vive en la pestaña del navegador (últimas 20). En el registro de Cloudflare, solo herramientas, tiempos y errores; nunca el texto |
| D8 | La respuesta llega por trozos, con avisos de lo que se está consultando |
| D9 | Formato limitado: negrita, cursiva, listas, tablas pequeñas y enlaces a una lista cerrada de pantallas. Nunca HTML del modelo |
| D10 | Aviso fijo, sin consejo definitivo y sin tipos, plazos, casillas, artículos ni números de norma de memoria |

## Cómo funciona

1. La función comprueba la petición y el permiso. Hasta aquí no se gasta nada.
2. El modelo recibe las instrucciones, la conversación y la lista de herramientas, y pide lo que le hace falta.
3. `erp.chat_tool` contesta con las mismas funciones que usan las pantallas: por eso la cifra del chat y la de la pantalla son la misma.
4. El modelo escribe la respuesta. Debajo salen las fuentes, con el enlace a cada pantalla.

Las herramientas: `explicar_cuenta`, `saldo_cuenta`, `mayor_cuenta`, `estado_financiero`, `ratios`, `flash_del_dia`, `buscar_asientos` y `abrir_pantalla`. La última no toca la base: se resuelve contra la lista cerrada
(`functions/_shared/chatScreens.js`), que también usa la web para decidir qué es un enlace.

- **Lo que manda el modelo no es de fiar.** La base comprueba cuenta, fechas, límites y textos, y contesta con un error que el modelo puede corregir.
- **Los datos no dan órdenes.** El concepto de un asiento lo escribe una persona y puede traer cualquier frase. Aunque el modelo hiciera caso, no tiene ninguna herramienta que escriba.
- **`buscar_asientos` no llama a `erp.entries_list`.** Da lo mismo (lo comprueba la fase 133), pero filtra antes de sumar: con 43.000 asientos, la lista entera tardaba 3,7 segundos y así tarda menos de 0,1.
- **Un ejercicio cerrado se explica.** Tras el cierre, los ingresos y los gastos están a cero. La herramienta lo dice, para que el modelo no conteste «no has vendido nada».

## Alternativas descartadas

- **Darle al modelo el balance entero al empezar.** Gasta más, se queda corto en cuanto se pregunta por un movimiento, y con todas las cifras delante es más fácil que sume por su cuenta.
- **`runWithTools`, de Cloudflare.** Hace el bucle por dentro. Aquí hace falta contar las vueltas, avisar de cada consulta y poder cambiar de proveedor.
- **Guardar las conversaciones.** Serían datos personales en potencia y otra tabla que proteger. No hace falta para aprender.
- **Empezar con Claude.** Necesita una clave de pago. El proveedor está aparte para poder probarlo más adelante.
- **Herramientas que escriban.** Para eso está el Tutor: propone, el ERP comprueba y tú contabilizas.
- **Un modelo de respaldo sin herramientas.** Contestaría sin mirar las cuentas, que es justo lo que se quiere evitar. Si falla, se dice.

## Consecuencias y límites

- **La cuota gratuita manda.** Con las tarifas de Cloudflare de diciembre de 2026, 10.000 neuronas al día dan para unas 25 o 30 preguntas (cálculo aproximado), a repartir con el Tutor y el Analista.
- **Que una cifra salga del ERP no asegura que el modelo la copie bien.** Por eso cada respuesta lleva sus fuentes, y hay una batería de 22 preguntas con nota (`docs/ia/preguntas-chat.md`).
- El chat mira lo contabilizado. Los asientos en edición, aunque la pantalla esté en simulación, no cuentan.
- Las fichas de las cuentas están pendientes de validar por Diosvely, y la respuesta lo dice.
- No hay herramienta para la liquidación del IGIC o el IVA ni para los tipos. Se puede decir lo que hay en la 4750, la 477 y la 472, y poco más.
- Las rutas de los informes admiten ya el año o el día y `3d` (`balance/2026-06-30/3d`), para poder enlazarlos.

## Cómo explicarlo

> «Es como tener al lado a una persona muy buena explicando, pero a la que no dejo hacer cuentas de cabeza. Cuando le preguntas cuánto hay en el banco, no lo sabe: se levanta, abre el libro mayor, lo lee y te lo
> cuenta con palabras normales. Y te dice en qué página lo ha visto, para que lo compruebes.
>
> No tiene bolígrafo: puede mirar los libros, pero no escribir en ellos. Eso no depende de que se porte bien. La función que usa está declarada de solo lectura y la base de datos no la deja.
>
> Y si le preguntas si te conviene pedir un préstamo, te explica cómo se ve en las cuentas y ahí se para. La decisión es tuya y, en una empresa de verdad, de tu asesor contigo.»

## Fuentes

[Llamadas a funciones en Workers AI](https://developers.cloudflare.com/workers-ai/features/function-calling/) · [gpt-oss-120b](https://developers.cloudflare.com/workers-ai/models/gpt-oss-120b/) ·
[tarifas de Workers AI](https://developers.cloudflare.com/workers-ai/platform/pricing/) · [volatilidad de las funciones en PostgreSQL](https://www.postgresql.org/docs/current/xfunc-volatility.html)
