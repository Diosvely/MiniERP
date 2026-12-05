-- =====================================================================
-- 0110 · v0.65.1 · La memoria de las cuentas anuales, modelo PYMES (ADR 0077)
-- ---------------------------------------------------------------------
-- Diseño v0.65.0, decisión H5 (aprobada por Diosvely el 05-12-2026). Tema 13 del temario.
--   erp.memory_notes: lo que escribe el alumno en cada nota, por empresa y ejercicio.
--   erp.save_memory_note: lo guarda (quien puede escribir en la empresa); vacío = se borra.
--   erp.memory_data: lo que el ERP rellena solo: aplicación del resultado, movimientos del inmovilizado, activos y
--        pasivos financieros, fondos propios, situación fiscal, ingresos y gastos, subvenciones, plantilla media y periodo
--        medio de pago a proveedores. Lista de notas y fórmula del periodo medio de pago pendientes de validar por
--        Diosvely.
-- Pruebas: fase 94 (nueva) y fases 66 y 80. Se puede ejecutar dos veces.
-- =====================================================================

create table if not exists erp.memory_notes (
  company_id  uuid not null references erp.companies(id) on delete cascade,
  year        integer not null,
  note_key    text not null check (note_key in ('activity', 'basis', 'result', 'policies', 'fixed_assets', 'fin_assets',
                'fin_liabilities', 'equity', 'tax', 'income', 'grants', 'related', 'other', 'payment_period')),
  body        text not null check (length(body) <= 20000),
  updated_by  uuid default auth.uid(),
  updated_at  timestamptz not null default now(),
  primary key (company_id, year, note_key)
);
comment on table erp.memory_notes is 'Text written by the student for each note of the annual report (PYMES model).';
alter table erp.memory_notes enable row level security;
drop policy if exists read on erp.memory_notes;
create policy read on erp.memory_notes for select to authenticated using (erp.can_read(company_id));
revoke all on erp.memory_notes from anon, public;
grant select on erp.memory_notes to authenticated;

create or replace function erp.save_memory_note(p_company uuid, p_year integer, p_key text, p_body text)
returns void
language plpgsql security definer set search_path = erp, public as $$
begin
  if not erp.can_write(p_company) then raise exception 'No permission to write in this company'; end if;
  if not exists (select 1 from erp.fiscal_years where company_id = p_company and year = p_year) then
    raise exception 'Fiscal year % does not exist', p_year;
  end if;
  if nullif(btrim(coalesce(p_body, '')), '') is null then
    delete from erp.memory_notes where company_id = p_company and year = p_year and note_key = p_key;
    return;
  end if;
  insert into erp.memory_notes (company_id, year, note_key, body) values (p_company, p_year, p_key, btrim(p_body))
  on conflict (company_id, year, note_key) do update set body = excluded.body, updated_by = auth.uid(), updated_at = now();
end $$;
revoke all on function erp.save_memory_note(uuid, integer, text, text) from public, anon;
grant execute on function erp.save_memory_note(uuid, integer, text, text) to authenticated;

-- Movimientos del ejercicio de las cuentas que empiezan por cada prefijo: apertura, debe, haber y saldo final
create or replace function erp.memory_moves(p_company uuid, p_year integer, p_prefixes text[])
returns table(prefix text, opening numeric, debit numeric, credit numeric, closing numeric)
language sql stable security definer set search_path = erp, public as $$
  select p.prefix,
         coalesce(sum(l.debit - l.credit) filter (where e.entry_type = 'opening'), 0),
         coalesce(sum(l.debit) filter (where e.entry_type = 'normal'), 0),
         coalesce(sum(l.credit) filter (where e.entry_type = 'normal'), 0),
         coalesce(sum(l.debit - l.credit), 0)
  from unnest(p_prefixes) p(prefix)
  left join erp.gl_accounts g on g.company_id = p_company and g.account_no like p.prefix || '%'
  left join erp.journal_lines l on l.gl_account_id = g.id and l.company_id = p_company
  left join erp.journal_entries e on e.id = l.entry_id and e.status = 'posted' and e.entry_type in ('opening', 'normal')
       and e.fiscal_year_id = (select fy.id from erp.fiscal_years fy where fy.company_id = p_company and fy.year = p_year)
  where erp.can_report(p_company) and (l.id is null or e.id is not null)
  group by p.prefix;
$$;
revoke all on function erp.memory_moves(uuid, integer, text[]) from public, anon, authenticated;

