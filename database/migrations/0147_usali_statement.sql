-- =====================================================================
-- 0147 · v1.11.0 · HOTEL IV: EL INFORME USALI (ADR 0122)
-- ---------------------------------------------------------------------
-- Diseño v1.11.0 (26-12-2026). La edición de USALI, sus nombres y el todo incluido, pendientes de validar por Diosvely con el manual.
-- No crea datos contables ni asientos: ordena los apuntes de los grupos 6 y 7 que ya existen.
--   · LA LÍNEA: departments.usali_line. Lo que está «por debajo del GOP» o sin departamento se clasifica por su cuenta (erp.usali_line_of).
--   · EL TIPO DE GASTO: 64 personal; 60 y 61 coste de ventas (solo donde se venden cosas); el resto, otros gastos (erp.usali_section).
--   · LO QUE NO ENCAJA: erp.account_usali_overrides, a mano y guardado (erp.save_usali_account).
--   · EL PRESUPUESTO: el modelo del año (0136 y 0138) no tiene departamentos. erp.usali_budget_accounts dice a qué subcuentas va cada línea.
--   · EL INFORME: erp.usali_statement (resumen, indicadores y comprobación con la PyG) y erp.usali_schedule (el anexo de una línea).
-- Pruebas: fase 131. Las fases 1 a 130 no cambian. Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Las líneas, el tipo de gasto y la línea de una cuenta
-- ---------------------------------------------------------------------
create or replace function erp.usali_lines()
returns table (code text, block text, sort int) language sql immutable set search_path = erp, public as $$
  values ('rooms', 'operating', 10), ('food_beverage', 'operating', 20), ('other_operated', 'operating', 30), ('misc_income', 'operating', 40),
         ('admin_general', 'undistributed', 50), ('info_telecom', 'undistributed', 60), ('sales_marketing', 'undistributed', 70), ('property_maintenance', 'undistributed', 80), ('utilities', 'undistributed', 90),
         ('management_fees', 'fees', 100), ('non_operating', 'fixed', 110), ('unassigned', 'fixed', 120),
         ('depreciation', 'outside', 130), ('interest', 'outside', 140), ('income_tax', 'outside', 150);
$$;

alter table erp.departments add column if not exists usali_line text;
alter table erp.departments drop constraint if exists departments_usali_line_check;
alter table erp.departments add constraint departments_usali_line_check check (usali_line in
  ('rooms', 'food_beverage', 'other_operated', 'misc_income', 'admin_general', 'info_telecom', 'sales_marketing', 'property_maintenance', 'utilities', 'management_fees', 'non_operating'));
comment on column erp.departments.usali_line is 'Line of the USALI statement. Empty: by the kind of department and, below the GOP, by the account';

-- La amortización, los intereses y el impuesto van siempre fuera, estén en el departamento que estén. p_kind vacío: la cuenta no tiene departamento
create or replace function erp.usali_line_of(p_account text, p_kind text, p_line text)
returns text language sql immutable set search_path = erp, public as $$
  select case when p_account ~ '^(68|69[012]|79[012])' then 'depreciation'
              when p_account ~ '^(66|76|69[6789]|79[6789])' then 'interest'
              when p_account ~ '^63[038]' then 'income_tax'
              when p_line is not null then p_line
              when p_kind = 'operating' then 'other_operated'
              when p_kind = 'undistributed' then 'admin_general'
              when p_account ~ '^75' then 'misc_income'                          -- el no-show y las anulaciones retenidas
              when p_kind = 'below_gop' or p_account ~ '^(621|625|631|634|639|67|77)' then 'non_operating'
              else 'unassigned' end;
$$;

create or replace function erp.usali_section(p_account text, p_line text)
returns text language sql immutable set search_path = erp, public as $$
  select case when p_account like '7%' then 'revenue' when p_account like '64%' then 'labor'
              when p_account ~ '^6[01]' and p_line in ('food_beverage', 'other_operated') then 'cogs' else 'other' end;
$$;

