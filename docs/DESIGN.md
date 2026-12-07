# Guía de diseño del Mini ERP

Esta guía sirve para rediseñar las pantallas **una a una** sin que el resultado parezca hecho en serie. Se escribió con la portada nueva (v0.66.2) y manda sobre los gustos de cada momento. Si una pantalla necesita romper una regla, se apunta aquí el motivo.

## 1. Qué es cada superficie

| Superficie | El visitante quiere… | Cómo se nota en el diseño |
|---|---|---|
| Portada | entender qué es y entrar | Una idea por pantalla, una pieza memorable (la «firma») y la acción visible sin bajar |
| Pantallas de trabajo (diario, facturas, tesorería…) | terminar una tarea | Precisión y orden. Patrones conocidos; nada decorativo |
| Informes y tableros | entender cifras | La cifra antes que el adorno, tablas claras, un solo acento |
| Glosario y ayudas | leer | Líneas de 65–75 caracteres y jerarquía clara de títulos |

## 2. Fundamentos

- **Color: un solo acento** (`--primario`). Todo lo demás va en tinta (`--texto`, `--tinta-2/3/4`) y grises. El rojo (`--aviso`) solo se usa para un aviso real (descuadre, bajo mínimo), y siempre con icono y texto: el color nunca va solo.
- **Todo color pasa por una variable** declarada en `:root`. No se escriben colores sueltos en los componentes.
- **Modo claro y oscuro:** las variables cambian con el tema (botón de la cabecera, `theme.js`). Para los colores que dependen del modo se usa `light-dark()`.
- **Letra:** IBM Plex Sans (400 y 600), servida desde `/fonts`. Hoy se usa solo en la portada; al rediseñar cada pantalla se le aplica `var(--fuente-portada)`. Las cifras van en tabulares (`font-variant-numeric: tabular-nums`).
- **Importes:** formato español con punto de miles también con 4 cifras (1.210,00 €), igual que en un libro contable.
- **Bordes y sombras:** una tarjeta lleva borde **o** sombra, nunca las dos. Nunca una tarjeta dentro de otra.
- **Movimiento:** como mucho uno por pantalla y con sentido (en la portada, el recorrido de la factura). Solo se animan `transform` y `opacity`, y siempre hay alternativa para «reducir movimiento». El contenido es visible aunque no haya JavaScript.
- **Detalles del navegador:** la selección de texto, el cursor de escritura y la barra de desplazamiento usan los colores del tema.

## 3. Lo que no se hace (señales de «hecho por IA»)

- Una etiqueta o «pastilla» encima de un título.
- Frases unidas por puntos medios («A · B · C»). El lema «Aprende · Analiza · Aporta» es la única excepción.
- Texto con degradado, brillos de fondo o degradados violeta-azul.
- Ventanas de navegador o de móvil dibujadas: se enseña **el producto real** con una captura de la empresa sintética, sin marco falso.
- Anillos de progreso, medidores o muros de KPI. Una cifra se dice con una cifra grande y su frase.
- Secciones que repiten la misma receta (título, entradilla y 3–4 tarjetas iguales). Cada sección tiene su forma.
- Pasos numerados para cosas que no son una secuencia.
- Cifras, testimonios, logos o usuarios inventados (ADR 0010, R-08).
- Lenguaje de venta: precios, «gratis», «soporte», «el más completo», «en tiempo real».
- Etiquetas en MAYÚSCULAS con espaciado.

## 4. Gráficos

- **Forma según el dato:**
  - una cifra → cifra grande;
  - partes de un todo → barra horizontal apilada (nunca tarta ni anillo);
  - una serie en el tiempo → línea;
  - más de 7 categorías → tabla.
- **Color:** la serie que importa, en el acento; el resto, en tinta o gris; el rojo, solo para el aviso.
- **Marcas y texto:**
  - rejilla fina y continua, de 3 a 5 líneas;
  - barras desde cero;
  - una sola escala vertical;
  - el texto nunca va del color de la serie.
- **El dato exacto** sale al pasar el ratón **y con el tabulador**, y cada marca lleva texto para lectores de pantalla.
- **Los datos de muestra cuadran** (activo = PN + pasivo, la cascada llega al resultado) y lo comprueban los tests.

## 5. Textos

- **Título principal:** 7 palabras o menos. **Frase:** 12 palabras o menos. Debajo, la acción.
- **Unas 80 palabras por pantalla**, y unas 450 en toda la portada.
- **Se escribe lo que hace el ERP**, con verbos concretos («registra, liquida y cierra»), no adjetivos («potente», «intuitivo»).
- **Todo en español y en inglés** (`i18n`).

## 6. Cómo se revisa una pantalla rediseñada

1. Capturas a 1440 y 1280 × 800 (¿se ve la acción sin bajar?), a 390 (móvil) y en los dos temas.
2. Repasar las secciones 3 y 4 de esta guía, punto por punto.
3. Pasar el corrector automático de «señales de IA» del constructor (fuera del repositorio) y arreglar o justificar cada aviso.
4. Comprobar el teclado: foco visible y que se llega a todo con el tabulador.

## 7. Cómo explicarlo

Una pantalla parece «hecha por IA» cuando repite los mismos recursos que todas las demás: etiqueta arriba, degradado, tarjetas iguales, gráficos de colores sin motivo. Esta guía es la lista de esos recursos y de lo que hacemos en su lugar: **enseñar el producto real, un solo color con significado y una idea por pantalla.**
