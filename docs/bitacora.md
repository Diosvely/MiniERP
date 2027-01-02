# Bitácora del proyecto

Diario del proceso: qué se hizo, qué se aprendió y qué queda pendiente. Una entrada por sesión de trabajo.

---

## 2026-09-29 · Arranque del repositorio

- Se crea el repositorio Git desde el primer minuto, con la estructura de carpetas documentada en el README.
- Decisión de infraestructura: base de datos en un **schema `conta` dentro de un proyecto Supabase existente**
  (ver `docs/decisiones/0001-infraestructura.md`).

## 2026-09-29 · v0.1.0 · Base de datos contable

**Qué se hizo**
- 6 migraciones SQL en `database/migrations/` (núcleo, PGC, terceros/impuestos, asientos, informes, seguridad).
- Pruebas automáticas (`database/tests/test_fase1.sql`) ejecutadas en PostgreSQL 16 local: 31 comprobaciones OK.
- Datos de ejemplo con dos empresas para comparar IGIC (Canarias, servicios) e IVA (Península, retail).

**Lo que se aprende en esta fase**
- Plan de cuentas en dos niveles (plantilla PGC + cuentas de la empresa), como SAP (SKA1/SKB1) y BC.
- Cuentas de título (no admiten apuntes) frente a subcuentas (donde se apunta).
- Por qué un asiento contabilizado no se borra: se anula con un contraasiento y ambos quedan en el diario.
- El PGC solo nombra el IVA en 472/477: el IGIC usa esas cuentas con subcuentas propias (4721…, 4771…).
- Una factura de profesional en Canarias: gasto + IGIC soportado − retención IRPF (4751) = total a pagar.

**Decisiones**: ADR 0001 (infraestructura) y ADR 0002 (asientos) en `docs/decisiones/`.

**Siguiente paso**: ejecutar las migraciones en Supabase y empezar el frontend (v0.2.0).


## 2026-09-29 · Instalación en Supabase
   - Ejecutadas las migraciones 0001–0006 en Supabase.
   - Schema `conta` expuesto en la Data API.
   - Repositorio gestionado desde VS Code y publicado en GitHub.
   
## 2026-09-30 · Base de datos en inglés (schema erp)
   - Nombres técnicos en inglés al estilo BC / SAP, comentarios en español (ADR 0003).
   - Reset en Supabase: borrado `conta`, ejecutadas 0001–0006 de `erp`, expuesto `erp` en la Data API.
   - Comprobado: 11 tablas con RLS, 352 cuentas con nombre en inglés, 12 tipos IVA/IGIC.
   - Aprendido: `git switch -c` crea una rama; `git switch` solo cambia a una que ya existe.
   
## 2026-09-30 · v0.2.0 · Primera pantalla web (bilingüe)
- Frontend React + Vite en /frontend, conectado a Supabase (schema erp).
- Login con correo y contraseña, listado y alta de empresas (copia PGC + ejercicio automáticos).
- Interfaz en español / inglés con diccionarios en src/i18n; idioma guardado por usuario en erp.user_settings.
- Probado: registro, alta de empresa (352 cuentas, 12 periodos) y el idioma se mantiene al volver a entrar.
- Aprendido: componentes y Context de React, variables VITE_ en .env.local, merge entre ramas.

## 2026-09-30 · v0.2.0 · Web publicada en Cloudflare Pages
- Producción: https://minierp-6ty.pages.dev (se publica sola con cada push a main).
- Root directory = frontend; variables VITE_SUPABASE_URL / VITE_SUPABASE_KEY en Cloudflare.
- Supabase Auth: Site URL y Redirect URLs configuradas (producción, ramas y localhost).
- Probado en el móvil: mismo usuario, mismo idioma y mismas empresas que en el ordenador.


## 2026-09-30 · v0.3.0 · Primeros asientos desde la web
- Pantalla de empresa con pestañas: Nuevo asiento · Libro diario · Cuentas.
- Alta de subcuentas validada por la base de datos (longitud y cuenta PGC madre).
- Formulario de asiento con cuadre en vivo, cálculo en céntimos, botón "=" y contabilización con post_entry().
- Libro diario desde la vista v_general_journal, bilingüe y con formato de importes por idioma.
- Probado: constitución (572/100) y factura con IGIC (430/705/477).
- Aprendido: organizar en carpeta components/, props y comunicación padre-hijo en React.
  Error típico: crear un archivo fuera de src (Vite no lo encuentra).
  
## 2026-10-01 · Empresas demo y límites por usuario (v0.4.0)
- Migración 0007: perfiles de aplicación (owner sin límite / member con 1 empresa) y empresas demo.
- Una empresa demo la lee cualquier usuario registrado; solo sus miembros la editan (RLS).
- El límite de empresas y la publicación como demo se controlan con un trigger en la base de datos.
- Web: listas "Mis empresas" / "Empresas de demostración", etiqueta DEMO, modo solo lectura,
  botón "Publicar como demo" (solo owner) y aviso de límite.
- Probado con un segundo usuario en ventana de incógnito.
- Aprendido: perfiles de aplicación frente a roles por empresa; redefinir una función (can_read)
  cambia la seguridad de todas las tablas que la usan

## 2026-10-02 · Importación de subcuentas desde CSV (v0.5.0)
- Migración 0008: función import_posting_accounts(empresa, filas, dry_run).
  Vista previa (dry_run) → valida cada fila sin guardar; importación real → todo o nada.
  Estados: nueva / actualiza (renombra) / error (longitud, sin cuenta PGC, duplicada, sin nombre, letras).
- Web: csv.js reutilizable (BOM de Excel, ; o , como separador, UTF-8 o Windows-1252) y pantalla
  de importación con plantilla descargable.
- Probado con el plan de una empresa de prueba (nombre y datos inventados): 62 subcuentas importadas, errores
  detectados y reimportación.
- Referencia ERP: crear o actualizar como los Configuration Packages de Business Central;
  validación previa y todo o nada como el Migration Cockpit de SAP.
  
 ## 2026-10-03 · v0.6.0 · J1 Terceros

**Qué se hizo**
- Migración `0009_partners.sql`: ficha de tercero ampliada (email, dirección, país, bloqueado),
  validación de NIF/NIE/CIF con letra o dígito de control, alta con subcuenta automática o vinculada,
  control de duplicados por NIF + tipo, vínculo automático apunte → tercero y vista `v_partners` con saldo.
- Pantalla **Terceros** (ES/EN): alta, filtros por tipo, búsqueda y saldo deudor/acreedor.
- Pruebas: `test_fase4_partners.sql` (11 comprobaciones) y pruebas manuales en la web.

**Lo que se aprende en esta fase**
- Cliente 430 (actividad principal), proveedor 400 (mercaderías, grupo 60),
  acreedor 410 (servicios, grupo 62) y deudor 440 (operaciones ajenas a la actividad).
- Subcuenta por tercero (lo habitual en España) frente a la cuenta colectiva con detalle aparte
  (BC posting groups, SAP reconciliation account).
- Un mismo NIF puede ser cliente y proveedor; dos veces cliente, no (duplicaría saldos y el modelo 347).
- Solo los asientos contabilizados mueven saldos; los borradores no.

**Decisiones**: ADR 0005 (registro de facturas desde contabilidad, modelo gestoría).

**Siguiente paso**: J2 · configuración de impuestos (cuentas 472/477 por tipo de IVA/IGIC).

## 2026-10-04 · v0.7.0 · J2 Configuración de impuestos

**Qué se hizo**
- Migración `0010_tax_setup.sql`: tablas `tax_setup` (subcuenta 472/477 por tipo) y
  `tax_settlement_setup` (4750/4700 por impuesto), asistente `setup_taxes`, vínculo automático
  apunte → tipo de impuesto y vistas para la web.
- Reglas contables en la base de datos: soportado solo en 472, repercutido en 477,
  liquidación en 4750 / 4700; un tipo en uso no puede quedarse sin cuentas.
- Corrección de seguridad: `can_write` e `is_admin` devuelven siempre true/false (nunca null).
- Pantalla **Impuestos** (ES/EN), solo editable por el administrador de la empresa.
- Pruebas: `test_fase5_taxes.sql` (14 comprobaciones) y pruebas manuales en la web.

**Lo que se aprende en esta fase**
- El IVA/IGIC no es gasto ni ingreso: el soportado (472) es un derecho frente a Hacienda
  y el repercutido (477) una deuda.
- Liquidación trimestral: 477 − 472 → 4750 si sale a pagar · 4700 si sale a devolver o compensar.
- Una subcuenta por tipo (4721xxxx IGIC, 4720xxxx IVA): el mayor ya separa las cuotas por tipo.
- Equivalencias: BC VAT Posting Setup · SAP OB40 · la tabla de tipos de IVA de cualquier programa contable.

**Decisiones**: ADR 0006 (configuración de impuestos).

**Siguiente paso**: J3 · registro de facturas recibidas y emitidas.

## 2026-10-05 · v0.8.0 · J3 Registro de facturas

**Qué se hizo**
- Migración `0011_invoices.sql`: facturas recibidas y emitidas (normales y rectificativas) con su asiento
  contabilizado, libro registro por tipo de impuesto y numeración correlativa sin huecos
  (F / R emitidas · C / CR nº de registro de recibidas).
- Motor único en la base de datos: `preview_invoice` (vista previa sin guardar) y `post_invoice` (todo o nada).
- Controles: factura duplicada del proveedor, rectificativa con factura de origen, cuentas por grupo
  (compras 6/2 · ventas 7), tercero del tipo correcto, tipo de impuesto configurado, fechas y total negativo.
- Facturas inmutables: se corrigen con rectificativa; su asiento no se puede anular suelto.
- Pantalla **Facturas** (ES/EN): Recibidas / Emitidas, "Ver asiento" obligatorio antes de registrar.
- Pruebas: `test_fase6_invoices.sql` (24 comprobaciones) y pruebas manuales en la web.

**Lo que se aprende en esta fase**
- Regla del lado: la base de una compra va al Debe y la de una venta al Haber; la cuota va al mismo lado
  que su base; el tercero, al contrario por el total.
- Las cuentas 606/608/609 y 706/708/709 restan: van al lado contrario y reducen también la cuota.
- La rectificativa invierte todo y reduce el IVA/IGIC deducido o repercutido.
- La cuota se calcula por factura y tipo (no línea a línea) y el 0 % / exento va igualmente al libro registro.

**Decisiones**: ADR 0005 (registro de facturas desde contabilidad), fase A completada.

**Siguiente paso**: J4 · liquidación trimestral (477 − 472 → 4750 / 4700) y borradores de los modelos 420 / 303.

## 2026-10-05 · v0.9.0 · J4 Liquidación trimestral de IVA / IGIC

**Qué se hizo**
- Migración `0012_tax_settlement.sql`: borrador del modelo 303 / 420 por tipo, liquidación con asiento
  (477 − 472 → 4750 / 4700), compensación automática de cuotas de periodos anteriores, devolución en el 4T,
  bloqueo del trimestre liquidado y "deshacer" la última liquidación con contraasiento.
- Control auditor: cuadre libro registro ↔ saldo de las 472/477; si no cuadra hay que aceptarlo
  expresamente y la diferencia queda guardada.
- Pantalla **Liquidación** (ES/EN).
- Pruebas: `test_fase7_settlement.sql` (14 comprobaciones) y empresa de prueba con 1T a compensar y 2T a ingresar.
- Incidencia de Git: los PR de v0.6.0–v0.8.0 solo llevaron el frontend (`git add .` desde `frontend`);
  corregido con un commit `chore` desde la raíz. Desde ahora: `git add -A` desde la raíz.

**Lo que se aprende en esta fase**
- El IVA/IGIC soportado y repercutido se saldan cada trimestre; la diferencia es una deuda (4750)
  o un derecho (4700) frente a Hacienda.
- Un resultado negativo se compensa en los trimestres siguientes; la devolución se pide en el último periodo.
- Lo que se declara sale del libro registro; si la contabilidad no coincide hay asientos manuales que revisar.
- Un trimestre declarado no se toca: la factura que llega tarde se registra en el periodo siguiente.

**Decisiones**: ADR 0007 (liquidación trimestral).

**Siguiente paso**: decidir entre J5 (casos especiales de IVA/IGIC) o el bloque I (mayor, sumas y saldos y saldos anómalos).

## 2026-10-05 · v0.10.0 · Bloque I · Informes y saldos anómalos

**Qué se hizo**
- Migración `0013_balance_rules.sql`: catálogo de naturaleza de saldos por prefijo PGC (~70 reglas con
  reclasificación, gravedad y explicación ES/EN), informe `balance_anomalies` y bloqueo opcional de saldo
  inverso por subcuenta (caja 570/571 bloqueada por defecto).
- Pantalla **Informes** (ES/EN): sumas y saldos por nivel y fecha de corte, libro mayor con saldo D/H
  y drill-down, y listado de saldos anómalos.
- Pruebas: `test_fase8_balances.sql` y pruebas manuales (banco en descubierto, caja bloqueada).

**Lo que se aprende en esta fase**
- Naturaleza del saldo: activos y gastos deudores; patrimonio, pasivos e ingresos acreedores;
  las correctoras (28, 29, 39, 49, 59, 606/608/609, 706/708/709) al revés.
- Un saldo inverso no siempre es error, pero se revisa y se reclasifica al cierre:
  572 → 5201 · 430 → 438 · 400 → 407 · 4750 ↔ 4700. La caja acreedora es imposible.
- El PGC no permite compensar activos con pasivos: un descubierto es una deuda, no un banco negativo.

**Decisiones**: ADR 0008 (naturaleza de saldos).

**Siguiente paso**: J5 · casos especiales de IVA/IGIC.

## 2026-10-05 · v0.11.0 · K1 Menú por áreas

**Qué se hizo**
- Navegación de la empresa reorganizada en 5 áreas: Contabilidad · Facturas · Impuestos · Informes ·
  Datos maestros (antes, 8 pestañas en fila).
- Ordenador: barra lateral fija y ruta "Área › Pantalla"; móvil: botón ☰ con menú desplegable.
- Recuerda la última pantalla abierta de cada empresa; las pantallas de escritura se ocultan en solo lectura.
- Textos de ayuda actualizados ("pestaña X" → "Área › Pantalla").

**Lo que se aprende en esta fase**
- Los ERP organizan la navegación por áreas funcionales: Role Center de Business Central,
  Launchpad de SAP Fiori. "Datos maestros" (master data) agrupa lo que no es movimiento:
  plan de cuentas y terceros.

**Siguiente paso**: K2 · libro diario con rango de fechas y anulación de asientos.

## 2026-10-05 · v0.12.0 · K2 Libro diario con rango de fechas y anulación de asientos

**Qué se hizo**
- Migración `0014_journal_reverse.sql`: `reverse_entry` con fecha y motivo de anulación, permisos,
  fecha no anterior al original y bloqueo para asientos de liquidación (las facturas ya lo estaban).
- `v_general_journal` con origen del asiento (manual, factura, liquidación, anulación) y enlaces
  "anula al nº" / "anulado por el nº".
- Libro diario con filtro desde/hasta, búsqueda (concepto, documento, nº, cuenta), totales del filtro
  y botón "Anular asiento" con confirmación en dos pasos.
- Pruebas: `test_fase9_reverse.sql` y pruebas manuales (anulación de un cargo duplicado del banco).

**Lo que se aprende en esta fase**
- El diario no se altera: un error se corrige con un contraasiento enlazado (BC Reverse Transaction,
  SAP FB08), con fecha y motivo para la pista de auditoría.
- Cada operación se corrige por su circuito: asiento manual → anulación · factura → rectificativa ·
  liquidación → deshacer liquidación.
- Si el periodo original está cerrado, la anulación se fecha en el primer periodo abierto.

**Siguiente paso**: K3 · acceso a las empresas demo sin registrarse.


## 2026-10-06 · v0.13.0 · K3 Acceso a las demos sin registrarse

**Qué se hizo**
- Migración `0015_guest_access.sql`: los usuarios anónimos de Supabase son "invitados" (`is_anonymous`),
  con perfil `guest`, 0 empresas y `can_write` / `is_admin` siempre falsos; solo leen las empresas demo.
- Supabase: activados los "anonymous sign-ins" (después de la migración, nunca antes).
- Web: botón "Ver la demo sin registrarme", enlace directo `/?demo`, aviso de solo lectura
  y tarjeta "Compartir la demo" para el propietario.
- Pruebas: `test_fase10_guest.sql` (el invitado ve la demo, no ve las privadas y no puede escribir nada).

**Lo que se aprende en esta fase**
- Las empresas demo de los ERP (CRONUS en Business Central, IDES en SAP) se exploran sin tocar datos reales.
- La seguridad se decide en la base de datos: la pantalla solo oculta botones.
- El orden de despliegue importa: primero las reglas, después se abre la puerta.

**Decisiones**: ADR 0009 (acceso de invitados).

**Siguiente paso**: J5 · casos especiales de IVA/IGIC.

## 2026-10-06 · v0.13.1 · Detalles de UX y documentación

**Qué se hizo**
- `docs/guia-git.md`: guía de Git en formato plantilla (ciclo rama → commit → pull request → etiqueta,
  nombres de ramas, mensajes, versiones y problemas frecuentes). Sustituye a la carpeta `Codigo GIT`.
- Selector de idioma con bandera (SVG, porque Windows no muestra los emojis de banderas).
- Cabeceras de área del menú en banda gris no pulsable, como las secciones de navegación de BC / SAP Fiori.
- README actualizado a la v0.13.1.

**Lo que se aprende en esta fase**
- Documentar el proceso (Git incluido) es parte del proyecto: cualquiera puede repetirlo sin preguntar.
- En navegación, lo que agrupa no debe parecer un botón.

**Siguiente paso**: J5 · casos especiales de IVA/IGIC.

## 2026-10-06 · v0.14.0 · Bloque L Balance de situación y Pérdidas y Ganancias

**Qué se hizo**
- Migración `0016_financial_statements.sql`: estructura de los modelos PYMES del PGC (partidas ES/EN y
  jerarquía) y clasificación de cuentas por prefijo con doble destino según el saldo de cada subcuenta.
- `financial_statement` (importes del año y del anterior), `fs_line_accounts` (cuentas de cada partida).
- Pantallas: Informes › Balance de situación y Pérdidas y ganancias, con cuadre, fecha de corte,
  drill-down y negativos entre paréntesis.
- Importes con separador de miles siempre (2.900,00).
- Pruebas: `test_fase11_statements.sql` (balance cuadrado, saldos inversos en su masa, PyG y año anterior).

**Lo que se aprende en esta fase**
- El PGC prohíbe compensar: cada subcuenta va a su partida según su saldo (banco en descubierto al pasivo,
  anticipo de cliente a otros acreedores, anticipo a proveedor en existencias).
- Mientras no se cierra el ejercicio, el resultado (grupos 6 y 7) forma parte del patrimonio neto:
  el "D) Resultado del ejercicio" de la PyG es el "VII. Resultado del ejercicio" del balance.
- Los estados solo leen el diario: sirven igual para asientos manuales, facturas o diarios importados.

**Decisiones**: ADR 0010 (visión: laboratorio de práctica) y ADR 0011 (estados financieros e importación).

**Siguiente paso**: cierre del ejercicio (regularización, cierre y apertura).


## 2026-10-06 · v0.15.0 · Bloque M Cierre del ejercicio

**Qué se hizo**
- Migración `0017_year_closing.sql`: asistente de cierre (`year_closing_preview`, `close_fiscal_year`,
  `reopen_fiscal_year`) y tabla `year_closings` con el historial de cierres.
- Cuatro pasos: comprobaciones, regularización (6 y 7 contra la 129) a 31/12, cierre de las cuentas de balance
  a 31/12 y apertura del año siguiente a 01/01. El ejercicio queda cerrado.
- Reapertura con contraasientos, del año más reciente al más antiguo.
- Bloqueos: no se contabiliza en un año cerrado, el estado no se cambia a mano, los asientos del cierre
  no se anulan desde el diario y solo el administrador cierra.
- Balance y PyG excluyen regularización y cierre: se ven igual antes y después de cerrar.
- Pantalla Contabilidad › Cierre del ejercicio, y etiqueta 🔒 Cierre en el libro diario.
- Pruebas: `test_fase12_closing.sql`.

**Lo que se aprende en esta fase**
- La regularización convierte el resultado de la PyG en una cuenta de patrimonio neto, la 129.
- El cierre y la apertura son el mismo asiento con Debe y Haber cambiados: el balance final de un año
  es el balance inicial del siguiente (continuidad del registro contable; la uniformidad es otra cosa:
  mantener los mismos criterios de un ejercicio a otro).
- La 129 abre con el resultado pendiente de aplicar; la junta decide su destino (reservas, dividendos o la 121).
- Un ejercicio cerrado no se toca: si aparece un ajuste, se reabre y la traza queda en el diario.

**Decisiones**: ADR 0012 (cierre del ejercicio).

**Siguiente paso**: Modo auditor (importación de diarios, estado de flujos de efectivo y ratios).

## 2026-10-07 · v0.16.0 · Bloque J5 (parte 1) Retención IRPF y operaciones sin cuota

**Qué se hizo**
- Migración `0018_withholding_exempt.sql`:
  - tipos sin cuota con su causa del libro registro / SII: E1 exenta art. 20, E2 exportación,
    E5 entrega intracomunitaria y N2 no sujeta (IVA e IGIC);
  - reglas del motor de facturas: exportación e intracomunitaria solo en ventas; intracomunitaria solo a clientes
    de la UE; exportación y no sujeta solo con terceros de fuera del territorio de la empresa;
  - retenciones IRPF (15 %, 7 % y 19 %): 4751 en compras (modelos 111 / 115) y 473 en ventas;
    el tercero queda por base + cuota − retención;
  - configuración automática de las retenciones al configurar el IVA / IGIC (también en las empresas existentes);
  - `v_withholding_register` y `withholding_summary` (resumen trimestral por modelo).
- Factura: selector de retención, líquido a pagar / cobrar, tipos sin cuota con su causa y aviso de tercero de otro territorio.
- Nueva pantalla Impuestos › Retenciones IRPF (borrador de los modelos 111 y 115, soportadas y detalle por factura).
- Pruebas: `test_fase13_withholding.sql` (y recuentos actualizados en las fases 5 y 10).

**Lo que se aprende en esta fase**
- La retención se calcula sobre la base, nunca sobre el IVA o el IGIC; no es un gasto, es un impuesto del proveedor
  que la empresa adelanta a Hacienda.
- Las ventas desde la Península a Canarias son exportaciones (Canarias está fuera del territorio del IVA),
  y las de Canarias a la Península son exportaciones a efectos del IGIC.
- Una venta de bienes a otro país de la UE no es una exportación: es una entrega intracomunitaria.
- Exenta y no sujeta no son lo mismo: la exenta es una operación sujeta al impuesto que la ley libera;
  la no sujeta queda fuera porque, según las reglas de localización, no ocurre en el territorio.

**Decisiones**: ADR 0013 (retenciones y causas de exención).

**Siguiente paso**: J5 parte 2: inversión del sujeto pasivo y recargo de equivalencia.

## 2026-10-07 · v0.17.0 · Bloque J5 (parte 2) Inversión del sujeto pasivo y recargo de equivalencia

**Qué se hizo**
- Migración `0019_reverse_charge_surcharge.sql`:
  - tipos nuevos: adquisición intracomunitaria (VAT21/10/4_AIB), inversión del sujeto pasivo (VAT21/10_ISP, IGIC7_ISP)
    y venta del minorista en recargo (VAT_RE_INC);
  - subcuentas propias que se crean solas: 472/477 …8… (AIB), …9… (ISP) y 4770 7… (recargo repercutido);
  - régimen de IVA de la empresa (general / recargo de equivalencia, solo en la Península) y marca "cliente en recargo";
  - motor de facturas: ISP y AIB (472 Debe = 477 Haber, el proveedor cobra solo la base); venta a cliente en recargo
    (IVA + recargo); compra del minorista (IVA y recargo no deducibles a la cuenta del gasto);
  - liquidación 303/420: el ISP devenga y deduce, el recargo se ingresa, lo no deducible no cuenta; el cuadre se mantiene.
- Web: régimen de IVA en Impuestos, cliente en recargo en Terceros (insignia RE), totales de la factura con recargo
  y autorrepercutido, y casillas del borrador con recargo e ISP.
- Pruebas: `test_fase14_reverse_charge.sql` (y recuentos actualizados en las fases 5 y 10).

**Lo que se aprende en esta fase**
- En la inversión del sujeto pasivo el impuesto lo declara quien compra: se lo repercute (477) y se lo soporta (472).
  Si es deducible, el efecto es cero, pero queda declarado: así Hacienda controla las operaciones con el extranjero y las obras.
- Una compra de bienes a la UE no es una importación: es una adquisición intracomunitaria, y no hay aduana.
- El recargo de equivalencia traslada al mayorista la recaudación del IVA del minorista: el minorista paga más, no deduce nada y no presenta liquidaciones de IVA por esa actividad.

**Decisiones**: ADR 0014 (inversión del sujeto pasivo y recargo de equivalencia como códigos de impuesto).

**Siguiente paso**: J5 parte 3: prorrata general.


## 2026-10-07 · v0.18.0 · Bloque J5 (parte 3) Prorrata general

**Qué se hizo**
- Migración `0020_pro_rata.sql`:
  - tabla `pro_rata` (empresa, impuesto, año, provisional, definitiva, ajuste y asiento);
  - motor de facturas: con prorrata, la cuota de las compras se reparte entre la 472 (parte deducible)
    y la cuenta de la compra (parte no deducible); en el ISP se devenga entera y se deduce el porcentaje;
  - libro registro con lo deducido de cada tipo (`deductible_amount`) y relleno de las facturas existentes;
  - `pro_rata_calc` y `post_pro_rata_regularization`: definitiva = con derecho / total, redondeada a la unidad
    superior; ajuste a 31/12 con 6341 / 6391 contra la 472; la definitiva pasa a ser la provisional del año siguiente;
  - la liquidación del 4T incluye la casilla de regularización de la prorrata y mantiene el cuadre.
- Nueva pantalla Impuestos › Prorrata (provisional, cálculo de la definitiva, asiento y historial).
- Pruebas: `test_fase15_pro_rata.sql`.

**Lo que se aprende en esta fase**
- Prorrata = operaciones con derecho a deducir / total de operaciones; las exentas del art. 20 no dan derecho.
- Durante el año se deduce con la provisional (la definitiva del año anterior) y en el 4T se ajusta a la real.
- El IVA no deducible no es un impuesto aparte: es más coste de lo que se compra.
- Un redondeo a la unidad superior a favor del contribuyente (60,004 % → 61 %) también es una regla que hay que conocer.

**Bloque J5 completo**: retenciones, operaciones sin cuota, ISP, adquisiciones intracomunitarias,
recargo de equivalencia y prorrata.

**Decisiones**: ADR 0015 (prorrata).

**Siguiente paso**: Modo auditor (importación de diarios, estado de flujos de efectivo y ratios).

## 2026-10-08 · v0.19.0 · Modo auditor (parte 1) Importación de diarios

**Qué se hizo**
- Migración `0021_journal_import.sql`:
  - lotes de importación (`import_batches`) y filas temporales (`import_lines`) con la plantilla del laboratorio;
  - `import_start` (empresa nueva con los dígitos del fichero), `import_preview` (controles de auditor),
    `import_prepare` (ejercicios y subcuentas), `import_post_month` (contabiliza un mes en bloque)
    e `import_finish` (cierra un ejercicio por llamada: con los asientos del fichero o con nuestro asistente);
  - 10 cuentas del PGC que faltaban en la plantilla (633, 638, 644, 259, 293, 297, 598, 673, 796, 799);
  - sumas y saldos y saldos anómalos sin el asiento de cierre (opción "excluir cierre").
- Web: convertidores de diario en Excel, de Dynamics 365 Business Central y de la plantilla (`importers.js`) y pantalla Importar diario.
- Probado con varios diarios de estudio (privados, nunca en el repositorio): resultados y balances iguales a los
  del programa de origen.
- Pruebas: `test_fase16_import.sql` (con datos inventados).

**Lo que se aprende en esta fase**
- Cada programa exporta distinto: algunos diarios en Excel traen aperturas, regularizaciones y cierres; Business Central
  solo la regularización, porque arrastra los saldos sin asientos de cierre ni de apertura.
- Controles de auditor al recibir una contabilidad: cuadre por asiento, importes negativos, cuentas fuera del PGC
  y, sobre todo, que cada apertura coincida con el cierre anterior (en un diario apareció una reclasificación hecha
  directamente en la apertura).