-- ---------------------------------------------------------------------
-- 2) Tablas
-- ---------------------------------------------------------------------
create table if not exists erp.account_usali_overrides (
  company_id     uuid not null references erp.companies (id) on delete cascade,
  gl_account_id  uuid not null references erp.gl_accounts (id) on delete cascade,
  usali_line     text check (usali_line in ('rooms', 'food_beverage', 'other_operated', 'misc_income', 'admin_general', 'info_telecom', 'sales_marketing', 'property_maintenance', 'utilities',
                                            'management_fees', 'non_operating', 'depreciation', 'interest', 'income_tax')),
  section        text check (section in ('labor', 'cogs', 'other')),
  updated_at     timestamptz not null default now(),
  primary key (company_id, gl_account_id),
  check (usali_line is not null or section is not null)
);
comment on table erp.account_usali_overrides is 'Accounts moved by hand in the USALI statement: another line, another kind of cost, or both';
create index if not exists account_usali_overrides_account_idx on erp.account_usali_overrides (gl_account_id);

create table if not exists erp.usali_budget_accounts (
  company_id     uuid not null references erp.companies (id) on delete cascade,
  concept        text not null check (length(btrim(concept)) between 1 and 160),       -- el nombre del coste fijo o el concepto del motor
  gl_account_id  uuid not null references erp.gl_accounts (id) on delete cascade,
  weight         numeric(15, 4) not null check (weight > 0),                            -- si va a varias subcuentas, su parte
  primary key (company_id, concept, gl_account_id)
);
comment on table erp.usali_budget_accounts is 'Which accounts each line of the yearly budget goes to, so the USALI statement can compare by department';
create index if not exists usali_budget_accounts_account_idx on erp.usali_budget_accounts (gl_account_id);

do $$ declare t text; begin
  foreach t in array array['account_usali_overrides', 'usali_budget_accounts'] loop
    execute format('alter table erp.%I enable row level security', t);
    execute format('drop policy if exists read on erp.%I', t);
    execute format('create policy read on erp.%I for select to authenticated using (erp.can_read(company_id))', t);
    execute format('revoke all on erp.%I from anon, public', t);
    execute format('revoke insert, update, delete, truncate on erp.%I from authenticated', t);
    execute format('grant select on erp.%I to authenticated', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 3) Lo que cambia la persona
