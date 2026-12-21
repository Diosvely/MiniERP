-- =====================================================================
-- erp.retail_case_mark · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0131_retail_case   →   la vigente es la de 0131_retail_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.retail_case_mark(e uuid, p_n integer, p_after integer)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_fy uuid; v_max int;
begin
  select id into v_fy from erp.fiscal_years where company_id = e and year = 2026;
  insert into erp.case_entries (company_id, n, entry_id)
  select e, p_n, j.id from erp.journal_entries j where j.fiscal_year_id = v_fy and j.entry_no > p_after
  on conflict do nothing;
  select coalesce(max(entry_no), p_after) into v_max from erp.journal_entries where fiscal_year_id = v_fy;
  return v_max;
end $function$
;
