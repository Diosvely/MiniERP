-- =====================================================================
-- 0104 · v0.62.1 · Tesorería II: la previsión a 13 semanas (ADR 0070)
-- ---------------------------------------------------------------------
-- Aprobado por Diosvely (03-12-2026; diseño en el proyecto, diseno-v0.62.1.md, H1 a H6, y G1 de la v0.62.0).
-- No contabiliza nada ni cambia ningún asiento ya hecho.
--   PREVISIÓN · erp.cash_forecast(empresa, fecha, modo): una fila por semana, fila de la previsión y documento, con lo
--           que ya está en el ERP colocado en la semana en la que se cobrará o pagará (13 semanas de lunes a domingo
--           desde la de la fecha: H5):
--             saldo inicial (las fichas de caja y banco abiertas) y crédito disponible (descubiertos y pólizas);
--             cobros y pagos de las partidas abiertas (a su vencimiento, o los cobros con el retraso real de cada
--               cliente: H2); lo vencido sin cobrar va aparte y no se suma (H1); lo vencido sin pagar, a la semana 1;
--             cuotas de préstamos y leasing (loan_schedule; el leasing, sin el IVA de la factura de la cuota);
--             IVA/IGIC liquidado sin pagar (4750) y retenciones (4751) en el plazo del trimestre, y el IVA/IGIC del
--               trimestre en curso estimado con 477 − 472 (H6; si sale a devolver, no cuenta);
--             Seguridad Social (476) a fin de mes; sueldos pendientes (465) en la semana 1; las nóminas de los meses que
--               vienen, repitiendo la última («estimado»: H3); Impuesto sobre Sociedades (4752) el 25 de julio;
--             partidas manuales con repetición semanal o mensual (H4): erp.cash_forecast_items.
--           Plazos: 1-20 del mes siguiente al trimestre y el 4.º hasta el 30 de enero (303, 420, 111, 115; el calendario
--           de la ATC del 420, pendiente de validar por Diosvely); 476, hasta el último día del mes siguiente; 4752, 25
--           días después de los 6 meses del cierre (art. 124 LIS; aquí, para un ejercicio natural).
--   RETRASO REAL · erp.partner_payment_delay(tercero): los días que tarda de media en pagar después del vencimiento
--           (cobros y pagos vigentes del módulo, ponderados por importe; nunca negativo).
--   G1 · la caja en negativo: en modo estricto no se contabiliza (control antes); en modo guiado se contabiliza y sale
--           en «Saldos al revés» (control después). Hasta ahora la 570 la bloqueaba en los dos modos (v0.13.0).
--           erp.cash_check dice si el pago se bloqueará («blocked»).
-- Pruebas: fase 88 (nueva), fase 87 y fase 8 (G1 en los dos modos) y la guardiana (fase 80). Se puede ejecutar dos veces.
-- =====================================================================

-- ---------- G1 · la caja que no puede quedar al revés: solo en modo estricto ----------
create or replace function erp.tg_entry_check_inverse()
returns trigger language plpgsql set jit = off as $$
declare
  r record;
begin
  -- Diarios importados: los saldos inversos se SEÑALAN (informe de saldos anómalos), no se bloquean
  if coalesce(current_setting('erp.import_engine', true), '') = 'on' then
    return new;
  end if;
  -- 0104 · G1: en modo guiado (control después) tampoco se bloquean; salen en «Saldos al revés»
  if (select c.control_mode from erp.companies c where c.id = new.company_id) = 'guided' then
    return new;
  end if;
  for r in
    select g.account_no, g.name, n.nature,
           (select coalesce(sum(l2.debit - l2.credit), 0)
              from erp.journal_lines l2
              join erp.journal_entries e2 on e2.id = l2.entry_id
             where l2.gl_account_id = g.id and e2.status = 'posted'
               and e2.fiscal_year_id = new.fiscal_year_id and e2.posting_date <= new.posting_date) as bal
    from (select distinct gl_account_id from erp.journal_lines where entry_id = new.id) x
    join erp.gl_accounts g on g.id = x.gl_account_id and g.block_inverse_balance
    cross join lateral erp.balance_nature(g.account_no) n
  loop
    if (r.nature = 'debit' and r.bal < 0) or (r.nature = 'credit' and r.bal > 0) then
      raise exception 'Account % (%) would have a % balance of % on %: it is blocked for inverse balances',
        r.account_no, r.name, case when r.bal < 0 then 'credit' else 'debit' end, abs(r.bal), new.posting_date;
    end if;
  end loop;
  return new;
