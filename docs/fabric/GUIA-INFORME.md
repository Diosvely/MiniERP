# Guía · El informe del hotel, leyendo de Fabric

Un informe de Power BI con cinco páginas (Resumen, Pérdidas y ganancias, Balance, Ratios y Cuadre) que lee la capa oro. Datos ficticios. El porqué está en el
[ADR 0125](../decisiones/0125-informe-power-bi-sobre-fabric.md).

## Antes de empezar

- `03_oro` ha terminado con `Oro publicado` ([guía de los cuadernos](GUIA.md), parte B) y la capacidad de Fabric está encendida.
- Power BI Desktop actualizado, con la misma cuenta que usas en Fabric.
- La carpeta [`powerbi/`](../../powerbi) descargada **entera** en tu ordenador. El archivo `hotel-fabric.pbip` no funciona sin las dos carpetas que tiene al lado.

## Parte A · Copiar la dirección del Lakehouse

1. Entra en <https://app.fabric.microsoft.com> y abre tu área de trabajo.
2. Busca `lh_minierp`. Verás dos cosas con ese nombre: el Lakehouse y, debajo, el **SQL analytics endpoint (Punto de conexión de análisis SQL)**. Abre el **segundo**.
3. A la izquierda, despliega **Schemas (Esquemas) → oro → Tables (Tablas)**. Tienen que estar `fact_apuntes`, `carga` y las demás. Si acabas de ejecutar `03_oro` y no salen, pulsa **Refresh (Actualizar)** y espera un
   par de minutos.
4. Abre **Settings (Configuración)**, la rueda dentada de arriba, y entra en **SQL connection string (Cadena de conexión SQL)**.
5. Copia la dirección. Es así: `xxxx.datawarehouse.fabric.microsoft.com`.

No es una contraseña, pero dice dónde está tu almacén: no la subas al repositorio ni la pegues en un chat.

## Parte B · Abrir el informe

1. Haz doble clic en `hotel-fabric.pbip`. Se abre **sin datos**: es normal, porque en el repositorio solo está el dibujo del informe.
2. En **Inicio**, pulsa la flechita que hay debajo de **Transformar datos** y elige **Editar parámetros**.
3. En **Servidor**, borra lo que hay y pega tu dirección. En **Almacen**, deja `lh_minierp` (o el nombre que le pusiste). Pulsa **Aceptar**.
4. Si sale una barra amarilla con **Aplicar cambios**, púlsala. Si no sale, pulsa **Actualizar**.
5. Pide iniciar sesión. Elige a la izquierda **Cuenta de Microsoft** (no «Base de datos» ni «Windows»), pulsa **Iniciar sesión**, entra con tu cuenta de Fabric y pulsa **Conectar**.
6. Espera a que se carguen las tablas. **Guarda** con Ctrl+S.

## Parte C · Comprobar que es verdad

Abre la página **Cuadre**. Compara cada línea del Balance, de la PyG y de los ratios con la que calcula el Mini ERP. Para el hotel, a diciembre de 2026, tiene que salir:

| Tarjeta | Valor |
|---|---|
| Cifras comparadas | 80 |
| No coinciden | **0** |
| Apuntes | 2.276 |
| Debe menos haber | 0,00 |
| Cuentas sin explicar | **0** |

Y en **Resumen**: ventas 4.859.333 €, EBITDA 1.675.053 €, resultado 1.099.053 €. Cambia el **Cierre** a otro mes y mira que «No coinciden» sigue en 0. De enero a noviembre se comparan 78 cifras, porque el Mini ERP solo da el
ROA y el ROE al cerrar el año.

Si has contabilizado algo nuevo en el hotel, tus cifras serán otras. Lo que no cambia es el cero.

## Parte D · Publicarlo (opcional)

1. En Power BI Desktop, **Inicio → Publicar**, y elige el área de trabajo del Lakehouse.
2. En el portal, en el **modelo semántico** `hotel-fabric`, abre los tres puntos **(…) → Configuración → Credenciales del origen de datos → Editar credenciales**.
3. Método de autenticación **OAuth2**, y **Iniciar sesión**.

**Para actualizar** después de contabilizar: los tres cuadernos en orden y luego **Actualizar** en el informe. El informe enseña lo último que se cargó en Fabric, no lo último del Mini ERP.

## Si algo falla

| Lo que pasa | Qué hacer |
|---|---|
| No encuentra el servidor | La dirección está mal copiada: sin `https://` y sin espacios |
| «La clave no coincidió con ninguna fila de la tabla» | Falta esa tabla en `oro`, o el nombre de **Almacen** no es el tuyo. Mira la parte A, paso 3 |
| Falla el inicio de sesión | **Archivo → Opciones y configuración → Configuración de origen de datos**, elige el servidor, **Borrar permisos** y repite la parte B, paso 5 |
| Tarda mucho o da error de capacidad | La capacidad de Fabric está en pausa: enciéndela |
| «No coinciden» no es 0 | Ordena «Cifra a cifra» por Diferencia: las que fallan salen arriba y en rojo. Actualiza el informe. Si sigue, ejecuta otra vez los tres cuadernos |
| «Cuentas sin explicar» no es 0 | Los saldos y los apuntes son de cargas distintas: ejecuta otra vez `03_oro` y actualiza |
