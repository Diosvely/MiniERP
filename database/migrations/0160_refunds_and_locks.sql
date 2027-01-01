-- =====================================================================
-- 0160 · v1.21.5 · ANTICIPOS GASTADOS, PAGOS A LA VEZ Y DINERO DEVUELTO: lo que confirmó la auditoría externa 03B (ADR 0136)
-- ---------------------------------------------------------------------
--   1. Una rectificativa de un anticipo solo toca lo que queda sin descontar. La rectificativa de la factura final puede devolver su anticipo.
--   2. Lo aplicado a una factura se vuelve a mirar al escribirlo, con la factura reservada: dos pagos a la vez no pasan de lo que se debe.
--   3. El dinero que devuelve un proveedor, o que se devuelve a un cliente, se registra contra la factura rectificada (importe negativo).
--   4. Avisos: compra apuntada sin factura (4009) al registrar la factura, y rectificativa mayor que su factura.
-- No cambia nada de lo ya registrado. Va después de la 0159. Pruebas: fase 142. Re-ejecutable.
-- =====================================================================

-- ---------- 1. Pagos y devoluciones: el signo ----------
alter table erp.payments drop constraint if exists payments_amount_check;
alter table erp.payments add constraint payments_amount_check check (amount <> 0);
alter table erp.payment_applications drop constraint if exists payment_applications_amount_check;
alter table erp.payment_applications add constraint payment_applications_amount_check check (amount <> 0);
comment on column erp.payments.amount is 'Positive: payment or collection. Negative: money returned by the vendor or to the customer (ADR 0136)';

create or replace view erp.v_payments with (security_invoker = true) as
select p.id, p.company_id, p.payment_type, p.partner_id, bp.name as partner_name, gp.account_no as partner_account_no,
       p.payment_date, g.account_no as cash_account_no, g.name as cash_account_name, p.amount, p.description,
       e.entry_no, fy.year as fiscal_year, p.linked, ce.entry_no as cancel_entry_no, ce.posting_date as cancel_date,
       (select string_agg(coalesce(i.external_document_no, i.invoice_no), ', ' order by i.invoice_date)
        from erp.payment_applications a join erp.invoices i on i.id = a.invoice_id where a.payment_id = p.id) as invoices,
       p.cancelled_on, p.cancel_reason,   -- 0103 · H-011
       p.amount < 0 as refund   -- 0160
from erp.payments p
join erp.business_partners bp on bp.id = p.partner_id
left join erp.gl_accounts gp on gp.id = bp.gl_account_id
left join erp.gl_accounts g on g.id = p.cash_account_id
join erp.journal_entries e on e.id = p.entry_id
join erp.fiscal_years fy on fy.id = e.fiscal_year_id
left join erp.journal_entries ce on ce.id = p.cancel_entry_id;
revoke all on erp.v_payments from anon, public;
grant select on erp.v_payments to authenticated;

-- ---------- 2. Lo aplicado, otra vez, al escribirlo ----------
-- Todos los caminos (pago, divisa, vínculo, efecto, factoring, tarjeta, incobrable) pasan por esta tabla. La reserva hace esperar a la
-- segunda sesión, y la consulta de después ya ve lo que confirmó la primera.
create or replace function erp.tg_application_within_pending()
returns trigger language plpgsql set search_path = erp, public set jit = off as $$
declare r record; v_pend numeric;
begin
  perform pg_advisory_xact_lock(hashtext('open/' || q.invoice_id)) from (select distinct n.invoice_id from nuevas n order by 1) q;
  for r in select n.invoice_id, n.amount, i.invoice_no from nuevas n join erp.invoices i on i.id = n.invoice_id order by 1 loop
    v_pend := erp.invoice_pending(r.invoice_id);   -- con esta aplicación ya dentro
    if r.amount > 0 and v_pend < -0.005 then
      raise exception 'Invoice % only has % pending (you applied %)', r.invoice_no, v_pend + r.amount, r.amount;
    end if;
    if r.amount < 0 and v_pend > 0.005 then
      raise exception 'Invoice % only has % to return (you wrote %)', r.invoice_no, -(v_pend + r.amount), -r.amount;
    end if;
  end loop;
  return null;
end $$;
comment on function erp.tg_application_within_pending() is 'Locks each invoice and checks again what is applied to it: two sessions cannot go over what is owed (ADR 0136)';
revoke all on function erp.tg_application_within_pending() from public, anon, authenticated;
drop trigger if exists application_within_pending on erp.payment_applications;
create trigger application_within_pending after insert on erp.payment_applications
  referencing new table as nuevas for each statement execute function erp.tg_application_within_pending();

