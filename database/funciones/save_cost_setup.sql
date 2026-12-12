-- =====================================================================
-- erp.save_cost_setup · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0111_process_costing 0112_process_costing_wip 0113_standard_costing   →   la vigente es la de 0113_standard_costing
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_cost_setup(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  c jsonb; n_c int := 0; n_p int := 0;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  for c in select * from jsonb_array_elements(coalesce(p->'centers', '[]'::jsonb)) loop
    if c->>'kind' in ('production', 'finished') and (c->>'out_unit' is null or c->>'base' is null) then
      raise exception 'Cost centre %: a production centre needs its output unit and its allocation base', c->>'code';
    end if;
    insert into erp.cost_centers (company_id, code, name, name_en, description, description_en, kind, sort, out_unit, base,
                                  normal_scrap_pct, normal_capacity)
    values (v_company, upper(btrim(c->>'code')), btrim(c->>'name'), nullif(btrim(c->>'name_en'), ''),
            nullif(btrim(c->>'description'), ''), nullif(btrim(c->>'description_en'), ''), c->>'kind',
            coalesce((c->>'sort')::int, 0), nullif(c->>'out_unit', ''), nullif(c->>'base', ''),
            (nullif(c->>'normal_scrap_pct', ''))::numeric, (nullif(c->>'normal_capacity', ''))::numeric)
    on conflict (company_id, code) do update set name = excluded.name, name_en = excluded.name_en,
      description = excluded.description, description_en = excluded.description_en, kind = excluded.kind,
      sort = excluded.sort, out_unit = excluded.out_unit, base = excluded.base, normal_scrap_pct = excluded.normal_scrap_pct,
      normal_capacity = excluded.normal_capacity;
    n_c := n_c + 1;
  end loop;
  for c in select * from jsonb_array_elements(coalesce(p->'products', '[]'::jsonb)) loop
    n_p := n_p + 1;
    insert into erp.cost_products (company_id, code, name, name_en, jars_per_box, kg_per_jar, sale_price, sort)
    values (v_company, upper(btrim(c->>'code')), btrim(c->>'name'), nullif(btrim(c->>'name_en'), ''),
            (c->>'jars_per_box')::int, (c->>'kg_per_jar')::numeric, (c->>'sale_price')::numeric, coalesce((c->>'sort')::int, n_p * 10))
    on conflict (company_id, code) do update set name = excluded.name, name_en = excluded.name_en,
      jars_per_box = excluded.jars_per_box, kg_per_jar = excluded.kg_per_jar, sale_price = excluded.sale_price, sort = excluded.sort;
  end loop;
  return jsonb_build_object('centers', n_c, 'products', n_p);
end $function$
;
