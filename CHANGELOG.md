# Changelog

Formato basado en [Keep a Changelog](https://keepachangelog.com/es-ES/1.1.0/) y versionado semántico.

## [1.21.12] - 2027-01-02
### Corregido
- **Una factura en divisa que descuenta un anticipo se valora por tramos** (ADR 0143). Lo anticipado conserva sus euros y solo el resto va al tipo de la factura, en compras y en ventas.
- **Al pagar o cobrar un anticipo en divisa manda el banco.** La diferencia ajusta el valor del anticipo, no el resultado. Un anticipo sin pagar ya no da diferencias de cambio al cierre.
- **Un abono en divisa va al tipo de su factura** y no deja euros pendientes con cero divisa.
- **Los préstamos y el leasing se miran a la fecha del cierre.** Antes, pagar en el año siguiente borraba el aviso y los intereses del año anterior se perdían.
- Una cuota vencida sin pagar devenga sus intereses y ya no impide terminar el año.
- El tipo efectivo no se queda en el 100 %, los vencimientos de fin de mes se mantienen después de febrero y una primera cuota corta reparte bien su interés.
- Los gastos de un leasing ya no se ignoran: el ERP pide sumarlos al valor del bien.

### Añadido
- **Devolver dinero en divisa**, a un cliente o de un proveedor, con su diferencia de cambio.
- El formulario de factura ofrece el anticipo en su divisa, y la rectificativa toma sola la divisa y el tipo de su factura.
- Un aviso de cuotas vencidas sin pagar en el cierre del ejercicio.

### Límites
- Lo ya registrado no cambia.
- Siguen fuera los anticipos a más de un año con intereses, otros sistemas de amortización, las renegociaciones y los intereses de demora.

**Migración 0167**: ejecutar en Supabase antes de fusionar y pasar el diagnóstico.

## [1.21.11] - 2027-01-02
### Corregido
- **Un abono del proveedor entra en el almacén** (ADR 0142). Si devuelves material, sale del kárdex. Si es una rebaja o un rappel, baja su valor. Lo que corresponde a material ya gastado baja el consumo.
- **El almacén cuadra cuenta por cuenta.** Antes bastaba con el total, y un error en la 601 podía taparse con otro en la 602. La 608 y la 609 también cuentan.
- **Un mes de almacén cerrado ya no admite compras en la 601 ni en la 602**, y el ejercicio no se cierra con meses de almacén abiertos.
- **Un vale devuelto entero deja el consumo en cero**, sin céntimos sueltos.
- El auditor reconoce los cierres del propio ERP (almacén, costes, pedidos y otros) y compara la 31 y la 32 con el kárdex.
- Dos cuentas de existencias que comparten deterioro ya no lo revierten dos veces.
- En Salsas Laurisilva, las especias y la pimienta entran en el almacén. Sus meses ya se pueden cerrar.

### Añadido
- **La factura recibida pide el material y la cantidad** cuando la cuenta es de un material del almacén. Antes solo podían hacerlo los casos.
- **Deterioro de materias primas (31 y 32)** en el inventario del cierre. El ERP pide confirmar que el producto se venderá por debajo de su coste.
- Un aviso si la 31 o la 32 tenían saldo antes de activar el almacén.

### Límites
- Lo ya registrado no cambia. Salsas recoge su arreglo al volver a cargar el caso.
- El transporte facturado aparte sigue como gasto y no sube el coste del material.
- El kárdex todavía no puede empezar con existencias de antes.

**Migración 0166**: ejecutar en Supabase antes de fusionar y pasar el diagnóstico.

## [1.21.10] - 2027-01-02
### Corregido
- **El impuesto que no se deduce en una cuota de leasing es gasto del año (631)** (ADR 0141). Antes se restaba de la deuda, que acababa al revés.
- **Un abono anterior a la puesta en uso de un bien se resta una sola vez.** Antes se restaba dos y parte del bien no se amortizaba nunca.
- **Una rectificativa baja el coste del bien que corrige.** Si la factura tiene varios en la misma cuenta, el ERP pregunta cuál.
- **En una venta conjunta, cada bien se lleva su línea.** Antes el primero se quedaba con todo el precio.
- **La factura que descuenta un anticipo del 100 % ya se puede registrar**, en compras y en ventas.
- La reversión de un deterioro respeta su tope también cuando ha cambiado la vida útil.
- La comprobación de financiación compara la deuda con el cuadro. Antes se comparaba consigo misma.
- La lista para dar de alta un activo propone solo el coste que falta, menos lo abonado.

### Añadido
- La venta y la baja de un bien van en el mismo ejercicio. El mensaje explica qué hacer si entregas en diciembre y facturas en enero.
- No se puede abonar la venta de un bien sin deshacer antes su baja, ni dar de baja un bien con una venta abonada entera.

### Límites
- Lo ya registrado no cambia. La próxima amortización de un bien afectado recoge la diferencia en ese año: si es importante y viene de un año cerrado, va por «Corregir otro año».
- Los gastos de vender un bien van en su propia factura y no entran en el resultado de la baja.

**Migración 0165**: ejecutar en Supabase antes de fusionar y pasar el diagnóstico.

## [1.21.9] - 2027-01-02
### Corregido
- **Las retenciones se declaran en su trimestre** (ADR 0140). A un profesional o a una persona que alquila, cuando se le paga; la nómina, cuando se paga; a una sociedad que alquila, con la factura, o al pagarla si es antes. Un pago parcial declara su parte, y un pagaré cuenta cuando se atiende.
- **Lopi ya no da por vencida una retención de una factura sin pagar.** La previsión de tesorería, tampoco.
- **El modelo 347 suma por NIF**: dos fichas de la misma empresa son una sola persona.
- El 347 incluye los servicios con otros países y deja fuera los envíos de mercancía entre la Península y Canarias.
- El modelo de cada retención sale de la configuración, no del nombre de la cuenta.
- El 111 del cuarto trimestre del Taller pasa de 90 € a 0 €: su factura de diciembre está sin pagar.

### Añadido
- **Resumen anual por perceptor**, para los modelos 190 y 180.
- La pantalla de retenciones enseña lo retenido que aún no toca declarar, y avisa de las retenciones metidas con un asiento.
- El 347 separa las fichas sin NIF, que pueden reunir a varios clientes.

### Límites
- Los asientos y la 4751 no cambian. Un trimestre ya presentado puede salir distinto: hay una consulta para encontrarlo.
- Solo retenciones por trimestres. El ERP no guarda el NIF de los empleados ni los datos de los locales.
- El modelo 415 no se prepara. No es una copia del 347.

**Migración 0164**: ejecutar en Supabase antes de fusionar y pasar el diagnóstico.

## [1.21.8] - 2027-01-02
### Corregido
- **El modelo 349 sale por sus periodos reales** (ADR 0139): trimestre, mes, o enero y febrero juntos. Dice por qué. Un abono posterior ya no cambia el periodo.
- **Una segunda rectificación del 349 resta también la primera.**
- **Una entrega de bienes a otro país de la UE se declara el día 15 del mes siguiente, o en la fecha de la factura si es anterior.** Corrige la v1.21.3.
- **El anticipo de bienes intracomunitario ya no se declara al cobrarlo o pagarlo.** Se declara todo con la factura final.
- Las claves de bienes y servicios salen de la cuenta, también en descuentos y devoluciones.
- Textos de las casillas 59 y 122 del 303.
- No se propone la inversión del sujeto pasivo para mercancía en Canarias.
- La comparación con el caso ya no da por buena una partida que no existe, y las ventas cobradas en el acto no saltan como error.

### Añadido
- **Sin NIF-IVA no se registra una entrega exenta de bienes.** El NIF-IVA se puede completar en Clientes y proveedores.
- El balance separa el resultado del ejercicio del de años anteriores sin aplicar. Lopi recibe las dos cifras.

### Límites
- Los asientos y los importes ya registrados no cambian. Una entrega de bienes antigua sí puede cambiar de periodo en el 303 y en el 349: hay una consulta para encontrarlas.
- El ERP mira la forma del NIF-IVA, no consulta VIES. No hace operaciones triangulares ni ventas en consigna.

**Migración 0163**: ejecutar en Supabase antes de fusionar y pasar el diagnóstico.

## [1.21.7] - 2027-01-02
### Corregido
- **El impuesto que no se deduce se reparte entre las cuentas de la compra** (ADR 0138). Antes iba entero a la primera línea y el coste cambiaba con el orden. Pasaba con la prorrata y con el recargo de equivalencia, en IVA y en IGIC.
- **El anticipo a un proveedor ya no deja un saldo olvidado en la 407** cuando parte del impuesto no se deduce.
- **El cuarto trimestre no se liquida con la prorrata sin regularizar o desactualizada.** El mensaje dice qué ajuste falta y dónde se hace.
- En un año sin ventas se mantiene la prorrata provisional. Antes salía el 100 %.
- Una prorrata regularizada sin ajuste ya no se puede editar sin deshacerla.
- Los modelos 303, 390, 420 y 425 llevan la base deducible entera.
- El ajuste de la prorrata de los bienes de inversión va a la 6342 o la 6392.
- La ficha de un activo propone el coste con el impuesto que no se deduce.

### Añadido
- Lopi distingue la cuota soportada, la deducible y la que es más coste.
- La pantalla de Prorrata dice lo que no calcula y avisa si la regularización se ha quedado vieja.

### Límites
- Lo ya registrado no cambia. El leasing con impuesto no deducible queda para otra versión.
- Falta confirmar la base del 425 en el programa de ayuda de la Agencia Tributaria Canaria.

**Migración 0162**: ejecutar en Supabase antes de fusionar y pasar el diagnóstico.

## [1.21.6] - 2027-01-02
### Corregido
- **La devolución del cuarto trimestre pide todo el saldo a favor a 31 de diciembre** (ADR 0137). Antes pedía solo lo del trimestre y dejaba compensar otra vez el saldo anterior. Pasaba con IVA y con IGIC.
- También se puede pedir con el cuarto trimestre sin actividad, o positivo y menor que el saldo.
- **Al reabrir una liquidación se ve lo que se decidió**, no lo que se calcularía hoy.
- **Lo que tiene más de cuatro años ya no se compensa.** Se avisa y sigue en la 4700.
- **Casillas:** 43 y 45 del 420, 118 del 425, y 85 y 662 del 390.
- Lopi distingue lo pedido en devolución y sin cobrar de lo que aún se puede compensar.

### Añadido
- Las diferencias opuestas de la 472 y la 477, que daban neto cero, hay que aceptarlas y quedan en el historial.
- La rectificativa recibida pregunta la causa y el día en que llegó, y avisa si se registra en un trimestre que no le toca.

### Límites
- Los cuatro años se cuentan de trimestre a trimestre: el ERP no sabe el día en que se presentó cada modelo.
- Falta confirmar las casillas del 420 y del 425 en el programa de ayuda de la Agencia Tributaria Canaria.

**Migración 0161**: ejecutar en Supabase antes de fusionar y pasar el diagnóstico.

## [1.21.5] - 2027-01-01
### Corregido
- **Rectificar un anticipo solo toca lo que queda sin descontar** (ADR 0136). Antes se podía rectificar lo ya gastado y su cuenta quedaba al revés. Pasaba en ventas y en compras.
- **Dos pagos o cobros a la vez ya no pasan de lo que se debe.** La factura queda reservada y el saldo se vuelve a mirar al guardar, en todas las formas de pagar y cobrar.
- **La previsión de tesorería no cuenta dos veces** el dinero que devuelve un proveedor.

### Añadido
- **Dinero que se devuelve**, en Cobros y pagos: el proveedor te devuelve, o devuelves a un cliente, después de una rectificativa. El ERP hace el asiento, o une a la factura uno que ya hiciste a mano.
- La factura rectificada después de pagarla dice «Falta que te devuelvan» o «Falta devolver», en vez de «Pagada» o «Cobrada».
- La rectificativa de una factura final puede devolver el anticipo que descontó.
- Avisos en la factura: compras apuntadas en la 4009, y rectificativa mayor que lo que le queda a su factura.

### Límites
- Las devoluciones son en euros. El ERP no pregunta la causa de una rectificativa: su impuesto va al periodo en que se registra.

**Migración 0160**: ejecutar en Supabase antes de fusionar y pasar el diagnóstico.

## [1.21.4] - 2027-01-01
### Corregido
- **Un anticipo ya no se puede descontar dos veces** (ADR 0135), ni en varias líneas de una factura ni en dos facturas a la vez. Pasaba en ventas y en compras.
- **Un cobro posterior a la operación no es un anticipo.** El ERP lo rechaza y explica cómo arreglarlo. Antes llevaba parte del impuesto al trimestre siguiente.
- **La factura 10.000 del año ya se puede registrar.** Los números se recortaban a cuatro cifras, también en devoluciones, anulaciones y códigos internos.

### Añadido
- El aviso de la 4309 enseña cada periodificación, si está revertida y qué hacer con ella.
- El borrador de la liquidación avisa si hay ventas sin facturar al acabar el trimestre.
- Aviso al descontar un anticipo que no consta cobrado o pagado.

### Cambiado
- La ficha 4309 pide comprobar el cliente, la operación y la reversión antes de anular un apunte. El examen de Lopi no se reinicia: esta batería aún no se ha pasado.

**Migración 0159**: ejecutar en Supabase antes de fusionar y pasar el diagnóstico.

## [1.21.3] - 2027-01-01
### Añadido
- **Fecha de la operación en las facturas emitidas** (ADR 0134). La venta y su IVA o IGIC se contabilizan el día en que se entregó el bien o terminó el servicio, no el de la factura. En los anticipos es la «Fecha del cobro».
- **Avisos** cuando la operación es anterior a la factura: factura tardía, trimestre ya liquidado y venta que ya está en la 4309.

### Corregido
- **Un servicio de un trimestre facturado en el siguiente ya va al suyo.** Del 30 de junio facturado el 3 de julio, los 70 € de IGIC son del segundo trimestre; antes salían en el tercero.
- Una venta de diciembre facturada en enero lleva número del año nuevo, y su ingreso y su impuesto son del anterior.
- Las fichas 477 y 4309 dejan de avisar de ese límite.
- **El formulario de facturas emitidas vuelve a abrirse.** Desde la v1.8.0 se rompía al pulsar «Facturas emitidas»: usaba un dato antes de declararlo. Una regla nueva de `npm run lint` lo impide en toda la web.

### Sin cambios
- Las facturas ya registradas, las recibidas, las rectificativas y las que crean los casos.

**Migración 0158**: ejecutar en Supabase antes de fusionar y pasar el diagnóstico.

## [1.21.2] - 2027-01-01
### Corregido
- **Las fichas del plan contable dicen lo que dice la norma** (ADR 0133): 29 textos corregidos. Los más importantes: el IGIC nace con la entrega o el servicio, no con la factura; la 400 también es para los servicios de la producción, y la 4751 no va «siempre al Haber».
- **La 4109 y la 4309 tienen ficha propia.** Antes enseñaban a Lopi la de la 410 y la 430, que dicen lo contrario.
- **Una provisión nueva ya no puede acabar en una cuenta creada para otra cosa.** Si está ocupada, se crea la siguiente.
- El Glosario explica de qué depende que el IVA o el IGIC se presenten cada mes o cada trimestre, y ya no da por segura una consecuencia en el modelo 347.

### Cambiado
- Cuando una cuenta no tiene ficha propia, Lopi dice de qué ficha sale su texto.
- **El examen de Lopi empieza de cero**, porque cambia lo que lee. Las respuestas anteriores no se mezclan.

### Límite conocido
- El IVA y el IGIC se liquidan por la fecha contable de la factura, no por la de la operación. Las fichas 477 y 4309 lo avisan.

**Migración 0157**: ejecutar en Supabase antes de fusionar y pasar el diagnóstico.

## [1.21.1] - 2027-01-01
### Corregido
- **Las provisiones a corto plazo van a la cuenta que les da el PGC** (ADR 0132). Iban una cuenta por delante: un litigio es la 5292 (antes, la 5293) y un impuesto, la 5291 (antes, la 5292). Sus excesos van a la 7952 y a la 7951. El total del balance y el resultado no cambian, y los asientos ya hechos no se tocan.
- **El IGIC cita su norma vigente:** el Decreto Legislativo 1/2025, arts. 32 a 41. La que citaba la v1.21.0 está derogada. Los tipos eran correctos.
- **Reserva legal de una SL de menos de 3.000 €:** es el art. 4.1 de la Ley de Sociedades de Capital, no el 4.2. El cálculo era correcto. El capital mínimo de la SA es el art. 4.2.
- **33 textos del Glosario** decían más de lo que dice la norma, o se dejaban fuera una excepción importante. Ya no hay dos términos con el mismo nombre.
- Los contratos con pérdidas tienen sus propias cuentas (4994, 6954 y 79544): la ayuda de Provisiones los mandaba a la 4999.

### Añadido
- **Cuatro avisos de lo que el ERP no comprueba:** si habrá ganancias para aprovechar un impuesto diferido, las deducciones en la cuota, los deudores públicos, vinculados, en concurso o reclamados, y las reservas que obligan los estatutos antes de un dividendo a cuenta.
- El Reglamento de facturación, como fuente de la factura y de la rectificativa.

### Cambiado
- Los 12 términos pendientes de validar: diez se han ampliado, con su fórmula o su límite. Siguen pendientes de Diosvely.

**Migración 0156**: ejecutar en Supabase antes de fusionar y pasar el diagnóstico.

## [1.21.0] - 2027-01-01
### Añadido
- **Cada término del Glosario enseña su norma** (ADR 0131): el botón 📘 Fuentes da el artículo, el enlace oficial y la fecha en que se comprobó. Los que no tienen norma lo dicen. Antes, 44 de los 70 no llegaban a ninguna.
- **12 términos nuevos:** EBITDA, margen, presupuesto, desviación, punto de equilibrio, escandallo, USALI, ADR y RevPAR, Reserva para inversiones en Canarias, fijo discontinuo, factoring y moneda extranjera. Sus textos están pendientes de validar por Diosvely.
- **14 comprobaciones del auditor enseñan su fuente.** Las otras 6 dicen que son un control interno.
- **El Glosario se busca con otras palabras:** «abogado» encuentra la retención, e «impago», el deterioro de clientes.
- Cuatro fuentes nuevas: Código de Comercio, Ley 4/2012 de Canarias, Ley 19/1994 y Estatuto de los Trabajadores.

### Cambiado
- En Comprobaciones, una empresa de Canarias solo ve normas del IGIC, y una de la Península o Baleares, solo las del IVA.
- Cada ley dice cuándo se actualizó su texto oficial. Se han vuelto a comprobar las seis que cambiaron en noviembre de 2026.

**Migración 0155**: ejecutar en Supabase antes de fusionar y pasar el diagnóstico.

## [1.20.1] - 2027-01-01
### Corregido
- **El marcador suspendía dos respuestas buenas de Lopi:** dar la deuda desglosada por impuesto, con todos sus importes, y decir «no lo puedo saber». Las respuestas ya guardadas se vuelven a puntuar sin repetir la pregunta.
- **Un modelo saturado se tomaba por la cuota del día.** Cloudflare avisa de las dos cosas de forma parecida. Ahora Lopi insiste una vez y, si sigue igual, dice que esperes un minuto. El Tutor prueba con su otro modelo.
- La batería ya no lo deja para el día siguiente al primer aviso: espera 10 minutos, prueba otra vez y dice por qué ha parado.
- El aviso de cuota agotada ya no promete que se renueva a las 00:00 UTC: Cloudflare puede contar las últimas 24 horas.

No hay migración: la base de datos no cambia.

## [1.20.0] - 2026-12-31
### Añadido
- **Lopi lee los impuestos que ya calcula el ERP** (ADR 0130): cuánto se debe a Hacienda por impuesto y trimestre, hasta qué día, qué está pagado, las liquidaciones del IGIC o del IVA y el impuesto sobre beneficios.
- **El freno de los impuestos:** el servidor comprueba cada cifra de impuestos antes de enseñarla. Si no la ha dado el ERP, Lopi repite la respuesta; si insiste, dice que no lo sabe, enseña lo que sí tiene el ERP y recomienda consultar a un asesor.
- **El marcador de Lopi:** la batería hace cada pregunta tres veces y dice qué tanto por ciento acierta, por modelo, por tema y por pregunta. Pasa de 23 a 28 preguntas, con cinco fiscales nuevas.

### Cambiado
- En las preguntas de impuestos, el servidor le da a Lopi los datos antes de empezar: no tiene que adivinar qué cuenta mirar.
- Si el servidor corta varias respuestas seguidas, la batería espera 20 minutos y sigue sola.

**Migración 0154**: ejecutar en Supabase antes de fusionar y pasar el diagnóstico.

## [1.19.1] - 2026-12-31
### Corregido
- **La batería de Lopi contaba como respuesta mala, o incluso buena, una respuesta cortada y vacía.** Ahora no la guarda, la repite la próxima vez y, si pasa tres veces seguidas, para.
- **En las preguntas de impuestos, el aviso de consultar a un asesor sale siempre.** Si el modelo lo olvida, lo pone el servidor.
- **Instrucciones de Lopi,** con lo que falló en la batería: la deuda con Hacienda se mira en la 475 y no en la 477, de una cuenta se da el saldo y no lo movido, sin fecha no se inventa una y si preguntan cuánto se da la cifra.
- La batería suspendía respuestas buenas: cifras con espacios en los miles, cifras de otra fecha que sí había dado el ERP y dos preguntas con más de una respuesta correcta.
- Las comillas que algún modelo escribe como código se leen bien.
- Lopi trabaja menos en el servidor: ya no abre las líneas de lo que el modelo razona por dentro y manda el texto en trozos de unas palabras.

### Cambiado
- La batería enseña al final el texto de cada respuesta mala, para poder corregirla.

No hay migración: la base de datos no cambia.

## [1.19.0] - 2026-12-31
### Añadido
- **Elegir el modelo de Lopi** (ADR 0129): GPT-OSS 120B, el de siempre; GLM 4.7 Flash, que gasta menos cuota, y Qwen3.8 27B, que gasta más. Se recuerda en el navegador y cada respuesta dice qué modelo la ha escrito.
- **La batería de 23 preguntas compara los tres modelos.** Guarda lo hecho y sigue otro día si se acaba la cuota. Al final da una tabla con aciertos, segundos y gasto medido.
- Si Cloudflare retira un modelo, Lopi lo dice y pide elegir otro.

### Cambiado
- La variable `CHAT_MODEL` ya no se usa: el modelo sale de una lista cerrada que comprueba el servidor.

No hay migración: la base de datos no cambia.

## [1.18.0] - 2026-12-31
### Cambiado
- **El chat se llama Lopi y es un camarón.** El dibujo es propio. Flota, parpadea y mueve las antenas; mientras piensa, nada más deprisa. Si el sistema pide menos movimiento, se queda quieto.
- **La ventana del chat, más limpia:** Lopi en el centro con su nombre, la conversación en burbujas grandes y una caja de escribir redondeada abajo. El Tutor y el Analista llevan el mismo estilo.
- El botón flotante es Lopi con su nombre debajo, sin fondo ni marco (se esconde con el panel abierto), y los avisos del chat están siempre a la vista, debajo de la caja.
- Lopi dice que es una IA al saludar, y sabe su nombre si se lo preguntan. Lo que puede consultar no cambia.

No hay migración: la base de datos no cambia.

## [1.16.1] - 2026-12-31
### Corregido
- **Borrar una empresa importada grande** daba «La consulta ha tardado demasiado» y no borraba nada. Ahora se borra en trozos pequeños: cada llamada para a los 2 segundos y la web sigue hasta terminar.
  - Los apuntes importados, los clientes, los proveedores y las cuentas también salen por partes.
  - No cambia quién puede borrar ni qué se borra.
- Migración `0152_delete_company_time_limit.sql` y fase 134 (el SQL dice v1.15.1: se escribió antes de la 1.16.0).

## [1.16.0] - 2026-12-30
### Añadido
- **El chat contesta por departamentos** (ADR 0128): «¿en qué departamentos nos desviamos del presupuesto?». Lee el informe USALI del hotel, de un mes o del acumulado, con sus indicadores y las cuentas que se desvían.
  - Si se desvía la comida, dice qué parte es de cantidad y cuál de precio, ingrediente a ingrediente.
  - Si le piden tres desviaciones y solo hay una, lo dice.
  - Puede proponer medidas de gestión, apoyadas en una cifra. Las causas van como hipótesis y decide el usuario.
- Migración `0153_chat_departments.sql` y fase 135. La batería del chat pasa a 23 preguntas.

### Corregido
- El chat decía «el ERP no dispone de datos» cuando era él quien no podía verlos. Ahora dice que desde el chat no tiene acceso.

## [1.15.0] - 2026-12-29
### Cambiado
- **«Casos completos», más visual:** cada empresa es una tarjeta vertical con su foto, su nombre, un texto corto con «Leer más» y sus dos botones. Al abrir el texto, la tarjeta ocupa la fila entera, con la foto al lado.
  - El panel es más ancho: hasta cuatro tarjetas por fila en el ordenador y una en el móvil.
  - Un caso sin foto enseña el icono de su sector.
- Las fotos van en `frontend/public/casos/` y su origen, en `docs/fotos-casos.md`.

### Corregido
- La ayuda de los botones decía «las 19 operaciones» y «operaciones 1 a 10» en todos los casos, y solo era cierto en Taller Atlántico. Ahora es general y sale una sola vez, arriba.

No hay migración: la base de datos no cambia.

## [1.14.0] - 2026-12-28
### Añadido
- **Pregúntale a tu empresa:** una pestaña nueva, «Pregunta», en el panel de IA (ADR 0126). Escribes una pregunta y la respuesta sale de las cuentas de la empresa.
  - **La IA explica, el ERP calcula.** El modelo no ve la contabilidad: pide lo que necesita con siete consultas de solo lectura, las mismas funciones que usan las pantallas.
  - Mientras contesta se ve qué está consultando. Debajo, **las fuentes con el enlace a cada pantalla** y tres preguntas para seguir.
  - **No crea ni cambia nada, y la conversación no se guarda.** Una pregunta gasta una consulta de la cuota diaria; si el modelo falla, se devuelve.
  - Botón «Pregúntale a tu empresa» en las cinco maquetas 3D, y preguntas de ejemplo según la pantalla.
- Los informes se pueden enlazar con su año o su día y con la maqueta abierta: `balance/2026-06-30/3d`, `ratios/2026/3d`, `today/2026-07-15`.
- Batería de 22 preguntas con nota (`docs/ia/preguntas-chat.md` y `scripts/evaluar-chat.mjs`).
- Migración `0151_ask_your_company.sql` y fase 133. Pruebas: `tests/chat.test.js`, `tests/askCompany.test.js` y `tests/evaluarChat.test.js`.

### Cambiado
- El botón «IA» abre siempre en «Pregunta». El Analista se abre con su pestaña o con el botón de Ratios y Flujos de efectivo.
- **Fabric:** bronce no guarda una respuesta que no diga que los datos son ficticios, y plata lo apunta en la tabla `carga` (AF-157).
- **API de exportación:** los totales de control traen también los apuntes mes a mes y cada línea de los flujos de efectivo. Plata los compara, y además cada saldo con la suma de sus apuntes (AF-158).

### Corregido
- ADR 0123 y guía de Power BI: el acceso directo a la base se quita en la v1.13.2, no en la v1.13.0 (AF-159).

## [1.13.0] - 2026-12-27
### Añadido
- **Las empresas demo en Microsoft Fabric,** con tres cuadernos (carpeta `fabric/`, ADR 0124). Leen de la API de exportación; nada entra en la base de datos.
  - **Bronce** guarda lo descargado tal como llega. La primera vez todo; después, de los apuntes solo lo nuevo.
  - **Plata** lo limpia, quita lo borrado y comprueba los totales con los del Mini ERP. **Si no cuadra, no cambia nada.**
  - **Oro** publica las tablas con los mismos nombres y columnas que lee Power BI hoy.
- Guía paso a paso (`docs/fabric/GUIA.md`). La clave se pide al ejecutar y no se guarda en el cuaderno.
- Pruebas de los cuadernos (`fabric/pruebas/`) en la integración continua, sin conexión a Fabric.

La web y la base de datos no cambian: no hay migración. Power BI sigue leyendo de donde siempre.

## [1.12.1] - 2026-12-27
### Corregido
- **API de exportación: los totales de control ya no se pasan de los 8 segundos de Supabase.** Los saldos por mes se calculan solo para la empresa y el ejercicio que se piden, y no
  leyendo los apuntes de toda la base. También en `fact_saldos_mes`. Migración `0150_export_month_balances.sql` y fase 132.

### Cambiado
- La guía de la API (`docs/api/GUIA.md`) explica la puesta en marcha paso a paso, con la primera llamada desde el navegador.

## [1.12.0] - 2026-12-27
### Añadido
- **API pública de exportación,** solo lectura (ADR 0123): los datos de las empresas demo salen por `/api/export/v1/` hacia otras herramientas, sin que nada de fuera toque la base de datos.
  - **Trece entidades** con un contrato fijo: las del puente a Power BI y los ejercicios. Cada respuesta dice que los datos son ficticios.
  - **Doble llave:** la sesión de la pasarela y una clave por cada herramienta, con sus permisos, su caducidad y un registro de cada uso.
  - **Solo lo nuevo:** los apuntes se pueden pedir desde un momento, y hay una lista de lo que se ha borrado.
  - **Los totales para comprobar** lo descargado: número de apuntes, debe, haber y estados a cada fin de mes.
- Guía paso a paso (`docs/api/GUIA.md`) y contrato técnico (`docs/api/openapi-v1.yaml`).
- Migración `0148_public_export_api.sql` y fase 132. Pruebas: `tests/exportApi.test.js`.

### Cambiado
- Las funciones de Cloudflare comparten cabeceras y validaciones (`functions/_shared/`). La IA y el tutor funcionan igual.
- Los permisos (fases 79 y 80) prueban también la API. Las vistas que lee Power BI no cambian.

## [1.11.1] - 2026-12-27
### Corregido
- **RIC: lo que habría que devolver se calcula con el tipo del año en que se incumple,** no con el del año en que se dotó (Ley 19/1994, art. 27.16). En el caso del
  hotel, la cuota pasa de 14.026,48 € a 12.196,95 €. Migración `0149_ric_breach_year_rate.sql` y fase 129.

### Cambiado
- RIC, fijos discontinuos, capacidad e informe USALI llevan la marca «datos ficticios» a la vista.
- La RIC avisa de qué régimen supone y de que un caso real lo tiene que ver un asesor. En fijos discontinuos, el 0 % de IRPF queda como pendiente de validar.

## [1.11.0] - 2026-12-26
### Añadido
- **Informe USALI** del hotel (ADR 0122), en la ficha del sector: el resultado con las líneas que usan los hoteles, del ingreso total al EBITDA después de la reserva.
  - **Mes y acumulado, frente al presupuesto,** y frente al año anterior cuando hay datos. Cada línea, con su % y su término en inglés.
  - **Un anexo por línea,** con un clic: ingresos, coste de ventas, personal y otros gastos. El de Alimentos y bebidas lleva al escandallo del mes.
  - **Diez indicadores,** y la comprobación con la PyG a la vista.
  - Una cuenta se puede cambiar de sitio a mano, y el presupuesto sin repartir se asigna desde la pantalla. No crea asientos.
  - El resumen y cada anexo se descargan en Excel.
- **Caso Hotel Cardón Azul:** cada departamento con su línea USALI y el presupuesto de 2026 repartido por cuentas.
- Migración `0147_usali_statement.sql` y fase 131. Pruebas: `tests/usali.test.js`.

## [1.10.0] - 2026-12-26
### Añadido
- **Fijos discontinuos** (ADR 0121), en Personal: la bolsa ordenada por antigüedad, con el año de cada persona de un vistazo y lo que lleva trabajado.
  - **«Llamar»** propone a los primeros y avisa si se salta el orden. Se puede anular un llamamiento o acabar la temporada.
- **Nómina por días de actividad:** sin actividad no hay nómina, y el mes a medias se paga en proporción. La antigüedad cuenta todo el tiempo; la indemnización,
  solo lo trabajado.
- **Convenio con su origen:** «tabla de laboratorio» u «oficial», con la referencia del boletín, la vigencia, la jornada, el área y el nivel.
- **Manutención en especie,** con dos casillas: si tributa y si cotiza.
- **Capacidad: llamar a fijos discontinuos de la bolsa,** comparado con las horas extra. La ficha funciona también para el hotel, con las habitaciones previstas.
- **Caso Hotel Cardón Azul:** un botón pone nombre al equipo de pisos, con sus temporadas y las nóminas de 2026. Ninguna cuenta cambia de saldo.
- Migración `0146_seasonal_payroll.sql` y fase 130. Pruebas: `tests/seasonal.test.js`.

### Cambiado
- La plantilla media de la memoria cuenta a los fijos discontinuos por los días en activo.
- El precio de la hora extra de la ficha de capacidad se redondea al céntimo.
- En el móvil, el recibo de la nómina enseña los importes sin deslizar.
- La fase 80 (permisos) prueba también las funciones nuevas.

## [1.9.0] - 2026-12-26
### Añadido
- **Reserva para Inversiones en Canarias** (ADR 0120), en Impuestos. Avisa de que es un ejercicio y de que un hotel real tiene que consultar a un asesor.
  - **Calculadora paso a paso,** con un ejemplo de 600.000 € que se puede cambiar o con las cifras de la empresa.
  - **Dotación:** el impuesto se contabiliza ya rebajado y, al repartir el resultado, la reserva pasa a su propia cuenta (1149).
  - **Plan de inversión y seguimiento** a cualquier fecha: plazo, mitad como mucho en acciones o deuda, cinco años de mantenimiento, bajas y saldo de la
    reserva, cada cosa con su color.
  - Si algo no se cumple, propone cuánto habría que devolver, con intereses. Solo se contabiliza al confirmarlo.
- **Reserva de reposición,** en Gestión empresarial: un porcentaje de los ingresos de cada mes para renovar el mobiliario, frente a lo gastado y a la
  amortización. No crea asientos. Apartar el dinero en otro banco es opcional.
- **Caso Hotel Cardón Azul:** la reserva del 4 % llega con la carga. Un botón dota la RIC con la mitad del máximo, cierra 2026 y prepara el plan.
- Migración `0145_ric_replacement_reserve.sql` y fase 129. Pruebas: `tests/ric.test.js`.

### Cambiado
- El reparto del resultado incluye la RIC dotada y avisa si con ese dividendo ya no cabe.
- El impuesto de sociedades enseña la RIC como ajuste. Se quita deshaciendo la dotación.
- La fase 80 (permisos) prueba también las funciones nuevas.

## [1.8.0] - 2026-12-25
### Añadido
- **Contratos de cupo** (ADR 0119), en Comercio y hostelería: las habitaciones que se guardan cada noche a un turoperador, cuántas vende y cuántas
  vuelven al hotel. «Reservas en firme» ya no da por libre lo que sigue guardado.
- **Cuenta del cliente**, en Tesorería y para cualquier empresa: facturas, cobros, saldo, retraso y lo que tarda en pagar.
  - **«Reclamar»** prepara el texto con las facturas vencidas. No envía nada.
  - **«Facturar el mes»** emite la factura de las noches del mes y las facturas periódicas pendientes de ese cliente.
- **Cobrar con tarjeta virtual**, desde «Estancias»: se factura el neto a la agencia y el banco se queda su comisión (626). Compara la misma estancia
  pagada en el hotel.
- **Inversión del sujeto pasivo propuesta** al registrar una compra a un proveedor de fuera de Canarias. Se puede cambiar.
- **Ficha del hotel:** uso del cupo, noches liberadas, días que tarda en pagar el turoperador, saldo vencido por tramos y peso del prepago.
- **Caso Hotel Cardón Azul:** contrato de julio y pago corto del turoperador. Un botón añade una estancia en prepago.
- Migración `0144_hotel_allotments_virtual_card.sql` y fase 128. Pruebas: `tests/allotments.test.js`.

### Cambiado
- Las comisiones de la agencia online del caso llevan inversión del sujeto pasivo: 8.571,65 € de IGIC en 2026, a pagar y a deducir. El resultado no
  cambia. Los hoteles ya creados conservan sus asientos; para verlo, hay que crear el caso de nuevo.
- Por ese IGIC se ajustan tres comprobaciones, en las fases 116, 120 y 127.
- En Tesorería, el grupo de «Cobros y pagos» se llama «Facturas pendientes».

## [1.7.0] - 2026-12-25
### Añadido
- **Reservas en firme** (ADR 0118), en Comercio y hostelería: cuántas noches del mes que viene ya están reservadas, por canal y por día de
  llegada, cuántas entran por semana y a cuántas se llegará. Se puede mirar cualquier fecha anterior a las llegadas.
  - Las proporciones de la previsión son de la empresa y se cambian en la pantalla.
  - Dice qué hay que preparar: compras de cocina y horas de pisos.
  - **«Llevar a la operación»** pasa las noches previstas a la capacidad y, si se marca, al plan diario.
- **Anular una reserva** desde «Estancias»: antes de confirmar se ve si el depósito se devuelve o se retiene, con su IGIC y sus cuentas.
- **Cierre del día:** estancias, caja y banco, cada uno con su color y su diferencia. También sirve a un comercio.
- **Ficha del hotel:** estancia media, antelación, tasa de anulación, ocupación en firme y ocupación prevista.
- **Caso Hotel Cardón Azul:** cada reserva tiene su fecha. Un botón añade siete anulaciones y los cierres del 14 y del 15 de julio.
- Migración `0143_hotel_bookings_daily_close.sql` y fase 127. Pruebas: `tests/bookings.test.js`.

### Cambiado
- Las reservas del caso que duraban un mes entero son ahora estancias de pocos días, con las mismas noches, precios y facturas.
- «Estancias» enseña las primeras del mes y las que tienen algo pendiente; el resto, con un botón.
- «Cuenta por departamentos» pasa en el menú al grupo «Ficha del sector».

### Corregido
- Una empresa con un anticipo descontado en una factura no se podía borrar. Pasaba con el hotel.
- El diagnóstico de Supabase daba por distintas las funciones pegadas sin sus líneas en blanco, aunque hicieran lo mismo.
- El README decía 139 migraciones (AF-147).
- El flujo de efectivo en 3D decía «No hay más» y ahora dice «No hay más en este informe» (AF-149).

## [1.6.0] - 2026-12-25
### Añadido
- **Escandallos** (ADR 0117), en Comercio y hostelería: lo que debería costar una ración, una persona y día, un menú o una pieza, con cantidad,
  precio y rendimiento. Al apuntar lo gastado en el mes, una cascada enseña qué parte de la diferencia es de cantidad y cuál de precio.
  - Se llega con un clic desde el coste de la comida en «Hoy» y desde la ficha del hotel.
  - Enseña también lo que el escandallo no explica del gasto de la cocina, y de dónde sale.
- **«¿Acepto este pedido o reserva?»**, en Costes: lo que deja una petición a precio bajo, menos lo que se pierde si quita el sitio a otro
  cliente. El coste completo sale al lado y no decide. Vale para noches, unidades u horas. Las peticiones se guardan, se aceptan o se rechazan.
- **Ficha del hotel:** TRevPAR, coste por habitación ocupada (CPOR), coste completo, coste y bebida por comensal, y habitaciones limpias por
  hora frente a su norma. «Normas» también sirve para el hotel.
- **Caso Hotel Cardón Azul:** el escandallo del todo incluido, lo gastado en julio y un grupo que pide 40 noches. Los hoteles ya creados lo
  reciben con la migración.
- Migración `0142_recipes_accept_order.sql` y fase 126. Pruebas: `tests/recipes.test.js`. Nada de esto crea asientos.

## [1.5.0] - 2026-12-25
### Añadido
- **Los ratios en 3D** (ADR 0116): el botón **«Ver en 3D»** también está en Ratios. Un muro con una ficha por ratio, en cinco preguntas, y
  una maqueta de bloques para cada una, con las cifras de la empresa y del ejercicio de la pantalla.
  - Verde es en su zona de referencia, ámbar es fuera y gris es sin zona.
  - Al tocar un ratio sale la cuenta con sus dos componentes, su zona y el año anterior.
  - Lo que no se puede calcular (sin ventas, sin beneficio o con patrimonio negativo) pone «Sin datos».
  - «¿Y si…?» prueba ocho operaciones y adelanta las fichas que cambian. No guarda nada.
- Pruebas: `tests/ratios3d.test.js`. Sin migración ni librerías nuevas.

## [1.4.0] - 2026-12-25
### Añadido
- **Los tres informes** (ADR 0115): pantalla nueva, la primera de Informes, también en modo Básico. Una tarjeta para el flujo de efectivo,
  otra para el Balance y otra para la cuenta de resultados, y debajo cómo se unen el dinero y el resultado, con sus cifras.
  - **«Ver en 3D»** los pone en una mesa a la misma escala, con dos puentes hasta el Balance, y explica con los demás bloques por qué el
    resultado y el dinero no coinciden.
  - Cada bloque se puede tocar: dice qué es y abre su informe.
  - Si el Balance lleva resultados de otros años, los separa.
  - «¿Y si…?» prueba ocho operaciones para ver qué informes mueve cada una. No guarda nada.
- El botón **«Ver los tres juntos»** en el último paso del 3D del Balance, la cuenta de resultados y el flujo de efectivo.
- Pruebas: `tests/together.test.js`. Sin migración ni librerías nuevas.

## [1.3.0] - 2026-12-25
### Añadido
- **El flujo de efectivo en 3D** (ADR 0114): el botón **«Ver en 3D»** también está en Flujos de efectivo. El dinero es un depósito con
  tres tuberías (negocio, inversiones y financiación), con las cifras de la empresa y del ejercicio de la pantalla.
  - La tubería del negocio se explica con dos escaleras: el **método directo**, de lo cobrado a lo que queda, y el **indirecto**, del
    beneficio al dinero. «Los dos métodos» las pone frente a frente.
  - Si los dos métodos no dan lo mismo en el negocio, lo dice y enseña un asiento que lo causa.
  - El banco en números rojos se ve por debajo de una línea de cero.
  - «¿Y si…?» prueba seis operaciones para ver si cambia el dinero, el beneficio o los dos. No guarda nada.
- Pruebas: `tests/cash3d.test.js`. Sin migración ni librerías nuevas.
### Cambiado
- La escalera de la cuenta de resultados en 3D pasa a una pieza compartida. El Balance y la cuenta de resultados se ven igual.

## [1.2.0] - 2026-12-25
### Añadido
- **La cuenta de resultados en 3D** (ADR 0113): el botón **«Ver en 3D»** también está en Pérdidas y ganancias. Una escalera que va de las
  ventas al resultado, con las cifras de la empresa y al periodo de la pantalla: en cada parada se quita o se suma un trozo.
  - Hasta nueve pasos: ventas, género, gastos de cada día, desgaste, banco y Hacienda, resultado, cuánto queda de cada 100 €, por qué ganar
    no es cobrar y «¿Y si…?». Los que no tienen nada que contar no salen.
  - Si los gastos superan a los ingresos, una línea de cero enseña cuánto falta.
  - Si hay beneficio y el impuesto aún no está contabilizado, lo avisa.
  - «¿Y si…?» mueve el precio, el gasto principal y un gasto nuevo. No guarda nada.
- Pruebas: `tests/pyg3d.test.js`. Sin migración ni librerías nuevas.
### Cambiado
- La ventana, los pasos y el escenario del Balance en 3D pasan a piezas compartidas. El Balance se ve igual.

## [1.1.0] - 2026-12-25
### Añadido
- **El Balance en 3D** (ADR 0112): botón **«Ver en 3D»** en el Balance de situación. Dos torres de bloques sobre un balancín, con las
  cifras de la empresa y a la fecha de la pantalla, explicadas en siete pasos: por qué cuadra, qué tiene, quién ha puesto el
  dinero, de qué está hecho, si gana o pierde, si puede pagar lo de este año y «¿Y si…?».
  - Cada bloque se puede tocar: dice qué es, cuánto pesa y cómo se llama en el informe.
  - Las frases cambian con las cifras. Las pérdidas y el patrimonio negativo se ven como un hueco rojo; sin movimientos, lo dice.
  - «¿Y si…?» hace operaciones de ejemplo en memoria: no guarda nada.
  - «Pantalla limpia» quita los botones para enseñarlo o grabarlo.
- Librería nueva: **Three.js** (MIT). Unos 150 KB comprimidos que solo se descargan al pulsar el botón.
- Pruebas: `tests/balance3d.test.js`. Sin migración: usa `erp.financial_statement`.
### Corregido
- La prueba SQL de la fase 81 (empresas sintéticas por tandas) fallaba si el equipo era rápido: esperaba que cargar el año de una vez
  pasara de 1,5 s. Ahora el corte se prueba con 0,3 s; las tandas siguen con su límite de 1,5 s.

## [1.0.2] - 2026-12-24
### Corregido
- **Asesores Mareta Alta no terminaba de cargarse** («La consulta ha tardado demasiado»). Cargaba dos meses en cada llamada y
  crear la empresa traía también enero. Ahora va de medio mes en medio mes, y los demás casos largos, de mes en mes. Si una tanda
  tarda demasiado, la web la repite una vez. Los asientos son los mismos.
- **Cobros y pagos**: registrar uno leía todas las facturas de la base de datos, así que era más lento cuantas más había. Ahora
  busca solo las suyas.
- Migración **0141**; pruebas **fase 125** y `tests/cases.test.js`.

## [1.0.1] - 2026-12-24
### Corregido
- **Tres casos no se podían cargar desde la web**: el supermercado, el hotel y la tienda online fallaban con «DELETE requires a
  WHERE clause». La API de Supabase rechaza un borrado sin condición, y la caja del día vaciaba así su tabla de trabajo. Por lo
  mismo fallaban registrar una caja a mano y generar un extracto de práctica en la conciliación bancaria. No cambia ninguna cifra.
- Migración **0140**; pruebas **fase 124**: ninguna función puede borrar o cambiar una tabla entera sin condición.

## [1.0.0] - 2026-12-24
### Añadido
- **Carga y capacidad en personas** (ADR 0111, diseño v1.0.0; criterios AF-146, pendientes de validar): «¿Llego con la gente que
  tengo?». Es gestión: ninguna función crea asientos.
  - **balance** (`erp.capacity_balance`): las horas que pide lo que falta del plan frente a las que hay, con la norma y con el ritmo
    real, puesto a puesto. Para la fábrica y para las empresas de servicios;
  - **salidas** (`erp.capacity_options`): horas extra, contrato temporal, no hacer nada y plus, con su coste, lo que dejan y su aviso
    legal. Nadie pasa de 80 horas extra al año. También, lo que cuesta fiarse de la lectura que no era;
  - **plus de productividad** (`erp.productivity_bonus`): lo hecho por encima de la norma. Entra en la nómina del mes, cotiza y lleva
    retención;
  - plantilla, días que alguien no está, normas y parámetros (`workforce_people`, `workforce_availability`,
    `productivity_norms`, `capacity_settings`).
- El bloque en **«Hoy»** y dos pantallas en «Día a día»: **«Plantilla»** y **«Normas»**.
- Un convenio puede decir de qué año toma los tipos de cotización e IRPF mientras no salen los suyos. La nómina lo avisa.
- Casos: Salsas Laurisilva (seis personas y una baja el 15-03-2027) y Mareta Alta (un júnior de baja en febrero de 2026).
- Migración **0139**; pruebas **fase 123** y `tests/capacity.test.js`. La fase 80 (permisos) conoce los parámetros nuevos.
### Cambiado
- Caso Salsas Laurisilva (era la v0.98.1): el concurso del paso 57 es el de un cliente mediano, con 7.490,00 €. 2026 cierra con
  beneficio y patrimonio positivo. El escenario del cliente que más debe queda escrito en el ADR 0109. La fase 121 cambia con él. En
  una empresa ya creada no se cambia: hay que crear el caso otra vez.
### Corregido
- Caso Mareta Alta: las horas de cada mes se reparten siempre en los mismos días. Antes podían variar de una carga a otra.

## [0.99.0] - 2026-12-24
### Añadido
- **«Cada día es fin de mes»** (ADR 0110, diseño v0.99.0): plan diario, flash y previsión de cierre para los seis negocios. Es
  gestión: ninguna función crea asientos.
  - **calendario** (`work_calendars`, `erp.calendar_default`): qué días se trabaja y cuánto pesa cada uno, con plantilla por tipo
    de negocio y las fiestas de Canarias de 2026 y 2027 (pendientes de validar);
  - **plan diario** (`erp.daily_plan`): el plan del mes repartido por esos pesos. El último día absorbe el redondeo;
  - **flash** (`erp.daily_flash`): plan hasta ayer, cumplimiento, ritmo real y necesario, dos previsiones y semáforo;
  - **cascada** (`erp.flash_cascade`): la diferencia por causas. En la mano de obra, volumen, productividad y tarifa;
  - **margen previsto** (`erp.flash_margin_forecast`): lo real hasta ayer más el plan de los días que quedan;
  - **parte diario** de la fábrica (`production_reports`, `daily_costs`) y su comprobación con el cierre de costes, la nómina y
    el almacén (`erp.production_reports_check`).
- Área nueva «Día a día» con tres pantallas: **«Hoy»**, **«Parte diario»** y **«Calendario»**.
- Casos: plan de 2026 de los cinco negocios, sin el problema de cada uno, y marzo de 2027 de Salsas Laurisilva. Se prepara al
  cargar el caso; en los ya cargados, al ejecutar la migración o con un botón en «Hoy».
- Migración **0138**; pruebas **fase 122** y `tests/daily.test.js`.
### Cambiado
- `budget_models` distingue el presupuesto del plan que solo sirve de base al día a día (`purpose`): «Presupuesto» no enseña
  este último. El motor de obra acepta un calendario de coste mes a mes; sin él, da lo mismo que antes.

## [0.98.0] - 2026-12-22
### Añadido
- **Financiera IV** (ADR 0109, diseño v0.98.0; criterios AF-145, pendientes de validar):
  - **errores de otro año y cambios de criterio** (`erp.prior_period_adjustment`, `erp.inventory_method_change`): contra
    reservas (113 o 121) y netos de impuesto (4752 / 4709). Lo que es de meses futuros se reparte con
    `erp.prior_period_release`;
  - **cambios de estimación** (`erp.estimate_change`): nueva vida útil o valor residual, solo de aquí en adelante;
  - **hechos posteriores al cierre** (`erp.register_subsequent_event`, `erp.formulate_accounts`): ajustan las cuentas o solo
    van a la memoria, hasta que se formulan (tres meses como mucho);
  - **partes vinculadas**: la factura va a valor de mercado y la diferencia con el precio, a reservas (113).
- «Ajustes de cierre» tiene tres botones nuevos, cada uno con lo que lo distingue de los otros dos. Pantalla nueva «Hechos
  posteriores», con la pregunta «¿Esto ya existía el 31-12?». Casilla «parte vinculada» en las facturas.
- Memoria: notas «Hechos posteriores al cierre» y «Comparación con el año anterior», y las operaciones vinculadas con sus
  cifras.
- Caso Salsas Laurisilva: pasos 56 a 64. En el modo completo, 2026 queda cerrado y se ve qué pasa en 2027.
- Migración **0137**; pruebas **fase 121** y `tests/restatements.test.js`. La fase 80 (permisos) conoce los parámetros nuevos.
### Corregido
- Memoria, nota «Fondos propios»: el resultado del año salía a 0,00 en el saldo final. Con su prueba.

## [0.97.0] - 2026-12-22
### Añadido
- **Presupuesto general por motores** (ADR 0108, diseño v0.97.0): comercio, tienda online, hotel, servicios y obra, además de
  la fábrica de siempre.
  - `budget_models` y `budget_model_lines` guardan las hipótesis (un valor para el año o doce) y las líneas de cada mes;
  - `erp.save_budget_model` y `erp.budget_build` calculan el resultado y la **tesorería**, con el mes más bajo marcado, y
    leen los datos reales: ventas del año anterior, facturas periódicas, contratos y habitaciones;
  - `erp.budget_balance`: **balance previsto** desde el cierre real, con la necesidad de financiación y tres comprobaciones;
  - los cinco casos traen su presupuesto de 2027. Ninguno necesita financiación; la más justa es la constructora, en marzo.
- La pantalla «Presupuesto» (Costes) sirve para cualquier negocio: hipótesis, resultado, tesorería y balance previsto. Avisa
  de que no son cuentas anuales y de que faltan los pagos fraccionados del impuesto sobre sociedades.
- Migración **0136**; pruebas **fase 120** y `tests/budgetEngines.test.js`. La fase 80 (permisos) conoce las tablas nuevas.
- Medidor de los cinco casos en el ADR 0108: 83 operaciones cubiertas de 83.
### Cambiado
- El gráfico de tesorería marca el mes más bajo y se lee con doce meses en el móvil. La muestra de «Tesorería final» en su
  leyenda vuelve a ser una línea.

## [0.96.0] - 2026-12-22
### Añadido
- **Caso 5 de 5: «Asesores Mareta Alta» (ficticio)** (ADR 0107, diseño v0.96.0; criterios pendientes de validar):
  - **partes de horas** (`rate_cards`, `service_staff`, `service_jobs`, `timesheets`, `erp.save_timesheet`,
    `erp.wip_month_end`, `erp.bill_hours`): lo hecho y sin facturar, a tarifa, en la 4309 contra la 705; al facturar se da de
    baja y la diferencia va a la 705;
  - **facturas periódicas** (`recurring_invoices`, `erp.run_recurring`): todas las del mes de una vez, sin repetir ninguna;
  - **suplidos** (`outlays`, `erp.post_outlay`): del banco a la 440 y, en la factura, una línea sin impuesto ni retención;
  - **ficha de asesoría** (plantilla `advisory`, `erp.service_profitability`): coste por hora, rentabilidad por trabajo y por
    cliente, capacidad ociosa, utilización y realización;
  - los **contratos** pueden medir su avance en horas;
  - el caso `mareta_alta`, 2026 completo, cargado por meses.
- Pantallas «Partes de horas», «Rentabilidad por cliente», «Facturas periódicas» y «Suplidos» (Facturación), los suplidos en
  el formulario de facturas, la ficha y la pestaña de «Lo que hay detrás». `src/services.js` con sus pruebas.
- Migración **0135**; pruebas **fase 119** y `tests/services.test.js`. La fase 80 (permisos) conoce las tablas nuevas.
- Medidor de los cinco casos en el ADR 0107: de 39 a 78 operaciones cubiertas de 83.
### Cambiado
- Registrar una factura en el formulario de «Facturas» también confirma con un diálogo.
- Un contrato pregunta si el cliente promueve o contrata la obra y si es de edificación (AF-142). Solo con dos síes la venta
  va con inversión del sujeto pasivo. Pruebas en la fase 118.
- `erp.invoice_pending` mira solo su factura: cobrar una factura es unas cinco veces más rápido.

## [0.95.0] - 2026-12-22
### Añadido
- **Caso 4 de 5: «Construcciones Jable Oscuro» (ficticio)** (ADR 0106, diseño v0.95.0; criterios pendientes de validar):
  - **contratos largos** (`contracts`, `contract_revisions`, `contract_months`, `erp.save_contract`,
    `erp.contract_month_end`, `erp.contract_revise`, `erp.contract_certify`, `erp.contract_close`,
    `erp.contracts_month`): ingreso por grado de avance medido con los costes (705), hecho sin certificar en la 4309,
    certificado de más en la 4999 y provisión de la pérdida prevista (6954, 79544 y 4994);
  - **retenciones de garantía** en facturas emitidas y recibidas (`retentions`, `retention_moves`,
    `erp.release_retention`, `erp.retentions_reclass`, `erp.retentions_list`), en su propia subcuenta y separando lo que
    vence a más de un año;
  - **venta con inversión del sujeto pasivo** (`IGIC_ISP_V`): se activa al crear un contrato que la use;
  - **ficha de constructora** (plantilla `construction`): cartera, margen previsto y real, falta por gastar y saldos;
  - el caso `jable_oscuro`, 2026 completo con dos obras, cargado por meses.
- Pantallas «Contratos» y «Retenciones de garantía» (Facturación), la retención y el contrato en el formulario de
  facturas, la ficha y la pestaña de «Lo que hay detrás», con diálogo de confirmación en todo lo que crea.
  `src/contracts.js` con sus pruebas.
- Migración **0134**; pruebas **fase 118** y `tests/contracts.test.js`. La fase 80 (permisos) conoce los contratos.
### Corregido
- `erp.create_partner` numera bien la subcuenta de un tercero cuando el grupo tiene subcuentas que no son de terceros.

## [0.94.0] - 2026-12-21
### Añadido
- **Caso 3 de 5: tienda online «Malpaís Cosmética» (ficticio)** (ADR 0105, diseño v0.94.0; criterios pendientes de
  validar):
  - **liquidaciones** (`payment_intermediaries`, `settlements`, `erp.save_intermediary`, `erp.post_settlement`,
    `erp.settlements_month`): la venta entera a la 440 y, al liquidar, comisión a la 623, reembolsos y neto al banco;
  - **devoluciones esperadas** (`return_policies`, `sales_returns`, `return_months`, `erp.save_return_policy`,
    `erp.post_return`, `erp.returns_month_end`, `erp.returns_month`): 708 contra 4999, derecho a recuperar en la 300 y
    rectificativa cuando el paquete llega;
  - **caja diaria** con comisión fija por cobro, envío cobrado, pedidos, exportación y lo que cobra un intermediario;
  - **ficha de tienda online** (plantilla `online`): lo que deja cada pedido, total y por canal, y siete indicadores más;
  - el caso `malpais_cosmetica`, enero exacto y febrero a diciembre por regla, cargado por meses.
- Pantallas «Liquidaciones» y «Devoluciones» (grupo «Tienda online»), el día de una tienda online en «Caja diaria», la
  ficha y la pestaña de «Lo que hay detrás», con diálogo de confirmación en todo lo que crea. `src/online.js` con sus
  pruebas.
- Migración **0133**; pruebas **fase 117** y `tests/online.test.js`.
### Cambiado
- **AF-138:** el depósito del hotel lleva su IGIC al cobrarlo, con factura de anticipo (ADR 0069). Cambia cuándo se
  declara, no cuánto: enero del caso del hotel pasa de 30.200,24 a 30.567,88 € de IGIC repercutido. La 438, el GOP y el
  resultado no cambian. Fase 116 ajustada.
- «Cuenta por departamentos» habla de canales y contribución cuando la empresa no es un hotel. Está en el grupo «Caja y
  margen», que junta la caja, el recuento y los márgenes.
- **AF-137:** el ADR 0104 cita la NRV 16.ª del plan PYMES (fuente secundaria, pendiente de validar).
- **AF-139:** las familias de mercancía citan la Ley 7/1996, art. 17.3 (comercio minorista); el caso de salsas sigue con
  la Ley 12/2013 (cadena alimentaria).

## [0.93.0] - 2026-12-21
### Añadido
- **Caso 2 de 5: «Hotel Cardón Azul» (ficticio)**, 100 habitaciones en Tenerife Sur (ADR 0104, diseño v0.93.0;
  criterios pendientes de validar):
  - **estancias** (`stays`, `stay_accruals`, `erp.save_stay`, `erp.stay_month_end`, `erp.stay_checkout`,
    `erp.stay_no_show`, `erp.stay_nights`): depósito a la 438, lo dormido sin facturar a la 4309 a fin de mes (se da la
    vuelta al facturar), factura de salida con el depósito aplicado y no-show a la 759;
  - **paquetes** (`bundles`, `bundle_parts`, `erp.save_bundle`, `erp.bundle_split`, `erp.bundles_list`): el precio se
    reparte por precios sueltos con un solo redondeo; una línea de factura por parte;
  - **departamentos** (`departments`, `account_departments`, `erp.setup_hotel_departments`,
    `erp.assign_account_department`, `erp.post_internal_consumption`, `erp.departmental_pl`): cuenta por departamentos
    con el GOP, que cuadra con la PyG; comidas de personal (649) y invitaciones (627) al coste;
  - **ficha del hotel** (`erp.hotel_kpis` desde `erp.sector_kpis`, plantilla `hotel` en `business_facts`): ocupación,
    ADR, RevPAR, GOPPAR, margen GOP, coste de comida y bebida, de personal y comisiones;
  - el caso `cardon_azul` (17 pasos, enero exacto y febrero a diciembre por regla), cargado por meses.
- Pantallas «Estancias», «Paquetes» y «Cuenta por departamentos» (grupo «Hotel»), la ficha del sector con plantilla de
  hotel y la pestaña de hotel en «Lo que hay detrás», con diálogo de confirmación en todo lo que crea. `src/hotel.js` con
  sus pruebas; `src/retailKit.js` reúne lo que comparten Comercio y Hotel.
- Migración **0132**; pruebas **fase 116** y `tests/hotel.test.js`.
### Cambiado
- El área «Comercio» pasa a llamarse **«Comercio y hostelería»**.
- **AF-134:** el modelo 347 no recoge los resúmenes diarios de tiques (prueba en la fase 115).
- **AF-135:** el aviso de la familia de mercancía cita el art. 17.3 de la Ley 7/1996; `erp.save_goods_family` admite
  ventas en la 705.
- **AF-136:** «Caja diaria» y «Lo que hay detrás» dicen «un asiento por día, no uno por tique; el tique es una factura
  simplificada».
- **AF-132:** el ADR 0102 cita la NRV 13.ª del plan PYMES (fuente secundaria, pendiente de validar).
- La fase 80 conoce los parámetros nuevos (`p_bundle`, `p_stay`).

## [0.92.0] - 2026-12-21
### Añadido
- **Caso 1 de 5: supermercado «Autoservicio Tajinaste Rojo» (ficticio)** y el **área Comercio** (ADR 0103, diseño
  v0.92.0; criterios pendientes de validar):
  - **caja diaria** (`daily_sales`, `erp.post_daily_sales`, `erp.daily_sales_month`): un asiento al día por familias e
    IGIC, efectivo contado, tarjeta neta, comisión a la 626 y descuadre a la 678 / 778; el resumen va al libro registro
    (`document_kind = 'daily_summary'`). Una caja por día;
  - **recuento por familias** (`goods_families`, `goods_counts`, `erp.post_goods_count`, `erp.undo_goods_count`), mermas
    conocidas (`erp.record_shrinkage`) y **margen por familia** con la merma desconocida por el método del margen
    (`erp.goods_margin`);
  - **ficha del sector** (`business_facts`, `erp.save_business_facts`, `erp.sector_kpis`);
  - el caso `tajinaste_rojo` (16 pasos, enero exacto y febrero a diciembre por regla), cargado **por meses**
    (`case_loads`, `erp.case_continue`) para no pasar el tope de tiempo de cada llamada.
- Pantallas «Caja diaria», «Recuento y mermas», «Margen por familia», «Ficha del sector» y «Lo que hay detrás», con
  diálogo de confirmación en todo lo que crea. `src/retail.js` con sus pruebas.
- Migración **0131**; pruebas **fase 115** y `tests/retail.test.js`.
### Cambiado
- **AF-131:** un cobro o pago en divisa aplicado a una factura de anticipo sale al tipo de esa factura, con aviso en la
  pantalla de cobros y pagos (prueba en la fase 114).
- **AF-133:** el paso del caso de salsas con la compra fuera de la UE avisa de que la importación paga el IGIC en la
  aduana.
- **AF-128:** los comentarios del código y de las migraciones ya no nombran programas comerciales.
- **AF-129 / AF-132:** notas en los ADR 0100 a 0102 (numeración de las normas del plan PYMES según fuente secundaria;
  el fondo de comercio y sus 10 años, del Código de Comercio).
- Cargar un caso desde el Inicio sigue mes a mes cuando el caso lo pide, con «quedan N meses».

## [0.91.0] - 2026-12-20
### Añadido
- **Financiera III: moneda extranjera, plan PYMES** (ADR 0102, diseño v0.91.0; criterios de Control AF-127b,
  pendientes de validar):
  - **divisa y tipo** en facturas, cobros y pagos (`currency_code`, `fx_rate`, `book_fx_rate`, `total_amount_fc`,
    `amount_fc`; EUR y tipo 1 por defecto). El tipo se escribe «1 € = x divisa» y lo escribe quien estudia;
  - `erp.post_invoice` y `erp.preview_invoice` pasan cada línea a euros (importe / tipo) y calculan el IGIC o el IVA
    sobre la base en euros (`erp.fx_invoice_payload`);
  - **cobro o pago en divisa** (`erp.post_payment_fx`, desde `erp.post_payment`): la parte cobrada o pagada sale al tipo
    en libros y la diferencia va a la **768** o la **668**, por factura;
  - **cierre** (`erp.fx_year_end`, `erp.fx_year_end_preview`, `erp.fx_year_end_undo`): las partidas monetarias vivas, al
    tipo del 31-12, con un asiento por divisa y su detalle por factura (`invoice_fx_revaluations`); el anticipo (407) no
    se toca;
  - `erp.fx_open_items` (lo pendiente en divisa y en euros) e `erp.invoice_fx_history` (la ficha de la factura);
  - validaciones: un cobro en divisa solo se aplica a facturas de esa divisa, uno en euros no se aplica a una factura en
    divisa, y la divisa de una factura no cambia.
- El **asistente de cierre** gana el paso 12 «Diferencias de cambio»; en la pantalla del cierre, «Tipos de cambio al
  31-12» con vista previa, diálogo de confirmación y la explicación de monetaria y no monetaria.
- Facturas, cobros y pagos: selector de divisa y campo de tipo con su ayuda; la ficha de la factura enseña su divisa, el
  tipo inicial, el tipo en libros y las diferencias; el cobro o pago enseña lo que entra, lo que sale de libros y la
  diferencia antes de contabilizar.
- Caso «Salsas Laurisilva» (pasos 50 a 55): exportación de 10.000 USD, cobro parcial, compra, anticipo y pago en
  dólares, con empresas «(ficticio)». El 31-12 lo hace quien estudia desde el cierre.
- Migración **0130**; pruebas **fase 114** y `tests/fx.test.js`.
### Cambiado
- `erp.open_items` suma las puestas al día del cierre (en euros no cambia nada).
- El asistente de cierre tiene 15 pasos: las comprobaciones, el Impuesto sobre Sociedades y el cierre pasan a 13, 14 y
  15 (fases 42, 54, 58 y 60 ajustadas).

## [0.90.0] - 2026-12-20
### Añadido
- **Financiera II: inmovilizado completo y leasing, plan PYMES** (ADR 0101, diseño v0.90.0; criterios de Control
  AF-127a, pendientes de validar):
  - **leasing con tres preguntas** (`erp.lease_classify`): con un «sí» es financiero; con tres «no», operativo (la cuota
    es un gasto en la 621 y no se da de alta nada). Se amplía el arrendamiento financiero de Financiación (decisión de
    Diosvely) con el cálculo **al tipo del contrato** (`loans.rate_basis`): la última cuota ajusta el redondeo para que
    la deuda quede en la opción de compra;
  - **permuta** (`erp.asset_exchange` y su vista previa): comercial (771 / 671) o no comercial (sin resultado, con el
    valor razonable del recibido como tope), con la amortización hasta el día anterior y dos facturas (entrega y
    compra) para que el IGIC esté en el libro registro;
  - **compra de un negocio** (`erp.business_combination`): activos a valor razonable y fondo de comercio (204) por
    diferencia, amortizado en 10 años; error si el precio es menor que los activos;
  - el **deterioro del fondo de comercio no se revierte** (`reverse_asset_impairment` lo rechaza);
  - tabla `asset_operations` y `erp.asset_operations_list`.
- Pantalla **«Inmovilizado»**: botones Leasing (asistente de tres preguntas y tabla completa de cuotas), Permuta (los
  dos resultados antes de confirmar) y Comprar un negocio, todos con diálogo de confirmación; lista de operaciones
  hechas. Financiación explica el leasing al tipo del contrato.
- Caso «Salsas Laurisilva» (pasos 43 a 49): carretilla de gasoil (01-06), leasing de la furgoneta (01-07) con 6 cuotas,
  compra de «Salsas del Barranco (ficticia)» (01-10) y permuta de la carretilla (01-11). El 31-12 lo hace quien estudia.
- Migración **0129**; pruebas **fase 113** (fases 97 y 112 ajustadas: 5 pasos más del caso, y el banco y el 31-12 con
  las cuotas del leasing) y `tests/leasing.test.js`.
### Cambiado
- **AF-125 (opción A):** nota en el ADR 0100 y en la pantalla de inversiones sobre la exención del dividendo de una
  participación de al menos el 5 % con más de un año (pendiente de validar).
- **AF-126:** sin nombres comerciales en los textos (es.js, en.js) ni en el glosario: «los ERP profesionales».

## [0.89.0] - 2026-12-20
### Añadido
- **Financiera I: instrumentos financieros de activo, plan PYMES** (ADR 0100, diseño v0.89.0; criterios de Control
  AF-124). Tres categorías de la NRV 8.ª, elegidas al comprar y sin cambio posterior:
  - **mantenidos para negociar** (540 / 541): a valor razonable, los cambios a la 763 o la 663 y la comisión de compra a
    la 669;
  - **coste amortizado** (251): con el tipo de interés efectivo; el cupón devengado a la 546 y el resto a la inversión;
  - **coste** (250): coste menos deterioro (696 contra la 296);
  - `financial_assets`, `financial_asset_events`, `erp.fa_effective_rate`, `erp.fa_schedule`, `erp.fa_post_purchase`,
    `erp.fa_post_dividend` (el dividendo de beneficios anteriores a la compra reduce la inversión), `erp.fa_year_end` y
    su vista previa (intereses con meses enteros, valor razonable y deterioro), `erp.fa_post_sale` (766 / 666) y
    `erp.fa_overview`;
  - el asistente de cierre gana el paso 11 **«activos financieros»** (las comprobaciones pasan al 12, el impuesto al 13
    y el cierre al 14).
- Pantalla **«Inversiones financieras»** (Tesorería › Inversiones): las tres cajas con su explicación, la ficha de cada
  activo con su tabla del TIE, compra, dividendo, cierre y venta con diálogo, y la nota del plan normal (cuenta 133).
- Caso «Salsas Laurisilva»: de junio a octubre, una participación que no cotiza (3.000), un dividendo de 120 de
  beneficios de 2025 (contra la 250), un bono a 3 años (4.800, TIE 4,4538 %) y 500 acciones para negociar (5.000 + 15).
  El 31-12 lo hace quien estudia (intereses 105,73, valor razonable +400, deterioro 280).
- Cuentas 296 y 696 en la plantilla del PGC (pendientes de validar con el cuadro del PGC PYMES).
- Migración **0128**; pruebas **fase 112** (fases 1, 2, 42, 54, 58, 60, 65 y 97 ajustadas en recuentos y números de paso) y
  `tests/investments.test.js`.
### Cambiado
- **Control sobre la v0.88 (AF-122):** vuelve el «pendiente de validar» de AF-59 (subcuentas 6653 y 6657) y AF-60
  (comisión de devolución sin IVA) en los ADR 0073 y 0074; AF-62 se queda; el ADR 0099 recoge la delegación en el
  planificador.
- **AF-123:** sin nombres comerciales que comparan en el README («con la lógica de un ERP profesional») ni en la ayuda
  del inmovilizado («como el módulo de activos fijos de un ERP»).

## [0.88.0] - 2026-12-20
### Cambiado
- **Cierre y limpieza: pendientes resueltos** (ADR 0099, diseño v0.88.0; decisiones del planificador):
  - **AF-45:** cerrar el ejercicio con el paso «financiación» pendiente (intereses sin devengar, préstamos sin
    reclasificar a corto o cuotas vencidas) da el aviso `financing_pending`; se cierra solo aceptando los avisos;
  - **AF-61:** el factoring con recurso devuelto va a **430 D / 432 H** (antes 4315), con la comisión repercutida
    también a la 430, y el cobro posterior sale de la 430 (`erp.bill_unpaid_account`);
  - textos: AF-42 (el diferido, al tipo del ejercicio, se avisa), AF-54 (la previsión no incluye el modelo 202), AF-55,
    AF-59 y AF-62 (sin «pendiente»), AF-60 (la comisión repercutida, sin IVA), AF-64 (periodo medio de pago, criterio
    del ERP) y AF-91 (contrato corto bajo el mínimo: 0 %, con su duda), en es.js, en.js y los ADR 0040, 0070, 0071,
    0073, 0074, 0076, 0077, 0089 y 0096. AF-68 sigue como parámetro.
- **Código sin avisos:** el lint pasa de 57 avisos a 0 sin cambiar el comportamiento (las cargas leen y enseñan por
  separado; los reinicios, con estado derivado al pintar) y `npm run lint` lleva `--max-warnings 0`.
- La clave del CAPTCHA pasa a `src/captcha.js`.
- README: el estado actual en un párrafo.
### Añadido
- `scripts/crear-releases.sh` y el flujo manual **«Releases»** de GitHub Actions: la etiqueta y la Release de cada
  versión desde la v0.45.0, sobre su commit de fusión y con su apartado del CHANGELOG.
- Textos de los avisos del cierre `financing_pending` y `grants_not_imputed` (este último salía sin texto).
- Migración **0127**; pruebas **fase 111** (y fase 91 ajustada en la devolución del factoring) y `tests/lint.test.js`.
### Quitado
- La tesorería del mes (AF-120) sale del plan: con las facturas del caso sin cobrar ni pagar saldría absurda.

## [0.87.0] - 2026-12-20
### Añadido
- **Pronóstico II: ¿acertó la previsión? Acierto y escenarios** (ADR 0098, diseño v0.87.0; criterios de Control AF-117:
  la foto guardada se compara sin recalcular con el cierre real, por partida y por tipo; AF-119: los escenarios son
  supuestos y solo mueven lo estimado).
  - `erp.management_close`: el cierre real del mes en formato de gestión (ventas − coste variable estándar − fijos
    reales − extraordinarios reales), con las desviaciones de coste aparte;
  - `erp.forecast_accuracy_calc`: el acierto de una foto por partida, por tipo (real, comprometido, estimado, fijos) y
    por producto: error, error absoluto y error %; solo de un mes cerrado;
  - `forecast_accuracy` y `erp.measure_forecast`: el historial de mediciones (medir no cambia la foto; dos veces da lo
    mismo);
  - `erp.forecast_scenarios`: pesimista, base y optimista con el ritmo y el precio medio de lo estimado ± %; lo real y
    lo comprometido no cambian; un escenario se puede guardar como foto (`erp.save_forecast` con `scenario`).
- **Pantalla «Previsión»** con pestañas: «¿Acertó?» (la tabla de previsión frente a cierre real, el error por tipo con
  barra y el detalle por producto, «Guardar la medición» con diálogo) y «Escenarios» (tres columnas, controles de ritmo
  y precio, el abanico en SVG con el cierre real marcado y «Guardar como foto» con diálogo).
- Caso «Salsas Laurisilva»: la foto del 15-05-2026, las ventas del 16 al 31 de mayo y la nómina de mayo contabilizada.
- Migración **0126**; pruebas **fase 110** y `tests/forecastAccuracy.test.js` (el error por tipo y el escenario).
### Cambiado
- **AF-118 (decidido por Diosvely):** la pimienta picona del mojo picón es seca: se paga a 60 días con el aceite. La
  tesorería mensual no cambia; proveedores a 30-09-2026: 28.172,06 (fase 108 y ADR 0096 ajustados).
- Fases 100 a 103 y 109: con mayo contabilizado en el caso, cuentan también la nómina y las ventas de mayo.

## [0.86.0] - 2026-12-20
### Añadido
- **Pronóstico I: previsión de gestión del cierre de mes** (ADR 0097, diseño v0.86.0; criterios de Control AF-82: lo
  real va por devengo, también lo no facturado; lo comprometido y lo estimado no generan asientos; cada importe dice de
  qué tipo es; se llama previsión de gestión, no PyG; incluye los costes variables de venta).
  - `erp.forecast_month`: real hasta la fecha de corte (ventas facturadas por producto y fijos prorrateados por días),
    comprometido (pedidos confirmados, nómina en borrador, amortización, contratos fijos y finiquitos) y estimado (ritmo
    de ventas en cajas enteras hacia abajo y nunca negativo), frente al presupuesto (margen con precio, volumen, mezcla
    y costes de venta; fijos; extraordinarios);
  - `erp.payroll_preview`: la nómina del mes calculada, sin recibos ni asiento;
  - `customer_orders` y `erp.save_customer_order` (pedidos confirmados), `fixed_contracts` y `erp.save_fixed_contract`
    (seguro, gestoría…);
  - `erp.save_forecast` (la foto, en `forecast_runs` y `forecast_lines`), `erp.forecast_snapshots` y `erp.forecast_zoom`
    (de cada importe a su origen);
  - la línea de la factura emitida guarda el producto vendido y sus cajas.
- **Pantalla «Previsión»** (Costes › Presupuesto y control): fecha de corte, la tabla con los tres tipos en color y con
  texto, la barra apilada del resultado previsto frente al presupuesto (SVG), la explicación de la diferencia, las cajas
  de cada producto, el zoom de cada importe y «Guardar foto» con diálogo de confirmación.
- Caso «Salsas Laurisilva» a 15-05-2026: ventas del 1 al 15 de mayo, pedidos confirmados, horas de mayo y contratos.
- Migración **0125**; pruebas **fase 109** y `tests/forecast.test.js` (el reparto real, comprometido y estimado).
### Cambiado
- **AF-116 (decidido por Diosvely):** la verdura, fresca y perecedera, se paga a 30 días desde la entrega (regla nueva
  `purchases_fresh`); el aceite y los envases, a 60. Cita corregida: Ley 12/2013, art. 9.1.d y 14 bis.1.a, que remiten a
  la disposición adicional primera de la Ley 15/2010. Proveedores a 30-09-2026: 27.272,06 (fase 108 ajustada).

## [0.85.0] - 2026-12-20
### Añadido
- **Costes XI: presupuesto maestro** (ADR 0096, diseño v0.85.0; criterios de Control AF-115: el flexible es gestión,
  sin norma contable; plazos de pago, art. 4 de la Ley 3/2004; Seguridad Social, art. 56.1 del RD 1415/2004; IGIC e IRPF
  trimestrales).
  - `erp.budget_flexible`: el presupuesto con las cajas reales; estático − flexible = volumen + mezcla y flexible −
    real = precio, costes y fijos; cuadra con `erp.budget_vs_actual`;
  - reglas de cobro y pago por empresa (`budget_cash_rules`) y **líneas de caja** del presupuesto aprobado
    (`budget_cash_lines`, cada importe con su mes de devengo, su cuenta y su fecha de cobro o pago: la base del
    pronóstico de la v0.86);
  - `erp.budget_cash` (los meses con cobros, pagos, saldo y tesorería final; los impuestos marcados; la tesorería
    negativa como necesidad de financiación) y `erp.budget_working_capital` (clientes, proveedores, acreedores, Hacienda,
    Seguridad Social y tesorería a una fecha);
  - `erp.save_budget_cash_rules` y `erp.save_budget_cash_opening`.
- **Pestañas nuevas en Costes › Presupuesto:** «Flexible» (tabla y puente estático → flexible → real), «Tesorería»
  (tabla, barras de cobros y pagos con la línea de la tesorería en SVG, meses de impuestos marcados, tesorería de partida
  y reglas editables con diálogo de confirmación) y «Circulante previsto».
- Caso «Salsas Laurisilva»: los supuestos del §3.2 y 20.000 € de tesorería a 1 de julio de 2026.
- Migración **0124**; pruebas **fase 108** y `tests/budgetCash.test.js` (el calendario de cobros y pagos).
### Cambiado
- `erp.set_budget_status` genera las líneas de caja al aprobar y las quita al volver a borrador.
- **AF-114 (textos):** nota de capacidad en las tarjetas «Cerrar una línea» y «Hacer o comprar» y en el ADR 0095.

## [0.84.0] - 2026-12-17
### Añadido
- **Costes X: decisiones a corto plazo (simuladores)** (ADR 0095, diseño v0.84.0; criterios de Control AF-113:
  criterio de gestión sin norma contable propia). **Solo análisis: no crea asientos ni cambia el caso.**
  - cinco funciones de solo lectura con parámetros en jsonb y los datos del caso por defecto (`erp.decide_case`):
    `erp.decide_special_order`, `erp.decide_min_price`, `erp.decide_scarce_resource`, `erp.decide_drop_line` y
    `erp.decide_make_or_buy`;
  - cada una devuelve las tres columnas (diferencial, oportunidad y «no cuenta» con su motivo), el resultado y la
    recomendación.
- **Pantalla «Decisiones»** en Costes › Presupuesto y control: cinco tarjetas (pedido especial, precio mínimo, recurso
  escaso, cerrar una línea y hacer o comprar), cada una con su simulador, la tabla de tres columnas, la barra de ganar o
  perder, la frase-gancho, la recomendación en una frase y el botón «volver al caso». En las salsas, el aviso de la
  cadena alimentaria (art. 12 ter de la Ley 12/2013); el precio mínimo solo está en la imprenta.
- Migración **0123**; pruebas **fase 107** y `tests/decisions.test.js` (las cinco decisiones como funciones puras).
### Cambiado
- **AF-111 (textos):** en la nota del coste por inductor, en la de la norma del ABC y en el ADR 0094 (punto 3): «la norma
  4.ª pide llevar a gasto la subactividad de los costes fijos; aquí, para simplificar, se aplica a todo el coste de la
  actividad».
- **AF-112 (textos):** la fila de la comparación del ABC dice «Gastos generales, tasa por hora de máquina» (la tasa no
  siempre es 20 €/h).

## [0.83.0] - 2026-12-17
### Añadido
- **Costes IX: costes ABC (por actividades) en la imprenta** (ADR 0094, diseño v0.83.0; criterios de Control AF-110:
  Resolución del ICAC de 14-04-2015, norma 4.ª). **Solo analítico: no crea asientos.**
  - **actividades del mes** (`abc_activities`) con su coste (el reparto a mano de los indirectos reales), su inductor y
    la cantidad normal al mes, y el **consumo de cada pedido** (`abc_driver_usage`);
  - `erp.abc_month`: coste por inductor sobre la cantidad normal (sobre la real si la supera), asignado a cada pedido,
    **capacidad no usada** a gasto por actividad, cuadre con los indirectos reales (aviso si no suman), comparación con
    el reparto tradicional (`order_month`: sobrecosteado o subcosteado, coste y margen) y la conciliación de los dos
    métodos;
  - `erp.save_abc_activities` y `erp.save_abc_usage` (con permiso de escritura).
- **Pantalla «Costes ABC»** en Costes › Costes por pedidos: actividades e inductores, consumo por pedido, reparto y
  capacidad no usada, **barras emparejadas en SVG** (tasa frente a ABC, con el pedido subcosteado resaltado), capacidad
  no usada por actividad, conciliación y la frase de la lección. Formulario para repartir con diálogo de confirmación.
- Caso «Imprenta Tabaiba Azul»: las cuatro actividades y los consumos de mayo (§3) y un paso guiado nuevo (11). Las
  empresas del caso que ya existían reciben los datos con la migración.
- Migración **0122**; pruebas **fase 106** y `tests/abc.test.js` (el reparto ABC como función pura).
### Corregido
- **AF-108:** con el almacén activo, el paso 8 del asistente de cierre (inventario) ya no cuenta la 31 / 32 (las deja el
  cierre mensual del almacén): queda «no aplica» o «revisar» si no hay otras existencias. Antes se quedaba «pendiente»
  sin poder completarse. Prueba en la fase 104.
### Cambiado
- **AF-107 (textos):** la norma que deja fuera comercial y administración son las **7.ª y 8.ª** de la Resolución del
  ICAC de 14-04-2015 (no la 4.ª): nota del margen, fuente de «¿Procesos o pedidos?» y ADR 0093.
- **AF-109 (textos):** al entregar un pedido, «el ingreso es de la fecha de entrega: emite su factura con esa fecha antes
  de cerrar el mes»; la nota de la NRV 14.ª cita el encargo sin otro uso con derecho de cobro (2.1.c y 2.2).

## [0.82.0] - 2026-12-17
### Añadido
- **Costes VIII: costes por pedidos en una imprenta** (ADR 0093, diseño v0.82.0; criterios de Control AF-106:
  Resolución del ICAC de 14-04-2015, normas 2.ª, 4.ª y 6.ª):
  - **pedidos** (`work_orders`) con cliente, precio pactado y estado (en curso, terminado, entregado); el ingreso se
    reconoce a la entrega (NRV 14.ª) y un pedido con derecho de cobro por grado de avance se rechaza (fuera de esta
    versión);
  - **horas** de mano de obra y de máquina por pedido y día (`order_hours`); el `order_id` de los vales (0120) pasa a
    ser clave del pedido; un pedido cerrado no admite vales ni horas;
  - **tasa predeterminada anual** (`overhead_rates`) = indirectos presupuestados / horas de máquina a capacidad normal,
    en parte fija y variable; no cambia con horas cargadas en el año;
  - **hoja de costes** (`erp.order_sheet`): material (vales − devoluciones) + horas × coste de la hora del mes (MO
    directa real / horas directas) + horas de máquina × tasa; margen analítico;
  - **cierre del mes** (`erp.order_month_close`): subactividad = indirectos fijos × (1 − real / normal) a gasto; resto
    al coste de ventas si es como mucho el 5 % de lo aplicado, o repartido entre los pedidos del mes en proporción a
    lo aplicado; la producción en curso nunca por encima del coste real; asiento 330 / 710 (y 350 / 712 si hay
    terminados sin entregar), que el mes siguiente se revierte; cuadre con el grupo 6; se reabre con contraasiento.
- **Pantalla «Pedidos»** en Costes: lista con margen, hoja de costes imprimible con «Explicar», horas y estado del
  pedido, cierre de indirectos con cascada en SVG, cuenta de gestión frente a PyG, costes reales del mes, tasa del año y
  «¿Procesos o pedidos?». En «Almacén», el vale puede ir a un pedido. Diálogos de confirmación en todo lo que crea.
- **Caso nuevo «Imprenta Tabaiba Azul, S. L. (ficticia)»**, mayo de 2026: tasa 20 €/h; P-101 7.050 y P-102 3.600
  (márgenes 2.450 y 1.200), P-103 8.550 en curso; subactividad 610, resto 140 al coste de ventas; resultado de gestión
  = PyG contable = 1.400. Diez pasos guiados.
- Migración **0121**; pruebas **fase 105** y `tests/orders.test.js` (la hoja de costes y la regla del 5 % como funciones
  puras).
- La guardiana de permisos (fase 80) prueba también los pedidos (`p_order`, `order_id`); `docs/permisos.md` regenerado.
### Corregido
- **AF-102:** el impuesto no recuperable (prorrata o recargo de equivalencia) entra en el precio del kárdex, repartido
  por base entre las líneas de su tipo; antes el kárdex recibía solo la base y compras y almacén no cuadraban. Prueba en
  la fase 104.
- **AF-105:** con el almacén activo, el inventario del cierre rechaza la 31 / 32 (ya las recoge el cierre de almacén de
  cada mes) y no las pide; el paso 8 del asistente de cierre lo explica. Prueba en la fase 104.
### Cambiado
- **AF-103 (textos):** el método de valoración «se mantiene en el tiempo»; cambiarlo otro año es un cambio de criterio.
- **AF-104 (textos):** sin «pendiente» en las diferencias de recuento: son gasto del periodo (criterio del ERP); una
  merma propia del proceso sí es coste del producto.
- **AF-99:** el ADR 0091 recoge la decisión de Diosvely (lectura A) y su razón, sin «pendiente».

## [0.81.0] - 2026-12-16
### Añadido
- **Costes VII: almacén con inventario permanente (vales, precio medio y FIFO)** (ADR 0092, diseño v0.81.0):
  - **materiales** con su unidad, su cuenta de existencias (31 o 32) y de compras (601 o 602); **método de valoración
    por empresa y año** (precio medio ponderado por defecto, o FIFO; el LIFO no): no se cambia en un año con
    movimientos;
  - **kárdex** (`stock_moves`): entrada por compra desde la factura recibida (material y cantidad en la línea), salida
    con vale a un centro de coste (`order_id` preparado y vacío para la 0.82), devolución al coste con el que salió y
    regularización por recuento. Sin stock negativo; en orden de fecha; nada en un mes cerrado;
  - **precio medio** recalculado en cada entrada y **FIFO** por lotes (`stock_lots`), las dos con la misma función
    (`erp.stock_valuate`), que también usa **`erp.stock_compare_methods`** (sin guardar nada);
  - **cierre de almacén del mes** (`erp.stock_close_month`): el saldo final del kárdex contra la variación de
    existencias (31 / 611 o 32 / 612), con el **cuadre obligatorio** compras − variación = vales + diferencias de
    inventario; se puede reabrir con contraasiento;
  - **enlace con costes:** con el almacén activo, el material de cada centro sale de los vales y las diferencias de
    inventario van a lo no incorporable; el cuadre con el grupo 6 suma la 611 / 612 a sus compras.
- **Pantalla «Almacén»** en Costes: kárdex con gráfico del saldo, vales y devoluciones, recuento, cierre del mes con el
  cuadre, comparar métodos (con la lección del diseño) y materiales. Diálogos de confirmación en todo lo que crea.
- **Caso «Salsas Laurisilva»:** el aceite de mayo a precio medio (dos compras, dos vales, una devolución y el
  recuento), con su cierre de almacén en «completo» (310 / 611 1.347,86). Pasos 30 a 33.
- Migración **0120**; pruebas **fase 104** y `tests/stock.test.js` (precio medio y FIFO como funciones puras).
### Cambiado
- **AF-101 (textos):** la pregunta de la indemnización exenta y la leyenda de lo pactado por encima de la legal.
- **AF-99:** el ADR 0091 dice que las vacaciones del finiquito quedan fuera del coste como simplificación (lectura A).
- La 31 y la 32 las mueven el inventario del cierre o el cierre de almacén (cuentas controladas).

## [0.80.0] - 2026-12-16
### Añadido
- **Costes VI: la mano de obra de la nómina real, en tarifa y eficiencia** (ADR 0091, diseño v0.80.0):
  - **Ficha de costo ampliada** (AF-98): horas estándar por unidad y €/h estándar de los centros de fábrica, con su
    mano de obra a capacidad normal. Las tasas y el estándar por caja no cambian;
  - **una sola fuente de mano de obra**: en un mes con nómina, la mano de obra de cada centro sale de la nómina,
    repartida por horas (`erp.cost_month_inputs` y `erp.payroll_center_cost`); la del parte no se suma;
  - **qué entra en el €/h** (AF-99): sin la indemnización ni las vacaciones de un finiquito con su Seguridad Social,
    que van a lo no incorporable;
  - **`erp.labour_variance`**: por centro, €/h real, horas estándar del trabajo, tarifa, eficiencia, subactividad de la
    mano de obra, efecto en el coste y el puente con la desviación de conversión (al céntimo).
- **Pestaña «Mano de obra»** en el Escandallo: las cifras del mes, el aviso de horas pagadas (AF-100), un gráfico de
  dos barras por centro con su frase, la tabla de tarifa y eficiencia y el puente. En la Ficha de costo, las horas y
  el €/h estándar; en el Parte del mes, de dónde sale la mano de obra.
- **Caso «Salsas Laurisilva»:** abril en costes (compras, suministros, gestoría, seguro, amortización y parte), en
  borrador, con la mano de obra de la nómina de abril. Pasos 26 a 29.
- Migración **0119**.
### Cambiado
- **AF-94:** en el despido objetivo, la exención del IRPF llega hasta lo que correspondería por improcedente (art. 7.e
  LIRPF); el campo de indemnización pactada aparece también en «objetivo». La cotización no cambia.
- **AF-95:** con antigüedad anterior al 12-02-2012, el tope del improcedente es de 720 días de salario (DT 11.ª ET).
- **AF-96:** la indemnización pactada solo se envía y se tiene en cuenta en improcedente u objetivo.
- **AF-97 y AF-92 (textos):** sin «pendiente de Control» en el aviso del art. 49.2 ET; el ADR 0090 cita el art. 147.1
  LGSS y el 87.2.3.º y 87.3 RIRPF, y añade lo que queda fuera; el comparador dice que el improcedente se calcula como
  reconocido; textos de contingencias comunes, antigüedad y situación 2 del modelo 145.
- Un presupuesto nuevo copia los fijos del último mes con su mano de obra de la nómina.
### Pruebas
- **Fase 103** (nueva): la ficha ampliada, abril (actividades, subactividad, coste, cuadre 28.204,33, desviación
  989,82), la mano de obra (tarifa, eficiencia, subactividad, efecto) y el puente al céntimo, AF-99 con la baja de Luis
  y RLS. Fase 102: AF-94, AF-95 y AF-96. Fases 97 a 99: recuentos.
- `tests/costs6.test.js`: las fórmulas de tarifa y eficiencia con las cifras de abril; `tests/finiquito.test.js`: AF-96.

## [0.79.1] - 2026-12-14
### Corregido
- **La barra del coste al neto** (recibo de salario): los tramos estrechos, como el IRPF y la Seguridad Social del
  trabajador, no enseñaban su importe. Ahora va debajo de la barra, con una rayita hasta su tramo; si hay dos estrechos
  seguidos, uno se escribe hacia la izquierda y el otro hacia la derecha, para que no se pisen (petición de Diosvely).
### Pruebas
- `tests/nomina.test.js`: todos los tramos con importe (caso de Lucía: IRPF 6 % y SS del trabajador 5 %) y tramos en el
  borde o a cero.

## [0.79.0] - 2026-12-13
### Añadido
- **Nómina III: liquidación, finiquito e indemnización** (ADR 0090, diseño v0.79.0):
  - **`erp.termination_calc`**, todo en SQL y paso a paso: salario de los días del último mes, pagas pendientes,
    vacaciones no disfrutadas, salario regulador, antigüedad, indemnización por causa con su tope (y la regla de 45
    días antes del 12-02-2012), cotización complementaria de las vacaciones e IRPF con la exención del art. 7.e LIRPF
    y la reducción del 30 %;
  - **`erp.post_termination`**: el asiento con la **641 Indemnizaciones** y la baja del empleado; se deshace con la
    anulación de nóminas;
  - **`erp.termination_compare`**: las causas una al lado de otra, sin contabilizar.
- **Pantalla «Baja y finiquito»** (área Personal): la causa en tarjetas con su explicación, el finiquito y la
  indemnización por separado, el cálculo numerado, el asiento y un diálogo antes de contabilizar.
- **Recibo de saldo y finiquito** imprimible en A4, normal y explicado, con el aviso del art. 49.2 ET.
- **Comparador de causas**: cuánto cobraría el trabajador según la causa.
- El **zoom en gastos de personal** baja también a la **641**.
- Migración **0118**: `terminations`, tipo de nómina (mes o finiquito), indemnización en el recibo,
  `erp.termination_compute`, `erp.termination_calc`, `erp.termination_compare`, `erp.post_termination`, y
  `erp.personnel_drilldown`, `erp.cancel_payroll`, `erp.run_payroll`, `erp.irpf_quota` y `erp.irpf_compute` ampliadas.
### Cambiado
- **AF-89:** el tipo mínimo (2 % o 15 %) se aplica también al regularizar.
- **AF-90:** con más de dos descendientes la base de la retención baja 600 €; ADR 0089 con lo que no se modela y los
  mínimos ya validados; ADR 0088 cita la DA 61.ª de la LGSS para la tarifa AT/EP.
- **Caso «Salsas Laurisilva»:** liquidación de Luis en mayo (despido objetivo: finiquito 2.114,44 · indemnización
  2.243,84 · líquido 4.220,82). Su alta pasa al 01-03-2024 y el plus de transporte a extrasalarial; abril no cambia.
- Las nóminas de mes no incluyen a quien tiene la baja contabilizada.
### Pruebas
- **Fase 102** (nueva): cada cifra de Luis, el asiento, el zoom de la 641, el modelo 111, el control de la 465 y la
  476, el comparador, el fin de temporal, el improcedente con exceso y reducción, el tope, la antigüedad anterior a
  2012, la baja voluntaria y deshacerla, la baja a mitad de mes, las pagas sin prorratear, RLS y el borrado.
- **Fase 101** con las pruebas de AF-89 y AF-90 y el 111 del 2.º trimestre con el finiquito; recuentos en las fases
  97 y 100.

## [0.78.0] - 2026-12-13
### Añadido
- **Nómina II: la retención de IRPF con el procedimiento general de Hacienda y el recibo explicado** (ADR 0089, diseño
  v0.78.0):
  - **parámetros del IRPF por año** (`irpf_params`, cifras de 2026): sin parámetros del año, no se calcula;
  - **modelo 145 en la ficha del empleado** (situación familiar, descendientes, ascendientes, discapacidad, contrato
    de menos de un año) y **acumulados de partida** (lo cobrado, cotizado y retenido antes de usar el cálculo);
  - **cada concepto dice cómo cuenta**: salarial o no, si cotiza, si tributa, por mes o por día y fijo o variable;
  - **`erp.irpf_calc`**: retribuciones del año, rendimiento neto, reducción, base, mínimo personal y familiar, escala,
    límite del 43 %, tipo truncado a dos decimales y **regularización** (si la cuota no cambia, se mantiene el tipo);
  - el **modelo 111** suma la base de IRPF de cada nómina y cuadra con la 4751.
- **Pantalla «IRPF del trabajador»**: el tipo en grande, la escalera de barras del cálculo, el mínimo personal y
  familiar, el 43 % frente a la escala y la regularización (antes → ahora).
- **Recibo de salario** con la estructura oficial (cabecera con dirección y código de cuenta de cotización ficticios,
  código y cuantía × precio, pie con las bases, los cuatro apartados de la empresa), botón **«Explicar»** (bloques
  numerados y leyenda), una ayuda en cada línea e **impresión A4** en dos versiones: el recibo y el recibo explicado.
- **Área «Personal»** en el menú lateral, como Costes o Contabilidad: nómina, recibo e IRPF; convenio y horas; zoom en
  gastos de personal. Sale de Gestión empresarial.
- Migración **0117**: `irpf_params`, `irpf_openings`, columnas del modelo 145 en `employees`, atributos de los
  conceptos, `erp.payslip_core`, `erp.irpf_calc`, `erp.irpf_opening_suggest`, `erp.save_irpf_opening`,
  `erp.save_payroll_header`, y `erp.payslip_calc`, `erp.run_payroll`, `erp.save_employee`, `erp.save_agreement` y
  `erp.withholding_summary` ampliadas.
### Cambiado
- **AF-84:** AT/EP 1,95 % en fábrica y 1,50 % en oficina (antes 3,00 % y 1,00 %); 1,50 % por defecto en la ficha.
- **AF-85:** las bases mínimas por grupo ya no están «pendientes»: Orden PJC/297/2026, art. 3 (ADR 0088).
- **Caso «Salsas Laurisilva»:** modelo 145 y acumulados de enero a marzo; abril recalculado (bruto 10.565,00 ·
  Seguridad Social 3.454,41 + 687,39 · IRPF 855,18 · neto 9.022,43 · coste 14.019,41). El peón cobra por días.
### Pruebas
- **Fase 101** (nueva): los seis cálculos paso a paso, el 43 %, el truncado, la regularización de Marta (9,40 → 9,60 %)
  y Jorge que se queda en 9,11, los totales y el asiento de abril, el modelo 111, los atributos de cada concepto, los
  tipos mínimos, un concepto que cotiza y no tributa, el tipo manual, 2027 sin parámetros, RLS y el borrado.
- **Fase 100** con las cifras nuevas de abril; **fase 44** con AT/EP explícito (el valor por defecto cambia).

## [0.77.0] - 2026-12-13
### Añadido
- **Nómina I: convenio, cotización completa, horas por centro y zoom en gastos de personal** (ADR 0088, diseño v0.77.0):
  - **convenio de práctica (ficticio) por empresa y año**: grupos profesionales con su grupo de cotización y salario
    base, antigüedad por trienios, pluses (cotizan o no), pagas extra (prorrateadas o no) y precio de la hora extra;
    se copia al año siguiente para calcular la nómina antes de que llegue;
  - **ficha del empleado** con su grupo del convenio y su fecha de antigüedad;
  - **cotización completa**: base de contingencias comunes (con la base mínima del grupo: si queda por debajo, sube y
    avisa; y el tope con la solidaridad) y de profesionales (= comunes + horas extra); cada cuota redondeada por
    separado, MEI sobre comunes, horas extra aparte (23,60 % + 4,70 %; fuerza mayor 12 % + 2 %) y desempleo de
    contrato temporal (6,70 % + 1,60 %);
  - **horas por empleado, mes y centro de coste**: las horas extra van a la nómina y el coste (bruto + Seguridad Social
    de la empresa) se reparte entre centros por las horas;
  - **un concepto por línea** en cada nómina y el **zoom** `erp.personnel_drilldown`: partida 6 de la PyG → 640 / 642
    → asiento → nóminas → conceptos → horas por centro, con la diferencia de cada nivel (0 = cuadra).
- **Pantallas** en Gestión › Personas: **«Convenio»**, **«Horas por centro»** (rejilla empleado × centro y el coste por
  centro), **«La nómina, explicada»** (recibo de salario con devengos, deducciones, bases y aportación de la empresa,
  cada línea con su cálculo, y una barra del coste al neto) y **«Zoom en gastos de personal»** (paneles nivel a nivel,
  migas de pan y el cuadre visible). La partida 6 de la PyG enlaza al zoom.
- **Caso «Salsas Laurisilva»:** convenio 2026, plantilla de seis, horas y la nómina de abril contabilizada (bruto
  10.565,00 · Seguridad Social 3.537,65 + 687,39 · IRPF 1.056,50 · neto 8.821,11 · coste 14.102,65). Marzo no cambia.
- Migración **0116**: `ss_group_bases`, `labor_agreements`, `agreement_groups`, `agreement_bonuses`, `payroll_hours`,
  `payslip_lines`, columnas nuevas en `employees` y `payslips`, `erp.save_agreement`, `erp.copy_agreement`,
  `erp.save_payroll_hours`, `erp.payroll_center_split`, `erp.personnel_drilldown`, y `erp.payslip_calc`,
  `erp.run_payroll` y `erp.save_employee` ampliadas.
### Cambiado
- **AF-80:** en «Presupuesto frente a real», la fila «Costes» nombra también los costes variables de venta y la ayuda
  de la tabla dice que el presupuesto no los tiene.
- **AF-81:** la pantalla y el ADR 0087 explican que la mezcla se lee en conjunto (el rojo sale +1.036,54 €, pero lo que
  cuenta es el total, −195,26 €).
- **AF-83:** criterios de Control de la nómina en el ADR 0088 (empleados ficticios, pagas extra devengadas cada mes,
  tipos de la orden de cada año, horas por centro y registro de jornada solo para explicarlo).
### Pruebas
- **Fase 100** (nueva): las seis nóminas cifra a cifra y la de Marta línea a línea, los totales, el asiento, el reparto
  por centro, el zoom (diferencia 0 en cada nivel; partida 6 de abril = 14.102,65), Sara temporal, la base mínima y el
  tope, años sin convenio o sin tipos, las horas, RLS y el borrado.
- Fase 44: cuenta 11 tipos de 2026 en lugar de 9 (los dos de horas extra); sus cifras no cambian.
- `tests/nomina.test.js`: el recibo de Marta, la barra del coste al neto, la rejilla de horas y el periodo del zoom.

## [0.76.0] - 2026-12-13
### Añadido
- **Costes V: presupuesto anual y presupuesto frente a real** (ADR 0087, diseño v0.76.0):
  - **presupuesto anual** por empresa, guardado por **mes × producto** (cajas y precio previstos) y **mes × cuenta**
    (fijos, en la fábrica o en administración y venta); borrador o aprobado, y aprobado no se edita sin volverlo a
    borrador;
  - **PyG presupuestada** de cada mes y del año (ventas = cajas × precio; coste variable = cajas × coste variable
    estándar de la ficha): en el caso, 53.100 / 36.850,50 / 22.525,50 € al mes y 637.200 / 442.206 / 270.306 € al año;
  - **presupuesto frente a real** en el formato de la cuenta de gestión, con la diferencia repartida en **precio,
    volumen, mezcla, costes y fijos** (marzo: 0 · −433,54 · −195,26 · −215 · 0 = −843,80 €, diferencia 0); el último
    producto de la mezcla absorbe el céntimo del redondeo si hace falta y la pantalla lo dice;
  - **acumulado del año** hasta el mes elegido, con la misma partición y solo los meses cerrados.
- **Pantalla «Presupuesto»** (área Costes, grupo nuevo «Presupuesto y control»): rejilla de 12 meses por producto y
  por cuenta, **«copiar a todos los meses»**, aprobar / volver a borrador con diálogo de confirmación y la PyG
  presupuestada mes a mes.
- **Pantalla «Presupuesto frente a real»:** la tabla presupuesto / real / diferencia, la explicación de la diferencia
  causa a causa, una **cascada** en SVG a mano (presupuesto → precio → volumen → mezcla → costes → fijos → real, cada
  barra con su texto), el detalle de la mezcla y de los fijos cuenta a cuenta y el acumulado.
- **Caso «Salsas Laurisilva»:** el presupuesto 2026 del diseño, aprobado.
- Migración **0115**: `budgets`, `budget_sales`, `budget_fixed`, `erp.create_budget`, `erp.save_budget`,
  `erp.set_budget_status`, `erp.budget_pyg`, `erp.budget_get` y `erp.budget_vs_actual`.
### Cambiado
- **AF-79:** el alquiler de la nave (621) es **fijo** por defecto en la fábrica. Al reclasificar una cuenta de fábrica,
  la pantalla avisa (al confirmar y al guardar) de que la parte variable de la ficha de costo no cambia sola.
- **AF-78:** la ayuda del margen y el ADR 0086 dicen que «el que más conviene vender» es el de más margen por caja solo
  si nada limita la producción; con un recurso escaso manda el margen por unidad de ese recurso.
- **AF-77:** la regla fijo / variable fuera de fábrica, aprobada por Diosvely: se quita el «pendiente de validar» del
  ADR 0086.
### Pruebas
- **Fase 99** (nueva): todas las cifras del presupuesto y de marzo frente a real, el acumulado (los meses abiertos no
  entran), la desviación de precio, el céntimo que absorbe el último producto, que aprobado no se edita (también con
  el disparador), crear un presupuesto, AF-79 (621 fijo y el aviso), RLS y el borrado. Las fases 95 a 98, sin tocar.
- `tests/budget.test.js`: «copiar a todos los meses», el reparto con redondeo (la suma siempre cuadra) y la cascada.

## [0.75.0] - 2026-12-13
### Añadido
- **Costes IV: margen de contribución y punto muerto** (ADR 0086, diseño v0.75.0):
  - **coste variable estándar** por caja (materiales de la ficha + parte variable de la tasa de cada centro) y
    **margen de contribución** por producto (R 41,955 · V 42,43 · P 48,93 €; total de marzo 36.221,70 €);
  - **punto muerto** con la mezcla de ventas del mes: 333 cajas (332,20 hacia arriba) o 20.644,12 €, por producto, y
    **margen de seguridad** (60,45 %);
  - **cuenta de resultados de gestión** (21.681,70 €) y su **conciliación con la PyG contable** (−647,19 €: fijos y
    diferencias de meses anteriores que salen del almacén), calculada y comprobada contra el libro;
  - **clasificación fijo / variable de cada cuenta de gasto**, por empresa, con una regla por defecto que se cambia
    cuenta a cuenta (AF-77: fuera de fábrica, todo fijo salvo los portes; la gestoría, fija).
- **Pantalla «Margen y punto muerto»** (área Costes): tarjetas por producto con el desglose del coste variable, gráfico
  del punto muerto (ingresos frente a costes totales, con el cruce y las zonas de pérdida y beneficio), **simulador «¿y
  si…?»** (precio y cajas de cada producto, precio de un material, costes fijos y «Volver a marzo») y la cuenta de
  gestión con la conciliación desplegable.
- **«Fijo o variable, por cuenta»** en «Centros y productos»: editable, con diálogo de confirmación; al guardar, los
  meses en borrador se vuelven a marcar.
- Migración **0114**: `expense_behaviour`, `erp.expense_behaviour_list`, `erp.save_expense_behaviour`,
  `erp.cost_margin` y nuevas versiones de `save_cost_month` y `cost_allocations`.
### Cambiado
- El parte del mes toma de la clasificación si cada coste es fijo o variable. Los costes de administración de los meses
  en borrador pasan a la regla nueva (la gestoría deja de salir variable).
- **AF-74:** dos textos del ADR 0085: «porque se fabricó menos» y la norma 2.ª.4 de la Resolución del ICAC de 14-04-2015
  (el estándar se permite; el Mini ERP valora a coste real por criterio didáctico).
### Corregido
- **AF-75:** la subactividad se resta en proporción a donde está cada coste fijo del centro (común o directo a un
  producto). Antes un centro con la conversión fija cargada directamente y sin costes comunes no cuadraba.
### Pruebas
- **Fase 98** (nueva): la clasificación por defecto y su cambio, todas las cifras de marzo del diseño (margen, fijos,
  punto muerto, seguridad, cuenta de gestión, conciliación e identidad con la PyG antes y después del cierre), la
  regresión de AF-75 (un centro sin comunes cuadra con diferencia 0), RLS y el borrado. Las fases 95, 96 y 97, sin tocar.
- `tests/costs4.test.js`: el simulador (picón a 75 € → 327 cajas; aceite a 5,50 € → +0,675 €/caja en el rojo) y el
  redondeo del punto muerto hacia arriba.

## [0.74.0] - 2026-12-12
### Añadido
- **La versión de la app, siempre a la vista:** en la cabecera de todas las pantallas (portada, Inicio, dentro de cada
  empresa, Glosario), junto al selector de idioma, sale la versión de `package.json` (por ejemplo, «v0.74.0»).
- **Costes III: la ficha de costo, las desviaciones y la subactividad** (ADR 0085, diseño v0.74.0; método de Diosvely):
  - **capacidad normal** por centro y cada coste de conversión marcado como **fijo o variable**;
  - **ficha de costo anual** por producto: norma por caja × precio estándar y la conversión de cada centro a su **tasa
    estándar calculada a la capacidad normal** (fijos / capacidad + variable por unidad);
  - **subactividad** (Resolución del ICAC de 14-04-2015, norma 4.ª.2.b): costes fijos × (1 − actividad / capacidad),
    solo si la actividad es menor; no entra en el coste y se queda en la PyG;
  - **desviaciones** del mes por centro, producto y tipo: precio y cantidad de los materiales, presupuesto de la
    conversión y, aparte, el rendimiento (la merma anormal).
- **Pantalla «Ficha de costo»** (área Costes): el estándar por caja por centro y concepto, las tasas de cada centro y
  la ficha de cada producto línea a línea.
- **Escandallo del mes, pestaña «Desviaciones»:** gráfico de barras horizontales (desfavorables en rojo, favorables en
  verde, cada una con su texto), tablas por producto y por centro, real frente a ficha por caja y la subactividad de
  cada centro. En **«Dónde ha ido el coste del mes»**, la subactividad es un tramo más que va a la PyG.
- **Caso «Salsas Laurisilva»:** la ficha 2026, las capacidades y **marzo de 2026** en borrador (el aceite sube a 5,20
  €/kg y se fabrican 800 cajas). Subactividad 639 €; coste por caja R 32,755 · V 34,3133 · P 35,31; desviación de
  precio del aceite 210 € y de cantidad del vinagre 5 €; al cerrar, almacén 3.365,20 € y PyG de marzo 21.034,51 €.
- Migración **0113**: `cost_centers.normal_capacity`, `cost_inputs.behavior`, las tablas `cost_standard_rates` y
  `cost_standards`, `erp.save_cost_standards`, `erp.cost_standard_sheet`, `erp.cost_activity`, `erp.cost_subactivity`
  y las nuevas versiones de `cost_allocations`, `cost_month_calc`, `save_cost_setup`, `save_cost_month` y del cargador.
### Cambiado
- La base de reparto y la actividad de cada centro son el **trabajo hecho en el mes** (sin lo que ya traía hecho la
  producción en curso inicial). En enero y febrero no cambia nada.
- **AF-71:** el «Cómo explicarlo» del ADR 0084: el pimiento sube el verde 0,40 €/caja y la receta de febrero lo baja
  0,15 €: neto, 0,25 €.
- **AF-72:** el ADR 0084 y la ayuda de la merma: la norma 6.ª.1 habla de mermas «inherentes o necesarias», así que la
  lectura A tiene apoyo en la norma española, además de en la NIC 2.
- La simplificación «no se separa la subactividad» ya no aplica.
### Pruebas
- **Fase 97** (nueva): la ficha 2026, enero y febrero sin subactividad (y el análisis de febrero: precio de la verdura
  120 y merma anormal 140), todas las cifras de marzo, real − estándar = desviación, el orden de los meses, el cierre
  de marzo, la PyG, permisos, RLS, el modo completo y el borrado.
- Fase 96: tres recuentos miran solo enero y febrero, porque el caso ya trae marzo (ninguna cifra cambia).
- `tests/costs3.test.js` (las funciones de las desviaciones y el tramo de la subactividad) y `src/version.test.js`.

## [0.73.0] - 2026-12-11
### Añadido
- **Costes II: producción en curso, merma anormal y precio medio** (ADR 0084, diseño v0.73.0; merma anormal en la
  lectura A elegida por Diosvely):
  - **merma normal por centro** (el CC 01, un 10 %); lo que la supera es **merma anormal**: no la paga el producto, va a
    la PyG, valorada al coste por kg bueno esperado del centro;
  - **producción en curso** por **unidades equivalentes** (método de la media): el material y lo recibido al 100 %, la
    conversión según el avance; la inicial sale del mes anterior cerrado;
  - el almacén a **precio medio ponderado con la existencia inicial** del mes anterior cerrado;
  - al cerrar, **350 / 712** y **330 / 710** (cada uno si no es 0); reabrir anula los dos.
- **Parte del mes:** en los flujos, la merma anormal en rojo con su importe y la producción en curso (cantidad, % de
  avance, kg equivalentes y valor); el almacén con las cajas iniciales; aviso si hay un mes anterior abierto. Abre el
  primer mes en borrador, para cerrarlos en orden.
- **Escandallo del mes:** en la tabla, las filas de la merma anormal y de lo que se queda en curso, y lo que pasa al
  centro siguiente; el coste medio del almacén; en el gráfico, lo que no pasa al siguiente sale rayado; y un gráfico
  nuevo, **«Dónde ha ido el coste del mes»** (barra al 100 %: terminado, en curso y merma anormal; la administración
  aparte). Textos de ayuda: unidades equivalentes y merma normal / anormal con su fuente.
- **Caso «Salsas Laurisilva»:** el mes de **febrero de 2026** (pimiento verde a 4,30 €/kg, un lote podrido y 100 kg de
  mojo verde en reposo). Coste por caja 32,175 / 34,10 / 34,75 €; almacén final 4.664,69 €; PyG de febrero
  22.236,44 €. «Hasta el cierre» deja enero y febrero en borrador; «completo», los dos cerrados.
- Migración **0112**: `cost_centers.normal_scrap_pct`, `cost_flows.wip_qty` y `wip_pct`, la tabla `cost_wip`, los
  asientos de la producción en curso en `cost_months`, `erp.cost_step` y las nuevas versiones de `cost_allocations`,
  `cost_month_calc`, `close_cost_month`, `reopen_cost_month`, `save_cost_setup`, `save_cost_month` y del cargador.
### Cambiado
- **AF-67:** en el caso, la verdura y el aceite se compran con **IGIC 0 %** (Ley 4/2012 de Canarias, art. 52), también
  en enero. No cambian el coste ni la PyG; sí el IGIC soportado y el pago al proveedor. El tipo de las ventas de mojo
  (7 %) queda pendiente de validar por Diosvely (AF-68).
- La **33** y la **710** las mueven el inventario del cierre y el cierre de costes (cuentas controladas).
- **AF-65:** la cita de lo no incorporable, comprobada: NRV 10.ª (en PYMES 12.ª) y Resolución del ICAC de 14-04-2015,
  norma 8.ª (sin el «pendiente»); y la simplificación «no se separa la subactividad (norma 4.ª): llega en la capa 3».
- **AF-66:** el ADR 0083 explica bien el FIFO (lo primero que entra es lo primero que sale; la NRV 10.ª también lo
  admite).
- **AF-63:** la ayuda de las NOF añade los anticipos a proveedores y de clientes; se corrige el comentario de la 39 en
  `erp.cash_cycle` (solo el comentario).
### Pruebas
- **Fase 96** (nueva): IGIC 0 % del caso, enero igual que en la fase 95, todas las cifras de febrero, el destino del
  coste, el cuadre, el orden de los meses, los dos asientos del cierre, el almacén, la PyG, reabrir, el asiento manual
  a la 330 o la 710, RLS, el modo completo y el borrado.
- Fase 95: en el modo «completo» el caso trae dos meses; se comprueba enero (dos líneas).
- `tests/costs.test.js`: unidades equivalentes, la merma normal y anormal, el destino del coste, la barra con lo que se
  queda y el mes que se abre.

## [0.72.0] - 2026-12-09
### Añadido
- **Costes I: el coste de un frasco, fase a fase** (ADR 0083, diseño v0.72.0 aprobado por Diosvely). Costes por
  procesos secuenciales con traspaso, en un área nueva **«Costes»** de la barra lateral (entre Gestión empresarial e
  Informes), con tres pantallas:
  - **Centros y productos:** los centros en el orden del flujo, con la unidad que sale y la base de reparto;
  - **Parte del mes:** costes por centro y cuenta del grupo 6, flujos, ventas, el **cuadre con la financiera** y los
    botones «Cerrar el mes» (350 / 712 a precio medio ponderado) y «Reabrir», con diálogo;
  - **Escandallo del mes:** por producto, el coste acumulado centro a centro en un gráfico SVG, la tabla fase a fase,
    el coste por caja y por frasco, la merma normal y lo no incorporable.
- **Caso «Salsas Laurisilva, S. L. (ficticia)»** (enero de 2026, IGIC 7 %): se carga desde la lista de empresas;
  «hasta el cierre» deja el parte en borrador. Coste por caja 32,175 / 33,85 / 34,75 €; PyG de enero 20.608,25 €.
- Migración **0111**: tablas `cost_*`, `erp.save_cost_setup`, `erp.save_cost_month`, `erp.cost_month_calc`,
  `erp.close_cost_month`, `erp.reopen_cost_month` y el cargador del caso.
### Cambiado
- La **712** pasa a ser cuenta controlada y la **35** la mueven el inventario del cierre y el cierre de costes.
- El origen de un asiento puede ser «Costes»; el borrado de una empresa incluye las tablas de costes.
### Pruebas
- **Fase 95** (nueva): las cifras del caso al céntimo, el cuadre, el cierre y la PyG, reabrir, los rechazos (descuadre,
  dos veces, inventario contabilizado, asiento manual a la 350 o la 712), RLS y el borrado.
- Fase 80 (la guardiana): el mes de costes en el mapa de parámetros. Fase 23: índices de las claves foráneas nuevas.
- `tests/costs.test.js`: el acumulado por fase, la escala del gráfico, el cuadre y los formatos.

## [0.71.0] - 2026-12-09
### Cambiado
- **Pantallas del PC sin huecos** (ADR 0082, versión «mezcla por tipo de pantalla» elegida por Diosvely tras revisar
  las 40 pantallas a 1366 y 1920 px):
  - **Inicio de la empresa a todo el ancho:** usaba la misma clase que «Mis empresas» (v0.69.0) y se quedaba en 1.120 px
    centrados. Ahora: los 5 indicadores en una fila, la ruta y los accesos rápidos (2 × 2) a la izquierda y los últimos
    movimientos a la derecha.
  - **Formulario + lista:** el formulario corto va en un panel estrecho (4 de 12 columnas; 3 en un monitor ancho) que
    se queda fijo al bajar, y la lista ocupa el resto. Antes iban a medias y quedaba un hueco blanco bajo el formulario
    (Cobros y pagos, Facturas, Clientes y proveedores, Configurar impuestos, Nóminas…).
  - Dos tarjetas solo van lado a lado si miden parecido; si la segunda es mucho más baja, van una debajo de otra.
  - **Ratios:** cada grupo a todo el ancho, 2 ratios por fila en el portátil y 4 en un monitor ancho.
  - **Sin tope de 1.600 px:** en un monitor de 1920 px ya no quedan márgenes vacíos a los lados.
  - Las tablas de concepto + importe (3 columnas o menos) no pasan de 760 px; en la Memoria, todas a 900 px.
### Pruebas
- `tests/wideLayout.test.js`: colocación por alturas (mitad, panel fijo, apiladas), clase propia del Inicio, sin tope
  de ancho y rejilla de 12 columnas.

## [0.70.0] - 2026-12-09
### Cambiado
- **Navegación dentro de la empresa: barra lateral plegable** (ADR 0081, elegida por Diosvely). Sustituye a las
  pestañas de arriba y la cinta de la v0.63.0:
  - las áreas en una lista a la izquierda; solo se despliega la de la pantalla abierta; Aprender y Configuración abajo;
  - «Plegar menú» la deja en una columna de iconos (se recuerda en el navegador);
  - arriba, la empresa (para cambiar de empresa), **«Ir a una pantalla…»** con Ctrl K y **«+ Nuevo»** (asiento, factura,
    cliente o proveedor, cobro o pago);
  - sin accesos ↗ (Balance y PyG solo en Informes) y sin título en los grupos de un solo botón;
  - **móvil:** una línea arriba (menú, empresa y ruta, buscar) y una barra abajo (Inicio · Diario · + · Informes · Menú);
    «Menú» abre la misma barra en un cajón.
- Dentro de una empresa, arriba sale el logo (como en el Inicio). Volver, el nombre y Básico/Auditor pasan a la barra.
### Pruebas
- `src/areas.test.js`: sin accesos ↗, títulos de grupo solo con más de un botón, «Ir a…» sin tildes ni mayúsculas,
  «+ Nuevo» según permisos, barra del móvil y textos en los dos idiomas.

## [0.69.1] - 2026-12-09
### Cambiado
- **README corto**, pensado para quien examina el proyecto: qué es, qué demuestra, 6 capturas, arquitectura, cómo
  probarlo y la documentación. Pasa de unos 55.000 caracteres a unos 7.000.
- El resto pasa a `docs/`: `funciones.md` (qué hace hoy, al día con la portada y el Inicio), `instalacion.md`,
  `calidad.md`, `estructura.md`, `hoja-de-ruta.md` (completada hasta la v0.69.1) y la galería `capturas/README.md`.
- Capturas nuevas: `36-portada.png` y `37-inicio-acciones.png` (datos ficticios).
- Documentación al día: bitácora de la v0.67.0 a la v0.68.1 y del trabajo por PR; ADR 0078 (portada y acceso en
  diálogo), 0079 (trabajo por Pull Request y CLAUDE.md) y 0080 (Inicio con acciones). CLAUDE.md pide dejar la
  documentación al día en cada PR.
- `frontend/package.json` pasa de 0.60.9 (desfasada) a 0.69.1.
- **Título de la portada:** «Tu ERP contable y financiero más completo y visual» pasa a «Tu laboratorio contable
  claro y visual» (en inglés, «Your accounting lab, clear and visual»), porque «el más completo»
  es lenguaje de captación (CLAUDE.md, ADR 0010). Petición de Diosvely.
### Pruebas
- `tests/version.test.js`: la versión de `package.json` y de `package-lock.json` es la última del CHANGELOG.
- `tests/landing.test.js`: el título de la portada no dice «más completo» ni «mejor» en ningún idioma.

## [0.69.0] - 2026-12-09
### Cambiado
- **Inicio tras entrar, más limpio** (petición de Diosvely: «tiene muchas cosas»). Antes, 9 bloques abiertos en una
  columna; ahora, con el lenguaje de la portada (azul y turquesa, tarjetas blancas con sombra suave, píldoras):
  - Saludo «Hola de nuevo / ¿Qué practicamos hoy?» con el degradado de la portada, y el logo en la cabecera.
  - **Acciones en tarjetas**: Crear una empresa, Empresa sintética, Cargar un caso completo e Importar un diario (y, solo
    el propietario, Compartir la demo y Uso de la web). Cada una abre su formulario en un panel **solo al pulsarla**;
    se cierra con la X, con Esc o pinchando fuera. Los avisos de `useNotice` siguen saliendo por encima del panel.
  - «Mis empresas» y «Empresas de demostración» como fichas con las iniciales de la empresa.
  - Quien entra por primera vez ve «Crear una empresa» marcada con «Empieza aquí».
  - Sin cambios en la base de datos.
### Pruebas
- `tests/inicio.test.js`: iniciales de la empresa y qué acciones ve cada perfil (registrado, propietario, invitado, sin
  hueco para más empresas, sin perfiles sintéticos), con textos en los dos idiomas.

## [0.68.1] - 2026-12-08
### Cambiado
- Portada (ajustes de Diosvely):
  - Se quitan «Documentación» y «Vídeos» del menú de la cabecera, porque solo llevaban a GitHub y a YouTube. El menú
    queda en Inicio, Características y Beneficios.
  - El pie ya no lleva la fila de enlaces de texto: quedan el logo, los iconos oficiales de YouTube, LinkedIn y GitHub
    (dibujados en SVG, `BrandIcons.jsx`) y la licencia.
  - Los textos revisados ya no llevan el borde de puntos de la revisión.
### Pruebas
- `tests/landing.test.js`: el menú tiene esas 3 entradas en los dos idiomas.

## [0.68.0] - 2026-12-08
### Cambiado
- **Portada nueva, copiada del boceto de Diosvely** (sustituye a la versión ligera de la v0.67.0; se queda su acceso en
  cuadro de diálogo):
  - Hero con el título en dos líneas (la segunda con degradado azul a turquesa), una frase, 3 marcas, «Comenzar ahora»
    (abre el alta) y «Ver demo» (entra como invitado), el aviso de la demo y el enlace al vídeo. A la derecha, **un panel
    inclinado hecho con código**: menú lateral, 4 indicadores (ingresos, resultado, liquidez y tesorería), la evolución
    del año y la salud financiera.
  - Franja de 6 funciones, «Una solución integral para aprender contabilidad española» con 4 gráficos en SVG (balance,
    formación del resultado, previsión de tesorería y rentabilidad), «¿Por qué elegir MiniERP?», banda azul con el
    portátil y pie con la licencia MIT.
  - Menú de la cabecera: Inicio, Características, Beneficios, Documentación y Vídeos.
  - Todo con **datos ficticios** marcados; las cifras de arriba salen de las de los meses, así que cuadran.
  - Textos revisados con Diosvely: sin cifras de usuarios ni fotos, sin «gratis», «soporte» ni «vanguardia» (R-08), y
    la frase de arriba habla de practicar con empresas ficticias (ADR 0010). El lema sigue siendo «Aprende · Analiza ·
    Aporta».
  - Se retiran los componentes de la v0.67.0 que ya no se usan (el asiento, los gráficos en pestañas y la vista de la app).
### Pruebas
- `tests/landing.test.js`: los ingresos del año son la suma de los meses, el resultado cuadra con la cascada, la liquidez,
  la tesorería, la salud y el balance salen de sus datos, los textos están en los dos idiomas y no hay cifras de usuarios.

## [0.67.0] - 2026-12-08
### Cambiado
- **Portada «Cuaderno contable», versión ligera**: la primera pantalla dice una sola cosa. Parte de la v0.66.1 y se
  quedan la vista de la app hecha con código, los 4 gráficos y el tema claro y oscuro.
  - Arriba, solo el título, una frase y dos botones: «Explorar sin registrarte» y «Entrar o crear cuenta».
  - **El acceso (entrar y crear cuenta) pasa a un cuadro de diálogo** que se abre desde ese botón o desde «Iniciar
    sesión» en la cabecera. Cambia la decisión de la v0.66.0 (acceso fijo arriba), a petición de Diosvely. El CAPTCHA se
    pinta donde se puede usar: en la portada con el diálogo cerrado y dentro del diálogo cuando se abre.
  - Debajo, la vista de la app a todo el ancho y, encima, **un asiento dibujado con código** (compra de mercaderías con
    IVA: 600 y 472 al debe, 400 al haber) con sus sumas y la doble raya, que termina en «Cuadra». Datos ficticios.
  - «Lo que vas a ver»: **un gráfico cada vez, con pestañas** (con flechas del teclado), en lugar de los 4 a la vez y la
    lista de 4 puntos.
  - Se quitan los 5 pasos de «Cómo se aprende aquí»; la idea queda en una frase del cierre.
  - Títulos con una serif del sistema (sin descargar fuentes ni librerías) y cifras tabulares; fondo de papel con una
    pauta muy suave; rayas finas en lugar de tarjetas con sombra; las funciones, como el índice de un libro.
  - De 5 secciones a 3 y de unas 760 palabras a unas 480.
### Pruebas
- `tests/landing.test.js`: el asiento de la portada cuadra, el IVA es el 21 % de la base, las cuentas tienen nombre en
  los dos idiomas, la empresa se marca como ficticia, los importes salen con dos decimales y separador de miles, y
  `openAccess` lanza el evento que abre el acceso sin cambiar la ruta.

## [0.66.1] - 2026-12-07
### Cambiado
- **Portada clara, como el boceto**: blanco y azul muy claro, el acento del título en color sólido (sin degradados ni
  brillos) y el título como único h1. A la derecha, **la vista de la app hecha con código** (cinta de áreas, tres
  indicadores y los ingresos y gastos de cada mes, con datos ficticios) en lugar de una captura; debajo del título, el acceso.
- **Franja de las 6 funciones** compacta (icono, título y una línea) y **«Lo que vas a ver»** con la lista de lo que hace
  el ERP y los 4 gráficos en 2 × 2, más grandes:
  - Balance: Activo frente a PN y pasivo con importes en euros; la leyenda destaca una masa.
  - Cascada con los subtotales: ventas, gastos, **EBITDA**, amortización y **resultado de explotación**.
  - Tesorería mensual: lo real hasta **hoy** en línea continua, lo previsto en discontinua, el saldo de hoy y el mínimo.
  - El dato exacto sale al pasar el ratón **o con el tabulador**, y cada marca tiene texto para lectores de pantalla.
- Menú desplegable en pantallas estrechas; descripción y Open Graph para buscadores y para compartir el enlace.
### Añadido
- **Botón de tema claro / oscuro** en la cabecera (luna / sol), con sesión y sin ella. Sin elegir, la web sigue al
  sistema como hasta ahora; la elección se guarda en el navegador y se aplica antes de pintar (sin parpadeo).
### Pruebas
- `tests/landing.test.js`: el activo es igual al PN más el pasivo, la cascada cuadra con sus subtotales, los meses
  previstos bajo el mínimo y el formato en euros. `tests/theme.test.js` (nuevo): la elección manda sobre el sistema.

## [0.66.0] - 2026-12-06
### Cambiado
- **Portada nueva**: el acceso (entrar, crear cuenta, invitado y el CAPTCHA de Cloudflare) va arriba, junto al título, como
  en las aplicaciones; el resto de la portada queda debajo. Fondo azul en los dos modos, captura en perspectiva, menú a
  las secciones, las 6 funciones, **«Lo que vas a ver»** (Balance por masas, cascada del resultado, previsión de tesorería
  y «¿Me puedo fiar?», dibujados en SVG con datos ficticios y animados una vez; sin animación si el sistema la reduce),
  los pasos de «Cómo se aprende aquí», la banda final y el pie.
- **Primera empresa**: quien entra con su cuenta y aún no tiene empresas ve una bienvenida con el alta de empresa arriba.
### Pruebas
- `tests/landing.test.js`: los datos de muestra cuadran (balance al 100 %, resultado de la cascada, semanas bajo el
  mínimo) y los textos de la portada no usan lenguaje de producto comercial.

## [0.65.1] - 2026-12-05
### Añadido
- **La memoria de las cuentas anuales** (Informes › Estados financieros › Memoria, ADR 0077, migración 0110): 14 notas
  del modelo PYMES con lo que rellena el ERP (aplicación del resultado, inmovilizado y amortización, activos y pasivos
  financieros, fondos propios, situación fiscal, ingresos y gastos, subvenciones, plantilla media y periodo medio de pago
  a proveedores) y un texto por nota que escribe el alumno; se imprime o se guarda en PDF.
### Cambiado
- En la cinta de Informes, «Cambios en el patrimonio neto» se abrevia como «Patrimonio neto».
### Pruebas
- Fase 94 (nueva): cifras de la memoria, plantilla media, periodo medio de pago, notas del alumno y permisos.
  `src/annualReport.test.js`.

## [0.65.0] - 2026-12-05
### Añadido
- **Análisis horizontal y vertical** (Informes › Análisis, ADR 0076, migración 0109): el Balance o la PyG de hasta 5
  ejercicios con números índice, variación del último año y % vertical; a Excel.
- **El ciclo del dinero** en Ratios: periodo medio de maduración económico y financiero (almacén, fabricación, venta,
  cobro y pago, con saldos medios) en una línea de tiempo, y las NOF frente al fondo de maniobra.
### Cambiado
- P-14: el Balance se compara por defecto con la **misma fecha del año anterior**; el cierre anterior, la apertura y el
  compensado siguen como opciones, y la cabecera dice siempre la fecha comparada.
### Pruebas
- Fase 93 (nueva): varios ejercicios, periodo medio de maduración comercial e industrial, NOF y fondo de maniobra, y
  permisos. `src/horizontal.test.js` y `tests/compare.test.js` (P-14).

## [0.64.2] - 2026-12-05
### Añadido
- **Balance de apertura** (Informes › Balance › Comparar con «Apertura», ADR 0075, migración 0108): hoy · apertura ·
  cierre del año anterior · variación del año · %, en los tres modelos y en el Excel; aviso si la apertura no cuadra con
  el cierre anterior o si el ejercicio no tiene asiento de apertura.
- **Asiento de apertura a mano el primer año:** casilla en el formulario de asientos (el primer día del primer ejercicio,
  sin grupos 6 y 7, uno por ejercicio).
### Pruebas
- Fase 92 (nueva): apertura marcada a mano y sus límites, Balance de apertura del primer año, la apertura de 2026 cuadra
  con el cierre de 2025 (PYMES y normal), el Balance de siempre no cambia y permisos. `tests/compare.test.js`.

## [0.64.1] - 2026-12-04
### Añadido
- **Descuento comercial** (Tesorería › Remesas, ADR 0074, migración 0107): remesas al descuento con la liquidación del
  banco (4311 D / 4310 H y 572 D + 6653 D + 626 D / 5208 H) y los intereses propuestos con el año comercial; al vencer,
  atendido (5208 D / 4311 H) o impagado (4315 y 5208 D / 572 H).
- **Factoring** (Tesorería › Cartera de efectos): cesión de facturas de un cliente sin recurso (baja del crédito) o con
  recurso (432 y 5209; al vencer, cobrado por el factor o devuelto).
- **Riesgo vivo** de lo descontado y lo cedido con recurso, en la Cartera y en la Previsión de tesorería.
- Comprobación del auditor `bills_overdue`: efectos vencidos sin su paso. 432, 5208 y 5209, cuentas controladas.
### Arreglado
- SEG-35: la conciliación bancaria no registra contra la 239/209 ni la 5208/5209.
- Textos (AF-56): «cuenta en banco» en Tesorería y la ayuda de la factura de anticipo con la 239 y la 209.
- README (AF-58): el modo Básico enseña todas las áreas (ADR 0072) y la hoja de ruta, en orden.
### Pruebas
- Fase 91 (nueva): descuento, vencimiento atendido e impagado, factoring sin y con recurso, riesgo vivo, auditor,
  SEG-35 y permisos. Fase 31 (25 comprobaciones). `frontend/src/bills.test.js` (intereses del descuento).

## [0.64.0] - 2026-12-04
### Añadido
- **Cartera de efectos** (Tesorería › Efectos, ADR 0073, migración 0106): letras de cambio y pagarés, a cobrar y a
  pagar, que nacen de facturas pendientes (la factura queda cobrada o pagada «con efecto»: 4310 D / 430 H o
  400 D / 401 H). Remesas al cobro de práctica (4312), cobro al vencimiento con la comisión del banco (626), impagado
  (4315) con la comisión de devolución a la 626 o repercutida al cliente, cobro del impagado, historia de cada efecto y
  deshacer el último paso. Sin ficheros bancarios reales.
- Los efectos vivos en la previsión de tesorería; el retraso medio del cliente no cuenta la aceptación como un cobro.
- 431, 441, 401 y 411, cuentas controladas por la Cartera de efectos en modo estricto.
### Arreglado
- El título de la versión 0.62.2 en este CHANGELOG.
### Pruebas
- Fase 90 (nueva): aceptación, remesa, cobro con comisión, impagado, gastos repercutidos, cobro del impagado, deshacer,
  candados, efectos a pagar, previsión, modo estricto y permisos. Fases 23 y 80 al día. `frontend/src/bills.test.js`.

## [0.63.0] - 2026-12-04
### Cambiado
- **Interfaz por áreas** (ADR 0072): las áreas en pestañas arriba (Inicio, Contabilidad, Facturación, Tesorería,
  Impuestos, Gestión empresarial, Informes, Aprender y Configuración) y, debajo, una cinta con las pantallas del área
  abierta en grupos con nombre. Sustituye al menú lateral en acordeón y deja el ancho a las tablas.
- Balance y PyG viven en Informes; Cierre los enlaza como acceso directo. Los tableros y las auditorías, en la cinta
  de Informes. Las pestañas de Tesorería, en la cinta y en la dirección.
- En modo Básico salen todas las áreas: las pantallas del modo Auditor, atenuadas con la etiqueta «Auditor» (al pulsarlas
  se cambia a Auditor). Los tableros salen en los dos modos. Las rutas y los permisos no cambian.
### Pruebas
- `frontend/src/areas.test.js`: cada pantalla en una sola área, máximo de grupos y botones, modo Básico, permisos y
  textos en los dos idiomas.

## [0.62.2] - 2026-12-04
### Añadido
- **Conciliación bancaria** (Tesorería → «Conciliación», ADR 0071, migración 0105): extractos de práctica generados
  con semilla (con un pago en tránsito, un error de importe, una comisión, intereses y un cobro sin registrar) o
  escritos a mano con la plantilla CSV propia; emparejamiento automático (importe y ±3 días, candidato único) y a mano;
  comisiones e intereses (con su retención) registrados desde la conciliación; el estado de conciliación; cerrar solo si
  cuadra y reabrir con motivo; Excel. Nunca ficheros de bancos reales.
- La ficha de cada banco enseña su última conciliación cerrada; comprobación del auditor `bank_reconciliation`.
- **Anticipos de inmovilizado** (AF-51): la factura de anticipo de compra admite la 239 y la 209; el descuento va a la
  misma subcuenta del anticipo.
### Cambiado
- Textos: la cascada de la PyG habla de resultado «peor» o «mejor» (AF-47); la regla R7 explica que la NIC 34 es un
  criterio del ERP (AF-48); «La Brújula (empresa ficticia)» en el ADR 0067 (AF-49); «Cuenta en banco» para 572-575
  (AF-50).
### Corregido
- Una factura de anticipo ya no puede descontar otro anticipo (SEG-34).
### Pruebas
- Fase 89 (nueva), fases 31, 66, 80 y 87, y `frontend/src/treasury.test.js`.

## [0.62.1] - 2026-12-03
### Añadido
- **Previsión de tesorería a 13 semanas** (Tesorería → «Previsión», ADR 0070, migración 0104): cobros y pagos de las
  partidas abiertas (con el retraso real de cada cliente o al vencimiento), cuotas de préstamos, IVA/IGIC, retenciones,
  Seguridad Social, nóminas e Impuesto sobre Sociedades en su plazo, y partidas manuales con repetición. Tabla, gráfico,
  la primera semana que no llega (y si el crédito la cubre), lo vencido sin cobrar aparte y Excel. No contabiliza nada.
### Cambiado
- **G1:** la caja en negativo solo se bloquea en modo estricto; en modo guiado se contabiliza y sale en «Saldos al
  revés». El aviso antes de pagar o traspasar dice cuál de las dos cosas pasará.
### Corregido
- Las listas de traspasos y de partidas manuales se leen en una línea.
### Pruebas
- Fase 88 (nueva), fases 8, 80 y 87, y `frontend/src/treasury.test.js`.

## [0.62.0] - 2026-12-03
### Añadido
- **Tesorería** (pantalla nueva, ADR 0069): la ficha de cada caja, cuenta corriente o póliza de crédito (banco, IBAN
  inventado, límite, abierta o cerrada), con su saldo y lo disponible; los **traspasos** entre cuentas propias, con su
  anulación. Migración 0103.
- **Anticipos con su factura** (H-007): la casilla «Es un anticipo» (438 o 407, con su IVA/IGIC) y «Descontar
  anticipo» en la factura final. Comprobación del auditor `advances_ledger`.
- **Aviso de tesorería** antes de pagar o traspasar: la caja no puede quedar en negativo; un banco, por debajo de su
  límite.
### Cambiado
- **Un pago anulado conserva su historial** (H-011): fecha, usuario y motivo; las partidas abiertas, el estado de flujos
  y el auditor lo leen a cada fecha.
- Cobros y pagos ya no ofrece las cuentas cerradas en Tesorería.
### Pruebas
- Fase 87 (nueva), fases 29, 31 y 80, y `frontend/src/treasury.test.js`.

## [0.61.2] - 2026-12-02
### Añadido
- **«Saldos al revés» en tabla** (P-08, ADR 0068), como vista por defecto: gravedad, subcuenta, saldo con su lado,
  lo que debería ser, dónde lo pone el Balance, por qué y el enlace al Mayor; al lado, la alarma de la prueba ácida.
- **«Reglas que sigue este informe»** (R1 a R8), plegadas al pie del Balance, de la PyG y de Ratios.
- **Cuadre con Power BI** (migración 0102): `bi.control_tablero` (las cifras y los ratios del Resumen a cada fin de mes)
  y `bi.control_saldos_reves` (los saldos al revés a cada fin de mes). Solo empresas demo; `docs/powerbi/GUIA.md`.
### Corregido
- **Liquidación de IVA/IGIC** (AF-46): además del neto, la diferencia del devengado y la del deducible con el libro
  registro, por separado; dos desvíos opuestos ya no se anulan sin avisar.
- **Textos** (AF-41, AF-43, AF-44): el periodo medio de pago usa toda la partida «Proveedores» (ADR 0018); las
  provisiones se registran sin descontar (ADR 0035 y la ayuda de Provisiones); la partida 4 incluye el deterioro de
  existencias (ADR 0066 y la ayuda de la variación de existencias).
### Pruebas
- Fase 86 (nueva), fase 7 (regresión de AF-46) y `frontend/tests/auditView.test.js`.

## [0.61.1] - 2026-12-02
### Añadido
- **La PyG que se explica** (P-07, ADR 0067): % sobre ventas en los dos periodos, la variación con el color de su
  efecto en el resultado (▲ mejora, ▼ empeora), ● en las desviaciones grandes (al menos 1.000 € y el 10 %), la cascada
  del cambio del resultado en ocho pasos con lo que más empeora y lo que más mejora, y los márgenes bruto, de
  explotación y neto. El Excel gana las columnas de % sobre ventas.
- **El Balance que se explica:** el peso de cada masa a la fecha y al cierre anterior, el fondo de maniobra y el
  endeudamiento, y ✕ (importe en rojo) en las partidas con un saldo imposible. La variación sigue sin color.
- **Resumen de dirección:** bajo la tesorería, los descubiertos que están en el pasivo.
### Pruebas
- `frontend/tests/statementStory.test.js`. Sin migración.

## [0.61.0] - 2026-12-02
### Añadido
- **El «Resumen de dirección», por preguntas** (P-04, migración 0101, ADR 0066), a partir del tablero de Power BI de
  la empresa de práctica La Brújula:
  - una **frase resumen** hecha con reglas fijas (sin IA): cómo se mueven las ventas y el resultado, qué explica el
    margen (separa las compras, grupo 60, de la variación de existencias, grupo 61) y un aviso si hay errores contables;
  - la **cascada de las ventas al resultado**, con «Otras partidas» para que cuadre siempre;
  - **«¿Me puedo fiar de la contabilidad?»**: saldos al revés, errores y la alarma de la prueba ácida mayor que la
    liquidez;
  - **los ratios sobre su zona de referencia**, con su estado y una lectura si están fuera; sustituye a la tabla «Salud
    financiera»;
  - las ventas de cada mes, frente al mismo mes del año anterior.
- **Ratios en tarjetas**, con la pregunta que responde cada uno y la **fórmula a la vista** (sus dos componentes con los
  importes de la empresa, la operación y el resultado). Al pulsar «Más», lo de siempre.
- Los colores del tablero, en claro y oscuro (`light-dark()`); la cascada del estado de flujos usa el mismo dibujo.
### Pruebas
- Fase 85 (nueva) y fase 69 (el Resumen nuevo); `frontend/tests/story.test.js`.
### Seguridad
- Dependencias solo de desarrollo (las usa el lint, no llegan a la web): cross-spawn 7.1.2 (GHSA-ghv9-86vm-4v8m) y
  minimatch 11.0.10 (GHSA-cf2h-pxjq-68xw, GHSA-c859-jr93-m5j4 y GHSA-hqmv-qgp3-jx75). `npm audit`: 0 avisos.

## [0.60.11] - 2026-11-27
### Corregido
- **La sociedad nueva eleva al año su cifra de negocios** (AF-33, migración 0100): sin año anterior, la sugerencia del
  régimen del Impuesto sobre Sociedades usa su primer período y, si dura menos de un año, la eleva al año (art. 101.2
  LIS, 2.ª frase; AEAT, Manual de Sociedades 2025). Un comienzo del período guardado fuera de su ejercicio se ignora
  (SEG-32).
- **El tercero, de la misma empresa** (SEG-27): facturas, pagos, deterioros y bajas de clientes no aceptan un tercero de
  otra empresa, tampoco desde las funciones.
- **Textos de norma:** VAT0 es la exención del art. 20 LIVA (AF-38); la NIC 34 se cita con su párrafo 20 (AF-32); los
  tipos del Impuesto sobre Sociedades de 2026 de la migración 0057 quedan validados con la AEAT (AF-40).
- **Revisión ética** (AF-37): los ADR 0055 a 0060, el glosario y el modelo de datos, sin comparaciones con programas
  comerciales.
- **Modo oscuro** (P-05): los controles del navegador (casillas, desplegables, barras de desplazamiento) también se
  ponen oscuros (`color-scheme: light dark`); seis ordenaciones de listas, con los métodos modernos de JavaScript.
### Pruebas
- Fases 5, 52 y 80.

## [0.60.10] - 2026-11-18
### Corregido
- **Partidas específicas del Balance** (AF-35, migración 0099, ADR 0065): «Diferencia de conversión» en A-2 (135, y 82/92
  antes del cierre) y «Deuda con características especiales» a largo (15) y a corto plazo (502, 507), como manda la norma
  6.ª de elaboración de las cuentas anuales (6.ª.14 y 6.ª.17). La 1341 va a «Operaciones de cobertura». Modelos normal y
  abreviado; PYMES no cambia; ningún total cambia.
- **Cuentas protegidas** (SEG-28): la empresa de una cuenta no cambia; su número y su tipo, solo si no tiene apuntes.
- **Diagnóstico de Supabase** (SEG-26): avisa de un rol que salta el RLS (superusuario o bypassrls) y entra en `erp`. Y si a la base le falta una función con permisos, la lista como «falta» en vez de pararse con «function … does not
  exist».
- **Power BI** (M-03 y M-04): `bi.dim_linea.orden_informe` con los totales al final; la guía, con las siete correcciones
  del ensayo en Power BI Desktop.
- **ADR 0051** (AF-34): sin la comparación con programas comerciales que quedaba.
### Pruebas
- Fases 60, 67, 80 y 82; prueba del diagnóstico (SEG-26).

## [0.60.9] - 2026-11-18
### Corregido
- **Régimen sugerido del Impuesto sobre Sociedades** (AF-27, migración 0098): si el período del año anterior duró menos
  de un año, su cifra de negocios se eleva al año antes de sugerir microempresa o reducida dimensión (art. 101.2 LIS).
  La pantalla lo dice.
- **Período impositivo** (AF-24 a AF-26): el aviso del primer período ya no atribuye al art. 27 LIS lo que no dice; la
  pantalla avisa de que el ERP no calcula períodos que terminan antes del cierre (art. 27.2 LIS); el cómputo de días,
  validado.
- **Portada** (H-19, opción A): «Un laboratorio para aprender contabilidad española», «Cómo se aprende aquí» y «Puedes
  explorarlo sin registrarte».
- **Textos contra la norma:** la amortización por días (AF-28), la prorrata (AF-29), el artículo del IGIC de los bienes
  de inversión (AF-30), «elementos de las cuentas anuales» en el glosario (AF-31), la NIC 34 (AF-32), el límite de los
  intereses del art. 16 LIS y el IVA del leasing (H-74, H-75), la ADR de subvenciones al día (H-76).
- **Revisión ética de las ADR 0042 a 0052** (H-73, H-77, H-78): sin frases que digan qué hacen otros programas o que el
  ERP hace más que ellos, y sin invitar a usar «tu propio diario»; notas al final de cada ADR corregida (H-71); «NIF y
  NIE» en el README (H-72).
### Pruebas
- Fase 52 (cifra elevada al año y tramo por días de 2028); test de la portada; 360 tests de la web.

## [0.60.8] - 2026-11-17
### Corregido
- **Cierre de los grupos 8 y 9** (AF-16 de auditoría fiscal, migración 0097): cada cuenta se regulariza contra su cuenta
  del PGC (800/802/900/902 → 133; 810/812/910/912 → 1340; 811/813/911/913 → 1341; 82/92 → 135; 84/94 → 130-132), con el
  nombre del PGC. Una cuenta 8 o 9 sin regla es un error que impide cerrar (se regulariza a mano). Las cuentas 133, 134,
  1340, 1341 y 135 entran en la plantilla del plan de cuentas.
- **ECPN, parte A** (AF-17): valoración, coberturas y diferencias de conversión, imputadas (B) y transferidas (C). Antes
  las transferencias salían como ingresos imputados.
- **Plazo de pago** (AF-21 a AF-23, H-26): 30 días si no se pacta otro y nunca más de 60 (art. 4 de la Ley 3/2004, en la
  redacción de la Ley 11/2013), en la ayuda de los ratios, la bitácora y las ADR 0018 y 0054.
- **Textos:** la ayuda del reparto del resultado con el orden de la LSC (H-56); «NIF / NIE» (H-60); la nota del banco
  acreedor, «descubierto (520) o póliza de crédito (5201)» (H-66); frases de las ADR 0028, 0029, 0031, 0036, 0039, 0040
  y 0041 sin comparaciones con programas comerciales ni afirmaciones sin fuente (H-57, H-58, H-61, H-62, H-64, H-65,
  H-69, H-70); README (H-67, H-68).
### Seguridad
- La consulta de IA del Tutor solo se devuelve si el modelo no llegó a responder o la base no pudo validar la propuesta,
  y como mucho 3 veces por usuario y día (SEG-23).
- La integración continua funciona con permisos de solo lectura (SEG-24).
- El diagnóstico de Supabase vigila también el puente de Power BI (SEG-25).
### Pruebas
- Fases 60 (cierre de los grupos 8 y 9 y ECPN), 18, 80, 1 y 2; la prueba del diagnóstico con dos casos nuevos; la prueba
  ética detecta más expresiones; 360 tests de la web.

## [0.60.7] - 2026-11-16
### Añadido
- **Balance «comparado con el compensado»** (migración 0096, ADR 0064): en el Balance, «Comparar con» el ejercicio
  anterior (por defecto) o con el Balance que saldría compensando las subcuentas de un mismo subgrupo. Columnas sin
  compensar · compensado · diferencia · %, un aviso con lo que la compensación esconde y cuatro tarjetas de ratios
  (liquidez general, prueba ácida, tesorería inmediata y endeudamiento). El ERP sigue sin compensar: solo lo enseña.
- **Menú «Auditorías»** en la barra superior, al lado de «Tableros», con «Calidad de la contabilidad» (el de siempre) y
  el tablero nuevo **«Saldos al revés»**: una tarjeta por cada subcuenta con saldo contrario a su naturaleza
  (imposible o por revisar, dónde la pone el Balance en el modelo elegido, la nota de la regla, la pregunta de un
  auditor y su libro mayor), con un resumen que filtra. Las direcciones de los tableros no cambian.
### Corregido
- **La caja en negativo ya no sale como una deuda con un banco** (AF-19 de auditoría fiscal, opción 1 elegida por
  Diosvely): la caja (570, 571) y la 576 se quedan siempre en Tesorería / Efectivo del activo, restando, con su ⚠, en
  los tres modelos. El descubierto bancario (572-575) sigue en «Deudas con entidades de crédito», como manda el PGC
  (AF-18, validado; fuente citada en las ADR 0008 y 0062).
### Pruebas
- Fase 84 nueva (un diario importado con cifras que se rehacen a mano: el Balance compensado en los tres modelos, sus
  ratios, la simulación, las tarjetas y los permisos); fase 82 con AF-19 y fase 78 con el ⚠ de la caja en el activo.
  358 tests de la web.

## [0.60.6] - 2026-11-15
### Corregido
- **Operaciones societarias** (migración 0095; hallazgos de auditoría fiscal aprobados por Diosvely):
  - AF-11 y AF-14 · reparto del resultado: si las pérdidas dejan el patrimonio neto por debajo del capital, el beneficio
    compensa primero y la reserva legal se dota con lo que queda (art. 273.2 LSC); si no, primero la reserva legal
    (art. 274.1) y el resto puede compensar pérdidas. Antes el ERP compensaba siempre primero y bloqueaba repartos
    correctos;
  - AF-15 · el dividendo solo exige que el patrimonio neto no quede por debajo del capital (art. 273.2): quedar pérdidas
    sin compensar ya no lo impide por sí solo;
  - AF-12 · una SL no reduce capital por pérdidas mientras tenga cualquier reserva (art. 322.1); las pérdidas se
    compensan también con la prima, la 115, la 119 o, si no quedan otras, la reserva legal (art. 274.2);
  - AF-13 · después de reducir el capital por pérdidas, no hay dividendo (ni a cuenta) hasta que la reserva legal llegue
    al 10 % del capital (art. 326).
- **Ajustes de la empresa, ejercicios y meses por la puerta de atrás** (hallazgos de seguridad; solo en la empresa
  propia):
  - SEG-21 · el territorio, los dígitos, la forma jurídica, la fecha de inicio, el mes a mes y el caso de práctica solo
    cambian con sus reglas, también con una escritura directa;
  - SEG-22 · los meses solo cambian con el cierre y la reapertura; el ejercicio va de enero a diciembre y no cambia sus
    fechas; un asiento solo se contabiliza en una fecha con su mes (cierra un hueco de la v0.60.5).
- **La consulta de IA se devuelve si el modelo falla** (H-079): el Analista y el Tutor la devuelven una vez con
  `erp.ai_refund`.
- **El importador ya no convierte en 0 un importe que no es un número** (H-072): da error con la fila y el valor;
  entiende «1.234,56 €».
- **Textos** (hallazgos de redacción): los diarios de estudio de terceros nunca son demo ni se nombran (ADR 0010 y 0021,
  pantalla de publicar, H-50); sin cifras de esos diarios en comentarios, la ADR 0026 y la bitácora (H-49, también en
  `erp.run_audit_checks`, sin cambiar lo que hace); ADR 0017 (H-51), 0019 y 0025 sin juicios sobre otros servicios
  (H-52), README con la migración 0095 (H-53) y capturas «con datos ficticios» (H-54). ADR 0042 al día.
### Pruebas
- Fase 55 con los supuestos S5a, S5b, S5c y S6b y el art. 326 en el S6; fase 80 con SEG-21, SEG-22 y H-079. Las pruebas
  preparan con `public.como_bd` lo que antes hacía la sesión directamente. 351 tests de la web.

## [0.60.5] - 2026-11-14
### Corregido
- **Nadie toca los asientos por la puerta de atrás** (migración 0094, hallazgos de seguridad aprobados por Diosvely;
  ninguno dejaba ver ni cambiar datos de otros, y la web nunca hacía nada de esto):
  - SEG-13: una línea ya no se puede mover de un asiento a otro (antes, sacar una línea de un asiento contabilizado lo
    dejaba descuadrado). Se bloquea siempre, también entre borradores;
  - SEG-14: un asiento solo pasa a contabilizado con las condiciones de `erp.post_entry` (dos líneas, Debe = Haber,
    ejercicio y período abiertos y el número siguiente), también con una escritura directa;
  - SEG-18: la subcuenta de un tercero tiene que ser de su empresa, de detalle y de su tipo (430, 400, 410 o 440);
  - SEG-19: las opiniones sobre la IA tienen tope: 1.000 caracteres de texto del usuario (pregunta y comentario), para
    todos, y 32 KB de respuesta.
- **Textos** (hallazgos de redacción aprobados por Diosvely):
  - los diarios de estudio de terceros: sin nombres («Empresa 1/2/3»), sin sus cifras y sin llamarlos «contabilidad
    real» en la bitácora, el CHANGELOG, el README, las decisiones y los comentarios de las migraciones (H-33, H-44); la
    regla queda en la ADR 0010;
  - «Importa un diario de práctica» y «Prueba el ERP con un diario de práctica» en lugar de «tu diario» (H-34);
  - la ADR 0018 y la migración 0023 sin nombres de autores de manuales (H-42); la ADR 0012 sin enfrentar a dos grupos
    de programas (H-45); nota de política de uso en la ADR 0016 y «ejemplos completos» en la ADR 0004 (H-43);
  - bitácora: el fallo del método directo con la 523, contado como fallo corregido en la v0.45.0 (H-36); la (1034) y la
    (1044) restan en el pasivo (H-38); «480 € ese mes» (H-40). Modelo de datos «revisado en la v0.60.x» (H-39).
### Añadido
- **Avisos en el panel de IA** (SEG-17): qué se envía al modelo (usa datos inventados) y qué se guarda con una opinión.
- **Cabeceras de seguridad en las respuestas de la IA** (SEG-20): Cloudflare no aplica `_headers` a las Pages
  Functions; ahora las ponen ellas (`no-store`, `nosniff`…).
- **El diagnóstico de Supabase revisa también la seguridad** (SEG-15): tablas sin RLS, políticas que faltan, son
  distintas o sobran, y permisos de más o de menos de `anon` y `authenticated`. `scripts/test-diagnostico.sh` lo prueba
  en la integración continua (y que el archivo esté al día). El orden del archivo ya no cambia de una vez a otra.
- **La auditoría de dependencias incluye las de desarrollo** (SEG-16); `xlsx` se revisa a mano.
- ADR 0062 con los límites del Balance abreviado y del PGC de PYMES validados (AF-07) y el proyecto de ley que los
  subiría (AF-08). ADR 0042: la reserva legal, validada (AF-10).
### Pruebas
- 83 de 83 en la base de datos (fase 80 con las regresiones de SEG-13, SEG-14, SEG-18 y SEG-19), la prueba del
  diagnóstico y 345 tests de la web.

## [0.60.4] - 2026-11-10
### Añadido
- **Logo nuevo** en la cabecera de la portada (SVG, versión clara y oscura) con «Aprende · Analiza · Aporta», e icono
  nuevo de la pestaña del navegador.
- Las cuentas de los subgrupos 80-82 y 90-92 en la plantilla del plan de cuentas.
### Corregido
- **Grupos 8 y 9 en el Balance** (migración 0093, hallazgo AF-06 de auditoría fiscal): 80-82 y 90-92 sin regularizar van
  a «A-2) Ajustes por cambios de valor» en los modelos normal y abreviado; las subvenciones siguen en A-3.
