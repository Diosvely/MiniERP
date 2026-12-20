-- =====================================================================
-- 0129 · v0.90.0 · FINANCIERA II: inmovilizado completo y leasing (plan PYMES) (ADR 0101)
-- ---------------------------------------------------------------------
-- Diseño v0.90.0 (20-12-2026), criterios de Control AF-127a (todos pendientes de validar por Diosvely: se leyeron de
-- memoria). El inmovilizado, su amortización, su deterioro y la venta ya existen (ADR 0041 a 0046). Se añaden tres
-- operaciones:
--   · LEASING. Diosvely DECIDIÓ (20-12-2026) ampliar el arrendamiento financiero que ya existe desde la v0.43.0 (0062 y
--     0063, Financiación) en lugar de crear un módulo aparte. Lo nuevo:
--       - erp.lease_classify: las 3 preguntas (¿se transfiere la propiedad? ¿la opción de compra es casi segura? ¿el
--         plazo cubre la mayor parte de la vida útil?). Con un «sí» es financiero; con tres «no», operativo (la cuota es
--         un gasto en la 621 y no se da de alta nada). loan_create guarda las respuestas y rechaza el operativo;
--       - el cálculo «al tipo del contrato» (rate_basis = 'contract'): el interés de cada cuota es lo pendiente × el
--         tipo del contrato por periodo, redondeado al céntimo, y la última cuota ajusta el redondeo (la deuda queda en
--         la opción de compra). Solo vale si el valor actual de los pagos y el valor razonable coinciden salvo el
--         redondeo de la cuota (como mucho 1 céntimo por cuota). El de siempre (rate_basis = 'implicit') usa el tipo
--         implícito, el que iguala los pagos con el valor reconocido. Con la cuota de 672,02 el valor actual es
--         30.000,17: el implícito daría 125,01 en la cuota 1 y el del contrato, 125,00 (las cifras del diseño).
--     Lo demás ya estaba: el alta da de alta el bien en el Inmovilizado (0063), la cuota es la factura de la entidad con
--     su IGIC (loan_instalment_invoice), el cierre reclasifica 1740 → 5240 (loan_year_end) y el asistente de cierre ya
--     tiene el paso 9 «Financiación», que incluye el leasing: no se añade otro paso.
--   · PERMUTA (erp.asset_exchange). Comercial: el bien recibido vale el valor razonable del entregado + lo pagado y sale un
--     resultado (771 / 671). No comercial: vale el valor neto contable del entregado + lo pagado, con el valor razonable
--     del recibido como tope (lo que pase del tope, a la 671: criterio del ERP), y no hay resultado. El IGIC son dos
--     operaciones: una factura emitida por la entrega (base: el valor razonable del entregado) y una recibida por la
--     compra (base: valor razonable del entregado + lo pagado), las dos con el mismo concesionario (como deudor 440 y
--     acreedor 410). Así el IGIC entra en el libro registro y en el modelo 420 (pendiente de validar, como H-75).
--     La amortización del bien entregado llega hasta el día anterior a la permuta.
--   · COMPRA DE UN NEGOCIO (erp.business_combination): los activos identificables, a su valor razonable; lo pagado de
--     más, a la 204 (fondo de comercio, 10 años: 2804 / 680). Si el precio es menor que los activos, error. Sin IGIC
--     (transmisión de una rama de actividad, pendiente de validar). Su deterioro (690 / 2904) no se revierte nunca:
--     reverse_asset_impairment lo rechaza en la 204. La reserva indisponible del art. 273.4 LSC no se construye.
-- Cuentas (174, 524, 662, 204, 280, 680, 290, 690, 213, 218, 281x, 671, 771, 523, 472, 477): las del plan del ERP;
-- PENDIENTES DE VALIDAR en el ADR 0101.
-- El caso «Salsas Laurisilva»: carretilla de gasoil (01-06), leasing de la furgoneta (01-07) y sus 6 cuotas, compra de
-- «Salsas del Barranco» (01-10) y permuta de la carretilla (01-11). El 31-12 (reclasificación y amortización) lo hace
-- quien estudia desde el cierre. Las máquinas nuevas no se asignan a centros de coste.
-- Control: AF-125 (opción A, solo texto: ADR 0100 y pantalla) y AF-126 (nombres comerciales fuera del i18n).
-- Pruebas: fase 113 (nueva); fase 112 (el banco y el 31-12 cambian por las cuotas del leasing).
-- Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Leasing: el tipo del contrato y las 3 preguntas
-- ---------------------------------------------------------------------
alter table erp.loans add column if not exists rate_basis text not null default 'implicit';
alter table erp.loans add column if not exists classification jsonb;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'loans_rate_basis_check') then
    alter table erp.loans add constraint loans_rate_basis_check check (rate_basis in ('implicit', 'contract'));
  end if;
end $$;
comment on column erp.loans.rate_basis is 'Finance lease: interest at the implicit rate (implicit) or at the contract rate, the last instalment absorbing the rounding (contract)';
comment on column erp.loans.classification is 'Finance lease: the 3 answers of the classification (ownership, option, major part of the life) and the result';

-- Las 3 preguntas (AF-127a, criterio 1; NRV 8.ª del PGC PYMES, pendiente de validar). Con un «sí» es financiero.
--   p: {transfers_ownership, option_certain, major_part (booleanos), term_months?, life_months?}
--   Devuelve {kind: finance | operating, answers, yes: [los «sí»], depreciation_months}. La vida para amortizar: si la
--   propiedad pasa o la opción es casi segura, la del bien; si no, el menor del plazo y la vida (criterio del ERP).
create or replace function erp.lease_classify(p jsonb)
returns jsonb language plpgsql immutable as $$
declare
  q text; v_yes text[] := '{}'; v_term int := nullif(p->>'term_months', '')::int; v_life int := nullif(p->>'life_months', '')::int;
  v_own boolean; v_opt boolean;
begin
  foreach q in array array['transfers_ownership', 'option_certain', 'major_part'] loop
    if p->q is null or jsonb_typeof(p->q) <> 'boolean' then
      raise exception 'Answer the 3 questions of the lease (yes or no): % is missing', q;
    end if;
    if (p->>q)::boolean then v_yes := v_yes || q; end if;
  end loop;
  v_own := (p->>'transfers_ownership')::boolean; v_opt := (p->>'option_certain')::boolean;
  return jsonb_build_object(
    'kind', case when cardinality(v_yes) > 0 then 'finance' else 'operating' end,
    'answers', jsonb_build_object('transfers_ownership', v_own, 'option_certain', v_opt, 'major_part', (p->>'major_part')::boolean),
    'yes', to_jsonb(v_yes), 'term_months', v_term, 'life_months', v_life,
    'term_share', case when v_term > 0 and v_life > 0 then round(v_term::numeric / v_life * 100, 1) end,
    'depreciation_months', case when v_life is null then null when v_own or v_opt then v_life else least(coalesce(v_term, v_life), v_life) end);
end $$;
revoke all on function erp.lease_classify(jsonb) from public, anon;
grant execute on function erp.lease_classify(jsonb) to authenticated;

-- Cálculo (versión de la 0062 con el tipo del contrato)

