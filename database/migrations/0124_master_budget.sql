-- =====================================================================
-- 0124 · v0.85.0 · COSTES XI: presupuesto maestro (flexible, tesorería y circulante previsto) (ADR 0096)
-- ---------------------------------------------------------------------
-- Diseño v0.85.0 (17-12-2026). Completa el presupuesto de la capa 5 (0115, ADR 0087) y deja los datos preparados para
-- el pronóstico del cierre de mes (v0.86, AF-82). Criterios de Control (AF-115): el flexible es gestión, sin norma
-- contable; plazos de pago, art. 4 Ley 3/2004; Seguridad Social, art. 56.1 RD 1415/2004; IGIC e IRPF trimestrales.
--   · PRESUPUESTO FLEXIBLE (erp.budget_flexible): precio y coste variable estándar presupuestados × cajas reales; los
--     fijos no cambian. Estático − flexible = volumen + mezcla; flexible − real = precio, costes y fijos. Cuadra con
--     erp.budget_vs_actual (ADR 0087): lo devuelve en check (0).
--   · PRESUPUESTO DE TESORERÍA: reglas de cobro y pago por empresa (erp.budget_cash_rules; lo que no se guarda sale de
--     erp.budget_cash_rule_defaults) y las líneas de caja del presupuesto APROBADO (erp.budget_cash_lines): cada importe
--     con su mes de devengo, su cuenta y su fecha de cobro o pago. Es la base del pronóstico de la v0.86.
--       ventas, compras y suministros: lo de cada mes se factura a mitad de mes (día 15) y se cobra o paga a N días;
--       gestoría y seguro, en el mes; neto de la nómina, a fin de mes; Seguridad Social, el último día del mes
--       siguiente; IGIC (repercutido − soportado) e IRPF, el día 20 del mes siguiente al trimestre.
--       La amortización no es salida de caja: no tiene línea.
--       La 64 presupuestada se divide en 640 (bruto) y 642 (Seguridad Social de la empresa); del bruto salen la
--       Seguridad Social del trabajador y el IRPF con los porcentajes del caso. Son supuestos de presupuesto.
--   · erp.budget_cash (los meses, con los impuestos marcados) y erp.budget_working_capital (clientes, proveedores,
--     acreedores, Hacienda, Seguridad Social y tesorería a una fecha). Una tesorería negativa sale como NECESIDAD DE
--     FINANCIACIÓN (una deuda), nunca como una 57 negativa. Las existencias se suponen constantes.
--   · No incluye los pagos fraccionados del Impuesto sobre Sociedades (AF-54) ni préstamos (el caso no tiene).
--   · El caso «Salsas Laurisilva»: los supuestos del §3.2 y 20.000 € de tesorería a 1 de julio de 2026. Las empresas
--     del caso que ya existen los reciben al ejecutar la migración.
-- Pruebas: fase 108; las fases 95 a 107 no cambian. Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Tablas
-- ---------------------------------------------------------------------
-- La tesorería de partida del presupuesto de tesorería (no forma parte de lo aprobado: se puede cambiar siempre)
alter table erp.budgets add column if not exists cash_opening_date date;
alter table erp.budgets add column if not exists cash_opening numeric(14,2);

-- Las reglas de cobro y pago de la empresa (solo las que se han guardado; el resto, por defecto)
create table if not exists erp.budget_cash_rules (
  company_id  uuid not null references erp.companies (id) on delete cascade,
  concept     text not null check (concept in ('sales', 'purchases_food', 'purchases_packaging', 'purchases_other',
                'utilities', 'services', 'insurance', 'payroll_net', 'ss_employer', 'ss_worker', 'irpf', 'igic')),
  days        int  check (days between 0 and 365),            -- plazo en días (cobros y pagos «a N días»)
  pay_day     int  check (pay_day between 1 and 31),          -- trimestrales: día del mes siguiente al trimestre
  rate        numeric(8,5) not null default 0 check (rate between 0 and 100),   -- IGIC (%) o, en la nómina, % sobre el bruto
  materials   text[] not null default '{}',                   -- compras: los materiales de la ficha que van con esta regla
  updated_at  timestamptz not null default now(),
  primary key (company_id, concept)
);
comment on table erp.budget_cash_rules is 'Cash budget: when each budget concept is collected or paid, and its IGIC (or payroll) rate';

-- Las líneas de caja del presupuesto aprobado
create table if not exists erp.budget_cash_lines (
  id            uuid primary key default gen_random_uuid(),
  budget_id     uuid not null references erp.budgets (id) on delete cascade,
  company_id    uuid not null references erp.companies (id) on delete cascade,
  accrual_month int  not null check (accrual_month between 1 and 12),   -- mes de devengo (del año del presupuesto)
  concept       text not null,
  account       text not null check (account ~ '^[0-9]{1,8}$'),
  amount        numeric(14,2) not null,
  cash_date     date not null,                                          -- fecha de cobro o pago
  kind          text not null check (kind in ('collection', 'payment')),
  party         text not null check (party in ('customers', 'suppliers', 'creditors', 'staff', 'social_security', 'tax_igic', 'tax_irpf'))
);
comment on table erp.budget_cash_lines is 'Cash budget lines of an approved budget: accrual month, account, amount and collection or payment date';
create index if not exists budget_cash_lines_budget on erp.budget_cash_lines (budget_id, cash_date);
create index if not exists budget_cash_lines_company on erp.budget_cash_lines (company_id);

