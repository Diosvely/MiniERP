-- =====================================================================
-- 0159 · v1.21.4 · ANTICIPOS, NUMERACIÓN Y VENTAS SIN FACTURAR: lo que confirmó la tercera auditoría externa (ADR 0135)
-- ---------------------------------------------------------------------
--   1. Un anticipo no se descuenta más de lo que queda: se suman todas las líneas de la factura y se reserva mientras se registra.
--   2. Una venta no descuenta un anticipo posterior a la operación: eso es un cobro de la factura, y no lleva otra cuota.
--   3. Los números no se recortan al pasar de cuatro cifras (la factura 10.000 salía como la 1000).
--   4. El aviso de la 4309 dice qué periodificaciones hay y si ya están revertidas. También sirve a la liquidación.
--   5. La ficha 4309: que tenga saldo no basta para anularla.
-- No cambia nada de lo ya registrado. Va después de la 0158. Pruebas: fase 141. Re-ejecutable.
-- =====================================================================

-- ---------- 1. Piezas ----------
create or replace function erp.seq_no(p_no bigint, p_digits int)
returns text language sql immutable set search_path = erp, public as $$
  select lpad(p_no::text, greatest(p_digits, length(p_no::text)), '0');
$$;
comment on function erp.seq_no(bigint, int) is 'Number with at least that many digits: pads with zeros and never cuts (ADR 0135)';
revoke all on function erp.seq_no(bigint, int) from public, anon;
grant execute on function erp.seq_no(bigint, int) to authenticated;

-- Ley 20/1991, art. 18.Dos, y Ley 37/1992, art. 75.Dos: solo el cobro ANTERIOR a la operación adelanta el impuesto
create or replace function erp.check_advance_date(p_type text, p_invoice uuid, p_date date, p_line int)
returns void language plpgsql stable set search_path = erp, public as $$
declare v erp.invoices;
begin
  if p_type <> 'sale' then return; end if;
  select * into v from erp.invoices where id = p_invoice;
  if v.posting_date > p_date then
    raise exception 'Line %: the advance % was collected on %, after the operation (%)', p_line, v.invoice_no, to_char(v.posting_date, 'DD/MM/YYYY'), to_char(p_date, 'DD/MM/YYYY');
  end if;
end $$;
comment on function erp.check_advance_date(text, uuid, date, int) is 'A sale cannot deduct an advance collected after its operation: that is a payment of the invoice (ADR 0135)';
revoke all on function erp.check_advance_date(text, uuid, date, int) from public, anon;
grant execute on function erp.check_advance_date(text, uuid, date, int) to authenticated;

-- Anticipos que se van a descontar y no constan cobrados o pagados del todo. Solo avisa
create or replace function erp.uncollected_advances(p_company uuid, p_invoices uuid[])
returns table (invoice_id uuid, invoice_no text, pending numeric) language sql stable set search_path = erp, public as $$
  select o.invoice_id, coalesce(o.external_document_no, o.invoice_no), o.pending
  from erp.open_items(p_company, '9999-12-31') o join erp.invoices i on i.id = o.invoice_id
  where erp.can_read(p_company) and o.invoice_id = any (p_invoices) and i.is_advance and o.pending > 0 order by 2;
$$;
comment on function erp.uncollected_advances(uuid, uuid[]) is 'Advance invoices of that list with no full collection or payment recorded (ADR 0135)';
revoke all on function erp.uncollected_advances(uuid, uuid[]) from public, anon;
grant execute on function erp.uncollected_advances(uuid, uuid[]) to authenticated;

-- Ventas sin facturar en la 4309 a una fecha: cuenta a cuenta, con sus periodificaciones. «other» es lo que viene de otro sitio (obra, hotel, horas)
create or replace function erp.unbilled_sales(p_company uuid, p_date date)
returns jsonb language sql stable set search_path = erp, public as $$
  select jsonb_agg(jsonb_build_object('account_no', x.account_no, 'name', x.name, 'balance', x.balance, 'accruals', coalesce(a.list, '[]'::jsonb),
                                      'other', x.balance - coalesce(a.total, 0)) order by x.account_no)
  from (select g.id, g.account_no, g.name, sum(l.debit - l.credit) as balance
        from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id and e.status = 'posted'
        join erp.gl_accounts g on g.id = l.gl_account_id
        where erp.can_read(p_company) and l.company_id = p_company and g.company_id = p_company and g.account_no like '4309%' and e.posting_date <= p_date
        group by g.id, g.account_no, g.name having sum(l.debit - l.credit) > 0) x
  left join lateral (
    select sum(c.amount) as total, jsonb_agg(jsonb_build_object('code', c.code, 'description', c.description, 'amount', c.amount,
             'cutoff_date', c.cutoff_date, 'reversed_on', c.reversal_date) order by c.code) as list
    from erp.accruals c
    where c.company_id = p_company and c.kind = 'accrued_income' and c.balance_account_id = x.id and c.cutoff_date <= p_date
      and (c.status = 'active' or (c.status = 'reversed' and c.reversal_date > p_date))) a on true;
$$;
comment on function erp.unbilled_sales(uuid, date) is 'Sales recorded without an invoice (4309) at a date, with their accruals (ADR 0135)';
revoke all on function erp.unbilled_sales(uuid, date) from public, anon;
grant execute on function erp.unbilled_sales(uuid, date) to authenticated;

CREATE OR REPLACE FUNCTION erp.invoice_date_notices(p_company uuid, p_invoice_date date, p_operation_date date)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select jsonb_build_object(
    -- RD 1619/2012, art. 11: a un empresario o profesional, antes del día 16 del mes siguiente
    'late', case when p_invoice_date > (date_trunc('month', p_operation_date) + interval '1 month 14 days')::date
                 then jsonb_build_object('deadline', (date_trunc('month', p_operation_date) + interval '1 month 14 days')::date) end,
    'settled', (select jsonb_build_object('tax_type', s.tax_type, 'quarter', s.quarter, 'year', s.year) from erp.tax_settlements s
                where s.company_id = p_company and s.status = 'posted' and p_operation_date <= s.period_end order by s.period_end desc limit 1),
    -- lo que al acabar ese mes estaba apuntado como venta sin facturar: con la factura, el ingreso saldría dos veces
    'unbilled', erp.unbilled_sales(p_company, (date_trunc('month', p_operation_date) + interval '1 month - 1 day')::date))
  where erp.can_read(p_company) and p_operation_date < p_invoice_date;
$function$
;

-- ---------- 2. Las funciones que usan esas piezas ----------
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
  v_ret       numeric;   -- 0134: retención de garantía
  v_outlay    numeric;   -- 0135: suplidos
  v_operation date := nullif(p->>'operation_date', '')::date;   -- 0158: cuándo se entregó o se cobró el anticipo
  v_no_year   int;       -- 0158: el año del número
begin
  -- 0158 · v1.21.3: una emitida se contabiliza en la fecha de la operación, así su impuesto cae en ese periodo
  p := erp.operation_invoice_payload(p);
  if v_operation is not null then v_posting := v_operation; end if;
  -- 0130 · v0.91.0: en divisa, cada línea se pasa a euros al tipo del día (importe en divisa / tipo, al céntimo) y desde
  -- ahí todo sigue igual: el IGIC o el IVA se calcula sobre la base en euros. En euros no cambia nada (tipo 1).
  -- 0137 · v0.98.0: con parte vinculada, las líneas van a valor razonable y la diferencia a reservas (113)
  p := erp.related_invoice_payload(p);
  if p ? 'related_price' then perform erp.related_account(v_company); end if;
  p := erp.fx_invoice_payload(p);
  v_cur := p->>'currency_code'; v_rate := (p->>'fx_rate')::numeric;
  if not erp.can_write(v_company) then
    raise exception 'No permission to register invoices in this company';
  end if;
  if v_date is null then
    raise exception 'The invoice date is required';
  end if;
  if v_operation is null and v_posting < v_date then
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
      if not p ? 'related_price' and exists (select 1 from erp.related_party_operations o where o.invoice_id = v_corr) then   -- 0137
        raise exception 'Invoice % is with a related party: tick the box and write the fair value here too', c.invoice_no;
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

  -- 0134 · v0.95.0: el contrato y la retención de garantía, con su subcuenta creada si es la primera vez
  p := erp.contract_invoice_payload(p);
  if nullif(p->>'retention_pct', '') is not null then
    perform erp.retention_account(v_partner.id, (p->>'retention_long')::boolean);
  end if;

  -- 0159: cada anticipo que se descuenta queda reservado hasta acabar. Dos facturas a la vez no pueden gastar el mismo saldo
  perform pg_advisory_xact_lock(hashtext('advance/' || q.id)) from (
    select distinct x->>'advance_invoice_id' as id from jsonb_array_elements(coalesce(p->'lines', '[]'::jsonb)) x
    where nullif(x->>'advance_invoice_id', '') is not null order by 1) q;

  -- Cálculo (valida líneas, cuentas, tipos y regla del lado)
  select jsonb_agg(to_jsonb(e)) into v_lines from erp.invoice_entry_lines(p) e;
  select e.tax_base, case when v_type = 'purchase' then e.credit - e.debit else e.debit - e.credit end
    into v_wh_base, v_wh_amt
  from jsonb_to_recordset(v_lines) as e(tax_base numeric, debit numeric, credit numeric, line_role text)
  where e.line_role = 'withholding';

  select case when v_type = 'purchase' then e.credit - e.debit else e.debit - e.credit end into v_ret   -- 0134
  from jsonb_to_recordset(v_lines) as e(debit numeric, credit numeric, line_role text) where e.line_role = 'retention';

  select e.credit into v_outlay from jsonb_to_recordset(v_lines) as e(credit numeric, line_role text) where e.line_role = 'outlay';   -- 0135

  -- Numeración correlativa por serie y ejercicio (F/R ventas · C/CR compras), sin huecos
  v_prefix := case v_type || '/' || v_kind
                when 'sale/invoice' then 'F' when 'sale/credit_memo' then 'R'
                when 'purchase/invoice' then 'C' else 'CR' end;
  -- 0158: el número es del año en que se expide, aunque la operación sea del anterior
  v_no_year := case when v_operation is null then v_fy.year
                    else coalesce((select f.year from erp.fiscal_years f where f.company_id = v_company and v_date between f.starting_date and f.ending_date),
                                  extract(year from v_date)::int) end;
  perform pg_advisory_xact_lock(hashtext('invoice/' || v_company || '/' || v_prefix || '/' || v_no_year));
  select coalesce(max(split_part(i.invoice_no, '-', 3)::int), 0) + 1 into v_seq
  from erp.invoices i
  where i.company_id = v_company and i.invoice_type = v_type and i.invoice_no like v_prefix || '-' || v_no_year || '-%';
  v_no := v_prefix || '-' || v_no_year || '-' || erp.seq_no(v_seq, 4);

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
                            currency_code, fx_rate, book_fx_rate, total_amount_fc,
                            contract_id, retention_pct, retention_amount, retention_due_date, outlay_amount, operation_date)   -- 0134, 0135 y 0158
  values (v_company, v_fy.id, v_type, v_kind, v_no, v_ext, v_partner.id, v_date, v_posting,
          coalesce(v_desc, ''), v_corr, v_corr_ref, v_base, v_tax, v_base + v_tax + v_surcharge, v_entry,
          case when v_wh_amt is not null then v_wh_code end, v_wh_base, coalesce(v_wh_amt, 0), v_surcharge,
          erp.invoice_is_advance(p),   -- 0103: factura de anticipo
          v_cur, v_rate, v_rate, v_base_fc,   -- 0130: divisa, tipo inicial, tipo en libros y total en divisa
          nullif(p->>'contract_id', '')::uuid, case when v_ret is not null then (p->>'retention_pct')::numeric end, coalesce(v_ret, 0),   -- 0134
          case when v_ret is not null then (p->>'retention_due_date')::date end, coalesce(v_outlay, 0), v_operation)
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
  if v_ret is not null then perform erp.retention_register(v_inv); end if;   -- 0134
  if v_outlay > 0 then perform erp.outlay_register(v_inv); end if;   -- 0135
  if p ? 'related_price' then perform erp.related_register(v_inv, p); end if;   -- 0137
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
    raise exception 'Invoice % of % is already registered', coalesce(v_ext, v_no), v_partner.name;
end $function$
;

