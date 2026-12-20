-- =====================================================================
-- 0125 · v0.86.0 · PRONÓSTICO I: previsión del cierre de mes (real + comprometido + estimado) (ADR 0097)
-- ---------------------------------------------------------------------
-- Diseño v0.86.0 (20-12-2026). «Si hoy es día 15, ¿cómo terminará el mes?». Criterios de Control (AF-82):
--   · lo REAL hasta la fecha de corte va por devengo: las ventas facturadas con su coste variable estándar y los fijos
--     del mes prorrateados por días (fijos × días transcurridos / días del mes), aunque no haya factura;
--   · lo COMPROMETIDO es lo que ya se sabe del resto del mes: pedidos de clientes confirmados, la nómina del mes
--     calculada en borrador (erp.payroll_preview, sin contabilizar), la amortización del cuadro del inmovilizado, los
--     contratos fijos (seguro, gestoría), los finiquitos decididos y la parte de los fijos aún no devengada;
--   · lo ESTIMADO son las ventas que aún no se conocen, por producto: ritmo diario real × días que quedan − lo
--     confirmado, en cajas enteras hacia abajo y nunca negativo, a coste variable estándar. Las desviaciones de coste
--     no se estiman;
--   · los costes variables de venta (portes, 624…) entran: lo contabilizado hasta el corte es real; el resto se estima
--     en proporción a las ventas que faltan;
--   · nada de esto crea asientos. Se llama PREVISIÓN DE GESTIÓN, no PyG: no son cuentas anuales;
--   · la previsión se puede guardar como una FOTO (erp.forecast_runs y erp.forecast_lines), cada línea con concepto,
--     cuenta, importe y tipo, para que la v0.87 la compare con el cierre real.
--   · AF-116: la verdura (fresca y perecedera) se paga a 30 días desde la entrega; el aceite y los envases, a 60
--     (Ley 12/2013, art. 9.1.d y 14 bis.1.a, que remiten a la disposición adicional primera de la Ley 15/2010;
--     perecedero: art. 5.k de la Ley 12/2013). Nueva regla de pago «purchases_fresh».
-- El caso «Salsas Laurisilva»: ventas facturadas del 1 al 15 de mayo (R 210 · V 135 · P 45 cajas), pedidos
-- confirmados para la segunda quincena (R 120 · V 90 · P 40), las horas de mayo (las de abril) y los contratos de
-- seguro (450) y gestoría (300). Las empresas del caso que ya existen lo reciben al ejecutar la migración.
-- Pruebas: fase 109; las fases 95 a 107 no cambian; la 108, solo en AF-116. Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Tablas
-- ---------------------------------------------------------------------
-- La línea de la factura emitida puede decir qué producto vende (las cajas van en quantity)
alter table erp.invoice_lines add column if not exists product_id uuid references erp.cost_products (id) on delete set null;
create index if not exists invoice_lines_product_idx on erp.invoice_lines (product_id) where product_id is not null;

-- Los pedidos de clientes confirmados (lo comprometido de las ventas)
create table if not exists erp.customer_orders (
  id             uuid primary key default gen_random_uuid(),
  company_id     uuid not null references erp.companies (id) on delete cascade,
  order_no       text not null,
  partner_id     uuid references erp.business_partners (id) on delete set null,
  product_id     uuid not null references erp.cost_products (id) on delete cascade,
  boxes          numeric(12, 2) not null check (boxes > 0),
  price          numeric(12, 4) not null check (price >= 0),
  delivery_date  date not null,
  status         text not null default 'confirmed' check (status in ('confirmed', 'cancelled')),
  note           text,
  created_at     timestamptz not null default now(),
  unique (company_id, order_no, product_id)
);
comment on table erp.customer_orders is 'Confirmed customer orders: product, boxes, price and delivery date (the committed part of a forecast)';
create index if not exists customer_orders_company on erp.customer_orders (company_id, delivery_date);
create index if not exists customer_orders_partner on erp.customer_orders (partner_id);
create index if not exists customer_orders_product on erp.customer_orders (product_id);

-- Los contratos fijos de cada mes (seguro, gestoría…): lo comprometido que no es nómina ni amortización
create table if not exists erp.fixed_contracts (
  id          uuid primary key default gen_random_uuid(),
  company_id  uuid not null references erp.companies (id) on delete cascade,
  concept     text not null,
  concept_en  text,
  scope       text not null default 'factory' check (scope in ('factory', 'admin')),
  account     text not null check (account ~ '^6[0-9]{1,7}$'),
  amount      numeric(14, 2) not null check (amount > 0),         -- importe de cada mes, sin impuestos
  start_date  date not null,
  end_date    date,
  check (end_date is null or end_date >= start_date),
  unique (company_id, concept, start_date)
);
comment on table erp.fixed_contracts is 'Fixed monthly contracts (insurance, advisory…): a known monthly cost for the forecast';
create index if not exists fixed_contracts_company on erp.fixed_contracts (company_id);

-- Las fotos de la previsión: cada una con su fecha de corte y sus líneas. No son asientos.
create table if not exists erp.forecast_runs (
  id             uuid primary key default gen_random_uuid(),
  company_id     uuid not null references erp.companies (id) on delete cascade,
  year           int  not null,
  month          int  not null check (month between 1 and 12),
  cutoff_date    date not null,
  result         numeric(14, 2) not null,
  budget_result  numeric(14, 2),
  summary        jsonb not null,      -- la previsión entera, tal como se vio al guardarla
  created_by     uuid,
  created_at     timestamptz not null default now()
);
comment on table erp.forecast_runs is 'Saved management forecasts (snapshots): cut-off date, forecast result and the budget of the month';
create index if not exists forecast_runs_company on erp.forecast_runs (company_id, year, month, created_at);

create table if not exists erp.forecast_lines (
  id          uuid primary key default gen_random_uuid(),
  run_id      uuid not null references erp.forecast_runs (id) on delete cascade,
  company_id  uuid not null references erp.companies (id) on delete cascade,
  line_no     int  not null,
  section     text not null check (section in ('sales', 'variable', 'selling_variable', 'fixed', 'extraordinary')),
  concept     text not null,
  account     text,
  product     text,
  quantity    numeric(14, 2),
  amount      numeric(14, 2) not null,
  kind        text not null check (kind in ('actual', 'committed', 'estimated')),
  source      text not null,
  unique (run_id, line_no)
);
comment on table erp.forecast_lines is 'Lines of a saved forecast: concept, account, amount and kind (actual, committed or estimated)';
create index if not exists forecast_lines_company on erp.forecast_lines (company_id);

-- La fecha de corte que la pantalla propone al abrir (la del caso o la de la última foto guardada)
create table if not exists erp.forecast_settings (
  company_id   uuid primary key references erp.companies (id) on delete cascade,
  cutoff_date  date not null
);
comment on table erp.forecast_settings is 'The cut-off date the forecast screen proposes (the case one or the last saved snapshot)';

do $$ declare t text; begin
  foreach t in array array['customer_orders', 'fixed_contracts', 'forecast_runs', 'forecast_lines', 'forecast_settings'] loop
    execute format('alter table erp.%I enable row level security', t);
    execute format('drop policy if exists read on erp.%I', t);
    execute format('create policy read on erp.%I for select to authenticated using (erp.can_read(company_id))', t);
    execute format('revoke all on erp.%I from anon, public', t);
    execute format('revoke insert, update, delete, truncate on erp.%I from authenticated', t);
    execute format('grant select on erp.%I to authenticated', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 2) La factura emitida con producto
