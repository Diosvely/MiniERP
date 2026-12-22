-- =====================================================================
-- erp.release_retention · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0134_construction_case   →   la vigente es la de 0134_construction_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.release_retention(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare
  v_company uuid := (p->>'company_id')::uuid; v_side text := p->>'side'; v_date date := nullif(btrim(p->>'date'), '')::date;
  v_amount numeric := round(nullif(btrim(p->>'amount'), '')::numeric, 2); v_contract uuid := nullif(btrim(p->>'contract_id'), '')::uuid;
  b erp.business_partners; v_bank erp.gl_accounts; v_fy erp.fiscal_years; r record; v_open numeric; v_left numeric; v_take numeric;
  v_short numeric := 0; v_long numeric := 0; v_entry uuid; v_no int; v_s int;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to write in this company'; end if;
  if v_side is null or v_side not in ('sale', 'purchase') then raise exception 'Choose whose retention it is: the customer''s or the vendor''s'; end if;
  select * into b from erp.business_partners where id = nullif(btrim(p->>'partner_id'), '')::uuid and company_id = v_company;
  if b.id is null then raise exception 'Choose the partner of the retention'; end if;
  if v_date is null then raise exception 'Write the date of the collection or payment'; end if;
  if v_amount is null or v_amount <= 0 then raise exception 'The amount must be greater than zero'; end if;
  perform pg_advisory_xact_lock(hashtext('retentions/' || v_company));
  select coalesce(sum(t.amount - t.released), 0) into v_open from erp.retentions t
  where t.company_id = v_company and t.side = v_side and t.partner_id = b.id and (v_contract is null or t.contract_id = v_contract) and t.posting_date <= v_date;
  if v_amount > v_open then raise exception 'Only % is retained with %: you cannot release %', v_open, b.name, v_amount; end if;
  v_fy := erp.open_year_of(v_company, v_date);
  select * into v_bank from erp.gl_accounts where company_id = v_company and account_type = 'posting' and account_no = erp.bank_account_of(v_company, p->>'bank_account_no');
  if v_bank.id is null or v_bank.account_no not like '57%' then raise exception 'Choose a cash or bank account (57)'; end if;
  v_left := v_amount;
  for r in select * from erp.retentions t where t.company_id = v_company and t.side = v_side and t.partner_id = b.id
             and (v_contract is null or t.contract_id = v_contract) and t.posting_date <= v_date and t.amount <> t.released
           order by (t.amount > 0), t.due_date, t.posting_date, t.id for update loop   -- primero lo que resta (rectificativas)
    v_take := least(r.amount - r.released, v_left);
    exit when v_take = 0;
    update erp.retentions set released = released + v_take where id = r.id;
    if r.is_long then v_long := v_long + v_take; else v_short := v_short + v_take; end if;
    v_left := v_left - v_take;
  end loop;
  v_s := case v_side when 'sale' then 1 else -1 end;
  insert into erp.journal_entries (company_id, fiscal_year_id, posting_date, description)
  values (v_company, v_fy.id, v_date, left(case v_side when 'sale' then 'Cobro' else 'Pago' end || ' de la retención de garantía · ' || b.name, 250)) returning id into v_entry;
  insert into erp.journal_lines (entry_id, company_id, line_no, gl_account_id, debit, credit, partner_id)
  select v_entry, v_company, row_number() over (order by q.o), q.acc, greatest(q.d, 0), greatest(-q.d, 0), case when q.o > 1 then b.id end
  from (values (1, v_bank.id, v_s * v_amount), (2, case when v_short <> 0 then erp.retention_account(b.id, false) end, -v_s * v_short),
               (3, case when v_long <> 0 then erp.retention_account(b.id, true) end, -v_s * v_long)) q(o, acc, d) where q.d <> 0;
  v_no := erp.post_entry(v_entry);
  insert into erp.retention_moves (company_id, kind, side, partner_id, contract_id, move_date, amount, entry_id)
  values (v_company, 'release', v_side, b.id, v_contract, v_date, v_amount, v_entry);
  return jsonb_build_object('entry_no', v_no, 'amount', v_amount, 'left', v_open - v_amount);
end $function$
;
