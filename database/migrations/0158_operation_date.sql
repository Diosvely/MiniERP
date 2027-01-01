-- =====================================================================
-- 0158 · v1.21.3 · LA FECHA DE LA OPERACIÓN EN LAS FACTURAS EMITIDAS (ADR 0134)
-- ---------------------------------------------------------------------
-- El IVA y el IGIC nacen al entregar el bien o terminar el servicio, o al cobrar un anticipo (Ley 20/1991, art. 18; Ley 37/1992,
-- art. 75), no al facturar. Un servicio del 30 de junio facturado el 3 de julio es del 2.º trimestre, y salía en el 3.º.
--   1. erp.invoices.operation_date: solo en facturas emitidas. Las ya registradas se quedan vacías: nada cambia en ellas.
--   2. Con fecha de la operación, la factura se contabiliza en ella; el número sigue la fecha de la factura (RD 1619/2012, art. 6).
--   3. erp.invoice_date_notices: avisa de la factura tardía (art. 11), de un trimestre ya liquidado y de ventas que ya están en la 4309.
--   4. Las cajas vendidas de un mes se cuentan en la misma fecha que su ingreso.
--   5. Las fichas 477 y 4309 dejan de avisar de un límite que ya no existe.
-- Las recibidas, las rectificativas y las facturas que crean los casos siguen igual. Va después de la 0157. Pruebas: fase 140. Re-ejecutable.
-- =====================================================================

-- ---------- 1. La columna ----------
alter table erp.invoices add column if not exists operation_date date;
comment on column erp.invoices.operation_date is 'Issued invoices: when the goods were delivered, the service was finished or the advance was collected. The invoice is posted on this date (ADR 0134). Empty: registered before v1.21.3 or without it';
alter table erp.invoices drop constraint if exists invoices_check;
alter table erp.invoices add constraint invoices_check check (posting_date >= invoice_date or operation_date is not null);
alter table erp.invoices drop constraint if exists invoices_operation_date_check;
alter table erp.invoices add constraint invoices_operation_date_check
  check (operation_date is null or (invoice_type = 'sale' and document_kind = 'invoice' and posting_date = operation_date));

create or replace view erp.v_invoice_register with (security_invoker = true) as
 SELECT i.company_id,
    fy.year AS fiscal_year,
    i.id AS invoice_id,
    i.invoice_type,
    i.document_kind,
    i.invoice_no,
    i.external_document_no,
    i.invoice_date,
    i.posting_date,
    bp.vat_registration_no,
    bp.name AS partner_name,
    bp.tax_territory,
    t.tax_code,
    c.tax_type,
    c.rate_pct,
    t.tax_base,
    t.tax_amount,
    (t.tax_base + t.tax_amount) AS total,
    je.entry_no,
    c.rate_category,
    c.exemption_key,
    t.surcharge_amount,
    t.deductible,
    t.deductible_amount,
    i.operation_date
   FROM (((((erp.invoices i
     JOIN erp.fiscal_years fy ON ((fy.id = i.fiscal_year_id)))
     JOIN erp.business_partners bp ON ((bp.id = i.partner_id)))
     JOIN erp.invoice_tax_lines t ON ((t.invoice_id = i.id)))
     JOIN erp.tax_codes c ON ((c.code = t.tax_code)))
     JOIN erp.journal_entries je ON ((je.id = i.entry_id)));

