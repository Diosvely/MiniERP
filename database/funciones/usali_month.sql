-- =====================================================================
-- erp.usali_month · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0147_usali_statement   →   la vigente es la de 0147_usali_statement
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.usali_month(p_company uuid, p_month date)
 RETURNS date
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select date_trunc('month', coalesce(p_month, case when exists (select 1 from erp.companies c where c.id = p_company and c.case_key = 'cardon_azul') then erp.flash_default_date(p_company) end,
    (select max(e.posting_date) from erp.journal_entries e where e.company_id = p_company and e.status = 'posted' and e.entry_type = 'normal'), current_date))::date;
$function$
;