-- ---------- Lo que el ERP rellena solo ----------
create or replace function erp.memory_data(p_company uuid, p_year integer)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare
  v_fy  erp.fiscal_years;
  v_co  erp.companies;
  b     jsonb;
  pg    jsonb;
  mv    jsonb;
  v_dist jsonb;
  v_staff numeric;
  v_paid numeric; v_paid_days numeric; v_pend numeric; v_pend_days numeric;
begin
  if not erp.can_report(p_company) then raise exception 'Not allowed to read this company'; end if;
  select * into v_fy from erp.fiscal_years where company_id = p_company and year = p_year;
  if not found then return null; end if;
  select * into v_co from erp.companies where id = p_company;
  select jsonb_object_agg(f.code, f.amount) into b from erp.financial_statement(p_company, p_year, 'balance') f;
  select jsonb_object_agg(f.code, f.amount) into pg from erp.financial_statement(p_company, p_year, 'pyg') f;
  select jsonb_object_agg(m.prefix, jsonb_build_object('opening', m.opening, 'debit', m.debit, 'credit', m.credit, 'closing', m.closing))
  into mv from erp.memory_moves(p_company, p_year, array[
    '20', '21', '22', '280', '281', '282', '29',              -- inmovilizado, amortización y deterioro
    '25', '26', '53', '54', '43', '44', '57',                 -- activos financieros
    '170', '171', '173', '174', '175', '176', '177', '178', '179', '520', '521', '523', '524', '525', '526', '527', '528', '529',
    '40', '41', '465',                                        -- pasivos financieros
    '100', '102', '103', '104', '110', '112', '113', '114', '115', '118', '119', '120', '121', '129', '557',
    '473', '4752', '474', '479', '630',                       -- situación fiscal
    '600', '601', '602', '61', '640', '641', '642', '643', '644', '649',
    '130', '131', '132', '746', '747']) m;

  -- Aplicación del resultado: la distribución aprobada al año siguiente (si ya se hizo)
  select coalesce(jsonb_agg(jsonb_build_object('account_no', x.account_no, 'name', x.name, 'amount', x.amount) order by x.account_no), '[]')
  into v_dist
  from (select g.account_no, g.name, sum(l.credit - l.debit) as amount
        from erp.equity_operations o
        join erp.journal_lines l on l.entry_id = any (o.entry_ids)
        join erp.gl_accounts g on g.id = l.gl_account_id
        where o.company_id = p_company and o.kind = 'distribution' and o.status <> 'cancelled'
          and o.op_date > v_fy.ending_date and o.op_date <= v_fy.ending_date + interval '1 year'
          and g.account_no not like '129%'
        group by g.account_no, g.name having sum(l.credit - l.debit) <> 0) x;

  -- Plantilla media: los días de alta de cada empleado (ficticio) en el ejercicio / los días del ejercicio
  select coalesce(round(sum(greatest(0, least(coalesce(em.end_date, v_fy.ending_date), v_fy.ending_date)
                                      - greatest(em.hire_date, v_fy.starting_date) + 1))::numeric
                        / (v_fy.ending_date - v_fy.starting_date + 1), 2), 0)
  into v_staff
  from erp.employees em where em.company_id = p_company and em.hire_date <= v_fy.ending_date
    and (em.end_date is null or em.end_date >= v_fy.starting_date);

  -- Periodo medio de pago a proveedores: pagos del ejercicio (días desde la factura) y facturas pendientes al cierre
  select coalesce(sum(a.amount), 0), coalesce(sum(a.amount * (p.payment_date - i.invoice_date)), 0)
  into v_paid, v_paid_days
  from erp.payment_applications a
  join erp.payments p on p.id = a.payment_id
  join erp.invoices i on i.id = a.invoice_id
  where a.company_id = p_company and i.invoice_type = 'purchase' and a.unapplied_on is null and p.cancelled_on is null
    and p.payment_date between v_fy.starting_date and v_fy.ending_date
    and not exists (select 1 from erp.bills bl where bl.payment_id = p.id);
  select coalesce(sum(o.pending), 0), coalesce(sum(o.pending * (v_fy.ending_date - i.invoice_date)), 0)
  into v_pend, v_pend_days
  from erp.open_items(p_company, v_fy.ending_date) o join erp.invoices i on i.id = o.invoice_id
  where o.invoice_type = 'purchase' and o.pending > 0;

  return jsonb_build_object(
    'company', jsonb_build_object('name', v_co.name, 'vat_no', v_co.vat_registration_no, 'legal_form', v_co.legal_form,
                                  'currency', v_co.currency_code, 'territory', v_co.tax_territory),
    'year', p_year, 'starting_date', v_fy.starting_date, 'ending_date', v_fy.ending_date, 'status', v_fy.status,
    'balance', b, 'pyg', pg, 'moves', mv, 'distribution', v_dist,
    'result', coalesce((pg->>'PD')::numeric, 0),
    'staff_avg', v_staff,
    'pmp', jsonb_build_object('paid', v_paid, 'paid_ratio', case when v_paid > 0 then round(v_paid_days / v_paid, 1) end,
                              'pending', v_pend, 'pending_ratio', case when v_pend > 0 then round(v_pend_days / v_pend, 1) end,
                              'days', case when v_paid + v_pend > 0 then round((v_paid_days + v_pend_days) / (v_paid + v_pend), 1) end));
