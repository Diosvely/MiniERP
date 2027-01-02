-- =====================================================================
-- 0167 · v1.21.12 · ANTICIPOS Y ABONOS EN DIVISA, Y PRÉSTAMOS A LA FECHA DEL CIERRE (auditoría 09, ADR 0143)
-- ---------------------------------------------------------------------
--   1. Una factura en divisa que descuenta un anticipo se valora por tramos: lo anticipado, a su valor en euros; el resto, al
--      tipo de la factura (ICAC, consulta 2 del BOICAC 108). Lo pendiente en euros es siempre lo pendiente en divisa a ese tipo.
--   2. Al pagar un anticipo manda el banco, y la diferencia ajusta el anticipo (407, 438, 239 o 209). Un anticipo sin entregar
--      no da diferencias de cambio al cierre.
--   3. Un abono en divisa va al tipo de su factura; lo que había en libros sale entero y la diferencia va a la 668 o la 768.
--      El dinero que se devuelve en divisa se puede registrar.
--   4. Los préstamos y el leasing se miran a la fecha del cierre, aunque después se hayan pagado. Antes de pagar en el año
--      siguiente se ajusta el anterior, y una cuota vencida sin pagar devenga sus intereses sin inventar un pago.
--   5. Tipo efectivo sin el tope del 100 %, vencimientos de fin de mes y primera cuota irregular.
-- No cambia ningún asiento registrado. Va después de la 0166. Pruebas: fase 149. Re-ejecutable.
-- =====================================================================

alter table erp.invoice_lines add column if not exists amount_fc numeric(15, 2);
comment on column erp.invoice_lines.amount_fc is 'Importe de la línea en la divisa de la factura (ADR 0143). Vacío en euros y en lo anterior a la v1.21.12';
alter table erp.payment_applications add column if not exists advance_adjustment numeric(15, 2) not null default 0;
comment on column erp.payment_applications.advance_adjustment is 'Al pagar un anticipo en divisa: lo que cambia su valor en euros, porque manda el banco (ADR 0143)';
alter table erp.invoice_fx_revaluations add column if not exists credit_memo_id uuid references erp.invoices (id) on delete cascade;
comment on column erp.invoice_fx_revaluations.credit_memo_id is 'Vacío, la puesta al día del cierre; si no, la diferencia de cambio que trajo este abono (ADR 0143)';
alter table erp.invoice_fx_revaluations drop constraint if exists invoice_fx_revaluations_invoice_id_revaluation_date_key;
create unique index if not exists invoice_fx_revaluations_year_end on erp.invoice_fx_revaluations (invoice_id, revaluation_date) where credit_memo_id is null;
create unique index if not exists invoice_fx_revaluations_credit on erp.invoice_fx_revaluations (credit_memo_id);

-- Lo que queda de un anticipo en su divisa. En lo anterior a la v1.21.12 la línea no guarda la divisa: se deduce del tipo
create or replace function erp.advance_pending_fc(p_invoice uuid, p_date date default null) returns numeric
language sql stable set search_path = erp, public as $$
  select (case when i.total_tax = 0 and i.total_surcharge = 0 then i.total_amount_fc
               else (select sum(coalesce(l.amount_fc, round(l.amount * i.fx_rate, 2))) from erp.invoice_lines l where l.invoice_id = i.id) end)
       + coalesce((select sum(l.sign * coalesce(l.amount_fc, round(l.amount * f.fx_rate, 2))) from erp.invoice_lines l join erp.invoices f on f.id = l.invoice_id
                   where l.advance_invoice_id = i.id and (p_date is null or f.posting_date <= p_date)), 0)
       - coalesce((select sum(coalesce(l.amount_fc, round(l.amount * c.fx_rate, 2))) from erp.invoice_lines l join erp.invoices c on c.id = l.invoice_id
                   where c.corrected_invoice_id = i.id and c.document_kind = 'credit_memo' and (p_date is null or c.posting_date <= p_date)), 0)
  from erp.invoices i where i.id = p_invoice and i.currency_code <> 'EUR';
$$;

-- «1000.00 USD», para los mensajes
create or replace function erp.fx_text(p_amount numeric, p_currency text) returns text
language sql immutable set search_path = erp, public as $$ select trim(to_char(p_amount, 'FM999999999990.00')) || p_currency $$;
-- La divisa, a euros. Cada línea al tipo de la factura, salvo dos casos (ADR 0143): lo que descuenta un anticipo sale al valor
-- del anticipo y esa diferencia se reparte en lo comprado o vendido; y un abono devuelve los euros con los que entró la línea
create or replace function erp.fx_invoice_payload(p jsonb) returns jsonb
language plpgsql stable set search_path = erp, public set jit = off as $$
declare
  v_cur    text := upper(coalesce(nullif(btrim(p->>'currency_code'), ''), 'EUR'));
  v_rate   numeric := nullif(btrim(p->>'fx_rate'), '')::numeric;
  v_credit boolean := coalesce(p->>'document_kind', 'invoice') = 'credit_memo';
  c        erp.invoices;
  adv      erp.invoices;
  w        jsonb := '[]'::jsonb;   -- { l, n, fc, eur, sign, tax, adv }
  v_left   jsonb := '{}'::jsonb;   -- lo que queda de cada anticipo mientras se recorren las líneas: { id: [euros, divisa] }
  x        record;
  g        record;
  k        text;
  v_fc     numeric;
  v_eur    numeric;
  a_eur    numeric;
  a_fc     numeric;
  v_split  boolean;
  v_target numeric;
  v_cum    numeric;
  v_done   numeric;
begin
  if v_cur !~ '^[A-Z]{3}$' then
    raise exception 'The currency must be a 3-letter code (EUR, USD, GBP…)';
  end if;
  if v_cur = 'EUR' then
    if v_rate is not null and v_rate <> 1 then raise exception 'An invoice in euros has exchange rate 1'; end if;
    return p || jsonb_build_object('currency_code', 'EUR', 'fx_rate', 1);
  end if;
  if v_credit and nullif(p->>'corrected_invoice_id', '') is not null then
    select * into c from erp.invoices i where i.id = (p->>'corrected_invoice_id')::uuid and i.company_id = (p->>'company_id')::uuid;
    if c.currency_code = v_cur then v_rate := c.fx_rate; else c := null; end if;   -- el abono va al tipo de su factura
  end if;
  if v_rate is null or v_rate <= 0 then
    raise exception 'Write the exchange rate of the day: 1 € = x %', v_cur;
  end if;
  if nullif(btrim(p->>'withholding_code'), '') is not null then
    raise exception 'An invoice in % cannot have an IRPF withholding in this lab', v_cur;
  end if;

  for x in select t.l, t.n, nullif(t.l->>'advance_invoice_id', '')::uuid as adv, nullif(t.l->>'tax_code', '') as tax, btrim(t.l->>'account_no') as acc,
                  nullif(btrim(t.l->>'amount'), '')::numeric as amt
           from jsonb_array_elements(coalesce(p->'lines', '[]'::jsonb)) with ordinality t(l, n) order by t.n loop
    v_fc := x.amt; v_eur := erp.fx_to_eur(v_fc, v_rate); k := null;
    if x.adv is not null then
      select * into adv from erp.invoices i where i.id = x.adv;
      if adv.id is not null and adv.currency_code <> v_cur then
        raise exception 'The advance % is in %: deduct it in an invoice in the same currency', adv.invoice_no, adv.currency_code;
      end if;
      if adv.id is not null and adv.is_advance and (not v_credit or c.id is not null) then
        k := x.adv::text;
        if not v_left ? k then
          if v_credit then   -- devolver el anticipo: lo que esa factura descontó y sigue sin devolver
            select -sum(l.sign * l.amount), -sum(l.sign * coalesce(l.amount_fc, round(l.amount * i.fx_rate, 2))) into a_eur, a_fc
            from erp.invoice_lines l join erp.invoices i on i.id = l.invoice_id where l.advance_invoice_id = x.adv and (i.id = c.id or i.corrected_invoice_id = c.id);
          else
            a_eur := erp.advance_pending(x.adv); a_fc := erp.advance_pending_fc(x.adv);
          end if;
          v_left := v_left || jsonb_build_object(k, jsonb_build_array(coalesce(a_eur, 0), coalesce(a_fc, 0)));
        end if;
      end if;
    elsif c.id is not null and c.is_advance then   -- rectificar un anticipo: al valor que tiene en libros
      k := c.id::text;
      if not v_left ? k then v_left := v_left || jsonb_build_object(k, jsonb_build_array(erp.advance_pending(c.id), erp.advance_pending_fc(c.id))); end if;
    elsif c.id is not null then   -- abonar una línea: los euros con los que entró, en proporción a la divisa
      select l.amount, l.amount_fc into a_eur, a_fc from erp.invoice_lines l join erp.gl_accounts ga on ga.id = l.gl_account_id
      where l.invoice_id = c.id and l.advance_invoice_id is null and l.amount_fc is not null and ga.account_no = x.acc and l.tax_code = x.tax
      order by l.line_no = nullif(x.l->>'corrected_line_no', '')::int desc nulls last, l.amount_fc = v_fc desc, l.line_no limit 1;
      if not found then
        select sum(l.sign * l.amount), sum(l.sign * l.amount_fc) into a_eur, a_fc from erp.invoice_lines l
        where l.invoice_id = c.id and l.advance_invoice_id is null and l.tax_code = x.tax having bool_and(l.amount_fc is not null);
      end if;
      if a_fc > 0 and a_eur > 0 and v_fc > 0 then v_eur := erp.fx_book_part(a_eur, a_fc, v_fc); end if;
    end if;
    if k is not null and v_fc > 0 then
      a_eur := (v_left->k->>0)::numeric; a_fc := (v_left->k->>1)::numeric;
      if v_fc > a_fc then
        if x.adv is null then
          raise exception 'Only % of advance % is left to correct (you wrote %)', erp.fx_text(greatest(a_fc, 0), v_cur), coalesce(c.external_document_no, c.invoice_no), erp.fx_text(v_fc, v_cur);
        elsif v_credit then
          raise exception 'Line %: that invoice only deducted % of the advance (you wrote %)', x.n, erp.fx_text(greatest(a_fc, 0), v_cur), erp.fx_text(v_fc, v_cur);
        end if;
        raise exception 'Line %: only % of that advance is left to deduct', x.n, erp.fx_text(greatest(a_fc, 0), v_cur);
      end if;
      v_eur := erp.fx_book_part(a_eur, a_fc, v_fc);
      v_left := v_left || jsonb_build_object(k, jsonb_build_array(a_eur - v_eur, a_fc - v_fc));
    end if;
    w := w || jsonb_build_object('l', x.l, 'n', x.n, 'fc', v_fc, 'eur', v_eur, 'adv', x.adv is not null, 'tax', x.tax,
      'sign', case when (select ga.template_account from erp.gl_accounts ga where ga.company_id = (p->>'company_id')::uuid and ga.account_no = x.acc)
                        in ('606', '608', '609', '706', '708', '709') then -1 else 1 end);
  end loop;

  -- Por tramos: lo comprado (o vendido) vale lo anticipado más el resto al tipo de la factura
  if not v_credit and exists (select 1 from jsonb_array_elements(w) e where (e->>'adv')::boolean) then
    if (select sum(case when (e->>'adv')::boolean then -1 else (e->>'sign')::int end * (e->>'fc')::numeric) from jsonb_array_elements(w) e) < 0 then
      raise exception 'The invoice total is negative: register it as a credit memo';
    end if;
    -- impuesto a impuesto, para que cada base lleve su tramo; si uno no llega a cubrir su anticipo, todo junto
    select bool_and(q.base >= q.ant) into v_split from (
      select coalesce(sum((e->>'sign')::int * (e->>'fc')::numeric) filter (where not (e->>'adv')::boolean), 0) as base,
             coalesce(sum((e->>'fc')::numeric) filter (where (e->>'adv')::boolean), 0) as ant
      from jsonb_array_elements(w) e group by e->>'tax') q;
    for g in select case when v_split then e->>'tax' end as tax, sum((e->>'eur')::numeric) filter (where (e->>'adv')::boolean) as ant_eur,
                    sum((e->>'fc')::numeric) filter (where (e->>'adv')::boolean) as ant_fc,
                    sum((e->>'sign')::int * (e->>'fc')::numeric) filter (where not (e->>'adv')::boolean) as base_fc
             from jsonb_array_elements(w) e group by 1 having bool_or((e->>'adv')::boolean) loop
      v_target := g.ant_eur + erp.fx_to_eur(g.base_fc - g.ant_fc, v_rate); v_cum := 0; v_done := 0;
      for x in select (e.v->>'fc')::numeric as fc, (e.v->>'sign')::int as sign, e.o from jsonb_array_elements(w) with ordinality e(v, o)
               where not (e.v->>'adv')::boolean and (not v_split or e.v->>'tax' is not distinct from g.tax) order by e.o loop
        v_cum := v_cum + x.sign * x.fc;
        v_eur := round(v_target * v_cum / g.base_fc, 2) - v_done; v_done := v_done + v_eur;
        w := jsonb_set(w, array[(x.o - 1)::text, 'eur'], to_jsonb(x.sign * v_eur));
      end loop;
    end loop;
  end if;
  return p || jsonb_build_object('currency_code', v_cur, 'fx_rate', v_rate, 'lines',
    (select coalesce(jsonb_agg((e.v->'l') || jsonb_build_object('amount_fc', e.v->'fc', 'amount', e.v->'eur') order by e.o), '[]'::jsonb) from jsonb_array_elements(w) with ordinality e(v, o)));
end $$;

-- Un abono en divisa: del cliente o del proveedor sale lo que había en libros, no lo que se facturó. La diferencia, a la 668 o la 768
create or replace function erp.fx_credit_difference(p_invoice uuid) returns void
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare m erp.invoices; i erp.invoices; o record; v_acc uuid; v_fc numeric; v_eur numeric; fc0 numeric; eur0 numeric; v_book numeric; v_d numeric; v_gain boolean; v_entry uuid;
begin
  if coalesce(current_setting('erp.invoice_engine', true), '') <> 'on' then raise exception 'Only the invoice engine posts this difference'; end if;
  select * into m from erp.invoices where id = p_invoice;
  if m.id is null or not erp.can_write(m.company_id) or m.currency_code = 'EUR' or m.corrected_invoice_id is null
     or exists (select 1 from erp.invoice_fx_revaluations r where r.credit_memo_id = m.id) then return; end if;
  select * into i from erp.invoices where id = m.corrected_invoice_id;
  if exists (select 1 from erp.invoice_fx_revaluations r where r.invoice_id = i.id and r.credit_memo_id is null and r.revaluation_date > m.posting_date) then
    raise exception 'Invoice % was revalued at year end after %: date the credit memo later or undo the revaluation', i.invoice_no, m.posting_date;
  end if;
  select * into o from erp.fx_open_items(m.company_id, '9999-12-31') f where f.invoice_id = i.id;
  v_fc := -m.total_amount_fc; v_eur := -m.total_amount;                 -- lo que baja el abono, en divisa y en euros
  fc0 := o.pending_fc + v_fc; eur0 := o.pending_eur + v_eur;            -- lo que había antes
  if fc0 <= 0 or v_fc <= 0 then return; end if;                         -- ya estaba pagada: es dinero por devolver, al tipo de la factura
  v_book := case when v_fc <= fc0 then erp.fx_book_part(eur0, fc0, v_fc) else eur0 + round(v_eur * (v_fc - fc0) / v_fc, 2) end;
  v_d := v_eur - v_book;                                                -- lo que el abono quitó de más (o de menos)
  if v_d = 0 then return; end if;
  v_gain := erp.fx_difference(i.invoice_type, o.pending_eur, o.pending_eur + v_d) > 0;
  select gl_account_id into v_acc from erp.business_partners where id = i.partner_id;
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
  values (m.company_id, m.fiscal_year_id, m.posting_date, 'Diferencia de cambio del abono ' || coalesce(m.external_document_no, m.invoice_no), 'FX-' || m.currency_code) returning id into v_entry;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description) values
    (v_entry, m.company_id, 1, v_acc, case when (i.invoice_type = 'sale') = (v_d > 0) then abs(v_d) else 0 end,
     case when (i.invoice_type = 'sale') = (v_d > 0) then 0 else abs(v_d) end, i.partner_id, coalesce(i.external_document_no, i.invoice_no)),
    (v_entry, m.company_id, 2, case when v_gain then erp.adjust_account(m.company_id, '768', 'Diferencias positivas de cambio')
                                    else erp.adjust_account(m.company_id, '668', 'Diferencias negativas de cambio') end,
     case when v_gain then 0 else abs(v_d) end, case when v_gain then abs(v_d) else 0 end, null, 'Diferencia de cambio');
  perform set_config('erp.fx_engine', 'on', true);
  insert into erp.invoice_fx_revaluations (company_id, invoice_id, revaluation_date, currency_code, pending_fc, old_rate, new_rate, old_eur, new_eur, amount, entry_id, credit_memo_id)
  values (m.company_id, i.id, m.posting_date, m.currency_code, o.pending_fc, o.book_fx_rate, o.book_fx_rate, o.pending_eur, o.pending_eur + v_d, v_d, v_entry, m.id);
  perform erp.post_entry(v_entry);
  perform set_config('erp.fx_engine', 'off', true);
end $$;

-- Si el cierre se pone al día (o se deshace) con abonos posteriores ya apuntados, su diferencia se calcula otra vez
create or replace function erp.fx_credit_redo(p_invoices uuid[], p_date date) returns void
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare x record;
begin
  if coalesce(current_setting('erp.fx_engine', true), '') <> 'on' then raise exception 'Only the year-end revaluation does this'; end if;
  for x in select r.id, r.entry_id, r.revaluation_date from erp.invoice_fx_revaluations r where r.invoice_id = any (p_invoices) and r.credit_memo_id is not null and r.revaluation_date > p_date loop
    perform erp.reverse_entry(x.entry_id, x.revaluation_date, 'Diferencia de cambio del abono, recalculada');
    delete from erp.invoice_fx_revaluations r where r.id = x.id;
  end loop;
  perform set_config('erp.invoice_engine', 'on', true);
  for x in select m.id from erp.invoices m where m.corrected_invoice_id = any (p_invoices) and m.posting_date > p_date order by m.posting_date, m.created_at loop
    perform erp.fx_credit_difference(x.id);
  end loop;
  perform set_config('erp.invoice_engine', 'off', true);
  perform set_config('erp.fx_engine', 'on', true);
end $$;

