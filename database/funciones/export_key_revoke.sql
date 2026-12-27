-- =====================================================================
-- erp.export_key_revoke · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0148_public_export_api   →   la vigente es la de 0148_public_export_api
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.export_key_revoke(p_prefix text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'erp', 'public'
AS $function$
begin
  update erp.export_keys set revoked_at = now() where key_prefix = p_prefix and revoked_at is null;
  if not found then raise exception 'There is no active key with the prefix %', p_prefix; end if;
end $function$
;
