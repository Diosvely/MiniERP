-- =====================================================================
-- PRUEBAS FASE 111 · Cierre y limpieza: pendientes resueltos (migración 0127 · v0.88.0 · ADR 0099)
-- ---------------------------------------------------------------------
-- Dos empresas canarias ficticias:
--   1. AF-45 · un leasing sin la financiación del cierre (intereses, reclasificación a corto): la vista previa del
--      cierre lleva el aviso «financing_pending» (detalle: 1 préstamo); sin aceptar los avisos no se cierra; hecha la
--      financiación, el aviso desaparece y el ejercicio se cierra;
--   2. AF-45 · la misma situación aceptando los avisos: se cierra y el aviso queda guardado en el cierre;
--   3. AF-61 · factoring con recurso devuelto: 430 D / 432 H (y 5209 D / 572 H), no la 4315; con la comisión
--      repercutida, también a la 430; el cobro posterior sale de la 430; deshacer la devolución lo deja como antes;
--   4. una letra impagada sigue yendo a la 4315 (lo demás no cambia).
-- =====================================================================
\set ON_ERROR_STOP 1
\set QUIET 1

insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000a1', 'admin@test.local');
insert into erp.app_profiles (user_id, app_role, max_companies) values ('00000000-0000-0000-0000-0000000000a1', 'owner', null);

create or replace function public.falla(sql text, texto text) returns boolean language plpgsql as $$
begin
  execute sql;
  return false;
exception when others then
  if sqlerrm ilike '%' || texto || '%' then return true; end if;
  raise notice 'error inesperado: %', sqlerrm;
  return false;
end $$;
create or replace function public.empresa(nombre text) returns uuid language plpgsql as $$
declare e uuid;
begin
  insert into erp.companies (name, industry, tax_territory, created_by) values (nombre, 'services', 'canary_islands', auth.uid()) returning id into e;
  perform erp.create_fiscal_year(e, 2026);
  perform erp.setup_taxes(e);
  perform erp.create_posting_account(e, s.no, s.name) from (values
    ('70500001', 'Prestaciones de servicios'), ('57200001', 'Banco Sur'), ('57000001', 'Caja')) as s(no, name);
  return e;
end $$;
create or replace function public.leasing(e uuid) returns uuid language sql as $$
  select (erp.loan_create(jsonb_build_object('company_id', e, 'kind', 'leasing', 'description', 'Leasing máquina (ficticio)',
          'lender', 'Leasing Atlántico (ficticio)', 'fair_value', 50000, 'instalment', 13500, 'purchase_option', 2500,
          'periods', 4, 'frequency', 1, 'start_date', '2026-01-01', 'useful_life_months', 120))->>'loan_id')::uuid $$;
create or replace function public.avisos(e uuid) returns text language sql as $$
  select coalesce(string_agg(x->>'code', ',' order by x->>'code'), '')
  from jsonb_array_elements(erp.year_closing_preview(e, 2026)->'checks') x where x->>'severity' = 'warning' $$;
create or replace function public.factura(e uuid, tercero uuid, fecha date, base numeric) returns uuid language sql as $$
  select invoice_id from erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'sale', 'document_kind', 'invoice',
    'partner_id', tercero, 'invoice_date', fecha, 'description', 'Prueba',
    'lines', jsonb_build_array(jsonb_build_object('account_no', '70500001', 'amount', base, 'tax_code', 'IGIC7')))) $$;
create or replace function public.mayor(e uuid, cuenta text) returns numeric language sql as $$
  select coalesce(sum(l.debit - l.credit), 0) from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
  where j.company_id = e and j.status = 'posted' and l.gl_account_id = (select id from erp.gl_accounts where company_id = e and account_no = cuenta) $$;
create table public.ctx (k text primary key, v uuid);
grant all on public.ctx to authenticated;
grant execute on function public.falla(text, text), public.empresa(text), public.leasing(uuid), public.avisos(uuid),
  public.factura(uuid, uuid, date, numeric), public.mayor(uuid, text) to authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false) \gset

-- 1. AF-45 · sin aceptar el aviso no se cierra; con la financiación hecha, el aviso desaparece
do $$
declare e uuid := public.empresa('Cierre Financiado SL (ficticia)'); l uuid; p uuid; c jsonb; r record;
begin
  l := public.leasing(e);
  assert (select status from erp.closing_checklist(e, 2026) where code = 'financing') = 'pending', 'el paso 9 está pendiente';
  c := erp.year_closing_preview(e, 2026);
  assert (select x->>'severity' || '/' || (x->>'detail') from jsonb_array_elements(c->'checks') x where x->>'code' = 'financing_pending')
       = 'warning/1', 'el aviso de financiación pendiente, con el número de préstamos: ' || (c->'checks')::text;
  assert (c->>'can_close')::boolean and (c->>'has_warnings')::boolean, 'es un aviso, no un error';
  assert public.falla(format('select * from erp.close_fiscal_year(%L, 2026)', e), 'financing_pending'),
    'sin aceptar los avisos, el cierre se para y nombra el aviso';
  -- la cuota del 31-12 (factura de la entidad) y la reclasificación a corto
  select partner_id into p from erp.create_partner(e, 'creditor', 'Leasing Atlántico SA (ficticio)', 'B12345674');
  perform erp.loan_instalment_invoice(jsonb_build_object('loan_id', l, 'partner_id', p, 'external_document_no', 'LA-2026/1', 'tax_code', 'IGIC7'));
  assert position('financing_pending' in public.avisos(e)) > 0, 'con la cuota pagada, aún falta la reclasificación';
  perform erp.loan_year_end(e, '2026-12-31');
  assert (select status from erp.closing_checklist(e, 2026) where code = 'financing') = 'done', 'financiación hecha';
  assert position('financing_pending' in public.avisos(e)) = 0, 'el aviso desaparece: ' || public.avisos(e);
  select * into r from erp.close_fiscal_year(e, 2026, true);
  assert (select status from erp.fiscal_years where company_id = e and year = 2026) = 'closed', 'el ejercicio se cierra';
  assert not exists (select 1 from erp.year_closings y, jsonb_array_elements(y.warnings) w where y.id = r.closing_id
                     and w->>'code' = 'financing_pending'), 'y el cierre no guarda el aviso';
  raise notice 'OK  · 1. AF-45: aviso «financing_pending» (1 préstamo); sin aceptarlo no se cierra; hecha la financiación, se cierra';
