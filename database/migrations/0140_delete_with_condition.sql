-- =====================================================================
-- 0140 · v1.0.1 · BORRADOS CON CONDICIÓN: «DELETE requires a WHERE clause»
-- ---------------------------------------------------------------------
-- La API de Supabase no deja ejecutar un «delete» ni un «update» sin «where», tampoco dentro de una función. Dos funciones
-- vaciaban así su tabla temporal de trabajo, y desde la web fallaban siempre:
--   · erp.post_daily_sales (la caja del día): el supermercado, el hotel y la tienda online no se podían cargar, y tampoco se
--     podía registrar una caja a mano;
--   · erp.generate_practice_statement (el extracto de práctica de la conciliación bancaria).
-- Es la misma función con «where true». No cambia ninguna cifra ni ningún permiso.
-- Pruebas: fase 124. Se puede ejecutar dos veces.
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
  v_fixed   numeric := coalesce(nullif(btrim(p->>'card_fee_fixed'), '')::numeric, 0);   -- 0133 · E1: importe por operación
  v_ops     int := nullif(btrim(p->>'card_operations'), '')::int;
  v_interm  numeric := 0;   -- 0133 · E2: lo que cobra un intermediario
  v_counted numeric;
  v_fy      erp.fiscal_years;
  v_cash_acc uuid; v_bank_acc uuid; v_partner uuid;
  v_base numeric; v_tax numeric; v_total numeric; v_fee numeric; v_diff numeric;
  v_entry uuid; v_inv uuid; v_id uuid; v_no int; v_n int := 0;
  x record; v_missing text; v_tt text;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to register sales in this company'; end if;
  if v_date is null then raise exception 'Choose the date of the cash register'; end if;
  if jsonb_typeof(p->'lines') is distinct from 'array' or jsonb_array_length(p->'lines') = 0 then raise exception 'Write the sales of at least one family'; end if;
  -- 0133: sin número de tiques, la suma de los pedidos de las líneas
  v_tickets := coalesce(v_tickets, (select sum(nullif(btrim(l->>'orders'), '')::int) from jsonb_array_elements(p->'lines') l));
  if v_tickets is null or v_tickets <= 0 then raise exception 'Write the number of tickets of the day'; end if;
  if v_cash < 0 or v_card < 0 then raise exception 'Cash and card cannot be negative'; end if;
  if v_pct < 0 or v_pct >= 10 then raise exception 'The card fee is a percentage from 0 to 9.999'; end if;
  if v_fixed < 0 or v_fixed >= 10 then raise exception 'The fixed fee per operation goes from 0 to 9.99 euros'; end if;
  v_ops := coalesce(v_ops, case when v_card > 0 then v_tickets else 0 end);
  if v_ops < 0 or v_ops > v_tickets then raise exception 'The card operations go from zero to the tickets of the day'; end if;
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
  create temp table if not exists tmp_daily_lines (family_id uuid, account_id uuid, base numeric, tax_code text,
    shipping numeric, orders int) on commit drop;
  delete from tmp_daily_lines where true;   -- v1.0.1: la API de Supabase rechaza un borrado sin condición
  for x in select l, f.* from jsonb_array_elements(p->'lines') l
           left join erp.goods_families f on f.company_id = v_company and (f.code = upper(btrim(l->>'family')) or f.id::text = btrim(l->>'family')) loop
    if x.id is null then raise exception 'Unknown family: %', x.l->>'family'; end if;
    if exists (select 1 from tmp_daily_lines t where t.family_id = x.id
               and t.tax_code = coalesce(upper(nullif(btrim(x.l->>'tax_code'), '')), x.tax_code)) then raise exception 'Family % appears twice', x.code; end if;
    if nullif(btrim(x.l->>'base'), '') is null or (x.l->>'base')::numeric < 0 then
      raise exception 'Write the sales of family % (without tax)', x.code;
    end if;
    if coalesce(nullif(btrim(x.l->>'shipping'), '')::numeric, 0) < 0 or coalesce(nullif(btrim(x.l->>'orders'), '')::int, 0) < 0 then
      raise exception 'The shipping and the orders of family % cannot be negative', x.code;
    end if;
    insert into tmp_daily_lines values (x.id, x.sales_account_id, round((x.l->>'base')::numeric, 2),
                                         coalesce(upper(nullif(btrim(x.l->>'tax_code'), '')), x.tax_code),
                                         round(coalesce(nullif(btrim(x.l->>'shipping'), '')::numeric, 0), 2), nullif(btrim(x.l->>'orders'), '')::int);
  end loop;
  select string_agg(distinct t.tax_code, ', ') into v_missing from tmp_daily_lines t
  where not exists (select 1 from erp.tax_codes c where c.code = t.tax_code and c.tax_type = v_tt);
  if v_missing is not null then raise exception 'Unknown % rate: %', v_tt, v_missing; end if;
  select string_agg(distinct t.tax_code, ', ') into v_missing from tmp_daily_lines t join erp.tax_codes c on c.code = t.tax_code
  where c.rate_pct > 0 and not exists (select 1 from erp.tax_setup s where s.company_id = v_company and s.tax_code = t.tax_code
                                                                     and s.output_account_id is not null);
  if v_missing is not null then raise exception 'Set up the taxes first: rate % has no output tax account (477)', v_missing; end if;

  -- El impuesto, por tipo (sobre la suma de bases de ese tipo, al céntimo)
  -- 0133: el envío cobrado va en la base, con el tipo de lo vendido
  select coalesce(sum(t.base + t.shipping), 0) into v_base from tmp_daily_lines t;
  select coalesce(sum(round(s.base * c.rate_pct / 100, 2)), 0) into v_tax
  from (select tax_code, sum(base + shipping) as base from tmp_daily_lines group by tax_code) s join erp.tax_codes c on c.code = s.tax_code;
  v_total := v_base + v_tax;
  if v_total <= 0 then raise exception 'The day has no sales'; end if;
  -- 0133 · E2: lo que cobra cada intermediario (marketplace, plataforma…)
  if jsonb_typeof(p->'intermediaries') = 'array' then
    select string_agg(coalesce(q->>'code', '—'), ', ') into v_missing from jsonb_array_elements(p->'intermediaries') q
    where not exists (select 1 from erp.payment_intermediaries i where i.company_id = v_company and i.code = upper(btrim(q->>'code')));
    if v_missing is not null then raise exception 'Unknown intermediary: %', v_missing; end if;
    if exists (select 1 from jsonb_array_elements(p->'intermediaries') q where coalesce(nullif(btrim(q->>'amount'), '')::numeric, 0) < 0) then
      raise exception 'What an intermediary collects cannot be negative';
    end if;
    select coalesce(sum(round(coalesce(nullif(btrim(q->>'amount'), '')::numeric, 0), 2)), 0) into v_interm from jsonb_array_elements(p->'intermediaries') q;
  end if;
  if v_cash + v_card + v_interm <> v_total then
    if v_interm > 0 then
      raise exception 'Cash (%) + card (%) + intermediaries (%) must be the total with tax: %', v_cash, v_card, v_interm, v_total;
    end if;
    raise exception 'Cash (%) + card (%) must be the total with tax: %', v_cash, v_card, v_total;
  end if;
  v_fee := erp.gateway_fee(v_card, v_pct, v_fixed, v_ops);   -- 0133 · E1: % + importe por operación
  if v_fee > v_card then raise exception 'The card fee (%) is more than what was collected by card (%)', v_fee, v_card; end if;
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
  -- 0133 · E2: la venta va por su importe bruto a la deuda del intermediario (4400x), hasta su liquidación
  if v_interm > 0 then
    for x in select i.account_id, i.partner_id, i.name, sum(round((q->>'amount')::numeric, 2)) as amount
             from jsonb_array_elements(p->'intermediaries') q join erp.payment_intermediaries i on i.company_id = v_company and i.code = upper(btrim(q->>'code'))
             group by i.id having sum(round((q->>'amount')::numeric, 2)) > 0 order by min(i.code) loop
      v_n := v_n + 1;
      insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
      values (v_entry, v_company, v_n, x.account_id, x.amount, 0, x.partner_id, 'Lo cobra ' || x.name);
    end loop;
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
  for x in select f.id as family_id, f.name, f.shipping_account_id, sum(t.shipping) as shipping from tmp_daily_lines t
           join erp.goods_families f on f.id = t.family_id group by f.id having sum(t.shipping) > 0 order by f.sort, f.code loop
    if x.shipping_account_id is null then   -- 0133: la cuenta del envío cobrado de esta familia, la primera vez
      x.shipping_account_id := erp.retail_account(v_company, null, '705', left('Envío cobrado · ' || x.name, 60));
      update erp.goods_families set shipping_account_id = x.shipping_account_id where id = x.family_id;
      perform erp.assign_like_sales(x.family_id, x.shipping_account_id);
    end if;
    v_n := v_n + 1;
    insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id, description)
    values (v_entry, v_company, v_n, x.shipping_account_id, 0, x.shipping, v_partner, 'Envío cobrado a los clientes');
  end loop;
  for x in select s.tax_code, s.base, round(s.base * c.rate_pct / 100, 2) as tax, st.output_account_id
           from (select tax_code, sum(base + shipping) as base from tmp_daily_lines group by tax_code) s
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
  select v_inv, v_company, row_number() over (order by q.o, f.sort, f.code, t.tax_code), case q.o when 1 then t.account_id else f.shipping_account_id end,
         case q.o when 1 then f.name else 'Envío · ' || f.name end, q.amount, t.tax_code, 1
  from tmp_daily_lines t join erp.goods_families f on f.id = t.family_id
  cross join lateral (values (1, t.base), (2, t.shipping)) q(o, amount) where q.amount > 0;
  insert into erp.invoice_tax_lines (invoice_id, company_id, tax_code, tax_base, tax_amount, deductible, deductible_amount)
  select v_inv, v_company, s.tax_code, s.base, round(s.base * c.rate_pct / 100, 2), true, 0
  from (select tax_code, sum(base + shipping) as base from tmp_daily_lines group by tax_code) s join erp.tax_codes c on c.code = s.tax_code
  where s.base > 0;
  perform set_config('erp.invoice_engine', 'off', true);

  insert into erp.daily_sales (company_id, sale_date, tickets, total_base, total_tax, total, cash, card, card_fee_pct, card_fee,
                               cash_counted, cash_difference, entry_id, invoice_id, card_fee_fixed, card_operations, intermediary)
  values (v_company, v_date, v_tickets, v_base, v_tax, v_total, v_cash, v_card, v_pct, v_fee, v_counted, v_diff, v_entry, v_inv, v_fixed, v_ops, v_interm)
  returning id into v_id;
  insert into erp.daily_sales_lines (daily_sales_id, company_id, family_id, base, tax_code, shipping, orders)
  select v_id, v_company, t.family_id, t.base, t.tax_code, t.shipping, t.orders from tmp_daily_lines t;
  if v_interm > 0 then
    insert into erp.daily_sales_intermediaries (daily_sales_id, company_id, intermediary_id, amount)
    select v_id, v_company, i.id, sum(round((q->>'amount')::numeric, 2)) from jsonb_array_elements(p->'intermediaries') q
    join erp.payment_intermediaries i on i.company_id = v_company and i.code = upper(btrim(q->>'code'))
    group by i.id having sum(round((q->>'amount')::numeric, 2)) > 0;
  end if;

  return jsonb_build_object('id', v_id, 'entry_no', v_no, 'base', v_base, 'tax', v_tax, 'total', v_total,
    'cash', v_cash, 'cash_counted', v_counted, 'cash_difference', v_diff, 'card', v_card, 'card_fee', v_fee, 'card_net', v_card - v_fee,
    'intermediary', v_interm, 'tickets', v_tickets);