-- ---------------------------------------------------------------------
-- Comprueba las líneas con producto (la llama erp.post_invoice, con los permisos de quien factura): solo facturas
-- emitidas, un producto de la empresa y sus cajas. Solo lee: si algo falla, la factura entera no se guarda.
create or replace function erp.invoice_product_check(p_invoice uuid, p jsonb)
returns void
language plpgsql set search_path = erp, public as $$
declare v_inv erp.invoices; x jsonb; i int := 0;
begin
  select * into v_inv from erp.invoices where id = p_invoice;
  for x in select * from jsonb_array_elements(coalesce(p->'lines', '[]')) loop
    i := i + 1;
    continue when nullif(btrim(x->>'product'), '') is null;
    if v_inv.invoice_type <> 'sale' then raise exception 'Only issued invoices sell a product'; end if;
    if not exists (select 1 from erp.cost_products cp where cp.company_id = v_inv.company_id and cp.code = upper(btrim(x->>'product'))) then
      raise exception 'Unknown product: %', x->>'product';
    end if;
    if coalesce(nullif(x->>'quantity', '')::numeric, 0) <= 0 then raise exception 'Line %: the product needs its boxes', i; end if;
  end loop;
end $$;
revoke all on function erp.invoice_product_check(uuid, jsonb) from public, anon;
grant execute on function erp.invoice_product_check(uuid, jsonb) to authenticated;

-- 0125 · post_invoice: la línea de la factura emitida guarda el producto (y sus cajas en quantity)
CREATE OR REPLACE FUNCTION erp.post_invoice(p jsonb)
 RETURNS TABLE(invoice_id uuid, invoice_no text, entry_no integer)
 LANGUAGE plpgsql
 SET jit TO 'off'
AS $function$
declare
  v_company   uuid := (p->>'company_id')::uuid;
  v_type      text := p->>'invoice_type';
  v_kind      text := coalesce(p->>'document_kind', 'invoice');
  v_date      date := (p->>'invoice_date')::date;
  v_posting   date := coalesce((p->>'posting_date')::date, (p->>'invoice_date')::date);
  v_ext       text := nullif(btrim(p->>'external_document_no'), '');
  v_desc      text := nullif(btrim(p->>'description'), '');
  v_corr      uuid := nullif(p->>'corrected_invoice_id', '')::uuid;
  v_corr_ref  text := nullif(btrim(p->>'corrected_reference'), '');
  v_partner   erp.business_partners;
  v_fy        erp.fiscal_years;
  v_entry     uuid;
  v_inv       uuid;
  v_no        text;
  v_seq       int;
  v_prefix    text;
  v_base      numeric;
  v_tax       numeric;
  v_entry_no  int;
  v_lines     jsonb;
  v_taxes     jsonb;
  c           erp.invoices;
  v_wh_code   text := nullif(btrim(p->>'withholding_code'), '');
  v_wh_base   numeric;
  v_wh_amt    numeric;
  v_surcharge numeric;
