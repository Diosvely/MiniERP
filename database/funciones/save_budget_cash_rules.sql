-- =====================================================================
-- erp.save_budget_cash_rules · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0124_master_budget 0125_management_forecast   →   la vigente es la de 0125_management_forecast
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_budget_cash_rules(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; c jsonb; d record; v_days int; v_day int; v_rate numeric; v_mat text[]; n int := 0; v_id uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  for c in select * from jsonb_array_elements(coalesce(p->'rules', '[]'::jsonb)) loop
    select * into d from erp.budget_cash_rules_of(v_company) r where r.concept = c->>'concept';
    if not found then raise exception 'Unknown cash rule: %', c->>'concept'; end if;
    v_days := case when d.pay_rule = 'days' then coalesce((c->>'days')::int, d.days) end;
    v_day  := case when d.pay_rule = 'quarter' then coalesce((c->>'pay_day')::int, d.pay_day) end;
    v_rate := coalesce((c->>'rate')::numeric, d.rate);
    if v_days is not null and v_days not between 0 and 365 then raise exception 'Cash rule %: the days go from 0 to 365 (not %)', d.concept, v_days; end if;
    if v_day is not null and v_day not between 1 and 31 then raise exception 'Cash rule %: the payment day goes from 1 to 31 (not %)', d.concept, v_day; end if;
    if v_rate not between 0 and 100 then raise exception 'Cash rule %: the rate goes from 0 to 100 (not %)', d.concept, v_rate; end if;
    v_mat := case when d.concept in ('purchases_fresh', 'purchases_food', 'purchases_packaging')
                  then coalesce((select array_agg(distinct btrim(x)) from jsonb_array_elements_text(c->'materials') x where btrim(x) <> ''), d.materials)
                  else '{}' end;
    insert into erp.budget_cash_rules (company_id, concept, days, pay_day, rate, materials)
    values (v_company, d.concept, v_days, v_day, v_rate, coalesce(v_mat, '{}'))
    on conflict (company_id, concept) do update set days = excluded.days, pay_day = excluded.pay_day, rate = excluded.rate,
      materials = excluded.materials, updated_at = now();
    n := n + 1;
  end loop;
  for v_id in select id from erp.budgets where company_id = v_company and status = 'approved' loop
    perform erp.budget_cash_build(v_id);
  end loop;
  return jsonb_build_object('rules', n);
end $function$
;
