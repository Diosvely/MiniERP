# Guía · El hotel en Microsoft Fabric

Cómo llevar las empresas demo del Mini ERP a Microsoft Fabric con tres cuadernos. Los datos son ficticios. El porqué está en el [ADR 0124](../decisiones/0124-fabric-bronce-plata-oro.md).

- **Bronce** (`01_bronce`): descarga los datos y los guarda tal como llegan.
- **Plata** (`02_plata`): los limpia y comprueba que suman lo mismo que en el Mini ERP.
- **Oro** (`03_oro`): publica las tablas para el informe.

Los botones van con su nombre en inglés y, entre paréntesis, en español. La traducción puede variar un poco según la versión del portal.

## Antes de empezar

- La API está encendida y el hotel publicado como demo ([guía de la API](../api/GUIA.md), parte A).
- Tienes los tres archivos `.ipynb` de la carpeta [`fabric/`](../../fabric) en tu ordenador.
- **Mira qué capacidad tienes.** En Fabric, rueda dentada **→ Admin portal (Portal de administración) → Capacity settings (Configuración de capacidad)**. Si está en la pestaña **Trial (Prueba)**,
  es la de prueba. Si está en **Fabric Capacity**, es una capacidad de Azure y se factura mientras esté encendida: en ese caso, páusala desde Azure al terminar.

## Parte A · Preparar (una sola vez)

### 1. La clave
En Supabase, **SQL Editor**, ejecuta esto y copia la clave que sale. Sale una sola vez.
```sql
select erp.export_key_create('Fabric', (select array_agg(entity) from erp.export_contract));
```
Guárdala en un gestor de contraseñas. Caduca a los 90 días. No la mandes por chat ni la escribas en un cuaderno.

### 2. El Lakehouse
Es el almacén: tiene **Files** (archivos) y **Tables** (tablas).

1. Entra en <https://app.fabric.microsoft.com> y abre tu área de trabajo.
2. Pulsa **New item (Nuevo elemento)** y elige **Lakehouse (Almacén de lago)**.
3. Nombre: `lh_minierp` (puede ser otro: los cuadernos usan el que marques como predeterminado). Deja **marcada** la casilla **Lakehouse schemas (Esquemas)**. Sin ella no saldrían separadas las tablas de plata y de oro.
4. Pulsa **Create (Crear)**.

### 3. Los cuadernos
1. Vuelve al área de trabajo y pulsa **Import (Importar) → Notebook (Cuaderno) → From this computer (Desde este equipo)**. En algunas versiones el botón se llama **Upload (Cargar)**.
2. Elige los tres archivos y espera a que aparezcan en la lista.

### 4. Unir cada cuaderno con el Lakehouse
Repite esto en **los tres**:

1. Abre el cuaderno. Arriba, en **Home (Inicio)**, mira el desplegable del lenguaje. Tiene que poner **Python**. Si pone *PySpark (Python)*, cámbialo a **Python**.
2. En el panel de la izquierda, **Elementos de datos**, pulsa **Agregar elementos de datos**, elige `lh_minierp` y confirma.
3. Tiene que ser el **predeterminado**. Si no lo es, ponte encima de su nombre, abre los tres puntos **(…)** y márcalo como predeterminado.
4. Si la sesión ya estaba abierta, reiníciala desde **Home (Inicio)**.

## Parte B · Cargar (cada vez que quieras actualizar)

Siempre en este orden, y cada uno cuando el anterior haya terminado.

| | Cuaderno | Qué haces | Termina bien si la última celda dice |
|---|---|---|---|
| 1 | `01_bronce` | Los cuatro pasos de abajo | `Bronce listo: carga …` |
| 2 | `02_plata` | **Run all** | `Plata lista y cuadrada: carga …` |
| 3 | `03_oro` | **Run all** | `Oro publicado: carga …` |

**La clave, en `01_bronce`:**

