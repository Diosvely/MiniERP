-- =====================================================================
-- 0130 · v0.91.0 · FINANCIERA III: moneda extranjera (plan PYMES) (ADR 0102)
-- ---------------------------------------------------------------------
-- Diseño v0.91.0 (20-12-2026), criterios de Control AF-127b (todos PENDIENTES DE VALIDAR por Diosvely: Control los citó
-- de memoria; NRV 11.ª del PGC PYMES).
--   · Tipo de cambio: «1 € = x divisa», como lo publica el BCE. Lo escribe siempre quien estudia: el ERP no lo descarga.
--   · Registro inicial: importe en divisa / tipo de contado del día, al céntimo. El IGIC o el IVA, sobre la base en euros.
--   · Cobro o pago: la parte cobrada o pagada sale al tipo en libros, en proporción a la divisa (si se liquida todo lo
--     pendiente, sale todo lo pendiente en euros: no quedan céntimos sueltos). La diferencia con los euros que de verdad
--     entran o salen del banco va a la 768 (positiva) o a la 668 (negativa), por cada factura.
--   · Cierre (erp.fx_year_end): las partidas monetarias vivas (clientes y proveedores en divisa) se valoran al tipo del
--     31-12; la diferencia, a la 768 o la 668, con un asiento por divisa y su detalle por factura. Ese tipo pasa a ser el
--     tipo en libros de la factura. Sin reversión el 1 de enero (criterio del ERP, pendiente de validar).
--   · No monetarias (anticipos a proveedores 407, inmovilizado, existencias): al tipo histórico; el cierre no las toca.
--     El anticipo es una factura de anticipo (407 a 400) y su pago: la 407 se queda al tipo del día del anticipo.
--   · El banco convierte cada cobro o pago en el momento: la 572 sigue en euros.
--   · Todo lo que está en euros sigue igual: tipo 1 y ninguna diferencia.
-- Cuentas (768, 668, 430, 400, 407, 572): las del plan del ERP; PENDIENTES DE VALIDAR en el ADR 0102.
-- Fuera de esta versión: la cuenta bancaria en divisa, los préstamos en divisa, la importación con aduana, la cobertura
-- del riesgo de cambio y la descarga automática de tipos. Tampoco las rectificativas con diferencia de cambio (una
-- rectificativa en divisa va al tipo de su fecha), la retención en divisa ni vincular asientos manuales a facturas en
-- divisa.
-- El caso «Salsas Laurisilva»: pasos 50 a 54 (venta de exportación, cobro parcial, compra, anticipo y pago, en dólares;
-- tipos y empresas ficticios). El 31-12 (paso 55) lo hace quien estudia desde el cierre.
-- Pruebas: fase 114 (nueva); fases 42, 54, 58 y 60 (el asistente de cierre gana el paso 12 y los siguientes se renumeran).
-- Se puede ejecutar dos veces.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Columnas de divisa
-- ---------------------------------------------------------------------
alter table erp.invoices add column if not exists currency_code text not null default 'EUR';
alter table erp.invoices add column if not exists fx_rate numeric(14,6) not null default 1;
alter table erp.invoices add column if not exists book_fx_rate numeric(14,6) not null default 1;
alter table erp.invoices add column if not exists total_amount_fc numeric(15,2);
alter table erp.payments add column if not exists currency_code text not null default 'EUR';
alter table erp.payments add column if not exists fx_rate numeric(14,6) not null default 1;
alter table erp.payments add column if not exists amount_fc numeric(15,2);
alter table erp.payment_applications add column if not exists amount_fc numeric(15,2);
alter table erp.payment_applications add column if not exists fx_difference numeric(15,2) not null default 0;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'invoices_currency_check') then
    alter table erp.invoices add constraint invoices_currency_check
      check (currency_code ~ '^[A-Z]{3}$' and fx_rate > 0 and book_fx_rate > 0
             and (currency_code <> 'EUR' or (fx_rate = 1 and book_fx_rate = 1 and total_amount_fc is null)));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'payments_currency_check') then
    alter table erp.payments add constraint payments_currency_check
      check (currency_code ~ '^[A-Z]{3}$' and fx_rate > 0 and (currency_code <> 'EUR' or (fx_rate = 1 and amount_fc is null)));
  end if;
end $$;
comment on column erp.invoices.currency_code is 'Currency of the invoice (ISO 4217). EUR by default';
comment on column erp.invoices.fx_rate is 'Spot rate of the invoice date: 1 EUR = x currency (written by the user). 1 in euros';
comment on column erp.invoices.book_fx_rate is 'Book rate: the initial one, or the year-end rate after erp.fx_year_end';
comment on column erp.invoices.total_amount_fc is 'Total in the currency of the invoice (null in euros: it is total_amount)';
comment on column erp.payments.amount_fc is 'Amount in the currency of the payment (null in euros). amount is what enters or leaves the bank in euros';
comment on column erp.payment_applications.amount_fc is 'Part of the invoice settled, in its currency (null in euros). amount is what leaves the books, at the book rate';
comment on column erp.payment_applications.fx_difference is 'Exchange difference of this invoice in the payment: + gain (768), - loss (668)';

-- La divisa, el tipo y los importes de una factura no cambian. Solo el cierre en divisa (fx_engine) pone al día el tipo
-- en libros, y nada más.
create or replace function erp.tg_invoice_protect()
returns trigger language plpgsql set jit = off as $$
begin
  if coalesce(current_setting('erp.deleting_company', true), '') = 'on' then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  if tg_op = 'INSERT' and coalesce(current_setting('erp.invoice_engine', true), '') = 'on' then
    return new;
  end if;
  -- 0130 · v0.91.0
  if tg_op = 'UPDATE' and tg_table_name = 'invoices' then
    if new.currency_code is distinct from old.currency_code or new.fx_rate is distinct from old.fx_rate
       or new.total_amount_fc is distinct from old.total_amount_fc then
      raise exception 'The currency and the exchange rate of an invoice cannot be changed: issue a credit memo';
    end if;
    if coalesce(current_setting('erp.fx_engine', true), '') = 'on'
       and (to_jsonb(new) - 'book_fx_rate') = (to_jsonb(old) - 'book_fx_rate') then
      return new;
    end if;
  end if;
  raise exception 'Invoices are created only with post_invoice() and cannot be changed or deleted: issue a credit memo';
end $$;

-- ---------------------------------------------------------------------
-- 2) La conversión (funciones puras; Vitest comprueba lo mismo en src/fx.js)
-- ---------------------------------------------------------------------
-- Importe en divisa → euros: divisa / tipo, al céntimo (1 € = x divisa)
create or replace function erp.fx_to_eur(p_amount numeric, p_rate numeric)
returns numeric language sql immutable as $$ select round(p_amount / p_rate, 2) $$;
-- Lo que sale de los libros al cobrar o pagar parte de una factura en divisa: en proporción a la divisa, al céntimo;
-- si se liquida todo lo pendiente, todo lo pendiente en euros
create or replace function erp.fx_book_part(p_pending_eur numeric, p_pending_fc numeric, p_amount_fc numeric)
returns numeric language sql immutable as $$
  select case when p_amount_fc = p_pending_fc then p_pending_eur else round(p_pending_eur * p_amount_fc / p_pending_fc, 2) end
$$;
-- Diferencia de cambio: + positiva (768) · − negativa (668). Cobro: entra más de lo que había en libros → ganancia.
-- Pago: sale menos de lo que había en libros → ganancia.
create or replace function erp.fx_difference(p_type text, p_book_eur numeric, p_cash_eur numeric)
returns numeric language sql immutable as $$
  select case when p_type in ('collection', 'sale') then p_cash_eur - p_book_eur else p_book_eur - p_cash_eur end
$$;
revoke all on function erp.fx_to_eur(numeric, numeric), erp.fx_book_part(numeric, numeric, numeric),
  erp.fx_difference(text, numeric, numeric) from public, anon;
grant execute on function erp.fx_to_eur(numeric, numeric), erp.fx_book_part(numeric, numeric, numeric),
  erp.fx_difference(text, numeric, numeric) to authenticated;

-- La factura en divisa, pasada a euros: cada línea, importe / tipo del día (la que descuenta un anticipo, al tipo
-- histórico del anticipo: es una partida no monetaria). En euros devuelve lo mismo, con el tipo 1.
create or replace function erp.fx_invoice_payload(p jsonb)
returns jsonb language plpgsql stable set search_path = erp, public set jit = off as $$
declare
  v_cur   text := upper(coalesce(nullif(btrim(p->>'currency_code'), ''), 'EUR'));
  v_rate  numeric := nullif(btrim(p->>'fx_rate'), '')::numeric;
  v_lines jsonb := '[]'::jsonb;
  l       jsonb;
  r       numeric;
  adv     erp.invoices;
