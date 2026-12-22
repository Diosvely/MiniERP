-- =====================================================================
-- erp.prior_period_adjustment · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0137_errors_estimates_related   →   la vigente es la de 0137_errors_estimates_related
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.prior_period_adjustment(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare v_co uuid := (p->>'company_id')::uuid; v_no text := btrim(coalesce(p->>'account_no', '')); v_amt numeric := round(nullif(p->>'amount', '')::numeric, 2);
  v_acc erp.gl_accounts; v_id uuid; v_rel erp.gl_accounts; v_start date := nullif(p->>'release_start', '')::date; v_months int := nullif(p->>'release_months', '')::int;
begin
  if v_co is null or not erp.can_write(v_co) then raise exception 'No permission to write in this company'; end if;
  if v_amt is null or v_amt = 0 then raise exception 'Write the amount of the correction'; end if;
  if v_no ~ '^[6789]' then raise exception 'A correction of a closed year never goes to the income statement: choose a balance sheet account'; end if;
  if v_no ~ '^(10|11|12|40|41|43|44|57)' then
    raise exception 'Account % cannot be corrected here: customers, suppliers, bank and equity have their own screens', v_no;
  end if;
  -- 480 y 485 se crean si hace falta; las demás tienen que existir
  if v_no ~ '^(480|485)0*1?$' then
    v_id := erp.adjust_account(v_co, left(v_no, 3), case left(v_no, 3) when '480' then 'Gastos anticipados' else 'Ingresos anticipados' end);
    select * into v_acc from erp.gl_accounts where id = v_id;
  else
    select * into v_acc from erp.gl_accounts where company_id = v_co and account_no = v_no and account_type = 'posting';
    if not found then raise exception 'Account % does not exist', v_no; end if;
  end if;
  if nullif(p->>'release_account_no', '') is not null then
    select * into v_rel from erp.gl_accounts where company_id = v_co and account_no = p->>'release_account_no' and account_type = 'posting';
    if not found or v_rel.account_no !~ (case when v_amt > 0 then '^6' else '^7' end) then
      raise exception 'What is released later goes to an expense account (group 6) or an income account (group 7), according to its sign';
    end if;
    if v_start is null or v_months is null or v_months <= 0 then raise exception 'Give the first month and the number of months to release'; end if;
    if v_start <= make_date((p->>'affected_year')::int, 12, 31) then raise exception 'What is released must belong to the years after %', p->>'affected_year'; end if;
    v_start := date_trunc('month', v_start)::date;
  end if;
  v_id := erp.prior_adjust_core((p - 'release_account_id' - 'release_start' - 'release_months' - 'details')
    || case when v_rel.id is not null then jsonb_build_object('release_account_id', v_rel.id, 'release_start', v_start, 'release_months', v_months) else '{}' end,
    jsonb_build_array(jsonb_build_object('account_id', v_acc.id, 'amount', v_amt)));
  return erp.prior_adjust_json(v_id);
end $function$
;
