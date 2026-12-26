-- =====================================================================
-- erp.usali_statement · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0147_usali_statement   →   la vigente es la de 0147_usali_statement
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.usali_statement(p_company uuid, p_month date DEFAULT NULL::date, p_compare boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare m date; v_y int; v_m int; v_cells jsonb; v_rows jsonb; v_cols text[]; v_pct numeric; v_start date; f jsonb; v_kpis jsonb; v_nights jsonb := '{}'; n record; n2 record; v_check jsonb; v_res jsonb; v_moved jsonb; v_free jsonb; v_accounts jsonb;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  m := erp.usali_month(p_company, p_month); v_y := extract(year from m)::int; v_m := extract(month from m)::int;
  if not exists (select 1 from erp.departments d where d.company_id = p_company and d.role = 'rooms') then return jsonb_build_object('month', m, 'ready', false); end if;
  select coalesce(jsonb_agg(to_jsonb(c)), '[]') into v_cells from erp.usali_cells(p_company, m, p_compare) c;
  select array_agg(q.c order by q.o) into v_cols from unnest(array['m', 'mb', 'ytd', 'yb', 'mp', 'yp']) with ordinality q(c, o)
  where q.c in ('m', 'ytd') or q.c in ('mb', 'yb') and exists (select 1 from jsonb_array_elements(v_cells) x where x->>'col' = 'yb') or q.c in ('mp', 'yp') and exists (select 1 from jsonb_array_elements(v_cells) x where x->>'col' = 'yp');

  -- la reserva de reposición: la misma cifra de la v1.9.0; la del presupuesto, con el mismo % sobre sus ingresos
  select r.pct, r.start_month into v_pct, v_start from erp.ffe_reserve_rules r where r.company_id = p_company;
  if v_pct is not null and m >= v_start and m <= v_start + interval '10 years' then
    f := erp.ffe_reserve(p_company, m);
    select jsonb_build_object('m', coalesce(sum((x->>'reserve')::numeric) filter (where (x->>'month')::date = m), 0), 'ytd', coalesce(sum((x->>'reserve')::numeric) filter (where (x->>'month')::date >= make_date(v_y, 1, 1)), 0),
        'mp', coalesce(sum((x->>'reserve')::numeric) filter (where (x->>'month')::date = m - interval '1 year'), 0),
        'yp', coalesce(sum((x->>'reserve')::numeric) filter (where (x->>'month')::date between make_date(v_y - 1, 1, 1) and m - interval '1 year'), 0)) into v_res from jsonb_array_elements(f->'months') x;
    select v_res || jsonb_build_object('mb', coalesce(sum(q.v) filter (where q.month = v_m), 0), 'yb', coalesce(sum(q.v), 0)) into v_res
    from (select l.month, round(sum(l.amount) * v_pct / 100, 2) as v from erp.budget_models b join erp.budget_model_lines l on l.model_id = b.id
          where b.company_id = p_company and b.year = v_y and l.section = 'income' and l.month <= v_m and make_date(v_y, l.month, 1) >= v_start group by l.month) q;
  end if;

  with c as (select * from jsonb_to_recordset(v_cells) as x(col text, line text, section text, amount numeric)),
  t as (select c.col, c.line, sum(c.amount) as v, coalesce(sum(c.amount) filter (where c.section = 'revenue'), 0) as rev from c group by 1, 2
        union all select r.key, 'reserve', -r.value::numeric, 0 from jsonb_each_text(coalesce(v_res, '{}')) r),
  den as (select k.col, coalesce((select sum(t.rev) from t join erp.usali_lines() l on l.code = t.line where l.block = 'operating' and t.col = k.col), 0) as rev from unnest(v_cols) k(col)),
  o as (select l.code, l.sort, l.block, 'line' as kind, array[l.code] as members from erp.usali_lines() l
        where l.code <> 'unassigned' or exists (select 1 from t where t.line = 'unassigned' and t.v <> 0)
        union all select 'revenue', 0, 'revenue', 'total', null
        union all select z.code, z.sort, z.block, 'total', (select array_agg(l.code) from erp.usali_lines() l where l.sort < z.sort) || case when z.code = 'ebitda_after' then array['reserve'] else array[]::text[] end
          from (values ('departmental', 45, 'operating'), ('gop', 95, 'undistributed'), ('ebitda', 125, 'fixed'), ('ebitda_after', 127, 'reserve'), ('result', 160, 'outside')) z(code, sort, block) where z.code <> 'ebitda_after' or v_res is not null
        union all select 'reserve', 126, 'reserve', 'line', array['reserve'] where v_res is not null),
  v as (select o.code, o.sort, o.block, o.kind, den.col, den.rev as den, case when o.code = 'revenue' then den.rev else coalesce((select sum(t.v) from t where t.col = den.col and t.line = any (o.members)), 0) end as v,
               case when o.kind = 'line' then coalesce((select sum(t.rev) from t where t.col = den.col and t.line = o.code), 0) end as rev from o cross join den)
  select jsonb_agg(jsonb_build_object('code', q.code, 'block', q.block, 'kind', q.kind, 'values', q.vals, 'pct', q.pct, 'revenue', q.revs) order by q.sort) into v_rows
  from (select v.code, v.sort, v.block, v.kind, jsonb_object_agg(v.col, v.v) as vals, jsonb_object_agg(v.col, case when v.den > 0 then round(100 * v.v / v.den, 2) end) as pct,
               case when v.kind = 'line' then jsonb_object_agg(v.col, v.rev) end as revs from v group by 1, 2, 3, 4) q;

  -- la comprobación: el resultado del informe frente a la PyG de «Informes», que se calcula por otro camino
  select jsonb_object_agg(q.col, jsonb_build_object('ebitda', q.e, 'depreciation', q.d, 'interest', q.i, 'income_tax', q.x, 'result', q.r, 'pyg', q.p, 'ok', q.r = q.p)) into v_check
  from (select k.col, z.e, z.d, z.i, z.x, z.r, case k.col when 'ytd' then a.now when 'm' then a.now - case when v_m = 1 then 0 else a.before end end as p
        from (values ('m'), ('ytd')) k(col)
        cross join lateral (select max((r#>>array['values', k.col])::numeric) filter (where r->>'code' = 'ebitda') as e, max((r#>>array['values', k.col])::numeric) filter (where r->>'code' = 'depreciation') as d,
            max((r#>>array['values', k.col])::numeric) filter (where r->>'code' = 'interest') as i, max((r#>>array['values', k.col])::numeric) filter (where r->>'code' = 'income_tax') as x,
            max((r#>>array['values', k.col])::numeric) filter (where r->>'code' = 'result') as r from jsonb_array_elements(v_rows) r) z
        cross join (select coalesce(max(s.amount) filter (where s.at = (m + interval '1 month')::date - 1), 0) as now, coalesce(max(s.amount) filter (where s.at = m - 1), 0) as before
                    from erp.fs_amounts_at(p_company, v_y, 'pyg', array[(m + interval '1 month')::date - 1, m - 1]) s where s.code = 'PD') a) q;

  -- los indicadores, por columna
  select * into n from erp.usali_nights(p_company, v_y, v_m, v_m); select * into n2 from erp.usali_nights(p_company, v_y, 1, v_m);
  v_nights := jsonb_build_object('m', jsonb_build_array(n.available, n.occupied), 'ytd', jsonb_build_array(n2.available, n2.occupied), 'mb', jsonb_build_array(n.available, n.planned), 'yb', jsonb_build_array(n2.available, n2.planned));
  if 'yp' = any (v_cols) then
    select * into n from erp.usali_nights(p_company, v_y - 1, v_m, v_m); select * into n2 from erp.usali_nights(p_company, v_y - 1, 1, v_m);
    v_nights := v_nights || jsonb_build_object('mp', jsonb_build_array(n.available, n.occupied), 'yp', jsonb_build_array(n2.available, n2.occupied));
  end if;
  with c as (select * from jsonb_to_recordset(v_cells) as x(col text, line text, section text, amount numeric)),
  s as (select k.col, (v_nights->k.col->>0)::numeric as av, (v_nights->k.col->>1)::numeric as oc,
      coalesce((select sum(c.amount) from c join erp.usali_lines() l on l.code = c.line where c.col = k.col and l.block = 'operating' and c.section = 'revenue'), 0) as rev,
      coalesce((select sum(c.amount) from c where c.col = k.col and c.line = 'rooms' and c.section = 'revenue'), 0) as rr, coalesce((select sum(c.amount) from c where c.col = k.col and c.line = 'food_beverage' and c.section = 'revenue'), 0) as fr,
      -coalesce((select sum(c.amount) from c where c.col = k.col and c.line = 'rooms' and c.section <> 'revenue'), 0) as rc, -coalesce((select sum(c.amount) from c where c.col = k.col and c.section = 'labor'), 0) as lab,
      -coalesce((select sum(c.amount) from c where c.col = k.col and c.line = 'rooms' and c.section = 'labor'), 0) as rl, -coalesce((select sum(c.amount) from c where c.col = k.col and c.line = 'food_beverage' and c.section = 'labor'), 0) as fl,
      -coalesce((select sum(c.amount) from c where c.col = k.col and c.line = 'food_beverage' and c.section = 'cogs'), 0) as fc,
      (select (r#>>array['values', k.col])::numeric from jsonb_array_elements(v_rows) r where r->>'code' = 'gop') as gop from unnest(v_cols) k(col))
  select jsonb_agg(jsonb_build_object('code', q.code, 'unit', q.unit, 'better', q.better, 'values', q.vals) order by q.o) into v_kpis
  from (select z.o, z.code, z.unit, z.better, jsonb_object_agg(s.col, z.v) as vals from s cross join lateral (values
      (1, 'occupancy', 'pct', 'up', round(100 * s.oc / nullif(s.av, 0), 2)), (2, 'adr', 'eur', 'up', round(s.rr / nullif(s.oc, 0), 2)), (3, 'revpar', 'eur', 'up', round(s.rr / nullif(s.av, 0), 2)),
      (4, 'trevpar', 'eur', 'up', round(s.rev / nullif(s.av, 0), 2)), (5, 'goppar', 'eur', 'up', round(s.gop / nullif(s.av, 0), 2)), (6, 'cpor', 'eur', 'down', round(s.rc / nullif(s.oc, 0), 2)),
      (7, 'labor_total', 'pct', 'down', round(100 * s.lab / nullif(s.rev, 0), 2)), (8, 'labor_rooms', 'pct', 'down', round(100 * s.rl / nullif(s.rr, 0), 2)), (9, 'labor_fb', 'pct', 'down', round(100 * s.fl / nullif(s.fr, 0), 2)),
      (10, 'fb_cost', 'pct', 'down', round(100 * s.fc / nullif(s.fr, 0), 2))) z(o, code, unit, better, v) group by 1, 2, 3, 4) q;

  -- lo que en «Cuenta por departamentos» está debajo del GOP (o sin departamento) y aquí sube a Ingresos varios
  select jsonb_object_agg(k.col, coalesce((select sum((x->>'amount')::numeric) from jsonb_array_elements(v_cells) x where x->>'col' = k.col and x->>'line' = 'misc_income'
      and exists (select 1 from erp.gl_accounts g left join erp.account_departments ad on ad.company_id = p_company and ad.gl_account_id = g.id left join erp.departments d on d.id = ad.department_id
                  where g.company_id = p_company and g.account_no = x->>'account_no' and coalesce(d.kind, 'below_gop') = 'below_gop')), 0)) into v_moved from (values ('m'), ('ytd')) k(col);
  -- las cuentas del año con su sitio, y las líneas del presupuesto que nadie ha repartido
  select coalesce(jsonb_agg(jsonb_build_object('account_no', q.account_no, 'name', q.name, 'name_en', q.name_en, 'line', q.line, 'section', q.section, 'manual', q.manual) order by q.account_no), '[]') into v_accounts
  from (select distinct x.account_no, x.name, x.name_en, x.line, x.section, exists (select 1 from erp.account_usali_overrides o join erp.gl_accounts g on g.id = o.gl_account_id where o.company_id = p_company and g.account_no = x.account_no) as manual
        from jsonb_to_recordset(v_cells) as x(col text, account_no text, name text, name_en text, line text, section text) where x.account_no is not null) q;
  select coalesce(jsonb_agg(jsonb_build_object('concept', q.concept, 'name_en', q.name_en, 'amount', q.v) order by q.concept), '[]') into v_free
  from (select x.concept, max(x.name_en) as name_en, sum(x.amount) as v from jsonb_to_recordset(v_cells) as x(col text, line text, account_no text, concept text, name_en text, amount numeric) where x.col = 'yb' and x.line = 'unassigned' and x.account_no is null group by 1) q;
  return jsonb_build_object('month', m, 'ready', true, 'columns', to_jsonb(v_cols), 'rows', v_rows, 'kpis', v_kpis, 'check', v_check, 'reserve_pct', case when v_res is not null then v_pct end,
    'moved', v_moved, 'accounts', v_accounts, 'budget_free', v_free, 'budget_purpose', (select b.purpose from erp.budget_models b where b.company_id = p_company and b.year = v_y));
end $function$
;