begin
  if v_cur !~ '^[A-Z]{3}$' then
    raise exception 'The currency must be a 3-letter code (EUR, USD, GBP…)';
  end if;
  if v_cur = 'EUR' then
    if v_rate is not null and v_rate <> 1 then raise exception 'An invoice in euros has exchange rate 1'; end if;
    return p || jsonb_build_object('currency_code', 'EUR', 'fx_rate', 1);
  end if;
  if v_rate is null or v_rate <= 0 then
    raise exception 'Write the exchange rate of the day: 1 € = x %', v_cur;
  end if;
  if nullif(btrim(p->>'withholding_code'), '') is not null then
    raise exception 'An invoice in % cannot have an IRPF withholding in this lab', v_cur;
  end if;
  for l in select x.value from jsonb_array_elements(coalesce(p->'lines', '[]'::jsonb)) x loop
    r := v_rate;
    if nullif(l->>'advance_invoice_id', '') is not null then
      select * into adv from erp.invoices where id = (l->>'advance_invoice_id')::uuid;
      if adv.id is not null and adv.currency_code <> v_cur then
        raise exception 'The advance % is in %: deduct it in an invoice in the same currency', adv.invoice_no, adv.currency_code;
      end if;
      r := coalesce(adv.fx_rate, v_rate);
    end if;
    v_lines := v_lines || (l || jsonb_build_object('amount_fc', l->'amount',
                                                   'amount', erp.fx_to_eur(nullif(btrim(l->>'amount'), '')::numeric, r)));
  end loop;
  return p || jsonb_build_object('currency_code', v_cur, 'fx_rate', v_rate, 'lines', v_lines);
end $$;
revoke all on function erp.fx_invoice_payload(jsonb) from public, anon;
grant execute on function erp.fx_invoice_payload(jsonb) to authenticated;

-- La vista previa del asiento, también en divisa (en euros)
create or replace function erp.preview_invoice(p jsonb)
returns table(line_no integer, account_no text, account_name text, debit numeric, credit numeric, tax_code text, tax_base numeric, line_role text)
language sql as $$
  select e.line_no, e.account_no, e.account_name, e.debit, e.credit,
         case when e.line_role = 'base' then null else e.tax_code end, e.tax_base, e.line_role
  from erp.invoice_entry_lines(erp.fx_invoice_payload(p)) e
  order by e.line_no nulls last;
$$;

-- ---------------------------------------------------------------------
-- 3) Registrar la factura con divisa y tipo
-- ---------------------------------------------------------------------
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
  -- 0130 · moneda extranjera
  v_cur       text;
  v_rate      numeric;
  v_base_fc   numeric;
begin
  -- 0130 · v0.91.0: en divisa, cada línea se pasa a euros al tipo del día (importe en divisa / tipo, al céntimo) y desde
  -- ahí todo sigue igual: el IGIC o el IVA se calcula sobre la base en euros. En euros no cambia nada (tipo 1).
  p := erp.fx_invoice_payload(p);
  v_cur := p->>'currency_code'; v_rate := (p->>'fx_rate')::numeric;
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
      if c.currency_code <> v_cur then   -- 0130
        raise exception 'The credit memo must be in the currency of the invoice it corrects (%)', c.currency_code;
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
  -- 0130 · el total en divisa: la base tal como se escribió (con su signo) + el impuesto pasado a divisa al mismo tipo
  if v_cur <> 'EUR' then
    select sum(e.sign * nullif(p->'lines'->(e.src_line - 1)->>'amount_fc', '')::numeric) into v_base_fc
    from jsonb_to_recordset(v_lines) as e(src_line int, sign int, line_role text) where e.line_role = 'base';
    v_base_fc := round(v_base_fc + (v_tax + v_surcharge) * v_rate, 2);
  end if;

  perform set_config('erp.invoice_engine', 'on', true);
  insert into erp.invoices (company_id, fiscal_year_id, invoice_type, document_kind, invoice_no, external_document_no,
                            partner_id, invoice_date, posting_date, description, corrected_invoice_id, corrected_reference,
                            total_base, total_tax, total_amount, entry_id,
                            withholding_code, withholding_base, withholding_amount, total_surcharge, is_advance,
                            currency_code, fx_rate, book_fx_rate, total_amount_fc)
  values (v_company, v_fy.id, v_type, v_kind, v_no, v_ext, v_partner.id, v_date, v_posting,
          coalesce(v_desc, ''), v_corr, v_corr_ref, v_base, v_tax, v_base + v_tax + v_surcharge, v_entry,
          case when v_wh_amt is not null then v_wh_code end, v_wh_base, coalesce(v_wh_amt, 0), v_surcharge,
          erp.invoice_is_advance(p),   -- 0103: factura de anticipo
          v_cur, v_rate, v_rate, v_base_fc)   -- 0130: divisa, tipo inicial, tipo en libros y total en divisa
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
end $function$;

-- ---------------------------------------------------------------------
-- 4) Las puestas al día del cierre (una fila por factura y fecha)
-- ---------------------------------------------------------------------
create table if not exists erp.invoice_fx_revaluations (
  id                uuid primary key default gen_random_uuid(),
  company_id        uuid not null references erp.companies(id) on delete cascade,
  invoice_id        uuid not null references erp.invoices(id) on delete cascade,
  revaluation_date  date not null,
  currency_code     text not null,
  pending_fc        numeric(15,2) not null,          -- lo pendiente en divisa ese día
  old_rate          numeric(14,6) not null,          -- tipo en libros antes
  new_rate          numeric(14,6) not null,          -- tipo de cierre (pasa a ser el tipo en libros)
  old_eur           numeric(15,2) not null,          -- lo pendiente en euros antes
  new_eur           numeric(15,2) not null,          -- … y después: pending_fc / new_rate
  amount            numeric(15,2) not null,          -- new_eur − old_eur: lo que cambia lo pendiente en euros
  entry_id          uuid references erp.journal_entries(id),
  created_by        uuid default auth.uid(),
  created_at        timestamptz not null default now(),
  unique (invoice_id, revaluation_date)
);
comment on table erp.invoice_fx_revaluations is 'Year-end revaluation of monetary items in a foreign currency (receivables and payables): one row per invoice and date';
create index if not exists invoice_fx_revaluations_company on erp.invoice_fx_revaluations (company_id, revaluation_date);
create index if not exists invoice_fx_revaluations_entry on erp.invoice_fx_revaluations (entry_id) where entry_id is not null;
alter table erp.invoice_fx_revaluations enable row level security;
drop policy if exists read on erp.invoice_fx_revaluations;
create policy read on erp.invoice_fx_revaluations for select to authenticated using (erp.can_read(company_id));
revoke all on erp.invoice_fx_revaluations from anon, public;
revoke insert, update, delete, truncate on erp.invoice_fx_revaluations from authenticated;
grant select on erp.invoice_fx_revaluations to authenticated;

-- El asiento de una puesta al día no se anula suelto desde el diario: se deshace desde el cierre
create or replace function erp.tg_entry_fx_reverse()
returns trigger language plpgsql as $$
begin
  if new.reversal_of is not null and coalesce(current_setting('erp.fx_engine', true), '') <> 'on'
     and exists (select 1 from erp.invoice_fx_revaluations where entry_id = new.reversal_of) then
    raise exception 'This entry is a year-end exchange difference: undo it from the year closing';
  end if;
  return new;
end $$;
revoke all on function erp.tg_entry_fx_reverse() from public, anon, authenticated;
drop trigger if exists entry_fx_reverse on erp.journal_entries;
create trigger entry_fx_reverse before insert on erp.journal_entries
  for each row execute function erp.tg_entry_fx_reverse();

-- ---------------------------------------------------------------------
-- 5) Partidas abiertas: lo pendiente en euros incluye las puestas al día del cierre
-- ---------------------------------------------------------------------
create or replace function erp.open_items(p_company uuid, p_date date default null)
returns table(invoice_id uuid, invoice_type text, invoice_no text, external_document_no text, partner_id uuid, partner_name text,
              partner_account_no text, invoice_date date, posting_date date, due_date date, amount_due numeric, credited numeric,
              paid numeric, pending numeric, status text, days_overdue integer)
language sql stable as $$
  with d as (select coalesce(p_date, current_date) as d),
  base as (
    select i.id, i.invoice_type, i.invoice_no, i.external_document_no, i.partner_id, bp.name, g.account_no,
           i.invoice_date, i.posting_date, coalesce(i.due_date, i.invoice_date) as due,
           i.total_amount - i.withholding_amount
             -- 0130 · v0.91.0: en divisa, lo que el cierre puso al día (en euros no hay filas)
             + coalesce((select sum(r.amount) from erp.invoice_fx_revaluations r
                         where r.invoice_id = i.id and r.revaluation_date <= d.d), 0) as due_amount,
           coalesce((select sum(c.total_amount - c.withholding_amount) from erp.invoices c
                     where c.corrected_invoice_id = i.id and c.posting_date <= d.d), 0) as credited,
           coalesce((select sum(a.amount) from erp.payment_applications a
                     join erp.payments p on p.id = a.payment_id
                     where a.invoice_id = i.id and p.payment_date <= d.d
                       and (p.cancel_entry_id is null
                            or (select ce.posting_date from erp.journal_entries ce where ce.id = p.cancel_entry_id) > d.d)
                       -- 0103 · H-011: una aplicación desaplicada (pago vinculado anulado) cuenta hasta el día anterior
                       and (a.unapplied_on is null or a.unapplied_on > d.d)), 0) as paid,
           d.d as at
    from erp.invoices i
    cross join d
    join erp.business_partners bp on bp.id = i.partner_id
    left join erp.gl_accounts g on g.id = bp.gl_account_id
    where i.company_id = p_company and i.document_kind = 'invoice' and i.posting_date <= d.d
  )
  select id, invoice_type, invoice_no, external_document_no, partner_id, name, account_no,
         invoice_date, posting_date, due,
         due_amount, credited, paid, due_amount + credited - paid,
         case when due_amount + credited - paid <= 0 then 'paid'
              when paid > 0 or credited <> 0 then 'partial' else 'pending' end,
         case when due_amount + credited - paid > 0 then greatest(at - due, 0) end
  from base;
