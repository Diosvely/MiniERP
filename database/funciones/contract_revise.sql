-- =====================================================================
-- erp.contract_revise · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0134_construction_case 0135_advisory_case   →   la vigente es la de 0135_advisory_case
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.contract_revise(p_contract uuid, p_cost numeric, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
 SET jit TO 'off'
AS $function$
declare k erp.contracts; v_last erp.contract_revisions; v_spent numeric;
begin
  select * into k from erp.contracts where id = p_contract for update;
  if k.id is null or not erp.can_write(k.company_id) then raise exception 'Contract not found (or no permission)'; end if;
  if k.status = 'closed' then raise exception 'Contract % is closed: its cost cannot be revised', k.code; end if;
  if p_cost is null or p_cost <= 0 then raise exception 'The estimated cost must be greater than zero'; end if;
  if p_date is null then raise exception 'Write the date of the revision'; end if;
  select * into v_last from erp.contract_revisions where contract_id = k.id order by revision_date desc limit 1;
  if p_date <= v_last.revision_date then raise exception 'The revision must be later than the last one (%)', v_last.revision_date; end if;
  if p_cost = v_last.estimated_cost then raise exception 'The estimated cost has not changed'; end if;
  if exists (select 1 from erp.contract_months m where m.contract_id = k.id
             and (make_date(m.year, m.month, 1) + interval '1 month')::date - 1 >= p_date) then
    raise exception 'That month already has its contracts calculated: date the revision in the next one';
  end if;
  select coalesce(sum(jl.debit - jl.credit), 0) into v_spent
  from erp.account_departments ad join erp.gl_accounts g on g.id = ad.gl_account_id and g.account_no like '6%' and g.account_no not like '69%'
  join erp.journal_lines jl on jl.gl_account_id = g.id join erp.journal_entries j on j.id = jl.entry_id
  where ad.company_id = k.company_id and ad.department_id = k.department_id and j.status = 'posted' and j.entry_type = 'normal' and j.posting_date <= p_date;
  if k.measure = 'hours' then   -- 0135
    select coalesce(sum(t.hours), 0) into v_spent from erp.service_jobs sj join erp.timesheets t on t.job_id = sj.id where sj.contract_id = k.id and t.work_date <= p_date;
  end if;
  if p_cost < v_spent then raise exception 'Contract % has already spent %: the estimated cost cannot be lower', k.code, v_spent; end if;
  insert into erp.contract_revisions (company_id, contract_id, revision_date, estimated_cost) values (k.company_id, k.id, p_date, round(p_cost, 2));
  return jsonb_build_object('contract', k.code, 'before', v_last.estimated_cost, 'after', round(p_cost, 2), 'loss', case k.measure when 'hours' then 0 else greatest(round(p_cost, 2) - k.price, 0) end);
end $function$
;