- Un saldo inverso histórico (caja acreedora) no se corrige al importar: se documenta.

**Decisiones**: ADR 0016 (importación de diarios).

**Siguiente paso**: estado de flujos de efectivo (método directo e indirecto).

## 2026-10-08 · v0.20.0 · Estado de flujos de efectivo (directo e indirecto)

**Qué se hizo**
- Migración `0022_cash_flow.sql`:
  - catálogo de líneas del EFE (`cf_lines`: modelo normal del PGC y NIC 7);
  - clasificación de cuentas (`cf_mapping`);
  - funciones `cash_flow_statement`, `cf_line_accounts` y `cash_flow_check`.
- Pantalla **Informes › Flujos de efectivo**:
  - pestañas Indirecto / Directo, con la columna del año anterior y detalle por cuentas;
  - banda de cuadre con la 57;
  - comparación por actividades y los asientos que explican la diferencia.
- Prueba `test_fase17_cash_flow.sql` con datos inventados: préstamo, compra, amortización y venta con beneficio
  de un inmovilizado, nómina, intereses, impuesto, dividendo y ampliación de capital. Pasan las 17 fases.
- **Validado con los diarios de práctica** (privados): directo = indirecto = variación de la 57 en todos los ejercicios.

**Lo que se aprende en esta fase**
- Por qué los dos métodos dan el mismo total: cada asiento cuadra, así que lo que no es 57 explica la 57.
- El indirecto mira **variaciones de saldo**; el directo mira **cobros y pagos**. Por actividades solo difieren
  por los asientos sin dinero que mezclan actividades.
- La importancia de la **523 "Proveedores de inmovilizado"**:
  - Si una empresa compra inmovilizado a un proveedor normal (400) en lugar de a la 523, en esta versión el método
    directo del ERP miraba la cuenta del tercero y lo clasificaba como explotación. Se corrigió en la v0.45.0: el pago
    se clasifica por lo que se compra, no por la cuenta del proveedor (ADR 0045).
  - Si paga a proveedores con una póliza de crédito, es explotación para el indirecto y financiación para el directo.
- La línea 1 del indirecto es el **resultado antes de impuestos**. El impuesto (630) va al punto 4 por lo
  realmente pagado (4752).
- El EFE explica la caja, no el resultado. Una empresa con beneficio puede quedarse sin efectivo.

**Decisiones:** ADR del estado de flujos de efectivo en `docs/decisiones/`.

**Siguiente paso:** Modo auditor 3, ratios (liquidez, solvencia, endeudamiento, rentabilidad, PMC y PMP).


## 2026-10-08 · v0.21.0 · Ratios financieros (Modo auditor completo)

**Qué se hizo**
- Migración `0023_financial_ratios.sql`:
  - catálogo `ratio_defs` con 21 ratios en 5 grupos, cada uno con fórmula, explicación y zona de referencia (es / en);
  - función `financial_ratios`, que devuelve el valor, el año anterior, el numerador, el denominador y la valoración.
- Pantalla **Informes › Ratios**:
  - una tarjeta por grupo, con semáforo y evolución frente al año anterior;
  - al pulsar un ratio, la fórmula con los importes reales, la zona de referencia y su significado.
- Prueba `test_fase18_ratios.sql`: cada ratio esperado está calculado a mano a partir del balance de la empresa
  de prueba. Pasan las 18 fases.
- Validado con los diarios de práctica (privados).

**Lo que se aprende en esta fase**
- **Liquidez:**
  - fondo de maniobra, liquidez general, prueba ácida y disponibilidad;
  - por qué las existencias separan la liquidez general de la prueba ácida (con muchos días de existencias, la prueba
    ácida cae muy por debajo de la liquidez general).
- **Endeudamiento:** endeudamiento, autonomía y garantía son la misma información vista desde tres lados.
- **Rentabilidad:**
  - ROA ≈ margen × rotación;
  - una empresa puede ganar por **rotación** (mucho volumen y poco margen);
  - el ROE sube con la deuda si el ROA supera el coste de la deuda (apalancamiento).
- **Periodos medios:** entre empresas, si no se pacta otra cosa, se paga a 30 días naturales, y por contrato no se
  puede pasar de 60 (art. 4 de la Ley 3/2004, en la redacción de la Ley 11/2013). Un periodo medio de cobro o de pago
  por encima de 60 días es una pregunta para el auditor. *(Corregido en la v0.60.8, H-26: antes citaba la Ley 15/2010,
  que fijó los 60 días entre 2010 y 2013.)*
- **Calidad del resultado** (flujo de explotación / beneficio): mide si el beneficio llega al banco.
  Una empresa puede tener beneficio y flujo de explotación negativo.
- Un ratio fuera de la zona de referencia es una **pregunta**, no una conclusión: depende del sector.

**Decisiones:** ADR de los ratios financieros en `docs/decisiones/`.

**Siguiente paso:** según el plan, el **Inmovilizado**: fichas de activos, plan de amortización y asiento resumen
mensual a contabilidad, como el módulo de Activos Fijos de BC o AA de SAP.

## 2026-10-08 · v0.22.0 · Analista IA (Cloudflare Workers AI, open source)

**Qué se hizo**
- Migración `0024_ai_context.sql`:
  - `can_use_ai()`, que permite usar la IA solo al owner;
  - `ai_context(empresa, año, idioma)`: resumen compacto con el balance, la PyG, el EFE, el cuadre del auditor y
    los ratios, redondeados y con `lower_is_safer`;
  - corrección de los ratios: calidad del resultado y ROE sin valor con pérdidas o con patrimonio neto negativo.
- **Pages Function `frontend/functions/api/ai.js`**:
  - usa la sesión del usuario y el binding `AI` de Workers AI (sin claves);
  - modelo Mistral Small 3.1, que se puede cambiar con `AI_MODEL`;
  - instrucciones de auditor en español e inglés y respuesta en JSON.
- Botón **Analizar con IA** en Informes › Ratios y en Flujos de efectivo, con resumen, fortalezas, alertas,
  preguntas del auditor y "Para aprender".
- Configuración en Cloudflare: binding `AI` en **Production y Preview**. Ojo: el selector de entorno está arriba
  a la derecha, y los bindings solo se aplican a los despliegues nuevos.
- Prueba `test_fase19_ai_context.sql`: quién puede usarla, qué recibe la IA (nunca el nombre ni los conceptos)
  y el caso con pérdidas. Pasan las 19 fases.

**Lo que se aprende en esta fase**
- Cómo integrar IA en un ERP sin perder el control: los cálculos en la base de datos y la interpretación en el modelo.
- Con un diario de estudio, la IA no inventó cifras, pero una mala definición nuestra la llevó a una conclusión falsa:
  "calidad del resultado buena" con pérdidas y caja negativa. **Un ratio con dos negativos puede engañar**,
  y eso vale también para un analista humano.
- "Fuera de la zona de referencia" no siempre significa "malo": un endeudamiento bajo es menos riesgo.
- Cloudflare Pages Functions: carpeta `functions/`, bindings por entorno y redespliegue tras configurar.

**Decisiones:** ADR del Analista IA en `docs/decisiones/`.

**Siguiente paso:** módulo de **Inmovilizado** (fichas, plan de amortización y asiento mensual a contabilidad).
Después, inventario y nóminas.


## 2026-10-09 · v0.23.0 · Tutor de asientos con IA

**Qué se hizo**
- Migración `0025_entry_tutor.sql`:
  - tabla `valuation_rules` con las 23 NRV;
  - `entry_tutor_context`: el PGC, los impuestos vigentes, las retenciones y las NRV (sin datos de la empresa);
  - `validate_proposed_entry`: subcuentas, tercero, impuesto calculado por el ERP y cuadre.
- Migración `0026_tutor_checks.sql`:
  - **reglas de criterio** (la misma cuenta en los dos lados, amortización ↔ elemento, baja de inmovilizado,
    523 sin inmovilizado y NRV que no encaja);
  - cuentas **2800–2806 y 2811–2819** del PGC.
- Función **`/api/tutor`**:
  - modelo `gpt-oss-120b`, con Mistral Small de respaldo;
  - guía de cuentas en las instrucciones;
  - segunda vuelta cuando el ERP encuentra errores o avisos de criterio.
- Pantalla **Contabilidad › Asiento**: el cuadro "Describe la operación", con la propuesta, los supuestos, la NRV,
  el porqué de cada línea, las comprobaciones del ERP, una pregunta de repaso y **Cargar en el asiento** (crea las
  subcuentas nuevas y rellena el formulario sin contabilizar).
- Mensaje claro cuando falta ejecutar una migración en Supabase, en lugar de "no tienes permiso".
- Pruebas: la fase 20, con 13 casos. Pasan las 20 fases.

**Lo que se aprende en esta fase**
- **Cuadrar no es estar bien.** El primer intento de la furgoneta cuadraba (24.680 = 24.680), pero tenía una pérdida
  de 7.000 € en lugar de un beneficio de 3.000 €.
- **Baja de inmovilizado:**
  - se abona el elemento por su **coste** (218 por 20.000);
  - se carga **su** amortización acumulada (2818 por 15.000);
  - precio de venta − valor neto contable = resultado: 8.000 − 5.000 = **3.000 de beneficio en la 771**.
- **400, 410 y 523:** la 400 es para mercaderías y materias, la 410 para servicios (abogados, suministros) y la
  523 / 173 solo para inmovilizado.
- **La retención** del profesional se calcula sobre la base, sin el impuesto, y va a la 4751 (modelo 111).
- **No todo tiene NRV:** un gasto corriente de servicios no tiene una norma de valoración específica.
- **El modelo importa:** con las mismas reglas, Mistral Small acertó 1 de 3 y gpt-oss-120b, 3 de 3.

**Decisiones:** ADR del Tutor de asientos en `docs/decisiones/`.

**Siguiente paso:** v0.24.0 "Accesos y titulares de datos" (el rol *Miembro* para quien cede su dataset, con publicación de su demo y, quizá, el Analista IA en su empresa). Después, el módulo de Inmovilizado.

## 2026-10-10 · v0.24.0 · Accesos y titulares de los datos (Miembro)

**Qué se hizo**
- Migración `0027_members.sql`:
  - `company_users.data_owner` (el titular de los datos) y `companies.data_credit` (la mención de la demo);
  - `grant_company_access`, `revoke_company_access` y `company_access` (solo el owner, por email);
  - `set_company_demo`, para que el owner o el titular publiquen con su mención;
  - IA para el owner y el titular: `ai_allowed`, `ai_status` y `ai_consume`, con cuota diaria de 10
    (`app_profiles.ai_daily_limit`);
  - `ai_feedback`: opiniones sobre las respuestas de la IA.
- `/api/ai` y `/api/tutor` gastan una consulta de la cuota antes de llamar al modelo; la segunda vuelta del tutor
  no cuenta aparte.
- Pantallas:
  - **Datos maestros › Accesos** (solo el owner): usuarios, roles, consultas de IA de hoy y el buzón de opiniones;
  - aviso para el titular;
  - **Publicar como demo** con mención y aceptación;
  - "¿Es correcta esta respuesta?" en el Tutor y el Analista;
  - cuota restante de IA;
  - **Cambiar contraseña**.
- Pruebas: la fase 21 (25 comprobaciones con tres usuarios: owner, amigo y curioso). Pasan las 21 fases.

**Lo que se aprende en esta fase**
- **Roles en dos niveles**, como en Power BI / Fabric y en BC: rol de aplicación (owner / member) y rol por
  empresa (admin / contable / solo lectura), más un atributo de negocio (titular de los datos).
- **La seguridad en la base de datos manda:** la web solo enseña u oculta botones; quién puede publicar, usar la
  IA o ver una empresa lo decide PostgreSQL (RLS y funciones `security definer` con comprobación explícita).
- **Una cuota se cuenta antes de gastar:** la llamada rechazada no suma (la transacción se deshace).
- **Privacidad:** los datos ajenos se publican solo con el permiso de su titular, que es quien los publica.

**Decisiones:** ADR de Accesos y titulares de los datos en `docs/decisiones/`.

**Siguiente paso:** dar de alta a los dos compañeros del curso y recoger sus primeras opiniones sobre la IA.
Después, el módulo de **Inmovilizado**.

## 2026-10-10 · v0.25.0 · Navegación, Inicio guiado y modo Básico / Auditor

**Qué se hizo**
- **Integración continua** (`.github/workflows/ci.yml` y `scripts/test-db.sh`):
  - en cada PR, PostgreSQL 16 con las 21 pruebas SQL, cada una en una base limpia;
  - lint, build y `npm audit` de la web;
  - la rama `main` queda protegida: sin los checks en verde no se puede fusionar.
- **Rutas** `#/empresa/<id>/<pantalla>` (`router.js`, `Link.jsx`): atrás, recargar y compartir funcionan. Las
  empresas de la lista son enlaces que se abren con el teclado.
- **Inicio** (`Home.jsx`):
  - ruta guiada "Tu primer trimestre, paso a paso", en 6 pasos que se marcan solos y con barra de progreso;
  - **Modo auditor** para las empresas importadas y las demos;
  - accesos rápidos y últimos movimientos.
- **Modo Básico / Auditor:** menú corto de 8 entradas en lenguaje sencillo, o el completo. Se guarda en el navegador
  y cambiar de modo no saca de la pantalla.
- **"Cargando…" global** (`activity.js`, `BusyBar.jsx`) y **estados vacíos con botón** (`Empty.jsx`) en
  Liquidación, Prorrata, Diario, Sumas y saldos, Facturas, el formulario de factura, el asiento y Empresas.
  "Ver en el diario" tras contabilizar.
- **Asiento:** el "−" solo borra la línea desde el campo de cuenta vacío, con **Deshacer** durante 5 s. En los
  importes se escribe como signo.
- **Corregido:** la pantalla "Importar subcuentas" mostraba el texto del diario por una clave i18n duplicada.

**Lo que se aprende en esta fase**
- **El CI paga desde el primer día:** en su primera ejecución encontró dos fallos que llevaban semanas en
  producción, y después paró en el PR un comentario CSS roto antes de que llegara a la web.
- **Rutas con almohadilla:** en una SPA alojada como ficheros estáticos, `#/…` no llega al servidor, así que no
  hace falta configurar redirecciones.
- **Una pieza transversal mejor que veinte parches:** contar las peticiones en el cliente de Supabase da el
  "Cargando…" a todas las pantallas.
- **Diseño por perfiles (BC):** el mismo ERP con dos menús. El principiante ve 8 entradas y el auditor 17; los
  permisos no cambian.
- **Git en Windows:** los avisos LF/CRLF no son errores. `git diff --stat --ignore-cr-at-eol` muestra solo los
  cambios reales, y `git config --global core.pager ""` evita quedarse atrapado en el visor `(END)`.

**Decisiones:** ADR 0022 · Navegación con rutas, pantalla de Inicio y modo Básico / Auditor.

**Siguiente paso:** v0.26.0. Errores en lenguaje claro (`friendlyError`), pantalla de entrada y plantillas de
asientos frecuentes.

## 2026-10-10 · v0.26.0 · Errores claros, pantalla de entrada y plantillas de asientos

**Qué se hizo**
- **Errores en lenguaje claro** (`errors.js` y `ErrorBox.jsx`):
  - 85 reglas traducen los mensajes de la base de datos a qué ha pasado y qué hacer, con un botón "Ir a…" a la
    pantalla donde se arregla y el detalle técnico plegado;
  - se aplicaron a las 27 cajas de error con un script, sin sustituir pantallas.
- **Pantalla de entrada** (`Landing.jsx`):
  - qué es el proyecto, en tres puntos;
  - la demo, arriba y en grande;
  - pestañas de acceso y registro con etiquetas, mostrar contraseña, requisito visible y aviso de confirmación por
    correo;
  - pie con GitHub.
- **Asientos para principiantes:**
  - 5 plantillas "¿Qué ha pasado?" (compra, venta, cobro, pago, nómina) que rellenan las subcuentas de la empresa y
    marcan el lado de cada importe;
  - buscador de cuentas por número o nombre, con teclado;
  - explicaciones plegables de Debe/Haber y de borrador frente a contabilizar.

**Lo que se aprende en esta fase**
- **Un error es una oportunidad de enseñar:** "El asiento no cuadra: falta 210,00; pulsa =" ayuda más que
  `Unbalanced entry`. En un ERP de formación, el mensaje de error es parte del temario.
- **Capas:** la base de datos decide (reglas y mensajes estables, probados por los tests) y la web explica
  (traducción, pistas, navegación). Si un patrón deja de coincidir, se muestra el mensaje original: falla de forma
  segura.
- **Cambios masivos con un script** en lugar de sustituir ficheros: toca solo lo necesario sobre la versión real de
  cada pantalla, y `git diff --stat` lo confirma.
- **Accesibilidad básica:** cada campo con su `label for`, los roles `tablist` / `combobox` / `listbox` y el uso
  completo con teclado.
- **La partida doble en cinco plantillas:** compra (600 + 472 a 400), venta (430 a 700 + 477), cobro (572 a 430),
  pago (400 a 572) y nómina (640 + 642 a 476 + 4751 + 572).

**Decisiones:** ADR 0023 · Errores en lenguaje claro, pantalla de entrada y plantillas de asientos.

**Siguiente paso:** v0.27.0. Glosario dentro de la app, accesibilidad, colores e iconos, y capturas en el README.

## 2026-10-10 · v0.27.0 · Glosario en la app, accesibilidad y acabado

**Qué se hizo**
- **Glosario** (`glossary.js`, `Term.jsx` y `Glossary.jsx`):
  - 36 términos en español e inglés con su nombre en Business Central y SAP;
  - un ⓘ con globo junto a la ruta de cada pantalla y en Debe/Haber;
  - página `#/glosario` con buscador, enlazada desde la cabecera.
- **Accesibilidad:**
  - medida con axe-core en entrada, empresas, Inicio, asiento, factura y balance, en modo claro y oscuro: 0 fallos
    (antes, 20 y 31);
  - `lang` que sigue al idioma, título de la página, etiquetas visibles en el alta de empresa, nombres accesibles en
    la factura y foco visible común.
- **Colores:** `--exito`, `--alerta` y `--sobre-color` con versión oscura sustituyen a 32 colores escritos a mano.
- **Iconos `lucide-react`** en la cabecera, la entrada, el Inicio, los errores, los estados vacíos y las plantillas.
- **Capturas** de la app en `docs/capturas/` y en el README.

**Lo que se aprende en esta fase**
- **Accesibilidad = medir:** axe-core da una lista concreta (falta `lang`, un select sin nombre, contraste 3,1:1) y un
  objetivo verificable (0 fallos). Lighthouse usa el mismo motor.
- **Contraste:** el blanco sobre `#1f5eff` da 5,2:1 (vale), pero sobre el `#6d8dff` del modo oscuro solo 3,1:1. En
  oscuro, el texto sobre color tiene que ser oscuro.
- **Variables CSS como sistema de diseño:** cambiar un color de estado es tocar una línea, y el modo oscuro sale solo.
- **El vocabulario como puente profesional:** contraasiento = *Reverse Transaction* (BC) = *FB08* (SAP). El glosario
  enseña contabilidad y, a la vez, a hablar el idioma de los ERP del mercado.

**Decisiones:** ADR 0024 · Glosario en la app, accesibilidad medida y colores con variables.

**Siguiente paso:** v0.28.0. Seguridad: cabeceras HTTP, endurecer `/api/ai` y `/api/tutor`, CAPTCHA, limpieza de invitados y tests de la web con Vitest.

## 2026-10-11 · v0.28.0 · Seguridad: cabeceras, IA endurecida, CAPTCHA, limpieza de invitados y tests

**Qué se hizo**
- **Cabeceras HTTP** (`public/_headers`):
  - CSP ajustada al código real (solo el propio dominio, Supabase y Turnstile);
  - anti-iframe, `nosniff`, `Referrer-Policy`, `Permissions-Policy`, HSTS y COOP;
  - comprobado sirviendo la build: ninguna violación de la CSP.
- **`/api/ai` y `/api/tutor`:** sin detalles internos en la respuesta (van a `console.error`), `company_id` validado
  como UUID antes de llamar a Supabase y cuerpo limitado (413).
- **CAPTCHA Cloudflare Turnstile** en la demo, el registro y el acceso. El enlace `?demo` ya no crea invitados al
  cargar.
- **Migración 0028:** `erp.cleanup_guests(7)` y tarea diaria con `pg_cron`. Borra los invitados de más de 7 días sin
  dejar filas huérfanas. Prueba fase 22.
- **Vitest:** 47 tests de la web en la CI.
- `frontend/.env.example` con las variables necesarias, sin valores reales.
- Fuera de la versión: **plantilla del laboratorio** (Excel y CSV) y su especificación, para preparar datasets que se
  importan a la primera.

**Lo que se aprende en esta fase**
- **Defensa en capas:** la base de datos ya decidía los permisos (RLS). Ahora además el borde (cabeceras, CAPTCHA) y
  las funciones (validación y errores opacos) reducen lo que un atacante puede intentar y lo que puede aprender.
- **Un error interno es información para el atacante:** "permission denied for table journal_entries" le dice qué
  tablas hay. Al usuario, un código; al registro, el detalle.
- **El orden de despliegue importa:** el CAPTCHA se activa en Supabase *después* de que producción tenga el widget, o
  nadie podría entrar. El interruptor de Supabase es el plan de vuelta atrás.
- **Las claves foráneas que no existen también importan:** sin FK hacia `auth.users`, borrar un usuario deja filas
  huérfanas. Se revisa antes de escribir el `delete`, y un test lo vigila.
- **Un test que nunca falla no prueba nada:** cada prueba nueva se valida rompiendo el código a propósito.
- **Los tests no van en `functions/`:** Cloudflare convierte en ruta todo lo que hay en esa carpeta.

**Decisiones:** ADR 0025 · Seguridad: cabeceras HTTP, IA endurecida, CAPTCHA, limpieza de invitados y tests de la web.

**Siguiente paso:** el módulo de **Inmovilizado**: fichas de activos, plan de amortización y asiento mensual a  contabilidad.

## 2026-10-11 · v0.29.0 · Rendimiento con muchos datos, borrar empresas, fecha de trabajo y rastro contable

**Qué se hizo**
- **Libro mayor rápido:** función `erp.general_ledger` (migración 0029). Primero filtra y después calcula el saldo:
  de 6,9 s (timeout en Supabase) a 0,2 s con un diario grande.
- **Índices en todas las claves foráneas:** borrar una empresa grande pasa de 148 s a tandas de 0,5 s.
- **Lecturas de más de 1.000 filas** por páginas (`fetchAll`) en el diario, el mayor, sumas y saldos y las cuentas.
- **Borrar empresa:** zona de peligro con resumen de lo que se borra, confirmación escribiendo el nombre y barra de
  progreso. Solo el admin y nunca una demo publicada. Los Miembros pueden importar y borrar después.
- **Fecha de trabajo** de cada empresa (hoy, o la del último asiento si es histórica) en todos los filtros y
  formularios. Corregida de paso la fecha "de hoy", que se calculaba en UTC.
- **Rastro contable:** del mayor a la ficha del asiento, y de cada cuenta a su mayor, con "Volver" y el botón atrás.
- Prueba SQL fase 23 y 15 tests nuevos de la web (62 en total).

**Lo que se aprende en esta fase**
- **Probar con volumen:** todo funcionaba con 20 asientos. Con un diario grande aparecieron el timeout, el límite de
  1.000 filas y el borrado lento. Ahora se prueba en local con un volumen grande antes de entregar.
- **El orden importa en SQL:** una función de ventana sobre una vista se calcula *antes* del `where`. Filtrar
  primero es la diferencia entre 7 s y 0,2 s.
- **Una clave foránea sin índice es un borrado lento:** PostgreSQL comprueba cada fila que apunta a la que se borra.
- **Un límite que no avisa es peor que un error:** Supabase corta a 1.000 filas en silencio y los totales salían
  mal sin que nada lo dijera.
- **Work Date (BC) / periodo abierto (SAP):** la fecha por defecto la decide la empresa, no el reloj.
- **El rastro contable** (mayor → asiento → otra cuenta) es la herramienta básica del auditor. Si cada paso tiene su
  dirección, el botón atrás funciona solo.

**Decisiones:** ADR 0026 · Rendimiento con muchos datos, borrar empresas, fecha de trabajo y rastro contable.

**Siguiente paso:** el módulo de **Inmovilizado**: fichas de activos, plan de amortización y asiento mensual a contabilidad.

## 2026-10-11 · v0.29.1 · Seguridad: titular de los datos, licencia MIT y dependencias

**Qué se hizo**
- **Corregido un fallo de seguridad** que encontró una revisión externa: cualquier usuario registrado podía
  nombrarse a sí mismo **titular de los datos** de su empresa y, con eso, usar la IA y publicar su empresa como demo
  pública. Migración 0030: un trigger hace que solo el propietario de la app pueda poner esa marca.
- Prueba SQL fase 24 (falla sin la corrección). 24 pruebas SQL en total.
- Revisión en producción de titulares y demos.
- **Licencia MIT**, **`SECURITY.md`** (avisos privados), **Dependabot** y la lista de comprobación
  `docs/seguridad-supabase.md`.

**Lo que se aprende en esta fase**
- **RLS protege filas, no columnas:** la política "el admin gestiona los usuarios de su empresa" era correcta hasta
  que la tabla ganó una columna que da poder. Cada columna nueva se revisa contra las políticas que ya existen.
- **Un trigger para las reglas de "antes → después":** quitar la marca sí, ponerla no. Eso no se expresa bien con
  RLS.
- **Una segunda mirada encuentra lo que no ves:** la revisión de otro agente detectó una regresión de la v0.24.0.
  Antes de corregir, se reproduce; y la prueba tiene que fallar sin la corrección.
- **Un repositorio público sin licencia no es libre:** legalmente nadie podía reutilizarlo. Con la MIT sí, citando
  la autoría.

**Decisiones:** ADR 0027 · Protección del titular de los datos, licencia MIT y dependencias.

**Siguiente paso:** probar el ERP con una contabilidad de verdad y pulir lo que salga. Después, el **Inmovilizado**.

## 2026-10-12 · v0.30.0 · Bloque visual: indicadores, estados comparativos, gráficos y exportación

**Qué se hizo**
- **Inicio con indicadores** (migración 0031):
  - tesorería, resultado, IVA/IGIC del trimestre, pendiente de cobro y de pago, y la tesorería a fin de mes;
  - según quién entra: el auditor ve las cifras arriba y quien empieza ve primero la ruta guiada.
- **Balance y PyG** con variación en importe y en % frente al año anterior. Corregido el Balance intermedio, que
  ahora se compara con el cierre anterior (migración 0032).
- **Cascada del EFE** y **evolución de cada ratio** en el tiempo. El gráfico del IVA se descartó por no aportar nada.
- **Excel e Imprimir** en los seis informes principales.
- **Pulido:** tarjetas en el móvil, fechas dd/mm/aaaa y números alineados.
- 26 pruebas SQL (fases 25 y 26 nuevas) y 75 tests de la web.

**Lo que se aprende en esta fase**
- **Menos es más:** un gráfico se justifica si responde a una pregunta mejor que la tabla. La cascada del EFE sí
  (30 líneas en 5 barras); el IVA trimestral no (4 cifras).
- **Honestidad visual:** con área, el eje empieza en 0; la variación no se colorea (un gasto que sube no siempre es
  malo); el signo se escribe, no se deja solo al color.
- **Indicadores que respetan la contabilidad:** sin regularización ni cierre, y sin el asiento de liquidación en el
  IVA del trimestre. Si no, las cifras engañan justo en las fechas clave.
- **Comparar bien es contabilidad (NIC 34):** el Balance es una foto, que se compara con la última foto aprobada; la
  PyG es una película, que se compara con el mismo tramo.
- **Rendimiento de verdad:** el *JIT* de PostgreSQL puede tardar más que la propia consulta, y comprobar permisos
  fila a fila multiplica el tiempo. Se mide antes de entregar.
- **Excel y las fechas:** un objeto `Date` cambia de día con la zona horaria; el número de serie de Excel no.

**Decisiones:** ADR 0028 · Bloque visual: indicadores, estados comparativos, gráficos con criterio y exportación.

**Siguiente paso:** usar el ERP con diarios de estudio y pulir lo que salga. Después, el **Inmovilizado**.

## 2026-10-13 · v0.31.0 · IA guiada por reglas (retenciones) y panel de uso de la web