do $$ declare t text; begin
  foreach t in array array['budget_cash_rules', 'budget_cash_lines'] loop
    execute format('alter table erp.%I enable row level security', t);
    execute format('drop policy if exists read on erp.%I', t);
    execute format('create policy read on erp.%I for select to authenticated using (erp.can_read(company_id))', t);
    execute format('revoke all on erp.%I from anon, public', t);
    execute format('revoke insert, update, delete, truncate on erp.%I from authenticated', t);
    execute format('grant select on erp.%I to authenticated', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 2) Las reglas y el calendario (las mismas reglas que frontend/src/budgetCash.js)
-- ---------------------------------------------------------------------
-- Las reglas por defecto (los supuestos del caso, §2.2 y §2.3 del diseño). pay_rule:
--   days → día 15 del mes + N días · month_end → último día del mes · next_month → último día del mes siguiente ·
--   quarter → día pay_day del mes siguiente al trimestre.
-- rate: IGIC (%) en ventas y compras; en la nómina, % sobre el bruto (642 de la empresa, Seguridad Social del
-- trabajador e IRPF). AF-68: el IGIC de las ventas de salsas sigue pendiente; aquí es un parámetro al 7 %.
create or replace function erp.budget_cash_rule_defaults()
returns table (concept text, sort int, pay_rule text, days int, pay_day int, rate numeric, account text, party text, kind text)
language sql immutable set search_path = erp, public as $$
  values
    ('sales',               1,  'days',       30,        null::int, 7.0,      '701',  'customers',       'collection'),
    ('purchases_food',      2,  'days',       60,        null,      0.0,      '601',  'suppliers',       'payment'),
    ('purchases_packaging', 3,  'days',       60,        null,      7.0,      '602',  'suppliers',       'payment'),
    ('purchases_other',     4,  'days',       60,        null,      7.0,      '601',  'suppliers',       'payment'),
    ('utilities',           5,  'days',       30,        null,      7.0,      '628',  'creditors',       'payment'),
    ('services',            6,  'days',       0,         null,      7.0,      '623',  'creditors',       'payment'),
    ('insurance',           7,  'days',       0,         null,      0.0,      '625',  'creditors',       'payment'),
    ('payroll_net',         8,  'month_end',  null::int, null,      0.0,      '640',  'staff',           'payment'),
    ('ss_employer',         9,  'next_month', null,      null,      32.03125, '642',  'social_security', 'payment'),
    ('ss_worker',           10, 'next_month', null,      null,      6.5,      '476',  'social_security', 'payment'),
    ('irpf',                11, 'quarter',    null,      20,        8.0,      '4751', 'tax_irpf',        'payment'),
    ('igic',                12, 'quarter',    null,      20,        0.0,      '4750', 'tax_igic',        'payment');
$$;
revoke all on function erp.budget_cash_rule_defaults() from public, anon;
grant execute on function erp.budget_cash_rule_defaults() to authenticated;

-- Las reglas de una empresa: las guardadas sobre las de por defecto (interna)
create or replace function erp.budget_cash_rules_of(p_company uuid)
returns table (concept text, sort int, pay_rule text, days int, pay_day int, rate numeric, account text, party text, kind text,
               materials text[], saved boolean)
language sql stable security definer set search_path = erp, public as $$
  select d.concept, d.sort, d.pay_rule,
         case when d.pay_rule = 'days' then coalesce(r.days, d.days) end,
         case when d.pay_rule = 'quarter' then coalesce(r.pay_day, d.pay_day) end,
         coalesce(r.rate, d.rate), d.account, d.party, d.kind, coalesce(r.materials, '{}'), r.company_id is not null
  from erp.budget_cash_rule_defaults() d
  left join erp.budget_cash_rules r on r.company_id = p_company and r.concept = d.concept;
$$;
revoke all on function erp.budget_cash_rules_of(uuid) from public, anon, authenticated;

-- La fecha de cobro o pago de lo devengado en un mes
create or replace function erp.budget_cash_date(p_year int, p_month int, p_rule text, p_days int default null, p_pay_day int default null)
returns date language sql immutable set search_path = erp, public as $$
  select case p_rule
    when 'days'       then make_date(p_year, p_month, 15) + coalesce(p_days, 0)
    when 'month_end'  then (make_date(p_year, p_month, 1) + interval '1 month' - interval '1 day')::date
    when 'next_month' then (make_date(p_year, p_month, 1) + interval '2 month' - interval '1 day')::date
    when 'quarter'    then (select q + least(coalesce(p_pay_day, 20), extract(day from q + interval '1 month' - interval '1 day')::int) - 1
                            from (select (make_date(p_year, ((p_month - 1) / 3) * 3 + 1, 1) + interval '3 month')::date as q) x)
  end;
