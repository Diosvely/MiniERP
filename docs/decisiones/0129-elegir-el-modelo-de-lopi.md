# ADR 0129 · Elegir el modelo de Lopi y compararlos con la misma prueba

- **Fecha:** 2026-12-31
- **Versión:** v1.19.0 (sin migración; `frontend/functions/_shared/chatModels.js`, `scripts/evaluar-chat.mjs`)
- **Estado:** aceptada (encargo de Diosvely del 2026-12-31). Cambia la D4 de la [ADR 0126](0126-preguntale-a-tu-empresa.md)

## Contexto

Lopi usaba un solo modelo, GPT-OSS 120B, y la cuota diaria de Cloudflare da para unas 25 preguntas. Hay modelos abiertos que gastan menos, pero gastar menos no es acertar más: Lopi tiene que pedir bien los datos y copiar las
cifras sin errores.

## Decisión

1. **Un selector con tres modelos.** El de siempre sigue siendo el que sale al empezar. La elección se recuerda en el navegador, y cada respuesta dice qué modelo la ha escrito.
2. **La lista es cerrada y la comprueba el servidor.** La web manda una clave (`glm`), no el nombre del modelo. Lo que no está en la lista se rechaza antes de gastar nada. La variable `CHAT_MODEL` desaparece.
3. **Todos con las mismas reglas:** las mismas instrucciones, las mismas consultas de solo lectura y la misma temperatura. Solo cambia lo que cada modelo necesita para funcionar.
4. **La misma batería para los tres.** El guion hace las 23 preguntas a cada uno, guarda lo hecho y sigue otro día si se acaba la cuota. Al final sale una tabla con aciertos, segundos y gasto medido, no supuesto.
5. **El de siempre no se cambia hasta tener esa tabla.** Para sustituirlo hay que llegar a 20 de 23, con las dos trampas y las dos fiscales bien.

| Modelo | Neuronas por millón de tokens (entrada / salida) | Preguntas al día, cálculo aproximado |
|---|---|---|
| GPT-OSS 120B | 31.818 / 68.182 | 25 |
| GLM 4.7 Flash | 5.500 / 36.400 | 109 |
| Qwen3.8 27B | 40.909 / 290.909 | 14 |

El cálculo supone 10.000 tokens de entrada y 1.000 de salida por pregunta, y las 10.000 neuronas del día solo para Lopi. Tarifas consultadas el 31-12-2026.

## Alternativas descartadas

- **Qwen3 30B.** Era el segundo candidato, por lo poco que gasta. Cloudflare lo retiró el 20-11-2026: contesta con un error, aunque siga en la página de tarifas.
- **Los modelos más nuevos** (DeepSeek V4.1, GLM 5.3). En Cloudflare exigen un plan de pago.
- **Llamar a la API de cada empresa.** Hace falta una clave de pago y las preguntas saldrían a otro proveedor. Aquí el modelo lo ejecuta Cloudflare.
- **Cambiar solo de modelo si uno falla.** Quien pregunta tiene que saber quién contesta. Si falla, se dice y se devuelve la consulta.

## Consecuencias y límites

- La cuota es de la cuenta entera: lo que gasta un modelo se lo quita a los demás, al Tutor y al Analista.
- Cloudflare retira modelos con pocas semanas de aviso. Si pasa, Lopi lo dice y pide elegir otro.
- La batería mide si las cifras y las consultas son correctas. Si la explicación es clara lo juzga una persona.
- Que los modelos nuevos funcionan de verdad con Lopi está **pendiente de comprobar** con la batería: la documentación dice que saben usar herramientas, y las pruebas automáticas usan un modelo de mentira.

## Cómo explicarlo

> «Tenía un ayudante bueno, pero solo podía hacerle unas 25 preguntas al día. Encontré a otros dos. En vez de quedarme con el más barato, les puse el mismo examen a los tres: 23 preguntas sobre la misma empresa, con la
> respuesta correcta sacada del ERP.
>
> En contabilidad, un ayudante que contesta el cuádruple pero se equivoca en los importes no sale más barato. Por eso primero miro si aprueba y después cuánto cuesta.»

## Fuentes

[Tarifas de Workers AI](https://developers.cloudflare.com/workers-ai/platform/pricing/) · [cambios y modelos retirados](https://developers.cloudflare.com/changelog/product/workers-ai/) ·
[GLM 4.7 Flash](https://developers.cloudflare.com/workers-ai/models/glm-4.7-flash/) · [Qwen3.8 27B](https://developers.cloudflare.com/workers-ai/models/qwen3.8-27b/) ·
[Qwen3 30B, retirado](https://developers.cloudflare.com/workers-ai/models/qwen3-30b-a3b-fp8/)
