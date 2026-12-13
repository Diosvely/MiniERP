-- =====================================================================
-- 0114 · v0.75.0 · COSTES IV: margen de contribución y punto muerto (ADR 0086)
-- ---------------------------------------------------------------------
-- Diseño v0.75.0 (13-12-2026), capa 4 del plan de costes, sobre las capas 1 a 3 (0111, 0112 y 0113; ADR 0083 a 0085).
-- Visión de Diosvely: poder ir de cada partida hasta su origen y, más adelante, pronosticar el cierre del mes. Por eso
-- toda la PyG se clasifica en fija y variable, y la web trae un simulador («¿y si…?») que es la semilla del pronóstico.
--   · CLASIFICACIÓN FIJO / VARIABLE de cada cuenta de gasto, por empresa (erp.expense_behaviour), con una regla por
--     defecto que se puede cambiar (AF-77, criterio de gestión, sin norma oficial):
--       fábrica:                materiales y suministros (agua, energía), variables; mano de obra (64), amortización
--                               (68) y seguros (625), fijos; lo demás, variable (como en la capa 3);
--       administración y venta: fijos, salvo lo que depende de las ventas (los portes, 624), variable. La gestoría (623)
--                               queda fija.
--     Al guardar el parte, cada coste sin «fijo / variable» toma el de su cuenta; al cambiar la clasificación, los
--     meses en borrador se vuelven a marcar (los cerrados no cambian).
--   · COSTE VARIABLE UNITARIO ESTÁNDAR = materiales de la ficha + la parte variable de la tasa de cada centro.
--   · MARGEN DE CONTRIBUCIÓN por caja = precio de venta − coste variable estándar; el total, × cajas vendidas.
--   · COSTES FIJOS DEL MES = fijos reales de fábrica + administración. La subactividad ya está dentro: no se reparte.
--   · PUNTO MUERTO = fijos / margen medio por caja (con la mezcla de ventas del mes): en cajas (hacia arriba), en euros
--     (fijos / ratio de margen) y por producto. MARGEN DE SEGURIDAD = (vendidas − punto muerto) / vendidas.
--   · CUENTA DE RESULTADOS DE GESTIÓN: ventas − coste variable estándar de lo vendido = margen de contribución;
--     − desviaciones de los costes variables − costes fijos = resultado de gestión.
--   · CONCILIACIÓN con la PyG contable: la diferencia son los fijos y las diferencias de meses anteriores que salen del
--     almacén al bajar (o entran al subir). Se calcula; nunca se ajusta a mano.
--   · AF-75 (corrección): la subactividad se resta en proporción a donde está cada coste fijo del centro (común o
--     directo a un producto). Antes se restaba solo de los comunes: un centro sin comunes no cuadraba.
-- Pruebas: fase 98 (nueva); las fases 95, 96 y 97 siguen con las mismas cifras. Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) La clasificación fijo / variable por cuenta
-- ---------------------------------------------------------------------
create table if not exists erp.expense_behaviour (
  company_id  uuid not null references erp.companies (id) on delete cascade,
  scope       text not null check (scope in ('factory', 'admin')),   -- fábrica · administración y venta
  prefix      text not null check (prefix ~ '^6[0-9]{0,7}$'),          -- una cuenta del grupo 6 o un prefijo («62», «623»…)
  behavior    text not null check (behavior in ('fixed', 'variable')),
  primary key (company_id, scope, prefix)
);
comment on table erp.expense_behaviour is 'Fixed or variable, per expense account (or prefix) and scope (factory / administration and sales), when the company changes the default rule';

alter table erp.expense_behaviour enable row level security;
drop policy if exists read on erp.expense_behaviour;
create policy read on erp.expense_behaviour for select to authenticated using (erp.can_read(company_id));
revoke all on erp.expense_behaviour from anon, public;
revoke insert, update, delete, truncate on erp.expense_behaviour from authenticated;
grant select on erp.expense_behaviour to authenticated;