-- ---------- 3. El dinero devuelto ----------
-- Proveedor que devuelve: banco al Debe y proveedor al Haber. Devolución al cliente: cliente al Debe y banco al Haber.
-- Con entry_id no crea asiento: une a la factura uno que ya se contabilizó a mano.
create or replace function erp.post_refund(p jsonb)
returns table (payment_id uuid, entry_no int) language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_date    date := (p->>'payment_date')::date;
  v_link    uuid := nullif(p->>'entry_id', '')::uuid;
  v_partner erp.business_partners;
  v_vendor  boolean;
  v_cash    erp.gl_accounts;
  v_inv     erp.invoices;
  v_e       erp.journal_entries;
  a         record;
  v_pend    numeric;
  v_sum     numeric := 0;
  v_side    numeric;
  v_used    numeric;
  v_fy      uuid;
  v_docs    text;
  v_desc    text;
  v_entry   uuid;
  v_no      int;
  v_pay     uuid;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register payments in this company'; end if;
  select * into v_partner from erp.business_partners where id = (p->>'partner_id')::uuid and company_id = v_company;
  if not found or v_partner.gl_account_id is null then raise exception 'Choose the partner of the payment'; end if;
  v_vendor := v_partner.partner_type in ('vendor', 'creditor');

  if jsonb_typeof(p->'applications') is distinct from 'array' or jsonb_array_length(p->'applications') = 0 then
    raise exception 'Choose at least one invoice to apply the payment to';
  end if;
  if (select count(*) from jsonb_array_elements(p->'applications') x) <> (select count(distinct x->>'invoice_id') from jsonb_array_elements(p->'applications') x) then
    raise exception 'The same invoice appears twice in the payment';
  end if;
  for a in select (x->>'invoice_id')::uuid as invoice_id, round((x->>'amount')::numeric, 2) as amount from jsonb_array_elements(p->'applications') x loop
    select * into v_inv from erp.invoices where id = a.invoice_id and company_id = v_company;
    if not found then raise exception 'Invoice not found in this company'; end if;
    if v_inv.partner_id <> v_partner.id then raise exception 'Invoice % belongs to another partner', v_inv.invoice_no; end if;
    if v_inv.document_kind <> 'invoice' then raise exception 'Payments are applied to invoices, not to credit memos (%)', v_inv.invoice_no; end if;
    if v_inv.currency_code <> 'EUR' then raise exception 'Invoice % is in %: a payment in EUR cannot be applied to it', v_inv.invoice_no, v_inv.currency_code; end if;
    if a.amount is null or a.amount <= 0 then raise exception 'The amount applied to invoice % must be greater than zero', v_inv.invoice_no; end if;
    v_pend := -erp.invoice_pending(v_inv.id);
    if a.amount > v_pend then raise exception 'Invoice % only has % to return (you wrote %)', v_inv.invoice_no, greatest(v_pend, 0), a.amount; end if;
    v_sum := v_sum + a.amount;
  end loop;

  if v_link is not null then
    select * into v_e from erp.journal_entries e where e.id = v_link and e.company_id = v_company for update;
    if not found or v_e.status <> 'posted' then raise exception 'Choose a posted entry of this company'; end if;
    if v_e.reversed_by is not null or v_e.reversal_of is not null then raise exception 'A reversed entry (or a reversal) cannot be linked as a payment'; end if;
    if exists (select 1 from erp.invoices i where i.entry_id = v_e.id) or exists (select 1 from erp.tax_settlements s where s.entry_id = v_e.id)
       or exists (select 1 from erp.payments y where y.entry_id = v_e.id and not y.linked) then
      raise exception 'Entry % was generated by a document: it cannot be linked as a payment', v_e.entry_no;
    end if;
    select coalesce(sum(case when v_vendor then l.credit else l.debit end), 0) into v_side
    from erp.journal_lines l where l.entry_id = v_e.id and l.gl_account_id = v_partner.gl_account_id;
    select coalesce(sum(-pa.amount), 0) into v_used from erp.payments y join erp.payment_applications pa on pa.payment_id = y.id
    where y.entry_id = v_e.id and y.cancelled_on is null and y.cancel_entry_id is null and pa.amount < 0;
    if v_sum > v_side - v_used then
      raise exception 'Entry % only moves % on the account of % (% already linked)', v_e.entry_no, v_side, v_partner.name, v_used;
    end if;
    select g.* into v_cash from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id where l.entry_id = v_e.id and g.account_no like '57%' order by l.line_no limit 1;
    v_entry := v_e.id; v_no := v_e.entry_no; v_date := v_e.posting_date; v_desc := v_e.description;
  else
    if v_date is null then raise exception 'The payment date is required'; end if;
    select * into v_cash from erp.gl_accounts g where g.company_id = v_company and g.account_no = p->>'cash_account_no' and g.account_type = 'posting';
    if not found or left(v_cash.account_no, 2) <> '57' then raise exception 'Choose a cash or bank account (57)'; end if;
    if v_cash.blocked then raise exception 'Account % is blocked', v_cash.account_no; end if;
    if exists (select 1 from erp.cash_accounts ca where ca.gl_account_id = v_cash.id and not ca.active) then raise exception 'Cash account % is closed', v_cash.account_no; end if;
    select id into v_fy from erp.fiscal_years where company_id = v_company and v_date between starting_date and ending_date;
    if v_fy is null then raise exception 'No fiscal year for date %', v_date; end if;
    select string_agg(coalesce(i.external_document_no, i.invoice_no), ', ' order by i.invoice_date, i.invoice_no) into v_docs
    from erp.invoices i where i.id = any (array(select (x->>'invoice_id')::uuid from jsonb_array_elements(p->'applications') x));
    v_desc := coalesce(nullif(btrim(p->>'description'), ''), case when v_vendor then 'Dinero devuelto por ' else 'Dinero devuelto a ' end || v_partner.name || ' · factura ' || v_docs);
    insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
    values (v_company, v_fy, v_date, left(v_desc, 250), left(v_docs, 60)) returning id into v_entry;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id) values
      (v_entry, v_company, 1, case when v_vendor then v_cash.id else v_partner.gl_account_id end, v_sum, 0, case when not v_vendor then v_partner.id end),
      (v_entry, v_company, 2, case when v_vendor then v_partner.gl_account_id else v_cash.id end, 0, v_sum, case when v_vendor then v_partner.id end);
    v_no := erp.post_entry(v_entry);
  end if;

  insert into erp.payments (company_id, payment_type, partner_id, payment_date, cash_account_id, amount, description, entry_id, linked)
  values (v_company, case when v_vendor then 'payment' else 'collection' end, v_partner.id, v_date, v_cash.id, -v_sum, v_desc, v_entry, v_link is not null)
  returning id into v_pay;
  insert into erp.payment_applications (payment_id, invoice_id, company_id, amount)
  select v_pay, (x->>'invoice_id')::uuid, v_company, -round((x->>'amount')::numeric, 2) from jsonb_array_elements(p->'applications') x;
  payment_id := v_pay; entry_no := v_no;
  return next;
