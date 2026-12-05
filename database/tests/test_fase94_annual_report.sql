-- =====================================================================
-- PRUEBAS FASE 94 · La memoria de las cuentas anuales (migración 0110 · v0.65.1 · ADR 0077)
-- ---------------------------------------------------------------------
-- Diseño v0.65.0, H5. Una empresa ficticia con su primer ejercicio (2025):
--   1. lo que el ERP rellena solo: resultado, movimientos del inmovilizado y su amortización, plantilla media y periodo
--      medio de pago a proveedores (pagado y pendiente);
--   2. las notas que escribe el alumno: se guardan, se cambian y, vacías, se borran; solo claves de la memoria;
--   3. otro usuario no lee ni escribe nada.
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'admin@test.local'),
  ('00000000-0000-0000-0000-0000000000b2', 'ajeno@test.local'),
  ('00000000-0000-0000-0000-0000000000c3', 'fabrica@test.local');
create table public.ctx (k text primary key, v uuid);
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
create or replace function public.borrador(e uuid, d date, l jsonb) returns uuid language plpgsql as $$
declare a uuid;
begin
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (e, (select id from erp.fiscal_years where company_id = e and d between starting_date and ending_date), d, 'Movimiento')
  returning id into a;
  insert into erp.journal_lines (entry_id, line_no, gl_account_id, debit, credit)
  select a, x.ord, (select id from erp.gl_accounts where company_id = e and account_no = x.v->>0), (x.v->>1)::numeric, (x.v->>2)::numeric
  from jsonb_array_elements(l) with ordinality as x(v, ord);
  return a;
end $$;

create or replace function public.asiento(e uuid, d date, l jsonb) returns void language sql as $$
  select erp.post_entry(public.borrador(e, d, l)) $$;
grant execute on function public.falla(text, text), public.borrador(uuid, date, jsonb), public.asiento(uuid, date, jsonb) to authenticated;

create or replace function public.factura(e uuid, tipo text, tercero uuid, fecha date, lineas jsonb,
                                          retencion text default null, clase text default 'invoice', corrige uuid default null)
returns uuid language sql as $$
  select invoice_id from erp.post_invoice(jsonb_build_object(
    'company_id', e, 'invoice_type', tipo, 'document_kind', clase, 'partner_id', tercero,
    'external_document_no', case tipo when 'purchase' then 'P-' || substr(md5(random()::text), 1, 8) end,
    'invoice_date', fecha, 'description', 'Prueba', 'withholding_code', retencion,
    'corrected_invoice_id', corrige, 'lines', lineas));
$$;
grant execute on function public.factura(uuid, text, uuid, date, jsonb, text, text, uuid) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