CREATE OR REPLACE FUNCTION erp.loan_calc(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET jit TO 'off'
AS $function$
declare
  v_kind text := coalesce(p->>'kind', 'loan'); v_freq int := coalesce((p->>'frequency')::int, 12); v_n int := (p->>'periods')::int;
  v_start date := (p->>'start_date')::date; v_first date; v_rate numeric := coalesce((p->>'rate')::numeric, 0);
  v_months int; v_pays numeric[]; v_principal numeric; v_costs numeric := round(coalesce((p->>'costs')::numeric, 0), 2);
  v_net numeric; v_inst numeric; v_opt numeric := round(coalesce((p->>'purchase_option')::numeric, 0), 2);
  v_fv numeric; v_pv numeric; v_eff numeric; v_rows jsonb;
  -- v0.90.0 (0129): leasing al tipo del contrato (contract) o al tipo implícito (implicit, el de siempre)
  v_basis text := coalesce(nullif(p->>'rate_basis', ''), 'implicit');
begin
  if v_kind not in ('loan', 'leasing') then raise exception 'Invalid kind: %', v_kind; end if;
  if v_freq not in (1, 2, 4, 12) then raise exception 'The frequency must be 1, 2, 4 or 12 instalments a year'; end if;
  if v_n is null or v_n < 1 or v_n > 600 then raise exception 'The number of instalments must be between 1 and 600'; end if;
  if v_start is null then raise exception 'The start date is required'; end if;
  if v_rate < 0 or v_rate > 100 then raise exception 'The interest rate must be between 0 and 100'; end if;
  v_months := 12 / v_freq;
  v_first := coalesce((p->>'first_due_date')::date, (v_start + make_interval(months => v_months))::date - 1);
  if v_first <= v_start or v_first > v_start + make_interval(months => v_months) then
    raise exception 'The first instalment must fall within the first period after the start date';
  end if;
  if v_kind = 'loan' then
    v_principal := round(coalesce((p->>'principal')::numeric, 0), 2);
    if v_principal <= 0 then raise exception 'The loan amount must be positive'; end if;
    if v_costs < 0 or v_costs >= v_principal then raise exception 'The costs must be between 0 and the loan amount'; end if;
    v_pays := erp.loan_french_payments(v_principal, v_rate / 100 / v_freq, v_n);
    v_net := v_principal - v_costs;
    v_eff := case when v_costs = 0 then v_rate / 100 / v_freq else erp.loan_effective_rate(v_pays, v_net) end;
    v_inst := v_pays[1];
  else
    v_fv := round(coalesce((p->>'fair_value')::numeric, 0), 2); v_inst := round(coalesce((p->>'instalment')::numeric, 0), 2);
    if v_fv <= 0 or v_inst <= 0 then raise exception 'The fair value and the instalment must be positive'; end if;
    if v_opt < 0 then raise exception 'The purchase option cannot be negative'; end if;
    select array_agg(case when t = v_n then v_inst + v_opt else v_inst end order by t) into v_pays from generate_series(1, v_n) t;
    if p ? 'rate' and v_rate > 0 then v_pv := round(erp.loan_present_value(v_pays, v_rate / 100 / v_freq), 2); end if;
    v_net := least(v_fv, coalesce(v_pv, v_fv));   -- NRV 8.ª: el menor
    v_principal := v_net;
    if v_basis not in ('implicit', 'contract') then raise exception 'Invalid rate basis: %', v_basis; end if;
    if v_basis = 'contract' then
      -- v0.90.0 · el tipo del contrato solo vale si el valor actual de los pagos y el valor razonable coinciden salvo
      -- el redondeo de la cuota al céntimo (como mucho 1 céntimo por cuota): la última cuota absorbe esa diferencia
      if v_pv is null then raise exception 'The contract rate basis needs the interest rate of the contract'; end if;
      if abs(v_pv - v_fv) > 0.01 * v_n then
        raise exception 'The contract rate only fits when the present value (%) equals the fair value (%): use the implicit rate', v_pv, v_fv;
      end if;
      v_eff := v_rate / 100 / v_freq;
    else
      v_eff := erp.loan_effective_rate(v_pays, v_net);
    end if;
  end if;
  select jsonb_agg(jsonb_build_object('n', r.n, 'due_date', (v_first + make_interval(months => v_months * (r.n - 1)))::date,
                                      'payment', r.payment, 'interest', r.interest, 'reduction', r.reduction, 'balance', r.balance) order by r.n)
  into v_rows from erp.loan_rows(v_pays, v_net, v_eff) r;
  return jsonb_build_object(
    'kind', v_kind, 'frequency', v_freq, 'periods', v_n, 'start_date', v_start, 'first_due_date', v_first,
    'nominal_rate', v_rate, 'rate_basis', case when v_kind = 'leasing' then v_basis else 'implicit' end, 'principal', v_principal, 'costs', v_costs, 'net_amount', v_net, 'instalment', v_inst,
    'purchase_option', v_opt, 'fair_value', v_fv, 'present_value', v_pv,
    'effective_rate', v_eff, 'effective_rate_year', round((power(1 + v_eff, v_freq) - 1) * 100, 6),
    'total_interest', (select sum((x->>'interest')::numeric) from jsonb_array_elements(v_rows) x),
    'short_part', (select coalesce(sum((x->>'reduction')::numeric), 0) from jsonb_array_elements(v_rows) x
                   where (x->>'due_date')::date <= v_start + interval '1 year'),
    'schedule', v_rows);
end $function$
;

-- Alta (versión de la 0063 que guarda el tipo usado y las 3 respuestas)

CREATE OR REPLACE FUNCTION erp.loan_create(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid; c jsonb; v_code text; v_id uuid; v_type text := coalesce(p->>'lender_type', 'bank');
  v_desc text := nullif(btrim(p->>'description'), ''); a_long uuid; a_short uuid; a_int uuid; a_acc uuid; a_bank uuid; a_asset uuid;
  v_short numeric; v_long numeric; v_entry uuid; v_asset uuid; v_asset_code text; v_warn jsonb; v_class jsonb;
begin
  c := erp.loan_calc(p);
  perform erp.loan_check(v_company, (c->>'start_date')::date);
  if v_desc is null then raise exception 'The description is required'; end if;
  if v_type not in ('bank', 'other') then raise exception 'Invalid lender type: %', v_type; end if;
  -- v0.43.0 (0063): el leasing da de alta también la ficha del activo, con su vida útil
  if c->>'kind' = 'leasing' and coalesce((p->>'useful_life_months')::int, 0) <= 0 then
    raise exception 'The useful life of the leased asset is required (months)';
  end if;
  -- v0.90.0 (0129): con las 3 preguntas, solo se da de alta un arrendamiento FINANCIERO (el operativo es un gasto, 621)
  if c->>'kind' = 'leasing' and p ? 'classification' then
    v_class := erp.lease_classify(p->'classification');
    if v_class->>'kind' <> 'finance' then
      raise exception 'This lease is operating (no question is yes): its instalment is an expense (621), register the invoice';
    end if;
  end if;
  if c->>'kind' = 'loan' then
    a_long  := erp.loan_account(v_company, p->>'long_account_no', case v_type when 'bank' then '1700' else '1710' end,
                 case v_type when 'bank' then 'Préstamos a largo plazo de entidades de crédito' else 'Deudas a largo plazo' end, '^17[01]');
    a_short := erp.loan_account(v_company, p->>'short_account_no', case v_type when 'bank' then '5200' else '5210' end,
                 case v_type when 'bank' then 'Préstamos a corto plazo de entidades de crédito' else 'Deudas a corto plazo' end, '^52[01]');
    a_bank  := erp.equity_bank(v_company, p->>'bank_account_no');
  else
    a_long  := erp.loan_account(v_company, p->>'long_account_no', '1740', 'Acreedores por arrendamiento financiero a largo plazo', '^174');
    a_short := erp.loan_account(v_company, p->>'short_account_no', '5240', 'Acreedores por arrendamiento financiero a corto plazo', '^524');
    a_asset := erp.loan_account(v_company, p->>'asset_account_no', '213', 'Maquinaria', '^2[01]');
    if nullif(btrim(p->>'bank_account_no'), '') is not null then a_bank := erp.equity_bank(v_company, p->>'bank_account_no'); end if;
  end if;
  a_int := erp.loan_account(v_company, p->>'interest_account_no', case v_type when 'bank' then '6623' else '6624' end,
             case v_type when 'bank' then 'Intereses de deudas con entidades de crédito' else 'Intereses de deudas con otras empresas' end, '^662');
  a_acc := erp.adjust_account(v_company, case v_type when 'bank' then '527' else '528' end,
             case v_type when 'bank' then 'Intereses a corto plazo de deudas con entidades de crédito' else 'Intereses a corto plazo de deudas' end);
  select 'FIN-' || lpad((count(*) + 1)::text, 4, '0') into v_code from erp.loans where company_id = v_company;
  insert into erp.loans (company_id, code, kind, description, lender, lender_type, start_date, first_due_date, frequency, periods,
                         nominal_rate, principal, costs, net_amount, instalment, purchase_option, fair_value, present_value,
                         effective_rate, effective_rate_year, long_account_id, short_account_id, interest_account_id,
                         accrued_account_id, bank_account_id, asset_account_id, data)
  values (v_company, v_code, c->>'kind', v_desc, coalesce(btrim(p->>'lender'), ''), v_type, (c->>'start_date')::date, (c->>'first_due_date')::date,
          (c->>'frequency')::int, (c->>'periods')::int, (c->>'nominal_rate')::numeric, (c->>'principal')::numeric, (c->>'costs')::numeric,
          (c->>'net_amount')::numeric, (c->>'instalment')::numeric, (c->>'purchase_option')::numeric, (c->>'fair_value')::numeric,
          (c->>'present_value')::numeric, (c->>'effective_rate')::numeric, (c->>'effective_rate_year')::numeric,
          a_long, a_short, a_int, a_acc, a_bank, a_asset, p - 'company_id')
  returning id into v_id;
  insert into erp.loan_schedule (loan_id, company_id, n, due_date, payment, interest, reduction, balance)
  select v_id, v_company, (x->>'n')::int, (x->>'due_date')::date, (x->>'payment')::numeric, (x->>'interest')::numeric,
         (x->>'reduction')::numeric, (x->>'balance')::numeric
  from jsonb_array_elements(c->'schedule') x;
  v_short := (c->>'short_part')::numeric; v_long := (c->>'net_amount')::numeric - v_short;
  v_entry := erp.equity_entry(v_company, (c->>'start_date')::date,
               case c->>'kind' when 'loan' then 'Préstamo · cobro' else 'Arrendamiento financiero · alta del activo' end || ' · ' || v_desc, v_code,
               jsonb_build_array(erp.equity_line(coalesce(a_asset, a_bank), (c->>'net_amount')::numeric, 0),
                                 erp.equity_line(a_short, 0, v_short), erp.equity_line(a_long, 0, v_long)));
  insert into erp.loan_events (loan_id, company_id, kind, event_date, amount, short_part, long_part, entry_id)
  values (v_id, v_company, 'start', (c->>'start_date')::date, (c->>'net_amount')::numeric, v_short, v_long, v_entry);
  if c->>'kind' = 'leasing' then
    select f.asset_id, f.code, f.warnings into v_asset, v_asset_code, v_warn
    from erp.create_fixed_asset(jsonb_build_object('company_id', v_company, 'name', coalesce(nullif(btrim(p->>'asset_name'), ''), v_desc),
           'asset_account_no', (select account_no from erp.gl_accounts where id = a_asset), 'class_code', nullif(p->>'class_code', ''),
           'acquisition_date', c->>'start_date', 'start_date', coalesce(nullif(p->>'asset_start_date', ''), c->>'start_date'),
           'cost', c->>'net_amount', 'residual_value', coalesce((p->>'residual_value')::numeric, 0),
           'useful_life_months', (p->>'useful_life_months')::int)) f;
    update erp.loans set asset_id = v_asset, rate_basis = c->>'rate_basis', classification = v_class where id = v_id;
  end if;
  return (c - 'schedule') || jsonb_build_object('loan_id', v_id, 'code', v_code,
    'entry_no', (select entry_no from erp.journal_entries where id = v_entry), 'asset_code', v_asset_code, 'asset_warnings', v_warn);
end $function$
;

-- La lista de Financiación enseña con qué tipo se calculó y las 3 respuestas (versión de la 0062)

CREATE OR REPLACE FUNCTION erp.loan_status(p_company uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
begin
  if not erp.can_read(p_company) then raise exception 'No permission to read this company'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('loan_id', l.id, 'code', l.code, 'kind', l.kind, 'description', l.description,
      'lender', l.lender, 'status', l.status, 'start_date', l.start_date, 'periods', l.periods, 'frequency', l.frequency,
      'instalment', l.instalment, 'net_amount', l.net_amount, 'effective_rate_year', l.effective_rate_year,
      'rate_basis', l.rate_basis, 'classification', l.classification, 'nominal_rate', l.nominal_rate,   -- v0.90.0
      'paid', (pos->>'paid')::int, 'short', (pos->>'short')::numeric, 'long', (pos->>'long')::numeric, 'accrued', (pos->>'accrued')::numeric,
      'next', erp.loan_next_instalment(l.id)) order by l.code)
    from erp.loans l cross join lateral (select erp.loan_position(l.id) pos) z
    where l.company_id = p_company and l.status <> 'cancelled'), '[]');