begin
  if not erp.can_write(v_company) then
    raise exception 'No permission to register invoices in this company';
  end if;
  if v_date is null then
    raise exception 'The invoice date is required';
  end if;
  if v_posting < v_date then
    raise exception 'The posting date cannot be earlier than the invoice date';
  end if;
  if v_type = 'purchase' and v_ext is null then
    raise exception 'Enter the vendor invoice number';
  end if;

  select * into v_partner from erp.business_partners where id = (p->>'partner_id')::uuid and company_id = v_company;

  -- Rectificativa: debe identificar la factura que corrige (del mismo tercero y tipo)
  if v_kind = 'credit_memo' then
    if v_corr is null and v_corr_ref is null then
      raise exception 'A credit memo must identify the invoice it corrects';
    end if;
    if v_corr is not null then
      select * into c from erp.invoices where id = v_corr;
      if c.id is null or c.company_id <> v_company or c.partner_id <> v_partner.id
         or c.invoice_type <> v_type or c.document_kind <> 'invoice' then
        raise exception 'The corrected invoice must be an invoice of the same partner';
      end if;
    end if;
  end if;

  select * into v_fy from erp.fiscal_years
  where company_id = v_company and v_posting between starting_date and ending_date;
  if v_fy.id is null then
    raise exception 'No fiscal year for date %', v_posting;
  end if;

  -- Cálculo (valida líneas, cuentas, tipos y regla del lado)
  select jsonb_agg(to_jsonb(e)) into v_lines from erp.invoice_entry_lines(p) e;
  select e.tax_base, case when v_type = 'purchase' then e.credit - e.debit else e.debit - e.credit end
    into v_wh_base, v_wh_amt
  from jsonb_to_recordset(v_lines) as e(tax_base numeric, debit numeric, credit numeric, line_role text)
  where e.line_role = 'withholding';

  -- Numeración correlativa por serie y ejercicio (F/R ventas · C/CR compras), sin huecos
  v_prefix := case v_type || '/' || v_kind
                when 'sale/invoice' then 'F' when 'sale/credit_memo' then 'R'
                when 'purchase/invoice' then 'C' else 'CR' end;
  perform pg_advisory_xact_lock(hashtext('invoice/' || v_company || '/' || v_prefix || '/' || v_fy.year));
  select coalesce(max(split_part(i.invoice_no, '-', 3)::int), 0) + 1 into v_seq
  from erp.invoices i
  where i.company_id = v_company and i.invoice_type = v_type and i.invoice_no like v_prefix || '-' || v_fy.year || '-%';
  v_no := v_prefix || '-' || v_fy.year || '-' || lpad(v_seq::text, 4, '0');

  -- Asiento
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
  values (v_company, v_fy.id, v_posting,
          coalesce(v_desc, case v_kind when 'credit_memo' then 'Rectificativa ' else 'Factura ' end
                           || coalesce(v_ext, v_no) || ' · ' || v_partner.name),
          case v_type when 'sale' then v_no else v_ext end)
  returning id into v_entry;

  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id,
                                 tax_code, tax_base, description)
  select v_entry, v_company, e.line_no, e.gl_account_id, e.debit, e.credit, v_partner.id,
         case when e.line_role = 'tax' then e.tax_code end, e.tax_base, e.description
  from jsonb_to_recordset(v_lines) as e(line_no int, gl_account_id uuid, debit numeric, credit numeric,
                                        tax_code text, tax_base numeric, line_role text, description text)
  where e.line_role <> 'tax_exempt';

  v_entry_no := erp.post_entry(v_entry);

  -- Resumen por tipo de impuesto con signo (negativo si reduce: rectificativas, devoluciones…)
  --   tax_amount: cuota (en ISP, la autorrepercutida) · surcharge_amount: recargo de equivalencia · deductible: ¿se deduce?
  select jsonb_agg(jsonb_build_object('tax_code', x.tax_code, 'tax_base', x.tax_base, 'tax_amount', x.tax_amount,
           'surcharge_amount', x.surcharge, 'deductible', x.deductible, 'reverse_charge', x.rc,
           'deductible_amount', x.deductible_amount))
    into v_taxes
  from (
    select e.tax_code, max(e.tax_base) as tax_base,
           coalesce(sum(e.sgn) filter (where e.line_role in ('tax', 'tax_nd')), 0) as tax_amount,
           coalesce(sum(e.sgn) filter (where e.line_role in ('surcharge', 'surcharge_nd')), 0) as surcharge,
           coalesce(sum(e.sgn) filter (where e.line_role = 'tax'), 0) as deductible_amount,
           not bool_or(e.line_role in ('tax_nd', 'surcharge_nd')) as deductible,
           bool_or(e.line_role = 'tax_rc') as rc
    from (select e.*, case when (v_type = 'purchase') = (e.debit > 0) then e.debit + e.credit else -(e.debit + e.credit) end as sgn
          from jsonb_to_recordset(v_lines) as e(tax_code text, tax_base numeric, debit numeric, credit numeric, line_role text)
          where e.line_role in ('tax', 'tax_exempt', 'tax_nd', 'tax_rc', 'surcharge', 'surcharge_nd')) e
    group by e.tax_code) x;
  -- Total de la factura: lo que cobra el proveedor (en ISP la cuota no la cobra él)
  select sum(x.tax_base), sum(x.tax_amount) filter (where not x.reverse_charge), sum(x.surcharge_amount)
    into v_base, v_tax, v_surcharge
  from jsonb_to_recordset(v_taxes) as x(tax_base numeric, tax_amount numeric, surcharge_amount numeric, reverse_charge boolean);
  v_tax := coalesce(v_tax, 0); v_surcharge := coalesce(v_surcharge, 0);

  perform set_config('erp.invoice_engine', 'on', true);
  insert into erp.invoices (company_id, fiscal_year_id, invoice_type, document_kind, invoice_no, external_document_no,
                            partner_id, invoice_date, posting_date, description, corrected_invoice_id, corrected_reference,
                            total_base, total_tax, total_amount, entry_id,
                            withholding_code, withholding_base, withholding_amount, total_surcharge, is_advance)
  values (v_company, v_fy.id, v_type, v_kind, v_no, v_ext, v_partner.id, v_date, v_posting,
          coalesce(v_desc, ''), v_corr, v_corr_ref, v_base, v_tax, v_base + v_tax + v_surcharge, v_entry,
          case when v_wh_amt is not null then v_wh_code end, v_wh_base, coalesce(v_wh_amt, 0), v_surcharge,
          erp.invoice_is_advance(p))   -- 0103: factura de anticipo
  returning id into v_inv;

  insert into erp.invoice_lines (invoice_id, company_id, line_no, gl_account_id, description, amount, tax_code, sign,
                                 advance_invoice_id, material_id, quantity, product_id)
  select v_inv, v_company, e.src_line, e.gl_account_id, e.description, e.amount, e.tax_code, e.sign,
         case when erp.invoice_is_advance(p) then null   -- 0105 · SEG-34: la factura de anticipo no descuenta nada
              else nullif(p->'lines'->(e.src_line - 1)->>'advance_invoice_id', '')::uuid end,   -- 0103: la línea que descuenta un anticipo
         (select m.id from erp.materials m where m.company_id = v_company
           and m.code = upper(btrim(p->'lines'->(e.src_line - 1)->>'material'))),   -- 0120: material del almacén
         nullif(p->'lines'->(e.src_line - 1)->>'quantity', '')::numeric,
         (select cp.id from erp.cost_products cp where cp.company_id = v_company
           and cp.code = upper(btrim(p->'lines'->(e.src_line - 1)->>'product')))   -- 0125: producto vendido (cajas)
  from jsonb_to_recordset(v_lines) as e(src_line int, gl_account_id uuid, description text, amount numeric,
                                        tax_code text, sign int, line_role text)
  where e.line_role = 'base';

  insert into erp.invoice_tax_lines (invoice_id, company_id, tax_code, tax_base, tax_amount, surcharge_amount, deductible,
                                     deductible_amount)
  select v_inv, v_company, x.tax_code, x.tax_base, x.tax_amount, x.surcharge_amount, x.deductible,
         case when v_type = 'purchase' then x.deductible_amount else 0 end
  from jsonb_to_recordset(v_taxes) as x(tax_code text, tax_base numeric, tax_amount numeric, surcharge_amount numeric,
                                        deductible boolean, deductible_amount numeric);
  -- 0120 · la factura de compra con material crea su entrada en el kárdex
  if exists (select 1 from jsonb_array_elements(coalesce(p->'lines', '[]')) x where nullif(btrim(x->>'material'), '') is not null) then
    perform erp.stock_invoice_lines(v_inv, p);
  end if;
  -- 0125 · la factura emitida con producto guarda las cajas vendidas (el pronóstico las lee)
  if exists (select 1 from jsonb_array_elements(coalesce(p->'lines', '[]')) x where nullif(btrim(x->>'product'), '') is not null) then
    perform erp.invoice_product_check(v_inv, p);
  end if;
  perform set_config('erp.invoice_engine', 'off', true);

  return query select v_inv, v_no, v_entry_no;
exception
  when unique_violation then
    raise exception 'Invoice % of % is already registered', v_ext, v_partner.name;
end $function$
;


-- ---------------------------------------------------------------------
-- 3) La nómina del mes en borrador (§2.3): se calcula con la plantilla y el convenio, sin contabilizar
-- ---------------------------------------------------------------------
-- Toda la plantilla del mes, como en erp.run_payroll, salvo que quien tiene finiquito en el mes cuenta su mes normal
-- (el finiquito solo añade sus vacaciones, su Seguridad Social y su indemnización: van aparte, como extraordinarios).
-- No escribe nada: ni recibos, ni asiento.
create or replace function erp.payroll_preview(p_company uuid, p_month date)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare v_period date; v_start date; v jsonb;
begin
  if p_company is null or not erp.can_report(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_month is null then raise exception 'The month is required'; end if;
  v_period := (date_trunc('month', p_month) + interval '1 month - 1 day')::date;
  v_start := date_trunc('month', p_month)::date;
  with emp as (
    select x.*, erp.payslip_calc(x.id, v_period) as c from erp.employees x
    where x.company_id = p_company and x.hire_date <= v_period and (x.end_date is null or x.end_date >= v_start)),
  rows as (
    select e.code, e.name, (e.c->>'salary')::numeric as salary, (e.c->>'extra_accrual')::numeric as extra,
           (e.c->>'ss_employer')::numeric as ss, (e.c->>'employer_cost')::numeric as cost,
           exists (select 1 from erp.terminations t where t.employee_id = e.id and t.status = 'posted'
                   and t.termination_date between v_start and v_period) as leaving
    from emp e)
  select jsonb_build_object('period', v_period, 'status', 'draft',
           'posted', exists (select 1 from erp.payroll_runs r where r.company_id = p_company and r.period = v_period
                             and r.kind = 'monthly' and r.status = 'posted'),
           'hours', exists (select 1 from erp.payroll_hours h where h.company_id = p_company and h.period = v_period),
           'employees', coalesce(jsonb_agg(jsonb_build_object('code', code, 'name', name, 'salary', salary, 'extra_accrual', extra,
                          'ss_employer', ss, 'employer_cost', cost, 'leaving', leaving) order by code), '[]'),
           'gross', coalesce(sum(salary + extra), 0), 'ss_employer', coalesce(sum(ss), 0), 'employer_cost', coalesce(sum(cost), 0))
  into v from rows;
  return v;
end $$;
revoke all on function erp.payroll_preview(uuid, date) from public, anon;
grant execute on function erp.payroll_preview(uuid, date) to authenticated;

-- La amortización de un mes, activo a activo, del cuadro del inmovilizado (interna)
create or replace function erp.forecast_depreciation(p_company uuid, p_month date)
returns table (code text, name text, account text, amount numeric)
language sql stable security definer set search_path = erp, public as $$
  select a.code, a.name, g.account_no,
         round(erp.asset_depr_at(a.id, (date_trunc('month', p_month) + interval '1 month - 1 day')::date)
               - erp.asset_depr_at(a.id, (date_trunc('month', p_month) - interval '1 day')::date), 2)
  from erp.fixed_assets a join erp.gl_accounts g on g.id = a.expense_account_id
  where a.company_id = p_company and a.start_date <= (date_trunc('month', p_month) + interval '1 month - 1 day')::date
    and (a.disposal_date is null or a.disposal_date >= date_trunc('month', p_month)::date);
$$;
revoke all on function erp.forecast_depreciation(uuid, date) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 4) La previsión de gestión de un mes a una fecha de corte (§2)
-- ---------------------------------------------------------------------
-- Devuelve la tabla (real, comprometido, estimado, previsión y presupuesto), los productos, cada línea con su tipo y
-- su origen (para el zoom) y la explicación frente al presupuesto. Positivo = gana; el puente, previsión − presupuesto.
create or replace function erp.forecast_month(p_company uuid, p_cutoff date)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare
  v_start date; v_end date; v_elapsed int; v_left int; v_days int; v_year int; v_month int;
  v_lines jsonb; v_products jsonb; v_payroll jsonb; b erp.budgets; bp jsonb;
  s_a numeric; s_c numeric; s_e numeric; v_a numeric; v_c numeric; v_e numeric; sv_a numeric; sv_e numeric;
  f_a numeric; f_c numeric; x_a numeric; x_c numeric; v_boxes numeric;
  v_margin numeric; v_fixed numeric; v_extra numeric; v_result numeric;
  v_price numeric; v_volume numeric; v_mix numeric; v_sell numeric; v_bmargin numeric; v_bboxes numeric;