-- La regla por defecto (AF-77). Gana el prefijo más largo. Las etiquetas, en los dos idiomas, para la pantalla.
create or replace function erp.expense_behaviour_defaults()
returns table (scope text, prefix text, behavior text, label text, label_en text)
language sql immutable set search_path = erp, public as $$
  values
    ('factory', '6',   'variable', 'Otros gastos de fábrica',                      'Other factory costs'),
    ('factory', '60',  'variable', 'Compras de materiales',                        'Purchases of materials'),
    ('factory', '625', 'fixed',    'Primas de seguros',                            'Insurance premiums'),
    ('factory', '628', 'variable', 'Suministros (agua, energía)',                  'Utilities (water, energy)'),
    ('factory', '64',  'fixed',    'Gastos de personal (mano de obra)',            'Staff costs (labour)'),
    ('factory', '68',  'fixed',    'Amortizaciones',                               'Depreciation'),
    ('admin',   '6',   'fixed',    'Gastos de administración y venta',             'Administration and sales costs'),
    ('admin',   '624', 'variable', 'Transportes (portes de venta)',                'Transport (outbound freight)');
$$;
revoke all on function erp.expense_behaviour_defaults() from public, anon;
grant execute on function erp.expense_behaviour_defaults() to authenticated;

-- Fijo o variable de una cuenta (interna): lo que haya cambiado la empresa y, si no, la regla por defecto; gana el
-- prefijo más largo y, a igual largo, lo de la empresa. Las cuentas del parte son prefijos («64», «628», «681»).
create or replace function erp.expense_behaviour_of(p_company uuid, p_scope text, p_account text)
returns text language sql stable security definer set search_path = erp, public as $$
  select x.behavior from (
    select b.prefix, b.behavior, 0 as o from erp.expense_behaviour b
    where b.company_id = p_company and b.scope = p_scope and btrim(p_account) like b.prefix || '%'
    union all
    select d.prefix, d.behavior, 1 from erp.expense_behaviour_defaults() d
    where d.scope = p_scope and btrim(p_account) like d.prefix || '%') x
  order by length(x.prefix) desc, x.o
  limit 1;
$$;
revoke all on function erp.expense_behaviour_of(uuid, text, text) from public, anon, authenticated;

-- El ámbito de un centro: los de fábrica (producción y terminado) y los de fuera (administración y venta)
create or replace function erp.expense_scope(p_kind text)
returns text language sql immutable as $$
  select case when p_kind = 'outside' then 'admin' else 'factory' end;
$$;
revoke all on function erp.expense_scope(text) from public, anon, authenticated;

-- Vuelve a marcar los costes de los meses en borrador con la clasificación de hoy (interna). Los cerrados no cambian.
create or replace function erp.expense_behaviour_apply(p_company uuid)
returns int language plpgsql security definer set search_path = erp, public as $$
declare n int;
begin
  update erp.cost_inputs i
     set behavior = erp.expense_behaviour_of(i.company_id, erp.expense_scope(c.kind), i.account)
    from erp.cost_months m, erp.cost_centers c
   where m.id = i.month_id and c.id = i.center_id and i.company_id = p_company and m.status = 'draft'
     and i.concept <> 'material'
     and i.behavior is distinct from erp.expense_behaviour_of(i.company_id, erp.expense_scope(c.kind), i.account);
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function erp.expense_behaviour_apply(uuid) from public, anon, authenticated;

-- La pantalla «Fijo o variable»: la regla por defecto, lo cambiado por la empresa y las cuentas que usan sus partes
create or replace function erp.expense_behaviour_list(p_company uuid)
returns jsonb
language plpgsql stable security definer set search_path = erp, public as $$
declare v jsonb;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  with keys as (
    select d.scope, d.prefix from erp.expense_behaviour_defaults() d
    union select b.scope, b.prefix from erp.expense_behaviour b where b.company_id = p_company
    union select distinct erp.expense_scope(c.kind), btrim(i.account)
          from erp.cost_inputs i join erp.cost_centers c on c.id = i.center_id
          where i.company_id = p_company and i.concept <> 'material' and c.kind <> 'scrap')
  select jsonb_agg(jsonb_build_object('scope', k.scope, 'prefix', k.prefix,
           'behavior', erp.expense_behaviour_of(p_company, k.scope, k.prefix),
           'default', (select d.behavior from erp.expense_behaviour_defaults() d where d.scope = k.scope and k.prefix like d.prefix || '%'
                       order by length(d.prefix) desc limit 1),
           'changed', exists (select 1 from erp.expense_behaviour b where b.company_id = p_company and b.scope = k.scope and b.prefix = k.prefix),
           'label', coalesce((select d.label from erp.expense_behaviour_defaults() d where d.scope = k.scope and d.prefix = k.prefix),
                             (select g.name from erp.gl_accounts g where g.company_id = p_company and g.account_no like k.prefix || '%'
                              order by length(g.account_no), g.account_no limit 1)),
           'label_en', (select d.label_en from erp.expense_behaviour_defaults() d where d.scope = k.scope and d.prefix = k.prefix),
           'in_use', exists (select 1 from erp.cost_inputs i join erp.cost_centers c on c.id = i.center_id
                             where i.company_id = p_company and btrim(i.account) = k.prefix and erp.expense_scope(c.kind) = k.scope))
           order by k.scope desc, k.prefix)
  into v from keys k;
  return jsonb_build_object('company_id', p_company, 'rows', coalesce(v, '[]'));