-- Lo que se pone al día al cierre: deudas y créditos en divisa. Un anticipo sin entregar no es una deuda por cambio (NRV 11.ª);
-- y si quedan euros con cero divisa (abonos de antes de la v1.21.12), el cierre los limpia
create or replace function erp.fx_year_end_items(p_company uuid, p_date date) returns table(invoice_id uuid, invoice_type text, invoice_no text, external_document_no text, partner_id uuid, partner_name text, invoice_date date, is_advance boolean,
  currency_code text, fx_rate numeric, book_fx_rate numeric, total_fc numeric, paid_fc numeric, pending_fc numeric, pending_eur numeric, last_revaluation date)
language sql stable set search_path = erp, public as $$
  select o.* from erp.fx_open_items(p_company, p_date) o
  where (o.pending_fc <> 0 or o.pending_eur <> 0)
    and (not (o.is_advance and o.pending_fc > 0) or erp.advance_pending_fc(o.invoice_id, p_date) <= 0
         or exists (select 1 from erp.invoice_fx_revaluations r where r.invoice_id = o.invoice_id and r.revaluation_date = p_date and r.credit_memo_id is null));
$$;

-- Qué parte de la diferencia al pagar un anticipo en divisa ajusta el anticipo: lo que sigue sin descontar y sin el impuesto.
-- La pantalla la lee para enseñar el asiento antes de registrarlo
create or replace function erp.fx_advance_shares(p_company uuid) returns table(invoice_id uuid, account_no text, share numeric)
language sql stable set search_path = erp, public as $$
  select i.id, (select g.account_no from erp.invoice_lines l join erp.gl_accounts g on g.id = l.gl_account_id where l.invoice_id = i.id order by l.line_no limit 1),
         coalesce(i.total_base / nullif(i.total_amount, 0) * least(1, greatest(0, erp.advance_pending_fc(i.id))
           / nullif((select sum(coalesce(l.amount_fc, round(l.amount * i.fx_rate, 2))) from erp.invoice_lines l where l.invoice_id = i.id), 0)), 0)
  from erp.invoices i where i.company_id = p_company and i.is_advance and i.document_kind = 'invoice' and i.currency_code <> 'EUR' and erp.can_read(p_company);
$$;

-- El dinero que se devuelve en divisa: de libros sale lo que había por devolver, del banco lo que entra o sale de verdad
create or replace function erp.post_refund_fx(p jsonb) returns table(payment_id uuid, entry_no integer)
language plpgsql security definer set search_path = erp, public set jit = off as $$
declare
  v_company uuid := (p->>'company_id')::uuid; v_date date := (p->>'payment_date')::date; v_cur text := upper(btrim(p->>'currency_code'));
  v_rate numeric := nullif(btrim(p->>'fx_rate'), '')::numeric; v_partner erp.business_partners; v_vendor boolean; v_cash erp.gl_accounts; v_inv erp.invoices;
  a record; o record; v_bk numeric; v_e numeric; v_d numeric; v_book numeric := 0; v_eur numeric := 0; v_fc numeric := 0; v_gain numeric := 0; v_loss numeric := 0;
  v_apps jsonb := '[]'; v_fy uuid; v_docs text; v_desc text; v_entry uuid; v_no int; v_pay uuid; v_n int := 2;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register payments in this company'; end if;
  if v_cur !~ '^[A-Z]{3}$' then raise exception 'The currency must be a 3-letter code (EUR, USD, GBP…)'; end if;
  if v_rate is null or v_rate <= 0 then raise exception 'Write the exchange rate of the day: 1 € = x %', v_cur; end if;
  if nullif(p->>'entry_id', '') is not null then raise exception 'A refund in % is registered, not linked to an entry: the exchange difference has to be posted', v_cur; end if;
  if v_date is null then raise exception 'The payment date is required'; end if;
  select * into v_partner from erp.business_partners where id = (p->>'partner_id')::uuid and company_id = v_company;
  if not found or v_partner.gl_account_id is null then raise exception 'Choose the partner of the payment'; end if;
  v_vendor := v_partner.partner_type in ('vendor', 'creditor');
  select * into v_cash from erp.gl_accounts g where g.company_id = v_company and g.account_no = p->>'cash_account_no' and g.account_type = 'posting';
  if not found or left(v_cash.account_no, 2) <> '57' then raise exception 'Choose a cash or bank account (57)'; end if;
  if v_cash.blocked then raise exception 'Account % is blocked', v_cash.account_no; end if;
  if exists (select 1 from erp.cash_accounts ca where ca.gl_account_id = v_cash.id and not ca.active) then raise exception 'Cash account % is closed', v_cash.account_no; end if;
  select id into v_fy from erp.fiscal_years where company_id = v_company and v_date between starting_date and ending_date;
  if v_fy is null then raise exception 'No fiscal year for date %', v_date; end if;
  if jsonb_typeof(p->'applications') is distinct from 'array' or jsonb_array_length(p->'applications') = 0 then raise exception 'Choose at least one invoice to apply the payment to'; end if;
  if (select count(*) <> count(distinct x->>'invoice_id') from jsonb_array_elements(p->'applications') x) then raise exception 'The same invoice appears twice in the payment'; end if;
  for a in select (x->>'invoice_id')::uuid as invoice_id, round(coalesce(nullif(x->>'amount_fc', ''), x->>'amount')::numeric, 2) as fc from jsonb_array_elements(p->'applications') x loop
    select * into v_inv from erp.invoices where id = a.invoice_id and company_id = v_company;
    if not found then raise exception 'Invoice not found in this company'; end if;
    if v_inv.partner_id <> v_partner.id then raise exception 'Invoice % belongs to another partner', v_inv.invoice_no; end if;
    if v_inv.document_kind <> 'invoice' then raise exception 'Payments are applied to invoices, not to credit memos (%)', v_inv.invoice_no; end if;
    if v_inv.currency_code <> v_cur then raise exception 'Invoice % is in %: a payment in % cannot be applied to it', v_inv.invoice_no, v_inv.currency_code, v_cur; end if;
    if v_inv.posting_date > v_date then raise exception 'Invoice % is dated after the payment', v_inv.invoice_no; end if;
    if exists (select 1 from erp.invoice_fx_revaluations r where r.invoice_id = v_inv.id and r.revaluation_date > v_date) then
      raise exception 'Invoice % was revalued at year end after %: the payment cannot be earlier', v_inv.invoice_no, v_date;
    end if;
    if a.fc is null or a.fc <= 0 then raise exception 'The amount applied to invoice % must be greater than zero', v_inv.invoice_no; end if;
    select * into o from erp.fx_open_items(v_company, '9999-12-31') f where f.invoice_id = v_inv.id;
    if a.fc > -o.pending_fc then raise exception 'Invoice % only has % to return (you wrote %)', v_inv.invoice_no, erp.fx_text(greatest(-o.pending_fc, 0), v_cur), erp.fx_text(a.fc, v_cur); end if;
    v_bk := erp.fx_book_part(-o.pending_eur, -o.pending_fc, a.fc); v_e := erp.fx_to_eur(a.fc, v_rate);
    v_d := case when v_vendor then v_e - v_bk else v_bk - v_e end;   -- entra más de lo que había, o sale menos: ganancia
    v_book := v_book + v_bk; v_eur := v_eur + v_e; v_fc := v_fc + a.fc; v_gain := v_gain + greatest(v_d, 0); v_loss := v_loss + greatest(-v_d, 0);
    v_apps := v_apps || jsonb_build_object('invoice_id', v_inv.id, 'amount', -v_bk, 'amount_fc', -a.fc, 'd', v_d);
  end loop;
  select string_agg(coalesce(i.external_document_no, i.invoice_no), ', ' order by i.invoice_date, i.invoice_no) into v_docs
  from erp.invoices i where i.id in (select (x->>'invoice_id')::uuid from jsonb_array_elements(v_apps) x);
  v_desc := coalesce(nullif(btrim(p->>'description'), ''), case when v_vendor then 'Dinero devuelto por ' else 'Dinero devuelto a ' end || v_partner.name || ' · factura ' || v_docs);
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no) values (v_company, v_fy, v_date, left(v_desc, 250), left(v_docs, 60)) returning id into v_entry;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id) values
    (v_entry, v_company, 1, case when v_vendor then v_cash.id else v_partner.gl_account_id end, case when v_vendor then v_eur else v_book end, 0, case when not v_vendor then v_partner.id end),
    (v_entry, v_company, 2, case when v_vendor then v_partner.gl_account_id else v_cash.id end, 0, case when v_vendor then v_book else v_eur end, case when v_vendor then v_partner.id end);
  if v_loss > 0 then
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, v_company, v_n, erp.adjust_account(v_company, '668', 'Diferencias negativas de cambio'), v_loss, 0, 'Diferencia negativa de cambio');
  end if;
  if v_gain > 0 then
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, v_company, v_n, erp.adjust_account(v_company, '768', 'Diferencias positivas de cambio'), 0, v_gain, 'Diferencia positiva de cambio');
  end if;
  v_no := erp.post_entry(v_entry);
  insert into erp.payments (company_id, payment_type, partner_id, payment_date, cash_account_id, amount, description, entry_id, currency_code, fx_rate, amount_fc)
  values (v_company, case when v_vendor then 'payment' else 'collection' end, v_partner.id, v_date, v_cash.id, -v_eur, v_desc, v_entry, v_cur, v_rate, -v_fc) returning id into v_pay;
  insert into erp.payment_applications (payment_id, invoice_id, company_id, amount, amount_fc, fx_difference)
  select v_pay, (x->>'invoice_id')::uuid, v_company, (x->>'amount')::numeric, (x->>'amount_fc')::numeric, (x->>'d')::numeric from jsonb_array_elements(v_apps) x;
  payment_id := v_pay; entry_no := v_no; return next;
end $$;

-- Lo pendiente de un anticipo, con lo que el banco ajustó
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
       -- 0167: lo que el banco cambió su valor al pagarlo o cobrarlo en divisa
       + coalesce((select sum(a.advance_adjustment) from erp.payment_applications a where a.invoice_id = i.id and a.unapplied_on is null), 0)
  from erp.invoices i where i.id = p_invoice;
$function$;

CREATE OR REPLACE FUNCTION erp.advance_nondeductible(p_invoice uuid, p_code text, p_amount numeric)
 RETURNS numeric
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  with a as (select t.tax_base + coalesce((select sum(x.advance_adjustment) from erp.payment_applications x where x.invoice_id = i.id and x.unapplied_on is null), 0) as base,   -- 0167
                     t.tax_amount + coalesce(t.surcharge_amount, 0) - coalesce(t.deductible_amount, 0) as nd
             from erp.invoice_tax_lines t join erp.invoices i on i.id = t.invoice_id and i.invoice_type = 'purchase' where t.invoice_id = p_invoice and t.tax_code = p_code),
  k as (select coalesce(sum(-t.tax_base), 0) as base, coalesce(-sum(t.tax_amount + coalesce(t.surcharge_amount, 0) - coalesce(t.deductible_amount, 0)), 0) as nd
        from erp.invoice_tax_lines t join erp.invoices c on c.id = t.invoice_id where c.corrected_invoice_id = p_invoice and c.document_kind = 'credit_memo' and t.tax_code = p_code),
  d as (select coalesce(-sum(l.sign * l.amount), 0) as used from erp.invoice_lines l where l.advance_invoice_id = p_invoice and l.tax_code = p_code)
  select coalesce((select case when d.used + p_amount + k.base >= a.base - 0.005 then a.nd - k.nd else round(a.nd * (d.used + p_amount) / a.base, 2) end
                        - case when d.used + k.base >= a.base - 0.005 then a.nd - k.nd else round(a.nd * d.used / a.base, 2) end
                   from a, k, d where a.nd <> 0 and a.base > 0), 0);
$function$;

