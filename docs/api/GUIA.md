# Guía · API de exportación v1

Cómo sacar los datos del Mini ERP a otra herramienta (Microsoft Fabric, un cuaderno de Python, otra base de datos) sin que nada de fuera toque la base de
datos. Solo salen **empresas demo, con datos ficticios**, y solo se puede leer.

- El contrato técnico: [`openapi-v1.yaml`](openapi-v1.yaml).
- El porqué: [ADR 0123](../decisiones/0123-exposicion-de-datos-y-api-de-exportacion.md).

> **En una frase:** la base de datos es la cocina, la API es la recepción y el contrato es la carta. Quien viene de fuera pide en recepción lo que está en la carta.

---

## Parte A · Ponerla en marcha (una sola vez)

Va en este orden. Los pasos 1 a 4 se hacen **antes** de fusionar; mientras falten, la API contesta `gateway_unavailable` y el resto de la web funciona igual.

### 1. La base de datos
1. En Supabase, **SQL Editor**, ejecuta `database/migrations/0148_public_export_api.sql` y después `0149_ric_breach_year_rate.sql`.
2. Ejecuta `database/diagnostico-supabase.sql`. Tiene que devolver **0 filas**.

### 2. El usuario pasarela
Es el usuario con el que Cloudflare entra en Supabase. No tiene ningún permiso especial.

1. En Supabase, **Authentication → Users → Add user → Create new user**. Pon un correo tuyo que no uses en la web y una contraseña larga. Marca **Auto Confirm User**.
2. En el **SQL Editor**, dale el papel de pasarela (cambia el correo):
   ```sql
   insert into erp.api_gateways (user_id, label)
   select id, 'Cloudflare' from auth.users where email = 'EL-CORREO-DE-LA-PASARELA'
   on conflict (user_id) do nothing;
   select * from erp.api_gateways;   -- una fila
   ```
No uses tu usuario de siempre: es el propietario de la aplicación, y la pasarela tiene que poder lo mínimo.

### 3. Su sesión
Supabase pide el CAPTCHA al entrar con contraseña, y un servidor no puede resolverlo. Por eso entras tú una vez, y desde ahí la sesión se renueva sola.

1. Abre una **ventana privada** en el ordenador y entra en la web con el usuario pasarela.
2. Pulsa **F12 → Aplicación (Application) → Almacenamiento local (Local storage)** y elige la web.
3. Busca la clave `sb-…-auth-token` y copia el valor de `refresh_token`, sin las comillas.
4. **Cierra la ventana sin pulsar «Salir».** Salir anula la sesión.

Ese texto es un secreto, como una contraseña. No lo mandes por chat ni por correo, y pégalo solo en el paso 4.

### 4. Cloudflare
1. **Storage & Databases → KV → Create namespace.** Nombre: `minierp-export-session`.
2. Dentro, **Add entry**: clave `refresh_token` y, como valor, lo que copiaste.
3. En el proyecto de Pages, **Settings → Bindings → Add → KV namespace**. Nombre de la variable: `EXPORT_SESSION`. Elige el namespace anterior. Hazlo en **Production** y también
   en **Preview** si quieres probar la vista previa.
4. El cambio vale desde la siguiente publicación. Si la vista previa ya estaba hecha, **Deployments → Retry deployment**.

No hay que añadir más variables: la dirección de Supabase y la clave publicable ya están. La clave `service_role` **no** va aquí.

---

## Parte B · Las claves

Se crean y se quitan en el **SQL Editor**. No hay pantalla en la web, a propósito.

**Crear una clave.** Sale **una sola vez**: cópiala en ese momento.
```sql
-- todo el contrato, todas las demo, 90 días
select erp.export_key_create('Fabric', (select array_agg(entity) from erp.export_contract));

-- solo dos entidades, una empresa, 30 días
select erp.export_key_create('Prueba', array['dim_empresa', 'fact_apuntes'], array['ID-DE-LA-EMPRESA']::uuid[], 30);
```

**Ver las que hay** (nunca enseña la clave, solo su principio):
```sql
select * from erp.export_keys_list();
```

**Cambiarla por otra:** crea la nueva, ponla en la herramienta, comprueba que funciona y revoca la antigua.
```sql
select erp.export_key_revoke('0a1b2c3d');   -- los 8 caracteres que siguen a merp_
```

