# ADR 0079 · Trabajo por Pull Request con Claude Code y CLAUDE.md

- **Fecha:** 2026-12-09
- **Versión:** a partir de la v0.67.0 (CLAUDE.md en la PR #121)
- **Estado:** aceptada (Diosvely, 08-12-2026 y 09-12-2026).

## Contexto

Hasta la v0.66.x, cada versión llegaba como scripts que reescribían archivos enteros, más comandos de Git y SQL que
Diosvely pegaba a mano. Era fácil volver a aplicar una versión ya deshecha (pasó con la v0.66.2) y el historial no
enseñaba qué cambiaba ni por qué.

## Decisión

1. **Cada cambio llega como una Pull Request contra `main`**, desde una rama propia, con las pruebas del CI en verde.
2. **Diseño primero:** Claude enseña capturas o una propuesta y espera el «sí» de Diosvely antes de construir.
3. **Diosvely revisa** con la vista previa de Cloudflare Pages de la PR o con capturas (escritorio y móvil, claro y
   oscuro). Solo Diosvely fusiona, salvo que pida lo contrario.
4. **Si hay migración,** Diosvely la ejecuta en Supabase antes de fusionar y comprueba el diagnóstico (0 filas).
5. **Las reglas del proyecto viven en `CLAUDE.md`:** ética de los textos, datos ficticios, solo la clave pública, reglas
   contables en SQL, textos en `es.js` y `en.js`, sin librerías nuevas sin ADR y commits sin ñ ni tildes.
6. **Cada PR deja la documentación al día:** CHANGELOG, bitácora, README o `docs/funciones.md` si cambia lo que hace la
   web, la versión de `frontend/package.json` y un ADR si cambia una decisión. `tests/version.test.js` comprueba la
   versión (añadido en la v0.69.1, cuando se vio que la versión se había quedado en la 0.60.9).

## Consecuencias

- El historial de `main` explica cada cambio; para deshacer se usa `git revert`, nunca reescribir la historia.
- Las versiones de la v0.67.0 a la v0.69.0 se hicieron así (PR #118 a #122).

## Cómo explicarlo

- **Una PR es una propuesta de cambio que se puede mirar antes de aceptarla:** qué archivos cambian, línea a línea, y
  una web de prueba para verlo funcionando.
- **Nada llega a la web publicada sin pasar las pruebas** y sin el visto bueno del autor.
