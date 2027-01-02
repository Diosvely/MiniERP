# Qué hace MiniERP hoy (v0.93.0)

La lista completa de funciones, por áreas. Antes estaba en el README. Volver al [README](../README.md) · capturas en la
[galería](capturas/README.md) · cambios de cada versión en el [CHANGELOG](../CHANGELOG.md).

**Portada e Inicio tras entrar**
- **La versión de la app**, siempre a la vista en la cabecera de todas las pantallas, junto al selector de idioma (v0.74.0).
- **Portada** (v0.68.0, ADR 0078): título con degradado azul a turquesa, un panel inclinado hecho con código con 4
  indicadores y la evolución del año, la franja de 6 funciones, 4 gráficos de muestra en SVG y el pie con la licencia.
  Todo con **datos ficticios** marcados. El acceso (entrar y crear cuenta, con CAPTCHA) se abre en un **cuadro de
  diálogo** desde «Iniciar sesión» o «Comenzar ahora»; «Ver demo» entra como invitado. Tema claro y oscuro.
- **Inicio tras entrar** (v0.69.0, ADR 0080): un saludo y **acciones en tarjetas** (crear una empresa, empresa
  sintética, cargar un caso completo, importar un diario; el propietario ve además compartir la demo y el uso de la
  web). Cada acción abre su formulario en un panel solo al pulsarla. Debajo, tus empresas y las de demostración en
  fichas. Quien entra por primera vez ve «Crear una empresa» marcada con «Empieza aquí».
- **Casos completos en tarjetas** (v1.15.0): cada empresa con su foto, un texto corto con «Leer más» y los botones
  «Cargar completo» y «Cargar hasta el cierre».

**Primeros pasos y navegación**
- **Pantalla de Inicio** en cada empresa:
  - **ruta guiada** "Tu primer trimestre, paso a paso" (impuestos → tercero → factura → diario → liquidación →
    balance). Los pasos se marcan solos al hacerlos.
  - en las empresas importadas y las demos, un **recorrido de auditor** por las cuentas.
  - **indicadores** a la fecha de trabajo: tesorería, resultado (frente al año anterior), IVA/IGIC del trimestre,
    pendiente de cobro y de pago, y la **tesorería a fin de mes** en un gráfico. Cada cifra lleva a su informe. Salen
    arriba en las empresas importadas y demos; en una empresa propia, cuando ya tiene lo básico (y la ruta se pliega
    al completarla).
- **Barra lateral (v0.70.0, ADR 0081):** las áreas (Contabilidad, Facturación, Tesorería, Impuestos, Gestión
  empresarial, Informes; abajo Aprender y Configuración) en una lista a la izquierda, con solo la abierta desplegada.
  Se pliega a iconos. Arriba, la empresa, **«Ir a una pantalla…» (Ctrl K)** y **«+ Nuevo»**. En el móvil, barra abajo
  (Inicio · Diario · + · Informes · Menú) y el menú en un cajón.
- **Modo Básico / Auditor:** en Básico se ven todas las áreas; las pantallas del modo Auditor salen atenuadas, con su
  etiqueta, y al pulsarlas se cambia de modo (ADR 0072).
- **Pantalla ancha en el PC (v0.71.0, ADR 0082):** todo el ancho de la ventana. Dos tarjetas pequeñas de altura
  parecida van lado a lado; un formulario junto a una lista larga va en un **panel estrecho que se queda fijo** al bajar
  (Cobros y pagos, Facturas, Terceros…); los Ratios, a todo el ancho con 2 por fila (4 en un monitor ancho). El Inicio
  de la empresa: indicadores en una fila, ruta y accesos rápidos a la izquierda y últimos movimientos a la derecha. En el
  móvil, una columna.
- **Cada pantalla tiene su enlace** (`#/empresa/<id>/balance`): se puede recargar, volver atrás y compartir.
- **Fecha de trabajo de cada empresa** (la *Work Date* de BC): hoy si la empresa está al día, o la de su último
  asiento si es histórica o importada. De ella salen el año de los informes, el trimestre de las liquidaciones, el
  "Desde" del diario y la fecha de los asientos y facturas nuevos.
- Estados vacíos con la **siguiente acción** ("Configurar impuestos", "Hacer un asiento") y aviso de carga.
- **Confirmación de lo que se crea** (v0.59.1): al crear una empresa, un cuadro de diálogo dice si se hizo y qué se
  creó, o el error en lenguaje claro. Toda caja de error se desplaza sola a la vista.
- **Errores en lenguaje claro:** cuando la base de datos rechaza algo, se explica qué ha pasado, qué hacer y se ofrece
  un botón para ir a la pantalla donde se arregla ("El asiento no cuadra: falta 210,00; pulsa =").
- **Pantalla de entrada** con la demo destacada, y acceso y registro accesibles.
- **Glosario dentro de la app:** un ⓘ junto a cada pantalla y a los términos clave explica el concepto, con su nombre
  en Business Central y SAP. Hay también una página de glosario con buscador.
  Cada término enseña la norma en la que se apoya, con su artículo y su enlace oficial, o dice que no tiene (v1.21.0, ADR 0131).
- **Accesible:** sin fallos con axe-core (WCAG 2 A/AA) en modo claro y oscuro, todo se usa con el teclado, el idioma
  de la página sigue al elegido y los colores tienen contraste suficiente.

**Contabilidad**
- **Plan General de Contabilidad 2007** (grupos 1 a 9) con nombre oficial y traducción al inglés, copiado automáticamente a
  cada empresa. **Subcuentas** validadas e **importación desde CSV** con vista previa.
- **Empresas** por sector y territorio fiscal: **Península → IVA** o **Canarias → IGIC**. Ejercicios con 12
  periodos. **Contabilidad mes a mes** (opcional, desde la fecha de inicio): solo se contabiliza en el mes abierto,
  «Cerrar mes» avisa de lo que falta (borradores, nómina, liquidación) y diciembre se cierra con el ejercicio.
- **Pantalla «Asientos»**: una fila por asiento con su origen y su estado (contabilizado, en edición o con error, y
  por qué), filtros Mes actual · Desde / hasta · Todos, borradores a medias y contabilizar varios a la vez.
- **Fecha rápida**: el día solo (`2`), día y mes (`1503`), `h` para hoy.
- **Asientos** en una línea por apunte (Cuenta | Debe | Haber) con cuadre en vivo y manejo con teclado:
  Enter avanza y crea la línea nueva, lo que falta para cuadrar sale en gris (Enter o "=" lo ponen), Ctrl + Supr
  borra la línea (con deshacer), atajo del punto `572.1 = 57200001`, y numeración correlativa sin huecos.
- **Plantillas "¿Qué ha pasado?"** (compra, venta, cobro, pago, nómina) que rellenan las subcuentas, y **buscador de
  cuentas por nombre** ("caja", "bancos").
- **Inmutabilidad:** un asiento contabilizado no se edita ni se borra; se **anula con contraasiento** (con fecha y
  motivo), como *Reverse Transaction* de BC o la FB08 de SAP.
- **Cierre del ejercicio:** regularización a la 129, cierre, apertura y reapertura, con confirmación en dos pasos. Avisa
  si la financiación del cierre sigue pendiente (intereses, reclasificación a corto o cuotas vencidas; v0.88.0).

**Terceros, IVA/IGIC y facturas** (modelo gestoría)
- **Terceros** (clientes 430, proveedores 400, acreedores 410, deudores 440) con su propia subcuenta y
  **validación de NIF y NIE**.