end $function$
;

-- ---------------------------------------------------------------------
-- 2) Operaciones del inmovilizado: permuta y compra de un negocio
-- ---------------------------------------------------------------------
create table if not exists erp.asset_operations (
  id               uuid primary key default gen_random_uuid(),
  company_id       uuid not null references erp.companies (id) on delete cascade,
  kind             text not null check (kind in ('exchange', 'business_combination')),
  op_date          date not null,
  description      text not null,
  given_asset_id   uuid references erp.fixed_assets (id) on delete cascade,          -- permuta: el bien entregado
  received_asset_id uuid references erp.fixed_assets (id) on delete cascade,         -- permuta: el bien recibido
  goodwill_asset_id uuid references erp.fixed_assets (id) on delete cascade,         -- compra de un negocio: la ficha del fondo de comercio
  sale_invoice_id  uuid references erp.invoices (id) on delete cascade,              -- permuta: la entrega (factura emitida)
  purchase_invoice_id uuid references erp.invoices (id) on delete cascade,           -- permuta: la compra (factura recibida)
  entry_ids        uuid[] not null default '{}',                   -- los asientos propios de la operación
  data             jsonb not null default '{}',                    -- los importes calculados (lo que enseña la pantalla)
  created_by       uuid default auth.uid(),
  created_at       timestamptz not null default now()
);
comment on table erp.asset_operations is 'Fixed asset operations: exchanges (commercial or not) and business combinations (goodwill)';
create index if not exists asset_operations_company on erp.asset_operations (company_id, op_date);
create index if not exists asset_operations_given on erp.asset_operations (given_asset_id);
create index if not exists asset_operations_received on erp.asset_operations (received_asset_id);
create index if not exists asset_operations_goodwill on erp.asset_operations (goodwill_asset_id);
create index if not exists asset_operations_sale_inv on erp.asset_operations (sale_invoice_id);
create index if not exists asset_operations_purchase_inv on erp.asset_operations (purchase_invoice_id);
alter table erp.asset_operations enable row level security;
drop policy if exists read on erp.asset_operations;
create policy read on erp.asset_operations for select to authenticated using (erp.can_read(company_id));
revoke all on erp.asset_operations from anon, public;
revoke insert, update, delete, truncate on erp.asset_operations from authenticated;
grant select on erp.asset_operations to authenticated;

-- Los asientos de estas operaciones son del módulo (no son manuales)

