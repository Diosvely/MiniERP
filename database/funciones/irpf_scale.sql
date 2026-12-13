-- =====================================================================
-- erp.irpf_scale · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0117_payroll_irpf   →   la vigente es la de 0117_payroll_irpf
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.irpf_scale(p_scale jsonb, p_amount numeric)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select round(coalesce(sum(greatest(least(p_amount, coalesce((t->>'upto')::numeric, p_amount)) - coalesce(prev, 0), 0) * (t->>'pct')::numeric / 100), 0), 2)
  from (select t, lag((t->>'upto')::numeric) over (order by o) as prev from jsonb_array_elements(p_scale) with ordinality x(t, o)) s;
$function$
;