-- ---------------------------------------------------------------------
-- p: { company_id, account_no, line, section }. Las dos vacías: vuelve a su sitio
create or replace function erp.save_usali_account(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v_company uuid := (p->>'company_id')::uuid; g erp.gl_accounts; v_line text := nullif(btrim(p->>'line'), ''); v_section text := nullif(btrim(p->>'section'), '');
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  select * into g from erp.gl_accounts x where x.company_id = v_company and x.account_no = btrim(p->>'account_no');
  if g.id is null or g.account_type <> 'posting' or g.account_no !~ '^[67]' then raise exception 'Choose an income or expense account of this company (groups 6 and 7)'; end if;
  if v_line is not null and (v_line = 'unassigned' or not exists (select 1 from erp.usali_lines() l where l.code = v_line)) then raise exception 'Unknown line of the USALI statement: %', v_line; end if;
  if v_section is not null and v_section not in ('labor', 'cogs', 'other') then raise exception 'Unknown kind of cost: %', v_section; end if;
  if v_section is not null and g.account_no like '7%' then raise exception 'An income account has no kind of cost: choose only its line'; end if;
  if v_line is null and v_section is null then
    delete from erp.account_usali_overrides o where o.company_id = v_company and o.gl_account_id = g.id;
  else
    insert into erp.account_usali_overrides (company_id, gl_account_id, usali_line, section) values (v_company, g.id, v_line, v_section)
    on conflict (company_id, gl_account_id) do update set usali_line = excluded.usali_line, section = excluded.section, updated_at = now();
  end if;
  return jsonb_build_object('account_no', g.account_no, 'line', v_line, 'section', v_section, 'manual', v_line is not null or v_section is not null);
end $$;

-- p: { company_id, concept, parts: [{ account_no, weight }] }. Sin partes: se queda sin repartir
create or replace function erp.save_usali_budget(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v_company uuid := (p->>'company_id')::uuid; v_concept text := btrim(p->>'concept'); x jsonb; v_acc uuid; v_n int := 0; v_w numeric;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if not exists (select 1 from erp.budget_model_lines l where l.company_id = v_company and l.section in ('income', 'variable', 'fixed', 'tax') and coalesce(l.label, l.concept) = v_concept) then
    raise exception 'That line is not in the budget of this company'; end if;
  delete from erp.usali_budget_accounts a where a.company_id = v_company and a.concept = v_concept;
  for x in select * from jsonb_array_elements(coalesce(p->'parts', '[]')) loop
    select g.id into v_acc from erp.gl_accounts g where g.company_id = v_company and g.account_no = btrim(x->>'account_no') and g.account_type = 'posting' and g.account_no ~ '^[67]';
    if v_acc is null then raise exception 'Choose an income or expense account of this company (groups 6 and 7)'; end if;
    v_w := coalesce(nullif(btrim(x->>'weight'), '')::numeric, 1);
    if v_w <= 0 then raise exception 'The share of each account must be greater than zero'; end if;
    insert into erp.usali_budget_accounts (company_id, concept, gl_account_id, weight) values (v_company, v_concept, v_acc, v_w)
    on conflict (company_id, concept, gl_account_id) do update set weight = erp.usali_budget_accounts.weight + excluded.weight;
    v_n := v_n + 1;
  end loop;
  return jsonb_build_object('concept', v_concept, 'accounts', v_n);
end $$;

-- ---------------------------------------------------------------------
-- 4) Las celdas del informe (interna): cada cuenta, en su línea y su tipo, por columna. En signo de resultado: ingreso +, gasto −
--   m y ytd: lo real · mb y yb: el presupuesto · mp y yp: el año anterior, hasta el mismo mes
-- ---------------------------------------------------------------------
create or replace function erp.usali_cells(p_company uuid, p_month date, p_compare boolean)
returns table (col text, line text, section text, account_no text, name text, name_en text, concept text, amount numeric)
language sql stable security definer set search_path = erp, public set jit = off as $$
  with acc as (
    select g.id, g.account_no, g.name, g.name_en, d.kind, z.line, coalesce(case when g.account_no like '6%' then o.section end, erp.usali_section(g.account_no, z.line)) as section
    from erp.gl_accounts g left join erp.account_departments ad on ad.company_id = p_company and ad.gl_account_id = g.id left join erp.departments d on d.id = ad.department_id
    left join erp.account_usali_overrides o on o.company_id = p_company and o.gl_account_id = g.id
    cross join lateral (select coalesce(o.usali_line, erp.usali_line_of(g.account_no, d.kind, coalesce(d.usali_line, d.role))) as line) z
    where g.company_id = p_company and g.account_type = 'posting' and g.account_no ~ '^[67]'),
  mv as (
    select l.gl_account_id as id, (e.posting_date >= make_date(extract(year from p_month)::int, 1, 1)) as now, date_trunc('month', e.posting_date)::date in (p_month, (p_month - interval '1 year')::date) as mo, sum(l.credit - l.debit) as v
    from erp.journal_entries e join erp.journal_lines l on l.entry_id = e.id
    where e.company_id = p_company and e.status = 'posted' and e.entry_type = 'normal'
      and (e.posting_date between make_date(extract(year from p_month)::int, 1, 1) and (p_month + interval '1 month')::date - 1
           or p_compare and e.posting_date between make_date(extract(year from p_month)::int - 1, 1, 1) and (p_month - interval '11 months')::date - 1)
    group by 1, 2, 3),
  bud as (
    select l.id, l.month, coalesce(l.label, l.concept) as key, l.label_en, l.concept as eng, b.engine, case when l.section = 'income' then l.amount else -l.amount end as v
    from erp.budget_models b join erp.budget_model_lines l on l.model_id = b.id
    where p_compare and b.company_id = p_company and b.year = extract(year from p_month)::int and l.month <= extract(month from p_month)::int and l.section in ('income', 'variable', 'fixed', 'tax')),
  -- el reparto entre subcuentas, con redondeo acumulado: las partes suman siempre el total
  w as (
    select a.concept, a.gl_account_id, sum(a.weight) over (partition by a.concept) as total, sum(a.weight) over (partition by a.concept order by g.account_no) as cum, a.weight
    from erp.usali_budget_accounts a join erp.gl_accounts g on g.id = a.gl_account_id where a.company_id = p_company),
  bl as (
    select b.month, x.line, x.section, x.account_no, x.name, x.name_en, b.key, round(b.v * w.cum / w.total, 2) - round(b.v * (w.cum - w.weight) / w.total, 2) as v
    from bud b join w on w.concept = b.key join acc x on x.id = w.gl_account_id
    union all
    -- sin reparto guardado: lo que el motor del hotel ya dice de quién es; lo demás, sin clasificar
    select b.month, z.line, z.section, null, b.key, b.label_en, b.key, b.v
    from bud b cross join lateral (select
        case when b.eng = 'corporate_tax' then 'income_tax' when b.eng = 'depreciation' then 'depreciation' when b.engine <> 'hotel' then 'unassigned'
             when b.eng in ('rooms', 'commission', 'amenities') then 'rooms' when b.eng in ('food_beverage', 'food_cost') then 'food_beverage' else 'unassigned' end as line,
        case when b.v > 0 then 'revenue' when b.eng = 'food_cost' then 'cogs' when b.eng = 'payroll' then 'labor' else 'other' end as section) z
    where not exists (select 1 from w where w.concept = b.key))
  select c.col, x.line, x.section, x.account_no, x.name, x.name_en, null::text, sum(mv.v)
  from mv join acc x on x.id = mv.id cross join lateral (values (case when mv.now then 'm' else 'mp' end, mv.mo), (case when mv.now then 'ytd' else 'yp' end, true)) c(col, ok) where c.ok group by 1, 2, 3, 4, 5, 6
  union all
  select c.col, b.line, b.section, b.account_no, b.name, b.name_en, b.key, sum(b.v)
  from bl b cross join lateral (values ('mb', b.month = extract(month from p_month)::int), ('yb', true)) c(col, ok) where c.ok group by 1, 2, 3, 4, 5, 6, 7;
$$;

-- Las noches disponibles y ocupadas de unos meses, como en la ficha del hotel (interna)
create or replace function erp.usali_nights(p_company uuid, p_year int, p_from int, p_to int)
returns table (available numeric, occupied numeric, planned numeric) language sql stable security definer set search_path = erp, public set jit = off as $$
  select case when bool_and(q.av is not null) then sum(q.av) end, sum(q.oc), sum(erp.plan_nights(p_company, p_year, q.m))
  from (select g.m, coalesce(f.available_nights, f.rooms * (r.b - r.a + 1)) as av,
               coalesce(f.occupied_nights, (select coalesce(sum(s.rooms * erp.stay_nights_in(s.check_in, s.check_out, r.a, r.b)), 0) from erp.stays s
                                            where s.company_id = p_company and s.status not in ('no_show', 'cancelled') and s.check_in <= r.b and s.check_out > r.a)) as oc
        from generate_series(p_from, p_to) g(m) cross join lateral (select make_date(p_year, g.m, 1) as a, (make_date(p_year, g.m, 1) + interval '1 month')::date - 1 as b) r
        left join erp.business_facts f on f.company_id = p_company and f.year = p_year and f.month = g.m) q;
$$;

-- El mes que se abre si no se elige: en los casos, el del problema; si no, el último con apuntes (interna)
create or replace function erp.usali_month(p_company uuid, p_month date)
returns date language sql stable security definer set search_path = erp, public as $$
  select date_trunc('month', coalesce(p_month, case when exists (select 1 from erp.companies c where c.id = p_company and c.case_key = 'cardon_azul') then erp.flash_default_date(p_company) end,
    (select max(e.posting_date) from erp.journal_entries e where e.company_id = p_company and e.status = 'posted' and e.entry_type = 'normal'), current_date))::date;
$$;

-- ---------------------------------------------------------------------
-- 5) El resumen
--   Las filas van en orden. Las de gasto, en negativo: cada total es la suma de lo que tiene encima.
--   Los % van sobre los ingresos totales de su columna. La reserva de reposición sale de su regla (0145) y no tiene asiento
-- ---------------------------------------------------------------------
create or replace function erp.usali_statement(p_company uuid, p_month date default null, p_compare boolean default true)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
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
end $$;

