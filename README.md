<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="frontend/public/logo-oscuro.svg">
    <img src="frontend/public/logo-claro.svg" alt="MiniERP · Aprende · Analiza · Aporta" width="360">
  </picture>
</p>

<p align="center">
  <strong>Laboratorio web para aprender contabilidad española (PGC 2007, IVA e IGIC) con empresas ficticias.</strong>
</p>

<p align="center">
  <a href="https://github.com/Diosvely/MiniERP/actions/workflows/ci.yml"><img src="https://github.com/Diosvely/MiniERP/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/licencia-MIT-blue" alt="Licencia MIT"></a>
</p>

<p align="center">
  <a href="https://minierp-6ty.pages.dev/?demo"><strong>Probar la demo</strong></a> ·
  <a href="https://www.youtube.com/@DiosvelyPerez">Vídeos</a> ·
  <a href="docs/funciones.md">Qué hace</a> ·
  <a href="#documentación">Documentación</a>
</p>

![Portada de MiniERP con el panel de la empresa ficticia](docs/capturas/36-portada.png)

## Qué es

MiniERP es un ERP web de **contabilidad general** hecho para practicar: asientos, terceros, facturas con IVA e IGIC,
liquidaciones trimestrales, cierre del ejercicio, estados financieros, ratios y tableros, siempre con **empresas y datos
ficticios**. No está pensado para llevar la contabilidad de una empresa real ([ADR 0010](docs/decisiones/0010-vision-laboratorio-formativo.md)).

**Por qué existe:** después de más de 15 años en control de gestión y costes, al llegar a España necesitaba dominar la
contabilidad española y cómo funciona un ERP por dentro. Construir uno obliga a entender *por qué* cada regla existe.

## Estado actual (v1.0.0)

**Versión 1.0: del pasado a la decisión de hoy.** Un laboratorio con **datos ficticios** que cubre cinco áreas: **contabilidad general**
(del asiento al cierre y las cuentas anuales), **impuestos** (IVA, IGIC, retenciones e Impuesto sobre Sociedades),
**tesorería y financiación** (bancos, cartera de efectos, préstamos y leasing), **personal** (nómina con convenio, IRPF y
finiquito) y **control de gestión** (costes por procesos, por pedidos y ABC, estándar y desviaciones, presupuesto
maestro, decisiones a corto plazo y previsión del cierre del mes). Cada mañana dice cómo va el mes, si se llega con la
gente que hay y qué cuesta cada salida. Cada cifra la calcula la base de datos y la
comprueban 123 fases de pruebas SQL y 810 tests de la web en cada Pull Request, con el lint sin avisos.

## Qué demuestra este proyecto

| Área | Qué hay |
|---|---|
| **Contabilidad** | PGC 2007, asientos con cuadre, facturas con IVA e IGIC (retenciones, inversión del sujeto pasivo, recargo, prorrata), modelos 303 y 420, cierre del ejercicio, inmovilizado, inversiones financieras (plan PYMES), nóminas, operaciones societarias y la memoria de las cuentas anuales. |
| **Análisis financiero** | Balance (PYMES, abreviado y normal), cuenta de resultados, EFE directo e indirecto, ECPN, ratios con su fórmula, análisis horizontal, ciclo del dinero y NOF, y tableros de dirección, rentabilidad, tesorería e impuestos. |
| **Datos** | PostgreSQL con las **reglas contables en la base de datos** (funciones, triggers y RLS), 139 migraciones numeradas y un esquema `bi` para Power BI. Modelo de datos con la lógica de un ERP profesional. |
| **Calidad** | CI en cada Pull Request: 123 fases de pruebas SQL sobre PostgreSQL 16, 810 tests de la web, lint sin avisos, build y auditoría de dependencias. Accesibilidad comprobada con axe-core (WCAG 2 A/AA). |
| **Seguridad** | Row Level Security por empresa, CAPTCHA en el acceso, cabeceras de seguridad con CSP estricta y solo la clave pública en la web. |
| **IA** | Un analista que interpreta los estados y un tutor que propone asientos con modelos open source. El ERP valida cada propuesta antes de contabilizar. |

