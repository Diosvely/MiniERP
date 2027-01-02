# ADR 0139 · Las operaciones con Europa se declaran en su fecha, y el 349 por sus periodos reales

- **Fecha:** 2027-01-02
- **Versión:** v1.21.8 (migración 0163)
- **Estado:** aceptada. Diosvely aprobó todos los cambios el 2027-01-02

## Contexto

La auditoría externa 04C revisó los territorios y el modelo 349. La 19A revisó el conjunto. Lo que se reprodujo:

| Caso | Qué pasaba |
|---|---|
| 51.000 € de entregas entre enero y febrero | El ERP solo decía «mensual». No había forma de sacar la declaración de enero y febrero juntos |
| Dos abonos de 1.000 y 2.000 sobre 20.000 | La segunda rectificación decía 18.000. Son 17.000 |
| Un abono posterior que baja de 50.000 € | El periodo volvía a ser trimestral, aunque el límite ya se había pasado |
| Entrega a un cliente sin NIF-IVA | Se registraba exenta |
| Balance con dos resultados sin aplicar | Una sola cifra, que no era la de la cuenta de resultados |
| Partida esperada que la empresa no tiene | El control interno decía «correcto» |

Al contrastarla aparecieron dos errores que la auditoría no traía:

- **El anticipo de bienes intracomunitario se declaraba al cobrarlo o pagarlo.** La ley lo excluye.
- **La entrega de bienes se declaraba el día del envío.** Esto corrige la v1.21.3 (ADR 0134), que aplicaba a todo la fecha de la operación.

## Decisión

1. **El 349 tiene tres clases de periodo**: trimestre, mes, y los dos primeros meses juntos («trimestre truncado»). Depende de en qué mes se pasan los 50.000 € de entregas y servicios, y de los cuatro trimestres anteriores (RD 1624/1992, art. 81). El límite se mira sin restar rectificaciones posteriores.
2. **Una rectificación lleva el nuevo total**: lo declarado menos todo lo rectificado hasta ese periodo.
3. **La entrega de bienes se declara el día 15 del mes siguiente al envío**, o en la fecha de la factura si es anterior (Ley 37/1992, art. 75.Uno.8.º). La venta sigue en la contabilidad el día de la entrega.
4. **El anticipo de bienes no se declara** (arts. 75.Dos y 76). Espera a la factura final, que declara la base entera. El anticipo de un servicio sí se declara. La factura guarda cuál de los dos es.
5. **Sin NIF-IVA no hay entrega exenta de bienes** (art. 25). El ERP la bloquea. En compras y servicios solo avisa.
6. **Bienes o servicios sale de la cuenta.** Un descuento sigue a la operación que corrige.
7. **La partida VII se desglosa**: del ejercicio, y de ejercicios anteriores sin aplicar. No cambia de sitio, y Lopi recibe las dos cifras.
8. **Los controles internos distinguen «no existe» de cero**, y una venta cobrada en el acto ya no salta como error.
9. **No se propone la inversión del sujeto pasivo para mercancía en Canarias**: entra por una importación. Para servicios se sigue proponiendo.

## Alternativas descartadas

- **Avisar sin bloquear la entrega sin NIF-IVA.** Tenerlo es condición de la exención, no un trámite.
- **Consultar VIES desde el ERP.** Depende de un servicio externo. Se comprueba la forma, y la pantalla dice que hay que mirarlo allí.
- **Pasar el resultado anterior a la partida V.** Lo decide la junta con un asiento, no un informe.
- **Recalcular los anticipos ya registrados.** Pueden estar declarados. Una consulta de solo lectura dice cuáles son.

## Consecuencias y límites

- Lo ya registrado no cambia de asiento ni de importe. Las entregas de bienes ya registradas con fecha de operación sí pueden cambiar de periodo en el 303 y en el 349. Hay que compararlas con lo presentado.
- Los anticipos de bienes anteriores a esta versión siguen como se declararon.
- No se hacen operaciones triangulares ni ventas en consigna.
- En la prorrata, una operación no sujeta cuenta siempre como si diera derecho a deducir. La pantalla lo dice.
- Las instrucciones del 349 solo ponen el ejemplo de una rectificación. Para la segunda se aplica el mismo criterio y se avisa de que hay que comprobarlo.
- Falta confirmar la casilla 103 del 390 de 2026.

## Cómo explicarlo

> «Una empresa vende conservas a Alemania. Si en febrero pasa de 50.000 €, ya no puede esperar a abril: declara enero y febrero juntos, y marzo aparte. El programa decía “mensual” y te dejaba solo.
>
> La fecha también tiene truco. Si envías el 28 de junio y facturas el 5 de julio, la venta es de junio en tu contabilidad, pero en los modelos va a julio. Son dos preguntas distintas: cuándo gané el dinero y cuándo lo declaro.
>
> Este segundo fallo no venía en la auditoría. Lo habíamos metido nosotros cinco versiones antes, al aplicar una regla buena a un caso que tiene la suya.»
