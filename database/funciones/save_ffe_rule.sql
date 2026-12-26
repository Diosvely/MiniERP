-- =====================================================================
-- erp.save_ffe_rule · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0145_ric_replacement_reserve   →   la vigente es la de 0145_ric_replacement_reserve
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_ffe_rule(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_pct numeric := nullif(btrim(p->>'pct'), '')::numeric; v_start date := date_trunc('month', nullif(btrim(p->>'start_month'), '')::date)::date; v_pre text[];
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to change the replacement reserve of this company'; end if;
  if v_pct is null or v_pct <= 0 or v_pct > 100 then raise exception 'The replacement reserve is a percentage of revenue, over 0 and up to 100'; end if;
  if v_start is null then raise exception 'Choose the first month of the replacement reserve'; end if;
  if jsonb_typeof(p->'asset_prefixes') = 'array' then select array_agg(distinct btrim(q)) into v_pre from jsonb_array_elements_text(p->'asset_prefixes') q where btrim(q) <> ''; end if;
  if exists (select 1 from unnest(v_pre) q where q !~ '^21[1-9][0-9]*$') then raise exception 'The furniture accounts start with 21, for example 215 or 216'; end if;
  insert into erp.ffe_reserve_rules (company_id, pct, start_month, asset_prefixes) values (v_company, v_pct, v_start, coalesce(v_pre, array['215', '216']))
  on conflict (company_id) do update set pct = excluded.pct, start_month = excluded.start_month, asset_prefixes = coalesce(v_pre, ffe_reserve_rules.asset_prefixes), updated_at = now();
  return jsonb_build_object('pct', v_pct, 'start_month', v_start);
end $function$
;
