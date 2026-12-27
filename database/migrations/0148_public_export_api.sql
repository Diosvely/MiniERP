-- =====================================================================
-- 0148 · API PÚBLICA DE EXPORTACIÓN, solo lectura · v1.12.0 (ADR 0123)
-- ---------------------------------------------------------------------
-- Diseño v1.12.0 de Diosvely (27-12-2026). Nada externo toca la base de datos: los datos salen por /api/export/v1/, una función de
-- Cloudflare que llama a las cuatro puertas de este archivo.
--   · DOBLE LLAVE: responde solo si llama el usuario pasarela (erp.api_gateways) Y trae una clave de exportación válida.
--   · LAS CLAVES (erp.export_keys): solo se guarda su huella SHA-256. Con permisos, caducidad, revocables y con registro de cada uso.
--   · EL CONTRATO (erp.export_contract): qué entidades y qué columnas salen, y en qué orden. Lo que no está ahí no sale.
--   · CARGA INCREMENTAL de los apuntes, con el registro de borrados (erp.export_tombstones). Lo demás es una foto.
--   · Solo empresas demo, nunca temporales (bi.demo_companies). No crea asientos.
-- Las puertas devuelven los errores como {"error": "código"} y no con una excepción: una excepción desharía también la línea del registro.
-- Las claves se crean y se revocan desde el SQL Editor. Nada para anon. Re-ejecutable. Pruebas: fase 132.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Tablas: con RLS y sin políticas ni permisos. Nadie las lee desde la web
-- ---------------------------------------------------------------------
create table if not exists erp.api_gateways (
  user_id     uuid primary key references auth.users(id) on delete cascade,
  label       text not null,
  created_at  timestamptz not null default now()
);
create table if not exists erp.export_keys (
  id               uuid primary key default gen_random_uuid(),
  label            text not null,
  key_prefix       text not null unique,
  key_hash         bytea not null,
  entities         text[] not null check (cardinality(entities) > 0),
  company_ids      uuid[] check (cardinality(company_ids) > 0),   -- null = todas las demo
  rate_per_minute  int not null default 60 check (rate_per_minute > 0),
  expires_at       timestamptz not null,
  revoked_at       timestamptz,
  created_at       timestamptz not null default now(),
  last_used_at     timestamptz
);
create table if not exists erp.export_contract (
  entity           text primary key,
  sort             int not null,
  version          int not null default 1,
  source_view      text not null,          -- la vista que se lee
  source_function  text,                   -- si la vista calcula todas las demo, la misma cuenta para una empresa y un ejercicio
  columns          text[] not null,
  key_columns      text[] not null,
  scope            text not null check (scope in ('global', 'empresas', 'empresa', 'empresa_ejercicio')),
  mode             text not null check (mode in ('foto', 'incremental')),
  description      text not null,
  description_en   text not null,
  check (key_columns <@ columns)
);
create table if not exists erp.export_tombstones (
  seq         bigint generated always as identity primary key,
  entity      text not null,
  company_id  uuid not null,               -- sin clave ajena: la empresa puede no existir ya
  record_id   uuid not null,
  deleted_at  timestamptz not null default now()
);
create index if not exists export_tombstones_deleted on erp.export_tombstones (deleted_at);
create table if not exists erp.export_log (
  seq         bigint generated always as identity primary key,
  key_id      uuid references erp.export_keys(id),
  endpoint    text not null,
  entity      text,
  company_id  uuid,
  rows        int not null default 0,
  status      text not null,
  called_at   timestamptz not null default now()
);
create index if not exists export_log_key_called on erp.export_log (key_id, called_at);
create index if not exists export_log_called on erp.export_log (called_at);
create index if not exists journal_entries_company_posted on erp.journal_entries (company_id, posted_at);

comment on table erp.api_gateways is 'Supabase users allowed to act as the gateway of the export API (v1.12.0).';
comment on table erp.export_keys is 'Export API keys: prefix and SHA-256 hash only, never the key itself (v1.12.0).';
comment on table erp.export_contract is 'Export API contract v1: entities, columns in order, cursor order, scope and load mode (v1.12.0).';
comment on table erp.export_tombstones is 'What no longer exists, for incremental loads: posted entries (fact_apuntes) and companies (empresa) (v1.12.0).';
comment on table erp.export_log is 'One line per call to the export API, good or bad (v1.12.0).';

alter table erp.api_gateways      enable row level security;
alter table erp.export_keys       enable row level security;
alter table erp.export_contract   enable row level security;
alter table erp.export_tombstones enable row level security;
alter table erp.export_log        enable row level security;
revoke all on erp.api_gateways, erp.export_keys, erp.export_contract, erp.export_tombstones, erp.export_log from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 2) Lo que se lee
-- ---------------------------------------------------------------------
create or replace view bi.dim_ejercicio as
select fy.company_id as empresa_id, fy.year::int as ejercicio, fy.starting_date as fecha_inicio, fy.ending_date as fecha_fin,
       case fy.status when 'closed' then 'cerrado' else 'abierto' end as estado