create or replace view erp.v_invoices with (security_invoker = true) as
 SELECT i.id,
    i.company_id,
    fy.year AS fiscal_year,
    i.invoice_type,
    i.document_kind,
    i.invoice_no,
    i.external_document_no,
    i.invoice_date,
    i.posting_date,
    i.description,
    i.partner_id,
    bp.name AS partner_name,
    bp.vat_registration_no,
    g.account_no AS partner_account_no,
    i.total_base,
    i.total_tax,
    i.total_amount,
    je.entry_no,
    ci.invoice_no AS corrected_invoice_no,
    COALESCE(ci.external_document_no, i.corrected_reference) AS corrected_reference,
    i.withholding_code,
    i.withholding_base,
    i.withholding_amount,
    (((i.total_amount - i.withholding_amount) - i.retention_amount) + i.outlay_amount) AS amount_due,
    i.total_surcharge,
    COALESCE(i.due_date, i.invoice_date) AS due_date,
    i.contract_id,
    k.code AS contract_code,
    i.retention_pct,
    i.retention_amount,
    i.retention_due_date,
    (EXISTS ( SELECT 1
           FROM (erp.invoice_tax_lines t
             JOIN erp.tax_codes c ON ((c.code = t.tax_code)))
          WHERE ((t.invoice_id = i.id) AND (c.rate_category = 'reverse_charge_sale'::text)))) AS reverse_charge_sale,
    i.outlay_amount,
    i.operation_date
   FROM ((((((erp.invoices i
     JOIN erp.fiscal_years fy ON ((fy.id = i.fiscal_year_id)))
     JOIN erp.business_partners bp ON ((bp.id = i.partner_id)))
     LEFT JOIN erp.gl_accounts g ON ((g.id = bp.gl_account_id)))
     JOIN erp.journal_entries je ON ((je.id = i.entry_id)))
     LEFT JOIN erp.invoices ci ON ((ci.id = i.corrected_invoice_id)))
     LEFT JOIN erp.contracts k ON ((k.id = i.contract_id)));

-- ---------- 2. Contabilizar en la fecha de la operación ----------
create or replace function erp.operation_invoice_payload(p jsonb)
returns jsonb language plpgsql immutable set search_path = erp, public as $$
begin
  if nullif(p->>'operation_date', '') is null then return p; end if;
  if p->>'invoice_type' is distinct from 'sale' or coalesce(p->>'document_kind', 'invoice') <> 'invoice' then
    raise exception 'Only an issued invoice has an operation date';
  end if;
  return p || jsonb_build_object('posting_date', p->>'operation_date');
end $$;
comment on function erp.operation_invoice_payload(jsonb) is 'Invoice data with the posting date set to the operation date, when there is one (ADR 0134)';
revoke all on function erp.operation_invoice_payload(jsonb) from public, anon;
grant execute on function erp.operation_invoice_payload(jsonb) to authenticated;

CREATE OR REPLACE FUNCTION erp.preview_invoice(p jsonb)
 RETURNS TABLE(line_no integer, account_no text, account_name text, debit numeric, credit numeric, tax_code text, tax_base numeric, line_role text)
 LANGUAGE sql
AS $function$
  select e.line_no, e.account_no, e.account_name, e.debit, e.credit,
         case when e.line_role = 'base' then null else e.tax_code end, e.tax_base, e.line_role
  from erp.invoice_entry_lines(erp.fx_invoice_payload(erp.related_invoice_payload(erp.operation_invoice_payload(p)))) e
  order by e.line_no nulls last;
$function$
;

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
  v_no := v_prefix || '-' || v_no_year || '-' || lpad(v_seq::text, 4, '0');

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
    raise exception 'Invoice % of % is already registered', v_ext, v_partner.name;
end $function$
;

