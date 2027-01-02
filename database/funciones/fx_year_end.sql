-- =====================================================================
-- erp.fx_year_end · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0130_foreign_currency 0167_currency_and_loans   →   la vigente es la de 0167_currency_and_loans
-- =====================================================================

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
end $function$
;
