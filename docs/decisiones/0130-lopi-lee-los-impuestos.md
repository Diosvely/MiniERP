# ADR 0130 · Lopi lee los impuestos ya calculados, con un freno y un marcador

- **Fecha:** 2026-12-31
- **Versión:** v1.20.0 (migración 0154; `frontend/functions/_shared/taxBrake.js`, `scripts/evaluar-chat.mjs`)
- **Estado:** aceptada (encargo de Diosvely del 2026-12-31). Completa la [ADR 0126](0126-preguntale-a-tu-empresa.md) y la [ADR 0129](0129-elegir-el-modelo-de-lopi.md)

## Contexto

A «¿cuánto debo a Hacienda?», un modelo contestó con lo movido en la 477, que no es una deuda. Las instrucciones no bastan: el modelo tenía que elegir la cuenta, leer un saldo e interpretarlo. El ERP ya sabe la respuesta entera.

## Decisión

1. **Una consulta nueva, `impuestos`.** Da la deuda con Hacienda por impuesto, periodo y último día; qué está pagado; las liquidaciones; el trimestre a medias; lo que falta por liquidar y el impuesto sobre beneficios. Trae la respuesta corta ya
   redactada. No calcula impuestos: ordena saldos, liquidaciones y cálculos que ya existían.
2. **Se lee antes de empezar.** Si la pregunta es de impuestos, el servidor le da esos datos al modelo. No depende de que se acuerde de pedirlos.
3. **Un freno en el servidor.** En una pregunta de impuestos, la respuesta espera hasta comprobar que cada cifra la ha dado el ERP o la ha escrito el usuario. Si no, el modelo la repite una vez. Si insiste, no se enseña: Lopi dice que no lo sabe,
   da lo que sí tiene el ERP y recomienda consultar a un asesor. En las demás preguntas solo se quita la línea con la cifra de impuestos inventada.
4. **Un marcador en tanto por ciento.** Cada pregunta se hace tres veces. Se cuentan los aciertos por modelo, por tema y por pregunta. Una respuesta frenada no es un acierto.
5. **El objetivo es 85 % en total y 90 % en trampas y fiscales.** Diosvely acepta que no llegue al 100 %. Las cifras del objetivo son una propuesta y se pueden cambiar en `GOAL`.

## Los plazos

| Modelo | Último día | Fuente |
|---|---|---|
| 420 (IGIC) | 20 de abril, julio y octubre; el 4.º trimestre, todo enero | [Agencia Tributaria Canaria](https://www3.gobiernodecanarias.org/tributos/atc/w/modelo-420) |
| 303 (IVA) | 20 de abril, julio y octubre; el 4.º trimestre, 30 de enero | [Agencia Tributaria, manual de IVA](https://sede.agenciatributaria.gob.es/Sede/ayuda/manuales-videos-folletos/manuales-practicos/manual-iva-2026/capitulo-08-gestion-iva/autoliquidaciones-iva/plazos-presentacion.html) |
| 111 y 115 (retenciones) | 20 de abril, julio, octubre y enero | [Agencia Tributaria, calendario](https://sede.agenciatributaria.gob.es/Sede/ayuda/calendario-contribuyente/calendario-contribuyente-2026/plazos-presentacion-autoliquidaciones-domiciliacion-bancaria.html) |
| 200 (Sociedades) | 25 días después de los 6 meses del cierre | Art. 124 de la Ley 27/2014 |

Consultados el 31-12-2026. Con esto hay fuente para el AF-53, el plazo del IGIC del 4.º trimestre. **La previsión de tesorería y el presupuesto no se han tocado:** la previsión usa el 30 de enero también para las retenciones y el IGIC, y el
presupuesto, el 20 de enero para el IGIC. Hay que corregirlos aparte.

## Alternativas descartadas

- **Entrenar un modelo propio.** Aprendería a hablar de impuestos, no las cifras de esta empresa, que cambian cada día.
- **Que el modelo sume saldos.** Es justo lo que falla.
- **Fichas de normativa** (tipos, plazos y reglas con su fuente). Útiles, pero cada ficha la tiene que validar una persona. Quedan para después.

## Consecuencias y límites

- **El freno mira de dónde sale una cifra, no si está bien explicada.** Un importe del ERP puesto en el sitio que no es pasa el freno. Para eso está el marcador.
- El freno no comprueba las fechas ni las cifras escritas con letras.
- Las respuestas de impuestos aparecen de golpe, no palabra a palabra, y las que se repiten gastan más cuota.
- Los plazos son los de quien presenta por trimestres y sin domiciliar. Si el último día es inhábil, pasa al siguiente hábil: el ERP lo dice, pero no lo calcula.
- Lo pagado se descuenta de lo más antiguo, como en la previsión de tesorería. Si se pagó otro periodo, el reparto cambia, pero el total no.
- Los porcentajes son de 28 preguntas concretas. No dicen cuánto acertaría Lopi con otras.

## Cómo explicarlo

> «Mi asistente se equivocaba con los impuestos porque le pedía que interpretara cuentas. Hice dos cosas. Primero, le di la respuesta ya calculada por el ERP. Segundo, puse un control: ninguna cifra de impuestos sale en pantalla si no viene del
> sistema.
>
> Y no digo que acierte siempre. Le paso el mismo examen varias veces y sé en qué porcentaje acierta cada tema.»