from erp.fiscal_years fy
where fy.company_id in (select bi.demo_companies());
comment on view bi.dim_ejercicio is 'Fiscal years of the demo companies, with their dates and status (v1.12.0).';

-- Los apuntes de bi.fact_apuntes con el momento en que se registró su asiento. bi.fact_apuntes no cambia (la lee Power BI).
-- Un asiento registrado no se puede modificar (erp.tg_entry_validate y erp.tg_line_validate, 0004): posted_at basta para la carga incremental.
create or replace view erp.v_export_apuntes with (security_invoker = true) as
select a.apunte_id, a.empresa_id, a.asiento_id, a.ejercicio, a.numero, a.fecha, a.tipo_asiento, a.concepto, a.documento, a.cuenta_id,
       a.debe, a.haber, a.importe, e.posted_at as registrado_en
from bi.fact_apuntes a
join erp.journal_entries e on e.id = a.asiento_id and e.company_id = a.empresa_id;
comment on view erp.v_export_apuntes is 'bi.fact_apuntes plus registrado_en (posted_at), only for the export API (v1.12.0).';

-- Las vistas de flujos y de control calculan TODAS las demo antes de filtrar. Aquí, la misma cuenta para una empresa y un ejercicio.
-- Las vistas que lee Power BI no cambian; la fase 132 comprueba que las dos dan lo mismo.
create or replace function bi.f_flujos(p_company uuid, p_year int)
returns table (empresa_id uuid, ejercicio int, estado text, clave_hoja text, subcuenta text, nombre text, importe numeric)
language sql stable security definer set search_path = erp, public set jit = off as $$
  select fy.company_id, fy.year, x.estado, x.estado || '|' || d.line_code, d.account_no, d.account_name, d.amount
  from erp.fiscal_years fy
  cross join (values ('indirect', 'efe_indirecto'), ('direct', 'efe_directo')) x(metodo, estado)
  cross join lateral erp.cf_detail(fy.company_id, fy.year, x.metodo) d
  where fy.company_id = p_company and fy.year = p_year and fy.company_id in (select bi.demo_companies()) and d.amount <> 0;
$$;

create or replace function bi.f_control_estados(p_company uuid, p_year int)
returns table (empresa_id uuid, ejercicio int, fecha date, estado text, clave_linea text, importe numeric, numerador numeric, denominador numeric)
language sql stable security definer set search_path = erp, public set jit = off as $$
  with fy as (
    select fy.company_id, fy.year, fy.starting_date, fy.ending_date
    from erp.fiscal_years fy where fy.company_id = p_company and fy.year = p_year and fy.company_id in (select bi.demo_companies())
  ), meses as (
    select fy.company_id, fy.year, array_agg(least((date_trunc('month', m) + interval '1 month - 1 day')::date, fy.ending_date) order by m) as fines
    from fy, generate_series(date_trunc('month', fy.starting_date), fy.ending_date, interval '1 month') m
    group by 1, 2
  ), cf as (
    select fy.company_id, fy.year, fy.ending_date, x.estado, d.line_code, sum(d.amount) as amount
    from fy
    cross join (values ('indirect', 'efe_indirecto'), ('direct', 'efe_directo')) x(metodo, estado)
    cross join lateral erp.cf_detail(fy.company_id, fy.year, x.metodo) d
    group by 1, 2, 3, 4, 5
  )
  select m.company_id, m.year, a.at, s.st, s.st || '|' || a.code, a.amount, null::numeric, null::numeric
  from meses m
  cross join (values ('balance'), ('pyg')) s(st)
  cross join lateral erp.fs_amounts_at(m.company_id, m.year, s.st, m.fines) a
  union all
  select cf.company_id, cf.year, cf.ending_date, cf.estado, p.clave_linea, sum(cf.amount), null, null
  from cf join bi.puente_linea p on p.clave_hoja = cf.estado || '|' || cf.line_code
  group by 1, 2, 3, 4, 5
  union all
  select fy.company_id, fy.year, fy.ending_date, 'ratio', 'ratio|' || r.code,
         case when r.den is null then r.num when r.den <> 0 then round(r.num / r.den, 4) end, r.num, r.den
  from fy cross join lateral erp.ratio_parts(fy.company_id, fy.year) r;
$$;

