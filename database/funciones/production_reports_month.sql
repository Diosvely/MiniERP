-- =====================================================================
-- erp.production_reports_month · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.production_reports_month(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare f date; t date;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_year is null or p_month is null or p_year not between 2000 and 2100 or p_month not between 1 and 12 then raise exception 'Choose the month'; end if;
  f := make_date(p_year, p_month, 1); t := (f + interval '1 month')::date - 1;
  return jsonb_build_object('year', p_year, 'month', p_month, 'default_date', erp.flash_default_date(p_company),
    'products', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'code', c.code, 'name', c.name, 'name_en', c.name_en) order by c.sort, c.code), '[]') from erp.cost_products c where c.company_id = p_company),
    'plan', (select coalesce(jsonb_agg(to_jsonb(x) order by x.sort, x.concept), '[]') from erp.flash_factory_plan(p_company, p_year, p_month) x),
    'days', (select jsonb_agg(jsonb_build_object('day', c.day, 'weight', c.weight, 'note', c.note) order by c.day) from erp.calendar_days(p_company, f, t) c),
    'reports', (select coalesce(jsonb_agg(jsonb_build_object('date', r.report_date, 'product_id', r.product_id, 'boxes', r.boxes, 'hours', r.hours, 'hour_cost', r.hour_cost, 'sale_price', r.sale_price, 'materials', r.materials) order by r.report_date, c.sort), '[]')
                from erp.production_reports r join erp.cost_products c on c.id = r.product_id where r.company_id = p_company and r.report_date between f and t),
    'costs', (select coalesce(jsonb_agg(jsonb_build_object('date', k.cost_date, 'concept', k.concept, 'amount', k.amount) order by k.cost_date, k.concept), '[]') from erp.daily_costs k where k.company_id = p_company and k.cost_date between f and t));
end $function$
;