end $$;
revoke all on function erp.expense_behaviour_list(uuid) from public, anon;
grant execute on function erp.expense_behaviour_list(uuid) to authenticated;

-- Cambiar la clasificación (escribe quien puede escribir en la empresa):
--   {company_id, rows: [{scope, prefix, behavior}]}; behavior «default» (o vacío) quita el cambio y vuelve a la regla.
-- Después vuelve a marcar los meses en borrador. Devuelve cuántas filas cambió y cuántos costes volvió a marcar.
create or replace function erp.save_expense_behaviour(p jsonb)
returns jsonb
language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid := (p->>'company_id')::uuid; r jsonb; n int := 0; v_scope text; v_prefix text; v_beh text;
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
  end loop;
  return jsonb_build_object('rows', n, 'remarked', erp.expense_behaviour_apply(v_company));
end $$;
revoke all on function erp.save_expense_behaviour(jsonb) from public, anon;
grant execute on function erp.save_expense_behaviour(jsonb) to authenticated;

-- ---------------------------------------------------------------------
-- 2) El parte del mes: cada coste sin «fijo / variable» toma el de su cuenta (fábrica o administración)
-- ---------------------------------------------------------------------
-- v0.75.0: la regla por defecto sale de erp.expense_behaviour_of (AF-77): en administración, la gestoría es fija.
create or replace function erp.save_cost_month(p jsonb)
returns uuid
language plpgsql security definer set search_path = erp, public as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_year int := (p->>'year')::int;
  v_month int := (p->>'month')::int;
  m erp.cost_months; c jsonb; v_center erp.cost_centers; v_prod uuid; i int := 0; v_wq numeric; v_wp numeric; v_beh text;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_year is null or v_month is null or v_month not between 1 and 12 then raise exception 'Choose the year and the month'; end if;
  if not exists (select 1 from erp.fiscal_years where company_id = v_company and year = v_year) then
    raise exception 'Fiscal year % does not exist', v_year;
  end if;
  select * into m from erp.cost_months where company_id = v_company and year = v_year and month = v_month;
  if not found then
    insert into erp.cost_months (company_id, year, month) values (v_company, v_year, v_month) returning * into m;
  elsif m.status <> 'draft' then
    raise exception 'This costing month is closed: reopen it to change it';
  end if;

  if p ? 'inputs' then
    delete from erp.cost_inputs where month_id = m.id;
    for c in select * from jsonb_array_elements(p->'inputs') loop
      i := i + 1;
      select * into v_center from erp.cost_centers where company_id = v_company and code = upper(c->>'center');
      if not found then raise exception 'Unknown cost centre: %', c->>'center'; end if;
      if v_center.kind = 'scrap' then raise exception 'The scrap centre % only shows information: it takes no costs', v_center.code; end if;
      if c->>'concept' = 'material' and v_center.kind <> 'production' then
        raise exception 'Materials go to a production centre (not to %)', v_center.code;
      end if;
      v_prod := null;
      if nullif(c->>'product', '') is not null then
        select id into v_prod from erp.cost_products where company_id = v_company and code = upper(c->>'product');
        if v_prod is null then raise exception 'Unknown product: %', c->>'product'; end if;
      end if;
      v_beh := case when c->>'concept' = 'material' then null
                    else coalesce(nullif(c->>'behavior', ''),
                                  erp.expense_behaviour_of(v_company, erp.expense_scope(v_center.kind), btrim(c->>'account')),
                                  erp.cost_default_behavior(c->>'concept', btrim(c->>'account'))) end;
      if v_beh is not null and v_beh not in ('fixed', 'variable') then raise exception 'A conversion cost is fixed or variable (not %)', v_beh; end if;
      insert into erp.cost_inputs (month_id, company_id, center_id, product_id, account, concept, description, quantity, unit, amount, sort, behavior)
      values (m.id, v_company, v_center.id, v_prod, btrim(c->>'account'), c->>'concept', btrim(c->>'description'),
              (c->>'quantity')::numeric, nullif(c->>'unit', ''), round((c->>'amount')::numeric, 2), i, v_beh);
    end loop;
  end if;

  if p ? 'flows' then
    delete from erp.cost_flows where month_id = m.id;
    for c in select * from jsonb_array_elements(p->'flows') loop
      select * into v_center from erp.cost_centers where company_id = v_company and code = upper(c->>'center');
      if not found or v_center.kind not in ('production', 'finished') then raise exception 'Unknown production centre: %', c->>'center'; end if;
      select id into v_prod from erp.cost_products where company_id = v_company and code = upper(c->>'product');
      if v_prod is null then raise exception 'Unknown product: %', c->>'product'; end if;
      v_wq := coalesce((nullif(c->>'wip_qty', ''))::numeric, 0);
      v_wp := coalesce((nullif(c->>'wip_pct', ''))::numeric, 0);
      if v_wq > 0 and v_center.kind <> 'production' then
        raise exception 'Work in progress stays in a production centre (not in %)', v_center.code;
      end if;
      if v_wq = 0 then v_wp := 0; end if;
      insert into erp.cost_flows (month_id, company_id, center_id, product_id, qty_in, qty_out, qty_scrap, wip_qty, wip_pct)
      values (m.id, v_company, v_center.id, v_prod, (c->>'qty_in')::numeric, (c->>'qty_out')::numeric,
              coalesce((c->>'qty_scrap')::numeric, 0), v_wq, v_wp);
    end loop;
  end if;

  if p ? 'sales' then
    delete from erp.cost_sales where month_id = m.id;
    for c in select * from jsonb_array_elements(p->'sales') loop
      select id into v_prod from erp.cost_products where company_id = v_company and code = upper(c->>'product');
      if v_prod is null then raise exception 'Unknown product: %', c->>'product'; end if;
      insert into erp.cost_sales (month_id, company_id, product_id, boxes) values (m.id, v_company, v_prod, (c->>'boxes')::numeric);
    end loop;
  end if;
  return m.id;