-- Los anticipos por descontar, también en su divisa
drop function if exists erp.pending_advances(uuid, uuid, text);
CREATE OR REPLACE FUNCTION erp.pending_advances(p_company uuid, p_partner uuid DEFAULT NULL::uuid, p_type text DEFAULT NULL::text)
 RETURNS TABLE(invoice_id uuid, invoice_type text, invoice_no text, external_document_no text, partner_id uuid, invoice_date date, total_base numeric, tax_code text, pending numeric, account_no text, currency_code text, pending_fc numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select i.id, i.invoice_type, i.invoice_no, i.external_document_no, i.partner_id, i.invoice_date, i.total_base,
         (select il.tax_code from erp.invoice_lines il where il.invoice_id = i.id order by il.line_no limit 1),
         erp.advance_pending(i.id),
         (select a.account_no from erp.invoice_lines il join erp.gl_accounts a on a.id = il.gl_account_id
          where il.invoice_id = i.id order by il.line_no limit 1),
         i.currency_code, erp.advance_pending_fc(i.id)   -- 0167
  from erp.invoices i
  where i.company_id = p_company and erp.can_read(p_company) and i.is_advance and i.document_kind = 'invoice'
    and (p_partner is null or i.partner_id = p_partner) and (p_type is null or i.invoice_type = p_type)
    and erp.advance_pending(i.id) > 0.005
  order by i.invoice_date, i.invoice_no;
$function$;

CREATE OR REPLACE FUNCTION erp.invoice_credit_state(p_invoice uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select jsonb_build_object('currency_code', i.currency_code, 'fx_rate', i.fx_rate,   -- 0167: el abono va en la divisa y al tipo de su factura
    'left_fc', case when i.currency_code <> 'EUR' then i.total_amount_fc + coalesce((select sum(c.total_amount_fc) from erp.invoices c where c.corrected_invoice_id = i.id), 0) end,
    'base', i.total_base, 'left', i.total_base + coalesce((select sum(c.total_base) from erp.invoices c where c.corrected_invoice_id = i.id), 0),
    'advances', coalesce((select jsonb_agg(to_jsonb(q) order by q.invoice_no) from (
      select il.advance_invoice_id as invoice_id, coalesce(a.external_document_no, a.invoice_no) as invoice_no, min(g.account_no) as account_no, min(il.tax_code) as tax_code,
             -sum(il.sign * il.amount) as pending,
             case when a.currency_code <> 'EUR' then -sum(il.sign * coalesce(il.amount_fc, round(il.amount * f.fx_rate, 2))) end as pending_fc
      from erp.invoice_lines il join erp.invoices f on f.id = il.invoice_id join erp.invoices a on a.id = il.advance_invoice_id join erp.gl_accounts g on g.id = il.gl_account_id
      where f.id = i.id or f.corrected_invoice_id = i.id group by il.advance_invoice_id, 2, a.currency_code having -sum(il.sign * il.amount) > 0) q), '[]'::jsonb))
  from erp.invoices i where i.id = p_invoice and erp.can_read(i.company_id);
$function$;

CREATE OR REPLACE FUNCTION erp.fx_open_items(p_company uuid, p_date date DEFAULT NULL::date)
 RETURNS TABLE(invoice_id uuid, invoice_type text, invoice_no text, external_document_no text, partner_id uuid, partner_name text, invoice_date date, is_advance boolean, currency_code text, fx_rate numeric, book_fx_rate numeric, total_fc numeric, paid_fc numeric, pending_fc numeric, pending_eur numeric, last_revaluation date)
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  with d as (select coalesce(p_date, current_date) as d)
  select i.id, i.invoice_type, i.invoice_no, i.external_document_no, i.partner_id, o.partner_name, i.invoice_date, i.is_advance,
         i.currency_code, i.fx_rate,
         coalesce((select r.new_rate from erp.invoice_fx_revaluations r where r.invoice_id = i.id and r.credit_memo_id is null and r.revaluation_date <= d.d   -- 0167
                   order by r.revaluation_date desc limit 1), i.fx_rate),
         i.total_amount_fc, fc.paid, i.total_amount_fc + fc.credited - fc.paid, o.pending,
         (select max(r.revaluation_date) from erp.invoice_fx_revaluations r where r.invoice_id = i.id and r.credit_memo_id is null and r.revaluation_date <= d.d)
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
$function$;

-- El cierre, con las partidas que de verdad son dinero por cobrar o pagar
CREATE OR REPLACE FUNCTION erp.fx_year_end(p_company uuid, p_date date, p_rates jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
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
  v_done  uuid[] := '{}';
begin
  if not erp.can_write(p_company) then raise exception 'No permission to post in this company'; end if;
  select * into v_fy from erp.fiscal_years where company_id = p_company and p_date between starting_date and ending_date;
  if v_fy.id is null then raise exception 'No fiscal year for date %', p_date; end if;
  if v_fy.status = 'closed' then raise exception 'The fiscal year % is closed', v_fy.year; end if;
  if exists (select 1 from erp.invoice_fx_revaluations x where x.company_id = p_company and x.revaluation_date = p_date and x.credit_memo_id is null) then
    raise exception 'The exchange differences at % are already posted', p_date;
  end if;
  if exists (select 1 from erp.invoice_fx_revaluations x where x.company_id = p_company and x.revaluation_date > p_date and x.credit_memo_id is null) then
    raise exception 'There is a later year-end revaluation: undo it first';
  end if;
  if not exists (select 1 from erp.fx_year_end_items(p_company, p_date) o) then
    raise exception 'There are no receivables or payables in a foreign currency at %', p_date;
  end if;
  -- Un cobro o pago en divisa posterior ya usó el tipo en libros anterior: se anula primero
  if exists (select 1 from erp.fx_year_end_items(p_company, p_date) o
             join erp.payment_applications a on a.invoice_id = o.invoice_id
             join erp.payments pm on pm.id = a.payment_id
             where pm.payment_date > p_date and pm.cancel_entry_id is null and a.unapplied_on is null) then
    raise exception 'There are payments in a foreign currency after %: cancel them before the year-end revaluation', p_date;
  end if;

  for c in select distinct o.currency_code from erp.fx_year_end_items(p_company, p_date) o order by 1 loop
    v_rate := nullif(btrim(coalesce(p_rates, '{}'::jsonb)->>c.currency_code), '')::numeric;
    if v_rate is null or v_rate <= 0 then
      raise exception 'Write the closing rate of %: 1 € = x %', c.currency_code, c.currency_code;
    end if;
    v_entry := null; v_n := 0; v_gain := 0; v_loss := 0;
    perform set_config('erp.fx_engine', 'on', true);
    for r in select o.*, bp.gl_account_id, erp.fx_to_eur(o.pending_fc, v_rate) as new_eur
             from erp.fx_year_end_items(p_company, p_date) o join erp.business_partners bp on bp.id = o.partner_id
             where o.currency_code = c.currency_code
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
      v_done := v_done || r.invoice_id;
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
    perform erp.fx_credit_redo(v_done, p_date);   -- 0167: los abonos posteriores ya apuntados
    perform set_config('erp.fx_engine', 'off', true);
    v_out := v_out || jsonb_build_object('currency', c.currency_code, 'rate', v_rate, 'gain', v_gain, 'loss', v_loss,
                                         'entry_no', case when v_entry is not null then v_no end);
  end loop;
  return jsonb_build_object('date', p_date, 'currencies', v_out,
    'gain', (select sum((x->>'gain')::numeric) from jsonb_array_elements(v_out) x),
    'loss', (select sum((x->>'loss')::numeric) from jsonb_array_elements(v_out) x));
end $function$;

CREATE OR REPLACE FUNCTION erp.fx_year_end_preview(p_company uuid, p_date date, p_rates jsonb DEFAULT '{}'::jsonb)
 RETURNS TABLE(invoice_id uuid, invoice_type text, invoice_no text, external_document_no text, partner_name text, currency_code text, pending_fc numeric, book_rate numeric, book_eur numeric, new_rate numeric, new_eur numeric, difference numeric, done boolean)
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
  select o.invoice_id, o.invoice_type, o.invoice_no, o.external_document_no, o.partner_name, o.currency_code, o.pending_fc,
         case when r.id is not null then r.old_rate else o.book_fx_rate end,
         case when r.id is not null then r.old_eur else o.pending_eur end,
         coalesce(r.new_rate, q.rate),
         coalesce(r.new_eur, case when o.pending_fc = 0 then 0 else erp.fx_to_eur(o.pending_fc, q.rate) end),
         case when r.id is not null then erp.fx_difference(o.invoice_type, r.old_eur, r.new_eur)
              else erp.fx_difference(o.invoice_type, o.pending_eur, case when o.pending_fc = 0 then 0 else erp.fx_to_eur(o.pending_fc, q.rate) end) end,
         r.id is not null
  from erp.fx_year_end_items(p_company, p_date) o   -- 0167
  left join erp.invoice_fx_revaluations r on r.invoice_id = o.invoice_id and r.revaluation_date = p_date and r.credit_memo_id is null
  cross join lateral (select nullif(nullif(btrim(coalesce(p_rates, '{}'::jsonb)->>o.currency_code), ''), '0')::numeric as rate) q
  where erp.can_read(p_company)
  order by o.currency_code, o.invoice_type desc, o.invoice_date, o.invoice_no;
$function$;

CREATE OR REPLACE FUNCTION erp.fx_year_end_undo(p_company uuid, p_date date)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_fy erp.fiscal_years;
  e    uuid;
  v_n  int := 0;
  v_inv uuid[];
begin
  if not erp.can_write(p_company) then raise exception 'No permission to post in this company'; end if;
  if not exists (select 1 from erp.invoice_fx_revaluations x where x.company_id = p_company and x.credit_memo_id is null and x.revaluation_date = p_date) then
    raise exception 'There is no year-end revaluation at %', p_date;
  end if;
  select * into v_fy from erp.fiscal_years where company_id = p_company and p_date between starting_date and ending_date;
  if v_fy.status = 'closed' then raise exception 'The fiscal year % is closed', v_fy.year; end if;
  if exists (select 1 from erp.invoice_fx_revaluations x where x.company_id = p_company and x.credit_memo_id is null and x.revaluation_date > p_date) then
    raise exception 'There is a later year-end revaluation: undo it first';
  end if;
  if exists (select 1 from erp.invoice_fx_revaluations x join erp.payment_applications a on a.invoice_id = x.invoice_id
             join erp.payments pm on pm.id = a.payment_id
             where x.company_id = p_company and x.credit_memo_id is null and x.revaluation_date = p_date and pm.payment_date >= p_date
               and pm.cancel_entry_id is null and a.unapplied_on is null and pm.created_at > x.created_at) then
    raise exception 'There are payments in a foreign currency after the revaluation: cancel them first';
  end if;
  perform set_config('erp.fx_engine', 'on', true);
  select array_agg(x.invoice_id) into v_inv from erp.invoice_fx_revaluations x where x.company_id = p_company and x.credit_memo_id is null and x.revaluation_date = p_date;
  for e in select distinct x.entry_id from erp.invoice_fx_revaluations x
           where x.company_id = p_company and x.credit_memo_id is null and x.revaluation_date = p_date and x.entry_id is not null loop
    perform erp.reverse_entry(e, p_date, 'Diferencias de cambio deshechas');
    v_n := v_n + 1;
  end loop;
  update erp.invoices i set book_fx_rate = x.old_rate
  from erp.invoice_fx_revaluations x where x.invoice_id = i.id and x.company_id = p_company and x.credit_memo_id is null and x.revaluation_date = p_date;
  delete from erp.invoice_fx_revaluations x where x.company_id = p_company and x.credit_memo_id is null and x.revaluation_date = p_date;
  perform erp.fx_credit_redo(v_inv, p_date);   -- 0167
  perform set_config('erp.fx_engine', 'off', true);
  return v_n;
end $function$;

CREATE OR REPLACE FUNCTION erp.invoice_fx_history(p_invoice uuid)
 RETURNS TABLE(event_date date, kind text, rate numeric, amount_fc numeric, amount_eur numeric, difference numeric, entry_no integer)
 LANGUAGE sql
 STABLE
 SET search_path TO 'erp', 'public'
AS $function$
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
    select r.revaluation_date, case when r.credit_memo_id is not null then 'credit_memo' else 'revaluation' end, case when r.credit_memo_id is null then r.new_rate else i.fx_rate end, case when r.credit_memo_id is null then r.pending_fc else (select c.total_amount_fc from erp.invoices c where c.id = r.credit_memo_id) end, case when r.credit_memo_id is null then r.new_eur else (select c.total_amount from erp.invoices c where c.id = r.credit_memo_id) end,
           erp.fx_difference(i.invoice_type, r.old_eur, r.new_eur), j.entry_no
    from erp.invoice_fx_revaluations r join erp.invoices i on i.id = r.invoice_id
    left join erp.journal_entries j on j.id = r.entry_id
    where r.invoice_id = p_invoice
    union all   -- 0167: los abonos sin diferencia de cambio
    select c.posting_date, 'credit_memo', c.fx_rate, c.total_amount_fc, c.total_amount, 0, j.entry_no
    from erp.invoices c join erp.journal_entries j on j.id = c.entry_id
    where c.corrected_invoice_id = p_invoice and c.currency_code <> 'EUR' and not exists (select 1 from erp.invoice_fx_revaluations r where r.credit_memo_id = c.id)
  ) h
  where erp.can_read((select company_id from erp.invoices where id = p_invoice))
  order by 1, case h.kind when 'invoice' then 0 when 'revaluation' then 2 when 'credit_memo' then 1 else 1 end;
$function$;

-- Pagar o cobrar en divisa: manda el banco, también en un anticipo
CREATE OR REPLACE FUNCTION erp.post_payment_fx(p jsonb)
 RETURNS TABLE(payment_id uuid, entry_no integer, warnings jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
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
  v_warn    jsonb := '[]'::jsonb;   -- 0131 · AF-131
  v_adj     numeric;   -- 0167: la parte de la diferencia que ajusta el anticipo
  v_advs    jsonb := '{}'::jsonb;
  g         record;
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
    if exists (select 1 from erp.invoice_fx_revaluations r where r.invoice_id = v_inv.id and r.credit_memo_id is null and r.revaluation_date > v_date) then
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
    -- 0167 · un anticipo vale lo que se entregó (ICAC, consulta 2 del BOICAC 108): la diferencia ajusta el anticipo en lo que
    -- sigue sin descontar. Lo ya descontado, y el impuesto, son una deuda normal: 668 o 768
    v_adj := 0;
    if v_inv.is_advance and v_d <> 0 then
      select f.share, f.account_no into g from erp.fx_advance_shares(v_company) f where f.invoice_id = v_inv.id;
      v_adj := round((v_e - v_bk) * g.share, 2);
      if v_adj <> 0 then
        v_advs := v_advs || jsonb_build_object(g.account_no, coalesce((v_advs->>g.account_no)::numeric, 0) + v_adj);
        v_d := v_d + case v_type when 'payment' then v_adj else -v_adj end;
        v_warn := v_warn || jsonb_build_object('code', 'advance_at_bank_rate', 'invoice_no', v_inv.invoice_no, 'rate_given', v_rate, 'invoice_rate', v_inv.fx_rate, 'adjustment', v_adj);
      end if;
    end if;
    v_book := v_book + v_bk; v_cash_eur := v_cash_eur + v_e; v_fc := v_fc + a.amount_fc;
    if v_d > 0 then v_gain := v_gain + v_d; else v_loss := v_loss - v_d; end if;
    v_apps := v_apps || jsonb_build_object('invoice_id', v_inv.id, 'amount', v_bk, 'amount_fc', a.amount_fc, 'fx_difference', v_d, 'adj', v_adj);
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
  for g in select (select ga.id from erp.gl_accounts ga where ga.company_id = v_company and ga.account_no = k.key) as acc, k.value::numeric as adj from jsonb_each_text(v_advs) k where k.value::numeric <> 0 order by 1 loop   -- 0167
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, v_company, v_n, g.acc, case when (v_type = 'payment') = (g.adj > 0) then abs(g.adj) else 0 end,
            case when (v_type = 'payment') = (g.adj > 0) then 0 else abs(g.adj) end, 'Ajuste del anticipo al tipo del banco');
  end loop;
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
  insert into erp.payment_applications (payment_id, invoice_id, company_id, amount, amount_fc, fx_difference, advance_adjustment)
  select v_pay, (y->>'invoice_id')::uuid, v_company, (y->>'amount')::numeric, (y->>'amount_fc')::numeric, (y->>'fx_difference')::numeric, (y->>'adj')::numeric
  from jsonb_array_elements(v_apps) y;

  payment_id := v_pay; entry_no := v_no; warnings := v_warn;
  return next;
end $function$;

CREATE OR REPLACE FUNCTION erp.post_refund(p jsonb)
 RETURNS TABLE(payment_id uuid, entry_no integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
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
  if upper(coalesce(nullif(btrim(p->>'currency_code'), ''), 'EUR')) <> 'EUR' then   -- 0167
    return query select * from erp.post_refund_fx(p);
    return;
  end if;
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
end $function$;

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

  -- 0167: si ese pago ajustó un anticipo y después se descontó o se devolvió, quitarlo dejaría el anticipo descuadrado
  if exists (select 1 from erp.payment_applications a where a.payment_id = v_p.id and a.unapplied_on is null and a.advance_adjustment <> 0
             and (select coalesce(sum(l.sign * l.amount), 0) from erp.invoice_lines l join erp.invoices f on f.id = l.invoice_id
                  where l.advance_invoice_id = a.invoice_id and f.created_at >= v_p.created_at)
               - (select coalesce(sum(l.amount), 0) from erp.invoice_lines l join erp.invoices c on c.id = l.invoice_id
                  where c.corrected_invoice_id = a.invoice_id and c.created_at >= v_p.created_at) <> 0) then
    raise exception 'The advance of this payment is already deducted: give it back first with a credit memo';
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
end $function$;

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
  v_cause     text := nullif(p->>'correction_cause', '');     -- 0161: rectificativa recibida
  v_received  date := nullif(p->>'received_on', '')::date;
  v_adv_for   text;                                            -- 0163
begin
  -- 0158 · v1.21.3: una emitida se contabiliza en la fecha de la operación, así su impuesto cae en ese periodo
  p := erp.operation_invoice_payload(p);
  if v_operation is not null then v_posting := v_operation; end if;
  -- 0130 · v0.91.0: en divisa, cada línea se pasa a euros al tipo del día (importe en divisa / tipo, al céntimo) y desde
  -- ahí todo sigue igual: el IGIC o el IVA se calcula sobre la base en euros. En euros no cambia nada (tipo 1).
  -- 0137 · v0.98.0: con parte vinculada, las líneas van a valor razonable y la diferencia a reservas (113)
  p := erp.related_invoice_payload(p);
  if p ? 'related_price' then perform erp.related_account(v_company); end if;
  -- 0159: cada anticipo que se descuenta queda reservado hasta acabar. Dos facturas a la vez no pueden gastar el mismo saldo
  -- 0167: antes de pasar la divisa a euros, que ya reparte lo que queda del anticipo
  perform pg_advisory_xact_lock(hashtext('advance/' || q.id)) from (
    select distinct x->>'advance_invoice_id' as id from jsonb_array_elements(coalesce(p->'lines', '[]'::jsonb)) x
    where nullif(x->>'advance_invoice_id', '') is not null
    union select v_corr::text where v_corr is not null   -- 0160: y el que se rectifica
    order by 1) q;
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

  if (v_cause is not null or v_received is not null) and (v_type <> 'purchase' or v_kind <> 'credit_memo') then   -- 0161
    raise exception 'Only a received credit memo has a cause and a reception date';
  end if;
  if v_received < v_date then
    raise exception 'A credit memo cannot be received before its own date';
  end if;
  if v_cause is not null and v_cause not in ('return_discount', 'bad_debt', 'law_error', 'insolvency', 'other') then
    raise exception 'Invalid cause of the credit memo: %', v_cause;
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
           'deductible_amount', x.deductible_amount, 'advance_cost', x.advance_cost))   -- 0162
    into v_taxes
  from (
    select e.tax_code, max(e.tax_base) as tax_base,
           coalesce(sum(e.sgn) filter (where e.line_role in ('tax', 'tax_nd')), 0) as tax_amount,
           coalesce(sum(e.sgn) filter (where e.line_role in ('surcharge', 'surcharge_nd')), 0) as surcharge,
           coalesce(sum(e.sgn) filter (where e.line_role = 'tax'), 0) as deductible_amount,
           coalesce(sum(e.sgn) filter (where e.line_role = 'advance_cost'), 0) as advance_cost,
           not bool_or(e.line_role in ('tax_nd', 'surcharge_nd')) as deductible,
           bool_or(e.line_role = 'tax_rc') as rc
    from (select e.*, case when (v_type = 'purchase') = (e.debit > 0) then e.debit + e.credit else -(e.debit + e.credit) end as sgn
          from jsonb_to_recordset(v_lines) as e(tax_code text, tax_base numeric, debit numeric, credit numeric, line_role text)
          where e.line_role in ('tax', 'tax_exempt', 'tax_nd', 'tax_rc', 'surcharge', 'surcharge_nd', 'advance_cost')) e
    group by e.tax_code) x;
  -- 0163: lo que espera a la entrega sale de la base del anticipo y entra en la de la factura final. El total de cada una no cambia
  v_adv_for := erp.invoice_advance_for(p);
  select jsonb_agg(x.o || jsonb_build_object('moved_base', m.moved, 'tax_base', (x.o->>'tax_base')::numeric - m.moved)) into v_taxes
  from jsonb_array_elements(v_taxes) x(o)
  cross join lateral (select coalesce(-sum(e.sign * e.amount), 0) as moved from jsonb_to_recordset(v_lines) as e(src_line int, tax_code text, sign int, amount numeric, line_role text)
                      where e.line_role = 'base' and e.tax_code = x.o->>'tax_code'
                        and erp.eu_line_waits(p, (select tc.rate_category from erp.tax_codes tc where tc.code = e.tax_code), nullif(p->'lines'->(e.src_line - 1)->>'advance_invoice_id', '')::uuid)) m;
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
                            contract_id, retention_pct, retention_amount, retention_due_date, outlay_amount, operation_date,
                            correction_cause, received_on, advance_for)   -- 0134, 0135, 0158, 0161 y 0163
  values (v_company, v_fy.id, v_type, v_kind, v_no, v_ext, v_partner.id, v_date, v_posting,
          coalesce(v_desc, ''), v_corr, v_corr_ref, v_base, v_tax, v_base + v_tax + v_surcharge, v_entry,
          case when v_wh_amt is not null then v_wh_code end, v_wh_base, coalesce(v_wh_amt, 0), v_surcharge,
          erp.invoice_is_advance(p),   -- 0103: factura de anticipo
          v_cur, v_rate, v_rate, v_base_fc,   -- 0130: divisa, tipo inicial, tipo en libros y total en divisa
          nullif(p->>'contract_id', '')::uuid, case when v_ret is not null then (p->>'retention_pct')::numeric end, coalesce(v_ret, 0),   -- 0134
          case when v_ret is not null then (p->>'retention_due_date')::date end, coalesce(v_outlay, 0), v_operation,
          v_cause, v_received, v_adv_for)
  returning id into v_inv;

  -- 0162: los impuestos van antes que las líneas, porque el coste de un activo necesita su parte no deducible
  insert into erp.invoice_tax_lines (invoice_id, company_id, tax_code, tax_base, tax_amount, surcharge_amount, deductible,
                                     deductible_amount, advance_cost, moved_base)
  select v_inv, v_company, x.tax_code, x.tax_base, x.tax_amount, x.surcharge_amount, x.deductible,
         case when v_type = 'purchase' then x.deductible_amount else 0 end, x.advance_cost, x.moved_base
  from jsonb_to_recordset(v_taxes) as x(tax_code text, tax_base numeric, tax_amount numeric, surcharge_amount numeric,
                                        deductible boolean, deductible_amount numeric, advance_cost numeric, moved_base numeric);

  insert into erp.invoice_lines (invoice_id, company_id, line_no, gl_account_id, description, amount, tax_code, sign,
                                 advance_invoice_id, material_id, quantity, product_id, corrected_line_no, credited_asset, amount_fc)   -- 0165 y 0167
  select v_inv, v_company, e.src_line, e.gl_account_id, e.description, e.amount, e.tax_code, e.sign,
         case when erp.invoice_is_advance(p) then null   -- 0105 · SEG-34: la factura de anticipo no descuenta nada
              else nullif(p->'lines'->(e.src_line - 1)->>'advance_invoice_id', '')::uuid end,   -- 0103: la línea que descuenta un anticipo
         (select m.id from erp.materials m where m.company_id = v_company
           and m.code = upper(btrim(p->'lines'->(e.src_line - 1)->>'material'))),   -- 0120: material del almacén
         nullif(p->'lines'->(e.src_line - 1)->>'quantity', '')::numeric,
         (select cp.id from erp.cost_products cp where cp.company_id = v_company
           and cp.code = upper(btrim(p->'lines'->(e.src_line - 1)->>'product'))),   -- 0125: producto vendido (cajas)
         case when v_kind = 'credit_memo' then nullif(p->'lines'->(e.src_line - 1)->>'corrected_line_no', '')::int end,   -- 0165: qué línea y qué bien corrige
         case when v_kind = 'credit_memo' then nullif(p->'lines'->(e.src_line - 1)->>'credited_asset', '')::uuid end,
         case when v_cur <> 'EUR' then nullif(p->'lines'->(e.src_line - 1)->>'amount_fc', '')::numeric end
  from jsonb_to_recordset(v_lines) as e(src_line int, gl_account_id uuid, description text, amount numeric,
                                        tax_code text, sign int, line_role text)
  where e.line_role = 'base';

  if v_ret is not null then perform erp.retention_register(v_inv); end if;   -- 0134
  if v_outlay > 0 then perform erp.outlay_register(v_inv); end if;   -- 0135
  if p ? 'related_price' then perform erp.related_register(v_inv, p); end if;   -- 0137
  -- 0120 · la factura de compra con material crea su entrada en el kárdex
  if exists (select 1 from jsonb_array_elements(coalesce(p->'lines', '[]')) x where nullif(btrim(x->>'material'), '') is not null) then
    perform erp.stock_invoice_lines(v_inv, p);
  end if;
  if v_type = 'purchase' and v_kind = 'credit_memo' then perform erp.stock_credit_guard(v_inv); end if;   -- 0166
  -- 0125 · la factura emitida con producto guarda las cajas vendidas (el pronóstico las lee)
  if exists (select 1 from jsonb_array_elements(coalesce(p->'lines', '[]')) x where nullif(btrim(x->>'product'), '') is not null) then
    perform erp.invoice_product_check(v_inv, p);
  end if;
  if v_kind = 'credit_memo' and v_cur <> 'EUR' then perform erp.fx_credit_difference(v_inv); end if;   -- 0167
  perform set_config('erp.invoice_engine', 'off', true);

  return query select v_inv, v_no, v_entry_no;