CREATE OR REPLACE FUNCTION erp.entry_is_manual(p_entry uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select e.entry_type = 'normal' and e.reversal_of is null and e.reversed_by is null and e.import_batch_id is null
     and not exists (select 1 from erp.invoices i where i.entry_id = e.id)
     and not exists (select 1 from erp.tax_settlements s where s.entry_id = e.id)
     and not exists (select 1 from erp.pro_rata p where p.entry_id = e.id)
     and not exists (select 1 from erp.year_closings c where e.id in (c.closing_pl_entry_id, c.closing_entry_id, c.opening_entry_id))
     and not exists (select 1 from erp.payments py where py.entry_id = e.id and not py.linked)
     and not exists (select 1 from erp.asset_depreciations d where d.entry_id = e.id)
     and not exists (select 1 from erp.fixed_assets fa where fa.disposal_entry_id = e.id)
     and not exists (select 1 from erp.asset_events ae where ae.entry_id = e.id)   -- v0.37.0
     -- v0.36.0: periodificaciones y deterioros
     and not exists (select 1 from erp.accruals ac where e.id in (ac.entry_id, ac.reversal_entry_id))
     and not exists (select 1 from erp.receivable_impairments ri where e.id in (ri.entry_id, ri.end_entry_id))
     -- v0.37.0: provisiones
     and not exists (select 1 from erp.provision_movements pm where pm.entry_id = e.id)
     and not exists (select 1 from erp.inventory_counts ic where ic.entry_id = e.id)   -- v0.37.0: inventario
     and not exists (select 1 from erp.payroll_runs pr where e.id in (pr.entry_id, pr.net_payment_entry_id, pr.ss_payment_entry_id))   -- v0.38.0
     and not exists (select 1 from erp.corporate_tax_returns ct where e.id in (ct.current_entry_id, ct.deferred_entry_id))   -- v0.41.0
     and not exists (select 1 from erp.equity_operations eo where e.id = any (eo.entry_ids))   -- v0.42.0
     and not exists (select 1 from erp.loan_events le where le.entry_id = e.id)   -- v0.43.0
     and not exists (select 1 from erp.grant_events ge where ge.entry_id = e.id)   -- v0.44.0
     and not exists (select 1 from erp.bill_events be where be.entry_id = e.id)     -- v0.64.0: efectos
     and not exists (select 1 from erp.bill_remittances br where br.entry_id = e.id)
     and not exists (select 1 from erp.cost_months cm where e.id in (cm.close_entry_id, cm.wip_entry_id))   -- v0.72.0 y v0.73.0: costes
     and not exists (select 1 from erp.stock_months sm where sm.entry_id = e.id)   -- v0.81.0: cierre de almacén
     and not exists (select 1 from erp.order_months om where om.entry_id = e.id)   -- v0.82.0: cierre de pedidos
     and not exists (select 1 from erp.asset_operations ao where e.id = any (ao.entry_ids))   -- v0.90.0: permuta y compra de un negocio
  from erp.journal_entries e where e.id = p_entry;
$function$
;

-- Una permuta no se deshace desde la ficha del bien entregado (versión de la 0065 con ese aviso)

CREATE OR REPLACE FUNCTION erp.cancel_disposal(p_asset uuid, p_date date DEFAULT NULL::date)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare a erp.fixed_assets; v_no int;
begin
  select * into a from erp.fixed_assets where id = p_asset;
  if not found then raise exception 'Asset not found'; end if;
  if not erp.can_write(a.company_id) then raise exception 'No permission to register fixed assets in this company'; end if;
  if a.status <> 'disposed' then raise exception 'Asset % is not disposed', a.code; end if;
  -- v0.90.0 (0129): una permuta no se deshace desde aquí: también hay dos facturas y la ficha del bien recibido
  if exists (select 1 from erp.asset_operations o where o.kind = 'exchange' and o.given_asset_id = a.id) then
    raise exception 'Asset % was exchanged: an exchange cannot be undone from the asset (it also has two invoices)', a.code;
  end if;
  -- v0.44.0: primero se deshace la imputación de sus subvenciones que hizo la baja
  perform erp.grant_cancel(g.id) from erp.grants g
  where g.asset_id = a.id and g.status = 'imputed'
    and (select v.kind from erp.grant_events v where v.grant_id = g.id and v.status = 'posted' order by v.seq desc limit 1) = 'disposal';
  perform set_config('erp.asset_engine', 'on', true);
  v_no := erp.reverse_entry(a.disposal_entry_id, coalesce(p_date, a.disposal_date), 'Baja anulada');
  perform set_config('erp.asset_engine', 'off', true);
  delete from erp.asset_depreciations where entry_id = a.disposal_entry_id;
  update erp.fixed_assets set status = 'active', disposal_date = null, disposal_price = null,
                              disposal_invoice_id = null, disposal_entry_id = null
  where id = a.id;
  return v_no;
end $function$
;

-- El deterioro del fondo de comercio no se revierte (versión de la 0046 con ese bloqueo)

CREATE OR REPLACE FUNCTION erp.reverse_asset_impairment(p jsonb)
 RETURNS TABLE(entry_no integer, amount numeric, net_book_value numeric, capped boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  a       erp.fixed_assets;
  v_date  date := (p->>'reversal_date')::date;
  v_rec   numeric := round((p->>'recoverable_value')::numeric, 2);
  v_nbv   numeric;
  v_max   numeric;
  v_amt   numeric;
  v_no    text;
  v_entry uuid;
  v_n     int;
begin
  select * into a from erp.fixed_assets where id = (p->>'asset_id')::uuid;
  if not found then raise exception 'Asset not found'; end if;
  if not erp.can_write(a.company_id) then raise exception 'No permission to register fixed assets in this company'; end if;
  -- v0.90.0 (0129): el deterioro del fondo de comercio no se revierte nunca (PGC, NRV 6.ª, apartado 2)
  if (select account_no from erp.gl_accounts where id = a.asset_account_id) like '204%' then
    raise exception 'Goodwill impairment is never reversed';
  end if;
  perform erp.asset_event_check(a, v_date);
  if erp.asset_impairment_at(a.id, v_date) <= 0 then raise exception 'Asset % has no impairment to reverse', a.code; end if;
  if v_rec is null or v_rec < 0 then raise exception 'Give the new recoverable value'; end if;
  v_nbv := erp.asset_net_value_at(a.id, v_date);
  -- valor neto sin deterioro: coste − la amortización del plan original a esa fecha
  v_max := least(erp.asset_impairment_at(a.id, v_date),
                 (erp.asset_cost_at(a.id, v_date) - erp.asset_accumulated_at(erp.asset_cost_at(a.id, v_date), a.residual_value,
                   a.useful_life_months, a.start_date, v_date)) - v_nbv);
  v_amt := least(v_rec - v_nbv, v_max);
  if v_amt <= 0 then raise exception 'No reversal: the recoverable value (%) is not above the net book value (%)', v_rec, v_nbv; end if;
  v_no := (select account_no from erp.gl_accounts where id = a.asset_account_id);
  v_entry := erp.adjust_post(a.company_id, v_date, 'Reversión del deterioro de ' || a.code || ' · ' || a.name, null,
    erp.asset_impairment_account(a.company_id, v_no, 'allowance'), erp.asset_impairment_account(a.company_id, v_no, 'reversal'), v_amt);
  insert into erp.asset_events (asset_id, company_id, kind, event_date, amount, recoverable, entry_id)
  values (a.id, a.company_id, 'reversal', v_date, v_amt, v_rec, v_entry);
  perform set_config('erp.asset_engine', 'on', true);
  v_n := erp.adjust_finish(v_entry);
  perform set_config('erp.asset_engine', 'off', true);
  entry_no := v_n; amount := v_amt; net_book_value := v_nbv + v_amt; capped := v_rec - v_nbv > v_max;
  return next;
end $function$
;

-- ---------------------------------------------------------------------
-- 3) Permuta
-- ---------------------------------------------------------------------
--   p: {asset_id (el bien entregado), date, commercial (bool), fair_value_given, cash_paid, fair_value_received?,
--       tax_code (IGIC7…), new_name, new_asset_account_no, useful_life_months, residual_value?}
--   Calcula sin grabar los DOS resultados (comercial y no comercial), para enseñarlos antes de confirmar.
create or replace function erp.asset_exchange_preview(p jsonb)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare
  a        erp.fixed_assets;
  v_date   date := (p->>'date')::date;
  v_to     date;
  v_fv     numeric := round(nullif(p->>'fair_value_given', '')::numeric, 2);
  v_cash   numeric := round(coalesce(nullif(p->>'cash_paid', '')::numeric, 0), 2);
  v_fvr    numeric := round(nullif(p->>'fair_value_received', '')::numeric, 2);
  v_rate   numeric;
  v_posted numeric; v_catch numeric; v_acc numeric; v_imp numeric; v_nbv numeric;
  v_nc_cost numeric; v_out numeric; v_in numeric;
begin
  select * into a from erp.fixed_assets where id = (p->>'asset_id')::uuid;
  if not found or not erp.can_read(a.company_id) then raise exception 'Asset not found'; end if;
  if a.status <> 'active' then raise exception 'Asset % is already disposed', a.code; end if;
  if v_date is null then raise exception 'The exchange date is required'; end if;
  if v_date <= a.start_date then raise exception 'The exchange date must be after the start date of %', a.code; end if;
  if v_fv is null or v_fv < 0 then raise exception 'Give the fair value of the asset you hand over'; end if;
  if v_cash < 0 then raise exception 'The cash paid cannot be negative'; end if;
  if v_fv + v_cash <= 0 then raise exception 'The asset received must have a value: fair value given plus cash paid'; end if;
  if v_fvr is not null and v_fvr <= 0 then raise exception 'The fair value of the asset received must be greater than zero'; end if;
  select rate_pct into v_rate from erp.tax_codes where code = coalesce(nullif(p->>'tax_code', ''), '—');
  if v_rate is null then raise exception 'Choose the tax code of the exchange (two operations: a delivery and a purchase)'; end if;
  -- El bien entregado se amortiza hasta el día anterior (el día de la permuta ya no es nuestro)
  v_to := v_date - 1;
  v_posted := erp.asset_posted(a.id);
  v_catch := greatest(erp.asset_depr_at(a.id, v_to) - v_posted, 0);
  v_acc := v_posted + v_catch;
  v_imp := erp.asset_impairment_at(a.id, v_to);
  v_nbv := a.cost - v_acc - v_imp;
  v_nc_cost := v_nbv + v_cash;
  v_out := round(v_fv * v_rate / 100, 2);
  v_in := round((v_fv + v_cash) * v_rate / 100, 2);
  return jsonb_build_object(
    'asset_code', a.code, 'asset_name', a.name, 'cost', a.cost, 'depreciated_to', v_to, 'posted', v_posted, 'catch_up', v_catch,
    'accumulated', v_acc, 'impairment', v_imp, 'net_book_value', v_nbv, 'fair_value_given', v_fv, 'cash_paid', v_cash,
    'fair_value_received', v_fvr, 'tax_code', p->>'tax_code', 'tax_rate', v_rate,
    'commercial', jsonb_build_object('cost', v_fv + v_cash, 'result', v_fv - v_nbv),
    'non_commercial', jsonb_build_object('cost', case when v_fvr is not null and v_fvr < v_nc_cost then v_fvr else v_nc_cost end,
                                         'capped', v_fvr is not null and v_fvr < v_nc_cost,
                                         'loss', case when v_fvr is not null and v_fvr < v_nc_cost then v_fvr - v_nc_cost else 0 end),
    'tax', jsonb_build_object('output_base', v_fv, 'output', v_out, 'input_base', v_fv + v_cash, 'input', v_in),
    'payable', v_fv + v_cash + v_in, 'receivable', v_fv + v_out, 'net_payable', v_cash + v_in - v_out);
end $$;

--   p: lo de la vista previa + {creditor_id (el concesionario como acreedor o proveedor), debtor_id (el mismo como
--       deudor o cliente), external_document_no (su factura)}
--   Asientos: (1) la amortización hasta el día anterior; (2) la factura emitida de la entrega (440 / 21x + 477);
--   (3) la factura recibida de la compra (21x nueva + 472 / 410); (4) la permuta: 28x (y 29x) D, el resto del coste del
--   entregado H, y la 671 / 771 (comercial) o el ajuste del coste del recibido (no comercial).
create or replace function erp.asset_exchange(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  a          erp.fixed_assets;
  pv         jsonb;
  v_date     date := (p->>'date')::date;
  v_comm     boolean;
  v_new_acc  erp.gl_accounts;
  v_old_no   text;
  v_fy       uuid;
  v_catch_e  uuid;
  v_sale     record;
  v_buy      record;
  v_cost     numeric;
  v_res      numeric := 0;
  v_adj      numeric := 0;
  v_lines    jsonb;
  v_e        record;
  v_new      record;
  v_id       uuid;
begin
  if p->'commercial' is null or jsonb_typeof(p->'commercial') <> 'boolean' then
    raise exception 'Say whether the exchange is commercial (do the cash flows of the asset really change?)';
  end if;
  v_comm := (p->>'commercial')::boolean;
  select * into a from erp.fixed_assets where id = (p->>'asset_id')::uuid for update;
  if not found then raise exception 'Asset not found'; end if;
  if not erp.can_write(a.company_id) then raise exception 'No permission to register fixed assets in this company'; end if;
  pv := erp.asset_exchange_preview(p);
  if exists (select 1 from erp.asset_events x where x.asset_id = a.id and x.event_date >= v_date) then
    raise exception 'Asset % has a later impairment or adjustment', a.code;
  end if;
  if exists (select 1 from erp.asset_depreciations d where d.asset_id = a.id and d.period_end >= v_date) then
    raise exception 'Asset % is already depreciated after %: cancel that depreciation first', a.code, v_date - 1;
  end if;
  if coalesce(btrim(p->>'new_name'), '') = '' then raise exception 'The asset received needs a name'; end if;
  if coalesce((p->>'useful_life_months')::int, 0) <= 0 then raise exception 'The useful life must be at least one month'; end if;
  select * into v_new_acc from erp.gl_accounts where company_id = a.company_id and account_no = p->>'new_asset_account_no' and account_type = 'posting';
  if not found or left(v_new_acc.account_no, 2) not in ('20', '21', '22') or left(v_new_acc.account_no, 3) in ('210', '220') then
    raise exception 'Choose the account of the asset received (20x, 21x or 22x, not land)';
  end if;
  if v_new_acc.id = a.asset_account_id then
    raise exception 'The asset received needs its own account (not % of the asset handed over)', v_new_acc.account_no;
  end if;
  v_old_no := (select account_no from erp.gl_accounts where id = a.asset_account_id);
  v_cost := case when v_comm then (pv#>>'{commercial,cost}')::numeric else (pv#>>'{non_commercial,cost}')::numeric end;
  if v_comm then v_res := (pv#>>'{commercial,result}')::numeric;
  else v_adj := v_cost - (pv->>'fair_value_given')::numeric - (pv->>'cash_paid')::numeric; v_res := (pv#>>'{non_commercial,loss}')::numeric;
  end if;

  -- (1) La amortización del entregado hasta el día anterior
  if (pv->>'catch_up')::numeric > 0 then
    select id into v_fy from erp.fiscal_years where company_id = a.company_id and (v_date - 1) between starting_date and ending_date;
    if v_fy is null then raise exception 'No fiscal year for date %', v_date - 1; end if;
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
    values (a.company_id, v_fy, v_date - 1, left('Amortización hasta la permuta · ' || a.code || ' · ' || a.name, 250)) returning id into v_catch_e;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
      (v_catch_e, a.company_id, 1, a.expense_account_id, (pv->>'catch_up')::numeric, 0, 'Amortización hasta la permuta'),
      (v_catch_e, a.company_id, 2, a.depreciation_account_id, 0, (pv->>'catch_up')::numeric, 'Amortización hasta la permuta');
    insert into erp.asset_depreciations (asset_id, company_id, period_end, amount, entry_id)
    values (a.id, a.company_id, v_date - 1, (pv->>'catch_up')::numeric, v_catch_e);
    perform set_config('erp.asset_engine', 'on', true);
    perform erp.post_entry(v_catch_e);
    perform set_config('erp.asset_engine', 'off', true);
  end if;

  -- (2) y (3) Las dos operaciones de IGIC / IVA: la entrega y la compra
  select * into v_sale from erp.post_invoice(jsonb_build_object('company_id', a.company_id, 'invoice_type', 'sale', 'document_kind', 'invoice',
    'partner_id', p->'debtor_id', 'invoice_date', v_date, 'description', left('Permuta · entrega de ' || a.code || ' · ' || a.name, 250),
    'lines', jsonb_build_array(jsonb_build_object('account_no', v_old_no, 'amount', pv->'fair_value_given', 'tax_code', pv->>'tax_code',
                                                  'description', 'Entrega en permuta · ' || a.name))));
  select * into v_buy from erp.post_invoice(jsonb_build_object('company_id', a.company_id, 'invoice_type', 'purchase', 'document_kind', 'invoice',
    'partner_id', p->'creditor_id', 'invoice_date', v_date, 'external_document_no', coalesce(nullif(btrim(p->>'external_document_no'), ''), 'PERMUTA-' || a.code),
    'description', left('Permuta · compra de ' || btrim(p->>'new_name'), 250),
    'lines', jsonb_build_array(jsonb_build_object('account_no', v_new_acc.account_no,
                                                  'amount', (pv->>'fair_value_given')::numeric + (pv->>'cash_paid')::numeric,
                                                  'tax_code', pv->>'tax_code', 'description', btrim(p->>'new_name')))));

  -- (4) La permuta: se cancela lo que queda del entregado y sale el resultado (comercial) o se ajusta el coste del recibido
  v_lines := jsonb_build_array(jsonb_build_object('a', a.depreciation_account_id, 'd', (pv->>'accumulated')::numeric));
  if (pv->>'impairment')::numeric > 0 then
    v_lines := v_lines || jsonb_build_object('a', erp.asset_impairment_account(a.company_id, v_old_no, 'allowance'), 'd', (pv->>'impairment')::numeric);
  end if;
  if v_adj > 0 then v_lines := v_lines || jsonb_build_object('a', v_new_acc.id, 'd', v_adj); end if;
  if v_res < 0 then v_lines := v_lines || jsonb_build_object('a', erp.asset_result_account(a.company_id, v_old_no, v_res), 'd', -v_res); end if;
  v_lines := v_lines || jsonb_build_object('a', a.asset_account_id, 'c', a.cost - (pv->>'fair_value_given')::numeric);
  if v_adj < 0 then v_lines := v_lines || jsonb_build_object('a', v_new_acc.id, 'c', -v_adj); end if;
  if v_res > 0 then v_lines := v_lines || jsonb_build_object('a', erp.asset_result_account(a.company_id, v_old_no, v_res), 'c', v_res); end if;
  -- si el valor razonable supera el coste, la cuenta del entregado queda al Debe
  if a.cost - (pv->>'fair_value_given')::numeric < 0 then
    v_lines := (select jsonb_agg(case when (x->>'a')::uuid = a.asset_account_id and x ? 'c'
                                      then jsonb_build_object('a', a.asset_account_id, 'd', -(x->>'c')::numeric) else x end)
                from jsonb_array_elements(v_lines) x);
  end if;
  perform set_config('erp.asset_engine', 'on', true);
  select * into v_e from erp.bill_post(a.company_id, v_date,
    'Permuta ' || case when v_comm then 'comercial' else 'no comercial' end || ' · ' || a.code || ' por ' || btrim(p->>'new_name'),
    a.code, v_lines);
  perform set_config('erp.asset_engine', 'off', true);
  update erp.fixed_assets set status = 'disposed', disposal_date = v_date, disposal_price = (pv->>'fair_value_given')::numeric,
                              disposal_invoice_id = v_sale.invoice_id, disposal_entry_id = v_e.entry_id
  where id = a.id;

  -- El bien recibido: su ficha, con la factura de la compra
  select f.asset_id, f.code into v_new from erp.create_fixed_asset(jsonb_build_object('company_id', a.company_id, 'name', btrim(p->>'new_name'),
    'asset_account_no', v_new_acc.account_no, 'cost', v_cost, 'residual_value', coalesce(nullif(p->>'residual_value', '')::numeric, 0),
    'useful_life_months', (p->>'useful_life_months')::int, 'start_date', v_date, 'acquisition_date', v_date,
    'invoice_id', v_buy.invoice_id, 'class_code', nullif(p->>'class_code', ''))) f;

  insert into erp.asset_operations (company_id, kind, op_date, description, given_asset_id, received_asset_id, sale_invoice_id,
                                    purchase_invoice_id, entry_ids, data)
  values (a.company_id, 'exchange', v_date, 'Permuta de ' || a.code || ' por ' || btrim(p->>'new_name'), a.id, v_new.asset_id,
          v_sale.invoice_id, v_buy.invoice_id, array_remove(array[v_catch_e, v_e.entry_id], null),
          pv || jsonb_build_object('chosen', case when v_comm then 'commercial' else 'non_commercial' end, 'received_cost', v_cost,
                                   'result', v_res, 'cost_adjustment', v_adj))
  returning id into v_id;
  return pv || jsonb_build_object('operation_id', v_id, 'chosen', case when v_comm then 'commercial' else 'non_commercial' end,
    'received_cost', v_cost, 'result', v_res, 'entry_no', v_e.entry_no, 'new_asset_code', v_new.code,
    'sale_invoice_no', v_sale.invoice_no, 'purchase_invoice_no', v_buy.invoice_no);
end $$;

-- ---------------------------------------------------------------------
-- 4) Compra de un negocio (combinación de negocios) y fondo de comercio
-- ---------------------------------------------------------------------
--   p: {company_id, date, seller, price, payable_account_no? (523 por defecto), goodwill_life_months? (120),
--       assets: [{name, asset_account_no, fair_value, useful_life_months}]}
--   Sin grabar: los activos, su suma y la diferencia. Grabando: 2x D (valor razonable) + 204 D (diferencia) / 523 H.
create or replace function erp.business_combination_preview(p jsonb)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_price   numeric := round(nullif(p->>'price', '')::numeric, 2);
  v_sum     numeric := 0;
  x         jsonb;
begin
  if v_company is null or not erp.can_read(v_company) then raise exception 'No permission to read this company'; end if;
  if v_price is null or v_price <= 0 then raise exception 'The price of the business must be greater than zero'; end if;
  if jsonb_typeof(p->'assets') <> 'array' or jsonb_array_length(p->'assets') = 0 then
    raise exception 'List the identifiable assets of the business at their fair value';
  end if;
  for x in select * from jsonb_array_elements(p->'assets') loop
    if coalesce(nullif(x->>'fair_value', '')::numeric, 0) <= 0 then raise exception 'Each asset needs a fair value greater than zero'; end if;
    v_sum := v_sum + round((x->>'fair_value')::numeric, 2);
  end loop;
  return jsonb_build_object('price', v_price, 'assets_total', v_sum, 'goodwill', v_price - v_sum,
    'goodwill_life_months', coalesce(nullif(p->>'goodwill_life_months', '')::int, 120), 'valid', v_price - v_sum >= 0);
end $$;

create or replace function erp.business_combination(p jsonb)
returns jsonb language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_date    date := (p->>'date')::date;
  v_seller  text := btrim(coalesce(p->>'seller', ''));
  pv        jsonb;
  x         jsonb;
  v_acc     erp.gl_accounts;
  v_gw_acc  uuid;
  v_pay     uuid;
  v_lines   jsonb := '[]';
  v_e       record;
  v_cards   jsonb := '[]';
  v_new     record;
  v_gw      record;
  v_life    int;
  v_id      uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to register fixed assets in this company'; end if;
  if v_date is null then raise exception 'The date of the purchase is required'; end if;
  if v_seller = '' then raise exception 'Name the business you buy'; end if;
  pv := erp.business_combination_preview(p);
  if (pv->>'goodwill')::numeric < 0 then
    raise exception 'The price (%) is lower than the fair value of the assets (%): that is not goodwill, review the values', pv->>'price', pv->>'assets_total';
  end if;
  v_life := (pv->>'goodwill_life_months')::int;
  if v_life <= 0 then raise exception 'The useful life of the goodwill must be at least one month'; end if;
  for x in select * from jsonb_array_elements(p->'assets') loop
    select * into v_acc from erp.gl_accounts where company_id = v_company and account_no = x->>'asset_account_no' and account_type = 'posting';
    if not found or left(v_acc.account_no, 2) not in ('20', '21', '22') or left(v_acc.account_no, 3) = '204' then
      raise exception 'Choose the account of each asset (20x, 21x or 22x; the goodwill goes alone to 204)';
    end if;
    if coalesce(btrim(x->>'name'), '') = '' or coalesce((x->>'useful_life_months')::int, 0) <= 0 then
      raise exception 'Each asset needs a name and a useful life';
    end if;
    v_lines := v_lines || jsonb_build_object('a', v_acc.id, 'd', round((x->>'fair_value')::numeric, 2));
  end loop;
  v_gw_acc := erp.adjust_account(v_company, '204', 'Fondo de comercio');
  if (pv->>'goodwill')::numeric > 0 then v_lines := v_lines || jsonb_build_object('a', v_gw_acc, 'd', (pv->>'goodwill')::numeric); end if;
  v_pay := case when nullif(btrim(p->>'payable_account_no'), '') is not null
                then erp.loan_account(v_company, p->>'payable_account_no', '523', 'Proveedores de inmovilizado a corto plazo', '^(523|173|57)')
                else erp.adjust_account(v_company, '523', 'Proveedores de inmovilizado a corto plazo') end;
  v_lines := v_lines || jsonb_build_object('a', v_pay, 'c', (pv->>'price')::numeric);
  select * into v_e from erp.bill_post(v_company, v_date, left('Compra del negocio ' || v_seller, 250), 'NEGOCIO', v_lines);
  for x in select * from jsonb_array_elements(p->'assets') loop
    select f.asset_id, f.code into v_new from erp.create_fixed_asset(jsonb_build_object('company_id', v_company, 'name', btrim(x->>'name'),
      'asset_account_no', x->>'asset_account_no', 'cost', x->'fair_value', 'useful_life_months', (x->>'useful_life_months')::int,
      'start_date', v_date, 'acquisition_date', v_date)) f;
    v_cards := v_cards || jsonb_build_object('asset_id', v_new.asset_id, 'code', v_new.code, 'name', btrim(x->>'name'), 'fair_value', x->'fair_value');
  end loop;
  if (pv->>'goodwill')::numeric > 0 then
    select f.asset_id, f.code into v_gw from erp.create_fixed_asset(jsonb_build_object('company_id', v_company,
      'name', left('Fondo de comercio · ' || v_seller, 200), 'asset_account_no', (select account_no from erp.gl_accounts where id = v_gw_acc),
      'cost', pv->'goodwill', 'useful_life_months', v_life, 'start_date', v_date, 'acquisition_date', v_date)) f;
  end if;
  insert into erp.asset_operations (company_id, kind, op_date, description, goodwill_asset_id, entry_ids, data)
  values (v_company, 'business_combination', v_date, 'Compra del negocio ' || v_seller, v_gw.asset_id, array[v_e.entry_id],
          pv || jsonb_build_object('seller', v_seller, 'assets', v_cards, 'goodwill_code', v_gw.code))
  returning id into v_id;
  return pv || jsonb_build_object('operation_id', v_id, 'entry_no', v_e.entry_no, 'assets', v_cards, 'goodwill_code', v_gw.code);
end $$;

-- La lista de operaciones para la pantalla
create or replace function erp.asset_operations_list(p_company uuid)
returns jsonb language plpgsql stable security definer set search_path = erp, public set jit = off as $$
begin
  if not erp.can_read(p_company) then raise exception 'No permission to read this company'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'kind', o.kind, 'date', o.op_date, 'description', o.description,
    'data', o.data, 'given_code', g.code, 'received_code', r.code, 'goodwill_code', w.code,
    'entries', (select jsonb_agg(jsonb_build_object('entry_no', j.entry_no, 'year', fy.year) order by j.posting_date, j.entry_no)
                from erp.journal_entries j join erp.fiscal_years fy on fy.id = j.fiscal_year_id where j.id = any (o.entry_ids)))
    order by o.op_date, o.created_at)
    from erp.asset_operations o left join erp.fixed_assets g on g.id = o.given_asset_id
    left join erp.fixed_assets r on r.id = o.received_asset_id left join erp.fixed_assets w on w.id = o.goodwill_asset_id
    where o.company_id = p_company), '[]');
