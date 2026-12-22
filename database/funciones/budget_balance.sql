-- =====================================================================
-- erp.budget_balance · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0136_budget_engines   →   la vigente es la de 0136_budget_engines
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.budget_balance(p_model uuid, p_date date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare b erp.budget_models; v_date date; it jsonb; op jsonb; v_cash numeric; v_equity0 numeric; v_result numeric; v_tax numeric; v_assets numeric; v_liab numeric; v_a jsonb; v_l jsonb; v_net numeric;
begin
  select * into b from erp.budget_models where id = p_model;
  if not found or not erp.can_read(b.company_id) then raise exception 'Budget not found (or no permission)'; end if;
  if b.engine = 'factory' then
    return erp.budget_working_capital((select id from erp.budgets where company_id = b.company_id and year = b.year), p_date) || jsonb_build_object('engine', 'factory'); end if;
  v_date := (date_trunc('month', coalesce(p_date, make_date(b.year, 12, 31))) + interval '1 month')::date - 1;
  if extract(year from v_date) <> b.year then raise exception 'Choose a month of % (the budget year)', b.year; end if;
  select coalesce(jsonb_object_agg(item, amount), '{}') into op from erp.budget_opening(b.company_id, b.year);
  select coalesce(jsonb_object_agg(item, amount), '{}') into it from erp.budget_items_at(b.id, v_date);
  select coalesce(sum(case when section = 'income' then amount when section in ('variable', 'fixed') then -amount end), 0), coalesce(sum(amount) filter (where section = 'tax'), 0) into v_result, v_tax
  from erp.budget_model_lines where model_id = b.id and month <= extract(month from v_date);
  v_cash := coalesce((it->>'cash')::numeric, 0); v_equity0 := -coalesce((op->>'equity')::numeric, 0);
  -- cada partida, a su lado: saldo deudor en el activo, acreedor en el pasivo; la tesorería negativa es una deuda. Una partida
  -- que cambia de signo en el año (Hacienda, por ejemplo) sale en los dos lados: en uno con lo de partida, en el otro con lo previsto
  select coalesce(jsonb_agg(jsonb_build_object('item', x.item, 'amount', greatest(x.v, 0), 'opening', greatest(x.v0, 0)) order by x.o) filter (where x.v > 0 or x.v0 > 0), '[]'),
         coalesce(jsonb_agg(jsonb_build_object('item', case when x.item = 'cash' then 'financing_need' else x.item end, 'amount', greatest(-x.v, 0), 'opening', greatest(-x.v0, 0)) order by x.o) filter (where x.v < 0 or x.v0 < 0), '[]'),
         coalesce(sum(x.v) filter (where x.v > 0), 0), coalesce(-sum(x.v) filter (where x.v < 0), 0)
  into v_a, v_l, v_assets, v_liab
  from (select k.item, k.o, coalesce((it->>k.item)::numeric, 0) as v, coalesce((op->>k.item)::numeric, 0) as v0
        from unnest(array['fixed_assets', 'retentions_in', 'stock', 'contracts', 'customers', 'outlays', 'corporate_tax', 'tax_igic', 'cash', 'loans', 'retentions_out', 'provision', 'suppliers', 'creditors', 'staff',
                          'social_security', 'tax_irpf', 'refund_liability', 'deposits', 'other']) with ordinality k(item, o)) x;
  v_net := v_assets - v_liab;
  return jsonb_build_object('model_id', b.id, 'year', b.year, 'engine', b.engine, 'date', v_date, 'assets', v_a, 'liabilities', v_l,
    'equity', jsonb_build_object('opening', v_equity0, 'result', v_result - v_tax, 'total', v_equity0 + v_result - v_tax),
    'result', jsonb_build_object('before_tax', v_result, 'tax', v_tax, 'after_tax', v_result - v_tax),
    'total_assets', v_assets, 'total_liabilities', v_liab, 'financing_need', greatest(-v_cash, 0), 'cash', greatest(v_cash, 0),
    'checks', jsonb_build_object(
      'opening', (select coalesce(sum(value::numeric), 0) from jsonb_each_text(op)),        -- el balance de partida cuadra
      'balance', v_assets - v_liab - (v_equity0 + v_result - v_tax),                          -- activo − pasivo − patrimonio neto
      'result', (v_net - v_equity0) - (v_result - v_tax)));                                   -- lo que crece el patrimonio − el resultado del presupuesto
end $function$
;