-- ---------------------------------------------------------------------
-- 6) El anexo de una línea: ingresos, coste de ventas, personal y otros gastos, cuenta a cuenta
--   Los % van sobre los ingresos del departamento; si no vende, sobre los ingresos totales
-- ---------------------------------------------------------------------
create or replace function erp.usali_schedule(p_company uuid, p_month date default null, p_line text default 'rooms', p_compare boolean default true)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare m date; v_cells jsonb; v_cols text[]; v_base jsonb; v_own boolean; v_sections jsonb; v_result jsonb; v_fam int;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_line is null or not exists (select 1 from erp.usali_lines() l where l.code = p_line) then raise exception 'Unknown line of the USALI statement: %', p_line; end if;
  m := erp.usali_month(p_company, p_month);
  select coalesce(jsonb_agg(to_jsonb(c)), '[]') into v_cells from erp.usali_cells(p_company, m, p_compare) c;
  select array_agg(q.c order by q.o) into v_cols from unnest(array['m', 'mb', 'ytd', 'yb', 'mp', 'yp']) with ordinality q(c, o)
  where q.c in ('m', 'ytd') or q.c in ('mb', 'yb') and exists (select 1 from jsonb_array_elements(v_cells) x where x->>'col' = 'yb') or q.c in ('mp', 'yp') and exists (select 1 from jsonb_array_elements(v_cells) x where x->>'col' = 'yp');
  v_own := exists (select 1 from jsonb_array_elements(v_cells) x where x->>'line' = p_line and x->>'section' = 'revenue') and exists (select 1 from erp.usali_lines() l where l.code = p_line and l.block = 'operating');
  select jsonb_object_agg(k.col, coalesce((select sum((x->>'amount')::numeric) from jsonb_array_elements(v_cells) x join erp.usali_lines() l on l.code = x->>'line'
      where x->>'col' = k.col and x->>'section' = 'revenue' and l.block = 'operating' and (not v_own or x->>'line' = p_line)), 0)) into v_base from unnest(v_cols) k(col);
  with c as (select x.col, x.section, x.account_no, x.name, x.name_en, x.concept, x.amount * case when x.section = 'revenue' then 1 else -1 end as v
             from jsonb_to_recordset(v_cells) as x(col text, line text, section text, account_no text, name text, name_en text, concept text, amount numeric) where x.line = p_line),
  ln as (select c.section, coalesce(c.account_no, c.name) as k, c.account_no, max(c.name) as name, max(c.name_en) as name_en from c group by 1, 2, 3),
  lv as (select ln.section, ln.account_no, ln.k, ln.name, ln.name_en, jsonb_object_agg(q.col, q.v) as vals, jsonb_object_agg(q.col, round(100 * q.v / nullif((v_base->>q.col)::numeric, 0), 2)) as pct
         from ln cross join lateral (select k.col, coalesce((select sum(c.v) from c where c.col = k.col and c.section = ln.section and coalesce(c.account_no, c.name) = ln.k), 0) as v from unnest(v_cols) k(col)) q group by 1, 2, 3, 4, 5),
  sv as (select s.code, s.o, jsonb_object_agg(q.col, q.v) as vals, jsonb_object_agg(q.col, round(100 * q.v / nullif((v_base->>q.col)::numeric, 0), 2)) as pct
         from (values ('revenue', 1), ('cogs', 2), ('labor', 3), ('other', 4)) s(code, o) cross join lateral (select k.col, coalesce((select sum(c.v) from c where c.col = k.col and c.section = s.code), 0) as v from unnest(v_cols) k(col)) q
         where exists (select 1 from ln where ln.section = s.code) group by 1, 2)
  select coalesce(jsonb_agg(jsonb_build_object('code', sv.code, 'values', sv.vals, 'pct', sv.pct, 'lines', (select jsonb_agg(jsonb_build_object('account_no', lv.account_no, 'name', lv.name, 'name_en', lv.name_en, 'values', lv.vals, 'pct', lv.pct) order by lv.k) from lv where lv.section = sv.code)) order by sv.o), '[]') into v_sections from sv;
  select jsonb_build_object('values', jsonb_object_agg(q.col, q.v), 'pct', jsonb_object_agg(q.col, round(100 * q.v / nullif((v_base->>q.col)::numeric, 0), 2))) into v_result
  from (select k.col, coalesce((select sum((x->>'amount')::numeric) from jsonb_array_elements(v_cells) x where x->>'col' = k.col and x->>'line' = p_line), 0) as v from unnest(v_cols) k(col)) q;
  -- comida y bebida por separado: solo si hay más de una familia de mercancía en el departamento
  select count(distinct g.id) into v_fam from erp.goods_families g join erp.gl_accounts a on a.id = g.purchase_account_id where g.company_id = p_company and exists (select 1 from jsonb_array_elements(v_cells) x where x->>'line' = p_line and x->>'account_no' = a.account_no);
  return jsonb_build_object('month', m, 'line', p_line, 'columns', to_jsonb(v_cols), 'base', case when v_own then 'department' else 'total' end, 'sections', v_sections, 'result', v_result, 'families', v_fam,
    'recipes', exists (select 1 from erp.recipes r where r.company_id = p_company));