$$;
revoke all on function erp.budget_cash_date(int, int, text, int, int) from public, anon;
grant execute on function erp.budget_cash_date(int, int, text, int, int) to authenticated;

-- La fila del presupuesto de tesorería en la que se enseña cada concepto
create or replace function erp.budget_cash_row(p_concept text)
returns text language sql immutable set search_path = erp, public as $$
  select case
    when p_concept = 'sales' then 'customers'
    when p_concept like 'purchases%' then 'suppliers'
    when p_concept in ('services', 'insurance') then 'services'
    when p_concept like 'ss_%' then 'social_security'
    else p_concept end;
$$;
revoke all on function erp.budget_cash_row(text) from public, anon;
grant execute on function erp.budget_cash_row(text) to authenticated;

-- ---------------------------------------------------------------------
-- 3) Las líneas de caja, generadas desde el presupuesto aprobado
-- ---------------------------------------------------------------------
-- Borra y vuelve a escribir las líneas de un presupuesto (interna). En borrador no tiene líneas. Producción = ventas
-- (existencias constantes): los materiales y los suministros son las cajas presupuestadas × la ficha de costo.
create or replace function erp.budget_cash_build(p_budget uuid)
returns int
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare b erp.budgets; n int;
begin
  select * into b from erp.budgets where id = p_budget;
  if not found then return 0; end if;
  delete from erp.budget_cash_lines where budget_id = b.id;
  if b.status <> 'approved' then return 0; end if;

  -- Ventas, compras, suministros, gestoría y seguro: el importe sin impuestos y su IGIC, en la misma fecha
  insert into erp.budget_cash_lines (budget_id, company_id, accrual_month, concept, account, amount, cash_date, kind, party)
  with r as (select * from erp.budget_cash_rules_of(b.company_id)),
  base as (
    select l.month, 'sales'::text as concept, null::text as account, sum(l.sales) as amount
    from erp.budget_sales_lines(b.id) l group by l.month
    union all
    select s.month, x.concept, null, round(sum(s.boxes * v.amount), 2)
    from erp.budget_sales s
    join erp.cost_variable_lines(b.company_id, b.year) v on v.product_id = s.product_id
    cross join lateral (select case when v.kind = 'material' then coalesce(
        (select r.concept from r where r.concept in ('purchases_food', 'purchases_packaging') and v.concept = any (r.materials)
         order by r.sort limit 1), 'purchases_other') else 'utilities' end as concept) x
    where s.budget_id = b.id
    group by s.month, x.concept
    union all
    select f.month, case when f.account like '625%' then 'insurance' else 'services' end, f.account, sum(f.amount)
    from erp.budget_fixed f
    where f.budget_id = b.id and f.account not like '64%' and f.account not like '68%'
    group by 1, 2, 3),
  dated as (
    select base.month, base.concept, coalesce(base.account, r.account) as account, base.amount, r.rate, r.kind, r.party,
           erp.budget_cash_date(b.year, base.month, r.pay_rule, r.days, r.pay_day) as cash_date
    from base join r on r.concept = base.concept)
  select b.id, b.company_id, d.month, d.concept, d.account, d.amount, d.cash_date, d.kind, d.party
  from dated d where d.amount <> 0
  union all
  select b.id, b.company_id, d.month, d.concept, case when d.concept = 'sales' then '477' else '472' end,
         round(d.amount * d.rate / 100, 2), d.cash_date, d.kind, d.party
  from dated d where d.amount <> 0 and d.rate > 0 and round(d.amount * d.rate / 100, 2) <> 0;

  -- La nómina: la 64 presupuestada = 640 (bruto) + 642 (Seguridad Social de la empresa); del bruto salen la Seguridad
  -- Social del trabajador y el IRPF; el resto es el neto. Cada parte con su fecha.
  insert into erp.budget_cash_lines (budget_id, company_id, accrual_month, concept, account, amount, cash_date, kind, party)
  with r as (select * from erp.budget_cash_rules_of(b.company_id)),
  pay as (select f.month, sum(f.amount) as total from erp.budget_fixed f where f.budget_id = b.id and f.account like '64%' group by f.month),
  g as (select p.month, p.total, round(p.total / (1 + (select rate from r where concept = 'ss_employer') / 100), 2) as gross from pay p),
  parts as (select g.month, g.total - g.gross as employer, g.gross,
                   round(g.gross * (select rate from r where concept = 'ss_worker') / 100, 2) as worker,
                   round(g.gross * (select rate from r where concept = 'irpf') / 100, 2) as irpf
            from g),
  x as (select p.month, v.concept, v.amount from parts p
        cross join lateral (values ('payroll_net', p.gross - p.worker - p.irpf), ('ss_employer', p.employer),
                                   ('ss_worker', p.worker), ('irpf', p.irpf)) v(concept, amount))
  select b.id, b.company_id, x.month, x.concept, r.account, x.amount,
         erp.budget_cash_date(b.year, x.month, r.pay_rule, r.days, r.pay_day), r.kind, r.party
  from x join r on r.concept = x.concept where x.amount <> 0;

  -- El IGIC del mes (repercutido − soportado), que se paga con la liquidación del trimestre
  insert into erp.budget_cash_lines (budget_id, company_id, accrual_month, concept, account, amount, cash_date, kind, party)
  select b.id, b.company_id, l.accrual_month, 'igic', r.account,
         sum(case when l.account = '477' then l.amount else -l.amount end),
         erp.budget_cash_date(b.year, l.accrual_month, r.pay_rule, r.days, r.pay_day), r.kind, r.party
  from erp.budget_cash_lines l
  join erp.budget_cash_rules_of(b.company_id) r on r.concept = 'igic'
  where l.budget_id = b.id and l.account in ('477', '472')
  group by l.accrual_month, r.account, r.pay_rule, r.days, r.pay_day, r.kind, r.party
  having sum(case when l.account = '477' then l.amount else -l.amount end) <> 0;

  select count(*) into n from erp.budget_cash_lines where budget_id = b.id;
  return n;