end $function$
;

CREATE OR REPLACE FUNCTION erp.generate_practice_statement(p_company uuid, p_account_no text, p_from date, p_to date, p_seed integer DEFAULT NULL::integer)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_acc   erp.gl_accounts;
  v_id    uuid;
  v_seed  int := coalesce(p_seed, 1 + floor(random() * 9999)::int);
  v_open  numeric;
  v_diff  int := 0;
  v_n     int := 0;
  r       record;
  v_skip  uuid[] := '{}';
  v_typo  uuid;
  v_amt   numeric;
  v_s     text;
  v_inv   record;
begin
  if not erp.can_write(p_company) then raise exception 'No permission to change this company'; end if;
  select g.* into v_acc from erp.gl_accounts g join erp.cash_accounts ca on ca.gl_account_id = g.id
  where g.company_id = p_company and g.account_no = p_account_no and ca.kind = 'bank' and ca.active;
  if not found then raise exception 'Choose an open bank account (572-575)'; end if;
  if p_from is null or p_to is null or p_to < p_from then raise exception 'Choose a valid period'; end if;
  perform erp.check_statement_period(v_acc.id, p_from, p_to);
  perform setseed(((v_seed % 10000) / 10000.0) - 0.5);
  v_open := erp.statement_opening(v_acc.id, p_from);

  insert into erp.bank_statements (company_id, gl_account_id, period_from, period_to, opening_balance, closing_balance,
                                   source, seed)
  values (p_company, v_acc.id, p_from, p_to, v_open, v_open, 'practice', v_seed) returning id into v_id;

  -- Los apuntes del período (cobros y pagos que el banco también tiene)
  create temp table if not exists pg_temp.gen (jl uuid, d date, amount numeric, descr text, carry boolean) on commit drop;
  delete from pg_temp.gen where true;   -- v1.0.1: la API de Supabase rechaza un borrado sin condición
  insert into pg_temp.gen
  select jl.id, e.posting_date, (jl.debit - jl.credit), coalesce(nullif(jl.description, ''), e.description), false
  from erp.journal_lines jl join erp.journal_entries e on e.id = jl.entry_id
  where jl.gl_account_id = v_acc.id and e.status = 'posted' and e.entry_type not in ('closing', 'closing_pl')
    and not exists (select 1 from erp.year_closings yc where yc.opening_entry_id = e.id)
    and e.posting_date between p_from and p_to;
  -- y lo que quedó en tránsito en la conciliación anterior: llega al banco el primer día del período
  insert into pg_temp.gen
  select l.journal_line_id, p_from, l.amount, l.description, true from erp.statement_ledger(v_id) l
  where l.posting_date < p_from and l.match_id is null;

  -- 1 · Tránsito: el último pago de los 5 últimos días no ha llegado al banco
  select array_agg(jl) into v_skip from (
    select jl from pg_temp.gen where amount < 0 and d > p_to - 5 and not carry order by d desc, amount limit 1) x;
  v_skip := coalesce(v_skip, '{}');
  v_diff := v_diff + coalesce(array_length(v_skip, 1), 0);

  -- 2 · Error de transcripción en la contabilidad: el banco tiene el importe de verdad, con dos cifras seguidas
  --     cambiadas y más pequeño (2.140 apuntado, 2.104 en el banco: la diferencia, 36, es múltiplo de 9)
  for r in select * from pg_temp.gen where not (jl = any (v_skip)) and not carry and abs(amount) >= 100 order by random() loop
    v_s := floor(abs(r.amount))::bigint::text;
    for i in 2 .. length(v_s) - 1 loop
      if substr(v_s, i, 1) > substr(v_s, i + 1, 1) then
        v_typo := r.jl;
        v_amt := sign(r.amount) * ((left(v_s, i - 1) || substr(v_s, i + 1, 1) || substr(v_s, i, 1) || substr(v_s, i + 2))::numeric
                                   + (abs(r.amount) - floor(abs(r.amount))));
        exit;
      end if;
    end loop;
    if v_typo is not null then v_diff := v_diff + 1; exit; end if;
  end loop;

  -- Las líneas que el banco comparte con la contabilidad (fecha valor 0-2 días después)
  for r in select * from pg_temp.gen where not (jl = any (v_skip)) order by d, amount loop
    v_n := v_n + 1;
    insert into erp.bank_statement_lines (company_id, statement_id, line_no, booking_date, value_date, concept, amount)
    values (p_company, v_id, v_n, r.d, r.d + floor(random() * 3)::int,
            left(case when r.amount > 0 then 'Abono · ' else 'Cargo · ' end || coalesce(r.descr, ''), 120),
            case when r.jl = v_typo then v_amt else r.amount end);
  end loop;

  -- 3 · Lo que el banco tiene y la contabilidad no: comisión, intereses y un cobro sin registrar
  v_n := v_n + 1;
  insert into erp.bank_statement_lines (company_id, statement_id, line_no, booking_date, value_date, concept, amount)
  values (p_company, v_id, v_n, p_to, p_to, 'Comisión de mantenimiento', -(12 + floor(random() * 19))::numeric);
  v_n := v_n + 1;
  insert into erp.bank_statement_lines (company_id, statement_id, line_no, booking_date, value_date, concept, amount)
  values (p_company, v_id, v_n, p_to, p_to, 'Liquidación de intereses (neto)', round((1 + random() * 4)::numeric, 2));
  v_diff := v_diff + 2;
  select o.invoice_id, o.pending, coalesce(o.external_document_no, o.invoice_no) as doc, o.partner_name into v_inv
  from erp.open_items(p_company, p_to) o
  where o.invoice_type = 'sale' and o.pending > 0.005 order by random() limit 1;
  if found then
    v_n := v_n + 1;
    insert into erp.bank_statement_lines (company_id, statement_id, line_no, booking_date, value_date, concept, amount, reference)
    values (p_company, v_id, v_n, greatest(p_from, p_to - 2), greatest(p_from, p_to - 2),
            left('Transferencia recibida · ' || coalesce(v_inv.partner_name, ''), 120), v_inv.pending, v_inv.doc);
    v_diff := v_diff + 1;
  end if;

  -- Ordenadas por fecha
  with o as (select id, row_number() over (order by booking_date, line_no) + 100000 as n from erp.bank_statement_lines where statement_id = v_id)
  update erp.bank_statement_lines l set line_no = o.n from o where o.id = l.id;
  update erp.bank_statement_lines set line_no = line_no - 100000 where statement_id = v_id;
  update erp.bank_statements s set hidden_differences = v_diff,
         closing_balance = v_open + coalesce((select sum(amount) from erp.bank_statement_lines where statement_id = v_id), 0)
  where s.id = v_id;
  return v_id;
end $function$
;