begin
  if p_company is null or not erp.can_report(p_company) then raise exception 'Company not found (or no permission)'; end if;
  if p_cutoff is null then raise exception 'The cut-off date is required'; end if;
  v_start := date_trunc('month', p_cutoff)::date;
  v_end := (v_start + interval '1 month - 1 day')::date;
  v_days := extract(day from v_end)::int;
  v_elapsed := extract(day from p_cutoff)::int;
  v_left := v_days - v_elapsed;
  v_year := extract(year from p_cutoff)::int; v_month := extract(month from p_cutoff)::int;

  -- Las ventas por producto: lo facturado hasta el corte, lo confirmado y lo estimado por ritmo (§2.2 a §2.4)
  with prod as (
    select p.id, p.code, p.name, p.name_en, p.sort, p.sale_price,
           coalesce((select round(sum(l.amount), 4) from erp.cost_variable_lines(p_company, v_year) l where l.product_id = p.id), 0) as vc
    from erp.cost_products p where p.company_id = p_company),
  inv as (
    select il.product_id, sum(il.sign * coalesce(il.quantity, 0) * case when i.document_kind = 'credit_memo' then -1 else 1 end) as boxes,
           sum(il.sign * il.amount * case when i.document_kind = 'credit_memo' then -1 else 1 end) as amount
    from erp.invoice_lines il join erp.invoices i on i.id = il.invoice_id
    where il.company_id = p_company and il.product_id is not null and i.invoice_type = 'sale'
      and i.invoice_date between v_start and p_cutoff
    group by il.product_id),
  ord as (
    select o.product_id, sum(o.boxes) as boxes, sum(round(o.boxes * o.price, 2)) as amount
    from erp.customer_orders o
    where o.company_id = p_company and o.status = 'confirmed' and o.delivery_date > p_cutoff and o.delivery_date <= v_end
    group by o.product_id),
  calc as (
    select prod.*, coalesce(inv.boxes, 0) as r_boxes, coalesce(inv.amount, 0) as r_sales,
           coalesce(ord.boxes, 0) as c_boxes, coalesce(ord.amount, 0) as c_sales,
           case when v_elapsed > 0 then floor(coalesce(inv.boxes, 0) * v_left / v_elapsed) else 0 end as pace,
           greatest(case when v_elapsed > 0 then floor(coalesce(inv.boxes, 0) * v_left / v_elapsed - coalesce(ord.boxes, 0)) else 0 end, 0) as e_boxes,
           case when coalesce(inv.boxes, 0) > 0 then round(inv.amount / inv.boxes, 4) else prod.sale_price end as e_price
    from prod left join inv on inv.product_id = prod.id left join ord on ord.product_id = prod.id)
  select jsonb_agg(jsonb_build_object('product', code, 'name', name, 'name_en', name_en,
           'actual_boxes', r_boxes, 'committed_boxes', c_boxes, 'pace_boxes', pace + 0, 'estimated_boxes', e_boxes,
           'total_boxes', r_boxes + c_boxes + e_boxes, 'variable_cost', vc, 'estimated_price', e_price,
           'actual_sales', r_sales, 'committed_sales', c_sales, 'estimated_sales', round(e_boxes * e_price, 2),
           'actual_variable', round(r_boxes * vc, 2), 'committed_variable', round(c_boxes * vc, 2),
           'estimated_variable', round(e_boxes * vc, 2)) order by sort, code)
  into v_products
  from calc where r_boxes <> 0 or c_boxes <> 0 or e_boxes <> 0;
  v_products := coalesce(v_products, '[]');

  -- Las líneas: cada importe con su sección, su tipo y su origen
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

  -- Costes variables de venta (AF-82): lo contabilizado hasta el corte en cuentas de servicios exteriores variables de
  -- administración y venta (por defecto, la 624); el resto, en proporción a las ventas que faltan
  select coalesce(sum(jl.debit - jl.credit), 0) into sv_a
  from erp.journal_lines jl join erp.journal_entries je on je.id = jl.entry_id join erp.gl_accounts g on g.id = jl.gl_account_id
  where je.company_id = p_company and je.posting_date between v_start and p_cutoff and g.account_no like '62%'
    and erp.expense_behaviour_of(p_company, 'admin', g.account_no) = 'variable';
  sv_e := case when s_a <> 0 then round(sv_a * (s_c + s_e) / s_a, 2) else 0 end;
  if sv_a <> 0 then
    v_lines := v_lines || jsonb_build_array(jsonb_build_object('section', 'selling_variable', 'concept', 'Costes variables de venta',
      'account', '62', 'amount', sv_a, 'kind', 'actual', 'source', 'journal'));
  end if;
  if sv_e <> 0 then
    v_lines := v_lines || jsonb_build_array(jsonb_build_object('section', 'selling_variable', 'concept', 'Costes variables de venta',
      'account', '62', 'amount', sv_e, 'kind', 'estimated', 'source', 'pace'));
  end if;

  -- Los fijos del mes (§2.3): nómina en borrador, amortización y contratos; devengado = × días transcurridos / días
  v_payroll := erp.payroll_preview(p_company, v_start);
  with f as (
    select 'Nómina del mes (borrador)' as concept, '64' as account, 'payroll' as source, (v_payroll->>'employer_cost')::numeric as amount, 1 as o
    union all
    select 'Amortización · ' || d.name, d.account, 'assets', d.amount, 2 from erp.forecast_depreciation(p_company, v_start) d
    union all
    select c.concept, c.account, 'contracts', c.amount, 3 from erp.fixed_contracts c
    where c.company_id = p_company and c.start_date <= v_end and (c.end_date is null or c.end_date >= v_start)),
  -- lo devengado es el total de los fijos × días transcurridos / días del mes; cada línea, lo suyo redondeado, y la
  -- primera (la nómina) absorbe el céntimo del redondeo
  f1 as (select f.*, row_number() over (order by f.o, f.account, f.concept) as rn, round(f.amount * v_elapsed / v_days, 2) as acc0
         from f where f.amount <> 0),
  g as (select f1.*, f1.acc0 + case when f1.rn = 1
                       then round(sum(f1.amount) over () * v_elapsed / v_days, 2) - sum(f1.acc0) over () else 0 end as accrued
        from f1)
  select v_lines || coalesce(jsonb_agg(z.l order by z.k, z.rn), '[]')
  into v_lines
  from (select g.rn, 1 as k, jsonb_build_object('section', 'fixed', 'concept', g.concept, 'account', g.account, 'amount', g.accrued,
               'kind', 'actual', 'source', g.source, 'month_amount', g.amount) as l from g where g.accrued <> 0
        union all
        select g.rn, 2, jsonb_build_object('section', 'fixed', 'concept', g.concept, 'account', g.account, 'amount', g.amount - g.accrued,
               'kind', 'committed', 'source', g.source, 'month_amount', g.amount) from g where g.amount - g.accrued <> 0) z;

  -- Finiquitos y otras salidas decididas del mes (§2.3): lo que añade el finiquito a un mes normal (vacaciones no
  -- disfrutadas, su Seguridad Social e indemnización). Real si su fecha ya pasó; si no, comprometido.
  select v_lines || coalesce(jsonb_agg(jsonb_build_object('section', 'extraordinary', 'concept', z.concept || ' · ' || z.name,
           'account', z.account, 'amount', z.amount, 'kind', case when z.d <= p_cutoff then 'actual' else 'committed' end,
           'source', 'termination', 'employee', z.name, 'date', z.d) order by z.d, z.name, z.o), '[]')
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

  select coalesce(sum((l->>'amount')::numeric) filter (where l->>'section' = 'fixed' and l->>'kind' = 'actual'), 0),
         coalesce(sum((l->>'amount')::numeric) filter (where l->>'section' = 'fixed' and l->>'kind' = 'committed'), 0),
         coalesce(sum((l->>'amount')::numeric) filter (where l->>'section' = 'extraordinary' and l->>'kind' = 'actual'), 0),
         coalesce(sum((l->>'amount')::numeric) filter (where l->>'section' = 'extraordinary' and l->>'kind' = 'committed'), 0)
  into f_a, f_c, x_a, x_c from jsonb_array_elements(v_lines) l;

  v_margin := (s_a + s_c + s_e) - (v_a + v_c + v_e) - (sv_a + sv_e);
  v_fixed := f_a + f_c; v_extra := x_a + x_c;
  v_result := v_margin - v_fixed - v_extra;

  -- Frente al presupuesto del mes (§2.6): margen (precio, volumen, mezcla y costes de venta), fijos y extraordinarios
  select * into b from erp.budgets where company_id = p_company and year = v_year;
  if found then
    bp := erp.budget_pyg(b.id, v_month);
    v_bmargin := (bp->>'margin')::numeric; v_bboxes := (bp->>'boxes')::numeric;
    select coalesce(sum(round(((x->>'actual_sales')::numeric + (x->>'committed_sales')::numeric + (x->>'estimated_sales')::numeric)
                              - (x->>'total_boxes')::numeric * coalesce(bl.price, 0), 2)) filter (where bl.price is not null), 0)
    into v_price
    from jsonb_array_elements(v_products) x
    left join lateral (select l.price from erp.budget_sales_lines(b.id) l where l.month = v_month and l.code = x->>'product') bl on true;
    v_sell := -(sv_a + sv_e);
    v_volume := case when v_bboxes > 0 then round((v_boxes - v_bboxes) * v_bmargin / v_bboxes, 2) else 0 end;
    v_mix := (v_margin - v_bmargin) - v_price - v_volume - v_sell;
  end if;

  return jsonb_build_object(
    'company_id', p_company, 'year', v_year, 'month', v_month, 'cutoff_date', p_cutoff,
    'days', jsonb_build_object('elapsed', v_elapsed, 'left', v_left, 'total', v_days),
    'products', v_products, 'lines', v_lines,
    'payroll', v_payroll,
    'rows', jsonb_build_object(
      'sales', jsonb_build_object('actual', s_a, 'committed', s_c, 'estimated', s_e, 'total', s_a + s_c + s_e, 'budget', bp->'sales'),
      'variable', jsonb_build_object('actual', v_a, 'committed', v_c, 'estimated', v_e, 'total', v_a + v_c + v_e, 'budget', bp->'variable'),
      'selling_variable', jsonb_build_object('actual', sv_a, 'committed', 0, 'estimated', sv_e, 'total', sv_a + sv_e, 'budget', case when bp is not null then 0 end),
      'margin', jsonb_build_object('actual', s_a - v_a - sv_a, 'committed', s_c - v_c, 'estimated', s_e - v_e - sv_e, 'total', v_margin, 'budget', bp->'margin'),
      'fixed', jsonb_build_object('actual', f_a, 'committed', f_c, 'estimated', 0, 'total', v_fixed, 'budget', bp->'fixed'),
      'extraordinary', jsonb_build_object('actual', x_a, 'committed', x_c, 'estimated', 0, 'total', v_extra, 'budget', case when bp is not null then 0 end),
      'result', jsonb_build_object('actual', s_a - v_a - sv_a - f_a - x_a, 'committed', s_c - v_c - f_c - x_c, 'estimated', s_e - v_e - sv_e,
                                   'total', v_result, 'budget', bp->'result')),
    'boxes', jsonb_build_object('total', v_boxes, 'budget', bp->'boxes'),
    'estimated_share', case when (s_a + s_c + s_e) <> 0 then round(s_e / (s_a + s_c + s_e) * 100, 1) else 0 end,
    'has_budget', bp is not null,
    'budget_info', case when bp is not null then jsonb_build_object('id', b.id, 'year', b.year, 'status', b.status) end,
    'vs_budget', case when bp is not null then jsonb_build_object(
      'margin', v_margin - v_bmargin, 'price', v_price, 'volume', v_volume, 'mix', v_mix, 'selling', v_sell,
      'fixed', (bp->>'fixed')::numeric - v_fixed, 'extraordinary', -v_extra,
      'total', v_result - (bp->>'result')::numeric) end);
