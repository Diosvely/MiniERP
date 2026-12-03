-- =====================================================================
-- erp.invoice_is_advance · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0103_treasury_accounts_transfers_advances   →   la vigente es la de 0103_treasury_accounts_transfers_advances
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.invoice_is_advance(p jsonb)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select coalesce((p->>'is_advance')::boolean, false)
      or exists (select 1 from erp.invoices i where i.id = nullif(p->>'corrected_invoice_id', '')::uuid and i.is_advance);
$function$
;