- **Configuración de impuestos** por tipo (472 soportado / 477 repercutido), con asistente para IVA o IGIC.
- **Registro de facturas** recibidas y emitidas, normales y **rectificativas**, con asiento automático, vista
  previa y libro registro. La **regla del lado** aplica a devoluciones (608/708), rappels (609/709) y pronto pago
  (606/706).
- **Fecha de la operación** en las emitidas (v1.21.3): la venta y su impuesto van al día de la entrega o del cobro del
  anticipo, y el número sigue la fecha de la factura. Avisa si la factura es tardía, si ese trimestre ya está liquidado o
  si la venta ya estaba en la 4309.
- **Anticipos** (v1.21.4): no se descuenta más de lo que queda, ni un cobro posterior a la operación. Si el anticipo no consta
  cobrado, avisa.
- **Anticipos del 100 %** (v1.21.10): la factura final puede sumar cero, en compras y en ventas.
- **Material del almacén** (v1.21.11): la línea de una compra dice qué material entra y cuánto. En un abono, si vuelve al proveedor o es
  una rebaja; lo que corresponde a material ya gastado baja el consumo.
- **Rectificativas** (v1.21.5): la de un anticipo solo toca lo que queda sin descontar, y la de una factura final puede devolver
  su anticipo. Avisa si supera lo que le queda a la factura.
- **Rectificativa recibida** (v1.21.6): pregunta la causa y el día en que llegó, dice en qué trimestre baja lo deducido y avisa si
  se registra en otro.
- **Dinero devuelto** (v1.21.5): después de una rectificativa, en Cobros y pagos se registra lo que devuelve un proveedor o lo
  que se devuelve a un cliente.
- **Casos especiales:**
  - retenciones IRPF (modelos 111 / 115) en el trimestre en que nacen: al pagar a una persona o la nómina, y con la factura si alquila una sociedad; con resumen anual por perceptor para el 190 y el 180 (v1.21.9);
  - operaciones exentas, exportaciones e intracomunitarias: las entregas de bienes a la UE piden el NIF-IVA, se declaran en su propia fecha y sus anticipos esperan a la entrega (v1.21.8);
  - **inversión del sujeto pasivo**;
  - **recargo de equivalencia**;
  - **prorrata general** con regularización anual: lo que no se deduce se reparte entre las cuentas de cada compra, y el 4T no se liquida sin la regularización al día (v1.21.7).
- **Liquidación trimestral** (modelos **303 IVA / 420 IGIC**):
  - compensación de cuotas durante cuatro años, y devolución en el 4T de todo el saldo a 31 de diciembre (v1.21.6);
  - cuadre *libro registro ↔ contabilidad*;
  - bloqueo del trimestre declarado.
- **Cobros y pagos contra la factura** (como la liquidación de BC o la compensación de partidas abiertas de SAP):
  se paga o se cobra una o varias facturas, entera o en parte, y el ERP hace el asiento. Los pagos hechos a mano se
  **vinculan** sin asiento nuevo. **Antigüedad de saldos** a una fecha, con el saldo contable al lado para detectar
  movimientos sin vincular. Días de pago del tercero, vencimiento y estado de cada factura.
- **Moneda extranjera** (v0.91.0): facturas, cobros y pagos en otra divisa con el tipo «1 € = x divisa» que escribe quien
  estudia. La factura pasa a euros al tipo del día (el IGIC o el IVA, sobre la base en euros); cada cobro o pago saca de
  libros su parte al tipo en libros y la diferencia va a la 768 o la 668. Al cierre, «Tipos de cambio al 31-12» pone al
  día los clientes y proveedores en divisa con vista previa; el anticipo, el inmovilizado y las existencias se quedan
  al tipo histórico. La ficha de la factura enseña su tipo inicial, su tipo en libros y cada diferencia. Una factura que
  descuenta un anticipo va por tramos, un anticipo vale lo que pasó por el banco, el abono va al tipo de su factura y el
  dinero que se devuelve en divisa se registra (v1.21.12).
- **Tesorería** (v0.62.0): la ficha de cada caja, banco o póliza (IBAN siempre inventado, límite, abierta o cerrada),
  su saldo y lo disponible, **traspasos** entre cuentas propias y **anticipos con su factura** (438 y 407, con su
  IVA/IGIC) que se descuentan en la factura final. Un pago anulado conserva su fecha y su motivo. **Previsión a 13
  semanas** (v0.62.1): lo que ya está en el ERP, en la semana en la que se cobrará o pagará, con la primera semana que
  no llega. **Conciliación bancaria** (v0.62.2) con extractos de práctica: emparejar, registrar comisiones e
  intereses, el estado de conciliación y cerrarla cuando cuadra. **Cartera de efectos** (v0.64.0): letras y pagarés a
  cobrar y a pagar desde las facturas pendientes, remesas al cobro de práctica, cobro con comisión, impagados (con la
  devolución repercutida o no) y su cobro. **Descuento y factoring** (v0.64.1): remesas al descuento con su liquidación
  (4311, 5208, intereses a la 6653), factoring con y sin recurso (432, 5209, 6657) y el riesgo vivo en la previsión.
  Una factura cedida que el factor devuelve vuelve al cliente (430), no a la 4315 (v0.88.0).
- **Cuentas controladas** con un interruptor por empresa: **estricto** como SAP o Business Central (un asiento
  manual sobre la 410, la 430 o la 472 no se contabiliza: se registra desde su pantalla) o **guiado** como los ERP
  españoles (avisa antes y lo lista después). **Comprobaciones del auditor** a una fecha: IVA/IGIC frente al libro
  registro, retenciones frente al 111/115, terceros frente a sus facturas, saldos anómalos e impuesto del otro
  territorio, con cada caso enlazado y la pantalla donde se arregla. También señala la cuota de IVA/IGIC que no
  corresponde a base × tipo.
- **Invariantes contables** (cada asiento cuadra, Activo = PN + Pasivo, la 129 recibe el resultado, la apertura es el
  cierre, el libro registro coincide con la 472/477, la tesorería coincide con el EFE…), comprobados con cientos de
  operaciones al azar y cinco supuestos de referencia calculados desde la norma.
- **Inmovilizado**: ficha de cada activo (desde la factura recibida), cuadro de amortización lineal, asiento
  68x/28x hasta la fecha que elijas, baja o venta con su factura y resultado en 671/771, y aviso si se supera el
  máximo fiscal de la tabla del Impuesto sobre Sociedades (art. 12.1.a LIS). Las rectificativas de compra ajustan la ficha.
  Cada bien guarda su línea de compra y de venta (v1.21.10): si una factura tiene varios, el abono pregunta cuál corrige y
  la venta conjunta se reparte. La venta y la baja van en el mismo ejercicio.
  Desde la v0.90.0, tres operaciones más con su explicación y su diálogo: **leasing** con tres preguntas (¿financiero u
  operativo?) y su tabla de cuotas al tipo del contrato o al implícito; **permuta** que enseña antes de confirmar el
  resultado comercial (671 / 771) y el no comercial (sin resultado, con tope), con sus dos facturas; y **compra de un
  negocio**, con el fondo de comercio (204) por diferencia, amortizado en 10 años y con deterioro que no se revierte.
