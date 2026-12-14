-- =====================================================================
-- erp.termination_compare · versión vigente (GENERADO por scripts/volcar-funciones.sh: no editar)
-- Definida en: 0118_payroll_termination   →   la vigente es la de 0118_payroll_termination
-- =====================================================================

CREATE OR REPLACE FUNCTION erp.termination_compare(p_employee uuid, p_date date, p_taken numeric DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'erp', 'public'
AS $function$
declare e erp.employees; v_out jsonb := '[]'; k text; x jsonb;
begin
  select * into e from erp.employees where id = p_employee;
  if e.id is null or not erp.can_read(e.company_id) then raise exception 'Employee not found'; end if;
  foreach k in array array['resignation', 'temporary_end', 'objective', 'unfair'] loop
    x := erp.termination_compute(e, p_date, k, coalesce(p_taken, 0), k = 'unfair', null);
    v_out := v_out || jsonb_build_object('cause', k, 'settlement', x->>'gross', 'indemnity', x->'indemnity'->'paid',
      'finiquito', (x->>'gross')::numeric - (x->'indemnity'->>'paid')::numeric,
      'exempt', x->'indemnity'->'exempt', 'taxable', x->'indemnity'->'taxable', 'no_contribution', x->'indemnity'->'no_contribution',
      'days_per_year', x->'indemnity'->'days_per_year', 'capped', x->'indemnity'->'capped',
      'ss_employee', x->'ss_employee', 'irpf', x->'irpf', 'net', x->'net', 'cost', x->'cost',
      'hypothetical', k = 'temporary_end' and e.contract_type <> 'temporary');
  end loop;
  return jsonb_build_object('employee_id', e.id, 'code', e.code, 'name', e.name, 'date', p_date, 'taken', coalesce(p_taken, 0),
                            'contract_type', e.contract_type, 'causes', v_out);
end $function$
;
