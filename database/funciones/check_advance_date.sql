-- =====================================================================
-- erp.check_advance_date · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0159_advances_numbering   →   la vigente es la de 0159_advances_numbering
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.check_advance_date(p_type text, p_invoice uuid, p_date date, p_line integer)
 RETURNS void
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
declare v erp.invoices;
begin
  if p_type <> 'sale' then return; end if;
  select * into v from erp.invoices where id = p_invoice;
  if v.posting_date > p_date then
    raise exception 'Line %: the advance % was collected on %, after the operation (%)', p_line, v.invoice_no, to_char(v.posting_date, 'DD/MM/YYYY'), to_char(p_date, 'DD/MM/YYYY');
  end if;
end $function$
;
