-- =====================================================================
-- erp.production_reports_check · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.production_reports_check(p_company uuid, p_year integer, p_month integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare f date; t date; v jsonb;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_year is null or p_month is null or p_year not between 2000 and 2100 or p_month not between 1 and 12 then raise exception 'Choose the month'; end if;
  f := make_date(p_year, p_month, 1); t := (f + interval '1 month')::date - 1;
  with r as (select * from erp.production_reports where company_id = p_company and report_date between f and t),
  x as (
    select 1 as o, 'boxes' as kind, c.name as label, c.name_en as label_en, 'box' as unit, coalesce((select sum(r.boxes) from r where r.product_id = c.id), 0) as report,
           (select sum(w.qty_out) from erp.cost_flows w join erp.cost_months m on m.id = w.month_id join erp.cost_centers k on k.id = w.center_id and k.kind = 'finished' where w.product_id = c.id and m.year = p_year and m.month = p_month) as erp
    from erp.cost_products c where c.company_id = p_company
    union all
    select 2, 'hours', null, null, 'h', coalesce((select sum(r.hours) from r), 0),
           (select sum(h.normal_hours + h.extra_hours) from erp.payroll_hours h join erp.cost_centers k on k.id = h.center_id and k.kind = 'production' where h.company_id = p_company and h.period between f and t)
    union all
    select 3, 'material', q.concept, null, 'kg', q.kg, (select -sum(s.qty) from erp.stock_moves s join erp.materials z on z.id = s.material_id where s.company_id = p_company and lower(z.name) = lower(q.concept) and s.kind in ('issue', 'return') and s.move_date between f and t)
    from (select y->>'concept' as concept, sum((y->>'kg')::numeric) as kg from r, jsonb_array_elements(r.materials) y group by 1) q)
  select jsonb_agg(jsonb_build_object('kind', x.kind, 'label', x.label, 'label_en', x.label_en, 'unit', x.unit, 'report', x.report, 'erp', x.erp, 'difference', x.report - x.erp,
      'status', case when x.erp is null then 'pending' when round(x.report - x.erp, 2) = 0 then 'ok' else 'warning' end) order by x.o, x.label) into v
  from x where x.report <> 0 or x.erp is not null;
  return jsonb_build_object('year', p_year, 'month', p_month, 'rows', coalesce(v, '[]'), 'warnings', (select count(*) from jsonb_array_elements(coalesce(v, '[]')) y where y->>'status' = 'warning'),
    'has_reports', exists (select 1 from erp.production_reports where company_id = p_company and report_date between f and t));
end $function$
;