**Qué se hizo**
- **Retenciones guiadas por reglas** (migración 0033):
  - la ficha del tercero manda (forma jurídica y retención por defecto);
  - las reglas de cuándo hay retención están en la base de datos;
  - el ERP calcula la retención y lo que queda a pagar;
  - la IA corrige en una segunda vuelta si falta la retención.
- **Factura recibida** con la retención de la ficha del tercero.
- **Panel «Uso de la web»** (migración 0034): visitantes de la demo, registros y uso, solo para el propietario. Con
  la historia a salvo de la limpieza nocturna.
- 28 pruebas SQL (fases 27 y 28 nuevas) y 83 tests de la web.

**Lo que se aprende en esta fase**
- **Por qué alucina una IA en contabilidad:** acertaba el IGIC porque el ERP lo restringía y lo recalculaba, y fallaba
  el IRPF porque nadie lo hacía. Lo que no está en una regla queda al azar del modelo.
- **La IA clasifica, la base de datos contabiliza:** como los grupos contables de BC o la determinación de cuentas
  de SAP. La IA entiende la operación; las cuentas, los tipos y los importes salen de datos maestros y reglas.
- **La retención en la factura:** profesional persona física 15 % (7 % en inicio de actividad), alquiler de local
  19 %. Se calcula sobre la base, sin impuesto, y el tercero cobra base + impuesto − retención: 1.000 + 70 − 150 = 920.
  Una SL que presta servicios profesionales no lleva retención.
- **El NIF dice la forma jurídica:** si empieza por un número (DNI) o por X, Y o Z (NIE), es de una persona física; si
  empieza por una letra como A o B, es de una entidad. El antiguo CIF desapareció en 2008: hoy todos son NIF.
- **Medir sin rastrear:** los usuarios anónimos de la demo ya son el recuento. Al borrar datos, antes se guarda lo
  que se quiere seguir midiendo.

**Decisiones:** ADR 0029 · IA guiada por reglas (retenciones) y panel de uso de la web.

**Siguiente paso:** usar el ERP con diarios de estudio y anotar cada fallo de la IA: cada uno será una regla o un caso
de prueba de las fases 2 a 4. Después, el **Inmovilizado**.

## 2026-10-14 · v0.32.0 · Cobros y pagos contra la factura (Tesorería I)

**Qué se hizo**
- **Pagos y cobros aplicados a facturas** (migración 0035): el ERP hace el asiento, se pueden anular y se pueden
  vincular los pagos que ya estaban hechos a mano.
- **Antigüedad de saldos** a una fecha, con el saldo contable al lado.
- **Días de pago, vencimiento y estado** de cada factura.
- 29 pruebas SQL (fase 29 nueva) y 89 tests de la web.

**Lo que se aprende en esta fase**
- **Partida abierta:** una factura sin pagar del todo. El pago se aplica contra ella; es la «liquidación» de BC y la
  «compensación» de SAP (F-53 para pagar, F-28 para cobrar).
- **Cuentas controladas:** en SAP y BC la 400/410 no se mueve a mano; se mueve desde Pagos.
  La otra forma de trabajar es permitirlo y controlar después, con cuadres y punteo.
- **Pendiente real:** el total de la factura menos la retención (eso va a Hacienda, no al proveedor), menos las
  rectificativas, menos lo pagado.
- **Antigüedad de saldos:** la herramienta del controller para cobrar. Lo vencido hace más de 90 días es un riesgo de
  impago (y, en contabilidad, un posible deterioro de créditos: cuentas 490 y 694).
- **El saldo contable y las facturas tienen que cuadrar.** Si no cuadran, hay pagos sin vincular o saldos importados.

**Decisiones:** ADR 0030 · Cobros y pagos contra la factura.

**Siguiente paso:** v0.33.0 · cuentas controladas (modo estricto, con control antes, o guiado, con control después) y controles
de auditor en una pantalla «Comprobaciones».

## 2026-10-15 · v0.33.0 · Cuentas controladas y comprobaciones del auditor

**Qué se hizo**
- **Cuentas controladas** con un interruptor por empresa (migración 0036):
  - **estricto** (control antes): un asiento manual sobre la 410, la 430 o la 472 no se contabiliza;
  - **guiado** (control después): avisa y lo deja revisar.
- **Comprobaciones del auditor** a una fecha (0037), en una pantalla nueva con el detalle enlazado.
- **Conceptos**: el glosario también en la base de datos (0038), con sus cuentas del PGC.
- 32 pruebas SQL (fases 30, 31 y 32 nuevas) y 98 tests de la web.

**Lo que se aprende en esta fase**
- **Controlar antes o después:**
  - el control preventivo impide el error (en SAP y BC: cuenta asociada, sin registro directo);
  - el control posterior lo detecta con cuadres;
  - un auditor hace estos mismos cuadres en cualquier empresa.
- **El cuadre del IVA:** la 472/477, sin la liquidación, debe salir entera de las facturas. Lo que sobra es un
  asiento manual que no está en el libro registro ni en el 303/420.
- **La 4751 frente al 111:** la retención de un profesional sale de su factura. Una anotada a mano no estará en el
  resumen, salvo las de nómina, que el ERP aún no gestiona.
- **Por qué existen las cuentas controladas:** no es burocracia, es que la factura sepa si está pagada y el libro de
  IVA cuadre con la contabilidad.
- **Restricciones diferidas en PostgreSQL:** la regla se comprueba al final de la transacción, cuando el documento ya
  existe (`DEFERRABLE INITIALLY DEFERRED`).

**Decisiones:** ADR 0031 · Cuentas controladas (modo estricto o guiado) y comprobaciones del auditor.

**Siguiente paso:** v0.34.0 · catálogo de operaciones y Tutor «dónde se registra»: la IA clasifica la operación y el
ERP dice en qué pantalla se hace y con qué asiento.

## 2026-10-15 · v0.33.1 · Arreglos de una revisión externa

**Qué pasó**
Una IA externa revisó el proyecto (sobre la v0.32.0) como herramienta para aprender contabilidad española. Encontró
dos fallos reales y una debilidad de fondo.

**Qué se hizo**
- **Fallo 1:** una 477 sin configurar se saltaba el cuadre del 303. Ahora la liquidación la incluye (0039).
- **Fallo 2:** una cuota incoherente (base 100 × 21 % con cuota 500) se aceptaba sin aviso. Ahora es una comprobación
  del auditor, y en modo estricto ese asiento ya no se contabilizaba (v0.33.0).
- Pruebas de regresión (fase 33): fallan sin el arreglo y pasan con él. 33 pruebas SQL y 98 tests de la web.
- ADR en UTF-8, la ADR 0010 matizada sobre los diarios de estudio y el volcado de las 145 funciones en
  `database/funciones/` para estudiarlas.

**Lo que se aprende**
- **La debilidad de fondo:** las pruebas las escribió la misma IA que escribió el código. Comprueban lo que hace el
  código, no lo que dice la contabilidad. Por eso la próxima versión trae supuestos de referencia externos (libros de
  FP, oposiciones) e invariantes contables.
- **Una prueba de regresión tiene que fallar sin el arreglo.** Si no, no protege de nada.
- **Un ADR no se reescribe:** se matiza con una actualización fechada, para que se vea cómo cambió la decisión.

**Plan reordenado** (`plan-ejecucion.md`): fiabilidad contable → Inmovilizado → fin de ejercicio → nóminas → supuestos
autocorregidos → ontología y chat. Regla nueva: no se empieza una versión hasta poder explicar la anterior.

**Siguiente paso:** v0.34.0 · fiabilidad contable: invariantes con operaciones al azar y los primeros supuestos de
referencia, escritos por mí.

## 2026-10-16 · v0.34.0 · Fiabilidad contable: invariantes y supuestos de referencia

**Qué se hizo**
- **Nueve invariantes contables** como función de la base de datos (0040).
- **Unas 300 operaciones al azar** por empresa (Madrid con IVA, Canarias con IGIC):
  - 392 facturas, 54 rectificativas, 82 con IRPF, 47 AIB/ISP y 28 con recargo;
  - 133 cobros y pagos, 40 contraasientos, 10 liquidaciones y el cierre.

  Todo en verde, también con otras tres semillas.
- **Cinco supuestos de referencia** calculados a mano desde la norma: el ERP coincide al céntimo.
- 35 pruebas SQL y 98 tests de la web.

**Lo que se aprende**
- **Un invariante vale más que cien ejemplos:** «Activo = PN + Pasivo» no depende de quién programe. Si falla, el
  error es del ERP.
- **La prorrata se redondea al entero superior** (art. 104.Dos.2.º LIVA): 6.000 / 8.500 = 70,59 % → 71 %. La diferencia
  con la provisional se regulariza en la última declaración del año (6341 o 6391).
- **El IVA no deducible es mayor gasto** (NRV 12.ª): 1.000 de reparación con un 20 % no deducible → 622 = 1.042.
- **La autorrepercusión es neutra:** en la AIB y la ISP la empresa devenga y deduce la misma cuota; solo cambia quién
  la declara.
- **Contar lo que hace el azar:** la primera vez el recargo salía 0 por un fallo de la propia prueba. Sin el recuento
  no se habría visto.

**Hallazgo:** el borrador del 303 no numera las casillas oficiales (10–11 AIB, 12–13 ISP, 28–29 deducible…). Pasa al
backlog.

**Decisiones:** ADR 0032 · Fiabilidad contable: invariantes y supuestos de referencia.

**Siguiente paso:** v0.35.0 · Inmovilizado: ficha del activo, cuadro de amortización, asiento mensual (68x/28x) y
baja con resultado (671/771), con su supuesto de referencia.

## 2026-10-16 · v0.35.0 · Inmovilizado: ficha, amortización, baja y venta

**Qué se hizo**
- **Fichas de activos** dadas de alta desde la factura recibida, con su **cuadro de amortización** y el asiento
  68x/28x hasta la fecha que se elija (migración 0041).
- **Baja y venta:** la factura emitida va a la cuenta del activo, y la baja lleva el resultado a la 671 o la 771.
- **Tabla fiscal** del Impuesto sobre Sociedades, con aviso.
- **Integración** (0042): comprobaciones, aviso del cierre, prorrata sin las ventas de inmovilizado y glosario.
- **Pantalla Inmovilizado.** 37 pruebas SQL y 104 tests de la web.

**Lo que se aprende**
- **Se amortiza desde la puesta en funcionamiento, no desde la compra** (NRV 2.ª), y sobre el coste menos el valor
  residual.
- **El supuesto, al céntimo:** furgoneta de 18.000, residual 2.000, 8 años, desde el 15/03.
  - 2026: 9 meses enteros (del 15/03 al 14/12) y 17 de los 31 días del mes que va del 15/12 al 14/01 = 1.591,40. Cada
    mes se cuenta desde el día 15. *(Explicación corregida en la v0.60.9, AF-28.)*
  - Vendida el 30/06/2027 por 14.000: amortización acumulada 2.588,89, valor neto 15.411,11, pérdida 1.411,11 (671).
- **La venta de un activo es una entrega con IVA:** por eso se factura a su cuenta (21x) y no a una 7xx. El precio no
  es ingreso; el resultado es la diferencia con el valor neto.
- **Amortización contable y fiscal:** la contable sigue la vida útil real; la tabla del art. 12.1.a LIS solo limita lo
  deducible en el Impuesto sobre Sociedades. Por ejemplo, un ordenador a 2 años es un 50 % frente al máximo fiscal del
  25 %: hay una diferencia temporaria.
- **Prorrata:** vender un bien de inversión no altera el porcentaje (art. 104.Tres.2.º LIVA). Con esta regla un
  servidor de 10.000 no la sube del 71 % al 87 %.
- **La comprobación nueva encontró dos cosas** en las operaciones al azar: amortizaciones hechas a mano y
  rectificativas de compras de activo que la ficha no recoge. Esta última pasa al backlog.

**Decisiones:** ADR 0033 · Inmovilizado: ficha, amortización lineal, baja y venta con resultado.

**Siguiente paso:** v0.36.0 · Fin de ejercicio I: periodificaciones (480/485), deterioro de clientes desde la
antigüedad de saldos (490/694/794), provisiones, regularización de existencias y un asistente de cierre.

## 2026-10-18 · v0.36.0 · Ajustes de cierre I: periodificaciones y deterioro de clientes

**Qué se hizo**
- Se incorporó una segunda revisión externa («Hoja de ruta: carencias»), con sus cuentas corregidas al PGC 2007. El cierre
  pasa a dos versiones, los modelos anuales se adelantan y la analítica y el presupuesto entran en el plan.
- **Periodificaciones** con reversión en el ejercicio siguiente, y **deterioro de clientes** individual y global, con su
  reversión y la insolvencia firme (migración 0043).
- **Integración** (0044): tres comprobaciones, aviso del cierre, glosario y la prueba al azar.
- **Pantalla Ajustes de cierre.** 39 pruebas SQL y 112 tests de la web.

**Lo que se aprende**
- **Periodificar es aplicar el devengo:** se ajusta contra la propia cuenta de gasto o ingreso, no contra una cuenta
  puente.
  - Seguro anual de 1.200 pagado el 01/10: al cierre, 9/12 = 900 son del año siguiente → 480 D 900 / 625 H 900.
    El gasto de 2026 queda en 300.
  - Alquiler de un semestre (6.000) cobrado el 01/11: 4.000 son del año siguiente → 752 D 4.000 / 485 H 4.000.
- **La reversión no es una anulación.** El 01/01 se hace un asiento nuevo al revés. En los devengados (4009 / 4309), la
  reversión deja el gasto en negativo y la factura que llega lo compensa: en el año nuevo solo queda lo que es suyo.
- **El deterioro no toca la deuda:** la 430 sigue reclamando y la 490 corrige su valor en el balance.
  - Moroso con 2.420 vencidos hace 9 meses: 694 / 490 por 2.420, deducible.
  - Dudoso con 800 pendientes y vencidos hace 3 meses, al 50 %: 400, no deducible hasta el 01/04/2027 (art. 13.1.a LIS).
    Es una diferencia temporaria.
- **El global se estima de nuevo cada año** (25 % de 605 + 10 % de 1.210 = 272,25). Fiscalmente solo lo deduce una
  empresa de reducida dimensión, y como mucho el 1 % de los deudores (art. 104 LIS).
- **Insolvencia firme:** la pérdida va a la 650 y el deterioro dotado se aplica a la 794. La partida abierta se cierra
  como un cobro sin banco, como compensa SAP las partidas.
- **Una revisión externa también se revisa.** El documento usaba la 693 para clientes (es la de existencias), la 680 para
  periodificar (es la amortización del intangible) y la 472 en la nómina (es la 4751).

**Decisiones:** ADR 0034 · Ajustes de cierre I: periodificaciones y deterioro de clientes.

**Siguiente paso:** v0.37.0 · Fin de ejercicio II:
- provisiones (141 / 142 / 499 y 795);
- deterioro del inmovilizado (691 / 291 / 791) y rectificativa de compra de activo que ajuste su ficha;
- regularización de existencias por inventario (610 / 71x);
- asistente de cierre.

## 2026-10-18 · v0.37.0 · Ajustes de cierre II: provisiones, deterioro del inmovilizado, existencias y asistente

**Qué se hizo**
- **Provisiones** con su ficha y sus movimientos (0045).
- **Deterioro del inmovilizado** con la amortización recalculada, y la rectificativa de compra que ajusta la ficha (0046).
- **Inventario del cierre** y **asistente de cierre** (0047).
- **Integración:** comprobaciones, avisos y glosario (0048).
- **Web:** Ajustes de cierre, ficha del activo y Cierre del ejercicio.
- **Pruebas:** 43 SQL y 118 tests de la web.

**Lo que se aprende**
- **Una provisión es una obligación de hoy con importe incierto.**
  - Litigio: 12.000 → revisado a 15.000 → pasado a corto plazo (5293) → sentencia de 14.000. El asiento final es
    5293 D 15.000 / 572 H 14.000 · **7953 H 1.000** de exceso.
  - Las garantías (499) no se ajustan por la diferencia: se revierte la del año anterior (7954) y se dota la nueva (6959).
- **El deterioro del inmovilizado cambia la amortización futura** (NRV 2.ª).
  - Máquina de 60.000 a 10 años: en 2027 su valor neto es 48.000 y el recuperable 40.000 → deterioro de 8.000.
  - Desde ahí se amortiza 40.000 / 96 meses = 5.000 al año.
  - En 2029 el recuperable sube a 38.000, pero la reversión tiene un límite: el valor sin deterioro, 36.000. Se revierten
    6.000, y la amortización vuelve a ser de 6.000 al año.
- **La rectificativa de una compra baja el coste.** Ordenador de 1.200 con 240 de descuento: coste 960. Lo pendiente se
  reparte en la vida que queda (2027 = 235,61) y en total se amortizan 960, al céntimo.
- **Variación de existencias:** el gasto es lo consumido, no lo comprado. Inicial 8.000 + compras 40.000 − final 6.000 =
  42.000 (600 + 610). El deterioro de existencias se revierte y se vuelve a dotar en cada cierre.
- **El cierre tiene un orden:** liquidaciones, reversiones, amortización, deterioros, periodificaciones, clientes,
  provisiones, inventario, comprobaciones y cierre. Algunos pasos solo los puede valorar la empresa: el asistente los
  marca como «revisar».
- **La prueba al azar volvió a encontrar un caso:** la rectificativa de la **venta** de un activo no corrige el resultado
  de la baja. Pasa al backlog.

**Decisiones:** ADR 0035 · Ajustes de cierre II.

**Siguiente paso:** v0.38.0 · Nóminas: empleado ficticio, devengos, cuotas de la Seguridad Social desde una tabla de
tipos, IRPF, pagas extra periodificadas, asiento 640/642 contra 4751/476/465 y su pago; la 4751 de nómina cuadrará con
el 111.

## 2026-10-18 · v0.38.0 · Nóminas

**Qué se hizo**
- **Nóminas** con tipos de cotización del año, ficha del empleado, recibo, asiento, pagas extra y pagos (0049).
- **Integración:** comprobación de la 465 / 476, la 4751 y el modelo 111 con las nóminas, y glosario (0050).
- **Web:** pantalla Nóminas y la fila de nóminas en Retenciones IRPF.
- **Pruebas:** 45 SQL y 126 tests de la web.

**Lo que se aprende**
- **La base de cotización no es el salario del mes.** Ana cobra 2.000 al mes y dos pagas de 2.000: cotiza por
  2.000 + 2.000 × 2 / 12 = **2.333,33** todos los meses, también en junio, aunque ese mes cobre 4.000 (art. 147 LGSS).
- **La empresa paga casi un tercio más del sueldo.** Sobre esos 2.333,33, la empresa cotiza 738,50 (23,60 + 5,50 +
  0,20 + 0,60 + 0,75 + 1,00 de AT = 31,65 %) y la trabajadora 151,67 (6,50 %). Coste del mes: 2.333,33 + 738,50.
- **El asiento de enero:** 640 D 2.000 · 640 D 333,33 (paga devengada) · 642 D 738,50 / 476 H 890,17 · 4751 H 240 ·
  465 H 1.608,33 (líquido) · 465 H 333,33 (paga). En junio la 465 se carga con los 2.000 de la paga, que se cobra con
  la nómina y paga su IRPF (480 € ese mes), pero no cotiza otra vez.
- **El redondeo se cuadra en el mes de la paga:** 5 × 333,33 + 333,35 = 2.000, al céntimo.
- **Temporal o indefinido cambia el desempleo:** Luis (temporal) paga 1,60 % y la empresa 6,70 %, frente a 1,55 % y
  5,50 % de un indefinido.
- **Por encima de la base máxima** (5.101,20) no se cotiza más, salvo la cotización adicional de solidaridad: una
  remuneración de 7.000 paga 4,90 + 14,44 la empresa y 0,97 + 2,92 la trabajadora.
- **La 476 al cierre es la Seguridad Social de diciembre**, que se paga en enero. La 465 a cero dice que se ha pagado
  todo el líquido y todas las pagas.
- **La 4751 junta dos orígenes** que van al mismo modelo 111: nóminas (casillas 01 a 03) y profesionales (07 a 09).

**Decisiones:** ADR 0036 · Nóminas.

**Siguiente paso:** v0.39.0 · Modelos anuales: 390 / 425 (resumen anual del IVA / IGIC), 347 (operaciones con terceros
de más de 3.005,06 €), 349 (operaciones intracomunitarias, solo con IVA) y las casillas del 303 / 420.

## 2026-10-19 · v0.39.0 · Modelos tributarios y base documental

**Qué se hizo**
- **Casillas** del 303 / 420 y de los resúmenes anuales 390 / 425 (0051).
- **Modelos 347 y 349** (0052).
- **Base documental**, comprobaciones de los modelos y glosario (0053).
- **Web:** pantalla Modelos y el botón 📘 Fuentes.
- **Pruebas:** 48 SQL y 134 tests de la web.

**Lo que se aprende**
- **El modelo sale del libro registro; la liquidación, de la contabilidad.** Si coinciden, el asiento manual no ha
  tocado la 472 / 477. En el supuesto, un asiento de 50 en la 477 deja el 303 en 210 y la liquidación en 260.
- **Una rectificativa no va en su tipo:** −1.000 al 21 % van a las casillas 14 / 15, no restados de la 07 / 09.
- **Bien de inversión no es lo mismo que inmovilizado.** La máquina de 6.000 va a la 30 / 31; el ordenador de 800, a
  la 28 / 29, porque no llega a 3.005,06 € (art. 108 LIVA). Para el IGIC, el mismo límite en pesetas: 500.000.
- **El 420 no tiene casillas por tipo:** cada grupo de tres (base, tipo, cuota) lleva el tipo que toque, del más bajo
  al más alto (0, 3, 7 y 15 % en el supuesto).
- **El resumen anual es la suma de los trimestres:** 189 − 1.680 + 0 + 4.200 = 2.709 en la casilla 65 del 390, igual
  que lo ingresado en el año (95), porque los 1.680 del 2T se compensaron en el 4T.
- **En el 347 el IVA va incluido, salvo en la inversión del sujeto pasivo.** Un cliente con 2.420 + 1.210 = 3.630 se
  declara; otro con 3.300 − 550 de rectificativa = 2.750, no. La abogada con retención tampoco: ya está en el 190.
- **En el 349, el límite de 50.000 € decide si es mensual,** y una rectificativa de otro trimestre se declara como
  rectificación de aquel trimestre (28.000 frente a 30.000).
- **Cada regla tiene su fuente, y las fuentes caducan:** por eso cada una guarda la fecha en que se comprobó.

**Decisiones:** ADR 0037 · Modelos tributarios y base documental.

**Siguiente paso:** v0.40.0 · Catálogo de operaciones y supuestos autocorregidos: dónde se registra cada operación y su
asiento modelo; el alumno hace el asiento y el ERP lo corrige, con la norma citada en la base documental.

## 2026-10-19 · v0.40.0 · Catálogo de operaciones, supuestos autocorregidos y evaluación de la IA

**Qué se hizo**
- **Catálogo de operaciones y 14 supuestos** con su corrección en la base de datos (0054).
- **Evaluar la IA** y glosario (0055).
- **Web:** pantalla Practicar, «Dónde se registra» en el Tutor y «Evaluar la IA».
- **Diagnóstico de Supabase:** una consulta que dice qué le falta a la base de datos real.
- **Pruebas:** 50 SQL y 148 tests de la web.

**Lo que se aprende**
- **En un ERP casi nada se registra con un asiento manual.** La factura de un proveedor va en Facturas y el ERP elige
  las cuentas: 600 / 472 a 400. En Business Central lo deciden los *posting groups*; en SAP, la determinación de
  cuentas (OBYC). El asiento manual queda para lo que no tiene módulo, como un gasto bancario.
- **Lo que se aprende es la cuenta del PGC, no la subcuenta.** `600` y `60000001` son la misma respuesta.
- **Los errores frecuentes tienen nombre:**
  - el IVA soportado al Haber (es un derecho, va al Debe);
  - la 410 para un proveedor de mercaderías (es la 400);
  - la 485 para un gasto pagado por adelantado (es la 480);
  - la 5293 para un litigio que durará dos años (es la 142, a largo plazo);
  - un cobro que se registra como venta (la venta ya entró con la factura).
- **La variación de existencias no se hace por el neto.** Se da de baja la inicial (610 / 300 por 8.000) y de alta la
  final (300 / 610 por 6.000). Un único 610 / 300 por 2.000 deja la cifra bien, pero el asiento mal: nota 0.
- **Para medir una IA hacen falta casos con solución conocida y la misma regla que para una persona.** Un supuesto de
  IGIC en una empresa de la Península saldría mal por el territorio, no por la contabilidad, así que no se evalúa.
- **Una base de datos de verdad puede no coincidir con el repositorio.** En Supabase faltaban la 0039, la 0040 y la
  0042. Repetirlas habría estropeado funciones que se cambiaron después. Lo correcto es diagnosticar, poner solo lo
  que falta en su versión vigente, y que cada migración nueva se proteja de lo que puede faltar.

**Decisiones:** ADR 0038 · Catálogo de operaciones, supuestos autocorregidos y evaluación de la IA.

**Siguiente paso:** v0.41.0 · Contabilidad analítica: dimensiones por línea de asiento (centro de coste, proyecto,
línea de negocio), reparto de indirectos y la comprobación analítico = contable.

## 2026-10-20 · v0.40.1 · Corrector de supuestos: solo cuentas válidas del PGC

**Qué se hizo**
- **Arreglo del corrector** (0056), con su prueba de regresión (fase 51), que falló antes del arreglo.
- **Web:** cada cuenta rechazada enseña su motivo.
- **Pruebas:** 51 SQL y 149 tests de la web.
- **Orden de la documentación:** ADR 0023 rehecho y número en los títulos de los ADR 0017 a 0021.

**Lo que se aprende**
- **La 4009 no es una 400 más larga.** Es la compra devengada cuya factura no ha llegado al cierre. Cuando llega la
  factura, la deuda pasa a la 400. Lo mismo pasa con la 4309 y la 430 en las ventas.
- **Un corrector que aprueba un error enseña ese error.** Por eso la regla mira el significado de la cuenta, no solo
  sus primeros dígitos.
- **Una revisión externa también se revisa.** Pedía rechazar toda cuenta de 4 dígitos distinta de su madre, lo que
  habría rechazado la 4000 («Proveedores, euros»), y citaba cuentas (4069, 4319, 4759) que no están en el cuadro de
  cuentas del PGC 2007.
- **Una prueba que no ha fallado nunca no demuestra nada.** Desde esta versión, la prueba de cada arreglo se ejecuta
  primero sin el arreglo.

**Decisiones:** ADR 0039 · Corrector de supuestos: solo cuentas válidas del PGC.

**Siguiente paso:** fichas de estudio por pantalla (qué problema resuelve, norma, criterio, BC / SAP, guion de vídeo)
y, después, la v0.41.0 · Impuesto sobre Sociedades en el cierre.

## 2026-10-20 · v0.41.0 · Impuesto sobre Sociedades en el cierre

**Qué se hizo**
- **Cálculo** (0057): del resultado contable a la cuota diferencial, con el régimen sugerido, los ajustes propuestos
  con su artículo y las bases negativas.
- **Asientos** (0058): el corriente y el diferido, como módulo propio, que se deshacen desde su pantalla.
- **Integración** (0059): paso 10 del asistente de cierre, el aviso o error del cierre, el invariante 10, las cuentas
  controladas 630 y 474, el glosario, las fuentes y dos supuestos en Practicar.
- **Web:** la pantalla «Impuesto sobre Sociedades».
- **Pruebas:** 54 SQL y 159 tests de la web. Los cuatro supuestos de referencia se calcularon a mano y coincidieron
  a la primera.

**Lo que se aprende**
- **El resultado del ejercicio es después de impuestos.** El impuesto se contabiliza antes de la regularización.
- **Resultado contable ≠ base imponible.** Las diferencias permanentes no vuelven nunca; las temporarias, sí. Las
  temporarias son las que generan impuesto diferido.
- **Gasto por impuesto = corriente + diferido** (NRV 13.ª). El diferido no cambia lo que se paga, sino el año en que
  se reconoce el gasto.
- **El crédito por pérdidas exige un juicio** (probabilidad de beneficios). Por eso es una casilla y empieza
  desmarcada.
- **Al escribir la prueba de integración apareció un fallo antiguo:** al aviso de cuentas controladas de Nóminas le
  faltaba su nombre. La prueba que lo comprueba falló antes del arreglo.

**Decisiones:** ADR 0040 · Impuesto sobre Sociedades en el cierre.

**Pendiente de validar por Diosvely:** los tipos de 2026 (y los de reducida dimensión de 2025 a 2029) en el BOE, y
qué provisiones vienen marcadas por defecto.

