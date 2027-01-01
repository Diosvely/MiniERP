-- =====================================================================
-- erp.post_return · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0133_online_store_case 0159_advances_numbering   →   la vigente es la de 0159_advances_numbering
-- =====================================================================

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
