-- =====================================================================
-- 0126 · v0.87.0 · PRONÓSTICO II: ¿acertó la previsión? Acierto y escenarios (ADR 0098)
-- ---------------------------------------------------------------------
-- Diseño v0.87.0 (20-12-2026). No basta con prever: hay que medir si se acertó y aprender de dónde vienen los fallos.
-- Criterios de Control:
--   · el CIERRE REAL del mes, en formato de gestión (erp.management_close): ventas reales − coste variable estándar de lo
--     vendido − costes variables de venta − fijos reales − extraordinarios reales. Es la misma estructura que la
--     previsión, para comparar lo comparable. Las desviaciones de coste del mes van aparte (no se estimaron);
--   · AF-117, ACIERTO: se compara la foto guardada (erp.forecast_lines), SIN recalcular, con el cierre real, por
--     partida, por tipo (real, comprometido, estimado) y por producto: error = previsión − real (positivo = la
--     previsión fue optimista en el resultado), error absoluto y error % sobre el resultado real;
--   · solo se mide una foto cuando su mes está cerrado (el mes ha terminado y su nómina está contabilizada). La
--     medición se guarda (erp.forecast_accuracy) y no cambia la foto;
--   · AF-119, ESCENARIOS: optimista y pesimista = la previsión con el ritmo de ventas estimado × (1 ± %) y, si se
--     quiere, el precio medio de lo estimado × (1 ± %). Lo real y lo comprometido no cambian; el estimado sigue en cajas
--     enteras hacia abajo y nunca negativo. No son fotos, salvo que se guarde una;
--   · medir y simular no crean asientos. Es una previsión de gestión, no una PyG.
-- El caso «Salsas Laurisilva»: la foto del 15 de mayo se guarda antes de conocer el resto del mes; después, las ventas
-- del 16 al 31 de mayo (los pedidos confirmados, entregados completos, y R 110 · V 45 · P 5 cajas que no se conocían) y
-- la nómina de mayo contabilizada. Las empresas del caso que ya existen lo reciben al ejecutar la migración.
-- AF-118 (decidido por Diosvely): la pimienta picona del mojo picón es seca: se paga a 60 días, con el aceite.
-- Pruebas: fase 110. Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Tablas
-- ---------------------------------------------------------------------
-- Una foto puede ser de un escenario (si el alumno la guarda): base, optimista o pesimista, con sus porcentajes
alter table erp.forecast_runs add column if not exists scenario text not null default 'base';
alter table erp.forecast_runs drop constraint if exists forecast_runs_scenario_check;
alter table erp.forecast_runs add constraint forecast_runs_scenario_check check (scenario in ('base', 'optimistic', 'pessimistic'));
alter table erp.forecast_runs add column if not exists scenario_params jsonb;

-- El historial de mediciones del acierto de cada foto. Medir no cambia la foto.
create table if not exists erp.forecast_accuracy (
  id               uuid primary key default gen_random_uuid(),
  run_id           uuid not null references erp.forecast_runs (id) on delete cascade,
  company_id       uuid not null references erp.companies (id) on delete cascade,
  year             int  not null,
  month            int  not null check (month between 1 and 12),
  cutoff_date      date not null,
  forecast_result  numeric(14, 2) not null,
  actual_result    numeric(14, 2) not null,
  error            numeric(14, 2) not null,       -- previsión − real (positivo = la previsión fue optimista)
  abs_error        numeric(14, 2) not null,
  error_pct        numeric(9, 2),                  -- sobre el resultado real
  detail           jsonb not null,                 -- la medición entera: partidas, tipos y productos
  measured_by      uuid,
  measured_at      timestamptz not null default now()
);
comment on table erp.forecast_accuracy is 'Accuracy measurements of saved forecasts against the actual month close (history; measuring never changes the snapshot)';
create index if not exists forecast_accuracy_run on erp.forecast_accuracy (run_id, measured_at);
create index if not exists forecast_accuracy_company on erp.forecast_accuracy (company_id);

alter table erp.forecast_accuracy enable row level security;
drop policy if exists read on erp.forecast_accuracy;
create policy read on erp.forecast_accuracy for select to authenticated using (erp.can_read(company_id));
revoke all on erp.forecast_accuracy from anon, public;
revoke insert, update, delete, truncate on erp.forecast_accuracy from authenticated;
grant select on erp.forecast_accuracy to authenticated;

-- ---------------------------------------------------------------------
-- 2) ¿Está cerrado el mes? (interna)
-- ---------------------------------------------------------------------
-- 'open' si el mes aún no ha terminado; 'payroll' si su nómina mensual no está contabilizada; 'closed' si se puede medir
create or replace function erp.forecast_month_state(p_company uuid, p_month date)
returns text
language sql stable security definer set search_path = erp, public as $$
  select case
    when current_date <= (date_trunc('month', p_month) + interval '1 month - 1 day')::date then 'open'
    when not exists (select 1 from erp.payroll_runs r where r.company_id = p_company and r.kind = 'monthly' and r.status = 'posted'
                     and r.period = (date_trunc('month', p_month) + interval '1 month - 1 day')::date) then 'payroll'
    else 'closed' end;
$$;
revoke all on function erp.forecast_month_state(uuid, date) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 3) El cierre real del mes en formato de gestión (§2.1)
-- ---------------------------------------------------------------------
-- Ventas reales (facturas con producto) − coste variable estándar de lo vendido − costes variables de venta (62x
-- variables contabilizados) − fijos reales (nómina contabilizada, amortización del cuadro y contratos fijos) −
-- extraordinarios reales (lo que el finiquito añade a un mes normal). Las desviaciones de coste del mes, aparte.
create or replace function erp.management_close(p_company uuid, p_month date)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare
  v_start date; v_end date; v_year int; v_month int; v_state text;
  v_products jsonb; v_lines jsonb := '[]'; s numeric; v numeric; sv numeric; v_boxes numeric;
  v_pay_monthly numeric; v_pay_term numeric; v_extra numeric; v_payroll numeric; v_fixed numeric; v_margin numeric;
  cm erp.cost_months; v_costing jsonb;