- **Ajustes de cierre**: periodificaciones (480 / 485 / 4009 / 4309) con su reversión, deterioro de clientes
  (694 / 490 / 794 y 650), provisiones (141 / 142 / 529 / 499 y 795), deterioro del inmovilizado (69x / 29x / 79x, con la
  amortización recalculada), inventario del cierre (61x / 71x y 39x) y un **asistente de cierre** con los quince pasos en
  orden, con los avisos fiscales del Impuesto sobre Sociedades (arts. 13.1 y 104 LIS).
- **Corregir otro año** (Ajustes de cierre; v0.98.0, ADR 0109): un **error** de un año cerrado o un **cambio de criterio** va a
  reservas (113 o 121), neto de su impuesto, y no toca la PyG. El método del almacén (FIFO o precio medio) calcula solo la
  diferencia. Un **cambio de estimación** (vida útil o valor residual) solo cambia la amortización futura. Todo se puede deshacer.
- **Hechos posteriores** (v0.98.0): si ya existía el 31-12, ajusta las cuentas; si es nuevo, solo sale en la memoria. Hasta
  la formulación (tres meses, art. 253 LSC).
- **Partes vinculadas** (v0.98.0): la factura se registra a valor de mercado y la diferencia va a la 113. La memoria las lista y
  avisa al pasar de 250.000 € con la misma persona en el año. No hace el modelo 232.
- **Nóminas**: empleados ficticios, tipos de cotización del año (2026: Orden PJC/297/2026), recibo de salarios
  con la base de cotización y la prorrata de las pagas extra (art. 147 LGSS), asiento 640 / 642 contra 476 / 4751 / 465
  con las pagas devengadas cada mes, pago del líquido y de los seguros sociales, y el IRPF de las nóminas en el
  modelo 111 (casillas 01 a 03).
  Desde la v0.77.0 (ADR 0088): **convenio de práctica por año** (grupos con su grupo de cotización y salario base,
  antigüedad por trienios, pluses que cotizan o no, pagas extra y hora extra, y «copiar al año siguiente»); **cotización
  completa** (bases de contingencias comunes y profesionales, base mínima del grupo y tope, cada cuota redondeada por
  separado, MEI sobre comunes, horas extra aparte y desempleo de contrato temporal); **horas por centro de coste**, que
  reparten el coste de cada trabajador entre centros; **«La nómina, explicada»**, el recibo de salario línea a línea con
  una barra del coste al neto; y el **zoom en gastos de personal**: de la partida 6 de la PyG a las cuentas 640 / 642, el
  asiento, las nóminas, sus conceptos y las horas por centro, con el cuadre (diferencia 0) en cada nivel.
  Desde la v0.78.0 (ADR 0089): un **área propia, «Personal»**, en el menú lateral; el **IRPF calculado** con el
  procedimiento general (modelo 145 en la ficha, acumulados de partida, parámetros por año, límite del 43 %, tipo
  truncado y regularización), la pantalla **«IRPF del trabajador»** paso a paso y el **recibo** con la estructura
  oficial, el botón «Explicar» (bloques numerados y leyenda), una ayuda en cada línea e impresión A4 (recibo y recibo
  explicado).
  Desde la v0.79.0 (ADR 0090): **«Baja y finiquito»**: la causa del cese en tarjetas con su explicación (baja
  voluntaria, despido disciplinario, fin de contrato temporal, despido objetivo e improcedente), el cálculo paso a paso
  (días del último mes, pagas pendientes, vacaciones no disfrutadas, salario regulador, antigüedad, indemnización con
  su tope, cotización complementaria e IRPF con la exención), el asiento con la **641 Indemnizaciones**, el **recibo de
  saldo y finiquito** en A4 (normal y explicado) y el **comparador de causas**. El zoom de gastos de personal baja
  también a la 641.
- **Modelos tributarios**: las casillas oficiales del 303 / 420 y de los resúmenes anuales 390 / 425, el 347
  (operaciones con terceros, sumadas por NIF) y el 349 (operaciones intracomunitarias), desde el libro registro, cuadrados con las
  liquidaciones; cada modelo enseña sus **fuentes oficiales** (📘: instrucciones de la AEAT y la ATC y leyes del BOE).
- **Impuesto sobre Sociedades**: del resultado contable a la base imponible y la cuota (modelo 200), con el régimen
  sugerido por la cifra de negocios, los ajustes propuestos con su artículo de la LIS, las bases negativas (art. 26) y el
  crédito fiscal opcional (4745); asiento corriente (6300 / 473 / 4752) y diferido (4740 / 6301), antes de la
  regularización: en modo estricto, sin él no se cierra.
- **Operaciones societarias** (SA / SL): constitución y ampliación de capital (con prima o con cargo a reservas),
  dividendos pasivos, reparto del resultado con la reserva legal y la comprobación del art. 273 LSC, dividendo a cuenta
  con el límite del art. 277, pago con la retención del 19 % (modelo 123) y pérdidas (compensación con reservas o
  reducción de capital); los gastos de constitución, contra reservas y deducibles en el impuesto.
- **Financiación**: préstamos a coste amortizado con el tipo de interés efectivo (las comisiones, dentro de los
  intereses: NRV 9.ª) y arrendamiento financiero (NRV 8.ª) con la ficha del activo en Inmovilizado y cada cuota como
  factura de la entidad con su IVA / IGIC (el que no se deduce es gasto, 631); deuda a corto y a largo, intereses devengados y reclasificación al cierre.
  El cierre mira lo que se debía ese día, aunque después se haya pagado, y va antes de la primera cuota del año siguiente (v1.21.12).
- **Inversiones financieras** (v0.89.0, plan PYMES, NRV 8.ª): tres cajas elegidas al comprar y sin cambio posterior.
  Mantenidos para negociar a valor razonable (763 / 663; la comisión de compra a la 669); coste amortizado con el tipo
  de interés efectivo y su tabla (el cupón devengado a la 546); coste menos deterioro (696 / 296). Dividendos con
  retención (el de beneficios anteriores a la compra reduce la inversión), cierre (paso 11 del asistente) y venta
  (766 / 666).
- **Subvenciones** (NRV 18.ª): de capital, vinculadas a su activo e imputadas con su amortización (840 / 746) netas
  del impuesto futuro (8301 / 479), y a la explotación (740); reintegrables como deuda (522 / 172); los grupos 8 y 9 se
  regularizan contra la 130 al cierre, y la baja del activo imputa lo pendiente.
- **Estado de cambios en el patrimonio neto**: parte A (ingresos y gastos reconocidos) y parte B (por columnas),
  comprobado contra el balance, para todas las empresas.
- **Empresas sintéticas con semilla** (v0.59.0): con un número, un perfil (servicios, comercio, taller o incidencias)
  y los meses, el ERP genera una contabilidad ficticia completa, y cualquiera obtiene **exactamente la misma**
  (con su huella). Sirve para practicar y para **informar de un error sin compartir datos reales**: «Copiar datos para
  informar de un error» copia la semilla, la huella y la pantalla. Se genera por tandas, con su progreso (v0.59.1). Guía y semillas de la comunidad en
  [`docs/casos-sinteticos.md`](casos-sinteticos.md).