create or replace function bi.f_control_tablero(p_company uuid, p_year int)
returns table (empresa_id uuid, ejercicio int, fecha date, codigo text, valor numeric)
language sql stable security definer set search_path = erp, public set jit = off as $$
  with meses as (
    select fy.company_id, fy.year,
           array_agg(least((date_trunc('month', m) + interval '1 month - 1 day')::date, fy.ending_date) order by m) as fines
    from erp.fiscal_years fy, generate_series(date_trunc('month', fy.starting_date), fy.ending_date, interval '1 month') m
    where fy.company_id = p_company and fy.year = p_year and fy.company_id in (select bi.demo_companies())
    group by fy.company_id, fy.year
  )
  select m.company_id, m.year, v.at, k.key, (k.value #>> '{}')::numeric
  from meses m
  cross join lateral erp.dash_metric_values(m.company_id, m.year, m.fines) v
  cross join lateral jsonb_each(v.v) k
  where jsonb_typeof(k.value) = 'number';
$$;

create or replace function bi.f_control_saldos_reves(p_company uuid, p_year int)
returns table (empresa_id uuid, ejercicio int, fecha date, subcuenta text, nombre text, saldo numeric, deberia_ser text, gravedad text)
language sql stable security definer set search_path = erp, public set jit = off as $$
  with meses as (
    select fy.company_id, fy.year, least((date_trunc('month', m) + interval '1 month - 1 day')::date, fy.ending_date) as fin_mes
    from erp.fiscal_years fy, generate_series(date_trunc('month', fy.starting_date), fy.ending_date, interval '1 month') m
    where fy.company_id = p_company and fy.year = p_year and fy.company_id in (select bi.demo_companies())
  )
  select m.company_id, m.year, m.fin_mes, a.account_no, a.name, a.balance, a.expected, a.severity
  from meses m
  cross join lateral erp.balance_anomalies(m.company_id, m.year, null, m.fin_mes, false) a;
$$;

revoke all on bi.dim_ejercicio from public, anon, authenticated;
revoke all on erp.v_export_apuntes from public, anon, authenticated;
revoke all on function bi.f_flujos(uuid, int), bi.f_control_estados(uuid, int), bi.f_control_tablero(uuid, int), bi.f_control_saldos_reves(uuid, int)
  from public, anon, authenticated;
grant select on bi.dim_ejercicio to powerbi_reader;
grant execute on function bi.f_flujos(uuid, int), bi.f_control_estados(uuid, int), bi.f_control_tablero(uuid, int), bi.f_control_saldos_reves(uuid, int)
  to powerbi_reader;

-- ---------------------------------------------------------------------
-- 3) El contrato v1. Añadir una entidad, o una columna al final, no rompe a nadie. Quitar, renombrar o cambiar una columna exige v2
-- ---------------------------------------------------------------------
insert into erp.export_contract (sort, entity, source_view, source_function, scope, mode, key_columns, columns, description, description_en) values
 (10, 'dim_empresa', 'bi.dim_empresa', null, 'empresas', 'foto', '{empresa_id}',
  '{empresa_id,empresa,territorio,impuesto,sector,digitos_subcuenta}', 'Las empresas demo.', 'Demo companies.'),
 (20, 'dim_ejercicio', 'bi.dim_ejercicio', null, 'empresas', 'foto', '{empresa_id,ejercicio}',
  '{empresa_id,ejercicio,fecha_inicio,fecha_fin,estado}', 'Los ejercicios de cada empresa.', 'Fiscal years of each company.'),
 (30, 'dim_cuenta', 'bi.dim_cuenta', null, 'empresa', 'foto', '{cuenta_id}',
  '{cuenta_id,empresa_id,subcuenta,nombre,nombre_en,cuenta_pgc,nombre_cuenta_pgc,subgrupo,nombre_subgrupo,grupo,nombre_grupo}',
  'Las subcuentas, con su cuenta, subgrupo y grupo del PGC.', 'Posting accounts with their PGC account, subgroup and group.'),
 (40, 'dim_fecha', 'bi.dim_fecha', null, 'global', 'foto', '{fecha}',
  '{fecha,anio,trimestre,mes,nombre_mes,anio_mes,fin_mes,es_fin_mes}', 'El calendario de los ejercicios de las demo.', 'Calendar of the fiscal years of the demo companies.'),
 (50, 'dim_linea', 'bi.dim_linea', null, 'global', 'foto', '{clave_linea}',
  '{clave_linea,estado,codigo,clave_padre,orden,nivel,texto,texto_en,es_total,lado,orden_informe}',
  'Las líneas de los estados: balance, PyG y flujos.', 'Lines of the statements: balance sheet, income statement and cash flows.'),
 (60, 'puente_linea', 'bi.puente_linea', null, 'global', 'foto', '{clave_linea,clave_hoja}',
  '{clave_linea,clave_hoja,estado}', 'Qué líneas de detalle suma cada línea.', 'Which leaf lines each line adds up.'),
 (70, 'dim_ratio', 'bi.dim_ratio', null, 'global', 'foto', '{ratio}',
  '{ratio,grupo,orden,nombre,nombre_en,formula,formula_en,unidad,referencia_min,referencia_max,ayuda,primera_entrega}',
  'Los ratios, con su fórmula y su referencia.', 'Ratios with their formula and reference range.'),
 (80, 'fact_apuntes', 'erp.v_export_apuntes', null, 'empresa', 'incremental', '{registrado_en,apunte_id}',
  '{apunte_id,empresa_id,asiento_id,ejercicio,numero,fecha,tipo_asiento,concepto,documento,cuenta_id,debe,haber,importe,registrado_en}',
  'Los apuntes de los asientos registrados, con el momento del registro.', 'Lines of the posted entries, with the time they were posted.'),
 (90, 'fact_saldos_mes', 'bi.fact_saldos_mes', null, 'empresa_ejercicio', 'foto', '{fin_mes,estado,subcuenta}',
  '{empresa_id,ejercicio,fin_mes,cuenta_id,subcuenta,estado,clave_hoja,saldo,importe}',
  'El saldo de cada subcuenta a cada fin de mes, con su línea del estado.', 'Balance of each account at each month end, with its statement line.'),
 (100, 'fact_flujos', 'bi.fact_flujos', 'bi.f_flujos', 'empresa_ejercicio', 'foto', '{estado,clave_hoja,subcuenta}',
  '{empresa_id,ejercicio,estado,clave_hoja,subcuenta,nombre,importe}', 'Los flujos de efectivo del ejercicio, ya clasificados.', 'Cash flows of the year, already classified.'),
 (110, 'control_estados', 'bi.control_estados', 'bi.f_control_estados', 'empresa_ejercicio', 'foto', '{fecha,estado,clave_linea}',
  '{empresa_id,ejercicio,fecha,estado,clave_linea,importe,numerador,denominador}',
  'Las cifras que enseña el ERP: estados a cada fin de mes, y flujos y ratios del ejercicio.', 'What the ERP shows: statements at each month end, cash flows and ratios of the year.'),
 (120, 'control_tablero', 'bi.control_tablero', 'bi.f_control_tablero', 'empresa_ejercicio', 'foto', '{fecha,codigo}',
  '{empresa_id,ejercicio,fecha,codigo,valor}', 'Las cifras del resumen de dirección a cada fin de mes.', 'Figures of the management summary at each month end.'),
 (130, 'control_saldos_reves', 'bi.control_saldos_reves', 'bi.f_control_saldos_reves', 'empresa_ejercicio', 'foto', '{fecha,subcuenta}',
  '{empresa_id,ejercicio,fecha,subcuenta,nombre,saldo,deberia_ser,gravedad}',
  'Las subcuentas con el saldo contrario a su naturaleza a cada fin de mes.', 'Accounts with a balance against their nature at each month end.')
