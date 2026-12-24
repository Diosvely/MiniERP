-- =====================================================================
-- erp.flash_model_lines · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0138_daily_flash   →   la vigente es la de 0138_daily_flash
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.flash_model_lines(p_company uuid, p_year integer, p_month integer)
 RETURNS TABLE(section text, concept text, label text, label_en text, sort integer, amount numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
  select l.section, l.concept, l.label, max(l.label_en), min(l.sort), sum(l.amount)
  from erp.budget_models b join erp.budget_model_lines l on l.model_id = b.id
  where b.company_id = p_company and b.year = p_year and l.month = p_month and l.section in ('income', 'variable', 'fixed') group by 1, 2, 3;
$function$
;