- **Costes por procesos** (v0.72.0, ADR 0083), área «Costes» de la barra lateral: costes por procesos secuenciales
  con traspaso, con el caso **«Salsas Laurisilva, S. L. (ficticia)»** (tres mojos, de enero a marzo de 2026). Cuatro pantallas (la cuarta, la ficha de costo, en la capa 3):
  - **Centros y productos:** los centros en el orden del flujo (recepción, molienda, envasado, etiquetado, terminado,
    mermas y administración), con la unidad que sale de cada uno (kg → frascos → cajas) y su base de reparto;
  - **Parte del mes:** los costes de cada centro con su cuenta del grupo 6, los flujos (entra, sale, merma), las ventas y
    el **cuadre con la financiera** (verde si todo el grupo 6 del mes es coste de producción o no incorporable).
    «Cerrar el mes» valora el almacén a precio medio ponderado y contabiliza 350 / 712; «Reabrir» lo anula;
  - **Escandallo del mes:** por producto, el coste acumulado fase a fase en un gráfico que crece de centro en centro,
    la tabla, el coste por caja y por frasco, la merma normal y lo no incorporable.
  La 35 y la 712 son cuentas controladas (inventario del cierre y costes).
  **Capa 2** (v0.73.0, ADR 0084), con **febrero** en el caso: merma normal por centro y **merma anormal** a la PyG (en
  rojo en el parte y en el escandallo), **producción en curso por unidades equivalentes** (cantidad, avance y valor),
  el almacén a **precio medio ponderado con la existencia inicial** del mes anterior, el gráfico **«Dónde ha ido el
  coste del mes»** y, al cerrar, 350 / 712 y **330 / 710**. Los meses se cierran en orden. La 33 y la 710 también son
  cuentas controladas.
  **Capa 3** (v0.74.0, ADR 0085), con **marzo** en el caso: pantalla **«Ficha de costo»** (el estándar por caja de cada
  producto, fijado una vez al año: norma × precio estándar y la conversión a la tasa estándar de cada centro, calculada
  a su capacidad normal); en el escandallo, la pestaña **«Desviaciones»** (precio y cantidad de los materiales y
  presupuesto de la conversión, en un gráfico de barras y en tablas por centro y por producto); y la **subactividad**
  (norma 4.ª.2.b: los costes fijos de la capacidad sin usar) fuera del coste, a la PyG, también en «Dónde ha ido el
  coste del mes».
  **Capa 4** (v0.75.0, ADR 0086): pantalla **«Margen y punto muerto»** (el margen de contribución de cada producto con
  el desglose de su coste variable estándar, el punto muerto en cajas y en euros con su gráfico y el margen de
  seguridad, un **simulador «¿y si…?»** que no guarda nada y la **cuenta de resultados de gestión** con su conciliación
  con la PyG contable) y la tabla **«Fijo o variable, por cuenta»** en «Centros y productos», con una regla por defecto
  que se cambia cuenta a cuenta.
  **Capa 5** (v0.76.0, ADR 0087): pantalla **«Presupuesto»** (rejilla de 12 meses con las cajas y el precio previsto de
  cada producto y los fijos de cada cuenta, «copiar a todos los meses», aprobar o volver a borrador, y la PyG
  presupuestada de cada mes y del año) y pantalla **«Presupuesto frente a real»** (la cuenta de gestión del mes frente
  a la presupuestada, la diferencia repartida en precio, volumen, mezcla, costes y fijos con diferencia 0, una cascada
  en SVG a mano y el acumulado del año con los meses cerrados).
  **Capa 6** (v0.80.0, ADR 0091), con **abril** en el caso: en los meses con nómina, la **mano de obra sale de la
  nómina** repartida por las horas de cada centro (sin la indemnización ni las vacaciones de un finiquito, que van a lo
  no incorporable); la **Ficha de costo** lleva las horas y el €/h estándar de cada centro; y el escandallo, la pestaña
  **«Mano de obra»**: la desviación partida en **tarifa** (el precio de la hora) y **eficiencia** (las horas), con la
  subactividad de la mano de obra restada una vez, un gráfico de dos barras por centro, el aviso de que las horas de la
  nómina son las pagadas y el puente con la desviación de conversión.
  **Capa 7** (v0.81.0, ADR 0092), con **mayo** en el caso: pantalla **«Almacén»** (grupo propio en Costes) con
  inventario permanente: el **kárdex** de cada material (cada entrada y salida con su precio y el saldo después, y un
  gráfico pequeño del saldo del mes), **vales** a un centro de coste y **devoluciones** al coste con el que salieron,
  el **recuento** (lo contado sustituye a lo teórico; la diferencia es gasto del periodo), el **cierre de almacén del
  mes** (asiento 31 / 611 con el cuadre «compras − variación = vales + diferencias» a la vista) y **«Comparar
  métodos»** (precio medio ponderado frente a FIFO, sin guardar nada). Las compras entran desde la factura recibida
  (material y cantidad en la línea). Con el almacén activo, el material de cada centro en los costes sale de los vales.
  **Capa 8** (v0.82.0, ADR 0093): **costes por pedidos**, con un caso nuevo, **«Imprenta Tabaiba Azul, S. L.
  (ficticia)»** (mayo de 2026, con pasos guiados). Pantalla **«Pedidos»** (grupo propio en Costes): la **lista de
  pedidos** con estado, coste y margen; la **hoja de costes** de cada pedido (material de sus vales, horas × coste de la
  hora, horas de máquina × tasa predeterminada; imprimible y con el botón «Explicar»), donde se apuntan sus horas y se
  termina o entrega; el **cierre de indirectos** del mes (reales frente a aplicados, subactividad a gasto, resto al
  coste de ventas si es como mucho el 5 % de lo aplicado o repartido entre los pedidos si es mayor, una cascada en SVG,
  la cuenta de gestión frente a la PyG contable y el asiento 330 / 710 de la producción en curso); la **tasa del año**
  (fija + variable, que no cambia con horas cargadas) y **«¿Procesos o pedidos?»**. En «Almacén», el vale puede ir a un
  pedido. El ingreso por grado de avance (NRV 14.ª) no está en esta versión.
  **Capa 9** (v0.83.0, ADR 0094): **costes ABC** (por actividades), solo análisis y sin asientos. Pantalla **«Costes
  ABC»** junto a «Pedidos»: los gastos generales del mes repartidos entre actividades (preparar planchas, imprimir,
  acabado, gestionar el pedido), cada una con su inductor y su cantidad normal; el coste por inductor; lo que usa cada
  pedido; lo asignado y la **capacidad no usada** por actividad (a gasto); la comparación con la tasa por hora de
  máquina en **barras emparejadas** (quién estaba subcosteado o sobrecosteado y su margen con los dos métodos) y la
  conciliación de los dos métodos. El reparto se cambia a mano y avisa si no suma los gastos generales reales.
  **Capa 10** (v0.84.0, ADR 0095): **decisiones a corto plazo**, solo análisis y sin asientos. Pantalla
  **«Decisiones»** (Costes › Presupuesto y control) con cinco simuladores: **pedido especial** y **precio mínimo** (la
  imprenta), **recurso escaso**, **cerrar una línea** y **hacer o comprar** (las salsas). Cada uno separa el coste
  diferencial, el de oportunidad y lo que no cuenta (hundido o fijo que no se evita, con su motivo), dibuja una barra de
  ganar o perder y termina con una recomendación en una frase. Los datos se cambian en pantalla y «volver al caso» trae
  los del caso. En las salsas, el aviso de la cadena alimentaria (no se simula vender por debajo del coste).
  **Capa 11** (v0.85.0, ADR 0096): **presupuesto maestro**, en pestañas de la pantalla «Presupuesto». **«Flexible»**:
  el presupuesto con las cajas reales y el puente estático → flexible → real (volumen y mezcla; costes, precio y fijos),
  que cuadra con «Presupuesto frente a real». **«Tesorería»**: cobros y pagos de cada mes desde el presupuesto aprobado,
  con la tesorería final, los meses de impuestos marcados y un gráfico de barras con la línea de la tesorería; si sale
  negativa, se enseña como necesidad de financiación. La tesorería de partida y las reglas de cobro y pago (plazos,
  IGIC, % de la nómina) se cambian en pantalla. **«Circulante previsto»**: lo que deberán los clientes y lo que se deberá
  a proveedores, acreedores, Hacienda y Seguridad Social a una fecha, y la tesorería.
  **Capa 12** (v0.86.0, ADR 0097): **previsión de gestión del cierre de mes**, sin asientos. Pantalla **«Previsión»**
  (Costes › Presupuesto y control): se elige la fecha de corte («hoy») y se ve cómo cerrará el mes, con cada importe
  de uno de tres tipos, en color y con su nombre: **real** (ventas facturadas y fijos devengados por días, aunque no haya
  factura), **comprometido** (pedidos confirmados, la nómina del mes calculada en borrador, amortización, contratos
  fijos y finiquitos) y **estimado** (el ritmo de ventas del mes, en cajas enteras). Tabla frente al presupuesto, barra
  apilada del resultado previsto, la explicación de por qué se separa del presupuesto (margen, fijos y finiquitos),
  las cajas de cada producto y el **zoom** de cada importe a su origen (facturas, pedidos, ritmo, nómina en borrador,
  cuadro de amortización, contratos). **«Guardar foto»** guarda la previsión con todas sus líneas, con un diálogo antes.
  Las facturas emitidas pueden guardar el producto y sus cajas. AF-116: la verdura (fresca y perecedera) se paga a
  30 días; el aceite y los envases, a 60 (AF-118, v0.87.0: la pimienta picona, seca, también a 60).
  **Capa 13** (v0.87.0, ADR 0098): **¿acertó la previsión? y escenarios**, en dos pestañas nuevas de «Previsión».
  **«¿Acertó?»**: se elige una foto guardada y se compara tal como se guardó (sin recalcular) con el **cierre real** del
  mes en formato de gestión: la tabla previsión, cierre real, error y error % por partida; de dónde viene el error por
  tipo (real, comprometido, estimado y fijos), con una barra; y el estimado producto a producto. Solo se mide una foto de
  un mes cerrado (terminado y con la nómina contabilizada). «Guardar la medición» la deja en el historial, con un
  diálogo antes. **«Escenarios»**: pesimista, base y optimista con el ritmo de ventas y el precio medio de lo estimado
  ± %; lo real y lo comprometido no cambian. Tres columnas, un abanico del resultado con el cierre real marcado y
  «Guardar como foto» para medir un escenario después. Sin asientos.
