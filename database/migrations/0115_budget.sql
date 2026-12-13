-- =====================================================================
-- 0115 · v0.76.0 · COSTES V: presupuesto anual y presupuesto frente a real (ADR 0087)
-- ---------------------------------------------------------------------
-- Diseño v0.76.0 (13-12-2026), capa 5 del plan de costes, sobre las capas 1 a 4 (0111 a 0114; ADR 0083 a 0086).
-- Visión de Diosvely: zoom en cada partida y pronóstico del cierre. El presupuesto es la base del pronóstico («el
-- presupuesto corregido cada día con lo real»): por eso se guarda POR MES, producto y cuenta, y no como un total anual.
--   · PRESUPUESTO ANUAL por empresa y año (erp.budgets, borrador o aprobado): ventas por mes × producto (cajas y precio
--     previsto, erp.budget_sales) y fijos por mes × cuenta (erp.budget_fixed, en la fábrica o en administración y
--     venta). Se aprueba una vez al año, como la ficha; aprobado, no se edita sin volverlo a borrador.
--   · PyG PRESUPUESTADA de cada mes (erp.budget_pyg): ventas = cajas × precio; coste variable = cajas × coste variable
--     estándar (el de la v0.75.0); margen de contribución; fijos; resultado.
--   · PRESUPUESTO FRENTE A REAL (erp.budget_vs_actual), en el formato de la cuenta de gestión de la v0.75.0. La
--     diferencia de resultado se reparte (favorable +, desfavorable −):
--       precio   = Σ (precio real − precio presupuestado) × cajas reales;
--       volumen  = (cajas reales − cajas presupuestadas) × margen medio presupuestado por caja;
--       mezcla   = Σ (cajas reales del producto − cajas reales × peso presupuestado) × margen presupuestado por caja;
--       costes   = − las desviaciones de los costes variables (las de la v0.74.0) − los variables de venta reales;
--       fijos    = fijos presupuestados − fijos reales.
--     La suma es la diferencia de resultado con diferencia 0: volumen y mezcla se redondean a céntimos y el último
--     producto de la mezcla absorbe el céntimo si hace falta (se devuelve en mix_rounding y la pantalla lo dice).
--   · ACUMULADO del año hasta el mes elegido: la suma de los meses CERRADOS (los abiertos no entran).
--   · AF-79: el alquiler de fábrica (621) pasa a fijo por defecto, y erp.save_expense_behaviour avisa cuando se cambia
--     una cuenta de fábrica (la ficha de costo no cambia sola).
-- Pruebas: fase 99 (nueva); las fases 95 a 98 siguen con las mismas cifras. Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Las tablas del presupuesto
-- ---------------------------------------------------------------------
create table if not exists erp.budgets (
  id          uuid primary key default gen_random_uuid(),
  company_id  uuid not null references erp.companies (id) on delete cascade,
  year        int  not null check (year between 2000 and 2100),
  status      text not null default 'draft' check (status in ('draft', 'approved')),
  approved_at timestamptz,
  created_at  timestamptz not null default now(),
  unique (company_id, year)
);
comment on table erp.budgets is 'Annual budget of a company (draft or approved): sales per month and product, fixed costs per month and account';

create table if not exists erp.budget_sales (
  budget_id   uuid not null references erp.budgets (id) on delete cascade,
  company_id  uuid not null references erp.companies (id) on delete cascade,
  month       int  not null check (month between 1 and 12),
  product_id  uuid not null references erp.cost_products (id) on delete cascade,
  boxes       numeric(14,3) not null default 0 check (boxes >= 0),
  price       numeric(14,4) not null default 0 check (price >= 0),
  primary key (budget_id, month, product_id)
);
comment on table erp.budget_sales is 'Budgeted sales: boxes and expected price per month and product';

create table if not exists erp.budget_fixed (
  budget_id   uuid not null references erp.budgets (id) on delete cascade,
  company_id  uuid not null references erp.companies (id) on delete cascade,
  month       int  not null check (month between 1 and 12),
  scope       text not null check (scope in ('factory', 'admin')),   -- fábrica · administración y venta
  account     text not null check (account ~ '^6[0-9]{0,7}$'),       -- la cuenta (o prefijo) del parte: «64», «681», «623»…
  amount      numeric(14,2) not null default 0,
  primary key (budget_id, month, scope, account)
);
comment on table erp.budget_fixed is 'Budgeted fixed costs per month, scope (factory / administration and sales) and account';

do $$ declare t text; begin
  foreach t in array array['budgets', 'budget_sales', 'budget_fixed'] loop
    execute format('alter table erp.%I enable row level security', t);
    execute format('drop policy if exists read on erp.%I', t);
    execute format('create policy read on erp.%I for select to authenticated using (erp.can_read(company_id))', t);
    execute format('revoke all on erp.%I from anon, public', t);
    execute format('revoke insert, update, delete, truncate on erp.%I from authenticated', t);
    execute format('grant select on erp.%I to authenticated', t);
  end loop;
end $$;
create index if not exists budget_sales_company on erp.budget_sales (company_id);
create index if not exists budget_fixed_company on erp.budget_fixed (company_id);
create index if not exists budget_sales_product on erp.budget_sales (product_id);

-- Un presupuesto aprobado no se edita: hay que volverlo a borrador. Solo el borrado de la empresa (o del propio
-- presupuesto, en cascada) puede quitar sus líneas.
create or replace function erp.budget_lines_guard()
returns trigger language plpgsql security definer set search_path = erp, public as $$
declare v_status text;
begin
  if coalesce(current_setting('erp.deleting_company', true), 'off') = 'on' then return coalesce(new, old); end if;
  select status into v_status from erp.budgets where id = coalesce(new.budget_id, old.budget_id);
  if v_status = 'approved' then raise exception 'This budget is approved: return it to draft to change it'; end if;
  return coalesce(new, old);
end $$;
revoke all on function erp.budget_lines_guard() from public, anon, authenticated;
drop trigger if exists budget_lines_guard on erp.budget_sales;
create trigger budget_lines_guard before insert or update or delete on erp.budget_sales
  for each row execute function erp.budget_lines_guard();
drop trigger if exists budget_lines_guard on erp.budget_fixed;
create trigger budget_lines_guard before insert or update or delete on erp.budget_fixed
  for each row execute function erp.budget_lines_guard();

-- ---------------------------------------------------------------------
-- 2) Crear, guardar y aprobar el presupuesto
-- ---------------------------------------------------------------------
-- Crear el presupuesto de un año, en borrador: {company_id, year}. Empieza con los productos de la ficha (0 cajas, a
-- su precio de venta) y los fijos del último mes de costes cuenta a cuenta, en los 12 meses. Devuelve su id.
create or replace function erp.create_budget(p jsonb)
returns uuid
language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid := (p->>'company_id')::uuid; v_year int := (p->>'year')::int; v_id uuid; v_last uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_year is null then raise exception 'Choose the year'; end if;
  if exists (select 1 from erp.budgets where company_id = v_company and year = v_year) then
    raise exception 'The % budget already exists', v_year;
  end if;
  insert into erp.budgets (company_id, year) values (v_company, v_year) returning id into v_id;
  insert into erp.budget_sales (budget_id, company_id, month, product_id, boxes, price)
  select v_id, v_company, g.m, p.id, 0, coalesce(p.sale_price, 0)
  from erp.cost_products p, generate_series(1, 12) g(m)
  where p.company_id = v_company;
  select m.id into v_last from erp.cost_months m where m.company_id = v_company order by m.year desc, m.month desc limit 1;
  insert into erp.budget_fixed (budget_id, company_id, month, scope, account, amount)
  select v_id, v_company, g.m, x.scope, x.account, x.amount
  from (select erp.expense_scope(c.kind) as scope, btrim(i.account) as account, sum(i.amount) as amount
        from erp.cost_inputs i join erp.cost_centers c on c.id = i.center_id
        where i.month_id = v_last and i.concept <> 'material' and coalesce(i.behavior, 'fixed') = 'fixed'
          and c.kind in ('production', 'finished', 'outside')
        group by 1, 2) x, generate_series(1, 12) g(m);
  return v_id;
end $$;
revoke all on function erp.create_budget(jsonb) from public, anon;
grant execute on function erp.create_budget(jsonb) to authenticated;