on conflict (entity) do update set sort = excluded.sort, version = excluded.version, source_view = excluded.source_view, source_function = excluded.source_function,
  scope = excluded.scope, mode = excluded.mode, key_columns = excluded.key_columns, columns = excluded.columns,
  description = excluded.description, description_en = excluded.description_en;

-- ---------------------------------------------------------------------
-- 4) Las claves: solo desde el SQL Editor
-- ---------------------------------------------------------------------
-- Devuelve la clave en claro UNA vez. (En Supabase, gen_random_bytes está en el esquema extensions)
create or replace function erp.export_key_create(p_label text, p_entities text[], p_company_ids uuid[] default null, p_days int default 90)
returns text language plpgsql set search_path = erp, public, extensions as $$
declare v_prefix text; v_key text; v_bad text; v_entities text[];
begin
  if nullif(btrim(p_label), '') is null then raise exception 'Give the key a label'; end if;
  if p_days is null or p_days not between 1 and 365 then raise exception 'The key lasts from 1 to 365 days'; end if;
  select array_agg(distinct x) into v_entities from unnest(p_entities) x;
  if v_entities is null then raise exception 'Choose at least one entity'; end if;
  select string_agg(coalesce(x, 'null'), ', ') into v_bad from unnest(v_entities) x where not exists (select 1 from erp.export_contract c where c.entity = x);
  if v_bad is not null then raise exception 'Not in the export contract: %', v_bad; end if;
  if p_company_ids is not null then
    if cardinality(p_company_ids) = 0 then raise exception 'Choose at least one company, or null for every demo company'; end if;
    select string_agg(coalesce(x::text, 'null'), ', ') into v_bad from unnest(p_company_ids) x where x is null or x not in (select bi.demo_companies());
    if v_bad is not null then raise exception 'Not a demo company: %', v_bad; end if;
  end if;
  v_prefix := encode(gen_random_bytes(4), 'hex');
  v_key := 'merp_' || v_prefix || '_' || translate(encode(gen_random_bytes(24), 'base64'), '+/', '-_');   -- 24 bytes = 32 caracteres, sin relleno
  insert into erp.export_keys (label, key_prefix, key_hash, entities, company_ids, expires_at)
  values (btrim(p_label), v_prefix, sha256(convert_to(v_key, 'UTF8')), v_entities, p_company_ids, now() + make_interval(days => p_days));
  return v_key;