- **Caso completo** «Taller Atlántico SL»: un ejercicio entero de una SL canaria, de la constitución a las cuentas
  anuales, que el motor carga con cada módulo y compara al céntimo con el cálculo a mano (97 cifras). Desde la lista de
  empresas se carga **completo** o **hasta el cierre** (el cierre lo haces tú), y la pantalla «Caso» enseña cada
  operación con su porqué y la comparación de cada cifra.
- **Practicar** (🎓 en la cabecera): 22 supuestos prácticos (básico, intermedio y avanzado) que el ERP corrige
  línea a línea (solo cuentas válidas del PGC, por su grupo, lado e importe) explicando los errores frecuentes, con tu progreso, la
  solución, la norma (📘) y **dónde se registra** cada operación. El Tutor de asientos también dice dónde se
  registra, y «Evaluar la IA» le pasa los mismos supuestos para medir cuánto acierta.
- **PGC de estudio** (📖 PGC en la cabecera): las 712 cuentas del Plan General de Contabilidad con buscador y árbol,
  72 fichas (para qué sirve, cuándo se carga y se abona, saldo, dónde aparece, norma de valoración, un ejemplo que
  cuadra y «Ojo»), las 23 normas de valoración y los 6 principios. En Nuevo asiento, el ⓘ de cada línea (o «?») abre
  la ficha en un panel lateral sin perder el asiento.

**Día a día** (v0.99.0, ADR 0110)

- **«Hoy»**: con los datos hasta ayer, el margen con el que acabará el mes y cada cosa que se mide, primero lo rojo y lo ámbar:
  cuánto llevas del plan, tu ritmo, el que hace falta y dos previsiones. «Ver por qué» abre la **cascada** por causas.
- Qué se mide: fábrica (cajas, horas, kilos y otros costes) · comercio (ventas y mermas por familia, tiques) · tienda online
  (pedidos, devoluciones, lo que deja cada pedido) · hotel (noches, precio medio, comidas y su coste) · servicios (horas por
  puesto, lo cobrado sobre la tarifa, lo vencido) · obra (coste previsto y gastado).
- **«Parte diario»**: cajas, horas y kilos de la fábrica. No crea asientos, y avisa si no cuadra con el resto del mes.
- **«Calendario»**: los días de trabajo y su peso, el plan día a día y los límites del semáforo.
- **«¿Llego con la gente que tengo?»**, en «Hoy» (v1.0.0, ADR 0111): las horas que pide lo que falta del plan y las que hay, con la
  norma y con el ritmo real. Debajo, las salidas: horas extra, un temporal, no hacer nada o un plus, con lo que cuesta cada una y su
  aviso legal. Para la fábrica y las empresas de servicios.
- **«Plantilla»**: quién trabaja en cada puesto, bajas, vacaciones y permisos, y las horas extra del año.
- **«Normas»**: cuánto se hace en una hora, y los números con los que se comparan las salidas. El **plus de productividad** entra
  solo en la nómina del mes.
- Es gestión, no contabilidad. Un dato que se supo más tarde sale con su fecha y un aviso.

**Presupuesto general** (Costes › Presupuesto; v0.97.0, ADR 0108)
- La misma pantalla para una fábrica, un comercio, una tienda online, un hotel, una empresa de servicios o una constructora.
  Cada negocio estima sus ingresos y costes variables a su manera; los costes fijos, la tesorería y el balance son comunes.
- **Hipótesis**: un valor para todo el año o uno por mes. Lo que no se escribe sale de los datos reales (ventas del año
  anterior, facturas periódicas, contratos y habitaciones).
- **Resultado** mes a mes (en el hotel, con GOP y RevPAR), **tesorería** con el mes más bajo marcado y **balance previsto** a fin
  de cada mes, con sus comprobaciones. Si falta dinero, sale como necesidad de financiación.
- Es una previsión de gestión: no crea asientos. No incluye los pagos fraccionados del impuesto sobre sociedades.

**¿Acepto este pedido o reserva?** (Costes; v1.6.0, ADR 0117)
- Lo que deja una petición a un precio bajo: lo que pagan, menos lo que cuesta de más, menos lo que se pierde si quita el sitio a otro.
  El coste completo se enseña y no decide. En un hotel usa la ocupación del mes si no se escribe la de esas noches.
- Las peticiones se guardan y se aceptan o se rechazan, con la cuenta de ese día. No crea reservas ni asientos.

**Comercio y hostelería** (v0.92.0, ADR 0103; hotel v0.93.0, ADR 0104; tienda online v0.94.0, ADR 0105; constructora v0.95.0, ADR 0106; asesoría v0.96.0, ADR 0107)
- **Caja diaria:** un asiento por día con las ventas de cada familia, el IGIC por tipo, el efectivo contado (570), la
  tarjeta neta (572) y su comisión (626); el descuadre va a la 678 o la 778. El resumen entra en el libro registro, así
  que la liquidación del IGIC cuadra. Una caja por día, con confirmación.
