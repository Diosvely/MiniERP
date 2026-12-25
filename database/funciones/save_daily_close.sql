-- =====================================================================
-- erp.save_daily_close · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0143_hotel_bookings_daily_close   →   la vigente es la de 0143_hotel_bookings_daily_close
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_daily_close(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_date date := nullif(btrim(p->>'date'), '')::date; v_bank numeric := round(nullif(btrim(p->>'bank_received'), '')::numeric, 2); v_note text := nullif(btrim(p->>'note'), '');
  v_counted numeric := round(nullif(btrim(p->>'cash_counted'), '')::numeric, 2); v_card numeric := round(nullif(btrim(p->>'card'), '')::numeric, 2); v_pct numeric := nullif(btrim(p->>'card_fee_pct'), '')::numeric;
  d erp.daily_sales; v_cash numeric; v_fee numeric; v_diff numeric; v_fy erp.fiscal_years; v_entry uuid; v_no int; v_n int := 0; x record;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to close the day in this company'; end if;
  if v_date is null then raise exception 'Choose the day'; end if;
  if v_bank < 0 or v_counted < 0 or v_card < 0 then raise exception 'The amounts of the close cannot be negative'; end if;
  if length(v_note) > 200 then raise exception 'The note is too long (200 characters)'; end if;
  perform pg_advisory_xact_lock(hashtext('daily_sales/' || v_company));
  if v_counted is not null or v_card is not null or v_pct is not null then
    select * into d from erp.daily_sales where company_id = v_company and sale_date = v_date;
    if d.id is null then raise exception 'There are no sales on %: register the till first', to_char(v_date, 'DD/MM/YYYY'); end if;
    if v_pct < 0 or v_pct >= 10 then raise exception 'The card fee goes from 0 to less than 10 %%'; end if;
    v_card := coalesce(v_card, d.card); v_cash := d.total - d.intermediary - v_card;
    if v_cash < 0 then raise exception 'The card cannot be more than the sales of the day (%)', d.total - d.intermediary; end if;
    v_counted := coalesce(v_counted, v_cash + d.cash_difference); v_pct := coalesce(v_pct, d.card_fee_pct);
    v_fee := case when v_card = d.card and v_pct = d.card_fee_pct then d.card_fee else round(v_card * v_pct / 100 + d.card_fee_fixed * coalesce(d.card_operations, 0), 2) end;
    v_diff := v_counted - v_cash;
    if (v_card, v_counted, v_fee, v_diff) is distinct from (d.card, d.cash_counted, d.card_fee, d.cash_difference) then
      v_fy := erp.open_year_of(v_company, v_date);
      insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
      values (v_company, v_fy.id, v_date, 'Cierre del día ' || to_char(v_date, 'DD/MM/YYYY') || ': se corrige el cobro de la caja', 'C-' || to_char(v_date, 'YYYY-MMDD')) returning id into v_entry;
      for x in select q.* from (values
          ('570', 'Caja', v_counted - d.cash_counted, 'Efectivo contado'),
          ('572', 'Banco', (v_card - v_fee) - (d.card - d.card_fee), 'Tarjeta, menos la comisión'),
          ('626', 'Servicios bancarios (comisiones de tarjeta)', v_fee - d.card_fee, 'Comisión de la tarjeta'),
          ('678', 'Gastos excepcionales (descuadres de caja)', greatest(-v_diff, 0) - greatest(-d.cash_difference, 0), 'Descuadre de caja: falta dinero'),
          ('778', 'Ingresos excepcionales (descuadres de caja)', greatest(d.cash_difference, 0) - greatest(v_diff, 0), 'Descuadre de caja: sobra dinero')) q(prefix, name, amount, line) where q.amount <> 0 order by q.amount < 0, q.prefix loop
        v_n := v_n + 1;
        insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
        values (v_entry, v_company, v_n, coalesce((select l.gl_account_id from erp.journal_lines l join erp.gl_accounts g on g.id = l.gl_account_id where l.entry_id = d.entry_id and g.account_no like x.prefix || '%' order by l.line_no limit 1),
                  erp.adjust_account(v_company, x.prefix, x.name)), greatest(x.amount, 0), greatest(-x.amount, 0), x.line);
      end loop;
      v_no := erp.post_entry(v_entry);
      update erp.daily_sales set cash = v_cash, card = v_card, card_fee_pct = v_pct, card_fee = v_fee, cash_counted = v_counted, cash_difference = v_diff where id = d.id;
    end if;
  end if;
  insert into erp.daily_closes (company_id, close_date, bank_received, note, entry_ids) values (v_company, v_date, v_bank, v_note, case when v_entry is null then '{}'::uuid[] else array[v_entry] end)
  on conflict (company_id, close_date) do update set bank_received = coalesce(excluded.bank_received, erp.daily_closes.bank_received), note = coalesce(excluded.note, erp.daily_closes.note), entry_ids = erp.daily_closes.entry_ids || excluded.entry_ids;
  return erp.daily_close(v_company, v_date) || jsonb_build_object('entry_no', v_no);
end $function$
;