$$;

-- Las facturas en divisa con lo pendiente en divisa y en euros, y su tipo en libros, a una fecha
create or replace function erp.fx_open_items(p_company uuid, p_date date default null)
returns table(invoice_id uuid, invoice_type text, invoice_no text, external_document_no text, partner_id uuid, partner_name text,
              invoice_date date, is_advance boolean, currency_code text, fx_rate numeric, book_fx_rate numeric,
              total_fc numeric, paid_fc numeric, pending_fc numeric, pending_eur numeric, last_revaluation date)
language sql stable set search_path = erp, public as $$
  with d as (select coalesce(p_date, current_date) as d)
  select i.id, i.invoice_type, i.invoice_no, i.external_document_no, i.partner_id, o.partner_name, i.invoice_date, i.is_advance,
         i.currency_code, i.fx_rate,
         coalesce((select r.new_rate from erp.invoice_fx_revaluations r where r.invoice_id = i.id and r.revaluation_date <= d.d
                   order by r.revaluation_date desc limit 1), i.fx_rate),
         i.total_amount_fc, fc.paid, i.total_amount_fc + fc.credited - fc.paid, o.pending,
         (select max(r.revaluation_date) from erp.invoice_fx_revaluations r where r.invoice_id = i.id and r.revaluation_date <= d.d)
  from erp.invoices i
  cross join d
  join erp.open_items(p_company, (select d from d)) o on o.invoice_id = i.id
  cross join lateral (
    select coalesce((select sum(c.total_amount_fc) from erp.invoices c
                     where c.corrected_invoice_id = i.id and c.posting_date <= d.d), 0) as credited,
           coalesce((select sum(a.amount_fc) from erp.payment_applications a join erp.payments p on p.id = a.payment_id
                     where a.invoice_id = i.id and p.payment_date <= d.d
                       and (p.cancel_entry_id is null
                            or (select ce.posting_date from erp.journal_entries ce where ce.id = p.cancel_entry_id) > d.d)
                       and (a.unapplied_on is null or a.unapplied_on > d.d)), 0) as paid) fc
  where i.company_id = p_company and i.currency_code <> 'EUR' and i.document_kind = 'invoice' and erp.can_read(p_company);
$$;
revoke all on function erp.fx_open_items(uuid, date) from public, anon;
grant execute on function erp.fx_open_items(uuid, date) to authenticated;

-- ---------------------------------------------------------------------
-- 6) Cobros y pagos: en euros, como siempre; en divisa, con la diferencia de cambio por factura
-- ---------------------------------------------------------------------
create or replace function erp.check_payment_applications(p_company uuid, p_partner uuid, p_type text, p_apps jsonb)
returns numeric language plpgsql stable set jit = off as $$
declare
  a      record;
  v_inv  erp.invoices;
  v_pend numeric;
  v_sum  numeric := 0;
begin
  if jsonb_typeof(p_apps) <> 'array' or jsonb_array_length(p_apps) = 0 then
    raise exception 'Choose at least one invoice to apply the payment to';
  end if;
  if (select count(*) from jsonb_array_elements(p_apps) x) <> (select count(distinct x->>'invoice_id') from jsonb_array_elements(p_apps) x) then
    raise exception 'The same invoice appears twice in the payment';
  end if;
  for a in select (x->>'invoice_id')::uuid as invoice_id, round((x->>'amount')::numeric, 2) as amount
           from jsonb_array_elements(p_apps) x loop
    select * into v_inv from erp.invoices where id = a.invoice_id and company_id = p_company;
    if not found then raise exception 'Invoice not found in this company'; end if;
    if v_inv.partner_id <> p_partner then
      raise exception 'Invoice % belongs to another partner', v_inv.invoice_no;
    end if;
    if v_inv.document_kind <> 'invoice' then
      raise exception 'Payments are applied to invoices, not to credit memos (%)', v_inv.invoice_no;
    end if;
    if v_inv.invoice_type <> (case p_type when 'payment' then 'purchase' else 'sale' end) then
      raise exception 'Invoice % is not a % invoice', v_inv.invoice_no,
        case p_type when 'payment' then 'received' else 'issued' end;
    end if;
    -- 0130 · v0.91.0: un cobro o pago en euros no se aplica a una factura en divisa (ni un vínculo, ni un efecto)
    if v_inv.currency_code <> 'EUR' then
      raise exception 'Invoice % is in %: a payment in EUR cannot be applied to it', v_inv.invoice_no, v_inv.currency_code;
    end if;
    if a.amount is null or a.amount <= 0 then
      raise exception 'The amount applied to invoice % must be greater than zero', v_inv.invoice_no;
    end if;
    v_pend := erp.invoice_pending(a.invoice_id);
    if a.amount > v_pend then
      raise exception 'Invoice % only has % pending (you applied %)', v_inv.invoice_no, v_pend, a.amount;
    end if;
    v_sum := v_sum + a.amount;
  end loop;
  return v_sum;
end $$;