## Capturas

| Inicio tras entrar | Asiento con plantilla |
|---|---|
| ![Inicio con acciones en tarjetas](docs/capturas/37-inicio-acciones.png) | ![Asiento con plantilla y cuadre](docs/capturas/03-asiento-plantilla.png) |
| **Balance en modo oscuro con el glosario** | **Tablero de dirección** |
| ![Balance con el globo del glosario](docs/capturas/04-balance-oscuro.png) | ![Tablero de dirección](docs/capturas/28-tableros.png) |

Todas con datos ficticios. Las 37 capturas están en la [galería](docs/capturas/README.md).

## Arquitectura

| Capa | Tecnología |
|---|---|
| Base de datos | **PostgreSQL** en Supabase (schema `erp`): las reglas contables viven aquí |
| Autenticación | Supabase Auth + Cloudflare Turnstile (CAPTCHA) · invitados de solo lectura |
| Web | **React + Vite**, bilingüe (español e inglés), gráficos en SVG hechos a mano |
| IA | Cloudflare Workers AI desde Pages Functions: la clave nunca llega al navegador |
| Despliegue | Cloudflare Pages, con una web de prueba por cada Pull Request |
| Calidad | GitHub Actions + Vitest + Dependabot · `main` protegida |

**Principio clave:** la web nunca es la única barrera. Aunque alguien manipule el navegador, PostgreSQL rechaza un
asiento descuadrado, una factura duplicada, una escritura en una empresa ajena, la edición de un asiento contabilizado
y el uso de la IA sin permiso.

## Cómo probarlo

1. Abre la [demo](https://minierp-6ty.pages.dev/?demo) y pulsa **Ver demo**: entras como invitado, sin correo.
2. Recorre las empresas de ejemplo: libro diario, Balance, cuenta de resultados, ratios y tableros.
3. Si quieres practicar, crea una cuenta y una empresa ficticia, o genera una **empresa sintética** con una semilla.

Para montar tu propia copia: [instalación](docs/instalacion.md).

## Documentación

- [Qué hace hoy](docs/funciones.md): todas las funciones, por áreas.
- [Hoja de ruta](docs/hoja-de-ruta.md) y [CHANGELOG](CHANGELOG.md): versión a versión.
- [Bitácora](docs/bitacora.md): por qué se hizo cada cosa y lo aprendido.
- [Decisiones (ADR)](docs/decisiones/): las decisiones de diseño, cada una con «Cómo explicarlo».
- [Calidad](docs/calidad.md): las pruebas y la integración continua.
- [Estructura del repositorio](docs/estructura.md) y [modelo de datos](docs/modelo-datos.md).
- [Permisos](docs/permisos.md) · [Glosario](docs/glosario.md) · [Empresas sintéticas](docs/casos-sinteticos.md) ·
  [Seguridad de Supabase](docs/seguridad-supabase.md) · [Guía de Power BI](docs/powerbi/GUIA.md) ·
  [Guía de Git](docs/guia-git.md) · [Funciones de la base de datos](database/funciones/README.md)

> **English summary.** MiniERP is a web-based general ledger built to learn Spanish accounting (PGC 2007, VAT and
> Canary Islands IGIC) with fictitious companies. Accounting rules are enforced by PostgreSQL (functions, triggers and
> row level security); the React web is bilingual. Every pull request runs SQL tests, web tests, lint, build and a
> dependency audit. Open-source AI explains the statements and proposes journal entries that the ERP validates.
> Learning project, not for real bookkeeping. [Live demo](https://minierp-6ty.pages.dev/?demo).

## Autor

**Diosvely Pérez Arteaga** · Controller financiero en transición hacia Data & ERP · Canarias, España.
Proyecto personal de aprendizaje: sugerencias en *Issues*.

Licencia **MIT** ([LICENSE](LICENSE)). *Los tipos impositivos y las reglas fiscales se contrastan con la AEAT y la ATC;
no es asesoramiento fiscal. Las respuestas de la IA son orientativas y siempre se revisan antes de contabilizar.*