end $$;
revoke all on function erp.forecast_month(uuid, date) from public, anon;
grant execute on function erp.forecast_month(uuid, date) to authenticated;

-- ---------------------------------------------------------------------
-- 5) Guardar la foto (§2.5) y leer las fotos
-- ---------------------------------------------------------------------
-- {company_id, cutoff_date}: calcula la previsión y la guarda con todas sus líneas. No toca nada más.
create or replace function erp.save_forecast(p jsonb)
returns jsonb
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v_company uuid := (p->>'company_id')::uuid; v_cut date := (p->>'cutoff_date')::date; f jsonb; v_id uuid; n int;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_cut is null then raise exception 'The cut-off date is required'; end if;
  f := erp.forecast_month(v_company, v_cut);
  insert into erp.forecast_runs (company_id, year, month, cutoff_date, result, budget_result, summary, created_by)
  values (v_company, (f->>'year')::int, (f->>'month')::int, v_cut, (f#>>'{rows,result,total}')::numeric,
          nullif(f#>>'{rows,result,budget}', '')::numeric, f - 'lines', auth.uid())
  returning id into v_id;
  insert into erp.forecast_lines (run_id, company_id, line_no, section, concept, account, product, quantity, amount, kind, source)
  select v_id, v_company, o, l->>'section', l->>'concept', l->>'account', l->>'product', nullif(l->>'quantity', '')::numeric,
         (l->>'amount')::numeric, l->>'kind', l->>'source'
  from jsonb_array_elements(f->'lines') with ordinality t(l, o);
  get diagnostics n = row_count;
  insert into erp.forecast_settings (company_id, cutoff_date) values (v_company, v_cut)
  on conflict (company_id) do update set cutoff_date = excluded.cutoff_date;
  return jsonb_build_object('id', v_id, 'lines', n, 'result', (f#>>'{rows,result,total}')::numeric);
end $$;
revoke all on function erp.save_forecast(jsonb) from public, anon;
grant execute on function erp.save_forecast(jsonb) to authenticated;

-- La fecha de corte que se propone y las fotos guardadas de una empresa (las más nuevas primero)
create or replace function erp.forecast_snapshots(p_company uuid)
returns jsonb
language sql stable security definer set search_path = erp, public as $$
  select case when not erp.can_read(p_company) then jsonb_build_object('default_cutoff', null, 'snapshots', '[]'::jsonb) else
    jsonb_build_object('default_cutoff', coalesce((select s.cutoff_date from erp.forecast_settings s where s.company_id = p_company), current_date),
    'snapshots', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'year', r.year, 'month', r.month, 'cutoff_date', r.cutoff_date,
                'result', r.result, 'budget_result', r.budget_result, 'created_at', r.created_at,
                'lines', (select count(*) from erp.forecast_lines l where l.run_id = r.id)) order by r.created_at desc)
              from erp.forecast_runs r where r.company_id = p_company), '[]'::jsonb)) end;
$$;
revoke all on function erp.forecast_snapshots(uuid) from public, anon;
grant execute on function erp.forecast_snapshots(uuid) to authenticated;

-- ---------------------------------------------------------------------
-- 6) El zoom de cada importe a su origen (§4)
-- ---------------------------------------------------------------------
-- {company_id, cutoff_date, section, kind, product?}: las facturas, los pedidos, la nómina en borrador, el cuadro de
-- amortización, los contratos o el finiquito que hay detrás del importe.
create or replace function erp.forecast_zoom(p jsonb)
returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare
  v_company uuid := (p->>'company_id')::uuid; v_cut date := (p->>'cutoff_date')::date; v_section text := p->>'section';
  v_kind text := p->>'kind'; v_product text := nullif(p->>'product', ''); v_start date; v_end date; f jsonb; r jsonb := '[]';