- **Bitácora:** el antiguo CIF desapareció en 2008; hoy todos son NIF (hallazgo H-25 de redacción).
- Comentario de la portada: «captura de la aplicación» (hallazgo H-29 de redacción).
- `database/diagnostico-supabase.sql` regenerado con todas las migraciones (estaba en la 0089).
### Pruebas
- 83 de 83 en la base de datos (fase 82 con la regresión de AF-06) y 341 tests de la web.

## [0.60.3] - 2026-11-09
### Corregido
- **Correctoras del activo en el Balance** (migración 0092, hallazgo AF-05 de auditoría fiscal): la (437), la (5393), la
  (5394), la (5395) y la (549) con saldo acreedor salían en el pasivo; ahora restan en su partida del activo, como dice
  el BOE con el paréntesis, en los tres modelos (PYMES, abreviado y normal). Igual que la (406) en Proveedores.
- **Escrituras directas por la API** (hallazgos SEG-09 a SEG-11 de seguridad; ninguno dejaba leer datos de otros):
  - los accesos a una empresa solo se cambian con las funciones del propietario de la aplicación (se quitan la política
    y los permisos de escritura directa en `erp.company_users`);
  - no se puede cambiar quién creó una empresa (cuenta para el límite de empresas), ni la semilla de una sintética, ni
    publicar una sintética como demo;
  - el tercero de un apunte tiene que ser de la misma empresa.