end $$;

-- ---------------------------------------------------------------------
-- 7) Los departamentos: su línea, al crearlos y a mano
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION erp.save_department(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_code text := upper(btrim(p->>'code'));
  v_kind text := coalesce(nullif(btrim(p->>'kind'), ''), 'operating');
  v_role text := nullif(btrim(p->>'role'), '');
  v_line text := nullif(btrim(p->>'usali_line'), '');   -- v1.11.0 · su línea en el informe USALI. Si no se dice, se queda la que tenía
  v_id uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_code is null or v_code !~ '^[0-9A-Z]{1,8}$' then raise exception 'Department code: up to 8 letters or digits'; end if;
  if nullif(btrim(p->>'name'), '') is null then raise exception 'Name the department'; end if;
  if v_kind not in ('operating', 'undistributed', 'below_gop') then raise exception 'Invalid department kind: %', v_kind; end if;
  if v_role is not null and (v_role not in ('rooms', 'food_beverage') or v_kind <> 'operating') then
    raise exception 'Only an operating department can be rooms or food and beverage';
  end if;
  if v_line is not null and not exists (select 1 from erp.usali_lines() l where l.code = v_line and l.block in ('operating', 'undistributed', 'fees', 'fixed') and l.code <> 'unassigned') then raise exception 'Unknown line of the USALI statement: %', v_line; end if;
  if v_role is not null and exists (select 1 from erp.departments where company_id = v_company and role = v_role and code <> v_code) then
    raise exception 'Another department already has that role';
  end if;
  insert into erp.departments (company_id, code, name, name_en, kind, role, sort, usali_line)
  values (v_company, v_code, btrim(p->>'name'), nullif(btrim(p->>'name_en'), ''), v_kind, v_role, coalesce(nullif(btrim(p->>'sort'), '')::int, 0), v_line)
  on conflict (company_id, code) do update set name = excluded.name, name_en = excluded.name_en, kind = excluded.kind,
    role = excluded.role, sort = excluded.sort, usali_line = case when p ? 'usali_line' then excluded.usali_line else erp.departments.usali_line end
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'code', v_code);
end $function$
;

