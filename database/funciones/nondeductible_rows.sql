-- =====================================================================
-- erp.nondeductible_rows · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0165_assets_by_invoice_line   →   la vigente es la de 0165_assets_by_invoice_line
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.nondeductible_rows(p_work jsonb, p_code text, p_amount numeric, p_whole boolean, p_account uuid)
 RETURNS TABLE(gl_account_id uuid, share numeric)
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select p_account, p_amount where p_whole and p_account is not null and p_amount <> 0
  union all
  select d.gl_account_id, d.share from erp.nondeductible_split(p_work, p_code, p_amount, p_whole) d where not (p_whole and p_account is not null);
$function$
;