end $$;
revoke all on function erp.budget_cash_build(uuid) from public, anon, authenticated;

-- Las líneas siguen a la ficha de costo: si cambia la ficha del año de un presupuesto aprobado, se rehacen
create or replace function erp.budget_cash_follow_standards()
returns trigger language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid := coalesce(new.company_id, old.company_id); v_year int := coalesce(new.year, old.year); v_id uuid;
begin
  if coalesce(current_setting('erp.deleting_company', true), 'off') = 'on' then return null; end if;
  for v_id in select id from erp.budgets where company_id = v_company and year = v_year and status = 'approved' loop
    perform erp.budget_cash_build(v_id);
  end loop;
  return null;
end $$;
revoke all on function erp.budget_cash_follow_standards() from public, anon, authenticated;
drop trigger if exists budget_cash_follow on erp.cost_standards;
create trigger budget_cash_follow after insert or update or delete on erp.cost_standards
  for each row execute function erp.budget_cash_follow_standards();
drop trigger if exists budget_cash_follow on erp.cost_standard_rates;
create trigger budget_cash_follow after insert or update or delete on erp.cost_standard_rates
  for each row execute function erp.budget_cash_follow_standards();

-- Aprobar el presupuesto o volverlo a borrador: {budget_id, status: approved | draft}
-- v0.85.0: al aprobar se generan las líneas de caja; al volver a borrador se quitan.
create or replace function erp.set_budget_status(p jsonb)
returns jsonb
language plpgsql security definer set search_path = erp, public as $$
declare b erp.budgets; v_status text := p->>'status'; n int;
begin
  select * into b from erp.budgets where id = (p->>'budget_id')::uuid;
  if not found or not erp.can_write(b.company_id) then raise exception 'No permission to write in this company'; end if;
  if v_status not in ('draft', 'approved') then raise exception 'A budget is draft or approved (not %)', v_status; end if;
  if v_status = 'approved' and not exists (select 1 from erp.budget_sales s where s.budget_id = b.id and s.boxes > 0) then
    raise exception 'The budget has no sales: fill in the boxes before approving it';
  end if;
  update erp.budgets set status = v_status, approved_at = case when v_status = 'approved' then now() end where id = b.id;
  n := erp.budget_cash_build(b.id);
  return jsonb_build_object('budget_id', b.id, 'status', v_status, 'cash_lines', n);
end $$;
revoke all on function erp.set_budget_status(jsonb) from public, anon;
grant execute on function erp.set_budget_status(jsonb) to authenticated;

-- ---------------------------------------------------------------------
-- 4) Guardar las reglas y la tesorería de partida
-- ---------------------------------------------------------------------
-- {company_id, rules: [{concept, days, pay_day, rate, materials}]}. Lo que no se manda no cambia. Rehace las líneas de
-- los presupuestos aprobados de la empresa.
create or replace function erp.save_budget_cash_rules(p jsonb)
returns jsonb
language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid := (p->>'company_id')::uuid; c jsonb; d record; v_days int; v_day int; v_rate numeric; v_mat text[]; n int := 0; v_id uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  for c in select * from jsonb_array_elements(coalesce(p->'rules', '[]'::jsonb)) loop
    select * into d from erp.budget_cash_rules_of(v_company) r where r.concept = c->>'concept';
    if not found then raise exception 'Unknown cash rule: %', c->>'concept'; end if;
    v_days := case when d.pay_rule = 'days' then coalesce((c->>'days')::int, d.days) end;
    v_day  := case when d.pay_rule = 'quarter' then coalesce((c->>'pay_day')::int, d.pay_day) end;
    v_rate := coalesce((c->>'rate')::numeric, d.rate);
    if v_days is not null and v_days not between 0 and 365 then raise exception 'Cash rule %: the days go from 0 to 365 (not %)', d.concept, v_days; end if;
    if v_day is not null and v_day not between 1 and 31 then raise exception 'Cash rule %: the payment day goes from 1 to 31 (not %)', d.concept, v_day; end if;
    if v_rate not between 0 and 100 then raise exception 'Cash rule %: the rate goes from 0 to 100 (not %)', d.concept, v_rate; end if;
    v_mat := case when d.concept in ('purchases_food', 'purchases_packaging')
                  then coalesce((select array_agg(distinct btrim(x)) from jsonb_array_elements_text(c->'materials') x where btrim(x) <> ''), d.materials)
                  else '{}' end;
    insert into erp.budget_cash_rules (company_id, concept, days, pay_day, rate, materials)
    values (v_company, d.concept, v_days, v_day, v_rate, coalesce(v_mat, '{}'))
    on conflict (company_id, concept) do update set days = excluded.days, pay_day = excluded.pay_day, rate = excluded.rate,
      materials = excluded.materials, updated_at = now();
    n := n + 1;
  end loop;
  for v_id in select id from erp.budgets where company_id = v_company and status = 'approved' loop
    perform erp.budget_cash_build(v_id);
  end loop;
  return jsonb_build_object('rules', n);