1. Pulsa **Run all (Ejecutar todo)**. El cuaderno se para con el aviso `Falta la clave`. Es normal: te está esperando.
2. Sube a la celda de encima del aviso. **Debajo del código** hay un recuadro que pone «Clave:».
3. Pega ahí la clave. Se ven puntos. No la pegues dentro del código: el cuaderno se guarda solo y la clave se quedaría escrita.
4. En la celda del aviso, abre la flechita que hay junto al botón ▷ y elige **ejecutar esta celda y las de abajo**. Pone `Clave recibida.` y empieza la descarga. Tarda unos minutos como mucho.

Si alguna vez la clave acaba escrita en un cuaderno, en un chat o en una captura, revócala y crea otra ([guía de la API](../api/GUIA.md), parte B).

La primera vez se baja todo. Después, de los apuntes solo lo nuevo.

**Qué tienes que ver.** Al final de `03_oro` hay una línea por empresa y ejercicio. La del hotel de 2026, si no has contabilizado nada nuevo en él, dice **2276 apuntes**, con el debe igual al haber y
**43 comprobaciones bien**. En el panel de la izquierda, dentro de **Tables**, están `plata` y `oro` (si no salen, pulsa **Refresh (Actualizar)** en los tres puntos de Tables).

## Parte C · Si algo falla

Los cuadernos se paran con una frase que dice qué pasa. Plata y oro no se cambian si los datos no cuadran.

| Lo que sale | Qué hacer |
|---|---|
| `Este cuaderno no tiene Lakehouse` | Parte A, paso 4, y reinicia la sesión |
| `Falta la clave` | Pégala en el recuadro de la celda de arriba y ejecuta desde esa celda hacia abajo |
| No sale el recuadro de la clave | Vuelve a ejecutar su celda y comprueba que el lenguaje es **Python**. Si aun así no sale, no escribas la clave en el cuaderno: avisa, y se usa Azure Key Vault (parte D) |
| `401 invalid_key` | La clave está mal copiada, caducó o se revocó: crea otra |
| `403 company_denied` o `entity_denied` | La clave no tiene permiso para esa empresa o esos datos: crea otra como en la parte A |
| `503 gateway_unavailable` | La sesión de la pasarela se anuló: [guía de la API](../api/GUIA.md), parte A, pasos 3 y 4 |
| `No hay ninguna empresa publicada como demo` | Abre el hotel en el Mini ERP y pulsa **Publicar como demo** |
| `NO CUADRA` | Vuelve a ejecutar `01_bronce` y `02_plata`. Si se repite, cambia en `01_bronce` `COMPLETA = False` por `COMPLETA = True`, ejecútalo y vuelve a dejarlo como estaba |
| `Los totales de control son de una versión anterior` | Falta la migración 0151 en Supabase. Ejecútala y vuelve a empezar por `01_bronce` |
| `Esta carga trae solo lo nuevo y no sigue a la que hay en plata` | Ejecuta otra vez `01_bronce` y después `02_plata` |
| `Plata no está lista` | `02_plata` no terminó: ejecútalo antes |

**Empezar de cero:** borra en el Lakehouse la carpeta `Files/control` y ejecuta los tres. No pierdes nada: el original está en el Mini ERP.

## Parte D · La clave sin escribirla (más adelante)

Para programar los cuadernos no puede haber nadie pegando la clave. Hace falta un Azure Key Vault, que necesita una suscripción de Azure. Entonces las dos celdas de la clave de `01_bronce` se cambian por una:
```python
CLAVE = notebookutils.credentials.getSecret("https://TU-ALMACEN.vault.azure.net/", "minierp-export")
```

## Qué queda guardado

- `Files/bronce/<carga>/`: las respuestas tal como llegaron y un `manifiesto.json`. Sirve para volver a mirar qué se descargó un día. Las cargas antiguas se pueden borrar; deja la última.
- `Files/control/marca.json`: hasta dónde llegó la última carga que cuadró.
- `Tables/plata` y `Tables/oro`: las 13 tablas y una más, `carga`, con el resumen de la comprobación y la marca `datos_ficticios`. Si la API no dice que los datos son ficticios, bronce no guarda nada (v1.14.0).

Power BI sigue leyendo de donde siempre. El cambio al Lakehouse llega en la v1.13.1.
