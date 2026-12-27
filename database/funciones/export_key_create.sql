-- =====================================================================
-- erp.export_key_create · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0148_public_export_api   →   la vigente es la de 0148_public_export_api
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.export_key_create(p_label text, p_entities text[], p_company_ids uuid[] DEFAULT NULL::uuid[], p_days integer DEFAULT 90)
 RETURNS text
 LANGUAGE plpgsql
 SET search_path TO 'erp', 'public', 'extensions'
AS $function$
declare v_prefix text; v_key text; v_bad text; v_entities text[];
begin
  if nullif(btrim(p_label), '') is null then raise exception 'Give the key a label'; end if;
  if p_days is null or p_days not between 1 and 365 then raise exception 'The key lasts from 1 to 365 days'; end if;
  select array_agg(distinct x) into v_entities from unnest(p_entities) x;
  if v_entities is null then raise exception 'Choose at least one entity'; end if;
  select string_agg(coalesce(x, 'null'), ', ') into v_bad from unnest(v_entities) x where not exists (select 1 from erp.export_contract c where c.entity = x);
  if v_bad is not null then raise exception 'Not in the export contract: %', v_bad; end if;
  if p_company_ids is not null then
    if cardinality(p_company_ids) = 0 then raise exception 'Choose at least one company, or null for every demo company'; end if;
    select string_agg(coalesce(x::text, 'null'), ', ') into v_bad from unnest(p_company_ids) x where x is null or x not in (select bi.demo_companies());
    if v_bad is not null then raise exception 'Not a demo company: %', v_bad; end if;
  end if;
  v_prefix := encode(gen_random_bytes(4), 'hex');
  v_key := 'merp_' || v_prefix || '_' || translate(encode(gen_random_bytes(24), 'base64'), '+/', '-_');   -- 24 bytes = 32 caracteres, sin relleno
  insert into erp.export_keys (label, key_prefix, key_hash, entities, company_ids, expires_at)
  values (btrim(p_label), v_prefix, sha256(convert_to(v_key, 'UTF8')), v_entities, p_company_ids, now() + make_interval(days => p_days));
  return v_key;
end $function$
;