- **Recuento y mermas:** familias de mercancía con su margen objetivo, IGIC y días de pago; a fin de mes se escribe lo
  que queda a coste y la variación va a la 610. Las mermas conocidas (caducado, roto, avería) se anotan; solo se deshace
  el último recuento.
- **Margen por familia:** objetivo frente a real con barras, coste teórico, coste real, rappels y la merma desconocida
  por el método del margen, con un «¿por qué?» para las familias que quedan por debajo.
- **Ficha del sector:** margen bruto, merma, días de stock, plazos de pago y cobro, ciclo de caja, ventas por m², tique
  medio, margen neto y fondo de maniobra, cada uno con su cuenta.
- **Lo que hay detrás:** cómo funciona un comercio, un hotel, una tienda online, una constructora o una asesoría en cinco ideas, cada uno con su dibujo.
- **Caso «Autoservicio Tajinaste Rojo» (ficticio):** un supermercado de Canarias durante 2026, que se carga mes a mes.
- **Estancias:** reservas por canal (turoperador, directo, agencia online), con su paquete y su depósito (438, con factura de anticipo e IGIC). A
  fin de mes, lo dormido sin facturar va a la 4309; al facturar la salida se da la vuelta, cada parte del paquete va a
  su cuenta y se descuentan el depósito y su IGIC. Si el cliente no viene, se retiene el depósito (759). Ocupación del
  mes dibujada por canal.
- **Paquetes:** todo incluido, media pensión o lo que se cree, con el precio suelto de cada parte; el reparto de una
  noche y de cualquier importe, con un solo redondeo.
- **Cuenta por departamentos:** ingresos y gastos de habitaciones, alimentos y bebidas y los no distribuidos hasta el
  **GOP**, y debajo el resto; comprueba que cuadra con la PyG. Se asigna cada subcuenta a su departamento y se
  contabiliza el consumo interno de la cocina (comidas de personal e invitaciones).
- **Informe USALI** (v1.11.0, ADR 0122): el resultado del hotel con las líneas del sector, por mes y acumulado, frente al presupuesto y al año anterior. Un anexo
  por línea, indicadores, comprobación con la PyG y Excel. Se puede cambiar una cuenta de sitio. Es gestión: no crea asientos.
- **Ficha del hotel:** ocupación, ADR, RevPAR, GOPPAR, margen GOP, coste de comida y bebida, de personal y comisiones. Desde la v1.6.0 (ADR
  0117), también TRevPAR, coste por habitación ocupada (CPOR), coste completo, coste y bebida por comensal, y habitaciones limpias por hora.
  Desde la v1.7.0 (ADR 0118), también estancia media, antelación, tasa de anulación, ocupación en firme y ocupación prevista. Desde la v1.8.0 (ADR
  0119), también uso del cupo, noches liberadas, cobro y saldo vencido del turoperador, y peso del prepago.
- **Reservas en firme** (v1.7.0, ADR 0118): las noches ya reservadas de un mes, vistas desde una fecha anterior; el ritmo de 7 días, la previsión por
  canal, las compras y las horas que harán falta. La previsión se puede llevar a la capacidad y al plan diario.
- **Anular una reserva** (v1.7.0), desde «Estancias»: según los días que falten, el depósito se devuelve o se queda en la 759, y se rectifica su IGIC.
- **Cierre del día** (v1.7.0): tres cuadres (estancias, caja y banco) para cualquier día. Volver a contar la caja crea un asiento por la diferencia.
- **Contratos de cupo** (v1.8.0, ADR 0119): habitaciones guardadas cada noche a un cliente, precio neto por régimen y días para liberar. Enseña noche a
  noche lo vendido, lo liberado y lo que sigue guardado, a la fecha que se elija.
- **Cobrar con tarjeta virtual** (v1.8.0), desde «Estancias»: factura el neto a la agencia, lleva la comisión del banco a la 626 y compara la misma
  estancia pagada en el hotel.
- **Cuenta del cliente** (v1.8.0), en Tesorería y para cualquier empresa: extracto, saldo, antigüedad y periodo medio de cobro. Prepara el texto para
  reclamar, sin enviarlo, y factura el mes: noches y facturas periódicas.
- **Compras a proveedores de fuera de Canarias** (v1.8.0): el formulario propone el IGIC con inversión del sujeto pasivo.
- **Reserva para Inversiones en Canarias** (v1.9.0, ADR 0120), en Impuestos: calculadora paso a paso, dotación, plan de inversión y seguimiento del plazo, del
  mantenimiento y de las bajas. Si algo no se cumple, propone la devolución con intereses, que solo se contabiliza al confirmarla.
- **Reserva de reposición** (v1.9.0), en Gestión empresarial: un porcentaje de los ingresos para renovar el mobiliario. Es gestión: no crea asientos.
- **Fijos discontinuos** (v1.10.0, ADR 0121), en Personal: la bolsa por antigüedad, el llamamiento, las temporadas de cada persona y su nómina por días de
  actividad. Desde la ficha de capacidad compara llamar a gente de la bolsa con hacer horas extra.
- **Convenio con su origen** (v1.10.0): «tabla de laboratorio» u «oficial» con la referencia del boletín, y la manutención en especie.
- **Escandallos** (v1.6.0, ADR 0117): lo que debería costar un servicio, componente a componente, y la cascada de por qué un mes costó otra cosa.
- **Caso «Hotel Cardón Azul» (ficticio):** 100 habitaciones en Tenerife Sur durante 2026, que se carga mes a mes.
- **Liquidaciones:** lo que cobra otro por la empresa (un marketplace, un reparto a domicilio) queda en la 440; al
  liquidar se anotan su comisión (623), los reembolsos que ya hizo y el neto que llega al banco. Si no cuadra, no se guarda.
- **Devoluciones:** el porcentaje de cada canal, el ajuste de fin de mes (708 contra 4999, y la mercancía que volverá en
  la 300) y la rectificativa de cada devolución que llega.
- **Día de una tienda online:** en «Caja diaria», pedidos, envío cobrado, ventas fuera de Canarias y la comisión de la
  pasarela con su parte fija.
- **Ficha de tienda online:** lo que deja cada pedido por canal, devolución esperada y real, envío por pedido y comisiones.
  La «Cuenta por departamentos» da el margen de cada canal.
- **Caso «Malpaís Cosmética» (ficticio):** una tienda online de Tenerife durante 2026, con su Black Friday.
- **Ficha de constructora:** una tarjeta por contrato (avance, margen previsto y real, falta por gastar, cartera, saldo y
  retención) y los totales de la empresa.
- **Caso «Construcciones Jable Oscuro» (ficticio):** una nave que va bien y una vivienda que acaba en pérdidas, en 2026.
- **Ficha de asesoría:** lo que deja cada trabajo, utilización, realización, ingreso por hora, peso de las igualas, capacidad
  ociosa y trabajo en curso.
- **Caso «Asesores Mareta Alta» (ficticio):** seis personas, 80 igualas y un cliente que entra en concurso, en 2026.

**Horas, cuotas y suplidos** (Facturación; v0.96.0, ADR 0107)
- **Partes de horas:** quién trabajó, en qué y para quién. A fin de mes, lo hecho y sin facturar va a la 4309 a tarifa. Un
  trabajo por horas se factura desde aquí por lo acordado, y dice cuánto se cobra de más o de menos. También el equipo, con su
  coste y su tarifa, y los trabajos.