CREATE OR REPLACE FUNCTION erp.setup_hotel_departments(p_company uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare x record;
begin
  if p_company is null or not erp.can_write(p_company) then raise exception 'No permission to write in this company'; end if;
  for x in select * from (values ('HAB', 'Habitaciones', 'Rooms', 'operating', 'rooms', 10, 'rooms'),
                                 ('AYB', 'Alimentos y bebidas', 'Food and beverage', 'operating', 'food_beverage', 20, 'food_beverage'),
                                 ('ADM', 'Administración', 'Administration', 'undistributed', null, 30, 'admin_general'),
                                 ('COM', 'Comercial', 'Sales and marketing', 'undistributed', null, 40, 'sales_marketing'),
                                 ('MAN', 'Mantenimiento', 'Maintenance', 'undistributed', null, 50, 'property_maintenance'),
                                 ('ENE', 'Energía', 'Energy', 'undistributed', null, 60, 'utilities'),
                                 ('BAJ', 'Por debajo del GOP', 'Below GOP', 'below_gop', null, 90, null)) t(code, name, name_en, kind, role, sort, line) loop
    perform erp.save_department(jsonb_build_object('company_id', p_company, 'code', x.code, 'name', x.name, 'name_en', x.name_en,
      'kind', x.kind, 'role', x.role, 'sort', x.sort, 'usali_line', x.line))
    where not exists (select 1 from erp.departments d where d.company_id = p_company and d.code = x.code);
  end loop;
  return jsonb_build_object('departments', (select count(*) from erp.departments where company_id = p_company));
end $function$
;

-- ---------------------------------------------------------------------
-- 8) El caso: a qué subcuentas va cada línea del presupuesto (interna). El personal, en las proporciones del caso
-- ---------------------------------------------------------------------
create or replace function erp.usali_case_cardon(p_company uuid)
returns void language sql security definer set search_path = erp, public as $$
  insert into erp.usali_budget_accounts (company_id, concept, gl_account_id, weight)
  select p_company, x.concept, g.id, x.w
  from (select z.concept, z.acc, z.w from (values ('rooms', '70500001', 1::numeric), ('food_beverage', '70500002', 1), ('food_cost', '60000001', 1), ('commission', '62300001', 1), ('amenities', '60200001', 1), ('Energía', '62800001', 1),
                 ('Lavandería', '62900001', 1), ('Publicidad', '62700002', 1), ('Materiales de mantenimiento', '62200001', 1), ('Asesoría y oficina', '62900003', 1), ('Menaje y lencería', '62900002', 1),
                 ('Invitaciones a clientes', '62700001', 1), ('Seguros', '62500001', 1), ('Tributos locales', '63100001', 1), ('Intereses del préstamo', '66230001', 1), ('Amortización', '68100001', 1)) z(concept, acc, w)
        union all
        select q.concept, q.acc || lpad(d.n::text, 5, '0'), q.w from erp.hotel_case_data() k cross join lateral jsonb_array_elements_text(k->'personal') with ordinality d(v, n)
        cross join lateral (values ('Personal', '640', d.v::numeric * 0.76), ('Personal', '642', d.v::numeric * 0.24), ('Comidas de personal', '649', (k->'staff'->>(d.n::int - 1))::numeric)) q(concept, acc, w)) x
  join erp.gl_accounts g on g.company_id = p_company and g.account_no = x.acc
  where not exists (select 1 from erp.usali_budget_accounts a where a.company_id = p_company)
  on conflict do nothing;