CREATE OR REPLACE FUNCTION erp.invoice_entry_lines(p jsonb)
 RETURNS TABLE(line_no integer, gl_account_id uuid, account_no text, account_name text, debit numeric, credit numeric, tax_code text, tax_base numeric, line_role text, src_line integer, amount numeric, sign integer, description text)
 LANGUAGE plpgsql
 STABLE
 SET jit TO 'off'
AS $function$
declare
  v_company   uuid := (p->>'company_id')::uuid;
  v_type      text := p->>'invoice_type';
  v_kind      text := coalesce(p->>'document_kind', 'invoice');
  v_partner   erp.business_partners;
  v_pacc      erp.gl_accounts;
  v_work      jsonb := '[]'::jsonb;   -- líneas ya validadas (sin tablas temporales)
  v_total     numeric := 0;
  v_n         int := 0;
  v_signed    numeric;
  v_sign      int;
  r           record;
  t           record;
  a           erp.gl_accounts;
  s           erp.tax_setup;
  tc          erp.tax_codes;
  v_comp      erp.companies;
  v_wh_code   text := nullif(btrim(p->>'withholding_code'), '');
  v_wh        erp.withholding_codes;
  v_whs       erp.withholding_setup;
  v_base_total numeric := 0;
  v_wh_amt    numeric := 0;
  v_nd        boolean;              -- compras de un comerciante en recargo de equivalencia: nada es deducible
  v_re        numeric;
  v_side_acc  uuid;
  v_posting   date := coalesce(nullif(p->>'posting_date', ''), p->>'invoice_date')::date;
  v_pr        numeric;              -- prorrata provisional del año (null = deducción total)
  v_ded       numeric;
  v_con_acc   uuid;                 -- 0134: la 4309 del contrato que se certifica
  v_ret_amt   numeric := 0;         -- 0134: retención de garantía
  v_outlay    numeric := 0;         -- 0135: suplidos
  v_job_acc   text := coalesce(current_setting('erp.job_engine', true), '');   -- 0135: la 4309 del trabajo que factura erp.bill_hours
