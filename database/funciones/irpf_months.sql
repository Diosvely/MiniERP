-- =====================================================================
-- erp.irpf_months · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.irpf_months(e erp.employees, p_year integer, p_from integer, p_to integer)
 RETURNS numeric
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select case when e.contract_type <> 'fixed_discontinuous' then erp.irpf_active_months(e.hire_date, e.end_date, p_year, p_from, p_to)
    else coalesce((select sum(case when q.d = q.n then 1 else round(q.d::numeric / q.n, 4) end)
      from (select erp.activity_days(e.id, make_date(p_year, m, 1), (make_date(p_year, m, 1) + interval '1 month')::date - 1) as d,
                   extract(day from make_date(p_year, m, 1) + interval '1 month - 1 day')::int as n from generate_series(greatest(p_from, 1), least(p_to, 12)) m) q), 0) end;
$function$
;
