-- =====================================================================
-- erp.budget_engine_online · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0136_budget_engines   →   la vigente es la de 0136_budget_engines
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_engine_online(p_model uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare b erp.budget_models; h jsonb; c jsonb; g erp.goods_families; m int; v_sort int := 0; v_orders numeric; v_taxed numeric; v_price numeric; v_cost numeric; v_rate numeric;
  v_prod numeric; v_ship numeric; v_tax numeric; v_ret numeric; v_right numeric; v_ret0 numeric; v_right0 numeric; v_buy numeric; v_fee numeric; v_name text; v_en text; v_rt numeric;
begin
  select * into b from erp.budget_models where id = p_model; h := b.assumptions;
  for c in select * from jsonb_array_elements(h->'channels') loop
    v_sort := v_sort + 1; g := null;
    select * into g from erp.goods_families where company_id = b.company_id and code = c->>'code';
    v_name := coalesce(c->>'name', g.name, c->>'code'); v_en := coalesce(c->>'name_en', g.name_en); v_rt := coalesce((c->>'returns_taxed')::numeric, 0);
    -- lo que vuelve en enero es lo que se esperaba al cierre del año anterior
    select r.expected, r.right_target into v_ret0, v_right0 from erp.return_months r where r.family_id = g.id and r.year = b.year - 1 and r.month = 12;
    v_ret0 := coalesce(v_ret0, 0); v_right0 := coalesce(v_right0, 0);
    for m in 1..12 loop
      v_price := erp.budget_at(h->'price', m); v_cost := erp.budget_at(h->'cost', m); v_rate := erp.budget_at(h->'tax', m, 0);
      if c->'orders' is not null then v_orders := erp.budget_at(c->'orders', m);
      else select coalesce(sum(l.orders), 0) into v_orders from erp.daily_sales_lines l join erp.daily_sales s on s.id = l.daily_sales_id
           where l.family_id = g.id and s.sale_date between make_date(b.year - 1, m, 1) and (make_date(b.year - 1, m, 1) + interval '1 month')::date - 1; end if;
      v_orders := round(v_orders * (1 + erp.budget_at(c->'growth', m) / 100), 0);
      v_taxed := round(v_orders * erp.budget_at(c->'taxed', m) / 100, 0);
      v_prod := round(v_orders * v_price, 2); v_ship := round((v_orders - v_taxed) * erp.budget_at(c->'shipping', m), 2);
      v_tax := round(v_taxed * v_price * v_rate / 100, 2); v_ret := round(v_prod * erp.budget_at(c->'returns', m) / 100, 2);
      v_right := case when v_price = 0 then 0 else round(v_ret * v_cost / v_price * erp.budget_at(h->'resale', m) / 100, 2) end;
      v_fee := case when c->>'kind' = 'marketplace' then round(v_prod * erp.budget_at(c->'fee_pct', m) / 100, 2)
                    else round((v_prod + v_ship + v_tax) * erp.budget_at(c->'fee_pct', m) / 100, 2) end + round(v_orders * erp.budget_at(c->'fee_fixed', m), 2);
      v_buy := round(v_orders * v_cost, 2) - v_right0;
      insert into erp.budget_model_lines (model_id, company_id, month, section, concept, label, label_en, sort, amount, tax, flow, party, item, cash_date, cash_concept)
      select b.id, b.company_id, m, q.sec, q.con, v_name, v_en, v_sort, q.v, q.t, q.fl, q.pa, q.it, case when q.fl <> 'none' then erp.budget_due(b.year, m, q.d, q.n) end, q.cc
      from (values
        ('income',   'orders',        v_prod,  v_tax, 'collection', 'customers', null,               15, 0, 'sales'),
        ('income',   'returns',       -v_ret,  0,     'none',       null,        'refund_liability', 1,  0, null),
        ('income',   'shipping',      v_ship,  0,     'collection', 'customers', null,               15, 0, 'sales'),
        ('variable', 'cost_of_sales', v_buy,   round(v_buy * v_rate / 100, 2), 'payment', 'suppliers', null, coalesce((h->>'purchase_day')::int, 15), coalesce((h->>'purchase_days')::int, 30), 'purchases_other'),
        ('variable', 'cost_of_sales', v_right0 - v_right, 0, 'none',  null,      'stock',            1,  0, null),
        ('variable', case when c->>'kind' = 'marketplace' then 'marketplace_fee' else 'gateway_fee' end, v_fee, 0, 'payment', 'creditors', null, 15, 0, 'services'),
        ('variable', 'shipping_cost', round(v_orders * erp.budget_at(h->'ship_cost', m), 2), round(v_taxed * erp.budget_at(h->'ship_taxed', m) * v_rate / 100, 2), 'payment', 'creditors', null, 31, 0, 'services'),
        -- la devolución del dinero de lo que vuelve, con su IGIC
        ('balance',  'refunds',       v_ret0,  round(v_ret0 * v_rt / 100 * v_rate / 100, 2), 'payment', 'customers', 'refund_liability', 15, 0, 'refunds')
      ) q(sec, con, v, t, fl, pa, it, d, n, cc) where q.v <> 0;
      v_ret0 := v_ret; v_right0 := v_right;
    end loop;
  end loop;
end $function$
;
