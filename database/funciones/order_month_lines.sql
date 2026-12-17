-- =====================================================================
-- erp.order_month_lines · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0121_job_order_costing   →   la vigente es la de 0121_job_order_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.order_month_lines(p_company uuid, p_year integer, p_month integer)
 RETURNS TABLE(order_id uuid, code text, issues numeric, returns numeric, material numeric, labour_hours numeric, labour numeric, machine_hours numeric, applied numeric, applied_fixed numeric, applied_variable numeric, hour_cost numeric, rate numeric, rate_fixed numeric, rate_variable numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
  with b as (select make_date(p_year, p_month, 1) as f, (make_date(p_year, p_month, 1) + interval '1 month' - interval '1 day')::date as t),
  r as (select * from erp.overhead_rates where company_id = p_company and year = p_year),
  lab as (select sum(amount) as amt from erp.order_month_costs where company_id = p_company and year = p_year and month = p_month and concept = 'labour'),
  mv as (select m.order_id, sum(m.amount) filter (where m.kind = 'issue') as iss, sum(m.amount) filter (where m.kind = 'return') as ret
         from erp.stock_moves m, b where m.company_id = p_company and m.order_id is not null and m.move_date between b.f and b.t group by 1),
  hr as (select h.order_id, sum(h.labour_hours) as lh, sum(h.machine_hours) as mh
         from erp.order_hours h, b where h.company_id = p_company and h.work_date between b.f and b.t group by 1),
  o as (select w.id, w.code, coalesce(mv.iss, 0) as iss, coalesce(mv.ret, 0) as ret, coalesce(hr.lh, 0) as lh, coalesce(hr.mh, 0) as mh
        from erp.work_orders w left join mv on mv.order_id = w.id left join hr on hr.order_id = w.id
        where w.company_id = p_company and (mv.order_id is not null or hr.order_id is not null)),
  c as (select o.*, sum(o.lh) over (order by o.code) as cum, sum(o.lh) over () as tot from o)
  select c.id, c.code, c.iss, c.ret, c.iss - c.ret, c.lh,
         case when c.tot > 0 and (select amt from lab) is not null
              then round((select amt from lab) * c.cum / c.tot, 2) - round((select amt from lab) * (c.cum - c.lh) / c.tot, 2) end,
         c.mh, round(c.mh * r.rate, 2), round(c.mh * r.rate_fixed, 2), round(c.mh * r.rate, 2) - round(c.mh * r.rate_fixed, 2),
         case when c.tot > 0 then round((select amt from lab) / c.tot, 6) end, r.rate, r.rate_fixed, r.rate_variable
  from c left join r on true
  order by c.code;
$function$
;