end $$;

-- 2. AF-45 · aceptando los avisos se cierra igual, y el aviso queda guardado
do $$
declare e uuid := public.empresa('Cierre Aceptado SL (ficticia)'); r record;
begin
  perform public.leasing(e);
  assert position('financing_pending' in public.avisos(e)) > 0, 'el aviso está';
  select * into r from erp.close_fiscal_year(e, 2026, p_accept_warnings => true);
  assert (select status from erp.fiscal_years where company_id = e and year = 2026) = 'closed', 'con p_accept_warnings se cierra';
  assert exists (select 1 from erp.year_closings y, jsonb_array_elements(y.warnings) w where y.id = r.closing_id
                 and w->>'code' = 'financing_pending' and (w->>'detail')::int = 1), 'el aviso aceptado queda guardado en el cierre';
  raise notice 'OK  · 2. AF-45: con p_accept_warnings se cierra y el aviso queda guardado';
end $$;

-- 3 y 4. AF-61 · el factoring con recurso devuelto vuelve al cliente (430); la letra impagada, a la 4315
do $$
declare e uuid := public.empresa('Factoring Devuelto SL (ficticia)'); cli uuid; c430 text; f1 uuid; f2 uuid; fc uuid; lt uuid;
        b430 numeric; b572 numeric;
begin
  select partner_id into cli from erp.create_partner(e, 'customer', 'Cliente Omega (ficticio)', 'B11111119');
  c430 := (select g.account_no from erp.gl_accounts g join erp.business_partners b on b.gl_account_id = g.id where b.id = cli);
  f1 := public.factura(e, cli, '2026-03-06', 2000);   -- 2.140
  f2 := public.factura(e, cli, '2026-03-07', 1000);   -- 1.070
  select bill_id into fc from erp.factor_invoices(jsonb_build_object('company_id', e, 'bill_no', 'FC-1', 'partner_id', cli,
    'recourse', true, 'bank_account_no', '57200001', 'op_date', '2026-03-15', 'due_date', '2026-05-15', 'interest', 30, 'fee', 10,
    'applications', jsonb_build_array(jsonb_build_object('invoice_id', f1, 'amount', 2140))));
  assert public.mayor(e, '43200001') = 2140 and public.mayor(e, c430) = 1070, 'cedida con recurso: 432 y la otra factura en la 430';
  b430 := public.mayor(e, c430); b572 := public.mayor(e, '57200001');

  -- El factor la devuelve y repercutimos al cliente la comisión de devolución (5 €, sin IVA: AF-60)
  perform erp.bill_unpaid(fc, '2026-05-15', 5, true);
  assert public.mayor(e, c430) = b430 + 2140 + 5, 'la deuda y la comisión repercutida vuelven al cliente (430): ' || public.mayor(e, c430);
  assert public.mayor(e, '43150001') = 0, 'nada en la 4315: una factura cedida no es un efecto';
  assert public.mayor(e, '43200001') = 0 and public.mayor(e, '52090001') = 0, '432 y 5209 a cero';
  assert public.mayor(e, '57200001') = b572 - 2140 - 5, 'el factor nos carga lo adelantado y la comisión';
  assert not exists (select 1 from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id
                     where l.entry_id = (select entry_id from erp.bill_events where bill_id = fc and event = 'unpaid')
                     and g.account_no like '47%'), 'la comisión repercutida no lleva impuesto';

  -- Deshacer la devolución deja todo como antes
  perform erp.undo_bill_step(fc);
  assert public.mayor(e, c430) = b430 and public.mayor(e, '43200001') = 2140 and public.mayor(e, '57200001') = b572, 'deshecha';
  -- Otra vez, sin repercutir; y el cliente paga después: 57 D / 430 H
  perform erp.bill_unpaid(fc, '2026-05-15');
  assert public.mayor(e, c430) = b430 + 2140, 'otra vez a la 430';
  perform erp.recover_bill(fc, '2026-06-01', '57200001');
  assert public.mayor(e, c430) = b430 and public.mayor(e, '57200001') = b572 and (select status from erp.bills where id = fc) = 'recovered',
    'el cobro posterior sale de la 430';

  -- 4. Una letra impagada sigue en la 4315
  select bill_id into lt from erp.create_bill(jsonb_build_object('company_id', e, 'direction', 'receivable', 'instrument', 'bill',
    'bill_no', 'L-1', 'partner_id', cli, 'issue_date', '2026-03-07', 'due_date', '2026-04-07',
    'applications', jsonb_build_array(jsonb_build_object('invoice_id', f2, 'amount', 1070))));
  perform erp.bill_unpaid(lt, '2026-04-07');
  assert public.mayor(e, '43150001') = 1070 and public.mayor(e, '43100001') = 0, 'la letra impagada, a la 4315 (sin cambios)';
  raise notice 'OK  · 3-4. AF-61: factoring devuelto 430 D / 432 H (con la comisión repercutida), cobro desde la 430; la letra, a la 4315';
end $$;

\echo '✓ fase 111 · Cierre y limpieza: pendientes resueltos'