end $$;
revoke all on function erp.save_budget_cash_rules(jsonb) from public, anon;
grant execute on function erp.save_budget_cash_rules(jsonb) to authenticated;

-- {budget_id, date, amount}: la tesorería de partida del presupuesto de tesorería (puede ser negativa: un descubierto)
create or replace function erp.save_budget_cash_opening(p jsonb)
returns jsonb
language plpgsql security definer set search_path = erp, public as $$
declare b erp.budgets; v_date date; v_amount numeric;
begin
  select * into b from erp.budgets where id = (p->>'budget_id')::uuid;
  if not found or not erp.can_write(b.company_id) then raise exception 'No permission to write in this company'; end if;
  begin
    v_date := (p->>'date')::date;
    v_amount := round((p->>'amount')::numeric, 2);
  exception when others then
    raise exception 'Write the date and the starting cash';
  end;
  if v_date is null or v_amount is null then raise exception 'Write the date and the starting cash'; end if;
  if extract(year from v_date)::int not in (b.year, b.year + 1) then
    raise exception 'The starting date must be in % (the budget year)', b.year;
  end if;
  update erp.budgets set cash_opening_date = v_date, cash_opening = v_amount where id = b.id;
  return jsonb_build_object('budget_id', b.id, 'date', v_date, 'amount', v_amount);
end $$;
revoke all on function erp.save_budget_cash_opening(jsonb) from public, anon;
grant execute on function erp.save_budget_cash_opening(jsonb) to authenticated;

-- ---------------------------------------------------------------------
-- 5) El presupuesto flexible (§2.1)
-- ---------------------------------------------------------------------
-- De un mes de costes: el estático (el presupuesto), el flexible (precio y coste variable estándar presupuestados ×
-- cajas reales; los fijos del presupuesto) y lo real (la cuenta de gestión). El puente:
--   estático − flexible = volumen + mezcla; flexible − real = precio + costes + fijos.
-- Positivo = se ganó menos (desfavorable), como en la tabla del diseño. Cuadra con erp.budget_vs_actual (check = 0).
create or replace function erp.budget_flexible(p_month uuid)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare m erp.cost_months; b erp.budgets; v jsonb; v_products jsonb; v_fs numeric; v_fv numeric; v_fb numeric;
  s jsonb; a jsonb; pt jsonb; v_fm numeric; v_fr numeric; v_sf numeric; v_fr_real numeric;
begin
  select * into m from erp.cost_months where id = p_month;
  if not found or not erp.can_report(m.company_id) then raise exception 'Costing month not found (or no permission)'; end if;
  select * into b from erp.budgets where company_id = m.company_id and year = m.year;
  if not found then
    return jsonb_build_object('has_budget', false, 'month', jsonb_build_object('year', m.year, 'month', m.month, 'status', m.status));
  end if;
  v := erp.budget_month_variance(b.id, p_month);
  s := v->'budget'; a := v->'actual'; pt := v->'partition';

  select jsonb_agg(jsonb_build_object('product', x->>'product', 'name', x->>'name', 'name_en', x->>'name_en',
           'budget_boxes', (x->>'budget_boxes')::numeric, 'actual_boxes', (x->>'actual_boxes')::numeric,
           'budget_price', (x->>'budget_price')::numeric, 'variable_cost', (x->>'variable_cost')::numeric,
           'sales', round((x->>'actual_boxes')::numeric * (x->>'budget_price')::numeric, 2),
           'variable', round((x->>'actual_boxes')::numeric * (x->>'variable_cost')::numeric, 2)) order by o),
         coalesce(sum(round((x->>'actual_boxes')::numeric * (x->>'budget_price')::numeric, 2)), 0),
         coalesce(sum(round((x->>'actual_boxes')::numeric * (x->>'variable_cost')::numeric, 2)), 0),
         coalesce(sum((x->>'actual_boxes')::numeric), 0)
  into v_products, v_fs, v_fv, v_fb
  from jsonb_array_elements(v->'products') with ordinality t(x, o);
  v_fm := v_fs - v_fv;
  v_fr := v_fm - (s->>'fixed')::numeric;
  v_sf := (s->>'result')::numeric - v_fr;               -- estático − flexible
  v_fr_real := v_fr - (a->>'result')::numeric;          -- flexible − real

  return jsonb_build_object('has_budget', true, 'month', m.month, 'year', m.year, 'status', m.status,
    'budget_info', jsonb_build_object('id', b.id, 'year', b.year, 'status', b.status),
    'static', jsonb_build_object('boxes', (s->>'boxes')::numeric, 'sales', (s->>'sales')::numeric, 'variable', (s->>'variable')::numeric,
              'margin', (s->>'margin')::numeric, 'variances', 0, 'fixed', (s->>'fixed')::numeric, 'result', (s->>'result')::numeric),
    'flexible', jsonb_build_object('boxes', v_fb, 'sales', v_fs, 'variable', v_fv, 'margin', v_fm, 'variances', 0,
              'fixed', (s->>'fixed')::numeric, 'result', v_fr),
    'actual', jsonb_build_object('boxes', (a->>'boxes')::numeric, 'sales', (a->>'sales')::numeric, 'variable', (a->>'variable')::numeric,
              'margin', (a->>'margin')::numeric, 'variances', (a->>'variances')::numeric, 'fixed', (a->>'fixed')::numeric,
              'result', (a->>'result')::numeric),
    'bridge', jsonb_build_object(
              'static_flexible', v_sf, 'volume', -(pt->>'volume')::numeric, 'mix', -(pt->>'mix')::numeric,
              'flexible_actual', v_fr_real, 'price', -(pt->>'price')::numeric, 'costs', -(pt->>'costs')::numeric,
              'fixed', -(pt->>'fixed')::numeric,
              'total', (s->>'result')::numeric - (a->>'result')::numeric,
              'check', (v_sf - (-(pt->>'volume')::numeric - (pt->>'mix')::numeric))
                     + (v_fr_real - (-(pt->>'price')::numeric - (pt->>'costs')::numeric - (pt->>'fixed')::numeric))),
    'products', coalesce(v_products, '[]'));
