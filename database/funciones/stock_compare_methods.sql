-- =====================================================================
-- erp.stock_compare_methods · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0120_stock_kardex 0166_warehouse_credits   →   la vigente es la de 0166_warehouse_credits
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stock_compare_methods(p_company uuid, p_material text, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_mat erp.materials; v_from date; v_to date; ra jsonb; rf jsonb; ta jsonb; tf jsonb;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Material not found (or no permission)'; end if;
  select * into v_mat from erp.materials where company_id = p_company and code = upper(btrim(p_material));
  if not found then raise exception 'Material not found (or no permission)'; end if;
  v_from := make_date(p_year, p_month, 1);
  v_to := (v_from + interval '1 month' - interval '1 day')::date;
  ra := erp.stock_rows(v_mat.id, 'average');
  rf := erp.stock_rows(v_mat.id, 'fifo');
  ta := erp.stock_period_totals(ra, v_from, v_to);
  tf := erp.stock_period_totals(rf, v_from, v_to);
  return jsonb_build_object(
    'material', jsonb_build_object('code', v_mat.code, 'name', v_mat.name, 'name_en', v_mat.name_en, 'unit', v_mat.unit),
    'year', p_year, 'month', p_month, 'method', erp.stock_method(p_company, p_year),
    'average', ta || jsonb_build_object('total', (ta->>'consumption')::numeric - (ta->>'spent')::numeric + (ta->>'differences')::numeric + (ta->>'closing_value')::numeric),
    'fifo', tf || jsonb_build_object('total', (tf->>'consumption')::numeric - (tf->>'spent')::numeric + (tf->>'differences')::numeric + (tf->>'closing_value')::numeric),
    'difference', jsonb_build_object(
      'consumption', (ta->>'consumption')::numeric - (tf->>'consumption')::numeric,
      'differences', (ta->>'differences')::numeric - (tf->>'differences')::numeric,
      'closing_value', (ta->>'closing_value')::numeric - (tf->>'closing_value')::numeric,
      'total', (ta->>'consumption')::numeric - (ta->>'spent')::numeric + (ta->>'differences')::numeric + (ta->>'closing_value')::numeric
             - (tf->>'consumption')::numeric + (tf->>'spent')::numeric - (tf->>'differences')::numeric - (tf->>'closing_value')::numeric),
    'moves_average', coalesce((select jsonb_agg(x order by (x->>'n')::int) from jsonb_array_elements(ra) x where (x->>'date')::date between v_from and v_to), '[]'),
    'moves_fifo', coalesce((select jsonb_agg(x order by (x->>'n')::int) from jsonb_array_elements(rf) x where (x->>'date')::date between v_from and v_to), '[]'));
end $function$
;
