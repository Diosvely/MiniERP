-- =====================================================================
-- erp.estimate_change · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0137_errors_estimates_related   →   la vigente es la de 0137_errors_estimates_related
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.estimate_change(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare a erp.fixed_assets; v jsonb; v_id uuid;
begin
  select * into a from erp.fixed_assets where id = nullif(p->>'asset_id', '')::uuid for update;
  if a.id is null or not erp.can_write(a.company_id) then raise exception 'Asset not found (or no permission)'; end if;
  if nullif(btrim(coalesce(p->>'reason', '')), '') is null then raise exception 'Explain why the estimate changes'; end if;
  v := erp.estimate_change_preview(p);
  insert into erp.asset_estimate_changes (company_id, asset_id, effective_date, old_life_months, new_life_months, old_residual, new_residual, net_value, old_monthly, new_monthly, reason)
  values (a.company_id, a.id, (v->>'date')::date, a.useful_life_months, (v->>'new_life_months')::int, a.residual_value, (v->>'new_residual')::numeric,
          (v->>'net_value')::numeric, (v->>'old_monthly')::numeric, (v->>'new_monthly')::numeric, btrim(p->>'reason')) returning id into v_id;
  update erp.fixed_assets set useful_life_months = (v->>'new_life_months')::int, residual_value = (v->>'new_residual')::numeric where id = a.id;
  return v || jsonb_build_object('id', v_id);
end $function$
;