end $$;
revoke all on function erp.budget_flexible(uuid) from public, anon;
grant execute on function erp.budget_flexible(uuid) to authenticated;

-- ---------------------------------------------------------------------
-- 6) El presupuesto de tesorería (§3.3)
-- ---------------------------------------------------------------------
-- La tesorería a una fecha (interna): la de partida + los cobros − los pagos desde su fecha hasta p_date (incluida)
create or replace function erp.budget_cash_at(p_budget uuid, p_date date)
returns numeric language sql stable security definer set search_path = erp, public as $$
  select coalesce(b.cash_opening, 0) + coalesce((select sum(case when l.kind = 'collection' then l.amount else -l.amount end)
           from erp.budget_cash_lines l where l.budget_id = b.id and l.cash_date >= b.cash_opening_date and l.cash_date <= p_date), 0)
  from erp.budgets b where b.id = p_budget;
$$;
revoke all on function erp.budget_cash_at(uuid, date) from public, anon, authenticated;

-- Los meses de p_from a p_to (por defecto, tres meses desde la tesorería de partida): cobros y pagos por fila, el saldo
-- del mes y la tesorería final. Si la tesorería sale negativa, es una necesidad de financiación. Los meses con
-- impuestos llevan su texto (taxes). También devuelve las reglas para editarlas y la amortización (no sale de caja).
create or replace function erp.budget_cash(p_budget uuid, p_from date default null, p_to date default null)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare b erp.budgets; v_from date; v_to date; v_open numeric; v_months jsonb; v_rules jsonb; v_materials jsonb; v_dep jsonb;
  v_c numeric; v_p numeric;
