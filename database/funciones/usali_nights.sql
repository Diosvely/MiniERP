-- =====================================================================
-- erp.usali_nights · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0147_usali_statement   →   la vigente es la de 0147_usali_statement
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.usali_nights(p_company uuid, p_year integer, p_from integer, p_to integer)
 RETURNS TABLE(available numeric, occupied numeric, planned numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
  select case when bool_and(q.av is not null) then sum(q.av) end, sum(q.oc), sum(erp.plan_nights(p_company, p_year, q.m))
  from (select g.m, coalesce(f.available_nights, f.rooms * (r.b - r.a + 1)) as av,
               coalesce(f.occupied_nights, (select coalesce(sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, r.a, r.b)), 0) from erp.stays s
                                            where s.company_id = p_company and s.status not in ('no_show', 'cancelled') and s.check_in <= r.b and s.check_out > r.a)) as oc
        from generate_series(p_from, p_to) g(m) cross join lateral (select make_date(p_year, g.m, 1) as a, (make_date(p_year, g.m, 1) + interval '1 month')::date - 1 as b) r
        left join erp.business_facts f on f.company_id = p_company and f.year = p_year and f.month = g.m) q;
$function$
;