end $$;

create or replace function erp.export_key_revoke(p_prefix text)
returns void language plpgsql set search_path = erp, public as $$
begin
  update erp.export_keys set revoked_at = now() where key_prefix = p_prefix and revoked_at is null;
  if not found then raise exception 'There is no active key with the prefix %', p_prefix; end if;
end $$;

create or replace function erp.export_keys_list()
returns table (key_prefix text, label text, status text, entities text[], company_ids uuid[], rate_per_minute int, expires_at timestamptz, revoked_at timestamptz,
               last_used_at timestamptz, calls_30_days bigint)
language sql stable set search_path = erp, public as $$
  select k.key_prefix, k.label, case when k.revoked_at is not null then 'revoked' when k.expires_at <= now() then 'expired' else 'active' end,
         k.entities, k.company_ids, k.rate_per_minute, k.expires_at, k.revoked_at, k.last_used_at,
         (select count(*) from erp.export_log l where l.key_id = k.id and l.called_at > now() - interval '30 days')
  from erp.export_keys k order by k.created_at desc;
$$;

-- Lo que tiene más de 400 días: los borrados y el registro de llamadas
create or replace function erp.export_cleanup()
returns int language plpgsql security definer set search_path = erp, public as $$
declare a int; b int;
begin
  delete from erp.export_tombstones where deleted_at < now() - interval '400 days';
  get diagnostics a = row_count;
  delete from erp.export_log where called_at < now() - interval '400 days';
  get diagnostics b = row_count;
  return a + b;
end $$;

-- ---------------------------------------------------------------------
-- 5) Por dentro: quién llama, con qué clave y a qué
-- ---------------------------------------------------------------------
create or replace function erp.export_log_add(p_key uuid, p_endpoint text, p_entity text, p_company uuid, p_status text, p_rows int default 0)
returns void language plpgsql security definer set search_path = erp, public as $$
begin
  -- lo que se rechaza sin clave, o por ir demasiado deprisa, se apunta como mucho 60 veces por minuto: el registro no se puede inundar
  if (p_key is null or p_status = 'rate_limited')
     and (select count(*) from (select 1 from erp.export_log l where l.key_id is not distinct from p_key and l.called_at > now() - interval '1 minute'
                                  and (p_key is null or l.status = 'rate_limited') limit 60) x) >= 60 then return; end if;
  insert into erp.export_log (key_id, endpoint, entity, company_id, rows, status) values (p_key, p_endpoint, left(p_entity, 60), p_company, coalesce(p_rows, 0), p_status);
end $$;

-- Los pasos 1 a 5: pasarela, clave, límite por minuto, entidad y empresa. Si algo falla, lo apunta y devuelve su código.
create or replace function erp.export_authorize(p_key text, p_endpoint text, p_entity text default null, p_company uuid default null)
returns table (key_id uuid, error text, companies uuid[], entities text[])
language plpgsql security definer set search_path = erp, public as $$
declare k erp.export_keys; v_error text;
begin
  if not exists (select 1 from erp.api_gateways g where g.user_id = auth.uid()) then
    perform erp.export_log_add(null, p_endpoint, null, null, 'not_gateway');   -- de quien no es la pasarela no se guarda nada de lo que manda
    return query select null::uuid, 'not_gateway', null::uuid[], null::text[]; return;
  end if;
  if p_key ~ '^merp_[0-9a-f]{8}_[A-Za-z0-9_-]{32}$' then
    select * into k from erp.export_keys x where x.key_prefix = substr(p_key, 6, 8) and x.key_hash = sha256(convert_to(p_key, 'UTF8'));
  end if;
  if k.id is null or k.revoked_at is not null or k.expires_at <= now() then v_error := 'invalid_key';
  elsif (select count(*) from erp.export_log l where l.key_id = k.id and l.called_at > now() - interval '1 minute' and l.status <> 'rate_limited') >= k.rate_per_minute then v_error := 'rate_limited';
  elsif p_entity is not null and not exists (select 1 from erp.export_contract c where c.entity = p_entity) then v_error := 'unknown_entity';
  elsif p_entity is not null and not p_entity = any (k.entities) then v_error := 'entity_denied';
  elsif p_company is not null and (p_company not in (select bi.demo_companies()) or not (k.company_ids is null or p_company = any (k.company_ids))) then v_error := 'company_denied';
  end if;
  if v_error is not null then perform erp.export_log_add(k.id, p_endpoint, p_entity, p_company, v_error);
  elsif k.last_used_at is null or k.last_used_at < now() - interval '1 minute' then
    update erp.export_keys set last_used_at = now() where id = k.id;
  end if;
  return query select k.id, v_error, array(select d from bi.demo_companies() d where k.company_ids is null or d = any (k.company_ids)), k.entities;
end $$;