**Siguiente paso:** v0.42.0 · operaciones societarias (constitución, ampliación y reducción de capital, reparto del
resultado y dividendos).

## 2026-10-21 · v0.41.1 · v0.41.2 · Mejoras de uso (contabilizando de verdad)

**Qué se hizo**
- **Pantalla ancha y densidad** (215, 215b, 215c), **menú en acordeón** (216), **asientos en una línea** (217) y
  **panel de IA** (218, 218b).
- Las ideas salieron de usar el ERP a diario. Se apuntan en un documento privado
  (`mejoras-de-uso.md`) y se meten entre versiones.
- **Pruebas:** 187 tests de la web. axe-core sin fallos en modo claro y oscuro, en PC y en móvil.

**Lo que se aprende**
- **La usabilidad también es contabilidad:** un asiento que se mete solo con el teclado ahorra horas al mes. Por eso
  muchos programas contables proponen el importe que falta para cuadrar.
- **Probar como lo usa la persona.** El hueco gris del modo Auditor no salía en mis capturas, que eran del modo
  Básico, con un menú más corto. Ahora se prueban los dos modos.
- **Un fallo que solo pasa en un PC sigue siendo un fallo.** Los tests superaban los 5 s en Windows por saturación,
  no por el código. Se arregla con margen y menos procesos a la vez, y queda un test que lo vigila.

**Decisiones:** ADR 0041 · Mejoras de uso: pantalla ancha, menú en acordeón, asientos en una línea y panel de IA.

**Siguiente paso:** v0.42.0 · operaciones societarias (constitución, ampliación y reducción de capital, reparto del
resultado, dividendos y compensación de pérdidas).

## 2026-10-21 · v0.42.0 · Operaciones societarias

**Qué se hizo**
- **Supuestos de referencia** (220): seis, calculados a mano desde la LSC y validados antes de programar.
- **Motor** (0060): constitución, ampliaciones, dividendos pasivos, reparto del resultado, dividendo a cuenta, pago
  del dividendo y pérdidas.
- **Integración** (0061): facturas a la 113 y su impuesto, cierre, auditor, cuentas controladas, glosario, LSC y
  Practicar.
- **Pantalla:** «Operaciones societarias», con la propuesta de reparto y los asientos antes de contabilizar.
- **Pruebas:** 56 SQL y 200 tests de la web.

**Lo que se aprende**
- **El resultado es de la junta.** Hasta que no lo reparte, está en la 129. El orden lo marca la ley: pérdidas,
  reserva legal, dividendo y reservas voluntarias.
- **La reserva legal protege a los acreedores:** por eso hay límites al dividendo (arts. 273 y 277).
- **Los gastos de constitución van contra reservas:** no son un gasto del año, pero sí se deducen en el impuesto.
- **Una retención en la subcuenta equivocada descuadra una comprobación.** La del dividendo va al 123, no al 111: por
  eso tiene su propia subcuenta.
- **Al probar se encuentran fallos que no se ven al escribir:**
  - deshacer elegía mal entre dos operaciones registradas a la misma hora;
  - una función con permisos de más.

**Decisiones:** ADR 0042 · Operaciones societarias.

**Pendiente de validar por Diosvely:** si la reserva legal se calcula sobre el beneficio del ejercicio aunque haya
pérdidas pendientes.

**Siguiente paso:** v0.43.0 · financiación: préstamos a coste amortizado (tipo de interés efectivo) y arrendamiento
financiero.

## 2026-10-24 · v0.43.0 · Financiación: préstamos y leasing

**Qué se hizo**
- **Supuestos de referencia** (225): cuatro, calculados a mano y validados antes de programar. Al programar se
  corrigió un céntimo del F2.
- **Motor** (0062):
  - cuadro francés;
  - tipo de interés efectivo;
  - leasing por el menor valor;
  - deuda a corto y a largo;
  - intereses devengados y reclasificación del cierre.
- **Integración** (0063):
  - la factura de la cuota del leasing y la ficha del activo;
  - el paso del asistente de cierre, el auditor y las cuentas controladas;
  - el glosario y Practicar.
- **Pantalla:** «Financiación», con el cálculo en vivo, la cuota o su factura, el cierre y la opción de deshacer.
- **Pruebas:** 58 SQL y 214 tests de la web.

**Lo que se aprende**
- **La deuda es lo que recibes.** Las comisiones suben el tipo efectivo y se reparten como intereses.
- **El TIE es la TIR de la deuda:** con él, los intereses de cada año son los que tocan.
- **Corto y largo plazo es cuestión de liquidez:** al cierre se reclasifica lo que vence en 12 meses.
- **El leasing es una compra a plazos:** el activo se amortiza y cada cuota lleva IVA / IGIC.
- **Al probar se encuentran fallos que no se ven al escribir:**
  - un céntimo de redondeo en el propio documento de supuestos;
  - la subcuenta del IGIC de Canarias (4721);
  - índices que faltaban;
  - un nombre de módulo sin traducir.

**Decisiones:** ADR 0043 · Financiación.

**Siguiente paso:** v0.44.0 · subvenciones, los grupos 8 y 9 y el estado de cambios en el patrimonio neto (ECPN).

## 2026-10-25 · v0.44.0 · Subvenciones, grupos 8 y 9 y ECPN

**Qué se hizo**
- **Supuestos de referencia** (230): cuatro, calculados a mano y validados antes de programar. El ECPN se enseña a
  todas las empresas.
- **Motor** (0064):
  - subvenciones de capital y a la explotación, reintegrables, imputación con la amortización y baja;
  - los grupos 8 y 9 en el plan de cuentas, el balance y el EFE.
- **Integración** (0065):
  - el cierre de los grupos 8 y 9 contra la 130 y la baja desde Inmovilizado;
  - el ECPN;
  - el asistente, el auditor, las cuentas controladas, el glosario y Practicar.
- **Pantallas:** «Subvenciones» y «Cambios en el patrimonio neto».
- **Pruebas:** 60 SQL y 227 tests de la web.
- **Flujo nuevo de trabajo:** la versión se hace en una rama (`feat/v0.44.0-subvenciones`) y entra en `main` con un
  Pull Request.

**Lo que se aprende**
- **La subvención de capital se reconoce con la amortización** (correlación ingresos-gastos), neta de su impuesto
  futuro.
- **Los grupos 8 y 9 son la cuenta de resultados del patrimonio neto.** Se cierran contra la 130 y de ellos sale la
  parte A del ECPN.
- **El ECPN explica el patrimonio neto del balance.** Si no cuadra, hay un error.
- **Los invariantes encontraron lo que no se veía:**
  - el balance sin los grupos 8 y 9;
  - el EFE con una sola 4708;
  - un `NULL` en el ECPN;
  - un prefijo `PN` que también era `PNC`.

**Decisiones:** ADR 0044 · Subvenciones, grupos 8 y 9 y ECPN.

**Siguiente paso:** v0.45.0 · casos completos: un ejercicio entero, de la constitución a las cuentas anuales.

## 2026-10-25 · v0.45.0 · Casos completos

**Qué se hizo**
- **Caso de referencia** (235): «Taller Atlántico SL», un ejercicio entero calculado a mano y validado antes de
  programar.
- **Motor** (0066):
  - `erp.load_case` carga el caso con las funciones de cada módulo;
  - `erp.case_compare` compara 97 cifras con el documento;
  - cuatro arreglos del estado de flujos de efectivo.
- **Pruebas:** 61 SQL y 227 tests de la web.
- **Rama:** `feat/v0.45.0-casos`, que entra en `main` con un Pull Request.

**Lo que se aprende**
- **Todo junto se prueba distinto que por separado.** La cuenta de resultados, el balance, el ECPN, el impuesto y los
  modelos salieron al céntimo a la primera; el EFE tenía cuatro fallos que ningún módulo veía solo.
- **El EFE clasifica por lo que se compra, no por la cuenta del tercero:** el pago de una máquina a la 400 es inversión.
- **Lo devengado no es dinero:** los intereses sin pagar y el impuesto que va a reservas no son flujos.
- **El deterioro, como la amortización:** se suma al resultado en los ajustes.

**Decisiones:** ADR 0045 · Casos completos y lo que encontraron en el EFE.

**Siguiente paso:** v0.46.0 · la pantalla «Casos»: cargar el caso, sus operaciones y la comparación de cifras.

## 2026-10-25 · v0.46.0 · Pantalla «Casos»

**Qué se hizo**
- **Diseño validado antes de construir** (238): dos modos de carga y dónde va la pantalla.
- **Motor** (0067-0068):
  - las operaciones del caso y los asientos de cada una;
  - la empresa del caso;
  - el progreso y el estado de cada cifra.
- **Pantallas:** la tarjeta «Casos completos» en la lista de empresas y «Caso» dentro de la empresa.
- **Pruebas:** 62 SQL y 236 tests de la web.
- **Rama:** `feat/v0.46.0-pantalla-casos`, que entra en `main` con un Pull Request.

**Lo que se aprende**
- **Un caso con su solución es el mejor examen:** cargado «hasta el cierre», el cierre se hace a mano y el ERP corrige
  cada cifra.
- **«Pendiente» no es «diferencia»:** antes del cierre, el resultado no puede cuadrar. El estado depende de un hecho (el
  impuesto contabilizado), no de una suposición.
- **Seguir una diferencia hasta su asiento** es el trabajo del auditor.

**Decisiones:** ADR 0046 · Pantalla «Casos».

**Siguiente paso:** según el plan, la fase 2: contabilidad analítica. Antes, el estudio de los ADR 0043 a 0046 y las
fichas por pantalla.

## 2026-10-26 · v0.47.0 · Mejoras de uso II

**Qué se hizo**
- **Mejoras 7 a 10 de `mejoras-de-uso.md`**, validadas antes de construir.
- **Motor:**
  - 0069: la contabilidad mes a mes;
  - 0070: la lista de asientos con su origen y su estado, los borradores a medias y contabilizar varios.
- **Pantallas:**
  - la fecha de inicio en el alta;
  - «Cerrar mes» en la cabecera;
  - la fecha rápida;
  - «Asientos»;
  - Nuevo asiento, que vuelve a la lista;
  - crear una subcuenta desde el asiento.
- **Pruebas:** 64 SQL y 252 tests de la web.
- **Rama:** `feat/v0.47.0-mejoras-uso`, que entra en `main` con un Pull Request.

**Lo que se aprende**
- **El cierre mensual protege lo revisado:** solo se contabiliza en el mes abierto, como en BC (ventana de registro) y
  SAP (OB52).
- **El estado de un borrador se calcula, no se guarda:** así siempre dice la verdad.
- **El número del asiento llega al contabilizar:** numeración correlativa, por fecha.

**Decisiones:** ADR 0047 · Mejoras de uso II.

**Siguiente paso:** más mejoras de uso que Diosvely va apuntando y, después, la fase 2 (contabilidad analítica).

## 2026-10-26 · v0.48.0 · PGC de estudio

**Qué se hizo**
- **El PGC dentro del ERP**, a partir del prototipo y la especificación de otro chat, con los datos comprobados y el
  diseño validado antes de construir.
- **Motor:** 0071, con seis tablas de solo lectura: 712 cuentas, 70 fichas, 23 NRV y 6 principios. Se añadieron la 2804
  y las cuentas de los grupos 8 y 9.
- **Pantallas:**
  - «PGC de estudio» (`#/pgc`), con cuentas, fichas, normas y principios;
  - un panel en Nuevo asiento: el ⓘ de cada línea, «?» en la cuenta y el botón «PGC».
- **Pruebas:** 65 SQL y 265 tests de la web.
- **Rama:** `feat/v0.48.0-pgc-estudio`, que entra en `main` con un Pull Request.

**Lo que se aprende**
- **El número de la cuenta ya dice qué es:** grupo, subgrupo y cuenta.
- **Cada cuenta tiene su naturaleza:** cuándo se carga y cuándo se abona, con un ejemplo que cuadra.
- **El cuadro de cuentas dice dónde; la norma de valoración, cuánto.**

**Decisiones:** ADR 0048 · PGC de estudio.

**Pendiente:** validar las 70 fichas (regla A3) y añadir las de las cuentas del caso completo que aún no tienen.

**Siguiente paso:** más mejoras de uso que Diosvely va apuntando y, después, la fase 2 (contabilidad analítica).

## 2026-10-26 · v0.49.0 · Empresas temporales para los registrados

**Qué se hizo**
- **Idea de Diosvely:** que los registrados puedan importar su diario y usar la IA, sin llenar los 500 MB de Supabase.
  Diseño validado antes de construir, con el espacio medido (20.000 líneas ≈ 15 MB en el peor caso).
- **Motor:** 0072, con:
  - la empresa temporal (2 h sin uso o 48 h);
  - el latido, la salida y la limpieza por tandas con pg_cron;
  - los topes en una tabla de ajustes;
  - la IA a 5 consultas al día para los registrados.
- **Pantallas:**
  - «Prueba el ERP con tu diario» (desde la v0.60.5, «con un diario de práctica»);
  - el aviso y el tope de líneas;
  - «⏳ Temporal» y su franja;
  - el latido y el aviso al cerrar la pestaña.
- **Pruebas:** 66 SQL y 274 tests de la web.
- **Rama:** `feat/v0.49.0-empresas-temporales`, que entra en `main` con un Pull Request.

**Lo que se aprende**
- **Lo que no se puede detectar, se deduce:** la última señal de vida decide, no el cierre de la pestaña.
- **Limitar por lo que ocupa** (líneas), no por cuántas empresas hay.
- **Postgres reutiliza el espacio de lo borrado, pero no lo devuelve:** hay que vigilar el pico.

**Decisiones:** ADR 0049 · Empresas temporales.

**Pendiente:** comprobar en Supabase que pg_cron programa la limpieza y probar con un registrado de verdad.

**Siguiente paso:** más mejoras de uso que Diosvely va apuntando y, después, la fase 2 (contabilidad analítica).

## 2026-10-27 · v0.50.0 · Puente a Power BI

**Qué se hizo**
- **Para la charla de datos de Microsoft:** un diario de ejemplo (datos ficticios) se importa en el ERP y Claude Code, con el MCP de
  Power BI, construye el informe en PBIP, que se comprueba al céntimo contra el ERP. Diseño validado antes de
  construir.
- **Motor:** 0073, con el esquema `bi` de solo lectura (modelo en estrella de las empresas demo, saldos con la línea del
  balance ya decidida, flujos clasificados y cifras de control) y el usuario `powerbi_reader`.
- **Guía:** `docs/powerbi/GUIA.md`, con la conexión, el modelo, las medidas DAX, las páginas, las cifras esperadas y las
  instrucciones para Claude Code.
- **Comprobado en Supabase:** `powerbi_reader` lee `bi` y no puede ni entrar en el esquema del ERP.
- **Pruebas:** 67 SQL; la web no cambia (274 tests).
- **Rama:** `feat/v0.50.0-puente-power-bi`, que entra en `main` con un Pull Request.

**Lo que se aprende**
- **Un contrato de datos** separa el ERP de los informes: el ERP cambia por dentro sin romperlos.
- **El ERP decide, Power BI calcula:** las reglas contables viven en un solo sitio.
- **En Supabase, cada Run del SQL Editor es una sesión nueva:** un `set role` no pasa a la ejecución siguiente.

**Decisiones:** ADR 0050 · Puente a Power BI.

**Pendiente:** el primer ensayo en Power BI Desktop (conexión, certificado y medidas DAX frente a las cifras esperadas).

**Siguiente paso:** preparar la charla (ensayos con Claude Code y el MCP, diapositivas y vídeo de respaldo).

## 2026-10-28 · v0.51.0 · Mes rápido y simulación con los asientos en edición

**Qué se hizo**
- **Mes rápido:** en los informes con «hasta», la fecha se escribe como en los asientos (`0102`) y hay botones de mes.
- **Simulación:** una casilla incluye los asientos en edición para ver su efecto en el balance, la PyG, las sumas y
  saldos, el mayor, los flujos y los ratios antes de contabilizarlos. Diseño validado antes de construir.
- **Motor:** 0074, con una sola regla para todos los informes y el parámetro `p_drafts`.
- **Pruebas:** 68 SQL y 281 tests de la web.
- **Rama:** `feat/v0.51.0-mes-y-simulacion`, que entra en `main` con un Pull Request.

**Lo que se aprende**
- **Una sola regla** de «qué cuenta en un informe» evita que dos informes digan cosas distintas.
- **Simular es contabilizar sin dejar huella:** la prueba compara el informe simulado con el de después de contabilizar.
- **Un ajuste local de la transacción** limita la simulación a la consulta que la pide.

**Decisiones:** ADR 0051 · Mes rápido y simulación.

**Siguiente paso:** v0.52.0, la barra superior con «Tableros» (diseño aparte).

## 2026-10-28 · v0.52.0 · Barra superior y tableros

**Qué se hizo**
- **Barra superior** con «Tableros ▾», encima del contenido; el menú lateral sigue igual.
- **Primer tablero, «Resumen de dirección»:** cifras clave, ingresos y gastos de cada mes, resultado acumulado,
  tesorería y salud financiera, con los filtros de los informes. Diseño validado antes de construir.
- **Motor:** 0075, con el catálogo (métricas, tableros y tarjetas) y `erp.dashboard_data`. La clasificación del balance
  a varias fechas va en una sola pasada (de 18 s a 2,6 s con un diario grande).
- **Pruebas:** 69 SQL y 289 tests de la web.
- **Rama:** `feat/v0.52.0-tableros`, que entra en `main` con un Pull Request.

**Lo que se aprende**
- **Un catálogo** dice qué es cada cifra una sola vez; la web, Power BI o la IA lo leen sin repetir reglas.
- **Medir antes de dar algo por bueno:** el tablero cuadraba, pero tardaba 18 s con un diario grande.
- **Una pasada en vez de 26:** sumar por días una vez y leer el saldo a cada fecha.

**Decisiones:** ADR 0052 · Barra superior y tableros.

**Siguiente paso:** nuevos tableros (tesorería y cobros, rentabilidad, ventas y gastos) como filas del catálogo, y más
botones en la barra superior.

## 2026-10-28 · v0.52.1 · Comprobaciones y Caso tardaban demasiado

**Qué pasó**
- En Supabase, Comprobaciones y Caso de «Taller Atlántico SL» daban «La consulta ha tardado demasiado» (límite de 8 s).

**Causa** (reproducida en local con una empresa de 150.000 asientos al lado del caso)
- `erp.audit_lines` buscaba el documento de cada apunte con `= coalesce(e.reversal_of, e.id)`. Con la seguridad fila a
  fila, PostgreSQL no usa el índice para esa condición y recorría tablas enteras, de todas las empresas, por cada apunte.
- Las funciones de flujos empezaban por los apuntes de las cuentas 57 de todas las empresas.
- El JIT de PostgreSQL compilaba cada consulta: 2,5 s de compilación para 0,08 s de consulta.

**Arreglo:** 0076 (la clave calculada aparte, los apuntes filtrados por empresa y JIT apagado) y la fase 70, que falla
sin el arreglo. Pruebas: 70 SQL.

**Lo que se aprende**
- **Un informe no debe depender del tamaño de las otras empresas.** La prueba lo comprueba con el plan de la consulta.
- **Con la seguridad fila a fila, las condiciones deben ser simples** (`columna = valor`) para que se usen los índices.
- **Medir dónde se va el tiempo** (`auto_explain`, `pg_stat_user_functions`) antes de tocar nada.

## 2026-10-29 · v0.52.2 · Comprobaciones en empresas grandes de varios años

**Qué pasó**
- Tras la v0.52.1, Comprobaciones y Caso iban bien en empresas pequeñas, pero en empresas grandes importadas de varios
  años seguía saliendo «La consulta ha tardado demasiado».

**Causa** (reproducida con una empresa importada grande de varios años; Comprobaciones, 9,9 s)
- `erp.audit_lines`, que Comprobaciones usa 7 veces, hacía hasta 19 búsquedas por apunte para saber su origen.
- Con asientos manuales, la comprobación de cuentas controladas revisaba asiento por asiento: 20 s.
- La seguridad fila a fila se evaluaba en cada fila leída, y algunas funciones leían el diario de todos los años.

**Arreglo:** 0077 (origen de todos los asientos de una vez, cuentas controladas en bloque, solo los asientos del
ejercicio y el permiso una vez por llamada con `erp.can_report`) y la fase 71, que falla sin el arreglo (14 s).
Mismos resultados. Pruebas: 71 SQL.

**Lo que se aprende**
- **Probar con volumen real:** con datos pequeños todo va rápido; los problemas salen con años de historia.
- **Pensar en conjuntos, no en filas:** calcular una vez para todos en lugar de una vez por cada uno.
- **Las estimaciones del planificador importan:** si cree que hay una fila, puede cruzar miles de filas por miles.

## 2026-11-01 · v0.52.3 · Cada empresa, independiente del tamaño de las demás

**Qué pasó**
- Con la 0077 aplicada, Comprobaciones de una empresa importada grande seguía tardando 12–20 s en Supabase; en local, 0,7 s con
  los mismos datos.

**Cómo se encontró**
- Una consulta de medición en el SQL Editor de Supabase, pieza a pieza: `audit_lines` 2,4 s (70 ms en local); contar
  los asientos de un ejercicio con la seguridad fila a fila, 929 ms (63 ms en local).
- En local, PostgreSQL 17.6 (el de Supabase) y las tres empresas importadas en la misma base: Comprobaciones de la primera
  pasaba de 0,9 s a 2,1 s sin cambiar sus datos. Varias consultas recorrían los apuntes de **toda la base**.

**Arreglo:** 0078 (apuntes asiento a asiento o filtrados por la empresa, `audit_lines` una sola vez y el permiso una
vez) y la fase 72, que falla sin el arreglo (97 ms → 870 ms al crecer otra empresa). Mismos resultados. Pruebas: 72 SQL.

**Lo que se aprende**
- **Medir donde falla, no donde funciona:** en local iba bien; la medición en Supabase señaló la pieza exacta.
- **Una consulta de una empresa no debe depender de las demás:** filtrar por la empresa también en las tablas grandes
  (los apuntes), no solo en la principal.
- **Probar con varias empresas a la vez**, como en producción.

## 2026-11-01 · v0.52.4 · Comprobaciones lee solo los apuntes que necesita

**Qué pasó**
- Con la 0078, Comprobaciones tardaba 2,3 s en Supabase con la memoria caliente, pero la primera vez la web aún daba
  «La consulta ha tardado demasiado».

**Causa:** en Supabase todo va entre 6 y 15 veces más lento que en local, y con la memoria fría lo que cuesta es leer
del disco. Comprobaciones leía todos los apuntes del ejercicio y solo usa los de las cuentas 47, los que llevan impuesto y los
de asientos manuales (en una empresa importada grande, una cuarta parte).

**Arreglo:** 0079 (`erp.audit_lines_checks` lee solo esos, con un índice parcial) y la fase 73. Mismos resultados.
Pruebas: 73 SQL.

**Lo que se aprende**
- **En caliente y en frío no es lo mismo:** la primera consulta del día lee del disco; medir las dos.
- **Leer solo lo que se usa** es la optimización más segura: menos datos, mismo resultado.

## 2026-11-01 · v0.53.0 · Tablero «Rentabilidad y márgenes»

**Qué se hizo**
- Primero de los cinco tableros nuevos que pidió Diosvely (`plan-tableros.md`), con el diseño validado antes de
  construir: ventas, margen bruto, EBITDA y resultado; los márgenes a lo largo del año; ventas y margen bruto de cada
  mes; y la estructura de costes sobre las ventas.
- Casi todo son filas del catálogo (0080): 13 métricas, el tablero y sus 4 tarjetas. Solo se programó el signo de las
  métricas de partida (los gastos en positivo) y, en la web, el eje en % y la tercera serie.

**Lo que salió al probar**
- Sin el signo, los aprovisionamientos salían en −37.000 y el margen bruto, mayor que las ventas (la fase 74 lo vigila).
- Al dibujar los márgenes, el eje salía de 0 a 100 en unidades: los márgenes (entre 0 y 1) quedaban pegados al cero.
  Se vio dibujando el tablero con los datos del caso antes de entregarlo.

**Arreglo y pruebas:** 0080, fase 74 y un test de la web, que fallan sin el arreglo. Pruebas: 74 SQL y 290 de la web.

**Lo que se aprende**
- **Margen bruto, EBITDA y margen neto** cuentan la misma historia por capas: el negocio, la explotación antes de
  amortizar y lo que queda para el socio.
- **Comprobar con los datos, no solo con las pruebas:** el eje en % no lo detectaba ninguna prueba; dibujarlo, sí.
- **El catálogo cumple:** un tablero nuevo han sido filas y dos detalles de código que ya sirven para los siguientes.

## 2026-11-01 · v0.54.0 · Tablero «Tesorería y circulante»

**Qué se hizo**
- Segundo de los cinco tableros nuevos, con el diseño validado antes de construir (`diseno-v0.54.0.md`): tesorería,
  clientes, proveedores y fondo de maniobra; entradas y salidas de cada mes; tesorería y fondo de maniobra a fin de mes;
  y liquidez y plazos con la zona de Ratios.
- Dos tipos de métrica nuevos en el catálogo (0081): el movimiento de tesorería y los días. En la web, solo la unidad
  «días» y dos textos de enlace.

**Decisiones de Diosvely:** todas las entradas y salidas (no solo las de explotación), periodos medios con los días
transcurridos y el vencido para la v0.57.0.

**Pruebas:** fase 75 y dos tests de la web, que fallan sin el cambio:
- si se suman los apuntes de las 57 uno a uno, «el traspaso no es una entrada: 500»;
- con 365 días siempre, el periodo de cobro a mitad de año sale mal.
Pruebas: 75 SQL y 292 de la web.

**Lo que se aprende**
- **Tesorería no es resultado:** el caso gana 64.276 € y tiene 129.860 € en el banco, pero paga a 158 días; el tablero
  lo enseña de un vistazo.
- **El asiento es la unidad del movimiento de caja:** dentro de un asiento, un traspaso entre cuentas 57 suma cero.
- **Un ratio a mitad de año necesita su periodo:** comparar un saldo con las ventas de medio año como si fueran de uno
  entero da la mitad (o el doble) de lo real.

## 2026-11-01 · v0.55.0 · Tablero «Impuestos»

**Qué se hizo**
- Tercero de los cinco tableros nuevos, con el diseño validado antes de construir (`diseno-v0.55.0.md`): el IVA / IGIC
  devengado y deducible de cada trimestre, el resultado, las retenciones y un resumen del año.
- La lista de cuentas de impuesto de la liquidación pasa a una función compartida (`erp.tax_accounts`), sacada con un
  script para no reescribir a mano una función crítica. La liquidación y el tablero leen lo mismo.
- Dos tipos de métrica nuevos (impuesto y movimiento de cuenta) y las series por trimestre.

**Lo que salió al probar**
- **Fase 75:** la nueva restricción del catálogo aceptaba un sentido vacío. `flow in (…)` con NULL da NULL, y
  PostgreSQL da por buena una restricción que da NULL. Ahora se exige `flow is not null`, con su regresión.
- **Al dibujar el tablero:** la tabla «Resumen del año» enlazaba a Ratios y tenía una columna de zona vacía; ahora
  enlaza a la Liquidación y la columna solo sale si hay zona.

**Pruebas:** fase 76 (cada trimestre = su liquidación; falla si contaran los asientos de liquidación) y cinco tests de
la web. Pruebas: 76 SQL y 295 de la web.

**Lo que se aprende**
- **Una regla, un sitio:** si dos pantallas tienen que cuadrar, deben leer la misma función, no dos copias.
- **NULL en una restricción CHECK** no la incumple: hay que pedir `is not null` además del `in (…)`.
- **Las pruebas viejas protegen las nuevas:** la de la v0.54.0 encontró el fallo de la v0.55.0.

## 2026-11-01 · v0.56.0 · Tablero «Ventas y gastos»

**Qué se hizo**
- Cuarto de los cinco tableros nuevos, con el diseño validado antes de construir (`diseno-v0.56.0.md`): ventas frente
  al año anterior, los 10 clientes y proveedores con más volumen y los gastos por naturaleza.
- Tipo de tarjeta nuevo, el ranking, calculado **desde la contabilidad por subcuenta**: así funciona también en las
  empresas importadas, que no tienen facturas en el ERP.

**Decisiones de Diosvely:** volumen sin impuestos desde los asientos, inversiones en el ranking de proveedores y los
10 primeros con el «Resto».

