# ADR 0124 · Microsoft Fabric en tres capas: bronce, plata y oro

- **Fecha:** 2026-12-27
- **Versión:** v1.13.0 (cuadernos en `fabric/`, pruebas en `fabric/pruebas/`, guía en `docs/fabric/GUIA.md`)
- **Estado:** aceptada (diseño aprobado por Diosvely el 2026-12-27)

## Contexto

La API de exportación (ADR 0123) ya saca los datos de las empresas demo. Faltaba quien los recogiera. Hoy Power BI entra directamente en la base de datos; la idea es que lea de Fabric y que ese acceso
se pueda quitar.

## Decisión

| | Decisión |
|---|---|
| D1 | Un solo Lakehouse. **Bronce** son archivos en `Files`; **plata** y **oro**, tablas en dos esquemas |
| D2 | Cuadernos de **Python**, no de Spark: son unos miles de apuntes y caben de sobra en una máquina pequeña |
| D3 | Oro tiene los mismos nombres y columnas que el esquema `bi`: las medidas del informe siguen valiendo |
| D4 | Power BI importará oro. Sin Direct Lake por ahora |
| D5 | Se ejecuta a mano y la clave se pide al empezar. Key Vault y la programación, más adelante |
| D6 | **Si los totales no cuadran, plata y oro no se tocan** |
| D7 | El acceso `powerbi_reader` se quita lo último (v1.13.2) |

## Cómo funciona

- **Bronce no interpreta.** Guarda cada respuesta como llegó y escribe un manifiesto al final. Una carga sin manifiesto se quedó a medias, y plata no la mira.
- **De los apuntes, solo lo nuevo.** Desde la última marca menos 10 minutos. La marca la mueve plata, y solo cuando cuadra: si algo falla, la siguiente carga repite el tramo.
- **Primero se une y después se borra.** Lo borrado no aparece en «lo nuevo»: la API lo da aparte.
- **Se cuadra con el origen.** Número de apuntes, debe, haber, filas y, a cada fin de mes, activo, patrimonio neto y pasivo, y resultado, sumados aquí desde las hojas. Son 43 comprobaciones por año. Desde la v1.14.0 se compara también cada mes, cada línea de los flujos de efectivo y cada saldo con la suma de sus apuntes.
- **Dinero con decimales exactos,** de principio a fin. Nunca en coma flotante.
- **Oro revisa las relaciones.** Ninguna clave repetida y ningún hecho sin su dimensión.

## Librerías

`polars` y `deltalake` vienen instaladas en los cuadernos de Python de Fabric. En el repositorio solo se instalan para las pruebas (`fabric/pruebas/requirements.txt`): la web no cambia ni las carga.

## Alternativas descartadas

- **Spark.** Está pensado para millones de filas. Aquí tardaría más en arrancar que en trabajar.
- **Una copia de la base de datos (mirroring) o un conector directo.** Volvería a haber alguien de fuera dentro de la base de datos, que es lo que se quiere quitar.
- **Un flujo sin código.** Paginar, unir, borrar y cuadrar se ve peor que en un cuaderno, y no se puede probar sin Fabric.
- **Escribir la clave en el cuaderno.** Los cuadernos se comparten, se exportan y se suben a repositorios.
- **Avisar y publicar igualmente si no cuadra.** Un informe con datos de ayer es mejor que uno con datos equivocados de hoy.

## Consecuencias y límites

- Las pruebas ejecutan los cuadernos tal como están contra una API de mentira, sin Fabric. Que el portal los importe y pida la clave lo comprueba Diosvely.
- La carpeta del Lakehouse no sabe renombrar un archivo de una sola vez, así que Delta pide permiso para hacerlo sin garantía. Vale porque solo escribe un cuaderno a la vez: **no se ejecuta el mismo cuaderno
  dos veces a la vez.**
- Las tablas se guardan de una en una. Si `03_oro` se corta por la mitad, unas serían de hoy y otras de ayer: se vuelve a ejecutar.
- **La clave se pide con un recuadro (`ipywidgets`), que está en la lista de controles admitidos por Fabric.** La primera versión usaba `getpass`: en la prueba de Diosvely la celda esperó casi una hora sin que se
  viera dónde escribir. Con el recuadro, el cuaderno se para y dice qué falta. Al leerla se vacía, para que no se guarde con el cuaderno.

## Cómo explicarlo

> «Son tres mesas de trabajo. En la primera dejo las cajas como llegan del proveedor, sin abrirlas: si mañana hay una duda, el albarán está ahí. En la segunda las abro, las limpio y **cuento lo que hay contra
> el albarán**. En la tercera lo coloco en el escaparate, que es lo que ve el cliente, o sea, Power BI.
>
> Lo que más me importa es la segunda mesa. Es una conciliación: el Mini ERP dice cuántos apuntes tiene y cuánto suman el debe y el haber, y yo lo sumo por mi cuenta. Si falta un céntimo, me paro y el escaparate se queda
> como estaba.
>
> La segunda vez no traigo todo, solo lo nuevo. Y lo que se borró lo pido aparte, porque lo que ya no existe no aparece en una lista de novedades.»

Fuentes: [Arquitectura medallion en Fabric](https://learn.microsoft.com/fabric/onelake/onelake-medallion-lakehouse-architecture) · [Cuadernos de Python](https://learn.microsoft.com/en-us/fabric/data-engineering/using-python-experience-on-notebook) ·
[Esquemas del Lakehouse](https://learn.microsoft.com/en-us/fabric/data-engineering/lakehouse-schemas) · [Controles admitidos](https://learn.microsoft.com/en-us/fabric/data-engineering/author-execute-notebook) · [Credenciales](https://learn.microsoft.com/en-us/fabric/data-engineering/notebookutils/notebookutils-credentials)