-- La hora de la base de datos, en UTC y acabada en Z: la marca que guarda quien descarga (un «+00:00» en una dirección se lee como un espacio)
create or replace function erp.export_now()
returns text language sql stable set search_path = erp, public as $$ select to_char(now() at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'); $$;

-- El cursor: base64url de {"q": huella de la consulta, "k": {columna: valor de la última fila}}
create or replace function erp.export_cursor(p_query text, p_keys jsonb)
returns text language sql immutable set search_path = erp, public as $$
  select translate(encode(convert_to(jsonb_build_object('q', md5(p_query), 'k', p_keys)::text, 'UTF8'), 'base64'), E'+/=\n', '-_');
$$;
create or replace function erp.export_cursor_read(p_query text, p_cursor text)
returns jsonb language plpgsql immutable set search_path = erp, public as $$
declare j jsonb;
begin
  if length(p_cursor) > 2000 then return null; end if;
  j := convert_from(decode(rpad(translate(p_cursor, '-_', '+/'), (length(p_cursor) + 3) / 4 * 4, '='), 'base64'), 'UTF8')::jsonb;
  if j->>'q' is distinct from md5(p_query) or jsonb_typeof(j->'k') is distinct from 'object' then return null; end if;
  return j->'k';
exception when others then return null;
end $$;

-- ---------------------------------------------------------------------
-- 6) Las cuatro puertas
-- ---------------------------------------------------------------------
create or replace function erp.export_catalog(p_key text)
returns json language plpgsql security definer set search_path = erp, public set jit = off as $$
declare a record; v json; n int;
begin
  select * into a from erp.export_authorize(p_key, 'catalog');
  if a.error is not null then return json_build_object('error', a.error); end if;
  select json_agg(json_build_object('entity', c.entity, 'version', c.version, 'scope', c.scope, 'mode', c.mode, 'columns', c.columns, 'key_columns', c.key_columns,
           'description', c.description, 'description_en', c.description_en) order by c.sort), count(*) into v, n
  from erp.export_contract c where c.entity = any (a.entities);
  perform erp.export_log_add(a.key_id, 'catalog', null, null, 'ok', n);
  return json_build_object('generated_at', erp.export_now(), 'count', n, 'rows', coalesce(v, '[]'::json));
end $$;

create or replace function erp.export_page(p_key text, p_entity text, p_company uuid default null, p_year int default null, p_cursor text default null,
                                           p_limit int default 1000, p_modified_since timestamptz default null)
returns json language plpgsql security definer set search_path = erp, public set jit = off as $$
declare a record; c erp.export_contract; v_error text; v_query text; v_after jsonb; v_from text; v_type text; v_cols text; v_keys text; v_where text[] := '{}';
  v_rows json[]; v_more boolean; v_n int; v_next text;
begin
  select * into a from erp.export_authorize(p_key, 'page', coalesce(p_entity, ''), p_company);
  if a.error is not null then return json_build_object('error', a.error); end if;
  select * into c from erp.export_contract x where x.entity = p_entity;

  if p_limit is null or p_limit not between 1 and 5000 then v_error := 'bad_limit';
  elsif (c.scope = 'global' and p_company is not null) or (c.scope in ('empresa', 'empresa_ejercicio') and p_company is null)
     or (c.scope = 'empresa_ejercicio' and p_year is null)
     or (p_year is not null and not (c.scope = 'empresa_ejercicio' or (c.scope = 'empresa' and 'ejercicio' = any (c.columns))))
     or (p_modified_since is not null and c.mode <> 'incremental') then v_error := 'bad_params';
  end if;
  -- la vista y las columnas salen del contrato, nunca de la petición
  v_type := format('%I.%I', split_part(c.source_view, '.', 1), split_part(c.source_view, '.', 2));
  v_query := concat_ws('|', c.entity, c.version, coalesce(p_company::text, '-'), coalesce(p_year::text, '-'), coalesce(extract(epoch from p_modified_since)::text, '-'));
  if v_error is null and p_cursor is not null then
    v_after := erp.export_cursor_read(v_query, p_cursor);
    begin   -- todas las columnas del cursor, y con su tipo
      if v_after is null or exists (select 1 from unnest(c.key_columns) k where v_after->>k is null) then v_error := 'bad_cursor';
      else execute format('select 1 from jsonb_populate_record(null::%s, $1)', v_type) using v_after; end if;
    exception when others then v_error := 'bad_cursor';
    end;
  end if;
  if v_error is not null then
    perform erp.export_log_add(a.key_id, 'page', p_entity, p_company, v_error);
    return json_build_object('error', v_error);
  end if;

  select string_agg(format('t.%I', x), ', ' order by n) into v_cols from unnest(c.columns) with ordinality u(x, n);
  select string_agg(format('t.%I', x), ', ' order by n) into v_keys from unnest(c.key_columns) with ordinality u(x, n);
  v_from := case when c.source_function is null then v_type
                 else format('%I.%I($1, $2)', split_part(c.source_function, '.', 1), split_part(c.source_function, '.', 2)) end;
  if c.scope = 'empresas' then v_where := v_where || 't.empresa_id = any ($3)'::text; end if;
  if p_company is not null then v_where := v_where || 't.empresa_id = $1'::text; end if;
  if p_year is not null then v_where := v_where || 't.ejercicio = $2'::text; end if;
  if p_modified_since is not null then v_where := v_where || 't.registrado_en >= $4'::text; end if;
  if v_after is not null then
    v_where := v_where || format('(%s) > (select %s from jsonb_populate_record(null::%s, $5) t)', v_keys, v_keys, v_type);
  end if;
  -- una fila de más dice si hay otra página
  execute format('select array_agg(row_to_json(q)) from (select %s from %s t %s order by %s limit $6) q', v_cols, v_from,
                 case when cardinality(v_where) > 0 then 'where ' || array_to_string(v_where, ' and ') else '' end, v_keys)
    into v_rows using p_company, p_year, a.companies, p_modified_since, v_after, p_limit + 1;
  v_n := coalesce(cardinality(v_rows), 0);
  v_more := v_n > p_limit;
  if v_more then
    v_n := p_limit; v_rows := v_rows[1:p_limit];
    v_next := erp.export_cursor(v_query, (select jsonb_object_agg(k, v_rows[p_limit]->>k) from unnest(c.key_columns) k));
  end if;
  perform erp.export_log_add(a.key_id, 'page', p_entity, p_company, 'ok', v_n);
  return json_build_object('entity', c.entity, 'company_id', p_company, 'year', p_year, 'generated_at', erp.export_now(), 'count', v_n, 'next_cursor', v_next,
    'rows', coalesce(array_to_json(v_rows), '[]'::json));