begin
  -- 0134 · v0.95.0: el contrato y la retención de garantía (también los que hereda una rectificativa)
  p := erp.contract_invoice_payload(p);
  if v_type = 'sale' and nullif(p->>'contract_id', '') is not null then
    select k.asset_account_id into v_con_acc from erp.contracts k where k.id = (p->>'contract_id')::uuid;
  end if;
  if v_type is null or v_type not in ('purchase', 'sale') then
    raise exception 'Invalid invoice type: %', v_type;
  end if;
  if v_kind not in ('invoice', 'credit_memo') then
    raise exception 'Invalid document kind: %', v_kind;
  end if;

  -- Tercero: proveedor/acreedor en compras, cliente/deudor en ventas
  select * into v_partner from erp.business_partners bp
  where bp.id = nullif(p->>'partner_id', '')::uuid and bp.company_id = v_company;
  if not found then
    raise exception 'Choose the partner of the invoice';
  end if;
  if v_type = 'purchase' and v_partner.partner_type not in ('vendor', 'creditor') then
    raise exception 'A received invoice needs a vendor (400) or creditor (410), not a %', v_partner.partner_type;
  end if;
  if v_type = 'sale' and v_partner.partner_type not in ('customer', 'debtor') then
    raise exception 'An issued invoice needs a customer (430) or debtor (440), not a %', v_partner.partner_type;
  end if;
  if v_partner.blocked then
    raise exception 'Partner % is blocked', v_partner.name;
  end if;
  select * into v_pacc from erp.gl_accounts g where g.id = v_partner.gl_account_id;
  if v_pacc.id is null then
    raise exception 'Partner % has no posting account', v_partner.name;
  end if;

  select * into v_comp from erp.companies c where c.id = v_company;
  v_nd := v_comp.vat_regime = 'equivalence_surcharge' and v_type = 'purchase';

  -- Retención IRPF (opcional): debe existir y estar configurada en la empresa
  if v_wh_code is not null then
    select * into v_wh from erp.withholding_codes w where w.code = v_wh_code;
    if not found then
      raise exception 'Unknown withholding code %', v_wh_code;
    end if;
    select * into v_whs from erp.withholding_setup ws where ws.company_id = v_company and ws.withholding_code = v_wh_code;
    if not found or v_whs.blocked then
      raise exception 'Withholding % is not set up for this company (Taxes tab)', v_wh_code;
    end if;
  end if;

  if jsonb_array_length(coalesce(p->'lines', '[]'::jsonb)) = 0 then
    raise exception 'The invoice has no lines';
  end if;

  -- 0) Validar y resolver cada línea
  for r in
    select x.ord::int as n, btrim(x.l->>'account_no') as acc_no, x.l->>'amount' as amount_txt,
           x.l->>'tax_code' as code, nullif(btrim(x.l->>'description'), '') as descr,
           nullif(x.l->>'advance_invoice_id', '')::uuid as adv,   -- 0103: la línea que descuenta un anticipo
           coalesce((x.l->>'outlay')::boolean, false) as outlay, coalesce((x.l->>'discount')::boolean, false) as discount,   -- 0135
           coalesce((x.l->>'related_diff')::int, 0) as rel   -- 0137: la diferencia con el valor razonable
    from jsonb_array_elements(p->'lines') with ordinality as x(l, ord)
  loop
    -- 0135 · suplido: ni cuenta, ni impuesto, ni base. Solo cuánto se le pide al cliente de lo que se pagó por él
    if r.outlay then
      if v_type <> 'sale' or v_kind <> 'invoice' or erp.invoice_is_advance(p) then raise exception 'Line %: outlays go only in an ordinary issued invoice', r.n; end if;
      if upper(coalesce(nullif(btrim(p->>'currency_code'), ''), 'EUR')) <> 'EUR' then raise exception 'Line %: an outlay needs an invoice in euros in this lab', r.n; end if;
      if coalesce(nullif(r.amount_txt, '')::numeric, 0) <= 0 then raise exception 'Line %: the amount must be greater than zero', r.n; end if;
      v_outlay := v_outlay + round(r.amount_txt::numeric, 2);
      continue;
    end if;
    select * into a from erp.gl_accounts g where g.company_id = v_company and g.account_no = r.acc_no;
    if not found and r.rel <> 0 then   -- 0137: en la vista previa la 113 puede no existir aún (se crea al registrar)
      a.id := null; a.account_no := r.acc_no; a.name := 'Reservas voluntarias'; a.account_type := 'posting'; a.template_account := '113';
    elsif not found then
      raise exception 'Line %: account % does not exist', r.n, coalesce(r.acc_no, '');
    end if;
    if a.account_type <> 'posting' then
      raise exception 'Line %: account % is a heading account', r.n, a.account_no;
    end if;
    -- Regla contable: compras a grupos 2 (inmovilizado) o 6 (gastos); ventas al grupo 7 (ingresos)
    -- v0.42.0: también la 113 (gastos de constitución o de ampliación de capital, que van contra reservas: NRV 9.ª)
    -- v0.43.0: la cuota de un leasing (desde Financiación): 174 / 524 (principal) y 527 / 528 (intereses devengados)
    -- v0.62.0 · ANTICIPOS (H-007): la factura de anticipo va a la 438 (de clientes) o a la 407 (a proveedores), con su
    --   impuesto (el cobro anticipado devenga el IVA: art. 75.Dos LIVA); la factura final lo descuenta con una línea
    --   a esa misma cuenta, en negativo, que señala la factura de anticipo
    if erp.invoice_is_advance(p) then
      -- 0105 · AF-51: el anticipo de una compra de inmovilizado va a la 239 (material) o la 209 (intangible)
      if not erp.advance_account_ok(v_type, a.account_no) then
        raise exception 'Line %: an advance invoice goes to account % (advances)', r.n, case v_type when 'sale' then '438' else '407/239/209' end;
      end if;
      -- 0105 · SEG-34: una factura de anticipo no descuenta otro anticipo
      if r.adv is not null then
        raise exception 'Line %: an advance invoice cannot deduct another advance', r.n;
      end if;
    elsif r.adv is not null then
      -- 0159: se mira la suma de todas las líneas de ese anticipo, no cada una suelta
      perform erp.check_advance_line(v_company, v_type, v_partner.id, r.adv, a.account_no, r.code,
                                     (select coalesce(sum(round(nullif(x->>'amount', '')::numeric, 2)), 0) from jsonb_array_elements(p->'lines') x
                                      where nullif(x->>'advance_invoice_id', '')::uuid = r.adv), r.n);
      perform erp.check_advance_date(v_type, r.adv, v_posting, r.n);
    end if;
    if v_type = 'purchase' and a.account_no ~ '^(174|524|527|528)' and coalesce(current_setting('erp.loan_engine', true), '') <> 'on' then
      raise exception 'Line %: account % belongs to a finance lease: register the instalment invoice from Financing', r.n, a.account_no;
    end if;
    if v_type = 'purchase' and not erp.invoice_is_advance(p) and r.adv is null
       and left(a.account_no, 1) not in ('2', '6') and a.account_no not like '113%'
       and not (a.account_no ~ '^(174|524|527|528)' and coalesce(current_setting('erp.loan_engine', true), '') = 'on') then
      raise exception 'Line %: account % is not valid in a received invoice (use group 6 or 2, or 113 for incorporation or capital increase costs)', r.n, a.account_no;
    end if;
    -- 0134: la certificación de un contrato no es ingreso (lo pone el avance): reduce lo pendiente de certificar (4309)
    if v_con_acc is not null and r.adv is null and not erp.invoice_is_advance(p) and a.id <> v_con_acc then
      raise exception 'Line %: a certification goes to the account of its contract (%), not to %', r.n,
        (select g.account_no from erp.gl_accounts g where g.id = v_con_acc), a.account_no;
    end if;
    -- v0.35.0: la venta de un inmovilizado se factura a su cuenta (20x / 21x / 22x); la baja la hace el módulo
    if v_type = 'sale' and not erp.invoice_is_advance(p) and r.adv is null
       and left(a.account_no, 1) <> '7' and left(a.account_no, 2) not in ('20', '21', '22')
       and r.rel = 0                         -- 0137
       and a.id is distinct from v_con_acc   -- 0134
       and a.id::text <> v_job_acc           -- 0135: el trabajo en curso, solo desde erp.bill_hours
       -- 0133 · AF-138: el depósito de la apertura (su IGIC se declaró al cobrarlo), solo desde la salida de una estancia
       and not (a.account_no like '438%' and coalesce(current_setting('erp.stay_engine', true), '') = 'on') then
      raise exception 'Line %: account % is not valid in an issued invoice (use group 7, or the asset account to sell a fixed asset)', r.n, a.account_no;
    end if;
    if coalesce(nullif(r.amount_txt, '')::numeric, 0) <= 0 then
      raise exception 'Line %: the amount must be greater than zero', r.n;
    end if;

    select * into tc from erp.tax_codes c where c.code = r.code;
    if not found then
      raise exception 'Line %: choose a tax code', r.n;
    end if;
    select * into s from erp.tax_setup ts where ts.company_id = v_company and ts.tax_code = r.code;
    if not found or s.blocked then
      raise exception 'Line %: tax code % is not set up for this company (Taxes tab)', r.n, r.code;
    end if;

    -- Operaciones sin cuota: cada causa tiene sus condiciones (lo que comprobaría un inspector)
    if tc.rate_category in ('export', 'intra_eu') and v_type <> 'sale' then
      raise exception 'Line %: % (export / intra-EU supply) is only for issued invoices', r.n, r.code;
    end if;
    if tc.rate_category = 'intra_eu' and v_partner.tax_territory <> 'eu' then
      raise exception 'Line %: an intra-EU supply (%) needs a customer from another EU country', r.n, r.code;
    end if;
    if tc.rate_category = 'export' and v_comp.tax_territory = 'mainland' and v_partner.tax_territory = 'eu' then
      raise exception 'Line %: a sale of goods to another EU country is an intra-EU supply, not an export', r.n;
    end if;
    if tc.rate_category in ('export', 'not_subject') and v_partner.tax_territory = v_comp.tax_territory then
      raise exception 'Line %: % is only for partners outside the company tax territory (%)', r.n, r.code, v_comp.tax_territory;
    end if;

    -- Inversión del sujeto pasivo y adquisición intracomunitaria: solo en compras
    if tc.rate_category in ('reverse_charge', 'intra_eu_acquisition') and v_type <> 'purchase' then
      raise exception 'Line %: % (reverse charge) is only for received invoices', r.n, r.code;
    end if;
    -- 0134: la venta con inversión del sujeto pasivo, solo en facturas emitidas y a un empresario (con su NIF)
    if tc.rate_category = 'reverse_charge_sale' and v_type <> 'sale' then
      raise exception 'Line %: % (sale under the reverse charge) is only for issued invoices', r.n, r.code;
    end if;
    if tc.rate_category = 'reverse_charge_sale' and nullif(btrim(v_partner.vat_registration_no), '') is null then
      raise exception 'Line %: a sale under the reverse charge needs a business customer with its tax ID', r.n;
    end if;
    if tc.rate_category = 'intra_eu_acquisition' and v_partner.tax_territory <> 'eu' then
      raise exception 'Line %: an intra-EU acquisition (%) needs a vendor from another EU country', r.n, r.code;
    end if;
    if tc.rate_category in ('reverse_charge', 'intra_eu_acquisition') and v_comp.vat_regime = 'equivalence_surcharge' then
      raise exception 'Line %: reverse charge is not available for a retailer under the equivalence surcharge in this lab', r.n;
    end if;
    -- Recargo de equivalencia: el minorista vende con el IVA incluido en el precio (no lo liquida)
    if tc.rate_category = 'retail_surcharge' and not (v_comp.vat_regime = 'equivalence_surcharge' and v_type = 'sale') then
      raise exception 'Line %: % is only for sales of a retailer under the equivalence surcharge', r.n, r.code;
    end if;
    if v_comp.vat_regime = 'equivalence_surcharge' and v_type = 'sale' and tc.rate_pct > 0 then
      raise exception 'Line %: a retailer under the equivalence surcharge records its sales with VAT included (code VAT_RE_INC)', r.n;
    end if;
    if v_type = 'sale' and v_partner.equivalence_surcharge and tc.equivalence_surcharge_pct is not null
       and s.surcharge_account_id is null then
      raise exception 'Line %: the equivalence surcharge account for % is not set up (Taxes: run the setup again)', r.n, r.code;
    end if;

    -- Regla del lado: reducen las cuentas 606/608/609 · 706/708/709 y todas las líneas de una rectificativa
    v_sign := case when r.rel <> 0 then r.rel * case when v_kind = 'credit_memo' then -1 else 1 end   -- 0137
                   when v_kind = 'credit_memo'
                     or a.template_account in ('606', '608', '609', '706', '708', '709')
                     or (v_type = 'sale' and a.account_no like '438%' and not erp.invoice_is_advance(p))   -- 0133
                     or (r.discount and v_job_acc <> '')   -- 0135: el descuento sobre la tarifa
                     or r.adv is not null then -1 else 1 end;   -- 0103: descontar un anticipo también reduce

    v_work := v_work || jsonb_build_object(
      'n', r.n, 'gl_account_id', a.id, 'account_no', a.account_no, 'account_name', a.name,
      'amount', round(r.amount_txt::numeric, 2), 'tax_code', r.code, 'sign', v_sign, 'rate', tc.rate_pct,
      'description', r.descr,
      'cat', tc.rate_category, 're_pct', tc.equivalence_surcharge_pct, 'ttype', tc.tax_type,
      'in_acc', s.input_account_id, 'out_acc', s.output_account_id, 're_acc', s.surcharge_account_id);
  end loop;

  -- 0135 · suplidos: no más de lo pendiente de ese cliente, y siempre con algo propio que facturar
  if v_outlay > 0 then
    if jsonb_array_length(v_work) = 0 then raise exception 'An invoice needs at least one line of its own besides the outlays'; end if;
    if v_outlay > erp.outlay_pending(v_company, v_partner.id, v_posting) then
      raise exception 'Only % of outlays is pending with %: you cannot invoice %', erp.outlay_pending(v_company, v_partner.id, v_posting), v_partner.name, v_outlay;
    end if;
  end if;

  -- 1) Líneas de base: compras aumentan al DEBE · ventas aumentan al HABER
  for r in select * from jsonb_to_recordset(v_work)
             as w(n int, gl_account_id uuid, account_no text, account_name text, amount numeric,
                  tax_code text, sign int, description text) order by n
  loop
    v_n := v_n + 1;
    v_signed := r.sign * r.amount;
    v_total := v_total + v_signed;
    line_no := v_n; gl_account_id := r.gl_account_id; account_no := r.account_no; account_name := r.account_name;
    debit  := case when (v_type = 'purchase') = (v_signed > 0) then abs(v_signed) else 0 end;
    credit := case when (v_type = 'purchase') = (v_signed > 0) then 0 else abs(v_signed) end;
    tax_code := r.tax_code; tax_base := null; line_role := 'base';
    src_line := r.n; amount := r.amount; sign := r.sign; description := r.description;
    return next;
  end loop;

  v_base_total := v_total;   -- base imponible neta de la factura (con signo)

  -- 2) Cuotas: una por tipo, sobre la base neta de la factura, redondeada a céntimos
  for t in
    select w.tax_code as code, max(w.rate) as rate, max(w.re_pct) as re_pct, max(w.cat) as cat, max(w.ttype) as ttype,
           sum(w.sign * w.amount) as base,
           (array_agg(w.in_acc))[1] as in_acc, (array_agg(w.out_acc))[1] as out_acc, (array_agg(w.re_acc))[1] as re_acc,
           (array_agg(w.gl_account_id order by w.n))[1] as first_acc
    from jsonb_to_recordset(v_work) as w(n int, tax_code text, rate numeric, re_pct numeric, cat text, ttype text, sign int,
                                         amount numeric, in_acc uuid, out_acc uuid, re_acc uuid, gl_account_id uuid)
    group by w.tax_code order by w.tax_code
  loop
    v_signed := round(t.base * t.rate / 100, 2);
    src_line := null; amount := null; sign := null; description := null;
    tax_code := t.code; tax_base := t.base;

    if v_signed = 0 then
      -- tipo 0 % o sin cuota: no hay apunte, pero sí base para el libro registro
      line_no := null; gl_account_id := null; account_no := null; account_name := null;
      debit := 0; credit := 0; line_role := 'tax_exempt';
      return next;
      continue;
    end if;

    -- Prorrata: en las compras solo se deduce el porcentaje provisional del año; el resto es más coste
    v_pr := null;
    if v_type = 'purchase' and not v_nd then
      select pr.provisional_pct into v_pr from erp.pro_rata pr
      where pr.company_id = v_company and pr.tax_type = t.ttype and pr.year = extract(year from v_posting);
    end if;
    v_ded := case when v_pr is null then v_signed else round(v_signed * v_pr / 100, 2) end;

    if t.cat in ('reverse_charge', 'intra_eu_acquisition') then
      -- ISP / adquisición intracomunitaria: la EMPRESA se repercute y se soporta la cuota.
      -- 472 al Debe y 477 al Haber por el mismo importe; el proveedor no la cobra (no suma al total)
      if v_ded <> 0 then
        v_n := v_n + 1;
        line_no := v_n; gl_account_id := t.in_acc;
        select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = t.in_acc;
        debit  := case when v_ded > 0 then v_ded else 0 end;
        credit := case when v_ded > 0 then 0 else -v_ded end;
        line_role := 'tax';
        return next;
      end if;
      if v_signed - v_ded <> 0 then   -- parte no deducible por la prorrata: a la cuenta de la compra
        v_n := v_n + 1;
        line_no := v_n; gl_account_id := t.first_acc;
        select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = t.first_acc;
        debit  := case when v_signed - v_ded > 0 then v_signed - v_ded else 0 end;
        credit := case when v_signed - v_ded > 0 then 0 else v_ded - v_signed end;
        line_role := 'tax_nd';
        return next;
      end if;
      v_n := v_n + 1;
      line_no := v_n; gl_account_id := t.out_acc;
      select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = t.out_acc;
      debit  := case when v_signed > 0 then 0 else -v_signed end;
      credit := case when v_signed > 0 then v_signed else 0 end;
      line_role := 'tax_rc';
      return next;
      continue;
    end if;

    v_total := v_total + v_signed;
    if v_pr is not null then
      -- Prorrata: 472 por la parte deducible y la cuenta de la compra por el resto
      if v_ded <> 0 then
        v_n := v_n + 1;
        line_no := v_n; gl_account_id := t.in_acc;
        select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = t.in_acc;
        debit  := case when v_ded > 0 then v_ded else 0 end;
        credit := case when v_ded > 0 then 0 else -v_ded end;
        line_role := 'tax';
        return next;
      end if;
      if v_signed - v_ded <> 0 then
        v_n := v_n + 1;
        line_no := v_n; gl_account_id := t.first_acc;
        select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = t.first_acc;
        debit  := case when v_signed - v_ded > 0 then v_signed - v_ded else 0 end;
        credit := case when v_signed - v_ded > 0 then 0 else v_ded - v_signed end;
        line_role := 'tax_nd';
        return next;
      end if;
    else
      -- Cuota normal (o no deducible: comerciante en recargo de equivalencia → mayor coste, a la cuenta de la compra)
      v_side_acc := case when v_nd then t.first_acc when v_type = 'purchase' then t.in_acc else t.out_acc end;
      v_n := v_n + 1;
      line_no := v_n; gl_account_id := v_side_acc;
      select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = v_side_acc;
      debit  := case when (v_type = 'purchase') = (v_signed > 0) then abs(v_signed) else 0 end;
      credit := case when (v_type = 'purchase') = (v_signed > 0) then 0 else abs(v_signed) end;
      line_role := case when v_nd then 'tax_nd' else 'tax' end;
      return next;
    end if;

    -- Recargo de equivalencia: lo cobra el mayorista al minorista (477 recargo) y el minorista lo paga sin deducirlo
    if t.re_pct is not null and (v_nd or (v_type = 'sale' and v_partner.equivalence_surcharge)) then
      v_re := round(t.base * t.re_pct / 100, 2);
      if v_re <> 0 then
        v_total := v_total + v_re;
        v_side_acc := case when v_nd then t.first_acc else t.re_acc end;
        v_n := v_n + 1;
        line_no := v_n; gl_account_id := v_side_acc;
        select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = v_side_acc;
        debit  := case when (v_type = 'purchase') = (v_re > 0) then abs(v_re) else 0 end;
        credit := case when (v_type = 'purchase') = (v_re > 0) then 0 else abs(v_re) end;
        line_role := case when v_nd then 'surcharge_nd' else 'surcharge' end;
        return next;
      end if;
    end if;
  end loop;

  -- 3) Retención IRPF sobre la base imponible (sin el impuesto):
  --    compras → 4751 al HABER (la empresa la retiene y la ingresa en Hacienda: modelos 111 / 115)
  --    ventas  → 473 al DEBE (el cliente nos la retiene: es un pago a cuenta de nuestro impuesto)
  if v_wh_code is not null then
    v_wh_amt := round(v_base_total * v_wh.rate_pct / 100, 2);
    if v_wh_amt <> 0 then
      v_n := v_n + 1;
      line_no := v_n;
      gl_account_id := case v_type when 'purchase' then v_whs.payable_account_id else v_whs.receivable_account_id end;
      select g.account_no, g.name into account_no, account_name from erp.gl_accounts g
      where g.id = case v_type when 'purchase' then v_whs.payable_account_id else v_whs.receivable_account_id end;
      debit  := case when (v_type = 'purchase') = (v_wh_amt > 0) then 0 else abs(v_wh_amt) end;
      credit := case when (v_type = 'purchase') = (v_wh_amt > 0) then abs(v_wh_amt) else 0 end;
      tax_code := v_wh_code; tax_base := v_base_total; line_role := 'withholding';
      src_line := null; amount := null; sign := null; description := null;
      return next;
    end if;
  end if;

  -- 0134 · 3 bis) Retención de garantía sobre la base: se queda en su subcuenta (4305 / 4306 · 4005 / 4006) hasta que acaba la garantía
  if nullif(p->>'retention_pct', '') is not null then
    v_ret_amt := round(v_base_total * (p->>'retention_pct')::numeric / 100, 2);
    if v_ret_amt <> 0 then
      v_n := v_n + 1;
      line_no := v_n;
      select ra.account_id into gl_account_id from erp.retention_accounts ra
      where ra.partner_id = v_partner.id and ra.is_long = (p->>'retention_long')::boolean;
      -- en la vista previa puede no existir aún: se crea al registrar la primera factura con retención
      select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = gl_account_id;
      account_no := coalesce(account_no, left(v_pacc.account_no, 3) || case when (p->>'retention_long')::boolean then '6' else '5' end || '…');
      account_name := coalesce(account_name, 'Retención de garantía · ' || v_partner.name);
      debit  := case when (v_type = 'purchase') = (v_ret_amt > 0) then 0 else abs(v_ret_amt) end;
      credit := case when (v_type = 'purchase') = (v_ret_amt > 0) then abs(v_ret_amt) else 0 end;
      tax_code := null; tax_base := null; line_role := 'retention';
      src_line := null; amount := null; sign := null; description := null;
      return next;
    end if;
  end if;
  v_wh_amt := v_wh_amt + v_ret_amt;   -- 0134: al tercero, ni una ni otra

  -- 0135 · 3 ter) Suplidos: se recupera lo pagado por el cliente (440 H). Suma a lo que se le cobra, no al total de la factura
  if v_outlay > 0 then
    v_n := v_n + 1;
    line_no := v_n;
    select o.account_id into gl_account_id from erp.outlays o where o.company_id = v_company limit 1;
    select g.account_no, g.name into account_no, account_name from erp.gl_accounts g where g.id = gl_account_id;
    debit := 0; credit := v_outlay; tax_code := null; tax_base := null; line_role := 'outlay';
    src_line := null; amount := null; sign := null; description := 'Suplidos';
    return next;
    v_wh_amt := v_wh_amt - v_outlay;
  end if;

  -- 4) Tercero: lado contrario, por el total menos la retención (lo que realmente se paga o se cobra)
  if v_total = 0 then
    raise exception 'The invoice total is zero';
  end if;
  if v_kind = 'invoice' and v_total < 0 then
    raise exception 'The invoice total is negative: register it as a credit memo';
  end if;
  v_n := v_n + 1;
  line_no := v_n; gl_account_id := v_pacc.id; account_no := v_pacc.account_no; account_name := v_pacc.name;
  debit  := case when (v_type = 'purchase') = (v_total - v_wh_amt > 0) then 0 else abs(v_total - v_wh_amt) end;
  credit := case when (v_type = 'purchase') = (v_total - v_wh_amt > 0) then abs(v_total - v_wh_amt) else 0 end;
  tax_code := null; tax_base := null; line_role := 'partner';
  src_line := null; amount := null; sign := null; description := null;
  return next;
