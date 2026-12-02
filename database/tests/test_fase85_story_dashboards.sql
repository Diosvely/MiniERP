-- =====================================================================
-- PRUEBAS FASE 85 · Tableros que cuentan una historia (migración 0101 · v0.61.0 · ADR 0066)
-- ---------------------------------------------------------------------
-- Aprobado por Diosvely (02-12-2026). Un diario pequeño con la misma historia que La Brújula, en cifras redondas:
--   ventas 10.000 · compras 4.000 (a proveedores, sin pagar) · regularización de existencias imposible: 6.000 con
--   4.000 en el almacén (las existencias quedan en −2.000) · personal 3.000 · arrendamiento 800 · intereses 100 ·
--   un ingreso por arrendamiento con saldo deudor (752: 90)
--   resultado = 10.000 − 4.000 − 6.000 − 90 − 3.000 − 800 − 100 = −3.990
-- Se comprueba:
--   · las métricas nuevas (compras, variación de existencias, resultado financiero, impuesto) y que cuadran con la PyG;
--   · el «Resumen de dirección» nuevo: sus 8 bloques en orden, el signo de cada paso de la cascada, que la cascada
--     cuadra con «Otras partidas» (los −90 de la 752), los saldos al revés de los bloques trust y headline, y la
--     lectura fuera de zona de los ratios;
--   · los 21 ratios tienen pregunta y, si se dividen, el nombre de sus dos componentes;
--   · otro usuario no ve nada.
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
end $$;

-- ---------- 1. Las métricas nuevas, iguales que la PyG ----------
do $$
declare c uuid := (select e from public.ctx where k = 'c'); t jsonb; h jsonb;
begin
  t := erp.dashboard_data(c, 'resumen', 2026, '2026-10-31');
  h := public.bloque(t, 10);
  assert (public.met(h, 'PURCH') ->> 'value')::numeric = 4000, 'compras (60) = 4.000';
  assert (public.met(h, 'INVVAR') ->> 'value')::numeric = 6000, 'variación de existencias (61) = 6.000: es gasto';
  assert (public.met(h, 'PROC') ->> 'value')::numeric = 10000, 'aprovisionamientos = compras + variación';
  assert (public.met(h, 'PURCH') ->> 'value')::numeric + (public.met(h, 'INVVAR') ->> 'value')::numeric
       = -(select amount from erp.financial_statement(c, 2026, 'pyg', '2026-10-31') where code = 'P4'),
         'compras + variación = partida 4 de la PyG';
  assert (public.met(h, 'RESULT') ->> 'value')::numeric = -3990, 'resultado −3.990';
  assert public.met(h, 'SALES') -> 'prev' = 'null'::jsonb, 'sin año anterior, sin comparación';
  raise notice 'OK  · compras 4.000 y variación de existencias 6.000 separadas; suman la partida 4';
end $$;

-- ---------- 2. El «Resumen de dirección», por preguntas ----------
do $$
declare c uuid := (select e from public.ctx where k = 'c'); t jsonb; w jsonb; acc numeric := 0; i jsonb; n int := 0; total numeric;
begin
  t := erp.dashboard_data(c, 'resumen', 2026, '2026-10-31');
  assert (select string_agg(x ->> 'kind', ',' order by (x ->> 'sort')::int) from jsonb_array_elements(t -> 'widgets') x)
       = 'headline,kpis,bars,waterfall,trust,zones,lines,lines', 'los 8 bloques, en el orden del diseño';
  -- La cascada: el primero es el punto de partida; los gastos llevan signo −1 (en positivo); el último, el total
  w := public.bloque(t, 40);
  for i in select x from jsonb_array_elements(w -> 'items') x loop
    n := n + 1;
    if n = 1 then acc := (i ->> 'value')::numeric;
    elsif n < jsonb_array_length(w -> 'items') then
      acc := acc + coalesce((i ->> 'sign')::int, 1) * (i ->> 'value')::numeric;
    else total := (i ->> 'value')::numeric;
    end if;
  end loop;
  assert (public.met(w, 'PROC') ->> 'sign')::int = -1 and public.met(w, 'FINRES') -> 'sign' = 'null'::jsonb,
         'los gastos en positivo (−1); el resultado financiero con su signo';
  assert (public.met(w, 'FINRES') ->> 'value')::numeric = -100, 'resultado financiero −100';
  assert acc = -3900 and total - acc = -90, '«Otras partidas» = −90: la 752 con saldo deudor (la web la enseña así)';
  -- trust y headline traen las tarjetas de los saldos al revés: las existencias en −2.000, un error
  assert exists (select 1 from jsonb_array_elements(public.bloque(t, 50) -> 'cards') x
                 where x ->> 'account_no' = '30000000' and x ->> 'severity' = 'error'), 'trust: existencias negativas = error';
  assert public.bloque(t, 10) -> 'cards' = public.bloque(t, 50) -> 'cards', 'headline: las mismas tarjetas';
  assert public.bloque(t, 20) -> 'cards' = 'null'::jsonb, 'los demás bloques no las cargan';
  -- La alarma: la prueba ácida (sin existencias negativas) supera a la liquidez
  w := public.bloque(t, 50);
  assert (public.met(w, 'QR') ->> 'value')::numeric > (public.met(w, 'CR') ->> 'value')::numeric
     and (public.met(w, 'INV') ->> 'value')::numeric = -2000, 'prueba ácida > liquidez porque las existencias son −2.000';
  -- zones: la zona y la lectura de los Ratios
  w := public.bloque(t, 60);
  assert (public.met(w, 'CR') ->> 'ref_min')::numeric = 1.5 and public.met(w, 'CR') ->> 'read_high' = 'Muy alta: posible dinero parado',
         'la zona y la lectura fuera de zona de la liquidez';
  assert public.met(w, 'CASHR') ->> 'read_high_en' is not null, 'también en inglés';
  raise notice 'OK  · Resumen: 8 bloques; la cascada cuadra con «Otras partidas» (−90); trust ve el error de existencias';
end $$;

-- ---------- 3. Los ratios: pregunta, componentes y operación ----------
do $$
begin
  assert (select count(*) from erp.ratio_defs) = 21, 'los 21 ratios';
  assert not exists (select 1 from erp.ratio_defs where question is null or question_en is null), 'todos con su pregunta';
  assert not exists (select 1 from erp.ratio_defs where op in ('÷', '×365')
                     and (num_label is null or den_label is null or num_label_en is null or den_label_en is null)),
         'los que se dividen, con el nombre de sus dos componentes';
  assert (select op || parts_of from erp.ratio_defs where code = 'WC') = '−CR', 'el fondo de maniobra resta los de la liquidez';
  assert (select op from erp.ratio_defs where code = 'DSO') = '×365' and (select op from erp.ratio_defs where code = 'EBITDA') is null,
         'los días × 365; el EBITDA, un importe sin componentes';
  assert exists (select 1 from pg_constraint where conname = 'ratio_defs_op_check'), 'solo ÷, − o × 365';
  raise notice 'OK  · los 21 ratios con su pregunta; los que se dividen, con sus dos componentes';
end $$;

-- ---------- 4. Otro usuario no ve nada ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$
begin
  assert public.falla(format('select erp.dashboard_data(%L, %L, 2026)', (select e from public.ctx where k = 'c'), 'resumen'), 'Not allowed'),
         'otro usuario no ve el resumen';
  raise notice 'OK  · otro usuario no ve nada';
end $$;
