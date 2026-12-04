-- =====================================================================
-- erp.bills_risk · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0107_bills_discount_factoring   →   la vigente es la de 0107_bills_discount_factoring
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.bills_risk(p_company uuid)
 RETURNS TABLE(kind text, bills integer, amount numeric, next_due date)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select case b.status when 'discounted' then 'discount' else 'factoring' end, count(*)::int, sum(b.amount), min(b.due_date)
  from erp.bills b
  where b.company_id = p_company and erp.can_read(p_company) and b.status in ('discounted', 'factored')
  group by 1 order by 1;
$function$
;