end $$;

revoke all on function erp.asset_exchange_preview(jsonb), erp.asset_exchange(jsonb), erp.business_combination_preview(jsonb),
  erp.business_combination(jsonb), erp.asset_operations_list(uuid) from public, anon;
grant execute on function erp.asset_exchange_preview(jsonb), erp.asset_exchange(jsonb), erp.business_combination_preview(jsonb),
  erp.business_combination(jsonb), erp.asset_operations_list(uuid) to authenticated;

-- ---------------------------------------------------------------------
-- 5) El caso «Salsas Laurisilva»: segundo semestre de 2026 (§3 del diseño v0.90.0; datos ficticios)
-- ---------------------------------------------------------------------
-- 43. 01-06 · carretilla de gasoil usada: 9.000 + IGIC 630, factura del concesionario (a pagar en 2027); 5 años
-- 44. 01-07 · leasing de la furgoneta refrigerada: 30.000 (218) / 5240 6.716,78 + 1740 23.283,22; 8 años de vida útil
-- 45. 31-07 a 31-12 · las 6 primeras cuotas: factura de la entidad (6623 + 5240 + 472) y pago (banco 4.314,36)
-- 46. 01-10 · compra de «Salsas del Barranco» (ficticia): maquinaria 11.000 + fondo de comercio 4.000 / 523 15.000
-- 47. 01-11 · permuta comercial de la carretilla de gasoil por una eléctrica: 13.000, pérdida 1.250, IGIC 490 y 910
-- 48. 31-12 · leasing: reclasificación a corto plazo (3.486,18), desde el cierre (paso 9 del asistente)
-- 49. 31-12 · amortización del inmovilizado (furgoneta 1.875, carretilla 216,67, maquinaria 550, fondo de comercio 100)
create or replace function erp.af2_case_salsas(e uuid)
returns void
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  dealer_c uuid; dealer_d uuid; lessor uuid; f uuid; gas uuid; v_loan jsonb; v_inv jsonb; k int;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.loans where company_id = e and kind = 'leasing') then return; end if;
  if not exists (select 1 from erp.financial_assets where company_id = e and code = 'ACC-01') then return; end if;
  if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = '21800001') then
    perform erp.create_posting_account(e, '21800001', 'Furgoneta refrigerada (leasing)');
  end if;
  if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = '21300003') then
    perform erp.create_posting_account(e, '21300003', 'Carretilla elevadora de gasoil');
  end if;
  if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = '21300004') then
    perform erp.create_posting_account(e, '21300004', 'Carretilla elevadora eléctrica');
  end if;
  if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = '21300005') then
    perform erp.create_posting_account(e, '21300005', 'Maquinaria de Salsas del Barranco');
  end if;
  select partner_id into dealer_c from erp.create_partner(e, 'creditor', 'Carretillas Ficticias del Sur SL', 'B38108080');
  select partner_id into dealer_d from erp.create_partner(e, 'debtor',   'Carretillas Ficticias del Sur SL', 'B38108080');
  select partner_id into lessor   from erp.create_partner(e, 'creditor', 'Arrendamientos Financieros Ficticios SA', 'A38109096');

  -- 43. La carretilla de gasoil (usada), a crédito
  f := erp.case_invoice(e, 'purchase', dealer_c, '2026-06-01', 'CFS-0601', 'Carretilla elevadora de gasoil (usada)',
         '[{"account_no": "21300003", "amount": 9000, "tax_code": "IGIC7", "description": "Carretilla elevadora de gasoil (usada)"}]');
  select asset_id into gas from erp.create_fixed_asset(jsonb_build_object('company_id', e, 'name', 'Carretilla elevadora de gasoil (usada)',
    'asset_account_no', '21300003', 'cost', 9000, 'useful_life_months', 60, 'start_date', '2026-06-01', 'acquisition_date', '2026-06-01', 'invoice_id', f));
  perform erp.case_mark(e, 43);

  -- 44. El leasing de la furgoneta (al tipo del contrato; la opción de compra es casi segura)
  v_loan := erp.loan_create(jsonb_build_object('company_id', e, 'kind', 'leasing', 'description', 'Furgoneta refrigerada (leasing)',
    'lender', 'Arrendamientos Financieros Ficticios SA', 'lender_type', 'bank', 'fair_value', 30000, 'instalment', 672.02,
    'periods', 48, 'frequency', 12, 'purchase_option', 1000, 'rate', 5, 'rate_basis', 'contract', 'start_date', '2026-07-01',
    'asset_account_no', '21800001', 'asset_name', 'Furgoneta refrigerada (leasing)', 'useful_life_months', 96,
    'classification', jsonb_build_object('transfers_ownership', false, 'option_certain', true, 'major_part', false,
                                         'term_months', 48, 'life_months', 96)));
  perform erp.case_mark(e, 44);

  -- 45. Las cuotas de julio a diciembre: la factura de la entidad y su pago
  for k in 1 .. 6 loop
    v_inv := erp.loan_instalment_invoice(jsonb_build_object('loan_id', v_loan->>'loan_id', 'partner_id', lessor,
      'external_document_no', 'AFF-2026-' || lpad(k::text, 2, '0'), 'tax_code', 'IGIC7'));
    perform erp.case_payment(e, 'payment', lessor, (v_inv->>'date')::date, (v_inv->>'invoice_id')::uuid);
  end loop;
  perform erp.case_mark(e, 45);

  -- 46. La compra de «Salsas del Barranco» (ficticia), a pagar en 2027
  perform erp.business_combination(jsonb_build_object('company_id', e, 'date', '2026-10-01', 'seller', 'Salsas del Barranco (ficticia)',
    'price', 15000, 'assets', jsonb_build_array(jsonb_build_object('name', 'Maquinaria de Salsas del Barranco', 'asset_account_no', '21300005',
      'fair_value', 11000, 'useful_life_months', 60))));
  perform erp.case_mark(e, 46);

  -- 47. La permuta de la carretilla (comercial: de gasoil a eléctrica cambian los costes y los flujos)
  perform erp.asset_exchange(jsonb_build_object('asset_id', gas, 'date', '2026-11-01', 'commercial', true, 'fair_value_given', 7000,
    'cash_paid', 6000, 'tax_code', 'IGIC7', 'new_name', 'Carretilla elevadora eléctrica (nueva)', 'new_asset_account_no', '21300004',
    'useful_life_months', 120, 'creditor_id', dealer_c, 'debtor_id', dealer_d, 'external_document_no', 'CFS-1101'));
  perform erp.case_mark(e, 47);