**Lo que salió al construir**
- Con el «grupo 7» del diseño, las ventas a un cliente podían recoger ingresos que no son ventas; con las cuentas 700 a
  709 (las de la partida 1 de la PyG), el total es exactamente la cifra de negocios.
- Al dibujarlo, las barras no quedaban alineadas porque la columna del importe cambiaba de ancho en cada fila.

**Pruebas:** fase 77 (falla si el volumen se midiera por lo que se mueve en la cuenta del cliente) y dos tests de la
web. Pruebas: 77 SQL y 297 de la web.

**Lo que se aprende**
- **Una venta es un abono en la 70; el cliente lo dice la subcuenta del mismo asiento.** Un cobro no es una venta.
- **La concentración de clientes** es un riesgo que se ve en una línea.
- **Diseñar para los datos que hay:** las facturas son la fuente más precisa, pero las empresas importadas solo traen
  asientos.

## 2026-11-01 · v0.57.0 · Tablero «Calidad de la contabilidad» y aviso en el Balance

**Qué se hizo**
- Último de los cinco tableros, con el diseño validado antes de construir (`diseno-v0.57.0.md`): una lista de control
  a una fecha (saldos al revés, borradores, meses sin cerrar, liquidaciones pendientes, vencidos y terceros sin
  conciliar) y dos rankings (cuentas al revés y clientes con vencido).
- El aviso de saldos al revés en el propio Balance: franja, ⚠ en la partida y nota en la cuenta. Cierra la duda de la
  400 deudora: sigue en Existencias (sin compensar) y ahora se ve el aviso sin ir a Comprobaciones.

**Lo que salió al construir**
- El caso trae un saldo al revés real: Reservas voluntarias deudora por los gastos de la ampliación de capital.
- Una caja acreedora no se puede contabilizar (el ERP la bloquea); en la prueba entra como en una importación.
- La web no puede llamar a `draft_problem`: se usa `draft_ready`.

**Pruebas:** fase 78 (cada problema provocado uno a uno; falla si los meses sin cerrar se contaran fuera de la
contabilidad mes a mes) y cuatro tests de la web. Pruebas: 78 SQL y 302 de la web.

**Lo que se aprende**
- **No compensar y avisar:** el ERP no sabe si un saldo al revés es un anticipo o un error; dice dónde mirar.
- **«Imposible» no es lo mismo que «dudoso»:** una caja acreedora es un error; un proveedor deudor, una pregunta.
- **Cinco tableros, un catálogo:** cada uno añadió un tipo (signo, movimiento, trimestre, ranking, lista de control) que
  sirve a los siguientes.

## 2026-11-02 · v0.57.1 · Documentación al día

**Qué pasó**
- Al revisar el README, la hoja de ruta acababa en la v0.55.0. Causa: el cierre de la v0.56.0 (paso 278) no se ejecutó
  antes del commit, y el de la v0.57.0 buscaba los textos de la v0.56.0 para colocar los suyos: no los encontró y se
  saltó el CHANGELOG, el README y la versión (sí aplicó su ADR, su captura y la bitácora).
- Además, los scripts `aplicar-paso*.mjs` se habían subido al repositorio.

**Qué se hizo (análisis de toda la documentación del repositorio)**
- Recuperado lo de la v0.56.0 y la v0.57.0, y la versión 0.57.1.
- `modelo-datos.md`, que seguía en la v0.2.0, ahora describe las 85 tablas y 23 vistas por área.
- README (tests, modelo, documentación, estructura), glosario (tableros), seguridad de Supabase (tareas de pg_cron,
  diagnóstico y `powerbi_reader`) y el README de la web, que era la plantilla de Vite.
- `aplicar-paso*.mjs` fuera del repositorio y en `.gitignore`.

**Lo que se aprende**
- **Cada script de cierre depende del anterior:** si uno no se aplica, el siguiente avisa («no encuentro…»). Leer los
  avisos antes de hacer el commit.
- **La documentación también envejece:** un documento sin fecha de revisión (el modelo de datos) puede quedarse 55
  versiones atrás sin que nada avise.

## 2026-11-03 · v0.58.0 · Permisos: «lo tuyo, todo; lo de otro, nada»

**De dónde viene**
- Un comentario en LinkedIn al anuncio del Mini ERP: «que cada rol vea y modifique solo lo previsto, también al
  importar datos y consultar la IA». Antes de hacer nada, la pregunta fue si servía al objetivo. Sí: la seguridad entre
  usuarios importa antes de abrir más el ERP.

**Qué pasó**
- **Paso 283, medir sin cambiar nada:** diez actores frente a 27 acciones. Salieron cosas bien (sin sesión no se ve
  nada, el lector solo lee) y cosas que arreglar (la limpieza de temporales abierta a cualquiera, 28 funciones
  ejecutables sin sesión).
- **La medición proponía preguntas de empresa real** (¿puede el contable cerrar? ¿y pagar lo que contabiliza?).
  Diosvely las paró: es un ERP para aprender, y separar funciones impediría ver el ciclo completo. Criterio: cada
  persona es dueña absoluta de su información y nadie entra en la de otro.
- **Paso 284, fijar y arreglar:** la IA para quien administra su empresa; la matriz pasa a ser lo que se exige; y la
  **guardiana**, que prueba todas las funciones comparando la respuesta con la de una empresa que no existe.
- **La guardiana encontró lo que la matriz no veía:** el propietario podía ver los accesos de la empresa de otro, darse
  acceso con otra cuenta, publicarla como demo y leer sus opiniones sobre la IA. Y encontró un NULL en mi primer
  arreglo.
- **Paso 285:** `docs/permisos.md` generado desde la prueba, la tabla de roles en Accesos con un test que la ata al
  documento, y el ADR 0058.

**Pruebas:** fases 79 y 80 (y cambian la 24 y la 66) y seis tests de la web. Pruebas: 80 SQL y 306 de la web.

**Lo que se aprende**
- **Antes de construir por un comentario, preguntar si sirve al objetivo.** Y luego medir antes de cambiar.
- **Las buenas prácticas dependen del propósito:** la separación de funciones protege una empresa real; aquí
  estorbaría el aprendizaje. Lo que sí vale siempre es el aislamiento entre usuarios.
- **Probar contra «algo que no existe»** evita clasificar 267 funciones a mano y vigila también las que vengan.
- **El NULL vuelve:** `true and NULL` es NULL y `if not NULL` no entra. Toda comprobación de permiso necesita su
  `coalesce`.
- **El propietario también es «otro»** para las empresas de los demás.

## 2026-11-03 · v0.59.0 · Empresas sintéticas con semilla

**Qué pasó**
- **Paso 286 · el generador:** `erp.create_synthetic_company` llena una empresa con las funciones de cada módulo. Salió a
  la primera (460 asientos en 3 segundos), pero la lista de control encontró **mi propio error**: pagaba el 111 y el 115
  juntos en la primera subcuenta 4751, que quedaba deudora. Y el proveedor «deudor» de las incidencias no lo era,
  porque aún debía facturas.
- **El orden de fecha importa:** el ERP bloquea un banco en negativo en cualquier fecha. Planificar todo primero y
  ejecutarlo en orden de fecha lo evita y, además, da siempre los mismos números de asiento.
- **Paso 287 · la web:** la tarjeta con semilla, perfil y meses, la insignia 🎲 y «Copiar datos para informar de un
  error», probados en un navegador.
- **Paso 288:** `docs/casos-sinteticos.md` con las semillas de la comunidad, y el ADR 0059.

**Pruebas:** fase 81 y diez tests de la web. Las mismas huellas en dos bases de datos distintas, y un barrido de 12
semillas por perfil. Pruebas: 81 SQL y 316 de la web.

**Lo que se aprende**
- **Una semilla es una receta:** una línea («4817, taller, 12 meses») reproduce 463 asientos sin compartir datos de
  nadie.
- **Determinista no es lo mismo que fijo:** `random()` con `setseed` depende del orden de todo lo demás; un hash de la
  semilla y un contador, no.
- **Generar con los caminos del usuario** prueba el ERP de paso. Las reglas que me pararon (el banco en negativo, el
  saldo al revés) son las que protegen a quien lo usa.
- **Una SL no puede estar en recargo de equivalencia:** el perfil de comercio tuvo que ser el mayorista que vende a
  tiendas en recargo.

## 2026-11-04 · v0.59.1 · Por tandas, y confirmar lo que se crea

**Qué pasó**
- En Supabase, la empresa sintética «empezaba» pero no aparecía. El error estaba **abajo del todo de la página**
  («La consulta ha tardado demasiado… statement timeout»): generar un año de una vez pasaba de los ~8 s de Supabase y
  se deshacía todo. En local tardaba 3 s, y yo no lo medí contra ese límite, aunque ya estaba documentado en la 0029.
- **Diosvely:** «das crear y el sistema no notifica si se hizo o no». De ahí la regla: todo lo que se crea se confirma
  con un cuadro de diálogo.

**Qué se hizo**
- **Por tandas (0087):** preparar y guardar el plan, y después tandas de 25 desde la web, con progreso y «Continuar la
  generación». Las huellas, idénticas a la v0.59.0.
- **El diálogo común** en las cuatro formas de crear empresa, y la caja de error que se desplaza sola en todas las
  pantallas. Las 28 pantallas restantes se migran poco a poco (lista en el Project).

**Pruebas:** 81 SQL y 321 de la web.
- La fase 81 corta «de una vez» con un límite de 1,5 s y termina por tandas con la misma huella.
- En la web, las tandas se adaptan si se cortan.
- Se probó en un navegador.

**Lo que se aprende**
- **Medir contra el límite real, no contra el equipo de pruebas:** 3 s en local no dicen nada si el servidor corta a
  los 8 y es varias veces más lento.
- **Atomicidad:** lo cortado se deshace entero. Por eso no quedaba nada, ni siquiera la empresa.
- **Un error que no se ve no existe para quien usa el programa:** confirmar en un diálogo lo importante y llevar a la
  vista lo que falla.

## 2026-11-05 · v0.59.2 · El proveedor deudor, en Deudores

**De dónde viene:** del chat de estudio. Diosvely probó en su empresa un proveedor con saldo deudor y un banco en
descubierto. El ERP no compensaba y avisaba, pero llevaba la 400 deudora a Existencias (como la 407), mientras la 410
deudora iba a Otros deudores: dos criterios para el mismo caso. Además, la nota de la 400 se contradecía («pago
duplicado…; al cierre a la 407»).

**Decisión de Diosvely:** una cuenta con el saldo al revés se presenta en la partida de ese saldo, sin compensar y con
su aviso.

**Qué se hizo (0088):**
- la 400–409 deudora, a Otros deudores (salvo la 407, que sigue en Existencias, y la 406, que resta en Proveedores);
- notas nuevas para la 400 y el banco;
- en el Balance, cada cuenta de una partida desplegada dice su sublínea.

**Pruebas:** las fases 11 y 78 cambian la partida esperada y comprueban la 407 y la 406; las dos fallan sin la 0088.
Pruebas: 81 SQL y 323 de la web.

**Lo que se aprende**
- **Presentar no es corregir:**
  - el banco en descubierto está bien en el mayor; solo se presenta en el pasivo, y si se hace el asiento se revierte;
  - el proveedor deudor suele ser algo que corregir, con un asiento definitivo.
- **El estudio encuentra lo que las pruebas no:** las pruebas comprobaban lo que el ERP hacía, no si era el mejor
  criterio.

## 2026-11-05 · v0.59.3 · Portada nueva

**De dónde viene:** Diosvely veía la portada «un poquito feita» y trajo una propuesta con un prototipo. Lema elegido:
«Tu aliado en la contabilidad y el análisis financiero». Se prueba en local hasta que le guste, sin publicar.

**Criterio del constructor sobre la propuesta:**
- se queda la estructura (cabecera, portada con imagen, 6 funciones, por qué, banda final y pie);
- la imagen es una **captura de la aplicación** con el tablero de una empresa sintética (semilla 4817 · taller · 12 meses) con «datos
  ficticios», no un panel inventado con cifras de adorno;
- «con empresas de práctica», no «datos reales» (ADR 0010);
- sin fuentes externas ni ilustraciones 3D: la CSP solo deja `font-src 'self'`, y los colores son variables, para que
  el modo oscuro siga funcionando (hay una captura para cada modo);
- el formulario de acceso sigue a la vista; el botón de la cabecera lleva a él sin tocar el hash, que es la ruta.

**Pantallas pendientes de diálogo:** la portada (crear cuenta y entrar como invitado) sale de la lista.

**Pruebas:** 331 de la web (nueva `landing.test.js`: enlaces, textos en los dos idiomas, «datos ficticios», sin
nombres de programas comerciales, y el desplazamiento sin cambiar de ruta). Revisión visual en escritorio, móvil,
oscuro e inglés.

**Lo que se aprende**
- **Una captura de la aplicación enseña más que un dibujo:** quien llega ve lo que va a encontrar, y no promete nada que no exista.

## 2026-11-06 · v0.60.0 · El Balance en los tres modelos del PGC

**De dónde viene:** Diosvely comparó el Balance del ERP con una foto del BOE: en el ERP las Existencias son «I» y en el
BOE «II». No era un error. El ERP usa el modelo de PYMES (RD 1515/2007) y la foto era del modelo normal del PGC general
(RD 1514/2007), que empieza el activo corriente por «Activos no corrientes mantenidos para la venta». Su próximo vídeo
es del Balance, así que se pueden ver los tres modelos. Diseño validado (`diseno-v0.60.0.md`); Diosvely copió el
modelo normal del BOE consolidado.

**Cómo:** PYMES no cambia y sigue siendo la clasificación del ERP. El abreviado y el normal solo recolocan las cuentas
ya calculadas (0089). El abreviado se deriva del normal, para que no puedan contradecirse.

**Pruebas:** fase 82 (2.848 casos de cobertura, las cuatro sintéticas a tres fechas, casos del BOE, PYMES igual y
permisos); 82 de 82 en la base de datos y 337 tests de la web. Tres pruebas antiguas se ajustaron porque cambia la firma
de las funciones (fases 68 y 78) o el número de fuentes (fase 49).

**Pantallas pendientes de diálogo:** ninguna; el Balance no crea nada.

**Lo que se aprende**
- **El BOE pone la (1034) y la (1044) en el pasivo, restando:** la deuda es la 194 (capital emitido pendiente de
  inscripción); la 1034 y la 1044 la minoran hasta que se inscribe. Fue lo único que la prueba de cobertura encontró en otra masa.

## 2026-11-08 · v0.60.1 · Revisión ética de los textos

**De dónde viene:** Diosvely decidió que el contenido del proyecto sea didáctico, sin polémicas ni comparaciones. Los
chats especialistas del proyecto revisaron la documentación pública y encontraron nombres de programas comerciales,
la contraposición de los modos de control y una expresión de captación. Es la primera versión de la etapa de
correcciones, y solo cambia palabras (diseño validado, `diseno-v0.60.1.md`; ADR 0063).

**Qué se hizo:**
- unas 130 frases corregidas en 67 archivos: web, README, CHANGELOG, bitácora, 16 ADR y comentarios;
- los modos de control, por lo que hacen: «Estricto: control antes de contabilizar» y «Guiado: control después»;
- migración 0090, solo de textos: el concepto del modo de control, el ejemplo de la cuenta 112 (ahora inventado) y
  dos comentarios de la base de datos;
- README, glosario y CHANGELOG al día.

**Pruebas:** fase 83 y `ethics.test.js`, las dos con su regresión dentro. 83 de 83 en la base de datos y 339 tests de
la web.

**Pantallas pendientes de diálogo:** ninguna; no se crea nada nuevo.

**Lo que se aprende**
- **Control preventivo y control posterior:** dos formas de controlar la misma cuenta, y un auditor usa las dos.
  Explicarlas por lo que hacen enseña más que atribuirlas a un programa.
- **Una regla de contenido también se prueba.** Si una regla importa, una prueba la vigila cuando el proyecto crece.

## 2026-11-09 · v0.60.2 · Correcciones del Impuesto sobre Sociedades y prueba del borrado

**De dónde viene:** la segunda versión de la etapa de correcciones. Dos hallazgos del chat de auditoría fiscal (AF-02 y
AF-03) y uno del de seguridad (SEG-05), aprobados por Diosvely (diseño `diseno-v0.60.2.md`).

**Qué se hizo:**
- **AF-02:** los tipos de la microempresa de 2025 (21 % / 22 %) y desde 2027 (17 % / 20 %). Antes, 2025 daba error y
  2027 aplicaba los de 2026 (migración 0091).
- **AF-03:** el período impositivo de la declaración (por defecto, el año entero) y el tramo de 50.000 € repartido por
  días cuando es más corto. La pantalla lo enseña y deja cambiar el inicio en el borrador; la fecha de inicio de la
  contabilidad solo se sugiere. `erp.corporate_tax_quota` recibe los días y `erp.corporate_tax_period` cambia el inicio.
- **SEG-05:** la fase 66 recorre las 43 tablas con `company_id` tras borrar una empresa temporal; crea a propósito una
  tabla sin cascada para comprobar que la detecta.

**Pruebas:** fase 52 (falla sin la 0091: 2027 daba 20.000) y fase 66. 83 de 83 en la base de datos y 341 tests de la
web.

**Pantallas pendientes de diálogo:** ninguna nueva (cambiar la fecha no crea nada).

**Lo que se aprende**
- **El ejercicio contable y el período impositivo pueden no coincidir.** El primer año de una sociedad empieza cuando
  nace la sociedad (compruébalo en la escritura y los estatutos), y el tramo reducido se ajusta a los días. *(Precisado
  en la v0.60.9, AF-24: el art. 27 LIS no fija ese día.)*
- **Una prueba que vigila todas las tablas** sigue valiendo cuando el proyecto crece: no hay que acordarse de añadir
  cada tabla nueva.

## 2026-11-09 · v0.60.3 · Correctoras del activo, escrituras directas y bitácora sin cifras de diarios de estudio

**De dónde viene:** la tercera versión de la etapa de correcciones, con todo lo que Diosvely aprobó del buzón el
09-11-2026: auditoría fiscal (AF-04 a AF-06), seguridad (SEG-09 a SEG-12) y redacción (H-23, H-24, H-27, H-28, H-30 a
H-32). Tres correcciones de redacción (H-25, H-26 y H-29) se reservan para hacerlas en directo en un vídeo.

**Qué se hizo:**
- **AF-05:** las correctoras del activo con saldo acreedor (437, 5393, 5394, 5395 y 549) restan en su partida del activo
  en los tres modelos del Balance (migración 0092). AF-04 y AF-06 en el ADR 0062.
- **SEG-09 a SEG-11:** sin escrituras directas en `erp.company_users`; `created_by`, la semilla de una sintética y la
  demo de una sintética, protegidos en el disparador de la empresa; el tercero del apunte, de su empresa.
- **SEG-12:** la guardiana (fase 80) exige RLS en todas las tablas y prueba las escrituras directas tabla a tabla.
- **Bitácora:** fuera las cifras de los diarios de práctica, la frase cortada, la comparación de un formato con un
  programa, las notas de la revisión externa y el nombre de la empresa de prueba; números de versión en las primeras
  entradas. ADR 0010 con la política de uso.

**Pruebas:** fases 80 y 82 (fallan sin la 0092). 83 de 83 en la base de datos y 341 tests de la web.

**Pantallas pendientes de diálogo:** ninguna nueva (no cambia ninguna pantalla).

**Lo que se aprende**
- **El paréntesis del modelo de balance del BOE significa «resta aquí»:** una correctora se queda en su partida aunque
  tenga su saldo normal.
- **Dos puertas a la misma casa:** la web entra por las funciones; la API, también por las tablas. La seguridad tiene
  que estar en la RLS y en los disparadores, y la prueba tiene que intentar entrar por las dos.
- **Lo que se aprende de un diario de estudio se cuenta sin sus cifras.**

## 2026-11-10 · v0.60.4 · Logo, grupos 8 y 9 y la corrección en directo

**De dónde viene:** la versión que se hizo grabando el vídeo 02 («Cómo trabajo y cómo audito el Mini ERP»): hallazgos
de redacción (H-25 y H-29) y de auditoría fiscal (AF-06), aprobados por Diosvely, y el logo nuevo. La corrección del
plazo de pago (H-26) queda pendiente: Diosvely quiere que auditoría fiscal la revise antes.

**Qué se hizo:**
- Logo en la cabecera de la portada (claro y oscuro) e icono nuevo.
- AF-06: los grupos 80-82 y 90-92 sin regularizar, en «A-2) Ajustes por cambios de valor»; sus cuentas, en la plantilla
  (migración 0093).
- H-25: el CIF desapareció en 2008. H-29: «captura de la aplicación».
- Diagnóstico de Supabase al día.

**Pruebas:** 83 de 83 y 341 tests.

**Lo que se aprende**
- **No todo el grupo 9 es una subvención:** una ganancia de valor no realizada va al patrimonio neto, pero en «Ajustes
  por cambios de valor».
- **Un archivo generado también envejece:** el diagnóstico comparaba con la migración 0089 y daba diferencias que no
  eran errores. Se regenera al cerrar cada versión.

## 2026-11-14 · v0.60.5 · Nadie toca los asientos por la puerta de atrás

**De dónde viene:** los hallazgos del chat de seguridad (SEG-13 a SEG-20), de redacción y de auditoría fiscal que
Diosvely aprobó el 14-11-2026. Primera de las dos versiones para cerrar lo pendiente de los chats: esta no cambia ningún
cálculo contable; la siguiente (operaciones societarias) espera las respuestas de auditoría fiscal.

**Qué se hizo:**
- Migración 0094: una línea no cambia de asiento; un asiento solo se contabiliza con las condiciones de
  `erp.post_entry`; la subcuenta de un tercero, de su empresa y de su tipo; tope de tamaño en las opiniones de la IA.
- Avisos en el panel de IA y cabeceras de seguridad en sus respuestas.
- El diagnóstico de Supabase compara también la RLS, las políticas y los permisos, con su prueba en la CI.
- Textos: la regla de los diarios de estudio de terceros (sin nombres, sin cifras, nunca demo; ADR 0010), «un diario de
  práctica», sin autores de manuales y las correcciones menores de redacción. Límites del Balance abreviado (AF-07) y
  reserva legal validada (AF-10).

**Pruebas:** 83 de 83 (la fase 80 con cuatro regresiones nuevas), la prueba del diagnóstico y 345 tests.

**Lo que se aprende**
- **La regla tiene que estar donde se escribe el dato:** la pantalla solo contabiliza con `erp.post_entry`, pero la API
  deja escribir en la tabla. Si la condición vive en la función, una escritura directa se la salta; en el disparador, no.
- **Un archivo generado tiene que salir igual cada vez:** el diagnóstico ordenaba algunas listas «por 1», que en
  PostgreSQL es ordenar por una constante. Con un orden explícito, la CI puede comprobar que está al día.

## 2026-11-15 · v0.60.6 · Operaciones societarias según la ley y ajustes protegidos

**De dónde viene:** los hallazgos de auditoría fiscal (AF-11 a AF-15), seguridad (SEG-21, SEG-22), redacción (H-49 a
H-54) y dos puntos del informe externo (H-072, H-079), aprobados por Diosvely el 15-11-2026.

**Qué se hizo:** migración 0095 (reparto del resultado con pérdidas, reducción de capital de la SL, art. 326, ajustes
de la empresa, ejercicios y meses, devolución de la consulta de IA); el importador avisa de un importe que no es un
número; textos.

**Lo que se aprende**
- **El orden del reparto depende de las pérdidas:** con capital 30.000, pérdidas 20.000 y beneficio 21.000, el
  patrimonio (31.000) no baja del capital: 2.100 a reserva legal y 18.900 a compensar. Con pérdidas de 25.000 sí baja
  (26.000): los 21.000 compensan y la reserva legal espera.
- **Ser más estricto que la ley también es un error en un laboratorio:** el ERP prohibía dividendos con cualquier
  pérdida pendiente y enseñaba una regla que no existe.
- **Un arreglo de seguridad puede abrir un hueco nuevo:** la comprobación de la v0.60.5 daba por bueno un asiento sin
  mes. La revisión diaria lo encontró al día siguiente.

## 2026-11-16 · v0.60.7 · El Balance que cuadra y engaña

**De dónde viene:** el vídeo 03. Una empresa de práctica, ficticia, con un banco con dinero, otro en descubierto y la
caja en negativo: compensado, su Balance cuadra y la prueba ácida sale 19,46; sin compensar, 3,87. Diosvely pidió que
el Mini ERP enseñara esa diferencia y separar los tableros de auditor en su propio menú. Al preparar el caso, auditoría
fiscal encontró que la caja en negativo salía como una deuda con un banco (AF-19).

**Qué se hizo:** migración 0096 (la caja y la 576 siempre en el activo; `erp.fs_compensated`,
`erp.fs_compensated_ratios` y `erp.reverse_cards`; el grupo de cada tablero y el tablero «Saldos al revés»); en el
Balance, «Comparar con» el compensado; en la barra superior, «Auditorías». ADR 0064; ADR 0008 y 0062 con la fuente del
descubierto.

**Pruebas:** la fase 84 nueva y las fases 78 y 82 al día; 358 tests.

**Lo que se aprende**
- **Cuadrar no es estar bien:** compensar resta lo mismo del activo y del pasivo, así que el fondo de maniobra no
  cambia y el error no se ve con él. Se ve en los ratios, porque el pasivo corriente encoge.
- **Un descubierto y una caja en negativo no son lo mismo:** el primero es una deuda real con el banco; el segundo, un
  error de registro. Meterlos en la misma partida inflaba la deuda bancaria y la tesorería a la vez.
- **Un caso preparado para enseñar también revisa el programa:** la empresa del vídeo destapó el fallo de la caja antes
  de grabar.

## 2026-11-17 · v0.60.8 · Lo que estaba listo, de una vez

**De dónde viene:** lo pendiente del buzón que ya no necesitaba más estudio: dos fichas aprobadas de auditoría fiscal
(AF-16 y AF-17), su respuesta al plazo de pago (AF-21 a AF-23), los textos de redacción y tres mejoras de seguridad.
Diosvely decidió hacerlo en una sola versión para gastar menos en revisiones.

**Qué se hizo:** migración 0097 (cierre de los grupos 8 y 9, ECPN, ayuda de los ratios, nota del banco acreedor y tope de
devoluciones de IA); el Tutor; la integración continua; el diagnóstico; los textos de la web, el README y nueve ADR.

**Pruebas:** fases 60, 18, 80, 1 y 2 al día; la del diagnóstico con dos casos nuevos; 360 tests.

**Lo que se aprende**
- **Cada ajuste vuelve a su casa al cerrar:** la plusvalía de unas acciones (133), una cobertura (1340) o una diferencia
  de conversión (135) no son subvenciones. Si el cierre las mezcla, el Balance del año siguiente cuenta otra historia.
- **Una norma cambia:** los 60 días de la Ley 15/2010 fueron verdad entre 2010 y 2013. Por eso se cita siempre la versión
  vigente.
- **Un ERP que no adivina:** una cuenta 8 o 9 sin regla no se cierra contra una cuenta cualquiera; se avisa y se decide a
  mano.

## 2026-11-18 · v0.60.9 · Cierre de la etapa de correcciones

**De dónde viene:** lo que auditoría fiscal revisó de una vez para cerrar la etapa (el primer período impositivo, la
amortización por días, la prorrata, el IGIC de los bienes de inversión, el glosario y la NIC 34) y los textos de
redacción del paso 9 y 10 de su revisión.

**Qué se hizo:** migración 0098 (la cifra de negocios elevada al año); la pantalla del Impuesto sobre Sociedades y la
portada; el glosario, el README y once ADR.

**Pruebas:** fase 52 al día; 360 tests.

**Lo que se aprende**
- **Comparar años distintos exige igualarlos:** seis meses de ventas no se miden contra el límite de un año entero; se
  elevan al año (art. 101.2 LIS).
- **Citar bien es parte de la norma:** el art. 27 LIS dice cuánto dura el período, no cuándo empieza el primero; lo que
  no está en la fuente se marca y se valida.
- **Con esta versión termina la etapa de correcciones.** Lo siguiente es ordenar el trabajo por procesos.

## 2026-11-18 · v0.60.10 · Lo que dijeron otros mapeos
- **Por qué:** para el vídeo de Power BI, Diosvely quería un mapeo de cuentas en Excel con el criterio del Mini ERP, y
  antes lo comparamos cuenta por cuenta con dos mapeos de referencia de profesionales. Los dos ponen cada cuenta en una
  sola partida (compensan); el del ERP la pone según su saldo. Pero uno de ellos tenía la «Deuda con características
  especiales» y eso destapó lo que faltaba.
