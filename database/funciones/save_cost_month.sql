-- =====================================================================
-- erp.save_cost_month · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0111_process_costing 0112_process_costing_wip 0113_standard_costing 0114_contribution_margin   →   la vigente es la de 0114_contribution_margin
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_cost_month(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_year int := (p->>'year')::int;
  v_month int := (p->>'month')::int;
  m erp.cost_months; c jsonb; v_center erp.cost_centers; v_prod uuid; i int := 0; v_wq numeric; v_wp numeric; v_beh text;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_year is null or v_month is null or v_month not between 1 and 12 then raise exception 'Choose the year and the month'; end if;
  if not exists (select 1 from erp.fiscal_years where company_id = v_company and year = v_year) then
    raise exception 'Fiscal year % does not exist', v_year;
  end if;
  select * into m from erp.cost_months where company_id = v_company and year = v_year and month = v_month;
  if not found then
    insert into erp.cost_months (company_id, year, month) values (v_company, v_year, v_month) returning * into m;
  elsif m.status <> 'draft' then
    raise exception 'This costing month is closed: reopen it to change it';
  end if;

  if p ? 'inputs' then
    delete from erp.cost_inputs where month_id = m.id;
    for c in select * from jsonb_array_elements(p->'inputs') loop
      i := i + 1;
      select * into v_center from erp.cost_centers where company_id = v_company and code = upper(c->>'center');
      if not found then raise exception 'Unknown cost centre: %', c->>'center'; end if;
      if v_center.kind = 'scrap' then raise exception 'The scrap centre % only shows information: it takes no costs', v_center.code; end if;
      if c->>'concept' = 'material' and v_center.kind <> 'production' then
        raise exception 'Materials go to a production centre (not to %)', v_center.code;
      end if;
      v_prod := null;
      if nullif(c->>'product', '') is not null then
        select id into v_prod from erp.cost_products where company_id = v_company and code = upper(c->>'product');
        if v_prod is null then raise exception 'Unknown product: %', c->>'product'; end if;
      end if;
      v_beh := case when c->>'concept' = 'material' then null
                    else coalesce(nullif(c->>'behavior', ''),
                                  erp.expense_behaviour_of(v_company, erp.expense_scope(v_center.kind), btrim(c->>'account')),
                                  erp.cost_default_behavior(c->>'concept', btrim(c->>'account'))) end;
      if v_beh is not null and v_beh not in ('fixed', 'variable') then raise exception 'A conversion cost is fixed or variable (not %)', v_beh; end if;
      insert into erp.cost_inputs (month_id, company_id, center_id, product_id, account, concept, description, quantity, unit, amount, sort, behavior)
      values (m.id, v_company, v_center.id, v_prod, btrim(c->>'account'), c->>'concept', btrim(c->>'description'),
              (c->>'quantity')::numeric, nullif(c->>'unit', ''), round((c->>'amount')::numeric, 2), i, v_beh);
    end loop;
  end if;

  if p ? 'flows' then
    delete from erp.cost_flows where month_id = m.id;
    for c in select * from jsonb_array_elements(p->'flows') loop
      select * into v_center from erp.cost_centers where company_id = v_company and code = upper(c->>'center');
      if not found or v_center.kind not in ('production', 'finished') then raise exception 'Unknown production centre: %', c->>'center'; end if;
      select id into v_prod from erp.cost_products where company_id = v_company and code = upper(c->>'product');
      if v_prod is null then raise exception 'Unknown product: %', c->>'product'; end if;
      v_wq := coalesce((nullif(c->>'wip_qty', ''))::numeric, 0);
      v_wp := coalesce((nullif(c->>'wip_pct', ''))::numeric, 0);
      if v_wq > 0 and v_center.kind <> 'production' then
        raise exception 'Work in progress stays in a production centre (not in %)', v_center.code;
      end if;
      if v_wq = 0 then v_wp := 0; end if;
      insert into erp.cost_flows (month_id, company_id, center_id, product_id, qty_in, qty_out, qty_scrap, wip_qty, wip_pct)
      values (m.id, v_company, v_center.id, v_prod, (c->>'qty_in')::numeric, (c->>'qty_out')::numeric,
              coalesce((c->>'qty_scrap')::numeric, 0), v_wq, v_wp);
    end loop;
  end if;

  if p ? 'sales' then
    delete from erp.cost_sales where month_id = m.id;
    for c in select * from jsonb_array_elements(p->'sales') loop
      select id into v_prod from erp.cost_products where company_id = v_company and code = upper(c->>'product');
      if v_prod is null then raise exception 'Unknown product: %', c->>'product'; end if;
      insert into erp.cost_sales (month_id, company_id, product_id, boxes) values (m.id, v_company, v_prod, (c->>'boxes')::numeric);
    end loop;
  end if;
  return m.id;
end $function$
;
