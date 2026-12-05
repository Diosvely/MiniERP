-- =====================================================================
-- erp.save_memory_note · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0110_annual_report_notes   →   la vigente es la de 0110_annual_report_notes
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_memory_note(p_company uuid, p_year integer, p_key text, p_body text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
begin
  if not erp.can_write(p_company) then raise exception 'No permission to write in this company'; end if;
  if not exists (select 1 from erp.fiscal_years where company_id = p_company and year = p_year) then
    raise exception 'Fiscal year % does not exist', p_year;
  end if;
  if nullif(btrim(coalesce(p_body, '')), '') is null then
    delete from erp.memory_notes where company_id = p_company and year = p_year and note_key = p_key;
    return;
  end if;
  insert into erp.memory_notes (company_id, year, note_key, body) values (p_company, p_year, p_key, btrim(p_body))
  on conflict (company_id, year, note_key) do update set body = excluded.body, updated_by = auth.uid(), updated_at = now();
end $function$
;