$$;

CREATE OR REPLACE FUNCTION erp.flash_case_fill(p_company uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_case text; x record; v_id uuid;
begin
  select case_key into v_case from erp.companies where id = p_company;
  if v_case is null or exists (select 1 from erp.case_loads l where l.company_id = p_company and l.next_month <= l.last_month) then return false; end if;
  if v_case = 'salsas_laurisilva' then perform erp.flash_case_salsas(p_company); perform erp.capacity_case_salsas(p_company);   -- v1.0.0
    return exists (select 1 from erp.operating_plan_lines where company_id = p_company and year = 2027 and month = 3); end if;
  if v_case = 'cardon_azul' then perform erp.recipe_case_cardon(p_company); perform erp.hotel_case_bookings(p_company);   -- v1.6.0 y v1.7.0
    insert into erp.ffe_reserve_rules (company_id, pct, start_month) values (p_company, 4, date '2026-01-01') on conflict (company_id) do nothing;   -- v1.9.0
    perform erp.usali_case_cardon(p_company); end if;   -- v1.11.0
  if v_case = 'mareta_alta' then perform erp.capacity_case_mareta(p_company); end if;   -- v1.0.0
  if exists (select 1 from erp.budget_models where company_id = p_company and year = 2026) then return true; end if;
  select * into x from erp.flash_case_plan(v_case);
  if x.engine is null then return false; end if;
  insert into erp.budget_models (company_id, year, engine, assumptions, purpose, daily) values (p_company, 2026, x.engine, x.assumptions, 'daily', x.daily) returning id into v_id;
  perform erp.budget_model_fill(v_id);
  delete from erp.budget_cash_lines where model_id = v_id;   -- es la base del plan diario: no tiene tesorería ni balance
  return true;
end $function$
;

-- ---------------------------------------------------------------------
-- 9) Permisos y hoteles ya creados
-- ---------------------------------------------------------------------
revoke all on function erp.usali_cells(uuid, date, boolean), erp.usali_nights(uuid, int, int, int), erp.usali_month(uuid, date), erp.usali_case_cardon(uuid) from public, anon, authenticated;
revoke all on function erp.usali_lines(), erp.usali_line_of(text, text, text), erp.usali_section(text, text), erp.save_usali_account(jsonb), erp.save_usali_budget(jsonb), erp.usali_statement(uuid, date, boolean), erp.usali_schedule(uuid, date, text, boolean) from public, anon;
grant execute on function erp.usali_lines(), erp.usali_line_of(text, text, text), erp.usali_section(text, text), erp.save_usali_account(jsonb), erp.save_usali_budget(jsonb), erp.usali_statement(uuid, date, boolean), erp.usali_schedule(uuid, date, text, boolean) to authenticated;

update erp.departments d set usali_line = x.line
from (values ('HAB', 'rooms'), ('AYB', 'food_beverage'), ('ADM', 'admin_general'), ('COM', 'sales_marketing'), ('MAN', 'property_maintenance'), ('ENE', 'utilities')) x(code, line)
where d.code = x.code and d.usali_line is null and exists (select 1 from erp.departments r where r.company_id = d.company_id and r.role = 'rooms');
select erp.usali_case_cardon(c.id) from erp.companies c where c.case_key = 'cardon_azul' and not exists (select 1 from erp.case_loads l where l.company_id = c.id and l.next_month <= l.last_month);