-- ---------- 3. Avisos antes de registrar ----------
-- No bloquean: lo que no se puede hacer lo impide el motor al registrar. Con la misma fecha que la factura no hay nada que avisar.
create or replace function erp.invoice_date_notices(p_company uuid, p_invoice_date date, p_operation_date date)
returns jsonb language sql stable set search_path = erp, public as $$
  select jsonb_build_object(
    -- RD 1619/2012, art. 11: a un empresario o profesional, antes del día 16 del mes siguiente
    'late', case when p_invoice_date > (date_trunc('month', p_operation_date) + interval '1 month 14 days')::date
                 then jsonb_build_object('deadline', (date_trunc('month', p_operation_date) + interval '1 month 14 days')::date) end,
    'settled', (select jsonb_build_object('tax_type', s.tax_type, 'quarter', s.quarter, 'year', s.year) from erp.tax_settlements s
                where s.company_id = p_company and s.status = 'posted' and p_operation_date <= s.period_end order by s.period_end desc limit 1),
    -- lo que al acabar ese mes estaba apuntado como venta sin facturar: con la factura, el ingreso saldría dos veces
    'unbilled', (select jsonb_agg(jsonb_build_object('account_no', x.account_no, 'name', x.name, 'balance', x.balance) order by x.account_no)
                 from (select g.account_no, g.name, sum(l.debit - l.credit) as balance
                       from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id and e.status = 'posted'
                       join erp.gl_accounts g on g.id = l.gl_account_id
                       where l.company_id = p_company and g.account_no like '4309%'
                         and e.posting_date <= (date_trunc('month', p_operation_date) + interval '1 month - 1 day')::date
                       group by g.account_no, g.name having sum(l.debit - l.credit) > 0) x))
  where erp.can_read(p_company) and p_operation_date < p_invoice_date;
$$;
comment on function erp.invoice_date_notices(uuid, date, date) is 'Warnings of an issued invoice dated after its operation: late invoice, settled quarter and sales already accrued in 4309 (ADR 0134)';
revoke all on function erp.invoice_date_notices(uuid, date, date) from public, anon;
grant execute on function erp.invoice_date_notices(uuid, date, date) to authenticated;

-- ---------- 4. Las cajas, en el mes de su ingreso ----------
CREATE OR REPLACE FUNCTION erp.forecast_month(p_company uuid, p_cutoff date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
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
      and coalesce(i.operation_date, i.invoice_date) between v_start and p_cutoff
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
end $function$
;

CREATE OR REPLACE FUNCTION erp.forecast_zoom(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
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
    where il.company_id = v_company and i.invoice_type = 'sale' and coalesce(i.operation_date, i.invoice_date) between v_start and v_cut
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
end $function$
;

CREATE OR REPLACE FUNCTION erp.management_close(p_company uuid, p_month date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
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
      and coalesce(i.operation_date, i.invoice_date) between v_start and v_end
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
end $function$
;

CREATE OR REPLACE FUNCTION erp.forecast_accuracy_calc(p_run uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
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
    select il.product_id, coalesce(i.operation_date, i.invoice_date) <= v_cut as before,
           sum(il.sign * coalesce(il.quantity, 0) * case when i.document_kind = 'credit_memo' then -1 else 1 end) as boxes,
           sum(il.sign * il.amount * case when i.document_kind = 'credit_memo' then -1 else 1 end) as amount
    from erp.invoice_lines il join erp.invoices i on i.id = il.invoice_id
    where il.company_id = r.company_id and il.product_id is not null and i.invoice_type = 'sale'
      and coalesce(i.operation_date, i.invoice_date) between v_start and v_end
    group by il.product_id, coalesce(i.operation_date, i.invoice_date) <= v_cut),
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
end $function$
;

-- ---------- 5. Fichas del plan contable ----------
update erp.pgc_cards set warning = 'El periodo lo decide la fecha de la operación, no la de la factura. En las facturas emitidas, el ERP contabiliza en la «Fecha de la operación»: si es anterior a la factura, hay que escribirla.'
where code = '477';
update erp.pgc_cards set credits = '["Al emitir la factura (contra la 430), o al anular el apunte si la factura se contabiliza en la fecha de la operación."]'::jsonb,
  warning = 'No es la 430: aquí todavía no hay factura. Este ERP la apunta sin IGIC. Si la entrega o el servicio ya han terminado, el impuesto ya ha nacido: cuando emitas la factura, escribe su fecha de la operación y anula este apunte, para no contar la venta dos veces.'
where code = '4309';
