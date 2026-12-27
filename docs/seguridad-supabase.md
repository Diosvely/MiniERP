# Lista de comprobación: ajustes de seguridad de Supabase

Los ajustes del panel de Supabase no están en el código: hay que revisarlos a mano. Repasa esta lista después de
cada cambio de seguridad y, como mínimo, una vez al trimestre.

## Autenticación
- [ ] **Authentication → Sign In / Providers → Email:** «Confirm email» activado.
- [ ] **Authentication → Sign In / Providers:** «Allow anonymous sign-ins» activado (los invitados de la demo).
- [ ] **Contraseñas:** longitud mínima **8** (la misma que exige la web). «Leaked password protection» activada si el
  plan lo permite.
- [ ] **Authentication → Attack Protection:** CAPTCHA activado con **Turnstile** y su *Secret Key* (v0.28.0).
- [ ] **Authentication → Rate Limits:** valores por defecto o más bajos para registros, inicios de sesión y sesiones
  anónimas.
- [ ] **Authentication → URL Configuration:** «Site URL» y «Redirect URLs» solo con el dominio de Cloudflare Pages
  (y `http://localhost:5173` para desarrollo), sin comodines amplios.

## Base de datos
- [ ] **Database → Extensions:** `pg_cron` activado, y la tarea de limpieza en marcha:
  ```sql
  select jobname, schedule, active from cron.job;
  -- erp-cleanup-guests · 30 3 * * *    · true   (invitados de la demo)
  -- erp-temp-cleanup   · */15 * * * *  · true   (empresas temporales, v0.49.0)
  -- erp-export-cleanup · 45 3 * * *    · true   (borrados y registro de la API con más de 400 días, v1.12.0)
  ```
- [ ] Todas las migraciones aplicadas, hasta la última de `database/migrations/`.
- [ ] **`database/diagnostico-supabase.sql`** pasado en el SQL Editor después de cada versión: sin filas = la base de
  datos tiene todas las tablas y funciones del repositorio (v0.40.0).
- [ ] **Power BI (v0.50.0):** el usuario `powerbi_reader` solo lee el schema `bi` y su contraseña solo está en
  Supabase:
  ```sql
  select has_schema_privilege('powerbi_reader', 'erp', 'usage') as ve_erp;   -- debe ser false
  ```
- [ ] **Permisos (v0.58.0):** sin sesión (`anon`) no se ejecuta ninguna función del ERP. En Supabase, los permisos
  por defecto pueden dar alguno que en las pruebas locales no aparece:
  ```sql
  select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('erp', 'bi') and has_function_privilege('anon', p.oid, 'execute');   -- sin filas
  ```
  Si sale alguna, vuelve a ejecutar la migración 0085 (su último apartado los quita todos). Lo que puede hacer cada
  rol está en [`permisos.md`](permisos.md).
- [ ] **Advisors → Security Advisor:** sin avisos de nivel **ERROR** (RLS desactivada, funciones expuestas…).
- [ ] **Advisors → Performance Advisor:** sin *unindexed foreign keys* (la prueba de la fase 23 lo vigila en el código).

## Claves
- [ ] **Project Settings → API Keys:** la web usa solo la clave **publicable** (`sb_publishable_…`).
- [ ] La clave secreta o `service_role` **no** está en Cloudflare Pages, ni en el repositorio, ni en `.env.local`.
- [ ] La *Secret Key* de Turnstile solo está en Supabase.

## API de exportación (v1.12.0)
La guía completa está en [`api/GUIA.md`](api/GUIA.md).
- [ ] **La pasarela** es un usuario normal, solo para esto. No es el propietario ni tiene empresas:
  ```sql
  select g.label, u.email, (select count(*) from erp.company_users cu where cu.user_id = g.user_id) as empresas   -- una fila, con 0 empresas
  from erp.api_gateways g join auth.users u on u.id = g.user_id;
  ```
- [ ] **Cloudflare:** el binding `EXPORT_SESSION` solo está en el proyecto de Pages, y solo tú entras en ese KV. Dentro no hay contraseñas ni la clave `service_role`.
- [ ] **Las claves de exportación:** cada herramienta con la suya, y ninguna que no uses. Se revocan con `select erp.export_key_revoke('PREFIJO');`
  ```sql
  select key_prefix, label, status, expires_at, last_used_at, calls_30_days from erp.export_keys_list();
  ```
- [ ] **El registro:** ninguna llamada rara en los últimos 30 días.
  ```sql
  select l.status, k.label, l.entity, count(*), max(l.called_at) as ultima
  from erp.export_log l left join erp.export_keys k on k.id = l.key_id
  where l.called_at > now() - interval '30 days'
  group by 1, 2, 3 order by 4 desc;
  ```
  Muchos `not_gateway` o `invalid_key` son intentos de entrar. No sacan nada, pero conviene saberlo.
- [ ] La consulta de `anon` de arriba sigue **sin filas**: la API no le da ningún permiso.

## Revisión de titulares y demos
Desde la v0.29.1 solo el propietario puede nombrar titulares de los datos. Aun así, conviene revisar de vez en
cuando que no haya nada que no reconozcas:
```sql
-- Titulares de los datos: deben ser solo los que nombraste tú
select c.name, u.email, cu.role, cu.data_owner, cu.created_at
from erp.company_users cu
join erp.companies c on c.id = cu.company_id
join auth.users u on u.id = cu.user_id
where cu.data_owner
order by cu.created_at;

-- Empresas publicadas como demo: deben ser solo las que conoces
select c.name, c.data_credit, c.created_at, u.email as creada_por
from erp.companies c
left join auth.users u on u.id = c.created_by
where c.is_demo
order by c.created_at;
```
Si aparece algo que no reconoces, corrígelo desde el SQL Editor:
```sql
update erp.company_users set data_owner = false where company_id = '<id>' and user_id = '<id>';
update erp.companies set is_demo = false where id = '<id>';
```
