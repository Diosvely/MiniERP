# ADR 0078 · La portada del boceto y el acceso en un cuadro de diálogo

- **Fecha:** 2026-12-08
- **Versión:** v0.67.0 a v0.68.1
- **Estado:** aceptada (Diosvely, 08-12-2026). Sustituye la decisión de la v0.66.0 de dejar el acceso fijo arriba de la
  portada.

## Contexto

La portada de la v0.66.x enseñaba el acceso (entrar y crear cuenta) fijo en la primera pantalla, junto al título, los
gráficos de muestra y varios bloques de texto. A Diosvely le pareció «muy cargada»: la primera pantalla tenía que decir
una sola cosa y servir para los vídeos. Se probaron tres caminos: «Cuaderno contable» (v0.67.0), una versión ligera y,
al final, la portada de un boceto suyo (v0.68.0), con ajustes en la v0.68.1.

## Decisión

1. **El acceso va en un cuadro de diálogo** (`<dialog>` nativo) que se abre con «Iniciar sesión» en la cabecera o con
   «Comenzar ahora». No cambia la ruta (`openAccess` lanza un evento). El CAPTCHA se pinta donde se puede usar: en la
   portada con el diálogo cerrado y dentro del diálogo cuando se abre.
2. **La portada sigue el boceto de Diosvely:** título en dos líneas con degradado azul a turquesa, un panel inclinado
   hecho con código, la franja de 6 funciones, 4 gráficos de muestra en SVG, «¿Por qué elegir MiniERP?», una banda azul
   y el pie con iconos oficiales en SVG.
3. **Todo con datos ficticios marcados** y cifras que cuadran entre sí (los ingresos del año son la suma de los meses).
4. **Sin texto de captación** (ADR 0010 y 0063): sin cifras de usuarios, testimonios, «gratis» ni «soporte».
5. **Menú corto:** Inicio, Características y Beneficios. Los enlaces a GitHub y YouTube van como iconos en el pie.

## Consecuencias

- Los componentes de la v0.67.0 que no se usan se retiraron en la v0.68.0.
- El estilo de la portada (variables `--bo-*`, tarjetas blancas con sombra suave, píldoras) es la base del Inicio tras
  entrar (ADR 0080).
- `tests/landing.test.js` comprueba que las cifras cuadran, que los textos están en los dos idiomas y el menú.

## Cómo explicarlo

- **La portada es un escaparate, no un formulario:** quien llega quiere ver qué es; el acceso sale cuando lo pide.
- **Un cuadro de diálogo no te saca de la página:** entras sin perder lo que estabas mirando.
- **Bonito pero honesto:** los gráficos son de muestra y lo dicen; las cifras cuadran como cuadrarían en una empresa.
