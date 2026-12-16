-- =====================================================================
-- erp.stock_kardex · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0120_stock_kardex   →   la vigente es la de 0120_stock_kardex
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.stock_kardex(p_company uuid, p_material text, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_mat erp.materials; v_from date; v_to date; v_rows jsonb;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Material not found (or no permission)'; end if;
  select * into v_mat from erp.materials where company_id = p_company and code = upper(btrim(p_material));
  if not found then raise exception 'Material not found (or no permission)'; end if;
  v_from := make_date(p_year, p_month, 1);
  v_to := (v_from + interval '1 month' - interval '1 day')::date;
  v_rows := erp.stock_rows(v_mat.id);
  return jsonb_build_object(
    'material', jsonb_build_object('code', v_mat.code, 'name', v_mat.name, 'name_en', v_mat.name_en, 'unit', v_mat.unit,
                  'stock_account', v_mat.stock_account, 'purchase_account', v_mat.purchase_account),
    'year', p_year, 'month', p_month, 'from', v_from, 'to', v_to,
    'method', erp.stock_method(p_company, p_year),
    'closed', exists (select 1 from erp.stock_months s where s.company_id = p_company and s.year = p_year and s.month = p_month and s.status = 'closed'),
    'moves', coalesce((select jsonb_agg(x order by (x->>'n')::int) from jsonb_array_elements(v_rows) x
                       where (x->>'date')::date between v_from and v_to), '[]'),
    'totals', erp.stock_period_totals(v_rows, v_from, v_to),
    'lots', (select x->'state' from jsonb_array_elements(v_rows) x where (x->>'date')::date <= v_to
             order by (x->>'n')::int desc limit 1));
end $function$
;