- **Bitácora:** sin cifras sacadas de los diarios de estudio (resultados, flujos, ratios y periodos medios); la
  frase cortada del recargo de equivalencia, terminada; «algunos diarios en Excel» en lugar de comparar un formato con un
  programa; sin las notas de la revisión externa; la empresa de prueba del plan de cuentas, como inventada; y el número
  de versión en las primeras entradas (v0.2.0 y v0.3.0).
### Añadido
- **La guardiana vigila también las tablas** (SEG-12): la fase 80 exige RLS en todas las tablas del esquema `erp` e
  intenta, tabla a tabla, insertar, cambiar y borrar filas de la víctima con los tres atacantes. Más una prueba por cada
  hueco cerrado.
- ADR 0062: el modelo abreviado del Balance, **validado frente al BOE** (AF-04), y la limitación de los grupos 8 y 9
  antes del cierre (AF-06). ADR 0058 y ADR 0011 con su actualización. ADR 0010 con la política de uso: el Mini ERP es
  para practicar.
### Pruebas
- 83 de 83 en la base de datos (fases 80 y 82 ampliadas; sin la 0092 fallan) y 341 tests de la web.

## [0.60.2] - 2026-11-09
### Corregido
- **Impuesto sobre Sociedades de la microempresa** (migración 0091, hallazgo AF-02 de auditoría fiscal): faltaban los
  tipos de 2025 (21 % / 22 %, DT 44.ª LIS) y desde 2027 se aplicaban los de 2026; ahora, 17 % / 20 % (art. 29.1 LIS,
  Ley 7/2024). Con 100.000 € de base en 2027, la cuota pasa de 20.000 € a 18.500 €.
