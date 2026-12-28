# Estructura del repositorio y modelo de datos

Lo que antes estaba en el README. Volver al [README](../README.md).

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

Detalle en [`docs/modelo-datos.md`](modelo-datos.md) y vocabulario español ↔ inglés ↔ BC ↔ SAP en
[`docs/glosario.md`](glosario.md).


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
│   ├── migrations/            0001 → 0110, se ejecutan en orden en Supabase
│   ├── funciones/             versión vigente de cada función, para estudiarla (generado)
│   ├── diagnostico-supabase.sql  consulta de solo lectura: qué le falta a tu Supabase (generado)
│   ├── reset/                 reset del schema antiguo (solo histórico)
│   ├── seed/                  datos de ejemplo (opcional)
│   └── tests/                 pruebas automáticas en SQL (fases 1 → 94) y simulador de Supabase
├── fabric/                    cuadernos de Microsoft Fabric (bronce, plata y oro) y sus pruebas
├── powerbi/                   informe del hotel que lee de Fabric (proyecto PBIP) y sus pruebas
├── frontend/                  web React + Vite
│   ├── .env.example           variables de entorno (sin valores reales)
│   ├── public/_headers        cabeceras de seguridad (CSP…) que aplica Cloudflare Pages
│   ├── functions/api/         Pages Functions: ai.js (Analista IA), tutor.js (Tutor de asientos), chat.js (Pregúntale a tu empresa) y export/v1 (API de exportación)
│   ├── functions/_shared/     lo común: cabeceras, validaciones, la sesión de la pasarela y las herramientas, pantallas y proveedor del chat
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
