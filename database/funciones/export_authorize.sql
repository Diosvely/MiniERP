-- =====================================================================
-- erp.export_authorize · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0148_public_export_api   →   la vigente es la de 0148_public_export_api
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.export_authorize(p_key text, p_endpoint text, p_entity text DEFAULT NULL::text, p_company uuid DEFAULT NULL::uuid)
 RETURNS TABLE(key_id uuid, error text, companies uuid[], entities text[])
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare k erp.export_keys; v_error text;
begin
  if not exists (select 1 from erp.api_gateways g where g.user_id = auth.uid()) then
    perform erp.export_log_add(null, p_endpoint, null, null, 'not_gateway');   -- de quien no es la pasarela no se guarda nada de lo que manda
    return query select null::uuid, 'not_gateway', null::uuid[], null::text[]; return;
  end if;
  if p_key ~ '^merp_[0-9a-f]{8}_[A-Za-z0-9_-]{32}$' then
    select * into k from erp.export_keys x where x.key_prefix = substr(p_key, 6, 8) and x.key_hash = sha256(convert_to(p_key, 'UTF8'));
  end if;
  if k.id is null or k.revoked_at is not null or k.expires_at <= now() then v_error := 'invalid_key';
  elsif (select count(*) from erp.export_log l where l.key_id = k.id and l.called_at > now() - interval '1 minute' and l.status <> 'rate_limited') >= k.rate_per_minute then v_error := 'rate_limited';
  elsif p_entity is not null and not exists (select 1 from erp.export_contract c where c.entity = p_entity) then v_error := 'unknown_entity';
  elsif p_entity is not null and not p_entity = any (k.entities) then v_error := 'entity_denied';
  elsif p_company is not null and (p_company not in (select bi.demo_companies()) or not (k.company_ids is null or p_company = any (k.company_ids))) then v_error := 'company_denied';
  end if;
  if v_error is not null then perform erp.export_log_add(k.id, p_endpoint, p_entity, p_company, v_error);
  elsif k.last_used_at is null or k.last_used_at < now() - interval '1 minute' then
    update erp.export_keys set last_used_at = now() where id = k.id;
  end if;
  return query select k.id, v_error, array(select d from bi.demo_companies() d where k.company_ids is null or d = any (k.company_ids)), k.entities;
end $function$
;
