-- =====================================================================
-- erp.agreement_month_pay · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.agreement_month_pay(e erp.employees, p_date date)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select q.b + round(q.b * q.n / 12, 2) from (
    select coalesce(g.base_salary + a.seniority_amount * floor(extract(year from age(p_date, coalesce(e.seniority_date, e.hire_date))) / a.seniority_years), e.monthly_salary) as b,
           case when g.base_salary is null then e.extra_payments else a.extra_payments end as n
    from (select 1) z left join lateral (select x.* from erp.labor_agreements x where x.company_id = e.company_id and x.year <= extract(year from p_date) order by x.year desc limit 1) a on true
    left join erp.agreement_groups g on g.agreement_id = a.id and g.code = e.agreement_group) q;
$function$
;
