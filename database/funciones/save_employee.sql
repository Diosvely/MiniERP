-- =====================================================================
-- erp.save_employee · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0049_payroll 0116_payroll_agreement 0117_payroll_irpf 0159_advances_numbering   →   la vigente es la de 0159_advances_numbering
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.save_employee(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare v_company uuid := (p->>'company_id')::uuid; v_id uuid := (p->>'id')::uuid; v_code text;
        v_group text := nullif(upper(btrim(p->>'agreement_group')), ''); v_salary numeric := (p->>'monthly_salary')::numeric;
begin
  if not erp.can_write(v_company) then raise exception 'No permission to register payroll in this company'; end if;
  if coalesce(btrim(p->>'name'), '') = '' then raise exception 'The employee needs a name'; end if;
  if (p->>'hire_date') is null and v_id is null then raise exception 'The hire date is required'; end if;
  if coalesce((p->>'family_situation')::int, 3) = 1 and coalesce((p->>'descendants')::int, 0) = 0 then
    raise exception 'Family situation 1 needs at least one descendant';
  end if;
  if v_group is not null then
    select g.base_salary into v_salary from erp.agreement_groups g join erp.labor_agreements a on a.id = g.agreement_id
    where g.company_id = v_company and g.code = v_group order by a.year desc limit 1;
    if v_salary is null then raise exception 'The group % is not in the agreement', v_group; end if;
  end if;
  if coalesce(v_salary, 0) <= 0 then raise exception 'The monthly salary must be greater than zero'; end if;
  if v_id is null then
    select 'EMP-' || erp.seq_no(count(*) + 1, 4) into v_code from erp.employees where company_id = v_company;
    insert into erp.employees (company_id, code, name, contract_type, hire_date, end_date, monthly_salary, extra_payments, extra_prorated,
                               irpf_pct, at_ep_pct, agreement_group, seniority_date, irpf_auto, family_situation, descendants,
                               descendants_under3, descendants_full, ascendants, ascendants_over75, ascendants_full, disability,
                               short_contract, special_relation)
    values (v_company, v_code, btrim(p->>'name'), coalesce(p->>'contract_type', 'indefinite'), (p->>'hire_date')::date, (p->>'end_date')::date,
            round(v_salary, 2), coalesce((p->>'extra_payments')::int, 2), coalesce((p->>'extra_prorated')::boolean, false),
            coalesce((p->>'irpf_pct')::numeric, 0), coalesce((p->>'at_ep_pct')::numeric, 1.50), v_group,
            coalesce((p->>'seniority_date')::date, (p->>'hire_date')::date),
            coalesce((p->>'irpf_auto')::boolean, false), coalesce((p->>'family_situation')::int, 3), coalesce((p->>'descendants')::int, 0),
            coalesce((p->>'descendants_under3')::int, 0), coalesce((p->>'descendants_full')::boolean, false),
            coalesce((p->>'ascendants')::int, 0), coalesce((p->>'ascendants_over75')::int, 0), coalesce((p->>'ascendants_full')::boolean, false),
            coalesce((p->>'disability')::int, 0), coalesce((p->>'short_contract')::boolean, false), coalesce((p->>'special_relation')::boolean, false))
    returning id into v_id;
  else
    update erp.employees set name = btrim(p->>'name'), contract_type = coalesce(p->>'contract_type', contract_type),
      end_date = (p->>'end_date')::date, monthly_salary = round(v_salary, 2),
      extra_payments = coalesce((p->>'extra_payments')::int, extra_payments), extra_prorated = coalesce((p->>'extra_prorated')::boolean, extra_prorated),
      irpf_pct = coalesce((p->>'irpf_pct')::numeric, irpf_pct), at_ep_pct = coalesce((p->>'at_ep_pct')::numeric, at_ep_pct),
      agreement_group = v_group, seniority_date = coalesce((p->>'seniority_date')::date, seniority_date),
      irpf_auto = coalesce((p->>'irpf_auto')::boolean, irpf_auto),
      family_situation = coalesce((p->>'family_situation')::int, family_situation),
      descendants = coalesce((p->>'descendants')::int, descendants),
      descendants_under3 = coalesce((p->>'descendants_under3')::int, descendants_under3),
      descendants_full = coalesce((p->>'descendants_full')::boolean, descendants_full),
      ascendants = coalesce((p->>'ascendants')::int, ascendants),
      ascendants_over75 = coalesce((p->>'ascendants_over75')::int, ascendants_over75),
      ascendants_full = coalesce((p->>'ascendants_full')::boolean, ascendants_full),
      disability = coalesce((p->>'disability')::int, disability),
      short_contract = coalesce((p->>'short_contract')::boolean, short_contract),
      special_relation = coalesce((p->>'special_relation')::boolean, special_relation)
    where id = v_id and company_id = v_company;
    if not found then raise exception 'Employee not found'; end if;
  end if;
  return v_id;
end $function$
;
