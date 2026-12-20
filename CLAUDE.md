# Mini ERP · instrucciones para Claude Code

Laboratorio para aprender contabilidad española (PGC 2007, IVA e IGIC) con empresas de práctica. No es software para
empresas reales (docs/decisiones/0010). Todo en español, explicado en sencillo y paso a paso.

## Cómo se trabaja
- Diseño primero y «sí» de Diosvely antes de construir. Si una petición contradice una decisión anterior (ADR,
  CHANGELOG), díselo.
- Claude trabaja en la nube y entrega cada cambio como una Pull Request contra `main`, desde una rama propia.
- Diosvely revisa con la URL de vista previa de Cloudflare Pages de la PR o con capturas que Claude le enseña
  (escritorio y móvil, tema claro y oscuro, modo Básico si aplica). No se le piden comandos de PowerShell.
- Si la PR trae migración, Diosvely la ejecuta a mano en el SQL Editor de Supabase ANTES de fusionar. Después pega
  `database/diagnostico-supabase.sql` en el SQL Editor: debe devolver 0 filas. Solo entonces se fusiona.
- Lee solo lo necesario: diffs y archivos implicados, no el repositorio entero.

## Reglas
- Ningún nombre de software comercial en código, app o docs (tests/ethics.test.js y la fase 83 lo comprueban; también
  saltan con códigos internos que coinciden con una marca, así que las notas se escriben con palabras).
- Sin lenguaje de captación: ni precios, ni «gratis», ni «el más completo», ni cifras de usuarios ni testimonios.
- Datos siempre ficticios (empresas, empleados, IBAN, extractos); en pantalla, «(ficticia)» o «datos ficticios».
- En la web solo la clave pública (publishable) de Supabase; nunca `.env.local` ni otros secretos. Nadie se hace
  propietario desde la web. Una vulnerabilidad sin arreglar no se describe en el repo público.
- Las reglas contables viven en SQL (database/migrations). La web solo llama a funciones.
- Norma antes que opinión: cada criterio con su fuente oficial vigente; si no se puede comprobar, «pendiente de validar
  por Diosvely».
- Cada arreglo, con su prueba de regresión; cada ADR, con «Cómo explicarlo».
- Crear algo siempre confirma con un diálogo (useNotice). Todo texto visible, en `frontend/src/i18n/es.js` y `en.js`.
- Sin librerías nuevas sin ADR (los gráficos son SVG a mano).
- Git: no reescribir la historia de `main` (para deshacer, `git revert`); mensajes de commit sin ñ ni tildes.
- No cambiar el nombre del trabajo de CI «Web (lint y build)»: lo exige la protección de `main`.

## Comprobar antes de abrir la PR
- Web: `cd frontend && npm run lint` (0 avisos: falla con cualquiera, v0.88.0) · `npm test` · `npm run build`.
- BD: `bash scripts/test-db.sh` (PostgreSQL 16) con las fases afectadas; el CI pasa todas. Al cambiar funciones o
  permisos: `scripts/volcar-funciones.sh` y `scripts/generar-diagnostico.sh`, y comprobar con
  `scripts/test-diagnostico.sh`.
- Pantallas nuevas o cambiadas: capturas con datos ficticios para la revisión.
- Documentación al día en cada PR: CHANGELOG, `docs/bitacora.md`, la versión de `frontend/package.json` (la prueba
  `tests/version.test.js` la compara con el CHANGELOG), `docs/funciones.md` si cambia lo que hace la web y un ADR si
  cambia una decisión. El README es corto: solo se toca si cambia lo esencial o una de sus 6 capturas.

## Documentación
CHANGELOG.md, docs/bitacora.md (por qué y lo aprendido), docs/decisiones/ (ADR), docs/funciones.md (qué hace hoy) y
README.md (corto, para quien examina el proyecto).