-- Cobro o pago en divisa. p: {company_id, payment_type, partner_id, payment_date, cash_account_no, currency_code, fx_rate,
--   description?, applications: [{invoice_id, amount_fc}]}. Por cada factura: sale de libros su parte al tipo en libros
--   (fx_book_part), entran o salen del banco amount_fc / fx_rate y la diferencia va a la 768 o la 668.
create or replace function erp.post_payment_fx(p jsonb)
returns table(payment_id uuid, entry_no integer)
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_type    text := p->>'payment_type';
  v_date    date := (p->>'payment_date')::date;
  v_cur     text := upper(btrim(p->>'currency_code'));
  v_rate    numeric := nullif(btrim(p->>'fx_rate'), '')::numeric;
  v_partner erp.business_partners;
  v_cash    erp.gl_accounts;
  v_inv     erp.invoices;
  x         record;
  a         record;
  v_fy      uuid;
  v_entry   uuid;
  v_no      int;
  v_pay     uuid;
  v_docs    text;
  v_desc    text;
  v_apps    jsonb := '[]'::jsonb;
  v_bk      numeric;
  v_e       numeric;
  v_d       numeric;
  v_book    numeric := 0;
  v_cash_eur numeric := 0;
  v_fc      numeric := 0;
  v_gain    numeric := 0;
  v_loss    numeric := 0;
  v_n       int := 0;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register payments in this company'; end if;
  if v_type is null or v_type not in ('payment', 'collection') then raise exception 'Invalid payment type: %', v_type; end if;
  if v_date is null then raise exception 'The payment date is required'; end if;
  if v_cur is null or v_cur !~ '^[A-Z]{3}$' then raise exception 'The currency must be a 3-letter code (EUR, USD, GBP…)'; end if;
  if v_rate is null or v_rate <= 0 then raise exception 'Write the exchange rate of the day: 1 € = x %', v_cur; end if;

  select * into v_partner from erp.business_partners where id = (p->>'partner_id')::uuid and company_id = v_company;
  if not found then raise exception 'Choose the partner of the payment'; end if;
  if v_partner.gl_account_id is null then raise exception 'Partner % has no posting account', v_partner.name; end if;
  if v_partner.partner_type <> all ((case v_type when 'payment' then array['vendor', 'creditor'] else array['customer', 'debtor'] end)) then
    raise exception 'A % needs a %', case v_type when 'payment' then 'payment' else 'collection' end,
      case v_type when 'payment' then 'vendor or creditor' else 'customer or debtor' end;
  end if;
  select * into v_cash from erp.gl_accounts
  where company_id = v_company and account_no = p->>'cash_account_no' and account_type = 'posting';
  if not found or left(v_cash.account_no, 2) <> '57' then raise exception 'Choose a cash or bank account (57)'; end if;
  if v_cash.blocked then raise exception 'Account % is blocked', v_cash.account_no; end if;
  if exists (select 1 from erp.cash_accounts ca where ca.gl_account_id = v_cash.id and not ca.active) then
    raise exception 'Cash account % is closed', v_cash.account_no;
  end if;

  if jsonb_typeof(p->'applications') <> 'array' or jsonb_array_length(p->'applications') = 0 then
    raise exception 'Choose at least one invoice to apply the payment to';
  end if;
  if (select count(*) from jsonb_array_elements(p->'applications') y) <> (select count(distinct y->>'invoice_id') from jsonb_array_elements(p->'applications') y) then
    raise exception 'The same invoice appears twice in the payment';
  end if;

  for a in select (y->>'invoice_id')::uuid as invoice_id,
                  round(coalesce(nullif(y->>'amount_fc', ''), y->>'amount')::numeric, 2) as amount_fc
           from jsonb_array_elements(p->'applications') y loop
    select * into v_inv from erp.invoices where id = a.invoice_id and company_id = v_company;
    if not found then raise exception 'Invoice not found in this company'; end if;
    if v_inv.partner_id <> v_partner.id then raise exception 'Invoice % belongs to another partner', v_inv.invoice_no; end if;
    if v_inv.document_kind <> 'invoice' then
      raise exception 'Payments are applied to invoices, not to credit memos (%)', v_inv.invoice_no;
    end if;
    if v_inv.invoice_type <> (case v_type when 'payment' then 'purchase' else 'sale' end) then
      raise exception 'Invoice % is not a % invoice', v_inv.invoice_no, case v_type when 'payment' then 'received' else 'issued' end;
    end if;
    if v_inv.currency_code <> v_cur then
      raise exception 'Invoice % is in %: a payment in % cannot be applied to it', v_inv.invoice_no, v_inv.currency_code, v_cur;
    end if;
    if v_inv.posting_date > v_date then
      raise exception 'Invoice % is dated after the payment', v_inv.invoice_no;
    end if;
    if exists (select 1 from erp.invoice_fx_revaluations r where r.invoice_id = v_inv.id and r.revaluation_date > v_date) then
      raise exception 'Invoice % was revalued at year end after %: the payment cannot be earlier', v_inv.invoice_no, v_date;
    end if;
    if a.amount_fc is null or a.amount_fc <= 0 then
      raise exception 'The amount applied to invoice % must be greater than zero', v_inv.invoice_no;
    end if;
    select * into x from erp.fx_open_items(v_company, '9999-12-31') o where o.invoice_id = v_inv.id;
    if a.amount_fc > x.pending_fc then
      raise exception 'Invoice % only has % % pending (you applied %)', v_inv.invoice_no, x.pending_fc, v_cur, a.amount_fc;
    end if;
    v_bk := erp.fx_book_part(x.pending_eur, x.pending_fc, a.amount_fc);   -- sale de libros, al tipo en libros
    v_e  := erp.fx_to_eur(a.amount_fc, v_rate);                           -- entra o sale del banco, al tipo de hoy
    v_d  := erp.fx_difference(v_type, v_bk, v_e);
    v_book := v_book + v_bk; v_cash_eur := v_cash_eur + v_e; v_fc := v_fc + a.amount_fc;
    if v_d > 0 then v_gain := v_gain + v_d; else v_loss := v_loss - v_d; end if;
    v_apps := v_apps || jsonb_build_object('invoice_id', v_inv.id, 'amount', v_bk, 'amount_fc', a.amount_fc, 'fx_difference', v_d);
  end loop;

  select id into v_fy from erp.fiscal_years where company_id = v_company and v_date between starting_date and ending_date;
  if v_fy is null then raise exception 'No fiscal year for date %', v_date; end if;

  select string_agg(coalesce(i.external_document_no, i.invoice_no), ', ' order by i.invoice_date, i.invoice_no) into v_docs
  from erp.invoices i where i.id in (select (y->>'invoice_id')::uuid from jsonb_array_elements(p->'applications') y);
  v_desc := coalesce(nullif(btrim(p->>'description'), ''),
                     case v_type when 'payment' then 'Pago ' else 'Cobro ' end || 'factura ' || v_docs || ' · ' || v_partner.name
                     || ' · ' || replace(trim(to_char(v_fc, 'FM999999999990.00')), '.', ',') || ' ' || v_cur || ' a ' || replace(trim(to_char(v_rate, 'FM9999990.0999')), '.', ','));

  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
  values (v_company, v_fy, v_date, left(v_desc, 250), left(v_docs, 60))
  returning id into v_entry;
  -- Cobro: banco (lo que entra) al Debe y el cliente (lo que sale de libros) al Haber
  -- Pago: el proveedor (lo que sale de libros) al Debe y el banco (lo que sale) al Haber
  -- La diferencia: 768 al Haber (positiva) y 668 al Debe (negativa)
  v_n := 1;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
  values (v_entry, v_company, v_n, case v_type when 'payment' then v_partner.gl_account_id else v_cash.id end,
          case v_type when 'payment' then v_book else v_cash_eur end, 0, case v_type when 'payment' then v_partner.id end, null);
  if v_loss > 0 then
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, v_company, v_n, erp.adjust_account(v_company, '668', 'Diferencias negativas de cambio'), v_loss, 0,
            'Diferencia negativa de cambio');
  end if;
  v_n := v_n + 1;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
  values (v_entry, v_company, v_n, case v_type when 'payment' then v_cash.id else v_partner.gl_account_id end,
          0, case v_type when 'payment' then v_cash_eur else v_book end, case v_type when 'collection' then v_partner.id end, null);
  if v_gain > 0 then
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, v_company, v_n, erp.adjust_account(v_company, '768', 'Diferencias positivas de cambio'), 0, v_gain,
            'Diferencia positiva de cambio');
  end if;
  v_no := erp.post_entry(v_entry);

  insert into erp.payments (company_id, payment_type, partner_id, payment_date, cash_account_id, amount, description, entry_id,
                            currency_code, fx_rate, amount_fc)
  values (v_company, v_type, v_partner.id, v_date, v_cash.id, v_cash_eur, v_desc, v_entry, v_cur, v_rate, v_fc)
  returning id into v_pay;
  insert into erp.payment_applications (payment_id, invoice_id, company_id, amount, amount_fc, fx_difference)
  select v_pay, (y->>'invoice_id')::uuid, v_company, (y->>'amount')::numeric, (y->>'amount_fc')::numeric, (y->>'fx_difference')::numeric
  from jsonb_array_elements(v_apps) y;

  payment_id := v_pay; entry_no := v_no;
  return next;
end $$;
revoke all on function erp.post_payment_fx(jsonb) from public, anon;
grant execute on function erp.post_payment_fx(jsonb) to authenticated;

-- El cobro o pago: en euros, como siempre; en divisa, a erp.post_payment_fx
CREATE OR REPLACE FUNCTION erp.post_payment(p jsonb)
 RETURNS TABLE(payment_id uuid, entry_no integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_type    text := p->>'payment_type';
  v_date    date := (p->>'payment_date')::date;
  v_partner erp.business_partners;
  v_cash    erp.gl_accounts;
  v_fy      uuid;
  v_sum     numeric;
  v_entry   uuid;
  v_no      int;
  v_pay     uuid;
  v_docs    text;
  v_desc    text;
begin
  -- 0130 · v0.91.0: en divisa, con su diferencia de cambio (erp.post_payment_fx). En euros, como siempre (tipo 1).
  if upper(coalesce(nullif(btrim(p->>'currency_code'), ''), 'EUR')) <> 'EUR' then
    return query select f.payment_id, f.entry_no from erp.post_payment_fx(p) f;
    return;
  end if;
  if coalesce(nullif(btrim(p->>'fx_rate'), '')::numeric, 1) <> 1 then
    raise exception 'A payment in euros has exchange rate 1';
  end if;
  if not erp.can_write(v_company) then raise exception 'No permission to register payments in this company'; end if;
  if v_type is null or v_type not in ('payment', 'collection') then raise exception 'Invalid payment type: %', v_type; end if;
  if v_date is null then raise exception 'The payment date is required'; end if;

  select * into v_partner from erp.business_partners where id = (p->>'partner_id')::uuid and company_id = v_company;
  if not found then raise exception 'Choose the partner of the payment'; end if;
  if v_partner.gl_account_id is null then raise exception 'Partner % has no posting account', v_partner.name; end if;
  if v_partner.partner_type <> all ((case v_type when 'payment' then array['vendor', 'creditor'] else array['customer', 'debtor'] end)) then
    raise exception 'A % needs a %', case v_type when 'payment' then 'payment' else 'collection' end,
      case v_type when 'payment' then 'vendor or creditor' else 'customer or debtor' end;
  end if;

  select * into v_cash from erp.gl_accounts
  where company_id = v_company and account_no = p->>'cash_account_no' and account_type = 'posting';
  if not found or left(v_cash.account_no, 2) <> '57' then
    raise exception 'Choose a cash or bank account (57)';
  end if;
  if v_cash.blocked then raise exception 'Account % is blocked', v_cash.account_no; end if;
  -- 0103 · Tesorería I: una cuenta de tesorería dada de baja no admite movimientos. (La caja en negativo ya la impide,
  -- en los dos modos, el bloqueo de saldos al revés de la 570 desde la v0.13.0: erp.tg_entry_check_inverse.)
  if exists (select 1 from erp.cash_accounts ca where ca.gl_account_id = v_cash.id and not ca.active) then
    raise exception 'Cash account % is closed', v_cash.account_no;
  end if;

  v_sum := erp.check_payment_applications(v_company, v_partner.id, v_type, p->'applications');

  select id into v_fy from erp.fiscal_years where company_id = v_company and v_date between starting_date and ending_date;
  if v_fy is null then raise exception 'No fiscal year for date %', v_date; end if;

  select string_agg(coalesce(i.external_document_no, i.invoice_no), ', ' order by i.invoice_date, i.invoice_no) into v_docs
  from erp.invoices i where i.id in (select (x->>'invoice_id')::uuid from jsonb_array_elements(p->'applications') x);
  v_desc := coalesce(nullif(btrim(p->>'description'), ''),
                     case v_type when 'payment' then 'Pago ' else 'Cobro ' end || 'factura ' || v_docs || ' · ' || v_partner.name);

  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
  values (v_company, v_fy, v_date, left(v_desc, 250), left(v_docs, 60))
  returning id into v_entry;
  -- Pago: el acreedor al Debe (se le debe menos) y el banco al Haber · Cobro: al revés
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id)
  values
    (v_entry, v_company, 1, case v_type when 'payment' then v_partner.gl_account_id else v_cash.id end, v_sum, 0,
     case v_type when 'payment' then v_partner.id end),
    (v_entry, v_company, 2, case v_type when 'payment' then v_cash.id else v_partner.gl_account_id end, 0, v_sum,
     case v_type when 'collection' then v_partner.id end);
  v_no := erp.post_entry(v_entry);

  insert into erp.payments (company_id, payment_type, partner_id, payment_date, cash_account_id, amount, description, entry_id)
  values (v_company, v_type, v_partner.id, v_date, v_cash.id, v_sum, v_desc, v_entry)
  returning id into v_pay;
  insert into erp.payment_applications (payment_id, invoice_id, company_id, amount)
  select v_pay, (x->>'invoice_id')::uuid, v_company, round((x->>'amount')::numeric, 2)
  from jsonb_array_elements(p->'applications') x;

  payment_id := v_pay; entry_no := v_no;
  return next;