### Añadido
- **Período impositivo de menos de un año** (hallazgo AF-03): la declaración guarda dónde empieza el período impositivo
  y el tramo reducido de la microempresa se reparte por días (50.000 × días / 365, art. 29.1 LIS). En la pantalla,
  «Período impositivo: del … al … (N días)», con la fecha de inicio editable en el borrador; la fecha de inicio de la
  contabilidad solo se sugiere. Por defecto, el ejercicio entero: nada cambia en las empresas que ya existen.
- **Prueba del borrado completo** (hallazgo SEG-05 de seguridad): la fase 66 comprueba que, al borrar una empresa, no
  queda ninguna fila suya en ninguna de las 43 tablas con `company_id`, y que una tabla nueva sin borrado en cascada se
  detectaría.
### Pruebas
- 83 de 83 en la base de datos (fases 52 y 66 ampliadas, con su regresión) y 341 tests de la web.

## [0.60.1] - 2026-11-08
### Cambiado
- **Revisión ética de los textos** (ADR 0063, migración 0090): en nada de lo que se lee (web, README, CHANGELOG,
  bitácora, ADR, comentarios del código y de las migraciones) se nombra ni se compara un programa contable comercial.
  Business Central y SAP se quedan solo como referencia de buenas prácticas.
  - Los dos modos de las cuentas controladas se explican por lo que hacen: **«Estricto: control antes de
    contabilizar»** y **«Guiado: control después»** (control preventivo y posterior).
  - El importador describe el archivo por sus columnas: «Diario en Excel (Fecha, Asiento, Cuenta, Debe, Haber…)».
  - La ficha del PGC de la cuenta 112 tiene un ejemplo inventado (80.000 · 8.000 · 72.000).
  - Se quita «un gancho de colaboración» de la ADR 0021.
