-- =====================================================================
-- erp.budget_check_assumptions · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0136_budget_engines   →   la vigente es la de 0136_budget_engines
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_check_assumptions(p_engine text, h jsonb)
 RETURNS void
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
declare k text; x jsonb; v_keys text[]; v_big constant numeric := 1000000000;
begin
  if h is null or jsonb_typeof(h) <> 'object' then raise exception 'Write the budget assumptions'; end if;
  v_keys := array['fixed', 'payroll', 'tax_rate'] || case p_engine
    when 'retail' then array['growth', 'families', 'card_share', 'card_fee', 'invoice_days']
    when 'online' then array['price', 'cost', 'channels', 'resale', 'tax', 'ship_cost', 'ship_taxed', 'purchase_day', 'purchase_days']
    when 'hotel' then array['occupancy', 'adr', 'rooms', 'fb', 'fb_cost', 'commission', 'amenities', 'credit_share', 'credit_days', 'deposits', 'tax', 'food_tax', 'food_day', 'food_days']
    when 'services' then array['fees', 'fee_days', 'hours', 'rate', 'realization', 'hour_days', 'tax', 'outlays', 'outlay_days']
    when 'construction' then array['new_contracts', 'collect_days', 'retention', 'sub_retention', 'materials_day', 'materials_days', 'sub_day', 'sub_days', 'tax']
    else array[]::text[] end;
  if p_engine = 'factory' then v_keys := array[]::text[]; end if;
  select y into k from jsonb_object_keys(h) y where y <> all (v_keys) limit 1;
  if found then raise exception 'The assumption % does not belong to the % engine', k, p_engine; end if;

  perform erp.budget_check_range('tax_rate', h->'tax_rate', 0, 100);
  perform erp.budget_check_range(q.n, h->'payroll'->q.n, 0, 100) from unnest(array['ss_share', 'worker', 'irpf']) q(n);
  perform erp.budget_check_range(q.n, h->q.n, 0, 100) from unnest(array['tax', 'food_tax', 'card_share', 'card_fee', 'resale', 'occupancy', 'fb_cost', 'commission', 'credit_share', 'retention', 'sub_retention']) q(n);
  perform erp.budget_check_range(q.n, h->q.n, 0, 200) from unnest(array['realization']) q(n);
  perform erp.budget_check_range(q.n, h->q.n, -100, 1000) from unnest(array['growth']) q(n);
  perform erp.budget_check_range(q.n, h->q.n, 0, 365) from unnest(array['purchase_days', 'food_days', 'credit_days', 'fee_days', 'hour_days', 'outlay_days', 'collect_days', 'materials_days', 'sub_days']) q(n);
  perform erp.budget_check_range(q.n, h->q.n, 1, 31) from unnest(array['purchase_day', 'food_day', 'materials_day', 'sub_day']) q(n);
  perform erp.budget_check_range(q.n, h->q.n, 0, v_big) from unnest(array['price', 'cost', 'ship_cost', 'ship_taxed', 'adr', 'rooms', 'fb', 'amenities', 'deposits', 'hours', 'rate', 'outlays']) q(n);
  for k in select unnest(array['fixed', 'families', 'channels', 'fees', 'new_contracts', 'invoice_days']) loop
    if h ? k and jsonb_typeof(h->k) <> 'array' then raise exception 'Budget assumption %: it must be a list', k; end if;
  end loop;
  for x in select * from jsonb_array_elements(coalesce(h->'fixed', '[]')) loop
    if coalesce(btrim(x->>'name'), '') = '' then raise exception 'Every fixed cost needs a name'; end if;
    if coalesce(x->>'kind', 'cost') not in ('cost', 'payroll', 'depreciation') then raise exception 'Unknown kind of fixed cost: %', x->>'kind'; end if;
    if coalesce(x->>'per', 'month') not in ('month', 'day', 'year') then raise exception 'A fixed cost is per month, day or year (not %)', x->>'per'; end if;
    perform erp.budget_check_range(x->>'name', x->'amount', 0, v_big);
    perform erp.budget_check_range(x->>'name', x->'growth', -100, 1000);
    perform erp.budget_check_range(x->>'name', x->'tax', 0, 100);
    perform erp.budget_check_range(x->>'name', x->'withholding', 0, 100);
    perform erp.budget_check_range(x->>'name', x->'days', 0, 365);
  end loop;
  for x in select * from jsonb_array_elements(coalesce(h->'families', '[]')) loop
    if coalesce(x->>'code', '') = '' then raise exception 'Every family needs its code'; end if;
    perform erp.budget_check_range(x->>'code', x->'growth', -100, 1000);
    perform erp.budget_check_range(x->>'code', x->'shrinkage', 0, 100);
    perform erp.budget_check_range(x->>'code', x->'margin', 0, 99.99);
    perform erp.budget_check_range(x->>'code', x->'sales', 0, v_big);
  end loop;
  for x in select * from jsonb_array_elements(coalesce(h->'invoice_days', '[]')) loop
    perform erp.budget_check_range('invoice_days', x, 1, 31);
  end loop;
  for x in select * from jsonb_array_elements(coalesce(h->'channels', '[]')) loop
    if coalesce(x->>'code', '') = '' then raise exception 'Every channel needs its code'; end if;
    perform erp.budget_check_range(x->>'code', x->'growth', -100, 1000);
    perform erp.budget_check_range(x->>'code', x->q.n, 0, 100) from unnest(array['returns', 'taxed', 'returns_taxed', 'fee_pct']) q(n);
    perform erp.budget_check_range(x->>'code', x->q.n, 0, v_big) from unnest(array['orders', 'shipping', 'fee_fixed']) q(n);
  end loop;
  for x in select * from jsonb_array_elements(coalesce(h->'fees', '[]')) loop
    if coalesce(x->>'code', '') = '' then raise exception 'Every monthly fee needs its code'; end if;
    perform erp.budget_check_range(x->>'code', x->'growth', -100, 1000);
    perform erp.budget_check_range(x->>'code', x->q.n, 0, v_big) from unnest(array['count', 'fee']) q(n);
  end loop;
  for x in select * from jsonb_array_elements(coalesce(h->'new_contracts', '[]')) loop
    if coalesce(x->>'code', '') = '' then raise exception 'Every new contract needs its code'; end if;
    perform erp.budget_check_range(x->>'code', x->q.n, 0.01, v_big) from unnest(array['price', 'cost']) q(n);
    perform erp.budget_check_range(x->>'code', x->q.n, 1, 12) from unnest(array['from', 'to']) q(n);
    perform erp.budget_check_range(x->>'code', x->q.n, 0, 100) from unnest(array['tax', 'materials', 'subcontract']) q(n);
    if x->'price' is null or x->'cost' is null or x->'from' is null or x->'to' is null then
      raise exception 'New contract %: write its price, expected cost and first and last month', x->>'code'; end if;
    if (x->>'to')::numeric < (x->>'from')::numeric then raise exception 'New contract %: the last month is before the first one', x->>'code'; end if;
    if coalesce((x->>'materials')::numeric, 0) + coalesce((x->>'subcontract')::numeric, 0) > 100 then
      raise exception 'New contract %: materials and subcontractors are more than 100 %% of the cost', x->>'code'; end if;
    if (x->>'cost')::numeric > (x->>'price')::numeric then
      raise exception 'New contract %: it costs more than its price. A contract with an expected loss needs its provision', x->>'code'; end if;
  end loop;
end $function$
;