begin
  select * into b from erp.budgets where id = p_budget;
  if not found or not erp.can_read(b.company_id) then raise exception 'Budget not found (or no permission)'; end if;
  v_from := coalesce(p_from, b.cash_opening_date, make_date(b.year, 1, 1));
  v_to := coalesce(p_to, (date_trunc('month', v_from) + interval '3 month' - interval '1 day')::date);
  if v_to < v_from then raise exception 'The end date is before the start date'; end if;
  if v_to > v_from + interval '24 month' then raise exception 'Choose at most 24 months'; end if;
  if b.cash_opening_date is not null and v_from < b.cash_opening_date then
    raise exception 'The cash budget starts on % (the starting cash): choose a later date', to_char(b.cash_opening_date, 'DD-MM-YYYY');
  end if;
  v_open := case when b.cash_opening_date is null then 0
                 else erp.budget_cash_at(b.id, v_from - 1) end;

  with mm as (select g::date as m0, least((g + interval '1 month' - interval '1 day')::date, v_to) as m1,
                     greatest(g::date, v_from) as d0
              from generate_series(date_trunc('month', v_from), date_trunc('month', v_to), interval '1 month') g),
  flows as (select mm.m0, erp.budget_cash_row(l.concept) as row, l.kind, sum(l.amount) as amount
            from mm join erp.budget_cash_lines l on l.budget_id = b.id and l.cash_date between mm.d0 and mm.m1
            group by mm.m0, 2, l.kind),
  taxes as (select mm.m0, jsonb_agg(jsonb_build_object('kind', t.concept, 'quarter', t.q, 'year', b.year, 'amount', t.amount)
                                    order by t.concept) as list
            from mm join lateral (select l.concept, (l.accrual_month - 1) / 3 + 1 as q, sum(l.amount) as amount
                                  from erp.budget_cash_lines l
                                  where l.budget_id = b.id and l.concept in ('igic', 'irpf') and l.cash_date between mm.d0 and mm.m1
                                  group by 1, 2) t on true
            group by mm.m0),
  tot as (select mm.m0, mm.m1,
                 coalesce((select sum(amount) from flows f where f.m0 = mm.m0 and f.kind = 'collection'), 0) as cin,
                 coalesce((select sum(amount) from flows f where f.m0 = mm.m0 and f.kind = 'payment'), 0) as cout
          from mm),
  run as (select tot.*, v_open + sum(tot.cin - tot.cout) over (order by tot.m0) as final from tot)
  select jsonb_agg(jsonb_build_object(
           'year', extract(year from r.m0)::int, 'month', extract(month from r.m0)::int, 'to', r.m1,
           'opening', r.final - (r.cin - r.cout),
           'collections', r.cin, 'payments', r.cout, 'balance', r.cin - r.cout, 'final', r.final,
           'cash', greatest(r.final, 0), 'financing_need', greatest(-r.final, 0),
           'rows', coalesce((select jsonb_object_agg(f.row, f.amount) from flows f where f.m0 = r.m0), '{}'),
           'taxes', coalesce((select x.list from taxes x where x.m0 = r.m0), '[]')) order by r.m0),
         sum(r.cin), sum(r.cout)
  into v_months, v_c, v_p
  from run r;

  select jsonb_agg(jsonb_build_object('concept', r.concept, 'pay_rule', r.pay_rule, 'days', r.days, 'pay_day', r.pay_day,
           'rate', r.rate, 'account', r.account, 'materials', to_jsonb(r.materials), 'saved', r.saved) order by r.sort)
  into v_rules from erp.budget_cash_rules_of(b.company_id) r;
  select coalesce(jsonb_agg(distinct v.concept), '[]') into v_materials
  from erp.cost_variable_lines(b.company_id, b.year) v where v.kind = 'material';
  select coalesce(jsonb_agg(jsonb_build_object('month', z.month, 'amount', z.amount) order by z.month), '[]') into v_dep
  from (select f.month, sum(f.amount) as amount from erp.budget_fixed f
        where f.budget_id = b.id and f.account like '68%'
          and make_date(b.year, f.month, 1) between date_trunc('month', v_from) and v_to
        group by f.month) z;

  return jsonb_build_object('budget_id', b.id, 'company_id', b.company_id, 'year', b.year, 'status', b.status,
    'opening', jsonb_build_object('date', b.cash_opening_date, 'amount', b.cash_opening, 'missing', b.cash_opening_date is null),
    'from', v_from, 'to', v_to, 'opening_balance', v_open,
    'months', coalesce(v_months, '[]'),
    'totals', jsonb_build_object('collections', coalesce(v_c, 0), 'payments', coalesce(v_p, 0), 'balance', coalesce(v_c, 0) - coalesce(v_p, 0),
              'final', v_open + coalesce(v_c, 0) - coalesce(v_p, 0)),
    'lines', (select count(*) from erp.budget_cash_lines l where l.budget_id = b.id),
    'non_cash', jsonb_build_object('depreciation', v_dep),
    'not_included', jsonb_build_array('corporate_tax_installments', 'loans'),
    'rules', coalesce(v_rules, '[]'), 'materials', v_materials);
end $$;
revoke all on function erp.budget_cash(uuid, date, date) from public, anon;
grant execute on function erp.budget_cash(uuid, date, date) to authenticated;