end $$;

-- El aviso antes de pagar o traspasar dice también si se bloqueará (caja en negativo y modo estricto)
create or replace function erp.cash_check(p_company uuid, p_account_no text, p_date date, p_amount numeric) returns jsonb
language plpgsql stable security definer set search_path = erp, public as $$
declare v_acc erp.gl_accounts; v_ca erp.cash_accounts; v_bal numeric; v_after numeric; v_kind text; v_mode text;
begin
  if not erp.can_read(p_company) then raise exception 'Not allowed'; end if;
  select * into v_acc from erp.gl_accounts where company_id = p_company and account_no = p_account_no;
  if not found then return null; end if;
  select * into v_ca from erp.cash_accounts where gl_account_id = v_acc.id;
  select control_mode into v_mode from erp.companies where id = p_company;
  v_kind := coalesce(v_ca.kind, case when v_acc.account_no ~ '^57[01]' then 'cash' else 'bank' end);
  v_bal := erp.cash_balance(v_acc.id, p_date);
  v_after := v_bal - coalesce(p_amount, 0);
  return jsonb_build_object('balance', v_bal, 'after', v_after, 'kind', v_kind, 'limit', coalesce(v_ca.limit_amount, 0),
    'mode', v_mode,
    'blocked', v_kind = 'cash' and v_after < -0.005 and v_acc.block_inverse_balance and v_mode = 'strict',
    'warning', case when v_kind = 'cash' and v_after < -0.005 then 'cash_negative'
                    when v_kind <> 'cash' and v_after < -coalesce(v_ca.limit_amount, 0) - 0.005 then 'over_limit' end);
end $$;

-- ---------- H4 · las partidas manuales de la previsión ----------
create table if not exists erp.cash_forecast_items (
  id            uuid primary key default gen_random_uuid(),
  company_id    uuid not null references erp.companies(id) on delete cascade,
  item_date     date not null,
  amount        numeric(14,2) not null check (amount <> 0),   -- > 0 entra · < 0 sale
  description   text not null check (btrim(description) <> ''),
  repeat        text not null default 'none' check (repeat in ('none', 'weekly', 'monthly')),
  repeat_until  date,
  created_by    uuid default auth.uid(),
  created_at    timestamptz not null default now(),
  check (repeat_until is null or repeat_until >= item_date)
);
comment on table erp.cash_forecast_items is
  'Manual items of the 13-week cash forecast (rent, expected sales, a capital increase…). They are never posted.';
create index if not exists cash_forecast_items_company on erp.cash_forecast_items (company_id, item_date);
alter table erp.cash_forecast_items enable row level security;
drop policy if exists read on erp.cash_forecast_items;
create policy read on erp.cash_forecast_items for select to authenticated using (erp.can_read(company_id));
revoke all on erp.cash_forecast_items from anon, public;
grant select on erp.cash_forecast_items to authenticated;   -- se escriben con erp.save_forecast_item

create or replace function erp.save_forecast_item(p jsonb) returns uuid
language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid := (p->>'company_id')::uuid; v_id uuid := nullif(p->>'id', '')::uuid; v_repeat text;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to change this company'; end if;
  if nullif(p->>'item_date', '') is null then raise exception 'The forecast item date is required'; end if;
  if coalesce((p->>'amount')::numeric, 0) = 0 then raise exception 'The forecast item amount cannot be zero'; end if;
  if btrim(coalesce(p->>'description', '')) = '' then raise exception 'Write what the forecast item is'; end if;
  v_repeat := coalesce(nullif(p->>'repeat', ''), 'none');
  if v_repeat not in ('none', 'weekly', 'monthly') then raise exception 'Invalid repetition: %', v_repeat; end if;
  if v_id is null then
    insert into erp.cash_forecast_items (company_id, item_date, amount, description, repeat, repeat_until)
    values (v_company, (p->>'item_date')::date, (p->>'amount')::numeric, btrim(p->>'description'), v_repeat,
            case when v_repeat = 'none' then null else nullif(p->>'repeat_until', '')::date end)
    returning id into v_id;
  else
    update erp.cash_forecast_items set item_date = (p->>'item_date')::date, amount = (p->>'amount')::numeric,
           description = btrim(p->>'description'), repeat = v_repeat,
           repeat_until = case when v_repeat = 'none' then null else nullif(p->>'repeat_until', '')::date end
    where id = v_id and company_id = v_company;
    if not found then raise exception 'Forecast item not found (or no permission)'; end if;
  end if;
  return v_id;
