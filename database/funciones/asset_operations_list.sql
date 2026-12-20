-- =====================================================================
-- erp.asset_operations_list · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0129_fixed_assets_leasing   →   la vigente es la de 0129_fixed_assets_leasing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.asset_operations_list(p_company uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
begin
  if not erp.can_read(p_company) then raise exception 'No permission to read this company'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'kind', o.kind, 'date', o.op_date, 'description', o.description,
    'data', o.data, 'given_code', g.code, 'received_code', r.code, 'goodwill_code', w.code,
    'entries', (select jsonb_agg(jsonb_build_object('entry_no', j.entry_no, 'year', fy.year) order by j.posting_date, j.entry_no)
                from erp.journal_entries j join erp.fiscal_years fy on fy.id = j.fiscal_year_id where j.id = any (o.entry_ids)))
    order by o.op_date, o.created_at)
    from erp.asset_operations o left join erp.fixed_assets g on g.id = o.given_asset_id
    left join erp.fixed_assets r on r.id = o.received_asset_id left join erp.fixed_assets w on w.id = o.goodwill_asset_id
    where o.company_id = p_company), '[]');
end $function$
;