end $$;
comment on function erp.post_refund(jsonb) is 'Money returned by a vendor or to a customer, applied to the corrected invoice; with entry_id it links a manual entry (ADR 0136)';
revoke all on function erp.post_refund(jsonb) from public, anon;
grant execute on function erp.post_refund(jsonb) to authenticated;

-- ---------- 4. Anticipos: cuánto se puede rectificar y devolver ----------
-- RD 1619/2012, art. 15: la rectificativa identifica la factura que corrige. Lo ya descontado vive en la factura final, y allí se corrige.
create or replace function erp.check_advance_credit(p_invoice uuid, p_amount numeric)
returns void language plpgsql stable set search_path = erp, public as $$
declare v erp.invoices; v_pend numeric := erp.advance_pending(p_invoice); v_stay text;
begin
  select * into v from erp.invoices where id = p_invoice;
  select st.code into v_stay from erp.stays st where st.deposit_invoice_id = p_invoice and st.status not in ('invoiced', 'no_show', 'cancelled') limit 1;
  if v_stay is not null then raise exception 'Advance % is the deposit of booking %: cancel the booking instead', v.invoice_no, v_stay; end if;
  if round(p_amount, 2) > v_pend + 0.005 then
    raise exception 'Only % of advance % is left to correct (you wrote %)', greatest(v_pend, 0), coalesce(v.external_document_no, v.invoice_no), round(p_amount, 2);
  end if;
end $$;
comment on function erp.check_advance_credit(uuid, numeric) is 'A credit memo of an advance only corrects what has not been deducted yet (ADR 0136)';
revoke all on function erp.check_advance_credit(uuid, numeric) from public, anon;
grant execute on function erp.check_advance_credit(uuid, numeric) to authenticated;

-- La rectificativa de la factura final devuelve, como mucho, lo que esa factura descontó de ese anticipo
create or replace function erp.check_advance_return(p_corrected uuid, p_advance uuid, p_account text, p_tax text, p_amount numeric, p_line int)
returns void language plpgsql stable set search_path = erp, public as $$
declare v_used numeric; v_acc text; v_tax text;
begin
  if p_corrected is null then raise exception 'Line %: to give back an advance, choose the invoice that deducted it', p_line; end if;
  select -sum(il.sign * il.amount), min(g.account_no), min(il.tax_code) into v_used, v_acc, v_tax
  from erp.invoice_lines il join erp.invoices i on i.id = il.invoice_id join erp.gl_accounts g on g.id = il.gl_account_id
  where il.advance_invoice_id = p_advance and (i.id = p_corrected or i.corrected_invoice_id = p_corrected);
  if v_used is null then raise exception 'Line %: to give back an advance, choose the invoice that deducted it', p_line; end if;
  if p_account is distinct from v_acc or p_tax is distinct from v_tax then
    raise exception 'Line %: the advance is given back on account % and with %', p_line, v_acc, v_tax;
  end if;
  if round(p_amount, 2) > v_used + 0.005 then
    raise exception 'Line %: that invoice only deducted % of the advance (you wrote %)', p_line, v_used, round(p_amount, 2);
  end if;