end $$;
revoke all on function erp.memory_data(uuid, integer) from public, anon;
grant execute on function erp.memory_data(uuid, integer) to authenticated;

-- ---------- Funciones que ya existían y cambian ----------
-- 0110 · el borrado de la empresa, con las notas de la memoria
CREATE OR REPLACE FUNCTION erp.purge_company_step(p_company uuid, p_batch integer DEFAULT 5000)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_ids  uuid[];
  v_left int;
begin
  perform set_config('erp.deleting_company', 'on', true);   -- solo dura esta transacción

  -- Documentos que apuntan a asientos (en la primera tanda; en las siguientes ya no hay nada)
  delete from erp.grants                 where company_id = p_company;   -- v0.44.0 (sus movimientos, en cascada)
  delete from erp.loans                  where company_id = p_company;   -- v0.43.0 (su cuadro y sus movimientos, en cascada)
  delete from erp.equity_operations      where company_id = p_company;   -- v0.42.0
  delete from erp.corporate_tax_returns  where company_id = p_company;   -- v0.41.0 (sus ajustes, en cascada)
  delete from erp.payroll_runs           where company_id = p_company;   -- v0.38.0 (las nóminas de cada empleado, en cascada)
  delete from erp.employees              where company_id = p_company;   -- v0.38.0
  delete from erp.inventory_counts       where company_id = p_company;   -- v0.37.0 (sus líneas, en cascada)
  delete from erp.provision_movements    where company_id = p_company;   -- v0.37.0
  delete from erp.provisions             where company_id = p_company;   -- v0.37.0
  delete from erp.receivable_writeoffs   where company_id = p_company;   -- v0.36.0 (antes que los pagos)
  delete from erp.receivable_impairments where company_id = p_company;   -- v0.36.0
  delete from erp.accruals               where company_id = p_company;   -- v0.36.0
  delete from erp.asset_depreciations where company_id = p_company;
  delete from erp.fixed_assets    where company_id = p_company;
  delete from erp.bank_statements where company_id = p_company;   -- 0105 (sus líneas y parejas, en cascada; apuntan a apuntes)
  delete from erp.cash_transfers  where company_id = p_company;   -- v0.62.0 (apuntan a asientos)
  delete from erp.memory_notes    where company_id = p_company;   -- 0110
  delete from erp.bills           where company_id = p_company;   -- 0106 (sus pasos, en cascada; antes que los pagos)
  delete from erp.bill_remittances where company_id = p_company;  -- 0106
  delete from erp.payments        where company_id = p_company;   -- sus aplicaciones, en cascada
  delete from erp.year_closings   where company_id = p_company;
  delete from erp.pro_rata        where company_id = p_company;
  delete from erp.tax_settlements where company_id = p_company;
  delete from erp.invoices        where company_id = p_company;   -- sus líneas, en cascada

  -- Tanda de asientos (los más recientes primero) + su pareja de anulación
  with b as (
    select id, reversal_of, reversed_by from erp.journal_entries
    where company_id = p_company
    order by posting_date desc, entry_no desc nulls first
    limit greatest(p_batch, 1)
  )
  select array_agg(distinct x) into v_ids
  from (select id from b
        union all select reversal_of from b where reversal_of is not null
        union all select reversed_by from b where reversed_by is not null) s(x);

  if v_ids is not null then
    delete from erp.journal_lines   where entry_id = any (v_ids);
    delete from erp.journal_entries where id = any (v_ids);
  end if;

  select count(*)::int into v_left from erp.journal_entries where company_id = p_company;
  if v_left = 0 then
    delete from erp.import_lines where company_id = p_company;
    delete from erp.companies    where id = p_company;
  end if;

  perform set_config('erp.deleting_company', 'off', true);
  return v_left;
end $function$
;