end $$;

create or replace function erp.delete_forecast_item(p_item uuid) returns void
language plpgsql security definer set search_path = erp, public as $$
begin
  delete from erp.cash_forecast_items i where i.id = p_item and erp.can_write(i.company_id);
  if not found then raise exception 'Forecast item not found (or no permission)'; end if;
end $$;

-- ---------- H2 · lo que tarda de verdad un tercero en pagar (o en cobrarle) ----------
create or replace function erp.partner_payment_delay(p_partner uuid) returns int
language sql stable security definer set search_path = erp, public as $$
  select greatest(0, coalesce(round(sum((p.payment_date - coalesce(i.due_date, i.invoice_date)) * a.amount)
                                      / nullif(sum(a.amount), 0)), 0))::int
  from erp.payment_applications a
  join erp.payments p on p.id = a.payment_id
  join erp.invoices i on i.id = a.invoice_id
  where i.partner_id = p_partner and erp.can_read(i.company_id)
    and p.cancelled_on is null and p.cancel_entry_id is null and a.unapplied_on is null;
$$;

-- El plazo de pago del trimestre de una fecha (303, 420, 111, 115): 20 del mes siguiente; el 4.º, 30 de enero
create or replace function erp.quarter_tax_deadline(p_date date) returns date
language sql immutable as $$
  select case when extract(quarter from p_date) = 4 then make_date(extract(year from p_date)::int + 1, 1, 30)
              else (date_trunc('quarter', p_date) + interval '3 months')::date + 19 end;
$$;

-- ---------- La previsión ----------
-- El saldo acreedor de unas cuentas a una fecha, partido en lo de antes y lo nuevo (abonos desde p_from; lo pagado
-- se descuenta primero de lo antiguo): sirve para poner cada parte en su plazo
create or replace function erp.forecast_split(p_company uuid, p_prefix text, p_date date, p_from date,
                                              out older numeric, out recent numeric)
language sql stable security definer set search_path = erp, public as $$
  with m as (
    select coalesce(sum(jl.credit - jl.debit), 0) as b,
           coalesce(sum(jl.credit) filter (where e.posting_date >= p_from), 0) as r
    from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
    join erp.gl_accounts g on g.id = jl.gl_account_id join erp.fiscal_years fy on fy.id = e.fiscal_year_id
    where g.company_id = p_company and g.account_no like p_prefix || '%' and e.status = 'posted'
      and e.posting_date <= p_date and p_date between fy.starting_date and fy.ending_date)
  select greatest(0, b - least(greatest(b, 0), r)), least(greatest(b, 0), r) from m;
$$;

-- Las filas, cada una con su fecha (erp.cash_forecast las pone en su semana)
create or replace function erp.cash_forecast_rows(p_company uuid, p_date date, p_mode text)
returns table (line text, flow_date date, amount numeric, estimated boolean, doc_id uuid, doc text, partner text)
language plpgsql stable security definer set search_path = erp, public as $$
#variable_conflict use_column
declare
  v_date  date := coalesce(p_date, current_date);
  v_ws    date := date_trunc('week', coalesce(p_date, current_date))::date;   -- el lunes de la semana (H5)
  v_end   date;
  v_bal   numeric;
  v_run   record;
  v_net   numeric; v_ss numeric; v_irpf numeric; v_old numeric; v_new numeric; v_pref text; v_line text;
  m       date;
