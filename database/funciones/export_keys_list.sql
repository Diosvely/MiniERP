-- =====================================================================
-- erp.export_keys_list · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0148_public_export_api   →   la vigente es la de 0148_public_export_api
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.export_keys_list()
 RETURNS TABLE(key_prefix text, label text, status text, entities text[], company_ids uuid[], rate_per_minute integer, expires_at timestamp with time zone, revoked_at timestamp with time zone, last_used_at timestamp with time zone, calls_30_days bigint)
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select k.key_prefix, k.label, case when k.revoked_at is not null then 'revoked' when k.expires_at <= now() then 'expired' else 'active' end,
         k.entities, k.company_ids, k.rate_per_minute, k.expires_at, k.revoked_at, k.last_used_at,
         (select count(*) from erp.export_log l where l.key_id = k.id and l.called_at > now() - interval '30 days')
  from erp.export_keys k order by k.created_at desc;
$function$
;
