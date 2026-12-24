-- =====================================================================
-- erp.capacity_ss_pct · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0139_workforce_capacity   →   la vigente es la de 0139_workforce_capacity
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.capacity_ss_pct(p_param numeric, p_kind text, p_year integer, p_at_ep numeric)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select coalesce(p_param, (select sum(r.employer_pct) + coalesce(p_at_ep, 0) from erp.ss_rates r
    where r.year = (select max(y.year) from erp.ss_rates y where y.year <= p_year)
      and r.concept = any (case p_kind when 'overtime' then array['overtime', 'unemployment_indefinite', 'fogasa', 'training']
                                       when 'temporary' then array['common', 'mei', 'unemployment_temporary', 'fogasa', 'training']
                                       else array['common', 'mei', 'unemployment_indefinite', 'fogasa', 'training'] end)), 0);
$function$
;
