-- =====================================================================
-- erp.operation_invoice_payload · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0158_operation_date   →   la vigente es la de 0158_operation_date
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.operation_invoice_payload(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
begin
  if nullif(p->>'operation_date', '') is null then return p; end if;
  if p->>'invoice_type' is distinct from 'sale' or coalesce(p->>'document_kind', 'invoice') <> 'invoice' then
    raise exception 'Only an issued invoice has an operation date';
  end if;
  return p || jsonb_build_object('posting_date', p->>'operation_date');
end $function$
;