- **README al día:** cifras (90 migraciones, 63 ADR, 83 pruebas, 339 tests), la instalación ejecuta todas las
  migraciones, los tres modelos del Balance, los grupos 1 a 9, el ejemplo del Tutor con IGIC, el «Modo auditor:
  practicar con diarios importados» y una línea clara: el Mini ERP es para practicar.
- **Glosario:** modelos del Balance y control preventivo / posterior.
- ADR 0040: los tipos del Impuesto sobre Sociedades de 2026 y de reducida dimensión, validados con la Ley 7/2024.
- «Captura de la aplicación» en lugar de «captura real» (portada y CHANGELOG).
- CHANGELOG ordenado: un solo separador en los títulos y la entrada sin número de la ADR 0003 en su sitio.
### Corregido
- Bitácora: que el balance de cierre sea el de apertura del año siguiente es la continuidad del registro, no la
  uniformidad.
### Añadido
- **Pruebas guardianas:** fase 83 (ningún texto de la base de datos nombra un programa comercial) y
  `ethics.test.js` (ningún archivo del repositorio que se lea). Las dos fallan si vuelve un nombre (regla A1).

## [0.60.0] - 2026-11-06
### Añadido
- **El Balance en los tres modelos del PGC** (ADR 0062, migración 0089): un selector «Modelo: PYMES · Abreviado ·
  Normal», con PYMES por defecto. La web recuerda el último modelo elegido.
  - Es el mismo balance: las mismas cuentas con el mismo saldo, recolocadas en las partidas de cada modelo. El total no
    cambia.
  - El **normal** sigue el BOE (RD 1514/2007, tercera parte): empieza el activo corriente por «I. Activos no corrientes
    mantenidos para la venta» (por eso las Existencias son «II») y desglosa las Existencias, los deudores, los
    acreedores, las deudas, las inversiones y el patrimonio neto. El **abreviado** agrupa sus partidas.
  - Funcionan igual el año anterior, «hasta», la simulación, desplegar cuentas, el aviso ⚠ y la exportación a Excel.
  - Botón 📘 con la norma de cada modelo (RD 1515/2007 y RD 1514/2007).
