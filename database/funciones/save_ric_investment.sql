-- =====================================================================
-- erp.save_ric_investment · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0145_ric_replacement_reserve   →   la vigente es la de 0145_ric_replacement_reserve
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_ric_investment(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare a erp.ric_allocations; v_id uuid := nullif(p->>'id', '')::uuid; v_kind text := upper(btrim(p->>'kind')); v_amount numeric := round(nullif(btrim(p->>'amount'), '')::numeric, 2);
  v_plan date := nullif(btrim(p->>'planned_date'), '')::date; v_use date := nullif(btrim(p->>'in_service_date'), '')::date; v_asset erp.fixed_assets; v_old erp.ric_investments; v_d numeric; v_used numeric;
begin
  select * into a from erp.ric_allocations where id = nullif(p->>'allocation_id', '')::uuid;
  if a.id is null or not erp.can_write(a.company_id) then raise exception 'No permission to change the RIC of this company'; end if;
  perform pg_advisory_xact_lock(hashtext('ric/' || a.company_id));
  if v_id is not null and not exists (select 1 from erp.ric_investments i where i.id = v_id and i.allocation_id = a.id) then raise exception 'Unknown RIC investment'; end if;
  if coalesce(btrim(p->>'description'), '') = '' then raise exception 'Write what the investment is'; end if;
  if v_kind is null or v_kind not in ('A', 'B', 'C', 'D') then raise exception 'Choose the type of investment: A, B, C or D'; end if;
  if v_amount is null or v_amount <= 0 then raise exception 'Write the amount of the investment'; end if;
  if nullif(p->>'asset_id', '') is not null then
    select * into v_asset from erp.fixed_assets f where f.id = (p->>'asset_id')::uuid and f.company_id = a.company_id;
    if v_asset.id is null then raise exception 'Choose an asset of this company'; end if;
    v_use := coalesce(v_use, v_asset.start_date);
    if v_use < v_asset.start_date then raise exception 'The asset % is not in use until %', v_asset.code, to_char(v_asset.start_date, 'DD/MM/YYYY'); end if;
    select coalesce(sum(i.amount), 0) into v_used from erp.ric_investments i where i.asset_id = v_asset.id and i.id is distinct from v_id;
    if v_amount + v_used > v_asset.cost then raise exception 'The asset % cost % and that is the most it can cover', v_asset.code, v_asset.cost; end if;
  end if;
  v_plan := coalesce(v_plan, v_use);
  if v_plan is null then raise exception 'Write when the investment will be in use'; end if;
  if v_use is not null and v_kind in ('A', 'C') and v_asset.id is null then raise exception 'To count this investment, choose its asset in Fixed assets'; end if;
  if least(v_plan, coalesce(v_use, v_plan)) <= make_date(a.year, 12, 31) then raise exception 'The RIC of % is invested from 1 January %', a.year, a.year + 1; end if;
  if nullif(p->>'replaces_id', '') is not null then
    select * into v_old from erp.ric_investments i where i.id = (p->>'replaces_id')::uuid and i.allocation_id = a.id and i.id is distinct from v_id;
    if v_old.id is null or v_old.asset_id is null then raise exception 'Choose the investment that is being replaced'; end if;
  end if;
  if v_kind = 'D' and v_old.id is null then   -- lo que sustituye a otra inversión no es dinero nuevo
    select coalesce(sum(i.amount), 0) into v_d from erp.ric_investments i where i.allocation_id = a.id and i.kind = 'D' and i.replaces_id is null and i.id is distinct from v_id;
    if v_d + v_amount > round(a.amount * 0.50, 2) then raise exception 'Securities (type D) can cover half of the allocation at most (%)', round(a.amount * 0.50, 2); end if;
  end if;
  if v_id is null then
    insert into erp.ric_investments (company_id, allocation_id, description, kind, amount, planned_date, in_service_date, asset_id, replaces_id)
    values (a.company_id, a.id, btrim(p->>'description'), v_kind, v_amount, v_plan, v_use, v_asset.id, v_old.id) returning id into v_id;
  else
    update erp.ric_investments set description = btrim(p->>'description'), kind = v_kind, amount = v_amount, planned_date = v_plan, in_service_date = v_use, asset_id = v_asset.id, replaces_id = v_old.id where id = v_id;
  end if;
  return jsonb_build_object('id', v_id, 'amount', v_amount, 'done', v_use is not null, 'keep_until', (coalesce(v_use, v_plan) + interval '5 years')::date);
end $function$
;