end $$;
comment on function erp.check_advance_return(uuid, uuid, text, text, numeric, int) is 'A credit memo of the final invoice gives back at most what that invoice deducted (ADR 0136)';
revoke all on function erp.check_advance_return(uuid, uuid, text, text, numeric, int) from public, anon;
grant execute on function erp.check_advance_return(uuid, uuid, text, text, numeric, int) to authenticated;

-- ---------- 5. Lo que necesitan los avisos ----------
-- Compras sin factura en la 4009 a una fecha: el espejo de erp.unbilled_sales
create or replace function erp.unreceived_purchases(p_company uuid, p_date date)
returns jsonb language sql stable set search_path = erp, public as $$
  select jsonb_agg(jsonb_build_object('account_no', x.account_no, 'name', x.name, 'balance', x.balance, 'accruals', coalesce(a.list, '[]'::jsonb),
                                      'other', x.balance - coalesce(a.total, 0)) order by x.account_no)
  from (select g.id, g.account_no, g.name, sum(l.credit - l.debit) as balance
        from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id and e.status = 'posted'
        join erp.gl_accounts g on g.id = l.gl_account_id
        where erp.can_read(p_company) and l.company_id = p_company and g.company_id = p_company and g.account_no like '4009%' and e.posting_date <= p_date
        group by g.id, g.account_no, g.name having sum(l.credit - l.debit) > 0) x
  left join lateral (
    select sum(c.amount) as total, jsonb_agg(jsonb_build_object('code', c.code, 'description', c.description, 'amount', c.amount,
             'cutoff_date', c.cutoff_date, 'reversed_on', c.reversal_date) order by c.code) as list
    from erp.accruals c
    where c.company_id = p_company and c.kind = 'accrued_expense' and c.balance_account_id = x.id and c.cutoff_date <= p_date
      and (c.status = 'active' or (c.status = 'reversed' and c.reversal_date > p_date))) a on true;
$$;
comment on function erp.unreceived_purchases(uuid, date) is 'Purchases recorded without an invoice (4009) at a date, with their accruals (ADR 0136)';
revoke all on function erp.unreceived_purchases(uuid, date) from public, anon;
grant execute on function erp.unreceived_purchases(uuid, date) to authenticated;

-- Lo que le queda a una factura después de sus rectificativas, y los anticipos que aún puede devolver
create or replace function erp.invoice_credit_state(p_invoice uuid)
returns jsonb language sql stable set search_path = erp, public as $$
  select jsonb_build_object('base', i.total_base, 'left', i.total_base + coalesce((select sum(c.total_base) from erp.invoices c where c.corrected_invoice_id = i.id), 0),
    'advances', coalesce((select jsonb_agg(to_jsonb(q) order by q.invoice_no) from (
      select il.advance_invoice_id as invoice_id, coalesce(a.external_document_no, a.invoice_no) as invoice_no, min(g.account_no) as account_no, min(il.tax_code) as tax_code,
             -sum(il.sign * il.amount) as pending
      from erp.invoice_lines il join erp.invoices f on f.id = il.invoice_id join erp.invoices a on a.id = il.advance_invoice_id join erp.gl_accounts g on g.id = il.gl_account_id
      where f.id = i.id or f.corrected_invoice_id = i.id group by il.advance_invoice_id, 2 having -sum(il.sign * il.amount) > 0) q), '[]'::jsonb))
  from erp.invoices i where i.id = p_invoice and erp.can_read(i.company_id);
$$;
comment on function erp.invoice_credit_state(uuid) is 'What is left of an invoice after its credit memos and the advances it can still give back (ADR 0136)';
revoke all on function erp.invoice_credit_state(uuid) from public, anon;
grant execute on function erp.invoice_credit_state(uuid) to authenticated;

-- ---------- 6. Las funciones que cambian ----------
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
    where nullif(x->>'advance_invoice_id', '') is not null
    union select v_corr::text where v_corr is not null   -- 0160: y el que se rectifica
    order by 1) q;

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
      if v_kind = 'credit_memo' and r.n = 1 then   -- 0160: solo se rectifica lo que queda sin descontar
        perform erp.check_advance_credit(nullif(p->>'corrected_invoice_id', '')::uuid,
                                         (select coalesce(sum(round(nullif(x->>'amount', '')::numeric, 2)), 0) from jsonb_array_elements(p->'lines') x));
      end if;
    elsif r.adv is not null and v_kind = 'credit_memo' then
      -- 0160: la rectificativa de la factura final devuelve el anticipo que esa factura descontó
      perform erp.check_advance_return(nullif(p->>'corrected_invoice_id', '')::uuid, r.adv, a.account_no, r.code,
                                       (select coalesce(sum(round(nullif(x->>'amount', '')::numeric, 2)), 0) from jsonb_array_elements(p->'lines') x
                                        where nullif(x->>'advance_invoice_id', '')::uuid = r.adv), r.n);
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
                   when v_kind = 'credit_memo' and r.adv is not null then 1   -- 0160: devolver un anticipo va al revés que descontarlo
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