-- Guardar las líneas (solo en borrador): {budget_id, sales: [{month, product, boxes, price}],
-- fixed: [{month, scope, account, amount}]}. Lo que se manda de cada parte sustituye a lo que había.
create or replace function erp.save_budget(p jsonb)
returns uuid
language plpgsql security definer set search_path = erp, public as $$
declare b erp.budgets; c jsonb; v_prod uuid; v_month int;
begin
  select * into b from erp.budgets where id = (p->>'budget_id')::uuid;
  if not found or not erp.can_write(b.company_id) then raise exception 'No permission to write in this company'; end if;
  if b.status = 'approved' then raise exception 'This budget is approved: return it to draft to change it'; end if;
  if p ? 'sales' then
    delete from erp.budget_sales where budget_id = b.id;
    for c in select * from jsonb_array_elements(p->'sales') loop
      v_month := (c->>'month')::int;
      if v_month is null or v_month not between 1 and 12 then raise exception 'A budget month goes from 1 to 12 (not %)', c->>'month'; end if;
      select id into v_prod from erp.cost_products where company_id = b.company_id and code = upper(c->>'product');
      if v_prod is null then raise exception 'Unknown product: %', c->>'product'; end if;
      if coalesce((c->>'boxes')::numeric, 0) < 0 or coalesce((c->>'price')::numeric, 0) < 0 then
        raise exception 'Boxes and prices cannot be negative (%, month %)', c->>'product', v_month;
      end if;
      insert into erp.budget_sales (budget_id, company_id, month, product_id, boxes, price)
      values (b.id, b.company_id, v_month, v_prod, coalesce((c->>'boxes')::numeric, 0), coalesce((c->>'price')::numeric, 0))
      on conflict (budget_id, month, product_id) do update set boxes = excluded.boxes, price = excluded.price;
    end loop;
  end if;
  if p ? 'fixed' then
    delete from erp.budget_fixed where budget_id = b.id;
    for c in select * from jsonb_array_elements(p->'fixed') loop
      v_month := (c->>'month')::int;
      if v_month is null or v_month not between 1 and 12 then raise exception 'A budget month goes from 1 to 12 (not %)', c->>'month'; end if;
      if c->>'scope' not in ('factory', 'admin') then raise exception 'Choose factory or administration (not %)', c->>'scope'; end if;
      if btrim(c->>'account') !~ '^6[0-9]{0,7}$' then raise exception 'An expense account starts with 6 (not %)', c->>'account'; end if;
      insert into erp.budget_fixed (budget_id, company_id, month, scope, account, amount)
      values (b.id, b.company_id, v_month, c->>'scope', btrim(c->>'account'), round(coalesce((c->>'amount')::numeric, 0), 2))
      on conflict (budget_id, month, scope, account) do update set amount = excluded.amount;
    end loop;
  end if;
  return b.id;
end $$;
revoke all on function erp.save_budget(jsonb) from public, anon;
grant execute on function erp.save_budget(jsonb) to authenticated;

-- Aprobar el presupuesto o volverlo a borrador: {budget_id, status: approved | draft}
create or replace function erp.set_budget_status(p jsonb)
returns jsonb
language plpgsql security definer set search_path = erp, public as $$
declare b erp.budgets; v_status text := p->>'status';
begin
  select * into b from erp.budgets where id = (p->>'budget_id')::uuid;
  if not found or not erp.can_write(b.company_id) then raise exception 'No permission to write in this company'; end if;
  if v_status not in ('draft', 'approved') then raise exception 'A budget is draft or approved (not %)', v_status; end if;
  if v_status = 'approved' and not exists (select 1 from erp.budget_sales s where s.budget_id = b.id and s.boxes > 0) then
    raise exception 'The budget has no sales: fill in the boxes before approving it';
  end if;
  update erp.budgets set status = v_status, approved_at = case when v_status = 'approved' then now() end where id = b.id;
  return jsonb_build_object('budget_id', b.id, 'status', v_status);
end $$;
revoke all on function erp.set_budget_status(jsonb) from public, anon;
grant execute on function erp.set_budget_status(jsonb) to authenticated;

-- ---------------------------------------------------------------------
-- 3) La PyG presupuestada
-- ---------------------------------------------------------------------
-- Las líneas de venta del presupuesto con su coste variable estándar (interna): por mes y producto
create or replace function erp.budget_sales_lines(p_budget uuid)
returns table (month int, product_id uuid, code text, sort int, boxes numeric, price numeric, variable_cost numeric,
               sales numeric, variable numeric, margin numeric)
language sql stable security definer set search_path = erp, public as $$
  select s.month, p.id, p.code, p.sort, s.boxes, s.price, vc.vc,
         round(s.boxes * s.price, 2), round(s.boxes * vc.vc, 2), round(s.boxes * s.price, 2) - round(s.boxes * vc.vc, 2)
  from erp.budget_sales s join erp.budgets b on b.id = s.budget_id join erp.cost_products p on p.id = s.product_id
  cross join lateral (select coalesce((select round(sum(l.amount), 4) from erp.cost_variable_lines(b.company_id, b.year) l
                                       where l.product_id = p.id), 0) as vc) vc
  where s.budget_id = p_budget;
$$;
revoke all on function erp.budget_sales_lines(uuid) from public, anon, authenticated;

-- La PyG presupuestada de un mes (p_month 1 a 12) o del año entero (p_month nulo)
create or replace function erp.budget_pyg(p_budget uuid, p_month int default null)
returns jsonb
language plpgsql stable security definer set search_path = erp, public as $$
declare b erp.budgets; v_products jsonb; v_fixed jsonb; v_sales numeric; v_var numeric; v_margin numeric; v_boxes numeric; v_fx numeric;
begin
  select * into b from erp.budgets where id = p_budget;
  if not found or not erp.can_read(b.company_id) then raise exception 'Budget not found (or no permission)'; end if;
  if p_month is not null and p_month not between 1 and 12 then raise exception 'A budget month goes from 1 to 12 (not %)', p_month; end if;
  select jsonb_agg(jsonb_build_object('product', z.code, 'name', z.name, 'name_en', z.name_en, 'boxes', z.boxes,
           'price', case when p_month is not null then z.price end, 'variable_cost', z.vc,
           'margin_box', case when p_month is not null then z.price - z.vc end,
           'sales', z.sales, 'variable', z.variable, 'margin', z.margin) order by z.sort, z.code),
         coalesce(sum(z.sales), 0), coalesce(sum(z.variable), 0), coalesce(sum(z.margin), 0), coalesce(sum(z.boxes), 0)
  into v_products, v_sales, v_var, v_margin, v_boxes
  from (select l.code, p.name, p.name_en, l.sort, sum(l.boxes) as boxes, max(l.price) as price, max(l.variable_cost) as vc,
               sum(l.sales) as sales, sum(l.variable) as variable, sum(l.margin) as margin
        from erp.budget_sales_lines(p_budget) l join erp.cost_products p on p.id = l.product_id
        where p_month is null or l.month = p_month
        group by l.code, p.name, p.name_en, l.sort) z;
  select jsonb_agg(jsonb_build_object('scope', z.scope, 'account', z.account, 'amount', z.amount) order by z.scope desc, z.account),
         coalesce(sum(z.amount), 0)
  into v_fixed, v_fx
  from (select f.scope, f.account, sum(f.amount) as amount from erp.budget_fixed f
        where f.budget_id = p_budget and (p_month is null or f.month = p_month) group by f.scope, f.account) z;
  return jsonb_build_object('budget_id', b.id, 'year', b.year, 'month', p_month, 'status', b.status,
    'products', coalesce(v_products, '[]'), 'fixed_lines', coalesce(v_fixed, '[]'),
    'boxes', v_boxes, 'sales', v_sales, 'variable', v_var, 'margin', v_margin,
    'fixed', v_fx, 'result', v_margin - v_fx);
end $$;
revoke all on function erp.budget_pyg(uuid, int) from public, anon;
grant execute on function erp.budget_pyg(uuid, int) to authenticated;

-- El nombre de una cuenta del parte (interna): el de la regla fijo / variable o el de la primera subcuenta de la empresa
create or replace function erp.expense_label(p_company uuid, p_scope text, p_account text, p_en boolean default false)
returns text language sql stable security definer set search_path = erp, public as $$
  select coalesce(
    (select case when p_en then d.label_en else d.label end from erp.expense_behaviour_defaults() d where d.scope = p_scope and d.prefix = p_account),
    (select g.name from erp.gl_accounts g where g.company_id = p_company and g.account_no like p_account || '%'
     order by length(g.account_no), g.account_no limit 1));
$$;
revoke all on function erp.expense_label(uuid, text, text, boolean) from public, anon, authenticated;

-- La pantalla «Presupuesto»: los años con presupuesto, las líneas del elegido (o del último) y su PyG mes a mes
create or replace function erp.budget_get(p_company uuid, p_year int default null)
returns jsonb
language plpgsql stable security definer set search_path = erp, public as $$
declare b erp.budgets; v_years jsonb; v_products jsonb; v_sales jsonb; v_fixed jsonb; v_pyg jsonb; v_cost_year int;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  select jsonb_agg(jsonb_build_object('id', x.id, 'year', x.year, 'status', x.status) order by x.year) into v_years
  from erp.budgets x where x.company_id = p_company;
  select * into b from erp.budgets x where x.company_id = p_company and (p_year is null or x.year = p_year)
  order by x.year desc limit 1;
  select max(m.year) into v_cost_year from erp.cost_months m where m.company_id = p_company;
  if b.id is null then
    return jsonb_build_object('company_id', p_company, 'years', coalesce(v_years, '[]'), 'budget', null,
      'suggested_year', coalesce(p_year, v_cost_year, extract(year from current_date)::int));
  end if;
  select jsonb_agg(jsonb_build_object('product', p.code, 'name', p.name, 'name_en', p.name_en, 'sale_price', p.sale_price,
           'variable_cost', coalesce((select round(sum(l.amount), 4) from erp.cost_variable_lines(p_company, b.year) l where l.product_id = p.id), 0))
           order by p.sort, p.code)
  into v_products from erp.cost_products p where p.company_id = p_company;
  select jsonb_agg(jsonb_build_object('month', s.month, 'product', p.code, 'boxes', s.boxes, 'price', s.price) order by s.month, p.sort, p.code)
  into v_sales from erp.budget_sales s join erp.cost_products p on p.id = s.product_id where s.budget_id = b.id;
  select jsonb_agg(jsonb_build_object('month', f.month, 'scope', f.scope, 'account', f.account, 'amount', f.amount,
           'label', erp.expense_label(p_company, f.scope, f.account), 'label_en', erp.expense_label(p_company, f.scope, f.account, true))
           order by f.month, f.scope desc, f.account)
  into v_fixed from erp.budget_fixed f where f.budget_id = b.id;
  select jsonb_agg(erp.budget_pyg(b.id, g.m) order by g.m) into v_pyg from generate_series(1, 12) g(m);
  return jsonb_build_object('company_id', p_company, 'years', coalesce(v_years, '[]'),
    'budget', jsonb_build_object('id', b.id, 'year', b.year, 'status', b.status, 'approved_at', b.approved_at),
    'products', coalesce(v_products, '[]'), 'sales', coalesce(v_sales, '[]'), 'fixed', coalesce(v_fixed, '[]'),
    'months', coalesce(v_pyg, '[]'), 'year_total', erp.budget_pyg(b.id, null));
