# ADR 0099 · Cierre y limpieza: pendientes resueltos, código sin avisos y Releases

- **Fecha:** 2026-12-20
- **Versión:** v0.88.0 (migración 0127, pruebas fase 111)
- **Estado:** aceptada (diseño v0.88.0 de 20-12-2026; decisiones del planificador, que Diosvely sigue «hasta que mi
  criterio prevalezca»). Primera de las cuatro últimas versiones de construcción: 0.88 cierre y limpieza, 0.89
  instrumentos financieros, 0.90 inmovilizado completo, leasing y moneda extranjera, 0.91 Power BI y el nombre nuevo.

## Contexto

Después de muchas versiones de funciones nuevas quedaban tres deudas: **pendientes** de criterio abiertos en los
ADR (algunos ya comprobados por Control), **57 avisos** del lint que se arrastraban desde React 19 y **etiquetas** de
versión que se pararon en la v0.44.0. Antes de los últimos módulos, se cierran.

## Decisión

1. **La tesorería del mes (AF-120) sale del plan.** En el caso de las salsas todas las facturas desde enero están sin
   cobrar ni pagar: clientes 217.081,60 € y proveedores 183.218,55 € a 31 de mayo, con el banco quieto en 19.750 €.
   Una tesorería del mes «real» saldría absurda salvo inventando meses de cobros y pagos, y la lección de devengo
   frente a caja ya está en la v0.85 (presupuesto de tesorería). Si un vídeo lo pide, será otra versión, con cobros y
   pagos en el caso.
2. **Pendientes que se cierran:**

   | ID | Decisión | Motivo | Qué cambia |
   |---|---|---|---|
   | **AF-42** | El impuesto diferido sigue al tipo del ejercicio, y se **avisa** en pantalla y en el ADR 0040 | En pymes con tipo estable la diferencia es mínima; calcular el tipo de reversión complica mucho | Texto (`ct.expenseHelp`, ADR 0040) |
   | **AF-45** | **Aviso** `financing_pending` al cerrar el ejercicio con el paso «financiación» pendiente; se acepta con `p_accept_warnings` | Un cierre no debe pasar en silencio por encima de un préstamo sin reclasificar | `erp.year_closing_preview` (0127) y fase 111 |
   | **AF-54** | La previsión de tesorería no incluye los pagos fraccionados del IS (modelo 202): se dice como **límite** | Es honesto y no inventa una estimación | Texto (`fc.intro`, ADR 0070 y 0096) |
   | **AF-55** | Se quita el «pendiente» de la retención del 19 % de los intereses | Control lo comprobó: art. 128.6.a LIS | Texto (ADR 0071) |
   | **AF-59** | Se quitan los «pendiente» de las subcuentas 6653 y 6657 | Son las del cuadro de cuentas del PGC (4.ª parte) | Texto (ADR 0073 y 0074) |
   | **AF-60** | La comisión de devolución repercutida **no lleva IVA** | Es una indemnización (art. 78.Tres.1.º LIVA) | Texto (ADR 0073 y la ayuda de efectos). El IGIC sigue sin comprobar y se dice |
   | **AF-61** | Factoring con recurso devuelto: **430 D / 432 H** (no 4315) | Una factura cedida no es un efecto; si el cobro es dudoso, después va a la 436 como cualquier cliente | `erp.bill_unpaid` y `erp.recover_bill` (0127), fases 91 y 111 |
   | **AF-62** | Se aprueban las fórmulas del ciclo del dinero y se quita el «pendiente» | Son fórmulas de manual, ya avisadas en pantalla | Texto (ADR 0076) |
   | **AF-64** | Periodo medio de pago: la media ponderada sigue como **criterio del ERP**, y se dice que en PYME la Resolución del ICAC usa otra fórmula | Explicarlo enseña más que cambiarlo | Texto (ADR 0077 y `mem.footer`) |
   | **AF-91** | Contrato corto que no llega al mínimo para retener: **0 %**, con la duda escrita en el ADR 0089 | El algoritmo de la AEAT mira antes la exención; queda pendiente de validar con su simulador | Texto (ADR 0089 y la ayuda de la nómina) |
   | **AF-68** | El IGIC de las salsas sigue como **parámetro al 7 %** | Sin comprobar el anexo de la Ley 4/2012; cambiarlo no afecta a costes ni a PyG | Nada (anotado en el ADR 0096) |

   Siguen abiertos porque hace falta leer la norma original (Control lo intentará): AF-24, AF-36, AF-39, AF-52, AF-53,
   H-75 y H-76. Y AF-69 (los textos de la portada), que Diosvely dejó para más adelante.
3. **AF-45 en detalle.** `erp.year_closing_preview` añade el aviso `financing_pending` cuando el paso 9 del checklist
   está pendiente: hay préstamos vivos con intereses sin devengar, sin reclasificar a corto o con una cuota vencida sin
   contabilizar (la misma condición que el paso). El detalle es el número de préstamos vivos. Como cualquier aviso,
   `erp.close_fiscal_year` se para y lo nombra; con `p_accept_warnings` cierra y lo guarda en el cierre.
4. **AF-61 en detalle.** `erp.bill_unpaid_account` decide la cuenta del impagado: la 4315 para letras y pagarés; la
   cuenta del cliente (430) para una factura cedida. La usan el impagado (con la comisión repercutida, también a la
   430) y el cobro posterior (57 D / 430 H). La factura sigue «cobrada con factoring» en las partidas abiertas: la
   deuda que vuelve se ve en el mayor del cliente.
