# ADR 0080 · El Inicio tras entrar: acciones en tarjetas que abren su formulario

- **Fecha:** 2026-12-09
- **Versión:** v0.69.0
- **Estado:** aceptada (Diosvely, 09-12-2026, PR #122).

## Contexto

Tras entrar, la pantalla enseñaba a la vez 9 bloques en una columna: las empresas, las demo, compartir la demo, el uso
de la web, importar un diario, los casos completos, la empresa sintética y el formulario de alta con todos sus campos.
Diosvely pidió botones como «Crear tu empresa» que abran su formulario solo al pulsarlos, con el estilo de la portada.

## Decisión

1. **Un saludo y 4 acciones en tarjetas:** Crear una empresa, Empresa sintética, Cargar un caso completo e Importar un
   diario. El propietario ve además Compartir la demo y Uso de la web. Un invitado no ve acciones.
2. **Cada acción abre su formulario en un panel** que se cierra con la X, con Esc o pinchando fuera.
3. **El panel es un `div` con `role="dialog"`, no un `<dialog>` modal:** un `<dialog>` abierto con `showModal()` va a la
   capa superior del navegador y taparía los avisos de `useNotice` (CLAUDE.md: crear algo siempre confirma con un
   diálogo). El panel queda por debajo de esos avisos.
4. **Las empresas, como fichas** con sus iniciales; las demo, en naranja.
5. **Quien entra por primera vez** ve «Crear una empresa» marcada con «Empieza aquí» (sigue la idea de la v0.66.0).

## Consecuencias

- Sin cambios en la base de datos. Qué acciones ve cada perfil está en `src/inicio.js` y lo prueba `tests/inicio.test.js`.
- En el móvil, las empresas quedan debajo de las acciones (Diosvely lo aceptó así).

## Cómo explicarlo

- **Primero eliges qué hacer, después rellenas:** la pantalla ya no te enseña todos los formularios a la vez.
- **Lo que haces a menudo está a un clic:** tus empresas, en fichas debajo de las acciones.