exception
  when unique_violation then
    raise exception 'Invoice % of % is already registered', coalesce(v_ext, v_no), v_partner.name;
end $function$;

CREATE OR REPLACE FUNCTION erp.run_audit_checks(p_company uuid, p_year integer, p_to_date date DEFAULT NULL::date)
 RETURNS TABLE(code text, sort integer, area text, status text, title text, title_en text, why text, why_en text, fix text, fix_en text, screen text, book numeric, ledger numeric, difference numeric, items integer, details jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_to     date := coalesce(p_to_date, (select f.ending_date from erp.fiscal_years f where f.company_id = p_company and f.year = p_year));
  v_type   text := (select case c.tax_territory when 'canary_islands' then 'IGIC' else 'VAT' end from erp.companies c where c.id = p_company);
  r        record;
  v_sev    text;
  v_prefix text;
  v_sign   int;
  v_err    boolean;
  v_book numeric; v_ledger numeric; v_items int; v_det jsonb;
  v_al     erp.audit_line[];   -- v0.52.3: los apuntes del ejercicio con su origen, calculados UNA vez para todas
  v_rules  jsonb;   -- v0.52.2: reglas de las cuentas controladas de la empresa
begin
  -- v0.52.3: el permiso, una vez (erp.can_report, como la seguridad fila a fila) y no en cada fila de cada consulta;
  -- todas las consultas de abajo filtran por la empresa
  if not erp.can_report(p_company) then return; end if;
  if v_type is null or v_to is null then return; end if;
  -- v0.52.4: solo los apuntes que usan las comprobaciones (cuentas 47, con impuesto y asientos manuales)
  select array_agg(x) into v_al from erp.audit_lines_checks(p_company, p_year, v_to) x;
  v_al := coalesce(v_al, '{}');     -- empresa o ejercicio que no existe (o no se puede ver)

  for r in select * from erp.audit_checks c order by c.sort loop
    v_book := null; v_ledger := null; v_items := 0; v_det := '[]'; v_sev := r.severity;

    if r.code in ('vat_input', 'vat_output') then
      -- 472 al Debe (soportado) · 477 al Haber (repercutido); sin liquidación ni prorrata
      v_prefix := case r.code when 'vat_input' then '472' else '477' end;
      v_sign   := case r.code when 'vat_input' then 1 else -1 end;
      select coalesce(sum(v_sign * (a.debit - a.credit)) filter (where a.source = 'invoice'), 0),
             coalesce(sum(v_sign * (a.debit - a.credit)), 0)
      into v_book, v_ledger
      from unnest(v_al) a
      where a.account_no like v_prefix || '%' and a.source not in ('settlement', 'pro_rata');
      -- Detalle: asientos manuales o importados (cada uno junto con su contraasiento: si se anularon, no salen)
      with g as (
        select a.k, a.source, min(a.account_no) as account_no, sum(v_sign * (a.debit - a.credit)) as amount
        from unnest(v_al) a
        where a.account_no like v_prefix || '%' and a.source in ('manual', 'import')
        group by a.k, a.source having sum(a.debit - a.credit) <> 0
      ), n as (
        select g.*, e.entry_no, e.posting_date, row_number() over (order by e.posting_date, e.entry_no) as rn
        from g join erp.journal_entries e on e.id = g.k
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.k, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'source', n.source, 'account_no', n.account_no, 'amount', n.amount)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'tax_quota' then
      -- v0.33.1: apuntes manuales o importados en 472 / 477 con base y tipo, cuya cuota no es base × tipo
      --   (tolerancia de 1 céntimo por redondeo; un asiento ya anulado no cuenta)
      with x as (
        select e.id as entry_id, e.entry_no, e.posting_date,
               case when e.import_batch_id is not null then 'import' else 'manual' end as source,
               g.account_no, l.tax_code, c.rate_pct, l.tax_base,
               abs(l.debit - l.credit) as amount, round(abs(l.tax_base) * c.rate_pct / 100, 2) as expected
        from erp.journal_lines l
        join erp.journal_entries e on e.id = l.entry_id
        join erp.fiscal_years fy on fy.id = e.fiscal_year_id
        join erp.gl_accounts g on g.id = l.gl_account_id
        join erp.tax_codes c on c.code = l.tax_code
        where e.company_id = p_company and fy.year = p_year and e.status = 'posted' and e.entry_type = 'normal'
          and l.company_id = p_company and g.company_id = p_company and fy.company_id = p_company   -- v0.52.3
          and e.posting_date <= v_to and e.reversal_of is null
          and not exists (select 1 from erp.journal_entries rv
                          where rv.reversal_of = e.id and rv.status = 'posted' and rv.posting_date <= v_to)
          and not exists (select 1 from erp.invoices i where i.entry_id = e.id)
          and (g.account_no like '472%' or g.account_no like '477%')
          and coalesce(l.tax_base, 0) <> 0
      ), n as (
        select x.*, row_number() over (order by x.posting_date, x.entry_no) as rn
        from x where abs(x.amount - x.expected) > 0.01
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.entry_id, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'source', n.source, 'account_no', n.account_no, 'tax_code', n.tax_code,
                                                   'rate_pct', n.rate_pct, 'tax_base', n.tax_base,
                                                   'amount', n.amount, 'expected', n.expected)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'withholdings' then
      -- Libro: retenciones practicadas en facturas recibidas (modelos 111 / 115)
      select coalesce(sum(w.withholding_amount), 0) into v_book
      from erp.v_withholding_register w
      where w.company_id = p_company and w.fiscal_year = p_year and w.side = 'withheld' and w.posting_date <= v_to;
      -- v0.38.0: más el IRPF de las nóminas (también va al modelo 111, casillas 01 a 03)
      v_book := v_book + coalesce((select sum(s.irpf) from erp.payslips s
                                   join erp.payroll_runs pr on pr.id = s.run_id
                                   join erp.journal_entries je on je.id = pr.entry_id
                                   join erp.fiscal_years f on f.id = je.fiscal_year_id
                                   where pr.company_id = p_company and pr.status = 'posted' and f.year = p_year and pr.period <= v_to), 0);
      -- Contabilidad: asientos que ABONAN la 4751 (las retenciones). Los que la cargan son el ingreso en Hacienda.
      -- Un contraasiento va con su original (por eso se agrupa por k y el signo es el del original).
      with g as (
        select a.k, a.source, min(a.account_no) as account_no, sum(a.credit - a.debit) as amount,
               (select sum(l.credit - l.debit) from erp.journal_lines l join erp.gl_accounts ga on ga.id = l.gl_account_id
                where l.entry_id = a.k and ga.account_no like '4751%' and ga.account_no not like '47512%') as original
        from unnest(v_al) a
        where a.account_no like '4751%' and a.account_no not like '47512%'   -- v0.42.0: la 47512 (dividendos) va al modelo 123
        group by a.k, a.source
      ), n as (
        select g.*, e.entry_no, e.posting_date,
               row_number() over (order by e.posting_date, e.entry_no) as rn
        from g join erp.journal_entries e on e.id = g.k
        where g.original > 0
      )
      select coalesce(sum(n.amount), 0),
             count(*) filter (where n.source in ('manual', 'import') and n.amount <> 0)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.k, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'source', n.source, 'account_no', n.account_no, 'amount', n.amount)
                                order by n.rn) filter (where n.source in ('manual', 'import') and n.amount <> 0), '[]')
      into v_ledger, v_items, v_det
      from n;

    elsif r.code = 'tax_forms_settlements' then
      -- v0.39.0 · el resultado de cada modelo trimestral (303 / 420, desde el libro registro) frente a su liquidación
      --   contabilizada (desde la contabilidad): un trimestre liquidado aceptando una diferencia
      with q as (
        select g.q, erp.quarter_end(p_year, g.q) as q_end,
               (select b.amount from erp.tax_form_boxes(p_company, p_year, g.q) b where b.box = case v_type when 'VAT' then '46' else '41' end) as form_result,
               (select s.output_tax - s.input_tax from erp.tax_settlements s where s.company_id = p_company and s.tax_type = v_type
                  and s.year = p_year and s.quarter = g.q and s.status = 'posted') as settled
        from generate_series(1, 4) g(q)
        where erp.quarter_end(p_year, g.q) <= v_to
      ), n as (   -- solo los trimestres liquidados (los que faltan por liquidar los avisa el asistente de cierre)
        select q.*, row_number() over (order by q.q) as rn from q
        where q.settled is not null and q.settled <> q.form_result
      )
      select (select coalesce(sum(form_result), 0) from q where settled is not null), (select coalesce(sum(settled), 0) from q), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('quarter', n.q, 'form', case v_type when 'VAT' then '303' else '420' end,
                                                   'form_result', n.form_result, 'settled', n.settled, 'amount', coalesce(n.settled, 0) - n.form_result)
                                order by n.rn), '[]')
      into v_book, v_ledger, v_items, v_det
      from n;

    elsif r.code = 'form347_missing_vat' then
      -- v0.39.0 · terceros que hay que declarar en el 347 (más de 3.005,06 € en el año) y no tienen NIF
      with n as (select f.*, row_number() over (order by f.partner_name) as rn from erp.form_347(p_company, p_year) f where f.missing_vat_no)
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('partner_id', n.partner_id, 'partner_name', n.partner_name, 'op_key', n.op_key,
                                                   'amount', n.total) order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'sources_review' then
      -- v0.39.0 · fuentes oficiales sin revisar en más de un año (las normas y las instrucciones cambian)
      with n as (select s.*, row_number() over (order by s.checked, s.key) as rn from erp.sources s where s.checked < current_date - interval '1 year')
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('key', n.key, 'name', n.title, 'issuer', n.issuer, 'checked', n.checked) order by n.rn), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'partners' then
      with x as (
        select 'purchase' as t, a.* from erp.aging(p_company, 'purchase', v_to) a
        union all
        select 'sale', a.* from erp.aging(p_company, 'sale', v_to) a
      ), d as (
        select x.*, row_number() over (order by abs(x.account_balance - x.total) desc, x.partner_name) as rn
        from x where x.account_balance <> x.total
      )
      select coalesce(sum(d.total), 0), coalesce(sum(d.account_balance), 0), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('partner_id', d.partner_id, 'partner_name', d.partner_name,
                                                   'account_no', d.partner_account_no, 'invoice_type', d.t,
                                                   'pending', d.total, 'balance', d.account_balance,
                                                   'amount', d.account_balance - d.total)
                                order by d.rn) filter (where d.rn <= 50), '[]')
      into v_book, v_ledger, v_items, v_det
      from d;

    elsif r.code = 'anomalies' then
      select count(*)::int, bool_or(b.severity = 'error'),
             coalesce(jsonb_agg(jsonb_build_object('account_no', b.account_no, 'account_name', b.name, 'expected', b.expected,
                                                   'amount', b.balance, 'reclass_to', b.reclass_to, 'severity', b.severity,
                                                   'note', b.note, 'note_en', b.note_en)), '[]')
      into v_items, v_err, v_det
      from erp.balance_anomalies(p_company, p_year, null, v_to) b;
      if v_err then v_sev := 'error'; end if;
      v_det := coalesce((select jsonb_agg(j.d) from jsonb_array_elements(v_det) with ordinality j(d, n) where j.n <= 50), '[]');

    elsif r.code = 'tax_territory' then
      with g as (
        select a.k, a.source, min(a.account_no) as account_no, min(a.tax_code) as tax_code, sum(a.debit - a.credit) as amount
        from unnest(v_al) a join erp.tax_codes c on c.code = a.tax_code
        where c.tax_type <> v_type
        group by a.k, a.source
        having count(*) filter (where a.entry_id = a.k) > count(*) filter (where a.entry_id <> a.k)  -- sin anular
      ), n as (
        select g.*, e.entry_no, e.posting_date, row_number() over (order by e.posting_date, e.entry_no) as rn
        from g join erp.journal_entries e on e.id = g.k
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.k, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'source', n.source, 'account_no', n.account_no, 'tax_code', n.tax_code,
                                                   'amount', n.amount)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'controlled' then
      -- Manuales sin anular que tocan una cuenta controlada; no cuentan los vinculados a un pago (ya están conciliados)
      -- v0.52.2: en bloque (antes, erp.entry_controlled_lines asiento por asiento: 20 s con muchos asientos manuales).
      -- Las reglas de las cuentas de la empresa, en un mapa { cuenta: { modules, side } } (una búsqueda por cuenta), y
      -- cada asiento se queda con su primera línea (por su orden) que toca una cuenta controlada por el lado que controla.
      select coalesce(jsonb_object_agg(d.account_no, jsonb_build_object('modules', to_jsonb(x.modules), 'side', x.side)), '{}')
      into v_rules
      from (select g.account_no from erp.gl_accounts g where g.company_id = p_company) d
      cross join lateral erp.control_rule_for(d.account_no) x
      where x.account_prefix is not null and cardinality(x.modules) > 0;

      with m as (
        select distinct a.entry_id, a.entry_no, a.posting_date
        from unnest(v_al) a
        where a.source = 'manual' and a.entry_id = a.k
      ), hit as (
        select distinct on (m.entry_id) m.entry_id, m.entry_no, m.posting_date, g.account_no,
               v_rules -> g.account_no -> 'modules' as modules
        from m
        join erp.journal_lines l on l.entry_id = m.entry_id
        join erp.gl_accounts g on g.id = l.gl_account_id
        where v_rules ? g.account_no
          and (v_rules -> g.account_no ->> 'side' = 'both'
               or (v_rules -> g.account_no ->> 'side' = 'debit'  and coalesce(l.debit, 0) > 0)
               or (v_rules -> g.account_no ->> 'side' = 'credit' and coalesce(l.credit, 0) > 0))
          and not exists (select 1 from erp.journal_entries x
                          where x.reversal_of = m.entry_id and x.status = 'posted' and x.posting_date <= v_to)
          and not exists (select 1 from erp.payments py where py.entry_id = m.entry_id and py.linked and py.cancelled_on is null)
        order by m.entry_id, l.line_no
      ), n as (
        select hit.*, row_number() over (order by hit.posting_date, hit.entry_no) as rn from hit
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('entry_id', n.entry_id, 'entry_no', n.entry_no, 'posting_date', n.posting_date,
                                                   'account_no', n.account_no, 'modules', n.modules)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'assets_ledger' then
      -- v0.35.0 · cada cuenta de inmovilizado (coste de los activos en uso) y de amortización acumulada (lo amortizado)
      --   frente a su saldo contable a la fecha (sin terrenos 210 / 220, que no tienen ficha amortizable)
      with f as (
        select a.asset_account_id as acc, sum(a.cost) as book from erp.fixed_assets a
        where a.company_id = p_company and (a.status = 'active' or a.disposal_date > v_to) and a.acquisition_date <= v_to
        group by 1
        union all
        select a.depreciation_account_id, -sum(d.amount) from erp.fixed_assets a
        join erp.asset_depreciations d on d.asset_id = a.id and d.period_end <= v_to
        where a.company_id = p_company and (a.status = 'active' or a.disposal_date > v_to)
        group by 1
        union all
        -- v0.37.0 · el deterioro (29x) frente al deterioro neto de las fichas
        select (select jl.gl_account_id from erp.journal_lines jl join erp.gl_accounts g2 on g2.id = jl.gl_account_id
                where jl.entry_id = ev.entry_id and g2.account_no like '29%' limit 1),
               -sum(case ev.kind when 'impairment' then ev.amount else -ev.amount end)
        from erp.asset_events ev join erp.fixed_assets a on a.id = ev.asset_id
        where ev.company_id = p_company and ev.kind in ('impairment', 'reversal') and ev.event_date <= v_to
          and (a.status = 'active' or a.disposal_date > v_to)
        group by 1
      ), l as (
        -- saldo acumulado a la fecha: todos los ejercicios, sin los asientos de cierre ni las aperturas del propio ERP
        -- (repetirían saldos); una apertura IMPORTADA sí cuenta
        select g.id as acc, sum(jl.debit - jl.credit) as ledger
        from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
        join erp.gl_accounts g on g.id = jl.gl_account_id
        where e.company_id = p_company and e.status = 'posted' and e.posting_date <= v_to and e.entry_type <> 'closing'
          and jl.company_id = p_company and g.company_id = p_company   -- v0.52.3: solo las cuentas y apuntes de la empresa
          and not exists (select 1 from erp.year_closings yc where yc.opening_entry_id = e.id)
          and (left(g.account_no, 2) in ('20', '21', '22', '28') or left(g.account_no, 3) in ('290', '291', '292'))
          and left(g.account_no, 3) not in ('210', '220')
        group by 1
      ), x as (
        select coalesce(f.acc, l.acc) as acc, coalesce(sum(f.book), 0) as book, coalesce(max(l.ledger), 0) as ledger
        from f full join l on l.acc = f.acc group by coalesce(f.acc, l.acc)
      ), n as (
        select g.account_no, g.name, x.book, x.ledger, row_number() over (order by g.account_no) as rn
        from x join erp.gl_accounts g on g.id = x.acc where x.book <> x.ledger
      )
      select coalesce(sum(n.book), 0), coalesce(sum(n.ledger), 0), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('account_no', n.account_no, 'account_name', n.name, 'book', n.book,
                                                   'balance', n.ledger, 'amount', n.ledger - n.book) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_book, v_ledger, v_items, v_det
      from n;

    elsif r.code = 'assets_pending' then
      -- v0.35.0 · activos con amortización pendiente hasta el último fin de mes de la fecha de corte
      -- (último fin de mes: la propia fecha si es fin de mes; si no, el del mes anterior)
      with c as (select (date_trunc('month', v_to + 1) - interval '1 day')::date as cut),
      p as (
        select a.id, a.code, a.name, a.start_date,
               erp.asset_depr_at(a.id, c.cut) - erp.asset_posted(a.id) as pending,
               (select max(d.period_end) from erp.asset_depreciations d where d.asset_id = a.id) as last_period
        from erp.fixed_assets a cross join c
        where a.company_id = p_company and a.status = 'active'
      ), n as (select p.*, row_number() over (order by p.code) as rn from p where p.pending > 0)
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('asset_id', n.id, 'code', n.code, 'name', n.name, 'amount', n.pending,
                                                   'last_period', n.last_period) order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'adjustments_ledger' then
      -- v0.36.0 · 480 / 485 / 4009 / 4309 frente a las periodificaciones vivas y 490 frente a los deterioros vivos, a la fecha
      --   (viva: contabilizada hasta la fecha y aún sin revertir, aplicar ni anular a esa fecha)
      with f as (
        select a.balance_account_id as acc,
               sum(case when a.kind in ('prepaid_expense', 'accrued_income') then a.amount else -a.amount end) as book
        from erp.accruals a
        where a.company_id = p_company and a.cutoff_date <= v_to
          and (a.reversal_date is null or a.reversal_date > v_to)
          and (a.cancel_entry_id is null or (select ce.posting_date from erp.journal_entries ce where ce.id = a.cancel_entry_id) > v_to)
        group by 1
        union all
        select (select g.id from erp.gl_accounts g join erp.journal_lines jl on jl.gl_account_id = g.id
                where jl.entry_id = i.entry_id and g.account_no like '490%' limit 1), -sum(i.amount)
        from erp.receivable_impairments i
        where i.company_id = p_company and i.impair_date <= v_to
          and (i.end_date is null or i.end_date > v_to)
          and (i.cancel_entry_id is null or (select ce.posting_date from erp.journal_entries ce where ce.id = i.cancel_entry_id) > v_to)
        group by 1
        union all
        -- 0134 · v0.95.0: lo pendiente de certificar de cada contrato (ingreso apuntado − certificado + lo que ya está en el pasivo)
        select k.asset_account_id, coalesce(cm.income, 0) + greatest(-coalesce(cm.balance, 0), 0)
               - coalesce((select sum(il.amount * il.sign) from erp.invoices ci join erp.invoice_lines il on il.invoice_id = ci.id and il.gl_account_id = k.asset_account_id
                           where ci.contract_id = k.id and ci.invoice_type = 'sale' and ci.posting_date <= v_to), 0)
        from erp.contracts k left join lateral (select m.income, m.balance from erp.contract_months m where m.contract_id = k.id
          and (make_date(m.year, m.month, 1) + interval '1 month')::date - 1 <= v_to order by m.year desc, m.month desc limit 1) cm on true
        where k.company_id = p_company
        union all
        -- 0137 · v0.98.0: lo corregido de otro año en esas cuentas, menos lo ya imputado
        select pa.account_id, pa.gross - sign(pa.gross) * coalesce((select sum(r2.amount) from erp.prior_period_releases r2 join erp.journal_entries e2 on e2.id = r2.entry_id
               where r2.adjustment_id = pa.id and e2.posting_date <= v_to), 0)
        from erp.prior_period_adjustments pa join erp.gl_accounts pg on pg.id = pa.account_id
        where pa.company_id = p_company and pa.status = 'active' and pa.adjustment_date <= v_to and pg.account_no ~ '^(480|485|4009|4309|490)'
        union all
        -- 0135 · v0.96.0: el trabajo hecho y sin facturar de cada trabajo por horas (lo apuntado − lo que ya salió en sus facturas)
        select sj.asset_account_id,
               coalesce((select sum(jm.move) from erp.job_months jm where jm.job_id = sj.id and (make_date(jm.year, jm.month, 1) + interval '1 month')::date - 1 <= v_to), 0)
               - coalesce((select sum(jb.wip_amount) from erp.job_bills jb where jb.job_id = sj.id and jb.bill_date <= v_to), 0)
        from erp.service_jobs sj where sj.company_id = p_company and sj.kind = 'hourly'
      ), l as (
        -- saldo acumulado a la fecha (todos los ejercicios, sin cierres ni aperturas del propio ERP), como assets_ledger
        select g.id as acc, sum(jl.debit - jl.credit) as ledger
        from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
        join erp.gl_accounts g on g.id = jl.gl_account_id
        where e.company_id = p_company and e.status = 'posted' and e.posting_date <= v_to and e.entry_type <> 'closing'
          and jl.company_id = p_company and g.company_id = p_company   -- v0.52.3: solo las cuentas y apuntes de la empresa
          and not exists (select 1 from erp.year_closings yc where yc.opening_entry_id = e.id)
          and (g.account_no like '480%' or g.account_no like '485%' or g.account_no like '4009%'
               or g.account_no like '4309%' or g.account_no like '490%')
        group by 1
      ), x as (
        select coalesce(f.acc, l.acc) as acc, coalesce(sum(f.book), 0) as book, coalesce(max(l.ledger), 0) as ledger
        from f full join l on l.acc = f.acc group by coalesce(f.acc, l.acc)
      ), n as (
        select g.account_no, g.name, x.book, x.ledger, row_number() over (order by g.account_no) as rn
        from x join erp.gl_accounts g on g.id = x.acc where x.book <> x.ledger
      )
      select coalesce(sum(n.book), 0), coalesce(sum(n.ledger), 0), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('account_no', n.account_no, 'account_name', n.name, 'book', n.book,
                                                   'balance', n.ledger, 'amount', n.ledger - n.book) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_book, v_ledger, v_items, v_det
      from n;

    elsif r.code = 'accruals_unreversed' then
      -- v0.36.0 · periodificaciones de un ejercicio anterior que siguen sin revertir en este
      with fy as (select f.starting_date from erp.fiscal_years f where f.company_id = p_company and f.year = p_year),
      n as (
        select a.id, a.code, a.description, a.cutoff_date, a.amount, row_number() over (order by a.code) as rn
        from erp.accruals a cross join fy
        where a.company_id = p_company and a.status = 'active' and a.cutoff_date < fy.starting_date and fy.starting_date <= v_to
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('accrual_id', n.id, 'code', n.code, 'name', n.description,
                                                   'cutoff_date', n.cutoff_date, 'amount', n.amount) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code in ('provisions_ledger', 'inventory_ledger', 'payroll_ledger', 'financing_ledger', 'grants_ledger', 'advances_ledger') then
      -- v0.37.0 · las cuentas de provisiones (141 / 142 / 5291 / 5292 / 499, y la 5293 de antes de la v1.21.1) y de existencias (30-36 / 39) frente a lo
      --   que han contabilizado sus módulos: la diferencia es un asiento manual o un saldo importado sin su ficha
      with lm as (
        select g.id as acc, sum(jl.debit - jl.credit) as amount,
               -- 0165: en una cuota, la deuda que devuelve es la del cuadro, diga lo que diga el asiento
               case when r.code = 'financing_ledger' then (select sum(case when g.id = lo.short_account_id then lv.short_part else 0 end + case when g.id = lo.long_account_id then lv.long_part else 0 end)
                 from erp.loan_events lv join erp.loans lo on lo.id = lv.loan_id where lv.entry_id = e.id and lv.status = 'posted' and lv.kind = 'payment' and g.id in (lo.short_account_id, lo.long_account_id)) end as plan,
               bool_or(exists (select 1 from erp.provision_movements pm where pm.entry_id = e.id)
                       or exists (select 1 from erp.inventory_counts ic where ic.entry_id = e.id and ic.status = 'posted')
                       -- 0166: los cierres de almacén, costes y pedidos, y el consumo interno de cocina
                       or exists (select 1 from erp.stock_months sm where sm.entry_id = e.id)
                       or exists (select 1 from erp.cost_months cm where e.id in (cm.close_entry_id, cm.wip_entry_id))
                       or exists (select 1 from erp.order_months om where om.entry_id = e.id)
                       or exists (select 1 from erp.internal_consumptions ic2 where ic2.entry_id = e.id)
                       -- v0.38.0: la nómina y sus pagos
                       or exists (select 1 from erp.payroll_runs pr where e.id in (pr.entry_id, pr.net_payment_entry_id, pr.ss_payment_entry_id))
                       -- v0.43.0: los préstamos y el leasing (también la factura de la cuota)
                       or exists (select 1 from erp.loan_events le where le.entry_id = e.id and le.status = 'posted')
                       -- v0.44.0: las subvenciones, y la regularización de los grupos 8 y 9 contra la 130 del cierre
                       or exists (select 1 from erp.grant_events ge where ge.entry_id = e.id and ge.status = 'posted')
                       or e.entry_type = 'closing_pl'
                       -- v0.62.0: las facturas de anticipo y las que lo descuentan (438 / 407)
                       or exists (select 1 from erp.invoices iv where iv.entry_id = e.id
                                  and (iv.is_advance or exists (select 1 from erp.invoice_lines il
                                                                where il.invoice_id = iv.id and il.advance_invoice_id is not null)))
                       -- 0167: el pago que ajusta un anticipo al tipo del banco
                       or exists (select 1 from erp.payments ap join erp.payment_applications aa on aa.payment_id = ap.id and aa.advance_adjustment <> 0 where ap.entry_id = e.id)
                       -- v0.93.0: los depósitos de las estancias (cobro, aplicación en la factura y no-show)
                       or exists (select 1 from erp.stays st where e.id in (st.deposit_entry_id, st.no_show_entry_id, st.cancel_entry_id))
                       or exists (select 1 from erp.stays st join erp.payments sp on sp.id = st.applied_payment_id where sp.entry_id = e.id)
                       -- v0.94.0: la factura de salida que descuenta un depósito, las devoluciones y su ajuste de fin de mes
                       or exists (select 1 from erp.stays st join erp.invoices si on si.id = st.invoice_id where si.entry_id = e.id and st.deposit > 0)
                       or exists (select 1 from erp.goods_counts gc where e.id in (gc.entry_id, gc.undo_entry_id))
                       or exists (select 1 from erp.sales_returns sr where e.id in (sr.entry_id, sr.stock_entry_id))
                       or exists (select 1 from erp.return_months rm where e.id = any (rm.entry_ids))
                       -- v0.98.0: el cambio de método del almacén (31) y las correcciones de otro año
                       or exists (select 1 from erp.prior_period_adjustments pa where pa.entry_id in (e.id, e.reversal_of))
                       -- v0.95.0: el grado de avance de los contratos (4999 y 4994)
                       or exists (select 1 from erp.contract_months cm where e.id = any (cm.entry_ids))) as module
        from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
        join erp.gl_accounts g on g.id = jl.gl_account_id
        where e.company_id = p_company and e.status = 'posted' and e.posting_date <= v_to and e.entry_type <> 'closing'
          and jl.company_id = p_company and g.company_id = p_company   -- v0.52.3: solo las cuentas y apuntes de la empresa
          and not exists (select 1 from erp.year_closings yc where yc.opening_entry_id = e.id)
          and case r.code when 'provisions_ledger' then g.account_no ~ '^(141|142|5291|5292|5293|499)'
                          when 'payroll_ledger' then g.account_no ~ '^(465|476)'   -- v0.38.0
                          when 'financing_ledger' then g.account_no ~ '^(170|171|174|520|521|524|527|528)'   -- v0.43.0
                          when 'grants_ledger' then g.account_no ~ '^(13[0-2]|172|522|4708|8|9)'   -- v0.44.0
                          when 'advances_ledger' then g.account_no ~ '^(407|438|239|209)'   -- v0.62.0 · 0105: AF-51
                          else g.account_no ~ '^3[0-6]|^39' end
          -- un movimiento anulado y su contraasiento se compensan: ninguno de los dos cuenta como del módulo
          and not (e.reversal_of is not null or e.reversed_by is not null)
        group by g.id, e.id
      ), x as (
        select coalesce(lm.acc, k.acc) as acc, coalesce(k.book, lm.book, 0) as book, coalesce(lm.ledger, 0) as ledger
        from (select acc, coalesce(sum(coalesce(plan, amount)) filter (where module), 0) as book, sum(amount) as ledger from lm group by acc) lm
        -- 0166: con el almacén activo, la 31 y la 32 se comparan con el valor del kárdex al último mes cerrado
        full join (select b.acc, b.book from erp.stock_kardex_balance(p_company, v_to) b where r.code = 'inventory_ledger') k on k.acc = lm.acc
      ), n as (
        select g.account_no, g.name, x.book, x.ledger, row_number() over (order by g.account_no) as rn
        from x join erp.gl_accounts g on g.id = x.acc where x.book <> x.ledger
      )
      select coalesce(sum(n.book), 0), coalesce(sum(n.ledger), 0), count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('account_no', n.account_no, 'account_name', n.name, 'book', n.book,
                                                   'balance', n.ledger, 'amount', n.ledger - n.book) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_book, v_ledger, v_items, v_det
      from n;

    elsif r.code = 'provisions_review' then
      -- v0.37.0 · al cierre, provisiones vivas sin revisar en el ejercicio (NRV 15.ª: se revisan en cada cierre)
      with fy as (select f.starting_date, f.ending_date from erp.fiscal_years f where f.company_id = p_company and f.year = p_year),
      n as (
        select pv.id, pv.code, pv.description, erp.provision_balance(pv.id) as balance,
               (select max(m.movement_date) from erp.provision_movements m where m.provision_id = pv.id) as last_date,
               row_number() over (order by pv.code) as rn
        from erp.provisions pv cross join fy
        where pv.company_id = p_company and pv.status = 'active' and v_to >= fy.ending_date
          and exists (select 1 from erp.provision_movements m where m.provision_id = pv.id and m.movement_date < fy.starting_date)
          and not exists (select 1 from erp.provision_movements m where m.provision_id = pv.id
                          and m.movement_date between fy.starting_date and fy.ending_date)
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('provision_id', n.id, 'code', n.code, 'name', n.description,
                                                   'amount', n.balance, 'last_date', n.last_date) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'bank_reconciliation' then
      -- 0105 · K5: un banco con movimientos en los dos últimos meses y sin conciliación cerrada en ese tiempo
      with n as (
        select g.account_no, g.name,
               (select max(s.period_to) from erp.bank_statements s where s.gl_account_id = g.id and s.status = 'closed') as last_rec,
               row_number() over (order by g.account_no) as rn
        from erp.cash_accounts ca join erp.gl_accounts g on g.id = ca.gl_account_id
        where ca.company_id = p_company and ca.kind = 'bank' and ca.active
          and exists (select 1 from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
                      where jl.gl_account_id = g.id and e.status = 'posted' and e.posting_date between v_to - 60 and v_to
                        and e.entry_type not in ('closing', 'closing_pl'))
          and coalesce((select max(s.period_to) from erp.bank_statements s where s.gl_account_id = g.id and s.status = 'closed'),
                       '-infinity'::date) < v_to - 60
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('account_no', n.account_no, 'account_name', n.name, 'last_date', n.last_rec)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'bills_overdue' then
      -- 0107 · efectos vencidos (a la fecha) que siguen en cartera, en el banco, descontados o cedidos
      with n as (
        select b.bill_no, b.instrument, b.status, b.due_date, b.amount, bp.name as partner_name,
               row_number() over (order by b.due_date, b.bill_no) as rn
        from erp.bills b join erp.business_partners bp on bp.id = b.partner_id
        where b.company_id = p_company and b.status in ('portfolio', 'collection', 'discounted', 'factored')
          and b.due_date < v_to and b.issue_date <= v_to
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('bill_no', n.bill_no, 'instrument', n.instrument, 'status', n.status,
                                                   'due_date', n.due_date, 'partner_name', n.partner_name, 'amount', n.amount)
                                order by n.rn) filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;

    elsif r.code = 'impairments_collected' then
      -- v0.36.0 · deterioro individual vivo de una factura que ya no tiene nada pendiente (cobrada o rectificada)
      with n as (
        select i.id, i.code, i.amount, o.invoice_no, o.partner_name, row_number() over (order by i.code) as rn
        from erp.receivable_impairments i
        join erp.open_items(p_company, v_to) o on o.invoice_id = i.invoice_id
        where i.company_id = p_company and i.method = 'individual' and i.status = 'active' and i.impair_date <= v_to
          and o.pending <= 0
      )
      select count(*)::int,
             coalesce(jsonb_agg(jsonb_build_object('impairment_id', n.id, 'code', n.code, 'invoice_no', n.invoice_no,
                                                   'partner_name', n.partner_name, 'amount', n.amount) order by n.rn)
                      filter (where n.rn <= 50), '[]')
      into v_items, v_det
      from n;
    end if;

    code := r.code; sort := r.sort; area := r.area;
    status := case when coalesce(v_ledger, 0) = coalesce(v_book, 0) and v_items = 0 then 'ok' else v_sev end;
    title := r.title; title_en := r.title_en; why := r.why; why_en := r.why_en; fix := r.fix; fix_en := r.fix_en;
    screen := r.screen; book := v_book; ledger := v_ledger;
    difference := case when v_book is null then null else v_ledger - v_book end;
    items := v_items; details := v_det;
    return next;
  end loop;
end $function$;

-- ---------- Préstamos y leasing, a una fecha ----------
drop function if exists erp.loan_position(uuid);
create or replace function erp.loan_position(p_loan uuid, p_date date default null) returns jsonb
language sql stable security definer set search_path = erp, public as $$
  select jsonb_build_object(
    'short', coalesce(sum(case kind when 'start' then short_part when 'reclassification' then amount when 'payment' then -short_part else 0 end), 0),
    'long',  coalesce(sum(case kind when 'start' then long_part when 'reclassification' then -amount when 'payment' then -long_part else 0 end), 0),
    'accrued', coalesce(sum(case kind when 'accrual' then amount when 'payment' then -accrued_used else 0 end), 0),
    'paid', coalesce(max(n) filter (where kind = 'payment'), 0))
  from erp.loan_events where loan_id = p_loan and status = 'posted' and (p_date is null or event_date <= p_date);
$$;

create or replace function erp.loan_short_target(p_loan uuid, p_date date) returns numeric
language sql stable security definer set search_path = erp, public as $$
  select coalesce(sum(s.reduction), 0) from erp.loan_schedule s
  where s.loan_id = p_loan and s.n > (erp.loan_position(p_loan, p_date)->>'paid')::int and s.due_date <= p_date + interval '1 year';
$$;

-- Los intereses por apuntar a una fecha, cuota a cuota: enteros los de las vencidas sin pagar y, de la que está en curso, su parte
create or replace function erp.loan_accrual_rows(p_loan uuid, p_date date)
returns table(n int, due_date date, overdue boolean, days int, fraction numeric, amount numeric)
language sql stable security definer set search_path = erp, public set jit = off as $$
  with l as (select * from erp.loans where id = p_loan and start_date <= p_date),
  paid as (select (erp.loan_position(p_loan, p_date)->>'paid')::int as k),
  s as (select x.*, coalesce(prev.due_date + 1, l.start_date) as since, coalesce(prev.balance, l.net_amount) as owed, l.effective_rate, l.start_date, l.first_due_date, l.frequency
        from l cross join paid join erp.loan_schedule x on x.loan_id = l.id and x.n > paid.k
        left join erp.loan_schedule prev on prev.loan_id = l.id and prev.n = x.n - 1
        where coalesce(prev.due_date + 1, l.start_date) <= p_date),
  f as (select s.*, erp.loan_days360(s.since, p_date + 1) as d,
               -- una primera cuota antes de tiempo lleva todo su interés en menos días
               case when s.n = 1 and s.first_due_date < (s.start_date + make_interval(months => 12 / s.frequency))::date - 1
                    then least(360 / s.frequency, greatest(1, erp.loan_days360(s.start_date, s.first_due_date + 1))) else 360 / s.frequency end as period from s)
  select f.n, f.due_date, f.due_date <= p_date, f.d, round(least(1, greatest(0, f.d::numeric / f.period)), 6),
         greatest(0, case when f.due_date <= p_date then f.interest
                          else least(f.interest, round(f.owed * (power(1 + f.effective_rate, least(1, greatest(0, f.d::numeric / f.period))) - 1), 2)) end
                     - coalesce((select sum(e.amount) from erp.loan_events e where e.loan_id = p_loan and e.kind = 'accrual' and e.n = f.n and e.status = 'posted' and e.event_date <= p_date), 0))
  from f order by f.n;
$$;
drop function if exists erp.loan_accrual_amount(uuid, date);

create or replace function erp.loan_year_end_preview(p_company uuid, p_date date) returns jsonb
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare r jsonb := '[]'; l erp.loans; pos jsonb; a jsonb; v_late record;
begin
  if not erp.can_read(p_company) then raise exception 'No permission to read this company'; end if;
  -- 0167: los que debían dinero a esa fecha, aunque hoy estén pagados
  for l in select * from erp.loans where company_id = p_company and status <> 'cancelled' and start_date <= p_date order by code loop
    pos := erp.loan_position(l.id, p_date);
    continue when (pos->>'paid')::int >= l.periods;
    select jsonb_agg(to_jsonb(x) order by x.n) into a from erp.loan_accrual_rows(l.id, p_date) x;
    select min(x.due_date) filter (where x.overdue) as due, count(*) filter (where x.overdue) as n, coalesce(sum(x.amount), 0) as amount,
           (array_agg(x.n order by x.n desc))[1] as last_n, (array_agg(x.days order by x.n desc))[1] as days, (array_agg(x.fraction order by x.n desc))[1] as fraction
      into v_late from jsonb_to_recordset(coalesce(a, '[]')) as x(n int, due_date date, overdue boolean, days int, fraction numeric, amount numeric);
    r := r || jsonb_build_object('loan_id', l.id, 'code', l.code, 'kind', l.kind, 'description', l.description,
      'accrual', v_late.amount, 'accrual_n', v_late.last_n, 'accruals', coalesce(a, '[]'), 'fraction', v_late.fraction, 'days', v_late.days,
      'overdue', v_late.n > 0, 'overdue_due_date', v_late.due, 'overdue_count', v_late.n,
      'later', (select min(e.event_date) from erp.loan_events e where e.loan_id = l.id and e.status = 'posted' and e.event_date > p_date),
      'short_now', (pos->>'short')::numeric, 'short_target', erp.loan_short_target(l.id, p_date),
      'reclassification', erp.loan_short_target(l.id, p_date) - (pos->>'short')::numeric,
      'outstanding', (pos->>'short')::numeric + (pos->>'long')::numeric, 'accrued', (pos->>'accrued')::numeric);
  end loop;
  return jsonb_build_object('date', p_date, 'loans', r,
    'accrual_total', (select coalesce(sum((x->>'accrual')::numeric), 0) from jsonb_array_elements(r) x),
    'reclassification_total', (select coalesce(sum((x->>'reclassification')::numeric), 0) from jsonb_array_elements(r) x),
    'overdue', (select count(*) from jsonb_array_elements(r) x where (x->>'overdue')::boolean));
end $$;

-- Antes de pagar en el año siguiente, el anterior tiene que llevar sus intereses y su parte a corto. Si no, ese gasto se perdería
create or replace function erp.loan_prior_year_guard(p_loan uuid, p_date date) returns void
language plpgsql stable security definer set search_path = erp, public set jit = off as $$
declare l erp.loans; f record; x jsonb;
begin
  select * into l from erp.loans where id = p_loan;
  for f in select y.year, y.ending_date from erp.fiscal_years y where y.company_id = l.company_id and y.status = 'open' and y.ending_date < p_date and y.ending_date >= l.start_date order by y.year loop
    select q into x from jsonb_array_elements(erp.loan_year_end_preview(l.company_id, f.ending_date)->'loans') q where (q->>'loan_id')::uuid = l.id;
    if x->>'later' is null and ((x->>'accrual')::numeric <> 0 or (x->>'reclassification')::numeric <> 0) then
      raise exception 'Post the year end of % at % before an instalment of the next year', l.code, f.ending_date;
    end if;
  end loop;
end $$;

CREATE OR REPLACE FUNCTION erp.loan_year_end(p_company uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare pv jsonb; x jsonb; a record; l erp.loans; v_entry uuid; v_amt numeric; v_posted int := 0;
begin
  perform erp.loan_check(p_company, p_date);
  pv := erp.loan_year_end_preview(p_company, p_date);
  for x in select * from jsonb_array_elements(pv->'loans') loop
    select * into l from erp.loans where id = (x->>'loan_id')::uuid;
    continue when (x->>'accrual')::numeric = 0 and (x->>'reclassification')::numeric = 0;   -- 0167: nada que apuntar
    if exists (select 1 from erp.loan_events where loan_id = l.id and status = 'posted' and event_date > p_date) then
      raise exception '% has postings after %', l.code, p_date;
    end if;
    -- 0167: un asiento por cuota. La vencida sin pagar devenga sus intereses enteros, sin inventar un pago
    for a in select * from jsonb_to_recordset(x->'accruals') as q(n int, due_date date, overdue boolean, amount numeric) where q.amount > 0 order by q.n loop
      v_amt := a.amount;
      v_entry := erp.equity_entry(p_company, p_date, case when a.overdue then 'Intereses de la cuota ' || a.n || ', vencida sin pagar · ' else 'Intereses devengados y no vencidos · ' end || l.description, l.code,
                   jsonb_build_array(erp.equity_line(l.interest_account_id, v_amt, 0), erp.equity_line(l.accrued_account_id, 0, v_amt)));
      insert into erp.loan_events (loan_id, company_id, kind, event_date, n, amount, entry_id)
      values (l.id, p_company, 'accrual', p_date, a.n, v_amt, v_entry);
      v_posted := v_posted + 1;
    end loop;
    v_amt := (x->>'reclassification')::numeric;
    if v_amt <> 0 then
      v_entry := erp.equity_entry(p_company, p_date, 'Reclasificación a corto plazo · ' || l.description, l.code,
                   case when v_amt > 0 then jsonb_build_array(erp.equity_line(l.long_account_id, v_amt, 0), erp.equity_line(l.short_account_id, 0, v_amt))
                        else jsonb_build_array(erp.equity_line(l.short_account_id, -v_amt, 0), erp.equity_line(l.long_account_id, 0, -v_amt)) end);
      insert into erp.loan_events (loan_id, company_id, kind, event_date, amount, entry_id)
      values (l.id, p_company, 'reclassification', p_date, v_amt, v_entry);
      v_posted := v_posted + 1;
    end if;
  end loop;
  return pv || jsonb_build_object('entries', v_posted);
end $function$;

CREATE OR REPLACE FUNCTION erp.loan_payment(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare l erp.loans; x jsonb; v_date date; a_bank uuid; v_entry uuid;
begin
  select * into l from erp.loans where id = (p->>'loan_id')::uuid;
  if not found then raise exception 'Loan not found'; end if;
  if l.status <> 'active' then raise exception 'The loan is not active (%)', l.status; end if;
  if l.kind = 'leasing' then raise exception 'A finance lease instalment has VAT: register the invoice of the leasing company'; end if;
  x := erp.loan_next_instalment(l.id);
  v_date := coalesce((p->>'date')::date, (x->>'due_date')::date);
  perform erp.loan_check(l.company_id, v_date);
  perform erp.loan_prior_year_guard(l.id, v_date);   -- 0167
  if v_date < (select max(event_date) from erp.loan_events where loan_id = l.id and status = 'posted') then
    raise exception 'The date is earlier than the last posting of this loan';
  end if;
  a_bank := case when nullif(btrim(p->>'bank_account_no'), '') is not null then erp.equity_bank(l.company_id, p->>'bank_account_no')
                 else coalesce(l.bank_account_id, erp.equity_bank(l.company_id, null)) end;
  v_entry := erp.equity_entry(l.company_id, v_date, 'Préstamo · cuota ' || (x->>'n') || '/' || l.periods || ' · ' || l.description, l.code,
               jsonb_build_array(erp.equity_line(l.accrued_account_id, (x->>'accrued_used')::numeric, 0),
                                 erp.equity_line(l.interest_account_id, (x->>'interest_expense')::numeric, 0),
                                 erp.equity_line(l.short_account_id, (x->>'short_part')::numeric, 0),
                                 erp.equity_line(l.long_account_id, (x->>'long_part')::numeric, 0),
                                 erp.equity_line(a_bank, 0, (x->>'payment')::numeric)));
  insert into erp.loan_events (loan_id, company_id, kind, event_date, n, amount, interest, accrued_used, short_part, long_part, entry_id)
  values (l.id, l.company_id, 'payment', v_date, (x->>'n')::int, (x->>'payment')::numeric, (x->>'interest_expense')::numeric,
          (x->>'accrued_used')::numeric, (x->>'short_part')::numeric, (x->>'long_part')::numeric, v_entry);
  if (x->>'n')::int = l.periods then update erp.loans set status = 'repaid' where id = l.id; end if;
  return x || jsonb_build_object('date', v_date, 'entry_no', (select entry_no from erp.journal_entries where id = v_entry));
end $function$;

CREATE OR REPLACE FUNCTION erp.loan_instalment_invoice(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  l erp.loans; x jsonb; v_date date; v_post date; v_lines jsonb := '[]'; v_tax text := nullif(btrim(p->>'tax_code'), '');
  v_inv uuid; v_no text; v_entry_no int; v_entry uuid; v_desc text;
begin
  select * into l from erp.loans where id = (p->>'loan_id')::uuid;
  if not found then raise exception 'Loan not found'; end if;
  if not erp.can_write(l.company_id) then raise exception 'No permission to post loans in this company'; end if;
  if l.kind <> 'leasing' then raise exception 'Only a finance lease instalment is registered as an invoice: post the loan payment instead'; end if;
  if l.status <> 'active' then raise exception 'The loan is not active (%)', l.status; end if;
  if v_tax is null then raise exception 'Choose the tax code of the instalment (the leasing company charges VAT / IGIC)'; end if;
  x := erp.loan_next_instalment(l.id);
  v_date := coalesce((p->>'invoice_date')::date, (x->>'due_date')::date);
  v_post := coalesce((p->>'posting_date')::date, v_date);
  perform erp.loan_check(l.company_id, v_post);
  perform erp.loan_prior_year_guard(l.id, v_post);   -- 0167
  if v_post < (select max(event_date) from erp.loan_events where loan_id = l.id and status = 'posted') then
    raise exception 'The date is earlier than the last posting of this loan';
  end if;
  v_desc := 'Cuota ' || (x->>'n') || '/' || l.periods || case when (x->>'purchase_option')::numeric > 0 then ' y opción de compra' else '' end
            || ' · ' || l.description;
  if (x->>'short_part')::numeric > 0 then
    v_lines := v_lines || jsonb_build_object('account_no', x->>'short_account_no', 'amount', x->'short_part', 'tax_code', v_tax, 'description', 'Principal');
  end if;
  if (x->>'long_part')::numeric > 0 then
    v_lines := v_lines || jsonb_build_object('account_no', x->>'long_account_no', 'amount', x->'long_part', 'tax_code', v_tax, 'description', 'Principal (largo plazo)');
  end if;
  if (x->>'accrued_used')::numeric > 0 then
    v_lines := v_lines || jsonb_build_object('account_no', x->>'accrued_account_no', 'amount', x->'accrued_used', 'tax_code', v_tax, 'description', 'Intereses devengados');
  end if;
  if (x->>'interest_expense')::numeric > 0 then
    v_lines := v_lines || jsonb_build_object('account_no', x->>'interest_account_no', 'amount', x->'interest_expense', 'tax_code', v_tax, 'description', 'Intereses');
  end if;
  -- 0165: se devenga después del alta, así que es gasto del año: ni más coste del bien ni menos deuda (ICAC, BOICAC 143, consulta 4)
  perform set_config('erp.loan_nd_account', erp.loan_account(l.company_id, null, '631', 'Otros tributos', '^631')::text, true);
  perform set_config('erp.loan_engine', 'on', true);
  select r.invoice_id, r.invoice_no, r.entry_no into v_inv, v_no, v_entry_no
  from erp.post_invoice(jsonb_build_object('company_id', l.company_id, 'invoice_type', 'purchase', 'document_kind', 'invoice',
    'partner_id', p->'partner_id', 'external_document_no', p->'external_document_no', 'invoice_date', v_date, 'posting_date', v_post,
    'description', coalesce(nullif(btrim(p->>'description'), ''), v_desc), 'lines', v_lines)) r;
  perform set_config('erp.loan_engine', 'off', true);
  perform set_config('erp.loan_nd_account', '', true);
  select entry_id into v_entry from erp.invoices where id = v_inv;
  insert into erp.loan_events (loan_id, company_id, kind, event_date, n, amount, interest, accrued_used, short_part, long_part, entry_id, invoice_id)
  values (l.id, l.company_id, 'payment', v_post, (x->>'n')::int, (x->>'payment')::numeric, (x->>'interest_expense')::numeric,
          (x->>'accrued_used')::numeric, (x->>'short_part')::numeric, (x->>'long_part')::numeric, v_entry, v_inv);
  if (x->>'n')::int = l.periods then update erp.loans set status = 'repaid' where id = l.id; end if;
  return x || jsonb_build_object('invoice_id', v_inv, 'invoice_no', v_no, 'entry_no', v_entry_no, 'date', v_post);
end $function$;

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
    -- 0166: los meses abiertos y el deterioro anterior de la 31 y la 32 también son del inventario
    v_txt := erp.stock_open_months(p_company, p_year);
    if exists (select 1 from erp.inventory_preview(p_company, v_fy.ending_date) i where i.account_no ~ '^3[12]' and i.prev_impairment <> 0) then v_m := v_m + 1; end if;
  else v_txt := null;
  end if;
  step := 8; code := 'inventory'; screen := 'adjustments';
  status := case when v_txt is not null then 'pending' when v_n > 0 then 'done' when v_m > 0 then 'pending'
                 when exists (select 1 from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id
                              join erp.gl_accounts g on g.id = l.gl_account_id
                              where e.fiscal_year_id = v_fy.id and e.status = 'posted' and g.account_no ~ '^60[0-2]') then 'review'
                 else 'na' end;
  detail := jsonb_build_object('posted', v_n > 0, 'open_months', v_txt, 'stock_active', exists (select 1 from erp.stock_settings s where s.company_id = p_company and s.start_date <= v_fy.ending_date)); return next;

  -- 9) v0.43.0 · Financiación: intereses devengados y reclasificación a corto de los préstamos vivos (y ninguna cuota
  --    vencida sin contabilizar)
  --    0167: a la fecha del cierre, aunque hoy estén pagados. Una cuota vencida sin pagar se dice, pero no impide terminar
  step := 9; code := 'financing'; screen := 'financing';
  declare pv jsonb := erp.loan_year_end_preview(p_company, v_fy.ending_date);
  begin
    v_m := jsonb_array_length(pv->'loans');
    status := case when v_m = 0 then 'na' when exists (select 1 from jsonb_array_elements(pv->'loans') x where (x->>'accrual')::numeric <> 0 or (x->>'reclassification')::numeric <> 0) then 'pending' else 'done' end;
    detail := case when v_m = 0 then jsonb_build_object('loans', 0)
                   else jsonb_build_object('loans', v_m, 'accrual', pv->'accrual_total', 'reclassification', pv->'reclassification_total', 'overdue', pv->'overdue') end;
  end;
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
                                            where r.invoice_id = x.invoice_id and r.revaluation_date = v_fy.ending_date and r.credit_memo_id is null))
    into detail, v_m, v_n
  from erp.fx_year_end_items(p_company, v_fy.ending_date) x;   -- 0167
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

CREATE OR REPLACE FUNCTION erp.year_closing_preview(p_company uuid, p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET jit TO 'off'
AS $function$
declare
  v_fy       erp.fiscal_years;
  v_prev     erp.fiscal_years;
  v_next     erp.fiscal_years;
  v_done     erp.year_closings;
  v_checks   jsonb := '[]';
  v_n        int;
  v_txt      text;
  v_result   numeric;
  v_res_no   text := erp.result_account_no(p_company);
  v_pl       jsonb;
  v_close    jsonb;
  v_reg      jsonb;   -- v0.44.0: regularización de los grupos 8 y 9 (cuenta, saldo y su 13x)
begin
  select * into v_fy from erp.fiscal_years where company_id = p_company and year = p_year;
  if not found then
    raise exception 'Fiscal year % does not exist', p_year;
  end if;
  select * into v_prev from erp.fiscal_years where company_id = p_company and year = p_year - 1;
  select * into v_next from erp.fiscal_years where company_id = p_company and year = p_year + 1;
  select * into v_done from erp.year_closings where fiscal_year_id = v_fy.id and status = 'posted';

  -- 1) COMPROBACIONES · error = impide cerrar · warning = hay que aceptarlo · info = solo informa
  if v_prev.id is not null and v_prev.status = 'open'
     and exists (select 1 from erp.journal_entries where fiscal_year_id = v_prev.id and status = 'posted') then
    v_checks := v_checks || jsonb_build_object('code', 'previous_year_open', 'severity', 'error', 'detail', p_year - 1);
  end if;

  select count(*) into v_n from erp.journal_entries where fiscal_year_id = v_fy.id and status = 'draft';
  if v_n > 0 then
    v_checks := v_checks || jsonb_build_object('code', 'draft_entries', 'severity', 'error', 'detail', v_n);
  end if;

  -- Trimestres de IVA / IGIC sin liquidar (después del cierre ya no se podrán contabilizar)
  select string_agg(x.tax || ' ' || x.q || 'T', ', ' order by x.tax, x.q) into v_txt
  from (select case s.tax_type when 'VAT' then 'IVA' else 'IGIC' end as tax, q
        from erp.tax_settlement_setup s cross join generate_series(1, 4) q
        where s.company_id = p_company
          and not exists (select 1 from erp.tax_settlements t
                          where t.company_id = p_company and t.tax_type = s.tax_type
                            and t.year = p_year and t.quarter = q and t.status = 'posted')) x;
  if v_txt is not null then
    v_checks := v_checks || jsonb_build_object('code', 'unsettled_quarters', 'severity', 'warning', 'detail', v_txt);
  end if;

  -- Saldos anómalos graves (p. ej. caja acreedora): se arrastrarían al año siguiente
  select string_agg(a.account_no, ', ' order by a.account_no) into v_txt
  from erp.balance_anomalies(p_company, p_year) a where a.severity = 'error';
  if v_txt is not null then
    v_checks := v_checks || jsonb_build_object('code', 'anomalies', 'severity', 'warning', 'detail', v_txt);
  end if;

  -- v0.35.0 · Inmovilizado sin amortizar hasta el final del ejercicio (la amortización es un gasto del año: NRV 2.ª)
  select string_agg(a.code, ', ' order by a.code) into v_txt
  from erp.fixed_assets a
  where a.company_id = p_company and a.status = 'active' and a.start_date <= v_fy.ending_date
    and erp.asset_depr_at(a.id, v_fy.ending_date) > erp.asset_posted(a.id);
  if v_txt is not null then
    v_checks := v_checks || jsonb_build_object('code', 'assets_not_depreciated', 'severity', 'warning', 'detail', v_txt);
  end if;

  -- v0.36.0 · Periodificaciones de un ejercicio anterior sin revertir (el gasto o el ingreso se quedaría en el balance)
  select string_agg(a.code, ', ' order by a.code) into v_txt
  from erp.accruals a
  where a.company_id = p_company and a.status = 'active' and a.cutoff_date < v_fy.starting_date;
  if v_txt is not null then
    v_checks := v_checks || jsonb_build_object('code', 'accruals_unreversed', 'severity', 'warning', 'detail', v_txt);
  end if;

  -- v0.37.0 · Inventario sin contabilizar (hay existencias o compras de aprovisionamientos) y provisiones sin revisar
  if not exists (select 1 from erp.inventory_counts c where c.fiscal_year_id = v_fy.id and c.status = 'posted')
     -- (solo si la empresa tiene cuentas de existencias: una de servicios con alguna compra suelta no tiene almacén)
     and exists (select 1 from erp.gl_accounts g where g.company_id = p_company and g.account_type = 'posting' and g.account_no ~ '^3[0-6]') then
    v_checks := v_checks || jsonb_build_object('code', 'inventory_not_counted', 'severity', 'warning', 'detail', p_year);
  end if;
  -- 0166 · meses de almacén abiertos: su material seguiría como gasto y la 31 y la 32, sin su saldo
  if v_fy.status = 'open' then
    v_txt := erp.stock_open_months(p_company, p_year);
    if v_txt is not null then
      v_checks := v_checks || jsonb_build_object('code', 'stock_months_open', 'severity', 'error', 'detail', v_txt);
    end if;
  end if;
  select string_agg(pv.code, ', ' order by pv.code) into v_txt
  from erp.provisions pv
  where pv.company_id = p_company and pv.status = 'active'
    and exists (select 1 from erp.provision_movements m where m.provision_id = pv.id and m.movement_date < v_fy.starting_date)
    and not exists (select 1 from erp.provision_movements m where m.provision_id = pv.id
                    and m.movement_date between v_fy.starting_date and v_fy.ending_date);
  if v_txt is not null then
    v_checks := v_checks || jsonb_build_object('code', 'provisions_not_reviewed', 'severity', 'warning', 'detail', v_txt);
  end if;

  -- v0.41.0 · Impuesto sobre Sociedades: va antes de la regularización (en modo estricto, sin él no se cierra)
  if v_fy.status = 'open' and erp.pre_tax_result(p_company, v_fy.id) <> 0
     and not exists (select 1 from erp.corporate_tax_returns r where r.fiscal_year_id = v_fy.id and r.status = 'posted') then
    v_checks := v_checks || jsonb_build_object('code', 'corporate_tax_missing',
      'severity', case when (select control_mode from erp.companies where id = p_company) = 'strict' then 'error' else 'warning' end,
      'detail', p_year);
  end if;
  -- …y después de contabilizarlo, la 473 (retenciones y pagos a cuenta) tiene que quedar a cero
  if v_fy.status = 'open' and exists (select 1 from erp.corporate_tax_returns r where r.fiscal_year_id = v_fy.id and r.status = 'posted') then
    select string_agg(g.account_no, ', ') into v_txt from (
      select g.account_no from erp.journal_lines l join erp.journal_entries e on e.id = l.entry_id join erp.gl_accounts g on g.id = l.gl_account_id
      where e.company_id = p_company and e.fiscal_year_id = v_fy.id and e.status = 'posted' and e.entry_type not in ('closing_pl', 'closing')
        and g.account_no like '473%' group by g.account_no having sum(l.debit - l.credit) <> 0) g;
    if v_txt is not null then
      v_checks := v_checks || jsonb_build_object('code', 'withholdings_left', 'severity', 'warning', 'detail', v_txt);
    end if;
  end if;

  -- v0.42.0 · el resultado del año anterior sigue en la 129: la junta aún no lo ha repartido (Operaciones societarias)
  if v_fy.status = 'open' and erp.equity_bal(p_company, '129', v_fy.ending_date) <> 0 then
    v_checks := v_checks || jsonb_build_object('code', 'result_not_distributed', 'severity', 'warning',
      'detail', erp.equity_bal(p_company, '129', v_fy.ending_date));
  end if;

  -- v0.44.0 · subvenciones de capital sin imputar este año (Subvenciones): la parte del año iría al año siguiente
  if v_fy.status = 'open' and exists (select 1 from erp.grants g where g.company_id = p_company and g.kind = 'capital' and g.status = 'active') then
    declare gy jsonb := erp.grant_year_end_preview(p_company, v_fy.ending_date);
    begin
      if (gy->>'imputation_total')::numeric > 0 or (gy->>'tax_total')::numeric > 0 then
        v_checks := v_checks || jsonb_build_object('code', 'grants_not_imputed', 'severity', 'warning', 'detail', gy->>'imputation_total');
      end if;
    end;
  end if;

  -- v0.88.0 (AF-45) · el paso 9 del checklist («financiación») sigue pendiente: intereses sin devengar, préstamos sin
  --    reclasificar a corto o cuotas vencidas sin contabilizar. Es un aviso: se puede cerrar aceptándolo
  --    El detalle es el número de préstamos vivos (los mismos que cuenta el paso 9)
  --    0167: a la fecha del cierre, y la cuota vencida sin pagar se avisa aparte
  if v_fy.status = 'open' then
    declare pv jsonb := erp.loan_year_end_preview(p_company, v_fy.ending_date);
    begin
      select count(*) into v_n from jsonb_array_elements(pv->'loans') x where (x->>'accrual')::numeric <> 0 or (x->>'reclassification')::numeric <> 0;
      if v_n > 0 then v_checks := v_checks || jsonb_build_object('code', 'financing_pending', 'severity', 'warning', 'detail', v_n); end if;
      if (pv->>'overdue')::int > 0 then v_checks := v_checks || jsonb_build_object('code', 'loan_overdue', 'severity', 'warning', 'detail', (pv->>'overdue')::int); end if;
    end;
  end if;

  if not exists (select 1 from erp.gl_accounts where company_id = p_company and account_no = v_res_no) then
    v_checks := v_checks || jsonb_build_object('code', 'result_account_created', 'severity', 'info', 'detail', v_res_no);
  end if;
  if v_next.id is null then
    v_checks := v_checks || jsonb_build_object('code', 'next_year_created', 'severity', 'info', 'detail', p_year + 1);
  elsif v_next.status = 'closed' then
    v_checks := v_checks || jsonb_build_object('code', 'next_year_closed', 'severity', 'error', 'detail', p_year + 1);
  end if;

  -- 2) REGULARIZACIÓN: cada cuenta de gastos e ingresos se salda al lado contrario; la diferencia, a la 129
  select -coalesce(sum(b.balance), 0),
         coalesce(jsonb_agg(jsonb_build_object('account_no', b.account_no, 'account_name', b.account_name,
                    'debit', greatest(-b.balance, 0), 'credit', greatest(b.balance, 0)) order by b.account_no), '[]')
    into v_result, v_pl
  from erp.year_account_balances(v_fy.id) b
  where left(b.account_no, 1) in ('6', '7');
  if v_result <> 0 then
    v_pl := v_pl || jsonb_build_object('account_no', v_res_no, 'account_name', 'Resultado del ejercicio',
                      'debit', greatest(-v_result, 0), 'credit', greatest(v_result, 0));
  end if;

  -- 2b) v0.44.0 · REGULARIZACIÓN DE LOS GRUPOS 8 Y 9: cada cuenta se salda contra su 13x. La subcuenta 13x: la primera
  --     que haya o, si no, se crea al cerrar.
  --     v0.60.8 (AF-16): la 13x la decide erp.closing_equity_target (800/802/900/902 → 133; 810/812/910/912 → 1340;
  --     811/813/911/913 → 1341; 82/92 → 135; 84/94 → 13 del mismo tercer dígito; 83 → 130). Una cuenta 8 o 9 sin regla
  --     no se adivina: error group_89_without_rule (se regulariza a mano antes de cerrar)
  select string_agg(b.account_no, ', ' order by b.account_no) into v_txt
  from erp.year_account_balances(v_fy.id) b
  where left(b.account_no, 1) in ('8', '9') and b.balance <> 0 and erp.closing_equity_target(b.account_no) is null;
  if v_txt is not null then
    v_checks := v_checks || jsonb_build_object('code', 'group_89_without_rule', 'severity', 'error', 'detail', v_txt);
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('account_no', r.account_no, 'account_name', r.account_name, 'balance', r.balance,
                    'target', coalesce((select min(g.account_no) from erp.gl_accounts g where g.company_id = p_company and g.account_type = 'posting'
                                         and g.account_no like r.tp || '%'),
                                       (select rpad(r.tp, posting_account_digits - 1, '0') || '1' from erp.companies where id = p_company)))
                  order by r.account_no), '[]')
    into v_reg
  from (select b.account_no, b.account_name, b.balance,
               erp.closing_equity_target(b.account_no) as tp
        from erp.year_account_balances(v_fy.id) b where left(b.account_no, 1) in ('8', '9')) r
  where r.tp is not null;
  v_pl := v_pl
    || (select coalesce(jsonb_agg(jsonb_build_object('account_no', x->>'account_no', 'account_name', x->>'account_name',
                  'debit', greatest(-(x->>'balance')::numeric, 0), 'credit', greatest((x->>'balance')::numeric, 0)) order by x->>'account_no'), '[]')
        from jsonb_array_elements(v_reg) x)
    || (select coalesce(jsonb_agg(jsonb_build_object('account_no', t.target, 'account_name', erp.closing_equity_name(t.target),
                  'debit', greatest(t.bal, 0), 'credit', greatest(-t.bal, 0)) order by t.target), '[]')
        from (select x->>'target' as target, sum((x->>'balance')::numeric) as bal from jsonb_array_elements(v_reg) x group by 1) t where t.bal <> 0);

  -- 3) CIERRE: saldos de balance (grupos 1 a 5) después de la regularización, saldados al lado contrario
  select coalesce(jsonb_agg(jsonb_build_object('account_no', c.account_no, 'account_name', c.account_name,
                    'debit', greatest(-c.balance, 0), 'credit', greatest(c.balance, 0)) order by c.account_no), '[]')
    into v_close
  from (
    select b.account_no, b.account_name,
           b.balance + case when b.account_no = v_res_no then -v_result else 0 end
                     + coalesce((select sum((x->>'balance')::numeric) from jsonb_array_elements(v_reg) x where x->>'target' = b.account_no), 0) as balance
    from erp.year_account_balances(v_fy.id) b
    where left(b.account_no, 1) between '1' and '5'
    union all   -- la 129 aún sin movimientos
    select v_res_no, 'Resultado del ejercicio', -v_result
    where v_result <> 0
      and not exists (select 1 from erp.year_account_balances(v_fy.id) b where b.account_no = v_res_no)
    union all   -- v0.44.0: la 13x aún sin movimientos
    select t.target, erp.closing_equity_name(t.target), t.bal
    from (select x->>'target' as target, sum((x->>'balance')::numeric) as bal from jsonb_array_elements(v_reg) x group by 1) t
    where t.bal <> 0 and not exists (select 1 from erp.year_account_balances(v_fy.id) b where b.account_no = t.target)
  ) c
  where c.balance <> 0;

  return jsonb_build_object(
    'year', p_year, 'status', v_fy.status,
    'closing_date', v_fy.ending_date, 'opening_date', v_fy.ending_date + 1,
    'checks', v_checks,
    'can_close', v_fy.status = 'open' and not exists (select 1 from jsonb_array_elements(v_checks) c where c->>'severity' = 'error'),
    'has_warnings', exists (select 1 from jsonb_array_elements(v_checks) c where c->>'severity' = 'warning'),
    'result', coalesce(v_done.result, v_result),
    'result_account_no', v_res_no,
    'closing_pl_lines', v_pl,
    'closing_lines', v_close,
    'closed', v_done.id is not null,
    'closing_id', v_done.id,
    'entries', case when v_done.id is null then null else jsonb_build_object(
       'closing_pl', (select entry_no from erp.journal_entries where id = v_done.closing_pl_entry_id),
       'closing',    (select entry_no from erp.journal_entries where id = v_done.closing_entry_id),
       'opening',    (select entry_no from erp.journal_entries where id = v_done.opening_entry_id)) end,
    'can_reopen', v_done.id is not null and coalesce(v_next.status, 'open') = 'open');