-- ---------------------------------------------------------------------
-- 7) El circulante previsto a una fecha (§3.4)
-- ---------------------------------------------------------------------
-- Lo devengado hasta p_date (meses enteros) que aún no se ha cobrado o pagado, y la tesorería. No son cuentas anuales:
-- sin inmovilizado ni patrimonio neto, y con las existencias constantes. Tesorería negativa = necesidad de financiación.
create or replace function erp.budget_working_capital(p_budget uuid, p_date date default null)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare b erp.budgets; v_date date; v_cash numeric; v_p jsonb; v_assets numeric; v_liab numeric;
begin
  select * into b from erp.budgets where id = p_budget;
  if not found or not erp.can_read(b.company_id) then raise exception 'Budget not found (or no permission)'; end if;
  v_date := coalesce(p_date, (date_trunc('month', coalesce(b.cash_opening_date, make_date(b.year, 1, 1))) + interval '3 month' - interval '1 day')::date);
  if b.cash_opening_date is not null and v_date < b.cash_opening_date then
    raise exception 'The cash budget starts on % (the starting cash): choose a later date', to_char(b.cash_opening_date, 'DD-MM-YYYY');
  end if;
  v_cash := case when b.cash_opening_date is null then 0 else erp.budget_cash_at(b.id, v_date) end;
  select coalesce(jsonb_object_agg(z.party, z.amount), '{}') into v_p
  from (select l.party, sum(l.amount) as amount from erp.budget_cash_lines l
        where l.budget_id = b.id and l.cash_date > v_date
          and (make_date(b.year, l.accrual_month, 1) + interval '1 month' - interval '1 day')::date <= v_date
        group by l.party) z;
  v_assets := coalesce((v_p->>'customers')::numeric, 0) + greatest(v_cash, 0);
  v_liab := coalesce((v_p->>'suppliers')::numeric, 0) + coalesce((v_p->>'creditors')::numeric, 0) + coalesce((v_p->>'staff')::numeric, 0)
          + coalesce((v_p->>'tax_igic')::numeric, 0) + coalesce((v_p->>'tax_irpf')::numeric, 0)
          + coalesce((v_p->>'social_security')::numeric, 0) + greatest(-v_cash, 0);
  return jsonb_build_object('budget_id', b.id, 'year', b.year, 'status', b.status, 'date', v_date,
    'opening', jsonb_build_object('date', b.cash_opening_date, 'amount', b.cash_opening, 'missing', b.cash_opening_date is null),
    'assets', jsonb_build_object('customers', coalesce((v_p->>'customers')::numeric, 0), 'cash', greatest(v_cash, 0)),
    'liabilities', jsonb_build_object('suppliers', coalesce((v_p->>'suppliers')::numeric, 0),
              'creditors', coalesce((v_p->>'creditors')::numeric, 0), 'staff', coalesce((v_p->>'staff')::numeric, 0),
              'tax_igic', coalesce((v_p->>'tax_igic')::numeric, 0), 'tax_irpf', coalesce((v_p->>'tax_irpf')::numeric, 0),
              'social_security', coalesce((v_p->>'social_security')::numeric, 0), 'financing_need', greatest(-v_cash, 0)),
    'total_assets', v_assets, 'total_liabilities', v_liab, 'net', v_assets - v_liab,
    'treasury', v_cash, 'tax_quarter', (extract(month from v_date)::int - 1) / 3 + 1);
end $$;
revoke all on function erp.budget_working_capital(uuid, date) from public, anon;
grant execute on function erp.budget_working_capital(uuid, date) to authenticated;

-- ---------------------------------------------------------------------
-- 8) El caso «Salsas Laurisilva»: los supuestos del §3.2 y 20.000 € a 1 de julio de 2026
-- ---------------------------------------------------------------------
-- Reglas: ventas a 30 días con IGIC 7 % (AF-68, parámetro); verdura y aceite a 60 días al 0 % (AF-67); envases y
-- condimentos a 60 días al 7 %; suministros a 30 días al 7 %; gestoría al 7 % y seguro, en el mes; nómina: SS de la
-- empresa 32,03125 % del bruto (12.675 = 9.600 + 3.075), del trabajador 6,5 % e IRPF 8 %. Interna: la llaman el
-- cargador del caso y esta migración. Las reglas que ya existan no se tocan.
create or replace function erp.budget_cash_case_salsas(e uuid)
returns void language plpgsql security definer set search_path = erp, public as $$
declare v_id uuid;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  insert into erp.budget_cash_rules (company_id, concept, days, pay_day, rate, materials)
  select e, d.concept, d.days, d.pay_day, d.rate,
         case d.concept when 'purchases_food' then array['Pimiento rojo', 'Pimiento verde y cilantro', 'Pimienta picona', 'Aceite']
                        when 'purchases_packaging' then array['Frasco y tapa', 'Etiqueta', 'Caja de cartón'] else '{}' end
  from erp.budget_cash_rule_defaults() d
  on conflict (company_id, concept) do nothing;
  select id into v_id from erp.budgets where company_id = e and year = 2026;
  if v_id is null then return; end if;
  update erp.budgets set cash_opening_date = date '2026-07-01', cash_opening = 20000
   where id = v_id and cash_opening_date is null;
  perform erp.budget_cash_build(v_id);
end $$;
revoke all on function erp.budget_cash_case_salsas(uuid) from public, anon;
grant execute on function erp.budget_cash_case_salsas(uuid) to authenticated;

-- El presupuesto 2026 del caso (0115), aprobado; v0.85.0: y su presupuesto de tesorería
create or replace function erp.cost_case_salsas_budget(e uuid)
returns void language plpgsql security definer set search_path = erp, public as $$
declare v_id uuid;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if not exists (select 1 from erp.budgets where company_id = e and year = 2026) then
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
  end if;
  perform erp.budget_cash_case_salsas(e);
end $$;
revoke all on function erp.cost_case_salsas_budget(uuid) from public, anon;
grant execute on function erp.cost_case_salsas_budget(uuid) to authenticated;

-- Las empresas del caso que ya existen: reglas, tesorería de partida y líneas. Los demás presupuestos aprobados, sus
-- líneas con las reglas por defecto.
do $$ declare e uuid; v_id uuid; begin
  for e in select co.id from erp.companies co where co.case_key = 'salsas_laurisilva'
           and exists (select 1 from erp.budgets b where b.company_id = co.id and b.year = 2026) loop
    perform erp.budget_cash_case_salsas(e);
  end loop;
  for v_id in select b.id from erp.budgets b where b.status = 'approved'
              and not exists (select 1 from erp.budget_cash_lines l where l.budget_id = b.id) loop
    perform erp.budget_cash_build(v_id);
  end loop;
end $$;