- `financial_statement`, `fs_line_accounts` y `fs_line_anomalies` reciben `p_model` (por defecto `pymes`, el mismo
  código de antes). La PyG sigue en el modelo PYMES.
### Cambiado
- La nota del proveedor deudor nombra también la partida del modelo normal («Deudores varios»).

## [0.59.3] - 2026-11-05
### Cambiado
- **Nueva portada** (pantalla de entrada sin sesión), más moderna y con el lema «Tu aliado en la contabilidad y el
  análisis financiero»:
  - cabecera con el lema «Aprende · Analiza · Gestiona» y un botón «Iniciar sesión» que lleva al formulario;
  - portada con la demo arriba, «Conocer más» y una **captura de la aplicación** con el tablero «Resumen de dirección» de la
    empresa sintética 4817 · taller (datos ficticios, en modo claro y oscuro);
  - 6 funciones, «¿Por qué MiniERP?» junto al acceso, una banda final con la demo y un pie con GitHub, LinkedIn y
    YouTube.
- **Crear cuenta y entrar como invitado se confirman en el cuadro de diálogo** (v0.59.1): el alta dice que la cuenta
  está creada y que falta confirmar el correo; un error al crearla o al entrar como invitado sale en el diálogo. El
  error de «Iniciar sesión» sigue debajo del formulario.
- La lógica de entrar, crear cuenta, invitado y CAPTCHA no cambia. Solo fuentes del sistema e imágenes propias
  (`public/portada-tablero-*.webp`), como pide la CSP.

## [0.59.2] - 2026-11-05
### Cambiado
- **El proveedor con saldo deudor se presenta en Otros deudores**, como la 410 deudora, y ya no en Existencias, donde
  se presentaba como si fuera un anticipo (migración `0088_vendor_debit_presentation.sql`, ADR 0061). Sigue sin
  compensarse y con su aviso ⚠.
  - La **407** (anticipos a proveedores) sigue en Existencias.
  - La **406** (envases a devolver) resta en Proveedores, como en el modelo de balance del PGC.
- **Notas del aviso más claras:**
  - la 400 deudora: si es un anticipo, a la 407; si es un pago duplicado o un abono pendiente, es un derecho de cobro;
  - el banco acreedor: el balance ya lo presenta en el pasivo, y el asiento a la 5201, si se hace, se revierte al abrir
    el ejercicio siguiente.
- **Balance:** al desplegar una partida con sublíneas, cada cuenta dice en cuál se presenta (por ejemplo, el banco en
  descubierto → «1. Deudas con entidades de crédito»).

## [0.59.1] - 2026-11-04
### Corregido
- **La empresa sintética no se creaba en Supabase:** generar un año de una vez superaba el límite de ~8 s de las
  llamadas de la web y se deshacía todo. Ahora se genera **por tandas** (migración `0087_synthetic_batches.sql`,
  ADR 0060):
  - la base de datos crea, prepara y guarda el plan (`erp.synthetic_plan`);
  - la web pide tandas de 25 (`synthetic_step`) con una barra de progreso, y si una se corta la repite con la mitad;
  - si se interrumpe, se continúa desde la cabecera («Continuar la generación»).

  Las huellas son las mismas que en la v0.59.0.
### Añadido
- **Cuadro de diálogo de confirmación** al crear una empresa (nueva, caso, sintética o importación de un diario): si
  sale bien, qué se ha creado; si sale mal, el error en lenguaje claro. Las demás acciones de crear o contabilizar se
  irán pasando al diálogo poco a poco.
- **Toda caja de error se desplaza sola a la vista** al aparecer. Antes, un error abajo de la página podía pasar
  desapercibido.

## [0.59.0] - 2026-11-03
### Añadido
- **Empresas sintéticas con semilla** (migración `0086_synthetic_companies.sql`, ADR 0059). Con un número (la
  semilla), un perfil y los meses, el ERP genera una contabilidad ficticia completa, y cualquiera obtiene **exactamente
  la misma**.
  - `erp.create_synthetic_company`: la llena con las funciones de cada módulo, en orden de fecha, con un azar
    determinista (`md5`, nunca `random()`). Trae facturas, cobros y pagos, nóminas, inmovilizado, préstamo,
    liquidaciones y pagos de los modelos.
  - **Perfiles:**
    - servicios (IVA, 111 y 115);
    - comercio (mayorista con clientes en recargo de equivalencia);
    - taller (Canarias, IGIC);
    - incidencias (el taller con un proveedor deudor, un vencido de más de 90 días, un borrador descuadrado y el 2T
      sin liquidar).
  - **Huella** de la contabilidad (`erp.company_fingerprint`, `g1-XXXXXXXX`).
  - Se crea como al importar: temporal para un registrado y permanente para un miembro. No se publica como demo.
- **Web:**
  - tarjeta «Empresa sintética con semilla» en la lista de empresas;
  - insignia 🎲 con la semilla;
  - «Copiar datos para informar de un error» en la cabecera (versión, semilla, perfil, meses, huella, pantalla y
    fecha de trabajo, sin nada personal).
- **`docs/casos-sinteticos.md`:** cómo informar de un error con una semilla y las semillas de la comunidad.
- **Prueba fase 81:** la misma semilla da la misma huella; cada perfil cuadra con sus invariantes, Balance,
  liquidaciones, tablero y PyG; y la lista de control sale limpia o con exactamente lo sembrado.
- Captura `35-empresa-sintetica.png`.

## [0.58.0] - 2026-11-03
### Cambiado
- **Permisos: «lo tuyo, todo; lo de otro, nada»** (migración `0085_permissions_ownership.sql`, ADR 0058). El ERP es
  para aprender el ciclo completo, así que no hay separación de funciones: cada persona administra sus empresas y lo
  hace todo en ellas, y nadie entra en la empresa de otro usuario.
  - **La IA, también para quien administra su empresa** (y su temporal), con la cuota diaria de siempre (10 los
    miembros, 5 los registrados).
  - **El propietario de la aplicación, solo en sus empresas:** ver y gestionar los accesos, publicar como demo y leer
    las opiniones sobre la IA (`erp.can_manage_access`). Antes podía hacerlo en la empresa de otro usuario.
  - **Pantalla Accesos:** tabla «qué puede hacer cada rol» (ver, contabilizar, cerrar y configurar, IA, borrar).
### Seguridad
- `erp.temp_cleanup`: solo la limpieza programada, el propietario o la propia importación (antes, cualquiera con
  sesión, también un invitado).
- `erp.fiscal_year_company`: solo responde a quien puede leer la empresa.
- Sin sesión (`anon`), ninguna función del ERP (eran 28, por el permiso por defecto de PostgreSQL); las funciones de
  disparador, a nadie.
### Añadido
- **Prueba de la matriz de permisos** (fase 79): diez actores frente a 27 acciones, 348 intentos, con lo que se exige
  escrito en la prueba.
- **Prueba guardiana** (fase 80): un registrado sin acceso, un invitado y el propietario llaman a las 267 funciones
  que puede ejecutar una sesión con los identificadores de las empresas de otro usuario. Hay fuga si escriben, si ven
  un identificador ajeno o si la respuesta es distinta de la de una empresa que no existe. Una función nueva entra sola.
- **`docs/permisos.md`**, generado desde la prueba con `scripts/generar-permisos.mjs`. Un test de la web comprueba que
  la tabla de la pantalla Accesos dice lo mismo.
- Captura `34-accesos-roles.png`.

## [0.57.1] - 2026-11-02
### Documentación
- **Puesta al día tras los cinco tableros.** El cierre de la v0.56.0 (paso 278) no se llegó a aplicar y, en cadena, el
  de la v0.57.0 tampoco pudo añadir su CHANGELOG, su README ni la versión. Se recuperan:
  - las entradas 0.56.0 y 0.57.0 del CHANGELOG y la de la v0.56.0 en la bitácora;
  - el ADR 0056 y su captura (`32-ventas-gastos.png`);
  - el README de la v0.57.0 y la versión de la web.
- **README:** el número de tests de la web estaba en 289 desde la v0.52.0 (ahora 302); el modelo de datos incluye el
  catálogo de tableros, el PGC de estudio y el esquema `bi`; la documentación enlaza también el modelo de datos, las
  funciones, el glosario y la seguridad de Supabase; la estructura del repositorio, los nuevos ficheros de la web.
- **`docs/modelo-datos.md`:** seguía en la v0.2.0 (10 tablas y 5 funciones). Ahora tiene las 85 tablas y 23 vistas por
  área, con la migración que crea cada una, el esquema `bi` y las funciones principales.
- **`docs/glosario.md`:** vocabulario de los tableros (márgenes, EBITDA, periodos medios, saldos al revés, lista de
  control…) y enlace al glosario completo de la app.
- **`docs/seguridad-supabase.md`:** la tarea de limpieza de las empresas temporales, el diagnóstico de Supabase y la
  comprobación de `powerbi_reader`.
- **`frontend/README.md`:** era la plantilla de Vite; ahora explica la web del proyecto.
- **Repositorio:** fuera los scripts `aplicar-paso*.mjs` que se habían subido (son de un solo uso) y, en `.gitignore`,
  para que no vuelvan a subirse.

## [0.57.0] - 2026-11-01
### Añadido
- **Tablero «Calidad de la contabilidad»** en «Tableros ▾» (migración `0084_quality_dashboard.sql`, ADR 0057):
  - **lista de control** a una fecha: saldos al revés, asientos en edición, meses sin cerrar (contabilidad mes a mes),
    liquidaciones pendientes, cobros y pagos vencidos y terceros sin conciliar, cada fila con su estado (✓ ⓘ ⚠ ✗ —) y
    el enlace a la pantalla donde se arregla (`erp.quality_checks`);
  - las cuentas con saldo al revés de más importe, con lo que suele significar, y los clientes con más importe vencido.
- **Aviso de saldos al revés en el Balance:** franja arriba, ⚠ en cada partida que contiene alguna cuenta al revés y,
  al desplegarla, la nota de la cuenta (`erp.fs_line_anomalies`). El ERP no compensa: avisa.
- Prueba de la base de datos `fase 78`.

Con esta versión termina el plan de los cinco tableros (v0.53.0 a v0.57.0).

## [0.56.0] - 2026-11-01
### Añadido
- **Tablero «Ventas y gastos»** en «Tableros ▾» (migración `0083_sales_expenses_dashboard.sql`, ADR 0056):
  - cifras clave: cifra de negocios, aprovisionamientos, personal y otros gastos de explotación;
  - ventas acumuladas frente al año anterior, y ventas y gastos de cada mes;
  - los 10 clientes con más ventas y los 10 proveedores con más compras, con la concentración;
  - gastos por naturaleza (subgrupos del grupo 6) con su peso sobre las ventas.
- Tipo de tarjeta **«ranking»**, calculado desde la contabilidad por subcuenta (también en las empresas importadas,
  sin facturas): ventas sin impuestos de cada cliente, compras, gastos e inversiones de cada proveedor y subgrupos del
  grupo 6, con el «Resto», lo que no tiene tercero y el año anterior (`erp.dash_ranking`, `erp.dash_ranking_card`).
- En la web, la tarjeta de ranking: barras horizontales con importe y %, enlace al libro mayor de cada subcuenta,
  «Ver como tabla», Excel y móvil.
- Prueba de la base de datos `fase 77`.

## [0.55.0] - 2026-11-01
### Añadido
- **Tablero «Impuestos»** en «Tableros ▾» (migración `0082_tax_dashboard.sql`, ADR 0055):
  - cifras clave: cuotas devengadas, deducibles, resultado y retenciones practicadas, frente al año anterior;
  - devengado y deducible, resultado y retenciones de cada trimestre (1T a 4T);
  - resumen del año con el tipo medio repercutido.
- Cada trimestre coincide con la liquidación del ERP: la lista de cuentas de impuesto de la liquidación pasa a
  `erp.tax_accounts`, que usan la liquidación (calcula lo mismo) y el tablero.
- Tipos de métrica **«impuesto»** (devengado y deducible del territorio de la empresa, sin liquidaciones ni cierre) y
  **«movimiento de cuenta»** (cargos o abonos de una cuenta: retenciones de la 4751 y la 473).
- Series **por trimestre** en las barras de los tableros.
- En la web: el eje 1T a 4T (también en la tabla y el Excel), el impuesto de la empresa y los enlaces a Liquidación y
  Retenciones.
- Prueba de la base de datos `fase 76`.

### Corregido
- La restricción del catálogo aceptaba un movimiento de tesorería sin sentido (`flow in (…)` con NULL da NULL, y una
  restricción con NULL se da por buena).
- La tabla de una tarjeta enlazaba siempre a Ratios y enseñaba la columna de zona aunque estuviera vacía.

## [0.54.0] - 2026-11-01
### Añadido
- **Tablero «Tesorería y circulante»** en «Tableros ▾» (migración `0081_treasury_dashboard.sql`, ADR 0054):
  - cifras clave: tesorería, clientes pendientes de cobro, proveedores pendientes de pago y fondo de maniobra;
  - entradas y salidas de tesorería de cada mes;
  - tesorería y fondo de maniobra a fin de mes, frente al año anterior;
  - liquidez y plazos: liquidez general, prueba ácida, disponibilidad y periodos medios de cobro y de pago, con la zona
    de Ratios.
- Tipo de métrica **«movimiento de tesorería»**: lo que entra o sale de las cuentas 57, asiento a asiento (sin los
  traspasos entre cuentas de tesorería), calculado en una pasada para todas las fechas (`erp.cash_moves_at`).
- Tipo de métrica **«días»**: los periodos medios con los días transcurridos del ejercicio; al cierre, los de Ratios.
- En la web, la unidad «días» y los enlaces a Cobros y pagos y al estado de flujos.
- Prueba de la base de datos `fase 75`.

## [0.53.0] - 2026-11-01
### Añadido
- **Tablero «Rentabilidad y márgenes»** en «Tableros ▾» (migración `0080_profitability_dashboard.sql`, ADR 0053),
  el primero de los cinco tableros nuevos (`plan-tableros.md`):
  - cifras clave: cifra de negocios, margen bruto, EBITDA y resultado, frente al año anterior a la misma fecha;
  - márgenes a lo largo del año (bruto, EBITDA y neto, acumulados a cada fin de mes);
  - ventas y margen bruto de cada mes;
  - estructura de costes: aprovisionamientos, personal, otros gastos y amortización sobre las ventas, margen de
    explotación y neto.
- 13 métricas nuevas en el catálogo, sacadas de las partidas de la PyG del ERP. El EBITDA, el margen de explotación y
  el neto son los de la pantalla Ratios.
- Una métrica de partida puede llevar signo: los gastos se ven en positivo.
- Gráficos de los tableros: tercera serie (magenta) y el año anterior en el color de cada serie.
- Prueba de la base de datos `fase 74`.

### Corregido
- En los gráficos de los tableros, el eje de los porcentajes salía en unidades (0, 50, 100) y los márgenes quedaban
  aplastados contra el cero. Ahora se redondea en %.

## [0.52.4] - 2026-11-01
### Corregido
- **Comprobaciones, aún lenta la primera vez en Supabase** (migración `0079_checks_relevant_lines.sql`). Con la 0078
  bajó a 2,3 s con la memoria caliente, pero en frío la web aún podía pasar del límite de 8 s.
  - Comprobaciones lee solo los apuntes que usa (cuentas 47, con código de impuesto y asientos manuales) con
    `erp.audit_lines_checks`: en una empresa importada grande, una cuarta parte de los apuntes del ejercicio. `erp.audit_lines` sigue igual.
  - Índice parcial de los apuntes con código de impuesto.
  - En local: de 0,8 s a 0,4 s en caliente y de 0,9 s a 0,56 s en frío.
- Prueba de la base de datos `fase 73`.