begin
  if p_company is null or not erp.can_report(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_month is null then raise exception 'The month is required'; end if;
  v_start := date_trunc('month', p_month)::date;
  v_end := (v_start + interval '1 month - 1 day')::date;
  v_year := extract(year from v_start)::int; v_month := extract(month from v_start)::int;
  v_state := erp.forecast_month_state(p_company, v_start);

  -- Las ventas del mes por producto, a coste variable estándar (como la previsión)
  with prod as (
    select p.id, p.code, p.name, p.name_en, p.sort,
           coalesce((select round(sum(l.amount), 4) from erp.cost_variable_lines(p_company, v_year) l where l.product_id = p.id), 0) as vc
    from erp.cost_products p where p.company_id = p_company),
  inv as (
    select il.product_id, sum(il.sign * coalesce(il.quantity, 0) * case when i.document_kind = 'credit_memo' then -1 else 1 end) as boxes,
           sum(il.sign * il.amount * case when i.document_kind = 'credit_memo' then -1 else 1 end) as amount
    from erp.invoice_lines il join erp.invoices i on i.id = il.invoice_id
    where il.company_id = p_company and il.product_id is not null and i.invoice_type = 'sale'
      and i.invoice_date between v_start and v_end
    group by il.product_id)
  select jsonb_agg(jsonb_build_object('product', prod.code, 'name', prod.name, 'name_en', prod.name_en, 'boxes', inv.boxes,
           'sales', inv.amount, 'variable_cost', prod.vc, 'variable', round(inv.boxes * prod.vc, 2)) order by prod.sort, prod.code)
  into v_products
  from prod join inv on inv.product_id = prod.id
  where inv.boxes <> 0 or inv.amount <> 0;
  v_products := coalesce(v_products, '[]');
  select coalesce(sum((x->>'sales')::numeric), 0), coalesce(sum((x->>'variable')::numeric), 0), coalesce(sum((x->>'boxes')::numeric), 0)
  into s, v, v_boxes from jsonb_array_elements(v_products) x;

  select coalesce(sum(jl.debit - jl.credit), 0) into sv
  from erp.journal_lines jl join erp.journal_entries je on je.id = jl.entry_id join erp.gl_accounts g on g.id = jl.gl_account_id
  where je.company_id = p_company and je.posting_date between v_start and v_end and g.account_no like '62%'
    and erp.expense_behaviour_of(p_company, 'admin', g.account_no) = 'variable';

  -- Extraordinarios: lo que los finiquitos del mes añaden a un mes normal (vacaciones, su Seguridad Social, indemnización)
  select coalesce(jsonb_agg(jsonb_build_object('section', 'extraordinary', 'concept', z.concept || ' · ' || z.name,
           'account', z.account, 'amount', z.amount, 'source', 'termination', 'employee', z.name, 'date', z.d) order by z.d, z.name, z.o), '[]')
  into v_lines
  from (select t.termination_date as d, t.detail->>'name' as name, k.o, k.concept, k.account,
               coalesce((select sum((l->>'amount')::numeric) from jsonb_array_elements(t.detail->'lines') l
                         where (k.o = 1 and l->>'concept' = 'holidays')
                            or (k.o = 2 and l->>'section' = 'employer' and l->>'concept' like 'comp\_%')
                            or (k.o = 3 and l->>'section' = 'indemnity')), 0) as amount
        from erp.terminations t
        cross join (values (1, 'Vacaciones no disfrutadas', '640'), (2, 'Seguridad Social de las vacaciones', '642'),
                           (3, 'Indemnización', '641')) k(o, concept, account)
        where t.company_id = p_company and t.status = 'posted' and t.termination_date between v_start and v_end) z
  where z.amount <> 0;
  select coalesce(sum((l->>'amount')::numeric), 0) into v_extra from jsonb_array_elements(v_lines) l;

  -- La nómina contabilizada del mes: la mensual + los finiquitos del mes, sin lo extraordinario (que va aparte)
  select coalesce(sum(ps.employer_cost), 0) into v_pay_monthly
  from erp.payslips ps join erp.payroll_runs r on r.id = ps.run_id
  where r.company_id = p_company and r.period = v_end and r.kind = 'monthly' and r.status = 'posted';
  select coalesce(sum(ps.employer_cost), 0) into v_pay_term
  from erp.payslips ps join erp.payroll_runs r on r.id = ps.run_id
  where r.company_id = p_company and r.period = v_end and r.kind = 'termination' and r.status = 'posted';
  v_payroll := v_pay_monthly + v_pay_term - v_extra;

  -- Los fijos reales: la nómina contabilizada, la amortización del cuadro y los contratos fijos del mes
  with f as (
    select 'Nómina del mes (contabilizada)' as concept, '64' as account, 'payroll' as source, v_payroll as amount, 1 as o
    union all
    select 'Amortización · ' || d.name, d.account, 'assets', d.amount, 2 from erp.forecast_depreciation(p_company, v_start) d
    union all
    select c.concept, c.account, 'contracts', c.amount, 3 from erp.fixed_contracts c
    where c.company_id = p_company and c.start_date <= v_end and (c.end_date is null or c.end_date >= v_start))
  select coalesce(jsonb_agg(jsonb_build_object('section', 'fixed', 'concept', f.concept, 'account', f.account, 'amount', f.amount,
           'source', f.source) order by f.o, f.account, f.concept), '[]') || v_lines,
         coalesce(sum(f.amount), 0)
  into v_lines, v_fixed
  from f where f.amount <> 0;

  -- Las desviaciones de coste del mes (aparte: no se estimaron). Si el mes no tiene cálculo de costes, se dice.
  select * into cm from erp.cost_months where company_id = p_company and year = v_year and month = v_month;
  if found then
    v_costing := (erp.cost_margin(cm.id)->'management') || jsonb_build_object('has_costing', true, 'status', cm.status);
  else
    v_costing := jsonb_build_object('has_costing', false);
  end if;

  v_margin := s - v - sv;
  return jsonb_build_object(
    'company_id', p_company, 'year', v_year, 'month', v_month, 'state', v_state, 'closed', v_state = 'closed',
    'products', v_products, 'lines', v_lines,
    'payroll', jsonb_build_object('monthly', v_pay_monthly, 'termination', v_pay_term, 'extraordinary', v_extra, 'total', v_payroll,
                                  'posted', exists (select 1 from erp.payroll_runs r
                                    where r.company_id = p_company and r.period = v_end and r.kind = 'monthly' and r.status = 'posted')),
    'rows', jsonb_build_object('sales', s, 'variable', v, 'selling_variable', sv, 'margin', v_margin, 'fixed', v_fixed,
                               'extraordinary', v_extra, 'result', v_margin - v_fixed - v_extra),
    'boxes', v_boxes,
    'costing', v_costing);
end $$;
revoke all on function erp.management_close(uuid, date) from public, anon;
grant execute on function erp.management_close(uuid, date) to authenticated;

-- ---------------------------------------------------------------------
-- 4) El acierto de una foto (AF-117)
-- ---------------------------------------------------------------------
-- Lee las líneas guardadas de la foto (SIN recalcular la previsión) y las compara con el cierre real:
--   · lo REAL a la fecha de corte: lo facturado hasta el corte (debería tener error 0);
--   · lo COMPROMETIDO: lo que pasó con los pedidos confirmados que ya existían al guardar la foto (las cajas entregadas,
--     hasta lo pedido) y la nómina contabilizada;
--   · lo ESTIMADO: las ventas que no se conocían a la fecha de corte (lo facturado después, menos lo comprometido).
-- Los fijos reales se reparten como en la previsión: × días transcurridos / días del mes es lo real; el resto,
-- comprometido. Positivo = la previsión fue optimista en el resultado. Solo lee.
create or replace function erp.forecast_accuracy_calc(p_run uuid)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare
  r erp.forecast_runs; mc jsonb; v_cut date; v_start date; v_end date; v_days int; v_elapsed int;
  v_products jsonb; v_real jsonb; v_fc jsonb; v_matrix jsonb; v_rows jsonb; v_kinds jsonb;
  sv_a numeric; sv_e numeric; fx numeric; fx_a numeric; ex_a numeric; ex numeric; v_res numeric; v_fres numeric;
  v_err numeric; v_state text;
