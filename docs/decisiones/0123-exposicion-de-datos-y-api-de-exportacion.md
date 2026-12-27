# ADR 0123 · Política de exposición de datos y API pública de exportación

- **Fecha:** 2026-12-27
- **Versión:** v1.12.0 (migración `0148_public_export_api.sql`, pruebas `test_fase132` y `frontend/tests/exportApi.test.js`)
- **Estado:** aceptada (diseño de Diosvely). La entrada de la pasarela cambia respecto al diseño; Diosvely la aprobó el 2026-12-27

## Contexto

Hasta ahora la única salida de datos era Power BI: entra directamente en la base de datos con el usuario `powerbi_reader` y lee el esquema `bi` (ADR 0050). Funciona, pero la herramienta
depende de cómo son las vistas por dentro, hay una contraseña de la base de datos fuera de casa y nadie sabe quién leyó qué.

Lo siguiente es llevar los datos a Microsoft Fabric. Antes hace falta una puerta con reglas.

## Las cinco reglas

1. **Nada externo toca la base de datos.** Entra por la API.
2. **Lo que sale está en un contrato.** Si no está en `erp.export_contract`, no sale.
3. **Cada uno con su clave,** con permisos, fecha de caducidad y un registro de cada uso.
4. **Solo empresas demo y datos ficticios,** y la respuesta lo dice.
5. **El contrato no se rompe.** Añadir es libre; quitar o cambiar exige una versión nueva.

## Decisión

| | Decisión |
|---|---|
| D1 | Se sirven las vistas `bi` que ya existen, más `dim_ejercicio`. Las que lee Power BI no cambian |
| D2 | Ni `service_role` ni permisos para `anon`. Cloudflare entra como un usuario normal, la **pasarela** |
| D3 | **Doble llave:** la sesión de la pasarela y la clave de exportación. Una sola no abre |
| D4 | De la clave solo se guarda su huella SHA-256. Tiene permisos por entidad y empresa, caduca, se revoca y deja rastro |
| D5 | Solo empresas demo, nunca temporales. Cada respuesta lleva `"datos_ficticios": true` |
| D6 | El contrato es una tabla: entidad, vista, columnas en orden y orden de las páginas. Lo que llega en la petición nunca entra en el SQL |
| D7 | `fact_apuntes` se carga por incrementos, con registro de borrados. Lo demás es una foto |
| D8 | Páginas con un cursor opaco y 5.000 filas como mucho |
| D9 | Las claves se crean y se revocan en el SQL Editor. Sin pantalla |
| D10 | `powerbi_reader` sigue vivo hasta la v1.13.0 |
| D11 | Se llama «Mini ERP · API de exportación v1» |

## Lo que cambió al construirlo

- **La pasarela no entra con contraseña.** El diseño guardaba su correo y su contraseña en Cloudflare. No puede funcionar: Supabase pide el CAPTCHA al entrar con contraseña (v0.28.0) y un
  servidor no lo resuelve. Renovar una sesión abierta no lo pide. Así que Diosvely entra una vez, guarda el *refresh token* en un almacén KV y la función lo renueva. La ventaja: en
  Cloudflare no hay ninguna contraseña. El coste: si la sesión se anula, hay que repetir el paso a mano.
- **Las puertas devuelven los errores, no los lanzan.** Una excepción desharía también la línea del registro, y los intentos fallidos son justo los que interesa guardar.
- **Hay un código más,** `gateway_unavailable` (503): la clave está bien, pero la pasarela no puede entrar. Sin él parecería un fallo de quien pregunta.
- **Un parámetro mal escrito es un error.** Quien escriba `modifed_since` no debe recibir todo el histórico creyendo que es lo nuevo.
- **Las vistas de control se calculan por empresa.** Las de Power BI calculan todas las demo antes de filtrar, y en Supabase se acercarían a los 8 segundos. Hay cinco funciones que dan lo
  mismo para una empresa y un ejercicio, y la prueba compara las dos. La de `fact_saldos_mes` llegó en la v1.12.1: sin ella, `/control` se pasaba del límite en Supabase.