begin
  if v_company is null or not erp.can_report(v_company) then raise exception 'Company not found (or no permission)'; end if;
  if v_cut is null then raise exception 'The cut-off date is required'; end if;
  v_start := date_trunc('month', v_cut)::date; v_end := (v_start + interval '1 month - 1 day')::date;
  f := erp.forecast_month(v_company, v_cut);
  if v_section in ('sales', 'variable') and v_kind = 'actual' then
    select coalesce(jsonb_agg(jsonb_build_object('type', 'invoice', 'date', i.invoice_date, 'document', i.invoice_no,
             'partner', bp.name, 'product', cp.code, 'boxes', il.quantity, 'amount', il.amount, 'description', il.description)
             order by i.invoice_date, i.invoice_no, il.line_no), '[]')
    into r
    from erp.invoice_lines il join erp.invoices i on i.id = il.invoice_id join erp.cost_products cp on cp.id = il.product_id
    left join erp.business_partners bp on bp.id = i.partner_id
    where il.company_id = v_company and i.invoice_type = 'sale' and i.invoice_date between v_start and v_cut
      and (v_product is null or cp.code = v_product);
  elsif v_section in ('sales', 'variable') and v_kind = 'committed' then
    select coalesce(jsonb_agg(jsonb_build_object('type', 'order', 'date', o.delivery_date, 'document', o.order_no,
             'partner', bp.name, 'product', cp.code, 'boxes', o.boxes, 'price', o.price, 'amount', round(o.boxes * o.price, 2))
             order by o.delivery_date, o.order_no, cp.sort), '[]')
    into r
    from erp.customer_orders o join erp.cost_products cp on cp.id = o.product_id left join erp.business_partners bp on bp.id = o.partner_id
    where o.company_id = v_company and o.status = 'confirmed' and o.delivery_date > v_cut and o.delivery_date <= v_end
      and (v_product is null or cp.code = v_product);
  elsif v_section in ('sales', 'variable') and v_kind = 'estimated' then
    select coalesce(jsonb_agg(jsonb_build_object('type', 'pace', 'product', x->>'product', 'name', x->>'name',
             'actual_boxes', (x->>'actual_boxes')::numeric, 'elapsed', (f#>>'{days,elapsed}')::int, 'left', (f#>>'{days,left}')::int,
             'pace_boxes', (x->>'pace_boxes')::numeric, 'committed_boxes', (x->>'committed_boxes')::numeric,
             'estimated_boxes', (x->>'estimated_boxes')::numeric, 'price', (x->>'estimated_price')::numeric,
             'variable_cost', (x->>'variable_cost')::numeric, 'amount', (x->>'estimated_sales')::numeric)), '[]')
    into r from jsonb_array_elements(f->'products') x where v_product is null or x->>'product' = v_product;
  elsif v_section = 'fixed' then
    r := jsonb_build_object('payroll', f->'payroll',
      'assets', (select coalesce(jsonb_agg(jsonb_build_object('code', d.code, 'name', d.name, 'account', d.account, 'amount', d.amount)), '[]')
                 from erp.forecast_depreciation(v_company, v_start) d),
      'contracts', (select coalesce(jsonb_agg(jsonb_build_object('concept', c.concept, 'concept_en', c.concept_en, 'account', c.account,
                      'amount', c.amount, 'start_date', c.start_date) order by c.account), '[]')
                    from erp.fixed_contracts c where c.company_id = v_company and c.start_date <= v_end and (c.end_date is null or c.end_date >= v_start)),
      'days', f->'days');
  elsif v_section = 'extraordinary' then
    select coalesce(jsonb_agg(l), '[]') into r from jsonb_array_elements(f->'lines') l where l->>'section' = 'extraordinary';
  elsif v_section = 'selling_variable' then
    select coalesce(jsonb_agg(l), '[]') into r from jsonb_array_elements(f->'lines') l where l->>'section' = 'selling_variable';
  else
    raise exception 'Unknown forecast amount: % %', v_section, v_kind;
  end if;
  return jsonb_build_object('section', v_section, 'kind', v_kind, 'product', v_product, 'items', r);
end $$;
revoke all on function erp.forecast_zoom(jsonb) from public, anon;
grant execute on function erp.forecast_zoom(jsonb) to authenticated;

-- ---------------------------------------------------------------------
-- 7) Pedidos confirmados y contratos fijos
-- ---------------------------------------------------------------------
-- {company_id, order_no, partner_id?, product (código), boxes, price, delivery_date, status?, note?}. Un pedido no se
-- borra: se cancela (status = cancelled).
create or replace function erp.save_customer_order(p jsonb)
returns uuid
language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid := (p->>'company_id')::uuid; v_prod uuid; v_id uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  select id into v_prod from erp.cost_products where company_id = v_company and code = upper(btrim(p->>'product'));
  if v_prod is null then raise exception 'Unknown product: %', p->>'product'; end if;
  if nullif(btrim(p->>'order_no'), '') is null then raise exception 'The order number is required'; end if;
  if coalesce((p->>'boxes')::numeric, 0) <= 0 then raise exception 'The order needs its boxes'; end if;
  if (p->>'delivery_date') is null then raise exception 'The delivery date is required'; end if;
  if (p->>'partner_id') is not null and not exists (select 1 from erp.business_partners bp where bp.id = (p->>'partner_id')::uuid and bp.company_id = v_company) then
    raise exception 'Unknown customer';
  end if;
  insert into erp.customer_orders (company_id, order_no, partner_id, product_id, boxes, price, delivery_date, status, note)
  values (v_company, btrim(p->>'order_no'), (p->>'partner_id')::uuid, v_prod, (p->>'boxes')::numeric, coalesce((p->>'price')::numeric, 0),
          (p->>'delivery_date')::date, coalesce(p->>'status', 'confirmed'), p->>'note')
  on conflict (company_id, order_no, product_id) do update set partner_id = excluded.partner_id, boxes = excluded.boxes,
    price = excluded.price, delivery_date = excluded.delivery_date, status = excluded.status, note = excluded.note
  returning id into v_id;
  return v_id;