begin
  if not erp.can_read(p_company) then raise exception 'Not allowed'; end if;
  if p_mode not in ('due', 'delay') then raise exception 'Invalid forecast mode: %', p_mode; end if;
  v_end := v_ws + 13 * 7 - 1;

  -- Saldo inicial: las fichas de caja y banco abiertas · crédito: descubiertos y lo que queda de las pólizas
  return query
  select 'opening'::text, null::date, coalesce(sum(erp.cash_balance(ca.gl_account_id, v_date)), 0), false, null::uuid, null::text, null::text
  from erp.cash_accounts ca where ca.company_id = p_company and ca.active and ca.kind in ('cash', 'bank');
  return query
  select 'credit'::text, null::date, coalesce(sum(case when ca.kind = 'bank' then ca.limit_amount
                                           else greatest(0, ca.limit_amount + erp.cash_balance(ca.gl_account_id, v_date)) end), 0),
         false, null::uuid, null::text, null::text
  from erp.cash_accounts ca where ca.company_id = p_company and ca.active and ca.kind in ('bank', 'credit_line');

  -- Cobros y pagos de las partidas abiertas (H1, H2)
  return query
  select case when o.invoice_type = 'sale' and o.due_date < v_date then 'overdue_collections'
              when o.invoice_type = 'sale' then 'collections' else 'payments' end,
         case when o.invoice_type = 'sale' and o.due_date < v_date then o.due_date
              when o.invoice_type = 'sale' and p_mode = 'delay' then o.due_date + erp.partner_payment_delay(o.partner_id)
              when o.invoice_type = 'sale' then o.due_date
              else greatest(o.due_date, v_date) end,
         (case when o.invoice_type = 'sale' then o.pending else -o.pending end)::numeric,
         false, o.invoice_id, coalesce(o.external_document_no, o.invoice_no), o.partner_name
  from erp.open_items(p_company, v_date) o
  where abs(o.pending) > 0.005;

  -- Cuotas de préstamos y leasing
  return query
  select 'loans'::text, s.due_date, -s.payment::numeric, false, l.id, coalesce(l.description, l.kind) || ' · ' || s.n, null::text
  from erp.loan_schedule s join erp.loans l on l.id = s.loan_id
  where s.company_id = p_company and s.due_date between v_date and v_end;

  -- IVA/IGIC liquidado sin pagar (4750) y retenciones (4751): lo del trimestre anterior, en su plazo (vencido: ya);
  -- lo del trimestre en curso, en el suyo
  for v_pref, v_line in select * from (values ('4750', 'tax'), ('4751', 'withholdings')) x loop
    select * into v_old, v_new from erp.forecast_split(p_company, v_pref, v_date, date_trunc('quarter', v_date)::date);
    if v_old > 0.005 then
      return query select v_line, greatest(v_date, erp.quarter_tax_deadline((date_trunc('quarter', v_date) - interval '1 day')::date)),
                          -v_old, false, null::uuid, v_pref, null::text;
    end if;
    if v_new > 0.005 then
      return query select v_line, erp.quarter_tax_deadline(v_date), -v_new, false, null::uuid, v_pref, null::text;
    end if;
  end loop;
  -- H6 · el IVA/IGIC del trimestre en curso, estimado: 477 − 472 a la fecha (a devolver no cuenta)
  select coalesce(sum(jl.credit - jl.debit), 0) into v_bal
  from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id join erp.gl_accounts g on g.id = jl.gl_account_id
  join erp.fiscal_years fy on fy.id = e.fiscal_year_id
  where g.company_id = p_company and (g.account_no like '477%' or g.account_no like '472%') and e.status = 'posted'
    and e.posting_date <= v_date and v_date between fy.starting_date and fy.ending_date;
  if v_bal > 0.005 then
    return query select 'tax'::text, erp.quarter_tax_deadline(v_date), -v_bal, true, null::uuid, '477 − 472'::text, null::text;
  end if;

  -- Seguridad Social (476): lo de antes de este mes, a fin de mes; lo de este mes, a fin del siguiente ·
  -- sueldos pendientes (465): ya
  select * into v_old, v_new from erp.forecast_split(p_company, '476', v_date, date_trunc('month', v_date)::date);
  if v_old > 0.005 then
    return query select 'social_security'::text, (date_trunc('month', v_date) + interval '1 month - 1 day')::date,
                        -v_old, false, null::uuid, '476'::text, null::text;
  end if;
  if v_new > 0.005 then
    return query select 'social_security'::text, (date_trunc('month', v_date) + interval '2 months - 1 day')::date,
                        -v_new, false, null::uuid, '476'::text, null::text;
  end if;
  select coalesce(sum(jl.credit - jl.debit), 0) into v_bal
  from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id join erp.gl_accounts g on g.id = jl.gl_account_id
  join erp.fiscal_years fy on fy.id = e.fiscal_year_id
  where g.company_id = p_company and g.account_no like '465%' and e.status = 'posted' and e.posting_date <= v_date
    and v_date between fy.starting_date and fy.ending_date;
  if v_bal > 0.005 then
    return query select 'payroll'::text, v_date, -v_bal, false, null::uuid, '465'::text, null::text;
  end if;

  -- H3 · las nóminas de los meses que vienen, repitiendo la última (neto a fin de mes, Seguridad Social al mes
  -- siguiente, IRPF en el plazo de su trimestre)
  select r.* into v_run from erp.payroll_runs r
  where r.company_id = p_company and r.status = 'posted' and r.period <= v_end order by r.period desc limit 1;
  if found then
    select coalesce(sum(jl.credit - jl.debit) filter (where g.account_no like '465%'), 0),
           coalesce(sum(jl.credit - jl.debit) filter (where g.account_no like '476%'), 0),
           coalesce(sum(jl.credit - jl.debit) filter (where g.account_no like '4751%'), 0)
      into v_net, v_ss, v_irpf
    from erp.journal_lines jl join erp.gl_accounts g on g.id = jl.gl_account_id where jl.entry_id = v_run.entry_id;
    m := (date_trunc('month', v_run.period) + interval '2 months - 1 day')::date;   -- el fin del mes siguiente
    while m <= v_end loop
      if m >= v_date and v_net > 0 then return query select 'payroll'::text, m, -v_net, true, null::uuid, to_char(m, 'MM/YYYY'), null::text; end if;
      if (date_trunc('month', m) + interval '2 months - 1 day')::date between v_date and v_end and v_ss > 0 then
        return query select 'social_security'::text, (date_trunc('month', m) + interval '2 months - 1 day')::date, -v_ss, true, null::uuid,
                                       to_char(m, 'MM/YYYY'), null::text;
      end if;
      if erp.quarter_tax_deadline(m) between v_date and v_end and v_irpf > 0 then
        return query select 'withholdings'::text, erp.quarter_tax_deadline(m), -v_irpf, true, null::uuid, to_char(m, 'MM/YYYY'), null::text;
      end if;
      m := (date_trunc('month', m) + interval '2 months - 1 day')::date;
    end loop;
  end if;

  -- Impuesto sobre Sociedades (4752): el 25 de julio (ejercicio natural)
  select coalesce(sum(jl.credit - jl.debit), 0) into v_bal
  from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id join erp.gl_accounts g on g.id = jl.gl_account_id
  where g.company_id = p_company and g.account_no like '4752%' and e.status = 'posted' and e.posting_date <= v_date;
  if v_bal > 0.005 then
    return query select 'corporate_tax'::text,
      case when v_date <= make_date(extract(year from v_date)::int, 7, 25) then make_date(extract(year from v_date)::int, 7, 25)
           else make_date(extract(year from v_date)::int + 1, 7, 25) end, -v_bal, false, null::uuid, '4752'::text, null::text;
  end if;

  -- H4 · partidas manuales, con su repetición
  return query
  select 'manual'::text, d::date, i.amount::numeric, false, i.id, i.description, null::text
  from erp.cash_forecast_items i
  cross join lateral generate_series(i.item_date,
           case i.repeat when 'none' then i.item_date else least(coalesce(i.repeat_until, v_end), v_end) end,
           case i.repeat when 'weekly' then interval '1 week' else interval '1 month' end) d
  where i.company_id = p_company and d::date between v_date and v_end;

  return;