end $$;
revoke all on function erp.budget_get(uuid, int) from public, anon;
grant execute on function erp.budget_get(uuid, int) to authenticated;

-- ---------------------------------------------------------------------
-- 4) Presupuesto frente a real
-- ---------------------------------------------------------------------
-- El reparto de un mes de costes frente a su presupuesto (interna; la llama erp.budget_vs_actual para el mes y para
-- cada mes cerrado del acumulado). Lo real sale de erp.cost_margin (la cuenta de gestión de la v0.75.0).
create or replace function erp.budget_month_variance(p_budget uuid, p_month uuid)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare
  m erp.cost_months; b erp.budgets; g jsonb; bp jsonb; v_products jsonb; v_fixed_lines jsonb;
  v_rb numeric; v_bb numeric; v_mb numeric; v_avg numeric;
  v_rr numeric; v_margin_real numeric; v_price numeric; v_volume numeric; v_mix_target numeric; v_mix0 numeric; v_adj numeric;
  v_costs numeric; v_fixed numeric; v_total numeric; v_last text;
begin
  select * into m from erp.cost_months where id = p_month;
  select * into b from erp.budgets where id = p_budget;
  g := erp.cost_margin(p_month);
  bp := erp.budget_pyg(p_budget, m.month);

  -- Por producto: lo presupuestado (cajas, precio, margen por caja) y lo real (cajas, precio); si un producto se vende
  -- sin estar en el presupuesto, su precio presupuestado es el real (sin desviación de precio) y 0 cajas previstas.
  with bud as (select l.code, l.boxes, l.price, l.variable_cost as vc from erp.budget_sales_lines(p_budget) l where l.month = m.month),
  act as (select x->>'product' as code, (x->>'sold')::numeric as sold, (x->>'price')::numeric as price,
                 (x->>'variable_cost')::numeric as vc, x->>'name' as name, x->>'name_en' as name_en
          from jsonb_array_elements(g->'products') x),
  prods as (select p.code, p.name, p.name_en, p.sort,
                   coalesce(bud.boxes, 0) as b_boxes, coalesce(bud.price, act.price, 0) as b_price,
                   coalesce(bud.vc, act.vc, 0) as vc, coalesce(act.sold, 0) as r_boxes, coalesce(act.price, bud.price, 0) as r_price
            from erp.cost_products p left join bud on bud.code = p.code left join act on act.code = p.code
            where p.company_id = m.company_id and (bud.code is not null or coalesce(act.sold, 0) <> 0)),
  tot as (select sum(b_boxes) as tb, sum(r_boxes) as tr from prods)
  select jsonb_agg(jsonb_build_object('product', x.code, 'name', x.name, 'name_en', x.name_en,
           'budget_boxes', x.b_boxes, 'budget_price', x.b_price, 'variable_cost', x.vc, 'budget_margin_box', x.b_price - x.vc,
           'actual_boxes', x.r_boxes, 'actual_price', x.r_price,
           'weight', case when x.tb > 0 then round(x.b_boxes / x.tb * 100, 4) end,
           'expected_boxes', case when x.tb > 0 then round(x.tr * x.b_boxes / x.tb, 2) end,
           'price_effect', round((x.r_price - x.b_price) * x.r_boxes, 2),
           'mix', case when x.tb > 0 then round((x.r_boxes - x.tr * x.b_boxes / x.tb) * (x.b_price - x.vc), 2) else 0 end)
           order by x.sort, x.code)
  into v_products from (select prods.*, tot.tb, tot.tr from prods, tot) x;
  v_products := coalesce(v_products, '[]');

  v_bb := (bp->>'boxes')::numeric;
  v_mb := (bp->>'margin')::numeric;
  v_rb := (bp->>'result')::numeric;
  v_rr := (g#>>'{management,result}')::numeric;
  -- el margen real a coste variable estándar, antes de los costes variables de venta (que van con los costes)
  v_margin_real := (g#>>'{management,margin}')::numeric + (g#>>'{management,selling_variable}')::numeric;

  select coalesce(sum((x->>'price_effect')::numeric), 0), coalesce(sum((x->>'mix')::numeric), 0)
  into v_price, v_mix0 from jsonb_array_elements(v_products) x;
  -- volumen: con el margen medio presupuestado por caja; sin cajas presupuestadas, todo el margen es volumen
  if v_bb > 0 then
    v_avg := v_mb / v_bb;
    v_volume := round(((g#>>'{totals,boxes}')::numeric - v_bb) * v_avg, 2);
  else
    v_volume := v_margin_real - v_price - v_mb;
  end if;
  -- la mezcla cuadra la parte del margen: el último producto absorbe el céntimo del redondeo, si hace falta
  v_mix_target := v_margin_real - v_price - v_mb - v_volume;
  v_adj := v_mix_target - v_mix0;
  if v_adj <> 0 and jsonb_array_length(v_products) > 0 then
    v_last := v_products->-1->>'product';
    v_products := (select jsonb_agg(case when t.x->>'product' = v_last
                                         then t.x || jsonb_build_object('mix', (t.x->>'mix')::numeric + v_adj, 'mix_rounding', v_adj)
                                         else t.x end order by t.o)
                   from jsonb_array_elements(v_products) with ordinality t(x, o));
  end if;
  v_costs := -((g#>>'{management,variances}')::numeric + (g#>>'{management,selling_variable}')::numeric);
  v_fixed := (bp->>'fixed')::numeric - (g#>>'{management,fixed}')::numeric;
  v_total := v_price + v_volume + v_mix_target + v_costs + v_fixed;

  -- los fijos, cuenta a cuenta: presupuesto frente a real
  select jsonb_agg(jsonb_build_object('scope', z.scope, 'account', z.account,
           'label', erp.expense_label(m.company_id, z.scope, z.account), 'label_en', erp.expense_label(m.company_id, z.scope, z.account, true),
           'budget', z.bud, 'actual', z.act, 'effect', z.bud - z.act) order by z.scope desc, z.account)
  into v_fixed_lines
  from (select k.scope, k.account, coalesce(sum(k.bud), 0) as bud, coalesce(sum(k.act), 0) as act
        from (select f.scope, f.account, f.amount as bud, null::numeric as act from erp.budget_fixed f where f.budget_id = p_budget and f.month = m.month
              union all
              select erp.expense_scope(c.kind), btrim(i.account), null, i.amount
              from erp.cost_inputs i join erp.cost_centers c on c.id = i.center_id
              where i.month_id = p_month and i.concept <> 'material' and coalesce(i.behavior, 'fixed') = 'fixed'
                and c.kind in ('production', 'finished', 'outside')) k
        group by k.scope, k.account) z;

  return jsonb_build_object(
    'month', m.month, 'year', m.year, 'status', m.status,
    'budget', jsonb_build_object('boxes', v_bb, 'sales', (bp->>'sales')::numeric, 'variable', (bp->>'variable')::numeric,
              'margin', v_mb, 'variances', 0, 'fixed', (bp->>'fixed')::numeric, 'result', v_rb,
              'average_margin', round(v_avg, 4)),
    'actual', jsonb_build_object('boxes', (g#>>'{totals,boxes}')::numeric, 'sales', (g#>>'{management,sales}')::numeric,
              'variable', (g#>>'{management,variable_sold}')::numeric, 'margin', v_margin_real,
              'variances', (g#>>'{management,variances}')::numeric + (g#>>'{management,selling_variable}')::numeric,
              'variance_materials', (g#>>'{management,variance_materials}')::numeric,
              'variance_conversion', (g#>>'{management,variance_conversion}')::numeric,
              'selling_variable', (g#>>'{management,selling_variable}')::numeric,
              'fixed', (g#>>'{management,fixed}')::numeric, 'result', v_rr),
    'partition', jsonb_build_object('price', v_price, 'volume', v_volume, 'mix', v_mix_target, 'costs', v_costs,
              'fixed', v_fixed, 'total', v_total, 'difference', v_rr - v_rb, 'check', v_total - (v_rr - v_rb),
              'mix_rounding', v_adj),
    'products', v_products,
    'fixed_lines', coalesce(v_fixed_lines, '[]'));
end $$;
revoke all on function erp.budget_month_variance(uuid, uuid) from public, anon, authenticated;

-- La pantalla «Presupuesto frente a real» de un mes de costes: el mes y el acumulado del año hasta él (solo los meses
-- cerrados; los abiertos no entran). El acumulado es la suma de los repartos de cada mes cerrado.
create or replace function erp.budget_vs_actual(p_month uuid)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare m erp.cost_months; b erp.budgets; v_month jsonb; v_list jsonb; v_ytd jsonb;
begin
  select * into m from erp.cost_months where id = p_month;
  if not found or not erp.can_report(m.company_id) then raise exception 'Costing month not found (or no permission)'; end if;
  select * into b from erp.budgets where company_id = m.company_id and year = m.year;
  if not found then
    return jsonb_build_object('has_budget', false, 'month', jsonb_build_object('year', m.year, 'month', m.month, 'status', m.status));
  end if;
  v_month := erp.budget_month_variance(b.id, p_month);

  select jsonb_agg(erp.budget_month_variance(b.id, x.id) order by x.month) into v_list
  from erp.cost_months x where x.company_id = m.company_id and x.year = m.year and x.month <= m.month and x.status = 'closed';
  v_list := coalesce(v_list, '[]');
  with mm as (select t.x from jsonb_array_elements(v_list) t(x)),
  sums as (
    select coalesce(jsonb_agg((x->>'month')::int order by (x->>'month')::int), '[]') as months,
           coalesce(sum((x#>>'{budget,boxes}')::numeric), 0) as bb, coalesce(sum((x#>>'{budget,sales}')::numeric), 0) as bs,
           coalesce(sum((x#>>'{budget,margin}')::numeric), 0) as bm, coalesce(sum((x#>>'{budget,fixed}')::numeric), 0) as bf,
           coalesce(sum((x#>>'{budget,result}')::numeric), 0) as br,
           coalesce(sum((x#>>'{actual,boxes}')::numeric), 0) as ab, coalesce(sum((x#>>'{actual,sales}')::numeric), 0) as asl,
           coalesce(sum((x#>>'{actual,margin}')::numeric), 0) as am, coalesce(sum((x#>>'{actual,variances}')::numeric), 0) as av,
           coalesce(sum((x#>>'{actual,fixed}')::numeric), 0) as af, coalesce(sum((x#>>'{actual,result}')::numeric), 0) as ar,
           coalesce(sum((x#>>'{partition,price}')::numeric), 0) as pp, coalesce(sum((x#>>'{partition,volume}')::numeric), 0) as pv,
           coalesce(sum((x#>>'{partition,mix}')::numeric), 0) as pm, coalesce(sum((x#>>'{partition,costs}')::numeric), 0) as pc,
           coalesce(sum((x#>>'{partition,fixed}')::numeric), 0) as pf, coalesce(sum((x#>>'{partition,total}')::numeric), 0) as pt
    from mm)
  select jsonb_build_object('months', s.months,
    'budget', jsonb_build_object('boxes', s.bb, 'sales', s.bs, 'margin', s.bm, 'variances', 0, 'fixed', s.bf, 'result', s.br),
    'actual', jsonb_build_object('boxes', s.ab, 'sales', s.asl, 'margin', s.am, 'variances', s.av, 'fixed', s.af, 'result', s.ar),
    'partition', jsonb_build_object('price', s.pp, 'volume', s.pv, 'mix', s.pm, 'costs', s.pc, 'fixed', s.pf, 'total', s.pt,
                 'difference', s.ar - s.br, 'check', s.pt - (s.ar - s.br)),
    'products', (select coalesce(jsonb_agg(jsonb_build_object('product', z.product, 'mix', z.mix, 'price_effect', z.pe) order by z.o), '[]')
                 from (select p->>'product' as product, min(o) as o, sum((p->>'mix')::numeric) as mix, sum((p->>'price_effect')::numeric) as pe
                       from mm, jsonb_array_elements(mm.x->'products') with ordinality q(p, o) group by p->>'product') z))
  into v_ytd from sums s;

  return v_month || jsonb_build_object('has_budget', true,
    'budget_info', jsonb_build_object('id', b.id, 'year', b.year, 'status', b.status),
    'previous_closed', (select bool_and(x.status = 'closed') from erp.cost_months x
                        where x.company_id = m.company_id and x.year = m.year and x.month < m.month),
    'ytd', v_ytd);
end $$;
revoke all on function erp.budget_vs_actual(uuid) from public, anon;
grant execute on function erp.budget_vs_actual(uuid) to authenticated;

-- ---------------------------------------------------------------------
-- 5) AF-79 · El alquiler de fábrica (621), fijo por defecto; aviso al cambiar una cuenta de fábrica
-- ---------------------------------------------------------------------
create or replace function erp.expense_behaviour_defaults()
returns table (scope text, prefix text, behavior text, label text, label_en text)
language sql immutable set search_path = erp, public as $$
  values
    ('factory', '6',   'variable', 'Otros gastos de fábrica',                      'Other factory costs'),
    ('factory', '60',  'variable', 'Compras de materiales',                        'Purchases of materials'),
    ('factory', '621', 'fixed',    'Arrendamientos (alquiler de la nave)',         'Leases (factory rent)'),
    ('factory', '625', 'fixed',    'Primas de seguros',                            'Insurance premiums'),
    ('factory', '628', 'variable', 'Suministros (agua, energía)',                  'Utilities (water, energy)'),
    ('factory', '64',  'fixed',    'Gastos de personal (mano de obra)',            'Staff costs (labour)'),
    ('factory', '68',  'fixed',    'Amortizaciones',                               'Depreciation'),
    ('admin',   '6',   'fixed',    'Gastos de administración y venta',             'Administration and sales costs'),
    ('admin',   '624', 'variable', 'Transportes (portes de venta)',                'Transport (outbound freight)');
$$;
revoke all on function erp.expense_behaviour_defaults() from public, anon;
grant execute on function erp.expense_behaviour_defaults() to authenticated;

-- v0.76.0 (AF-79): devuelve también cuántas cuentas de fábrica cambian (factory_rows) y el aviso: la parte variable
-- de la ficha de costo no cambia sola, así que el margen y el punto muerto podrían contar ese gasto dos veces o ninguna.
create or replace function erp.save_expense_behaviour(p jsonb)
returns jsonb
language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid := (p->>'company_id')::uuid; r jsonb; n int := 0; nf int := 0; v_scope text; v_prefix text; v_beh text;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  for r in select * from jsonb_array_elements(coalesce(p->'rows', '[]'::jsonb)) loop
    v_scope := r->>'scope'; v_prefix := btrim(r->>'prefix'); v_beh := nullif(r->>'behavior', '');
    if v_scope not in ('factory', 'admin') then raise exception 'Choose factory or administration (not %)', v_scope; end if;
    if v_prefix !~ '^6[0-9]{0,7}$' then raise exception 'An expense account starts with 6 (not %)', v_prefix; end if;
    if v_beh is null or v_beh = 'default' then
      delete from erp.expense_behaviour where company_id = v_company and scope = v_scope and prefix = v_prefix;
    elsif v_beh in ('fixed', 'variable') then
      insert into erp.expense_behaviour (company_id, scope, prefix, behavior) values (v_company, v_scope, v_prefix, v_beh)
      on conflict (company_id, scope, prefix) do update set behavior = excluded.behavior;
    else
      raise exception 'A cost is fixed or variable (not %)', v_beh;
    end if;
    n := n + 1;
    if v_scope = 'factory' then nf := nf + 1; end if;
  end loop;
  return jsonb_build_object('rows', n, 'remarked', erp.expense_behaviour_apply(v_company),
    'factory_rows', nf, 'standard_warning', nf > 0);
end $$;
revoke all on function erp.save_expense_behaviour(jsonb) from public, anon;
grant execute on function erp.save_expense_behaviour(jsonb) to authenticated;

-- Los alquileres de fábrica (621) que ya estaban en meses en borrador con la regla de antes (variable) pasan a fijos
update erp.cost_inputs i
   set behavior = erp.expense_behaviour_of(i.company_id, 'factory', i.account)
  from erp.cost_months m, erp.cost_centers c
 where m.id = i.month_id and c.id = i.center_id and c.kind in ('production', 'finished') and m.status = 'draft'
   and i.concept <> 'material' and btrim(i.account) like '621%'
   and i.behavior is distinct from erp.expense_behaviour_of(i.company_id, 'factory', i.account);

-- ---------------------------------------------------------------------
-- 6) El caso «Salsas Laurisilva»: el presupuesto 2026 (§3.1), aprobado
-- ---------------------------------------------------------------------
-- Igual los 12 meses: R 400 cajas a 60 €, V 300 a 62 €, P 150 a 70 €; fijos 14.325 € al mes cuenta a cuenta (los de
-- la v0.75.0): fábrica 64 10.675 · 681 900 · 625 450; administración 64 2.000 · 623 300.
-- Resultado presupuestado 22.525,50 € al mes y 270.306,00 € al año. Interna: la llaman el cargador y el arreglo.
create or replace function erp.cost_case_salsas_budget(e uuid)
returns void language plpgsql security definer set search_path = erp, public as $$
declare v_id uuid;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.budgets where company_id = e and year = 2026) then return; end if;
  insert into erp.budgets (company_id, year) values (e, 2026) returning id into v_id;
  insert into erp.budget_sales (budget_id, company_id, month, product_id, boxes, price)
  select v_id, e, g.m, p.id, v.boxes, v.price
  from (values ('R', 400, 60.00), ('V', 300, 62.00), ('P', 150, 70.00)) v(code, boxes, price)
  join erp.cost_products p on p.company_id = e and p.code = v.code, generate_series(1, 12) g(m);
  insert into erp.budget_fixed (budget_id, company_id, month, scope, account, amount)
  select v_id, e, g.m, v.scope, v.account, v.amount
  from (values ('factory', '64', 10675.00), ('factory', '681', 900.00), ('factory', '625', 450.00),
               ('admin', '64', 2000.00), ('admin', '623', 300.00)) v(scope, account, amount), generate_series(1, 12) g(m);
  update erp.budgets set status = 'approved', approved_at = now() where id = v_id;
end $$;
revoke all on function erp.cost_case_salsas_budget(uuid) from public, anon;
grant execute on function erp.cost_case_salsas_budget(uuid) to authenticated;

-- El cargador (lo llama erp.load_case, que ya ha comprobado quién lo carga y que la empresa está vacía)
-- v0.74.0: la ficha de costo 2026, las capacidades normales y marzo (en borrador)
-- v0.76.0: y el presupuesto 2026, aprobado (lo único que cambia respecto a la 0113)
create or replace function erp.cost_case_salsas(e uuid, p_mode text)
returns void language plpgsql set search_path = erp, public set jit = off as $$
declare
  c text; agri uuid; dist uuid; envs uuid; maq uuid; sumi uuid; gest uuid; cli1 uuid; cli2 uuid;
  f uuid; v_jan uuid; v_feb uuid; v_mar uuid;
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.journal_entries j where j.company_id = e) or exists (select 1 from erp.cost_months m where m.company_id = e) then
    raise exception 'Load the case into a new company: this one already has entries';
  end if;
  perform erp.create_fiscal_year(e, 2026) where not exists (select 1 from erp.fiscal_years fy where fy.company_id = e and fy.year = 2026);
  perform erp.setup_taxes(e);
  perform erp.setup_withholdings(e);
  foreach c in array array['57200001:Banco', '60100001:Compras de materias primas', '60200001:Compras de otros aprovisionamientos',
    '62300001:Gestoría', '62500001:Primas de seguros', '62800001:Suministros', '64000001:Sueldos y salarios',
    '64200001:Seguridad Social a cargo de la empresa', '70100001:Ventas de productos terminados', '21300001:Molino',
    '21300002:Envasadora', '35000001:Productos terminados', '71200001:Variación de existencias de productos terminados',
    '33000001:Productos en curso', '71000001:Variación de existencias de productos en curso'] loop
    if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = split_part(c, ':', 1)) then
      perform erp.create_posting_account(e, split_part(c, ':', 1), split_part(c, ':', 2));
    end if;
  end loop;
  select partner_id into agri from erp.create_partner(e, 'vendor',   'Agrícola Ficticia del Valle SL',     'B38101010');
  select partner_id into dist from erp.create_partner(e, 'vendor',   'Distribuciones Ficticias Atlánticas SL', 'B38102026');
  select partner_id into envs from erp.create_partner(e, 'vendor',   'Envases Ficticios Canarios SL',     'B38103032');
  select partner_id into maq  from erp.create_partner(e, 'vendor',   'Maquinaria Industrial Ficticia SL', 'B38104048');
  select partner_id into sumi from erp.create_partner(e, 'creditor', 'Suministros Ficticios del Norte SL', 'B38105052');
  select partner_id into gest from erp.create_partner(e, 'creditor', 'Gestoría Ficticia Rivero',          erp.syn_nif(38201020));
  select partner_id into cli1 from erp.create_partner(e, 'customer', 'Supermercados Ficticios Isleños SL', 'B38106068');
  select partner_id into cli2 from erp.create_partner(e, 'customer', 'Tienda Gourmet Ficticia SL',        'B38107074');

  -- ============================== ENERO ==============================
  -- 1. Constitución
  perform erp.equity_incorporation(jsonb_build_object('company_id', e, 'date', '2026-01-01', 'capital', 60000, 'bank_account_no', '57200001'));
  perform erp.case_mark(e, 1);
  -- 2. Las dos máquinas: factura y ficha de inmovilizado (10 años: 400 € y 500 € al mes)
  f := erp.case_invoice(e, 'purchase', maq, '2026-01-01', 'MQ-1', 'Molino y envasadora',
         '[{"account_no": "21300001", "amount": 48000, "tax_code": "IGIC7", "description": "Molino"},
           {"account_no": "21300002", "amount": 60000, "tax_code": "IGIC7", "description": "Envasadora"}]');
  perform erp.create_fixed_asset(jsonb_build_object('company_id', e, 'name', 'Molino', 'asset_account_no', '21300001', 'cost', 48000,
    'useful_life_months', 120, 'start_date', '2026-01-01', 'acquisition_date', '2026-01-01', 'invoice_id', f));
  perform erp.create_fixed_asset(jsonb_build_object('company_id', e, 'name', 'Envasadora', 'asset_account_no', '21300002', 'cost', 60000,
    'useful_life_months', 120, 'start_date', '2026-01-01', 'acquisition_date', '2026-01-01', 'invoice_id', f));
  perform erp.case_mark(e, 2);
  -- 3. Compras de materiales (601 y 602). AF-67: la verdura y el aceite, con IGIC 0 %
  perform erp.case_invoice(e, 'purchase', agri, '2026-01-05', 'AG-1', 'Verdura de enero',
    '[{"account_no": "60100001", "amount": 1500, "tax_code": "IGIC0", "description": "Pimiento rojo · 500 kg"},
      {"account_no": "60100001", "amount": 1600, "tax_code": "IGIC0", "description": "Pimiento verde y cilantro · 400 kg"},
      {"account_no": "60100001", "amount": 1200, "tax_code": "IGIC0", "description": "Pimienta picona · 200 kg"}]');
  perform erp.case_invoice(e, 'purchase', dist, '2026-01-05', 'DA-1', 'Aceite, vinagre y especias de enero',
    '[{"account_no": "60100001", "amount": 6225, "tax_code": "IGIC0", "description": "Aceite · 1.245 kg"},
      {"account_no": "60100001", "amount": 330, "tax_code": "IGIC7", "description": "Vinagre · 330 kg"},
      {"account_no": "60100001", "amount": 1080, "tax_code": "IGIC7", "description": "Sal y especias · 135 kg"}]');
  perform erp.case_invoice(e, 'purchase', envs, '2026-01-07', 'EN-1', 'Envases de enero',
    '[{"account_no": "60200001", "amount": 3240, "tax_code": "IGIC7", "description": "Frasco y tapa · 10.800 u"},
      {"account_no": "60200001", "amount": 540, "tax_code": "IGIC7", "description": "Etiqueta · 10.800 u"},
      {"account_no": "60200001", "amount": 540, "tax_code": "IGIC7", "description": "Caja de cartón · 900 u"}]');
  perform erp.case_mark(e, 3);
  -- 4. Suministros (628) y gestoría (623, con retención)
  perform erp.case_invoice(e, 'purchase', sumi, '2026-01-31', 'SU-1', 'Suministros de enero',
    '[{"account_no": "62800001", "amount": 200, "tax_code": "IGIC7", "description": "Agua y limpieza"},
      {"account_no": "62800001", "amount": 890, "tax_code": "IGIC7", "description": "Energía"},
      {"account_no": "62800001", "amount": 180, "tax_code": "IGIC7", "description": "Otros suministros"}]');
  perform erp.case_invoice(e, 'purchase', gest, '2026-01-31', 'GE-1', 'Gestoría de enero',
    '[{"account_no": "62300001", "amount": 300, "tax_code": "IGIC7"}]', 'IRPF15');
  perform erp.case_mark(e, 4);
  -- 5. Nóminas (simplificado: sueldos y Seguridad Social, pagados en el mes)
  perform erp.case_entry(e, '2026-01-31', 'Nóminas de enero (sueldos y Seguridad Social, simplificado)',
    '[["64000001", 10000, 0], ["64200001", 3100, 0], ["57200001", 0, 13100]]');
  perform erp.case_mark(e, 5);
  -- 6. Seguro de la fábrica, exento
  perform erp.case_entry(e, '2026-01-31', 'Seguro de la fábrica · enero', '[["62500001", 450, 0], ["57200001", 0, 450]]');
  perform erp.case_mark(e, 6);
  -- 7. Amortización de enero
  perform erp.post_depreciation(e, '2026-01-31');
  perform erp.case_mark(e, 7);
  -- 8. Ventas de enero (AF-68: el tipo de las ventas de mojo, pendiente de validar)
  perform erp.case_invoice(e, 'sale', cli1, '2026-01-20', null, 'Mojos · enero',
    '[{"account_no": "70100001", "amount": 21000, "tax_code": "IGIC7", "description": "Mojo rojo · 350 cajas"},
      {"account_no": "70100001", "amount": 17360, "tax_code": "IGIC7", "description": "Mojo verde · 280 cajas"}]');
  perform erp.case_invoice(e, 'sale', cli2, '2026-01-25', null, 'Mojo picón · enero',
    '[{"account_no": "70100001", "amount": 10500, "tax_code": "IGIC7", "description": "Mojo picón · 150 cajas"}]');
  perform erp.case_mark(e, 8);

  -- ============================= FEBRERO =============================
  -- 10. Compras de febrero: el pimiento verde, a 4,30 €/kg
  perform erp.case_invoice(e, 'purchase', agri, '2026-02-05', 'AG-2', 'Verdura de febrero',
    '[{"account_no": "60100001", "amount": 1500, "tax_code": "IGIC0", "description": "Pimiento rojo · 500 kg"},
      {"account_no": "60100001", "amount": 1720, "tax_code": "IGIC0", "description": "Pimiento verde y cilantro · 400 kg"},
      {"account_no": "60100001", "amount": 1200, "tax_code": "IGIC0", "description": "Pimienta picona · 200 kg"}]');
  perform erp.case_invoice(e, 'purchase', dist, '2026-02-05', 'DA-2', 'Aceite, vinagre y especias de febrero',
    '[{"account_no": "60100001", "amount": 6125, "tax_code": "IGIC0", "description": "Aceite · 1.225 kg"},
      {"account_no": "60100001", "amount": 330, "tax_code": "IGIC7", "description": "Vinagre · 330 kg"},
      {"account_no": "60100001", "amount": 1000, "tax_code": "IGIC7", "description": "Sal y especias · 125 kg"}]');
  perform erp.case_invoice(e, 'purchase', envs, '2026-02-07', 'EN-2', 'Envases de febrero',
    '[{"account_no": "60200001", "amount": 3060, "tax_code": "IGIC7", "description": "Frasco y tapa · 10.200 u"},
      {"account_no": "60200001", "amount": 510, "tax_code": "IGIC7", "description": "Etiqueta · 10.200 u"},
      {"account_no": "60200001", "amount": 510, "tax_code": "IGIC7", "description": "Caja de cartón · 850 u"}]');
  perform erp.case_mark(e, 10);
  -- 11. Suministros y gestoría de febrero
  perform erp.case_invoice(e, 'purchase', sumi, '2026-02-28', 'SU-2', 'Suministros de febrero',
    '[{"account_no": "62800001", "amount": 200, "tax_code": "IGIC7", "description": "Agua y limpieza"},
      {"account_no": "62800001", "amount": 760, "tax_code": "IGIC7", "description": "Energía"},
      {"account_no": "62800001", "amount": 170, "tax_code": "IGIC7", "description": "Otros suministros"}]');
  perform erp.case_invoice(e, 'purchase', gest, '2026-02-28', 'GE-2', 'Gestoría de febrero',
    '[{"account_no": "62300001", "amount": 300, "tax_code": "IGIC7"}]', 'IRPF15');
  perform erp.case_mark(e, 11);
  -- 12. Nóminas de febrero
  perform erp.case_entry(e, '2026-02-28', 'Nóminas de febrero (sueldos y Seguridad Social, simplificado)',
    '[["64000001", 9675, 0], ["64200001", 3000, 0], ["57200001", 0, 12675]]');
  perform erp.case_mark(e, 12);
  -- 13. Seguro de la fábrica de febrero
  perform erp.case_entry(e, '2026-02-28', 'Seguro de la fábrica · febrero', '[["62500001", 450, 0], ["57200001", 0, 450]]');
  perform erp.case_mark(e, 13);
  -- 14. Amortización de febrero
  perform erp.post_depreciation(e, '2026-02-28');
  perform erp.case_mark(e, 14);
  -- 15. Ventas de febrero
  perform erp.case_invoice(e, 'sale', cli1, '2026-02-20', null, 'Mojos · febrero',
    '[{"account_no": "70100001", "amount": 22800, "tax_code": "IGIC7", "description": "Mojo rojo · 380 cajas"},
      {"account_no": "70100001", "amount": 14880, "tax_code": "IGIC7", "description": "Mojo verde · 240 cajas"}]');
  perform erp.case_invoice(e, 'sale', cli2, '2026-02-25', null, 'Mojo picón · febrero',
    '[{"account_no": "70100001", "amount": 14700, "tax_code": "IGIC7", "description": "Mojo picón · 210 cajas"}]');
  perform erp.case_mark(e, 15);

  -- ============================== MARZO ==============================
  -- v0.74.0 · El aceite sube a 5,20 €/kg, el pimiento verde vuelve a 4,00 €/kg y se fabrica menos (800 cajas)
  -- 17. Compras de marzo
  perform erp.case_invoice(e, 'purchase', agri, '2026-03-05', 'AG-3', 'Verdura de marzo',
    '[{"account_no": "60100001", "amount": 1500, "tax_code": "IGIC0", "description": "Pimiento rojo · 500 kg"},
      {"account_no": "60100001", "amount": 1400, "tax_code": "IGIC0", "description": "Pimiento verde y cilantro · 350 kg"},
      {"account_no": "60100001", "amount": 600, "tax_code": "IGIC0", "description": "Pimienta picona · 100 kg"}]');
  perform erp.case_invoice(e, 'purchase', dist, '2026-03-05', 'DA-3', 'Aceite, vinagre y especias de marzo',
    '[{"account_no": "60100001", "amount": 5460, "tax_code": "IGIC0", "description": "Aceite · 1.050 kg a 5,20"},
      {"account_no": "60100001", "amount": 280, "tax_code": "IGIC7", "description": "Vinagre · 280 kg"},
      {"account_no": "60100001", "amount": 920, "tax_code": "IGIC7", "description": "Sal y especias · 115 kg"}]');
  perform erp.case_invoice(e, 'purchase', envs, '2026-03-07', 'EN-3', 'Envases de marzo',
    '[{"account_no": "60200001", "amount": 2880, "tax_code": "IGIC7", "description": "Frasco y tapa · 9.600 u"},
      {"account_no": "60200001", "amount": 480, "tax_code": "IGIC7", "description": "Etiqueta · 9.600 u"},
      {"account_no": "60200001", "amount": 480, "tax_code": "IGIC7", "description": "Caja de cartón · 800 u"}]');
  perform erp.case_mark(e, 17);
  -- 18. Suministros y gestoría de marzo
  perform erp.case_invoice(e, 'purchase', sumi, '2026-03-31', 'SU-3', 'Suministros de marzo',
    '[{"account_no": "62800001", "amount": 190, "tax_code": "IGIC7", "description": "Agua y limpieza"},
      {"account_no": "62800001", "amount": 566, "tax_code": "IGIC7", "description": "Energía"},
      {"account_no": "62800001", "amount": 160, "tax_code": "IGIC7", "description": "Otros suministros"}]');
  perform erp.case_invoice(e, 'purchase', gest, '2026-03-31', 'GE-3', 'Gestoría de marzo',
    '[{"account_no": "62300001", "amount": 300, "tax_code": "IGIC7"}]', 'IRPF15');
  perform erp.case_mark(e, 18);
  -- 19. Nóminas de marzo
  perform erp.case_entry(e, '2026-03-31', 'Nóminas de marzo (sueldos y Seguridad Social, simplificado)',
    '[["64000001", 9675, 0], ["64200001", 3000, 0], ["57200001", 0, 12675]]');
  perform erp.case_mark(e, 19);
  -- 20. Seguro de la fábrica de marzo
  perform erp.case_entry(e, '2026-03-31', 'Seguro de la fábrica · marzo', '[["62500001", 450, 0], ["57200001", 0, 450]]');
  perform erp.case_mark(e, 20);
  -- 21. Amortización de marzo
  perform erp.post_depreciation(e, '2026-03-31');
  perform erp.case_mark(e, 21);
  -- 22. Ventas de marzo
  perform erp.case_invoice(e, 'sale', cli1, '2026-03-20', null, 'Mojos · marzo',
    '[{"account_no": "70100001", "amount": 25200, "tax_code": "IGIC7", "description": "Mojo rojo · 420 cajas"},
      {"account_no": "70100001", "amount": 18600, "tax_code": "IGIC7", "description": "Mojo verde · 300 cajas"}]');
  perform erp.case_invoice(e, 'sale', cli2, '2026-03-25', null, 'Mojo picón · marzo',
    '[{"account_no": "70100001", "amount": 8400, "tax_code": "IGIC7", "description": "Mojo picón · 120 cajas"}]');
  perform erp.case_mark(e, 22);

  -- La analítica: centros y productos
  perform erp.save_cost_setup(jsonb_build_object('company_id', e,
    'centers', '[
      {"code": "01", "name": "Recepción y limpieza", "name_en": "Receiving and cleaning", "kind": "production", "sort": 10, "out_unit": "kg", "base": "in", "normal_scrap_pct": 10, "normal_capacity": 1000,
       "description": "Lava, limpia y pesa la verdura (merma normal del 10 %)", "description_en": "Washes, cleans and weighs the vegetables (10 % normal scrap)"},
      {"code": "02", "name": "Molienda y mezcla", "name_en": "Grinding and mixing", "kind": "production", "sort": 20, "out_unit": "kg", "base": "out", "normal_capacity": 2500,
       "description": "Muele y mezcla con aceite, vinagre y especias; el mojo reposa antes de envasarse", "description_en": "Grinds and mixes with oil, vinegar and spices; the mojo rests before filling"},
      {"code": "03", "name": "Envasado", "name_en": "Filling", "kind": "production", "sort": 30, "out_unit": "jar", "base": "out", "normal_capacity": 10000,
       "description": "Llena y tapa los frascos de 250 g", "description_en": "Fills and caps the 250 g jars"},
      {"code": "04", "name": "Etiquetado y embalado", "name_en": "Labelling and packing", "kind": "production", "sort": 40, "out_unit": "box", "base": "out", "normal_capacity": 850,
       "description": "Dos procesos en un centro: etiqueta y mete 12 frascos en cada caja", "description_en": "Two processes in one centre: labels and packs 12 jars per box"},
      {"code": "05", "name": "Terminado", "name_en": "Finished goods", "kind": "finished", "sort": 50, "out_unit": "box", "base": "in", "normal_capacity": 850,
       "description": "Recibe lo acabado y acumula lo general de fábrica que no se puede asignar", "description_en": "Receives finished goods and collects the general factory costs that cannot be assigned"},
      {"code": "47", "name": "Mermas", "name_en": "Scrap", "kind": "scrap", "sort": 60,
       "description": "Los kilos perdidos y su coste (informativo)", "description_en": "The kilos lost and their cost (for information)"},
      {"code": "90", "name": "Administración (no incorporable)", "name_en": "Administration (not a production cost)", "kind": "outside", "sort": 90,
       "description": "Lo que no es coste de producción: va a la PyG", "description_en": "What is not a production cost: it goes to the P&L"}]'::jsonb,
    'products', '[
      {"code": "R", "name": "Mojo rojo", "name_en": "Red mojo", "jars_per_box": 12, "kg_per_jar": 0.25, "sale_price": 60},
      {"code": "V", "name": "Mojo verde", "name_en": "Green mojo", "jars_per_box": 12, "kg_per_jar": 0.25, "sale_price": 62},
      {"code": "P", "name": "Mojo picón", "name_en": "Hot mojo", "jars_per_box": 12, "kg_per_jar": 0.25, "sale_price": 70}]'::jsonb));

  -- v0.74.0 · La ficha de costo 2026 (§3.2 del diseño v0.74.0)
  perform erp.cost_case_salsas_standards(e);

  -- El parte de enero
  v_jan := erp.save_cost_month(jsonb_build_object('company_id', e, 'year', 2026, 'month', 1,
    'inputs', '[
      {"center": "01", "product": "R", "account": "601", "concept": "material", "description": "Pimiento rojo", "quantity": 500, "unit": "kg", "amount": 1500},
      {"center": "01", "product": "V", "account": "601", "concept": "material", "description": "Pimiento verde y cilantro", "quantity": 400, "unit": "kg", "amount": 1600},
      {"center": "01", "product": "P", "account": "601", "concept": "material", "description": "Pimienta picona", "quantity": 200, "unit": "kg", "amount": 1200},
      {"center": "01", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2000},
      {"center": "01", "account": "628", "concept": "other", "description": "Agua y limpieza", "amount": 200},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Aceite", "quantity": 540, "unit": "kg", "amount": 2700},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Aceite", "quantity": 405, "unit": "kg", "amount": 2025},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Aceite", "quantity": 300, "unit": "kg", "amount": 1500},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 150, "unit": "kg", "amount": 150},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 90, "unit": "kg", "amount": 90},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 90, "unit": "kg", "amount": 90},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 60, "unit": "kg", "amount": 480},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 45, "unit": "kg", "amount": 360},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 30, "unit": "kg", "amount": 240},
      {"center": "02", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 3000},
      {"center": "02", "account": "628", "concept": "other", "description": "Energía", "amount": 650},
      {"center": "02", "account": "681", "concept": "other", "description": "Amortización del molino", "amount": 400},
      {"center": "03", "product": "R", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 4800, "unit": "unit", "amount": 1440},
      {"center": "03", "product": "V", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 3600, "unit": "unit", "amount": 1080},
      {"center": "03", "product": "P", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 2400, "unit": "unit", "amount": 720},
      {"center": "03", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2500},
      {"center": "03", "account": "628", "concept": "other", "description": "Energía", "amount": 240},
      {"center": "03", "account": "681", "concept": "other", "description": "Amortización de la envasadora", "amount": 500},
      {"center": "04", "product": "R", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 4800, "unit": "unit", "amount": 240},
      {"center": "04", "product": "V", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 3600, "unit": "unit", "amount": 180},
      {"center": "04", "product": "P", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 2400, "unit": "unit", "amount": 120},
      {"center": "04", "product": "R", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 400, "unit": "unit", "amount": 240},
      {"center": "04", "product": "V", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 300, "unit": "unit", "amount": 180},
      {"center": "04", "product": "P", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 200, "unit": "unit", "amount": 120},
      {"center": "04", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 1800},
      {"center": "04", "account": "628", "concept": "other", "description": "Otros suministros", "amount": 180},
      {"center": "05", "account": "64", "concept": "labour", "description": "Jefe de planta", "amount": 1800},
      {"center": "05", "account": "625", "concept": "other", "description": "Seguro de la fábrica", "amount": 450},
      {"center": "90", "account": "64", "concept": "labour", "description": "Administración", "amount": 2000},
      {"center": "90", "account": "623", "concept": "other", "description": "Gestoría", "amount": 300}]'::jsonb,
    'flows', '[
      {"center": "01", "product": "R", "qty_in": 500, "qty_out": 450, "qty_scrap": 50},
      {"center": "01", "product": "V", "qty_in": 400, "qty_out": 360, "qty_scrap": 40},
      {"center": "01", "product": "P", "qty_in": 200, "qty_out": 180, "qty_scrap": 20},
      {"center": "02", "product": "R", "qty_in": 450, "qty_out": 1200},
      {"center": "02", "product": "V", "qty_in": 360, "qty_out": 900},
      {"center": "02", "product": "P", "qty_in": 180, "qty_out": 600},
      {"center": "03", "product": "R", "qty_in": 1200, "qty_out": 4800},
      {"center": "03", "product": "V", "qty_in": 900, "qty_out": 3600},
      {"center": "03", "product": "P", "qty_in": 600, "qty_out": 2400},
      {"center": "04", "product": "R", "qty_in": 4800, "qty_out": 400},
      {"center": "04", "product": "V", "qty_in": 3600, "qty_out": 300},
      {"center": "04", "product": "P", "qty_in": 2400, "qty_out": 200},
      {"center": "05", "product": "R", "qty_in": 400, "qty_out": 400},
      {"center": "05", "product": "V", "qty_in": 300, "qty_out": 300},
      {"center": "05", "product": "P", "qty_in": 200, "qty_out": 200}]'::jsonb,
    'sales', '[{"product": "R", "boxes": 350}, {"product": "V", "boxes": 280}, {"product": "P", "boxes": 150}]'::jsonb));

  -- El parte de febrero (§4 del diseño v0.73.0): 20 kg de merma anormal en el verde (CC 01) y 100 kg de mojo verde en
  -- reposo al 50 % de la conversión (CC 02)
  v_feb := erp.save_cost_month(jsonb_build_object('company_id', e, 'year', 2026, 'month', 2,
    'inputs', '[
      {"center": "01", "product": "R", "account": "601", "concept": "material", "description": "Pimiento rojo", "quantity": 500, "unit": "kg", "amount": 1500},
      {"center": "01", "product": "V", "account": "601", "concept": "material", "description": "Pimiento verde y cilantro", "quantity": 400, "unit": "kg", "amount": 1720},
      {"center": "01", "product": "P", "account": "601", "concept": "material", "description": "Pimienta picona", "quantity": 200, "unit": "kg", "amount": 1200},
      {"center": "01", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2000},
      {"center": "01", "account": "628", "concept": "other", "description": "Agua y limpieza", "amount": 200},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Aceite", "quantity": 540, "unit": "kg", "amount": 2700},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Aceite", "quantity": 385, "unit": "kg", "amount": 1925},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Aceite", "quantity": 300, "unit": "kg", "amount": 1500},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 150, "unit": "kg", "amount": 150},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 90, "unit": "kg", "amount": 90},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 90, "unit": "kg", "amount": 90},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 60, "unit": "kg", "amount": 480},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 35, "unit": "kg", "amount": 280},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 30, "unit": "kg", "amount": 240},
      {"center": "02", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2900},
      {"center": "02", "account": "628", "concept": "other", "description": "Energía", "amount": 600},
      {"center": "02", "account": "681", "concept": "other", "description": "Amortización del molino", "amount": 400},
      {"center": "03", "product": "R", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 4800, "unit": "unit", "amount": 1440},
      {"center": "03", "product": "V", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 3000, "unit": "unit", "amount": 900},
      {"center": "03", "product": "P", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 2400, "unit": "unit", "amount": 720},
      {"center": "03", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2400},
      {"center": "03", "account": "628", "concept": "other", "description": "Energía", "amount": 160},
      {"center": "03", "account": "681", "concept": "other", "description": "Amortización de la envasadora", "amount": 500},
      {"center": "04", "product": "R", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 4800, "unit": "unit", "amount": 240},
      {"center": "04", "product": "V", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 3000, "unit": "unit", "amount": 150},
      {"center": "04", "product": "P", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 2400, "unit": "unit", "amount": 120},
      {"center": "04", "product": "R", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 400, "unit": "unit", "amount": 240},
      {"center": "04", "product": "V", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 250, "unit": "unit", "amount": 150},
      {"center": "04", "product": "P", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 200, "unit": "unit", "amount": 120},
      {"center": "04", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 1700},
      {"center": "04", "account": "628", "concept": "other", "description": "Otros suministros", "amount": 170},
      {"center": "05", "account": "64", "concept": "labour", "description": "Jefe de planta", "amount": 1675},
      {"center": "05", "account": "625", "concept": "other", "description": "Seguro de la fábrica", "amount": 450},
      {"center": "90", "account": "64", "concept": "labour", "description": "Administración", "amount": 2000},
      {"center": "90", "account": "623", "concept": "other", "description": "Gestoría", "amount": 300}]'::jsonb,
    'flows', '[
      {"center": "01", "product": "R", "qty_in": 500, "qty_out": 450, "qty_scrap": 50},
      {"center": "01", "product": "V", "qty_in": 400, "qty_out": 340, "qty_scrap": 60},
      {"center": "01", "product": "P", "qty_in": 200, "qty_out": 180, "qty_scrap": 20},
      {"center": "02", "product": "R", "qty_in": 450, "qty_out": 1200},
      {"center": "02", "product": "V", "qty_in": 340, "qty_out": 750, "wip_qty": 100, "wip_pct": 50},
      {"center": "02", "product": "P", "qty_in": 180, "qty_out": 600},
      {"center": "03", "product": "R", "qty_in": 1200, "qty_out": 4800},
      {"center": "03", "product": "V", "qty_in": 750, "qty_out": 3000},
      {"center": "03", "product": "P", "qty_in": 600, "qty_out": 2400},
      {"center": "04", "product": "R", "qty_in": 4800, "qty_out": 400},
      {"center": "04", "product": "V", "qty_in": 3000, "qty_out": 250},
      {"center": "04", "product": "P", "qty_in": 2400, "qty_out": 200},
      {"center": "05", "product": "R", "qty_in": 400, "qty_out": 400},
      {"center": "05", "product": "V", "qty_in": 250, "qty_out": 250},
      {"center": "05", "product": "P", "qty_in": 200, "qty_out": 200}]'::jsonb,
    'sales', '[{"product": "R", "boxes": 380}, {"product": "V", "boxes": 240}, {"product": "P", "boxes": 210}]'::jsonb));

  -- v0.74.0 · El parte de marzo (§3.3 del diseño v0.74.0): aceite a 5,20 €/kg; 800 cajas, por debajo de la capacidad
  -- normal; los 100 kg de mojo verde en curso de febrero se terminan. Mano de obra, amortización, jefe de planta y
  -- seguro, fijos; agua, energía y otros, variables (la regla de siempre de erp.cost_default_behavior)
  v_mar := erp.save_cost_month(jsonb_build_object('company_id', e, 'year', 2026, 'month', 3,
    'inputs', '[
      {"center": "01", "product": "R", "account": "601", "concept": "material", "description": "Pimiento rojo", "quantity": 500, "unit": "kg", "amount": 1500},
      {"center": "01", "product": "V", "account": "601", "concept": "material", "description": "Pimiento verde y cilantro", "quantity": 350, "unit": "kg", "amount": 1400},
      {"center": "01", "product": "P", "account": "601", "concept": "material", "description": "Pimienta picona", "quantity": 100, "unit": "kg", "amount": 600},
      {"center": "01", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2000, "behavior": "fixed"},
      {"center": "01", "account": "628", "concept": "other", "description": "Agua y limpieza", "amount": 190, "behavior": "variable"},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Aceite", "quantity": 540, "unit": "kg", "amount": 2808},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Aceite", "quantity": 360, "unit": "kg", "amount": 1872},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Aceite", "quantity": 150, "unit": "kg", "amount": 780},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 150, "unit": "kg", "amount": 150},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 85, "unit": "kg", "amount": 85},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Vinagre", "quantity": 45, "unit": "kg", "amount": 45},
      {"center": "02", "product": "R", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 60, "unit": "kg", "amount": 480},
      {"center": "02", "product": "V", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 40, "unit": "kg", "amount": 320},
      {"center": "02", "product": "P", "account": "601", "concept": "material", "description": "Sal y especias", "quantity": 15, "unit": "kg", "amount": 120},
      {"center": "02", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2900, "behavior": "fixed"},
      {"center": "02", "account": "628", "concept": "other", "description": "Energía", "amount": 470, "behavior": "variable"},
      {"center": "02", "account": "681", "concept": "other", "description": "Amortización del molino", "amount": 400, "behavior": "fixed"},
      {"center": "03", "product": "R", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 4800, "unit": "unit", "amount": 1440},
      {"center": "03", "product": "V", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 3600, "unit": "unit", "amount": 1080},
      {"center": "03", "product": "P", "account": "602", "concept": "material", "description": "Frasco y tapa", "quantity": 1200, "unit": "unit", "amount": 360},
      {"center": "03", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 2400, "behavior": "fixed"},
      {"center": "03", "account": "628", "concept": "other", "description": "Energía", "amount": 96, "behavior": "variable"},
      {"center": "03", "account": "681", "concept": "other", "description": "Amortización de la envasadora", "amount": 500, "behavior": "fixed"},
      {"center": "04", "product": "R", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 4800, "unit": "unit", "amount": 240},
      {"center": "04", "product": "V", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 3600, "unit": "unit", "amount": 180},
      {"center": "04", "product": "P", "account": "602", "concept": "material", "description": "Etiqueta", "quantity": 1200, "unit": "unit", "amount": 60},
      {"center": "04", "product": "R", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 400, "unit": "unit", "amount": 240},
      {"center": "04", "product": "V", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 300, "unit": "unit", "amount": 180},
      {"center": "04", "product": "P", "account": "602", "concept": "material", "description": "Caja de cartón", "quantity": 100, "unit": "unit", "amount": 60},
      {"center": "04", "account": "64", "concept": "labour", "description": "Mano de obra", "amount": 1700, "behavior": "fixed"},
      {"center": "04", "account": "628", "concept": "other", "description": "Otros suministros", "amount": 160, "behavior": "variable"},
      {"center": "05", "account": "64", "concept": "labour", "description": "Jefe de planta", "amount": 1675, "behavior": "fixed"},
      {"center": "05", "account": "625", "concept": "other", "description": "Seguro de la fábrica", "amount": 450, "behavior": "fixed"},
      {"center": "90", "account": "64", "concept": "labour", "description": "Administración", "amount": 2000},
      {"center": "90", "account": "623", "concept": "other", "description": "Gestoría", "amount": 300}]'::jsonb,
    'flows', '[
      {"center": "01", "product": "R", "qty_in": 500, "qty_out": 450, "qty_scrap": 50},
      {"center": "01", "product": "V", "qty_in": 350, "qty_out": 315, "qty_scrap": 35},
      {"center": "01", "product": "P", "qty_in": 100, "qty_out": 90, "qty_scrap": 10},
      {"center": "02", "product": "R", "qty_in": 450, "qty_out": 1200},
      {"center": "02", "product": "V", "qty_in": 315, "qty_out": 900},
      {"center": "02", "product": "P", "qty_in": 90, "qty_out": 300},
      {"center": "03", "product": "R", "qty_in": 1200, "qty_out": 4800},
      {"center": "03", "product": "V", "qty_in": 900, "qty_out": 3600},
      {"center": "03", "product": "P", "qty_in": 300, "qty_out": 1200},
      {"center": "04", "product": "R", "qty_in": 4800, "qty_out": 400},
      {"center": "04", "product": "V", "qty_in": 3600, "qty_out": 300},
      {"center": "04", "product": "P", "qty_in": 1200, "qty_out": 100},
      {"center": "05", "product": "R", "qty_in": 400, "qty_out": 400},
      {"center": "05", "product": "V", "qty_in": 300, "qty_out": 300},
      {"center": "05", "product": "P", "qty_in": 100, "qty_out": 100}]'::jsonb,
    'sales', '[{"product": "R", "boxes": 420}, {"product": "V", "boxes": 300}, {"product": "P", "boxes": 120}]'::jsonb));

  -- 9 y 16. Cerrar enero y luego febrero (en «hasta el cierre», los dos quedan en borrador: los cierra quien estudia)
  if p_mode = 'full' then
    perform erp.close_cost_month(v_jan);
    perform erp.close_cost_month(v_feb);
  end if;
  -- 23. Marzo queda en borrador en los dos modos: se cierra después de febrero (v0.74.0)

  -- v0.76.0 · El presupuesto 2026 (§3.1 del diseño v0.76.0), aprobado, en los dos modos
  perform erp.cost_case_salsas_budget(e);
end $$;

-- Las empresas del caso que ya existen (con la ficha 2026): el presupuesto 2026, aprobado
do $$ declare e uuid; begin
  for e in select co.id from erp.companies co where co.case_key = 'salsas_laurisilva'
           and exists (select 1 from erp.cost_products p where p.company_id = co.id)
           and not exists (select 1 from erp.budgets b where b.company_id = co.id and b.year = 2026) loop
    perform erp.cost_case_salsas_budget(e);
  end loop;
end $$;
