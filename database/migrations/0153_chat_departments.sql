-- =====================================================================
-- 0153 · v1.16.0 · EL CHAT LEE EL RESULTADO POR DEPARTAMENTOS (ADR 0128)
-- ---------------------------------------------------------------------
-- «¿En qué departamentos se desvía el resultado del presupuesto?» estaba en el informe USALI (0147), pero el chat no podía leerlo.
--   1. erp.chat_departments (interna): lo real contra el presupuesto de un mes o del acumulado, con sus indicadores, las cuentas que se
--      desvían y, si es la cocina, qué parte es de cantidad y cuál de precio según el escandallo (0142).
--   2. erp.chat_tool: la consulta nueva, «real_contra_presupuesto». Las demás no cambian.
-- No calcula nada por su cuenta: ordena lo que dan erp.usali_statement, erp.usali_cells y erp.recipe_variance. Sin tablas nuevas y de
-- solo lectura. No depende de la 0152. Pruebas: fase 135. Re-ejecutable.
-- =====================================================================

-- ---------- 1. Lo real contra el presupuesto, por departamentos ----------
-- La llama solo erp.chat_tool, que ya ha comprobado el permiso; las funciones que usa lo comprueban otra vez.
-- Una diferencia de menos de 1 € es redondeo del presupuesto, no una desviación.
create or replace function erp.chat_departments(p_company uuid, p_month date, p_ytd boolean, p_en boolean)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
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
end $$;

revoke all on function erp.chat_departments(uuid, date, boolean, boolean) from public, anon, authenticated;