end $function$
;

CREATE OR REPLACE FUNCTION erp.post_return(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_date date := nullif(btrim(p->>'date'), '')::date;
  v_goods numeric := round(nullif(btrim(p->>'goods_cost'), '')::numeric, 2);
  v_parcels int := nullif(btrim(p->>'parcels'), '')::int;
  f erp.goods_families; pol erp.return_policies; i erp.payment_intermediaries; v_fy erp.fiscal_years; c erp.business_partners;
  v_tt text; v_base numeric := 0; v_tax numeric := 0; v_sold numeric; v_prev numeric; v_open numeric; x record; v_missing text;
  v_entry uuid; v_stock uuid; v_inv uuid; v_id uuid; v_no int; v_stock_no int; v_seq int; v_inv_no text; v_n int := 1;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to register returns in this company'; end if;
  f := erp.goods_family(v_company, p->>'family');
  if f.id is null then raise exception 'Unknown family: %', p->>'family'; end if;
  if v_date is null then raise exception 'Choose the date of the return'; end if;
  pol := erp.return_policy_at(f.id, v_date);
  if pol.id is null then raise exception 'Write the return policy of % first', f.name; end if;
  if nullif(btrim(p->>'intermediary'), '') is not null then
    select * into i from erp.payment_intermediaries where company_id = v_company and code = upper(btrim(p->>'intermediary'));
    if i.id is null then raise exception 'Unknown intermediary: %', p->>'intermediary'; end if;
  end if;
  if jsonb_typeof(p->'lines') is distinct from 'array' or jsonb_array_length(p->'lines') = 0 then raise exception 'Write what is returned'; end if;
  if exists (select 1 from jsonb_array_elements(p->'lines') l where nullif(btrim(l->>'base'), '') is null or (l->>'base')::numeric <= 0) then
    raise exception 'What is returned must be greater than zero';
  end if;
  if v_parcels < 0 then raise exception 'The parcels cannot be negative'; end if;
  select case when tax_territory = 'canary_islands' then 'IGIC' else 'VAT' end into v_tt from erp.companies where id = v_company;
  select string_agg(distinct coalesce(l->>'tax_code', '—'), ', ') into v_missing from jsonb_array_elements(p->'lines') l
  where not exists (select 1 from erp.tax_codes t where t.code = upper(btrim(l->>'tax_code')) and t.tax_type = v_tt
                    and (t.rate_pct = 0 or exists (select 1 from erp.tax_setup s where s.company_id = v_company and s.tax_code = t.code and s.output_account_id is not null)));
  if v_missing is not null then raise exception 'Unknown % rate: %', v_tt, v_missing; end if;
  v_fy := erp.open_year_of(v_company, v_date);
  perform pg_advisory_xact_lock(hashtext('returns/' || v_company));
  select sum(q.base), sum(round(q.base * t.rate_pct / 100, 2)) into v_base, v_tax
  from (select upper(btrim(l->>'tax_code')) as tax_code, sum(round((l->>'base')::numeric, 2)) as base from jsonb_array_elements(p->'lines') l group by 1) q
  join erp.tax_codes t on t.code = q.tax_code;
  -- no puede volver más de lo vendido: lo vendido en el canal más lo que se esperaba al abrir (ventas anteriores)
  select coalesce(sum(l.base), 0) into v_sold from erp.daily_sales_lines l join erp.daily_sales d on d.id = l.daily_sales_id
  where l.family_id = f.id and d.sale_date <= v_date;
  select coalesce(sum(l.credit - l.debit), 0) into v_open from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
  where l.gl_account_id = pol.liability_account_id and j.status = 'posted' and j.entry_type = 'opening'
    and j.posting_date = (select min(fy.starting_date) from erp.fiscal_years fy where fy.company_id = v_company);
  select coalesce(sum(r.base), 0) into v_prev from erp.sales_returns r where r.family_id = f.id;
  if v_base > v_sold + v_open - v_prev then
    raise exception 'You cannot return more than what was sold: % is left to return in %', greatest(v_sold + v_open - v_prev, 0), f.name;
  end if;
  v_goods := coalesce(v_goods, erp.return_goods_cost(v_base, pol.cost_pct, pol.resale_pct));
  if v_goods < 0 or v_goods > v_base then raise exception 'The cost of the goods goes from zero to what is returned'; end if;
  select * into c from erp.business_partners where id = erp.cash_customer(v_company);

  -- 1. La rectificativa, contra el pasivo por reembolso
  perform pg_advisory_xact_lock(hashtext('invoice/' || v_company || '/R/' || v_fy.year));
  select coalesce(max(split_part(iv.invoice_no, '-', 3)::int), 0) + 1 into v_seq from erp.invoices iv
  where iv.company_id = v_company and iv.invoice_type = 'sale' and iv.invoice_no like 'R-' || v_fy.year || '-%';
  v_inv_no := 'R-' || v_fy.year || '-' || erp.seq_no(v_seq, 4);
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
  values (v_company, v_fy.id, v_date, 'Devolución de clientes · ' || f.name, v_inv_no) returning id into v_entry;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
  values (v_entry, v_company, 1, pol.liability_account_id, v_base, 0, c.id, 'Se usa el pasivo por reembolso');
  for x in select q.tax_code, q.base, round(q.base * t.rate_pct / 100, 2) as tax, s.output_account_id
           from (select upper(btrim(l->>'tax_code')) as tax_code, sum(round((l->>'base')::numeric, 2)) as base from jsonb_array_elements(p->'lines') l group by 1) q
           join erp.tax_codes t on t.code = q.tax_code left join erp.tax_setup s on s.company_id = v_company and s.tax_code = q.tax_code order by q.tax_code loop
    if x.tax > 0 then
      v_n := v_n + 1;
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, tax_code, tax_base, description)
      values (v_entry, v_company, v_n, x.output_account_id, x.tax, 0, c.id, x.tax_code, -x.base, 'Impuesto que se devuelve');
    end if;
  end loop;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
  values (v_entry, v_company, v_n + 1, case when i.id is null then erp.retail_account(v_company, erp.bank_account_of(v_company, p->>'bank_account_no'), '572', 'Banco')
            else c.gl_account_id end, 0, v_base + v_tax, case when i.id is not null then c.id end,
          case when i.id is null then 'Reembolso al cliente' else 'Lo devuelve ' || i.name || ' y lo descuenta en su liquidación' end);
  v_no := erp.post_entry(v_entry);
  perform set_config('erp.invoice_engine', 'on', true);
  insert into erp.invoices (company_id, fiscal_year_id, invoice_type, document_kind, invoice_no, partner_id, invoice_date, posting_date,
                            description, corrected_reference, total_base, total_tax, total_amount, entry_id, due_date)
  values (v_company, v_fy.id, 'sale', 'credit_memo', v_inv_no, c.id, v_date, v_date, 'Devolución de clientes · ' || f.name,
          'Pedidos de los resúmenes de ventas', -v_base, -v_tax, -(v_base + v_tax), v_entry, v_date) returning id into v_inv;
  insert into erp.invoice_lines (invoice_id, company_id, line_no, gl_account_id, description, amount, tax_code, sign)
  select v_inv, v_company, row_number() over (order by l.o), pol.liability_account_id, 'Devolución · ' || f.name, round((l.v->>'base')::numeric, 2),
         upper(btrim(l.v->>'tax_code')), -1 from jsonb_array_elements(p->'lines') with ordinality l(v, o);
  insert into erp.invoice_tax_lines (invoice_id, company_id, tax_code, tax_base, tax_amount, deductible, deductible_amount)
  select v_inv, v_company, q.tax_code, -q.base, -round(q.base * t.rate_pct / 100, 2), true, 0
  from (select upper(btrim(l->>'tax_code')) as tax_code, sum(round((l->>'base')::numeric, 2)) as base from jsonb_array_elements(p->'lines') l group by 1) q
  join erp.tax_codes t on t.code = q.tax_code;
  perform set_config('erp.invoice_engine', 'off', true);

  -- 2. La mercancía que se puede volver a vender entra en el almacén contra el derecho a recuperar
  if v_goods > 0 then
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
    values (v_company, v_fy.id, v_date, 'Vuelve al almacén la mercancía vendible · ' || f.name, v_inv_no) returning id into v_stock;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description) values
      (v_stock, v_company, 1, f.stock_account_id, v_goods, 0, 'Mercancía devuelta, al coste'),
      (v_stock, v_company, 2, pol.right_account_id, 0, v_goods, 'Se usa el derecho a recuperar');
    v_stock_no := erp.post_entry(v_stock);
  end if;
  insert into erp.sales_returns (company_id, family_id, return_date, base, tax, total, goods_cost, parcels, intermediary_id, invoice_id, entry_id, stock_entry_id)
  values (v_company, f.id, v_date, v_base, v_tax, v_base + v_tax, v_goods, v_parcels, i.id, v_inv, v_entry, v_stock) returning id into v_id;
  return jsonb_build_object('id', v_id, 'invoice_no', v_inv_no, 'entry_no', v_no, 'stock_entry_no', v_stock_no, 'base', v_base, 'tax', v_tax,
    'total', v_base + v_tax, 'goods_cost', v_goods, 'refunded_by', case when i.id is null then 'bank' else i.code end);
end $function$
;