end $$;
revoke all on function erp.af2_case_salsas(uuid) from public, anon;
grant execute on function erp.af2_case_salsas(uuid) to authenticated;

-- 0129 · el caso, al final de las inversiones financieras: el inmovilizado del segundo semestre
create or replace function erp.fa_case_salsas(e uuid)
returns void
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare v_part uuid;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.financial_assets where company_id = e) then return; end if;
  if not exists (select 1 from erp.gl_accounts where company_id = e and account_no = '57200001') then return; end if;
  v_part := erp.fa_post_purchase(jsonb_build_object('company_id', e, 'code', 'PART-01', 'instrument', 'equity', 'category', 'cost',
    'name', 'Participación del 5 % en Envases Ficticios del Teide, S. L. (no cotiza)',
    'purchase_date', '2026-06-01', 'price', 3000, 'costs', 0, 'cash_account_no', '57200001'));
  perform erp.case_mark(e, 38);
  perform erp.fa_post_dividend(jsonb_build_object('asset_id', v_part, 'date', '2026-06-15', 'amount', 120, 'withholding_pct', 19,
    'pre_acquisition', true, 'profits_year', 2025, 'cash_account_no', '57200001'));
  perform erp.case_mark(e, 39);
  perform erp.fa_post_purchase(jsonb_build_object('company_id', e, 'code', 'BONO-29', 'instrument', 'debt', 'category', 'amortized_cost',
    'name', 'Bono a 3 años de Energía Ficticia del Atlántico, S. A.',
    'purchase_date', '2026-07-01', 'price', 4750, 'costs', 50, 'nominal', 5000, 'coupon_rate', 3, 'maturity_date', '2029-06-30',
    'cash_account_no', '57200001'));
  perform erp.case_mark(e, 40);
  perform erp.fa_post_purchase(jsonb_build_object('company_id', e, 'code', 'ACC-01', 'instrument', 'equity', 'category', 'trading',
    'name', 'Acciones de Puertos Ficticios de Canarias, S. A. (cotizan)',
    'purchase_date', '2026-10-01', 'quantity', 500, 'unit_price', 10, 'costs', 15, 'cash_account_no', '57200001'));
  perform erp.case_mark(e, 41);
  -- v0.90.0 · 43 a 47. El inmovilizado del segundo semestre (§3 del diseño v0.90.0)
  perform erp.af2_case_salsas(e);