**Quién ha llamado:**
```sql
select l.called_at, k.label, l.endpoint, l.entity, l.rows, l.status
from erp.export_log l left join erp.export_keys k on k.id = l.key_id
order by l.seq desc limit 100;
```
El registro se guarda 400 días.

---

## Parte C · Pedir datos

La clave va siempre en la cabecera. **Nunca en la dirección:** las direcciones se guardan en historiales y registros.

```bash
curl -H "Authorization: Bearer $MERP_KEY" "https://minierp-6ty.pages.dev/api/export/v1/"
curl -H "Authorization: Bearer $MERP_KEY" "https://minierp-6ty.pages.dev/api/export/v1/dim_empresa"
curl -H "Authorization: Bearer $MERP_KEY" "https://minierp-6ty.pages.dev/api/export/v1/control?company_id=ID&year=2026"
```

| Dirección | Qué da |
|---|---|
| `/` | Lo que puede leer esta clave, con sus columnas |
| `/{entidad}` | Las filas, en páginas de hasta 5.000 |
| `/tombstones?since=…` | Lo que se ha borrado desde ese momento |
| `/control?company_id=…&year=…` | Los totales para comprobar lo descargado |

### Qué hay que mandar con cada entidad
| Ámbito | Entidades | `company_id` | `year` |
|---|---|---|---|
| `global` | `dim_fecha`, `dim_linea`, `puente_linea`, `dim_ratio` | no se admite | no |
| `empresas` | `dim_empresa`, `dim_ejercicio` | opcional | no |
| `empresa` | `dim_cuenta`, `fact_apuntes` | obligatorio | solo en `fact_apuntes`, opcional |
| `empresa_ejercicio` | `fact_saldos_mes`, `fact_flujos`, `control_estados`, `control_tablero`, `control_saldos_reves` | obligatorio | obligatorio |

**Páginas:** si `next_cursor` no es nulo, repite la misma petición añadiendo `cursor=` con ese valor. El cursor solo vale con los mismos parámetros.

### Los errores
Siempre `{"error": "código"}`. Lo que pasó por dentro se queda en el registro de Cloudflare.

| Código | HTTP | Qué significa y qué hacer |
|---|---|---|
| `missing_key` | 401 | Falta la cabecera `Authorization` |
| `invalid_key` | 401 | La clave no existe, caducó o se revocó |
| `entity_denied` · `company_denied` | 403 | La clave no tiene permiso, o la empresa no es una demo |
| `not_gateway` | 403 | El usuario de Cloudflare no está en `erp.api_gateways` (parte A, paso 2) |
| `unknown_entity` | 404 | No está en el contrato |
| `bad_params` | 400 | Falta un parámetro, sobra o está mal escrito |
| `bad_limit` | 400 | `limit` va de 1 a 5.000 |
| `bad_cursor` | 400 | El cursor no es de esta consulta: empieza por la primera página |
| `method_not_allowed` | 405 | Solo se puede leer (GET) |
| `rate_limited` | 429 | Más de 60 llamadas en un minuto: espera lo que diga `Retry-After` |
| `gateway_unavailable` | 503 | La sesión de la pasarela no está o se anuló: repite la parte A, pasos 3 y 4 |
| `timeout` | 504 | Supabase cortó a los 8 segundos: pide menos filas o vuelve a probar |
| `export_failed` | 500 | Otro fallo: mira el registro de Cloudflare |

---

## Parte D · Traer solo lo nuevo

`fact_apuntes` es la única entidad **incremental**. Las demás son una **foto**: se bajan enteras y sustituyen a la anterior.

1. **Antes de empezar,** guarda el `generated_at` del catálogo. Será la marca de la próxima vez.
2. **Pide los apuntes nuevos** con `modified_since` igual a la marca anterior **menos 10 minutos**. Ese margen recoge un asiento que se estaba guardando justo entonces.
   Llegarán algunas filas repetidas: se unen por `apunte_id` y no pasa nada.