end $$;

-- Los costes de administración que ya estaban marcados con la regla de la capa 3 (la gestoría, «variable») pasan a la
-- regla nueva. Solo los que tenían el valor por defecto de entonces y solo en meses en borrador.
update erp.cost_inputs i
   set behavior = erp.expense_behaviour_of(i.company_id, 'admin', i.account)
  from erp.cost_months m, erp.cost_centers c
 where m.id = i.month_id and c.id = i.center_id and c.kind = 'outside' and m.status = 'draft' and i.concept <> 'material'
   and (i.behavior is null or i.behavior = erp.cost_default_behavior(i.concept, i.account))
   and i.behavior is distinct from erp.expense_behaviour_of(i.company_id, 'admin', i.account);

-- ---------------------------------------------------------------------
-- 3) AF-75 · La subactividad, en proporción a donde está cada coste fijo del centro (común o directo)
-- ---------------------------------------------------------------------
-- Reparto por la base del centro (interna). v0.74.0: la base es el trabajo hecho en el mes (erp.cost_activity) y la
-- conversión que se reparte es la del centro MENOS su subactividad (que no entra en el coste: va a la PyG).
-- v0.75.0 (AF-75): la subactividad se reparte entre los costes fijos comunes y los directos de cada producto según su
-- peso en los fijos del centro; el céntimo que sobre del redondeo, a los comunes (o, si no hay, al mayor directo).
-- Sin fijos directos, todo va a los comunes, como antes: las cifras de las fases 95 a 97 no cambian.
create or replace function erp.cost_allocations(p_month uuid)
returns table (center_id uuid, product_id uuid, materials numeric, conversion numeric)
language sql stable security definer set search_path = erp, public as $$
  with sub as (select s.center_id, s.subactivity from erp.cost_subactivity(p_month) s where s.subactivity <> 0),
  fx as (   -- los costes fijos de cada centro: comunes (product_id nulo) y directos a cada producto
    select i.center_id, i.product_id, sum(i.amount) as fixed
    from erp.cost_inputs i where i.month_id = p_month and i.concept <> 'material' and i.behavior = 'fixed'
    group by i.center_id, i.product_id),
  fx_share as (
    select f.center_id, f.product_id, f.fixed, s.subactivity,
           round(s.subactivity * f.fixed / nullif(sum(f.fixed) over (partition by f.center_id), 0), 2) as s0,
           row_number() over (partition by f.center_id order by (f.product_id is null) desc, f.fixed desc, f.product_id) as rn
    from fx f join sub s on s.center_id = f.center_id),
  sub_split as (   -- lo que se resta en cada sitio; el redondeo, al primero (los comunes, si los hay)
    select x.center_id, x.product_id,
           case when x.rn = 1 then x.subactivity - sum(x.s0) over (partition by x.center_id) + x.s0 else x.s0 end as sub
    from fx_share x),
  pool as (   -- lo que hay que repartir en cada centro: materiales y conversión sin producto (menos su parte de subactividad)
    select i.center_id, sum(i.amount) filter (where i.concept = 'material') as mat,
           sum(i.amount) filter (where i.concept <> 'material')
             - coalesce((select ss.sub from sub_split ss where ss.center_id = i.center_id and ss.product_id is null), 0) as conv
    from erp.cost_inputs i where i.month_id = p_month and i.product_id is null group by i.center_id),
  base as (
    select a.center_id, a.product_id, p.code, a.eu_mat as qm, a.eu_conv as qc
    from erp.cost_activity(p_month) a join erp.cost_products p on p.id = a.product_id),
  shares as (
    select b.center_id, b.product_id, b.code, b.qm, b.qc,
           sum(b.qm) over (partition by b.center_id) as tqm, sum(b.qc) over (partition by b.center_id) as tqc,
           row_number() over (partition by b.center_id order by b.code desc) as rn, pl.mat, pl.conv
    from base b join pool pl on pl.center_id = b.center_id),
  rounded as (
    select s.*, case when s.tqm > 0 then round(coalesce(s.mat, 0) * s.qm / s.tqm, 2) else 0 end as m0,
           case when s.tqc > 0 then round(coalesce(s.conv, 0) * s.qc / s.tqc, 2) else 0 end as c0 from shares s),
  alloc as (
    select r.center_id, r.product_id,
           case when r.rn = 1 then coalesce(r.mat, 0) - coalesce(sum(r.m0) over (partition by r.center_id), 0) + r.m0 else r.m0 end as m,
           case when r.rn = 1 then coalesce(r.conv, 0) - coalesce(sum(r.c0) over (partition by r.center_id), 0) + r.c0 else r.c0 end as c
    from rounded r),
  direct as (   -- lo cargado directamente a un producto (menos su parte de subactividad)
    select i.center_id, i.product_id, sum(i.amount) filter (where i.concept = 'material') as m,
           sum(i.amount) filter (where i.concept <> 'material')
             - coalesce((select ss.sub from sub_split ss where ss.center_id = i.center_id and ss.product_id = i.product_id), 0) as c
    from erp.cost_inputs i where i.month_id = p_month and i.product_id is not null group by i.center_id, i.product_id)
  select x.center_id, x.product_id, sum(coalesce(x.m, 0)), sum(coalesce(x.c, 0))
  from (select * from alloc union all select * from direct) x
  group by x.center_id, x.product_id;