CREATE OR REPLACE FUNCTION erp.stay_cancel(p_stay uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare s erp.stays; x jsonb; v_fy erp.fiscal_years; v_entry uuid; v_inv uuid; v_inv_no text; v_no int; v_n int := 1; v_seq int; v_dep numeric; v_tax numeric; v_refund numeric; v_desc text; v_dep_acc uuid; v_tax_acc uuid;
begin
  select * into s from erp.stays where id = p_stay;
  if s.id is null or not erp.can_write(s.company_id) then raise exception 'No permission to register stays in this company'; end if;
  perform pg_advisory_xact_lock(hashtext('stays/' || s.company_id));
  select * into s from erp.stays where id = p_stay;
  x := erp.stay_cancel_preview(p_stay, p_date);
  v_dep := (x->>'deposit')::numeric; v_tax := (x->>'tax')::numeric; v_refund := (x->>'refund')::numeric;
  if v_dep > 0 then
    v_fy := erp.open_year_of(s.company_id, p_date);
    v_dep_acc := erp.adjust_account(s.company_id, '438', 'Anticipos de clientes');
    v_desc := 'Anulación de la reserva ' || s.code || case x->>'cancellation' when 'refunded' then ': se devuelve el depósito' else ': se retiene el depósito' end;
    if v_tax > 0 then
      perform pg_advisory_xact_lock(hashtext('invoice/' || s.company_id || '/R/' || v_fy.year));
      select coalesce(max(split_part(iv.invoice_no, '-', 3)::int), 0) + 1 into v_seq from erp.invoices iv
      where iv.company_id = s.company_id and iv.invoice_type = 'sale' and iv.invoice_no like 'R-' || v_fy.year || '-%';
      v_inv_no := 'R-' || v_fy.year || '-' || erp.seq_no(v_seq, 4);
      select ts.output_account_id into v_tax_acc from erp.tax_setup ts where ts.company_id = s.company_id and ts.tax_code = s.tax_code;
      if v_tax_acc is null then raise exception 'Set up the output account of % first', s.tax_code; end if;
    end if;
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
    values (s.company_id, v_fy.id, p_date, v_desc, coalesce(v_inv_no, s.code)) returning id into v_entry;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
    values (v_entry, s.company_id, 1, v_dep_acc, v_dep, 0, s.partner_id, 'Se usa el depósito de la reserva');
    if v_tax > 0 then
      v_n := v_n + 1;
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, tax_code, tax_base, description)
      values (v_entry, s.company_id, v_n, v_tax_acc, v_tax, 0, s.partner_id, s.tax_code, -v_dep, 'Impuesto del anticipo que se rectifica');
    end if;
    if (x->>'retained')::numeric > 0 then
      v_n := v_n + 1;
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
      values (v_entry, s.company_id, v_n, erp.adjust_account(s.company_id, '759', 'Ingresos por servicios diversos (no-show)'), 0, v_dep, s.partner_id, 'Indemnización por anular tarde (sin impuesto)');
    end if;
    if v_refund > 0 then
      v_n := v_n + 1;
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
      values (v_entry, s.company_id, v_n, erp.retail_account(s.company_id, erp.bank_account_of(s.company_id, null), '572', 'Banco'), 0, v_refund,
              case x->>'cancellation' when 'refunded' then 'Se devuelve el depósito con su impuesto' else 'Se devuelve el impuesto del anticipo' end);
    end if;
    v_no := erp.post_entry(v_entry);
    if v_tax > 0 then
      -- la rectificativa del anticipo, en el libro de facturas expedidas (mismo patrón que erp.post_return)
      perform set_config('erp.invoice_engine', 'on', true);
      insert into erp.invoices (company_id, fiscal_year_id, invoice_type, document_kind, invoice_no, partner_id, invoice_date, posting_date, description, corrected_reference,
                                total_base, total_tax, total_amount, entry_id, due_date)
      values (s.company_id, v_fy.id, 'sale', 'credit_memo', v_inv_no, s.partner_id, p_date, p_date, v_desc,
              coalesce((select i.invoice_no from erp.invoices i where i.id = s.deposit_invoice_id), 'Anticipo de la reserva ' || s.code), -v_dep, -v_tax, -(v_dep + v_tax), v_entry, p_date) returning id into v_inv;
      insert into erp.invoice_lines (invoice_id, company_id, line_no, gl_account_id, description, amount, tax_code, sign)
      values (v_inv, s.company_id, 1, v_dep_acc, 'Depósito de la reserva ' || s.code, v_dep, s.tax_code, -1);
      insert into erp.invoice_tax_lines (invoice_id, company_id, tax_code, tax_base, tax_amount, deductible, deductible_amount)
      values (v_inv, s.company_id, s.tax_code, -v_dep, -v_tax, true, 0);
      perform set_config('erp.invoice_engine', 'off', true);
    end if;
  end if;
  update erp.stays set status = 'cancelled', cancelled_on = p_date, cancellation = x->>'cancellation', cancel_entry_id = v_entry, cancel_invoice_id = v_inv where id = s.id;
  return x || jsonb_build_object('entry_no', v_no, 'invoice_no', v_inv_no);
end $function$
;