end $function$;

-- ---------------------------------------------------------------------
-- 7) El cierre: las partidas monetarias vivas en divisa, al tipo del 31-12
-- ---------------------------------------------------------------------
-- Vista previa: cada factura viva en divisa con lo pendiente, su tipo en libros y, si se da el tipo de cierre de su
-- divisa en p_rates ({"USD": 1.08}), lo que valdría y la diferencia (+ a la 768, − a la 668). La 407, el inmovilizado y
-- las existencias no salen: son partidas no monetarias.
create or replace function erp.fx_year_end_preview(p_company uuid, p_date date, p_rates jsonb default '{}'::jsonb)
returns table(invoice_id uuid, invoice_type text, invoice_no text, external_document_no text, partner_name text,
              currency_code text, pending_fc numeric, book_rate numeric, book_eur numeric, new_rate numeric, new_eur numeric,
              difference numeric, done boolean)
language sql stable set search_path = erp, public as $$
  select o.invoice_id, o.invoice_type, o.invoice_no, o.external_document_no, o.partner_name, o.currency_code, o.pending_fc,
         case when r.id is not null then r.old_rate else o.book_fx_rate end,
         case when r.id is not null then r.old_eur else o.pending_eur end,
         coalesce(r.new_rate, q.rate),
         coalesce(r.new_eur, erp.fx_to_eur(o.pending_fc, q.rate)),
         case when r.id is not null then erp.fx_difference(o.invoice_type, r.old_eur, r.new_eur)
              else erp.fx_difference(o.invoice_type, o.pending_eur, erp.fx_to_eur(o.pending_fc, q.rate)) end,
         r.id is not null
  from erp.fx_open_items(p_company, p_date) o
  left join erp.invoice_fx_revaluations r on r.invoice_id = o.invoice_id and r.revaluation_date = p_date
  cross join lateral (select nullif(nullif(btrim(coalesce(p_rates, '{}'::jsonb)->>o.currency_code), ''), '0')::numeric as rate) q
  where o.pending_fc <> 0 and erp.can_read(p_company)
  order by o.currency_code, o.invoice_type desc, o.invoice_date, o.invoice_no;
$$;
revoke all on function erp.fx_year_end_preview(uuid, date, jsonb) from public, anon;
grant execute on function erp.fx_year_end_preview(uuid, date, jsonb) to authenticated;

-- Contabiliza la puesta al día: un asiento por divisa (cliente o proveedor de cada factura contra la 768 / 668) y una fila
-- por factura en invoice_fx_revaluations; el tipo de cierre pasa a ser el tipo en libros de cada factura.
--   p_rates: {"USD": 1.08, ...} con el tipo de cierre (1 € = x divisa) de cada divisa viva.
create or replace function erp.fx_year_end(p_company uuid, p_date date, p_rates jsonb)
returns jsonb
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_fy    erp.fiscal_years;
  c       record;
  r       record;
  v_rate  numeric;
  v_entry uuid;
  v_no    int;
  v_n     int;
  v_gain  numeric;
  v_loss  numeric;
  v_diff  numeric;
  v_out   jsonb := '[]'::jsonb;
begin
  if not erp.can_write(p_company) then raise exception 'No permission to post in this company'; end if;
  select * into v_fy from erp.fiscal_years where company_id = p_company and p_date between starting_date and ending_date;
  if v_fy.id is null then raise exception 'No fiscal year for date %', p_date; end if;
  if v_fy.status = 'closed' then raise exception 'The fiscal year % is closed', v_fy.year; end if;
  if exists (select 1 from erp.invoice_fx_revaluations x where x.company_id = p_company and x.revaluation_date = p_date) then
    raise exception 'The exchange differences at % are already posted', p_date;
  end if;
  if exists (select 1 from erp.invoice_fx_revaluations x where x.company_id = p_company and x.revaluation_date > p_date) then
    raise exception 'There is a later year-end revaluation: undo it first';
  end if;
  if not exists (select 1 from erp.fx_open_items(p_company, p_date) o where o.pending_fc <> 0) then
    raise exception 'There are no receivables or payables in a foreign currency at %', p_date;
  end if;
  -- Un cobro o pago en divisa posterior ya usó el tipo en libros anterior: se anula primero
  if exists (select 1 from erp.fx_open_items(p_company, p_date) o
             join erp.payment_applications a on a.invoice_id = o.invoice_id
             join erp.payments pm on pm.id = a.payment_id
             where o.pending_fc <> 0 and pm.payment_date > p_date and pm.cancel_entry_id is null and a.unapplied_on is null) then
    raise exception 'There are payments in a foreign currency after %: cancel them before the year-end revaluation', p_date;
  end if;

  for c in select distinct o.currency_code from erp.fx_open_items(p_company, p_date) o where o.pending_fc <> 0 order by 1 loop
    v_rate := nullif(btrim(coalesce(p_rates, '{}'::jsonb)->>c.currency_code), '')::numeric;
    if v_rate is null or v_rate <= 0 then
      raise exception 'Write the closing rate of %: 1 € = x %', c.currency_code, c.currency_code;
    end if;
    v_entry := null; v_n := 0; v_gain := 0; v_loss := 0;
    perform set_config('erp.fx_engine', 'on', true);
    for r in select o.*, bp.gl_account_id, erp.fx_to_eur(o.pending_fc, v_rate) as new_eur
             from erp.fx_open_items(p_company, p_date) o join erp.business_partners bp on bp.id = o.partner_id
             where o.pending_fc <> 0 and o.currency_code = c.currency_code
             order by o.invoice_type desc, o.invoice_date, o.invoice_no loop
      v_diff := r.new_eur - r.pending_eur;     -- lo que cambia lo pendiente en euros
      if v_diff <> 0 then
        if v_entry is null then
          insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
          values (p_company, v_fy.id, p_date,
                  'Diferencias de cambio al ' || to_char(p_date, 'DD-MM-YYYY') || ' · ' || c.currency_code || ' a '
                  || replace(trim(to_char(v_rate, 'FM9999990.0999')), '.', ','), 'FX-' || c.currency_code)
          returning id into v_entry;
        end if;
        v_n := v_n + 1;
        -- Cliente: sube (Debe) o baja (Haber) · Proveedor: sube lo que se debe (Haber) o baja (Debe)
        insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
        values (v_entry, p_company, v_n, r.gl_account_id,
                case when (r.invoice_type = 'sale') = (v_diff > 0) then abs(v_diff) else 0 end,
                case when (r.invoice_type = 'sale') = (v_diff > 0) then 0 else abs(v_diff) end,
                r.partner_id, coalesce(r.external_document_no, r.invoice_no) || ' · ' || replace(trim(to_char(r.pending_fc, 'FM999999999990.00')), '.', ',')
                  || ' ' || c.currency_code);
        if erp.fx_difference(r.invoice_type, r.pending_eur, r.new_eur) > 0 then
          v_gain := v_gain + abs(v_diff);
        else
          v_loss := v_loss + abs(v_diff);
        end if;
      end if;
      insert into erp.invoice_fx_revaluations (company_id, invoice_id, revaluation_date, currency_code, pending_fc, old_rate, new_rate,
                                               old_eur, new_eur, amount, entry_id)
      values (p_company, r.invoice_id, p_date, c.currency_code, r.pending_fc, r.book_fx_rate, v_rate, r.pending_eur, r.new_eur, v_diff,
              case when v_diff <> 0 then v_entry end);
      update erp.invoices set book_fx_rate = v_rate where id = r.invoice_id;
    end loop;
    if v_entry is not null then
      if v_gain > 0 then
        v_n := v_n + 1;
        insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
        values (v_entry, p_company, v_n, erp.adjust_account(p_company, '768', 'Diferencias positivas de cambio'), 0, v_gain,
                'Diferencias positivas de cambio');
      end if;
      if v_loss > 0 then
        v_n := v_n + 1;
        insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
        values (v_entry, p_company, v_n, erp.adjust_account(p_company, '668', 'Diferencias negativas de cambio'), v_loss, 0,
                'Diferencias negativas de cambio');
      end if;
      v_no := erp.post_entry(v_entry);
    end if;
    perform set_config('erp.fx_engine', 'off', true);
    v_out := v_out || jsonb_build_object('currency', c.currency_code, 'rate', v_rate, 'gain', v_gain, 'loss', v_loss,
                                         'entry_no', case when v_entry is not null then v_no end);
  end loop;
  return jsonb_build_object('date', p_date, 'currencies', v_out,
    'gain', (select sum((x->>'gain')::numeric) from jsonb_array_elements(v_out) x),
    'loss', (select sum((x->>'loss')::numeric) from jsonb_array_elements(v_out) x));
end $$;
revoke all on function erp.fx_year_end(uuid, date, jsonb) from public, anon;
grant execute on function erp.fx_year_end(uuid, date, jsonb) to authenticated;