$$;
revoke all on function erp.cost_allocations(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 4) El margen de contribución, el punto muerto y la cuenta de gestión
-- ---------------------------------------------------------------------
-- El coste variable estándar por caja (interno): por producto, cada material de la ficha (norma × precio estándar) y la
-- parte variable de la tasa de cada centro (norma de la base × coste variable por unidad). Los fijos no entran.
create or replace function erp.cost_variable_lines(p_company uuid, p_year int)
returns table (product_id uuid, center_id uuid, kind text, concept text, unit text, norm numeric, price numeric, amount numeric, sort int)
language sql stable security definer set search_path = erp, public as $$
  select s.product_id, s.center_id, case when s.kind = 'material' then 'material' else 'variable' end, s.concept,
         coalesce(s.unit, c.out_unit), s.norm,
         case when s.kind = 'material' then s.std_price else coalesce(r.variable_rate, 0) end,
         round(s.norm * case when s.kind = 'material' then s.std_price else coalesce(r.variable_rate, 0) end, 6), s.sort
  from erp.cost_standards s join erp.cost_centers c on c.id = s.center_id
  left join erp.cost_standard_rates r on r.company_id = s.company_id and r.year = s.year and r.center_id = s.center_id
  where s.company_id = p_company and s.year = p_year;
$$;
revoke all on function erp.cost_variable_lines(uuid, int) from public, anon, authenticated;

