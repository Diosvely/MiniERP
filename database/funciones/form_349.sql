-- =====================================================================
-- erp.form_349 · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0052_forms_347_349 0163_intra_eu_periods   →   la vigente es la de 0163_intra_eu_periods
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.form_349(p_company uuid, p_year integer, p_quarter integer)
 RETURNS TABLE(section text, partner_id uuid, partner_name text, vat_registration_no text, op_key text, amount numeric, corrected_period text, previously_declared numeric)
 LANGUAGE plpgsql
 STABLE
 SET jit TO 'off'
AS $function$
begin
  if p_quarter not between 1 and 4 then raise exception 'Invalid quarter: %', p_quarter; end if;
  return query select f.section, f.partner_id, f.partner_name, f.vat_registration_no, f.op_key, f.amount, f.corrected_period, f.previously_declared
               from erp.form_349_at(p_company, erp.quarter_start(p_year, p_quarter), erp.quarter_end(p_year, p_quarter)) f;
end $function$
;