-- Deshacer la puesta al día de una fecha (con el ejercicio abierto y sin cobros ni pagos en divisa posteriores):
-- contraasiento, el tipo en libros vuelve al anterior y se quitan sus filas
create or replace function erp.fx_year_end_undo(p_company uuid, p_date date)
returns integer
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_fy erp.fiscal_years;
  e    uuid;
  v_n  int := 0;
begin
  if not erp.can_write(p_company) then raise exception 'No permission to post in this company'; end if;
  if not exists (select 1 from erp.invoice_fx_revaluations x where x.company_id = p_company and x.revaluation_date = p_date) then
    raise exception 'There is no year-end revaluation at %', p_date;
  end if;
  select * into v_fy from erp.fiscal_years where company_id = p_company and p_date between starting_date and ending_date;
  if v_fy.status = 'closed' then raise exception 'The fiscal year % is closed', v_fy.year; end if;
  if exists (select 1 from erp.invoice_fx_revaluations x where x.company_id = p_company and x.revaluation_date > p_date) then
    raise exception 'There is a later year-end revaluation: undo it first';
  end if;
  if exists (select 1 from erp.invoice_fx_revaluations x join erp.payment_applications a on a.invoice_id = x.invoice_id
             join erp.payments pm on pm.id = a.payment_id
             where x.company_id = p_company and x.revaluation_date = p_date and pm.payment_date >= p_date
               and pm.cancel_entry_id is null and a.unapplied_on is null and pm.created_at > x.created_at) then
    raise exception 'There are payments in a foreign currency after the revaluation: cancel them first';
  end if;
  perform set_config('erp.fx_engine', 'on', true);
  for e in select distinct x.entry_id from erp.invoice_fx_revaluations x
           where x.company_id = p_company and x.revaluation_date = p_date and x.entry_id is not null loop
    perform erp.reverse_entry(e, p_date, 'Diferencias de cambio deshechas');
    v_n := v_n + 1;
  end loop;
  update erp.invoices i set book_fx_rate = x.old_rate
  from erp.invoice_fx_revaluations x where x.invoice_id = i.id and x.company_id = p_company and x.revaluation_date = p_date;
  delete from erp.invoice_fx_revaluations x where x.company_id = p_company and x.revaluation_date = p_date;
  perform set_config('erp.fx_engine', 'off', true);
  return v_n;
end $$;
revoke all on function erp.fx_year_end_undo(uuid, date) from public, anon;
grant execute on function erp.fx_year_end_undo(uuid, date) to authenticated;

-- El asiento de la puesta al día lo hace el ERP (no es manual): puede mover la 430 y la 400, que son cuentas controladas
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
     and not exists (select 1 from erp.invoice_fx_revaluations fx where fx.entry_id = e.id)   -- v0.91.0: diferencias de cambio del cierre
  from erp.journal_entries e where e.id = p_entry;
$function$;

-- La historia de una factura en divisa (la ficha): el registro, cada cobro o pago con su diferencia y cada cierre
create or replace function erp.invoice_fx_history(p_invoice uuid)
returns table(event_date date, kind text, rate numeric, amount_fc numeric, amount_eur numeric, difference numeric, entry_no integer)
language sql stable set search_path = erp, public as $$
  select * from (
    select i.posting_date as event_date, 'invoice'::text as kind, i.fx_rate as rate, i.total_amount_fc as amount_fc,
           i.total_amount as amount_eur, 0::numeric as difference, j.entry_no
    from erp.invoices i join erp.journal_entries j on j.id = i.entry_id
    where i.id = p_invoice and i.currency_code <> 'EUR'
    union all
    select pm.payment_date, case when pm.cancel_entry_id is not null or a.unapplied_on is not null then 'cancelled_payment' else pm.payment_type end,
           pm.fx_rate, a.amount_fc, a.amount, a.fx_difference, j.entry_no
    from erp.payment_applications a join erp.payments pm on pm.id = a.payment_id join erp.journal_entries j on j.id = pm.entry_id
    join erp.invoices i on i.id = a.invoice_id
    where a.invoice_id = p_invoice and i.currency_code <> 'EUR'
    union all
    select r.revaluation_date, 'revaluation', r.new_rate, r.pending_fc, r.new_eur,
           erp.fx_difference(i.invoice_type, r.old_eur, r.new_eur), j.entry_no
    from erp.invoice_fx_revaluations r join erp.invoices i on i.id = r.invoice_id
    left join erp.journal_entries j on j.id = r.entry_id
    where r.invoice_id = p_invoice
  ) h
  where erp.can_read((select company_id from erp.invoices where id = p_invoice))
  order by 1, case h.kind when 'invoice' then 0 when 'revaluation' then 2 else 1 end;
$$;
revoke all on function erp.invoice_fx_history(uuid) from public, anon;
grant execute on function erp.invoice_fx_history(uuid) to authenticated;

-- ---------------------------------------------------------------------
-- 8) El asistente de cierre: paso 12 «Diferencias de cambio» (los siguientes pasan a 13, 14 y 15)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION erp.closing_checklist(p_company uuid, p_year integer)
 RETURNS TABLE(step integer, code text, status text, detail jsonb, screen text)
 LANGUAGE plpgsql
 STABLE
 SET jit TO 'off'
AS $function$
declare
  v_fy    erp.fiscal_years;
  v_type  text := (select case c.tax_territory when 'canary_islands' then 'IGIC' else 'VAT' end from erp.companies c where c.id = p_company);
  v_n     int;
  v_m     int;
  v_txt   text;
