-- =====================================================================
-- erp.outlay_pending · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.outlay_pending(p_company uuid, p_partner uuid, p_date date)
 RETURNS numeric
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select coalesce(sum(o.amount - coalesce((select sum(x.amount) from erp.outlay_bills x where x.outlay_id = o.id), 0)), 0)
  from erp.outlays o where o.company_id = p_company and o.partner_id = p_partner and o.outlay_date <= coalesce(p_date, o.outlay_date);
$function$
;
