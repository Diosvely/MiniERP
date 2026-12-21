-- =====================================================================
-- erp.returns_month · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0133_online_store_case   →   la vigente es la de 0133_online_store_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.returns_month(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_from date; v_to date; v_ch jsonb; v_tot jsonb;
begin
  if not erp.can_read(p_company) then return null; end if;
  if p_month is null or p_month not between 1 and 12 then raise exception 'Choose a month from 1 to 12'; end if;
  v_from := make_date(p_year, p_month, 1); v_to := (v_from + interval '1 month')::date - 1;
  select coalesce(jsonb_agg(to_jsonb(x) - 'family_id' - 'policy_id' order by x.sort, x.code), '[]'::jsonb),
         jsonb_build_object('sales', coalesce(sum(x.sales), 0), 'expected', coalesce(sum(x.expected), 0), 'opening', coalesce(sum(x.opening), 0),
           'actual', coalesce(sum(x.actual), 0), 'adjustment', coalesce(sum(x.adjustment), 0), 'right_target', coalesce(sum(x.right_target), 0),
           'right_opening', coalesce(sum(x.right_opening), 0), 'right_used', coalesce(sum(x.right_used), 0),
           'right_adjustment', coalesce(sum(x.right_adjustment), 0), 'to_post', coalesce(sum(abs(x.adjustment - x.posted) + abs(x.right_adjustment - x.right_posted)), 0))
    into v_ch, v_tot from erp.return_figures(p_company, p_year, p_month) x;
  return jsonb_build_object('year', p_year, 'month', p_month, 'channels', v_ch, 'totals', v_tot,
    'done', exists (select 1 from erp.return_months m where m.company_id = p_company and m.year = p_year and m.month = p_month),
    'families', coalesce((select jsonb_agg(jsonb_build_object('code', f.code, 'name', f.name, 'name_en', f.name_en, 'tax_code', f.tax_code,
        'cost_pct', 100 - f.target_margin) order by f.sort, f.code) from erp.goods_families f where f.company_id = p_company), '[]'::jsonb),
    'intermediaries', coalesce((select jsonb_agg(jsonb_build_object('code', i.code, 'name', i.name) order by i.code)
        from erp.payment_intermediaries i where i.company_id = p_company), '[]'::jsonb),
    'policies', coalesce((select jsonb_agg(jsonb_build_object('family', f.code, 'name', f.name, 'name_en', f.name_en, 'valid_from', r.valid_from,
        'return_rate', r.return_rate, 'cost_pct', r.cost_pct, 'resale_pct', r.resale_pct) order by f.sort, f.code, r.valid_from)
        from erp.return_policies r join erp.goods_families f on f.id = r.family_id where r.company_id = p_company), '[]'::jsonb),
    'returns', coalesce((select jsonb_agg(jsonb_build_object('date', r.return_date, 'family', f.code, 'name', f.name, 'name_en', f.name_en, 'base', r.base,
        'tax', r.tax, 'total', r.total, 'goods_cost', r.goods_cost, 'parcels', r.parcels, 'refunded_by', i.name, 'settled', r.settlement_id is not null,
        'invoice_no', iv.invoice_no, 'entry_no', j.entry_no) order by r.return_date, f.sort, iv.invoice_no)
        from erp.sales_returns r join erp.goods_families f on f.id = r.family_id join erp.journal_entries j on j.id = r.entry_id
        left join erp.invoices iv on iv.id = r.invoice_id left join erp.payment_intermediaries i on i.id = r.intermediary_id
        where r.company_id = p_company and r.return_date between v_from and v_to), '[]'::jsonb));
end $function$
;