- **Rentabilidad por cliente:** ingresos menos lo que cuestan sus horas, por trabajo y por cliente, y las horas que nadie
  factura. Cuadra con el resultado del mes.
- **Facturas periódicas:** cuotas que se repiten. Todas las del mes, de una vez y sin repetir ninguna.
- **Suplidos:** lo que se paga en nombre de un cliente (440). Se le pide en su factura, sin impuesto y fuera del ingreso.

**Contratos largos y retenciones de garantía** (Facturación; v0.95.0, ADR 0106)
- **Contratos:** precio, coste previsto y una subcuenta de gasto por contrato (o solo las horas previstas, si se mide en horas). A fin de mes se anota lo ganado según el
  avance (705), lo hecho sin certificar (4309) o lo certificado de más (4999). Se certifica desde la pantalla, se revisa
  el coste previsto y, si hay pérdida, se provisiona entera (6954 y 4994). El saldo con el cliente, dibujado mes a mes.
- **Retenciones de garantía:** lo que se guarda el cliente, o lo que la empresa guarda a un proveedor, con su fecha y
  separado del resto. Se cobra o se paga al acabar la garantía y pasa a corto plazo cuando falta menos de un año.
- **Venta con inversión del sujeto pasivo:** la factura sale sin cuota y lo dice. El contrato pregunta por el cliente y por la obra, y solo la usa con dos síes. Casilla del modelo por comprobar.

**Estados financieros e informes (mirada de auditor)**
- **Balance de situación** en los tres modelos del PGC (PYMES por defecto, abreviado y normal; RD 1515/2007 y
  RD 1514/2007) y **cuenta de pérdidas y ganancias** (modelo PYMES), con desglose hasta la
  subcuenta y **análisis horizontal**: año anterior, variación en importe y en %. A mitad de ejercicio, la PyG se
  compara con el mismo periodo y el Balance con el cierre anterior, como pide el párrafo 20 de la NIC 34 a la información intermedia
  (el PGC no regula los estados intermedios).
  Desde la v0.61.1, la PyG enseña el **% sobre ventas** de cada partida, la variación con el **color de su efecto en el
  resultado**, las **desviaciones grandes** (●), la **cascada del cambio del resultado** («¿por qué ganamos X € menos?»)
  y los márgenes; y el Balance, el **peso de cada masa** (a la fecha y al cierre anterior), el fondo de maniobra, el
  endeudamiento y una ✕ en las partidas con un saldo imposible.
  Desde la v0.61.2, cada informe enseña, plegadas, **las reglas que sigue** (no compensación, signos, apertura y cierre,
  orden del PGC, fechas de comparación…).
- **El Balance en 3D** (v1.1.0): el botón **«Ver en 3D»** enseña el mismo Balance como dos torres de bloques y lo explica en siete
  pasos, con frases que dependen de las cifras. Cada bloque dice qué es y cómo se llama en el informe, y «¿Y si…?» prueba
  operaciones de ejemplo sin guardar nada.
- **La cuenta de resultados en 3D** (v1.2.0): el mismo botón en Pérdidas y ganancias enseña una escalera de las ventas al resultado. En
  cada parada se quita o se suma un trozo, con una línea de cero si hay pérdidas. Termina con lo que queda de cada 100 € y un «¿Y si…?»
  con el precio, el gasto principal y un gasto nuevo, que no guarda nada (ADR 0113).
- **El flujo de efectivo en 3D** (v1.3.0): el mismo botón en Flujos de efectivo enseña un depósito con tres tuberías y explica la del
  negocio por el método directo, por el indirecto y con los dos a la vez. Si no coinciden, dice por qué. Termina con un «¿Y si…?» de seis
  operaciones, que no guarda nada (ADR 0114).
- **Los tres informes** (v1.4.0): la primera pantalla de Informes, también en modo Básico. Una tarjeta por informe y las dos uniones, el
  dinero y el resultado. «Ver en 3D» los pone en una mesa con dos puentes y ocho operaciones de ejemplo, que no guardan nada (ADR 0115).
- **Los ratios en 3D** (v1.5.0): el mismo botón en Ratios enseña un muro con los 21 en cinco preguntas y una maqueta que explica cada una.
  Cada ficha lleva el color de su zona y, al tocarla, su cuenta. Termina con un «¿Y si…?» de ocho operaciones, que no guarda nada (ADR 0116).
- **Estado de flujos de efectivo** por el método **directo** y el **indirecto**, con el cuadre del auditor entre
  los dos (el pago de una factura se clasifica por lo que compró), y una **cascada** que enseña de dónde viene y a dónde va el dinero del año.
- **Ratios:**
  - liquidez, solvencia, endeudamiento y rentabilidad;
  - periodos medios de cobro y de pago;
  - zonas de referencia y explicación de cada uno;
  - **evolución de cada ratio** en todos los ejercicios, con su zona de referencia sombreada.
  - desde la v0.61.0, **una tarjeta por ratio** con la pregunta que responde y la **fórmula a la vista**: sus dos
    componentes con los importes de la empresa, la operación y el resultado; y una alarma si la prueba ácida supera a
    la liquidez (solo pasa con existencias negativas).
- **Libro diario**, **sumas y saldos**, **libro mayor** y **saldos anómalos** (saldo contrario a su naturaleza y
  reclasificación al cierre).
- En los informes, el **«hasta» se escribe como en los asientos** (`0102`) o con los **botones de mes**, y una casilla
  hace una **simulación con los asientos en edición**: el balance, la PyG, los flujos o los ratios como quedarían al
  contabilizarlos.
- **Tableros** en una **barra superior**: el «Resumen de dirección», ordenado por preguntas desde la v0.61.0 (una
  frase resumen hecha con reglas fijas, cifras clave frente al año anterior, ventas de cada mes frente al año anterior,
  la cascada de las ventas al resultado, «¿Me puedo fiar de la contabilidad?» y los ratios sobre su zona de
  referencia) y **«Rentabilidad y márgenes»** (margen bruto,
  EBITDA y resultado, los márgenes a lo largo del año y la estructura de costes sobre las ventas) y **«Tesorería y
  circulante»** (tesorería, clientes, proveedores y fondo de maniobra; entradas y salidas de cada mes; liquidez y
  periodos medios de cobro y de pago) e **«Impuestos»** (IVA / IGIC devengado y deducible, resultado y retenciones de
  cada trimestre, igual que la liquidación) y **«Ventas y gastos»** (ventas frente al año anterior, los 10 clientes y
  proveedores con más volumen y los gastos por naturaleza). Al lado, el botón **«Auditorías»** con **«Calidad de la
  contabilidad»** (una lista de control a una fecha: saldos al revés, borradores, meses sin cerrar, liquidaciones
  pendientes, vencidos y terceros sin conciliar) y **«Saldos al revés»** (una tarjeta
  por cada subcuenta con saldo contrario a su naturaleza: imposible o por revisar, dónde la pone el Balance, la
  pregunta de un auditor y su libro mayor). Las cifras salen de
  un **catálogo en la base de datos** con las mismas reglas que el Balance y la PyG, así que cuadran al céntimo.
- **Exportar a Excel** (importes como números y fechas como fechas, listos para una tabla dinámica o Power BI) e
  **imprimir / guardar en PDF** el Balance, la PyG, el EFE, sumas y saldos, el mayor y el diario.