end $$;


create or replace function erp.cash_forecast(p_company uuid, p_date date default null, p_mode text default 'delay')
returns table (week_no int, week_start date, line text, flow_date date, amount numeric, estimated boolean,
               doc_id uuid, doc text, partner text)
language sql stable security definer set search_path = erp, public as $$
  with w as (select date_trunc('week', coalesce(p_date, current_date))::date as ws)
  select case when f.line in ('opening', 'credit', 'overdue_collections') then 0
              else greatest(1, (f.flow_date - w.ws) / 7 + 1) end,
         case when f.line in ('opening', 'credit', 'overdue_collections') then null
              else w.ws + (greatest(1, (f.flow_date - w.ws) / 7 + 1) - 1) * 7 end,
         f.line, f.flow_date, round(f.amount, 2), f.estimated, f.doc_id, f.doc, f.partner
  from erp.cash_forecast_rows(p_company, coalesce(p_date, current_date), coalesce(p_mode, 'delay')) f, w
  where f.line in ('opening', 'credit', 'overdue_collections') or f.flow_date <= w.ws + 13 * 7 - 1
  order by 1, f.line, f.flow_date;
$$;

revoke all on function erp.save_forecast_item(jsonb), erp.delete_forecast_item(uuid), erp.partner_payment_delay(uuid),
  erp.cash_forecast(uuid, date, text), erp.cash_forecast_rows(uuid, date, text), erp.quarter_tax_deadline(date), erp.forecast_split(uuid, text, date, date) from public, anon;
grant execute on function erp.save_forecast_item(jsonb), erp.delete_forecast_item(uuid), erp.partner_payment_delay(uuid),
  erp.cash_forecast(uuid, date, text) to authenticated;