## [0.52.3] - 2026-11-01
### Corregido
- **Comprobaciones seguía superando el límite en Supabase** con varias empresas grandes en la base (migración
  `0078_company_isolation.sql`). Medido en Supabase pieza a pieza: `erp.audit_lines` tardaba 2,4 s (70 ms en local) y
  Comprobaciones la usa 7 veces. Causa: varias consultas recorrían los apuntes y asientos de **toda la base**, también
  los de las demás empresas.
  - `erp.audit_lines` lee los apuntes asiento a asiento (por su índice) y el origen «importado» sin cruzar con todos
    los asientos; Comprobaciones la calcula una sola vez y comprueba el permiso una vez (`erp.can_report`).
  - Balance y PyG, flujos, ratios, tablero, Inicio, comprobaciones de integridad y antigüedad de saldos filtran también
    los apuntes por la empresa.
  - En local, con PostgreSQL 17.6 (el de Supabase) y varias empresas grandes en la base: Comprobaciones, de
    2,5 s a 0,8 s. Una empresa pequeña tarda lo mismo aunque otra de la base tenga 300.000 apuntes.
- Prueba de la base de datos `fase 72` (regresión: el tiempo de una empresa no depende del tamaño de las demás).


## [0.52.2] - 2026-10-29
### Corregido
- **Comprobaciones seguía tardando demasiado en empresas grandes de varios años** (migración
  `0077_large_companies.sql`). Reproducido con una empresa importada grande de varios años:
  - `erp.audit_lines` calcula el origen de todos los asientos de una vez (antes, hasta 19 búsquedas por apunte);
  - la comprobación de cuentas controladas va en bloque (antes, asiento por asiento);
  - el balance, la PyG, sumas y saldos, el mayor y los flujos leen solo los asientos del ejercicio;
  - el permiso se comprueba una vez por llamada (`erp.can_report`) y no en cada fila, con las mismas reglas.
  - En local: Comprobaciones, de 9,9 s (importada) y 20 s (asientos manuales) a 1,2–1,5 s; tablero, de 3 s a 1 s.
- Prueba de la base de datos `fase 71` (regresión con 15.000 asientos más en un ejercicio).


## [0.52.1] - 2026-10-28
### Corregido
- **«La consulta ha tardado demasiado» en Comprobaciones y en Caso** (Supabase, con empresas grandes en la base):
  migración `0076_performance.sql`.
  - `erp.audit_lines` buscaba el documento de cada apunte con `coalesce(...)`, que con la seguridad fila a fila no usa
    índices: recorría tablas enteras de todas las empresas por cada apunte. Ahora cada búsqueda va por su índice.
  - Las funciones de flujos filtran los apuntes por la empresa.
  - JIT de PostgreSQL apagado para la web y para las funciones del ERP: compilar cada consulta tardaba más que
    ejecutarla.
  - En la prueba local, con 150.000 asientos de otra empresa al lado: Comprobaciones, de 5 s a 0,13 s; Caso, de 1,2 s
    a 0,25 s.
- Prueba de la base de datos `fase 70` (regresión con una empresa grande de otro usuario).


## [0.52.0] - 2026-10-28
### Añadido
- **Barra superior** encima del contenido de la empresa, con «Tableros ▾» (el menú lateral no cambia).
- **Tablero «Resumen de dirección»:** cifras clave frente al año anterior a la misma fecha, ingresos y gastos de cada
  mes, resultado acumulado, tesorería a fin de mes y salud financiera con la zona de referencia de los Ratios. Con los
  filtros de los informes (mes rápido y simulación), «Ver como tabla», Excel e Imprimir.
- **Catálogo de tableros** (migración `0075_dashboards.sql`): métricas, tableros y tarjetas como filas de la base de
  datos, y `erp.dashboard_data`, que lo calcula todo en una llamada con las reglas del Balance y la PyG.
- Prueba de la base de datos `fase 69` y tests de la web de los tableros.
- ADR 0052.

### Cambiado
- `erp.fs_classified_accounts` y `erp.fs_amounts` se apoyan en `erp.fs_classified_at`, que clasifica las cuentas a
  varias fechas en una sola pasada (misma firma y mismo resultado).


## [0.51.0] - 2026-10-28
### Añadido
- **Mes rápido en los informes** (Balance, PyG, Sumas y saldos, Libro mayor y Comprobaciones): el «hasta» con la fecha
  rápida (`0102`, `h`, 📅) y los botones «Todo · Ene … Dic».
- **Simulación con los asientos en edición** (Balance, PyG, Sumas y saldos, Libro mayor, Estado de flujos y Ratios):
  una casilla que incluye los borradores que cuadran, con una franja de aviso y «SIMULACIÓN» en el Excel y la
  impresión.
  - Migración `0074_report_simulation.sql`: una sola regla (`erp.counts_in_reports`) y el parámetro `p_drafts` en las
    funciones de los informes. El cierre, las liquidaciones, los modelos, las comprobaciones, la IA y Power BI no
    cambian.
- Prueba de la base de datos `fase 68` y tests de la web del mes rápido y la simulación.
- ADR 0051.

### Corregido
- La casilla «Ocultar partidas sin importe» ya no se estira a todo el ancho.
- Las tablas del estado de flujos se pueden desplazar con el teclado en el móvil.


## [0.50.0] - 2026-10-27
### Añadido
- **Puente a Power BI** (migración `0073_powerbi_bridge.sql`): esquema `bi` de solo lectura con las empresas demo.
  - Modelo en estrella: empresa, fecha, cuenta, líneas de los estados con su puente, ratios, apuntes, saldos a fin de
    mes con la línea del balance ya decidida por el ERP, y flujos ya clasificados.
  - `control_estados`: las cifras del ERP para comprobar Power BI.
  - Usuario `powerbi_reader`, que solo lee `bi`.
- **Guía de Power BI** (`docs/powerbi/GUIA.md`): conexión por el *session pooler* de Supabase, relaciones, medidas
  DAX, páginas, cifras esperadas del caso completo e instrucciones para construir el informe con Claude Code.
- Prueba de la base de datos `fase 67`.
- ADR 0050.


## [0.49.0] - 2026-10-26
### Añadido
- **Empresas temporales para los registrados** (migración `0072_temporary_companies.sql`):
  - lo que importa un registrado va a una empresa temporal, que no gasta su empresa permanente;
  - se borra tras 2 h sin usar la aplicación o a las 48 h, gracias a un latido de la web y a una limpieza programada
    (pg_cron cada 15 minutos);
  - topes en `erp.temp_settings`: 20.000 líneas por importación, 200.000 entre todas las temporales, 25 a la vez y
    freno a los 425 MB;
  - IA en su temporal, con 5 consultas al día (los miembros, 10).
- **En la web:**
  - «Prueba el ERP con tu diario», con el aviso antes de subir y el tope de líneas;
  - «⏳ Temporal» en la lista y la franja de cuándo se borra;
  - latido cada 5 minutos y aviso al cerrar la pestaña;
  - cinco errores nuevos en lenguaje claro.
- Prueba de la base de datos `fase 66` y tests de la web (`tests/temporary.test.js`).
- ADR 0049.

### Cambiado
- Un registrado ya no puede importar en su empresa permanente: lo que importa va siempre a una temporal.
- El borrado de una empresa se reparte en dos funciones: una comprueba quién lo pide (`delete_company_step`) y otra
  borra (`purge_company_step`), que también usa la limpieza.


## [0.48.0] - 2026-10-26
### Añadido
- **PGC de estudio** (migración `0071_pgc_study.sql`), un libro de consulta de solo lectura y común a todas las empresas:
  - 9 grupos, 78 subgrupos y 712 cuentas, con dónde aparece cada una en las cuentas anuales;
  - 70 fichas de estudio (pendientes de validar por Diosvely), 23 normas de registro y valoración y 6 principios.
- **Pantalla «PGC de estudio»** (`#/pgc`), con el botón «PGC» en la cabecera:
  - buscador, grupos, árbol y la ficha de cada cuenta, con enlaces entre cuentas y a su norma;
  - pestañas de normas de valoración y principios;
  - enlaces directos a una cuenta o a una norma.
- **El PGC en Nuevo asiento:** un ⓘ en cada línea (o «?» en la cuenta) y el botón «PGC» abren la ficha en un panel
  lateral, sin perder el asiento; el aviso de cuenta controlada enlaza a su ficha.
- Prueba de la base de datos `fase 65` y tests de la web del PGC (`tests/pgc.test.js`).
- ADR 0048.

### Cambiado
- En el móvil, los enlaces de la cabecera pasan a una segunda fila cuando no caben.


## [0.47.0] - 2026-10-26
### Añadido
- **Contabilidad mes a mes** (migración `0069_monthly_accounting.sql`):
  - fecha de inicio y modo mes a mes al crear la empresa;
  - solo se contabiliza en el mes abierto;
  - «Cerrar mes» en la cabecera, con avisos (borradores, nómina y liquidación del trimestre), y reabrir el último mes;
  - diciembre se cierra con el Cierre del ejercicio.
- **Fecha rápida**: el día solo (`2`), día y mes (`1503`, `15/3`), `h` para hoy, ↑ ↓ y el calendario.
  Avisa si la fecha cae fuera del mes abierto.
- **Pantalla «Asientos»** (migración `0070_entries_screen.sql`), la primera de Contabilidad:
  - una fila por asiento con su origen y su estado (contabilizado, en edición o con error, y por qué), con un color
    suave por estado;
  - filtros Mes actual · Desde / hasta · Todos, estado, origen y búsqueda; totales y Excel;
  - abrir un borrador para seguir con él, contabilizar varios de una vez y borrar borradores.
- **Nuevo asiento:**
  - se abre desde «Asientos» y vuelve a la lista al guardar o contabilizar;
  - los borradores se guardan a medias;
  - una subcuenta que no existe se crea desde la línea.
- **Pruebas:** fases 63 y 64 (64 pruebas SQL) y 252 tests en la web.

## [0.46.0] - 2026-10-25
### Añadido
- **Pantalla «Casos»** (migraciones `0067_case_screen.sql` y `0068_case_labels.sql`):
  - en la lista de empresas, «Casos completos»: cargar «Taller Atlántico SL» en una empresa nueva, **completo** (con el
    cierre hecho) o **hasta el cierre** (el cierre lo hace quien estudia);
  - en la empresa del caso, «Caso»: las 19 operaciones con su fecha, su asiento, el porqué, su pantalla y sus asientos,
    y la comparación de las 97 cifras por grupos (igual, pendiente del cierre o diferencia), exportable a Excel;
  - en la base de datos: las operaciones de cada caso (`erp.case_steps`), los asientos de cada operación
    (`erp.case_entries`), `erp.create_case_company`, `erp.case_progress` y el estado de cada cifra en
    `erp.case_compare`.
- **Pruebas:** fase 62 (62 pruebas SQL) y 236 tests en la web.

## [0.45.0] - 2026-10-25
### Añadido
- **Caso completo «Taller Atlántico SL»** (migración `0066_complete_case.sql`): un ejercicio entero de una SL canaria,
  de la constitución a las cuentas anuales, calculado a mano y validado antes de programar.
  - `erp.load_case` lo carga en una empresa nueva con las funciones de cada módulo;
  - `erp.case_compare` compara 97 cifras: cuenta de resultados, balance, ECPN, EFE por los dos métodos, Impuesto sobre
    Sociedades y modelos 420 y 111;
  - catálogo de casos (`erp.cases`) y sus cifras esperadas (`erp.case_expected`).
- **Pruebas:** fase 61 (61 pruebas SQL).

### Corregido
- **Estado de flujos de efectivo:**
  - el pago o cobro de una factura se clasifica como lo que compró o vendió: la base de un inmovilizado, en inversión;
    la de los gastos de constitución (113), en financiación; el impuesto, en explotación. Una factura de inmovilizado sin
    pagar ya no sale como inversión;
  - los intereses devengados y no pagados (506, 527, 528), con los intereses y no en financiación;
  - el impuesto que se lleva a reservas, con el impuesto sobre beneficios y no en financiación;
  - el deterioro de clientes y de existencias, en los ajustes del resultado (A-2 b).

## [0.44.0] - 2026-10-25
### Añadido
- **Subvenciones** (pantalla en Contabilidad; migraciones `0064_grants.sql` y `0065_grants_integration.sql`):
  - de capital, vinculadas a su activo de Inmovilizado, y a la explotación;
  - reintegrables (522 / 172) y su paso a no reintegrables;
  - concesión con su efecto impositivo (8301 / 479) y cobro;
  - imputación en el cierre con la amortización del activo (840 / 746, 479 / 8301);
  - al dar de baja el activo, lo pendiente pasa a resultados;
  - «Deshacer» del último movimiento al primero.
- **Grupos 8 y 9** en el plan de cuentas, en el balance (A-2) y en el estado de flujos de efectivo. En el cierre del
  ejercicio se regularizan contra la 130.
- **Estado de cambios en el patrimonio neto** (Informes), para todas las empresas: parte A (ingresos y gastos
  reconocidos) y parte B (estado total por columnas), comprobado contra el balance. Se puede exportar a Excel.
- **Asistente de cierre:** paso nuevo, el 10 «Subvenciones»; el cierre pasa a ser el 13. Aviso del cierre si falta la
  imputación.
- **Auditor:** comprobación `grants_ledger`.
- **Cuentas controladas:** 94, 84, 83 y 4708.
- **Glosario:** subvención de capital, subvención reintegrable, grupos 8 y 9 y ECPN.
- **Practicar:** 22 supuestos.
- **Pruebas:** fases 59 y 60 (60 pruebas SQL) y 227 tests en la web.

## [0.43.0] - 2026-10-24
### Añadido
- **Financiación** (pantalla en Contabilidad; migraciones `0062_loans.sql` y `0063_financing_integration.sql`):
  - **préstamos** con sistema francés (mensual, trimestral, semestral o anual), a coste amortizado con el tipo de
    interés efectivo (NRV 9.ª): las comisiones van dentro de los intereses, no a gasto el primer día;
  - **arrendamiento financiero** (NRV 8.ª), por el menor del valor razonable y el valor actual de los pagos:
    - el alta crea la ficha del activo en Inmovilizado;
    - cada cuota se registra como factura recibida de la entidad, con su IVA / IGIC;
  - **deuda a corto y a largo plazo**, con la reclasificación del cierre (1700 → 5200, 1740 → 5240);
  - **intereses devengados al cierre**, con el tipo efectivo en base 30/360, a la 527 / 528. La cuota siguiente los
    salda;
  - cálculo en vivo del cuadro y del asiento antes de dar de alta;
  - «Deshacer» del último movimiento al primero. Deshacer la cuota del leasing emite la rectificativa completa.
- **Asistente de cierre:** paso nuevo, el 9, «Préstamos y leasing». El auditor pasa al 10, el Impuesto sobre Sociedades
  al 11 y el cierre al 12.
- **Auditor:** comprobación `financing_ledger` (las cuentas de los préstamos frente al módulo).
- **Cuentas controladas:** 170, 171, 174, 520, 521, 524, 527 y 528.
- **Glosario:** coste amortizado, tipo de interés efectivo, arrendamiento financiero y deuda a corto y a largo plazo.
- **Practicar:** 20 supuestos.
- **Pruebas:** fases 57 y 58 (58 pruebas SQL) y 214 tests en la web.

## [0.42.0] - 2026-10-21
### Añadido
- **Operaciones societarias** (pantalla en Contabilidad; migraciones `0060_equity_operations.sql` y
  `0061_equity_integration.sql`):
  - forma jurídica de la empresa (SA / SL);
  - constitución y ampliación de capital, con prima y con cargo a reservas, y dividendos pasivos;
  - reparto del resultado: propuesta con la reserva legal (arts. 274 y 4.2 LSC) y la comprobación del art. 273;
  - dividendo a cuenta con el límite del art. 277;
  - pago del dividendo con la retención del 19 % (47512, modelo 123);
  - pérdidas: compensarlas con reservas o reducir el capital;
  - historial con «Deshacer», de la última a la primera.
- Facturas recibidas a la **113** (gastos de constitución y de ampliación, NRV 9.ª). En el Impuesto sobre Sociedades
  son un ajuste deducible y su ahorro de impuesto va a reservas.
- **Cierre:** aviso si el resultado del año anterior sigue sin repartir.
- **Cuentas controladas:** 190, 194, 1030, 5580, 526 y 557.
- **Glosario:** reserva legal, dividendo a cuenta, prima de emisión y desembolsos pendientes.
- **Fuentes:** la LSC.
- **Practicar:** 18 supuestos.
- El subgrupo 19 del PGC en la plantilla.
- **Pruebas:** fases 55 y 56 (56 pruebas SQL) y 200 tests en la web.
### Corregido
- La comprobación de la 4751 con el 111 / 115 ya no cuenta la retención de dividendos (47512).

## [0.41.2] - 2026-10-21
### Añadido
- **Panel de IA:** botón «✨ IA» abajo a la derecha, con el **Tutor de asientos** como conversación y el **Analista IA**
  del ejercicio que estés viendo (EFE, Ratios).
  - «Pasar al asiento» lleva la propuesta a Nuevo asiento desde cualquier pantalla.
  - En el PC ancho el panel va al lado y no tapa nada.
  - La conversación no se guarda.
### Cambiado
- Nuevo asiento ya no tiene el Tutor encima. El EFE y los Ratios abren el Analista desde un botón.
- Tests: 30 s por test y la mitad de los núcleos, para que en Windows no se agote el tiempo por saturación.
### Corregido
- Contraste de «Dentro de la zona» y «Por debajo» en los Ratios (modo claro).

## [0.41.1] - 2026-10-21
### Añadido
- **Pantalla ancha en el PC:**
  - el contenido llega hasta 1.600 px;
  - las tarjetas pequeñas van de dos en dos y Cierre muestra el asistente al lado;
  - letra de 14 px y menos relleno desde 900 px.
- **Menú en acordeón:** una sola área abierta (la de la pantalla actual), flechas del teclado y área «Empresa».
- **Asientos en una línea:**
  - Enter avanza y crea la línea nueva;
  - lo que falta para cuadrar sale en gris (Enter o «=» lo ponen);
  - línea vacía + Enter lleva a Contabilizar;
  - Ctrl + Supr o la papelera borran la línea;
  - fecha, documento y concepto van en una fila.
### Quitado
- Los botones «=» y «✕» de cada línea del asiento.
### Corregido
- Móvil: Clientes y proveedores se salía 90 px de la pantalla, y la fecha de Nuevo asiento, 5 px.
- Modo Auditor: hueco gris bajo la ruta cuando el menú era más alto que el contenido.
- Aviso de cuentas controladas: faltaba el nombre del módulo Nóminas.
- Contraste de la etiqueta «Factura» del Libro diario.

## [0.41.0] - 2026-10-20
### Añadido
- **Impuesto sobre Sociedades** (pantalla en Contabilidad; migraciones `0057_corporate_tax.sql`,
  `0058_corporate_tax_posting.sql` y `0059_corporate_tax_integration.sql`):
  - del resultado contable a la cuota diferencial, en el orden del modelo 200;
  - régimen sugerido por la cifra de negocios del año anterior (general, reducida dimensión, microempresa, nueva
    creación), con los tipos y tramos por año;
  - ajustes propuestos con su artículo de la LIS (amortización, deterioros, provisiones) y ajustes manuales;
  - bases negativas: las más antiguas primero, con el límite del 70 % y el millón (art. 26);
  - crédito fiscal (4745) opcional, desmarcado por defecto (NRV 13.ª);
  - dos asientos del módulo, el corriente (6300 / 473 / 4752 o 4709) y el diferido (4740 / 4745 / 6301), que se
    deshacen desde la pantalla;
  - vista previa de los asientos, Excel e Imprimir.
- **Cierre:** el paso 10 del asistente, «Impuesto sobre Sociedades». La vista previa avisa si falta (modo guiado) o no
  deja cerrar (modo estricto), y avisa si la 473 no queda a cero.
- **Invariante 10:** gasto por impuesto (630) = el de la declaración.
- **Cuentas controladas:** la 630 y la 474.
- **Glosario:** base imponible, diferencia temporaria, impuesto corriente e impuesto diferido.
- **Fuentes:** la Ley 27/2014 con todos los artículos que se usan.
- **Practicar:** 16 supuestos (+ impuesto corriente y diferido). Catálogo de operaciones: 18.
- Pruebas: fases 52, 53 y 54 (54 pruebas SQL) y 159 tests en la web.
### Corregido
- El aviso de cuenta controlada de Nóminas mostraba la clave «ctl.module.payroll» en lugar del nombre del módulo.

## [0.40.1] - 2026-10-20
### Corregido
- **Corrector de supuestos** (migración `0056_grader_fixes.sql`, prueba `test_fase51_grader_fixes.sql`):
  - una cuenta de la respuesta solo vale si son dígitos y existe en el PGC (o, si es una subcuenta, su cuenta de 3
    dígitos);
  - las cuentas de 4 dígitos con otro significado (4009, 4109, 4309, 4409) ya no casan con su cuenta madre, y se
    explica la diferencia en las pistas;
  - se aplica igual a la persona y a la IA.
- **Practicar:** cada cuenta rechazada enseña su motivo («no es una cuenta» o «no existe en el PGC»).
- **ADR 0023:** se había guardado con el texto del Pull Request; ahora tiene su formato. Los ADR 0017 a 0021 llevan
  su número en el título.
### Añadido
- `erp.pgc_distinct_accounts`, `erp.pgc_account_problem` y `erp.account_matches`.
- Regla de trabajo: cada arreglo lleva una prueba que falla sin él. Cada ADR, desde el 0039, tiene una sección
  «Cómo explicarlo».
- 149 tests en la web.

## [0.40.0] - 2026-10-19
### Añadido
- **Catálogo de operaciones y supuestos autocorregidos** (migración `0054_operations_exercises.sql`, prueba
  `test_fase49_operations_exercises.sql`):
  - `erp.operations`: 17 operaciones con su pantalla y su asiento modelo; `erp.operation_for_lines` dice a qué
    operación se parece un asiento;
  - `erp.exercises`: 14 supuestos (5 básicos, 6 intermedios, 3 avanzados) con el asiento esperado, la explicación,
    los errores frecuentes, el concepto del glosario y sus fuentes;
  - `erp.grade_exercise`: corrige línea a línea por grupo o subgrupo del PGC, lado e importe, con alternativas y
    errores frecuentes;
  - `erp.submit_exercise` y `erp.v_exercise_progress`: intentos y progreso de cada usuario;
  - seis fuentes nuevas en la base documental: PGC, LIS, LIRPF, RIRPF, LGSS y la Orden de cotización 2026.
- **Evaluar la IA** (migración `0055_practice_integration.sql`, prueba `test_fase50_practice_integration.sql`):
  - los intentos de la IA guardan el modelo que contestó;
  - el progreso enseña su último intento;
  - glosario: «Supuesto práctico» y «Catálogo de operaciones».
- **Web:**
  - pantalla **Practicar** (🎓): supuestos por nivel, corrección línea a línea, solución, 📘 y «dónde se registra»;
  - «Evaluar la IA»;
  - «📍 Dónde se registra» en el Tutor de asientos;
  - 148 tests en total.
- **Diagnóstico de Supabase:** `scripts/generar-diagnostico.sh` genera `database/diagnostico-supabase.sql`, una
  consulta de solo lectura que dice qué le falta o sobra a una base de datos frente al repositorio.
### Cambiado
- La 0054 repone el glosario completo antes de usarlo: una base de datos a la que le faltaban conceptos de migraciones
  antiguas ya no falla.
- El test del glosario solo lee las filas de `insert into erp.concepts`.
- La prueba de conceptos (fase 32) cuenta 54 términos.
### Corregido
- Practicar: el aviso «No cuadra» va debajo del total y ya no se sale de la línea.

## [0.39.0] - 2026-10-19
### Añadido
- **Casillas de los modelos** (migración `0051_tax_forms.sql`, prueba `test_fase46_tax_forms.sql`):
  - 303 y 420 trimestrales y resúmenes anuales 390 y 425, desde el libro registro de facturas;
  - rectificativas en «modificación de bases» y «rectificación de deducciones»;
  - bienes de inversión desde 3.005,06 € (art. 108 LIVA; art. 40.Nueve.6.º Ley 20/1991);
  - compensación de periodos anteriores y volumen de operaciones.
- **Modelos 347 y 349** (migración `0052_forms_347_349.sql`, prueba `test_fase47_forms_347_349.sql`):
  - 347: terceros de más de 3.005,06 € por trimestres, claves A y B, sin operaciones intracomunitarias, exportaciones
    ni facturas con retención;
  - 349: claves E, S, A e I por NIF-IVA, rectificaciones de periodos anteriores y aviso de presentación mensual.
- **Base documental e integración** (migración `0053_forms_integration.sql`, prueba `test_fase48_forms_integration.sql`):
  - `erp.sources`: fuentes oficiales con su enlace, el artículo y la fecha de comprobación (copia de `src/sources.js`);
  - comprobaciones «modelos trimestrales frente a las liquidaciones», «terceros del 347 sin NIF» y «fuentes sin revisar
    en más de un año»;
  - las comprobaciones citan sus fuentes;
  - términos «Modelo tributario (casillas)» y «Modelo 347» en el glosario.
- **Web:**
  - pantalla **Modelos** (303/420, 390/425, 347, 349) con Excel e Imprimir;
  - botón **📘 Fuentes** en cada modelo y en Comprobaciones;
  - 134 tests en total.
### Cambiado
- El test del glosario y el nuevo de las fuentes admiten finales de línea de Windows (CRLF).
- La prueba de operaciones al azar (fase 34) comprueba que el resumen anual es la suma de los trimestres.

## [0.38.0] - 2026-10-18
### Añadido
- **Nóminas** (migración `0049_payroll.sql`, prueba `test_fase44_payroll.sql`):
  - tipos de cotización por año, los de 2026 según la Orden PJC/297/2026, con la base máxima y la cotización adicional de
    solidaridad;
  - ficha del empleado (ficticio, sin datos personales): contrato, salario, pagas extra prorrateadas o no, % de IRPF y
    % de AT / EP;
  - cálculo del recibo (`erp.payslip_calc`): base de cotización con la prorrata de las pagas (art. 147 LGSS), cuotas de la
    empresa y del trabajador, IRPF y líquido;
  - asiento de la nómina del mes: 640 / 642 contra 476, 4751 y 465, con la paga extra devengada cada mes y pagada en su
    mes;
  - pago del líquido (465 / 57x) y de los seguros sociales (476 / 57x), y deshacer.
- **Integración** (migración `0050_payroll_integration.sql`, prueba `test_fase45_payroll_integration.sql`):
  - comprobación «Nóminas frente a la contabilidad (465 / 476)»;
  - el modelo 111 incluye las nóminas en las casillas 01 a 03;
  - términos «Nómina» y «Seguridad Social a cargo de la empresa» en el glosario.
- **Web:**
  - pantalla **Nóminas**: nómina del mes con su vista previa, nóminas contabilizadas con sus pagos, recibos de salarios y
    ficha del empleado;
  - en Retenciones IRPF, la fila de nóminas del modelo 111;
  - 126 tests en total.
### Cambiado
- La 465 y la 476 pasan a ser cuentas controladas (por Nóminas).
- La comprobación de retenciones (4751) suma el IRPF de las nóminas.
- La prueba de operaciones al azar (fase 34) añade doce meses de nóminas con sus pagos.

## [0.37.0] - 2026-10-18
### Añadido
- **Provisiones** (migración `0045_provisions.sql`, prueba `test_fase40_provisions.sql`):
  - de impuestos (141 / 5292), responsabilidades (142 / 5293) y operaciones comerciales (4999);
  - dotación, revisión (más gasto o exceso a 795x; las comerciales revierten la anterior y dotan la nueva),
    reclasificación a corto plazo, aplicación al pagar y deshacer;
  - la 633 / 638 en la plantilla del PGC.
- **Deterioro del inmovilizado** (migración `0046_asset_impairment.sql`, prueba `test_fase41_asset_impairment.sql`):
  - deterioro (69x / 29x) y reversión con su límite (29x / 79x);
  - amortización recalculada por tramos en la vida útil que queda;
  - la baja cancela la 29x.
  - La **rectificativa de una compra de inmovilizado** ajusta el coste de la ficha (hallazgo de la v0.35.0).
- **Existencias por inventario y asistente de cierre** (migración `0047_inventory_closing.sql`, prueba
  `test_fase42_inventory_closing.sql`):
  - regularización 61x / 71x con el recuento del cierre;
  - deterioro 693 / 39x y reversión 793;
  - `erp.closing_checklist` con los diez pasos del cierre.
- **Integración** (migración `0048_closing_integration.sql`, prueba `test_fase43_closing_integration.sql`):
  - comprobaciones «provisiones frente a la contabilidad», «provisiones sin revisar en el cierre» y «existencias frente a
    los inventarios»;
  - avisos del cierre;
  - términos «Provisión», «Deterioro del inmovilizado» y «Variación de existencias» en el glosario.
- **Web:**
  - Ajustes de cierre con provisiones e inventario;
  - deterioro y sucesos en la ficha del activo;
  - asistente en Cierre del ejercicio.
  - 118 tests en total.
### Cambiado
- La 141, 142, 5292, 5293, 499, 290-292, 30-36 y 39 pasan a ser cuentas controladas.
- La prueba de operaciones al azar (fase 34) añade provisiones, deterioro de activos, rectificativas de compras de
  activos e inventario.

## [0.36.0] - 2026-10-18
### Añadido
- **Periodificaciones** (migración `0043_year_end_adjustments.sql`, prueba `test_fase38_year_end_adjustments.sql`):
  - gasto o ingreso anticipado (480 / 485) y devengado sin factura (4009 / 4309), contra la propia cuenta de gasto o
    ingreso;
  - importe directo o calculado por meses;
  - reversión con un asiento nuevo en el ejercicio siguiente, una a una o todas a la vez.
- **Deterioro de clientes** (misma migración):
  - individual sobre lo pendiente y global por tramos de antigüedad (694 / 490);
  - reversión (490 / 794) e insolvencia firme (650 / 430, aplicando el deterioro), que cierra la partida abierta;
  - avisos fiscales de los arts. 13.1 y 104 LIS.
- **Integración** (migración `0044_adjustments_integration.sql`, prueba `test_fase39_adjustments_integration.sql`):
  - comprobaciones «periodificaciones y deterioros frente a la contabilidad», «periodificaciones del año anterior sin
    revertir» y «deterioros de facturas ya cobradas»;
  - aviso en el cierre del ejercicio;
  - términos «Periodificación» y «Deterioro de clientes» en el glosario.
- Pantalla **Ajustes de cierre** (menú Auditor › Contabilidad, y enlace desde Cierre del ejercicio). `src/adjustments.js`
  con sus tests (112 en total).
### Cambiado
- La 480, la 485, la 4009, la 4309 y la 490 pasan a ser cuentas controladas.
- La prueba de operaciones al azar (fase 34) hace los ajustes de cierre, los revierte, cobra e incluye insolvencias.
### Corregido
- En Comprobaciones y en el aviso de cuenta controlada faltaban los nombres del módulo Inmovilizado (v0.35.0).

