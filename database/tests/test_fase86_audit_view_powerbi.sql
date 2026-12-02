-- =====================================================================
-- PRUEBAS FASE 86 · Auditoría a la vista y el cuadre con Power BI (migración 0102 · v0.61.2 · ADR 0068)
-- ---------------------------------------------------------------------
-- Aprobado por Diosvely (02-12-2026). El diario pequeño de la fase 85 (la historia de La Brújula en cifras redondas):
-- existencias en −2.000 desde la regularización de junio. Se publica como demo; otra empresa queda privada.
-- Se comprueba:
--   · bi.control_tablero: las cifras del Resumen a cada fin de mes, iguales que el Balance y la PyG (prueba ácida,
--     ventas, variación de existencias); solo la empresa demo;
--   · bi.control_saldos_reves: los saldos al revés a cada fin de mes, los mismos que erp.balance_anomalies (las
--     existencias, error desde junio); solo la demo;
--   · powerbi_reader lee las dos vistas; la web (authenticated) no;
--   · el tablero «Saldos al revés» trae el bloque trust con sus tarjetas.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000a1', 'owner@test.local'),
                                          ('00000000-0000-0000-0000-0000000000b2', 'otro@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'owner', null);
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000b2', 'member', null)
on conflict (user_id) do nothing;
create table public.ctx (k text primary key, e uuid);
grant all on public.ctx to authenticated;
create or replace function public.falla(sql text, texto text) returns boolean language plpgsql as $$
begin
  execute sql;
  return false;
exception when others then
  if sqlerrm ilike '%' || texto || '%' then return true; end if;
  raise notice 'error inesperado: %', sqlerrm;
  return false;
end $$;
-- Sube filas a un lote: [fecha, asiento, tipo, cuenta, nombre, debe, haber]
create or replace function public.subir(b uuid, filas jsonb) returns void language sql as $$
  insert into erp.import_lines (batch_id, company_id, row_no, entry_date, entry_ref, entry_type, account_no, account_name,
                                debit, credit, description)
  select b, (select company_id from erp.import_batches where id = b),
         coalesce((select max(row_no) from erp.import_lines where batch_id = b), 0) + x.ord,
         (x.v->>0)::date, x.v->>1, x.v->>2, x.v->>3, x.v->>4, (x.v->>5)::numeric, (x.v->>6)::numeric, 'Prueba'
  from jsonb_array_elements(filas) with ordinality as x(v, ord);
$$;
create or replace function public.importar(b uuid) returns void language plpgsql as $$
declare m record; r jsonb;
begin
  for m in select * from erp.import_prepare(b) loop
    perform erp.import_post_month(b, m.year, m.month);
  end loop;
  loop
    r := erp.import_finish(b);
    exit when (r->>'done')::boolean;
  end loop;
end $$;
grant execute on function public.falla(text, text), public.subir(uuid, jsonb), public.importar(uuid) to authenticated;
-- Un bloque del tablero y una métrica de ese bloque
create or replace function public.bloque(t jsonb, k int) returns jsonb language sql as $$
  select w from jsonb_array_elements(t -> 'widgets') w where (w ->> 'sort')::int = k;
$$;
create or replace function public.met(w jsonb, code text) returns jsonb language sql as $$
  select i from jsonb_array_elements(w -> 'items') i where i ->> 'code' = code;
$$;
grant execute on function public.bloque(jsonb, int), public.met(jsonb, text) to authenticated;
grant execute on function public.falla(text, text) to powerbi_reader;
grant select on public.ctx to powerbi_reader;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset
do $$
declare e uuid; b uuid;
begin
  select company_id, batch_id into e, b from erp.import_start('Historia de prueba SL', 8, 'mainland', 'services', 'sage', 'prueba.csv');
  perform public.subir(b, '[
    ["2026-01-01","1","opening","57200001","Banco",20000,0],
    ["2026-01-01","1","opening","30000000","Mercaderías",4000,0],
    ["2026-01-01","1","opening","10000000","Capital social",0,24000],
    ["2026-02-10","2","normal","57200001","Banco",10000,0],
    ["2026-02-10","2","normal","70000000","Ventas de mercaderías",0,10000],
    ["2026-03-05","3","normal","60000000","Compras de mercaderías",4000,0],
    ["2026-03-05","3","normal","40000001","Proveedor (ficticio)",0,4000],
    ["2026-06-30","4","normal","61000000","Variación de existencias",6000,0],
    ["2026-06-30","4","normal","30000000","Mercaderías",0,6000],
    ["2026-07-31","5","normal","64000000","Sueldos y salarios",3000,0],
    ["2026-07-31","5","normal","57200001","Banco",0,3000],
    ["2026-08-31","6","normal","62100000","Arrendamientos",800,0],
    ["2026-08-31","6","normal","57200001","Banco",0,800],
    ["2026-09-30","7","normal","66200000","Intereses de deudas",100,0],
    ["2026-09-30","7","normal","57200001","Banco",0,100],
    ["2026-10-15","8","normal","75200000","Ingresos por arrendamientos",90,0],
    ["2026-10-15","8","normal","57200001","Banco",0,90]
  ]'::jsonb);
  perform public.importar(b);
  insert into public.ctx values ('c', e);
  -- otra empresa, sin publicar: no debe llegar a Power BI
  select company_id, batch_id into e, b from erp.import_start('Privada de prueba SL', 8, 'mainland', 'services', 'sage', 'privada.csv');
  perform public.subir(b, '[["2026-01-01","1","opening","57200001","Banco",100,0],["2026-01-01","1","opening","10000000","Capital social",0,100]]'::jsonb);
  perform public.importar(b);
  insert into public.ctx values ('privada', e);
end $$;

reset role;
select set_config('request.jwt.claim.sub', '', false) \gset
update erp.companies set is_demo = true where id = (select e from public.ctx where k = 'c');

-- ---------- 1. bi.control_tablero ----------
do $$
declare d uuid := (select e from public.ctx where k = 'c');
        b jsonb; p jsonb;
begin
  select jsonb_object_agg(code, amount) into b from erp.fs_amounts(d, 2026, 'balance', '2026-10-31');
  select jsonb_object_agg(code, amount) into p from erp.fs_amounts(d, 2026, 'pyg', '2026-10-31');
  assert (select valor from bi.control_tablero where empresa_id = d and fecha = '2026-10-31' and codigo = 'QR')
       = round(((b->>'AC')::numeric - (b->>'AC.I')::numeric) / (b->>'PC')::numeric, 4), 'prueba ácida = Balance a 31-10';
  assert (select valor from bi.control_tablero where empresa_id = d and fecha = '2026-10-31' and codigo = 'SALES')
       = (p->>'P1')::numeric, 'ventas = PyG a 31-10';
  assert (select valor from bi.control_tablero where empresa_id = d and fecha = '2026-10-31' and codigo = 'INVVAR') = 6000,
         'variación de existencias 6.000';
  assert (select valor from bi.control_tablero where empresa_id = d and fecha = '2026-05-31' and codigo = 'INVVAR') = 0,
         'en mayo todavía no se había regularizado';
  assert (select count(distinct fecha) from bi.control_tablero where empresa_id = d) = 12, 'los 12 fines de mes';
  assert not exists (select 1 from bi.control_tablero where empresa_id <> d), 'solo la empresa demo';
  raise notice 'OK  · control_tablero: las cifras del Resumen a cada fin de mes, iguales que el Balance y la PyG';
end $$;

-- ---------- 2. bi.control_saldos_reves ----------
do $$
declare d uuid := (select e from public.ctx where k = 'c');
begin
  assert exists (select 1 from bi.control_saldos_reves where empresa_id = d and fecha = '2026-10-31'
                 and subcuenta = '30000000' and saldo = -2000 and gravedad = 'error' and deberia_ser = 'debit'),
         'las existencias en −2.000: error';
  assert not exists (select 1 from bi.control_saldos_reves where empresa_id = d and fecha = '2026-05-31' and subcuenta = '30000000'),
         'en mayo las existencias estaban bien';
  assert (select count(*) from bi.control_saldos_reves where empresa_id = d and fecha = '2026-10-31')
       = (select count(*) from erp.balance_anomalies(d, 2026, null, '2026-10-31', false)), 'las mismas que el ERP';
  assert not exists (select 1 from bi.control_saldos_reves where empresa_id <> d), 'solo la empresa demo';
  raise notice 'OK  · control_saldos_reves: los mismos saldos al revés que el ERP, mes a mes';
end $$;

-- ---------- 3. Power BI lee; la web no ----------
set role powerbi_reader;
do $$
begin
  assert (select count(*) from bi.control_tablero) > 0 and (select count(*) from bi.control_saldos_reves) > 0,
         'powerbi_reader lee las dos vistas';
end $$;
reset role;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset
do $$
declare d uuid := (select e from public.ctx where k = 'c'); t jsonb; w jsonb;
begin
  assert public.falla('select count(*) from bi.control_tablero', 'permission denied'), 'la web no ve control_tablero';
  assert public.falla('select count(*) from bi.control_saldos_reves', 'permission denied'), 'ni control_saldos_reves';
  -- ---------- 4. El tablero «Saldos al revés», con «¿Me puedo fiar?» ----------
  t := erp.dashboard_data(d, 'saldos_reves', 2026, '2026-10-31');
  select x into w from jsonb_array_elements(t -> 'widgets') x where x ->> 'kind' = 'trust';
  assert w is not null and jsonb_array_length(w -> 'cards') > 0, 'trust trae las tarjetas';
  assert (select (x ->> 'value')::numeric from jsonb_array_elements(w -> 'items') x where x ->> 'code' = 'INV') = -2000,
         'y las existencias para la alarma';
  raise notice 'OK  · la web no ve bi; «Saldos al revés» lleva el bloque de la alarma';
end $$;