- **Qué se hizo:** las partidas específicas de la norma 6.ª (diferencia de conversión y deuda con características
  especiales), la 1341 a coberturas, las cuentas con apuntes protegidas (SEG-28), el diagnóstico de roles que saltan el
  RLS (SEG-26), `orden_informe` y la guía de Power BI corregida (M-03 y M-04), y la ADR 0051 sin comparaciones (AF-34).
- **Lo aprendido:** la primera idea (copiar la estructura del modelo 200 de la AEAT) era excesiva. El PGC consolidado
  tiene los epígrafes de siempre y la norma 6.ª dice cuándo crear los demás. Se comprobó en la fuente antes de construir.

## 2026-11-27 · v0.60.11 · Una revisión ampliada
- **Por qué:** Diosvely pidió a los dos procesos de Control una revisión más larga de lo normal para traer mejoras de
  norma. Control · norma resolvió con fuente oficial tres puntos que esperaban validación y encontró dos textos;
  Control · seguridad cerró dos dudas (las dependencias están limpias) y dejó dos arreglos pequeños.
- **Qué se hizo:** la sociedad nueva eleva al año su cifra de negocios (AF-33), el período incoherente no rompe la
  sugerencia (SEG-32), el tercero siempre de su empresa (SEG-27), VAT0, la NIC 34 y los tipos del IS de 2026 (AF-38,
  AF-32 y AF-40), los ADR 0055 a 0060 sin comparaciones (AF-37) y el modo oscuro en los controles del navegador
  (P-05, de una revisión de buenas prácticas web).
- **Lo aprendido:** una duda de norma que se aparca no se resuelve sola; una revisión con tiempo y la fuente oficial
  delante cierra varias de golpe.

## 2026-12-02 · v0.61.0 · Tableros que cuentan una historia
- **Por qué:** Diosvely diseñó en Power BI un tablero de La Brújula con preguntas por título, una frase resumen, la
  fórmula de los ratios a la vista y alarmas enlazadas. El Mini ERP ya calculaba todas esas cifras; le faltaba la forma
  de contarlas. Es la primera versión de la fase 2.
- **Qué se hizo:** el «Resumen de dirección» por preguntas (frase resumen, cascada, «¿Me puedo fiar?» y ratios sobre su
  zona) y los Ratios en tarjetas. Ninguna pantalla nueva y ninguna cifra distinta.
- **Lo aprendido:** el ERP puede contar mejor que el tablero porque ve las cuentas, no solo las partidas. En La Brújula
  la frase separa las compras de la variación de existencias, y el diagnóstico cambia: el margen no baja por comprar
  más caro, sino por una regularización de existencias imposible.

## 2026-12-02 · v0.61.1 · La PyG y el Balance que se explican
- **Por qué:** segunda parte de la experiencia visual: las páginas de la PyG y del Balance del tablero de Power BI de
  Diosvely, y las dos decisiones que quedaron de la v0.61.0 (el descubierto junto al efectivo y el color por efecto).
- **Qué se hizo:** en la PyG, % sobre ventas, color por efecto, desviaciones grandes, la cascada del cambio y los
  márgenes; en el Balance, el peso de las masas, el fondo de maniobra, el endeudamiento y ✕ en los saldos imposibles.
  Solo web: ninguna migración.
- **Lo aprendido:** una decisión antigua (la variación sin color) seguía teniendo razón para el Balance, pero no para la
  PyG, donde el efecto en el resultado es objetivo. Se cambia solo donde el argumento lo pide.

## 2026-12-02 · v0.61.2 · Auditoría a la vista y el cuadre con Power BI
- **Por qué:** tercera parte de la experiencia visual: las páginas «Alertas» y «Cuadre» del tablero de Power BI de
  Diosvely, y cuatro fichas de Control que estaban listas.
- **Qué se hizo:** «Saldos al revés» en tabla, las reglas de cada informe a la vista, dos vistas de control en `bi` para
  cuadrar a cualquier fin de mes, la liquidación que compara cada lado con el libro registro y tres textos corregidos
  (uno de ellos, del propio constructor en la v0.61.0).
- **Lo aprendido:** las reglas ya estaban en el código; escribirlas al pie del informe las convierte en algo que se puede
  revisar. Y un cuadre por neto puede esconder dos errores: hay que mirar cada lado.


## 2026-12-03 · v0.62.0 · Tesorería I
- **Por qué:** la tesorería era solo un grupo de cuentas. Faltaba saber de qué banco es cada 572 y cuánto descubierto
  tiene, mover dinero entre cuentas propias sin un asiento a mano, facturar los anticipos (H-007) y no perder el rastro
  de un pago anulado (H-011).
- **Qué se hizo:** la pantalla Tesorería (fichas y traspasos), la casilla «Es un anticipo» y «Descontar anticipo» en
  las facturas, el historial de los pagos anulados y una comprobación del auditor nueva. Migración 0103.
- **Lo aprendido:** el diseño pedía solo avisar de una caja en negativo en el modo guiado, pero el ERP ya la bloqueaba en
  todos los modos desde la v0.13. Antes de construir una regla, conviene buscar si ya existe: aquí la decisión correcta
  era mantener la más estricta.

## 2026-12-03 · v0.62.1 · Tesorería II: la previsión a 13 semanas
- **Por qué:** con las fichas de la v0.62.0 el ERP sabe cuánto hay; faltaba saber si llega las próximas semanas. Y
  Diosvely revisó G1: en modo guiado, la caja en negativo avisa, no bloquea.
- **Qué se hizo:** la pestaña «Previsión» (13 semanas, tabla, gráfico, alarma, vencido aparte, partidas manuales y
  Excel), `erp.cash_forecast` y el retraso real de cada cliente; la regla de la caja solo bloquea en modo estricto.
  Migración 0104.
- **Lo aprendido:** casi todo lo que necesita una previsión ya estaba en el ERP (vencimientos, cuadros de préstamos,
  nóminas, saldos de impuestos). Lo difícil no es el cálculo, sino decidir qué no se suma: lo vencido sin cobrar y el
  IVA a devolver.

## 2026-12-04 · v0.62.2 · Tesorería III: la conciliación bancaria
- **Por qué:** conciliar el banco es una tarea de cierre de mes que el Mini ERP no tenía. Con ella termina Tesorería.
- **Qué se hizo:** la pestaña «Conciliación» con extractos de práctica (generados con semilla o escritos a mano),
  emparejamiento automático y a mano, comisiones e intereses registrados desde la conciliación, el estado de
  conciliación, el cierre y la reapertura, y un aviso del auditor. También los anticipos de inmovilizado (AF-51), cuatro
  textos de Control (AF-47 a AF-50) y SEG-34. Migración 0105.
- **Lo aprendido:** el extracto de práctica tiene que esconder los errores como en la vida real. El de transcripción
  solo es creíble si el banco tiene el importe bueno y la contabilidad el malo; y entonces la corrección es anular el
  pago y hacerlo bien, y emparejar el pago anulado con su contraasiento.

## 2026-12-04 · v0.63.0 · Una interfaz por áreas
- **Por qué:** el menú lateral en acordeón crecía hacia abajo con cada módulo y quitaba ancho a las tablas. Con lo que
  falta del temario iba a ser inmanejable.
- **Qué se hizo:** las áreas en pestañas arriba y una cinta con las pantallas del área abierta en grupos con nombre
  (opción B del boceto, elegida por Diosvely). Balance y PyG en Informes con acceso directo desde Cierre; tableros,
  auditorías y las pestañas de Tesorería, en la cinta. Solo web.
- **Lo aprendido:** antes de cambiar la interfaz, un boceto con dos opciones lado a lado decide mejor que una
  descripción. Y una regla de tamaño con su prueba (4 grupos, 5 botones) evita que el menú se vuelva a desbordar.

## 2026-12-04 · v0.64.0 · Cartera de efectos I: letras y pagarés
- **Por qué:** primer paso de la ruta del temario de Administración de Empresas (temas 46 y 51). Un cliente puede pagar
  con una letra o un pagaré, y el ERP no sabía guardarlos, mandarlos al banco ni tratar un impagado.
- **Qué se hizo:** un efecto nace de facturas pendientes (la aceptación es un cobro sin dinero: 4310 D / 430 H), se
  remesa al banco (4312), se cobra con la comisión (626) o sale impagado (4315), y cada paso se deshace con su
  contraasiento. También los efectos a pagar (401). Remesas solo de práctica.
- **Lo aprendido:** reutilizar el cobro para la aceptación hace que la factura, el retraso del cliente y la previsión
  cuadren sin tocar sus pantallas. Y en una misma transacción `now()` no cambia: el orden de los pasos necesita su propia
  secuencia.

## 2026-12-04 · v0.64.1 · Cartera de efectos II: descuento y factoring
- **Por qué:** cierra los temas 46 y 51: las dos formas de cobrar antes del vencimiento, y quién asume el riesgo.
- **Qué se hizo:** remesas al descuento con la liquidación del banco (4311, 5208, 6653, 626); al vencer, atendido o
  impagado. Factoring sin recurso (baja del crédito) y con recurso (432 y 5209). El riesgo vivo en la Cartera y en la
  Previsión, y un aviso del auditor para los efectos vencidos sin su paso. De paso, SEG-35, AF-56 y AF-58.
- **Lo aprendido:** la diferencia entre «sin recurso» y «con recurso» se ve entera en el Balance: o desaparece el
  crédito, o se quedan el crédito y una deuda. Y una prueba de ética puede confundir el código de una regla interna con un nombre
  comercial: las notas de pendiente se escriben con palabras.

## 2026-12-05 · v0.64.2 · El Balance de apertura
- **Por qué:** Diosvely quería ver la foto con la que empieza el año, no el Balance a 1 de enero (que ya suma lo de ese
  día).
- **Qué se hizo:** una opción más en «Comparar con» del Balance: hoy, apertura, cierre del año anterior y la variación
  del año, con un aviso si la apertura no cuadra. El primer año, un asiento se puede marcar como de apertura.
- **Lo aprendido:** la apertura se calcula con el mismo motor del Balance, filtrado por un ajuste de la sesión que se
  apaga al terminar: un solo cálculo, sin dos versiones que puedan descuadrar.

## 2026-12-05 · v0.65.0 · Análisis horizontal, ciclo del dinero y NOF
- **Por qué:** tema 4 de la ruta del temario (temas 13 y 14) y una petición de Diosvely: el Balance de un mes, frente al
  mismo mes del año anterior.
- **Qué se hizo:** una pantalla de análisis horizontal y vertical de hasta 5 ejercicios; en Ratios, el periodo medio de
  maduración en una línea de tiempo y las NOF frente al fondo de maniobra; el Balance, por defecto, frente a la misma
  fecha del año anterior.
- **Lo aprendido:** con apertura, los saldos medios salen solos ((apertura + hoy) / 2): el Balance de apertura de la
  v0.64.2 era la pieza que faltaba. Y FM − NOF es, en el fondo, la tesorería menos la deuda financiera a corto.

## 2026-12-05 · v0.65.1 · La memoria de las cuentas anuales
- **Por qué:** cierra el tema 4 de la ruta del temario: las cuentas anuales son cuatro documentos y faltaba la memoria.
- **Qué se hizo:** una pantalla con las 14 notas del modelo PYMES: el ERP rellena las cifras (inmovilizado, fondos
  propios, pasivos, situación fiscal, plantilla media, periodo medio de pago a proveedores…) y el alumno escribe el
  resto; se imprime en PDF.
- **Lo aprendido:** con la apertura de la v0.64.2, los movimientos de cada masa (inicial, entradas, salidas, final) salen
  de una sola consulta por prefijos de cuenta.

## 2026-12-06 · v0.66.0 · Portada nueva: el acceso arriba
- **Por qué:** la portada tenía que impactar más en los vídeos y el acceso quedaba abajo; Diosvely pidió el acceso arriba,
  como en las aplicaciones, y que tras registrarse se pase a crear empresa.
- **Qué se hizo:** se partió de un boceto externo y se quitó todo lo que era de producto comercial (precios, «prueba
  gratis», cifras de usuarios, testimonios, una puntuación de salud financiera sin base normativa). Se mantuvo el título y el
  lema elegidos. Los 4 gráficos son de muestra, en SVG, con «datos ficticios» en cada tarjeta.
- **Lo aprendido:** un fondo a todo el ancho dentro de un `main` estrecho se hace con un `::before` de `100vw` y
  `overflow-x: clip` en el `body`, sin tocar la maqueta del resto de pantallas.

## 2026-12-07 · v0.66.1 · Portada clara y gráficos más serios
- **Por qué:** la v0.66.0 todavía se notaba «hecha por IA»: fondo oscuro con brillos, título con degradado y gráficos
  pequeños sin unidades. Una especificación externa del boceto recordaba que el boceto era luminoso.
- **Qué se hizo:** portada clara, vista de la app con código, gráficos en 2 × 2 con euros, EBITDA y real frente a
  previsto, globos con el dato también con el teclado, menú en el móvil y metadatos. De la especificación se descartó
  añadir una librería de gráficos (ECharts) y todo el texto comercial.
- **Lo aprendido:** un SVG con viewBox se encoge entero en el móvil, letra incluida; los importes que importan tienen que
  estar también fuera del dibujo (leyenda, saldo de hoy), no solo dentro.

## 2026-12-08 · v0.67.0 · Portada «Cuaderno contable» y acceso en diálogo
- **Por qué:** a Diosvely la portada de la v0.66.1 le seguía pareciendo cargada; la primera pantalla tenía que decir una
  sola cosa.
- **Qué se hizo:** se partió de la v0.66.1 (la v0.66.2 se deshizo con un revert). Arriba, título, frase y dos botones; el
  acceso pasó a un cuadro de diálogo, lo que cambia la decisión de la v0.66.0 (ADR 0078). Se probó un estilo de libro
  de contabilidad (asiento dibujado, serif, rayas) y una versión ligera con los gráficos en pestañas.
- **Lo aprendido:** el CAPTCHA se pinta donde se va a usar: en la portada con el diálogo cerrado y dentro del diálogo
  cuando se abre.

## 2026-12-08 · v0.68.0 · La portada del boceto
- **Por qué:** Diosvely trajo un boceto propio y pidió montarlo tal cual para ajustarlo después.
- **Qué se hizo:** hero con panel inclinado hecho con código, franja de funciones, 4 gráficos SVG, banda azul y pie.
  Los textos se revisaron con él: sin cifras de usuarios ni «gratis», y la frase habla de practicar con empresas
  ficticias.
- **Lo aprendido:** si las cifras de muestra salen de los mismos datos (los meses), cuadran solas y se pueden probar.

## 2026-12-08 · v0.68.1 · Menú y pie más limpios
- **Por qué:** «Documentación» y «Vídeos» solo llevaban fuera de la web.
- **Qué se hizo:** menú con Inicio, Características y Beneficios; pie con los iconos oficiales en SVG y sin la fila de
  enlaces de texto.
- **Lo aprendido:** los iconos de marca se dibujan a mano en SVG; no hace falta una librería de iconos más.

## 2026-12-09 · Trabajo por Pull Request (CLAUDE.md)
- **Por qué:** los scripts que reescribían archivos enteros permitían volver a aplicar una versión ya deshecha.
- **Qué se hizo:** cada cambio llega como una PR con vista previa y CI; las reglas del proyecto, en `CLAUDE.md` (ADR 0079).
- **Lo aprendido:** con PRs, la revisión se hace mirando la web de prueba, no pegando comandos.

## 2026-12-09 · v0.69.0 · Inicio con acciones en tarjetas
- **Por qué:** tras entrar, la pantalla enseñaba a la vez todos los formularios (alta, sintética, casos, importar…) y
  abrumaba. Diosvely pidió botones como «Crear tu empresa» que abran su formulario al pulsarlos, con el estilo de la portada.
- **Qué se hizo:** las acciones pasan a tarjetas y cada formulario se abre en un panel. Las empresas, como fichas.
- **Lo aprendido:** un `<dialog>` con `showModal()` va a la capa superior del navegador y tapa cualquier aviso, aunque
  tenga más `z-index`. Por eso el panel es un `div` con `role="dialog"` por debajo de los avisos de `useNotice`.

## 2026-12-09 · v0.69.1 · README corto y documentación al día
- **Por qué:** el README tenía unos 55.000 caracteres y nadie lo leía entero; además, la bitácora, los ADR, el README y la
  versión de la web se habían quedado atrás desde la v0.66.
- **Qué se hizo:** un README corto para quien examina el proyecto (qué es, qué demuestra, 6 capturas, arquitectura y cómo
  probarlo). El detalle pasó a `docs/` (funciones, instalación, calidad, estructura, hoja de ruta y galería de capturas).
  Bitácora y ADR 0078 a 0080 al día, versión 0.69.1 y una prueba que la compara con el CHANGELOG. El título de la
  portada deja de decir «más completo» (lenguaje de captación): ahora es «Tu laboratorio contable claro y visual».
- **Lo aprendido:** lo que no comprueba una prueba se desfasa; la versión de la web seguía en la 0.60.9.

## 2026-12-09 · v0.70.0 · Barra lateral plegable
- **Por qué:** con las pestañas de la v0.63 había dos filas de menú, las 9 áreas no cabían y en el móvil la cinta
  llenaba la pantalla. Diosvely dudaba entre volver a la izquierda o seguir arriba.
- **Qué se hizo:** antes de tocar nada, capturas del acordeón antiguo y de las pestañas, y dos maquetas. Eligió la
  barra lateral plegable con una sola área abierta, «Ir a…» (Ctrl K), «+ Nuevo» y, en el móvil, barra abajo y cajón.
- **Lo aprendido:** el historial dice por qué se cambió algo, no siempre qué fallaba. El acordeón no fallaba por estar
  a la izquierda sino por tener 10 pantallas mezcladas; ordenado por áreas, el lateral vuelve a funcionar.

## 2026-12-09 · v0.71.0 · Pantallas del PC sin huecos
- **Por qué:** en el portátil el Inicio no ocupaba la pantalla, Ratios tenía un hueco blanco enorme y Cobros y pagos
  dejaba un formulario corto junto a una lista larga. Diosvely pidió repasar todas las pantallas en el PC.
- **Qué se hizo:** capturas de las 40 pantallas a 1366 y 1920 px con el caso Taller Atlántico y dos maquetas (todo
  apilado / panel fijo). Salieron 4 causas, no 40 fallos: el Inicio heredaba los estilos de «Mis empresas», la regla de
  parejas no miraba alturas, el tope de 1.600 px y las tablas cortas estiradas. Eligió mezclar: panel fijo para
  formulario + lista y ancho completo para Ratios e informes.
- **Lo aprendido:** una clase con nombre genérico («inicio») en dos pantallas distintas se pisa sin avisar. Y para
  decidir la colocación hay que medir a todo el ancho: si se mide con la colocación ya puesta, el resultado cambia de
  una vez a otra.

## 2026-12-09 · v0.72.0 · Costes I: el coste de un frasco, fase a fase
- **Por qué:** el Mini ERP tenía la financiera entera pero no la pregunta de una fábrica: cuánto cuesta un producto en
  cada fase. Diosvely trabajó 15 años con costes por procesos y quería enseñarlo en un vídeo con datos que cuadran.
- **Qué se hizo:** un caso ficticio (Salsas Laurisilva, tres mojos) diseñado a mano antes de programar, con todas las
  cifras cuadradas; la migración 0111 con la analítica en tablas propias, el cuadre con el grupo 6 y el asiento 350 / 712;
  la fase 95 comprueba cada cifra del diseño; y tres pantallas, con el escandallo que crece de centro en centro.
- **Lo aprendido:** el diseño decía que la 712 ya estaba controlada y no lo estaba (solo 30-39): conviene comprobar en
  el código cada «ya existe» del diseño. Y la amortización del caso tenía que salir del módulo de inmovilizado, porque
  la 281 es controlada: un caso de práctica respeta las mismas reglas que quien estudia.

## 2026-12-11 · v0.73.0 · Costes II: producción en curso, merma anormal y precio medio
- **Por qué:** la capa 1 enseñaba un mes perfecto. Una fábrica real deja producto a medio hacer, a veces pierde más de
  lo normal y empieza el mes con cajas del anterior. El caso sigue con febrero para el vídeo de unidades equivalentes.
- **Qué se hizo:** el diseño trajo todas las cifras cuadradas a mano y la migración 0112 las reproduce al céntimo sin
  ajustar ninguna: merma normal por centro, merma anormal a la PyG (lectura A), producción en curso por unidades
  equivalentes, precio medio con existencia inicial y el asiento 330 / 710. La fase 96 comprueba cada cifra.
- **Lo aprendido:** el orden de los meses ya lo comprobaba la 0111; el diseño lo pedía como nuevo. Y el modo
  «completo» de un caso con dos meses rompe las pruebas que dan por hecho un solo mes: hay que buscar el mes por su
  número, no por la empresa.

## 2026-12-12 · v0.74.0 · Costes III: ficha de costo, desviaciones y subactividad
- **Por qué:** las capas 1 y 2 dicen cuánto costó una caja; faltaba cuánto debería haber costado y por qué no coincide,
  y qué hacer con los costes fijos cuando la fábrica trabaja menos. Además, Diosvely pidió ver siempre la versión de la
  app en pantalla.
- **Qué se hizo:** la versión, en la cabecera de todas las pantallas. La migración 0113 con la ficha anual, la
  capacidad normal, el fijo / variable, la subactividad (norma 4.ª.2.b) y las desviaciones; marzo en el caso; la fase
  97 comprueba cada cifra del diseño, y todas salen exactas sin ajustar ninguna. Una pantalla nueva y una pestaña.
- **Lo aprendido:** con producción en curso inicial, la media de la capa 2 repartía la conversión entre 2.400 kg y la
  tasa del CC 02 salía en 1,49 €; el diseño mide el trabajo del mes (2.350 kg) y da 1,52 € exactos. La misma medida
  sirve de actividad para la subactividad y de base de reparto. Y marzo solo se puede calcular bien con febrero
  cerrado, porque de él sale lo que estaba a medio hacer.

## 2026-12-13 · v0.75.0 · Costes IV: margen de contribución y punto muerto
- **Por qué:** con el coste real y el estándar ya se sabe cuánto cuesta una caja; faltaba qué producto conviene vender
  y cuántas cajas hacen falta para no perder. Y la visión de Diosvely: pronosticar el cierre, que necesita saber qué
  gastos son fijos y cuáles variables en toda la PyG.
- **Qué se hizo:** la migración 0114 con la clasificación fijo / variable por cuenta, `erp.cost_margin` (margen, fijos,
  punto muerto, seguridad, cuenta de gestión y conciliación) y la corrección de AF-75. La fase 98 comprueba cada cifra
  del diseño y todas salen exactas sin ajustar ninguna, también las del simulador (§3.4) en Vitest. Una pantalla nueva
  con un gráfico SVG a mano y la tabla editable en «Centros y productos».
- **Lo aprendido:** para que la cuenta de gestión cuadre con la contable en cualquier mes, las desviaciones que se
  restan son solo las de los costes variables; la de conversión de la capa 3 mezcla los fijos, que aquí ya van enteros.
  En marzo dan lo mismo (215 €) porque los fijos reales coinciden con los del estándar. Y los 495 € de la producción en
  curso salen solos: lo producido a estándar menos el trabajo del mes a estándar.


## 2026-12-13 · v0.76.0 · Costes V: presupuesto anual y presupuesto frente a real
- **Por qué:** faltaba comparar el mes con lo planeado y explicar cada euro de la diferencia. Y el presupuesto es la
  base del pronóstico del cierre que quiere Diosvely: por eso se guarda por mes, producto y cuenta.
- **Qué se hizo:** la migración 0115 con el presupuesto (borrador / aprobado), su PyG y el frente a real repartido en
  precio, volumen, mezcla, costes y fijos, con el acumulado de los meses cerrados; el presupuesto 2026 en el caso; dos
  pantallas (la rejilla de 12 meses y la cascada en SVG) y los puntos de Control AF-77 a AF-79. La fase 99 comprueba
  cada cifra del diseño y todas salen exactas sin ajustar ninguna.
- **Lo aprendido:** el reparto cuadra por construcción si la mezcla se calcula como «lo que falta del margen» y se
  comprueba aparte; el céntimo solo aparece con pesos que no dan decimales exactos (R 395 · V 295 · P 146 en marzo deja
  0,01 €, y la fase 99 lo prueba). Y los costes variables de venta, que el presupuesto no tiene, tienen que ir a
  «costes» para que la suma siga cuadrando el día que existan.

## 2026-12-13 · v0.77.0 · Nómina I: convenio, cotización completa, horas por centro y zoom
- **Por qué:** la nómina de la 0049 enseñaba el asiento, pero no cómo se calcula una nómina. Diosvely quiere bajar de
  los gastos de personal de la PyG al trabajador, el concepto y las horas, y tener el convenio y los tipos por año para
  calcular un mes antes de que llegue. Y que se vea de forma sencilla y gráfica.
- **Qué se hizo:** la migración 0116 amplía la nómina (convenio por año, bases de comunes y profesionales, cuotas una a
  una, horas por centro, un concepto por línea y `erp.personnel_drilldown`); abril de 2026 en el caso con seis
  nóminas; cuatro pantallas (convenio, horas, el recibo explicado con la barra del coste al neto y el zoom con migas
  de pan); los textos de Control AF-80, AF-81 y AF-83. La fase 100 comprueba cada cifra del diseño y todas salen
  exactas sin ajustar ninguna.
- **Lo aprendido:** si cada cuota se redondea por separado, la suma de la Seguridad Social puede diferir un céntimo de
  «base × tipo total»; por eso se guarda cada línea y el total es su suma. El reparto por horas necesita que el último
  centro de cada persona absorba el redondeo para que la suma por centro sea siempre la 640 + 642. Y un empleado sin
  convenio sigue calculándose igual que antes: así las nóminas antiguas no cambian.

## 2026-12-13 · v0.78.0 · Nómina II: el IRPF con el procedimiento de Hacienda y el recibo explicado
- **Por qué:** el tipo de IRPF se escribía a mano. Es la parte de la nómina que menos se entiende: por qué cada
  trabajador tiene un tipo distinto y por qué cambia a mitad de año. Además, Gestión empresarial se alargaba y Diosvely
  pidió sacar el personal a un área propia del menú.
- **Qué se hizo:** la migración 0117 con los parámetros de 2026, el modelo 145, los acumulados de partida, los atributos
  de cada concepto y `erp.irpf_calc` con cada paso y la regularización; el caso con AT/EP 1,95 / 1,50 y abril
  recalculado; la pantalla «IRPF del trabajador», el recibo con la estructura oficial, «Explicar» e impresión A4; el
  área «Personal». La fase 101 comprueba cada cifra del diseño y todas salen exactas sin ajustar ninguna.
- **Lo aprendido:** el límite del 43 % no es solo para sueldos muy bajos: en el caso manda en cuatro de los seis
  trabajadores. El tipo se trunca, no se redondea, y esa diferencia de un céntimo de punto es la que explica que Jorge se
  quede en 9,11 aunque la fórmula de regularización dé 9,12: si la cuota del año no cambia, el tipo no se toca.

## 2026-12-13 · v0.79.0 · Nómina III: liquidación, finiquito e indemnización
- **Por qué:** un empleado solo podía cobrar nóminas de mes. Cuando alguien se va hay que liquidar lo que se le debe y,
  según la causa, indemnizarle. Es lo que más se pregunta: qué es el finiquito, qué la indemnización y cuánto toca.
- **Qué se hizo:** la migración 0118 con las bajas, el cálculo paso a paso, el asiento con la 641 y el comparador de
  causas; la liquidación de Luis en mayo en el caso; la pantalla «Baja y finiquito», el recibo de saldo y finiquito
  (normal y explicado) y el zoom de la 641; AF-89 y AF-90 de Control. La fase 102 comprueba cada cifra del diseño y
  todas salen exactas sin ajustar ninguna.
- **Lo aprendido:** guardar el finiquito como una nómina más (de tipo «finiquito») hace que el pago, el modelo 111 y el
  control de la 465 lo vean sin tocarlos. El salario regulador depende de qué conceptos son salariales: el transporte
  tiene que ser extrasalarial para que salga 18.200 €. Y el tope de 12 mensualidades se calcula sobre el salario
  anual, no multiplicando una mensualidad ya redondeada (daba 4 céntimos más).

## 2026-12-14 · v0.79.1 · Los importes de los tramos estrechos de la barra del coste
- **Por qué:** en el recibo de Lucía, el IRPF (6 %) y la Seguridad Social del trabajador (5 %) no enseñaban su cifra:
  solo se escribía dentro de los tramos de más del 9 %.
