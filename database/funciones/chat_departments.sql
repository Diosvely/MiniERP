-- =====================================================================
-- erp.chat_departments · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0153_chat_departments   →   la vigente es la de 0153_chat_departments
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.chat_departments(p_company uuid, p_month date, p_ytd boolean, p_en boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  s jsonb; r jsonb; v_real text := case when p_ytd then 'ytd' else 'm' end; v_plan text := case when p_ytd then 'yb' else 'mb' end; v_has boolean;
  v_rows jsonb; v_kpis jsonb; v_dev jsonb; v_n int; v_lines jsonb; v_recipes jsonb;
  v_source text := case when p_en then 'USALI statement, ' else 'Informe USALI, ' end || case when p_ytd then case when p_en then 'January to ' else 'de enero a ' end else '' end || to_char(p_month, 'MM/YYYY');
  -- los mismos nombres que enseña la pantalla
  v_names jsonb := case when p_en then
    '{"revenue":"Total revenue","rooms":"Rooms","food_beverage":"Food and beverage","other_operated":"Other operated departments","misc_income":"Miscellaneous income","departmental":"Departmental profit","admin_general":"Administrative and general","info_telecom":"Information and telecommunications","sales_marketing":"Sales and marketing","property_maintenance":"Property maintenance","utilities":"Utilities","gop":"GOP, gross operating profit","management_fees":"Management fees","non_operating":"Rent, property taxes and insurance","unassigned":"Unclassified","ebitda":"EBITDA","reserve":"Replacement reserve","ebitda_after":"EBITDA after the reserve","depreciation":"Depreciation","interest":"Interest","income_tax":"Income tax","result":"Result","occupancy":"Occupancy","adr":"Average daily rate (ADR)","revpar":"RevPAR","trevpar":"TRevPAR","goppar":"GOPPAR","cpor":"Cost per occupied room (CPOR)","labor_total":"Labour over revenue","labor_rooms":"Rooms labour","labor_fb":"Food and beverage labour","fb_cost":"Food and beverage cost","cogs":"cost of sales","labor":"labour","other":"other expenses","income":"revenue"}'::jsonb
  else
    '{"revenue":"Ingresos totales","rooms":"Habitaciones","food_beverage":"Alimentos y bebidas","other_operated":"Otros departamentos","misc_income":"Ingresos varios","departmental":"Resultado de los departamentos","admin_general":"Administración","info_telecom":"Informática y telefonía","sales_marketing":"Comercial y marketing","property_maintenance":"Mantenimiento","utilities":"Energía y agua","gop":"GOP, resultado bruto de explotación","management_fees":"Honorarios de gestión","non_operating":"Alquileres, impuestos del inmueble y seguros","unassigned":"Sin clasificar","ebitda":"EBITDA","reserve":"Reserva de reposición","ebitda_after":"EBITDA después de la reserva","depreciation":"Amortizaciones","interest":"Intereses","income_tax":"Impuesto sobre beneficios","result":"Resultado","occupancy":"Ocupación","adr":"Precio medio (ADR)","revpar":"RevPAR","trevpar":"TRevPAR","goppar":"GOPPAR","cpor":"Coste por habitación ocupada (CPOR)","labor_total":"Personal sobre ingresos","labor_rooms":"Personal de Habitaciones","labor_fb":"Personal de Alimentos y bebidas","fb_cost":"Coste de comida y bebida","cogs":"coste de ventas","labor":"personal","other":"otros gastos","income":"ingresos"}'::jsonb end;
begin
  s := erp.usali_statement(p_company, p_month, true);
  if not (s ->> 'ready')::boolean then
    return jsonb_build_object('sin_datos', true, 'motivo', case when p_en then 'This statement by departments only exists for hotels. For the month against the plan, use flash_del_dia.'
        else 'Este informe por departamentos solo existe para los hoteles. Para el mes frente al plan, usa flash_del_dia.' end, 'fuente', v_source, 'pantalla', 'hotel_usali');
  end if;
  v_has := s -> 'columns' ? v_plan;

  -- las líneas del informe, con los totales; las que están a cero no salen
  select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('linea', v_names ->> (x.v ->> 'code'), 'total', case when x.v ->> 'kind' = 'total' then true end, 'real', q.r)
           || case when v_has then jsonb_build_object('presupuesto', q.b, 'diferencia', q.r - q.b, 'diferencia_pct', case when abs(q.r - q.b) >= 1 then round(100 * (q.r - q.b) / nullif(abs(q.b), 0), 2) end) else '{}'::jsonb end) order by x.n),
         jsonb_agg(v_names ->> (x.v ->> 'code') order by x.n) filter (where x.v ->> 'kind' = 'line' and x.v ->> 'code' <> 'reserve' and abs(q.r - q.b) >= 1)
    into v_rows, v_lines
  from jsonb_array_elements(s -> 'rows') with ordinality x(v, n)
  cross join lateral (select (x.v #>> array['values', v_real])::numeric as r, (x.v #>> array['values', v_plan])::numeric as b) q
  where q.r <> 0 or q.b <> 0;

  select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('indicador', v_names ->> (x.v ->> 'code'), 'unidad', case x.v ->> 'unit' when 'pct' then '%' else '€' end, 'real', q.r, 'presupuesto', q.b,
             'va', case when q.r = q.b then case when p_en then 'same' else 'igual' end when (q.r > q.b) = (x.v ->> 'better' = 'up') then case when p_en then 'better' else 'mejor' end
                        when q.r <> q.b then case when p_en then 'worse' else 'peor' end end)) order by x.n)
    into v_kpis
  from jsonb_array_elements(s -> 'kpis') with ordinality x(v, n)
  cross join lateral (select (x.v #>> array['values', v_real])::numeric as r, (x.v #>> array['values', v_plan])::numeric as b) q
  where q.r is not null;

  if v_has then
    -- qué cuentas hay detrás, de la que más pesa a la que menos. Los importes, sin signo; el efecto, sobre el resultado
    with c as (select z.line, z.section, coalesce(z.account_no, z.name) as k, max(z.account_no) as account_no, 
                      max(case when z.account_no is null and z.name ~ '^[a-z_]+$' then v_names ->> z.line when p_en then coalesce(z.name_en, z.name) else z.name end) as name,
                      coalesce(sum(z.amount) filter (where z.col = v_real), 0) as r, coalesce(sum(z.amount) filter (where z.col = v_plan), 0) as b
               from erp.usali_cells(p_company, p_month, true) z where z.col in (v_real, v_plan) group by 1, 2, 3),
    d as (select c.*, case when c.section = 'revenue' then 1 else -1 end as g, row_number() over (order by abs(c.r - c.b) desc, c.k) as n from c where abs(c.r - c.b) >= 1)
    select count(*), coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('departamento', v_names ->> d.line, 'cuenta', d.account_no, 'nombre', d.name, 'tipo', v_names ->> (case d.section when 'revenue' then 'income' else d.section end),
             'real', d.r * d.g, 'presupuesto', d.b * d.g, 'efecto_en_el_resultado', d.r - d.b)) order by d.n) filter (where d.n <= 8), '[]'::jsonb) into v_n, v_dev from d;

    -- la comida que se desvía: cantidad o precio, ingrediente a ingrediente, si ese mes hay consumo apuntado en un escandallo
    if not p_ytd and v_lines ? (v_names ->> 'food_beverage') then
      select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('escandallo', case when p_en then coalesce(q.v ->> 'name_en', q.v ->> 'name') else q.v ->> 'name' end, 'segun_escandallo', q.v -> 'standard', 'real', q.v -> 'real', 'de_mas', q.v -> 'variance',
               'por_cantidad', q.v -> 'quantity_variance', 'por_precio', q.v -> 'price_variance', 'resto_que_el_escandallo_no_explica', case when q.n = 1 then q.v #> '{family,rest}' end,
               'ingredientes', (select jsonb_agg(jsonb_build_object('nombre', case when p_en then coalesce(l ->> 'name_en', l ->> 'name') else l ->> 'name' end, 'de_mas', l -> 'total', 'por_cantidad', l -> 'quantity_variance', 'por_precio', l -> 'price_variance')
                                  order by abs((l ->> 'total')::numeric) desc) from jsonb_array_elements(q.v -> 'lines') l where (l ->> 'total')::numeric <> 0))) order by q.code)
        into v_recipes
      from (select e.code, count(*) over () as n, erp.recipe_variance(p_company, p_month, e.id) as v from erp.recipes e
            where e.company_id = p_company and exists (select 1 from erp.recipe_usage u where u.recipe_id = e.id and u.month = p_month) order by e.code limit 3) q
      where (q.v ->> 'variance')::numeric <> 0;
    end if;
  end if;

  r := jsonb_strip_nulls(jsonb_build_object('mes', to_char(p_month, 'YYYY-MM'), 'periodo', case when p_ytd then case when p_en then 'January to that month' else 'de enero a ese mes' end else case when p_en then 'that month' else 'ese mes' end end,
    'signos', case when p_en then 'in filas, expenses are negative; a positive diferencia or effect is good for the result' else 'en filas, los gastos van en negativo; una diferencia o un efecto positivo es bueno para el resultado' end,
    'departamentos_que_se_desvian', case when v_has then coalesce(v_lines, '[]'::jsonb) end,
    'nota', case when not v_has then case when p_en then 'There is no budget for this year: only actual figures.' else 'No hay presupuesto de este año: solo salen las cifras reales.' end
                 when v_n = 0 then case when p_en then 'Nothing deviates from the budget.' else 'Nada se desvía del presupuesto.' end
                 else format(case when p_en then 'Accounts that deviate: %s. Everything else is on budget: there are no more deviations.' else 'Cuentas que se desvían: %s. Todo lo demás va como el presupuesto: no hay más desviaciones.' end, v_n) end,
    'desviaciones', v_dev, 'por_que_la_comida', v_recipes, 'indicadores', v_kpis, 'filas', v_rows, 'fuente', v_source, 'pantalla', 'hotel_usali/' || to_char(p_month, 'YYYY-MM')));
  return r;
end $function$
;