end $function$;

CREATE OR REPLACE FUNCTION erp.loan_effective_rate(p_pays numeric[], p_net numeric)
 RETURNS numeric
 LANGUAGE plpgsql
 IMMUTABLE
 SET jit TO 'off'
AS $function$
declare lo numeric := 0; hi numeric := 1; m numeric; k int;
begin
  if p_net <= 0 then raise exception 'The amount received must be positive'; end if;
  if (select sum(x) from unnest(p_pays) x) < p_net then raise exception 'The payments are lower than the amount received'; end if;
  if (select sum(x) from unnest(p_pays) x) = p_net then return 0; end if;
  -- 0167: el tope se busca; antes era el 100 % por periodo y un tipo mayor salía recortado sin avisar
  while erp.loan_present_value(p_pays, hi) > p_net loop
    hi := hi * 2;
    if hi > 1000 then raise exception 'The effective rate is over 1000 %% per period: check the costs and the instalments'; end if;
  end loop;
  for k in 1..110 loop
    m := round((lo + hi) / 2, 32);
    if erp.loan_present_value(p_pays, m) > p_net then lo := m; else hi := m; end if;
  end loop;
  return round((lo + hi) / 2, 30);
end $function$;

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
  v_eom boolean;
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
  -- 0167: con la primera cuota a fin de mes y el inicio en el día 1, todas vencen a fin de mes (también después de febrero)
  v_eom := extract(day from v_start) = 1 and extract(day from v_first + 1) = 1;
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
    if v_costs <> 0 then raise exception 'A finance lease has no costs field: add them to the fair value of the asset'; end if;   -- 0167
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
  select jsonb_agg(jsonb_build_object('n', r.n, 'due_date', case when v_eom then (v_first + 1 + make_interval(months => v_months * (r.n - 1)))::date - 1 else (v_first + make_interval(months => v_months * (r.n - 1)))::date end,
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
end $function$;

-- El préstamo del hotel se devuelve entero al final: por eso sus intereses son iguales cada mes
CREATE OR REPLACE FUNCTION erp.hotel_case_month(e uuid, m integer, p_mode text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  k jsonb := erp.hotel_case_data(); nn jsonb; nx jsonb; v_from date; v_to date; v_days int; v_next date;
  n_to int; n_ota int; n_dir int; n_tot int; v_dir_next int;
  to_p uuid; dir_p uuid; ota_p uuid; agency uuid; food uuid; services uuid; power uuid; insurer uuid;
  d date; v_mk int; r record; v_bar numeric; v_bar_day numeric; v_day int := 0; v_fb numeric; v_cons numeric;
  v_lines jsonb; v_cons_lines jsonb; v_pct numeric; f uuid; i int; v_gross numeric; v_ss numeric; v_gt numeric := 0; v_st numeric := 0;
  v_irpf numeric; v_ssw numeric; v_due numeric;
begin
  if not erp.is_admin(e) then raise exception 'No permission: only the company admin can load a case'; end if;
  v_from := make_date(2026, m, 1); v_to := (v_from + interval '1 month')::date - 1; v_days := v_to - v_from + 1; v_next := v_to + 1;
  nn := erp.hotel_case_nights(2026, m);
  n_to := (nn->>'tour_operator')::int; n_ota := (nn->>'online_agency')::int; n_dir := (nn->>'direct')::int; n_tot := (nn->>'total')::int;
  nx := erp.hotel_case_nights(extract(year from v_next)::int, extract(month from v_next)::int);
  v_dir_next := (nx->>'direct')::int - case when m = 1 then 2 else 0 end;   -- en febrero, 2 noches son de la estancia que cruza el mes
  select id into to_p     from erp.business_partners where company_id = e and vat_registration_no = 'B38221008';
  select id into agency   from erp.business_partners where company_id = e and vat_registration_no = 'B38221016';
  select id into food     from erp.business_partners where company_id = e and vat_registration_no = 'B38221024';
  select id into services from erp.business_partners where company_id = e and vat_registration_no = 'B38221032';
  select id into power    from erp.business_partners where company_id = e and vat_registration_no = 'B38221040';
  select id into insurer  from erp.business_partners where company_id = e and vat_registration_no = 'A38221057';
  select id into dir_p    from erp.business_partners where company_id = e and name = 'Clientes directos (ficticios)';
  select id into ota_p    from erp.business_partners where company_id = e and name = 'Clientes de la agencia online (ficticios)';
  select coalesce(max(j.entry_no), 0) into v_mk from erp.journal_entries j join erp.fiscal_years fy on fy.id = j.fiscal_year_id
  where fy.company_id = e and fy.year = 2026;

  -- Las estancias del mes (bloques de habitaciones). Las directas que ocupan todo el mes se reservaron el mes anterior.
  if m = 1 then
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'TO-2601-1', 'segment', 'tour_operator', 'bundle', 'TI',
      'partner_id', to_p, 'check_in', '2026-01-01', 'check_out', '2026-02-01', 'rooms', 40, 'price', 180));
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'OTA-2601-1', 'segment', 'online_agency', 'bundle', 'SA',
      'partner_id', ota_p, 'check_in', '2026-01-01', 'check_out', '2026-02-01', 'rooms', 15, 'price', 130));
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'DIR-2601-1', 'segment', 'direct', 'bundle', 'AD',
      'partner_id', dir_p, 'check_in', '2026-01-01', 'check_out', '2026-01-29', 'rooms', 30, 'price', 140, 'deposit', 15000));
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'DIR-2601-2', 'segment', 'direct', 'bundle', 'AD',
      'partner_id', dir_p, 'check_in', '2026-01-29', 'check_out', '2026-02-01', 'rooms', 29, 'price', 140, 'deposit', 4748));
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'DIR-2601-3', 'segment', 'direct', 'bundle', 'AD',
      'partner_id', dir_p, 'check_in', '2026-01-29', 'check_out', '2026-02-03', 'rooms', 1, 'price', 140,
      'note', 'Estancia que cruza el mes: 3 noches en enero y 2 en febrero'));
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'NS-2601-1', 'segment', 'direct', 'bundle', 'AD',
      'partner_id', dir_p, 'check_in', '2026-01-10', 'check_out', '2026-01-13', 'rooms', 1, 'price', 140, 'deposit', 126));
    perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'NS-2601-2', 'segment', 'direct', 'bundle', 'AD',
      'partner_id', dir_p, 'check_in', '2026-01-20', 'check_out', '2026-01-23', 'rooms', 1, 'price', 140, 'deposit', 126));
  else
    perform erp.hotel_case_blocks(e, v_from, v_days, 'tour_operator', 'TO', to_p, 'TI', (k->>'price_to')::numeric, n_to, true);
    perform erp.hotel_case_blocks(e, v_from, v_days, 'online_agency', 'OTA', ota_p, 'SA', (k->>'price_ota')::numeric, n_ota, true);
    perform erp.hotel_case_blocks(e, v_from, v_days, 'direct', 'DIR', dir_p, 'AD', (k->>'price_direct')::numeric,
      n_dir - case when m = 2 then 2 else 0 end, false);
  end if;

  for d in select g::date from generate_series(v_from, v_to, interval '1 day') g loop
    -- lo que vence hoy: el cobro del turoperador (60 días) y el pago de la cocina (30 días)
    for r in select i2.id, i2.partner_id, i2.invoice_type, i2.total_amount from erp.invoices i2
             where i2.company_id = e and i2.document_kind = 'invoice' and i2.due_date = d and i2.partner_id in (to_p, food)
               and not exists (select 1 from erp.payment_applications a where a.invoice_id = i2.id and a.unapplied_on is null)
             order by i2.invoice_no loop
      perform erp.post_payment(jsonb_build_object('company_id', e, 'payment_type', case r.invoice_type when 'sale' then 'collection' else 'payment' end,
        'partner_id', r.partner_id, 'payment_date', d, 'cash_account_no', '57200001',
        'applications', jsonb_build_array(jsonb_build_object('invoice_id', r.id, 'amount',
          case when r.partner_id = to_p and d = date '2026-09-29' then least(200000, r.total_amount) else r.total_amount end))));   -- v1.8.0
      v_mk := erp.retail_case_mark(e, case r.invoice_type when 'sale' then 4 else 13 end, v_mk);
    end loop;
    -- v1.8.0: el turoperador paga julio corto (200.000 el 29-09). Se le reclama y el resto llega el 15-10
    if d = date '2026-10-15' then
      for r in select o.invoice_id as id, o.pending from erp.open_items(e, d) o where o.partner_id = to_p and o.invoice_type = 'sale' and o.pending > 0 and o.due_date < d order by o.invoice_no loop
        perform erp.post_payment(jsonb_build_object('company_id', e, 'payment_type', 'collection', 'partner_id', to_p, 'payment_date', d, 'cash_account_no', '57200001',
          'applications', jsonb_build_array(jsonb_build_object('invoice_id', r.id, 'amount', r.pending))));
        v_mk := erp.retail_case_mark(e, 4, v_mk);
      end loop;
    end if;
    -- 7. Enero: dos clientes no se presentan
    for r in select s.id from erp.stays s where s.company_id = e and s.code like 'NS-%' and s.check_in = d and s.status = 'reserved' loop
      perform erp.stay_no_show(r.id, d);
      v_mk := erp.retail_case_mark(e, 7, v_mk);
    end loop;
    -- 3. El día 15 entran los depósitos de las reservas directas del mes siguiente
    if extract(day from d) = 15 then
      perform erp.save_stay(jsonb_build_object('company_id', e, 'code', 'DIR-' || to_char(v_next, 'YYMM') || '-1', 'segment', 'direct',
        'bundle', 'AD', 'partner_id', dir_p, 'check_in', v_next, 'check_out', (v_next + interval '1 month')::date,
        'rooms', v_dir_next / (nx->>'days')::int, 'price', (k->>'price_direct')::numeric,
        'deposit', (k->>'deposits_next')::numeric, 'deposit_date', d, 'bank_account_no', '57200001'));
      v_mk := erp.retail_case_mark(e, 3, v_mk);
    end if;
    -- 5 y 6. Las salidas de los clientes directos y de la agencia online (pagan al salir); las que salen el día 1 del mes
    -- siguiente se facturan el último día
    for r in select s.id, s.segment from erp.stays s where s.company_id = e and s.partner_id in (dir_p, ota_p) and s.status in ('reserved', 'in_house')
               and (s.check_out = d or (d = v_to and s.check_out = v_next)) order by s.code loop
      perform erp.stay_checkout(jsonb_build_object('stay_id', r.id, 'date', d, 'bank_account_no', '57200001'));
      v_mk := erp.retail_case_mark(e, case when r.segment = 'direct' then 5 else 6 end, v_mk);
    end loop;
    -- 9. La caja del bar y del restaurante (con tarjeta; el último día se lleva el redondeo)
    v_day := v_day + 1;
    v_bar := round((k->>'bar')::numeric * n_tot / (k->>'base_nights')::numeric, 2);
    v_bar_day := case when v_day = v_days then v_bar - round(v_bar / v_days, 2) * (v_days - 1) else round(v_bar / v_days, 2) end;
    -- v1.7.0: en julio, el día 14 cobra 1.250,00 y el 15, 663,40 (con IGIC). Lo vendido hasta el 14 y el total del mes no cambian
    if m = 7 then v_bar_day := case when v_day <= 12 then 513.30 when v_day = 13 then 514.28 when v_day = 14 then 1168.22 when v_day = 15 then 620 when v_day <= 30 then 556.44 else 556.01 end; end if;
    perform erp.post_daily_sales(jsonb_build_object('company_id', e, 'date', d, 'tickets', 60,
      'lines', jsonb_build_array(jsonb_build_object('family', 'COC', 'base', v_bar_day)),
      'cash', 0, 'card', v_bar_day + round(v_bar_day * 0.07, 2), 'card_fee_pct', 0, 'bank_account_no', '57200001', 'cash_account_no', '57000001'));
    v_mk := erp.retail_case_mark(e, 9, v_mk);
    -- 15. El 20 del mes siguiente al trimestre: modelos 420 y 111
    if extract(day from d) = 20 and m in (4, 7, 10) then
      v_due := erp.case_balance(e, '4750', d);
      if v_due > 0 then
        perform erp.case_entry(e, d, 'Pago del modelo 420 · ' || (m / 3) || 'T',
          jsonb_build_array(jsonb_build_array('4750', v_due, 0), jsonb_build_array('57200001', 0, v_due)));
      end if;
      v_due := erp.case_balance(e, '4751', d);
      if v_due > 0 then
        perform erp.case_entry(e, d, 'Pago del modelo 111 · ' || (m / 3) || 'T',
          jsonb_build_array(jsonb_build_array('4751', v_due, 0), jsonb_build_array('57200001', 0, v_due)));
      end if;
      v_mk := erp.retail_case_mark(e, 15, v_mk);
    end if;
  end loop;

  -- 4. El turoperador: una factura al mes con todas sus estancias (cobra a 60 días)
  if exists (select 1 from erp.stays s where s.company_id = e and s.partner_id = to_p and s.status in ('reserved', 'in_house') and s.check_out <= v_next) then
    perform erp.monthly_settlement(e, to_p, v_from);   -- v1.8.0
    v_mk := erp.retail_case_mark(e, 4, v_mk);
  end if;
  -- 8. Lo dormido y no facturado (la estancia que cruza enero)
  perform erp.stay_month_end(e, 2026, m);
  v_mk := erp.retail_case_mark(e, 8, v_mk);
  -- 6. La comisión de la agencia online (18 % de lo vendido por ella en el mes)
  f := erp.case_invoice(e, 'purchase', agency, v_to, 'COM-' || to_char(v_to, 'MM'), 'Comisión de la agencia online',
         jsonb_build_array(jsonb_build_object('account_no', '62300001',
           'amount', round(n_ota * (k->>'price_ota')::numeric * (k->>'ota_fee_pct')::numeric / 100, 2), 'tax_code', coalesce(erp.proposed_tax_code(e, agency, 'purchase'), 'IGIC7'))));   -- v1.8.0: la agencia es de fuera, IGIC7_ISP
  perform erp.case_payment(e, 'payment', agency, v_to, f);
  v_mk := erp.retail_case_mark(e, 6, v_mk);
  -- 10. Servicios, energía, seguros y tributos
  f := erp.case_invoice(e, 'purchase', services, v_to, 'SER-' || to_char(v_to, 'MM'), 'Lavandería, amenities, menaje, administración, publicidad y materiales',
         jsonb_build_array(jsonb_build_object('account_no', '62900001', 'amount', 6000, 'tax_code', 'IGIC7'),
           jsonb_build_object('account_no', '60200001', 'amount', n_tot, 'tax_code', 'IGIC7'),
           jsonb_build_object('account_no', '62900002', 'amount', 2000, 'tax_code', 'IGIC7'),
           jsonb_build_object('account_no', '62900003', 'amount', 4000, 'tax_code', 'IGIC7'),
           jsonb_build_object('account_no', '62700002', 'amount', 6000, 'tax_code', 'IGIC7'),
           jsonb_build_object('account_no', '62200001', 'amount', 5000, 'tax_code', 'IGIC7')));
  perform erp.case_payment(e, 'payment', services, v_to, f);
  f := erp.case_invoice(e, 'purchase', power, v_to, 'ENE-' || to_char(v_to, 'MM'), 'Energía del hotel',
         '[{"account_no": "62800001", "amount": 22000, "tax_code": "IGIC3"}]');
  perform erp.case_payment(e, 'payment', power, v_to, f);
  f := erp.case_invoice(e, 'purchase', insurer, v_to, 'SEG-' || to_char(v_to, 'MM'), 'Seguro del hotel',
         '[{"account_no": "62500001", "amount": 2000, "tax_code": "IGIC_E"}]');
  perform erp.case_payment(e, 'payment', insurer, v_to, f);
  perform erp.case_entry(e, v_to, 'Tributos locales de ' || to_char(v_to, 'MM/YYYY'), '[["63100001", 1000, 0], ["57200001", 0, 1000]]');
  v_mk := erp.retail_case_mark(e, 10, v_mk);
  -- 11. La nómina, por departamentos (el coste de personal incluye la Seguridad Social de la empresa: el 24 %)
  v_lines := '[]'::jsonb;
  for i in 1..5 loop
    v_ss := round((k->'personal'->>(i - 1))::numeric * 0.24, 2); v_gross := (k->'personal'->>(i - 1))::numeric - v_ss;
    v_gt := v_gt + v_gross; v_st := v_st + v_ss;
    v_lines := v_lines || jsonb_build_array(jsonb_build_array('6400000' || i, v_gross, 0), jsonb_build_array('6420000' || i, v_ss, 0));
  end loop;
  v_irpf := round(v_gt * 0.15, 2); v_ssw := round(v_gt * 0.0635, 2);
  v_lines := v_lines || jsonb_build_array(jsonb_build_array('4751', 0, v_irpf), jsonb_build_array('47600001', 0, v_st + v_ssw),
                                          jsonb_build_array('46500001', 0, v_gt - v_irpf - v_ssw));
  perform erp.case_entry(e, v_to, 'Nómina de ' || to_char(v_to, 'MM/YYYY') || ' por departamentos (asiento resumen)', v_lines);
  perform erp.case_entry(e, v_to, 'Pago de la nómina de ' || to_char(v_to, 'MM/YYYY'),
    jsonb_build_array(jsonb_build_array('46500001', v_gt - v_irpf - v_ssw, 0), jsonb_build_array('57200001', 0, v_gt - v_irpf - v_ssw)));
  if m > 1 then
    perform erp.case_entry(e, v_to, 'Pago de la Seguridad Social de ' || to_char(v_from - 1, 'MM/YYYY'),
      jsonb_build_array(jsonb_build_array('47600001', v_st + v_ssw, 0), jsonb_build_array('57200001', 0, v_st + v_ssw)));
  end if;
  v_mk := erp.retail_case_mark(e, 11, v_mk);
  -- 12. El consumo interno de cocina (en «hasta el cierre», el de diciembre lo haces tú)
  v_cons_lines := '[]'::jsonb; v_cons := 0;
  for i in 1..5 loop
    v_cons_lines := v_cons_lines || jsonb_build_object('department', k->'dept'->>(i - 1), 'kind', 'staff_meals',
      'amount', (k->>'meal')::numeric * (k->'staff'->>(i - 1))::int * v_days);
    v_cons := v_cons + (k->>'meal')::numeric * (k->'staff'->>(i - 1))::int * v_days;
  end loop;
  v_cons_lines := v_cons_lines || jsonb_build_object('department', 'COM', 'kind', 'invitations', 'amount', (k->>'invitations')::numeric);
  v_cons := v_cons + (k->>'invitations')::numeric;
  if m < 12 or p_mode = 'full' then
    perform erp.post_internal_consumption(jsonb_build_object('company_id', e, 'date', v_to, 'source_account_no', '60000001', 'lines', v_cons_lines));
    v_mk := erp.retail_case_mark(e, case when m = 12 then 17 else 12 end, v_mk);
  end if;
  -- 13. La compra de cocina del mes: el coste de lo vendido (30 %; 36 % en julio) + el consumo interno (las existencias
  -- no varían). Se paga a 30 días.
  select coalesce(sum(l.credit - l.debit), 0) into v_fb from erp.journal_lines l join erp.journal_entries j on j.id = l.entry_id
  join erp.gl_accounts g on g.id = l.gl_account_id
  where j.company_id = e and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date between v_from and v_to and g.account_no = '70500002';
  v_pct := (k->'fb_cost_pct'->>(m - 1))::numeric;
  f := erp.case_invoice(e, 'purchase', food, v_to, 'COC-' || to_char(v_to, 'MM'), 'Compras de cocina y bar',
         jsonb_build_array(jsonb_build_object('account_no', '60000001', 'amount', round(v_fb * v_pct / 100, 2) + v_cons, 'tax_code', 'IGIC3')));
  perform erp.post_goods_count(e, 2026, m, '[{"family": "COC", "final_value": 8000}]');
  v_mk := erp.retail_case_mark(e, case when m = 7 then 16 else 13 end, v_mk);
  -- 14. Amortización e intereses (por debajo del GOP)
  perform erp.case_entry(e, v_to, 'Amortización de ' || to_char(v_to, 'MM/YYYY'), '[["68100001", 40000, 0], ["28110001", 0, 10000], ["28150001", 0, 30000]]');
  perform erp.case_entry(e, v_to, 'Intereses del préstamo de ' || to_char(v_to, 'MM/YYYY') || ' (el principal se devuelve entero al vencimiento)', '[["66230001", 8000, 0], ["57200001", 0, 8000]]');
  v_mk := erp.retail_case_mark(e, 14, v_mk);
  if m in (3, 6, 9) or (m = 12 and p_mode = 'full') then   -- en «hasta el cierre», el IGIC del 4.º trimestre también es tuyo
    perform erp.post_tax_settlement(e, 'IGIC', 2026, m / 3);
    v_mk := erp.retail_case_mark(e, 15, v_mk);
  end if;
end $function$;

do $$ declare f text; begin
  foreach f in array array['loan_position(uuid, date)', 'loan_short_target(uuid, date)', 'loan_accrual_rows(uuid, date)', 'loan_prior_year_guard(uuid, date)', 'fx_credit_redo(uuid[], date)', 'fx_credit_difference(uuid)'] loop
    execute format('revoke execute on function erp.%s from anon, authenticated, public', f);
  end loop;
  foreach f in array array['fx_text(numeric, text)', 'advance_pending_fc(uuid, date)', 'fx_year_end_items(uuid, date)', 'post_refund_fx(jsonb)', 'fx_advance_shares(uuid)', 'pending_advances(uuid, uuid, text)'] loop
    execute format('revoke execute on function erp.%s from anon, public', f);
    execute format('grant execute on function erp.%s to authenticated', f);
  end loop;
end $$;
-- La diferencia de un abono la apunta quien registra la factura; la función comprueba el permiso y solo corre dentro de ese motor
grant execute on function erp.fx_credit_difference(uuid) to authenticated;
notify pgrst, 'reload schema';