5. **Código sin avisos (de 57 a 0), sin cambiar el comportamiento:**
   - **Cargas de datos** (la mayoría): cada pantalla **lee** (una función que solo pide los datos) y **enseña** (otra que
     pone el estado), y `load = () => leer().then(enseñar)`. El efecto solo pone en marcha la lectura; el estado cambia
     cuando llegan los datos, como antes.
   - **Reinicios al cambiar algo** (borrar un mensaje, plegar un detalle, vaciar el formulario, marcar «cargando»):
     **estado derivado** al pintar, guardando lo que se pidió la última vez; si cambia, se reinicia en ese mismo render
     (el patrón de la documentación de React, sin efecto).
   - **El cursor del asiento**: se recuerda en una ref qué destino ya se enfocó, en lugar de borrarlo con otro render.
   - **Dependencias de efectos** (21): se completan o se justifican en su línea con `-- motivo`; nunca en bloque.
   - **Menores:** la clave del CAPTCHA pasa a `src/captcha.js` (Turnstile.jsx solo exporta el componente) y se quita
     una directiva que sobraba.
   - `npm run lint` lleva `--max-warnings 0`: la CI falla con cualquier aviso. `tests/lint.test.js` lo comprueba y
     comprueba que ninguna regla se desactiva en bloque.
6. **Etiquetas y Releases (MP-C2).** `scripts/crear-releases.sh` crea la etiqueta y la Release de cada versión del
   CHANGELOG desde la v0.45.0, sobre su commit de fusión en main (el primero que añade su apartado) y con ese apartado
   como texto; salta las que ya existen y deja como «Latest» la más alta. La sesión de Claude Code no puede crear
   Releases, así que lo lanza el flujo manual **«Releases»** de GitHub Actions (Actions → Releases → Run workflow), el
   único con permiso de escritura, y solo sobre el contenido.
7. **README:** el estado actual en un párrafo (áreas, pruebas y que es un laboratorio con datos ficticios).

## Cómo explicarlo

**¿Por qué una versión sin funciones nuevas?** Porque una deuda pequeña que se arrastra acaba costando más que pagarla.
Tres ejemplos de esta versión:

- **Un cierre no debe pasar por encima de un préstamo.** Si al 31 de diciembre no reclasificas a corto la parte del
  préstamo que vence el año siguiente, el balance dice que debes a largo lo que pagarás en meses. Antes el asistente lo
  marcaba como paso pendiente, pero el cierre no lo recordaba. Ahora el cierre avisa: «la financiación sigue pendiente
  en 1 préstamo». Puedes cerrar igual, pero sabiéndolo.
- **Una factura cedida no es una letra.** Con el factoring con recurso, si el cliente no paga, el factor te devuelve la
  factura. Antes la deuda iba a la 4315 «efectos impagados», pero nunca hubo efecto: hubo una factura. Vuelve a la 430,
  al cliente, como estaba antes de cederla. Si luego dudas de que pague, irá a la 436 con el deterioro, como cualquier
  otro cliente.
- **Los avisos del código son como los saldos anómalos.** Uno no rompe nada; 57 tapan el que sí importa. Con cero,
  cualquier aviso nuevo se ve, y la CI no deja fusionar hasta arreglarlo.

## Alternativas descartadas

- **Calcular el diferido al tipo de reversión (AF-42):** habría que saber cuándo revierte cada diferencia y con qué tipo
  de cada año, para una cifra casi igual en una pyme.
- **Error en lugar de aviso (AF-45):** una empresa de práctica puede querer cerrar sin la financiación para ver qué
  pasa; el error lo impediría.
- **Estimar los pagos fraccionados del IS (AF-54):** sería inventar un dato que el ERP no calcula (modelo 202).
- **Silenciar los avisos del lint con `eslint-disable` en cada archivo, o bajar la regla a «off»:** el aviso volvería a
  salir en cuanto se tocara el código, y la regla apunta a renders de más reales.
- **Retrasar la carga un instante para que el lint no la vea:** callaría el aviso sin cambiar nada de verdad.

## Pendiente de validar por Diosvely

- AF-60 en el IGIC: si la comisión repercutida tampoco lleva IGIC (no comprobado).
- AF-91 con el simulador de retenciones de la AEAT.
- En las partidas abiertas, la factura cedida y devuelta sigue «cobrada con factoring»; la deuda se ve en el mayor de la
  430 y se cobra desde la cartera de efectos.
- Tres desactivaciones de `react-hooks/set-state-in-effect` que ya estaban, en su línea (DateField, AiPanel y
  PgcPanel), siguen como estaban: no eran parte de los 57 avisos.

## Lo que queda

- v0.89 instrumentos financieros; v0.90 inmovilizado completo, leasing y moneda extranjera; v0.91 Power BI y el nombre
  nuevo.
- Después de fusionar, lanzar una vez el flujo «Releases» con «0.45.0»; en cada versión siguiente, otra vez.

## Actualización v0.89.0 (ADR 0100, 20-12-2026)

- **Delegación.** Desde el 20-12-2026, Diosvely delega en el planificador las decisiones de criterio; las normas no
  leídas en la fuente original siguen como pendientes de validar.
- **AF-122.** Por esa regla vuelve el «pendiente de validar» de **AF-59** (subcuentas 6653 y 6657) y **AF-60** (comisión
  de devolución sin IVA) en los ADR 0073 y 0074: solo había fuente secundaria. **AF-62** (ciclo del dinero) se queda sin
  pendiente: es un criterio de gestión, no una norma, y lo decidió el planificador por delegación.
