-- =====================================================================
-- erp.irpf_general_pct · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0117_payroll_irpf   →   la vigente es la de 0117_payroll_irpf
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.irpf_general_pct(pr erp.irpf_params, e erp.employees, q jsonb)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select case when (q->>'below_limit')::boolean or (q->>'retrib')::numeric <= 0 then 0
    else least(greatest(trunc((q->>'quota')::numeric / (q->>'retrib')::numeric * 100, 2),
                        case when e.special_relation then pr.min_pct_special when e.short_contract then pr.min_pct_short else 0 end),
               pr.max_pct) end;
$function$
;
