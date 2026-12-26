-- =====================================================================
-- erp.copy_agreement · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0116_payroll_agreement 0117_payroll_irpf 0146_seasonal_payroll   →   la vigente es la de 0146_seasonal_payroll
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.copy_agreement(p_company uuid, p_from integer, p_to integer)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare a erp.labor_agreements; v_id uuid;
begin
  if not erp.can_write(p_company) then raise exception 'No permission to register payroll in this company'; end if;
  select * into a from erp.labor_agreements where company_id = p_company and year = p_from;
  if not found then raise exception 'There is no agreement for %', p_from; end if;
  if exists (select 1 from erp.labor_agreements where company_id = p_company and year = p_to) then
    raise exception 'The agreement for % already exists', p_to;
  end if;
  insert into erp.labor_agreements (company_id, year, name, seniority_amount, seniority_years, extra_payments, extra_prorated,
                                    extra_with_seniority, overtime_price, weekly_hours)
  values (p_company, p_to, replace(a.name, p_from::text, p_to::text), a.seniority_amount, a.seniority_years, a.extra_payments,
          a.extra_prorated, a.extra_with_seniority, a.overtime_price, a.weekly_hours)   -- v1.10.0: la copia nace como tabla de laboratorio, aunque la otra sea oficial: ese año no se ha leído
  returning id into v_id;
  insert into erp.agreement_groups (agreement_id, company_id, code, name, name_en, ss_group, base_salary, sort, salary_unit, area, level)
  select v_id, p_company, code, name, name_en, ss_group, base_salary, sort, salary_unit, area, level from erp.agreement_groups where agreement_id = a.id;
  insert into erp.agreement_bonuses (agreement_id, company_id, code, name, name_en, amount, contributes, sort, salary_kind, tax, unit, variable)
  select v_id, p_company, code, name, name_en, amount, contributes, sort, salary_kind, tax, unit, variable
  from erp.agreement_bonuses where agreement_id = a.id;
  return v_id;
end $function$
;