- **Los borrados y el registro se guardan 400 días.** Una marca más antigua recibe un error, no una respuesta incompleta.
- **El registro no se puede inundar.** Los rechazos sin clave se apuntan, como mucho, 60 veces por minuto.

## Alternativas descartadas

- **`service_role` en Cloudflare.** Se salta toda la seguridad por filas. Si se filtra, se pierde todo.
- **Dar permiso a `anon` sobre una función.** Rompe la regla «sin sesión, nada» y deja que cualquiera pruebe claves contra la base de datos sin pasar por Cloudflare.
- **Publicar `bi` en la API de Supabase.** Expone las vistas tal como son: cambiar una rompería a quien la lea.
- **Hyperdrive con un usuario propio de la base de datos.** Es buena opción y puede llegar más adelante. Hoy añade otra pieza y otra contraseña.
- **Exportar CSV desde la web.** Obliga a una persona a pulsar un botón y no sabe de incrementos ni de borrados.
- **OData o GraphQL.** Dejan que quien pregunta invente la consulta. Aquí interesa lo contrario: una carta corta.

## La retirada de `powerbi_reader`

1. **v1.12.0:** conviven. Power BI sigue igual.
2. **v1.13.0:** Fabric se alimenta de la API, y el informe lee de Fabric.
3. Cuando los dos den las mismas cifras, se quita el acceso de `powerbi_reader` y su contraseña. El esquema `bi` se queda: es de donde lee la API.

## Consecuencias

- Una vista de `bi` se puede cambiar por dentro sin avisar a nadie, mientras dé las mismas columnas. La fase 132 comprueba que el contrato y las vistas coinciden.
- `anon` sigue sin ejecutar nada. Una sesión cualquiera puede llamar a las cuatro puertas y recibe `not_gateway`.
- El KV guarda la sesión de la pasarela. Quien lo lea puede entrar como ese usuario, pero sin una clave no saca nada por la API. Cómo anularla está en la guía.
- La API no es para una página web de otro dominio: no lleva CORS, porque la clave acabaría a la vista en el navegador.

## Pendiente

- Qué empresas publica como demo y si tiene acceso a Fabric (v1.13.0).

## Cómo explicarlo

> «Un ERP no deja que los demás abran sus tablas. En Business Central se publican páginas y consultas como API; en Dataverse se usa su Web API o el enlace con Fabric; en SAP se publican
> servicios OData sobre vistas CDS. Yo hice lo mismo en pequeño.
>
> Piensa en un hotel. La base de datos es la cocina, la API es la recepción y el contrato es la carta. El cliente pide en recepción lo que está en la carta; no entra en la cocina a abrir
> cajones. Así el cocinero puede cambiar los cajones de sitio sin que el cliente se entere.
>
> Hay doble llave, como en la caja de seguridad de un banco: una la tiene la recepción y otra el cliente. Con una sola no se abre. Cada cliente lleva la suya, con lo que puede pedir y una fecha
> de caducidad, y se apunta cada visita. Eso es mínimo privilegio.
>
> La segunda vez no te llevas todo otra vez, solo lo nuevo. Pero hay una trampa: lo borrado no aparece en lo nuevo. Por eso la API da también la lista de lo que ya no existe.
>
> Y al final se cuadra, como en contabilidad. La API dice cuántos apuntes hay y cuánto suman el debe y el haber. Si lo descargado no da lo mismo, la carga no vale.»

Fuentes: [Business Central, API](https://learn.microsoft.com/dynamics365/business-central/dev-itpro/api-reference/v2.0/) · [Dataverse Web API](https://learn.microsoft.com/power-apps/developer/data-platform/webapi/overview) ·
[Supabase, sesiones](https://supabase.com/docs/guides/auth/sessions) · [Cloudflare Pages, bindings](https://developers.cloudflare.com/pages/functions/bindings/) ·
[OpenAPI 3.1](https://spec.openapis.org/oas/v3.1.0)