CREATE OR REPLACE FUNCTION erp.create_accrual(p jsonb)
 RETURNS TABLE(accrual_id uuid, code text, entry_no integer, amount numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_kind    text := p->>'kind';
  v_date    date := (p->>'cutoff_date')::date;
  v_prefix  text;
  v_pl      erp.gl_accounts;
  v_bal     erp.gl_accounts;
  v_total   numeric := round((p->>'total_amount')::numeric, 2);
  v_start   date := (p->>'coverage_start')::date;
  v_months  int := (p->>'coverage_months')::int;
  v_amount  numeric;
  v_inv     erp.invoices;
  v_code    text;
  v_entry   uuid;
  v_no      int;
  v_id      uuid;
  v_desc    text := btrim(coalesce(p->>'description', ''));
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register accruals in this company'; end if;
  v_prefix := case v_kind when 'prepaid_expense' then '480' when 'deferred_income' then '485'
                          when 'accrued_expense' then '4009' when 'accrued_income' then '4309' end;
  if v_prefix is null then raise exception 'Invalid accrual type: %', v_kind; end if;
  if v_desc = '' then raise exception 'The accrual needs a description'; end if;
  if v_date is null then raise exception 'The cut-off date is required'; end if;

  select * into v_pl from erp.gl_accounts
  where company_id = v_company and account_no = p->>'pl_account_no' and account_type = 'posting';
  if not found or left(v_pl.account_no, 1) <> (case when v_kind like '%expense' then '6' else '7' end) then
    raise exception 'Choose the % account (group %)', case when v_kind like '%expense' then 'expense' else 'income' end,
      case when v_kind like '%expense' then '6' else '7' end;
  end if;

  if p->>'balance_account_no' is not null then
    select * into v_bal from erp.gl_accounts
    where company_id = v_company and account_no = p->>'balance_account_no' and account_type = 'posting';
    if not found or v_bal.account_no not like v_prefix || '%' then raise exception 'The balance account must be a % subaccount', v_prefix; end if;
  else
    v_id := erp.adjust_account(v_company, v_prefix, case v_prefix
      when '480' then 'Gastos anticipados' when '485' then 'Ingresos anticipados'
      when '4009' then 'Proveedores, facturas pendientes de recibir o de formalizar'
      else 'Clientes, facturas pendientes de formalizar' end);
    select * into v_bal from erp.gl_accounts where id = v_id;   -- (la función, fuera del where: crea la cuenta)
  end if;

  if p->>'invoice_id' is not null then
    select * into v_inv from erp.invoices i where i.id = (p->>'invoice_id')::uuid and i.company_id = v_company;
    if not found then raise exception 'The invoice must belong to this company'; end if;
  end if;

  -- Importe: dado, o calculado por meses desde el total
  if v_total is not null then
    if v_total <= 0 then raise exception 'The total amount must be greater than zero'; end if;
    if v_start is null or v_months is null or v_months <= 0 then
      raise exception 'To calculate the accrual give the start date and the months the amount covers';
    end if;
    v_amount := case when v_kind in ('prepaid_expense', 'deferred_income')
                     then v_total - erp.accrual_elapsed(v_total, v_start, v_months, v_date)
                     else erp.accrual_elapsed(v_total, v_start, v_months, v_date) end;
    if v_amount <= 0 then
      raise exception 'Nothing to accrue at %: the period % the cut-off date', v_date,
        case when v_kind in ('prepaid_expense', 'deferred_income') then 'ends before' else 'starts after' end;
    end if;
  else
    v_amount := round((p->>'amount')::numeric, 2);
    v_start := null; v_months := null;
    if v_amount is null or v_amount <= 0 then raise exception 'The amount must be greater than zero'; end if;
  end if;

  select 'PER-' || erp.seq_no(count(*) + 1, 4) into v_code from erp.accruals a where a.company_id = v_company;
  v_entry := case
    when v_kind in ('prepaid_expense', 'accrued_income')
      then erp.adjust_post(v_company, v_date, 'Periodificación ' || v_code || ' · ' || v_desc, v_inv.invoice_no, v_bal.id, v_pl.id, v_amount)
    else erp.adjust_post(v_company, v_date, 'Periodificación ' || v_code || ' · ' || v_desc, v_inv.invoice_no, v_pl.id, v_bal.id, v_amount) end;
  insert into erp.accruals (company_id, code, kind, description, pl_account_id, balance_account_id, cutoff_date, amount,
                            total_amount, coverage_start, coverage_months, invoice_id, entry_id)
  values (v_company, v_code, v_kind, v_desc, v_pl.id, v_bal.id, v_date, v_amount,
          v_total, v_start, v_months, v_inv.id, v_entry)
  returning id into v_id;
  v_no := erp.adjust_finish(v_entry);
  accrual_id := v_id; code := v_code; entry_no := v_no; amount := v_amount;
  return next;
end $function$
;

CREATE OR REPLACE FUNCTION erp.create_fixed_asset(p jsonb)
 RETURNS TABLE(asset_id uuid, code text, warnings jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_acc     erp.gl_accounts;
  v_class   erp.depreciation_classes;
  v_life    int := (p->>'useful_life_months')::int;
  v_start   date := (p->>'start_date')::date;
  v_acq     date := coalesce((p->>'acquisition_date')::date, (p->>'start_date')::date);
  v_cost    numeric := round((p->>'cost')::numeric, 2);
  v_res     numeric := round(coalesce((p->>'residual_value')::numeric, 0), 2);
  v_code    text;
  v_id      uuid;
  v_warn    jsonb := '[]';
  v_pct     numeric;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register fixed assets in this company'; end if;
  if coalesce(btrim(p->>'name'), '') = '' then raise exception 'The asset needs a name'; end if;
  select * into v_acc from erp.gl_accounts
  where company_id = v_company and account_no = p->>'asset_account_no' and account_type = 'posting';
  if not found or left(v_acc.account_no, 2) not in ('20', '21', '22') then
    raise exception 'Choose the asset account (20x, 21x or 22x)';
  end if;
  if left(v_acc.account_no, 3) in ('210', '220') then
    raise exception 'Land is not depreciated (NRV 2.ª): account % cannot be a depreciable asset', v_acc.account_no;
  end if;
  if v_cost is null or v_cost <= 0 then raise exception 'The cost must be greater than zero'; end if;
  if v_res < 0 or v_res >= v_cost then raise exception 'The residual value must be between zero and the cost'; end if;
  if v_life is null or v_life <= 0 then raise exception 'The useful life must be at least one month'; end if;
  if v_start is null then raise exception 'The start date (when the asset is ready for use) is required'; end if;
  if v_start < v_acq then raise exception 'The start date cannot be earlier than the acquisition date'; end if;
  if p->>'invoice_id' is not null and not exists (select 1 from erp.invoices i where i.id = (p->>'invoice_id')::uuid
       and i.company_id = v_company and i.invoice_type = 'purchase') then
    raise exception 'The invoice must be a received invoice of this company';
  end if;

  -- Coeficiente fiscal (LIS art. 12.1.a): el contable puede ser distinto; si supera el máximo o queda por debajo del
  -- mínimo (1 / período máximo), la diferencia se ajusta en el Impuesto sobre Sociedades
  if p->>'class_code' is not null then
    select * into v_class from erp.depreciation_classes where depreciation_classes.code = p->>'class_code';
    if not found then raise exception 'Unknown depreciation class: %', p->>'class_code'; end if;
    v_pct := round(1200.0 / v_life, 2);
    if v_pct > v_class.max_pct then
      v_warn := v_warn || jsonb_build_object('code', 'above_tax_max', 'rate', v_pct, 'max', v_class.max_pct);
    end if;
    if v_life > v_class.max_years * 12 then
      v_warn := v_warn || jsonb_build_object('code', 'below_tax_min', 'years', round(v_life / 12.0, 1), 'max_years', v_class.max_years);
    end if;
  end if;

  select 'INM-' || erp.seq_no(count(*) + 1, 4) into v_code from erp.fixed_assets where company_id = v_company;
  insert into erp.fixed_assets (company_id, code, name, class_code, asset_account_id, depreciation_account_id, expense_account_id,
                                acquisition_date, start_date, cost, residual_value, useful_life_months, invoice_id)
  values (v_company, v_code, btrim(p->>'name'), p->>'class_code', v_acc.id,
          erp.asset_account_pair(v_company, v_acc.account_no, 'depreciation'), erp.asset_account_pair(v_company, v_acc.account_no, 'expense'),
          v_acq, v_start, v_cost, v_res, v_life, (p->>'invoice_id')::uuid)
  returning id into v_id;
  asset_id := v_id; code := v_code; warnings := v_warn;
  return next;
end $function$
;

CREATE OR REPLACE FUNCTION erp.create_provision(p jsonb)
 RETURNS TABLE(provision_id uuid, code text, entry_no integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_kind    text := p->>'kind';
  v_term    text := case when p->>'kind' = 'commercial' then 'short' else coalesce(p->>'term', 'long') end;
  v_date    date := (p->>'provision_date')::date;
  v_amount  numeric := round((p->>'amount')::numeric, 2);
  v_desc    text := btrim(coalesce(p->>'description', ''));
  v_exp     erp.gl_accounts;
  v_prov    erp.provisions;
  v_code    text;
  v_entry   uuid;
  v_no      int;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register provisions in this company'; end if;
  if v_kind is null or v_kind not in ('taxes', 'liabilities', 'commercial') then raise exception 'Invalid provision type: %', v_kind; end if;
  if v_term not in ('long', 'short') then raise exception 'Invalid provision term: %', v_term; end if;
  if v_desc = '' then raise exception 'The provision needs a description'; end if;
  if v_date is null then raise exception 'The provision date is required'; end if;
  if v_amount is null or v_amount <= 0 then raise exception 'The amount must be greater than zero'; end if;

  if v_kind = 'commercial' then
    v_entry := erp.adjust_account(v_company, '6959', 'Dotación a la provisión para otras operaciones comerciales');
    select * into v_exp from erp.gl_accounts where id = v_entry;   -- (la función, fuera del where: crea la cuenta)
  else
    select * into v_exp from erp.gl_accounts
    where company_id = v_company and account_no = p->>'expense_account_no' and account_type = 'posting';
    if not found or left(v_exp.account_no, 1) <> '6' or left(v_exp.account_no, 2) in ('68', '69') then
      raise exception 'Choose the expense account by nature (group 6, not 68 or 69)';
    end if;
  end if;

  select 'PRV-' || erp.seq_no(count(*) + 1, 4) into v_code from erp.provisions x where x.company_id = v_company;
  insert into erp.provisions (company_id, code, kind, term, description, provision_account_id, expense_account_id, excess_account_id)
  values (v_company, v_code, v_kind, v_term, v_desc, erp.provision_account(v_company, v_kind, v_term), v_exp.id,
          erp.provision_excess_account(v_company, v_kind))
  returning * into v_prov;
  v_entry := erp.provision_post(v_company, v_date, 'Provisión ' || v_code || ' · ' || v_desc, jsonb_build_array(
    jsonb_build_object('account_id', v_exp.id, 'debit', v_amount, 'text', 'Dotación'),
    jsonb_build_object('account_id', v_prov.provision_account_id, 'credit', v_amount, 'text', 'Dotación')));
  v_no := erp.provision_add_movement(v_prov, 'allocation', v_date, 0, v_amount, v_entry);
  provision_id := v_prov.id; code := v_code; entry_no := v_no;
  return next;
end $function$
;

CREATE OR REPLACE FUNCTION erp.equity_start(p_company uuid, p_date date)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_fy erp.fiscal_years; v_code text;
begin
  if not erp.can_write(p_company) then raise exception 'No permission to post equity operations in this company'; end if;
  if p_date is null then raise exception 'The date is required'; end if;
  select * into v_fy from erp.fiscal_years where company_id = p_company and p_date between starting_date and ending_date;
  if not found then raise exception 'No fiscal year for date %: create it first', p_date; end if;
  if v_fy.status = 'closed' then raise exception 'Fiscal year % is closed', v_fy.year; end if;
  perform pg_advisory_xact_lock(hashtext('equity/' || p_company));
  select 'SOC-' || erp.seq_no(count(*) + 1, 4) into v_code from erp.equity_operations where company_id = p_company;
  return v_code;
end $function$
;

CREATE OR REPLACE FUNCTION erp.grant_create(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid; v_kind text := coalesce(p->>'kind', 'capital'); v_date date := (p->>'date')::date;
  v_amt numeric := round(coalesce((p->>'amount')::numeric, 0), 2); v_ref boolean := coalesce((p->>'refundable')::boolean, false);
  v_due date := (p->>'condition_due')::date; v_coll boolean := coalesce((p->>'collected')::boolean, false);
  v_rate numeric := coalesce((p->>'tax_rate')::numeric, 25); v_desc text := nullif(btrim(p->>'description'), '');
  v_asset uuid := nullif(p->>'asset_id', '')::uuid; a erp.fixed_assets; v_code text; v_id uuid; v_tax numeric := 0; v_entry uuid;
  a_eq uuid; a_inc uuid; a_tr uuid; a_res uuid; a_tax uuid; a_def uuid; a_rec uuid; a_debt uuid; a_first uuid;
begin
  perform erp.grant_check(v_company, v_date);
  if v_kind not in ('capital', 'operating') then raise exception 'Invalid grant type: %', v_kind; end if;
  if v_desc is null then raise exception 'The description is required'; end if;
  if v_amt <= 0 then raise exception 'The grant amount must be positive'; end if;
  if v_rate < 0 or v_rate > 100 then raise exception 'The tax rate must be between 0 and 100'; end if;
  if v_kind = 'capital' then
    select * into a from erp.fixed_assets where id = v_asset and company_id = v_company;
    if not found then raise exception 'Choose the fixed asset the capital grant finances (Fixed assets)'; end if;
    if a.status <> 'active' then raise exception 'Asset % is disposed', a.code; end if;
    if v_amt > a.cost then raise exception 'The grant cannot exceed the cost of the asset (%)', a.cost; end if;
  else
    v_asset := null;
  end if;
  if v_ref and v_due is null then raise exception 'A refundable grant needs the date its condition falls due'; end if;
  -- la 4708 de las de capital y la de las de explotación son subcuentas distintas (4708… y 47089…): el cobro es un
  -- flujo de financiación en unas y de explotación en otras (estado de flujos de efectivo, cf_mapping)
  a_rec := case v_kind when 'capital' then erp.adjust_account(v_company, '4708', 'Hacienda Pública, deudora por subvenciones de capital concedidas')
                else erp.adjust_account(v_company, '47089', 'Hacienda Pública, deudora por subvenciones a la explotación concedidas') end;
  if v_kind = 'capital' then
    a_eq  := erp.adjust_account(v_company, '130', 'Subvenciones oficiales de capital');
    a_inc := erp.adjust_account(v_company, '940', 'Ingresos de subvenciones oficiales de capital');
    a_tr  := erp.adjust_account(v_company, '840', 'Transferencia de subvenciones oficiales de capital');
    a_res := erp.adjust_account(v_company, '746', 'Subvenciones de capital transferidas al resultado del ejercicio');
    a_tax := erp.adjust_account(v_company, '8301', 'Impuesto diferido');
    a_def := erp.adjust_account(v_company, '479', 'Pasivos por diferencias temporarias imponibles');
  else
    a_inc := erp.adjust_account(v_company, '740', 'Subvenciones a la explotación');
  end if;
  if v_ref then
    a_debt := case when v_due <= v_date + interval '1 year'
                   then erp.adjust_account(v_company, '522', 'Deudas a corto plazo transformables en subvenciones')
                   else erp.adjust_account(v_company, '172', 'Deudas a largo plazo transformables en subvenciones') end;
  end if;
  select 'SUB-' || erp.seq_no(count(*) + 1, 4) into v_code from erp.grants where company_id = v_company;
  insert into erp.grants (company_id, code, kind, description, grantor, amount, grant_date, refundable, condition_due, tax_rate, asset_id,
                          equity_account_id, income_account_id, transfer_account_id, result_account_id, tax_account_id, deferred_account_id,
                          receivable_account_id, debt_account_id)
  values (v_company, v_code, v_kind, v_desc, coalesce(btrim(p->>'grantor'), ''), v_amt, v_date, v_ref, v_due, v_rate, v_asset,
          a_eq, a_inc, a_tr, a_res, a_tax, a_def, a_rec, a_debt)
  returning id into v_id;
  a_first := case when v_coll then erp.equity_bank(v_company, p->>'bank_account_no') else a_rec end;
  if not v_ref and v_kind = 'capital' then v_tax := round(v_amt * v_rate / 100, 2); end if;
  v_entry := erp.equity_entry(v_company, v_date, 'Subvención concedida' || case when v_ref then ' (reintegrable)' else '' end || ' · ' || v_desc, v_code,
               jsonb_build_array(erp.equity_line(a_first, v_amt, 0), erp.equity_line(coalesce(a_debt, a_inc), 0, v_amt),
                                 erp.equity_line(a_tax, v_tax, 0), erp.equity_line(a_def, 0, v_tax)));
  insert into erp.grant_events (grant_id, company_id, kind, event_date, amount, tax_amount, collected, entry_id)
  values (v_id, v_company, 'concession', v_date, v_amt, v_tax, v_coll, v_entry);
  return jsonb_build_object('grant_id', v_id, 'code', v_code, 'tax', v_tax, 'entry_no', (select entry_no from erp.journal_entries where id = v_entry));
end $function$
;

CREATE OR REPLACE FUNCTION erp.impair_receivable(p jsonb)
 RETURNS TABLE(impairment_id uuid, code text, entry_no integer, amount numeric, warnings jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_inv   erp.invoices;
  v_date  date := (p->>'impair_date')::date;
  v_pct   numeric := coalesce((p->>'pct')::numeric, 100);
  v_oi    record;
  v_amt   numeric;
  v_warn  jsonb := '[]';
  v_code  text;
  v_entry uuid;
  v_id    uuid;
  v_no    int;
begin
  select * into v_inv from erp.invoices where id = (p->>'invoice_id')::uuid;
  if not found then raise exception 'Invoice not found'; end if;
  if not erp.can_write(v_inv.company_id) then raise exception 'No permission to register impairments in this company'; end if;
  if v_inv.invoice_type <> 'sale' or v_inv.document_kind <> 'invoice' then
    raise exception 'Only issued invoices (customer receivables) can be impaired';
  end if;
  if v_date is null then raise exception 'The impairment date is required'; end if;
  if v_pct <= 0 or v_pct > 100 then raise exception 'The percentage must be between 0 and 100'; end if;
  if exists (select 1 from erp.receivable_impairments i where i.invoice_id = v_inv.id and i.status = 'active') then
    raise exception 'Invoice % is already impaired: reverse that impairment first', v_inv.invoice_no;
  end if;
  select * into v_oi from erp.open_items(v_inv.company_id, v_date) o where o.invoice_id = v_inv.id;
  if v_oi is null or v_oi.pending <= 0 then raise exception 'Invoice % has nothing pending at %', v_inv.invoice_no, v_date; end if;
  v_amt := round(v_oi.pending * v_pct / 100, 2);

  -- LIS art. 13.1.a: deducible cuando han pasado 6 meses desde el vencimiento
  if v_date < (v_oi.due_date + interval '6 months')::date then
    v_warn := v_warn || jsonb_build_object('code', 'not_deductible_6m', 'due_date', v_oi.due_date,
                                           'deductible_from', (v_oi.due_date + interval '6 months')::date);
  end if;

  select 'DET-' || erp.seq_no(count(*) + 1, 4) into v_code from erp.receivable_impairments i where i.company_id = v_inv.company_id;
  v_entry := erp.adjust_post(v_inv.company_id, v_date,
    'Deterioro ' || v_code || ' · factura ' || v_inv.invoice_no || ' · ' || v_oi.partner_name, v_inv.invoice_no,
    erp.adjust_account(v_inv.company_id, '694', 'Pérdidas por deterioro de créditos por operaciones comerciales'),
    erp.adjust_account(v_inv.company_id, '490', 'Deterioro de valor de créditos por operaciones comerciales'), v_amt);
  insert into erp.receivable_impairments (company_id, code, method, invoice_id, partner_id, impair_date, basis, pct, amount, warnings, entry_id)
  values (v_inv.company_id, v_code, 'individual', v_inv.id, v_inv.partner_id, v_date, v_oi.pending, v_pct, v_amt, v_warn, v_entry)
  returning id into v_id;
  v_no := erp.adjust_finish(v_entry);
  impairment_id := v_id; code := v_code; entry_no := v_no; amount := v_amt; warnings := v_warn;
  return next;
end $function$
;

CREATE OR REPLACE FUNCTION erp.impair_receivables_global(p jsonb)
 RETURNS TABLE(impairment_id uuid, code text, entry_no integer, amount numeric, warnings jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_date    date := (p->>'impair_date')::date;
  v_rates   jsonb := coalesce(p->'rates', '{}');
  v_details jsonb;
  v_basis   numeric;
  v_amt     numeric;
  v_warn    jsonb;
  v_code    text;
  v_entry   uuid;
  v_id      uuid;
  v_no      int;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register impairments in this company'; end if;
  if v_date is null then raise exception 'The impairment date is required'; end if;
  if exists (select 1 from jsonb_each_text(v_rates) r where r.value::numeric < 0 or r.value::numeric > 100) then
    raise exception 'The percentages must be between 0 and 100';
  end if;
  if exists (select 1 from erp.receivable_impairments i where i.company_id = v_company and i.method = 'global' and i.status = 'active') then
    raise exception 'There is already a global impairment: reverse it first (it is re-estimated each year)';
  end if;
  select jsonb_agg(to_jsonb(c)), sum(c.basis), sum(c.amount) into v_details, v_basis, v_amt
  from erp.global_impairment_calc(v_company, v_date, v_rates) c;
  if coalesce(v_amt, 0) <= 0 then raise exception 'Nothing to impair at % with these percentages', v_date; end if;

  -- LIS art. 13.1: la estimación global no es deducible; art. 104: salvo empresas de reducida dimensión, hasta el 1 %
  v_warn := jsonb_build_array(jsonb_build_object('code', 'global_not_deductible', 'erd_limit', round(v_basis * 0.01, 2)));

  select 'DET-' || erp.seq_no(count(*) + 1, 4) into v_code from erp.receivable_impairments i where i.company_id = v_company;
  v_entry := erp.adjust_post(v_company, v_date, 'Deterioro global ' || v_code || ' de clientes al ' || to_char(v_date, 'DD/MM/YYYY'), null,
    erp.adjust_account(v_company, '694', 'Pérdidas por deterioro de créditos por operaciones comerciales'),
    erp.adjust_account(v_company, '490', 'Deterioro de valor de créditos por operaciones comerciales'), v_amt);
  insert into erp.receivable_impairments (company_id, code, method, impair_date, basis, amount, details, warnings, entry_id)
  values (v_company, v_code, 'global', v_date, v_basis, v_amt, v_details, v_warn, v_entry)
  returning id into v_id;
  v_no := erp.adjust_finish(v_entry);
  impairment_id := v_id; code := v_code; entry_no := v_no; amount := v_amt; warnings := v_warn;
  return next;
end $function$
;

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
  select 'FIN-' || erp.seq_no(count(*) + 1, 4) into v_code from erp.loans where company_id = v_company;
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

CREATE OR REPLACE FUNCTION erp.prior_adjust_core(p jsonb, p_lines jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_co uuid := (p->>'company_id')::uuid; v_kind text := p->>'kind'; v_year int := (p->>'affected_year')::int;
  v_date date := nullif(p->>'date', '')::date; v_desc text := btrim(coalesce(p->>'description', ''));
  v_res text := coalesce(nullif(p->>'reserve', ''), '113');
  v_rate numeric := coalesce(nullif(p->>'tax_rate', '')::numeric, 25);
  v_tacc text; v_fy erp.fiscal_years; v_old erp.fiscal_years; v_cit jsonb; v_warn jsonb := '[]';
  v_gross numeric; v_tax numeric; v_net numeric; v_code text; v_entry uuid; v_id uuid; v_n int := 0; l record;
  v_res_id uuid; v_tax_id uuid;
begin
  if v_co is null or not erp.can_write(v_co) then raise exception 'No permission to write in this company'; end if;
  perform pg_advisory_xact_lock(hashtext('prior_adjust/' || v_co));
  if v_kind is null or v_kind not in ('error', 'policy') then raise exception 'Choose: an error or a change of accounting policy'; end if;
  if v_desc = '' then raise exception 'Explain what is being corrected'; end if;
  if v_date is null then raise exception 'The date is required'; end if;
  if v_res not in ('113', '121') then raise exception 'The adjustment goes to reserves: account 113 or 121'; end if;
  if v_rate < 0 or v_rate > 100 then raise exception 'The tax rate must be between 0 and 100'; end if;

  select * into v_old from erp.fiscal_years where company_id = v_co and year = v_year;
  if not found then raise exception 'Fiscal year % does not exist', v_year; end if;
  if v_old.status <> 'closed' then raise exception 'Fiscal year % is still open: correct the entry itself, not the reserves', v_year; end if;
  select * into v_fy from erp.fiscal_years where company_id = v_co and v_date between starting_date and ending_date;
  if not found then raise exception 'No fiscal year for date %', v_date; end if;
  if v_fy.status <> 'open' then raise exception 'Fiscal year % is closed', v_fy.year; end if;
  if v_old.year >= v_fy.year then raise exception 'The corrected year must be earlier than the date of the correction'; end if;

  select coalesce(sum((x->>'amount')::numeric), 0) into v_gross from jsonb_array_elements(p_lines) x;
  select e.tax, e.net into v_tax, v_net from erp.prior_tax_effect(v_gross, v_rate) e;

  v_tacc := coalesce(nullif(p->>'tax_account', ''), case when v_gross >= 0 then '4752' else '4709' end);
  if v_tacc not in ('4752', '4709', '4740') or (v_gross > 0 and v_tacc = '4709') or (v_gross < 0 and v_tacc = '4752') then
    raise exception 'The tax effect goes to 4752 (more to pay), 4709 (to recover) or 4740 (deferred), according to its sign';
  end if;
  -- ¿Hubo impuesto ese año? Con pérdidas, declarar más o menos no cambia lo que se paga: se avisa, no se decide
  if v_tax <> 0 and v_tacc in ('4752', '4709') then
    select r.result into v_cit from erp.corporate_tax_returns r where r.fiscal_year_id = v_old.id and r.status = 'posted';
    if v_cit is not null and (v_cit->>'base_before_losses')::numeric <= 0 and (v_cit->>'base_before_losses')::numeric + v_gross <= 0 then
      v_warn := v_warn || jsonb_build_object('code', 'no_tax_that_year', 'year', v_year, 'base', (v_cit->>'base_before_losses')::numeric, 'tax', abs(v_tax));
    end if;
  end if;

  if v_gross <> 0 then
    v_res_id := erp.adjust_account(v_co, v_res, case v_res when '113' then 'Reservas voluntarias' else 'Resultados negativos de ejercicios anteriores' end);
    if v_tax <> 0 then
      v_tax_id := erp.adjust_account(v_co, v_tacc, case v_tacc when '4752' then 'Hacienda Pública, acreedora por impuesto sobre sociedades'
        when '4709' then 'Hacienda Pública, deudora por devolución de impuestos' else 'Activos por diferencias temporarias deducibles' end);
    end if;
  end if;
  select 'AJR-' || erp.seq_no(count(*) + 1, 4) into v_code from erp.prior_period_adjustments a where a.company_id = v_co;

  if exists (select 1 from jsonb_array_elements(p_lines) x where (x->>'amount')::numeric <> 0) then
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
    values (v_co, v_fy.id, v_date, left(case v_kind when 'error' then 'Corrección de un error de ' else 'Cambio de criterio · efecto hasta ' end
            || v_year || ' · ' || v_desc, 250), v_code) returning id into v_entry;
    for l in select (x->>'account_id')::uuid as acc, (x->>'amount')::numeric as amt from jsonb_array_elements(p_lines) x
             union all select v_res_id, -v_net where v_net <> 0
             union all select v_tax_id, -v_tax where v_tax <> 0 loop
      continue when l.amt = 0;
      v_n := v_n + 1;
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit)
      values (v_entry, v_co, v_n, l.acc, greatest(l.amt, 0), greatest(-l.amt, 0));
    end loop;
  end if;
  insert into erp.prior_period_adjustments (company_id, code, kind, affected_year, adjustment_date, description, gross, tax_rate, tax, net,
    reserve_account_id, tax_account_id, account_id, restate_comparatives, release_account_id, release_start, release_months, details, warnings, entry_id)
  values (v_co, v_code, v_kind, v_year, v_date, v_desc, v_gross, v_rate, v_tax, v_net, v_res_id, v_tax_id,
    case when jsonb_array_length(p_lines) = 1 then (p_lines->0->>'account_id')::uuid end, coalesce((p->>'restate')::boolean, true),
    (p->>'release_account_id')::uuid, (p->>'release_start')::date, (p->>'release_months')::int, coalesce(p->'details', '{}'), v_warn, v_entry)
  returning id into v_id;
  if v_entry is not null then perform erp.adjust_finish(v_entry); end if;
  return v_id;
end $function$
;

CREATE OR REPLACE FUNCTION erp.save_employee(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_id uuid := (p->>'id')::uuid; v_code text;
        v_group text := nullif(upper(btrim(p->>'agreement_group')), ''); v_salary numeric := (p->>'monthly_salary')::numeric;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register payroll in this company'; end if;
  if coalesce(btrim(p->>'name'), '') = '' then raise exception 'The employee needs a name'; end if;
  if (p->>'hire_date') is null and v_id is null then raise exception 'The hire date is required'; end if;
  if coalesce((p->>'family_situation')::int, 3) = 1 and coalesce((p->>'descendants')::int, 0) = 0 then
    raise exception 'Family situation 1 needs at least one descendant';
  end if;
  if v_group is not null then
    select g.base_salary into v_salary from erp.agreement_groups g join erp.labor_agreements a on a.id = g.agreement_id
    where g.company_id = v_company and g.code = v_group order by a.year desc limit 1;
    if v_salary is null then raise exception 'The group % is not in the agreement', v_group; end if;
  end if;
  if coalesce(v_salary, 0) <= 0 then raise exception 'The monthly salary must be greater than zero'; end if;
  if v_id is null then
    select 'EMP-' || erp.seq_no(count(*) + 1, 4) into v_code from erp.employees where company_id = v_company;
    insert into erp.employees (company_id, code, name, contract_type, hire_date, end_date, monthly_salary, extra_payments, extra_prorated,
                               irpf_pct, at_ep_pct, agreement_group, seniority_date, irpf_auto, family_situation, descendants,
                               descendants_under3, descendants_full, ascendants, ascendants_over75, ascendants_full, disability,
                               short_contract, special_relation)
    values (v_company, v_code, btrim(p->>'name'), coalesce(p->>'contract_type', 'indefinite'), (p->>'hire_date')::date, (p->>'end_date')::date,
            round(v_salary, 2), coalesce((p->>'extra_payments')::int, 2), coalesce((p->>'extra_prorated')::boolean, false),
            coalesce((p->>'irpf_pct')::numeric, 0), coalesce((p->>'at_ep_pct')::numeric, 1.50), v_group,
            coalesce((p->>'seniority_date')::date, (p->>'hire_date')::date),
            coalesce((p->>'irpf_auto')::boolean, false), coalesce((p->>'family_situation')::int, 3), coalesce((p->>'descendants')::int, 0),
            coalesce((p->>'descendants_under3')::int, 0), coalesce((p->>'descendants_full')::boolean, false),
            coalesce((p->>'ascendants')::int, 0), coalesce((p->>'ascendants_over75')::int, 0), coalesce((p->>'ascendants_full')::boolean, false),
            coalesce((p->>'disability')::int, 0), coalesce((p->>'short_contract')::boolean, false), coalesce((p->>'special_relation')::boolean, false))
    returning id into v_id;
  else
    update erp.employees set name = btrim(p->>'name'), contract_type = coalesce(p->>'contract_type', contract_type),
      end_date = (p->>'end_date')::date, monthly_salary = round(v_salary, 2),
      extra_payments = coalesce((p->>'extra_payments')::int, extra_payments), extra_prorated = coalesce((p->>'extra_prorated')::boolean, extra_prorated),
      irpf_pct = coalesce((p->>'irpf_pct')::numeric, irpf_pct), at_ep_pct = coalesce((p->>'at_ep_pct')::numeric, at_ep_pct),
      agreement_group = v_group, seniority_date = coalesce((p->>'seniority_date')::date, seniority_date),
      irpf_auto = coalesce((p->>'irpf_auto')::boolean, irpf_auto),
      family_situation = coalesce((p->>'family_situation')::int, family_situation),
      descendants = coalesce((p->>'descendants')::int, descendants),
      descendants_under3 = coalesce((p->>'descendants_under3')::int, descendants_under3),
      descendants_full = coalesce((p->>'descendants_full')::boolean, descendants_full),
      ascendants = coalesce((p->>'ascendants')::int, ascendants),
      ascendants_over75 = coalesce((p->>'ascendants_over75')::int, ascendants_over75),
      ascendants_full = coalesce((p->>'ascendants_full')::boolean, ascendants_full),
      disability = coalesce((p->>'disability')::int, disability),
      short_contract = coalesce((p->>'short_contract')::boolean, short_contract),
      special_relation = coalesce((p->>'special_relation')::boolean, special_relation)
    where id = v_id and company_id = v_company;
    if not found then raise exception 'Employee not found'; end if;
  end if;
  return v_id;
end $function$
;

CREATE OR REPLACE FUNCTION erp.save_stay(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_in date := nullif(btrim(p->>'check_in'), '')::date;
  v_out date := nullif(btrim(p->>'check_out'), '')::date;
  v_rooms int := coalesce(nullif(btrim(p->>'rooms'), '')::int, 1);
  v_price numeric := round(nullif(btrim(p->>'price'), '')::numeric, 2);
  v_dep numeric := round(coalesce(nullif(btrim(p->>'deposit'), '')::numeric, 0), 2);
  v_dep_date date := nullif(btrim(p->>'deposit_date'), '')::date;
  v_seg text := coalesce(nullif(btrim(p->>'segment'), ''), 'direct');
  v_code text := nullif(btrim(p->>'code'), '');
  v_booked date := nullif(btrim(p->>'booked_on'), '')::date;   -- v1.7.0: el día en que se hizo la reserva
  v_model text := coalesce(nullif(btrim(p->>'collect_model'), ''), 'hotel');   -- v1.8.0: 'virtual_card' = la agencia cobra y paga el neto
  v_comm numeric := round(nullif(btrim(p->>'commission_pct'), '')::numeric, 2); v_public numeric;
  v_tax text := upper(nullif(btrim(p->>'tax_code'), ''));
  v_bundle erp.bundles; v_partner erp.business_partners; v_fy erp.fiscal_years; v_tt text;
  v_entry uuid; v_id uuid; v_no int; v_dep_inv uuid; v_dep_total numeric := v_dep; v_dep_acc uuid;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to register stays in this company'; end if;
  if v_in is null or v_out is null then raise exception 'Write the check-in and check-out dates'; end if;
  if v_out <= v_in then raise exception 'Check-out must be after check-in (at least one night)'; end if;
  if v_rooms <= 0 then raise exception 'The stay needs at least one room'; end if;
  if v_price is null or v_price <= 0 then raise exception 'Write the price per room and night (without tax)'; end if;
  if v_model not in ('hotel', 'virtual_card') then raise exception 'Invalid collection model: %', v_model; end if;
  if v_model = 'virtual_card' then
    if v_comm is null or v_comm < 0 or v_comm >= 100 then raise exception 'Write the commission of the agency (from 0 to less than 100 %%)'; end if;
    if v_dep > 0 then raise exception 'With a virtual card there is no deposit: the agency pays at check-out'; end if;
    v_public := v_price; v_price := round(v_price * (1 - v_comm / 100), 2);   -- la estancia guarda el neto: es lo que gana el hotel
  end if;
  if v_seg not in ('tour_operator', 'direct', 'online_agency', 'other') then raise exception 'Invalid segment: %', v_seg; end if;
  select * into v_bundle from erp.bundles where company_id = v_company
    and (code = upper(btrim(p->>'bundle')) or id::text = btrim(p->>'bundle'));
  if v_bundle.id is null then raise exception 'Choose the board of the stay (a bundle)'; end if;
  select * into v_partner from erp.business_partners where id = nullif(p->>'partner_id', '')::uuid and company_id = v_company;
  if v_partner.id is null or v_partner.partner_type not in ('customer', 'both') then raise exception 'Choose the customer of the stay'; end if;
  select case when tax_territory = 'canary_islands' then 'IGIC' else 'VAT' end into v_tt from erp.companies where id = v_company;
  v_tax := coalesce(v_tax, case v_tt when 'IGIC' then 'IGIC7' else 'IVA10' end);
  if not exists (select 1 from erp.tax_codes t where t.code = v_tax and t.tax_type = v_tt) then raise exception 'Choose a % rate', v_tt; end if;
  if v_dep < 0 then raise exception 'The deposit cannot be negative'; end if;
  if v_dep >= v_rooms * (v_out - v_in) * v_price then raise exception 'The deposit must be less than the stay'; end if;
  if v_dep_date is not null and v_dep_date > v_in then raise exception 'The deposit is collected before check-in'; end if;
  v_booked := coalesce(v_booked, least(v_dep_date, current_date, v_in));
  if v_booked > v_in then raise exception 'The booking date cannot be after check-in'; end if;
  if v_booked > v_dep_date then raise exception 'The booking date cannot be after the deposit'; end if;
  perform pg_advisory_xact_lock(hashtext('stays/' || v_company));
  if v_code is null then
    select 'E-' || erp.seq_no(count(*) + 1, 4) into v_code from erp.stays where company_id = v_company;
  end if;
  if exists (select 1 from erp.stays where company_id = v_company and code = v_code) then raise exception 'Stay % already exists', v_code; end if;
  if v_dep > 0 and v_dep_date is not null then
    -- 0133 · AF-138: el cobro anticipado devenga el IGIC (como en el ADR 0069): factura de anticipo, 438 + 477, y su cobro
    v_fy := erp.open_year_of(v_company, v_dep_date);
    v_dep_acc := erp.adjust_account(v_company, '438', 'Anticipos de clientes');
    select x.invoice_id, x.entry_no into v_dep_inv, v_no from erp.post_invoice(jsonb_build_object('company_id', v_company, 'invoice_type', 'sale',
      'document_kind', 'invoice', 'is_advance', true, 'partner_id', v_partner.id, 'invoice_date', v_dep_date,
      'description', 'Depósito de la reserva ' || v_code || ' · ' || v_partner.name,
      'lines', jsonb_build_array(jsonb_build_object('account_no',
        (select g.account_no from erp.gl_accounts g where g.id = v_dep_acc),
        'amount', v_dep, 'tax_code', v_tax, 'description', 'Depósito de la reserva (anticipo)')))) x;
    select iv.entry_id, iv.total_amount into v_entry, v_dep_total from erp.invoices iv where iv.id = v_dep_inv;
    perform erp.post_payment(jsonb_build_object('company_id', v_company, 'payment_type', 'collection', 'partner_id', v_partner.id,
      'payment_date', v_dep_date, 'cash_account_no', erp.bank_account_of(v_company, p->>'bank_account_no'),
      'applications', jsonb_build_array(jsonb_build_object('invoice_id', v_dep_inv, 'amount', v_dep_total))));
  end if;
  insert into erp.stays (company_id, code, segment, bundle_id, partner_id, check_in, check_out, rooms, price, tax_code, deposit,
                         deposit_date, deposit_entry_id, deposit_invoice_id, note, booked_on, collect_model, public_price, commission_pct)
  values (v_company, v_code, v_seg, v_bundle.id, v_partner.id, v_in, v_out, v_rooms, v_price, v_tax, v_dep, v_dep_date, v_entry, v_dep_inv,
          nullif(btrim(p->>'note'), ''), v_booked, v_model, v_public, case when v_model = 'virtual_card' then v_comm end)
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'code', v_code, 'nights', v_rooms * (v_out - v_in), 'amount', v_rooms * (v_out - v_in) * v_price,
    'deposit', v_dep, 'deposit_collected', case when v_dep_inv is null then 0 else v_dep_total end, 'entry_no', v_no);
end $function$
;

CREATE OR REPLACE FUNCTION erp.save_allotment_contract(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid; v_id uuid := nullif(p->>'id', '')::uuid; v_code text := nullif(btrim(p->>'code'), '');
  v_partner erp.business_partners; v_from date := nullif(btrim(p->>'start_date'), '')::date; v_to date := nullif(btrim(p->>'end_date'), '')::date;
  v_rooms int := nullif(btrim(p->>'rooms'), '')::int; v_days int := coalesce(nullif(btrim(p->>'release_days'), '')::int, 14); x record; v_bundle uuid; v_other text;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to change the allotments of this company'; end if;
  if v_id is not null and not exists (select 1 from erp.allotment_contracts c where c.id = v_id and c.company_id = v_company) then raise exception 'Unknown allotment contract'; end if;
  select * into v_partner from erp.business_partners b where b.id = nullif(p->>'partner_id', '')::uuid and b.company_id = v_company;
  if v_partner.id is null or v_partner.partner_type <> 'customer' then raise exception 'Choose the customer of the allotment'; end if;
  if v_from is null or v_to is null or v_to < v_from then raise exception 'Write the first and the last night of the allotment'; end if;
  if v_to - v_from > 730 then raise exception 'An allotment lasts two years at most'; end if;
  if v_rooms is null or v_rooms <= 0 then raise exception 'Write how many rooms are kept every night'; end if;
  if v_days not between 0 and 365 then raise exception 'The release days go from 0 to 365'; end if;
  if jsonb_typeof(p->'lines') is distinct from 'array' or jsonb_array_length(p->'lines') = 0 then raise exception 'Write the net price of at least one board'; end if;
  perform pg_advisory_xact_lock(hashtext('allotments/' || v_company));
  -- las noches se cuentan por cliente: dos contratos suyos en las mismas fechas las contarían dos veces
  select c.code into v_other from erp.allotment_contracts c where c.company_id = v_company and c.partner_id = v_partner.id and c.id is distinct from v_id and c.start_date <= v_to and c.end_date >= v_from limit 1;
  if v_other is not null then raise exception 'That customer already has the allotment % on those dates', v_other; end if;
  if v_code is null then select 'C-' || erp.seq_no(count(*) + 1, 3) into v_code from erp.allotment_contracts c where c.company_id = v_company; end if;
  if exists (select 1 from erp.allotment_contracts c where c.company_id = v_company and c.code = v_code and c.id is distinct from v_id) then raise exception 'Allotment % already exists', v_code; end if;
  if v_id is null then
    insert into erp.allotment_contracts (company_id, partner_id, code, start_date, end_date, rooms, release_days, note)
    values (v_company, v_partner.id, v_code, v_from, v_to, v_rooms, v_days, nullif(btrim(p->>'note'), '')) returning id into v_id;
  else
    update erp.allotment_contracts set partner_id = v_partner.id, code = v_code, start_date = v_from, end_date = v_to, rooms = v_rooms, release_days = v_days, note = nullif(btrim(p->>'note'), '') where id = v_id;
    delete from erp.allotment_lines where contract_id = v_id;
  end if;
  for x in select btrim(l->>'bundle') as bundle, round(nullif(btrim(l->>'price'), '')::numeric, 2) as price from jsonb_array_elements(p->'lines') l loop
    select b.id into v_bundle from erp.bundles b where b.company_id = v_company and (b.code = upper(x.bundle) or b.id::text = x.bundle);
    if v_bundle is null then raise exception 'Choose the board of every price of the allotment'; end if;
    if x.price is null or x.price <= 0 then raise exception 'Write a net price over zero for every board'; end if;
    if exists (select 1 from erp.allotment_lines l where l.contract_id = v_id and l.bundle_id = v_bundle) then raise exception 'Each board goes only once in the allotment'; end if;
    insert into erp.allotment_lines (contract_id, company_id, bundle_id, price) values (v_id, v_company, v_bundle, x.price);
  end loop;
  return jsonb_build_object('id', v_id, 'code', v_code, 'nights', v_rooms * (v_to - v_from + 1));
end $function$
;

-- ---------- 3. La ficha 4309 ----------
update erp.pgc_cards set warning = 'No es la 430: aquí todavía no hay factura. Este ERP la apunta sin IGIC, pero si la entrega o el servicio ya han terminado, el impuesto ya ha nacido. Que tenga saldo no basta para anularla: comprueba de qué cliente y de qué operación es, y si el apunte ya está revertido. Cuando factures esa misma venta con su fecha de la operación, anula su apunte, para no contar la venta dos veces.'
where code = '4309';
