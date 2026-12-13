-- =====================================================================
-- erp.save_payroll_header · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0117_payroll_irpf   →   la vigente es la de 0117_payroll_irpf
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_payroll_header(p_company uuid, p_address text, p_ccc text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
begin
  if not erp.can_write(p_company) then raise exception 'No permission to register payroll in this company'; end if;
  update erp.companies set payroll_address = nullif(btrim(p_address), ''), payroll_ccc = nullif(btrim(p_ccc), '') where id = p_company;
end $function$
;