end $$;

insert into erp.case_steps (case_key, n, phase, date_label, date_label_en, title, title_en, entry, why, why_en, screen, checklist_code) values
('salsas_laurisilva', 43, 'year', '1 de junio', '1 June', 'Una carretilla de gasoil usada', 'A used diesel forklift',
 '213 y 472 a 410 · 9.630,00',
 'La empresa compra una carretilla elevadora de gasoil usada por 9.000 € más IGIC. La paga en 2027. Vida útil: 5 años, 150 € al mes.',
 'The company buys a used diesel forklift for €9,000 plus IGIC. It pays in 2027. Useful life: 5 years, €150 a month.', 'assets', null),
('salsas_laurisilva', 44, 'year', '1 de julio', '1 July', 'Una furgoneta que no es tuya, pero está en tu balance', 'A van that is not yours, but is on your balance sheet',
 '218 a 524 y 174 · 30.000,00',
 'Leasing de una furgoneta refrigerada: 48 cuotas de 672,02 € y una opción de compra de 1.000 € casi segura. La empresa se queda los riesgos y las ventajas: es un arrendamiento financiero. La furgoneta entra como activo y, enfrente, la deuda: 6.716,78 a corto (lo que se devuelve en 12 meses) y 23.283,22 a largo.',
 'Lease of a refrigerated van: 48 instalments of €672.02 and an almost certain €1,000 purchase option. The company keeps the risks and rewards: it is a finance lease. The van goes in as an asset and, opposite, the debt: 6,716.78 short term (what is repaid within 12 months) and 23,283.22 long term.', 'financing', null),
