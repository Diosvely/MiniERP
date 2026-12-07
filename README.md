# Mini ERP · Contabilidad general española

[![CI](https://github.com/Diosvely/MiniERP/actions/workflows/ci.yml/badge.svg)](https://github.com/Diosvely/MiniERP/actions/workflows/ci.yml)

**🔗 Demo en vivo:** [minierp-6ty.pages.dev/?demo](https://minierp-6ty.pages.dev/?demo). Entra como invitado,
**sin registrarte**, y consulta las empresas de ejemplo. O regístrate, crea tu empresa y contabiliza.

ERP web de **contabilidad general** para aprender contabilidad española (**PGC 2007, IVA e IGIC**) como lo haría
una gestoría. Cubre asientos, terceros, registro de facturas, liquidación trimestral, cierre del ejercicio, estados
financieros e informes de auditor. Además, importa diarios de otros programas para practicar con ellos y añade **IA open source**
que interpreta los estados y propone asientos.
La estructura de datos se inspira en **Microsoft Dynamics 365 Business Central** y **SAP FI**. El registro de
facturas sigue el modelo de trabajo de una gestoría española, simplificado para que cada pieza se entienda.
Proyecto de aprendizaje en evolución. **Es para practicar:** no está pensado para llevar la contabilidad real de una
empresa.

> **English summary.** A web-based general ledger (mini ERP) built to learn Spanish accounting
> (Spanish GAAP – PGC 2007, VAT and Canary Islands IGIC). Features:
> - business partners and invoice registration with automatic VAT/IGIC, including withholdings, reverse charge,
>   equivalence surcharge and pro rata;
> - quarterly tax settlement (forms 303 / 420) and year-end closing;
> - balance sheet, income statement, cash flow statement (direct and indirect), financial ratios and audit reports;
> - an **auditor mode** that imports journals (an Excel export from other accounting programs, or Business Central) to practise with;
> - an open-source **AI analyst** and an **AI journal-entry tutor** whose proposals are validated by the ERP;
> - a guided home screen, a Basic / Auditor menu, plain-language error messages, journal-entry templates and an
>   in-app glossary with Business Central / SAP equivalents. Accessible: no axe-core issues (WCAG 2 A/AA);
> - an audit trail (ledger → journal entry → ledger of each account), a per-company work date, and fast reports
>   on large multi-year journals;
> - a home dashboard (cash, result, VAT, receivables, payables and month-end cash chart), comparative statements with
>   horizontal analysis, a cash-flow waterfall, ratio trends, and Excel export / print for every report.
>
> Data model inspired by Business Central and SAP FI. Database in English, bilingual UI (Spanish / English),
> multi-company and multi-user, with guest access to demo companies (CAPTCHA-protected). Accounting rules are enforced
> by PostgreSQL, security headers and a strict CSP protect the web, and every pull request is checked by CI
> (SQL tests, web unit tests, lint, build and dependency audit). Learning project, work in progress.

| Inicio con indicadores | Asiento con plantilla |
|---|---|
| ![Inicio con indicadores y tesorería mes a mes](docs/capturas/02-inicio.png) | ![Asiento con plantilla y cuadre](docs/capturas/03-asiento-plantilla.png) |
| **Balance (modo oscuro) con el glosario** | **Modo auditor de una empresa importada** |
| ![Balance con el globo del glosario](docs/capturas/04-balance-oscuro.png) | ![Recorrido del auditor](docs/capturas/05-modo-auditor.png) |

Más capturas: [pantalla de entrada](docs/capturas/01-entrada.png) · [errores en lenguaje claro](docs/capturas/06-errores-claros.png) · [Inicio en el móvil](docs/capturas/07-inicio-movil.png) · [cascada del EFE](docs/capturas/08-efe-cascada.png) · [Balance comparativo](docs/capturas/09-balance-comparativo.png) · [libro mayor en el móvil](docs/capturas/10-mayor-movil.png) · [cobros y pagos](docs/capturas/11-cobros-pagos.png) · [comprobaciones](docs/capturas/12-comprobaciones.png) · [inmovilizado](docs/capturas/13-inmovilizado.png) · [ajustes de cierre](docs/capturas/14-ajustes-cierre.png) · [asistente de cierre](docs/capturas/15-asistente-cierre.png) · [nóminas](docs/capturas/16-nominas.png) · [modelos y fuentes](docs/capturas/17-modelos.png) · [practicar](docs/capturas/18-practicar.png) · [impuesto sobre sociedades](docs/capturas/19-impuesto-sociedades.png) · [panel de IA](docs/capturas/20-panel-ia.png) · [operaciones societarias](docs/capturas/21-operaciones-societarias.png) · [financiación](docs/capturas/22-financiacion.png) · [ECPN](docs/capturas/23-ecpn.png) · [caso completo](docs/capturas/24-casos.png) · [asientos](docs/capturas/25-asientos.png) · [PGC de estudio](docs/capturas/26-pgc.png) · [empresa temporal](docs/capturas/27-empresa-temporal.png) · [tablero de dirección](docs/capturas/28-tableros.png) · [tablero de rentabilidad](docs/capturas/29-rentabilidad.png) · [tablero de tesorería](docs/capturas/30-tesoreria.png) · [tablero de impuestos](docs/capturas/31-impuestos.png) · [tablero de ventas y gastos](docs/capturas/32-ventas-gastos.png) · [calidad de la contabilidad](docs/capturas/33-calidad.png) · [accesos y qué puede hacer cada rol](docs/capturas/34-accesos-roles.png) · [empresa sintética con semilla](docs/capturas/35-empresa-sintetica.png)

---

## ¿Por qué este proyecto?

Después de más de 15 años en control de gestión y costes, al llegar a España necesitaba dominar la contabilidad
española y el funcionamiento real de un ERP. Los ERP comerciales son caros y difíciles de practicar por cuenta
propia, así que decidí **construir uno**. Diseñar la tabla de asientos obliga a entender *por qué* un ERP impone
cada regla. Además, todo el código está en inglés para practicar el vocabulario técnico de BC y SAP.

## ¿Qué hace hoy? (v0.66.2)

**Primeros pasos y navegación**
- **Pantalla de Inicio** en cada empresa:
  - **ruta guiada** "Tu primer trimestre, paso a paso" (impuestos → tercero → factura → diario → liquidación →
    balance). Los pasos se marcan solos al hacerlos.
  - en las empresas importadas y las demos, un **recorrido de auditor** por las cuentas.
  - **indicadores** a la fecha de trabajo: tesorería, resultado (frente al año anterior), IVA/IGIC del trimestre,
    pendiente de cobro y de pago, y la **tesorería a fin de mes** en un gráfico. Cada cifra lleva a su informe. Salen
    arriba en las empresas importadas y demos; en una empresa propia, cuando ya tiene lo básico (y la ruta se pliega
    al completarla).
- **Áreas arriba y cinta (v0.63.0):** las áreas en pestañas (Contabilidad, Facturación, Tesorería, Impuestos, Gestión
  empresarial, Informes, Aprender, Configuración) y, debajo, la cinta con las pantallas del área abierta en grupos.
- **Modo Básico / Auditor:** en Básico se ven todas las áreas; las pantallas del modo Auditor salen atenuadas, con su
  etiqueta, y al pulsarlas se cambia de modo (ADR 0072).
- **Pantalla ancha en el PC:** hasta 1.600 px, con las tarjetas pequeñas de dos en dos; en el móvil, una columna.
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
- **Cierre del ejercicio:** regularización a la 129, cierre, apertura y reapertura, con confirmación en dos pasos.

**Terceros, IVA/IGIC y facturas** (modelo gestoría)
- **Terceros** (clientes 430, proveedores 400, acreedores 410, deudores 440) con su propia subcuenta y
  **validación de NIF y NIE**.
- **Configuración de impuestos** por tipo (472 soportado / 477 repercutido), con asistente para IVA o IGIC.
- **Registro de facturas** recibidas y emitidas, normales y **rectificativas**, con asiento automático, vista
  previa y libro registro. La **regla del lado** aplica a devoluciones (608/708), rappels (609/709) y pronto pago
  (606/706).
- **Casos especiales:**
  - retenciones IRPF (modelos 111 / 115 / 190);
  - operaciones exentas, exportaciones e intracomunitarias;
  - **inversión del sujeto pasivo**;
  - **recargo de equivalencia**;
  - **prorrata general** con regularización anual.
- **Liquidación trimestral** (modelos **303 IVA / 420 IGIC**):
  - compensación de cuotas y devolución en el 4T;
  - cuadre *libro registro ↔ contabilidad*;
  - bloqueo del trimestre declarado.
- **Cobros y pagos contra la factura** (como la liquidación de BC o la compensación de partidas abiertas de SAP):
  se paga o se cobra una o varias facturas, entera o en parte, y el ERP hace el asiento. Los pagos hechos a mano se
  **vinculan** sin asiento nuevo. **Antigüedad de saldos** a una fecha, con el saldo contable al lado para detectar
  movimientos sin vincular. Días de pago del tercero, vencimiento y estado de cada factura.
- **Tesorería** (v0.62.0): la ficha de cada caja, banco o póliza (IBAN siempre inventado, límite, abierta o cerrada),
  su saldo y lo disponible, **traspasos** entre cuentas propias y **anticipos con su factura** (438 y 407, con su
  IVA/IGIC) que se descuentan en la factura final. Un pago anulado conserva su fecha y su motivo. **Previsión a 13
  semanas** (v0.62.1): lo que ya está en el ERP, en la semana en la que se cobrará o pagará, con la primera semana que
  no llega. **Conciliación bancaria** (v0.62.2) con extractos de práctica: emparejar, registrar comisiones e
  intereses, el estado de conciliación y cerrarla cuando cuadra. **Cartera de efectos** (v0.64.0): letras y pagarés a
  cobrar y a pagar desde las facturas pendientes, remesas al cobro de práctica, cobro con comisión, impagados (con la
  devolución repercutida o no) y su cobro. **Descuento y factoring** (v0.64.1): remesas al descuento con su liquidación
  (4311, 5208, intereses a la 6653), factoring con y sin recurso (432, 5209, 6657) y el riesgo vivo en la previsión.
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
- **Ajustes de cierre**: periodificaciones (480 / 485 / 4009 / 4309) con su reversión, deterioro de clientes
  (694 / 490 / 794 y 650), provisiones (141 / 142 / 529 / 499 y 795), deterioro del inmovilizado (69x / 29x / 79x, con la
  amortización recalculada), inventario del cierre (61x / 71x y 39x) y un **asistente de cierre** con los once pasos en
  orden, con los avisos fiscales del Impuesto sobre Sociedades (arts. 13.1 y 104 LIS).
- **Nóminas**: empleados ficticios, tipos de cotización del año (2026: Orden PJC/297/2026), recibo de salarios
  con la base de cotización y la prorrata de las pagas extra (art. 147 LGSS), asiento 640 / 642 contra 476 / 4751 / 465
  con las pagas devengadas cada mes, pago del líquido y de los seguros sociales, y el IRPF de las nóminas en el
  modelo 111 (casillas 01 a 03).
- **Modelos tributarios**: las casillas oficiales del 303 / 420 y de los resúmenes anuales 390 / 425, el 347
  (operaciones con terceros) y el 349 (operaciones intracomunitarias), desde el libro registro, cuadrados con las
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
  factura de la entidad con su IVA / IGIC; deuda a corto y a largo, intereses devengados y reclasificación al cierre.
- **Subvenciones** (NRV 18.ª): de capital, vinculadas a su activo e imputadas con su amortización (840 / 746) netas
  del impuesto futuro (8301 / 479), y a la explotación (740); reintegrables como deuda (522 / 172); los grupos 8 y 9 se
  regularizan contra la 130 al cierre, y la baja del activo imputa lo pendiente.
- **Estado de cambios en el patrimonio neto**: parte A (ingresos y gastos reconocidos) y parte B (por columnas),
  comprobado contra el balance, para todas las empresas.
- **Empresas sintéticas con semilla** (v0.59.0): con un número, un perfil (servicios, comercio, taller o incidencias)
  y los meses, el ERP genera una contabilidad ficticia completa, y cualquiera obtiene **exactamente la misma**
  (con su huella). Sirve para practicar y para **informar de un error sin compartir datos reales**: «Copiar datos para
  informar de un error» copia la semilla, la huella y la pantalla. Se genera por tandas, con su progreso (v0.59.1). Guía y semillas de la comunidad en
  [`docs/casos-sinteticos.md`](docs/casos-sinteticos.md).
- **Caso completo** «Taller Atlántico SL»: un ejercicio entero de una SL canaria, de la constitución a las cuentas
  anuales, que el motor carga con cada módulo y compara al céntimo con el cálculo a mano (97 cifras). Desde la lista de
  empresas se carga **completo** o **hasta el cierre** (el cierre lo haces tú), y la pantalla «Caso» enseña cada
  operación con su porqué y la comparación de cada cifra.
- **Practicar** (🎓 en la cabecera): 22 supuestos prácticos (básico, intermedio y avanzado) que el ERP corrige
  línea a línea (solo cuentas válidas del PGC, por su grupo, lado e importe) explicando los errores frecuentes, con tu progreso, la
  solución, la norma (📘) y **dónde se registra** cada operación. El Tutor de asientos también dice dónde se
  registra, y «Evaluar la IA» le pasa los mismos supuestos para medir cuánto acierta.
- **PGC de estudio** (📖 PGC en la cabecera): las 712 cuentas del Plan General de Contabilidad con buscador y árbol,
  70 fichas (para qué sirve, cuándo se carga y se abona, saldo, dónde aparece, norma de valoración, un ejemplo que
  cuadra y «Ojo»), las 23 normas de valoración y los 6 principios. En Nuevo asiento, el ⓘ de cada línea (o «?») abre
  la ficha en un panel lateral sin perder el asiento.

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
  entra con su propio usuario. La [guía](docs/powerbi/GUIA.md) explica cómo conectar y construir el informe con Claude
  Code.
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
- **Panel de IA** (botón ✨ abajo a la derecha): el Tutor como conversación y el Analista del ejercicio que estés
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
  en [`docs/permisos.md`](docs/permisos.md).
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
- **Dependabot** vigila las dependencias, y los fallos de seguridad se avisan en privado ([SECURITY.md](SECURITY.md)).
  La lista de ajustes del panel de Supabase está en [`docs/seguridad-supabase.md`](docs/seguridad-supabase.md).

## Arquitectura

| Capa | Tecnología | Notas |
|---|---|---|
| Base de datos | **PostgreSQL** en Supabase (schema `erp`) | Las reglas contables viven en la base de datos: triggers, funciones y RLS |
| Autenticación | Supabase Auth + **Cloudflare Turnstile** | Correo y contraseña · invitados con *anonymous sign-ins* · CAPTCHA |
| Web | **React + Vite** | Componentes por pantalla, i18n propio (es/en), rutas con almohadilla, iconos `lucide-react` |
| IA | **Cloudflare Workers AI** + Pages Functions | `/api/ai` (Mistral Small 3.1) y `/api/tutor` (gpt-oss-120b); la clave nunca llega al navegador |
| Despliegue | **Cloudflare Pages** | Despliegue automático desde `main`, dirección de prueba por rama y cabeceras de seguridad (`_headers`) |
| Calidad | **GitHub Actions** + **Vitest** + Dependabot | 89 pruebas SQL, la prueba del diagnóstico, 401 tests de la web, lint, build y auditoría de dependencias en cada Pull Request |
| Versionado | Git + GitHub | Ramas, Pull Requests, `main` protegida, versiones etiquetadas y decisiones documentadas (ADR) |

**Principio clave:** la web nunca es la única barrera. Aunque alguien manipule el navegador, PostgreSQL rechaza:
- un asiento descuadrado;
- una factura duplicada;
- una escritura en una empresa ajena o de un invitado;
- la edición de un asiento contabilizado;
- el uso de la IA sin permiso o por encima de la cuota.

## Modelo de datos (resumen)

| Tabla | Equivalente BC | Equivalente SAP |
|---|---|---|
| `companies` | Company | Company Code (BUKRS) |
| `fiscal_years` / `accounting_periods` | Accounting Periods | Fiscal Year / Posting Periods |
| `coa_template` / `gl_accounts` | G/L Account | Chart of Accounts (SKA1 / SKB1) |
| `business_partners` | Customer / Vendor | Business Partner |
| `tax_codes` / `tax_setup` | VAT Product Posting Group / VAT Posting Setup | Tax Code (MWSKZ) / OB40 |
| `journal_entries` / `journal_lines` | G/L Entries | BKPF / BSEG |
| `invoices` / `invoice_tax_lines` | Posted Purchase / Sales Invoices · VAT Entries | FB60 / FB70 · BSET |
| `tax_settlements` | Calc. and Post VAT Settlement | RFUMSV00 |
| `year_closings` | Close Income Statement | Saldos a cuenta nueva (F.16 / FAGLGVTR) |
| `import_batches` / `import_lines` | Configuration Packages / Data Migration | LSMW · Migration Cockpit |
| `cf_lines` / `cf_mapping` | Financial Reports (Cash Flow) | Cash Flow Statement (FS item mapping) |
| `ratio_defs` | Analysis Views / KPIs | Financial Statement Version · KPIs |
| `balance_rules` | — | — (regla de auditoría: naturaleza del saldo) |
| `dash_metrics` / `dashboards` / `dash_widgets` / `quality_check_defs` | Role Center: cues, charts y KPIs · Account Schedules | Fiori Overview Pages · KPI tiles (CDS views) |
| `pgc_accounts` / `pgc_cards` / `pgc_valuation_rules` | — (consulta del plan contable) | — |
| esquema `bi` (`fact_saldos_mes`, `dim_cuenta`…) | Power BI · Business Central APIs | SAP Analytics Cloud · CDS views |
| `company_users` / `app_profiles` / `ai_feedback` | Permission Sets · User Setup | Roles (PFCG) |

Detalle en [`docs/modelo-datos.md`](docs/modelo-datos.md) y vocabulario español ↔ inglés ↔ BC ↔ SAP en
[`docs/glosario.md`](docs/glosario.md).

## Documentación

- [Bitácora](docs/bitacora.md): diario del proyecto, versión a versión, con lo aprendido.
- [Decisiones (ADR)](docs/decisiones/): por qué se eligió cada cosa.
- [Guía de Git del proyecto](docs/guia-git.md): plantilla para crear ramas, hacer Pull Requests y versionar.
- [CHANGELOG](CHANGELOG.md): cambios de cada versión.
- [Modelo de datos](docs/modelo-datos.md): las tablas por área, con su equivalente en BC y SAP, y las funciones
  principales.
- [Funciones de la base de datos](database/funciones/README.md): la versión vigente de cada una, para estudiarla
  (generado).
- [Glosario](docs/glosario.md): vocabulario español ↔ inglés ↔ BC ↔ SAP (el completo, en la propia app).
- [Permisos](docs/permisos.md): quién puede hacer qué, generado desde la prueba de permisos.
- [Empresas sintéticas](docs/casos-sinteticos.md): cómo informar de un error con una semilla y semillas de la
  comunidad.
- [Seguridad de Supabase](docs/seguridad-supabase.md): lista de ajustes del panel que no están en el código.
- [Guía de Power BI](docs/powerbi/GUIA.md): conectar Power BI al esquema `bi` y construir el informe con Claude Code.

## Estructura del repositorio

```
├── .github/workflows/ci.yml   integración continua: pruebas SQL, lint, build y auditoría
├── .github/dependabot.yml     actualizaciones de dependencias (npm y GitHub Actions)
├── LICENSE                    licencia MIT
├── SECURITY.md                cómo avisar de un fallo de seguridad
├── scripts/test-db.sh         ejecuta todas las pruebas SQL, cada una en una base limpia
├── scripts/volcar-funciones.sh  genera database/funciones/ (versión vigente de cada función)
├── scripts/generar-diagnostico.sh  genera database/diagnostico-supabase.sql (¿le falta algo a tu Supabase?)
├── scripts/generar-permisos.mjs    genera docs/permisos.md desde la prueba de permisos (fase 79)
├── database/
│   ├── migrations/            0001 → 0105, se ejecutan en orden en Supabase
│   ├── funciones/             versión vigente de cada función, para estudiarla (generado)
│   ├── diagnostico-supabase.sql  consulta de solo lectura: qué le falta a tu Supabase (generado)
│   ├── reset/                 reset del schema antiguo (solo histórico)
│   ├── seed/                  datos de ejemplo (opcional)
│   └── tests/                 pruebas automáticas en SQL (fases 1 → 83) y simulador de Supabase
├── frontend/                  web React + Vite
│   ├── .env.example           variables de entorno (sin valores reales)
│   ├── public/_headers        cabeceras de seguridad (CSP…) que aplica Cloudflare Pages
│   ├── functions/api/         Pages Functions: ai.js (Analista IA) y tutor.js (Tutor de asientos)
│   ├── tests/                 tests de la web con Vitest (npm test)
│   └── src/
│       ├── components/        Inicio, empresas, menú, asientos, diario, facturas, impuestos, informes, tableros, IA…
│       ├── i18n/              diccionarios es.js / en.js y motor de idioma
│       ├── router.js          rutas #/empresa/<id>/<pantalla> (y …/asiento/<año>/<nº>, …/reports/mayor/<cuenta>/<año>)
│       ├── workDate.js        fecha de trabajo de cada empresa
│       ├── paging.js          lecturas de más de 1.000 filas, por páginas
│       ├── deleteCompany.js   borrar una empresa por tandas
│       ├── chart.js           marcas de los ejes y tramos de la cascada (gráficos en SVG, sin librerías)
│       ├── compare.js         análisis horizontal: variación frente al año anterior
│       ├── reportPeriod.js    «hasta» con mes rápido y simulación con los asientos en edición
│       ├── dashboards.js      tableros: formato de cada unidad, ejes, trimestres, rankings y lista de control
│       ├── anomalies.js       saldos al revés: el ⚠ de cada partida del Balance
│       ├── exportXlsx.js      exportar los informes a Excel
│       ├── activity.js        aviso "Cargando…" global
│       ├── errors.js          errores de la base de datos en lenguaje claro
│       ├── templates.js       plantillas de asientos frecuentes
│       ├── glossary.js        glosario de la app (es/en, con su nombre en BC y SAP)
│       ├── practice.js        Practicar: respuesta, progreso y evaluación de la IA
│       ├── pgc.js             PGC de estudio: ficha de una cuenta, buscador y enlaces entre cuentas
│       ├── icons.js           tamaño común de los iconos (lucide-react)
│       ├── importers.js       lectura de diarios en Excel y de Business Central
│       ├── format.js          formato de importes y nombres de cuenta
│       └── supabase.js        conexión con la base de datos (solo clave publicable)
└── docs/
    ├── bitacora.md            diario del proyecto
    ├── guia-git.md            guía de Git (plantilla)
    ├── modelo-datos.md        tablas, funciones, vistas
    ├── glosario.md            vocabulario contable bilingüe
    ├── permisos.md            quién puede hacer qué (generado desde la prueba)
    ├── casos-sinteticos.md    empresas sintéticas con semilla: informar de un error, semillas de la comunidad
    ├── seguridad-supabase.md  lista de ajustes de seguridad del panel de Supabase
    ├── powerbi/GUIA.md        guía para conectar Power BI al esquema bi
    ├── capturas/              capturas de la app para el README
    └── decisiones/            ADR 0001 → 0072
```

## Calidad

- **Integración continua** (GitHub Actions) en cada Pull Request:
  - las 89 pruebas de la base de datos sobre PostgreSQL 16, cada una en una base limpia con todas las migraciones
    (la fase 23 vigila también que toda clave foránea tenga índice; la 34 lanza unas 300 operaciones al azar por
    empresa y exige nueve invariantes contables; la 35 compara al céntimo cinco supuestos calculados desde la norma;
    de la 69 a la 78, cada tablero cuadra al céntimo con su informe: PyG, Balance, Ratios y liquidación; la 79 exige la
    matriz de permisos y la 80, la guardiana, prueba todas las funciones contra las empresas de otro usuario; la 81,
    que la misma semilla da la misma contabilidad y que cada empresa sintética cuadra; la 82, que los tres modelos
    del Balance suman lo mismo; la 83, que ningún texto de la base de datos nombra un programa comercial; y la 84,
    que el Balance compensado, sus ratios y las tarjetas de saldos al revés dan lo que se calcula a mano; la 85, que el
    Resumen por preguntas separa compras y variación de existencias y que su cascada cuadra con el resultado; la 86,
    que las vistas de control de Power BI dan lo mismo que el ERP a cada fin de mes);
  - **401 tests de la web con Vitest**: formatos, rutas, importadores, errores, idiomas (español e inglés con las
    mismas claves), glosario, plantillas, la defensa de las funciones de IA, la lectura por páginas, el borrado por
    tandas, la fecha de trabajo, los gráficos, el análisis horizontal, la exportación a Excel y los tableros (unidades,
    trimestres, rankings, lista de control y saldos al revés) y que la tabla de roles dice lo mismo que la matriz de
    permisos;
  - lint, build y auditoría de dependencias de la web.
- **Accesibilidad** comprobada con axe-core (WCAG 2 A/AA) en las pantallas principales, en modo claro y oscuro.
- **Rendimiento** probado en local con un diario grande antes de cada entrega.
- La rama `main` está protegida: solo se fusiona con los checks en verde.

## Instalación propia

1. **Base de datos.** En un proyecto de Supabase:
   - activa **`pg_cron`** en *Database → Extensions* (para la limpieza de invitados y de las empresas temporales);
   - en el *SQL Editor*, ejecuta en orden todas las de `database/migrations/` (de la 0001 a la última).
   - comprueba que no falta nada: pega `database/diagnostico-supabase.sql` (solo lee) en el *SQL Editor*. Si no
     devuelve ninguna fila, tu base de datos coincide con el repositorio.
2. **API.** En *Project Settings → Data API → Exposed schemas*, añade `erp`.
3. **Invitados** (opcional, **después** de la migración 0015): *Authentication → Sign In / Providers* → activa
   **Allow anonymous sign-ins**.
4. **Propietario.** Nombra tu usuario como *owner* (solo desde el SQL Editor: nadie puede hacerse owner desde la
   web):
   ```sql
   insert into erp.app_profiles (user_id, app_role, max_companies)
   select id, 'owner', null from auth.users where email = 'tu-correo@ejemplo.com';
   ```
   Para dar acceso a otra persona a una empresa: que se registre (o créala en *Authentication › Users › Add
   user*) y después, en la empresa, abre **Accesos** (modo Auditor).
5. **Web.** En `frontend/`, copia `.env.example` como `.env.local` (nunca se sube a Git; usa solo la clave
   **publicable**):
   ```
   VITE_SUPABASE_URL=https://TU-PROYECTO.supabase.co
   VITE_SUPABASE_KEY=sb_publishable_...
   VITE_TURNSTILE_SITE_KEY=           # opcional: CAPTCHA (paso 8)
   ```
   Si el CAPTCHA ya está activado en Supabase, en local **hace falta** la `VITE_TURNSTILE_SITE_KEY` (la misma Site Key)
   y que el widget de Turnstile acepte `localhost`; si no, no se puede entrar. Entra por `http://localhost:5173`.
   Después:
   ```bash
   npm install
   npm run dev
   ```
6. **Despliegue.** En Cloudflare Pages:
   - *Root directory*: `frontend`
   - *Build command*: `npm run build`
   - *Output directory*: `dist`
   - Variables `VITE_SUPABASE_URL` y `VITE_SUPABASE_KEY`.
7. **IA** (opcional). En Cloudflare Pages:
   - en *Settings → Bindings*, añade un binding de **Workers AI** llamado `AI`, tanto en **Production** como en
     **Preview**;
   - las funciones de `/api` usan las mismas variables `VITE_SUPABASE_URL` y `VITE_SUPABASE_KEY` del paso 6, y
     `AI_MODEL` / `TUTOR_MODEL` son opcionales, para probar otro modelo;
   - vuelve a desplegar, porque los bindings solo se aplican a los despliegues nuevos;
   - el plan gratuito incluye 10.000 *neuronas* al día.
8. **CAPTCHA** (opcional, recomendado si la web es pública). **En este orden**:
   - Cloudflare → **Turnstile** → crea un widget para tu dominio de Pages (y `localhost`);
   - en Pages, añade `VITE_TURNSTILE_SITE_KEY` (Production y Preview) y despliega;
   - comprueba que aparece el recuadro y, **después**, en Supabase → *Authentication → Attack Protection* activa el
     CAPTCHA con Turnstile y su *Secret Key*. Si lo activas antes, nadie podrá entrar.

### Pruebas de la base de datos (PostgreSQL local)

Con PostgreSQL instalado (Linux, WSL o Git Bash):

```bash
bash scripts/test-db.sh            # las 89 pruebas, cada una en una base limpia
bash scripts/test-db.sh fase25     # solo las que contienen "fase25"
```

### Tests de la web

```bash
cd frontend
npm test                           # los tests de la web con Vitest
```

### Importar una contabilidad propia

Para traer el diario de otro programa, prepáralo con la **plantilla del laboratorio**: una fila por apunte con
`fecha;asiento;tipo;cuenta;nombre;debe;haber;concepto;documento`, subcuentas de la misma longitud y asientos
cuadrados. El ERP también lee directamente los diarios en Excel y los de Business Central (CSV).

## Hoja de ruta

- [x] **v0.1.0**: base de datos contable (PGC, asientos, informes en SQL, RLS)
- [x] **v0.2.0**: base de datos en inglés al estilo BC/SAP e interfaz bilingüe
- [x] **v0.3.0**: plan de cuentas, asientos con cuadre en vivo y libro diario en la web
- [x] **v0.4.0**: empresas demo de solo lectura y límites por usuario
- [x] **v0.5.0**: importación de subcuentas desde CSV con vista previa y validación
- [x] **v0.6.0**: terceros con subcuenta automática y validación de NIF/NIE/CIF
- [x] **v0.7.0**: configuración de impuestos IVA/IGIC
- [x] **v0.8.0**: registro de facturas recibidas y emitidas, rectificativas y libro registro
- [x] **v0.9.0**: liquidación trimestral de IVA/IGIC (modelos 303 / 420)
- [x] **v0.10.0**: sumas y saldos, libro mayor y saldos anómalos
- [x] **v0.11.0 – v0.13.1**: menú por áreas, diario con rango de fechas, anulación de asientos, demo sin registro y selector de idioma con bandera
- [x] **v0.14.0**: balance de situación y PyG (modelo PYMES del PGC)
- [x] **v0.15.0**: cierre del ejercicio (regularización, cierre, apertura y reapertura)
- [x] **v0.16.0**: retención IRPF (111/115) y operaciones exentas, exportaciones, intracomunitarias y no sujetas
- [x] **v0.17.0**: inversión del sujeto pasivo, adquisiciones intracomunitarias y recargo de equivalencia
- [x] **v0.18.0**: prorrata general (casos especiales de IVA/IGIC completos)
- [x] **v0.19.0**: Modo auditor (1): importación de diarios en Excel y de Business Central
- [x] **v0.20.0**: Modo auditor (2): estado de flujos de efectivo por los dos métodos, con cuadre del auditor
- [x] **v0.21.0**: Modo auditor (3): ratios (liquidez, solvencia, endeudamiento, rentabilidad, PMC / PMP)
- [x] **v0.22.0**: Analista IA con modelos open source (Cloudflare Workers AI)
- [x] **v0.23.0**: Tutor de asientos con IA, validado por el ERP
- [x] **v0.24.0**: accesos y titulares de los datos (rol Miembro), cuota de IA y opiniones sobre la IA
- [x] **v0.25.0**: Inicio guiado, modo Básico/Auditor, rutas, estados vacíos y de carga, integración continua
- [x] **v0.26.0**: errores en lenguaje claro, pantalla de entrada y plantillas de asientos
- [x] **v0.27.0**: glosario en la app, accesibilidad, colores e iconos, capturas en el README
- [x] **v0.28.0**: seguridad (cabeceras, IA endurecida, CAPTCHA, limpieza de invitados y tests de la web)
- [x] **v0.29.0**: libro mayor rápido con diarios grandes, borrar empresa, fecha de trabajo y rastro contable
- [x] **v0.29.1**: seguridad (solo el propietario nombra titulares de los datos), licencia MIT, SECURITY.md y Dependabot
- [x] **v0.30.0**: Inicio con indicadores, Balance y PyG comparativos, cascada del EFE, evolución de ratios, Excel e imprimir
- [x] **v0.31.0**: IA guiada por reglas (retenciones calculadas por el ERP desde la ficha del tercero) y panel de uso de la web
- [x] **v0.32.0**: cobros y pagos contra la factura, vencimientos y antigüedad de saldos
- [x] **v0.33.0**: cuentas controladas (modo estricto o guiado) y comprobaciones del auditor
- [x] **v0.33.1**: arreglos de una revisión externa, ADR en UTF-8 y volcado de funciones para estudiarlas
- [x] **v0.34.0**: fiabilidad contable: invariantes con operaciones al azar y supuestos de referencia calculados desde la norma
- [x] **v0.35.0**: inmovilizado: fichas, cuadro de amortización, asiento, baja y venta con resultado, y su tabla fiscal
- [x] **v0.36.0**: ajustes de cierre I: periodificaciones y deterioro de clientes, con su reversión y sus comprobaciones
- [x] **v0.37.0**: ajustes de cierre II: provisiones, deterioro del inmovilizado, inventario del cierre y asistente de cierre
- [x] **v0.38.0**: nóminas: cotizaciones del año, recibo, asiento con las pagas extra, pagos y la 4751 cuadrada con el 111
- [x] **v0.39.0**: modelos 303 / 420 con sus casillas, resúmenes 390 / 425, 347 y 349, y base documental (fuentes oficiales 📘)
- [x] **v0.40.0**: catálogo de operaciones («dónde se registra»), 14 supuestos autocorregidos (Practicar) y «Evaluar la IA»
- [x] **v0.40.1**: el corrector solo admite cuentas válidas del PGC (la 4009 no es la 400)
- [x] **v0.41.0**: Impuesto sobre Sociedades en el cierre: base imponible, cuota, bases negativas e impuesto diferido
- [x] **v0.41.1 · v0.41.2**: mejoras de uso: pantalla ancha, menú en acordeón, asientos en una línea y panel de IA
- [x] **v0.42.0**: operaciones societarias: capital, reparto del resultado con reserva legal, dividendos y pérdidas
- [x] **v0.43.0**: financiación: préstamos a coste amortizado (tipo de interés efectivo) y arrendamiento financiero
- [x] **v0.44.0**: subvenciones, grupos 8 y 9 y estado de cambios en el patrimonio neto
- [x] **v0.45.0**: caso completo de principio a fin, y cuatro arreglos del estado de flujos de efectivo
- [x] **v0.46.0**: pantalla «Casos»: cargar el caso completo o hasta el cierre, y compararlo
- [x] **v0.47.0**: mejoras de uso: contabilidad mes a mes, fecha rápida y pantalla «Asientos»
- [x] **v0.48.0**: PGC de estudio: cuentas, fichas, normas de valoración y principios, también desde Nuevo asiento
- [x] **v0.49.0**: empresas temporales: los registrados importan su diario (con IA) y se borra solo
- [x] **v0.50.0**: puente a Power BI: esquema `bi` de solo lectura y guía para construir el informe con Claude Code
- [x] **v0.51.0**: mes rápido y simulación con los asientos en edición en los informes
- [x] **v0.52.0**: barra superior con tableros: el «Resumen de dirección», desde un catálogo en la base de datos
- [x] **v0.53.0**: tablero «Rentabilidad y márgenes»
- [x] **v0.54.0**: tablero «Tesorería y circulante»
- [x] **v0.55.0**: tablero «Impuestos»
- [x] **v0.56.0**: tablero «Ventas y gastos»
- [x] **v0.57.0**: tablero «Calidad de la contabilidad» y aviso de saldos al revés en el Balance
- [x] **v0.57.1**: documentación al día (modelo de datos, glosario, seguridad, README de la web)
- [x] **v0.58.0**: permisos «lo tuyo, todo; lo de otro, nada», con la matriz y la prueba guardiana
- [x] **v0.59.0**: empresas sintéticas con semilla (la misma contabilidad para todos, con su huella)
- [x] **v0.59.1**: la sintética por tandas (límite de Supabase) y diálogo de confirmación al crear
- [x] **v0.59.2**: el proveedor con saldo deudor, en Otros deudores (sin compensar y con su aviso)
- [x] **v0.59.3**: portada nueva (lema, captura de la aplicación con datos ficticios, funciones y enlaces del autor)
- [x] **v0.60.0**: el Balance en los tres modelos del PGC (PYMES, abreviado y normal)
- [x] **v0.60.1**: revisión ética de los textos (sin nombres de programas comerciales; control antes o después)
- [x] **v0.60.2**: correcciones del Impuesto sobre Sociedades (microempresa 2025 y desde 2027; período impositivo de menos de un año) y prueba del borrado completo
- [x] **v0.60.3**: correctoras del activo en el Balance, escrituras directas por la API cerradas (la guardiana vigila también las tablas) y bitácora sin cifras de diarios de estudio
- [x] **v0.60.4**: logo nuevo, grupos 8 y 9 en «Ajustes por cambios de valor» y correcciones del vídeo 02
- [x] **v0.60.5**: nadie toca los asientos por la puerta de atrás (líneas, contabilizar, terceros), avisos de la IA, diagnóstico con la seguridad y textos sin los diarios de estudio
- [x] **v0.60.6**: operaciones societarias según la LSC (reparto con pérdidas, reducción de capital, art. 326), ajustes de la empresa y meses protegidos, cuota de IA devuelta si falla
- [x] **v0.60.7**: el Balance «comparado con el compensado» (lo que esconde y sus ratios), el menú «Auditorías» con el tablero «Saldos al revés» y la caja en negativo en el activo, restando en la tesorería
- [x] **v0.60.8**: correcciones de la etapa: el cierre de los grupos 8 y 9 contra su cuenta del PGC (133, 1340, 1341, 135), el ECPN con las transferencias en su sitio, el plazo de pago de la Ley 3/2004, textos y seguridad
- [x] **v0.60.9**: cierre de la etapa de correcciones: la cifra de negocios de un año corto se eleva al año para sugerir el régimen del Impuesto sobre Sociedades, el aviso del primer período impositivo, la portada «Un laboratorio para aprender contabilidad española» y textos revisados contra la norma
- [x] **v0.60.10**: partidas específicas del Balance de la norma 6.ª (diferencia de conversión y deuda con características especiales), cuentas con apuntes protegidas, el diagnóstico avisa de roles que saltan el RLS y la guía de Power BI corregida
- [x] **v0.60.11**: la sociedad nueva eleva al año su cifra para sugerir el régimen del Impuesto sobre Sociedades, el tercero siempre de su empresa, textos de norma y revisión ética, y modo oscuro también en los controles del navegador
- [x] **v0.61.0**: tableros que cuentan una historia (fase 2): el «Resumen de dirección» por preguntas, con una frase resumen hecha con reglas fijas, la cascada de las ventas al resultado y los ratios sobre su zona; y los Ratios en tarjetas con la fórmula a la vista
- [x] **v0.61.1**: la PyG y el Balance que se explican: % sobre ventas, la variación con el color de su efecto, las desviaciones grandes, la cascada del cambio del resultado y los márgenes; el peso de cada masa del Balance, ✕ en los saldos imposibles y los descubiertos junto al efectivo en el Resumen
- [x] **v0.61.2**: auditoría a la vista: «Saldos al revés» en tabla, las reglas que sigue cada informe (R1 a R8), dos vistas de control para cuadrar Power BI a cualquier fin de mes y la liquidación de IVA/IGIC que compara cada lado con el libro registro
- [x] **v0.62.0**: Tesorería I: la ficha de cada caja, banco o póliza con su saldo y lo disponible, traspasos entre cuentas propias, anticipos con su factura que se descuentan en la final y el historial de los pagos anulados
- [x] **v0.62.1**: Tesorería II: la previsión a 13 semanas (partidas abiertas con el retraso real de cada cliente, préstamos, impuestos, nóminas y partidas manuales) y la caja en negativo que en modo guiado avisa en vez de bloquear
- [x] **v0.62.2**: Tesorería III: la conciliación bancaria con extractos de práctica (emparejamiento automático y a mano, comisiones e intereses desde la conciliación, estado de conciliación, cierre y reapertura) y los anticipos de inmovilizado (239/209)
- [x] **v0.63.0**: interfaz por áreas: las áreas en pestañas arriba y una cinta con las pantallas de cada área en grupos (sustituye al menú lateral)
- [x] **v0.64.0**: Cartera de efectos I: letras y pagarés desde las facturas pendientes, remesas al cobro de práctica, cobro con comisión, impagados y su cobro
- [x] **v0.64.1**: Cartera de efectos II: remesas al descuento (intereses y comisión), vencimiento atendido o impagado, factoring con y sin recurso, riesgo vivo y aviso del auditor
- [x] **v0.64.2**: el Balance de apertura: hoy, apertura y cierre del año anterior con la variación del año, y el asiento de apertura a mano el primer año
- [x] **v0.65.0**: análisis horizontal y vertical de varios ejercicios, el ciclo del dinero (periodo medio de maduración y NOF) y el Balance comparado con la misma fecha del año anterior
- [x] **v0.65.1**: la memoria de las cuentas anuales (modelo PYMES): las cifras que rellena el ERP y los textos del alumno
- [x] **v0.66.0**: portada nueva con el acceso arriba, cuatro gráficos de muestra con datos ficticios y, tras registrarse, el alta de la primera empresa
- [x] **v0.66.1**: portada clara, con la vista de la app hecha con código y los gráficos de muestra en euros (EBITDA, real y previsto) y el botón de tema claro / oscuro
- [x] **v0.66.2**: portada con «El recorrido de una factura», la captura real de la app, un solo color de acento y la guía de diseño (`docs/DESIGN.md`)
- [ ] **v0.63.1**: Inicio nuevo, buscador «Ir a…» y botón «Nuevo»
- [ ] Más botones en la barra superior
- [ ] Ontología contable y chat con la IA (consulta, nunca calcula)
- [ ] Más informes en Power BI e incrustarlos en el ERP con RLS por empresa
- [ ] Contabilidad analítica y presupuesto frente a real
- [ ] Después: existencias permanentes, RIC y ZEC (fiscalidad canaria), cartera de efectos

*Proyecto de estudio: los tipos impositivos y las reglas fiscales se contrastan con la AEAT y la ATC; no es
asesoramiento fiscal. Las respuestas de la IA son orientativas y siempre se revisan antes de contabilizar.*

## Autor

**Diosvely Perez Arteaga** · Controller financiero en transición hacia Data & ERP · Canarias, España.
Proyecto personal de aprendizaje: sugerencias y comentarios bienvenidos en *Issues*.

Publicado con licencia **MIT** ([LICENSE](LICENSE)): puedes usarlo, modificarlo y compartirlo citando la autoría.