-- ---------- 2. Las consultas del chat (la 0151, con una más) ----------
create or replace function erp.chat_tool(p_company uuid, p_year int, p_tool text, p_args jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare
  a jsonb := coalesce(p_args, '{}'::jsonb);
  en boolean := coalesce(p_args ->> 'idioma', '') = 'en';
  fy record; r jsonb; f jsonb; v_k text; v_d date; v_desde date; v_hasta date; v_cuenta text; v_limite int; v_texto text; v_tipo text;
  v_n int; v_len int; v_unica text; v_prev boolean; v_nota text; v_card erp.pgc_cards%rowtype; v_name text;
begin
  if p_company is null or not coalesce(erp.can_read(p_company), false) or not coalesce(erp.ai_allowed(p_company), false) then
    raise exception 'chat_denied'; end if;
  if p_tool is null or p_tool not in ('contexto', 'explicar_cuenta', 'saldo_cuenta', 'mayor_cuenta', 'estado_financiero', 'ratios', 'flash_del_dia', 'buscar_asientos', 'real_contra_presupuesto') then
    raise exception 'chat_unknown_tool'; end if;
  if jsonb_typeof(a) <> 'object' then raise exception 'chat_bad_args' using detail = 'args: object'; end if;
  select y.year::int as year, y.starting_date, y.ending_date, y.status into fy from erp.fiscal_years y where y.company_id = p_company and y.year = p_year;
  if fy.year is null then raise exception 'chat_bad_args' using detail = 'ejercicio: ' || coalesce(p_year::text, '—'); end if;

  -- ----- Lo que llega del modelo no es de fiar: se comprueba todo -----
  foreach v_k in array array['fecha', 'desde', 'hasta'] loop
    if nullif(a ->> v_k, '') is not null then
      if a ->> v_k !~ '^\d{4}-\d{2}-\d{2}$' then raise exception 'chat_bad_args' using detail = v_k || ': AAAA-MM-DD'; end if;
      begin v_d := (a ->> v_k)::date;
      exception when others then raise exception 'chat_bad_args' using detail = v_k || ': AAAA-MM-DD'; end;
      if v_d not between fy.starting_date and fy.ending_date then
        raise exception 'chat_bad_args' using detail = format('%s: %s … %s', v_k, fy.starting_date, fy.ending_date); end if;
    end if;
  end loop;
  v_d := nullif(a ->> 'fecha', '')::date; v_desde := nullif(a ->> 'desde', '')::date; v_hasta := nullif(a ->> 'hasta', '')::date;
  if v_desde > v_hasta then raise exception 'chat_bad_args' using detail = 'desde > hasta'; end if;
  if p_tool in ('explicar_cuenta', 'saldo_cuenta', 'mayor_cuenta') then
    v_cuenta := a ->> 'cuenta';
    if coalesce(v_cuenta, '') !~ (case p_tool when 'explicar_cuenta' then '^[0-9]{3,4}$' else '^[0-9]{1,10}$' end) then
      raise exception 'chat_bad_args' using detail = case p_tool when 'explicar_cuenta' then 'cuenta: 3-4 cifras' else 'cuenta: 1-10 cifras' end; end if;
  end if;
  if p_tool in ('mayor_cuenta', 'buscar_asientos') then
    v_n := case p_tool when 'mayor_cuenta' then 30 else 20 end;
    if nullif(a ->> 'limite', '') is null then v_limite := v_n;
    elsif a ->> 'limite' !~ '^[0-9]{1,4}$' or (a ->> 'limite')::int not between 1 and v_n then
      raise exception 'chat_bad_args' using detail = 'limite: 1-' || v_n;
    else v_limite := (a ->> 'limite')::int; end if;
  end if;

  case p_tool
  when 'contexto' then
    select jsonb_build_object('empresa', c.name, 'actividad', c.industry, 'impuesto', case c.tax_territory when 'canary_islands' then 'IGIC' else 'IVA' end,
             'ejercicio', fy.year, 'desde', fy.starting_date, 'hasta', fy.ending_date, 'cerrado', fy.status <> 'open',
             'ultimo_asiento', (select max(e.posting_date) from erp.journal_entries e join erp.fiscal_years y on y.id = e.fiscal_year_id
                                where e.company_id = p_company and y.year = p_year and e.status = 'posted' and e.entry_type = 'normal'),
             'dia_flash', erp.flash_default_date(p_company),
             'ejercicios', (select jsonb_agg(jsonb_build_object('ejercicio', y.year, 'desde', y.starting_date, 'hasta', y.ending_date) order by y.year)
                            from erp.fiscal_years y where y.company_id = p_company),
             'fuente', case when en then 'Company data' else 'Ficha de la empresa' end, 'pantalla', '') into r
    from erp.companies c where c.id = p_company;

  when 'explicar_cuenta' then
    select * into v_card from erp.pgc_cards k where k.code in (v_cuenta, left(v_cuenta, 3)) order by length(k.code) desc limit 1;
    v_name := coalesce(case when en then (select t.name_en from erp.coa_template t where t.account_no = v_cuenta) end,
                       (select g.name from erp.pgc_accounts g where g.account = v_cuenta), (select t.name from erp.coa_template t where t.account_no = v_cuenta));
    if v_name is null and v_card.code is distinct from v_cuenta then raise exception 'chat_bad_args' using detail = 'cuenta: no está en el PGC PYMES'; end if;
    r := jsonb_strip_nulls(jsonb_build_object('cuenta', v_cuenta, 'nombre', v_name,
      'grupo', (select s.grp || ' ' || s.name from erp.pgc_groups s where s.grp = left(v_cuenta, 1)),
      'subgrupo', (select s.subgroup || ' ' || s.name from erp.pgc_subgroups s where s.subgroup = left(v_cuenta, 2)),
      'para_que_sirve', v_card.usage, 'al_debe', v_card.debits, 'al_haber', v_card.credits, 'saldo_normal', v_card.balance, 'ojo', nullif(v_card.warning, ''),
      'en_las_cuentas_anuales', (select jsonb_agg(distinct l) from erp.pgc_accounts g, jsonb_array_elements_text(g.statement_lines) l where g.account like v_cuenta || '%'),
      'validacion', case when v_card.code is not null and not v_card.validated then case when en then 'pending validation' else 'pendiente de validar' end end,
      'fuente', case when en then 'Chart of accounts card ' else 'Ficha del plan contable, cuenta ' end || v_cuenta, 'pantalla', 'pgc/' || v_cuenta));
    -- los números de norma no salen nunca por el chat
    r := regexp_replace(regexp_replace(r::text, '\s*\([^()]*NRV[^()]*\)', '', 'g'), '(la )?NRV\s*\d+\S*', 'el PGC', 'g')::jsonb;

  when 'saldo_cuenta' then
    select count(*), coalesce(jsonb_agg(jsonb_build_object('cuenta', t.account_no, 'nombre', case when en then coalesce(t.name_en, t.name) else t.name end,
             'saldo', abs(t.s), 'lado', case when t.s > 0 then 'deudor' when t.s < 0 then 'acreedor' else 'cero' end) order by abs(t.s) desc, t.account_no) , '[]'::jsonb),
           jsonb_build_object('debe', coalesce(sum(t.total_debit), 0), 'haber', coalesce(sum(t.total_credit), 0),
             'saldo', abs(coalesce(sum(t.s), 0)), 'lado', case when sum(t.s) > 0 then 'deudor' when sum(t.s) < 0 then 'acreedor' else 'cero' end)
             || case when sum(t.debit_balance) > 0 and sum(t.credit_balance) > 0 then
                  jsonb_build_object('suma_saldos_deudores', sum(t.debit_balance), 'suma_saldos_acreedores', sum(t.credit_balance)) else '{}'::jsonb end,
           case when count(*) = 1 then min(t.account_no) end
      into v_n, f, r, v_unica
    from (select b.*, b.debit_balance - b.credit_balance as s from erp.trial_balance(p_company, p_year, null, v_d) b where b.account_no like v_cuenta || '%') t;
    v_name := coalesce((select case when en then coalesce(g.name_en, g.name) else g.name end from erp.gl_accounts g where g.company_id = p_company and g.account_no = v_cuenta),
      case when en then (select t.name_en from erp.coa_template t where t.account_no = v_cuenta) end, (select t.name from erp.coa_template t where t.account_no = v_cuenta),
      (select g.name from erp.pgc_accounts g where g.account = v_cuenta), (select s.name from erp.pgc_subgroups s where s.subgroup = v_cuenta), (select s.name from erp.pgc_groups s where s.grp = v_cuenta));
    v_nota := case when v_n = 0 and v_name is null then case when en then 'This account does not exist in the company. Try fewer digits.' else 'Esa cuenta no existe en la empresa. Prueba con menos cifras.' end
      when v_n = 0 then case when en then 'No entries in this account up to that date.' else 'Esta cuenta no tiene movimientos hasta esa fecha.' end
      when left(v_cuenta, 1) in ('6', '7') and exists (select 1 from erp.journal_entries e join erp.fiscal_years y on y.id = e.fiscal_year_id
             where e.company_id = p_company and y.year = p_year and e.status = 'posted' and e.entry_type = 'closing_pl' and e.posting_date <= coalesce(v_d, fy.ending_date))
        then case when en then 'The year is closed: the closing entry sets income and expenses to zero. For the figure of the year use estado_financiero with tipo pyg, or a date before the closing.'
             else 'El ejercicio está regularizado: el asiento de cierre deja a cero los ingresos y los gastos. Para la cifra del año, usa estado_financiero con tipo pyg o una fecha anterior al cierre.' end end;
    r := jsonb_strip_nulls(jsonb_build_object('cuenta', v_cuenta, 'nombre', v_name, 'hasta', coalesce(v_d, fy.ending_date)) || r || jsonb_build_object(
      'saldo_normal', (select k.balance from erp.pgc_cards k where k.code in (left(v_cuenta, 4), left(v_cuenta, 3)) order by length(k.code) desc limit 1),
      'nota', v_nota, 'cuentas', v_n, 'filas', case when v_unica = v_cuenta then null else f end,
      'fuente', format(case when en then 'Trial balance, account %s, %s' else 'Sumas y saldos, cuenta %s, %s' end, v_cuenta, coalesce(to_char(v_d, 'DD/MM/YYYY'), p_year::text)),
      'pantalla', coalesce('reports/mayor/' || v_unica || '/' || p_year, 'reports')));

  when 'mayor_cuenta' then
    select count(*), case when count(*) = 1 then min(g.account_no) end into v_n, v_unica from erp.gl_accounts g where g.company_id = p_company and g.account_type = 'posting' and g.account_no like v_cuenta || '%'
      and exists (select 1 from erp.journal_lines l where l.company_id = p_company and l.gl_account_id = g.id);
    if v_n > 40 then raise exception 'chat_bad_args' using detail = 'cuenta: más cifras (hay ' || v_n || ' cuentas)'; end if;
    with m as materialized (
      select g.account_no, g.name, l.posting_date, l.entry_no, l.document_no, l.description, l.debit, l.credit, l.ord
      from erp.gl_accounts g, lateral erp.general_ledger(p_company, p_year, g.account_no, v_hasta) with ordinality l(posting_date, entry_no, document_no, description, debit, credit, running_balance, ord)
      where g.company_id = p_company and g.account_type = 'posting' and g.account_no like v_cuenta || '%'
        and exists (select 1 from erp.journal_lines x where x.company_id = p_company and x.gl_account_id = g.id)),
    p as (select * from m where v_desde is null or m.posting_date >= v_desde),
    u as (select * from p order by p.posting_date desc, p.entry_no desc nulls first, p.account_no, p.ord desc limit v_limite)
    select (select count(*) from p), jsonb_build_object('saldo_inicial', (select coalesce(sum(m.debit - m.credit), 0) from m where m.posting_date < v_desde),
             'debe', (select coalesce(sum(p.debit), 0) from p), 'haber', (select coalesce(sum(p.credit), 0) from p),
             'saldo_final', (select coalesce(sum(m.debit - m.credit), 0) from m)),
           coalesce((select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('fecha', u.posting_date, 'asiento', u.entry_no, 'cuenta', nullif(u.account_no, v_cuenta), 'documento', nullif(u.document_no, ''),
             'concepto', left(u.description, 120), 'debe', nullif(u.debit, 0), 'haber', nullif(u.credit, 0))) order by u.posting_date desc, u.entry_no desc nulls first, u.account_no, u.ord desc) from u), '[]'::jsonb)
      into v_n, r, f;
    v_nota := case when exists (select 1 from erp.journal_entries e join erp.fiscal_years y on y.id = e.fiscal_year_id
             where e.company_id = p_company and y.year = p_year and e.status = 'posted' and e.entry_type in ('closing', 'closing_pl') and e.posting_date <= coalesce(v_hasta, fy.ending_date))
      then case when en then 'It includes the year-end closing entries, which leave accounts at zero.' else 'Incluye los asientos de cierre del ejercicio, que dejan las cuentas a cero.' end end;
    r := jsonb_strip_nulls(jsonb_build_object('cuenta', v_cuenta, 'nombre', coalesce((select g.name from erp.gl_accounts g where g.company_id = p_company and g.account_no = v_cuenta),
        (select t.name from erp.coa_template t where t.account_no = v_cuenta), (select g.name from erp.pgc_accounts g where g.account = v_cuenta)),
      'desde', coalesce(v_desde, fy.starting_date), 'hasta', coalesce(v_hasta, fy.ending_date)) || r || jsonb_build_object(
      'saldos', case when en then 'positive = debit, negative = credit' else 'positivo = deudor, negativo = acreedor' end, 'movimientos', v_n, 'orden', case when en then 'newest first' else 'del más nuevo al más antiguo' end,
      'nota', v_nota, 'filas', f, 'truncated', case when v_n > jsonb_array_length(f) then true end,
      'fuente', format(case when en then 'General ledger, account %s, %s' else 'Libro mayor, cuenta %s, %s' end, v_cuenta, p_year),
      'pantalla', coalesce('reports/mayor/' || v_unica || '/' || p_year, 'reports')));

  when 'estado_financiero' then
    v_tipo := a ->> 'tipo';
    if v_tipo is null or v_tipo not in ('balance', 'pyg') then raise exception 'chat_bad_args' using detail = 'tipo: balance, pyg'; end if;
    v_prev := exists (select 1 from erp.fiscal_years y where y.company_id = p_company and y.year = p_year - 1);
    -- si hubiera más de 40 líneas, primero se quitan las de más detalle
    with s as (select x.*, row_number() over (order by x.level, x.sort) as orden from erp.financial_statement(p_company, p_year, v_tipo, v_d) x
               where x.amount <> 0 or (v_prev and coalesce(x.amount_prev, 0) <> 0))
    select (select count(*) from s), coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('linea', case when en then coalesce(s.label_en, s.label) else s.label end, 'nivel', s.level,
             'importe', s.amount, 'anterior', case when v_prev then s.amount_prev end)) order by s.sort), '[]'::jsonb) into v_n, f
    from s where s.orden <= 40;
    r := jsonb_strip_nulls(jsonb_build_object('estado', v_tipo, 'ejercicio', p_year, 'hasta', coalesce(v_d, fy.ending_date), 'modelo', 'PYMES',
      'ejercicio_anterior', case when v_prev then p_year - 1 end,
      'nota', case when not v_prev then case when en then 'There is no previous year in this company.' else 'Esta empresa no tiene ejercicio anterior.' end end,
      'filas', f, 'truncated', case when v_n > 40 then true end,
      'fuente', case v_tipo when 'balance' then case when en then 'Balance sheet, ' else 'Balance de situación, ' end else case when en then 'Income statement, ' else 'Cuenta de resultados, ' end end
        || coalesce(to_char(v_d, 'DD/MM/YYYY'), p_year::text),
      'pantalla', v_tipo || '/' || coalesce(v_d::text, p_year::text)));

  when 'ratios' then
    v_prev := exists (select 1 from erp.fiscal_years y where y.company_id = p_company and y.year = p_year - 1);
    select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('ratio', case when en then x.label_en else x.label end, 'valor', erp.ai_ratio_value(x.value, x.unit),
             'unidad', case x.unit when 'pct' then '%' when 'eur' then '€' when 'days' then case when en then 'days' else 'días' end end,
             'anterior', case when v_prev then erp.ai_ratio_value(x.value_prev, x.unit) end, 'formula', case when en then x.formula_en else x.formula end,
             'numerador', case when x.unit <> 'days' and x.den is not null then x.num end, 'denominador', case when x.unit <> 'days' then x.den end,   -- en días el numerador lleva ya × 365
             'minimo', erp.ai_ratio_value(x.ref_min, x.unit), 'maximo', erp.ai_ratio_value(x.ref_max, x.unit),
             'estado', case x.status when 'ok' then case when en then 'in range' else 'en zona' end when 'low' then case when en then 'low' else 'bajo' end when 'high' then case when en then 'high' else 'alto' end end)) order by x.sort), '[]'::jsonb)
      into f from erp.financial_ratios(p_company, p_year) x;
    r := jsonb_strip_nulls(jsonb_build_object('ejercicio', p_year, 'nota', case when en then 'minimo and maximo are a general guide, not a rule.' else 'minimo y maximo son una guía general, no una norma.' end, 'filas', f,
      'fuente', 'Ratios, ' || p_year, 'pantalla', 'ratios/' || p_year));

  when 'flash_del_dia' then
    v_d := coalesce(v_d, erp.flash_default_date(p_company));
    begin
      f := erp.daily_flash(p_company, v_d);
      v_nota := null;
    exception when raise_exception then f := null; v_nota := sqlerrm; end;   -- sin plan o sin días de trabajo: se dice, no falla
    if f is null or jsonb_typeof(f -> 'metrics') is distinct from 'array' then
      r := jsonb_build_object('fecha', v_d, 'sin_datos', true, 'motivo', coalesce(v_nota, case when en then 'There is no daily plan.' else 'No hay plan diario.' end));
    else
      r := erp.flash_cascade(p_company, v_d);
      select jsonb_build_object('fecha', v_d, 'datos_hasta', f -> 'data_date', 'dias_hechos', f #> '{days,done}', 'dias_que_quedan', f #> '{days,left}',
               'como_leerlo', case when en then 'avance = % of the plan to date; causes in euros' else 'avance = % del plan hasta ayer (o del mes, si no hay ritmo); causas en euros' end,
               'filas', coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
                 'medida', case when en then m.v ->> 'label_en' else case m.v ->> 'metric' when 'boxes' then 'Cajas de ' when 'sales' then 'Ventas de ' when 'shrinkage' then 'Mermas de ' when 'orders' then 'Pedidos: '
                             when 'return_rate' then 'Devoluciones: ' when 'grade_hours' then 'Horas: ' when 'realization' then 'Cobrado sobre la tarifa: ' when 'expected_cost' then 'Coste previsto: '
                             when 'incurred' then 'Gastado hasta ahora: ' else '' end || (m.v ->> 'label') end,
                 'unidad', case m.v ->> 'unit' when 'box' then 'cajas' when 'night' then 'noches' when 'order' then 'pedidos' when 'ticket' then 'tiques' when 'unit' then 'uds.' when 'pct' then '%'
                             when 'eur' then '€' when 'eur_unit' then '€' else m.v ->> 'unit' end,
                 'semaforo', case m.v ->> 'light' when 'red' then 'rojo' when 'amber' then 'ámbar' when 'green' then 'verde' else 'sin datos' end,
                 'es_coste', case when m.v ->> 'direction' = 'down' then true end,
                 'plan_mes', round((m.v ->> 'plan')::numeric, 2), 'real', round((m.v ->> 'actual')::numeric, 2), 'plan_hasta_ayer', m.v #> '{pace,to_date}', 'avance', m.v -> 'ratio',
                 'ritmo_al_dia', m.v #> '{pace,pace}', 'necesario_al_dia', m.v #> '{pace,needed}', 'fin_de_mes_a_este_ritmo', m.v #> '{pace,at_pace}',
                 'causas', (select jsonb_agg(jsonb_build_object('causa', case k.v ->> 'cause' when 'volume' then 'volumen' when 'sale_price' then 'precio de venta' when 'productivity' then 'productividad'
                                when 'rate' then 'tarifa' when 'quantity' then 'cantidad' when 'price' then 'precio' when 'spending' then 'gasto' when 'spent' then 'gastado' when 'committed' then 'comprometido'
                                when 'month_plan' then 'plan del mes' when 'tickets' then 'número de tiques' when 'ticket_value' then 'tique medio' when 'discount' then 'descuento' when 'revision' then 'revisión del coste'
                                when 'rhythm' then 'ritmo de la obra' when 'customer' then 'cliente' else k.v ->> 'cause' end, 'euros', k.v -> 'amount') order by k.n)
                            from jsonb_array_elements(r -> 'metrics') c, jsonb_array_elements(c -> 'causes') with ordinality k(v, n)
                            where c ->> 'metric' = m.v ->> 'metric' and c ->> 'item' = m.v ->> 'item' and (k.v ->> 'amount')::numeric <> 0 and m.v ->> 'light' in ('red', 'amber') and k.n <= 5))) order by m.n), '[]'::jsonb)) into r
      from jsonb_array_elements(f -> 'metrics') with ordinality m(v, n);
    end if;
    r := r || jsonb_build_object('fuente', case when en then 'Today, ' else 'Hoy (flash), ' end || to_char(v_d, 'DD/MM/YYYY'), 'pantalla', 'today/' || v_d);

  when 'real_contra_presupuesto' then   -- v1.16.0 · ADR 0128
    if nullif(a ->> 'mes', '') is not null then
      if a ->> 'mes' !~ '^\d{4}-(0[1-9]|1[0-2])$' then raise exception 'chat_bad_args' using detail = 'mes: AAAA-MM'; end if;
      v_d := (a ->> 'mes' || '-01')::date;
      if v_d not between date_trunc('month', fy.starting_date)::date and fy.ending_date then
        raise exception 'chat_bad_args' using detail = format('mes: %s … %s', to_char(fy.starting_date, 'YYYY-MM'), to_char(fy.ending_date, 'YYYY-MM')); end if;
    else
      -- sin mes, el que abre la pantalla; si es de otro ejercicio, el último del que se pide
      v_d := erp.usali_month(p_company, null);
      if v_d not between date_trunc('month', fy.starting_date)::date and fy.ending_date then v_d := date_trunc('month', fy.ending_date)::date; end if;
    end if;
    v_tipo := coalesce(nullif(a ->> 'periodo', ''), 'mes');
    if v_tipo not in ('mes', 'acumulado') then raise exception 'chat_bad_args' using detail = 'periodo: mes, acumulado'; end if;
    r := erp.chat_departments(p_company, v_d, v_tipo = 'acumulado', en);

  when 'buscar_asientos' then
    v_texto := btrim(coalesce(a ->> 'texto', ''));
    if length(v_texto) not between 2 and 60 then raise exception 'chat_bad_args' using detail = 'texto: 2-60'; end if;
    -- sin distinguir tildes ni mayúsculas; «%» y «_» son letras normales
    v_k := '%' || replace(replace(replace(translate(lower(v_texto), 'áéíóúü', 'aeiouu'), '\', '\\'), '%', '\%'), '_', '\_') || '%';
    -- da lo mismo que entries_list (lo comprueba la fase 133), pero primero filtra y solo suma las líneas de lo que enseña: con 43.000
    -- asientos, entries_list entera tarda casi 4 segundos
    with e as materialized (select j.id, j.entry_no, j.posting_date, j.description, j.document_no from erp.journal_entries j
      where j.company_id = p_company and j.status = 'posted' and j.posting_date between coalesce(v_desde, fy.starting_date) and coalesce(v_hasta, fy.ending_date)
        and translate(lower(coalesce(j.description, '') || ' ' || coalesce(j.document_no, '')), 'áéíóúü', 'aeiouu') like v_k)
    select (select count(*) from e), coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('asiento', u.entry_no, 'fecha', u.posting_date, 'concepto', left(u.description, 140), 'documento', nullif(u.document_no, ''),
             'importe', (select sum(l.debit) from erp.journal_lines l where l.entry_id = u.id))) order by u.posting_date desc, u.entry_no desc), '[]'::jsonb) into v_n, f
    from (select * from e order by e.posting_date desc, e.entry_no desc limit v_limite) u;
    r := jsonb_strip_nulls(jsonb_build_object('texto', v_texto, 'desde', coalesce(v_desde, fy.starting_date), 'hasta', coalesce(v_hasta, fy.ending_date), 'encontrados', v_n, 'filas', f,
      'truncated', case when v_n > jsonb_array_length(f) then true end,
      'fuente', case when en then 'Journal entries, ' else 'Asientos, ' end || p_year, 'pantalla', 'entries'));
  end case;

  -- ----- Lo que no cabe se recorta por el final, y se dice -----
  if jsonb_typeof(r -> 'filas') = 'array' then
    v_len := length((r - 'filas')::text) + 30;
    select coalesce(jsonb_agg(x.v order by x.n), '[]'::jsonb) into f
    from (select t.v, t.n, sum(length(t.v::text) + 2) over (order by t.n) as acumulado from jsonb_array_elements(r -> 'filas') with ordinality t(v, n)) x
    where x.n <= 40 and x.acumulado <= 6000 - v_len;
    if jsonb_array_length(f) < jsonb_array_length(r -> 'filas') then r := r || jsonb_build_object('truncated', true); end if;
    r := jsonb_set(r, '{filas}', f);
  end if;
  return r;
end $$;

comment on function erp.chat_tool(uuid, int, text, jsonb) is 'Las consultas de solo lectura del chat «Pregúntale a tu empresa» (v1.14.0, ADR 0126; v1.16.0, ADR 0128)';
revoke all on function erp.chat_tool(uuid, int, text, jsonb) from public, anon;
grant execute on function erp.chat_tool(uuid, int, text, jsonb) to authenticated;