do $$
declare e uuid; a uuid; prov uuid; f uuid; d jsonb;
begin
  insert into erp.companies (name, industry, tax_territory, created_by)
  values ('Memoria Prácticas SL (ficticia)', 'services', 'canary_islands', auth.uid()) returning id into e;
  insert into public.ctx values ('empresa', e);
  perform erp.create_fiscal_year(e, 2025);
  perform erp.setup_taxes(e);
  perform erp.create_posting_account(e, s.no, s.name) from (values
    ('10000001', 'Capital social'), ('57200001', 'Banco'), ('70500001', 'Prestaciones de servicios'), ('62200001', 'Reparaciones'),
    ('21300001', 'Maquinaria'), ('28130001', 'Amortización acumulada de maquinaria'), ('68100001', 'Amortización del inmovilizado material')) as s(no, name);
  select partner_id into prov from erp.create_partner(e, 'vendor', 'Suministros Épsilon (ficticio)', 'B12345674');
  a := public.borrador(e, '2025-01-01', '[["57200001",20000,0],["10000001",0,20000]]');
  perform erp.set_entry_opening(a); perform erp.post_entry(a);
  perform erp.post_entry(public.borrador(e, '2025-01-15', '[["21300001",5000,0],["57200001",0,5000]]'));
  perform erp.post_entry(public.borrador(e, '2025-12-31', '[["68100001",500,0],["28130001",0,500]]'));
  f := public.factura(e, 'purchase', prov, '2025-02-01', '[{"account_no":"62200001","amount":6000,"tax_code":"IGIC7"}]');   -- 6.420
  perform erp.post_payment(jsonb_build_object('company_id', e, 'payment_type', 'payment', 'partner_id', prov,
    'payment_date', '2025-03-03', 'cash_account_no', '57200001',
    'applications', jsonb_build_array(jsonb_build_object('invoice_id', f, 'amount', 3210))));
  perform erp.save_employee(jsonb_build_object('company_id', e, 'name', 'Ana Ficticia', 'contract_type', 'indefinite',
    'hire_date', '2025-07-02', 'monthly_salary', 1500));

  d := erp.memory_data(e, 2025);
  assert (d->>'result')::numeric = -6500, 'resultado: −6.000 de servicios − 500 de amortización: ' || (d->>'result');
  assert (d->'moves'->'21'->>'opening')::numeric = 0 and (d->'moves'->'21'->>'debit')::numeric = 5000
     and (d->'moves'->'21'->>'closing')::numeric = 5000, 'inmovilizado material: altas 5.000';
  assert (d->'moves'->'281'->>'closing')::numeric = -500, 'amortización acumulada 500';
  assert (d->'moves'->'100'->>'opening')::numeric = -20000, 'capital de apertura';
  assert (d->>'staff_avg')::numeric = 0.50, 'plantilla media: 183 días / 365 = ' || (d->>'staff_avg');
  assert (d->'pmp'->>'paid')::numeric = 3210 and (d->'pmp'->>'paid_ratio')::numeric = 30, 'pagado a 30 días: ' || (d->'pmp')::text;
  assert (d->'pmp'->>'pending')::numeric = 3210 and (d->'pmp'->>'pending_ratio')::numeric = 333, 'pendiente desde hace 333 días';
  assert (d->'pmp'->>'days')::numeric = 181.5, 'periodo medio de pago: (30 + 333) / 2 = ' || (d->'pmp'->>'days');
  assert jsonb_array_length(d->'distribution') = 0, 'sin distribución todavía';
  assert erp.memory_data(e, 2030) is null, 'un ejercicio que no existe';
  raise notice 'OK  · 1. lo que rellena el ERP: resultado, inmovilizado, plantilla media y periodo medio de pago';

  -- 2. Las notas del alumno
  perform erp.save_memory_note(e, 2025, 'activity', 'Taller ficticio de reparaciones.');
  perform erp.save_memory_note(e, 2025, 'activity', '  Taller ficticio de reparaciones en Tenerife.  ');
  assert (select body from erp.memory_notes where company_id = e and note_key = 'activity') = 'Taller ficticio de reparaciones en Tenerife.', 'se cambia';
  perform erp.save_memory_note(e, 2025, 'activity', '   ');
  assert not exists (select 1 from erp.memory_notes where company_id = e), 'vacía, se borra';
  perform erp.save_memory_note(e, 2025, 'related', 'Sin operaciones con partes vinculadas.');
  assert public.falla(format('select erp.save_memory_note(%L, 2025, %L, %L)', e, 'secret', 'x'), 'memory_notes_note_key_check'), 'solo notas de la memoria';
  assert public.falla(format('select erp.save_memory_note(%L, 2031, %L, %L)', e, 'activity', 'x'), 'does not exist'), 'solo ejercicios que existen';
  raise notice 'OK  · 2. las notas del alumno se guardan, se cambian y se borran';
end $$;

-- 3. Otro usuario
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b2', false) \gset
do $$
declare e uuid := (select v from public.ctx where k = 'empresa');
begin
  assert public.falla(format('select erp.memory_data(%L, 2025)', e), 'Not allowed'), 'no lee la memoria';
  assert not exists (select 1 from erp.memory_notes), 'ni las notas';
  assert public.falla(format('select erp.save_memory_note(%L, 2025, %L, %L)', e, 'activity', 'x'), 'No permission'), 'ni escribe';
  raise notice 'OK  · 3. otro usuario no lee ni escribe nada';
end $$;

reset role;
\echo '✓ fase 94 · La memoria de las cuentas anuales'