3. **Únelos a tu tabla** por `apunte_id`.
4. **Después, aplica los borrados** (`/tombstones` con el mismo momento). Primero unir y luego borrar.
   - `fact_apuntes`: quita todas las filas con ese `asiento_id` (viene en `record_id`).
   - `empresa`: quita todo lo de esa empresa. Si sigue en `dim_empresa`, es que volvió a publicarse: haz con ella una carga completa.
5. **Una empresa que no tenías** necesita una carga completa: sus asientos son anteriores a tu marca.
6. **Comprueba** con `/control`: el número de apuntes, el debe y el haber tienen que ser los tuyos.
7. Si todo cuadra, guarda la marca nueva. Si no, no la guardes y la próxima carga repetirá el tramo.

Los borrados se guardan **400 días**. Con una marca más antigua, la API contesta `bad_params` y toca una carga completa.

> Un asiento contabilizado no se cambia: se anula con otro asiento, que llega como apuntes nuevos. Solo desaparece si se borra la empresa, o si se deshace un cierre o un caso.

### En un cuaderno de Microsoft Fabric
La clave **no se escribe en el cuaderno**. Guárdala en Azure Key Vault y léela al ejecutar.

```python
import time, requests
from datetime import datetime, timedelta

# KEY = notebookutils.credentials.getSecret("https://TU-ALMACEN.vault.azure.net/", "merp-export")
URL = "https://minierp-6ty.pages.dev/api/export/v1/"

def get(path="", **params):
    for _ in range(5):
        r = requests.get(URL + path, params=params, headers={"Authorization": f"Bearer {KEY}"}, timeout=60)
        if r.status_code not in (429, 503, 504):
            break
        time.sleep(int(r.headers.get("Retry-After", 5)))
    if not r.ok:
        raise RuntimeError(f"{path}: {r.status_code} {r.json().get('error')}")
    return r.json()

def rows(path, **params):
    out, cursor = [], None
    while True:
        page = get(path, limit=5000, **params, **({"cursor": cursor} if cursor else {}))
        out += page["rows"]
        cursor = page["next_cursor"]
        if not cursor:
            return out

def margin(mark):
    return (datetime.fromisoformat(mark.replace("Z", "+00:00")) - timedelta(minutes=10)).strftime("%Y-%m-%dT%H:%M:%SZ")

# Carga completa de una empresa, y su comprobación
mark = get()["generated_at"]
company = rows("dim_empresa")[0]["empresa_id"]
entries = {a["apunte_id"]: a for a in rows("fact_apuntes", company_id=company)}

# La siguiente vez: lo nuevo, y después lo borrado
since = margin(mark)
entries.update({a["apunte_id"]: a for a in rows("fact_apuntes", company_id=company, modified_since=since)})
gone = rows("tombstones", since=since)
deleted = {g["record_id"] for g in gone if g["entity"] == "fact_apuntes"}
entries = {k: a for k, a in entries.items() if a["asiento_id"] not in deleted}

for year in {a["ejercicio"] for a in entries.values()}:
    control = get("control", company_id=company, year=year)["apuntes"]
    mine = [a for a in entries.values() if a["ejercicio"] == year]
    assert len(mine) == control["filas"], (year, len(mine), control)
    assert round(sum(a["debe"] for a in mine), 2) == control["debe"], (year, control)
```
Las tablas del Lakehouse y el resto del informe llegan en la v1.13.0.

---

## Parte E · Mantenimiento

- **Cada trimestre:** mira las claves con `erp.export_keys_list()`, revoca las que no uses y repasa el registro ([lista de seguridad](../seguridad-supabase.md)).
- **Si aparece `gateway_unavailable`:** la sesión se anuló (alguien pulsó «Salir» con ese usuario o se cambió su contraseña). Repite la parte A, pasos 3 y 4, y borra la entrada
  `access_token` del KV.
- **Si crees que alguien tiene una clave:** revócala. Deja de valer al momento.
- **Si crees que alguien tiene la sesión de la pasarela:** en el SQL Editor, `delete from auth.sessions where user_id in (select user_id from erp.api_gateways);`, cambia la contraseña y repite
  la parte A, pasos 3 y 4. Sin una clave de exportación, esa sesión no lee nada por la API.
- **Apagar la API entera:** `delete from erp.api_gateways where true;`. Todas las llamadas contestarán `not_gateway`.