- **Qué se hizo:** los tramos anchos llevan el importe dentro; los estrechos, debajo, con una rayita hasta su centro,
  y si van dos seguidos, uno hacia cada lado. La regla está en `flowLabels` (nomina.js), con su prueba.
- **Lo aprendido:** un umbral en % no basta en el móvil: 9 % de una barra de 340 px son 30 px, menos que «574,41».

## 2027-01-02 · v1.21.12 · Anticipos en divisa y préstamos a la fecha del cierre
- **Por qué:** la auditoría externa 09. Una compra en dólares con anticipo salía 269,16 € más barata de lo que costó, y pagar un préstamo en enero borraba los intereses de diciembre.
- **Qué se hizo:** la migración 0167, la fase 149, la valoración por tramos, las devoluciones en divisa y la foto de los préstamos a una fecha.
- **Lo aprendido:** «hecho» y «no aplica» se calculaban mirando el préstamo de hoy, no el del 31 de diciembre. Una comprobación de cierre tiene que preguntar por su fecha. Y una decisión antigua, pagar el anticipo al tipo de su factura, era cómoda pero no coincidía con el extracto del banco.

## 2027-01-02 · v1.21.11 · Abonos de proveedor en el almacén
- **Por qué:** la auditoría externa 08. Un abono en la 608 dejaba el almacén con el valor de antes, y el cierre decía que cuadraba.
- **Qué se hizo:** la migración 0166, la fase 148, las devoluciones y rebajas en el kárdex, el cuadre por cuenta, el deterioro de materias primas y el material en la factura recibida.
- **Lo aprendido:** un total que cuadra puede esconder dos errores que se compensan. Y al abrir la pantalla apareció algo que ninguna prueba decía: el formulario de facturas no tenía dónde poner el material. El kárdex llevaba desde la v0.81.0 funcionando solo con los casos.

## 2027-01-02 · v1.21.10 · Cada bien con su factura, y leasing con impuesto no deducible
- **Por qué:** la auditoría externa 07. La deuda de un leasing acababa al revés, un abono temprano se restaba dos veces y una factura con varios bienes no sabía de cuál hablaba.
- **Qué se hizo:** la migración 0165, la fase 147, la línea de factura en cada ficha, la pregunta en las rectificativas y las facturas a cero por un anticipo entero.
- **Lo aprendido:** una comprobación que compara un módulo con sus propios asientos siempre da «correcto». La de financiación decía que sí con 84 € de error por cuota. Y dos reglas que salen bien por separado, el tope del deterioro y el cambio de vida útil, pueden fallar juntas.

## 2027-01-02 · v1.21.9 · Retenciones en su trimestre y 347 por persona
- **Por qué:** la auditoría externa 06. El 111 salía por la fecha de la factura, y Lopi daba por vencida una deuda que aún no había nacido.
- **Qué se hizo:** la migración 0164, la fase 146, una sola función que dice cuándo nace cada retención, el resumen anual para el 190 y el 180, y el 347 por NIF.
- **Lo aprendido:** una cifra calculada a mano también puede estar mal si parte del mismo supuesto que el programa. Los 90 € del Taller en el cuarto trimestre llevaban meses dando «correcto». Y estar en la cuenta 4751 no es lo mismo que deberse hoy a Hacienda.

## 2027-01-02 · v1.21.8 · Operaciones con Europa y modelo 349
- **Por qué:** las auditorías externas 04C y 19A. El 349 no sabía partir el trimestre y la segunda rectificación no restaba la primera.
- **Qué se hizo:** la migración 0163, la fase 145, los periodos del 349, la fecha y los anticipos de bienes, el bloqueo sin NIF-IVA y el desglose de la partida VII.
- **Lo aprendido:** una regla general puede romper un caso que tiene la suya: la v1.21.3 llevó todas las ventas a la fecha de la operación, y las entregas a otro país de la UE tienen otra. Y una prueba antigua (la fase 47) daba por bueno el error, porque se escribió mirando el programa y no la norma.

## 2027-01-02 · v1.21.7 · Prorrata: coste, cierre y modelos
- **Por qué:** la auditoría externa 04B. El coste de una compra cambiaba según el orden de sus líneas, y el año se podía cerrar sin regularizar la prorrata.
- **Qué se hizo:** la migración 0162, la fase 144, un solo reparto para la contabilidad, el almacén y los activos, y el bloqueo del 4T.
- **Lo aprendido:** una factura que cuadra puede tener el coste mal. El fallo no se veía porque el almacén y la contabilidad calculaban lo mismo por dos caminos. No todo lo que dice la auditoría pesa igual: la base de los modelos estaba mal, pero no cambiaba lo que se paga.

## 2027-01-02 · v1.21.6 · Cierre de IVA e IGIC
- **Por qué:** la auditoría externa 04A vio que la devolución de fin de año pedía solo lo del último trimestre y dejaba
  usar otra vez el saldo anterior.
- **Qué se hizo:** la migración 0161, la fase 143, la causa y la recepción de las rectificativas recibidas, y las casillas
  de los modelos 390, 420 y 425.
- **Lo aprendido:** la contabilidad cuadraba (315 en la 4700) y aun así lo pedido estaba mal. El error solo se veía en el
  trimestre siguiente, así que la prueba tiene que llegar hasta allí.

## 2027-01-01 · v1.21.5 · Anticipos gastados, pagos a la vez y dinero devuelto
- **Por qué:** la auditoría externa 03B siguió una compra hasta el pago. El ciclo cuadraba, pero tres de sus dudas eran fallos
  reales al reproducirlas.
- **Qué se hizo:** la migración 0160, la fase 142, la devolución de dinero en Cobros y pagos y dos avisos en la factura.
- **Lo aprendido:** un límite puede impedir una corrección obligatoria. Antes de cerrar un camino hay que comprobar que queda
  otro: por eso la rectificativa de la factura final puede devolver su anticipo. Y una regla que vale para siete formas de pagar
  va en la tabla.
- **Pendiente:** preguntar la causa de una rectificativa recibida para elegir el periodo del impuesto.

## 2027-01-01 · v1.21.4 · Anticipos, numeración y ventas sin facturar
- **Por qué:** la tercera auditoría externa siguió una venta de la prestación al cobro. Los asientos salían bien, pero sus
  cuatro dudas eran fallos reales al reproducirlas.
- **Qué se hizo:** la migración 0159, la fase 141 con el ciclo completo en IGIC y en IVA, y los avisos en la factura y en la
  liquidación.
- **Lo aprendido:** comprobar cada línea no es comprobar la factura, y comprobar antes de bloquear no sirve si hay dos
  sesiones. Rellenar con ceros también recorta.
- **Pendiente:** compras, pagos y rectificativas, que es el siguiente bloque de la auditoría.

## 2027-01-01 · v1.21.3 · La fecha de la operación en las facturas
- **Por qué:** al contrastar la segunda auditoría salió que el ERP llevaba el impuesto al trimestre de la factura, y la ley
  lo lleva al de la entrega o el cobro del anticipo.
- **Qué se hizo:** la migración 0158 con la fecha de la operación, los avisos, la fase 140 y el campo en la factura emitida.
- **Lo aprendido:** todo lo fiscal ya miraba la fecha contable. Bastaba con contabilizar en el día correcto, sin tocar
  la liquidación. Lo delicado era el número: sigue la fecha de la factura, aunque el asiento sea del año anterior.
- **Encontrado al hacer las capturas:** el formulario de facturas emitidas se rompía al abrirlo desde la v1.8.0. Las pruebas no
  pintan esa pantalla. Ahora `npm run lint` rechaza usar un estado antes de declararlo.

## 2027-01-01 · v1.21.2 · Las fichas del PGC
- **Por qué:** la segunda auditoría externa revisó las fichas que lee Lopi. Diosvely decidió corregir primero las bases y
  repetir el examen de Lopi desde cero cuando acaben las auditorías.
- **Qué se hizo:** la migración 0157, con 29 fichas corregidas, dos nuevas y las cuentas de provisiones; la fase 139; y el
  guion del examen, a cero.
- **Lo aprendido:** que una cuenta exista no quiere decir que sea para lo que se busca: hay que mirar quién la usa, no solo su
  número. Y una ficha heredada de la cuenta general puede decir lo contrario de lo que toca.
- **Pendiente:** la fecha de la operación en las facturas, para liquidar el impuesto en su periodo.

## 2027-01-01 · v1.21.1 · Base sólida
- **Por qué:** una auditoría externa del Glosario, hecha con otra IA, daba datos preocupantes. Antes de que Lopi lea
  estos conceptos hacía falta saber qué había de cierto. Se contrastaron sus 36 hallazgos con el código y con el BOE:
  casi todos eran ciertos, en todo o en parte, y dos afectaban a los asientos, no solo a un texto.
- **Qué se hizo:** la migración 0156, con las cuentas de las provisiones, las normas y los textos; cuatro avisos en
  pantalla; y la fase 138, que toma las cuentas del cuadro del PGC.
- **Lo aprendido:** la prueba de la fase 40 llevaba escritas las mismas cuentas equivocadas que el código, así que
  pasaba con el error dentro. Una prueba tiene que salir de la norma, no del programa. Y la página del BOE de una ley
  autonómica puede no avisar de que está derogada: hay que buscar también la norma que la sustituye.

## 2027-01-01 · v1.21.0 · Cada concepto, con su norma
- **Por qué:** Diosvely quiere que Lopi recorra la ontología del ERP. Al mirarla, 44 de 70 conceptos y 20 de 25 comprobaciones no llegaban a ninguna norma. Eligió completar primero los datos y dejar a Lopi como está hasta que acabe su examen.
- **Qué se hizo:** la tabla `concept_sources` (0155), 12 conceptos nuevos, 4 fuentes, sinónimos y el botón 📘 en el Glosario (ADR 0131).
- **Lo aprendido:** una fuente comprobada puede caducar en un mes. Seis leyes cambiaron en noviembre de 2026, después de la última comprobación, y el aviso del año no lo habría visto. Ahora se guarda la fecha del texto oficial y una prueba falla si es posterior a la comprobación.
- **Qué había cambiado en lo que usa el ERP:** el art. 91 de la Ley del IVA (ahora incluye los pisos turísticos en el tipo reducido) y el art. 85 del Reglamento del IRPF, con una rebaja de la retención para sueldos bajos desde el 1 de enero de 2027. Ninguno toca las cifras de 2026.
- **Pendiente:** los parámetros de IRPF de 2027 (AF-87; sin ellos el ERP no calcula la retención de ese año), que Diosvely valide los 12 textos y la v1.22.0, en la que Lopi leerá todo esto.

## 2027-01-01 · v1.20.1 · El primer marcador real, y dos notas mal puestas
- **Por qué:** Diosvely pasó el marcador a GLM 4.7 Flash y paró en 44 de 84 respuestas, con 40 buenas. Al leerlas, dos de las cuatro malas estaban bien.
- **Qué se hizo:** se corrigen esas dos reglas y se vuelven a puntuar las respuestas guardadas. Con eso son 42 de 44. Un modelo saturado ya no se confunde con la cuota del día.
- **Lo aprendido:** quien corrige también se equivoca. Antes de cambiar a Lopi por una mala nota, se lee la respuesta. Una regla solo se ablanda si la respuesta es buena leída por una persona, no para subir la nota.
- **Pendiente:** acabar las tres pasadas. Los fallos de verdad son la 13 (no dio la cifra) y la 17 (no miró el flash). Se arreglan después, porque cambiar las instrucciones obliga a empezar de cero. Paró por «cuota agotada» con unas 2.000 neuronas medidas de 10.000: El panel de Cloudflare confirma esas 2.000. La explicación más probable es que cuente las últimas 24 horas (el 31 se gastaron unas 10.700), pero está sin confirmar. Ahora se guarda el número del error.

## 2026-12-31 · v1.20.0 · Lopi lee los impuestos, con freno y marcador

- Diosvely pidió que Lopi no se invente cifras de impuestos y saber en qué porcentaje acierta cada pregunta. No espera un 100 %.
- Hecho: la consulta `impuestos` (0154), el freno en el servidor y la batería con tres pasadas y 28 preguntas (ADR 0130).
- Aprendido: a un modelo no se le pide que interprete un saldo si el ERP ya tiene la respuesta. Se le da entera, y el servidor comprueba lo que escribe.
- Aprendido: las retenciones del 4.º trimestre vencen el 20 de enero y el IGIC, el 31. No son el mismo día.
- Pendiente: corregir esos plazos en la previsión de tesorería y en el presupuesto, pasar el marcador con los modelos reales y las fichas de normativa.

## 2026-12-31 · v1.19.1 · Un examen en blanco no es un suspenso
- **Por qué:** Diosvely pasó la batería. GLM 4.7 Flash sacó 18 de 23, y los otros dos, 5 y 1. Los motivos de esos fallos eran, uno por uno, los de una respuesta vacía.
- **Qué se hizo:** el guion distingue «cortada» de «mala» y la función del chat gasta menos tiempo de proceso.
- **Segunda pasada:** GLM 18 de 23, GPT-OSS 17 y Qwen 11 de 13. Revisadas a mano, dos de cada una de las dos primeras eran fallos del guion: quedan en 20 y 19. Lo grave eran los fallos fiscales: GPT-OSS dio lo movido en la 477 como deuda, con el saldo a cero.
- **El aviso fiscal** ya no depende del modelo: lo que tiene que salir siempre se pone con código.
- **Pendiente:** saber por qué se cortan. Las dos veces fue tras unas 30 preguntas seguidas. La sospecha es el límite de 10 ms de proceso por petición del plan de Cloudflare; está sin confirmar.
- **Lo aprendido:** un flujo que se corta no da error, simplemente se acaba. Quien lo lee tiene que exigir la señal de final. La web ya lo hacía; el guion que pone la nota, no.

## 2026-12-31 · v1.19.0 · Tres modelos para Lopi y el mismo examen para todos
- **Por qué:** Diosvely preguntó si se podían usar modelos chinos abiertos. Algunos entran en la misma cuota y gastan mucho menos.
- **Qué se hizo:** un selector con una lista cerrada (`chatModels.js`) y la batería de 23 preguntas repartida en varios días, con una tabla que los compara (ADR 0129).
- **Lo aprendido:** estar en la página de tarifas no quiere decir que funcione. Qwen3 30B sigue ahí, pero Cloudflare lo retiró el 20 de noviembre. Antes de elegir un modelo hay que mirar su ficha y la lista de cambios.

## 2026-12-31 · v1.18.0 · Lopi, el camarón del chat
- **Por qué:** Diosvely quería un chat con más vida: con nombre, con mascota y con el aspecto de una conversación de móvil.
- **Qué se hizo:** el dibujo de Lopi en SVG (`components/Lopi.jsx`), su movimiento y el estilo de la ventana (`lopi.css`). Sin librerías.
- **Lo aprendido:** un personaje simpático hace que se confíe más en lo que dice. Por eso se presenta como IA y el aviso de datos ficticios pasa a estar siempre a la vista, no solo al empezar.
- **Segundo dibujo:** Diosvely prefirió un camarón de aspecto real y enseñó una foto de internet. Se rehízo en SVG propio con esa pose y esos colores, sin copiar la imagen: no se conoce su licencia y el repositorio es público.

## 2026-12-31 · v1.16.1 · Borrar una empresa importada grande
- **Por qué:** Diosvely quiso borrar empresas importadas y salía «La consulta ha tardado demasiado».
- **Qué se hizo:** la migración 0152. La función de borrar trabaja en trozos de 250 y para a los 2 segundos, en vez de borrar 5.000 asientos por llamada.
- **Lo aprendido:** borrar cuesta más cuantas más tablas apunten a lo borrado, porque la base de datos las mira todas en cada fila. En la v0.26.0 eran pocas y hoy son unas 70. Un tamaño fijo de tanda envejece mal; un tope de tiempo se adapta solo a la velocidad de cada base.

## 2026-12-30 · v1.16.0 · El chat lee los departamentos
- **Por qué:** Diosvely preguntó por las desviaciones de julio del hotel y el chat contestó que no había presupuesto. Lo había, en el informe USALI, y el chat no podía leerlo.
- **Qué se hizo:** la consulta `real_contra_presupuesto` (0153), el mensaje «no tengo acceso» y la pregunta de Diosvely en la batería (ADR 0128).
- **Lo aprendido:** un asistente que no sabe distinguir «no existe» de «no lo veo» da información falsa con toda seguridad. Y una pregunta que pide tres cosas empuja a inventarse las que faltan: conviene que el dato
  mismo diga cuántas hay.

## 2026-12-29 · v1.15.0 · Casos completos en tarjetas con foto
- **Por qué:** eran ocho párrafos largos uno debajo de otro; el de las salsas llenaba la pantalla y no se veía qué negocios había.
- **Qué se hizo:** una tarjeta vertical por empresa con foto, tres líneas de texto, «Leer más» y los dos botones. Diseño aprobado por Diosvely con capturas.
- **Lo aprendido:** la ayuda de los botones se escribió cuando solo había un caso y citaba sus 19 operaciones; al crecer a ocho nadie la tocó. Un texto que se repite para todos no debe llevar las cifras de uno.

## 2026-12-28 · v1.14.0 · Pregúntale a tu empresa
- **Por qué:** el Tutor propone y el Analista comenta, pero no se podía preguntar con palabras propias y recibir la cifra de la propia empresa.
- **Qué se hizo:** la migración 0151 (una sola función de lectura con siete consultas), la función de Cloudflare que conversa, la pestaña «Pregunta» y la batería de 22 preguntas (ADR 0126). Antes, las
  correcciones de Control AF-157, AF-158 y AF-159.
- **Lo aprendido:** para que un modelo no invente cifras no basta con pedírselo: hay que no dejarle otra forma de conseguirlas. Lo de «solo lectura» tampoco se le pide, lo garantiza la base. Una herramienta tiene que
  explicar también sus ceros: tras el cierre, las ventas de un año están a cero, y sin esa nota la respuesta sería «no has vendido nada». Y reutilizar una función de pantalla no siempre vale: la lista de
  asientos calcula todo antes de filtrar, y con 43.000 asientos tardaba casi 4 segundos.

## 2026-12-27 · v1.13.0 · El hotel en Microsoft Fabric
- **Por qué:** la API estaba encendida y faltaba quien recogiera los datos. Es el paso previo a que Power BI deje de entrar en la base de datos.
- **Qué se hizo:** tres cuadernos (bronce, plata y oro), una guía y 16 pruebas que ejecutan los cuadernos contra una API de mentira (ADR 0124).
- **Lo aprendido:** cargar es lo fácil; lo que da valor es cuadrar. La marca de «hasta aquí he leído» solo se mueve cuando los totales coinciden, y así un fallo se arregla en la carga siguiente. Un manifiesto
  escrito al final distingue una carga completa de una cortada. Y un apunte cambiado en silencio en el origen no aparece en «lo nuevo»: lo descubre el total, no la fecha. Y pedir algo sin que se vea dónde escribirlo es lo mismo que colgarse: la clave se pide ahora en un recuadro.

## 2026-12-27 · v1.12.1 · La API, encendida en Supabase
- **Por qué:** la API funcionó en la primera llamada real, pero los totales del hotel se pasaban de los 8 segundos.
- **Qué se hizo:** la migración 0150 calcula los saldos por mes de una sola empresa, y la guía se reescribió con los pasos tal como se dieron.
- **Lo aprendido:** en la v1.12.0 se cambiaron cuatro vistas por funciones de una empresa y se dejó la quinta porque aquí tardaba 60 ms. La base local tenía 3 empresas y la real, 17: una vista que recorre
  toda la base no se nota hasta que la base crece. Hay que medir con una base del tamaño de la de verdad. Y una guía no está terminada hasta que alguien la sigue.

## 2026-12-27 · v1.12.0 · API pública de exportación
- **Por qué:** Power BI entra directamente en la base de datos. Para llevar los datos a Fabric hacía falta una puerta con reglas, como la que tienen los ERP grandes.
- **Qué se hizo:** la migración 0148, una función de Cloudflare, el contrato y la guía (ADR 0123). Solo lee, y solo las empresas demo.
- **Lo aprendido:** el CAPTCHA que protege la entrada también deja fuera a un servidor; una sesión que se renueva lo resuelve sin guardar ninguna contraseña. Un error lanzado con
  una excepción se lleva por delante su propia línea del registro. Lo borrado no aparece en «lo nuevo», y hay que contarlo aparte. Y una vista que calcula todas las empresas
  antes de filtrar tarda lo mismo aunque se pida una sola.

## 2026-12-27 · v1.11.1 · Correcciones de la revisión de la RIC
- **Por qué:** la revisión de la RIC encontró un tipo de gravamen mal elegido y etiquetas que faltaban.
- **Qué se hizo:** la migración 0149 cambia el tipo al del año del incumplimiento, y las pantallas del hotel llevan la marca de datos ficticios.
- **Lo aprendido:** la RIC que se incumple no rehace el impuesto de aquel año: se suma a la base del año en que se incumple. Por eso manda el tipo de ese año.

## 2026-12-26 · v1.11.0 · Informe USALI del hotel
- **Por qué:** la cuenta por departamentos llegaba al GOP, pero un director de hotel o un banco piden el formato del sector, con su EBITDA y al lado del presupuesto.
- **Qué se hizo:** la migración 0147 y la pantalla «Informe USALI», con un anexo por línea, indicadores y Excel (ADR 0122). Solo lee: no crea asientos.
- **Lo aprendido:** las cifras de julio del diseño salen exactas. Un presupuesto hecho por conceptos no sabe de departamentos, y hubo que decirle a qué cuentas va
  cada línea. La misma cuenta 60 puede ser coste de ventas en la cocina y otro gasto en las habitaciones. Y una comprobación solo vale si se calcula por otro
  camino: el resultado se compara con la PyG, que no sabe nada de USALI.

## 2026-12-26 · v1.10.0 · Nómina de hostelería y contrato fijo discontinuo
- **Por qué:** el hotel tenía a todo el personal en un asiento global. No se podía ver una nómina de pisos ni qué pasa cuando en noviembre vuelve a hacer falta gente.
- **Qué se hizo:** la migración 0146, la pantalla «Fijos discontinuos», el convenio con su origen y el llamamiento desde la ficha de capacidad (ADR 0121).
- **Lo aprendido:** todas las cifras del diseño salen exactas. El personal con nombre no suma los 55.000 € de Habitaciones, y no tiene por qué: el resto sigue como
  importe global. Un fijo discontinuo tiene dos relojes, el de la antigüedad y el de los días trabajados, y confundirlos cambia la indemnización. Y una base mínima
  se prorratea una sola vez: hacerlo en dos sitios la dejaba demasiado baja.

## 2026-12-26 · v1.9.0 · Reserva para Inversiones en Canarias y reserva de reposición
- **Por qué:** el hotel gana dinero y paga impuesto. Faltaba enseñar qué puede ahorrar si se compromete a invertir, y cuánto conviene guardar para renovar
  las habitaciones.
- **Qué se hizo:** la migración 0145 y dos pantallas nuevas (ADR 0120). La RIC entra en el impuesto y en el reparto del resultado, y se vigila con el tiempo.
- **Lo aprendido:** el ejemplo de 600.000 € sale exacto, pero el hotel no se le parece: paga al 23 % y tiene que dotar la reserva legal. Un saldo de varios años
  no se puede leer solo en el año abierto: hay que sumar todos los asientos menos las aperturas y los cierres. Y un tope circular se redondea al final, no
  en cada vuelta.

## 2026-12-25 · v1.8.0 · Turoperadores, tarjeta virtual e inversión del sujeto pasivo
- **Por qué:** el turoperador es el mayor cliente del hotel y no se veía cuánto debía ni qué habitaciones tenía guardadas. Y la comisión de una agencia de
  fuera de Canarias llevaba un IGIC que esa agencia no puede repercutir.
- **Qué se hizo:** la migración 0144, dos pantallas nuevas, el cobro con tarjeta virtual desde «Estancias» y cinco indicadores (ADR 0119).
- **Lo aprendido:** una cifra del diseño no sale. El saldo del turoperador al 30-09 es de 473.137,00 € y no de 269.173,60 €, porque ese mismo día se emite la
  factura de septiembre. No se ajustó: la prueba comprueba las dos lecturas. Y la inversión del sujeto pasivo no cambia el resultado, pero sí la
  caja: el IGIC del cuarto trimestre deja de pagarse a la agencia en diciembre y se paga a Hacienda en enero.

## 2026-12-25 · v1.7.0 · Reservas en firme, anulaciones y cierre del día
- **Por qué:** el hotel solo sabía contar lo que ya había pasado. La cocina y pisos necesitan saber el mes que viene, y cada noche hay que comprobar
  que no falta nada.
- **Qué se hizo:** la migración 0143, dos pantallas nuevas, la anulación desde «Estancias» y cinco indicadores (ADR 0118). La previsión llega a la
  capacidad y al plan diario solo si se confirma.
- **Lo aprendido:** todas las cifras del diseño salen exactas. El caso tenía reservas de 31 noches: servían para el ingreso, pero no para hablar de
  estancia media ni de antelación, y hubo que partirlas sin mover una factura. Y un dato nuevo que crea asientos no debe entrar en un caso ya
  explicado: por eso las anulaciones van con su propio botón.

## 2026-12-25 · v1.6.0 · Escandallos, «¿Acepto este pedido o reserva?» y la ficha del hotel
- **Por qué:** julio decía que la cocina del hotel gastó 8.070,66 € de más, pero no en qué. Y nadie contesta a un grupo que pide precio con un
  coste completo delante: hay que saber qué deja y a quién quita el sitio.
- **Qué se hizo:** la migración 0142, dos pantallas nuevas, seis indicadores y el caso de julio (ADR 0117). Las mismas funciones sirven para la
  barra de pan de un supermercado y para el pedido especial de la imprenta.
- **Lo aprendido:** todas las cifras del diseño salen exactas, pero una se leía mal. Los 2.090,66 € que quedan no son del restaurante a la carta:
  salen de comparar dos objetivos distintos, el de la receta y el 30 % de lo que cobra el paquete. Y la ocupación del mes engaña: al 99 % aún
  quedan 31 noches en julio, pero solo 4 en las fechas del grupo.

## 2026-12-25 · v1.5.0 · Los ratios en 3D
- **Por qué:** era lo que quedaba de la serie. 21 fórmulas seguidas asustan a quien empieza.
- **Qué se hizo:** el muro de las cinco preguntas, una maqueta para cada una y ocho operaciones de ejemplo (ADR 0116). Sin migración.
- **Lo aprendido:** los componentes que ya devolvía cada ratio bastan para reconstruir todas las cifras, así que no hizo falta pedir nada más.
  Y las empresas raras enseñan más que las normales: 962 días de pago en Salsas Laurisilva parecía un error y es una deuda mayor que las
  compras del año.

## 2026-12-25 · v1.4.0 · Los tres informes juntos
- **Por qué:** cada informe ya se explicaba solo. Faltaba ver que son la misma empresa y dónde se tocan.
- **Qué se hizo:** la pantalla «Los tres informes», la mesa en 3D con dos puentes y un atajo desde los otros tres (ADR 0115). Sin migración.
- **Lo aprendido:** el resultado del Balance no siempre es el del año. En Mareta Alta hay 600 € del año anterior sin repartir: si el puente
  uniera las dos cifras sin más, parecería un error. Separarlos como «De otros años» lo convierte en parte de la explicación.

## 2026-12-25 · v1.3.0 · El flujo de efectivo en 3D
- **Por qué:** era el siguiente informe, y Diosvely preguntó cómo se verían el método directo y el indirecto.
- **Qué se hizo:** el depósito con tres tuberías, una escalera por método y seis operaciones de ejemplo (ADR 0114). Sin migración.
- **Lo aprendido:** el directo iba a ser unos grifos, pero dos dibujos distintos no se pueden comparar. Con dos escaleras a la misma escala
  se ve que acaban a la misma altura. En Salsas Laurisilva no acaban igual: el indirecto recoge asientos que no mueven dinero.

## 2026-12-25 · v1.2.0 · La cuenta de resultados en 3D
- **Por qué:** el Balance en 3D gustó y Diosvely pidió seguir con la cuenta de resultados, para entenderla, estudiarla y grabarla.
- **Qué se hizo:** la escalera de las ventas al resultado y sus tres mandos (ADR 0113). Sin migración.
- **Lo aprendido:** una cuenta puede bajar de cero a mitad de camino y acabar en beneficio: la imprenta, por la variación de existencias.
  Por eso la línea de cero depende de todo el recorrido y no solo del resultado. Al pasar lo común del Balance a piezas compartidas,
  comparar las capturas de antes y después píxel a píxel confirmó que no cambiaba nada.