CREATE OR REPLACE FUNCTION erp.advance_pending(p_invoice uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select i.total_base
       + coalesce((select sum(il.sign * il.amount) from erp.invoice_lines il where il.advance_invoice_id = i.id), 0)   -- 0160: con signo, porque una rectificativa lo puede devolver
       - coalesce((select sum(il.amount) from erp.invoice_lines il join erp.invoices c on c.id = il.invoice_id
                   where c.corrected_invoice_id = i.id and c.document_kind = 'credit_memo'), 0)
       -- 0133 · AF-138: el depósito que se queda el hotel por un no-show ya no se descuenta de nada. v1.7.0: ni el de una reserva anulada
       - coalesce((select sum(st.deposit) from erp.stays st where st.deposit_invoice_id = i.id and st.status in ('no_show', 'cancelled')), 0)
  from erp.invoices i where i.id = p_invoice;
$function$
;

CREATE OR REPLACE FUNCTION erp.open_items(p_company uuid, p_date date DEFAULT NULL::date)
 RETURNS TABLE(invoice_id uuid, invoice_type text, invoice_no text, external_document_no text, partner_id uuid, partner_name text, partner_account_no text, invoice_date date, posting_date date, due_date date, amount_due numeric, credited numeric, paid numeric, pending numeric, status text, days_overdue integer)
 LANGUAGE sql
 STABLE
AS $function$
  with d as (select coalesce(p_date, current_date) as d),
  base as (
    select i.id, i.invoice_type, i.invoice_no, i.external_document_no, i.partner_id, bp.name, g.account_no,
           i.invoice_date, i.posting_date, coalesce(i.due_date, i.invoice_date) as due,
           i.total_amount - i.withholding_amount - i.retention_amount + i.outlay_amount   -- 0134 y 0135
             -- 0130 · v0.91.0: en divisa, lo que el cierre puso al día (en euros no hay filas)
             + coalesce((select sum(r.amount) from erp.invoice_fx_revaluations r
                         where r.invoice_id = i.id and r.revaluation_date <= d.d), 0) as due_amount,
           coalesce((select sum(c.total_amount - c.withholding_amount - c.retention_amount) from erp.invoices c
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
         case when due_amount + credited - paid < 0 then 'credit'   -- 0160: dinero que falta por devolver
              when due_amount + credited - paid = 0 then 'paid'
              when paid > 0 or credited <> 0 then 'partial' else 'pending' end,
         case when due_amount + credited - paid > 0 then greatest(at - due, 0) end
  from base;
$function$
;

CREATE OR REPLACE FUNCTION erp.link_payment(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_e       erp.journal_entries;
  v_partner erp.business_partners;
  v_type    text;
  v_side    numeric;
  v_used    numeric;
  v_sum     numeric;
  v_cash    uuid;
  v_pay     uuid;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register payments in this company'; end if;
  select * into v_e from erp.journal_entries where id = (p->>'entry_id')::uuid and company_id = v_company;
  if not found or v_e.status <> 'posted' then raise exception 'Choose a posted entry of this company'; end if;
  if v_e.reversed_by is not null or v_e.reversal_of is not null then
    raise exception 'A reversed entry (or a reversal) cannot be linked as a payment';
  end if;
  if exists (select 1 from erp.invoices where entry_id = v_e.id)
     or exists (select 1 from erp.tax_settlements where entry_id = v_e.id)
     or exists (select 1 from erp.payments where entry_id = v_e.id and not linked) then
    raise exception 'Entry % was generated by a document: it cannot be linked as a payment', v_e.entry_no;
  end if;

  select * into v_partner from erp.business_partners where id = (p->>'partner_id')::uuid and company_id = v_company;
  if not found or v_partner.gl_account_id is null then raise exception 'Choose the partner of the payment'; end if;
  v_type := case when v_partner.partner_type in ('vendor', 'creditor') then 'payment' else 'collection' end;

  select coalesce(sum(case v_type when 'payment' then l.debit else l.credit end), 0) into v_side
  from erp.journal_lines l where l.entry_id = v_e.id and l.gl_account_id = v_partner.gl_account_id;
  select coalesce(sum(pa.amount), 0) into v_used
  from erp.payments py join erp.payment_applications pa on pa.payment_id = py.id
  where py.entry_id = v_e.id and py.cancel_entry_id is null and py.cancelled_on is null and pa.amount > 0;   -- 0103 · H-011

  v_sum := erp.check_payment_applications(v_company, v_partner.id, v_type, p->'applications');
  if v_sum > v_side - v_used then
    raise exception 'Entry % only moves % on the account of % (% already linked)', v_e.entry_no, v_side, v_partner.name, v_used;
  end if;

  select l.gl_account_id into v_cash from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id
  where l.entry_id = v_e.id and g.account_no like '57%' order by l.line_no limit 1;

  insert into erp.payments (company_id, payment_type, partner_id, payment_date, cash_account_id, amount, description, entry_id, linked)
  values (v_company, v_type, v_partner.id, v_e.posting_date, v_cash, v_sum, v_e.description, v_e.id, true)
  returning id into v_pay;
  insert into erp.payment_applications (payment_id, invoice_id, company_id, amount)
  select v_pay, (x->>'invoice_id')::uuid, v_company, round((x->>'amount')::numeric, 2)
  from jsonb_array_elements(p->'applications') x;
  return v_pay;
end $function$
;

CREATE OR REPLACE FUNCTION erp.cancel_payment(p_payment uuid, p_date date DEFAULT NULL::date, p_reason text DEFAULT NULL::text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_p   erp.payments;
  v_no  int;
begin
  select * into v_p from erp.payments where id = p_payment for update;   -- 0160: dos anulaciones a la vez, no
  if not found or not erp.can_write(v_p.company_id) then raise exception 'Payment not found (or no permission)'; end if;
  if v_p.cancel_entry_id is not null or v_p.cancelled_on is not null then raise exception 'This payment is already cancelled'; end if;
  -- 0106 · la aceptación de un efecto se deshace en la Cartera de efectos (si no, el efecto seguiría vivo)
  if coalesce(current_setting('erp.bill_engine', true), '') <> 'on' and exists (select 1 from erp.bills b where b.payment_id = v_p.id) then
    raise exception 'This payment is a bill: undo it from the bill portfolio';
  end if;

  if v_p.linked then
    -- 0103 · H-011: antes se borraba (y con él, qué facturas pagaba). Ahora se marca: el asiento manual se queda como
    -- estaba y las aplicaciones quedan desaplicadas con fecha y usuario
    update erp.payments set cancelled_on = coalesce(p_date, current_date), cancelled_by = auth.uid(),
                            cancel_reason = nullif(btrim(p_reason), '')
    where id = v_p.id;
    -- el vínculo era un error desde el principio: deja de contar desde la fecha del pago (no hay contraasiento)
    update erp.payment_applications set unapplied_on = v_p.payment_date, unapplied_by = auth.uid()
    where payment_id = v_p.id;
    return null;
  end if;

  perform set_config('erp.payment_engine', 'on', true);
  v_no := erp.reverse_entry(v_p.entry_id, coalesce(p_date, v_p.payment_date), coalesce(nullif(btrim(p_reason), ''), 'Pago anulado'));
  perform set_config('erp.payment_engine', 'off', true);
  update erp.payments set cancel_entry_id = (select reversed_by from erp.journal_entries where id = v_p.entry_id),
                          cancelled_on = coalesce(p_date, v_p.payment_date), cancelled_by = auth.uid(),
                          cancel_reason = nullif(btrim(p_reason), '')
  where id = v_p.id;
  update erp.payment_applications set unapplied_on = coalesce(p_date, v_p.payment_date), unapplied_by = auth.uid()
  where payment_id = v_p.id;
  return v_no;
end $function$
;

CREATE OR REPLACE FUNCTION erp.partner_payment_delay(p_partner uuid)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
  select greatest(0, coalesce(round(sum((p.payment_date - coalesce(i.due_date, i.invoice_date)) * a.amount)
                                      / nullif(sum(a.amount), 0)), 0))::int
  from erp.payment_applications a
  join erp.payments p on p.id = a.payment_id
  join erp.invoices i on i.id = a.invoice_id
  where i.partner_id = p_partner and erp.can_read(i.company_id)
    and p.cancelled_on is null and p.cancel_entry_id is null and a.unapplied_on is null and a.amount > 0   -- 0160: devolver dinero no es pagar
    and not exists (select 1 from erp.bills b where b.payment_id = p.id);   -- 0106: aceptar un efecto no es cobrar
$function$
;

CREATE OR REPLACE FUNCTION erp.memory_data(p_company uuid, p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_fy  erp.fiscal_years;
  v_co  erp.companies;
  b     jsonb;
  pg    jsonb;
  mv    jsonb;
  v_dist jsonb;
  v_staff numeric;
  v_new jsonb;   -- 0137
  v_paid numeric; v_paid_days numeric; v_pend numeric; v_pend_days numeric;
begin
  if not erp.can_report(p_company) then raise exception 'Not allowed to read this company'; end if;
  select * into v_fy from erp.fiscal_years where company_id = p_company and year = p_year;
  if not found then return null; end if;
  select * into v_co from erp.companies where id = p_company;
  select jsonb_object_agg(f.code, f.amount) into b from erp.financial_statement(p_company, p_year, 'balance') f;
  select jsonb_object_agg(f.code, f.amount) into pg from erp.financial_statement(p_company, p_year, 'pyg') f;
  select jsonb_object_agg(m.prefix, jsonb_build_object('opening', m.opening, 'debit', m.debit, 'credit', m.credit, 'closing', m.closing))
  into mv from erp.memory_moves(p_company, p_year, array[
    '20', '21', '22', '280', '281', '282', '29',              -- inmovilizado, amortización y deterioro
    '25', '26', '53', '54', '43', '44', '57',                 -- activos financieros
    '170', '171', '173', '174', '175', '176', '177', '178', '179', '520', '521', '523', '524', '525', '526', '527', '528', '529',
    '40', '41', '465',                                        -- pasivos financieros
    '100', '102', '103', '104', '110', '112', '113', '114', '115', '118', '119', '120', '121', '129', '557',
    '473', '4752', '474', '479', '630',                       -- situación fiscal
    '600', '601', '602', '61', '640', '641', '642', '643', '644', '649',
    '130', '131', '132', '746', '747']) m;

  -- Aplicación del resultado: la distribución aprobada al año siguiente (si ya se hizo)
  select coalesce(jsonb_agg(jsonb_build_object('account_no', x.account_no, 'name', x.name, 'amount', x.amount) order by x.account_no), '[]')
  into v_dist
  from (select g.account_no, g.name, sum(l.credit - l.debit) as amount
        from erp.equity_operations o
        join erp.journal_lines l on l.entry_id = any (o.entry_ids)
        join erp.gl_accounts g on g.id = l.gl_account_id
        where o.company_id = p_company and o.kind = 'distribution' and o.status <> 'cancelled'
          and o.op_date > v_fy.ending_date and o.op_date <= v_fy.ending_date + interval '1 year'
          and g.account_no not like '129%'
        group by g.account_no, g.name having sum(l.credit - l.debit) <> 0) x;

  -- Plantilla media: los días de alta de cada empleado (ficticio) en el ejercicio / los días del ejercicio
  select coalesce(round(sum(erp.activity_days(em.id, v_fy.starting_date, v_fy.ending_date))::numeric   -- v1.10.0: un fijo discontinuo, sus días de actividad
                        / (v_fy.ending_date - v_fy.starting_date + 1), 2), 0)
  into v_staff
  from erp.employees em where em.company_id = p_company and em.hire_date <= v_fy.ending_date
    and (em.end_date is null or em.end_date >= v_fy.starting_date);

  -- Periodo medio de pago a proveedores: pagos del ejercicio (días desde la factura) y facturas pendientes al cierre
  select coalesce(sum(a.amount), 0), coalesce(sum(a.amount * (p.payment_date - i.invoice_date)), 0)
  into v_paid, v_paid_days
  from erp.payment_applications a
  join erp.payments p on p.id = a.payment_id
  join erp.invoices i on i.id = a.invoice_id
  where a.company_id = p_company and i.invoice_type = 'purchase' and a.amount > 0 and a.unapplied_on is null and p.cancelled_on is null
    and p.payment_date between v_fy.starting_date and v_fy.ending_date
    and not exists (select 1 from erp.bills bl where bl.payment_id = p.id);
  select coalesce(sum(o.pending), 0), coalesce(sum(o.pending * (v_fy.ending_date - i.invoice_date)), 0)
  into v_pend, v_pend_days
  from erp.open_items(p_company, v_fy.ending_date) o join erp.invoices i on i.id = o.invoice_id
  where o.invoice_type = 'purchase' and o.pending > 0;

  -- 0137 · v0.98.0: hechos posteriores, partes vinculadas, comparativos reexpresados y cambios de estimación
  v_new := jsonb_build_object(
    'subsequent', coalesce((select jsonb_agg(jsonb_build_object('date', s.event_date, 'description', s.description, 'kind', s.kind, 'effect', s.estimated_effect,
        'notes', s.notes, 'partner', (select bp.name from erp.business_partners bp where bp.id = s.partner_id)) order by s.event_date, s.created_at)
      from erp.subsequent_events s where s.company_id = p_company and s.year = p_year and s.status = 'active'), '[]'),
    'formulated_on', (select f.formulated_on from erp.accounts_formulations f where f.company_id = p_company and f.year = p_year),
    'related', erp.related_party_summary(p_company, p_year),
    'restatements', coalesce((select jsonb_agg(jsonb_build_object('code', a.code, 'kind', a.kind, 'affected_year', a.affected_year, 'date', a.adjustment_date,
        'description', a.description, 'gross', a.gross, 'tax', a.tax, 'net', a.net, 'restate', a.restate_comparatives) order by a.code)
      from erp.prior_period_adjustments a where a.company_id = p_company and a.status = 'active' and a.adjustment_date between v_fy.starting_date and v_fy.ending_date), '[]'),
    'estimates', coalesce((select jsonb_agg(jsonb_build_object('asset', fa.name, 'date', c.effective_date, 'old_life_months', c.old_life_months, 'new_life_months', c.new_life_months,
        'old_residual', c.old_residual, 'new_residual', c.new_residual, 'old_monthly', c.old_monthly, 'new_monthly', c.new_monthly, 'reason', c.reason) order by c.effective_date, fa.code)
      from erp.asset_estimate_changes c join erp.fixed_assets fa on fa.id = c.asset_id
      where c.company_id = p_company and c.effective_date between v_fy.starting_date and v_fy.ending_date), '[]'));

  return v_new || jsonb_build_object(
    'company', jsonb_build_object('name', v_co.name, 'vat_no', v_co.vat_registration_no, 'legal_form', v_co.legal_form,
                                  'currency', v_co.currency_code, 'territory', v_co.tax_territory),
    'year', p_year, 'starting_date', v_fy.starting_date, 'ending_date', v_fy.ending_date, 'status', v_fy.status,
    'balance', b, 'pyg', pg, 'moves', mv, 'distribution', v_dist,
    'result', coalesce((pg->>'PD')::numeric, 0),
    'staff_avg', v_staff,
    'pmp', jsonb_build_object('paid', v_paid, 'paid_ratio', case when v_paid > 0 then round(v_paid_days / v_paid, 1) end,
                              'pending', v_pend, 'pending_ratio', case when v_pend > 0 then round(v_pend_days / v_pend, 1) end,
                              'days', case when v_paid + v_pend > 0 then round((v_paid_days + v_pend_days) / (v_paid + v_pend), 1) end));
end $function$
;

CREATE OR REPLACE FUNCTION erp.partner_statement(p_company uuid, p_partner uuid, p_date date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare b erp.business_partners; d date := coalesce(p_date, current_date); v_type text; v_sign int; v_lines jsonb; v_open jsonb; v_total numeric; a record;
begin
  if p_company is null or not erp.can_read(p_company) then raise exception 'Company not found (or no permission)'; end if;
  select * into b from erp.business_partners x where x.id = p_partner and x.company_id = p_company;
  if b.id is null then raise exception 'Choose the customer of the statement'; end if;
  v_type := case when b.partner_type in ('vendor', 'creditor') then 'purchase' else 'sale' end; v_sign := case v_type when 'sale' then 1 else -1 end;
  with o as (select * from erp.open_items(p_company, d) i where i.partner_id = p_partner),
  m as (
    select o.posting_date as at, 1 as ord, o.invoice_no as ref, 'invoice' as kind, o.external_document_no as ext, o.due_date as due, o.amount_due as up, 0::numeric as down from o
    union all
    select i.posting_date, 2, i.invoice_no, 'credit', i.external_document_no, null, 0, -(i.total_amount - i.withholding_amount - i.retention_amount) from erp.invoices i
    where i.company_id = p_company and i.partner_id = p_partner and i.document_kind = 'credit_memo' and i.corrected_invoice_id is not null and i.posting_date <= d
    union all
    -- cada cobro con las facturas que paga: el parcial se reconoce porque su factura sigue abierta
    select p.payment_date, 3, string_agg(i.invoice_no, ', ' order by i.invoice_no), case when sum(ap.amount) < 0 then 'refund' else 'payment' end, null, null, greatest(-sum(ap.amount), 0), greatest(sum(ap.amount), 0)
    from erp.payments p join erp.payment_applications ap on ap.payment_id = p.id join erp.invoices i on i.id = ap.invoice_id
    where p.company_id = p_company and p.partner_id = p_partner and p.payment_date <= d and (ap.unapplied_on is null or ap.unapplied_on > d)
      and (p.cancel_entry_id is null or (select ce.posting_date from erp.journal_entries ce where ce.id = p.cancel_entry_id) > d)
    group by p.id, p.payment_date),
  z as (select m.*, sum(m.up - m.down) over (order by m.at, m.ord, m.ref rows unbounded preceding) as balance from m)
  select (select jsonb_agg(jsonb_build_object('date', z.at, 'kind', z.kind, 'ref', z.ref, 'external', z.ext, 'due_date', z.due, 'charge', z.up, 'payment', z.down, 'balance', z.balance) order by z.at, z.ord, z.ref) from z),
         (select coalesce(sum(z.up - z.down), 0) from z),
         (select jsonb_agg(jsonb_build_object('invoice_no', coalesce(o.external_document_no, o.invoice_no), 'invoice_date', o.invoice_date, 'due_date', o.due_date, 'amount', o.amount_due + o.credited, 'paid', o.paid, 'pending', o.pending, 'days_overdue', coalesce(o.days_overdue, 0)) order by o.due_date, o.invoice_no) from o where o.pending <> 0)
    into v_lines, v_total, v_open;
  select * into a from erp.aging(p_company, v_type, d) g where g.partner_id = p_partner;
  return jsonb_build_object('partner_id', b.id, 'partner', b.name, 'type', v_type, 'date', d, 'payment_days', b.payment_days, 'lines', coalesce(v_lines, '[]'), 'open', coalesce(v_open, '[]'), 'balance', v_total,
    'aging', jsonb_build_object('not_due', coalesce(a.not_due, 0), 'd1_30', coalesce(a.d1_30, 0), 'd31_60', coalesce(a.d31_60, 0), 'd61_90', coalesce(a.d61_90, 0), 'd90_plus', coalesce(a.d90_plus, 0)),
    'overdue', coalesce(a.total - a.not_due, 0), 'account_balance', coalesce(a.account_balance, 0),
    'collection', case when v_type = 'sale' then erp.partners_collection(p_company, array[b.id], d) end);
end $function$
;