end $$;
revoke all on function erp.save_customer_order(jsonb) from public, anon;
grant execute on function erp.save_customer_order(jsonb) to authenticated;

-- {company_id, concept, concept_en?, scope, account, amount, start_date, end_date?}
create or replace function erp.save_fixed_contract(p jsonb)
returns uuid
language plpgsql security definer set search_path = erp, public as $$
declare v_company uuid := (p->>'company_id')::uuid; v_id uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if nullif(btrim(p->>'concept'), '') is null then raise exception 'The concept is required'; end if;
  insert into erp.fixed_contracts (company_id, concept, concept_en, scope, account, amount, start_date, end_date)
  values (v_company, btrim(p->>'concept'), p->>'concept_en', coalesce(p->>'scope', 'factory'), btrim(p->>'account'),
          (p->>'amount')::numeric, (p->>'start_date')::date, (p->>'end_date')::date)
  on conflict (company_id, concept, start_date) do update set concept_en = excluded.concept_en, scope = excluded.scope,
    account = excluded.account, amount = excluded.amount, end_date = excluded.end_date
  returning id into v_id;
  return v_id;
end $$;
revoke all on function erp.save_fixed_contract(jsonb) from public, anon;
grant execute on function erp.save_fixed_contract(jsonb) to authenticated;

-- ---------------------------------------------------------------------
-- 8) El caso «Salsas Laurisilva» a 15-05-2026 (§3)
-- ---------------------------------------------------------------------
-- 34. Ventas facturadas del 1 al 15 de mayo: R 210 · V 135 · P 45 cajas (24.120). 35. Pedidos confirmados para la
-- segunda quincena (R 120 · V 90 · P 40), las horas de mayo (las de abril) y los contratos de seguro y gestoría.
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
end $$;
revoke all on function erp.forecast_case_salsas(uuid) from public, anon;
grant execute on function erp.forecast_case_salsas(uuid) to authenticated;

-- 0125 · el caso, al final de la nómina: el pronóstico del 15 de mayo
CREATE OR REPLACE FUNCTION erp.cost_case_salsas_payroll(e uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare x record; v_emp uuid; o jsonb;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.payroll_runs where company_id = e and period = '2026-04-30' and status = 'posted') then return; end if;
  update erp.companies set payroll_address = 'Polígono Industrial Ficticio, nave 7 · 38000 Santa Cruz de Tenerife (ficticio)',
    payroll_ccc = '38 1234567 89 (ficticio)' where id = e;
  perform erp.save_agreement(jsonb_build_object('company_id', e, 'year', 2026, 'name', 'Convenio de práctica 2026 (ficticio)',
    'seniority_amount', 30, 'seniority_years', 3, 'extra_payments', 2, 'extra_prorated', true, 'extra_with_seniority', true,
    'overtime_price', 15,
    'groups', '[{"code": "JEFE", "name": "Jefe de planta", "name_en": "Plant manager", "ss_group": 3, "base_salary": 1700},
                {"code": "OFADM", "name": "Oficial administrativo", "name_en": "Administrative officer", "ss_group": 5, "base_salary": 1450},
                {"code": "OF1", "name": "Oficial 1.ª de fábrica", "name_en": "First-class factory worker", "ss_group": 8, "base_salary": 1400},
                {"code": "PEON", "name": "Peón", "name_en": "Labourer", "ss_group": 10, "base_salary": 1300, "salary_unit": "day"}]'::jsonb,
    'bonuses', '[{"code": "TRANSP", "name": "Plus de transporte", "name_en": "Transport allowance", "amount": 60, "contributes": true,
                  "salary_kind": "non_salary", "tax": "taxable", "unit": "month", "variable": false}]'::jsonb));
  for x in select * from (values
      ('Pedro', 'JEFE', 'indefinite', '2019-03-01'::date, 1.95, '[{"c": "05", "h": 160, "x": 0}]', 2, 2, 1, true, false),
      ('Lucía', 'OFADM', 'indefinite', '2022-09-01'::date, 1.50, '[{"c": "90", "h": 160, "x": 0}]', 1, 1, 0, true, false),
      ('Marta', 'OF1', 'indefinite', '2024-02-01'::date, 1.95, '[{"c": "02", "h": 160, "x": 6}]', 3, 0, 0, false, false),
      ('Jorge', 'OF1', 'indefinite', '2022-11-02'::date, 1.95, '[{"c": "03", "h": 120, "x": 0}, {"c": "04", "h": 40, "x": 0}]', 3, 1, 0, false, false),
      ('Luis',  'PEON', 'indefinite', '2024-03-01'::date, 1.95, '[{"c": "01", "h": 160, "x": 0}]', 3, 0, 0, false, false),
      ('Sara',  'PEON', 'temporary', '2026-01-01'::date, 1.95, '[{"c": "01", "h": 80, "x": 0}, {"c": "02", "h": 80, "x": 0}]', 3, 0, 0, false, true))
      v(name, grp, contract, senior, atep, hours, sit, kids, under3, kids_full, short) loop
    v_emp := erp.save_employee(jsonb_build_object('company_id', e, 'name', x.name, 'contract_type', x.contract, 'hire_date', '2026-01-01',
      'seniority_date', x.senior, 'agreement_group', x.grp, 'extra_payments', 2, 'extra_prorated', true, 'irpf_pct', 0, 'at_ep_pct', x.atep,
      'irpf_auto', true, 'family_situation', x.sit, 'descendants', x.kids, 'descendants_under3', x.under3, 'descendants_full', x.kids_full,
      'short_contract', x.short));
    insert into erp.payroll_hours (company_id, employee_id, period, center_id, normal_hours, extra_hours)
    select e, v_emp, '2026-04-30', c.id, (h->>'h')::numeric, (h->>'x')::numeric
    from jsonb_array_elements(x.hours::jsonb) h join erp.cost_centers c on c.company_id = e and c.code = h->>'c';
    -- enero a marzo: tres meses de su nómina normal (sin horas extra), con la retención calculada igual
    o := erp.irpf_opening_calc(v_emp, 2026, 3);
    insert into erp.irpf_openings (employee_id, company_id, year, months, gross, ss, irpf, irpf_pct)
    values (v_emp, e, 2026, 3, (o->>'gross')::numeric, (o->>'ss')::numeric, (o->>'irpf')::numeric, (o->>'irpf_pct')::numeric)
    on conflict (employee_id, year) do nothing;
  end loop;
  perform erp.run_payroll(jsonb_build_object('company_id', e, 'period', '2026-04-30'));
  perform erp.case_mark(e, 24);
  -- v0.79.0 · 25. Luis: despido objetivo por causas económicas el 31-05-2026, sin vacaciones disfrutadas (§3 del diseño)
  perform erp.post_termination(jsonb_build_object('employee_id', (select id from erp.employees where company_id = e and name = 'Luis'),
    'date', '2026-05-31', 'cause', 'objective', 'vacation_days_taken', 0));
  perform erp.case_mark(e, 25);
  -- v0.80.0 · 26 a 29. Abril en costes, con la mano de obra de la nómina (§3 del diseño v0.80.0), en borrador
  perform erp.cost_case_salsas_april(e);
  -- v0.81.0 · 30 a 33. El aceite de mayo en el almacén (§3 del diseño v0.81.0)
  perform erp.stock_case_salsas_may(e);
  -- v0.86.0 · 34 y 35. Ventas del 1 al 15 de mayo, pedidos confirmados y contratos fijos (§3 del diseño v0.86.0)
  perform erp.forecast_case_salsas(e);