('salsas_laurisilva', 45, 'year', 'De julio a diciembre', 'July to December', 'Cada cuota, partida en dos', 'Each instalment, split in two',
 '662 + 524 + 472 a 410 · 410 a 572 · 719,06 al mes',
 'Cada cuota tiene interés (gasto, 662) y devolución de la deuda (524). La primera: 125,00 de interés y 547,02 de deuda. El interés baja cada mes porque se debe menos. De julio a diciembre: 715,62 de intereses, 3.316,50 de deuda devuelta y 4.314,36 que salen del banco.',
 'Each instalment has interest (expense, 662) and debt repayment (524). The first: 125.00 of interest and 547.02 of debt. Interest falls every month because less is owed. From July to December: 715.62 of interest, 3,316.50 of debt repaid and 4,314.36 leaving the bank.', 'financing', null),
('salsas_laurisilva', 46, 'year', '1 de octubre', '1 October', 'Pagar más de lo que valen las cosas', 'Paying more than things are worth',
 '213 y 204 a 523 · 15.000,00',
 'La empresa compra el negocio de «Salsas del Barranco» (ficticia) por 15.000 €. Su maquinaria vale 11.000. Los 4.000 de más pagan la clientela y el nombre: es el fondo de comercio (204). Se amortiza en 10 años y, si se deteriora, ese deterioro no se revierte nunca.',
 'The company buys the business of «Salsas del Barranco» (fictitious) for €15,000. Its machinery is worth 11,000. The extra 4,000 pays for the customers and the name: it is goodwill (204). It is amortised over 10 years and, if impaired, that impairment is never reversed.', 'assets', null),
('salsas_laurisilva', 47, 'year', '1 de noviembre', '1 November', 'Cambiar una máquina por otra', 'Swapping one machine for another',
 '2813 y 671 a 213 · 213 y 472 a 410 · 440 a 213 y 477',
 'La carretilla de gasoil se entrega a cambio de una eléctrica nueva, pagando 6.000 €. Es una permuta comercial: pasar de gasoil a eléctrica cambia los costes. La nueva vale 7.000 (lo que valía la vieja) + 6.000 = 13.000. La vieja estaba en libros a 8.250: pérdida de 1.250 (671). El IGIC son dos operaciones: 490 por la entrega y 910 por la compra.',
 'The diesel forklift is handed over for a new electric one, paying €6,000. It is a commercial exchange: going from diesel to electric changes the costs. The new one is worth 7,000 (what the old one was worth) + 6,000 = 13,000. The old one was on the books at 8,250: a loss of 1,250 (671). IGIC is two operations: 490 on the delivery and 910 on the purchase.', 'assets', null),
('salsas_laurisilva', 48, 'closing', '31 de diciembre', '31 December', 'Leasing: la deuda del año que viene, a corto', 'Lease: next year''s debt, to short term',
 '174 a 524 · 3.486,18',
 'Al cierre, lo que se devolverá en los 12 meses siguientes pasa a corto plazo. A 31-12 se deben 26.683,50: 6.886,46 a corto y 19.797,04 a largo.',
 'At year end, what will be repaid in the next 12 months moves to short term. At 31-12 the debt is 26,683.50: 6,886.46 short term and 19,797.04 long term.', 'financing', 'financing'),
('salsas_laurisilva', 49, 'closing', '31 de diciembre', '31 December', 'Amortización del inmovilizado nuevo', 'Depreciation of the new assets',
 '681 a 2818 · 1.875,00 · 681 a 2813 · 766,67 · 680 a 2804 · 100,00',
 'La furgoneta se amortiza en su vida útil (8 años), no en los 4 del contrato, porque la opción es casi segura: 30.000 × 6/96 = 1.875. La carretilla eléctrica, 216,67; la maquinaria comprada, 550; y el fondo de comercio, 100.',
 'The van is depreciated over its useful life (8 years), not the 4 of the contract, because the option is almost certain: 30,000 × 6/96 = 1,875. The electric forklift, 216.67; the machinery bought, 550; and goodwill, 100.', 'assets', 'depreciation')
on conflict (case_key, n) do update set phase = excluded.phase, date_label = excluded.date_label, date_label_en = excluded.date_label_en,
  title = excluded.title, title_en = excluded.title_en, entry = excluded.entry, why = excluded.why, why_en = excluded.why_en,
  screen = excluded.screen, checklist_code = excluded.checklist_code;

update erp.cases set
  description = description || ' En el segundo semestre completa su inmovilizado: una furgoneta en leasing, la compra de un pequeño negocio (con fondo de comercio) y la permuta de una carretilla.',
  description_en = description_en || ' In the second half it completes its fixed assets: a van on a finance lease, the purchase of a small business (with goodwill) and the exchange of a forklift.'
where key = 'salsas_laurisilva' and description not like '%segundo semestre completa%';

-- ---------------------------------------------------------------------
-- 6) Las empresas del caso que ya existen: el segundo semestre, en nombre de su administrador
-- ---------------------------------------------------------------------
do $$ declare e uuid; v_admin uuid; begin
  for e in select co.id from erp.companies co where co.case_key = 'salsas_laurisilva' loop
    if exists (select 1 from erp.financial_assets a where a.company_id = e and a.code = 'ACC-01')
       and not exists (select 1 from erp.loans l where l.company_id = e and l.kind = 'leasing') then
      select cu.user_id into v_admin from erp.company_users cu where cu.company_id = e and cu.role = 'admin' order by cu.user_id limit 1;
      if v_admin is not null then
        perform set_config('request.jwt.claim.sub', v_admin::text, true);
        perform erp.af2_case_salsas(e);
        perform set_config('request.jwt.claim.sub', '', true);
      end if;
    end if;
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 7) Control AF-126: sin nombres comerciales en el glosario (la copia de la base de datos, igual que src/glossary.js)
-- ---------------------------------------------------------------------
insert into erp.concepts (key, sort, term, definition, example, term_en, definition_en, example_en, bc, sap, pgc) values
('exercise', 530, 'Supuesto práctico', 'Enunciado de una operación real que hay que contabilizar, como en los manuales y exámenes de contabilidad. El ERP corrige el asiento línea a línea: la cuenta por su grupo o subgrupo del PGC (vale cualquier subcuenta), el lado y el importe, y explica los errores frecuentes.', 'Compra de mercaderías por 2.000 + IVA 21 %: 600 D 2.000 · 472 D 420 / 400 H 2.420.', 'Practice case', 'The statement of a real operation to be recorded, as in accounting textbooks and exams. The ERP grades the entry line by line: the account by its PGC group or subgroup (any sub-account is accepted), the side and the amount, and explains frequent mistakes.', 'Purchase of goods for 2,000 + 21 % VAT: 600 Dr 2,000 · 472 Dr 420 / 400 Cr 2,420.', 'Training scenario (sandbox company)', 'Training exercise (demo company)', '{}')
on conflict (key) do update set
  sort = excluded.sort, term = excluded.term, definition = excluded.definition, example = excluded.example,
  term_en = excluded.term_en, definition_en = excluded.definition_en, example_en = excluded.example_en,
  bc = excluded.bc, sap = excluded.sap, pgc = excluded.pgc;
