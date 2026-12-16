-- =====================================================================
-- erp.cost_put_standards · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0113_standard_costing 0119_labour_variance   →   la vigente es la de 0119_labour_variance
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.cost_put_standards(v_company uuid, v_year integer, p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare c jsonb; v_center erp.cost_centers; v_prod uuid; n_r int := 0; n_l int := 0; v_h numeric; v_r numeric; v_fixed numeric;
begin
  if v_year is null then raise exception 'Choose the year of the standard cost card'; end if;
  if p ? 'rates' then
    delete from erp.cost_standard_rates where company_id = v_company and year = v_year;
    for c in select * from jsonb_array_elements(p->'rates') loop
      select * into v_center from erp.cost_centers where company_id = v_company and code = upper(c->>'center');
      if not found or v_center.kind not in ('production', 'finished') then raise exception 'Unknown production centre: %', c->>'center'; end if;
      v_h := nullif(c->>'labour_hours', '')::numeric;
      v_r := nullif(c->>'labour_rate', '')::numeric;
      v_fixed := coalesce((c->>'fixed_cost')::numeric, 0);
      if (v_h is null) <> (v_r is null) then
        raise exception 'Centre %: give both the standard hours and the standard cost of one hour (or neither)', v_center.code;
      end if;
      if v_h is not null and v_center.normal_capacity is not null and round(v_h * v_r * v_center.normal_capacity, 2) > v_fixed then
        raise exception 'Centre %: the standard labour at normal capacity (%) is more than the fixed costs of the rate (%)',
          v_center.code, round(v_h * v_r * v_center.normal_capacity, 2), v_fixed;
      end if;
      insert into erp.cost_standard_rates (company_id, year, center_id, fixed_cost, variable_rate, labour_hours, labour_rate)
      values (v_company, v_year, v_center.id, v_fixed, coalesce((c->>'variable_rate')::numeric, 0), v_h, v_r);
      n_r := n_r + 1;
    end loop;
  end if;
  if p ? 'lines' then
    delete from erp.cost_standards where company_id = v_company and year = v_year;
    for c in select * from jsonb_array_elements(p->'lines') loop
      select * into v_center from erp.cost_centers where company_id = v_company and code = upper(c->>'center');
      if not found or v_center.kind not in ('production', 'finished') then raise exception 'Unknown production centre: %', c->>'center'; end if;
      select id into v_prod from erp.cost_products where company_id = v_company and code = upper(c->>'product');
      if v_prod is null then raise exception 'Unknown product: %', c->>'product'; end if;
      if c->>'kind' = 'material' and (c->>'std_price') is null then raise exception 'A material of the cost card needs its standard price'; end if;
      n_l := n_l + 1;
      insert into erp.cost_standards (company_id, year, product_id, center_id, kind, concept, unit, norm, std_price, sort)
      values (v_company, v_year, v_prod, v_center.id, c->>'kind',
              case when c->>'kind' = 'conversion' then 'conversion' else btrim(c->>'concept') end,
              nullif(c->>'unit', ''), (c->>'norm')::numeric,
              case when c->>'kind' = 'conversion' then null else (c->>'std_price')::numeric end, n_l);
    end loop;
  end if;
  return jsonb_build_object('rates', n_r, 'lines', n_l);
end $function$
;