-- La pantalla «Margen y punto muerto» de un mes de costes
create or replace function erp.cost_margin(p_month uuid)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare
  m erp.cost_months; c jsonb; v_from date; v_to date;
  v_products jsonb; v_fixed_centers jsonb; v_lines jsonb;
  v_sales numeric; v_cv_sold numeric; v_boxes numeric; v_sell_var numeric; v_margin numeric;
  v_fixed_factory numeric; v_fixed_admin numeric; v_fixed numeric;
  v_mat_real numeric; v_mat_std numeric; v_conv_var_real numeric; v_conv_var_std numeric; v_var_mat numeric; v_var_conv numeric;
  v_result numeric; v_be numeric; v_be_euros numeric; v_be_products jsonb; v_safety numeric; v_avg numeric; v_ratio numeric;
  v_inv numeric; v_wh_var numeric; v_wip_var numeric; v_cv_produced numeric; v_prior numeric; v_acc numeric;
  v_ledger numeric; v_ledger_full numeric; v_has_std boolean;
begin
  select * into m from erp.cost_months where id = p_month;
  if not found or not erp.can_report(m.company_id) then raise exception 'Costing month not found (or no permission)'; end if;
  v_from := make_date(m.year, m.month, 1);
  v_to := (v_from + interval '1 month' - interval '1 day')::date;
  c := erp.cost_month_calc(p_month);
  v_has_std := exists (select 1 from erp.cost_standards s where s.company_id = m.company_id and s.year = m.year);

  -- Por producto: precio, coste variable estándar (con su desglose), margen por caja y ratio, cajas vendidas y margen total
  select jsonb_agg(jsonb_build_object('product', z.code, 'name', z.name, 'name_en', z.name_en, 'price', z.price,
           'variable_cost', z.vc, 'margin', z.price - z.vc,
           'ratio', case when z.price > 0 then round((z.price - z.vc) / z.price * 100, 2) end,
           'sold', z.sold, 'produced', z.produced, 'sales', round(z.price * z.sold, 2),
           'variable_sold', round(z.vc * z.sold, 2), 'margin_total', round(z.price * z.sold, 2) - round(z.vc * z.sold, 2),
           'opening_boxes', z.ob, 'closing_boxes', z.cb,
           'lines', (select jsonb_agg(jsonb_build_object('center', cc.code, 'kind', l.kind, 'concept', l.concept, 'unit', l.unit,
                              'norm', l.norm, 'price', l.price, 'amount', l.amount) order by cc.sort, cc.code, l.kind, l.sort)
                     from erp.cost_variable_lines(m.company_id, m.year) l join erp.cost_centers cc on cc.id = l.center_id
                     where l.product_id = z.id and l.amount <> 0))
           order by z.sort, z.code)
  into v_products
  from (
    select p.id, p.code, p.name, p.name_en, p.sort, coalesce(p.sale_price, 0) as price,
           coalesce((select round(sum(l.amount), 4) from erp.cost_variable_lines(m.company_id, m.year) l where l.product_id = p.id), 0) as vc,
           coalesce((select s.boxes from erp.cost_sales s where s.month_id = m.id and s.product_id = p.id), 0) as sold,
           coalesce((select (x->>'boxes')::numeric from jsonb_array_elements(c->'products') x where x->>'product' = p.code), 0) as produced,
           coalesce((select (w->>'opening_boxes')::numeric from jsonb_array_elements(c->'warehouse') w where w->>'product' = p.code), 0) as ob,
           coalesce((select (w->>'closing_boxes')::numeric from jsonb_array_elements(c->'warehouse') w where w->>'product' = p.code), 0) as cb
    from erp.cost_products p
    where p.company_id = m.company_id
      and (exists (select 1 from erp.cost_standards s where s.product_id = p.id and s.year = m.year)
           or exists (select 1 from erp.cost_sales s where s.month_id = m.id and s.product_id = p.id))) z;

  select coalesce(sum((x->>'sales')::numeric), 0), coalesce(sum((x->>'variable_sold')::numeric), 0), coalesce(sum((x->>'sold')::numeric), 0)
  into v_sales, v_cv_sold, v_boxes from jsonb_array_elements(coalesce(v_products, '[]')) x;

  -- Los costes del mes según su comportamiento: fijos de fábrica (por centro), de administración y venta (fijos y
  -- variables) y los variables reales de fábrica (para las desviaciones)
  select jsonb_agg(jsonb_build_object('center', z.code, 'name', z.name, 'name_en', z.name_en, 'kind', z.kind,
           'fixed', z.fx, 'variable', z.vr) order by z.sort, z.code)
  into v_fixed_centers
  from (select cc.code, cc.name, cc.name_en, cc.kind, cc.sort,
               coalesce(sum(i.amount) filter (where i.concept <> 'material' and coalesce(i.behavior, 'fixed') = 'fixed'), 0) as fx,
               coalesce(sum(i.amount) filter (where i.concept <> 'material' and i.behavior = 'variable'), 0) as vr
        from erp.cost_centers cc join erp.cost_inputs i on i.center_id = cc.id and i.month_id = m.id
        where cc.kind in ('production', 'finished', 'outside')
        group by cc.code, cc.name, cc.name_en, cc.kind, cc.sort) z;
  select coalesce(sum((x->>'fixed')::numeric) filter (where x->>'kind' <> 'outside'), 0),
         coalesce(sum((x->>'fixed')::numeric) filter (where x->>'kind' = 'outside'), 0),
         coalesce(sum((x->>'variable')::numeric) filter (where x->>'kind' = 'outside'), 0),
         coalesce(sum((x->>'variable')::numeric) filter (where x->>'kind' <> 'outside'), 0)
  into v_fixed_factory, v_fixed_admin, v_sell_var, v_conv_var_real from jsonb_array_elements(coalesce(v_fixed_centers, '[]')) x;
  v_fixed := v_fixed_factory + v_fixed_admin;

  -- Las desviaciones de los costes variables (el estándar, sobre el trabajo hecho en el mes, como en la capa 3):
  --   materiales: real − norma × trabajo del mes × precio estándar (precio + cantidad de la capa 3);
  --   conversión variable: real − coste variable por unidad × actividad real.
  -- Los fijos no tienen desviación aquí: van enteros, con su subactividad dentro.
  select coalesce(sum(i.amount), 0) into v_mat_real from erp.cost_inputs i where i.month_id = m.id and i.concept = 'material';
  select coalesce(sum((l->>'standard')::numeric), 0) into v_mat_std
  from jsonb_array_elements(coalesce(c#>'{variances,lines}', '[]')) l where l->>'type' = 'price';
  select coalesce(sum(a.eu_conv * coalesce(r.variable_rate, 0)), 0) into v_conv_var_std
  from erp.cost_activity(p_month) a left join erp.cost_standard_rates r on r.company_id = m.company_id and r.year = m.year and r.center_id = a.center_id;
  v_conv_var_std := round(v_conv_var_std, 2);
  v_var_mat := v_mat_real - v_mat_std;
  v_var_conv := v_conv_var_real - v_conv_var_std;

  -- La cuenta de resultados de gestión
  v_margin := v_sales - v_cv_sold - v_sell_var;
  v_result := v_margin - v_var_mat - v_var_conv - v_fixed;

  -- El punto muerto con la mezcla del mes (en cajas, hacia arriba; en euros; por producto) y el margen de seguridad
  if v_margin > 0 and v_boxes > 0 then
    v_avg := v_margin / v_boxes;
    v_ratio := v_margin / nullif(v_sales, 0);
    v_be := v_fixed * v_boxes / v_margin;
    v_be_euros := round(v_fixed * v_sales / v_margin, 2);
    v_safety := round((v_boxes - v_be) / v_boxes * 100, 2);
    select jsonb_agg(jsonb_build_object('product', x->>'product', 'mix', round((x->>'sold')::numeric / v_boxes * 100, 2),
             'boxes', round(v_be * (x->>'sold')::numeric / v_boxes, 2)) order by t.o)
    into v_be_products from jsonb_array_elements(v_products) with ordinality t(x, o) where (x->>'sold')::numeric > 0;
  end if;

  -- La conciliación con la PyG contable. El almacén (cajas y producción en curso) cambia a coste completo; la parte
  -- de coste variable estándar ya está en la cuenta de gestión (por las cajas que salen o entran y por lo que traía
  -- o deja la producción en curso); el resto son fijos y diferencias de otros meses.
  v_inv := coalesce((select sum((w->>'opening_value')::numeric - (w->>'closing_value')::numeric) from jsonb_array_elements(c->'warehouse') w), 0)
         + coalesce((c#>>'{totals,wip_opening}')::numeric, 0) - coalesce((c#>>'{totals,wip_closing}')::numeric, 0);
  select coalesce(sum(round((x->>'variable_cost')::numeric * ((x->>'opening_boxes')::numeric - (x->>'closing_boxes')::numeric), 2)), 0),
         coalesce(sum(round((x->>'variable_cost')::numeric * (x->>'produced')::numeric, 2)), 0)
  into v_wh_var, v_cv_produced from jsonb_array_elements(coalesce(v_products, '[]')) x;
  v_wip_var := v_cv_produced - (v_mat_std + v_conv_var_std);   -- lo producido a estándar − el trabajo del mes a estándar
  v_prior := v_inv - v_wh_var - v_wip_var;
  v_acc := v_result - v_prior;
  -- La PyG del libro: grupos 6 y 7 del mes sin la variación de existencias (71), que se cuenta con el almacén
  select coalesce(sum(l.credit - l.debit) filter (where g.account_no not like '71%'), 0), coalesce(sum(l.credit - l.debit), 0)
  into v_ledger, v_ledger_full
  from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
  where e.company_id = m.company_id and e.status = 'posted' and e.entry_type = 'normal'
    and e.posting_date between v_from and v_to and (g.account_no like '6%' or g.account_no like '7%');

  return jsonb_build_object(
    'month', c->'month', 'has_standard', v_has_std,
    'products', coalesce(v_products, '[]'),
    'centers', coalesce(v_fixed_centers, '[]'),
    'totals', jsonb_build_object('sales', v_sales, 'variable_sold', v_cv_sold, 'selling_variable', v_sell_var,
               'margin', v_margin, 'boxes', v_boxes, 'ratio', round(v_ratio * 100, 2), 'average_margin', round(v_avg, 4),
               'fixed_factory', v_fixed_factory, 'fixed_admin', v_fixed_admin, 'fixed', v_fixed,
               'subactivity', coalesce((c#>>'{totals,subactivity}')::numeric, 0)),
    'break_even', case when v_be is null then null else jsonb_build_object(
               'exact', round(v_be, 2), 'boxes', ceil(v_be), 'euros', v_be_euros, 'products', coalesce(v_be_products, '[]'),
               'safety_pct', v_safety, 'safety_boxes', round(v_boxes - v_be, 2)) end,
    'management', jsonb_build_object('sales', v_sales, 'variable_sold', v_cv_sold, 'selling_variable', v_sell_var,
               'margin', v_margin, 'variances', v_var_mat + v_var_conv, 'variance_materials', v_var_mat,
               'variance_conversion', v_var_conv, 'fixed', v_fixed, 'result', v_result),
    'reconciliation', jsonb_build_object('management', v_result, 'inventory_change', v_inv,
               'warehouse_variable', v_wh_var, 'wip_variable', v_wip_var, 'fixed_prior', v_prior,
               'difference', -v_prior, 'accounting', v_acc,
               'ledger_before_inventory', v_ledger, 'ledger', v_ledger - v_inv, 'posted', v_ledger_full,
               'closed', m.status = 'closed', 'check', v_acc - (v_ledger - v_inv),
               'standard_work', v_mat_std + v_conv_var_std, 'standard_produced', v_cv_produced),
    'previous_closed', c#>'{month,previous_closed}');
end $$;
revoke all on function erp.cost_margin(uuid) from public, anon;
grant execute on function erp.cost_margin(uuid) to authenticated;