begin
  select * into v_fy from erp.fiscal_years where company_id = p_company and year = p_year;
  if not found or not erp.can_read(p_company) then return; end if;

  -- 1) Liquidaciones de IVA / IGIC de los cuatro trimestres
  select count(*) into v_n from erp.tax_settlements s
  where s.company_id = p_company and s.year = p_year and s.status = 'posted' and s.tax_type = v_type;
  select count(*) into v_m from erp.invoices i where i.company_id = p_company and i.fiscal_year_id = v_fy.id;
  step := 1; code := 'settlements'; screen := 'settlement';
  status := case when v_n >= 4 then 'done' when v_m = 0 and v_n = 0 then 'na' else 'pending' end;
  detail := jsonb_build_object('settled', v_n, 'tax', v_type); return next;

  -- 2) Periodificaciones del año anterior revertidas
  select count(*) into v_n from erp.accruals a where a.company_id = p_company and a.status = 'active' and a.cutoff_date < v_fy.starting_date;
  step := 2; code := 'accruals_reversed'; screen := 'adjustments';
  status := case when v_n = 0 then 'done' else 'pending' end; detail := jsonb_build_object('pending', v_n); return next;

  -- 3) Amortización del inmovilizado hasta el 31/12
  select count(*), count(*) filter (where erp.asset_depr_at(a.id, v_fy.ending_date) > erp.asset_posted(a.id)) into v_m, v_n
  from erp.fixed_assets a where a.company_id = p_company and a.status = 'active' and a.start_date <= v_fy.ending_date;
  step := 3; code := 'depreciation'; screen := 'assets';
  status := case when v_m = 0 then 'na' when v_n = 0 then 'done' else 'pending' end;
  detail := jsonb_build_object('assets', v_m, 'pending', v_n); return next;

  -- 4) Deterioro del inmovilizado: el valor recuperable lo estima la empresa
  step := 4; code := 'asset_impairment'; screen := 'assets';
  status := case when v_m = 0 then 'na' else 'review' end;
  detail := jsonb_build_object('impaired', (select count(distinct ev.asset_id) from erp.asset_events ev join erp.fixed_assets a on a.id = ev.asset_id
                                            where ev.company_id = p_company and ev.kind = 'impairment' and a.status = 'active')); return next;

  -- 5) Periodificaciones del cierre (las de este año)
  select count(*) into v_n from erp.accruals a where a.company_id = p_company and a.status <> 'cancelled'
    and a.cutoff_date between v_fy.starting_date and v_fy.ending_date;
  step := 5; code := 'accruals'; screen := 'adjustments';
  status := case when v_n > 0 then 'done' else 'review' end; detail := jsonb_build_object('accruals', v_n); return next;

  -- 6) Deterioro de clientes: vencidas hace más de 6 meses sin deterioro, y deterioros de facturas ya cobradas
  select count(*) into v_n from erp.open_items(p_company, v_fy.ending_date) o
  where o.invoice_type = 'sale' and o.pending > 0 and o.due_date + interval '6 months' <= v_fy.ending_date
    and not exists (select 1 from erp.receivable_impairments i where i.invoice_id = o.invoice_id and i.status = 'active');
  select count(*) into v_m from erp.receivable_impairments i join erp.open_items(p_company, v_fy.ending_date) o on o.invoice_id = i.invoice_id
  where i.company_id = p_company and i.status = 'active' and i.method = 'individual' and o.pending <= 0;
  step := 6; code := 'bad_debts'; screen := 'adjustments';
  status := case when v_m > 0 then 'pending' when v_n > 0 then 'review' else 'done' end;
  detail := jsonb_build_object('overdue_6m', v_n, 'collected', v_m); return next;

  -- 7) Provisiones revisadas este año
  select count(*), count(*) filter (where not exists (select 1 from erp.provision_movements m where m.provision_id = pv.id
                                                      and m.movement_date between v_fy.starting_date and v_fy.ending_date))
  into v_m, v_n from erp.provisions pv where pv.company_id = p_company and pv.status = 'active'
    and exists (select 1 from erp.provision_movements m where m.provision_id = pv.id and m.movement_date <= v_fy.ending_date);
  step := 7; code := 'provisions'; screen := 'adjustments';
  status := case when v_m = 0 then 'review' when v_n = 0 then 'done' else 'pending' end;
  detail := jsonb_build_object('active', v_m, 'not_reviewed', v_n); return next;

  -- 8) Inventario del cierre (si hay existencias o compras de aprovisionamientos)
  select count(*) into v_n from erp.inventory_counts c where c.fiscal_year_id = v_fy.id and c.status = 'posted';
  -- v0.37.0 (0048): con cuentas de existencias, falta; sin ellas pero con compras de aprovisionamientos, revisar
  select count(*) into v_m from erp.gl_accounts g where g.company_id = p_company and g.account_type = 'posting' and g.account_no ~ '^3[0-6]';
  -- v0.83.0 (0122) · AF-108: con el almacén activo, la 31 / 32 la deja el cierre mensual del almacén (post_inventory la
  -- rechaza, AF-105): no cuenta aquí. Sin otras existencias, el paso queda «revisar» (hay compras) o «no aplica».
  if exists (select 1 from erp.stock_settings s where s.company_id = p_company and s.start_date <= v_fy.ending_date) then
    select count(*) into v_m from erp.gl_accounts g where g.company_id = p_company and g.account_type = 'posting'
      and g.account_no ~ '^3[0-6]' and g.account_no !~ '^3[12]';
  end if;
  step := 8; code := 'inventory'; screen := 'adjustments';
  status := case when v_n > 0 then 'done' when v_m > 0 then 'pending'
                 when exists (select 1 from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id
                              join erp.gl_accounts g on g.id = l.gl_account_id
                              where e.fiscal_year_id = v_fy.id and e.status = 'posted' and g.account_no ~ '^60[0-2]') then 'review'
                 else 'na' end;
  detail := jsonb_build_object('posted', v_n > 0, 'stock_active', exists (select 1 from erp.stock_settings s where s.company_id = p_company and s.start_date <= v_fy.ending_date)); return next;

  -- 9) v0.43.0 · Financiación: intereses devengados y reclasificación a corto de los préstamos vivos (y ninguna cuota
  --    vencida sin contabilizar)
  select count(*) into v_m from erp.loans l where l.company_id = p_company and l.status = 'active' and l.start_date <= v_fy.ending_date;
  step := 9; code := 'financing'; screen := 'financing';
  if v_m = 0 then
    status := 'na'; detail := jsonb_build_object('loans', 0);
  else
    declare pv jsonb := erp.loan_year_end_preview(p_company, v_fy.ending_date);
    begin
      status := case when (pv->>'overdue')::int > 0 or (pv->>'accrual_total')::numeric <> 0 or (pv->>'reclassification_total')::numeric <> 0
                     then 'pending' else 'done' end;
      detail := jsonb_build_object('loans', v_m, 'accrual', pv->'accrual_total', 'reclassification', pv->'reclassification_total', 'overdue', pv->'overdue');
    end;
  end if;
  return next;

  -- 10) v0.44.0 · Subvenciones: la imputación del año de las de capital (después de la amortización, paso 3)
  select count(*) into v_m from erp.grants g where g.company_id = p_company and g.kind = 'capital' and g.status = 'active' and g.grant_date <= v_fy.ending_date;
  step := 10; code := 'grants'; screen := 'grants';
  if v_m = 0 then
    status := 'na'; detail := jsonb_build_object('grants', 0);
  else
    declare gy jsonb := erp.grant_year_end_preview(p_company, v_fy.ending_date);
    begin
      status := case when (gy->>'imputation_total')::numeric > 0 or (gy->>'tax_total')::numeric > 0 or (gy->>'depreciation_pending')::int > 0 then 'pending' else 'done' end;
      detail := jsonb_build_object('grants', v_m, 'imputation', gy->'imputation_total', 'depreciation_pending', gy->'depreciation_pending');
    end;
  end if;
  return next;

  -- 11) v0.89.0 · Activos financieros: intereses por el TIE, valor razonable de los de negociar y deterioro de los de coste
  select count(*), count(*) filter (where not exists (
           select 1 from erp.financial_asset_events e where e.asset_id = a.id and e.event_date = v_fy.ending_date
             and e.kind = case a.category when 'amortized_cost' then 'interest' when 'trading' then 'fair_value' else 'impairment' end))
    into v_m, v_n
  from erp.financial_assets a where a.company_id = p_company and a.status = 'active' and a.purchase_date <= v_fy.ending_date;
  step := 11; code := 'financial_assets'; screen := 'investments';
  status := case when v_m = 0 then 'na' when v_n = 0 then 'done' else 'pending' end;
  detail := jsonb_build_object('assets', v_m, 'pending', v_n); return next;

  -- 12) v0.91.0 · Diferencias de cambio: las partidas monetarias vivas en divisa (clientes y proveedores), al tipo del
  --     31-12. Pide el tipo de cierre de cada divisa viva; las no monetarias (anticipos 407, inmovilizado) no entran.
  select coalesce(jsonb_agg(distinct x.currency_code), '[]'::jsonb), count(*),
         count(*) filter (where not exists (select 1 from erp.invoice_fx_revaluations r
                                            where r.invoice_id = x.invoice_id and r.revaluation_date = v_fy.ending_date))
    into detail, v_m, v_n
  from erp.fx_open_items(p_company, v_fy.ending_date) x where x.pending_fc <> 0;
  step := 12; code := 'fx_differences'; screen := 'closing';
  status := case when v_m = 0 then 'na' when v_n = 0 then 'done' else 'pending' end;
  detail := jsonb_build_object('currencies', detail, 'invoices', v_m, 'pending', v_n); return next;

  -- 13) Comprobaciones del auditor sin avisos ni errores
  select count(*), string_agg(c.code, ', ' order by c.sort) into v_n, v_txt
  from erp.run_audit_checks(p_company, p_year, v_fy.ending_date) c where c.status in ('warning', 'error');
  step := 13; code := 'audit_checks'; screen := 'checks';
  status := case when v_n = 0 then 'done' else 'pending' end; detail := jsonb_build_object('open', v_n, 'codes', v_txt); return next;

  -- 14) v0.41.0 · Impuesto sobre Sociedades (antes de la regularización)
  step := 14; code := 'corporate_tax'; screen := 'corporate_tax';
  status := case when exists (select 1 from erp.corporate_tax_returns r where r.fiscal_year_id = v_fy.id and r.status = 'posted') then 'done'
                 when erp.pre_tax_result(p_company, v_fy.id) = 0 then 'na' else 'pending' end;
  detail := jsonb_build_object('pre_tax_result', erp.pre_tax_result(p_company, v_fy.id)); return next;

  -- 15) Cierre del ejercicio (regularización, cierre y apertura)
  step := 15; code := 'close'; screen := 'closing';
  status := case when v_fy.status = 'closed' then 'done' else 'pending' end;
  detail := jsonb_build_object('fiscal_year_status', v_fy.status); return next;
end $function$;

