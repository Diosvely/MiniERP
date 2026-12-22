-- =====================================================================
-- erp.budget_engine_retail · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0136_budget_engines   →   la vigente es la de 0136_budget_engines
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_engine_retail(p_model uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare b erp.budget_models; h jsonb; f jsonb; g erp.goods_families; m int; n int; i int; v_sort int := 0; v_base numeric; v_sales numeric; v_cost numeric; v_shrink numeric;
  v_tax numeric; v_rate numeric; v_margin numeric; v_days int; v_name text; v_dates jsonb; v_card numeric[] := array_fill(0::numeric, array[12]);
begin
  select * into b from erp.budget_models where id = p_model; h := b.assumptions;
  v_dates := case when jsonb_array_length(coalesce(h->'invoice_days', '[]')) = 0 then '[15]'::jsonb else h->'invoice_days' end; n := jsonb_array_length(v_dates);
  for f in select * from jsonb_array_elements(h->'families') loop
    v_sort := v_sort + 1; g := null;
    select * into g from erp.goods_families where company_id = b.company_id and code = f->>'code';
    if g.id is null and (f->'sales' is null or f->'margin' is null) then raise exception 'Family % does not exist: write its sales and its margin', f->>'code'; end if;
    v_margin := coalesce((f->>'margin')::numeric, g.target_margin);
    v_rate := coalesce((f->>'tax')::numeric, (select rate_pct from erp.tax_codes where code = g.tax_code), 0);
    v_days := coalesce((f->>'days')::int, g.payment_days, 30); v_name := coalesce(f->>'name', g.name, f->>'code');
    for m in 1..12 loop
      if f->'sales' is not null then v_base := erp.budget_at(f->'sales', m);
      else select coalesce(sum(l.base), 0) into v_base from erp.daily_sales_lines l join erp.daily_sales s on s.id = l.daily_sales_id
           where l.family_id = g.id and s.sale_date between make_date(b.year - 1, m, 1) and (make_date(b.year - 1, m, 1) + interval '1 month')::date - 1; end if;
      v_sales := round(v_base * (1 + erp.budget_at(coalesce(f->'growth', h->'growth'), m) / 100), 2);
      continue when v_sales = 0;
      v_tax := round(v_sales * v_rate / 100, 2); v_card[m] := v_card[m] + v_sales + v_tax;
      insert into erp.budget_model_lines (model_id, company_id, month, section, concept, label, label_en, sort, amount, tax, flow, party, cash_date, cash_concept)
      values (b.id, b.company_id, m, 'income', 'sales', v_name, coalesce(f->>'name_en', g.name_en), v_sort, v_sales, v_tax, 'collection', 'customers', erp.budget_due(b.year, m, 15, 0), 'sales');
      v_cost := erp.goods_theoretical_cost(v_sales, v_margin); v_shrink := round(v_sales * erp.budget_at(f->'shrinkage', m) / 100, 2);
      for i in 1..n loop
        insert into erp.budget_model_lines (model_id, company_id, month, section, concept, label, label_en, sort, amount, tax, flow, party, cash_date, cash_concept)
        select b.id, b.company_id, m, 'variable', q.c, v_name, coalesce(f->>'name_en', g.name_en), v_sort, erp.budget_part(q.v, i, n),
               erp.budget_part(round(q.v * v_rate / 100, 2), i, n), 'payment', 'suppliers', erp.budget_due(b.year, m, (v_dates->>(i - 1))::int, v_days), 'purchases_other'
        from (values ('cost_of_sales', v_cost), ('shrinkage', v_shrink)) q(c, v) where q.v <> 0;
      end loop;
    end loop;
  end loop;
  insert into erp.budget_model_lines (model_id, company_id, month, section, concept, sort, amount, flow, party, cash_date, cash_concept)
  select b.id, b.company_id, q.m, 'variable', 'card_fee', 90, q.v, 'payment', 'creditors', erp.budget_due(b.year, q.m, 15, 0), 'services'
  from (select x.m, round(v_card[x.m] * erp.budget_at(h->'card_share', x.m) / 100 * erp.budget_at(h->'card_fee', x.m) / 100, 2) as v from generate_series(1, 12) x(m)) q where q.v <> 0;
end $function$
;
