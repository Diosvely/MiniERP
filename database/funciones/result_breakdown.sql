-- =====================================================================
-- erp.result_breakdown · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0163_intra_eu_periods   →   la vigente es la de 0163_intra_eu_periods
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.result_breakdown(p_company uuid, p_year integer, p_to_date date DEFAULT NULL::date, p_drafts boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select jsonb_build_object('total', b.amount, 'current', p.amount, 'prior', b.amount - p.amount)
  from (select f.amount from erp.financial_statement(p_company, p_year, 'balance', p_to_date, p_drafts) f where f.code = 'PN.A1.VII') b
  cross join (select f.amount from erp.financial_statement(p_company, p_year, 'pyg', p_to_date, p_drafts) f where f.code = 'PD') p;
$function$
;