-- ---------------------------------------------------------------------
-- 9) El caso «Salsas Laurisilva»: moneda extranjera (§3 del diseño v0.91.0; tipos y empresas ficticios)
-- ---------------------------------------------------------------------
-- 50. 15-09 · venta de exportación de 10.000 USD a 1,10 = 9.090,91, exenta (IGIC_EXP)
-- 51. 15-10 · cobro de 6.000 USD a 1,05: entran 5.714,29; salen de libros 5.454,55; 768 = 259,74
-- 52. 15-11 · compra de 5.000 USD a 1,06 = 4.716,98 (no sujeta en Canarias: la importación no entra en esta versión)
-- 53. 01-12 · anticipo de 2.000 USD a 1,07 = 1.869,16 a otro proveedor: factura de anticipo (407 a 400) y su pago
-- 54. 20-12 · pago de los 5.000 USD a 1,04: salen 4.807,69; salen de libros 4.716,98; 668 = 90,71
-- 55. 31-12 · cierre: 4.000 USD por cobrar a 1,08 = 3.703,70 (+67,34 a la 768); el anticipo no se toca (desde el cierre)
create or replace function erp.fx_case_salsas(e uuid)
returns void
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  cust uuid; spice uuid; chili uuid; f uuid; v_407 uuid; v_adv text;
begin
  if auth.uid() is not null and not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  if exists (select 1 from erp.invoices where company_id = e and currency_code <> 'EUR') then return; end if;
  if not exists (select 1 from erp.loans where company_id = e and kind = 'leasing') then return; end if;
  v_407 := erp.adjust_account(e, '407', 'Anticipos a proveedores');
  v_adv := (select account_no from erp.gl_accounts where id = v_407);
  select partner_id into cust  from erp.create_partner(e, 'customer', 'Hot Sauce Imports (ficticio)', null, 'non_eu');
  select partner_id into spice from erp.create_partner(e, 'vendor',   'Spice Traders (ficticio)', null, 'non_eu');
  select partner_id into chili from erp.create_partner(e, 'vendor',   'Chili Growers Co. (ficticio)', null, 'non_eu');

  -- 50. La venta de exportación en dólares
  select invoice_id into f from erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'sale', 'document_kind', 'invoice',
    'partner_id', cust, 'invoice_date', '2026-09-15', 'description', 'Exportación de salsas · 10.000 USD a 1,10 (tipo ficticio)',
    'currency_code', 'USD', 'fx_rate', 1.10,
    'lines', jsonb_build_array(jsonb_build_object('account_no', '70100001', 'amount', 10000, 'tax_code', 'IGIC_EXP',
                                                  'description', 'Salsas para exportación'))));
  perform erp.case_mark(e, 50);
  -- 51. El cobro parcial: 6.000 USD
  perform erp.post_payment(jsonb_build_object('company_id', e, 'payment_type', 'collection', 'partner_id', cust,
    'payment_date', '2026-10-15', 'cash_account_no', '57200001', 'currency_code', 'USD', 'fx_rate', 1.05,
    'applications', jsonb_build_array(jsonb_build_object('invoice_id', f, 'amount_fc', 6000))));
  perform erp.case_mark(e, 51);
  -- 52. La compra de especias en dólares
  select invoice_id into f from erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'purchase', 'document_kind', 'invoice',
    'partner_id', spice, 'invoice_date', '2026-11-15', 'external_document_no', 'ST-2026-1115',
    'description', 'Especias · 5.000 USD a 1,06 (tipo ficticio)', 'currency_code', 'USD', 'fx_rate', 1.06,
    'lines', jsonb_build_array(jsonb_build_object('account_no', '60100001', 'amount', 5000, 'tax_code', 'IGIC_NS',
                                                  'description', 'Especias'))));
  perform erp.case_mark(e, 52);
  -- 53. El anticipo de 2.000 USD a otro proveedor: factura de anticipo y su pago el mismo día (sin diferencia)
  perform erp.post_payment(jsonb_build_object('company_id', e, 'payment_type', 'payment', 'partner_id', chili,
    'payment_date', '2026-12-01', 'cash_account_no', '57200001', 'currency_code', 'USD', 'fx_rate', 1.07,
    'applications', jsonb_build_array(jsonb_build_object('amount_fc', 2000, 'invoice_id',
      (select invoice_id from erp.post_invoice(jsonb_build_object('company_id', e, 'invoice_type', 'purchase', 'document_kind', 'invoice',
         'partner_id', chili, 'invoice_date', '2026-12-01', 'external_document_no', 'CG-2026-1201', 'is_advance', true,
         'description', 'Anticipo de chiles para 2027 · 2.000 USD a 1,07 (tipo ficticio)', 'currency_code', 'USD', 'fx_rate', 1.07,
         'lines', jsonb_build_array(jsonb_build_object('account_no', v_adv, 'amount', 2000, 'tax_code', 'IGIC_NS',
                                                       'description', 'Anticipo de chiles')))))))));
  perform erp.case_mark(e, 53);
  -- 54. El pago de los 5.000 USD de las especias
  perform erp.post_payment(jsonb_build_object('company_id', e, 'payment_type', 'payment', 'partner_id', spice,
    'payment_date', '2026-12-20', 'cash_account_no', '57200001', 'currency_code', 'USD', 'fx_rate', 1.04,
    'applications', jsonb_build_array(jsonb_build_object('invoice_id', f, 'amount_fc', 5000))));
  perform erp.case_mark(e, 54);
end $$;
revoke all on function erp.fx_case_salsas(uuid) from public, anon;
grant execute on function erp.fx_case_salsas(uuid) to authenticated;

-- 0130 · el caso, al final del inmovilizado: la moneda extranjera
CREATE OR REPLACE FUNCTION erp.af2_case_salsas(e uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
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
  -- v0.91.0 · 50 a 54. La moneda extranjera (§3 del diseño v0.91.0)
  perform erp.fx_case_salsas(e);
end $function$;

insert into erp.case_steps (case_key, n, phase, date_label, date_label_en, title, title_en, entry, why, why_en, screen, checklist_code) values
('salsas_laurisilva', 50, 'year', '15 de septiembre', '15 September', 'Una venta en dólares', 'A sale in dollars',
 '430 a 701 · 9.090,91',
 'La empresa exporta salsas a «Hot Sauce Imports (ficticio)» por 10.000 dólares. Ese día 1 € = 1,10 $ (tipo ficticio): 10.000 / 1,10 = 9.090,91 €. Es una exportación fuera de la UE: va exenta de IGIC. El tipo lo escribes tú: el ERP no lo descarga.',
 'The company exports sauces to «Hot Sauce Imports (fictitious)» for 10,000 dollars. That day €1 = $1.10 (fictitious rate): 10,000 / 1.10 = €9,090.91. It is an export outside the EU: exempt from IGIC. You write the rate: the ERP does not download it.', 'invoices', null),
('salsas_laurisilva', 51, 'year', '15 de octubre', '15 October', 'La misma factura vale distinto cada día', 'The same invoice is worth a different amount each day',
 '572 a 430 y 768 · 5.714,29',
 'El cliente paga 6.000 $. Ahora 1 € = 1,05 $: entran 5.714,29 €. En libros esos 6.000 $ valían 6.000 / 1,10 = 5.454,55. El euro está más barato y recibes más euros: los 259,74 de más son un ingreso financiero (768).',
 'The customer pays $6,000. Now €1 = $1.05: €5,714.29 come in. On the books those $6,000 were worth 6,000 / 1.10 = 5,454.55. The euro is cheaper and you receive more euros: the extra 259.74 is financial income (768).', 'payments', null),
('salsas_laurisilva', 52, 'year', '15 de noviembre', '15 November', 'Una compra en dólares', 'A purchase in dollars',
 '601 a 400 · 4.716,98',
 'Especias de «Spice Traders (ficticio)» por 5.000 $. Ese día 1 € = 1,06 $: 5.000 / 1,06 = 4.716,98 €. Los impuestos de la importación en aduana no entran en esta versión.',
 'Spices from «Spice Traders (fictitious)» for $5,000. That day €1 = $1.06: 5,000 / 1.06 = €4,716.98. Import taxes at customs are not part of this version.', 'invoices', null),
('salsas_laurisilva', 53, 'year', '1 de diciembre', '1 December', 'Un anticipo que ya no cambia', 'An advance that no longer changes',
 '407 a 400 · 400 a 572 · 1.869,16',
 'Se adelantan 2.000 $ a otro proveedor para los chiles de 2027. A 1,07: 1.869,16 €. Lo que ya pagaste no cambia: el anticipo es una partida no monetaria y se queda al tipo de hoy. La factura llegará en 2027.',
 'An advance of $2,000 is paid to another supplier for the 2027 chillies. At 1.07: €1,869.16. What you already paid does not change: the advance is a non-monetary item and stays at today''s rate. The invoice will arrive in 2027.', 'payments', null),
('salsas_laurisilva', 54, 'year', '20 de diciembre', '20 December', 'Pagar cuando el euro vale menos', 'Paying when the euro is worth less',
 '400 y 668 a 572 · 4.807,69',
 'Se pagan los 5.000 $ de las especias. Ahora 1 € = 1,04 $: salen 4.807,69 €. En libros se debían 4.716,98. Pagas 90,71 € más: es un gasto financiero (668).',
 'The $5,000 for the spices is paid. Now €1 = $1.04: €4,807.69 go out. The books showed 4,716.98 owed. You pay €90.71 more: it is a financial expense (668).', 'payments', null),
('salsas_laurisilva', 55, 'closing', '31 de diciembre', '31 December', 'Lo que te deben en dólares, al tipo de hoy', 'What you are owed in dollars, at today''s rate',
 '430 a 768 · 67,34',
 'Al cierre, lo que debes o te deben en divisa se pone al día. Quedan 4.000 $ por cobrar: en libros 3.636,36; a 1,08, 3.703,70. La diferencia, 67,34, va a la 768. El anticipo no se toca: sigue en 1.869,16. En 2026: 768 = 327,08, 668 = 90,71 y el banco, −962,56.',
 'At year end, what you owe or are owed in a foreign currency is updated. $4,000 is still to be collected: 3,636.36 on the books; at 1.08, 3,703.70. The difference, 67.34, goes to 768. The advance is not touched: it stays at 1,869.16. In 2026: 768 = 327.08, 668 = 90.71 and the bank, −962.56.', 'closing', 'fx_differences')
on conflict (case_key, n) do update set phase = excluded.phase, date_label = excluded.date_label, date_label_en = excluded.date_label_en,
  title = excluded.title, title_en = excluded.title_en, entry = excluded.entry, why = excluded.why, why_en = excluded.why_en,
  screen = excluded.screen, checklist_code = excluded.checklist_code;

update erp.cases set
  description = description || ' Y vende y compra en dólares: aprende por qué la misma factura vale distinto cada día.',
  description_en = description_en || ' And it sells and buys in dollars: learn why the same invoice is worth a different amount each day.'
where key = 'salsas_laurisilva' and description not like '%vende y compra en dólares%';

-- ---------------------------------------------------------------------
-- 10) Las empresas del caso que ya existen: la moneda extranjera, en nombre de su administrador
-- ---------------------------------------------------------------------
do $$ declare e uuid; v_admin uuid; begin
  for e in select co.id from erp.companies co where co.case_key = 'salsas_laurisilva' loop
    if exists (select 1 from erp.loans l where l.company_id = e and l.kind = 'leasing')
       and not exists (select 1 from erp.invoices i where i.company_id = e and i.currency_code <> 'EUR') then
      select cu.user_id into v_admin from erp.company_users cu where cu.company_id = e and cu.role = 'admin' order by cu.user_id limit 1;
      if v_admin is not null then
        perform set_config('request.jwt.claim.sub', v_admin::text, true);
        perform erp.fx_case_salsas(e);
        perform set_config('request.jwt.claim.sub', '', true);
      end if;
    end if;
  end loop;
end $$;