end $function$
;

-- ---------------------------------------------------------------------
-- 9) AF-116 · la verdura, a 30 días (decidido por Diosvely el 20-12-2026)
-- ---------------------------------------------------------------------
-- La verdura es fresca y perecedera (art. 5.k de la Ley 12/2013): se paga como mucho a 30 días desde la entrega; el
-- aceite y los envases, a 60 (art. 9.1.d y 14 bis.1.a de la Ley 12/2013, que remiten a la disposición adicional
-- primera de la Ley 15/2010). Nueva regla «purchases_fresh». La tesorería mensual no cambia (cada mes se paga una
-- compra de verdura); el circulante sí: a fin de mes solo se debe la verdura de ese mes.
alter table erp.budget_cash_rules drop constraint if exists budget_cash_rules_concept_check;
alter table erp.budget_cash_rules add constraint budget_cash_rules_concept_check check (concept in ('sales', 'purchases_fresh',
  'purchases_food', 'purchases_packaging', 'purchases_other', 'utilities', 'services', 'insurance', 'payroll_net', 'ss_employer',
  'ss_worker', 'irpf', 'igic'));

create or replace function erp.budget_cash_rule_defaults()
returns table (concept text, sort int, pay_rule text, days int, pay_day int, rate numeric, account text, party text, kind text)
language sql immutable set search_path = erp, public as $$
  values
    ('sales',               1,  'days',       30,        null::int, 7.0,      '701',  'customers',       'collection'),
    ('purchases_fresh',     2,  'days',       30,        null,      0.0,      '601',  'suppliers',       'payment'),
    ('purchases_food',      3,  'days',       60,        null,      0.0,      '601',  'suppliers',       'payment'),
    ('purchases_packaging', 4,  'days',       60,        null,      7.0,      '602',  'suppliers',       'payment'),
    ('purchases_other',     5,  'days',       60,        null,      7.0,      '601',  'suppliers',       'payment'),
    ('utilities',           6,  'days',       30,        null,      7.0,      '628',  'creditors',       'payment'),
    ('services',            7,  'days',       0,         null,      7.0,      '623',  'creditors',       'payment'),
    ('insurance',           8,  'days',       0,         null,      0.0,      '625',  'creditors',       'payment'),
    ('payroll_net',         9,  'month_end',  null::int, null,      0.0,      '640',  'staff',           'payment'),
    ('ss_employer',         10, 'next_month', null,      null,      32.03125, '642',  'social_security', 'payment'),
    ('ss_worker',           11, 'next_month', null,      null,      6.5,      '476',  'social_security', 'payment'),
    ('irpf',                12, 'quarter',    null,      20,        8.0,      '4751', 'tax_irpf',        'payment'),
    ('igic',                13, 'quarter',    null,      20,        0.0,      '4750', 'tax_igic',        'payment');
$$;
revoke all on function erp.budget_cash_rule_defaults() from public, anon;
grant execute on function erp.budget_cash_rule_defaults() to authenticated;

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
        (select r.concept from r where r.concept in ('purchases_fresh', 'purchases_food', 'purchases_packaging') and v.concept = any (r.materials)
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
    v_mat := case when d.concept in ('purchases_fresh', 'purchases_food', 'purchases_packaging')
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

create or replace function erp.budget_cash_case_salsas(e uuid)
returns void language plpgsql security definer set search_path = erp, public as $$
declare v_id uuid;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  insert into erp.budget_cash_rules (company_id, concept, days, pay_day, rate, materials)
  select e, d.concept, d.days, d.pay_day, d.rate,
         case d.concept when 'purchases_fresh' then array['Pimiento rojo', 'Pimiento verde y cilantro', 'Pimienta picona']
                        when 'purchases_food' then array['Aceite']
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
-- 10) Las empresas del caso que ya existen
-- ---------------------------------------------------------------------
-- AF-116: la verdura pasa de «purchases_food» a «purchases_fresh» y se rehacen las líneas de caja. El pronóstico del
-- 15 de mayo (ventas, pedidos, contratos y horas de mayo) se carga en nombre de su administrador, como al crear el caso.
do $$ declare e uuid; v_id uuid; v_admin uuid; v_veg text[] := array['Pimiento rojo', 'Pimiento verde y cilantro', 'Pimienta picona']; begin
  for e in select co.id from erp.companies co where co.case_key = 'salsas_laurisilva' loop
    if exists (select 1 from erp.budget_cash_rules r where r.company_id = e and r.concept = 'purchases_food' and r.materials && v_veg)
       and not exists (select 1 from erp.budget_cash_rules r where r.company_id = e and r.concept = 'purchases_fresh') then
      insert into erp.budget_cash_rules (company_id, concept, days, rate, materials)
      select e, 'purchases_fresh', 30, 0, array(select m from unnest(r.materials) m where m = any (v_veg))
      from erp.budget_cash_rules r where r.company_id = e and r.concept = 'purchases_food';
      update erp.budget_cash_rules set materials = array(select m from unnest(materials) m where not (m = any (v_veg))), updated_at = now()
      where company_id = e and concept = 'purchases_food';
    end if;
    for v_id in select id from erp.budgets where company_id = e and status = 'approved' loop
      perform erp.budget_cash_build(v_id);
    end loop;
    if exists (select 1 from erp.payroll_runs r where r.company_id = e and r.period = date '2026-04-30' and r.status = 'posted')
       and not exists (select 1 from erp.customer_orders o where o.company_id = e) then
      select cu.user_id into v_admin from erp.company_users cu where cu.company_id = e and cu.role = 'admin' order by cu.user_id limit 1;
      if v_admin is not null then
        perform set_config('request.jwt.claim.sub', v_admin::text, true);
        perform erp.forecast_case_salsas(e);
        perform set_config('request.jwt.claim.sub', '', true);
      end if;
    end if;
  end loop;
end $$;