## 2026-12-25 · v1.1.0 · El Balance en 3D
- **Por qué:** el Balance se lee bien si ya sabes leerlo. Diosvely quería que quien no lo entienda pueda verlo explicado con los datos
  de su empresa, y usarlo él para estudiar y grabar vídeos.
- **Qué se hizo:** el botón «Ver en 3D», la vista de siete pasos y el «¿Y si…?» (ADR 0112). Sin migración.
- **Lo aprendido:** lo difícil no es dibujar, son los signos. Un bloque no puede medir −16.050 €, así que una pérdida es un hueco en lo
  de los socios, y un patrimonio negativo, un hueco en el activo: así las dos torres siguen midiendo igual y se ve quién lo paga.
  Separar qué se enseña (`balance3d.js`, con pruebas) de cómo se dibuja (`scene3d/`) permite comprobar los casos raros sin abrir el
  navegador.

## 2026-12-24 · v1.0.2 · La asesoría, en tandas más cortas

- **Por qué:** a Diosvely le salía «La consulta ha tardado demasiado» al crear Asesores Mareta Alta.
- **Qué se hizo:** la migración 0141 deja la creación de la empresa sin enero, parte cada mes en dos y busca las facturas de un cobro
  por su índice. La web pide siempre la tanda más corta y repite una vez la que se pase de tiempo.
- **Lo aprendido:** el ordenador de las pruebas es bastante más rápido que la base de datos de la web, así que «aquí tarda dos
  segundos» no es estar lejos del tope. Con las tandas nuevas, la llamada más larga de la asesoría baja en local de 2,7 a 0,65 s.
- **Pendiente:** crear Salsas Laurisilva sigue siendo una sola llamada de más de un segundo en local. Partirla toca 21 pruebas.

## 2026-12-24 · v1.0.1 · Los casos que no se cargaban desde la web

- **Por qué:** Diosvely no podía cargar el supermercado ni otros casos: salía «DELETE requires a WHERE clause».
- **Qué se hizo:** la migración 0140 pone condición al borrado en `post_daily_sales` y en `generate_practice_statement`, y la fase
  124 lee el código de todas las funciones para que no vuelva a pasar.
- **Lo aprendido:** una prueba en verde solo vale para el entorno donde corre. La API de Supabase lleva un bloqueo que el PostgreSQL
  de las pruebas no tiene, así que el fallo solo se veía en la web. Se comprobó cargando los ocho casos, antes y después, con ese
  mismo bloqueo imitado en local: antes fallaban tres; después, ninguno.

## 2026-12-24 · v1.0.0 · Carga y capacidad en personas

- **Por qué:** saber el ritmo que hace falta no basta. Hay que saber si cabe en la gente que hay y qué cuesta cada forma de llegar.
- **Qué se hizo:** la migración 0139 (plantilla, ausencias, normas, balance, salidas y plus), el bloque «¿Llego con la gente que
  tengo?», las pantallas «Plantilla» y «Normas», la fase 123 y el cambio del concurso de Salsas Laurisilva.
- **Lo aprendido:** una salida y la pérdida con la que se compara tienen que salir de la misma lectura. El diseño restaba las horas
  extra del ritmo real de la pérdida con la norma, y salían +491,50 €. Con la misma lectura son +143,10 €, y el temporal gana en las dos.
- **Lo aprendido (2):** cuándo se supo algo importa tanto como cuándo pasó. Con la baja contada desde el día 1, marzo empezaba en
  rojo; contada desde que se sabe, empezaba en 960 horas de 960.
- **Lo aprendido (3):** una prueba con cifras exactas encontró un reparto que cambiaba en cada carga (las horas de la asesoría).
- **Pendiente de validar por Diosvely:** todo el AF-146 y lo marcado en el ADR 0111.

## 2026-12-24 · v0.99.0 · Cada día es fin de mes: plan diario, flash y previsión de cierre

- **Qué se hizo:** la migración 0138 (calendario, plan diario, partes, flash, cascada y margen previsto), un motor por negocio,
  el plan de 2026 de los cinco casos, marzo de 2027 de Salsas Laurisilva, la fase 122 y tres pantallas en «Día a día».
- **Por qué:** los cinco casos enseñan un problema que se ve al cerrar el mes. El día 15 ya se podía ver, y todavía daba tiempo.
- **Lo aprendido:** no todo se sabe cada día. El coste de la comida del hotel sale del recuento de fin de mes; el envío de la
  tienda, de la factura del transporte; una obra se mide por meses. Se enseña ese dato con su fecha y un aviso, para que nadie
  crea que se sabía el 15.
- **Lo aprendido (2):** la mejor prueba de una previsión es mirar atrás. A mes cerrado, la del hotel da al céntimo lo
  contabilizado en once de los doce meses, y la de la asesoría en febrero también.
- **No sale como esperaba el diseño:** la revisión de la asesoría se cobra al 90,91 % y eso es ámbar, no rojo. No se ha tocado.
- **Pendiente de validar por Diosvely:** las fiestas, el ámbar de los costes (102 a 110 %) y lo marcado en el ADR 0110.

## 2026-12-22 · v0.98.0 · Financiera IV: errores, estimaciones, hechos posteriores y vinculadas
- **Por qué:** faltaba lo que pasa cuando el año ya está cerrado o a punto de cerrarse. Es la última pieza del plan.
- **Qué se hizo:** la migración 0137, los pasos 56 a 64 de Salsas Laurisilva (con el cierre de 2026), la fase 121, tres botones
  en «Ajustes de cierre», la pantalla «Hechos posteriores», la casilla «parte vinculada» y tres notas de la memoria.
- **Lo aprendido:** el caso no cerraba 2026 en ningún paso, así que el cierre se añadió. El cliente que más debía era
  Supermercados Ficticios Isleños, con 174.388,60 €: su concurso deja la empresa en pérdidas y con patrimonio neto negativo.
  Por eso el impuesto del error (600 €) sigue el diseño, pero la pantalla avisa de que en la realidad no se pagaría. Y el caso
  ya valoraba a precio medio: el cambio de criterio va al revés que en el diseño, de precio medio a FIFO.
- **Un fallo viejo:** la nota de fondos propios de la memoria enseñaba el resultado del año a 0,00. Se vio en las capturas.

## 2026-12-22 · v0.97.0 · Presupuesto general por motores
- **Por qué:** a los cinco casos les faltaba lo mismo, un presupuesto que no fuera de cajas de fábrica.
- **Qué se hizo:** la migración 0136 (cinco motores, tesorería y balance previsto), el presupuesto de 2027 de cada caso, la fase
  120 y la pantalla «Presupuesto» para cualquier negocio.
- **Lo aprendido:** si todos los motores escriben la misma clase de línea (importe, impuesto, con quién y cuándo se cobra), la
  tesorería y el balance se hacen una vez. El balance solo sirve de prueba si no se calcula por diferencia. Y la intuición
  falló: la constructora no necesita financiación. Le quedan 31.287 € en marzo. Con cobros a 75 días sí le faltaría dinero.
- **Balance de los cinco casos:** 83 de 83 operaciones. Es el 100 % de esa lista, no de todo lo que hace una pyme.

## 2026-12-22 · v0.96.0 · Caso 5 de 5: la asesoría Mareta Alta
- **Por qué:** una asesoría vende tiempo y casi nunca sabe qué cliente le deja dinero. Faltaba apuntar horas, facturar cada
  mes las cuotas, separar los suplidos y calcular lo que cuesta una hora.
- **Qué se hizo:** la migración 0135 (partes de horas, facturas periódicas, suplidos y ficha de asesoría), el caso cargado por
  meses, la fase 119, cuatro pantallas nuevas en «Facturación» y las dos preguntas del contrato de AF-142.
- **Lo aprendido:** enero sale exacto. Febrero cambia en 135 € por una sola cosa: el diseño ponía la retención del 15 % a una
  S. L., y esa retención es para quien factura como persona física. Si el margen se calcula con los gastos reales del mes,
  la suma de los clientes menos las horas ociosas da el resultado de la PyG, sin restos. Y con 80 facturas al mes salió un
  freno viejo: cobrar una factura recorría todas las de la empresa.
- **Balance de los cinco casos:** de 39 a 78 operaciones de 83. Las cinco que faltan son el mismo presupuesto.

## 2026-12-22 · v0.95.0 · Caso 4 de 5: la constructora Jable Oscuro
- **Por qué:** una obra dura meses, se factura a un ritmo y se hace a otro, y el cliente se guarda una parte hasta que
  acaba la garantía. Faltaba ganar según se avanza, anotar una pérdida en cuanto se sabe y seguir el margen obra a obra.
- **Qué se hizo:** la migración 0134 (contratos largos, retenciones de garantía, venta con inversión del sujeto pasivo y
  ficha de constructora), el caso cargado por meses, la fase 118 y dos pantallas nuevas en «Facturación».
- **Lo aprendido:** todas las cifras del diseño salen exactas. El ingreso se calcula siempre sobre el acumulado y el mes
  es la diferencia: así una revisión se corrige sola y los céntimos no se arrastran. En septiembre la vivienda pasa de
  ganar 30.000 a perder 20.000 €: la pérdida entera entra ese mes, una parte por el avance y otra por la provisión, y
  desde octubre la vivienda ya no cambia el resultado. Con el libro delante, la provisión va a la 6954 y la 79544 del plan,
  no a la 694 y la 794 que decía el diseño (lo decidió Diosvely).

## 2026-12-21 · v0.94.0 · Caso 3 de 5: la tienda online Malpaís Cosmética
- **Por qué:** una tienda online cobra a través de otros, y parte de lo que vende vuelve. Faltaba anotar una liquidación,
  contar las devoluciones antes de que lleguen y saber cuánto deja cada pedido.
- **Qué se hizo:** la migración 0133 (intermediarios, liquidaciones, devoluciones esperadas y ficha de tienda online), el
  caso cargado por meses, la fase 117, dos pantallas nuevas y las correcciones de Control AF-137 a AF-139.
- **Lo aprendido:** todas las cifras del diseño salen exactas. La comisión de la pasarela se redondea cada día, así que
  los pedidos se reparten por días en grupos enteros para que el mes dé 1.761,12 €. Diciembre enseña algo que no se ve en
  noviembre: el porte de los paquetes que vuelven se paga un mes después, y el marketplace deja solo 40 €. Y el depósito
  del hotel recuerda que cobrar antes adelanta el impuesto, no el ingreso.

## 2026-12-21 · v0.93.0 · Caso 2 de 5: el hotel Cardón Azul
- **Por qué:** un hotel vende noches que caducan, cobra antes de ganar, vende paquetes con un solo precio y se lee por
  departamentos hasta el GOP. Nada de eso existía y sirve a cualquier empresa de servicios con reservas.
- **Qué se hizo:** la migración 0132 (estancias, paquetes, departamentos y ficha de hotel), el caso «Hotel Cardón Azul»
  cargado por meses, la fase 116, tres pantallas nuevas en «Comercio y hostelería» y las correcciones de Control AF-132
  y AF-134 a AF-136.
- **Lo aprendido:** enero sale exacto sin ajustar nada, salvo el IGIC: el repercutido del mes es 30.200,24 € y no el 7 %
  de los ingresos (30.229,50 €), porque el impuesto va con la factura y no con la noche (la estancia que cruza el mes se
  factura en febrero) y la caja del bar redondea cada día. No se ajusta: es lo que pasa en un hotel. Una función
  `stable` no puede crear tablas temporales: la cuenta por departamentos junta los movimientos en un JSON. Y el
  devengo de fin de mes tiene que ir a una subcuenta fija (no una nueva cada vez) para que la vuelta al facturar case.

## 2026-12-21 · v0.92.0 · Caso 1 de 5: el supermercado y el área Comercio
- **Por qué:** los casos eran una fábrica y talleres. Un comercio se lleva de otra forma (una caja al día, recuento por
  familias, poco margen y proveedores que financian) y es el primero de cinco casos de negocio.
- **Qué se hizo:** la migración 0131 (caja diaria, familias, recuento, mermas y ficha del sector), el caso «Autoservicio
  Tajinaste Rojo» cargado por meses, la fase 115, el área «Comercio» con cinco pantallas y las correcciones de Control
  AF-128, AF-129, AF-131, AF-132 y AF-133.
- **Lo aprendido:** enero sale exacto sin ajustar nada. Para que la liquidación del IGIC cuadre con la contabilidad, el
  resumen del día tiene que estar también en el libro registro. Doce meses de cajas diarias tardaban 30 s: marcar los
  pasos del caso recorría todos los asientos cada vez y una función se llamaba una vez por columna. Arreglado eso
  (unos 3 s), aun así no cabe en una llamada de Supabase, así que el caso se carga mes a mes desde la web.

## 2026-12-20 · v0.91.0 · Financiera III: moneda extranjera (plan PYMES)
- **Por qué:** era lo último del temario financiero antes del hotel. Una exportación en dólares enseña tres ideas
  sencillas: la misma factura vale distinto cada día, al cierre lo que se debe en divisa se pone al día y lo que ya se
  pagó no cambia.
- **Qué se hizo:** la migración 0130 (divisa y tipo en facturas, cobros y pagos; diferencias 768 / 668 por factura;
  `erp.fx_year_end` con su vista previa; paso 12 del asistente de cierre), las operaciones en dólares del caso de las
  salsas, la fase 114 y la divisa en las pantallas de facturas, cobros y pagos y cierre.
- **Lo aprendido:** todas las cifras del diseño salen exactas sin ajustar ninguna, también el cobro de 2027 a 1,12
  (3.571,43 y −132,27, desde el tipo en libros 1,08). Pasar la factura a euros línea a línea antes del cálculo de
  siempre hace que el impuesto, el libro registro y el modelo 420 no necesiten saber nada de divisas. Para que no
  queden céntimos sueltos, cuando se cobra todo lo pendiente sale todo lo pendiente en euros, no la proporción
  redondeada. El asiento del cierre mueve la 430, que es una cuenta controlada: había que decirle al modo estricto que
  ese asiento lo hace el ERP. Y el anticipo del diseño («407 a 572») se hace con la factura de anticipo de siempre y su
  pago: suma lo mismo y la 407 sigue moviéndose solo con facturas.

## 2026-12-20 · v0.90.0 · Financiera II: inmovilizado completo y leasing (plan PYMES)
- **Por qué:** faltaban tres operaciones del temario del inmovilizado: decidir si un leasing es financiero u operativo,
  la permuta y la compra de un negocio con su fondo de comercio.
- **Qué se hizo:** la migración 0129 (tres preguntas y tipo del contrato en el leasing de Financiación, permuta, compra
  de un negocio, bloqueo de la reversión del deterioro del 204), el segundo semestre del inmovilizado en el caso de las
  salsas, la fase 113, los tres botones en «Inmovilizado» y las correcciones de Control AF-125 y AF-126.
- **Lo aprendido:** con la cuota redondeada (672,02) el valor actual de los pagos es 30.000,17, así que el tipo
  implícito da 125,01 de interés en la primera cuota. El diseño (125,00) calcula al tipo del contrato: interés = deuda
  × 5 % ÷ 12 y la última cuota absorbe el redondeo. Con eso salen exactas todas las cifras (3.486,18 a corto, 19.797,04
  a largo). La permuta, hecha con dos facturas en vez de un asiento contra la 523, suma lo mismo que el asiento del
  diseño y deja el IGIC en el libro registro. Y al purgar una empresa, la tabla nueva tenía que borrarse en cascada con
  sus fichas y facturas: sin eso fallaban 11 pruebas anteriores.

## 2026-12-20 · v0.89.0 · Financiera I: instrumentos financieros de activo (plan PYMES)
- **Por qué:** era el mayor hueco de contabilidad financiera. El ERP tenía préstamos con TIE y la baja de créditos por
  descuento y factoring, pero ninguna inversión: ni acciones, ni bonos, ni participaciones.
- **Qué se hizo:** la migración 0128 (activos, pasos, TIE, tabla, compra, dividendo, cierre y venta), el paso 11 del
  asistente de cierre, las inversiones de junio a octubre en el caso de las salsas, la pantalla «Inversiones
  financieras» y las correcciones de Control AF-122 y AF-123.
- **Lo aprendido:** redondear el interés de cada año da 213,78 / 216,62 / 219,59 y la tabla acaba en −0,01. El diseño
  dice 216,63 y cierra en 0: sale así redondeando el **valor** de cada año a céntimos y sacando el interés por
  diferencia, sin ajustar el último año. El medio año exacto da 105,73 tanto con el TIE completo como con 4,4538 %. La
  296 y la 696 no estaban en el cuadro del ERP: el Balance y la PyG ya las colocaban, pero el alta de la subcuenta las
  rechazaba; se añaden a la plantilla y quedan pendientes de validar.

## 2026-12-20 · v0.88.0 · Cierre y limpieza: pendientes resueltos, código sin avisos y Releases
- **Por qué:** antes de los últimos módulos (0.89 a 0.91) había que pagar tres deudas: pendientes de criterio abiertos
  en los ADR, 57 avisos del lint que se arrastraban desde React 19 y etiquetas de versión paradas en la v0.44.0. La
  tesorería del mes (AF-120) sale del plan: con todas las facturas del caso sin cobrar ni pagar saldría absurda.
- **Qué se hizo:** la migración 0127 con AF-45 (aviso `financing_pending` al cerrar con la financiación pendiente) y
  AF-61 (el factoring con recurso devuelto, a la 430), la fase 111 y la fase 91 ajustada en esa cifra; los textos de
  AF-42, 54, 55, 59, 60, 62, 64 y 91 en la web y en nueve ADR; el lint de 57 a 0 con la CI exigiéndolo; el guion y el
  flujo «Releases» para las etiquetas de la v0.45.0 en adelante; el README con el estado actual.
- **Lo aprendido:** la regla de React no mira dentro de una función asíncrona: si el efecto llama a `load()` y `load`
  pone el estado después de un `await`, avisa igual. Separar leer (sin estado) de enseñar (con estado) lo resuelve de
  verdad y deja cada carga más clara. Los reinicios al cambiar algo («borra el mensaje si cambia el año») no necesitan
  efecto: se guarda lo que se pidió la última vez y se reinicia en el mismo render. Y en el guion de Releases,
  `git log | head -1` con `pipefail` cortaba el guion a la mitad (SIGPIPE): sin `head`, se toma la primera línea en bash.

## 2026-12-20 · v0.87.0 · Pronóstico II: ¿acertó la previsión? Acierto y escenarios
- **Por qué:** prever no basta: hay que medir si se acertó y saber de dónde vienen los fallos. Y una sola cifra engaña:
  hace falta ver qué pasa si el mes va mejor o peor.
- **Qué se hizo:** la migración 0126 (el cierre real en formato de gestión, el acierto de una foto sin recalcularla, el
  historial de mediciones y los escenarios), el cierre real de mayo en el caso (la foto del 15, las ventas del 16 al 31
  y la nómina de mayo contabilizada), las pestañas «¿Acertó?» y «Escenarios» con un abanico en SVG y AF-118 (la pimienta
  picona a 60 días).
- **Lo aprendido:** todas las cifras del diseño salen exactas sin ajustar ninguna. La clave del acierto es repartir lo
  real igual que la foto: lo comprometido son los pedidos que ya existían al guardarla (por su fecha de alta), hasta las
  cajas facturadas después del corte; el resto de lo vendido es lo que no se conocía. Y la nómina «real» del mes no es
  solo la mensual: el sueldo de mayo de Luis va en su finiquito, así que hay que sumarlo y quitar lo extraordinario
  (11.928,74 + 5.047,60 − 2.956,93 = 14.019,41, igual que el borrador). Contabilizar mayo en el caso cambia lo que
  cuentan las fases 100 a 103 y 109 (recuentos, el modelo 111 del 2T y el zoom de mayo): se ajustaron y se anotaron.

## 2026-12-20 · v0.86.0 · Pronóstico I: previsión del cierre de mes (real + comprometido + estimado)
- **Por qué:** el presupuesto y la cuenta de gestión solo hablan del mes cuando ya ha cerrado. La pregunta de verdad es
  otra: «si hoy es día 15, ¿cómo terminará el mes?», y saber qué parte de la respuesta es segura.
- **Qué se hizo:** la migración 0125 (producto en la factura emitida, pedidos confirmados, contratos fijos, nómina en
  borrador, `erp.forecast_month`, el zoom y las fotos), el caso a 15 de mayo, la pantalla «Previsión» con la barra
  apilada en SVG y AF-116 (la verdura a 30 días).
- **Lo aprendido:** todas las cifras del diseño salen exactas sin ajustar ninguna, con un detalle: si cada fijo se
  prorratea y redondea por separado, la amortización (dos máquinas) da 7.581,98; el criterio del diseño es «fijos del
  mes × días / días del mes», así que el total se redondea una vez y la nómina absorbe el céntimo. La nómina de mayo en
  borrador solo sale 14.019,41 con las horas de abril (Marta tiene 6 horas extra): sin horas del mes serían 13.900,75.
  Y del finiquito solo cuenta lo que añade a un mes normal; si no, el sueldo de mayo de Luis estaría dos veces.

## 2026-12-20 · v0.85.0 · Costes XI: presupuesto maestro (flexible, tesorería y circulante previsto)
- **Por qué:** comparar marzo con un presupuesto de 850 cajas mezclaba vender menos con gastar mal. Y el resultado no
  dice si habrá dinero: en julio se pagan el IGIC y el IRPF del trimestre. El pronóstico del cierre (v0.86) necesita
  saber cuándo se cobra y se paga cada euro del presupuesto.
- **Qué se hizo:** la migración 0124 (flexible, reglas y líneas de caja, tesorería y circulante previsto), los supuestos
  del caso, tres pestañas nuevas en «Presupuesto» y el texto AF-114.
- **Lo aprendido:** todas las cifras del diseño salen exactas sin ajustar ninguna. Para que 12.675 se parta en 9.600 y
  3.075, la Seguridad Social de la empresa tiene que ser el 32,03125 % del bruto, y la división se hace con el total del
  mes (fábrica y administración juntas): por separado aparecen céntimos. Contar los plazos desde el día 15 hace que
  «a 60 días» caiga siempre dos meses después; desde fin de mes, enero acabaría pagándose el 1 de abril. Y el IGIC de
  cada mes como una línea (repercutido − soportado) con la fecha de la liquidación deja el circulante a una fecha
  en una sola consulta: lo devengado que aún no tiene fecha pasada.

## 2026-12-17 · v0.84.0 · Costes X: decisiones a corto plazo (simuladores)
- **Por qué:** las versiones de costes miden; faltaba la gestión que decide. Con el coste completo un buen pedido parece
  malo y cerrar una línea parece ahorrar. Hay que separar lo que cambia (diferencial), lo que se deja de ganar
  (oportunidad) y lo que ya está gastado o se paga igual (no cuenta).
- **Qué se hizo:** la migración 0123 (cinco funciones `erp.decide_*` de solo lectura y los datos del caso en
  `erp.decide_case`), la pantalla «Decisiones» con cinco simuladores y los textos AF-111 y AF-112.
- **Lo aprendido:** todas las cifras del diseño salen exactas sin ajustar ninguna. El recurso escaso necesita cajas
  enteras y las horas del verde con la norma de la ficha (1,333333 kg × 0,16): con 0,2133 h redondeadas saldrían 159,83
  horas en vez de 159,84. En JavaScript, 41,955 / 0,2 da 209,77499…: para redondear como `numeric` hay que quitar antes
  el ruido de coma flotante. Y un único formato de respuesta para las cinco decisiones (líneas en tres columnas con signo
  a favor o en contra) deja una sola tabla y una sola barra en la pantalla.

## 2026-12-17 · v0.83.0 · Costes IX: costes ABC (por actividades) en la imprenta
- **Por qué:** con una sola tasa por hora de máquina, el pedido que da mucho trabajo de preparación y poco de máquina
  parece más rentable de lo que es. El ABC reparte los mismos gastos generales por actividades y lo enseña.
- **Qué se hizo:** la migración 0122 (actividades, consumos y `erp.abc_month`), los datos del caso, la pantalla «Costes
  ABC» con barras emparejadas en SVG, los textos AF-107 y AF-109 y el arreglo AF-108 en el asistente de cierre.
- **Lo aprendido:** todas las cifras del diseño salen exactas sin ajustar ninguna. La conciliación cuadra (19.950 con los
  dos métodos), pero el resultado solo es el mismo en la contabilidad (1.400): si el curso se valorara con ABC (8.100 en
  vez de 8.550), el resultado analítico sería 950. Leer el reparto tradicional de `order_month` evita calcularlo dos
  veces. Y el asistente de cierre no puede llamar a una función interna (corre con los permisos de quien lo usa): para
  saber si el almacén está activo lee la tabla, que la RLS ya deja ver.

## 2026-12-17 · v0.82.0 · Costes VIII: costes por pedidos en una imprenta
- **Por qué:** era el gran hueco de temario. Las salsas se fabrican por procesos (todo igual, en serie); una imprenta
  trabaja por pedidos (cada encargo es distinto) y necesita la hoja de costes del pedido, la tasa predeterminada y el
  tratamiento de lo aplicado de más o de menos.
- **Qué se hizo:** la migración 0121 (pedidos, horas, tasa, costes del mes, cierres y repartos), el caso nuevo
  «Imprenta Tabaiba Azul», la pantalla «Pedidos», el vale al pedido en «Almacén» y las correcciones de Control AF-102 a
  AF-105, con AF-99 escrito en el ADR 0091.
- **Lo aprendido:** todas las cifras del diseño salen exactas sin ajustar ninguna. Repartir con redondeo acumulado
  (cada parte es la diferencia entre dos acumulados redondeados) hace que la suma sea siempre el total, sin «el último
  se lleva los céntimos». La regla «el curso nunca por encima del coste real» solo muerde cuando se aplica de más: si
  se aplica de menos y es poco, el curso queda un poco por debajo (prudente) y no hace falta tocarlo. Y para que la PyG
  contable y la cuenta de gestión den lo mismo, el cierre de un mes tiene que sacar las existencias del anterior y
  meter las nuevas: el coste de P-103 de mayo vuelve a la PyG en junio con la 710.

## 2026-12-16 · v0.81.0 · Costes VII: almacén con inventario permanente
- **Por qué:** sin vales de almacén no hay hoja de costes de un pedido (0.82). Y la lección de los métodos de
  valoración (precio medio o FIFO) se entiende mejor con el mismo mes valorado de las dos formas.
- **Qué se hizo:** la migración 0120 (materiales, kárdex, lotes, cierres), el aceite de mayo en el caso, la pantalla
  «Almacén» y los textos AF-101.
- **Lo aprendido:** todas las cifras del diseño salen exactas sin ajustar nada. Para que el precio medio no cambie con
  la devolución (5,285714), la media se recalcula con cantidades y precios, no dividiendo el saldo en € redondeado
  (1.374,29 / 260 daría 5,285731). Valorar siempre de nuevo desde el primer movimiento, con una sola función, hace que
  el kárdex guardado y la comparación de métodos no puedan contarse cosas distintas. El cuadre de costes por cuenta
  pedía juntar la 611 con la 601: compras − variación es el consumo.

## 2026-12-16 · v0.80.0 · Costes VI: la mano de obra de la nómina real, en tarifa y eficiencia
- **Por qué:** la desviación de conversión decía cuánto se había desviado un centro, pero no si era por el precio de la
  hora o por las horas. Marzo tenía costes sin nómina y abril, nómina sin costes. Es la primera versión del plan para
  llegar a 9,5 en gestión (0.80 a 0.88).
- **Qué se hizo:** la migración 0119 con las horas y el €/h estándar en la ficha, la mano de obra sacada de la nómina
  en los meses con nómina (sin indemnización ni vacaciones de finiquito), `erp.labour_variance` con el puente, abril en
  costes en el caso, la pestaña «Mano de obra» del escandallo y las correcciones de Control AF-92 y AF-94 a AF-97.
- **Lo aprendido:** las cifras de abril solo salen con marzo cerrado: el mes toma la producción en curso del último mes
  cerrado, y con marzo abierto era la de febrero. Y el coste por producto sale a 1 o 2 céntimos del diseño porque el
  programa redondea en cada centro (cada centro pasa céntimos al siguiente) y el diseño al final; el total, la
  subactividad y toda la mano de obra salen exactos, sin ajustar nada. Leer la mano de obra desde una función en vez
  de copiarla al parte evita dos fuentes que se desincronicen si se anula una nómina.
