-- =====================================================================
-- erp.register_subsequent_event · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0137_errors_estimates_related   →   la vigente es la de 0137_errors_estimates_related
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.register_subsequent_event(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_co uuid := (p->>'company_id')::uuid; v_year int := (p->>'year')::int; v_date date := nullif(p->>'event_date', '')::date;
  v_kind text := p->>'kind'; v_desc text := btrim(coalesce(p->>'description', '')); v_eff numeric := round(nullif(p->>'estimated_effect', '')::numeric, 2);
  v_partner uuid := nullif(p->>'partner_id', '')::uuid; v_fy erp.fiscal_years; v_max date; v_imp uuid[] := '{}'; v_ent uuid[] := '{}';
  o record; r record; d erp.gl_accounts; c erp.gl_accounts; v_entry uuid; v_id uuid;
begin
  if v_co is null or not erp.can_write(v_co) then raise exception 'No permission to write in this company'; end if;
  if v_kind is null or v_kind not in ('adjusts', 'disclosure') then raise exception 'Answer first: did it already exist at year end?'; end if;
  if v_desc = '' then raise exception 'Explain what happened'; end if;
  select * into v_fy from erp.fiscal_years where company_id = v_co and year = v_year;
  if not found then raise exception 'Fiscal year % does not exist', v_year; end if;
  if v_fy.status <> 'open' then raise exception 'Fiscal year % is closed', v_year; end if;
  if exists (select 1 from erp.accounts_formulations where company_id = v_co and year = v_year) then
    raise exception 'The annual accounts of % are already formulated', v_year;
  end if;
  v_max := erp.formulation_limit(v_co, v_year);
  if v_date is null or v_date <= v_fy.ending_date or v_date > v_max then
    raise exception 'A subsequent event of % happens between % and % (until the accounts are formulated)', v_year, v_fy.ending_date + 1, v_max;
  end if;

  if v_kind = 'adjusts' then
    if exists (select 1 from erp.corporate_tax_returns where fiscal_year_id = v_fy.id and status = 'posted') then
      raise exception 'The corporate tax of % is already posted: cancel it first', v_year;
    end if;
    if v_partner is not null then
      if not exists (select 1 from erp.business_partners where id = v_partner and company_id = v_co and partner_type in ('customer', 'debtor')) then
        raise exception 'Choose the customer';
      end if;
      v_eff := 0;
      for o in select i.invoice_id from erp.open_items(v_co, v_fy.ending_date) i
               where i.partner_id = v_partner and i.invoice_type = 'sale' and i.pending > 0
                 and not exists (select 1 from erp.receivable_impairments x where x.invoice_id = i.invoice_id and x.status = 'active')
               order by i.invoice_date, i.invoice_no loop
        select * into r from erp.impair_receivable(jsonb_build_object('invoice_id', o.invoice_id, 'impair_date', v_fy.ending_date));
        v_imp := v_imp || r.impairment_id; v_eff := v_eff + r.amount;
        v_ent := v_ent || (select x.entry_id from erp.receivable_impairments x where x.id = r.impairment_id);
      end loop;
      if v_eff = 0 then raise exception 'That customer owed nothing at %', v_fy.ending_date; end if;
    else
      if v_eff is null or v_eff <= 0 then raise exception 'Write the amount of the adjustment'; end if;
      select * into d from erp.gl_accounts where company_id = v_co and account_no = p->>'debit_account_no' and account_type = 'posting';
      select * into c from erp.gl_accounts where company_id = v_co and account_no = p->>'credit_account_no' and account_type = 'posting';
      if d.id is null or c.id is null or d.id = c.id then raise exception 'Choose the customer, or the two accounts of the adjustment'; end if;
      if d.account_no !~ '^[67]' and c.account_no !~ '^[67]' then raise exception 'An event that adjusts changes the result: one of the accounts is group 6 or 7'; end if;
      if d.account_no ~ '^57' or c.account_no ~ '^57' then raise exception 'What was collected or paid after year end does not change the bank balance at year end'; end if;
      v_entry := erp.adjust_post(v_co, v_fy.ending_date, 'Hecho posterior del ' || to_char(v_date, 'DD/MM/YYYY') || ' · ' || v_desc, null, d.id, c.id, v_eff);
      v_ent := array[v_entry];
    end if;
  elsif v_eff is null or v_eff < 0 then raise exception 'Write the estimated effect (0 if it cannot be estimated)';
  end if;

  insert into erp.subsequent_events (company_id, year, event_date, description, kind, estimated_effect, notes, partner_id, impairment_ids, entry_ids)
  values (v_co, v_year, v_date, v_desc, v_kind, v_eff, nullif(btrim(coalesce(p->>'notes', '')), ''), case when v_kind = 'adjusts' then v_partner end, v_imp, v_ent)
  returning id into v_id;
  if v_entry is not null then perform erp.adjust_finish(v_entry); end if;
  return jsonb_build_object('id', v_id, 'kind', v_kind, 'effect', v_eff, 'entries',
    (select coalesce(jsonb_agg(e.entry_no order by e.entry_no), '[]') from erp.journal_entries e where e.id = any (v_ent)));
end $function$
;