- **Puente a Power BI:** un esquema `bi` de solo lectura con el modelo en estrella de las empresas demo (saldos a fin
  de mes con su línea del balance ya decidida, flujos clasificados y las cifras del ERP para comprobar), al que Power BI
  entra con su propio usuario. La [guía](powerbi/GUIA.md) explica cómo conectar y construir el informe con Claude
  Code.
- **API de exportación** (v1.12.0, ADR 0123): las empresas demo, para otras herramientas, por `/api/export/v1/`. Solo lectura, con una clave por herramienta que caduca y se
  puede revocar. Los apuntes se piden desde una fecha, y los totales sirven para comprobar lo descargado. Guía en [`docs/api/GUIA.md`](api/GUIA.md).
- **Microsoft Fabric** (v1.13.0, ADR 0124): tres cuadernos llevan las empresas demo a un Lakehouse por la API, comprueban que los totales son los del ERP y publican las tablas del informe. Guía en
  [`docs/fabric/GUIA.md`](fabric/GUIA.md).
- En el móvil, el mayor y sumas y saldos se ven como **tarjetas**, y las fechas van en formato dd/mm/aaaa.
- **Rastro contable:** el nº de asiento del mayor abre la **ficha del asiento**, y cada cuenta de la ficha (y del
  diario) abre su libro mayor; una anulación lleva a su pareja. Como el FBL3N → FB03 de SAP. "Volver" y el botón
  atrás deshacen el camino.
- **Rápido con diarios grandes:** el mayor filtra antes de calcular el saldo (0,2 s con un diario grande) y
  las listas largas se leen por páginas, sin el corte de 1.000 filas de Supabase.

**Modo auditor: practicar con diarios importados**
- **Importación de diarios** en **Excel** (el diario que exportan muchos programas contables) y de **Business Central**: vista previa, creación de subcuentas,
  contabilización mes a mes y cierre de cada ejercicio.
- Las empresas importadas son privadas. Se publican como demo **solo si su titular lo decide**, con su mención y
  con datos anonimizados.
- **Borrar la empresa entera** (solo su admin): resumen de lo que se borra, confirmación escribiendo el nombre y
  progreso por tandas. Sirve para enseñar una importación y quitarla después. Una demo publicada no se puede borrar.

**Inteligencia artificial** (Cloudflare Workers AI, modelos open source)
- **Pregúntale a tu empresa** (v1.14.0, ADR 0126): preguntas con tus palabras y la respuesta sale de las cuentas de la empresa. **La IA explica, el ERP calcula:** cada cifra viene de una consulta de solo lectura, con su
  fuente y el enlace a la pantalla. No crea nada y la conversación no se guarda. También se abre desde las maquetas 3D.
  - En un hotel compara lo real con el presupuesto por departamentos (v1.16.0, ADR 0128), dice por qué se desvía la comida y puede proponer medidas de gestión. En lo fiscal no aconseja.
  - Lee los impuestos que ya calcula el ERP (v1.20.0, ADR 0130): cuánto se debe, de qué trimestre y hasta qué día. El servidor no deja pasar una cifra de impuestos que no salga del ERP.
  - Se elige el modelo (v1.19.0, ADR 0129): GPT-OSS 120B, GLM 4.7 Flash o Qwen3.8 27B. Los tres los ejecuta Cloudflare y consultan lo mismo.
- **Lopi, el panel de IA** (v1.18.0; el botón del camarón, abajo a la derecha): Pregunta, el Tutor como conversación y el Analista del ejercicio que estés
  viendo, en un panel lateral que no tapa la pantalla en el PC.
- **Analista IA:** interpreta el balance, la PyG, el EFE y los ratios ya calculados (fortalezas, alertas y
  preguntas del auditor). Solo recibe **cifras agregadas**: nunca nombres de empresas, terceros ni conceptos.
- **Tutor de asientos:** describes una operación ("factura de la abogada de 1.000 € más IGIC") y la IA propone el
  asiento.
  - **El ERP lo valida**: impuestos de nuestras tablas, subcuentas reales, normas de valoración y reglas de
    criterio.
  - **Retenciones con reglas de la base de datos:** la ficha del tercero (persona física o entidad, retención por
    defecto) manda, y el ERP calcula la retención y lo que queda a pagar (1.000 + 70 − 150 = 920). La IA clasifica;
    la base de datos contabiliza.
  - **Tú decides** si cargarlo en el formulario.
- La usa **quien administra la empresa** (también su empresa temporal) y el titular de los datos, con **cuota diaria
  por usuario**, y **opiniones sobre cada respuesta** para mejorar la IA.

**Plataforma**
- **Roles al estilo Microsoft:**
  - **Administrador** (el propietario);
  - **Miembro**: el titular de los datos de una empresa importada, que trabaja en ella, usa la IA con cuota y
    decide si se publica como demo;
  - **Colaborador**: se registra y lleva su empresa, con IA (5 consultas al día); además puede **importar su diario en
    una empresa temporal**, que se borra sola tras 2 h sin uso o a las 48 h (topes en `erp.temp_settings`);
  - **Visor**: los invitados que ven las demos.
- **Multiusuario y multiempresa** con roles por empresa (admin, contable, lectura) mediante *Row Level Security*.
- **Lo tuyo, todo; lo de otro, nada** (v0.58.0): el ERP es para aprender el ciclo completo, así que cada persona es
  la administradora de sus empresas y lo hace todo en ellas, sin separación de funciones; nadie entra en la empresa de
  otro usuario, tampoco el propietario de la aplicación. Los roles contable y lectura solo sirven para compartir una
  empresa, y la pantalla Accesos explica qué puede hacer cada uno. La matriz completa, generada desde la prueba, está
  en [`docs/permisos.md`](permisos.md).
- **Empresas DEMO** de solo lectura y **acceso como invitado sin registro**.
- **Español / inglés** con selector de bandera, en móvil y en ordenador.
- **Uso de la web** solo para el propietario: visitantes de la demo, registros y activos por día, sin datos personales.

**Seguridad**
- **Cabeceras HTTP** con una CSP estricta (solo el propio dominio, Supabase y Cloudflare Turnstile), protección contra
  *clickjacking*, HSTS y `Permissions-Policy`.
- **CAPTCHA (Cloudflare Turnstile)** en la demo, el registro y el acceso. Los invitados de más de 7 días **se borran
  solos** cada noche (`pg_cron`).
- Las funciones de IA validan cada petición (UUID y tamaño) y nunca devuelven errores internos al navegador.
- La web solo usa la clave **publicable** de Supabase; quién puede ver o hacer cada cosa lo decide PostgreSQL (RLS).
- **Prueba guardiana** (v0.58.0): un registrado sin acceso, un invitado y el propietario de la aplicación intentan
  entrar en las empresas de otro usuario con **todas** las funciones de la base de datos; una función nueva entra sola
  en la prueba. Sin sesión no se ejecuta ninguna función. Desde la v0.60.3 vigila también las **tablas**: todas con
  RLS, y ninguna escritura directa por la API cambia nada de otro usuario.
- Solo el propietario nombra **titulares de los datos** (trigger en la base de datos, v0.29.1).
- **Dependabot** vigila las dependencias, y los fallos de seguridad se avisan en privado ([SECURITY.md](../SECURITY.md)).
  La lista de ajustes del panel de Supabase está en [`docs/seguridad-supabase.md`](seguridad-supabase.md).