end $$;

-- Lo que ya no existe desde una fecha. Antes de 400 días no se sabe (el registro se limpia): toca la carga completa
create or replace function erp.export_tombstones_page(p_key text, p_since timestamptz, p_cursor text default null, p_limit int default 1000)
returns json language plpgsql security definer set search_path = erp, public set jit = off as $$
declare a record; v_error text; v_after bigint; v_query text; v_rows json; v_n int; v_last bigint; v_next text; k uuid[];
begin
  select * into a from erp.export_authorize(p_key, 'tombstones');
  if a.error is not null then return json_build_object('error', a.error); end if;
  -- los permisos de la clave, no las demo de hoy: una empresa que dejó de ser demo tiene que salir aquí
  select x.company_ids into k from erp.export_keys x where x.id = a.key_id;
  v_query := concat_ws('|', 'tombstones', extract(epoch from p_since)::text);
  if p_limit is null or p_limit not between 1 and 5000 then v_error := 'bad_limit';
  elsif p_since is null or p_since < now() - interval '400 days' then v_error := 'bad_params';
  elsif p_cursor is not null then
    begin v_after := (erp.export_cursor_read(v_query, p_cursor)->>'seq')::bigint; exception when others then v_after := null; end;
    if v_after is null then v_error := 'bad_cursor'; end if;
  end if;
  if v_error is not null then
    perform erp.export_log_add(a.key_id, 'tombstones', null, null, v_error);
    return json_build_object('error', v_error);
  end if;
  select json_agg(json_build_object('entity', q.entity, 'empresa_id', q.company_id, 'record_id', q.record_id, 'deleted_at', q.deleted_at) order by q.seq) filter (where q.n <= p_limit),
         count(*) filter (where q.n <= p_limit), max(q.seq) filter (where q.n <= p_limit), case when count(*) > p_limit then 'more' end
    into v_rows, v_n, v_last, v_next
  from (select t.*, row_number() over (order by t.seq) as n from erp.export_tombstones t
        where t.deleted_at >= p_since and t.seq > coalesce(v_after, 0) and (k is null or t.company_id = any (k)) and (t.entity = 'empresa' or t.entity = any (a.entities))
        order by t.seq limit p_limit + 1) q;
  if v_next is not null then v_next := erp.export_cursor(v_query, jsonb_build_object('seq', v_last)); end if;
  perform erp.export_log_add(a.key_id, 'tombstones', null, null, 'ok', v_n);
  return json_build_object('entity', 'tombstones', 'generated_at', erp.export_now(), 'count', v_n, 'next_cursor', v_next, 'rows', coalesce(v_rows, '[]'::json));
end $$;

