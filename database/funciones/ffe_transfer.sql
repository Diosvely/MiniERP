-- =====================================================================
-- erp.ffe_transfer · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0145_ric_replacement_reserve   →   la vigente es la de 0145_ric_replacement_reserve
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.ffe_transfer(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_date date := nullif(btrim(p->>'date'), '')::date; v_amount numeric := round(nullif(btrim(p->>'amount'), '')::numeric, 2); u erp.ffe_reserve_rules; r jsonb; v_no text; v_len int; n int; t record;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to change the replacement reserve of this company'; end if;
  perform pg_advisory_xact_lock(hashtext('ffe/' || v_company));
  select * into u from erp.ffe_reserve_rules where company_id = v_company;
  if u.company_id is null then raise exception 'Set the percentage of the replacement reserve first'; end if;
  if v_date is null then raise exception 'Choose the date'; end if;
  r := erp.ffe_reserve(v_company, v_date);
  if v_amount is null or v_amount <= 0 then raise exception 'Write how much money is set aside'; end if;
  if v_amount > (r->>'to_transfer')::numeric then raise exception 'The reserve still to be set aside is % on that date', r->>'to_transfer'; end if;
  if u.bank_account_id is null then
    select posting_account_digits into v_len from erp.companies where id = v_company;
    for n in 2..99 loop
      v_no := '572' || lpad(n::text, v_len - 3, '0');
      exit when not exists (select 1 from erp.gl_accounts g where g.company_id = v_company and g.account_no = v_no);
    end loop;
    perform erp.create_posting_account(v_company, v_no, 'Banco · reserva de reposición de mobiliario', 'Bank · furniture replacement reserve');
    perform erp.save_cash_account(jsonb_build_object('company_id', v_company, 'account_no', v_no, 'kind', 'bank'));
    update erp.ffe_reserve_rules set bank_account_id = (select g.id from erp.gl_accounts g where g.company_id = v_company and g.account_no = v_no) where company_id = v_company;
  else select g.account_no into v_no from erp.gl_accounts g where g.id = u.bank_account_id; end if;
  select * into t from erp.post_cash_transfer(jsonb_build_object('company_id', v_company, 'transfer_date', v_date, 'amount', v_amount, 'from_account_no', p->>'from_account_no', 'to_account_no', v_no, 'description', 'Dinero apartado para renovar el mobiliario'));
  return jsonb_build_object('entry_no', t.entry_no, 'account_no', v_no, 'amount', v_amount);
end $function$
;
