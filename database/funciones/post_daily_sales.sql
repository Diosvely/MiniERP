-- =====================================================================
-- erp.post_daily_sales · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0131_retail_case   →   la vigente es la de 0131_retail_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.post_daily_sales(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid;
  v_date    date := nullif(btrim(p->>'date'), '')::date;
  v_tickets int := nullif(btrim(p->>'tickets'), '')::int;
  v_cash    numeric := round(coalesce(nullif(btrim(p->>'cash'), '')::numeric, 0), 2);
  v_card    numeric := round(coalesce(nullif(btrim(p->>'card'), '')::numeric, 0), 2);
  v_pct     numeric := coalesce(nullif(btrim(p->>'card_fee_pct'), '')::numeric, 0);
  v_counted numeric;
  v_fy      erp.fiscal_years;
  v_cash_acc uuid; v_bank_acc uuid; v_partner uuid;
  v_base numeric; v_tax numeric; v_total numeric; v_fee numeric; v_diff numeric;
  v_entry uuid; v_inv uuid; v_id uuid; v_no int; v_n int := 0;
  x record; v_missing text; v_tt text;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to register sales in this company'; end if;
  if v_date is null then raise exception 'Choose the date of the cash register'; end if;
  if v_tickets is null or v_tickets <= 0 then raise exception 'Write the number of tickets of the day'; end if;
  if jsonb_typeof(p->'lines') <> 'array' or jsonb_array_length(p->'lines') = 0 then raise exception 'Write the sales of at least one family'; end if;
  if v_cash < 0 or v_card < 0 then raise exception 'Cash and card cannot be negative'; end if;
  if v_pct < 0 or v_pct >= 10 then raise exception 'The card fee is a percentage from 0 to 9.999'; end if;
  v_counted := round(coalesce(nullif(btrim(p->>'cash_counted'), '')::numeric, v_cash), 2);
  if v_counted < 0 then raise exception 'The cash counted cannot be negative'; end if;
  select * into v_fy from erp.fiscal_years where company_id = v_company and v_date between starting_date and ending_date;
  if not found then raise exception 'No fiscal year for date %', v_date; end if;
  if v_fy.status <> 'open' then raise exception 'Fiscal year % is closed', v_fy.year; end if;
  perform pg_advisory_xact_lock(hashtext('daily_sales/' || v_company));
  if exists (select 1 from erp.daily_sales d where d.company_id = v_company and d.sale_date = v_date) then
    raise exception 'The cash register of % is already posted: one per day', to_char(v_date, 'DD/MM/YYYY');
  end if;

  -- Las líneas: familia, base y tipo
  select case when tax_territory = 'canary_islands' then 'IGIC' else 'VAT' end into v_tt from erp.companies where id = v_company;
  create temp table if not exists tmp_daily_lines (family_id uuid, account_id uuid, base numeric, tax_code text) on commit drop;
  delete from tmp_daily_lines;
  for x in select l, f.* from jsonb_array_elements(p->'lines') l
           left join erp.goods_families f on f.company_id = v_company and (f.code = upper(btrim(l->>'family')) or f.id::text = btrim(l->>'family')) loop
    if x.id is null then raise exception 'Unknown family: %', x.l->>'family'; end if;
    if exists (select 1 from tmp_daily_lines t where t.family_id = x.id) then raise exception 'Family % appears twice', x.code; end if;
    if nullif(btrim(x.l->>'base'), '') is null or (x.l->>'base')::numeric < 0 then
      raise exception 'Write the sales of family % (without tax)', x.code;
    end if;
    insert into tmp_daily_lines values (x.id, x.sales_account_id, round((x.l->>'base')::numeric, 2),
                                         coalesce(upper(nullif(btrim(x.l->>'tax_code'), '')), x.tax_code));
  end loop;
  select string_agg(distinct t.tax_code, ', ') into v_missing from tmp_daily_lines t
  where not exists (select 1 from erp.tax_codes c where c.code = t.tax_code and c.tax_type = v_tt);
  if v_missing is not null then raise exception 'Unknown % rate: %', v_tt, v_missing; end if;
  select string_agg(distinct t.tax_code, ', ') into v_missing from tmp_daily_lines t join erp.tax_codes c on c.code = t.tax_code
  where c.rate_pct > 0 and not exists (select 1 from erp.tax_setup s where s.company_id = v_company and s.tax_code = t.tax_code
                                                                     and s.output_account_id is not null);
  if v_missing is not null then raise exception 'Set up the taxes first: rate % has no output tax account (477)', v_missing; end if;

  -- El impuesto, por tipo (sobre la suma de bases de ese tipo, al céntimo)
  select coalesce(sum(t.base), 0) into v_base from tmp_daily_lines t;
  select coalesce(sum(round(s.base * c.rate_pct / 100, 2)), 0) into v_tax
  from (select tax_code, sum(base) as base from tmp_daily_lines group by tax_code) s join erp.tax_codes c on c.code = s.tax_code;
  v_total := v_base + v_tax;
  if v_total <= 0 then raise exception 'The day has no sales'; end if;
  if v_cash + v_card <> v_total then
    raise exception 'Cash (%) + card (%) must be the total with tax: %', v_cash, v_card, v_total;
  end if;
  v_fee := erp.card_fee(v_card, v_pct);
  v_diff := v_counted - v_cash;

  -- Las cuentas
  v_cash_acc := erp.retail_account(v_company, coalesce(nullif(btrim(p->>'cash_account_no'), ''),
    (select g.account_no from erp.gl_accounts g where g.company_id = v_company and g.account_type = 'posting' and g.account_no like '570%' order by g.account_no limit 1)),
    '570', 'Caja');
  v_bank_acc := erp.retail_account(v_company, coalesce(nullif(btrim(p->>'bank_account_no'), ''),
    (select g.account_no from erp.gl_accounts g where g.company_id = v_company and g.account_type = 'posting' and g.account_no like '572%' order by g.account_no limit 1)),
    '572', 'Banco');
  select id into v_partner from erp.business_partners where company_id = v_company and partner_type = 'customer'
    and name = 'Clientes de contado (tiques)';
  if v_partner is null then
    select partner_id into v_partner from erp.create_partner(v_company, 'customer', 'Clientes de contado (tiques)');
  end if;

  -- El asiento resumen del día
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description, document_no)
  values (v_company, v_fy.id, v_date, 'Caja del día ' || to_char(v_date, 'DD/MM/YYYY') || ' · ' || v_tickets || ' tiques',
          'T-' || to_char(v_date, 'YYYY-MMDD'))
  returning id into v_entry;
  if v_counted > 0 then
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, v_company, v_n, v_cash_acc, v_counted, 0, 'Efectivo contado');
  end if;
  if v_card - v_fee > 0 then
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, v_company, v_n, v_bank_acc, v_card - v_fee, 0, 'Tarjeta, menos la comisión');
  end if;
  if v_fee > 0 then
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, v_company, v_n, erp.adjust_account(v_company, '626', 'Comisiones del terminal de pago'), v_fee, 0,
            'Comisión del terminal de pago');
  end if;
  if v_diff < 0 then
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, v_company, v_n, erp.adjust_account(v_company, '678', 'Gastos excepcionales (descuadres de caja)'), -v_diff, 0,
            'Descuadre de caja: falta dinero');
  end if;
  for x in select t.account_id, sum(t.base) as base from tmp_daily_lines t group by t.account_id having sum(t.base) > 0
           order by (select g.account_no from erp.gl_accounts g where g.id = t.account_id) loop
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
    values (v_entry, v_company, v_n, x.account_id, 0, x.base, v_partner, 'Ventas del día');
  end loop;
  for x in select s.tax_code, s.base, round(s.base * c.rate_pct / 100, 2) as tax, st.output_account_id
           from (select tax_code, sum(base) as base from tmp_daily_lines group by tax_code) s
           join erp.tax_codes c on c.code = s.tax_code
           join erp.tax_setup st on st.company_id = v_company and st.tax_code = s.tax_code
           where round(s.base * c.rate_pct / 100, 2) > 0 order by s.tax_code loop
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, tax_code, tax_base, description)
    values (v_entry, v_company, v_n, x.output_account_id, 0, x.tax, v_partner, x.tax_code, x.base, 'Impuesto repercutido de los tiques');
  end loop;
  if v_diff > 0 then
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, description)
    values (v_entry, v_company, v_n, erp.adjust_account(v_company, '778', 'Ingresos excepcionales (descuadres de caja)'), 0, v_diff,
            'Descuadre de caja: sobra dinero');
  end if;
  v_no := erp.post_entry(v_entry);

  -- El resumen de tiques en el libro registro de facturas expedidas
  perform set_config('erp.invoice_engine', 'on', true);
  insert into erp.invoices (company_id, fiscal_year_id, invoice_type, document_kind, invoice_no, partner_id, invoice_date,
                            posting_date, description, total_base, total_tax, total_amount, entry_id, due_date)
  values (v_company, v_fy.id, 'sale', 'daily_summary', 'T-' || to_char(v_date, 'YYYY-MMDD'), v_partner, v_date, v_date,
          'Resumen de ' || v_tickets || ' tiques del ' || to_char(v_date, 'DD/MM/YYYY'), v_base, v_tax, v_total, v_entry, v_date)
  returning id into v_inv;
  insert into erp.invoice_lines (invoice_id, company_id, line_no, gl_account_id, description, amount, tax_code, sign)
  select v_inv, v_company, row_number() over (order by f.sort, f.code), t.account_id, f.name, t.base, t.tax_code, 1
  from tmp_daily_lines t join erp.goods_families f on f.id = t.family_id where t.base > 0;
  insert into erp.invoice_tax_lines (invoice_id, company_id, tax_code, tax_base, tax_amount, deductible, deductible_amount)
  select v_inv, v_company, s.tax_code, s.base, round(s.base * c.rate_pct / 100, 2), true, 0
  from (select tax_code, sum(base) as base from tmp_daily_lines group by tax_code) s join erp.tax_codes c on c.code = s.tax_code
  where s.base > 0;
  perform set_config('erp.invoice_engine', 'off', true);

  insert into erp.daily_sales (company_id, sale_date, tickets, total_base, total_tax, total, cash, card, card_fee_pct, card_fee,
                               cash_counted, cash_difference, entry_id, invoice_id)
  values (v_company, v_date, v_tickets, v_base, v_tax, v_total, v_cash, v_card, v_pct, v_fee, v_counted, v_diff, v_entry, v_inv)
  returning id into v_id;
  insert into erp.daily_sales_lines (daily_sales_id, company_id, family_id, base, tax_code)
  select v_id, v_company, t.family_id, t.base, t.tax_code from tmp_daily_lines t;

  return jsonb_build_object('id', v_id, 'entry_no', v_no, 'base', v_base, 'tax', v_tax, 'total', v_total,
    'cash', v_cash, 'cash_counted', v_counted, 'cash_difference', v_diff, 'card', v_card, 'card_fee', v_fee, 'card_net', v_card - v_fee);
end $function$
;