-- Los totales para comprobar lo descargado. Pide permiso sobre control_estados
create or replace function erp.export_control(p_key text, p_company uuid, p_year int)
returns json language plpgsql security definer set search_path = erp, public set jit = off as $$
declare a record; v_error text; ap record; v_est json; n_est int; n_sal int; n_flu int;
begin
  select * into a from erp.export_authorize(p_key, 'control', 'control_estados', p_company);
  if a.error is not null then return json_build_object('error', a.error); end if;
  if p_company is null or p_year is null then
    perform erp.export_log_add(a.key_id, 'control', 'control_estados', p_company, 'bad_params');
    return json_build_object('error', 'bad_params');
  end if;
  select count(*) as n, coalesce(sum(f.debe), 0) as debe, coalesce(sum(f.haber), 0) as haber into ap
  from bi.fact_apuntes f where f.empresa_id = p_company and f.ejercicio = p_year;
  select count(*) into n_sal from bi.fact_saldos_mes f where f.empresa_id = p_company and f.ejercicio = p_year;
  select count(*) into n_flu from bi.f_flujos(p_company, p_year);
  with e as materialized (select * from bi.f_control_estados(p_company, p_year))
  select (select count(*) from e), (select json_agg(json_build_object('fecha', x.fecha, 'activo', x.activo, 'patrimonio_neto_y_pasivo', x.pnp, 'resultado', x.res) order by x.fecha)
          from (select e.fecha, max(e.importe) filter (where e.clave_linea = 'balance|ACT') as activo, max(e.importe) filter (where e.clave_linea = 'balance|PNP') as pnp,
                       max(e.importe) filter (where e.clave_linea = 'pyg|PD') as res
                from e where e.estado in ('balance', 'pyg') group by e.fecha) x)
    into n_est, v_est;
  perform erp.export_log_add(a.key_id, 'control', 'control_estados', p_company, 'ok', 1);
  return json_build_object('entity', 'control', 'company_id', p_company, 'year', p_year, 'generated_at', erp.export_now(),
    'apuntes', json_build_object('filas', ap.n, 'debe', ap.debe, 'haber', ap.haber, 'diferencia', ap.debe - ap.haber),
    'filas', json_build_object('fact_saldos_mes', n_sal, 'fact_flujos', n_flu, 'control_estados', n_est),
    'estados', coalesce(v_est, '[]'::json));
end $$;

-- ---------------------------------------------------------------------
-- 7) El registro de borrados. Un disparo por sentencia: borrar una empresa grande borra miles de asientos de una vez
-- ---------------------------------------------------------------------
create or replace function erp.tg_export_entries_deleted()
returns trigger language plpgsql security definer set search_path = erp, public as $$
begin
  insert into erp.export_tombstones (entity, company_id, record_id)
  select 'fact_apuntes', o.company_id, o.id from borrados o
  where o.status = 'posted' and o.company_id in (select bi.demo_companies());
  return null;
end $$;
drop trigger if exists export_entries_deleted on erp.journal_entries;
create trigger export_entries_deleted after delete on erp.journal_entries
  referencing old table as borrados for each statement execute function erp.tg_export_entries_deleted();

create or replace function erp.tg_export_company_gone()
returns trigger language plpgsql security definer set search_path = erp, public as $$
begin
  insert into erp.export_tombstones (entity, company_id, record_id) values ('empresa', old.id, old.id);
  return null;
end $$;
drop trigger if exists export_company_hidden on erp.companies;
create trigger export_company_hidden after update of is_demo, temporary on erp.companies
  for each row when (old.is_demo and not old.temporary and not (new.is_demo and not new.temporary)) execute function erp.tg_export_company_gone();
drop trigger if exists export_company_deleted on erp.companies;
create trigger export_company_deleted after delete on erp.companies
  for each row when (old.is_demo and not old.temporary) execute function erp.tg_export_company_gone();

-- ---------------------------------------------------------------------
-- 8) Permisos: las cuatro puertas, para una sesión (dentro comprueban que es la pasarela). Lo demás, para nadie
-- ---------------------------------------------------------------------
revoke all on function erp.export_key_create(text, text[], uuid[], int), erp.export_key_revoke(text), erp.export_keys_list(), erp.export_cleanup(),
  erp.export_log_add(uuid, text, text, uuid, text, int), erp.export_authorize(text, text, text, uuid), erp.export_now(), erp.export_cursor(text, jsonb), erp.export_cursor_read(text, text),
  erp.tg_export_entries_deleted(), erp.tg_export_company_gone(),
  erp.export_catalog(text), erp.export_page(text, text, uuid, int, text, int, timestamptz), erp.export_tombstones_page(text, timestamptz, text, int),
  erp.export_control(text, uuid, int) from public, anon, authenticated;
grant execute on function erp.export_catalog(text), erp.export_page(text, text, uuid, int, text, int, timestamptz),
  erp.export_tombstones_page(text, timestamptz, text, int), erp.export_control(text, uuid, int) to authenticated;

-- La limpieza, cada noche si hay pg_cron (como la de las temporales, 0072)
do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    if exists (select 1 from cron.job where jobname = 'erp-export-cleanup') then perform cron.unschedule('erp-export-cleanup'); end if;
    perform cron.schedule('erp-export-cleanup', '45 3 * * *', 'select erp.export_cleanup()');
  end if;
end $$;
