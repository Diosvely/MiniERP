-- =====================================================================
-- erp.post_tax_settlement · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0012_tax_settlement 0161_tax_year_end 0162_pro_rata_cost   →   la vigente es la de 0162_pro_rata_cost
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.post_tax_settlement(p_company uuid, p_tax_type text, p_year integer, p_quarter integer, p_refund boolean DEFAULT false, p_accept_difference boolean DEFAULT false)
 RETURNS TABLE(settlement_id uuid, entry_no integer, final_result numeric, outcome text)
 LANGUAGE plpgsql
 SET jit TO 'off'
AS $function$
declare
  c         jsonb;
  pr        jsonb;   -- 0162
  v_fy      erp.fiscal_years;
  v_entry   uuid;
  v_no      int;
  v_id      uuid;
begin
  if not erp.can_write(p_company) then
    raise exception 'No permission to post tax settlements in this company';
  end if;
  perform pg_advisory_xact_lock(hashtext('settlement/' || p_company || '/' || p_tax_type));

  if exists (select 1 from erp.tax_settlements s where s.company_id = p_company and s.tax_type = p_tax_type
             and s.status = 'posted' and (s.year, s.quarter) >= (p_year, p_quarter)) then
    raise exception 'Quarter %T % (or a later one) is already settled', p_quarter, p_year;
  end if;

  c := erp.tax_settlement_calc(p_company, p_tax_type, p_year, p_quarter, p_refund);
  -- Control auditor: lo que se declara (libro registro) debe coincidir con la contabilidad (472/477).
  -- Si no coincide, hay que aceptarlo expresamente y la diferencia queda guardada en la liquidación.
  if (c->>'difference')::numeric <> 0 and not p_accept_difference then
    raise exception 'The invoice register and the tax accounts differ by %: review manual entries on 472/477 before settling',
      c->>'difference';
  end if;
  -- 0161: dos desvíos opuestos dejan el neto a cero. También se aceptan a propósito
  if ((c->>'difference_output')::numeric <> 0 or (c->>'difference_input')::numeric <> 0) and not p_accept_difference then
    raise exception 'The invoice register and the tax accounts differ on each side, output % and input %: review manual entries on 472/477 before settling',
      c->>'difference_output', c->>'difference_input';
  end if;

  -- 0162: la prorrata definitiva se regulariza en la última liquidación del año (Ley 37/1992, art. 105.Cuatro; Ley 20/1991, art. 38.3)
  if p_quarter = 4 and exists (select 1 from erp.pro_rata x where x.company_id = p_company and x.tax_type = p_tax_type and x.year = p_year) then
    pr := erp.pro_rata_calc(p_company, p_tax_type, p_year);
    if not (pr->>'regularized')::boolean then
      raise exception 'The % pro rata of % is not regularized: do it before settling Q4 (adjustment %)', p_tax_type, p_year, pr->>'current_adjustment';
    end if;
    if (pr->>'outdated')::boolean then
      raise exception 'The % pro rata regularization of % is out of date: undo it and repeat it before settling Q4 (posted %, now %)', p_tax_type, p_year,
        coalesce(pr->>'adjustment', '0'), pr->>'current_adjustment';
    end if;
  end if;

  perform set_config('erp.tax_settlement_engine', 'on', true);

  if jsonb_array_length(c->'lines') > 0 then
    select * into v_fy from erp.fiscal_years
    where company_id = p_company and (c->>'period_end')::date between starting_date and ending_date;
    if v_fy.id is null then
      raise exception 'No fiscal year for %', c->>'period_end';
    end if;
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
    values (p_company, v_fy.id, (c->>'period_end')::date,
            'Liquidación ' || case p_tax_type when 'VAT' then 'IVA' else 'IGIC' end || ' ' || p_quarter || 'T ' || p_year
              || ' (modelo ' || (c->>'form') || ')',
            (c->>'form') || '-' || p_year || '-' || p_quarter || 'T')
    returning id into v_entry;

    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit)
    select v_entry, p_company, x.ord, g.id, (x.l->>'debit')::numeric, (x.l->>'credit')::numeric
    from jsonb_array_elements(c->'lines') with ordinality as x(l, ord)
    join erp.gl_accounts g on g.company_id = p_company and g.account_no = x.l->>'account_no';

    v_no := erp.post_entry(v_entry);
  end if;

  insert into erp.tax_settlements (company_id, tax_type, year, quarter, period_start, period_end, output_tax, input_tax,
                                   carry_applied, final_result, register_difference, outcome, entry_id,
                                   difference_output, difference_input)   -- 0161
  values (p_company, p_tax_type, p_year, p_quarter, (c->>'period_start')::date, (c->>'period_end')::date,
          (c->>'output_tax')::numeric, (c->>'input_tax')::numeric, (c->>'carry_applied')::numeric,
          (c->>'final_result')::numeric, (c->>'difference')::numeric, c->>'outcome', v_entry,
          (c->>'difference_output')::numeric, (c->>'difference_input')::numeric)
  returning id into v_id;

  perform set_config('erp.tax_settlement_engine', 'off', true);
  return query select v_id, v_no, (c->>'final_result')::numeric, c->>'outcome';
end $function$
;
