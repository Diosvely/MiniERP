-- =====================================================================
-- erp.ric_allocate · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0145_ric_replacement_reserve   →   la vigente es la de 0145_ric_replacement_reserve
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.ric_allocate(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_year int := (p->>'year')::int; v_amount numeric := round(nullif(btrim(p->>'amount'), '')::numeric, 2);
  v_div numeric := round(coalesce(nullif(btrim(p->>'dividend'), '')::numeric, 0), 2); v_legal numeric := round(nullif(btrim(p->>'legal_reserve'), '')::numeric, 2);
  l jsonb; v_id uuid; t jsonb;
begin
  if v_company is null or not erp.can_write(v_company) then raise exception 'No permission to change the RIC of this company'; end if;
  if v_amount is null or v_amount <= 0 then raise exception 'Write how much goes to the RIC'; end if;
  perform pg_advisory_xact_lock(hashtext('ric/' || v_company));
  if exists (select 1 from erp.ric_allocations a where a.company_id = v_company and a.year = v_year) then raise exception 'The year % already has its RIC allocation', v_year; end if;
  l := erp.ric_limit(v_company, v_year, v_div, v_legal, null, v_amount);
  if l->>'year_status' = 'closed' then raise exception 'Fiscal year % is closed', v_year; end if;
  if l->>'tax_status' = 'posted' then raise exception 'The corporate tax of % is already posted: undo it first, so it can be calculated again with the RIC', v_year; end if;
  if v_amount > (l->>'limit')::numeric then raise exception 'The RIC goes above its limit (%)', l->>'limit'; end if;
  insert into erp.ric_allocations (company_id, year, profit, dividend, legal_reserve, legal_auto, amount, limit_amount, tax_saving, deadline, late_rate)
  values (v_company, v_year, (l->>'profit')::numeric, v_div, (l#>>'{chosen,legal_reserve}')::numeric, v_legal is null, v_amount, (l->>'limit')::numeric, (l#>>'{chosen,saving}')::numeric,
          make_date(v_year + 3, 12, 31), coalesce(nullif(btrim(p->>'late_rate'), '')::numeric, 4.0625)) returning id into v_id;
  t := erp.corporate_tax_post(v_company, v_year);   -- la reducción entra sola, como ajuste de la declaración
  return jsonb_build_object('id', v_id, 'amount', v_amount, 'limit', l->'limit', 'tax', t->'current_tax', 'saving', l#>'{chosen,saving}', 'net_result', t->'net_result', 'entry_no', t->'current_entry_no', 'deadline', make_date(v_year + 3, 12, 31));
end $function$
;