begin
  select * into r from erp.forecast_runs where id = p_run;
  if not found or not erp.can_report(r.company_id) then raise exception 'Forecast snapshot not found (or no permission)'; end if;
  v_cut := r.cutoff_date;
  v_start := date_trunc('month', v_cut)::date;
  v_end := (v_start + interval '1 month - 1 day')::date;
  v_days := extract(day from v_end)::int; v_elapsed := extract(day from v_cut)::int;
  v_state := erp.forecast_month_state(r.company_id, v_start);
  if v_state = 'open' then
    raise exception 'The month of this snapshot is not over yet: it can only be measured once the month is closed';
  elsif v_state = 'payroll' then
    raise exception 'The month of this snapshot is not closed: post its monthly payroll first, then measure it';
  end if;
  mc := erp.management_close(r.company_id, v_start);

  -- Lo real de cada producto, repartido en los tres tipos de la foto
  with prod as (
    select p.id, p.code, p.name, p.name_en, p.sort,
           coalesce((select round(sum(l.amount), 4) from erp.cost_variable_lines(r.company_id, r.year) l where l.product_id = p.id), 0) as vc
    from erp.cost_products p where p.company_id = r.company_id),
  inv as (
    select il.product_id, i.invoice_date <= v_cut as before,
           sum(il.sign * coalesce(il.quantity, 0) * case when i.document_kind = 'credit_memo' then -1 else 1 end) as boxes,
           sum(il.sign * il.amount * case when i.document_kind = 'credit_memo' then -1 else 1 end) as amount
    from erp.invoice_lines il join erp.invoices i on i.id = il.invoice_id
    where il.company_id = r.company_id and il.product_id is not null and i.invoice_type = 'sale'
      and i.invoice_date between v_start and v_end
    group by il.product_id, i.invoice_date <= v_cut),
  ord as (
    select o.product_id, sum(o.boxes) as boxes, sum(round(o.boxes * o.price, 2)) as amount
    from erp.customer_orders o
    where o.company_id = r.company_id and o.status = 'confirmed' and o.delivery_date > v_cut and o.delivery_date <= v_end
      and o.created_at <= r.created_at
    group by o.product_id),
  fl as (
    select l.product, l.kind, sum(l.quantity) filter (where l.section = 'sales') as boxes,
           sum(l.amount) filter (where l.section = 'sales') as sales, sum(l.amount) filter (where l.section = 'variable') as variable
    from erp.forecast_lines l where l.run_id = r.id and l.section in ('sales', 'variable') and l.product is not null
    group by l.product, l.kind),
  base as (
    select prod.*,
           coalesce((select boxes from inv where inv.product_id = prod.id and inv.before), 0) as a_boxes,
           coalesce((select amount from inv where inv.product_id = prod.id and inv.before), 0) as a_sales,
           coalesce((select boxes from inv where inv.product_id = prod.id and not inv.before), 0) as l_boxes,
           coalesce((select amount from inv where inv.product_id = prod.id and not inv.before), 0) as l_sales,
           coalesce(ord.boxes, 0) as o_boxes, coalesce(ord.amount, 0) as o_sales
    from prod left join ord on ord.product_id = prod.id),
  calc as (
    select base.*, greatest(least(o_boxes, l_boxes), 0) as c_boxes,
           case when o_boxes > 0 then round(o_sales * greatest(least(o_boxes, l_boxes), 0) / o_boxes, 2) else 0 end as c_sales
    from base),
  real as (
    select calc.*, l_boxes - c_boxes as e_boxes, l_sales - c_sales as e_sales from calc),
  both_ as (
    select real.*,
           jsonb_build_object(
             'actual', jsonb_build_object('boxes', coalesce(fa.boxes, 0), 'sales', coalesce(fa.sales, 0), 'variable', coalesce(fa.variable, 0)),
             'committed', jsonb_build_object('boxes', coalesce(fc.boxes, 0), 'sales', coalesce(fc.sales, 0), 'variable', coalesce(fc.variable, 0)),
             'estimated', jsonb_build_object('boxes', coalesce(fe.boxes, 0), 'sales', coalesce(fe.sales, 0), 'variable', coalesce(fe.variable, 0))) as f,
           coalesce(fe.boxes, 0) as fe_boxes
    from real
    left join fl fa on fa.product = real.code and fa.kind = 'actual'
    left join fl fc on fc.product = real.code and fc.kind = 'committed'
    left join fl fe on fe.product = real.code and fe.kind = 'estimated')
  select jsonb_agg(jsonb_build_object('product', code, 'name', name, 'name_en', name_en, 'variable_cost', vc,
           'forecast', f,
           'real', jsonb_build_object(
             'actual', jsonb_build_object('boxes', a_boxes, 'sales', a_sales, 'variable', round(a_boxes * vc, 2)),
             'committed', jsonb_build_object('boxes', c_boxes, 'sales', c_sales, 'variable', round(c_boxes * vc, 2)),
             'estimated', jsonb_build_object('boxes', e_boxes, 'sales', e_sales, 'variable', round(e_boxes * vc, 2))),
           'estimated_boxes_error', fe_boxes - e_boxes,
           'boxes_error', (f#>>'{actual,boxes}')::numeric + (f#>>'{committed,boxes}')::numeric + fe_boxes - (a_boxes + c_boxes + e_boxes))
         order by sort, code)
  into v_products
  from both_
  where a_boxes <> 0 or l_boxes <> 0 or (f#>>'{actual,boxes}')::numeric <> 0 or (f#>>'{committed,boxes}')::numeric <> 0 or fe_boxes <> 0;
  v_products := coalesce(v_products, '[]');

  -- Costes variables de venta reales: lo contabilizado hasta el corte es real; después, estimado
  select coalesce(sum(jl.debit - jl.credit) filter (where je.posting_date <= v_cut), 0),
         coalesce(sum(jl.debit - jl.credit) filter (where je.posting_date > v_cut), 0)
  into sv_a, sv_e
  from erp.journal_lines jl join erp.journal_entries je on je.id = jl.entry_id join erp.gl_accounts g on g.id = jl.gl_account_id
  where je.company_id = r.company_id and je.posting_date between v_start and v_end and g.account_no like '62%'
    and erp.expense_behaviour_of(r.company_id, 'admin', g.account_no) = 'variable';

  -- Fijos y extraordinarios reales, repartidos como en la foto
  fx := (mc#>>'{rows,fixed}')::numeric;
  fx_a := round(fx * v_elapsed / v_days, 2);
  ex := (mc#>>'{rows,extraordinary}')::numeric;
  select coalesce(sum((l->>'amount')::numeric) filter (where (l->>'date')::date <= v_cut), 0) into ex_a
  from jsonb_array_elements(mc->'lines') l where l->>'section' = 'extraordinary';

  -- Lo real por partida y tipo
  select jsonb_build_object(
    'sales', jsonb_build_object('actual', sum((x#>>'{real,actual,sales}')::numeric), 'committed', sum((x#>>'{real,committed,sales}')::numeric),
                                'estimated', sum((x#>>'{real,estimated,sales}')::numeric)),
    'variable', jsonb_build_object('actual', sum((x#>>'{real,actual,variable}')::numeric), 'committed', sum((x#>>'{real,committed,variable}')::numeric),
                                   'estimated', sum((x#>>'{real,estimated,variable}')::numeric)))
  into v_real from jsonb_array_elements(v_products) x;
  v_real := jsonb_build_object(
    'sales', coalesce(v_real->'sales', '{"actual": 0, "committed": 0, "estimated": 0}'),
    'variable', coalesce(v_real->'variable', '{"actual": 0, "committed": 0, "estimated": 0}'),
    'selling_variable', jsonb_build_object('actual', sv_a, 'committed', 0, 'estimated', sv_e),
    'fixed', jsonb_build_object('actual', fx_a, 'committed', fx - fx_a, 'estimated', 0),
    'extraordinary', jsonb_build_object('actual', ex_a, 'committed', ex - ex_a, 'estimated', 0));
  -- los nulos (sin productos) a cero
  select jsonb_object_agg(s.key, (select jsonb_object_agg(k.key, coalesce(nullif(k.value, 'null'::jsonb), '0'::jsonb)) from jsonb_each(s.value) k))
  into v_real from jsonb_each(v_real) s;

  -- Lo previsto por partida y tipo: las líneas de la foto, tal como se guardaron
  select jsonb_object_agg(sec, jsonb_build_object(
           'actual', coalesce((select sum(l.amount) from erp.forecast_lines l where l.run_id = r.id and l.section = sec and l.kind = 'actual'), 0),
           'committed', coalesce((select sum(l.amount) from erp.forecast_lines l where l.run_id = r.id and l.section = sec and l.kind = 'committed'), 0),
           'estimated', coalesce((select sum(l.amount) from erp.forecast_lines l where l.run_id = r.id and l.section = sec and l.kind = 'estimated'), 0)))
  into v_fc
  from unnest(array['sales', 'variable', 'selling_variable', 'fixed', 'extraordinary']) sec;

  -- La matriz partida × tipo, con margen y resultado (signo: las de coste restan)
  with secs(sec, sign, o) as (values ('sales', 1, 1), ('variable', -1, 2), ('selling_variable', -1, 3), ('fixed', -1, 5), ('extraordinary', -1, 6)),
  kinds(kind) as (values ('actual'), ('committed'), ('estimated')),
  cell as (
    select s.sec, s.sign, s.o, k.kind, (v_fc#>>array[s.sec, k.kind])::numeric as f, (v_real#>>array[s.sec, k.kind])::numeric as a
    from secs s cross join kinds k),
  agg as (
    select sec, o, kind, f, a from cell
    union all select 'margin', 4, kind, sum(sign * f) filter (where o <= 3), sum(sign * a) filter (where o <= 3) from cell group by kind
    union all select 'result', 7, kind, sum(sign * f), sum(sign * a) from cell group by kind)
  select jsonb_object_agg(sec, m) into v_matrix
  from (select sec, jsonb_object_agg(kind, jsonb_build_object('forecast', f, 'real', a, 'error', f - a))
          || jsonb_build_object('total', jsonb_build_object('forecast', sum(f), 'real', sum(a), 'error', sum(f) - sum(a))) as m
        from agg group by sec) z;

  v_fres := (v_matrix#>>'{result,total,forecast}')::numeric;
  v_res := (v_matrix#>>'{result,total,real}')::numeric;
  v_err := v_fres - v_res;

  -- Por partida (§3.1): previsión, real, error, error absoluto y error % sobre el resultado real
  select jsonb_object_agg(sec, jsonb_build_object('forecast', f, 'real', a, 'error', f - a, 'abs_error', abs(f - a),
           'error_pct', case when v_res <> 0 then round((f - a) / abs(v_res) * 100, 2) end))
  into v_rows
  from (select sec, (v_matrix#>>array[sec, 'total', 'forecast'])::numeric as f, (v_matrix#>>array[sec, 'total', 'real'])::numeric as a
        from unnest(array['sales', 'variable', 'selling_variable', 'margin', 'fixed', 'extraordinary', 'result']) sec) z;

  -- Por tipo (§3.2), en el resultado: el margen de lo real, de lo comprometido y de lo estimado, y los fijos y
  -- extraordinarios (que en la foto son real devengado y comprometido). Suman el error del resultado.
  select jsonb_agg(jsonb_build_object('kind', k, 'forecast', f, 'real', a, 'error', f - a, 'abs_error', abs(f - a),
           'error_pct', case when v_res <> 0 then round((f - a) / abs(v_res) * 100, 2) end,
           'share', case when v_err <> 0 then round((f - a) / v_err * 100, 1) end) order by o)
  into v_kinds
  from (select 'actual' as k, 1 as o, (v_matrix#>>'{margin,actual,forecast}')::numeric as f, (v_matrix#>>'{margin,actual,real}')::numeric as a
        union all select 'committed', 2, (v_matrix#>>'{margin,committed,forecast}')::numeric, (v_matrix#>>'{margin,committed,real}')::numeric
        union all select 'estimated', 3, (v_matrix#>>'{margin,estimated,forecast}')::numeric, (v_matrix#>>'{margin,estimated,real}')::numeric
        union all select 'fixed', 4,
          -((v_matrix#>>'{fixed,total,forecast}')::numeric + (v_matrix#>>'{extraordinary,total,forecast}')::numeric),
          -((v_matrix#>>'{fixed,total,real}')::numeric + (v_matrix#>>'{extraordinary,total,real}')::numeric)) z;

  return jsonb_build_object(
    'run', jsonb_build_object('id', r.id, 'year', r.year, 'month', r.month, 'cutoff_date', r.cutoff_date, 'created_at', r.created_at,
                              'result', r.result, 'scenario', r.scenario, 'scenario_params', r.scenario_params),
    'company_id', r.company_id,
    'days', jsonb_build_object('elapsed', v_elapsed, 'left', v_days - v_elapsed, 'total', v_days),
    'forecast_result', v_fres, 'actual_result', v_res, 'error', v_err, 'abs_error', abs(v_err),
    'error_pct', case when v_res <> 0 then round(v_err / abs(v_res) * 100, 2) end,
    'direction', case when v_err > 0 then 'optimistic' when v_err < 0 then 'pessimistic' else 'exact' end,
    'rows', v_rows, 'kinds', v_kinds, 'matrix', v_matrix, 'products', v_products,
    'main_kind', (select x->>'kind' from jsonb_array_elements(v_kinds) x order by abs((x->>'error')::numeric) desc, (x->>'kind') = 'estimated' desc limit 1),
    'close', mc - 'lines' - 'products', 'costing', mc->'costing');
end $$;
revoke all on function erp.forecast_accuracy_calc(uuid) from public, anon;
grant execute on function erp.forecast_accuracy_calc(uuid) to authenticated;

-- {run_id}: mide la foto y guarda la medición en el historial. Si la última medición de esa foto da lo mismo, no se
-- repite (medir dos veces da lo mismo). No toca la foto ni crea asientos.
create or replace function erp.measure_forecast(p jsonb)
returns jsonb
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v_run uuid := (p->>'run_id')::uuid; r erp.forecast_runs; c jsonb; last erp.forecast_accuracy; v_id uuid;
begin
  select * into r from erp.forecast_runs where id = v_run;
  if not found or not erp.can_write(r.company_id) then raise exception 'No permission to write in this company'; end if;
  c := erp.forecast_accuracy_calc(v_run);
  select * into last from erp.forecast_accuracy where run_id = v_run order by measured_at desc, id desc limit 1;
  if found and last.detail = c then
    return jsonb_build_object('id', last.id, 'new', false, 'error', last.error, 'error_pct', last.error_pct);
  end if;
  insert into erp.forecast_accuracy (run_id, company_id, year, month, cutoff_date, forecast_result, actual_result, error, abs_error,
                                     error_pct, detail, measured_by)
  values (v_run, r.company_id, r.year, r.month, r.cutoff_date, (c->>'forecast_result')::numeric, (c->>'actual_result')::numeric,
          (c->>'error')::numeric, (c->>'abs_error')::numeric, nullif(c->>'error_pct', '')::numeric, c, auth.uid())
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'new', true, 'error', (c->>'error')::numeric, 'error_pct', nullif(c->>'error_pct', '')::numeric);
end $$;
revoke all on function erp.measure_forecast(jsonb) from public, anon;
grant execute on function erp.measure_forecast(jsonb) to authenticated;

-- ---------------------------------------------------------------------
-- 5) Escenarios (AF-119)
-- ---------------------------------------------------------------------
-- Aplica un escenario a una previsión ya calculada (la de erp.forecast_month): el ritmo de ventas × p_pace y el precio
-- medio de lo estimado × p_price. Solo cambia lo estimado (ventas, su coste variable estándar y los costes variables de
-- venta que faltan); lo real, lo comprometido, los fijos y los extraordinarios quedan igual. Con 1 y 1 da la misma
-- previsión. El estimado, en cajas enteras hacia abajo y nunca negativo. Interna (no lee tablas).
create or replace function erp.forecast_scenario_apply(f jsonb, p_pace numeric, p_price numeric)
returns jsonb
language plpgsql immutable set search_path = erp, public as $$
declare
  v_el int := (f#>>'{days,elapsed}')::int; v_left int := (f#>>'{days,left}')::int;
  v_products jsonb; v_lines jsonb; v_rows jsonb;
  s_a numeric; s_c numeric; s_e numeric; v_a numeric; v_c numeric; v_e numeric; sv_a numeric; sv_e numeric; v_boxes numeric;
  fx numeric; ex numeric; fx_a numeric; ex_a numeric; fx_c numeric; ex_c numeric;
begin
  select jsonb_agg(x || jsonb_build_object('pace_boxes', pc, 'estimated_boxes', eb, 'total_boxes', a + c + eb, 'estimated_price', pr,
           'estimated_sales', round(eb * pr, 2), 'estimated_variable', round(eb * vc, 2)) order by n)
  into v_products
  from (select x, n, a, c, vc, pr,
               case when v_el > 0 then floor(a * v_left * p_pace / v_el) else 0 end + 0 as pc,
               greatest(case when v_el > 0 then floor(a * v_left * p_pace / v_el - c) else 0 end, 0) as eb
        from (select x, n, (x->>'actual_boxes')::numeric as a, (x->>'committed_boxes')::numeric as c, (x->>'variable_cost')::numeric as vc,
                     round((x->>'estimated_price')::numeric * p_price, 4) as pr
              from jsonb_array_elements(f->'products') with ordinality t(x, n)) y) z;
  v_products := coalesce(v_products, '[]');

  -- Las líneas de ventas y coste variable, como en erp.forecast_month
  with p as (select x, n from jsonb_array_elements(v_products) with ordinality t(x, n)),
  sales as (
    select 'sales' as section, 'Ventas · ' || (x->>'name') as concept, '70' as account, x->>'product' as product,
           (x->>'actual_boxes')::numeric as qty, (x->>'actual_sales')::numeric as amount, 'actual' as kind, 'invoices' as source, 1 as o, n from p
    union all select 'sales', 'Ventas · ' || (x->>'name'), '70', x->>'product', (x->>'committed_boxes')::numeric, (x->>'committed_sales')::numeric, 'committed', 'orders', 2, n from p
    union all select 'sales', 'Ventas · ' || (x->>'name'), '70', x->>'product', (x->>'estimated_boxes')::numeric, (x->>'estimated_sales')::numeric, 'estimated', 'pace', 3, n from p
    union all select 'variable', 'Coste variable estándar · ' || (x->>'name'), null, x->>'product', (x->>'actual_boxes')::numeric, (x->>'actual_variable')::numeric, 'actual', 'standard', 4, n from p
    union all select 'variable', 'Coste variable estándar · ' || (x->>'name'), null, x->>'product', (x->>'committed_boxes')::numeric, (x->>'committed_variable')::numeric, 'committed', 'standard', 5, n from p
    union all select 'variable', 'Coste variable estándar · ' || (x->>'name'), null, x->>'product', (x->>'estimated_boxes')::numeric, (x->>'estimated_variable')::numeric, 'estimated', 'standard', 6, n from p)
  select jsonb_agg(jsonb_build_object('section', section, 'concept', concept, 'account', account, 'product', product, 'quantity', qty,
           'amount', amount, 'kind', kind, 'source', source) order by o, n)
  into v_lines from sales where amount <> 0 or qty <> 0;
  v_lines := coalesce(v_lines, '[]');

  select coalesce(sum((x->>'actual_sales')::numeric), 0), coalesce(sum((x->>'committed_sales')::numeric), 0),
         coalesce(sum((x->>'estimated_sales')::numeric), 0), coalesce(sum((x->>'actual_variable')::numeric), 0),
         coalesce(sum((x->>'committed_variable')::numeric), 0), coalesce(sum((x->>'estimated_variable')::numeric), 0),
         coalesce(sum((x->>'total_boxes')::numeric), 0)
  into s_a, s_c, s_e, v_a, v_c, v_e, v_boxes from jsonb_array_elements(v_products) x;

  -- Los costes variables de venta: lo real igual; lo que falta, en proporción a las ventas que faltan
  sv_a := coalesce((f#>>'{rows,selling_variable,actual}')::numeric, 0);
  sv_e := case when s_a <> 0 then round(sv_a * (s_c + s_e) / s_a, 2) else 0 end;
  if sv_a <> 0 then
    v_lines := v_lines || jsonb_build_array(jsonb_build_object('section', 'selling_variable', 'concept', 'Costes variables de venta',
      'account', '62', 'amount', sv_a, 'kind', 'actual', 'source', 'journal'));
  end if;
  if sv_e <> 0 then
    v_lines := v_lines || jsonb_build_array(jsonb_build_object('section', 'selling_variable', 'concept', 'Costes variables de venta',
      'account', '62', 'amount', sv_e, 'kind', 'estimated', 'source', 'pace'));
  end if;
  -- Los fijos y los extraordinarios, tal cual
  select v_lines || coalesce(jsonb_agg(l order by n), '[]') into v_lines
  from jsonb_array_elements(f->'lines') with ordinality t(l, n) where l->>'section' in ('fixed', 'extraordinary');

  fx_a := (f#>>'{rows,fixed,actual}')::numeric; fx_c := (f#>>'{rows,fixed,committed}')::numeric; fx := fx_a + fx_c;
  ex_a := (f#>>'{rows,extraordinary,actual}')::numeric; ex_c := (f#>>'{rows,extraordinary,committed}')::numeric; ex := ex_a + ex_c;
  v_rows := jsonb_build_object(
    'sales', jsonb_build_object('actual', s_a, 'committed', s_c, 'estimated', s_e, 'total', s_a + s_c + s_e, 'budget', f#>'{rows,sales,budget}'),
    'variable', jsonb_build_object('actual', v_a, 'committed', v_c, 'estimated', v_e, 'total', v_a + v_c + v_e, 'budget', f#>'{rows,variable,budget}'),
    'selling_variable', jsonb_build_object('actual', sv_a, 'committed', 0, 'estimated', sv_e, 'total', sv_a + sv_e, 'budget', f#>'{rows,selling_variable,budget}'),
    'margin', jsonb_build_object('actual', s_a - v_a - sv_a, 'committed', s_c - v_c, 'estimated', s_e - v_e - sv_e,
                                 'total', (s_a + s_c + s_e) - (v_a + v_c + v_e) - (sv_a + sv_e), 'budget', f#>'{rows,margin,budget}'),
    'fixed', f#>'{rows,fixed}',
    'extraordinary', f#>'{rows,extraordinary}',
    'result', jsonb_build_object('actual', s_a - v_a - sv_a - fx_a - ex_a, 'committed', s_c - v_c - fx_c - ex_c, 'estimated', s_e - v_e - sv_e,
                                 'total', (s_a + s_c + s_e) - (v_a + v_c + v_e) - (sv_a + sv_e) - fx - ex, 'budget', f#>'{rows,result,budget}'));

  return f || jsonb_build_object(
    'products', v_products, 'lines', v_lines, 'rows', v_rows,
    'boxes', jsonb_build_object('total', v_boxes, 'budget', f#>'{boxes,budget}'),
    'estimated_share', case when (s_a + s_c + s_e) <> 0 then round(s_e / (s_a + s_c + s_e) * 100, 1) else 0 end,
    'vs_budget', case when f->'vs_budget' is not null and f->'vs_budget' <> 'null'::jsonb and f#>>'{rows,result,budget}' is not null
                   then jsonb_build_object('total', (s_a + s_c + s_e) - (v_a + v_c + v_e) - (sv_a + sv_e) - fx - ex - (f#>>'{rows,result,budget}')::numeric) end,
    'scenario_factors', jsonb_build_object('pace', p_pace, 'price', p_price));
end $$;
revoke all on function erp.forecast_scenario_apply(jsonb, numeric, numeric) from public, anon, authenticated;

-- Los porcentajes de un escenario: {pace_pct (0 a 100, por defecto 10), price_pct (0 a 50, por defecto 0)} (interna)
create or replace function erp.forecast_scenario_params(p jsonb)
returns jsonb
language plpgsql immutable set search_path = erp, public as $$
declare v_pace numeric := coalesce(nullif(p->>'pace_pct', '')::numeric, 10); v_price numeric := coalesce(nullif(p->>'price_pct', '')::numeric, 0);
begin
  if v_pace < 0 or v_pace > 100 then raise exception 'The pace change must be between 0 %% and 100 %%'; end if;
  if v_price < 0 or v_price > 50 then raise exception 'The price change must be between 0 %% and 50 %%'; end if;
  return jsonb_build_object('pace_pct', v_pace, 'price_pct', v_price);
end $$;
revoke all on function erp.forecast_scenario_params(jsonb) from public, anon, authenticated;

-- Base, optimista y pesimista a una fecha de corte. {pace_pct, price_pct}. Si el mes ya cerró, trae el resultado real
-- para marcarlo en el abanico. No guarda nada ni crea asientos.
create or replace function erp.forecast_scenarios(p_company uuid, p_cutoff date, p_params jsonb default '{}'::jsonb)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare f jsonb; v_p jsonb; v_pace numeric; v_price numeric; v_state text; v_close jsonb; v_list jsonb;
begin
  if p_company is null or not erp.can_report(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_cutoff is null then raise exception 'The cut-off date is required'; end if;
  v_p := erp.forecast_scenario_params(coalesce(p_params, '{}'::jsonb));
  v_pace := (v_p->>'pace_pct')::numeric / 100; v_price := (v_p->>'price_pct')::numeric / 100;
  f := erp.forecast_month(p_company, p_cutoff);
  select jsonb_agg(jsonb_build_object('key', k, 'pace_factor', pf, 'price_factor', prf,
           'products', (s->'products'), 'rows', (s->'rows'), 'boxes', (s->'boxes'), 'estimated_share', s->'estimated_share') order by o)
  into v_list
  from (select k, o, pf, prf, erp.forecast_scenario_apply(f, pf, prf) as s
        from (values ('pessimistic', 1, 1 - v_pace, 1 - v_price), ('base', 2, 1::numeric, 1::numeric), ('optimistic', 3, 1 + v_pace, 1 + v_price))
             t(k, o, pf, prf)) z;
  v_state := erp.forecast_month_state(p_company, p_cutoff);
  if v_state = 'closed' then
    v_close := erp.management_close(p_company, p_cutoff);
    v_close := jsonb_build_object('result', v_close#>'{rows,result}', 'sales', v_close#>'{rows,sales}', 'boxes', v_close->'boxes');
  end if;
  return jsonb_build_object('company_id', p_company, 'cutoff_date', p_cutoff, 'year', f->'year', 'month', f->'month', 'days', f->'days',
    'params', v_p, 'scenarios', v_list, 'state', v_state, 'close', v_close, 'has_budget', f->'has_budget',
    'budget_result', f#>'{rows,result,budget}');
end $$;
revoke all on function erp.forecast_scenarios(uuid, date, jsonb) from public, anon;
grant execute on function erp.forecast_scenarios(uuid, date, jsonb) to authenticated;

-- ---------------------------------------------------------------------
-- 6) Guardar la foto, también de un escenario, y leer las fotos
-- ---------------------------------------------------------------------
-- {company_id, cutoff_date, scenario?, pace_pct?, price_pct?}: calcula la previsión (o el escenario) y la guarda con
-- todas sus líneas. Sin escenario, como en la v0.86. No toca nada más.
create or replace function erp.save_forecast(p jsonb)
returns jsonb
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_company uuid := (p->>'company_id')::uuid; v_cut date := (p->>'cutoff_date')::date; v_sc text := coalesce(nullif(p->>'scenario', ''), 'base');
  f jsonb; v_id uuid; n int; v_p jsonb;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_cut is null then raise exception 'The cut-off date is required'; end if;
  if v_sc not in ('base', 'optimistic', 'pessimistic') then raise exception 'Unknown scenario: %', v_sc; end if;
  f := erp.forecast_month(v_company, v_cut);
  if v_sc <> 'base' then
    v_p := erp.forecast_scenario_params(p);
    f := erp.forecast_scenario_apply(f,
      1 + case v_sc when 'optimistic' then 1 else -1 end * (v_p->>'pace_pct')::numeric / 100,
      1 + case v_sc when 'optimistic' then 1 else -1 end * (v_p->>'price_pct')::numeric / 100);
  end if;
  insert into erp.forecast_runs (company_id, year, month, cutoff_date, result, budget_result, summary, created_by, scenario, scenario_params)
  values (v_company, (f->>'year')::int, (f->>'month')::int, v_cut, (f#>>'{rows,result,total}')::numeric,
          nullif(f#>>'{rows,result,budget}', '')::numeric, f - 'lines', auth.uid(), v_sc, v_p)
  returning id into v_id;
  insert into erp.forecast_lines (run_id, company_id, line_no, section, concept, account, product, quantity, amount, kind, source)
  select v_id, v_company, o, l->>'section', l->>'concept', l->>'account', l->>'product', nullif(l->>'quantity', '')::numeric,
         (l->>'amount')::numeric, l->>'kind', l->>'source'
  from jsonb_array_elements(f->'lines') with ordinality t(l, o);
  get diagnostics n = row_count;
  insert into erp.forecast_settings (company_id, cutoff_date) values (v_company, v_cut)
  on conflict (company_id) do update set cutoff_date = excluded.cutoff_date;
  return jsonb_build_object('id', v_id, 'lines', n, 'result', (f#>>'{rows,result,total}')::numeric, 'scenario', v_sc);
end $$;
revoke all on function erp.save_forecast(jsonb) from public, anon;
grant execute on function erp.save_forecast(jsonb) to authenticated;

-- La fecha de corte que se propone y las fotos guardadas (las más nuevas primero), con su escenario, si su mes ya se
-- puede medir y la última medición
create or replace function erp.forecast_snapshots(p_company uuid)
returns jsonb
language sql stable security definer set search_path = erp, public as $$
  select case when not erp.can_read(p_company) then jsonb_build_object('default_cutoff', null, 'snapshots', '[]'::jsonb) else
    jsonb_build_object('default_cutoff', coalesce((select s.cutoff_date from erp.forecast_settings s where s.company_id = p_company), current_date),
    'snapshots', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'year', r.year, 'month', r.month, 'cutoff_date', r.cutoff_date,
                'result', r.result, 'budget_result', r.budget_result, 'created_at', r.created_at,
                'scenario', r.scenario, 'scenario_params', r.scenario_params,
                'lines', (select count(*) from erp.forecast_lines l where l.run_id = r.id),
                'month_state', erp.forecast_month_state(p_company, r.cutoff_date),
                'measured', (select jsonb_build_object('error', a.error, 'error_pct', a.error_pct, 'actual_result', a.actual_result,
                               'measured_at', a.measured_at, 'count', (select count(*) from erp.forecast_accuracy b where b.run_id = r.id))
                             from erp.forecast_accuracy a where a.run_id = r.id order by a.measured_at desc, a.id desc limit 1))
                order by r.created_at desc, r.cutoff_date desc)
              from erp.forecast_runs r where r.company_id = p_company), '[]'::jsonb)) end;
$$;
revoke all on function erp.forecast_snapshots(uuid) from public, anon;
grant execute on function erp.forecast_snapshots(uuid) to authenticated;

-- ---------------------------------------------------------------------
-- 7) El caso «Salsas Laurisilva»: el cierre real de mayo (§3.1)
-- ---------------------------------------------------------------------
-- 36. La foto del 15 de mayo, guardada antes de conocer el resto del mes; las ventas del 16 al 31 de mayo: los pedidos
-- confirmados, entregados completos (R 120 · V 90 · P 40), y lo que no se conocía el día 15 (R 110 · V 45 · P 5).
-- 37. La nómina de mayo contabilizada (la misma que el borrador).
create or replace function erp.forecast_close_case_salsas(e uuid)
returns void
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare cli1 uuid; cli2 uuid;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if not exists (select 1 from erp.customer_orders where company_id = e and order_no = 'PED-0518') then return; end if;
  if exists (select 1 from erp.invoices where company_id = e and invoice_type = 'sale' and description = 'Mojos · mayo (3) · pedido PED-0518') then return; end if;
  select id into cli1 from erp.business_partners where company_id = e and name = 'Supermercados Ficticios Isleños SL';
  select id into cli2 from erp.business_partners where company_id = e and name = 'Tienda Gourmet Ficticia SL';
  if not exists (select 1 from erp.forecast_runs where company_id = e and cutoff_date = date '2026-05-15') then
    perform erp.save_forecast(jsonb_build_object('company_id', e, 'cutoff_date', '2026-05-15'));
  end if;
  perform erp.case_invoice(e, 'sale', cli1, '2026-05-22', null, 'Mojos · mayo (3) · pedido PED-0518',
    '[{"account_no": "70100001", "amount": 7200, "tax_code": "IGIC7", "description": "Mojo rojo · 120 cajas", "product": "R", "quantity": 120},
      {"account_no": "70100001", "amount": 5580, "tax_code": "IGIC7", "description": "Mojo verde · 90 cajas", "product": "V", "quantity": 90}]');
  perform erp.case_invoice(e, 'sale', cli1, '2026-05-26', null, 'Mojos · mayo (4)',
    '[{"account_no": "70100001", "amount": 6600, "tax_code": "IGIC7", "description": "Mojo rojo · 110 cajas", "product": "R", "quantity": 110},
      {"account_no": "70100001", "amount": 2790, "tax_code": "IGIC7", "description": "Mojo verde · 45 cajas", "product": "V", "quantity": 45}]');
  perform erp.case_invoice(e, 'sale', cli2, '2026-05-27', null, 'Mojo picón · pedido PED-0521',
    '[{"account_no": "70100001", "amount": 2800, "tax_code": "IGIC7", "description": "Mojo picón · 40 cajas", "product": "P", "quantity": 40}]');
  perform erp.case_invoice(e, 'sale', cli2, '2026-05-29', null, 'Mojo picón · mayo (2)',
    '[{"account_no": "70100001", "amount": 350, "tax_code": "IGIC7", "description": "Mojo picón · 5 cajas", "product": "P", "quantity": 5}]');
  perform erp.case_mark(e, 36);
  if not exists (select 1 from erp.payroll_runs where company_id = e and period = date '2026-05-31' and kind = 'monthly') then
    perform erp.run_payroll(jsonb_build_object('company_id', e, 'period', '2026-05-31'));
  end if;
  perform erp.case_mark(e, 37);
end $$;
revoke all on function erp.forecast_close_case_salsas(uuid) from public, anon;
grant execute on function erp.forecast_close_case_salsas(uuid) to authenticated;

-- 0126 · el caso, al final del pronóstico del 15 de mayo: la foto y el cierre real de mayo
create or replace function erp.forecast_case_salsas(e uuid)
returns void
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare cli1 uuid; cli2 uuid;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.customer_orders where company_id = e) then return; end if;
  if not exists (select 1 from erp.cost_products where company_id = e and code = 'R') then return; end if;
  select id into cli1 from erp.business_partners where company_id = e and name = 'Supermercados Ficticios Isleños SL';
  select id into cli2 from erp.business_partners where company_id = e and name = 'Tienda Gourmet Ficticia SL';
  perform erp.case_invoice(e, 'sale', cli1, '2026-05-06', null, 'Mojos · mayo (1)',
    '[{"account_no": "70100001", "amount": 7200, "tax_code": "IGIC7", "description": "Mojo rojo · 120 cajas", "product": "R", "quantity": 120},
      {"account_no": "70100001", "amount": 4960, "tax_code": "IGIC7", "description": "Mojo verde · 80 cajas", "product": "V", "quantity": 80}]');
  perform erp.case_invoice(e, 'sale', cli2, '2026-05-08', null, 'Mojo picón · mayo (1)',
    '[{"account_no": "70100001", "amount": 3150, "tax_code": "IGIC7", "description": "Mojo picón · 45 cajas", "product": "P", "quantity": 45}]');
  perform erp.case_invoice(e, 'sale', cli1, '2026-05-13', null, 'Mojos · mayo (2)',
    '[{"account_no": "70100001", "amount": 5400, "tax_code": "IGIC7", "description": "Mojo rojo · 90 cajas", "product": "R", "quantity": 90},
      {"account_no": "70100001", "amount": 3410, "tax_code": "IGIC7", "description": "Mojo verde · 55 cajas", "product": "V", "quantity": 55}]');
  perform erp.case_mark(e, 34);
  perform erp.save_customer_order(jsonb_build_object('company_id', e, 'order_no', 'PED-0518', 'partner_id', cli1, 'product', 'R',
    'boxes', 120, 'price', 60, 'delivery_date', '2026-05-22', 'note', 'Confirmado por correo (ficticio)'));
  perform erp.save_customer_order(jsonb_build_object('company_id', e, 'order_no', 'PED-0518', 'partner_id', cli1, 'product', 'V',
    'boxes', 90, 'price', 62, 'delivery_date', '2026-05-22', 'note', 'Confirmado por correo (ficticio)'));
  perform erp.save_customer_order(jsonb_build_object('company_id', e, 'order_no', 'PED-0521', 'partner_id', cli2, 'product', 'P',
    'boxes', 40, 'price', 70, 'delivery_date', '2026-05-27', 'note', 'Confirmado por teléfono (ficticio)'));
  perform erp.save_fixed_contract(jsonb_build_object('company_id', e, 'concept', 'Seguro de la fábrica', 'concept_en', 'Factory insurance',
    'scope', 'factory', 'account', '625', 'amount', 450, 'start_date', '2026-01-01'));
  perform erp.save_fixed_contract(jsonb_build_object('company_id', e, 'concept', 'Gestoría', 'concept_en', 'Accounting advisory',
    'scope', 'admin', 'account', '623', 'amount', 300, 'start_date', '2026-01-01'));
  -- Las horas de mayo: las mismas que abril (la nómina en borrador las usa)
  insert into erp.payroll_hours (company_id, employee_id, period, center_id, normal_hours, extra_hours, overtime_kind)
  select h.company_id, h.employee_id, date '2026-05-31', h.center_id, h.normal_hours, h.extra_hours, h.overtime_kind
  from erp.payroll_hours h where h.company_id = e and h.period = date '2026-04-30'
    and not exists (select 1 from erp.payroll_hours x where x.company_id = e and x.period = date '2026-05-31');
  insert into erp.forecast_settings (company_id, cutoff_date) values (e, date '2026-05-15') on conflict (company_id) do nothing;
  perform erp.case_mark(e, 35);
  -- v0.87.0 · 36 y 37. La foto del 15 de mayo y el cierre real de mayo (§3.1 del diseño v0.87.0)
  perform erp.forecast_close_case_salsas(e);
end $$;
revoke all on function erp.forecast_case_salsas(uuid) from public, anon;
grant execute on function erp.forecast_case_salsas(uuid) to authenticated;

-- ---------------------------------------------------------------------
-- 8) AF-118 · la pimienta picona, a 60 días con el aceite (decidido por Diosvely el 20-12-2026)
-- ---------------------------------------------------------------------
-- El mojo picón se hace con pimienta picona SECA: no es perecedera (conserva sus cualidades más de 30 días; art. 5.k de
-- la Ley 12/2013), así que va a 60 días con el aceite (art. 9.1.d de la Ley 12/2013). El pimiento rojo, el verde y el
-- cilantro siguen a 30. La tesorería mensual no cambia; en el circulante a 30-09 se debe también la pimienta de agosto.
create or replace function erp.budget_cash_case_salsas(e uuid)
returns void language plpgsql security definer set search_path = erp, public as $$
declare v_id uuid;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  insert into erp.budget_cash_rules (company_id, concept, days, pay_day, rate, materials)
  select e, d.concept, d.days, d.pay_day, d.rate,
         case d.concept when 'purchases_fresh' then array['Pimiento rojo', 'Pimiento verde y cilantro']
                        when 'purchases_food' then array['Aceite', 'Pimienta picona']
                        when 'purchases_packaging' then array['Frasco y tapa', 'Etiqueta', 'Caja de cartón'] else '{}' end
  from erp.budget_cash_rule_defaults() d
  on conflict (company_id, concept) do nothing;
  select id into v_id from erp.budgets where company_id = e and year = 2026;
  if v_id is null then return; end if;
  update erp.budgets set cash_opening_date = date '2026-07-01', cash_opening = 20000
   where id = v_id and cash_opening_date is null;
  perform erp.budget_cash_build(v_id);
end $$;

-- ---------------------------------------------------------------------
-- 9) Las empresas del caso que ya existen
-- ---------------------------------------------------------------------
-- AF-118: la pimienta picona pasa de «purchases_fresh» a «purchases_food» y se rehacen las líneas de caja. El cierre
-- real de mayo (la foto del 15, las ventas del 16 al 31 y la nómina de mayo) se carga en nombre de su administrador.
do $$ declare e uuid; v_id uuid; v_admin uuid; begin
  for e in select co.id from erp.companies co where co.case_key = 'salsas_laurisilva' loop
    if exists (select 1 from erp.budget_cash_rules r where r.company_id = e and r.concept = 'purchases_fresh' and 'Pimienta picona' = any (r.materials)) then
      update erp.budget_cash_rules set materials = array_remove(materials, 'Pimienta picona'), updated_at = now()
      where company_id = e and concept = 'purchases_fresh';
      update erp.budget_cash_rules set materials = materials || array['Pimienta picona'], updated_at = now()
      where company_id = e and concept = 'purchases_food' and not ('Pimienta picona' = any (materials));
      for v_id in select id from erp.budgets where company_id = e and status = 'approved' loop
        perform erp.budget_cash_build(v_id);
      end loop;
    end if;
    if exists (select 1 from erp.customer_orders o where o.company_id = e and o.order_no = 'PED-0518') then
      select cu.user_id into v_admin from erp.company_users cu where cu.company_id = e and cu.role = 'admin' order by cu.user_id limit 1;
      if v_admin is not null then
        perform set_config('request.jwt.claim.sub', v_admin::text, true);
        perform erp.forecast_close_case_salsas(e);
        perform set_config('request.jwt.claim.sub', '', true);
      end if;
    end if;
  end loop;
end $$;
