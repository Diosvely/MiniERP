# ADR 0125 · El informe del hotel lee de Fabric y se comprueba solo

- **Fecha:** 2026-12-27
- **Versión:** v1.13.1 (informe en `powerbi/`, pruebas en `powerbi/pruebas/`, guía en `docs/fabric/GUIA-INFORME.md`)
- **Estado:** aceptada (Diosvely eligió hacer un informe nuevo el 2026-12-27)

## Contexto

El diseño de la v1.13 daba por hecho que había un informe leyendo del esquema `bi` y que bastaba con cambiarle el origen. Al mirarlo, los informes que hay leen de un Excel y tienen otro modelo. Cambiarles el origen era rehacerlos.

## Decisión

| | Decisión |
|---|---|
| D1 | **Un informe nuevo del hotel,** en el repositorio y en formato de texto (PBIP): cada cambio se ve en la Pull Request |
| D2 | **Importa** oro por el punto de conexión SQL del Lakehouse. Sin Direct Lake por ahora (ADR 0124, D4) |
| D3 | La dirección es un **parámetro**. En el repositorio va un texto de relleno, y una prueba falla si se sube la de verdad |
| D4 | **El informe calcula por su cuenta y se compara con el Mini ERP,** línea a línea, en la página Cuadre |
| D5 | El Mini ERP sigue decidiendo en qué línea va cada cuenta. Power BI suma hojas; no reclasifica |

## Cómo funciona

- **Dos caminos para la misma cifra.** «Fabric» suma los saldos de cada cuenta. «Mini ERP» es la cifra que calculó el programa y viajó aparte. A 2 decimales en importes y a 4 en ratios, la diferencia tiene que ser cero.
- **Y un tercero.** Cada saldo tiene que salir de sumar sus apuntes, sin contar los asientos de cierre: a 31 de diciembre dejarían todo a cero.
- **El total es una lista de hojas.** `puente_linea` dice qué hojas suma cada línea. Así ningún total se escribe a mano.
- **Textos repetidos.** «Deudas con entidades de crédito» está en el pasivo a largo y a corto. Power BI las sumaría en una fila; un carácter invisible las distingue.
- **Cada consulta lee sola de la fuente.** Si una lee de Fabric y además de otra consulta, el cortafuegos de Power Query puede pararla.

## Alternativas descartadas

- **Cambiar el origen de un informe hecho sobre Excel.** Otras tablas, otras columnas: habría que rehacer las medidas y se perdería lo que ya funciona.
- **Traer las cifras hechas del Mini ERP y enseñarlas.** Cuadraría siempre, porque se compararía consigo mismo.
- **Direct Lake.** Ahorra la actualización, pero no pasa por Power Query, que es donde se preparan las líneas del informe. Con 2.276 apuntes no compensa.

## Consecuencias y límites

- Las pruebas miran que todo lo que usa el informe exista, sin abrirlo. El modelo se leyó además con la librería de Microsoft para modelos tabulares, y las páginas se validaron con sus esquemas. **Que Power BI lo abra y
  cuadre con los datos reales lo comprueba Diosvely.**
- Los cálculos se repitieron fuera de Power BI con tres empresas de práctica y todos los fines de mes: 3.735 cifras, sin diferencias.
- El flujo de efectivo no está en esta entrega. Oro ya trae sus datos.
- El informe enseña la última carga de Fabric, no lo último del Mini ERP. La fecha sale en la página Cuadre.
- El acceso directo a la base de datos sigue abierto hasta la v1.13.2.

## Cómo explicarlo

> «Este informe no me pide que le crea. Tiene una página que se llama Cuadre: a la izquierda, lo que he sumado yo cuenta a cuenta; a la derecha, lo que dice el ERP. Ochenta cifras a diciembre, y la diferencia es cero.
>
> Es lo mismo que una conciliación bancaria. No copio el saldo del banco en mi hoja: lo calculo por mi lado y luego comparo. Si los dos caminos llegan al mismo sitio, me fío.
>
> Y si un día no cuadra, no hay que buscar a ciegas: la línea que falla sale la primera y en rojo.»

Fuentes: [Conectarse al punto de conexión SQL](https://learn.microsoft.com/en-us/fabric/data-warehouse/how-to-connect) · [Proyectos de Power BI](https://learn.microsoft.com/en-us/power-bi/developer/projects/projects-overview)