## [0.35.0] - 2026-10-16
### Añadido
- **Inmovilizado** (migración `0041_fixed_assets.sql`, prueba `test_fase36_fixed_assets.sql`):
  - ficha del activo, dada de alta desde la factura recibida o sin factura;
  - amortización lineal por meses (el primer mes, por días) con cuadro de amortización y asiento 68x/28x hasta la fecha
    que se elija;
  - baja o venta con su factura emitida a la cuenta del activo, y resultado en 67x/77x; se puede deshacer;
  - tabla fiscal del art. 12.1.a LIS, con aviso si la amortización contable supera el máximo;
  - las cuentas 20x/21x/22x y 28x pasan a ser controladas por el módulo.
- **Integración** (migración `0042_assets_integration.sql`, prueba `test_fase37_assets_integration.sql`):
  - comprobaciones «inmovilizado frente a sus fichas» y «amortización pendiente»;
  - aviso en el cierre del ejercicio;
  - términos «Inmovilizado» y «Valor neto contable» en el glosario.
- Pantalla **Inmovilizado** (menú Auditor › Contabilidad y acceso desde el Inicio). `src/assets.js` con sus tests
  (104 en total).
### Cambiado
- Las facturas emitidas admiten líneas a la cuenta del activo (20x/21x/22x) para vender inmovilizado.
- La prueba de operaciones al azar (fase 34) compra, amortiza y vende activos.
### Corregido
- La **prorrata** ya no computa las ventas de bienes de inversión (art. 104.Tres.2.º LIVA).
- `scripts/volcar-funciones.sh` reconoce también las redefiniciones en mayúsculas (`CREATE OR REPLACE FUNCTION`).

## [0.34.0] - 2026-10-16
### Añadido
- **Invariantes contables** (`erp.integrity_checks`, migración `0040_integrity_checks.sql`): asientos y sumas y
  saldos que cuadran, Activo = PN + Pasivo, 129 = resultado de la PyG, apertura = cierre, asiento + contraasiento = 0,
  tercero de la factura = total − retención, 472/477 = libro registro, y variación de la 57 = EFE directo = indirecto.
- **Prueba con operaciones al azar** (`test_fase34_invariants.sql`): dos empresas (IVA e IGIC), unas 300 operaciones de
  todos los tipos, liquidaciones sin diferencias, cierre y año siguiente; los invariantes se exigen cada 25 operaciones.
- **Supuestos de referencia** (`test_fase35_reference_cases.sql`): cinco casos con la solución calculada a mano desde la
  norma y el artículo de cada cifra (IRPF y 111/115, IGIC y 420, AIB e ISP, recargo de equivalencia, prorrata con
  redondeo al entero superior). El ERP coincide al céntimo en balance, PyG y modelos.
- `erp.integrity_checks` en el volcado de funciones (146).

## [0.33.1] - 2026-10-15
### Corregido
Fallos encontrados por una revisión externa del proyecto, con pruebas de regresión (`test_fase33_review_fixes.sql`,
que falla sin el arreglo):
- La **liquidación de IVA / IGIC** incluye también las 472/477 que no están configuradas en Impuestos, en el impuesto
  del territorio. Antes, un apunte en una 47700001 sin configurar se saltaba el cuadre del 303/420. Migración
  `0039_review_fixes.sql`.
- Los **ADR 0006–0011** y la **guía de Git** pasan a UTF-8 (en GitHub se veían con «�») y recuperan las flechas «→»
  que se habían perdido.
### Añadido
- Comprobación del auditor **«cuota que no corresponde a base × tipo»**: un apunte manual en la 472/477 con base 100
  al 21 % y cuota 500 sale señalado (debería ser 21). En modo estricto, ese asiento ya no se podía contabilizar.
- **`database/funciones/`**: la versión vigente de cada una de las 145 funciones, con su índice y las migraciones
  donde se definió, para estudiarlas sin rastrear migraciones. Lo genera `scripts/volcar-funciones.sh`.
### Cambiado
- La ADR 0010 se matiza (con la 0016 y la 0021): el ERP no es el programa oficial de una empresa, pero sí se pueden
  **estudiar** diarios de estudio de terceros, en privado y nunca en el repositorio.

## [0.33.0] - 2026-10-15
### Añadido
- **Cuentas controladas** (como en los ERP de referencia, por ejemplo SAP y Business Central):
  - reglas por prefijo en la base de datos (400/410/430/440, 472/477, 4750, 4700);
  - **modo estricto o guiado** por empresa;
  - en estricto, un asiento manual sobre esas cuentas no se contabiliza;
  - migración `0036_controlled_accounts.sql` y prueba `test_fase30_controlled_accounts.sql`.
- **Comprobaciones del auditor** a una fecha: 472/477 frente al libro registro, 4751 frente al 111/115, terceros
  frente a sus facturas, saldos anómalos, impuesto del otro territorio y asientos manuales sobre cuentas controladas.
  Migración `0037_audit_checks.sql` y prueba `test_fase31_audit_checks.sql`.
- Pantalla **Comprobaciones** (menú Auditor) con el modo de control, cifras, casos enlazados y la pantalla donde se
  arregla.
- **Aviso en el formulario de asiento** antes de contabilizar sobre una cuenta controlada, y error traducido con
  enlace a su módulo.
- **Conceptos** en la base de datos (`erp.concepts`), con sus cuentas del PGC: migración `0038_concepts.sql` y prueba
  `test_fase32_concepts.sql`.
- Glosario: 4 términos nuevos (cuenta controlada, modo estricto o guiado, antigüedad de saldos, comprobación) y las
  cuentas del PGC de cada término; el buscador encuentra por cuenta.
- `src/controlled.js` con sus tests, y `tests/glossary.test.js`, que falla si el glosario y `erp.concepts` se separan
  (98 tests en total).
### Cambiado
- Las empresas nuevas se crean en modo estricto (se elige al darlas de alta); las existentes y las importadas siguen
  en guiado.
### Corregido
- Contraste del «✓ Cuadra» de los totales del asiento (WCAG AA).

## [0.32.0] - 2026-10-14
### Añadido
- **Cobros y pagos contra la factura:**
  - pagar o cobrar una o varias facturas, entera o en parte; el ERP hace el asiento;
  - vista previa del asiento, anulación con contraasiento, y vinculación de pagos hechos a mano sin asiento nuevo;
  - migración `0035_payments.sql` y prueba `test_fase29_payments.sql`.
- **Antigüedad de saldos** de proveedores y clientes a una fecha, por tramos, con el saldo contable para detectar
  movimientos sin vincular; con Excel e imprimir.
- **Días de pago** en la ficha del tercero y **vencimiento** de las facturas nuevas.
- **Estado de cada factura** (pagada, en parte o pendiente, vencida) en el libro registro, con enlace a pagar o cobrar.
- Término «Partida abierta» en el glosario; `src/payments.js` con sus tests (89 en total).
### Cambiado
- El nº de asiento de las facturas y de los pagos lleva a la ficha del asiento.
- El diario marca los asientos de pagos y cobros.
- El menú Básico tiene 9 entradas.

## [0.31.0] - 2026-10-13
### Añadido
- **Retenciones guiadas por reglas:**
  - ficha del tercero con **forma jurídica** (sale del NIF) y **retención por defecto**;
  - reglas de retención en la base de datos (`erp.withholding_rules`: 623 profesionales, 621 alquiler);
  - el ERP calcula en el Tutor la retención y lo que queda a pagar al tercero;
  - avisos de retención que falta o que no procede;
  - migración `0033_withholding_rules.sql` y prueba `test_fase27_withholding_rules.sql`.
- La **factura recibida** toma la retención de la ficha del tercero.
- **Panel «Uso de la web»** solo para el propietario: visitantes de la demo, registros, activos, empresas,
  importaciones y consultas a la IA, con barras por día. Migración `0034_web_usage.sql` y prueba
  `test_fase28_web_usage.sql`.
- `src/partnerTax.js` y `barPath` en `src/chart.js`, con sus tests (83 en total).
### Cambiado
- **Tutor de asientos:**
  - instrucciones con las reglas de retención y un ejemplo resuelto;
  - la IA indica el código de la retención;
  - los avisos informativos ya no provocan una segunda vuelta.
### Corregido
- La limpieza nocturna de invitados ya no hace perder la historia de visitas a la demo (`erp.guest_history`).
- Dos desplegables sin etiqueta en Terceros, y el territorio, que se salía de la tarjeta en el móvil.

## [0.30.0] - 2026-10-12
### Añadido
- **Inicio con indicadores** a la fecha de trabajo:
  - tesorería, resultado frente al año anterior, IVA/IGIC del trimestre, pendiente de cobro y de pago;
  - gráfico de tesorería a fin de mes, con "Ver como tabla";
  - se muestran según el tipo de empresa y el avance de la ruta guiada;
  - migración `0031_home_kpis.sql` (`erp.home_kpis`) y prueba `test_fase25_home_kpis.sql`.
- **Análisis horizontal** en el Balance y la PyG: variación en importe y en %, y el año anterior también al
  desplegar una partida.
- **Cascada del EFE** (de dónde viene y a dónde va el dinero) y **evolución de cada ratio** en todos los ejercicios.
- **Exportar a Excel** e **Imprimir / guardar en PDF** en el Balance, la PyG, el EFE, sumas y saldos, el mayor y el
  diario.
- Mayor y sumas y saldos en **tarjetas** en el móvil.
- `src/chart.js`, `src/compare.js` y `src/exportXlsx.js`, con sus tests (75 en total).
### Cambiado
- Fechas en formato dd/mm/aaaa en el diario y el mayor; cifras con `tabular-nums` en todas las tablas.
- En la ruta guiada completa, los pasos se pliegan bajo los indicadores.
### Corregido
- **Balance a mitad de ejercicio:** ahora se compara con el cierre del ejercicio anterior, no con la misma fecha del
  año anterior (migración `0032_comparative_statements.sql`, prueba `test_fase26_comparative.sql`).
- Contraste insuficiente en los pasos pendientes del recorrido del auditor.
- La tabla del Balance y la PyG con desplazamiento horizontal ahora se puede mover con el teclado.

## [0.29.1] - 2026-10-11
### Seguridad
- **Corregido:** un admin de su propia empresa podía marcarse como titular de los datos
  (`erp.company_users.data_owner`) y, con eso, usar la IA y publicar su empresa como demo con cualquier mención.
  Migración `0030_protect_data_owner.sql`: solo el propietario de la app pone esa marca. Regresión desde la v0.24.0
  (migración 0027), encontrada en una revisión de seguridad externa.
- Prueba `test_fase24_data_owner.sql`.
- `SECURITY.md`: cómo avisar de un fallo en privado.
- Dependabot (`.github/dependabot.yml`) para npm y GitHub Actions.
- `docs/seguridad-supabase.md`: lista de ajustes del panel de Supabase y consultas de revisión.
### Añadido
- Licencia **MIT** (`LICENSE`).

## [0.29.0] - 2026-10-11
### Añadido
- **Borrar la empresa entera** (zona de peligro): resumen de lo que se borra, confirmación escribiendo el nombre y
  progreso por tandas. Solo el admin; no se puede borrar una demo publicada.
- **Fecha de trabajo** de cada empresa (`src/workDate.js`): hoy, o la del último asiento si la empresa es histórica
  o importada. Es el año, el trimestre y la fecha por defecto de todas las pantallas, y se muestra en el Inicio.
- **Rastro contable:** ficha del asiento (`#/empresa/<id>/asiento/<año>/<nº>`) desde el libro mayor; cada cuenta de
  la ficha y del diario abre su libro mayor (`…/reports/mayor/<cuenta>/<año>`).
- Migración `0029_performance.sql`:
  - `erp.general_ledger(empresa, año, cuenta, hasta)`;
  - `erp.delete_company_step(empresa)`;
  - índices en las claves foráneas que no los tenían.
- Prueba `test_fase23_performance.sql`.
- Tests de la web: lectura por páginas, borrado por tandas, fecha de trabajo y rutas del rastro (62 en total).
- Error en lenguaje claro para *statement timeout*.
### Cambiado
- El libro mayor usa `erp.general_ledger` en lugar de la vista `v_general_ledger` (que se mantiene).
- El diario, el mayor, sumas y saldos y las listas de cuentas se leen por páginas (`src/paging.js`).
- "Descartar" en la importación borra la empresa por tandas.
### Corregido
- El libro mayor daba *statement timeout* con empresas de varios años.
- Las listas de más de 1.000 filas se cortaban sin aviso y los totales salían mal.
- Borrar una empresa grande tardaba minutos (claves foráneas sin índice).
- La fecha "de hoy" se calculaba en UTC.

## [0.28.0] - 2026-10-11
### Añadido
- **Cabeceras de seguridad** (`frontend/public/_headers`): Content-Security-Policy, X-Frame-Options,
  X-Content-Type-Options, Referrer-Policy, Permissions-Policy, Strict-Transport-Security y
  Cross-Origin-Opener-Policy.
- **CAPTCHA con Cloudflare Turnstile** en "Ver la demo", "Crear cuenta" e "Iniciar sesión"
  (`VITE_TURNSTILE_SITE_KEY`).
- **Limpieza automática de invitados:** migración `0028_guest_cleanup.sql` con `erp.cleanup_guests(días)` y tarea
  diaria de `pg_cron`. Prueba `test_fase22_guest_cleanup.sql`.
- **Tests de la web con Vitest** (47) en `frontend/tests/`, ejecutados en la CI (`npm test`).
- `frontend/.env.example` con las variables de entorno.
- Error en lenguaje claro para el CAPTCHA.
### Cambiado
- El enlace `?demo` ya no crea un invitado al cargar la página: abre la entrada con el botón de la demo destacado.
- `/api/ai` y `/api/tutor` responden solo con un código de error, sin el texto interno de PostgreSQL ni del modelo;
  el detalle queda en el registro de Cloudflare.
- `/api/ai` y `/api/tutor` validan que `company_id` sea un UUID (400) y limitan el tamaño de la petición (413).
- Simulador de Supabase de las pruebas: `auth.users.is_anonymous`.
### Seguridad
- Un robot ya no puede crear usuarios anónimos sin resolver el CAPTCHA, ni leer mensajes internos de la base de datos
  a través de la IA.

## [0.27.0] - 2026-10-10
### Añadido
- **Glosario en la app:**
  - 36 términos (español / inglés) con su equivalente en Business Central y SAP;
  - **ⓘ con globo** junto a la ruta de cada pantalla y en Debe/Haber;
  - página **Glosario** con buscador (`#/glosario`), enlazada desde la cabecera.
- **Iconos `lucide-react`** en la cabecera, la entrada, el Inicio, los errores, los estados vacíos y las plantillas.
- Variables de color `--exito`, `--alerta`, `--alerta-fondo`, `--error` y `--sobre-color`, con versión oscura.
- Foco visible común (`:focus-visible`) en botones, enlaces y campos.
- **Capturas** de la app en `docs/capturas/` y en el README.
### Cambiado
- `<html lang>` sigue al idioma elegido, y la página tiene título ("Mini ERP · Contabilidad española").
- Alta de empresa con etiquetas visibles.
- En modo oscuro, el texto sobre los botones y las etiquetas de color es oscuro, para tener contraste suficiente.
- Las plantillas de asientos llevan icono en lugar de emoji en su texto.
### Corregido
- Accesibilidad: 0 fallos con axe-core (WCAG 2 A/AA) en seis pantallas y en los dos modos. Antes había 20 en claro
  y 31 en oscuro: contraste, `lang`, título, selects sin nombre y enlace sin subrayar dentro de un texto.

## [0.26.0] - 2026-10-10
### Añadido
- **Errores en lenguaje claro:**
  - qué ha pasado, qué hacer y un botón **"Ir a…"** a la pantalla donde se arregla;
  - el mensaje original queda en "Detalle técnico";
  - 85 reglas (`src/errors.js`) para asientos, facturas, impuestos, ejercicios, permisos, IA, importación e inicio
    de sesión.
- **Pantalla de entrada:** propuesta de valor, **"Ver la demo sin registrarme"** destacado, pestañas Iniciar sesión /
  Crear cuenta, mostrar u ocultar la contraseña, requisito visible, aviso de confirmación por correo y pie con GitHub.
- **Plantillas de asientos "¿Qué ha pasado?":** he comprado mercaderías, he vendido, he cobrado a un cliente, he
  pagado a un proveedor y nómina.
- **Buscador de cuentas por número o nombre** (sin acentos, con ↑ ↓ Enter Escape).
- Explicaciones plegables **"¿Qué es el Debe y el Haber?"** y **"¿Guardar borrador o contabilizar?"**.
### Cambiado
- Todas las cajas de error usan `ErrorBox`.
- El acceso deja de ser un formulario dentro de `App.jsx` y pasa a ser el componente `Landing`.
- La contraseña nueva pide al menos 8 caracteres, igual que "Cambiar contraseña".
- La lista de cuentas del asiento ya no usa el `datalist` del navegador.

## [0.25.0] - 2026-10-10
### Añadido
- **Pantalla de Inicio** en cada empresa:
  - ruta guiada de 6 pasos para llevar un trimestre, que se marcan solos, con barra de progreso;
  - **Modo auditor** (recorrido por las cuentas) para las empresas importadas y las demos;
  - accesos rápidos y últimos movimientos.
- **Modo Básico / Auditor:** menú corto de 8 entradas o completo, con nombres sencillos y el término técnico debajo.
- **Rutas** `#/empresa/<id>/<pantalla>`: el botón atrás, recargar y compartir el enlace de una pantalla funcionan.
- **Aviso "Cargando…" global** mientras llegan datos de Supabase.
- **Estados vacíos con la siguiente acción** (Configurar impuestos, Hacer un asiento, Dar de alta un tercero, Abrir
  el plan de cuentas) y enlace **"Ver en el diario"** tras contabilizar.
- **Deshacer** al borrar una línea del asiento.
- **Integración continua** con GitHub Actions: pruebas SQL, lint, build y `npm audit` en cada PR; `main` protegida.
- `scripts/test-db.sh`: ejecuta todas las pruebas SQL, cada una en una base limpia.
### Cambiado
- El atajo "−" del asiento solo borra la línea desde el campo de cuenta vacío; en los importes se escribe como signo.
- Nombres del menú en lenguaje sencillo: "Clientes y proveedores", "Revisión de saldos", "Liquidar IVA/IGIC",
  "Cuenta de resultados".
- Las empresas de la lista son enlaces: se abren con el teclado o en otra pestaña.
- `package.json`: nombre `minierp-frontend`.
- Lint: las reglas nuevas de React 19 (`set-state-in-effect`) pasan a aviso hasta refactorizar la carga de datos.
### Corregido
- "Importar subcuentas (CSV)" mostraba como título el texto del importador del diario (clave i18n duplicada).
- Carácter invisible (BOM) escrito tal cual en `importers.js`.
- `tutor.js` reasignaba la variable del error en el `catch` (lint `no-ex-assign`).

## [0.24.0] - 2026-10-10
### Añadido
- **Rol Miembro (titular de los datos):** quien cede su dataset entra solo en su empresa, trabaja en ella como
  contable, usa el Analista y el Tutor de IA con una cuota diaria y decide si la publica como demo, con su mención.
- **Datos maestros › Accesos** (solo el propietario): dar y quitar acceso por email, ver roles y consumo de IA, y
  leer las **opiniones sobre la IA**.
- **Opiniones sobre la IA:** "¿Es correcta esta respuesta?" (correcta, a medias o incorrecta, con comentario) en
  el Tutor y el Analista.
- **Cambiar contraseña** desde la web.
- Migración `0027`: `data_owner`, `data_credit`, `grant_company_access`, `revoke_company_access`,
  `company_access`, `set_company_demo`, `ai_allowed`, `ai_status`, `ai_consume`, `ai_usage`, `ai_feedback` y
  `app_profiles.ai_daily_limit`.
- Prueba `test_fase21_members.sql`.
### Cambiado
- La IA ya no es exclusiva del propietario: también la usa el titular de los datos en su empresa, con cuota diaria.
- Una empresa demo la puede publicar su titular de los datos, no solo el propietario.

## [0.23.0] - 2026-10-09
### Añadido
- **Tutor de asientos con IA** (Contabilidad › Asiento):
  - describes una operación y la IA propone el asiento según el PGC, con la NRV aplicable, los supuestos, el porqué
    de cada línea y una pregunta de repaso;
  - el ERP la comprueba (subcuentas, impuesto vigente calculado por el ERP, cuadre y reglas de criterio) y la carga
    en el formulario sin contabilizar.
- Migración `0025`: `valuation_rules` (las 23 NRV), `entry_tutor_context`, `validate_proposed_entry` y
  `next_subaccount_no`.
- Migración `0026`: reglas de criterio contable y cuentas 2800–2806 y 2811–2819 del PGC.
- Pages Function `functions/api/tutor.js`: modelo `gpt-oss-120b` con Mistral Small de respaldo y segunda vuelta
  con los avisos del ERP.
- Prueba `test_fase20_entry_tutor.sql`.
### Cambiado
- El PGC de la plantilla pasa de 362 a 378 cuentas.
- `/api/ai` y `/api/tutor` avisan de forma clara cuando falta ejecutar una migración en Supabase.

## [0.22.0] - 2026-10-08
### Añadido
- **Analista IA** con un modelo open source de Cloudflare Workers AI (gratuito y sin clave de API):
  - comenta como un auditor los estados financieros, el EFE y los ratios del ejercicio, con resumen, puntos
    fuertes, alertas, preguntas del auditor y una idea para aprender;
  - botón en Informes › Ratios y en Flujos de efectivo;
  - solo para el propietario de la aplicación.
- Migración `0024`: `can_use_ai()` y `ai_context()`. La IA solo recibe cifras agregadas: nunca nombres,
  terceros ni conceptos.
- Pages Function `functions/api/ai.js` (POST para el análisis, GET para comprobar la configuración).
- Prueba `test_fase19_ai_context.sql`.
### Corregido
- La **calidad del resultado** (con pérdidas) y el **ROE** (con patrimonio neto negativo) ya no muestran un
  valor positivo engañoso: quedan sin calcular.

## [0.21.0] - 2026-10-08
### Añadido
- **Ratios financieros** (migración `0023`): 21 ratios de liquidez, solvencia y endeudamiento, rentabilidad,
  actividad (periodos medios de cobro, pago y existencias) y flujos de caja. Cada uno trae su fórmula, su
  explicación, su zona de referencia, el año anterior y su numerador y denominador.
- Pantalla **Informes › Ratios** (es / en):
  - semáforo frente a la zona de referencia y evolución ↑↓;
  - detalle con la fórmula y los importes reales de la empresa.
- Prueba `test_fase18_ratios.sql`.

## [0.20.0] - 2026-10-08
### Añadido
- **Estado de flujos de efectivo** por el método indirecto (modelo normal del PGC) y el directo (NIC 7),
  con columna del ejercicio anterior y detalle por cuentas en cada línea (migración `0022`).
- **Cuadre del auditor**:
  - efectivo inicial + flujos = efectivo final;
  - directo = indirecto = variación del subgrupo 57;
  - comparación por actividades con la lista de asientos sin dinero que explican la diferencia.
- Pantalla **Informes › Flujos de efectivo** (es / en).
- Prueba `test_fase17_cash_flow.sql`.

## [0.19.0] - 2026-10-08
### Añadido
- Importar el diario de otro programa (diario en Excel, Dynamics 365 Business Central o plantilla del laboratorio) en una empresa nueva,
  con todos sus ejercicios, vista previa con controles de auditor e importación por lotes.
- 10 cuentas del PGC en la plantilla del plan de cuentas.
### Cambiado
- Sumas y saldos y saldos anómalos no incluyen el asiento de cierre.

## [0.18.0] - 2026-10-07
### Añadido
- Prorrata general del IVA / IGIC: porcentaje provisional por año, reparto de la cuota entre deducible y no deducible
  en las facturas recibidas, y regularización con la prorrata definitiva en el 4T.
- Impuestos › Prorrata: cálculo de la definitiva, asiento de regularización e historial.
### Cambiado
- El libro registro guarda lo deducido de cada tipo; la liquidación usa esa cifra e incluye la regularización de la prorrata.


## [0.17.0] - 2026-10-07
### Añadido
- Inversión del sujeto pasivo (IVA e IGIC) y adquisiciones intracomunitarias de bienes, con autorrepercusión 472/477.
- Recargo de equivalencia: clientes en recargo (venta con IVA + recargo) y régimen de la empresa minorista
  (compras no deducibles, ventas con IVA incluido).
- Régimen de IVA de la empresa en Impuestos y marca "cliente en recargo de equivalencia" en Terceros.
### Cambiado
- La liquidación 303/420 incluye el recargo repercutido y el ISP en devengado y deducible, y excluye lo no deducible.

## [0.16.0] - 2026-10-07
### Añadido
- Retención IRPF en facturas recibidas y emitidas (profesionales 15 % / 7 %, alquileres 19 %), con líquido a pagar o cobrar.
- Impuestos › Retenciones IRPF: borrador trimestral de los modelos 111 y 115 y retenciones soportadas.
- Operaciones sin cuota con su causa: exenta (E1), exportación (E2), entrega intracomunitaria (E5) y no sujeta (N2).
### Cambiado
- El motor de facturas valida cada causa de exención según el tipo de factura y el territorio del tercero.
- El borrador del 303/420 muestra las bases sin cuota con su causa en lugar de "0 %".

## [0.15.0] - 2026-10-06
### Añadido
- Cierre del ejercicio: comprobaciones, regularización, cierre, apertura del año siguiente y reapertura.
- Etiqueta "Cierre" en el libro diario para los asientos del cierre.
### Cambiado
- Balance y PyG no incluyen los asientos de regularización y cierre.

## [0.14.0] - 2026-10-06
### Añadido
- Balance de situación y Cuenta de Pérdidas y Ganancias (modelo PYMES del PGC) con ejercicio anterior,
  fecha de corte y detalle de cuentas por partida.
### Cambiado
- Los importes muestran siempre separador de miles.

## [0.13.1] - 2026-10-06
### Añadido
- Guía de Git del proyecto (`docs/guia-git.md`).
### Cambiado
- Selector de idioma con banderas.
- Cabeceras de área del menú diferenciadas de las opciones.
- README actualizado.
### Eliminado
- Carpeta `Codigo GIT` (sustituida por la guía en `docs`).

## [0.13.0] - 2026-10-06
### Añadido
- Acceso como invitado (sin registro) a las empresas demo, solo lectura.
- Enlace directo para compartir la demo.
### Corregido
- La lista de empresas no muestra separadores vacíos cuando falta el NIF.

## [0.12.0] - 2026-10-05
### Añadido
- Anulación de asientos con contraasiento, fecha y motivo.
- Libro diario con rango de fechas, búsqueda y totales del filtro.
- Etiquetas de origen del asiento (factura, liquidación) y de anulación.

## [0.11.0] - 2026-10-05
### Cambiado
- Menú de la empresa agrupado por áreas (barra lateral en ordenador, menú desplegable en móvil).
- La aplicación recuerda la última pantalla abierta de cada empresa.

## [0.10.0] - 2026-10-05
### Añadido
- Informes: sumas y saldos por nivel y fecha de corte, libro mayor con saldo acumulado y drill-down.
- Informe de saldos anómalos con explicación y cuenta de reclasificación.
- Bloqueo de saldo inverso por subcuenta (caja bloqueada por defecto).

## [0.9.0] - 2026-10-05
### Añadido
- Liquidación trimestral de IVA (modelo 303) e IGIC (modelo 420) con borrador por tipo.
- Compensación automática de cuotas de periodos anteriores y devolución en el 4T.
- Cuadre libro registro ↔ contabilidad antes de liquidar.
- Bloqueo del trimestre liquidado y deshacer la última liquidación.

## [0.8.0] - 2026-10-05
### Añadido
- Registro de facturas recibidas y emitidas, normales y rectificativas, con asiento automático.
- Regla del lado: devoluciones, rappels y descuentos por pronto pago reducen base y cuota.
- Vista previa del asiento antes de registrar.
- Libro registro de facturas emitidas y recibidas.
- Control de facturas duplicadas y numeración correlativa por serie.

## [0.7.0] - 2026-10-04
### Añadido
- Configuración de impuestos: subcuentas 472/477 por tipo de IVA/IGIC y 4750/4700 de liquidación.
- Asistente para configurar IGIC o IVA en un clic.
- El apunte en una cuenta de impuesto toma su tipo y aparece en el libro registro.
### Corregido
- Comprobación de permisos para usuarios que no son miembros de la empresa.

## [0.6.0] - 2026-10-03
### Añadido
- Terceros: clientes, proveedores, acreedores y deudores con su subcuenta (430/400/410/440).
- Validación de NIF/NIE/CIF españoles y control de duplicados.
- Saldo de cada tercero con su naturaleza (deudor/acreedor).


Las versiones 0.2.0 a 0.5.0 (primera web, asientos, empresas demo e importación de subcuentas) no tienen entrada
aquí: están en `docs/bitacora.md`.

## 2026-09-30 - Base de datos en inglés (ADR 0003, sin número de versión)
### Cambiado
- Base de datos renombrada al inglés al estilo Business Central / SAP: schema `erp`, tablas, columnas,
  funciones, vistas, estados y mensajes de error (ADR 0003).
### Añadido
- Nombres en inglés (`name_en`) para las 352 cuentas del PGC y descripciones de los tipos IVA / IGIC.
- Tabla `user_settings` para el idioma de la interfaz (es / en) por usuario.
- `docs/glosario.md` y script `database/reset/0000_drop_conta.sql`.

## [0.1.0] - 2026-09-29
### Añadido
- Schema `conta` en PostgreSQL/Supabase con 6 migraciones.
- Empresas multisector (retail, industria, e-commerce, servicios) y multiterritorio (Península / Canarias).
- Plan General Contable 2007, grupos 1 a 7 (352 cuentas), copiado automáticamente a cada empresa.
- Subcuentas con longitud fija y enlace automático a su cuenta PGC.
- Terceros y catálogo de tipos IVA / IGIC 2026 con fechas de vigencia.
- Asientos: borrador → contabilizado, validación Debe = Haber, numeración correlativa, periodos cerrables,
  anulación por contraasiento.
- Informes: libro diario, libro mayor, sumas y saldos por niveles, libro registro de IVA/IGIC.
- Multiusuario con roles (admin, contable, lectura) mediante Row Level Security.
- 31 pruebas automáticas y datos de ejemplo (2 empresas).
